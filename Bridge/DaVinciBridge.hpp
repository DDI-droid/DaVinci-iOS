#pragma once
#include <atomic>
#include <cstdint>
#include <string>
#include <swift/bridging>

namespace dvb {
class Board;
class BoardSession;
class BoardRenderer;
} // namespace dvb

void dvbRetain(dvb::Board* board);
void dvbRelease(dvb::Board* board);

namespace dvb {

// Names are lower camel case so Swift sees the same names whichever way it imports them.
enum class InputKind : uint8_t { pointer, settle, pencilTap, pencilSqueeze };
enum class InputSource : uint8_t { finger, pencil, mouse };
enum class InputPhase : uint8_t { down, move, up, cancel, hover, hoverEnd };

// One input sample as UIKit reports it: screen points, and the uptime clock of UIKit's events in seconds.
struct InputSample {
    InputKind kind = InputKind::pointer;
    InputSource source = InputSource::finger;
    InputPhase phase = InputPhase::down;
    bool predicted = false;
    bool estimated = false;
    // Pencil double-tap and squeeze: x and y hold the Pencil's hover position (iPadOS 17.5 and later).
    bool positioned = false;
    // A number per contact, never reused in this launch.
    uint32_t pointer = 0;
    // UIKit's estimation update index: on a sample with estimated values, and on the Settle that ends them.
    uint64_t estimation = 0;
    double time = 0;
    float x = 0, y = 0;
    // Normalised 0 to 1; -1 where the source reports none.
    float pressure = -1;
    float altitude = 0, azimuth = 0, roll = 0;
};

// The board the app shows; Swift holds it by reference count. Every call is made on the thread that steps it.
class Board {
public:
    // deviceKey is this iPad's lasting id and launch this launch's number; folder holds the board's saved world and
    // session file.
    static Board* open(uint64_t deviceKey, uint32_t launch, const char* folder) SWIFT_RETURNS_RETAINED;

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

    void feed(const InputSample& sample);
    // After a frame is presented: input from now on carries the board step it showed.
    void frameShown();
    // The view's size in points and its pixels per point.
    void setScreen(float width, float height, float scale);
    // The person's system setting that only Apple Pencil draws.
    void setPencilOnlyDraws(bool on);

    // Opens drawing with the library's shader files in shaderDir; false, with renderProblem() saying why, when it cannot.
    bool openRenderer(const char* shaderDir);
    // The id<MTLDevice> the board draws with, for the display layer; null until openRenderer succeeds.
    void* gpu() const;
    // Draws the board as this iPad's view shows it into a display texture (an id<MTLTexture>) of width x height pixels
    // in the working format; false, with renderProblem() saying why, when the device failed the frame.
    bool draw(void* texture, uint32_t width, uint32_t height);
    // Why drawing could not open, the last frame failed, or the first element it refused; empty when none.
    const char* renderProblem() const;

private:
    explicit Board(BoardSession* session) : session_(session) {}
    ~Board();

    BoardSession* session_;
    BoardRenderer* renderer_ = nullptr;
    std::string problem_;
    std::atomic<uint32_t> refs_{1};

    friend void ::dvbRetain(Board*);
    friend void ::dvbRelease(Board*);
} SWIFT_SHARED_REFERENCE(dvbRetain, dvbRelease);

} // namespace dvb
