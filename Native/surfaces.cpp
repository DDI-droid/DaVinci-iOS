#include "surfaces.hpp"

#include <pthread/qos.h>

#include <algorithm>
#include <atomic>
#include <condition_variable>
#include <cstring>
#include <mutex>
#include <thread>
#include <utility>
#include <vector>

#include "apple/video_decoder.hpp"
#include "apple/video_pictures.hpp"
#include "davinci/lib/machines.hpp"

namespace dvb {

using namespace dv::render;

namespace {

using Clock = std::chrono::steady_clock;

// How long a thread waits for a record before it looks whether it is still needed.
constexpr std::chrono::milliseconds kWait{100};
constexpr std::chrono::milliseconds kReportEvery{500};
// So a video this iPad cannot decode at all does not come over and over.
constexpr std::chrono::seconds kAskAgain{1};
// A node ends a video sooner, so one that goes on finds its decoder.
constexpr std::chrono::seconds kKeepDecoder{3};
// How long one frame has its records taken, so a dv.render that is switched off soon has none decoded.
constexpr std::chrono::milliseconds kWatch{500};

} // namespace

// The thread that takes one stream's records while its entity is in view.
class Surfaces::Feed {
public:
    Feed(dv::streams::Consumer consumer, std::shared_ptr<SurfaceGpu> gpu)
        : textures_(std::move(gpu)), consumer_(std::move(consumer)), thread_([this] { run(); }) {}
    ~Feed() {
        end();
        thread_.join();
    }

    // Said for every frame, as it holds only for a while.
    void watch(bool on) {
        {
            const std::lock_guard lock(mutex_);
            watched_until_ = on ? Clock::now() + kWatch : Clock::time_point{};
        }
        if (on) changed_.notify_one();
    }
    // The thread ends by itself soon, and then nothing waits for it.
    void end() {
        {
            const std::lock_guard lock(mutex_);
            ending_ = true;
        }
        changed_.notify_one();
    }
    bool ended() const { return ended_; }

    SurfaceTextures& textures() { return textures_; }

private:
    void run() {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
        while (watched()) {
            const auto record = consumer_.next(kWait);
            if (record && !follower_.take(record->bytes->bytes())) begin_again();
            textures_.close_decoder(kKeepDecoder);
        }
        textures_.close_decoder();
        ended_ = true;
    }

    // Waits until it is, without a decoder once that takes long; false once the thread is to end.
    bool watched() {
        const auto needed = [&] { return ending_ || Clock::now() < watched_until_; };
        std::unique_lock lock(mutex_);
        if (!changed_.wait_for(lock, kKeepDecoder, needed)) {
            lock.unlock();
            textures_.close_decoder();
            lock.lock();
            changed_.wait(lock, needed);
        }
        return !ending_;
    }

    void begin_again() {
        {
            std::unique_lock lock(mutex_);
            if (changed_.wait_until(lock, asked_ + kAskAgain, [&] { return ending_; })) return;
        }
        asked_ = Clock::now();
        consumer_.begin_again();
    }

    SurfaceTextures textures_;
    dv::surface::Follower follower_{textures_};
    dv::streams::Consumer consumer_;
    Clock::time_point asked_;
    std::mutex mutex_;
    std::condition_variable changed_;
    Clock::time_point watched_until_;
    bool ending_ = false;
    std::atomic<bool> ended_ = false;
    std::thread thread_;
};

Surfaces::Surfaces(dv::World& w, dv::streams::Streams& streams, MetalDevice& device, GpuScene& scene, Around around)
    : w_(w), streams_(streams), device_(device), scene_(scene), around_(std::move(around)), player_(w, device, scene, [this] { return open_decoder(); }), hevc_(hardware_decodes_hevc(false)), hevc_alpha_(hardware_decodes_hevc(true)) {}

Surfaces::~Surfaces() {
    for (const auto& [id, shown] : shown_)
        if (shown.feed) shown.feed->end();
    for (const auto& [id, shown] : shown_) device_.destroy(shown.texture);
}

std::unique_ptr<PictureDecoder> Surfaces::open_decoder() const {
    std::unique_ptr<PictureDecoder> decoder = gpu_ ? video_pictures(gpu_) : nullptr;
    return decoder && around_ ? around_(std::move(decoder)) : std::move(decoder);
}

// The node names the shader on this iPad's board entity, and nothing is taken before its code is here.
bool Surfaces::open_gpu() {
    const dv::Id board = dv::machines::own_board(w_);
    const SceneShaders* shaders = board ? w_.get<SceneShaders>(board) : nullptr;
    if (!shaders) return false;
    if (shaders->video != video_) {
        gpu_ = open_surface_gpu(device_.native_device(), w_, shaders->video);
        if (gpu_) video_ = shaders->video;
    }
    return gpu_ != nullptr;
}

bool Surfaces::drawn_elsewhere(dv::Id id) {
    const dv::RenderOn* on = w_.alive(id) ? w_.get<dv::RenderOn>(id) : nullptr;
    return on && on->method != dv::RenderMethod::IPadNative && on->method != dv::RenderMethod::None;
}

// Another machine's stream isn't in this tree; that it is there is what the StreamEnd says, which the main node writes beside the sink.
bool Surfaces::wired(dv::Id id) {
    const dv::StreamSink* sink = w_.alive(id) ? w_.get<dv::StreamSink>(id) : nullptr;
    return sink && (w_.has<dv::StreamEnd>(id) || w_.alive(sink->stream));
}

bool Surfaces::shows_stream(dv::Id id) { return drawn_elsewhere(id) && wired(id); }

void Surfaces::update(const ViewParams& view) {
    const bool ready = open_gpu();
    // Before the stream is wired here, as the node's first picture may come right behind that.
    w_.query<const dv::StreamSink>().each([&](dv::Id id, const dv::StreamSink&) {
        if (!ready || !drawn_elsewhere(id)) return;
        Shown& shown = shown_[id.v];
        if (shown.feed) return;
        shown.feed = std::make_unique<Feed>(streams_.consumer(id), gpu_);
        shown.had_stream = false;
    });
    for (auto& [v, shown] : shown_) {
        const dv::Id id(v);
        if (!shows_stream(id)) let_go(id, shown);
        else if (shown.feed) show_newest(id, shown, view);
        // The player's picture of a video may have taken its place.
        const NodePicture* picture = scene_.picture(id);
        if (!picture || picture->texture != shown.texture) device_.destroy(std::exchange(shown.texture, kNoHandle));
    }
    std::erase_if(shown_, [](const auto& shown) { return !shown.second.feed && shown.second.texture == kNoHandle; });
    std::erase_if(ending_, [](const auto& feed) { return feed->ended(); });
    player_.update(view);
    report();
}

// The picture goes with its wire, though not before the scene has the entity's own look; the feed goes at once, so what it still finishes is never shown.
void Surfaces::let_go(dv::Id id, Shown& shown) {
    const bool elsewhere = drawn_elsewhere(id);
    if (elsewhere || !wired(id)) scene_.let_picture_go(id);
    const bool waits = elsewhere && w_.has<dv::StreamSink>(id) && !shown.had_stream;
    if (!shown.feed || waits) return;
    shown.feed->end();
    ending_.push_back(std::move(shown.feed));
}

void Surfaces::show_newest(dv::Id id, Shown& shown, const ViewParams& view) {
    const dv::WorldPlacement* at = scene_.drawn_at(id);
    shown.feed->watch(at && in_view(view, *at, w_.has<dv::Bounds>(id)));
    shown.had_stream = true;
    const auto newest = shown.feed->textures().take();
    if (!newest) return;
    const DeviceHandle texture = device_.adopt_texture(newest->texture, {newest->surface.width, newest->surface.height, Format::RGBA8Srgb, kUseSampled});
    scene_.show_picture(id, {texture, newest->surface, newest->step});
    device_.destroy(std::exchange(shown.texture, texture));
}

void Surfaces::rest() {
    for (const auto& [id, shown] : shown_)
        if (shown.feed) shown.feed->watch(false);
    player_.rest();
}

// Written only when it differs, so a still picture sends nothing, and removed once this iPad shows none.
void Surfaces::report() {
    const auto now = Clock::now();
    if (now - reported_ < kReportEvery) return;
    const float seconds = std::chrono::duration<float>(now - std::exchange(reported_, now)).count();
    std::map<uint64_t, SurfaceTextures::Work> did;
    for (const auto& [id, shown] : shown_)
        if (shown.feed) did[id] = shown.feed->textures().work();
    const auto videos = std::ranges::count_if(did, [](const auto& work) { return work.second.videos > 0; });
    for (const auto& [v, work] : did) {
        const dv::Id id(v);
        if (!shows_stream(id)) continue;
        dv::PictureState state;
        state.video_ms = work.videos ? float(work.video_ms / work.videos) : 0;
        state.pictures_per_second = float(work.pictures) / seconds;
        state.videos = uint32_t(videos) + player_.decoding();
        state.hevc = hevc_;
        state.hevc_alpha = hevc_alpha_;
        state.failed = work.failed;
        const dv::PictureState* had = w_.get<dv::PictureState>(id);
        if (!had || std::memcmp(had, &state, sizeof(state)) != 0) w_.set(id, state);
    }
    std::vector<dv::Id> stale;
    w_.query<const dv::PictureState>().each([&](dv::Id id, const dv::PictureState&) {
        if (!shows_stream(id)) stale.push_back(id);
    });
    for (dv::Id id : stale) w_.remove<dv::PictureState>(id);
}

} // namespace dvb
