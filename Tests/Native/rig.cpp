#include "rig.hpp"

#include <atomic>
#include <cstdio>
#include <filesystem>

#include "davinci/lib/ink.hpp"
#include "davinci/lib/machines.hpp"
#include "davinci/net/limits.hpp"
#include "network_setup.hpp"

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

bool PairedList::has(const std::string& key) const {
    const std::lock_guard guard(lock_);
    return keys_.contains(key);
}

bool PairedList::expects_one() const {
    const std::lock_guard guard(lock_);
    return !code_.empty();
}

dv::net::PairResult PairedList::pair(const std::string& key, dv::MachineKind, const dv::net::PairingCode& code) {
    std::string shown;
    for (const uint8_t byte : code) {
        char digits[3];
        std::snprintf(digits, sizeof(digits), "%02x", byte);
        shown += digits;
    }
    const std::lock_guard guard(lock_);
    if (code_.empty() || shown != code_) return dv::net::PairResult::Refused;
    code_.clear();
    keys_.insert(key);
    return dv::net::PairResult::Paired;
}

void PairedList::expect(const std::string& code) {
    const std::lock_guard guard(lock_);
    code_ = code;
}

void PairedList::add(const std::string& key) {
    const std::lock_guard guard(lock_);
    keys_.insert(key);
}

void PairedList::clear() {
    const std::lock_guard guard(lock_);
    keys_.clear();
}

MainNode::MainNode(std::string key, const std::string& listen) : key_(key.empty() ? dvb::make_key() : std::move(key)) { start(listen); }

MainNode::MainNode(PairedList& paired) : key_(dvb::make_key()), paired_(&paired) { start("127.0.0.1:0"); }

void MainNode::start(const std::string& listen, uint64_t board) {
    const std::string saved = folder_.path + "/board-" + std::to_string(board);
    const auto fresh = [] { return dv::World::create(dv::kNodeDevice); };
    dv::save::Loaded loaded = dv::save::load(saved, fresh);
    if (!loaded.error.empty()) print("the main node: " + loaded.error);
    world_ = loaded.world ? std::move(loaded.world) : fresh();
    world_->on_error = print;
    world_->payloads().backing = dv::save::payload_reader(saved);
    dv::register_framework(*world_);
    dv::net::QuicConfig quic;
    quic.limits = dv::net::default_limits();
    dvb::write_identity(key_, folder_.path + "/identity", quic.identity);
    quic.accept_peer = [this, takes = paired_ ? dv::net::Network::peer_hook(*paired_) : dv::net::Network::peer_hook(true)](std::span<const std::byte> key) {
        ++connections_;
        return takes(key);
    };
    quic.listen = {listen};
    stack_ = std::make_unique<dv::net::QuicStack>(std::move(quic));
    if (!stack_->error().empty()) print("the main node: " + stack_->error());
    dv::net::NetworkConfig network;
    network.main = true;
    network.paired = paired_;
    network_ = std::make_unique<dv::net::Network>(*world_, *stack_, network);
    library_ = std::make_unique<dv::board::Library>(*world_);
    library_->open();
    saver_ = std::make_unique<dv::save::Saver>(*world_, saved, board);
    dv::sync::SyncConfig sync;
    sync.main = true;
    sync.board = board;
    sync_ = std::make_unique<dv::sync::TreeSync>(*world_, *network_, sync);
    wires_ = std::make_unique<dv::wires::Wires>(*world_, *network_);
    streams_ = std::make_unique<dv::streams::Streams>(*world_, *network_);
}

void MainNode::stop() {
    streams_.reset();
    wires_.reset();
    sync_.reset();
    saver_.reset();
    library_.reset();
    network_.reset();
    stack_.reset();
    world_.reset();
}

const std::string& ipad_key() {
    static const std::string key = dvb::make_key();
    return key;
}

std::unique_ptr<dvb::BoardSession> open_ipad(const Folder& folder, const std::string& endpoint, const std::string& key,
                                             std::function<void(const std::string&)> report, Timers timers) {
    static std::atomic<uint32_t> launches{0};
    dvb::BoardSession::Settings settings;
    if (timers == Timers::Quick) settings.tune = retry_quickly;
    settings.report = report ? std::move(report) : print;
    return std::make_unique<dvb::BoardSession>(dvb::Launch{key, folder.path + "/identity", endpoint, ++launches}, settings);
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

void switch_board(MainNode& node, uint64_t board) {
    const std::string address = node.address();
    node.stop();
    node.start(address, board);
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
