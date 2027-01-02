#include "DaVinciBridge.hpp"

#include <algorithm>

#include "board_session.hpp"
#include "network_setup.hpp"

namespace dvb {

namespace {

dv::input::Kind kind_of(InputKind k) {
    switch (k) {
    case InputKind::pointer: return dv::input::Kind::Pointer;
    case InputKind::settle: return dv::input::Kind::Settle;
    case InputKind::pencilTap: return dv::input::Kind::PencilTap;
    case InputKind::pencilSqueeze: return dv::input::Kind::PencilSqueeze;
    }
    return dv::input::Kind::Pointer;
}

dv::input::Source source_of(InputSource s) {
    switch (s) {
    case InputSource::finger: return dv::input::Source::Finger;
    case InputSource::pencil: return dv::input::Source::Pencil;
    }
    return dv::input::Source::Finger;
}

dv::input::Phase phase_of(InputPhase p) {
    switch (p) {
    case InputPhase::down: return dv::input::Phase::Down;
    case InputPhase::move: return dv::input::Phase::Move;
    case InputPhase::up: return dv::input::Phase::Up;
    case InputPhase::cancel: return dv::input::Phase::Cancel;
    case InputPhase::hover: return dv::input::Phase::Hover;
    case InputPhase::hoverEnd: return dv::input::Phase::HoverEnd;
    }
    return dv::input::Phase::Cancel;
}

uint8_t flags_of(const InputSample& s) {
    return uint8_t((s.predicted ? dv::input::kPredicted : 0) | (s.estimated ? dv::input::kEstimated : 0) | (s.positioned ? dv::input::kPositioned : 0));
}

// What shows soon by itself, once it is read, decoded or compiled, is no problem.
std::string problem_of(const dv::render::RenderResult& drawn) {
    if (!drawn.failed.empty()) return drawn.failed;
    const auto refused = std::find_if(drawn.refused.begin(), drawn.refused.end(), [](const dv::render::Refusal& r) { return !r.loading; });
    return refused == drawn.refused.end() ? std::string() : refused->reason;
}

} // namespace

std::string makeKey() { return make_key(); }

std::string keyHash(const std::string& pem) { return key_hash(pem); }

Board* Board::open(const char* key, uint32_t launch, const char* identityDir, const char* mainNode, const char* code) {
    return new Board(new BoardSession(Launch{key, identityDir, mainNode, launch, code}, BoardSession::Settings{}));
}

Board::~Board() { delete session_; }

void Board::step() { session_->step(); }

bool Board::step([[clang::noescape]] Frame (^nextFrame)()) {
    const auto drawn = session_->step([nextFrame] {
        const Frame frame = nextFrame();
        return BoardRenderer::Frame{frame.texture, frame.width, frame.height};
    });
    if (!drawn) return false;
    problem_ = problem_of(*drawn);
    return drawn->failed.empty();
}

void Board::leave() { session_->leave(); }

void Board::suspend() { session_->suspend(); }

void Board::resume() { session_->resume(); }

bool Board::suspended() const { return session_->suspended(); }

bool Board::readyToSuspend() const { return session_->ready_to_suspend(); }

bool Board::readyToSwitchCluster() const { return session_->ready_to_switch_cluster(); }

bool Board::joined() const { return session_->joined(); }
bool Board::selecting() const { return session_->selecting(); }

bool Board::reached() const { return session_->reached(); }

bool Board::hasBoard() const { return session_->board_id() != 0; }

void Board::listBoards() { session_->list_boards(); }

void Board::makeBoard() { session_->make_board(); }

void Board::openBoard(uint64_t id) { session_->open_board(id); }

uint64_t Board::boardCount() const { return session_->boards().size(); }

uint64_t Board::boardId(uint64_t index) const { return index < session_->boards().size() ? session_->boards()[index].id : 0; }

std::string Board::boardName(uint64_t index) const { return index < session_->boards().size() ? session_->boards()[index].name : std::string(); }
bool Board::clusterConnected() const { return session_->cluster_connected(); }
uint64_t Board::machineCount() const { return session_->machines().size(); }
std::string Board::machineKey(uint64_t i) const { return i < machineCount() ? session_->machines()[i].key : std::string(); }
std::string Board::machineName(uint64_t i) const { return i < machineCount() ? session_->machines()[i].name : std::string(); }
uint8_t Board::machineKind(uint64_t i) const { return i < machineCount() ? uint8_t(session_->machines()[i].kind) : 0; }
bool Board::machineMain(uint64_t i) const { return i < machineCount() && session_->machines()[i].main; }
bool Board::machineConnected(uint64_t i) const { return i < machineCount() && session_->machines()[i].connected; }
int64_t Board::machineSince(uint64_t i) const { return i < machineCount() ? session_->machines()[i].since_ms : 0; }
uint64_t Board::machineBoardCount(uint64_t i) const { return i < machineCount() ? session_->machines()[i].boards.size() : 0; }
uint64_t Board::machineBoard(uint64_t i, uint64_t board) const {
    return i < machineCount() && board < session_->machines()[i].boards.size() ? session_->machines()[i].boards[board] : 0;
}

std::string Board::problem() const { return session_->problem(); }

bool Board::notPaired() const { return session_->not_paired(); }

std::string Board::address() const { return session_->address(); }

void Board::setAddress(const char* address) { session_->set_address(address); }

std::string Board::cluster() const { return session_->cluster(); }

void Board::pair(const char* code) { session_->pair(code); }

uint16_t Board::device() const { return session_->world().device(); }

uint64_t Board::entityCount() const { return session_->world().store().live_entities(); }

uint64_t Board::boardStep() const { return session_->world().board_step(); }

float Board::stepsPerSecond() const { return dv::steps_per_second(session_->world()); }

void Board::feed(const InputSample& sample) {
    dv::input::Input in;
    in.kind = kind_of(sample.kind);
    in.phase = phase_of(sample.phase);
    in.flags = flags_of(sample);
    in.pointer = session_->pointer(sample.pointer);
    in.of = sample.estimation;
    in.time_ns = session_->input_time(sample.time);
    in.screen = {sample.x, sample.y};
    in.pressure = sample.pressure;
    in.altitude = sample.altitude;
    in.azimuth = sample.azimuth;
    in.roll = sample.roll;
    session_->feed(in, source_of(sample.source));
}

void Board::frameShown() { session_->frame_shown(); }

void Board::setScreen(float width, float height, float scale, float refresh) { session_->set_screen({width, height}, scale, refresh); }

void Board::setPencilOnlyDraws(bool on) {
    dv::input::RouterSettings s = session_->input_settings();
    s.pencil_only_draws = on;
    session_->set_input_settings(s);
}

void Board::usePen(float size, float thinning, float red, float green, float blue, float opacity) {
    dv::ink::Brush brush;
    brush.size = size;
    brush.thinning = thinning;
    brush.color = {red, green, blue, opacity};
    session_->use_tool(dv::ink_input::InkTool{brush});
}

void Board::useEntityEraser() { session_->use_tool(dv::input::ObjectEraser{}); }

void Board::useStrokeEraser(float radius) {
    dv::ink_input::PartialEraser eraser;
    if (radius > 0) eraser.radius = radius;
    session_->use_tool(eraser);
}

void Board::useLasso() { session_->use_tool(dv::input::Lasso{}); }

Pen Board::pen() const {
    const auto& tool = session_->tool();
    const auto* ink = tool ? std::get_if<dv::ink_input::InkTool>(&*tool) : nullptr;
    if (!ink) return {};
    const dv::ink::Brush& brush = ink->brush;
    return {brush.size, brush.thinning, brush.color.x, brush.color.y, brush.color.z, brush.color.w};
}

bool Board::openRenderer() { return session_->open_renderer(&problem_); }

void* Board::gpu() const {
    BoardRenderer* renderer = session_->renderer();
    return renderer ? renderer->device().native_device() : nullptr;
}

std::string Board::renderProblem() const { return problem_; }

} // namespace dvb

void dvbRetain(dvb::Board* board) { board->refs_.fetch_add(1, std::memory_order_relaxed); }

void dvbRelease(dvb::Board* board) {
    if (board->refs_.fetch_sub(1, std::memory_order_acq_rel) == 1) delete board;
}
