#pragma once
#include <atomic>
#include <cstdint>
#include <string>
#include <swift/bridging>

namespace dvb {
class Board;
class BoardSession;
} // namespace dvb

void dvbRetain(dvb::Board* board);
void dvbRelease(dvb::Board* board);

namespace dvb {

// A new private key for this iPad as PEM text; empty when it cannot be made.
std::string makeKey();
// The key's hash, the name the main node knows this iPad by; empty when the text holds no key.
std::string keyHash(const std::string& pem);

// Names are lower camel case so Swift sees the same names whichever way it imports them.
enum class InputKind : uint8_t { pointer, settle, pencilTap, pencilSqueeze };
enum class InputSource : uint8_t { finger, pencil };
enum class InputPhase : uint8_t { down, move, up, cancel, hover, hoverEnd };

// One input sample as UIKit reports it: screen points, and the uptime clock of UIKit's events in seconds.
struct InputSample {
    InputKind kind = InputKind::pointer;
    InputSource source = InputSource::finger;
    InputPhase phase = InputPhase::down;
    bool predicted = false;
    bool estimated = false;
    // Pencil double-tap and squeeze: x and y hold the Pencil's hover position.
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

// A pen of the core's ink: colour in sRGB with its opacity, thinning by pressure.
struct Pen {
    float size = 0, thinning = 0;
    float red = 0, green = 0, blue = 0, opacity = 0;
};

// A display texture (an id<MTLTexture>) in the working format and its size in pixels; none when the display has none to give.
struct Frame {
    void* texture = nullptr;
    uint32_t width = 0, height = 0;
};

// The board the app shows; Swift holds it by reference count. Every call is made on the thread that steps it.
class Board {
public:
    // Starts at the cluster's list; no board is opened until one is selected.
    static Board* open(const char* key, uint32_t launch, const char* identityDir, const char* mainNode, const char* code) SWIFT_RETURNS_RETAINED;

    // One step, drawing nothing.
    void step();
    // One step, whose last system, dv.render, draws into the frame it asks for; true when it did, else renderProblem() may say why.
    bool step([[clang::noescape]] Frame (^nextFrame)());
    // The app is left: what is changed from now on doesn't keep it from being suspended.
    void leave();
    // Before the app may be suspended: closes the connection; the board and its unsent changes stay in memory.
    void suspend();
    void resume();
    bool suspended() const;
    // The main node has saved every change this iPad made before the app was left, or is not reached.
    bool readyToSuspend() const;
    // Unlike suspension, switching clusters must not discard unsent changes while offline.
    bool readyToSwitchCluster() const;
    // The link is up and this iPad's tree holds the main node's copy.
    bool joined() const;
    bool selecting() const;
    // The main node answers, though the board may still load.
    bool reached() const;
    // This iPad has got the board; it keeps it when the link drops.
    bool hasBoard() const;
    void listBoards();
    void makeBoard();
    void openBoard(uint64_t id);
    uint64_t boardCount() const;
    uint64_t boardId(uint64_t index) const;
    std::string boardName(uint64_t index) const;
    bool clusterConnected() const;
    uint64_t machineCount() const;
    std::string machineKey(uint64_t index) const;
    std::string machineName(uint64_t index) const;
    uint8_t machineKind(uint64_t index) const;
    bool machineMain(uint64_t index) const;
    bool machineConnected(uint64_t index) const;
    int64_t machineSince(uint64_t index) const;
    uint64_t machineBoardCount(uint64_t index) const;
    uint64_t machineBoard(uint64_t index, uint64_t board) const;
    // Why the main node is not reached or can't open the board; empty while joined or before the first attempt ends.
    std::string problem() const;
    // The main node turned this iPad away: it isn't paired, or no longer is.
    bool notPaired() const;
    // Where the main node is dialed first, "host:port", and a new place to find the same main node.
    std::string address() const;
    void setAddress(const char* address);
    // The cluster as it named itself last, "host:port,host:port#key", for the next launch to open; empty until it has.
    std::string cluster() const;
    // Shows the main node the code of its new pairing link; an iPad it lets in without one doesn't use it up.
    void pair(const char* code);
    uint16_t device() const;
    uint64_t entityCount() const;
    // The latest main-node step this iPad applied.
    uint64_t boardStep() const;
    float stepsPerSecond() const;

    void feed(const InputSample& sample);
    // After a frame is presented: input from now on carries the board step it showed.
    void frameShown();
    // The view's size in points, its pixels per point and the display's frames per second.
    void setScreen(float width, float height, float scale, float refresh);
    // The person's system setting that only Apple Pencil draws.
    void setPencilOnlyDraws(bool on);

    // The Pencil's tool from now on: a pen of the core's ink (colour in sRGB, thinning by pressure), an eraser of whole
    // entities, one that cuts strokes within a radius in points, or the lasso.
    void usePen(float size, float thinning, float red, float green, float blue, float opacity);
    void useEntityEraser();
    void useStrokeEraser(float radius);
    void useLasso();
    // The pen in use as the core has it; its size is 0 while another tool is.
    Pen pen() const;

    // Opens the GPU for drawing; false, with renderProblem() saying why, when it cannot.
    bool openRenderer();
    // The id<MTLDevice> the board draws with, for the display layer; null until openRenderer succeeds.
    void* gpu() const SWIFT_RETURNS_INDEPENDENT_VALUE;
    // Why drawing could not open, the last frame failed, or the first entity it refused; empty when none, or while that is only being read, decoded or compiled.
    std::string renderProblem() const;

private:
    explicit Board(BoardSession* session) : session_(session) {}
    ~Board();

    BoardSession* session_;
    std::string problem_;
    std::atomic<uint32_t> refs_{1};

    friend void ::dvbRetain(Board*);
    friend void ::dvbRelease(Board*);
} SWIFT_SHARED_REFERENCE(dvbRetain, dvbRelease);

} // namespace dvb
