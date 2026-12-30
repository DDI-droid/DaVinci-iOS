#pragma once
#include <chrono>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <vector>

#include "apple/metal_device.hpp"
#include "apple/surface_textures.hpp"
#include "davinci/net/streams.hpp"
#include "davinci/render/gpu_scene.hpp"
#include "davinci/render/video_player.hpp"
#include "davinci/render/world_data.hpp"

namespace dvb {

// The moving pictures on this iPad: what nodes draw for it, which are the entities that show a stream and are drawn on another machine, and the board's videos.
// While one is in view a thread of its own makes it into textures, and the scene draws the newest as the entity.
// Every call is made on the thread that steps the board.
class Surfaces {
public:
    // What a test puts around each decoder of the board's videos.
    using Around = std::function<std::unique_ptr<dv::render::PictureDecoder>(std::unique_ptr<dv::render::PictureDecoder>)>;

    // Everything given outlives it.
    Surfaces(dv::World& w, dv::streams::Streams& streams, dv::render::MetalDevice& device, dv::render::GpuScene& scene, Around around = {});
    ~Surfaces();
    Surfaces(const Surfaces&) = delete;
    Surfaces& operator=(const Surfaces&) = delete;

    // Gives the scene the newest whole pictures for the frame that is drawn next, while the GPU has at most the last one left to do.
    void update(const dv::render::ViewParams& view);
    // Decodes nothing until the next update, at once: no frame shows it, or the app is about to be suspended. Without updates that comes by itself.
    void rest();

private:
    class Feed;
    // An entity's feed, and the picture of it that the scene draws, which can stay for longer.
    struct Shown {
        std::unique_ptr<Feed> feed;
        dv::render::DeviceHandle texture = dv::render::kNoHandle;
        // Whether the feed's stream was there; until then it waits for that.
        bool had_stream = false;
    };

    bool open_gpu();
    std::unique_ptr<dv::render::PictureDecoder> open_decoder() const;
    // Whether RenderOn names a node, whether code has wired the entity to a stream that is there, and whether both hold, so what the node draws is shown.
    bool drawn_elsewhere(dv::Id id);
    bool wired(dv::Id id);
    bool shows_stream(dv::Id id);
    void show_newest(dv::Id id, Shown& shown, const dv::render::ViewParams& view);
    void let_go(dv::Id id, Shown& shown);
    void report();

    dv::World& w_;
    dv::streams::Streams& streams_;
    dv::render::MetalDevice& device_;
    dv::render::GpuScene& scene_;
    // The shader for video that the media threads draw with, and their GPU once it is here.
    dv::Hash128 video_;
    std::shared_ptr<dv::render::SurfaceGpu> gpu_;
    const Around around_;
    dv::render::VideoPlayer player_;
    std::map<uint64_t, Shown> shown_;
    // The feeds of wires that are gone, until their threads have ended.
    std::vector<std::unique_ptr<Feed>> ending_;
    std::chrono::steady_clock::time_point reported_;
    const bool hevc_, hevc_alpha_;
};

} // namespace dvb
