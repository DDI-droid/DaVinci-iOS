#include "rig.hpp"

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <filesystem>

#include "davinci/lib/ink.hpp"
#include "davinci/lib/machines.hpp"
#include "davinci/net/limits.hpp"
#include "network_setup.hpp"

// The main node's own list, node/pairing.cpp, needs Linux.
namespace dv::pairing {

Paired::Paired(std::string file, std::function<Clock::time_point()>) : file_(std::move(file)) {}

std::vector<Device> Paired::list() const {
    const std::lock_guard guard(lock_);
    return devices_;
}

bool Paired::remove(const std::string& key) {
    const std::lock_guard guard(lock_);
    return std::erase_if(devices_, [&](const Device& d) { return d.key == key; }) != 0;
}

std::string Paired::new_code() {
    const std::lock_guard guard(lock_);
    for (std::size_t i = 0; i < code_.size(); ++i) code_[i] = std::uint8_t(i);
    return dvt::kCode;
}

bool Paired::expects_one() const {
    const std::lock_guard guard(lock_);
    return code_ != net::PairingCode{};
}

bool Paired::pair(const std::string& key, MachineKind, const net::PairingCode& code) {
    const std::lock_guard guard(lock_);
    if (code_ == net::PairingCode{} || code != code_) return false;
    code_ = {};
    devices_.push_back({key, "iPad", {}});
    return true;
}

bool Paired::has(const std::string& key) const {
    const std::lock_guard guard(lock_);
    return file_ == dvt::kEveryone || std::any_of(devices_.begin(), devices_.end(), [&](const Device& d) { return d.key == key; });
}

bool Paired::read_now() { return true; }

void Paired::refresh() {}

} // namespace dv::pairing

namespace dvt {

namespace {

void retry_quickly(dv::net::QuicConfig& quic) {
    quic.idle_timeout_ms = 2000;
    quic.handshake_timeout_ms = 1500;
    quic.reconnect_min_ms = 50;
    quic.reconnect_max_ms = 500;
}

void print(const std::string& m) { std::fprintf(stderr, "session report: %s\n", m.c_str()); }

constexpr int kSamples = 24;
constexpr int kFirstSamples = 16;
constexpr float kPressure = 0.5f;

} // namespace

bool Checks::expect(bool ok, const char* what, int line) {
    if (!ok) failures.push_back("line " + std::to_string(line) + ": " + what);
    return ok;
}

Folder::Folder() {
    static std::atomic<uint32_t> made{0};
    auto stamp = std::to_string(Clock::now().time_since_epoch().count()) + "-" + std::to_string(made++);
    path = (std::filesystem::temp_directory_path() / ("dvt-" + stamp)).string();
    std::filesystem::create_directories(path);
}

Folder::~Folder() {
    std::error_code ignored;
    std::filesystem::remove_all(path, ignored);
}

MainNode::MainNode(std::string key, const std::string& listen, uint64_t board) : key_(key.empty() ? dvb::make_key() : std::move(key)), paired_(everyone_) {
    start(listen, board);
}

MainNode::MainNode(dv::pairing::Paired& paired) : key_(dvb::make_key()), paired_(paired) { start("127.0.0.1:0"); }

void MainNode::start(const std::string& listen, uint64_t board) {
    dvb::write_identity(key_, folder_.path + "/identity", identity_);
    if (!list_.read()) print("the main node cannot read its list of boards");
    cluster_ = std::make_unique<dv::node_process::Cluster>(identity_, std::vector{listen}, paired_, [this](dv::net::LinkId from, const dv::net::Ask& ask) { answer(from, ask); });
    if (!cluster_->stack().error().empty()) print("the main node: " + cluster_->stack().error());
    if (board) open(board);
}

void MainNode::stop() {
    boards_.clear();
    cluster_.reset();
    waits_.reset();
    named_.clear();
}

void MainNode::step() {
    cluster_->poll();
    if (waits_ && !loads) {
        const auto [from, ask] = *std::exchange(waits_, std::nullopt);
        answer(from, ask);
    }
    for (auto& [id, board] : boards_) board->world->step();
}

void MainNode::open(uint64_t id) {
    const dv::node_process::Board* known = list_.find(id);
    dv::node_process::Board board = known ? *known : dv::node_process::Board{};
    if (!known) {
        board.id = id;
        board.name = "board-" + std::to_string(id);
        board.folder = list_.folder_for(id);
    }
    board.opened_ms = ++times_opened_;
    if (!list_.put(board)) print("the main node cannot save its list of boards");
    if (!boards_.contains(id)) boards_[id] = std::make_unique<Board>(*this, id);
    opened_ = id;
}

void MainNode::look_where() {
    std::vector<std::string> now{address()};
    now.insert(now.end(), also_at.begin(), also_at.end());
    now.push_back(outside);
    if (std::exchange(named_, now) != now) cluster_->tell(with_list({}));
}

dv::net::Answer MainNode::with_list(dv::net::Answer answer) const {
    answer.cluster.assign(named_.begin(), named_.end() - 1);
    answer.cluster_outside = outside;
    answer.machines = machines;
    for (const dv::node_process::Board& board : list_.boards()) answer.boards.push_back(board);
    return answer;
}

// As node/node_process.cpp does.
void MainNode::answer(dv::net::LinkId from, const dv::net::Ask& ask) {
    look_where();
    dv::net::Answer answer{.number = ask.number, .board = ask.board};
    if (ask.kind == dv::net::Ask::Kind::List) ++list_requests;
    if (ask.kind == dv::net::Ask::Kind::Make) {
        ++make_requests;
        dv::node_process::Board made;
        made.id = ask.board;
        made.name = ask.name;
        made.folder = list_.folder_for(ask.board);
        list_.put(made);
    } else if (ask.kind == dv::net::Ask::Kind::Open) {
        ++open_requests;
        // As in davinci-node, the board loads before it is known that it can't be opened.
        answer.more = loads;
        if (loads) waits_.emplace(from, ask);
        else if (answer.why = cannot_open; answer.why.empty()) {
            open(ask.board);
            const std::string at = boards_.at(ask.board)->stack->local_addresses().front();
            answer.port = board_port_at_home ? board_port_at_home : uint16_t(std::stoi(at.substr(at.rfind(':') + 1)));
            // Its router gives the board a port a little later.
            answer.more = !outside.empty();
            if (answer.more) cluster_->answer(from, with_list(answer));
            if (std::exchange(answer.more, false)) answer.outside = at;
        }
    }
    cluster_->answer(from, with_list(answer));
}

MainNode::Board::Board(MainNode& node, uint64_t id) {
    const std::string saved = node.list_.folder_for(id);
    const auto fresh = [] { return dv::World::create(dv::kNodeDevice); };
    dv::save::Loaded loaded = dv::save::load(saved, fresh);
    if (!loaded.error.empty()) print("the main node: " + loaded.error);
    world = loaded.world ? std::move(loaded.world) : fresh();
    world->on_error = print;
    world->payloads().backing = dv::save::payload_reader(saved);
    dv::register_framework(*world);
    dv::net::QuicConfig quic;
    quic.limits = dv::net::default_limits();
    quic.identity = node.identity_;
    quic.board = id;
    quic.accept_peer = dv::net::Network::peer_hook(node.paired_);
    quic.listen = node.board_listens;
    stack = std::make_unique<dv::net::QuicStack>(std::move(quic));
    if (!stack->error().empty()) print("the main node: " + stack->error());
    dv::net::NetworkConfig config;
    config.main = true;
    config.paired = &node.paired_;
    network = std::make_unique<dv::net::Network>(*world, *stack, config);
    library = std::make_unique<dv::board::Library>(*world);
    library->open();
    saver = std::make_unique<dv::save::Saver>(*world, saved, id);
    dv::sync::SyncConfig syncs;
    syncs.main = true;
    syncs.board = id;
    sync = std::make_unique<dv::sync::TreeSync>(*world, *network, syncs);
    wires = std::make_unique<dv::wires::Wires>(*world, *network);
    streams = std::make_unique<dv::streams::Streams>(*world, *network);
}

const std::string& ipad_key() {
    static const std::string key = dvb::make_key();
    return key;
}

std::unique_ptr<dvb::BoardSession> open_ipad(const Folder& folder, const std::string& endpoint, const std::string& key,
                                             std::function<void(const std::string&)> report, Timers timers, const std::string& code, dvb::Surfaces::Around around_decoder, bool select_board) {
    static std::atomic<uint32_t> launches{0};
    dvb::BoardSession::Settings settings;
    if (timers == Timers::Quick) settings.tune = retry_quickly;
    settings.around_decoder = std::move(around_decoder);
    settings.report = report ? std::move(report) : print;
    auto ipad = std::make_unique<dvb::BoardSession>(dvb::Launch{key, folder.path + "/identity", endpoint, ++launches, code}, settings);
    if (select_board) ipad->open_board(kFirstBoard);
    return ipad;
}

void run_for(MainNode* node, dvb::BoardSession& ipad, Clock::duration span) {
    const auto end = Clock::now() + span;
    run_until(node, ipad, [&] { return Clock::now() >= end; }, span + kPatience);
}

bool settle(Checks& c, MainNode& node, dvb::BoardSession& ipad) {
    if (run_until(&node, ipad, [&] { return ipad.joined() && ipad.drained(); })) return true;
    c.failures.push_back("the iPad did not settle: " + ipad.problem() + "; its sync: " + (ipad.sync() ? ipad.sync()->describe() : "none"));
    return false;
}

dv::Id ready_board(Checks& c, MainNode& node, dvb::BoardSession& ipad) {
    ipad.set_screen(kScreen, kScale, kRefresh);
    if (!settle(c, node, ipad)) return {};
    const dv::Id board = dv::machines::board_of(node.world(), ipad.machine());
    if (!DVT_EXPECT(c, run_until(&node, ipad, [&] { return board && ipad.board() == board && ipad.router(); }))) return {};
    run_for(&node, ipad, std::chrono::milliseconds(50));
    ipad.frame_shown();
    return board;
}

void switch_board(MainNode& node, dvb::BoardSession& ipad, uint64_t board) {
    node.open(board);
    ipad.open_board(board);
}

std::vector<dv::Id> strokes_of(dv::World& w) {
    std::vector<dv::Id> found;
    w.query<const dv::ink::Stroke>().each([&](dv::Id id, const dv::ink::Stroke&) { found.push_back(id); });
    return found;
}

bool holds_finished(dv::World& w, dv::Id stroke) {
    const dv::ink::Stroke* s = w.alive(stroke) ? w.get<dv::ink::Stroke>(stroke) : nullptr;
    return s && s->complete && !w.has<dv::ink::Unfinished>(stroke) && w.payloads().get(s->outline);
}

dv::input::Input touch(dv::input::Phase phase, uint32_t pointer, float x, float y, uint64_t time_ns, float pressure) {
    dv::input::Input in;
    in.kind = dv::input::Kind::Pointer;
    in.phase = phase;
    in.pointer = pointer;
    in.screen = {x, y};
    in.time_ns = time_ns;
    in.pressure = pressure;
    return in;
}

void PencilLine::begin(dvb::BoardSession& ipad) const {
    ipad.feed(touch(dv::input::Phase::Down, pointer, from.x, from.y, 0, kPressure), dv::input::Source::Pencil);
    for (int i = 1; i <= kFirstSamples; ++i) {
        const float t = float(i) / kSamples;
        ipad.feed(touch(dv::input::Phase::Move, pointer, from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t, kSampleGapNs * uint64_t(i), kPressure),
                  dv::input::Source::Pencil);
    }
}

void PencilLine::finish(dvb::BoardSession& ipad) const {
    for (int i = kFirstSamples + 1; i <= kSamples; ++i) {
        const float t = float(i) / kSamples;
        const auto phase = i == kSamples ? dv::input::Phase::Up : dv::input::Phase::Move;
        ipad.feed(touch(phase, pointer, from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t, kSampleGapNs * uint64_t(i), kPressure),
                  dv::input::Source::Pencil);
    }
}

} // namespace dvt
