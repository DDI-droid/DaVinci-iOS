#include "board_session.hpp"

#include <os/log.h>
#include <time.h>

#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>

#include "davinci/net/limits.hpp"
#include "network_setup.hpp"

namespace dvb {

namespace {

// Which of the boards was opened last.
std::string last_file(const std::string& boards) { return boards + "/last"; }

std::string hex_of(uint64_t id) {
    char text[17];
    std::snprintf(text, sizeof(text), "%016llx", (unsigned long long)id);
    return text;
}

uint64_t last_board(const std::string& boards) {
    uint64_t id = 0;
    std::ifstream(last_file(boards)) >> std::hex >> id;
    return id;
}

bool remember_board(const std::string& boards, uint64_t id) {
    const std::string next = last_file(boards) + ".new";
    std::ofstream out(next);
    out << hex_of(id);
    out.close();
    std::error_code failed;
    if (out) std::filesystem::rename(next, last_file(boards), failed);
    return out && !failed;
}

std::string world_dir(const std::string& folder) { return folder + "/world"; }
std::string session_file(const std::string& folder) { return folder + "/session"; }

// Until the main node gives this iPad its machine element, its world is device kLocalDevice and makes nothing.
std::unique_ptr<dv::World> fresh_world() { return dv::World::create(dv::kLocalDevice); }

// The clock of UIKit's touch timestamps: time since boot, not counting sleep.
uint64_t uptime_ns() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

// Pencil double-tap and squeeze have a position only when the iPad reported the Pencil's hover position.
bool has_position(const dv::input::Input& in) {
    bool pencil_gesture = in.kind == dv::input::Kind::PencilTap || in.kind == dv::input::Kind::PencilSqueeze;
    return !pencil_gesture || (in.flags & dv::input::kPositioned);
}

} // namespace

void log_to_system(const std::string& message) { os_log_error(OS_LOG_DEFAULT, "DaVinci: %{public}s", message.c_str()); }

BoardSession::BoardSession(Launch launch, Settings settings) : launch_(std::move(launch)), settings_(std::move(settings)), opened_ns_(uptime_ns()) {
    const size_t hash = launch_.main_node.find('#');
    address_ = launch_.main_node.substr(0, hash);
    if (hash != std::string::npos) main_key_ = launch_.main_node.substr(hash + 1);
    if (!write_identity(launch_.key, launch_.identity_dir, identity_)) identity_error_ = "this iPad's key cannot be written to " + launch_.identity_dir;
    board_id_ = last_board(launch_.boards);
    open();
}

BoardSession::~BoardSession() { close(); }

void BoardSession::open() {
    open_world();
    open_link();
    library_ = std::make_unique<dv::board::Library>(*world_);
    library_->open();
    open_saver();
    if (renderer_) renderer_->show(*world_, library_->order());
}

void BoardSession::close() {
    suspend();
    if (renderer_) renderer_->leave();
    router_.reset();
    holds_.reset();
    library_.reset();
    world_.reset();
    parts_ = {};
    parts_made_ = false;
}

void BoardSession::open_board(uint64_t id) {
    close();
    board_id_ = id;
    open();
    if (!remember_board(launch_.boards, id)) settings_.report("board: " + last_file(launch_.boards) + " cannot be written; the next launch may open another board");
}

std::string BoardSession::folder() const { return launch_.boards + "/" + hex_of(board_id_); }

// The saved copy if it reads back; without it the iPad joins from the main node's copy, and the session file keeps what was not sent.
std::unique_ptr<dv::World> BoardSession::saved_world() {
    std::error_code ignored;
    const std::string saved = world_dir(folder());
    std::filesystem::create_directories(folder(), ignored);
    dv::save::Loaded loaded = dv::save::load(saved, fresh_world);
    if (!loaded.error.empty()) {
        settings_.report("board: the saved copy in " + saved + " cannot be read (" + loaded.error + "); joining afresh");
        std::filesystem::remove_all(saved, ignored);
    }
    if (!loaded.warning.empty()) settings_.report("board: " + loaded.warning);
    return std::move(loaded.world);
}

void BoardSession::open_world() {
    if (board_id_) world_ = saved_world();
    if (!world_) world_ = fresh_world();
    world_->on_error = settings_.report;
    if (board_id_) world_->payloads().backing = dv::save::payload_reader(world_dir(folder()));
    dv::register_framework(*world_);
}

// The stack only dials out; sync must exist before the library opens, so the library leaves the board's elements to the main node.
void BoardSession::open_link() {
    dv::net::QuicConfig quic;
    quic.limits = dv::net::default_limits();
    quic.identity = identity_;
    quic.accept_peer = dv::net::Network::peer_hook(false);
    if (settings_.tune) settings_.tune(quic);
    stack_ = std::make_unique<dv::net::QuicStack>(std::move(quic));
    dv::net::NetworkConfig network;
    network.kind = dv::MachineKind::IPad;
    network.main_endpoint = address_ + "#" + main_key_;
    network_ = std::make_unique<dv::net::Network>(*world_, *stack_, std::move(network));
    dv::sync::SyncConfig sync;
    sync.board = board_id_;
    if (board_id_) sync.session_file = session_file(folder());
    sync.timing = settings_.timing;
    sync_ = std::make_unique<dv::sync::TreeSync>(*world_, *network_, std::move(sync));
}

void BoardSession::close_link() {
    sync_.reset();
    network_.reset();
    stack_.reset();
}

// A world saved before its board is known would be taken by any board, so there is no saver until then.
void BoardSession::open_saver() {
    if (board_id_) saver_ = std::make_unique<dv::save::Saver>(*world_, world_dir(folder()), board_id_, settings_.save);
}

// Closing the saver records a clean stop: iOS usually ends a suspended app without warning.
void BoardSession::suspend() {
    if (suspended()) return;
    close_link();
    saver_.reset();
}

// Sync's end-of-step hook comes before the saver's, so the session file covers a step before the save does.
void BoardSession::resume() {
    if (!suspended()) return;
    open_link();
    open_saver();
}

void BoardSession::set_address(const std::string& address) {
    if (address == address_) return;
    address_ = address;
    if (suspended()) return;
    suspend();
    resume();
}

void BoardSession::step() {
    if (suspended()) return;
    tend_parts();
    if (router_) router_->tick(uptime_ns() - opened_ns_);
    world_->step();
    if (const uint64_t open_there = board_id_ ? sync_->other_board() : sync_->board()) open_board(open_there);
    report_problem();
}

bool BoardSession::open_renderer(std::string* error) {
    if (!renderer_ && (renderer_ = BoardRenderer::open(error))) renderer_->show(*world_, library_->order());
    return renderer_ != nullptr;
}

std::string BoardSession::problem() const {
    if (suspended()) return {};
    if (!identity_error_.empty()) return identity_error_;
    if (!network_->error().empty()) return network_->error();
    if (joined()) return {};
    const auto link = stack_->link_stats(network_->main_link());
    if (!link || link->last_failure.empty()) return {};
    return "cannot reach the main node at " + address_ + " over UDP: " + link->last_failure + "; still trying";
}

// Said once until the iPad joins again, however often the stack retries.
void BoardSession::report_problem() {
    if (joined()) problem_reported_ = false;
    if (problem_reported_) return;
    const std::string why = problem();
    if (why.empty()) return;
    settings_.report("network: " + why);
    problem_reported_ = true;
}

dv::Id BoardSession::machine() const {
    const dv::Id own(world_->device(), 1);
    return world_->device() != dv::kLocalDevice && world_->alive(own) ? own : dv::Id{};
}

// The parts are found in this iPad's tree; what a new iPad lacks is made once its tree holds the main node's copy.
void BoardSession::tend_parts() {
    const dv::Id own = machine();
    if (!own) return;
    const auto here = [&](dv::Id part) { return part && world_->alive(part); };
    const bool complete = here(parts_.touch) && here(parts_.pencil) && here(parts_.screen) && here(parts_.view);
    if (complete && parts_made_) return;
    parts_ = find_parts(own);
    if (joined() && !parts_made_) {
        make_missing(own, parts_);
        parts_made_ = true;
    }
    open_router();
    write_screen();
    write_tool();
}

BoardSession::Parts BoardSession::find_parts(dv::Id machine) const {
    Parts found;
    for (dv::Handle kid : world_->kids(machine)) {
        if (world_->has<dv::InputSource>(kid)) {
            const auto category = dv::input::source_category(*world_, kid.id);
            if (category == dv::input::Source::Finger) found.touch = kid.id;
            if (category == dv::input::Source::Pencil) found.pencil = kid.id;
        }
        if (world_->has<dv::OutputPort>(kid) && world_->has<dv::Screen>(kid)) {
            found.screen = kid.id;
            const dv::ScreenView* shows = world_->get<dv::ScreenView>(kid);
            if (shows && world_->alive(shows->view)) found.view = shows->view;
        }
    }
    return found;
}

void BoardSession::make_missing(dv::Id machine, Parts& parts) {
    if (!parts.view) {
        parts.view = world_->create(machine);
        world_->set(parts.view, dv::ViewState{});
        if (parts.screen) world_->set(parts.screen, dv::ScreenView{parts.view});
    }
    if (!parts.screen) {
        parts.screen = world_->create(machine);
        world_->add<dv::OutputPort>(parts.screen);
        world_->set(parts.screen, screen_);
        world_->set(parts.screen, dv::ScreenView{parts.view});
    }
    if (!parts.touch) parts.touch = make_source(machine, dv::input::Source::Finger);
    if (!parts.pencil) parts.pencil = make_source(machine, dv::input::Source::Pencil);
}

dv::Id BoardSession::make_source(dv::Id machine, dv::input::Source category) {
    const dv::Id part = world_->create(machine);
    world_->add<dv::InputSource>(part);
    world_->set(part, dv::InputCategory{category});
    world_->set(part, dv::InputBinding{{}, dv::InputBindingTarget::UnderPointer});
    return part;
}

// Input routes on this iPad once its view is here: the library's recognizers (navigation, manipulation, erasers, gestures) and ink's.
void BoardSession::open_router() {
    if (router_ && router_->viewer() == parts_.view) return;
    router_.reset();
    if (!parts_.view) return;
    holds_ = std::make_unique<dv::input::LocalHolds>(*world_);
    router_ = std::make_unique<dv::input::Router>(*world_, library_->picking(), parts_.view, settings_.input);
    dv::input::install(*router_, *holds_, settings_.interact);
    dv::ink_input::install(*router_, *holds_, settings_.ink);
}

void BoardSession::feed(dv::input::Input in, dv::input::Source category) {
    if (!router_ || suspended()) return;
    in.source = category == dv::input::Source::Pencil ? parts_.pencil : parts_.touch;
    const dv::ViewState* view = world_->get<dv::ViewState>(parts_.view);
    const dv::Screen* screen = dv::input::screen_for_view(*world_, parts_.view);
    if (view && screen && has_position(in)) in.at = dv::input::board_point(*view, *screen, in.screen);
    router_->feed(in);
}

void BoardSession::frame_shown() {
    if (!router_) return;
    const dv::ViewState* view = world_->get<dv::ViewState>(parts_.view);
    router_->on_screen(world_->board_step(), view ? view->zoom : 1);
}

void BoardSession::set_screen(dv::Vec2 points, float scale, float refresh_hz) {
    screen_.size = points;
    screen_.scale = scale;
    screen_.refresh_hz = refresh_hz;
    write_screen();
}

void BoardSession::write_screen() {
    if (!parts_.screen || !world_->alive(parts_.screen) || screen_.size.x <= 0 || screen_.size.y <= 0) return;
    put(parts_.screen, screen_);
}

void BoardSession::use_tool(const Tool& tool) {
    tool_ = tool;
    write_tool();
}

void BoardSession::write_tool() {
    if (!tool_ || !parts_.view || !world_->alive(parts_.view)) return;
    std::visit([&](const auto& tool) {
        dv::Id element;
        for (dv::Handle kid : world_->kids(parts_.view))
            if (world_->has<std::decay_t<decltype(tool)>>(kid)) element = kid.id;
        if (!element) element = world_->create(parts_.view);
        put(element, tool);
        put(parts_.view, dv::input::ActiveTool{element});
    }, *tool_);
}

// Written only when it differs, so what stays the same is not sent again.
template <class T> void BoardSession::put(dv::Id element, const T& value) {
    const T* had = world_->get<T>(element);
    if (!had || std::memcmp(had, &value, sizeof(value)) != 0) world_->set(element, value);
}

dv::render::ViewParams BoardSession::view() const {
    const dv::ViewState* view = parts_.view && world_->alive(parts_.view) ? world_->get<dv::ViewState>(parts_.view) : nullptr;
    return dv::render::view_of(view ? *view : dv::ViewState{}, screen_);
}

void BoardSession::set_input_settings(const dv::input::RouterSettings& s) {
    settings_.input = s;
    if (router_) router_->set_settings(s);
}

uint64_t BoardSession::input_time(double uptime_seconds) const {
    auto ns = uint64_t(uptime_seconds * 1e9);
    return ns > opened_ns_ ? ns - opened_ns_ : 0;
}

} // namespace dvb
