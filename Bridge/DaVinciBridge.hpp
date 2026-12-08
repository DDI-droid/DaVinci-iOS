#pragma once
#include <atomic>
#include <cstdint>
#include <swift/bridging>

namespace dvb {
class Board;
class BoardSession;
} // namespace dvb

void dvbRetain(dvb::Board* board);
void dvbRelease(dvb::Board* board);

namespace dvb {

// The board the app shows; Swift holds it by reference count. Every call is made on the thread that steps it.
class Board {
public:
    // deviceKey is this iPad's lasting id; folder holds the board's saved world and session file.
    static Board* open(uint64_t deviceKey, const char* folder) SWIFT_RETURNS_RETAINED;

    // Where the node listens; an empty host keeps the board offline.
    void setNode(const char* host, uint16_t port);
    void step();
    // Before the app may be suspended: stop dialing, close the link, make everything durable.
    void suspend();
    void resume();
    bool suspended() const;
    // The node holds every change this iPad made, on disk.
    bool drained() const;
    bool online() const;
    bool joined() const;
    uint16_t device() const;
    uint64_t elementCount() const;
    // The latest board step this iPad applied.
    uint64_t boardStep() const;
    float stepsPerSecond() const;

private:
    explicit Board(BoardSession* session) : session_(session) {}
    ~Board();

    BoardSession* session_;
    std::atomic<uint32_t> refs_{1};

    friend void ::dvbRetain(Board*);
    friend void ::dvbRelease(Board*);
} SWIFT_SHARED_REFERENCE(dvbRetain, dvbRelease);

} // namespace dvb
