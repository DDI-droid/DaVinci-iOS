#pragma once
#include <chrono>
#include <cstdint>
#include <map>
#include <memory>
#include <vector>

#include "apple/metal_device.hpp"
#include "davinci/net/streams.hpp"
#include "davinci/render/gpu_scene.hpp"
#include "davinci/render/world_data.hpp"
#include "surface_textures.hpp"

namespace dvb {

// What nodes draw for this iPad: the entities that show a stream and are drawn on another machine.
// While one is in view a thread of its own makes its records into a texture, and the scene draws that texture as the entity.
// Every call is made on the thread that steps the board.
class Surfaces {
public:
    // Everything given outlives it.
    Surfaces(dv::World& w, dv::streams::Streams& streams, dv::render::MetalDevice& device, dv::render::GpuScene& scene);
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
    std::shared_ptr<SurfaceGpu> gpu_;
    std::map<uint64_t, Shown> shown_;
    // The feeds of wires that are gone, until their threads have ended.
    std::vector<std::unique_ptr<Feed>> ending_;
    std::chrono::steady_clock::time_point reported_;
    const bool hevc_, hevc_alpha_;
};

} // namespace dvb
