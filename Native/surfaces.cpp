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

#include "video_decoder.hpp"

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

    void watch(bool on) { set(watched_, on); }
    // The thread ends by itself soon, and then nothing waits for it.
    void end() { set(ending_, true); }
    bool ended() const { return ended_; }

    SurfaceTextures& textures() { return textures_; }

private:
    void set(bool& what, bool to) {
        {
            const std::lock_guard lock(mutex_);
            if (std::exchange(what, to) == to) return;
        }
        changed_.notify_one();
    }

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
        const auto needed = [&] { return watched_ || ending_; };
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
    bool watched_ = false, ending_ = false;
    std::atomic<bool> ended_ = false;
    std::thread thread_;
};

Surfaces::Surfaces(dv::World& w, dv::streams::Streams& streams, MetalDevice& device, GpuScene& scene)
    : w_(w), streams_(streams), device_(device), scene_(scene), gpu_(open_surface_gpu(device.native_device(), w, {})),
      hevc_(hardware_decodes_hevc(false)), hevc_alpha_(hardware_decodes_hevc(true)) {}

Surfaces::~Surfaces() {
    for (const auto& [id, shown] : shown_) shown.feed->end();
    for (const auto& [id, shown] : shown_) device_.destroy(shown.texture);
}

bool Surfaces::drawn_elsewhere(dv::Id id) {
    const dv::RenderOn* on = w_.alive(id) && w_.has<dv::StreamSink>(id) ? w_.get<dv::RenderOn>(id) : nullptr;
    return on && on->method != dv::RenderMethod::IPadNative && on->method != dv::RenderMethod::None;
}

void Surfaces::update(const ViewParams& view) {
    w_.query<const dv::StreamSink>().each([&](dv::Id id, const dv::StreamSink&) {
        if (!shown_.contains(id.v) && drawn_elsewhere(id)) shown_[id.v].feed = std::make_unique<Feed>(streams_.consumer(id), gpu_);
    });
    for (auto it = shown_.begin(); it != shown_.end();) {
        const dv::Id id(it->first);
        Shown& shown = it->second;
        const bool elsewhere = drawn_elsewhere(id);
        const dv::WorldPlacement* at = elsewhere ? scene_.drawn_at(id) : nullptr;
        shown.feed->watch(at && in_view(view, *at, w_.has<dv::Bounds>(id)));
        if (elsewhere) show_newest(id, shown);
        // One that this iPad draws itself again keeps the picture until the scene no longer needs it.
        else if (!scene_.picture(id)) shown.feed->end();
        if (!shown.feed->ended()) {
            ++it;
            continue;
        }
        scene_.drop_picture(id);
        device_.destroy(shown.texture);
        it = shown_.erase(it);
    }
    report();
}

void Surfaces::show_newest(dv::Id id, Shown& shown) {
    const auto newest = shown.feed->textures().take();
    if (!newest) return;
    const DeviceHandle texture = device_.adopt_texture(newest->texture, {newest->surface.width, newest->surface.height, Format::RGBA8Srgb, kUseSampled});
    scene_.show_picture(id, {texture, newest->surface, newest->step});
    device_.destroy(std::exchange(shown.texture, texture));
}

void Surfaces::rest() {
    for (const auto& [id, shown] : shown_) shown.feed->watch(false);
}

// Written only when it differs, so a still picture sends nothing, and removed once this iPad draws the entity itself.
void Surfaces::report() {
    const auto now = Clock::now();
    if (now - reported_ < kReportEvery) return;
    const float seconds = std::chrono::duration<float>(now - std::exchange(reported_, now)).count();
    std::map<uint64_t, SurfaceTextures::Work> did;
    for (const auto& [id, shown] : shown_) did[id] = shown.feed->textures().work();
    const auto videos = std::ranges::count_if(did, [](const auto& work) { return work.second.videos > 0; });
    for (const auto& [v, work] : did) {
        const dv::Id id(v);
        if (!drawn_elsewhere(id)) continue;
        dv::PictureState state;
        state.video_ms = work.videos ? float(work.video_ms / work.videos) : 0;
        state.pictures_per_second = float(work.pictures) / seconds;
        state.videos = uint32_t(videos);
        state.hevc = hevc_;
        state.hevc_alpha = hevc_alpha_;
        state.failed = work.failed;
        const dv::PictureState* had = w_.get<dv::PictureState>(id);
        if (!had || std::memcmp(had, &state, sizeof(state)) != 0) w_.set(id, state);
    }
    std::vector<dv::Id> stale;
    w_.query<const dv::PictureState>().each([&](dv::Id id, const dv::PictureState&) {
        if (!drawn_elsewhere(id)) stale.push_back(id);
    });
    for (dv::Id id : stale) w_.remove<dv::PictureState>(id);
}

} // namespace dvb
