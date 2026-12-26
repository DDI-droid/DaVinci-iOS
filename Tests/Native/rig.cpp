#include "rig.hpp"

#include <atomic>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <optional>
#include <span>

#include "davinci/lib/ink.hpp"
#include "davinci/lib/machines.hpp"
#include "davinci/net/limits.hpp"
#include "davinci/render/gpu_scene.hpp"
#include "davinci/render/shader.hpp"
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

// A shader as CI's Linux job wrote it: its record, then each payload it names, every part behind its 64-bit length.
std::optional<dv::Hash128> import_shader(dv::World& w, const std::string& path) {
    const std::vector<char> file = read_file(path);
    std::vector<std::span<const std::byte>> parts;
    for (size_t at = 0; at + sizeof(uint64_t) <= file.size();) {
        uint64_t length;
        std::memcpy(&length, file.data() + at, sizeof(length));
        at += sizeof(length);
        if (length > file.size() - at) return std::nullopt;
        parts.push_back(std::as_bytes(std::span(file)).subspan(at, length));
        at += length;
    }
    std::optional<dv::render::Shader> shader = parts.empty() ? std::nullopt : dv::render::decode_shader(parts.front());
    if (!shader) return std::nullopt;
    for (size_t i = 1; i < parts.size(); ++i) w.payloads().put(parts[i].data(), parts[i].size(), w.step_number());
    return dv::render::put(w, *shader);
}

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

MainNode::MainNode(std::string key, const std::string& listen) : key_(key.empty() ? dvb::make_key() : std::move(key)) { start(listen); }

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
    quic.accept_peer = dv::net::Network::peer_hook(true);
    quic.listen = {listen};
    stack_ = std::make_unique<dv::net::QuicStack>(std::move(quic));
    if (!stack_->error().empty()) print("the main node: " + stack_->error());
    dv::net::NetworkConfig network;
    network.main = true;
    network_ = std::make_unique<dv::net::Network>(*world_, *stack_, network);
    library_ = std::make_unique<dv::board::Library>(*world_);
    library_->open();
    saver_ = std::make_unique<dv::save::Saver>(*world_, saved, board);
    dv::sync::SyncConfig sync;
    sync.main = true;
    sync.board = board;
    sync_ = std::make_unique<dv::sync::TreeSync>(*world_, *network_, sync);
}

void MainNode::stop() {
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

std::vector<char> read_file(const std::string& path) {
    std::ifstream f(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>()};
}

bool give_scene(Checks& c, MainNode& node) {
    dv::World& w = node.world();
    const auto cull = import_shader(w, c.resources + "/scene_cull.shader");
    const auto draw = import_shader(w, c.resources + "/scene.shader");
    if (!DVT_EXPECT(c, cull && draw)) return false;
    return DVT_EXPECT(c, dv::render::share_scene(w, *cull, *draw).empty());
}

std::vector<dv::Id> strokes_of(dv::World& w) {
    std::vector<dv::Id> found;
    w.query<const dv::ink::Stroke>().each([&](dv::Id id, const dv::ink::Stroke&) { found.push_back(id); });
    return found;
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
