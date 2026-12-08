#include "DaVinciBridge.hpp"

#include "board_session.hpp"

namespace dvb {

Board* Board::open(uint64_t deviceKey, const char* folder) {
    return new Board(new BoardSession(deviceKey, folder, BoardSession::Settings{}));
}

Board::~Board() { delete session_; }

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

} // namespace dvb

void dvbRetain(dvb::Board* board) { board->refs_.fetch_add(1, std::memory_order_relaxed); }

void dvbRelease(dvb::Board* board) {
    if (board->refs_.fetch_sub(1, std::memory_order_acq_rel) == 1) delete board;
}
