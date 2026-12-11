#include "DaVinciBridge.hpp"

#include "board_renderer.hpp"
#include "board_session.hpp"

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
    case InputSource::mouse: return dv::input::Source::Mouse;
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

} // namespace

Board* Board::open(uint64_t deviceKey, uint32_t launch, const char* folder) {
    return new Board(new BoardSession(deviceKey, launch, folder, BoardSession::Settings{}));
}

Board::~Board() {
    delete renderer_;
    delete session_;
}

void Board::setNode(const char* host, uint16_t port) { session_->set_node(NodeAddress{host, port}); }

void Board::step() { session_->step(); }

void Board::suspend() { session_->suspend(); }

void Board::resume() { session_->resume(); }

bool Board::suspended() const { return session_->suspended(); }

bool Board::drained() const { return session_->drained(); }

bool Board::online() const { return session_->client().online(); }

bool Board::joined() const { return session_->client().joined(); }

uint16_t Board::device() const { return session_->client().device(); }

uint64_t Board::elementCount() const { return session_->world().store().index.live; }

uint64_t Board::boardStep() const { return session_->world().board_step(); }

float Board::stepsPerSecond() const { return dv::steps_per_second(session_->world()); }

void Board::feed(const InputSample& sample) {
    dv::input::Input in;
    in.kind = kind_of(sample.kind);
    in.source = source_of(sample.source);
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
    session_->feed(in);
}

void Board::frameShown() { session_->frame_shown(); }

void Board::setScreen(float width, float height, float scale) { session_->set_screen({width, height}, scale); }

void Board::setPencilOnlyDraws(bool on) {
    dv::input::RouterSettings s = session_->input_settings();
    s.pencil_only_draws = on;
    session_->set_input_settings(s);
}

bool Board::openRenderer(const char* shaderDir) {
    if (renderer_) return true;
    std::unique_ptr<BoardRenderer> opened = BoardRenderer::open(session_->world(), session_->library().order(), shaderDir, &problem_);
    renderer_ = opened.release();
    return renderer_ != nullptr;
}

void* Board::gpu() const { return renderer_ ? renderer_->device().native_device() : nullptr; }

bool Board::draw(void* texture, uint32_t width, uint32_t height) {
    if (!renderer_) return false;
    dv::render::RenderResult r = renderer_->draw(session_->view(), texture, width, height);
    problem_ = !r.failed.empty() ? r.failed : !r.refused.empty() ? r.refused.front().reason : std::string();
    return r.failed.empty();
}

const char* Board::renderProblem() const { return problem_.c_str(); }

} // namespace dvb

void dvbRetain(dvb::Board* board) { board->refs_.fetch_add(1, std::memory_order_relaxed); }

void dvbRelease(dvb::Board* board) {
    if (board->refs_.fetch_sub(1, std::memory_order_acq_rel) == 1) delete board;
}
