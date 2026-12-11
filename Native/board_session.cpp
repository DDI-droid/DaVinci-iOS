#include "board_session.hpp"

#include <os/log.h>
#include <time.h>

#include <filesystem>
#include <fstream>

namespace dvb {

namespace {

// The node gives this iPad its device number when it first joins; until then its world uses none.
constexpr uint16_t kDeviceBeforePairing = 0;
// The saved world cannot record its board's id yet: the sync client does not name it.
constexpr uint64_t kBoardNotNamed = 0;

std::string world_dir(const std::string& folder) { return folder + "/world"; }
std::string session_dir(const std::string& folder) { return folder + "/session"; }
std::string key_file(const std::string& folder) { return folder + "/device-key"; }

// The clock of UIKit's touch timestamps: time since boot, not counting sleep.
uint64_t uptime_ns() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

// Pencil double-tap and squeeze have a position only when the iPad reported the Pencil's hover position.
bool has_position(const dv::input::Input& in) {
    bool pencil_gesture = in.kind == dv::input::Kind::PencilTap || in.kind == dv::input::Kind::PencilSqueeze;
    return !pencil_gesture || (in.flags & dv::input::kPositioned);
}

} // namespace

void log_to_system(const std::string& message) { os_log_error(OS_LOG_DEFAULT, "DaVinci: %{public}s", message.c_str()); }

BoardSession::BoardSession(uint64_t device_key, uint32_t launch, std::string folder, Settings settings)
    : key_(device_key), launch_(launch), folder_(std::move(folder)), settings_(std::move(settings)), opened_ns_(uptime_ns()) {
    claim_folder();
    open_world();
    open_saver();
}

BoardSession::~BoardSession() { suspend(); }

// A folder written under another device key holds another device's elements, so it starts over.
void BoardSession::claim_folder() {
    std::string held;
    if (std::ifstream in(key_file(folder_)); in) std::getline(in, held);
    if (held == std::to_string(key_)) return;
    std::error_code ignored;
    std::filesystem::remove_all(folder_, ignored);
    std::filesystem::create_directories(folder_, ignored);
    std::ofstream(key_file(folder_), std::ios::trunc) << key_;
}

// The saved copy if it reads back, else a fresh world that joins from the node's board.
void BoardSession::open_world() {
    std::string saved = world_dir(folder_);
    dv::save::Loaded loaded = dv::save::load(saved);
    if (!loaded.error.empty()) {
        settings_.report("board: the saved copy in " + saved + " cannot be read (" + loaded.error + "); joining afresh");
        std::error_code ignored;
        std::filesystem::remove_all(saved, ignored);
        std::filesystem::remove_all(session_dir(folder_), ignored);
    }
    if (!loaded.warning.empty()) settings_.report("board: " + loaded.warning);
    world_ = loaded.world ? std::move(loaded.world) : dv::World::create(kDeviceBeforePairing);
    world_->on_error = settings_.report;
    world_->payloads().backing = dv::save::payload_reader(saved);
    client_ = std::make_unique<dv::sync::Client>(*world_, key_, settings_.timing, session_dir(folder_));
    library_ = std::make_unique<dv::board::Library>(*world_);
    library_->open();
}

void BoardSession::open_saver() { saver_ = std::make_unique<dv::save::Saver>(*world_, world_dir(folder_), kBoardNotNamed, settings_.save); }

void BoardSession::set_node(NodeAddress node) {
    dialer_.reset();
    path_.reset();
    client_->disconnect();
    if (!node.host.empty()) dialer_ = std::make_unique<Dialer>(std::move(node.host), node.port, settings_.link);
}

void BoardSession::step() {
    if (suspended()) return;
    tend_link();
    tend_router();
    if (router_) router_->tick(uptime_ns() - opened_ns_);
    world_->step();
}

// Input routes once this iPad has its viewer element, which the node makes at pairing; the library's recognizers
// (navigation, manipulation, erasers, gestures) and ink's (strokes, the partial eraser, settled values) come with it.
void BoardSession::tend_router() {
    dv::Id viewer = client_->viewer();
    if (!viewer || !world_->alive(viewer) || (router_ && router_->viewer() == viewer)) return;
    router_.reset();
    holds_ = std::make_unique<dv::input::LocalHolds>(*world_);
    router_ = std::make_unique<dv::input::Router>(*world_, library_->picking(), viewer, settings_.input);
    dv::input::install(*router_, *holds_, settings_.interact);
    dv::ink_input::install(*router_, *holds_, settings_.ink);
    write_screen();
}

void BoardSession::feed(dv::input::Input in) {
    if (!router_ || suspended()) return;
    const dv::Viewer* v = world_->get<dv::Viewer>(router_->viewer());
    if (v && has_position(in)) in.at = dv::input::board_point(*v, in.screen);
    router_->feed(in);
}

void BoardSession::frame_shown() {
    if (!router_) return;
    const dv::Viewer* v = world_->get<dv::Viewer>(router_->viewer());
    router_->on_screen(world_->board_step(), v ? v->zoom : 1);
}

void BoardSession::set_screen(dv::Vec2 points, float scale) {
    screen_ = points;
    scale_ = scale;
    write_screen();
}

void BoardSession::write_screen() {
    if (!router_ || screen_.x <= 0 || screen_.y <= 0) return;
    dv::Id viewer = router_->viewer();
    dv::Viewer v = world_->read<dv::Viewer>(viewer).value_or(dv::Viewer{});
    if (v.screen.x == screen_.x && v.screen.y == screen_.y && v.scale == scale_) return;
    v.screen = screen_;
    v.scale = scale_;
    world_->set(viewer, v);
}

void BoardSession::set_input_settings(const dv::input::RouterSettings& s) {
    settings_.input = s;
    if (router_) router_->set_settings(s);
}

dv::render::ViewParams BoardSession::view() {
    dv::Id viewer = client_->viewer();
    const dv::Viewer* mine = viewer && world_->alive(viewer) ? world_->get<dv::Viewer>(viewer) : nullptr;
    dv::Viewer v = mine ? *mine : dv::Viewer{};
    v.screen = screen_;
    v.scale = scale_;
    return dv::render::view_of(v);
}

uint64_t BoardSession::input_time(double uptime_seconds) const {
    auto ns = uint64_t(uptime_seconds * 1e9);
    return ns > opened_ns_ ? ns - opened_ns_ : 0;
}

// Hands a ready connection to the client, dials while offline, and moves off a path that is gone or no longer best.
void BoardSession::tend_link() {
    if (!dialer_) return;
    if (std::unique_ptr<NwLink> link = dialer_->take()) {
        path_ = link->path();
        client_->connect(std::move(link));
        return;
    }
    if (!client_->online()) return dialer_->dial();
    if (client_->joined()) dialer_->reset_backoff();
    if (path_ && path_->unviable_for(settings_.link.unviable_grace_s)) client_->disconnect();
    else if (path_ && path_->better()) dialer_->dial();
}

// Closing the saver records a clean stop: iOS usually ends a suspended app without warning.
void BoardSession::suspend() {
    if (suspended()) return;
    if (dialer_) dialer_->stop();
    path_.reset();
    client_->disconnect();
    client_->flush_storage();
    saver_.reset();
}

void BoardSession::resume() {
    if (suspended()) open_saver();
}

} // namespace dvb
