#pragma once
#include <chrono>
#include <memory>
#include <optional>
#include <span>

#include "davinci/lib/surface_stream.hpp"
#include "davinci/world.hpp"

namespace dvb {

// What the media threads draw with: a queue beside the renderer's, and the node's shader for video.
class SurfaceGpu;
// On the renderer's own id<MTLDevice>, with the shader of this record; null until its Metal source is here.
std::shared_ptr<SurfaceGpu> open_surface_gpu(void* device, dv::World& w, dv::Hash128 video);

// A node's picture on this iPad's GPU. A media thread draws the next one while the renderer reads the last, each in a texture of its own.
class SurfaceTextures final : public dv::surface::Picture {
public:
    explicit SurfaceTextures(std::shared_ptr<SurfaceGpu> gpu);
    ~SurfaceTextures() override;

    // On the media thread, which waits for the GPU only once a picture is whole.
    void begin(const dv::surface::Surface& s) override;
    bool draw(const dv::surface::Surface& s, std::span<const dv::surface::Square> squares) override;
    bool draw(const dv::surface::Surface& s, const dv::surface::Video& video) override;
    bool show(const dv::surface::Head& head) override;
    // Closes the video's decoder if it decoded nothing for this long.
    void close_decoder(std::chrono::steady_clock::duration idle = {});

    struct Shown {
        // An id<MTLTexture>, which stays until the next one is taken.
        void* texture = nullptr;
        dv::surface::Surface surface;
        // The board step it shows.
        uint64_t step = 0;
    };
    // The newest whole picture, if none has taken it yet. Called once for each frame, while the GPU has at most the last one left to do.
    std::optional<Shown> take();

    // What came of the records since this was last asked.
    struct Work {
        uint32_t pictures = 0, videos = 0;
        double video_ms = 0;
        // The last video picture could not be decoded.
        bool failed = false;
    };
    Work work();

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};

} // namespace dvb
