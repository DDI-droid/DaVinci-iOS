#include "session_scenarios.hpp"

#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <optional>
#include <thread>

#include "board_renderer.hpp"
#include "board_session.hpp"
#include "davinci/lib/board.hpp"
#include "davinci/lib/ink.hpp"
#include "davinci/lib/text.hpp"
#include "davinci/render/colour.hpp"
#include "davinci/sync_server.hpp"
#include "davinci/tcp.hpp"

namespace dvt {

using namespace std::chrono_literals;
using Clock = std::chrono::steady_clock;

bool Checks::expect(bool ok, const char* what, int line) {
    if (!ok) failures.push_back("line " + std::to_string(line) + ": " + what);
    return ok;
}

namespace {

constexpr const char* kLoopback = "127.0.0.1";
constexpr uint64_t kBoardId = 7;
constexpr uint64_t kKey = 0xD1;
constexpr uint64_t kOtherKey = 0xD2;
// Longest a scenario waits for something that should happen; retries are capped well below it.
constexpr auto kPatience = 20s;
constexpr auto kTick = 2ms;
constexpr double kQuickRetryCap = 1;
constexpr size_t kProbeBytes = 3 << 20;
constexpr dv::Vec2 kScreen{1000, 800};
constexpr float kScale = 2;
constexpr uint64_t kSampleGapNs = 4'000'000;

dv::sync::Timing timing() { return dv::sync::Timing{60, 2, 2}; }

dvb::BoardSession::Settings settings() {
    dvb::BoardSession::Settings s;
    s.timing = timing();
    s.link.retry_cap_s = kQuickRetryCap;
    s.report = [](const std::string& m) { std::fprintf(stderr, "session report: %s\n", m.c_str()); };
    return s;
}

dv::Placement at(double x) {
    dv::Placement p;
    p.pos.x = x;
    return p;
}

double x_of(dv::World& w, dv::Id id) {
    const dv::Placement* p = w.get<dv::Placement>(id);
    return p ? p->pos.x : -1;
}

// A folder of its own under the temporary directory, removed afterwards.
struct Folder {
    std::string path;
    Folder() {
        static std::atomic<uint32_t> made{0};
        auto stamp = std::to_string(Clock::now().time_since_epoch().count()) + "-" + std::to_string(made++);
        path = (std::filesystem::temp_directory_path() / ("dvt-board-" + stamp)).string();
    }
    ~Folder() {
        std::error_code ignored;
        std::filesystem::remove_all(path, ignored);
    }
};

// The node's end of a link, which the test can also close, as a dropped connection would.
class SharedLink : public dv::sync::Link {
public:
    explicit SharedLink(std::shared_ptr<dv::sync::Link> inner) : inner_(std::move(inner)) {}
    bool send(const std::byte* p, size_t n) override { return inner_->send(p, n); }
    void recv(std::vector<std::byte>& into) override { inner_->recv(into); }
    void recv_upto(std::vector<std::byte>& into, size_t most) override { inner_->recv_upto(into, most); }
    bool up() const override { return inner_->up(); }
    void close() override { inner_->close(); }
    int fd() const override { return inner_->fd(); }
    void on_arrival(std::function<void()> f) override { inner_->on_arrival(std::move(f)); }
    size_t unsent() const override { return inner_->unsent(); }
    void limit(size_t max_unsent) override { inner_->limit(max_unsent); }

private:
    std::shared_ptr<dv::sync::Link> inner_;
};

// A node in this process: one board served over the core's TCP listener on the loopback address.
class LoopNode {
public:
    LoopNode() : world_(dv::World::create(dv::kNodeDevice)), library_(*world_) {
        root_ = library_.open();
        start(0);
    }
    ~LoopNode() { stop(); }

    void start(uint16_t port) {
        server_ = std::make_unique<dv::sync::Server>(*world_, kBoardId, timing());
        listener_ = dv::sync::TcpListener::listen(port);
        port_ = listener_ ? listener_->port() : 0;
    }
    void stop() {
        listener_.reset();
        server_.reset();
        links_.clear();
    }
    void step() {
        if (listener_)
            while (std::unique_ptr<dv::sync::Link> link = listener_->accept()) attach(std::move(link));
        world_->step();
    }
    void drop_links() {
        for (auto& weak : links_)
            if (auto link = weak.lock()) link->close();
    }
    dv::World& world() { return *world_; }
    dv::Id root() const { return root_; }
    uint16_t port() const { return port_; }
    uint32_t accepted() const { return accepted_; }

private:
    void attach(std::unique_ptr<dv::sync::Link> link) {
        std::shared_ptr<dv::sync::Link> shared = std::move(link);
        links_.push_back(shared);
        accepted_ += 1;
        server_->attach(std::make_unique<SharedLink>(shared));
    }

    std::unique_ptr<dv::World> world_;
    dv::board::Library library_;
    dv::Id root_;
    std::unique_ptr<dv::sync::Server> server_;
    std::unique_ptr<dv::sync::TcpListener> listener_;
    std::vector<std::weak_ptr<dv::sync::Link>> links_;
    uint16_t port_ = 0;
    uint32_t accepted_ = 0;
};

template <class Done> bool run_until(LoopNode& node, dvb::BoardSession& pad, Done done) {
    for (auto deadline = Clock::now() + kPatience; Clock::now() < deadline; std::this_thread::sleep_for(kTick)) {
        node.step();
        pad.step();
        if (done()) return true;
    }
    return false;
}

void run_for(LoopNode& node, dvb::BoardSession& pad, Clock::duration span) {
    for (auto end = Clock::now() + span; Clock::now() < end; std::this_thread::sleep_for(kTick)) {
        node.step();
        pad.step();
    }
}

// Each session opens as a launch of its own, as the app's Keychain counter numbers them.
uint32_t next_launch() {
    static std::atomic<uint32_t> launches{0};
    return ++launches;
}

std::unique_ptr<dvb::BoardSession> open_pad(uint64_t key, const Folder& folder, const LoopNode& node) {
    auto pad = std::make_unique<dvb::BoardSession>(key, next_launch(), folder.path, settings());
    pad->set_node(dvb::NodeAddress{kLoopback, node.port()});
    return pad;
}

bool settled(dvb::BoardSession& pad) { return pad.client().joined() && pad.drained(); }

// A joined iPad whose view is laid out and whose screen shows the latest board step.
bool ready_for_input(LoopNode& node, dvb::BoardSession& pad) {
    if (!run_until(node, pad, [&] { return settled(pad) && pad.router(); })) return false;
    pad.set_screen(kScreen, kScale);
    run_for(node, pad, 50ms);
    pad.frame_shown();
    return true;
}

dv::input::Input touch(dv::input::Source source, dv::input::Phase phase, uint32_t pointer, float x, float y, uint64_t time_ns) {
    dv::input::Input in;
    in.kind = dv::input::Kind::Pointer;
    in.source = source;
    in.phase = phase;
    in.pointer = pointer;
    in.screen = {x, y};
    in.time_ns = time_ns;
    in.pressure = source == dv::input::Source::Pencil ? 0.5f : -1;
    return in;
}

std::vector<dv::Id> strokes_of(dv::World& w, uint16_t device) {
    std::vector<dv::Id> found;
    w.query<const dv::ink::Stroke>().each([&](dv::Id id, const dv::ink::Stroke&) {
        if (id.device() == device) found.push_back(id);
    });
    return found;
}

// An element this iPad makes under the board's root.
dv::Id make_element(dvb::BoardSession& pad, double x) {
    dv::World& w = pad.world();
    dv::Id id = w.create(dv::root(w));
    w.set(id, at(x));
    return id;
}

} // namespace

void joins_and_syncs_both_ways(Checks& c) {
    LoopNode node;
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return pad->client().joined(); }))) return;
    DVT_EXPECT(c, pad->client().device() != dv::kNodeDevice);

    dv::Id mine = make_element(*pad, 1);
    dv::Id theirs = node.world().create(node.root());
    node.world().set(theirs, at(2));
    DVT_EXPECT(c, run_until(node, *pad, [&] {
        return x_of(node.world(), mine) == 1 && x_of(pad->world(), theirs) == 2 && pad->drained();
    }));
}

void reconnects_after_the_link_drops(Checks& c) {
    LoopNode node;
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
    uint16_t device = pad->client().device();
    dv::Id mine = make_element(*pad, 1);
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return x_of(node.world(), mine) == 1; }))) return;

    node.drop_links();
    pad->world().set(mine, at(5));
    DVT_EXPECT(c, run_until(node, *pad, [&] { return node.accepted() >= 2 && settled(*pad) && x_of(node.world(), mine) == 5; }));
    DVT_EXPECT(c, pad->client().device() == device);
}

void waits_for_a_node_that_is_not_up_yet(Checks& c) {
    LoopNode node;
    uint16_t port = node.port();
    node.stop();
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    run_for(node, *pad, 1500ms);
    DVT_EXPECT(c, !pad->client().online());

    node.start(port);
    if (!DVT_EXPECT(c, node.port() == port)) return;
    DVT_EXPECT(c, run_until(node, *pad, [&] { return pad->client().joined(); }));
}

void suspend_closes_the_link_and_resume_catches_up(Checks& c) {
    LoopNode node;
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
    dv::Id mine = make_element(*pad, 1);
    pad->step();

    pad->suspend();
    DVT_EXPECT(c, pad->suspended());
    DVT_EXPECT(c, !pad->client().online());
    uint64_t frozen = pad->world().step_number();
    dv::Id theirs = node.world().create(node.root());
    node.world().set(theirs, at(3));
    run_for(node, *pad, 200ms);
    DVT_EXPECT(c, pad->world().step_number() == frozen);
    DVT_EXPECT(c, !pad->world().alive(theirs));

    pad->resume();
    DVT_EXPECT(c, !pad->suspended());
    DVT_EXPECT(c, run_until(node, *pad, [&] {
        return settled(*pad) && x_of(node.world(), mine) == 1 && x_of(pad->world(), theirs) == 3;
    }));
}

void a_relaunch_sends_changes_made_offline(Checks& c) {
    LoopNode node;
    Folder folder;
    dv::Id mine;
    {
        auto pad = open_pad(kKey, folder, node);
        if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
        mine = make_element(*pad, 1);
        if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return x_of(node.world(), mine) == 1 && pad->drained(); }))) return;
        pad->set_node({});
        pad->world().set(mine, at(9));
        run_for(node, *pad, 100ms);
        DVT_EXPECT(c, !pad->drained());
    }
    auto pad = std::make_unique<dvb::BoardSession>(kKey, next_launch(), folder.path, settings());
    DVT_EXPECT(c, x_of(pad->world(), mine) == 9);
    DVT_EXPECT(c, !pad->drained());
    pad->set_node(dvb::NodeAddress{kLoopback, node.port()});
    DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad) && x_of(node.world(), mine) == 9; }));
}

void a_reinstall_keeps_the_device_number(Checks& c) {
    LoopNode node;
    uint16_t device = 0;
    dv::Id before;
    {
        Folder first;
        auto pad = open_pad(kKey, first, node);
        if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
        device = pad->client().device();
        before = make_element(*pad, 1);
        if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return x_of(node.world(), before) == 1 && pad->drained(); }))) return;
    }
    Folder fresh;
    auto pad = open_pad(kKey, fresh, node);
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
    DVT_EXPECT(c, pad->client().device() == device);
    dv::Id after = make_element(*pad, 2);
    DVT_EXPECT(c, after != before);
    DVT_EXPECT(c, run_until(node, *pad, [&] { return x_of(node.world(), after) == 2 && x_of(pad->world(), before) == 1; }));
}

void a_folder_of_another_key_starts_over(Checks& c) {
    LoopNode node;
    Folder folder;
    uint16_t device = 0;
    dv::Id mine;
    {
        auto pad = open_pad(kKey, folder, node);
        if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
        device = pad->client().device();
        mine = make_element(*pad, 1);
        if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return x_of(node.world(), mine) == 1 && pad->drained(); }))) return;
    }
    auto pad = open_pad(kOtherKey, folder, node);
    DVT_EXPECT(c, !pad->world().alive(mine));
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
    DVT_EXPECT(c, pad->client().device() != device);
    DVT_EXPECT(c, run_until(node, *pad, [&] { return x_of(pad->world(), mine) == 1; }));
}

void a_link_carries_bytes_both_ways_and_ends_with_its_peer(Checks& c) {
    auto listener = dv::sync::TcpListener::listen(0);
    if (!DVT_EXPECT(c, listener != nullptr)) return;
    dvb::Dialer dialer(kLoopback, listener->port());
    dialer.dial();
    std::atomic<uint32_t> arrivals{0};
    std::unique_ptr<dvb::NwLink> link;
    std::unique_ptr<dv::sync::Link> peer;
    for (auto deadline = Clock::now() + kPatience; (!link || !peer) && Clock::now() < deadline; std::this_thread::sleep_for(kTick)) {
        if (!link) link = dialer.take();
        if (!peer) peer = listener->accept();
    }
    if (!DVT_EXPECT(c, link && peer && link->up())) return;
    link->on_arrival([&] { arrivals += 1; });

    std::vector<std::byte> out(kProbeBytes);
    for (size_t i = 0; i < out.size(); ++i) out[i] = std::byte(i * 31);
    DVT_EXPECT(c, link->send(out.data(), out.size()));
    std::vector<std::byte> got;
    for (auto deadline = Clock::now() + kPatience; got.size() < out.size() && Clock::now() < deadline; std::this_thread::sleep_for(kTick))
        peer->recv(got);
    DVT_EXPECT(c, got == out);
    for (auto deadline = Clock::now() + kPatience; link->unsent() && Clock::now() < deadline;) std::this_thread::sleep_for(kTick);
    DVT_EXPECT(c, link->unsent() == 0);

    const std::byte back[] = {std::byte{1}, std::byte{2}, std::byte{3}};
    peer->send(back, sizeof(back));
    std::vector<std::byte> in;
    for (auto deadline = Clock::now() + kPatience; in.size() < sizeof(back) && Clock::now() < deadline; std::this_thread::sleep_for(kTick))
        link->recv(in);
    DVT_EXPECT(c, in == std::vector<std::byte>(back, back + sizeof(back)));
    DVT_EXPECT(c, arrivals.load() > 0);

    peer.reset();
    for (auto deadline = Clock::now() + kPatience; link->up() && Clock::now() < deadline;) std::this_thread::sleep_for(kTick);
    DVT_EXPECT(c, !link->up());
    DVT_EXPECT(c, !link->send(back, sizeof(back)));
}

void a_path_counts_as_gone_only_after_its_grace(Checks& c) {
    dvb::LinkPath path;
    DVT_EXPECT(c, !path.unviable_for(0));
    path.set_viable(false);
    DVT_EXPECT(c, path.unviable_for(0));
    DVT_EXPECT(c, !path.unviable_for(3600));
    path.set_viable(true);
    DVT_EXPECT(c, !path.unviable_for(0));
    path.set_better(true);
    DVT_EXPECT(c, path.better());
}

void input_waits_for_the_viewer_and_carries_the_step_on_screen(Checks& c) {
    LoopNode node;
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    DVT_EXPECT(c, pad->router() == nullptr);
    pad->feed(touch(dv::input::Source::Pencil, dv::input::Phase::Down, 1, 500, 400, 0));
    if (!DVT_EXPECT(c, ready_for_input(node, *pad))) return;
    DVT_EXPECT(c, pad->router()->viewer() == pad->client().viewer());
    DVT_EXPECT(c, pad->router()->screen_step() == pad->world().board_step());
    DVT_EXPECT(c, pad->input_time(0) == 0);
}

void a_pencil_stroke_becomes_ink_on_the_node(Checks& c) {
    LoopNode node;
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    if (!DVT_EXPECT(c, ready_for_input(node, *pad))) return;
    uint16_t device = pad->client().device();
    using dv::input::Phase;
    using dv::input::Source;
    constexpr int kSamples = 24;
    pad->feed(touch(Source::Pencil, Phase::Down, 1, 500, 400, 0));
    for (int i = 1; i <= kSamples; ++i) pad->feed(touch(Source::Pencil, Phase::Move, 1, 500 + 4.f * float(i), 400 + 2.f * float(i), kSampleGapNs * uint64_t(i)));
    pad->feed(touch(Source::Pencil, Phase::Up, 1, 500 + 4.f * kSamples, 400 + 2.f * kSamples, kSampleGapNs * (kSamples + 1)));
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return strokes_of(pad->world(), device).size() == 1; }))) return;
    dv::Id stroke = strokes_of(pad->world(), device).front();
    const dv::Placement* at = pad->world().get<dv::Placement>(stroke);
    DVT_EXPECT(c, at && std::abs(at->pos.x) < 1e-6 && std::abs(at->pos.y) < 1e-6);
    DVT_EXPECT(c, run_until(node, *pad, [&] { return node.world().alive(stroke) && settled(*pad); }));
}

void pointers_are_never_reused_across_launches(Checks& c) {
    Folder folder;
    constexpr uint32_t kContact = 7;
    uint32_t launch = next_launch();
    dv::input::PointerId first;
    {
        dvb::BoardSession pad(kKey, launch, folder.path, settings());
        first = pad.pointer(kContact);
        DVT_EXPECT(c, first >> 32 == launch && (first & 0xFFFFFFFFu) == kContact);
        DVT_EXPECT(c, pad.pointer(kContact + 1) != first);
    }
    dvb::BoardSession relaunched(kKey, next_launch(), folder.path, settings());
    DVT_EXPECT(c, relaunched.pointer(kContact) != first);
}

void two_fingers_pan_and_zoom_the_view(Checks& c) {
    LoopNode node;
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    if (!DVT_EXPECT(c, ready_for_input(node, *pad))) return;
    uint16_t device = pad->client().device();
    using dv::input::Phase;
    using dv::input::Source;
    pad->feed(touch(Source::Finger, Phase::Down, 1, 400, 400, 0));
    pad->feed(touch(Source::Finger, Phase::Down, 2, 600, 400, 0));
    pad->feed(touch(Source::Finger, Phase::Move, 1, 300, 400, kSampleGapNs));
    pad->feed(touch(Source::Finger, Phase::Move, 2, 700, 400, kSampleGapNs));
    pad->feed(touch(Source::Finger, Phase::Up, 1, 300, 400, 2 * kSampleGapNs));
    pad->feed(touch(Source::Finger, Phase::Up, 2, 700, 400, 2 * kSampleGapNs));
    dv::Id viewer = pad->client().viewer();
    auto zoom_of = [&](dv::World& w) {
        const dv::Viewer* v = w.get<dv::Viewer>(viewer);
        return v ? v->zoom : 0;
    };
    DVT_EXPECT(c, std::abs(zoom_of(pad->world()) - 2) < 1e-4);
    DVT_EXPECT(c, strokes_of(pad->world(), device).empty());
    DVT_EXPECT(c, run_until(node, *pad, [&] { return std::abs(zoom_of(node.world()) - 2) < 1e-4; }));
}

void the_view_size_reaches_the_viewer_element(Checks& c) {
    LoopNode node;
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    pad->set_screen(kScreen, kScale);
    if (!DVT_EXPECT(c, ready_for_input(node, *pad))) return;
    dv::Id viewer = pad->client().viewer();
    DVT_EXPECT(c, run_until(node, *pad, [&] {
        const dv::Viewer* v = node.world().get<dv::Viewer>(viewer);
        return v && v->screen.x == kScreen.x && v->screen.y == kScreen.y && v->scale == kScale;
    }));
}

// Drawing: the board's renderer through the Metal device of the simulator, checked by pixels the tests work out.
namespace {

// The view's side in points and pixels, the board's origin at its centre until the viewer is panned.
constexpr uint32_t kSide = 256;
constexpr float kCentre = kSide / 2.0f;
constexpr float kHalfTolerance = 1e-3f;
// An opaque stroke covers this much more than its own colour's distance from the background.
constexpr float kInkedBelow = 0.5f;
constexpr float kPenStep = 1;
constexpr float kSampleMs = 4;
constexpr float kStrokeSize = 6;
constexpr float kGlyphSize = 96;
constexpr int kMinGlyphPixels = 200;
constexpr int kPanPoints = 20;
constexpr const char* kFont = "InterVariable.ttf";

struct Pixels {
    std::vector<float> rgba;
    dv::Vec4 at(uint32_t x, uint32_t y) const {
        const float* p = &rgba[(size_t(y) * kSide + x) * 4];
        return {p[0], p[1], p[2], p[3]};
    }
    bool is(uint32_t x, uint32_t y, dv::Vec4 want) const {
        dv::Vec4 got = at(x, y);
        return std::abs(got.x - want.x) < kHalfTolerance && std::abs(got.y - want.y) < kHalfTolerance && std::abs(got.z - want.z) < kHalfTolerance &&
               std::abs(got.w - want.w) < kHalfTolerance;
    }
    // Dark ink on the white board.
    bool inked(uint32_t x, uint32_t y) const { return at(x, y).y < kInkedBelow; }
};

dv::render::ViewParams unit_view() { return {{0, 0, 0}, 1, {float(kSide), float(kSide)}, 1}; }

// Draws into a working-format texture of the device's own and reads it back as floats.
std::optional<Pixels> draw(dvb::BoardRenderer& r, const dv::render::ViewParams& view, Checks& c, dv::render::RenderResult* result = nullptr) {
    using namespace dv::render;
    MetalDevice& d = r.device();
    DeviceHandle target = d.create_texture({kSide, kSide, kWorkingFormat, kUseAttachment});
    RenderResult res = r.draw(view, target, kSide, kSide);
    if (result) *result = res;
    DVT_EXPECT(c, res.failed.empty());
    for (const Refusal& refused : res.refused) c.failures.push_back("refused: " + refused.reason);
    std::vector<std::byte> bytes;
    bool read = d.read_texture(target, bytes);
    d.destroy(target);
    if (!DVT_EXPECT(c, read)) return std::nullopt;
    Pixels px;
    px.rgba.resize(bytes.size() / sizeof(uint16_t));
    for (size_t i = 0; i < px.rgba.size(); ++i) {
        uint16_t h;
        std::memcpy(&h, bytes.data() + i * sizeof(h), sizeof(h));
        px.rgba[i] = from_half(h);
    }
    return px;
}

std::vector<dv::ink::Sample> pen_line(dv::Vec2 from, dv::Vec2 to) {
    std::vector<dv::ink::Sample> out;
    float dx = to.x - from.x, dy = to.y - from.y;
    int steps = std::max(1, int(std::ceil(std::sqrt(dx * dx + dy * dy) / kPenStep)));
    for (int i = 0; i <= steps; ++i) {
        dv::ink::Sample s;
        s.x = from.x + dx * float(i) / float(steps);
        s.y = from.y + dy * float(i) / float(steps);
        s.t = float(i) * kSampleMs;
        out.push_back(s);
    }
    return out;
}

// An even, opaque line that follows the pen exactly, in board space.
dv::Id line(dv::World& w, dv::Id parent, dv::Vec2 from, dv::Vec2 to, dv::Vec4 srgb) {
    dv::ink::Brush b;
    b.size = kStrokeSize;
    b.thinning = 0;
    b.streamline = 0;
    b.color = srgb;
    return dv::ink::create(w, pen_line(from, to), b, {}, dv::Placement{}, parent);
}

bool read_resource(const std::string& resources, const char* name, std::vector<char>& out) {
    std::ifstream f(resources + "/" + name, std::ios::binary);
    if (!f) return false;
    out.assign(std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>());
    return !out.empty();
}

std::unique_ptr<dvb::BoardRenderer> open_renderer(dv::World& w, dv::board::Library& lib, const std::string& resources, Checks& c) {
    std::string error;
    std::unique_ptr<dvb::BoardRenderer> r = dvb::BoardRenderer::open(w, lib.order(), resources, &error);
    if (!r) c.failures.push_back("the board renderer did not open: " + error);
    return r;
}

// Pixel x, y of a board point in the unit view.
uint32_t pixel(float board) { return uint32_t(board + kCentre); }

} // namespace

void the_board_draws_a_known_scene_over_its_background(Checks& c, const std::string& resources) {
    std::unique_ptr<dv::World> w = dv::World::create(dv::kNodeDevice);
    dv::board::Library lib(*w);
    dv::Id root = lib.open();
    auto r = open_renderer(*w, lib, resources, c);
    if (!r) return;
    constexpr float kRow = -60;
    const dv::Vec4 red{1, 0, 0, 1};
    line(*w, root, {-80, kRow}, {80, kRow}, red);
    w->step();
    dv::render::RenderResult res;
    std::optional<Pixels> px = draw(*r, unit_view(), c, &res);
    if (!px) return;
    DVT_EXPECT(c, res.scene_items == 1);
    const dv::Vec4 white = dv::render::working_colour({1, 1, 1, 1});
    DVT_EXPECT(c, px->is(pixel(0), pixel(kRow), dv::render::working_colour(red)));
    DVT_EXPECT(c, px->is(pixel(0), pixel(kRow + 4 * kStrokeSize), white));
    DVT_EXPECT(c, px->is(pixel(-80 - 2 * kStrokeSize), pixel(kRow), white));

    const dv::Vec4 blue{0, 0, 1, 1};
    w->set(root, dv::board::Background{blue});
    w->step();
    px = draw(*r, unit_view(), c);
    if (!px) return;
    DVT_EXPECT(c, px->is(pixel(0), pixel(kRow + 4 * kStrokeSize), dv::render::working_colour(blue)));
    DVT_EXPECT(c, px->is(pixel(0), pixel(kRow), dv::render::working_colour(red)));
}

void the_board_draws_text(Checks& c, const std::string& resources) {
    std::unique_ptr<dv::World> w = dv::World::create(dv::kNodeDevice);
    dv::board::Library lib(*w);
    dv::Id root = lib.open();
    auto r = open_renderer(*w, lib, resources, c);
    std::vector<char> font;
    if (!r || !DVT_EXPECT(c, read_resource(resources, kFont, font))) return;
    dv::text::Style style;
    style.size = kGlyphSize;
    dv::Placement at;
    at.pos = {-kGlyphSize / 2, -kGlyphSize / 2, 0};
    dv::text::create(*w, "H", dv::text::add_font(*w, font.data(), font.size()), style, at, root);
    w->step();
    dv::render::RenderResult res;
    std::optional<Pixels> px = draw(*r, unit_view(), c, &res);
    if (!px) return;
    DVT_EXPECT(c, res.scene_items >= 1);
    int covered = 0;
    for (uint32_t y = 0; y < kSide; ++y)
        for (uint32_t x = 0; x < kSide; ++x) covered += px->inked(x, y) ? 1 : 0;
    DVT_EXPECT(c, covered > kMinGlyphPixels);
}

void a_stroke_the_node_makes_is_drawn_on_the_ipad(Checks& c, const std::string& resources) {
    LoopNode node;
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad); }))) return;
    pad->set_screen({float(kSide), float(kSide)}, 1);
    auto r = open_renderer(pad->world(), pad->library(), resources, c);
    if (!r) return;
    constexpr float kRow = -60;
    line(node.world(), node.root(), {-80, kRow}, {80, kRow}, {0, 0, 0, 1});
    bool drawn = run_until(node, *pad, [&] {
        std::optional<Pixels> px = draw(*r, pad->view(), c);
        return px && px->inked(pixel(0), pixel(kRow));
    });
    DVT_EXPECT(c, drawn);
}

void a_pencil_stroke_is_drawn_and_two_fingers_pan_it(Checks& c, const std::string& resources) {
    LoopNode node;
    Folder folder;
    auto pad = open_pad(kKey, folder, node);
    if (!DVT_EXPECT(c, run_until(node, *pad, [&] { return settled(*pad) && pad->router(); }))) return;
    pad->set_screen({float(kSide), float(kSide)}, 1);
    run_for(node, *pad, 50ms);
    pad->frame_shown();
    auto r = open_renderer(pad->world(), pad->library(), resources, c);
    if (!r) return;
    using dv::input::Phase;
    using dv::input::Source;
    constexpr float kRow = 188, kFrom = 48, kTo = 208;
    constexpr int kSamples = 40;
    pad->feed(touch(Source::Pencil, Phase::Down, 1, kFrom, kRow, 0));
    for (int i = 1; i <= kSamples; ++i)
        pad->feed(touch(Source::Pencil, Phase::Move, 1, kFrom + (kTo - kFrom) * float(i) / kSamples, kRow, kSampleGapNs * uint64_t(i)));
    pad->feed(touch(Source::Pencil, Phase::Up, 1, kTo, kRow, kSampleGapNs * (kSamples + 1)));
    uint32_t mid = uint32_t((kFrom + kTo) / 2);
    bool drawn = run_until(node, *pad, [&] {
        std::optional<Pixels> px = draw(*r, pad->view(), c);
        return px && px->inked(mid, uint32_t(kRow));
    });
    if (!DVT_EXPECT(c, drawn)) return;

    dv::Vec3d stroke_point = dv::render::board_of(pad->view(), {float(mid), kRow});
    constexpr float kLeft = 100, kRight = 156, kAt = kCentre;
    pad->feed(touch(Source::Finger, Phase::Down, 2, kLeft, kAt, kSampleGapNs * 100));
    pad->feed(touch(Source::Finger, Phase::Down, 3, kRight, kAt, kSampleGapNs * 100));
    pad->feed(touch(Source::Finger, Phase::Move, 2, kLeft, kAt + kPanPoints, kSampleGapNs * 101));
    pad->feed(touch(Source::Finger, Phase::Move, 3, kRight, kAt + kPanPoints, kSampleGapNs * 101));
    pad->feed(touch(Source::Finger, Phase::Up, 2, kLeft, kAt + kPanPoints, kSampleGapNs * 102));
    pad->feed(touch(Source::Finger, Phase::Up, 3, kRight, kAt + kPanPoints, kSampleGapNs * 102));
    pad->step();
    dv::render::ViewParams view = pad->view();
    float row = dv::render::pixel_of(view, stroke_point).y;
    DVT_EXPECT(c, row - kRow > kPanPoints / 2);
    std::optional<Pixels> panned = draw(*r, view, c);
    if (!panned) return;
    DVT_EXPECT(c, panned->inked(mid, uint32_t(row)));
    DVT_EXPECT(c, !panned->inked(mid, uint32_t(kRow)));
}

} // namespace dvt
