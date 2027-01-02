#include "board_session.hpp"

#include <os/log.h>
#include <time.h>

#include <algorithm>
#include <cstring>
#include <type_traits>
#include <utility>

#include "davinci/ipad_code/ipad_code.hpp"
#include "davinci/lib/voice.hpp"
#include "davinci/payloads.hpp"
#include "davinci/net/limits.hpp"
#include "network_setup.hpp"

namespace dvb {

namespace {

// A main node that is off, a network that blocks UDP and a home without a way in look the same from here.
constexpr const char* kOutOfReach = "The cluster can't be reached from here.";

// iPadOS tells an app nothing when its person refused it the local network: the main node just never answers.
constexpr const char* kLocalNetwork = "If it is running, allow DaVinci in Settings › Privacy & Security › Local Network.";

// The first board of a cluster, as Freeform names one that has no name yet.
constexpr const char* kUnnamed = "Untitled";

// How long after the main node said that it can't open the board the iPad asks again.
constexpr uint64_t kAskAgainNs = 5'000'000'000;

constexpr const char* kNotPaired = "not paired · run davinci-node pair on the main node, then scan its QR code";

// The clock of UIKit's touch timestamps: time since boot, not counting sleep.
uint64_t uptime_ns() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

// Pencil double-tap and squeeze have a position only when the iPad reported the Pencil's hover position.
bool has_position(const dv::input::Input& in) {
    bool pencil_gesture = in.kind == dv::input::Kind::PencilTap || in.kind == dv::input::Kind::PencilSqueeze;
    return !pencil_gesture || (in.flags & dv::input::kPositioned);
}

std::string cannot_reach(const std::string& address, const std::string& why) {
    return why.empty() ? std::string() : "cannot reach the main node at " + address + " over UDP: " + why + "; still trying";
}

std::string first_address(const std::string& endpoint) { return endpoint.substr(0, endpoint.find_first_of(",#")); }

} // namespace

void log_to_system(const std::string& message) { os_log_error(OS_LOG_DEFAULT, "DaVinci: %{public}s", message.c_str()); }

BoardSession::BoardSession(Launch launch, Settings settings) : launch_(std::move(launch)), settings_(std::move(settings)), opened_ns_(uptime_ns()) {
    address_ = first_address(launch_.main_node);
    main_key_ = launch_.main_node.substr(launch_.main_node.find('#') + 1);
    // A pairing link names one address, the cluster itself all it has.
    been_there_ = dv::net::addresses_in(launch_.main_node).size() > 1;
    if (!write_identity(launch_.key, launch_.identity_dir, identity_)) identity_error_ = "this iPad's key cannot be written to " + launch_.identity_dir;
    reach_cluster(launch_.code);
    open();
}

BoardSession::~BoardSession() { close(); }

void BoardSession::reach_cluster(const std::string& code) {
    cluster_ = std::make_unique<dv::net::ClusterLink>(identity_, dv::MachineKind::IPad, cluster_ ? cluster_->cluster() : launch_.main_node, code);
    ask_cluster();
}

void BoardSession::ask_cluster() {
    answered_ = false;
    refused_.clear();
    if (opens_) cluster_->open(opens_);
    else cluster_->list();
}

void BoardSession::hear_cluster() {
    while (const auto answer = cluster_->poll()) {
        named_ = cluster_->cluster();
        address_ = first_address(named_);
        been_there_ = true;
        // One that nobody asked for says only where the cluster is reached now.
        if (!answer->number || (opens_ && answer->board != opens_)) continue;
        const std::string at = answer->port ? cluster_->board_endpoint(*answer) : std::string();
        answered_ = !at.empty() || !answer->why.empty();
        // Asked again, the main node first answers that the board loads, and the last reason stays.
        if (answered_) refused_ = answer->why;
        ask_again_ns_ = uptime_ns() + kAskAgainNs;
        if (!at.empty()) dial_board(at);
        else if (!opens_ && !answered_) open_last(answer->boards);
    }
}

void BoardSession::dial_board(const std::string& at) {
    board_at_ = at;
    network_->open_board_at(board_at_);
    if (!network_->not_paired()) return;
    // Let in again, it dials now rather than after the wait that follows a refusal.
    stack_->pause();
    stack_->unpause();
}

// Until a screen shows the cluster's boards and calls open_board: the one opened last, or a new one if there is none.
void BoardSession::open_last(const std::vector<dv::net::BoardInfo>& boards) {
    const auto last = std::max_element(boards.begin(), boards.end(), [](const auto& a, const auto& b) { return a.opened_ms < b.opened_ms; });
    if (last == boards.end()) cluster_->make(kUnnamed);
    else open_board(last->id);
}

void BoardSession::open_board(uint64_t board) {
    if (opens_ && opens_ != board) {
        board_at_.clear();
        close();
        open();
    }
    opens_ = board;
    ask_cluster();
}

// Once a connection is lost the board may listen elsewhere, or not at all.
void BoardSession::follow_connection() {
    const bool was = std::exchange(was_joined_, joined());
    if (was && !was_joined_) voice_output_.clear();
    if (answered_ && !was_joined_ && (was || !cluster_->connected())) ask_cluster();
}

// What kept the board from opening may be gone; the reason stays on the screen until there is another answer.
void BoardSession::ask_again() {
    if (joined() || !answered_ || refused_.empty() || step_ns_ < ask_again_ns_) return;
    const std::string why = refused_;
    ask_cluster();
    refused_ = why;
}

// Until the main node gives this iPad its machine entity, its world is device kLocalDevice and makes nothing.
void BoardSession::open() {
    world_ = dv::World::create(dv::kLocalDevice);
    world_->on_error = settings_.report;
    dv::register_framework(*world_);
    open_link();
    library_ = std::make_unique<dv::board::Library>(*world_);
    library_->open();
    open_voice();
    if (renderer_) show_board();
}

void BoardSession::close() {
    voice_output_.clear();
    surfaces_.reset();
    streams_.reset();
    wires_.reset();
    sync_.reset();
    network_.reset();
    stack_.reset();
    if (renderer_) renderer_->leave();
    router_.reset();
    holds_.reset();
    library_.reset();
    world_.reset();
    parts_ = {};
    parts_made_ = false;
}

dv::Id BoardSession::voice_agent() {
    if (!joined()) return {};
    const dv::Id own = machine();
    if (!own) return {};
    dv::Id agent;
    world_->query<const dv::SendTo<dv::voice::Speak>>().each([&](dv::Id id, const auto& wire) {
        if (wire.machine == own && world_->has<dv::SendTo<dv::voice::Words>>(id)) agent = id;
    });
    return agent;
}

void BoardSession::open_voice() {
    world_->on<dv::voice::Speak>("app.voice.speak", [this](dv::World& world, dv::Id id, const dv::voice::Speak& speak) {
        const auto* wire = world.get<dv::SendTo<dv::voice::Speak>>(id);
        if (!joined() || !wire || wire->machine != machine()) return;
        const auto* bytes = world.payloads().get(speak.text);
        if (!bytes) return;
        voice_output_.push_back({false, {speak.number, std::string(reinterpret_cast<const char*>(bytes->data()), bytes->size())}});
    });
    world_->on<dv::voice::Hush>("app.voice.hush", [this](dv::World& world, dv::Id id, const dv::voice::Hush&) {
        const auto* wire = world.get<dv::SendTo<dv::voice::Hush>>(id);
        if (joined() && wire && wire->machine == machine()) voice_output_.push_back({true, {}});
    });
}

void BoardSession::voice_words(const std::string& text, bool final, bool talking) {
    const dv::Id agent = voice_agent();
    if (!agent) return;
    const auto hash = world_->payloads().put(text.data(), text.size(), world_->step_number());
    world_->emit(agent, dv::voice::Words{hash, uint8_t(final), uint8_t(talking)});
}

void BoardSession::voice_spoken(uint64_t number, const std::string& text) {
    const dv::Id agent = voice_agent();
    if (!agent) return;
    const auto hash = world_->payloads().put(text.data(), text.size(), world_->step_number());
    world_->emit(agent, dv::voice::Spoken{number, hash});
}

BoardSession::VoiceSentence BoardSession::voice_speak() {
    if (!joined()) { voice_output_.clear(); return {}; }
    if (voice_output_.empty() || voice_output_.front().hush) return {};
    auto sentence = std::move(voice_output_.front().sentence);
    voice_output_.pop_front();
    return sentence;
}

bool BoardSession::voice_hush() {
    if (!joined()) { voice_output_.clear(); return false; }
    if (voice_output_.empty() || !voice_output_.front().hush) return false;
    voice_output_.pop_front();
    return true;
}

// The stack only dials out; sync must exist before the library opens, so the library leaves the board's entities to the main node.
void BoardSession::open_link() {
    dv::net::QuicConfig quic;
    quic.limits = dv::net::default_limits();
    quic.identity = identity_;
    quic.accept_peer = dv::net::Network::peer_hook(false);
    if (settings_.tune) settings_.tune(quic);
    stack_ = std::make_unique<dv::net::QuicStack>(std::move(quic));
    dv::net::NetworkConfig network;
    network.kind = dv::MachineKind::IPad;
    // Without an address it dials nothing yet.
    network.main_endpoint = board_at_.empty() ? "#" + main_key_ : board_at_;
    network_ = std::make_unique<dv::net::Network>(*world_, *stack_, std::move(network));
    dv::sync::SyncConfig sync;
    sync.timing = settings_.timing;
    sync.run_code = &dv::ipad_code::add;
    sync_ = std::make_unique<dv::sync::TreeSync>(*world_, *network_, std::move(sync));
    wires_ = std::make_unique<dv::wires::Wires>(*world_, *network_);
    streams_ = std::make_unique<dv::streams::Streams>(*world_, *network_);
}

// iOS may take a suspended app's sockets, so the stack gives them up first and opens new ones on return.
void BoardSession::suspend() {
    if (suspended_) return;
    voice_output_.clear();
    if (surfaces_) surfaces_->rest();
    cluster_->pause();
    stack_->pause();
    suspended_ = true;
}

void BoardSession::resume() {
    if (!suspended_) return;
    cluster_->unpause();
    stack_->unpause();
    world_->skip_time();
    left_at_.reset();
    suspended_ = false;
    if (answered_) ask_cluster();
}

void BoardSession::set_address(const std::string& address) {
    if (address == address_) return;
    address_ = address;
    named_.clear();
    cluster_->set_address(address);
}

void BoardSession::pair(const std::string& code) { reach_cluster(code); }

std::optional<dv::render::RenderResult> BoardSession::step(const NextFrame& next_frame) {
    if (suspended_) return {};
    hear_cluster();
    tend_parts();
    step_ns_ = uptime_ns();
    if (router_) router_->tick(step_ns_ - opened_ns_);
    next_frame_ = next_frame;
    world_->step();
    next_frame_ = {};
    // Its save is another one by now. A board met before the cluster has said where this one listens is another one at its old port.
    if (connected() && answered_ && refused_.empty() && sync_->other_board()) {
        close();
        open();
    }
    follow_connection();
    ask_again();
    report_problem();
    return std::exchange(drawn_, std::nullopt);
}

void BoardSession::show_board() {
    renderer_->show(*world_, library_->order(), library_->picking(), [this] { render(); });
    surfaces_ = std::make_unique<Surfaces>(*world_, *streams_, renderer_->device(), renderer_->scene(), settings_.around_decoder);
}

// What dv.render runs: the frame is asked for as late as this, when the step has sent its changes.
void BoardSession::render() {
    if (!next_frame_) return surfaces_->rest();
    const BoardRenderer::Frame frame = next_frame_();
    if (!frame.texture) return;
    surfaces_->update(view());
    drawn_ = renderer_->draw(view(), frame, double(step_ns_) * 1e-9);
}

bool BoardSession::open_renderer(std::string* error) {
    if (!renderer_ && (renderer_ = BoardRenderer::open(error))) show_board();
    return renderer_ != nullptr;
}

std::string BoardSession::problem() const {
    if (suspended_) return {};
    if (!identity_error_.empty()) return identity_error_;
    if (!network_->error().empty()) return network_->error();
    if (joined()) return {};
    if (not_paired()) return kNotPaired;
    if (!cluster_->connected()) return unreached();
    if (!refused_.empty()) return refused_;
    // Until the main node has answered, the board loads.
    if (!answered_) return {};
    const auto link = stack_->link_stats(network_->main_link());
    return link ? cannot_reach(first_address(board_at_), link->last_failure) : std::string();
}

// What answers but doesn't let the iPad in is named; while nothing answers it can't tell why.
std::string BoardSession::unreached() const {
    const std::string why = cluster_->problem();
    if (why.empty() || cluster_->heard()) return cannot_reach(address_, why);
    return been_there_ ? kOutOfReach : std::string(kOutOfReach) + "\n" + kLocalNetwork;
}

// Said once until the iPad joins again, however often the stack retries, and in the network's own words if it has any.
void BoardSession::report_problem() {
    if (joined()) problem_reported_ = false;
    if (problem_reported_) return;
    const std::string said = problem();
    if (said.empty()) return;
    const std::string why = cannot_reach(address_, cluster_->problem());
    settings_.report("network: " + (why.empty() ? said : why));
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
    router_->picture_step = [this](dv::Id id) {
        const dv::render::NodePicture* picture = renderer_ ? renderer_->scene().picture(id) : nullptr;
        return picture ? picture->step : 0;
    };
    dv::input::install(*router_, *holds_, settings_.interact);
    dv::ink_input::install(*router_, *holds_, settings_.ink);
}

void BoardSession::feed(dv::input::Input in, dv::input::Source category) {
    // iPadOS may end a touch after the app suspended the board; a recognizer that misses it takes no other touch.
    const bool ends = in.phase == dv::input::Phase::Up || in.phase == dv::input::Phase::Cancel;
    if (!router_ || (suspended_ && !ends)) return;
    in.source = category == dv::input::Source::Pencil ? parts_.pencil : parts_.touch;
    const dv::ViewState* view = world_->get<dv::ViewState>(parts_.view);
    const dv::Screen* screen = dv::input::screen_for_view(*world_, parts_.view);
    if (view && screen && has_position(in)) in.at = dv::input::board_point(*view, *screen, in.screen);
    router_->feed(in);
}

void BoardSession::frame_shown() {
    if (!router_) return;
    const dv::ViewState* view = world_->get<dv::ViewState>(parts_.view);
    router_->on_screen(renderer_ ? renderer_->shown_step() : world_->board_step(), view ? view->zoom : 1);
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
        using Kind = std::decay_t<decltype(tool)>;
        dv::Id entity;
        for (dv::Handle kid : world_->kids(parts_.view))
            if (world_->has<Kind>(kid)) entity = kid.id;
        // The palette has no settings for its lasso, so what code changed on this one stays.
        const bool as_it_is = entity && std::is_same_v<Kind, dv::input::Lasso>;
        if (!entity) entity = world_->create(parts_.view);
        if (!as_it_is) put(entity, tool);
        put(parts_.view, dv::input::ActiveTool{entity});
    }, *tool_);
}

// Written only when it differs, so what stays the same is not sent again.
template <class T> void BoardSession::put(dv::Id entity, const T& value) {
    const T* had = world_->get<T>(entity);
    if (!had || std::memcmp(had, &value, sizeof(value)) != 0) world_->set(entity, value);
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
