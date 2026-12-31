#pragma once
#include <functional>
#include <memory>
#include <optional>
#include <string>

#include "apple/metal_device.hpp"
#include "davinci/lib/order.hpp"
#include "davinci/render/gpu_scene.hpp"
#include "davinci/render/renderer.hpp"

namespace dvb {

// This iPad's tree as it draws it: the core's renderer through the Metal device, over the board's background,
// for the entities drawn natively here. The main node names the scene's shaders on this iPad's board entity.
// The GPU stays open while the iPad goes from one board to another.
// Every call is made on the thread that steps the board.
class BoardRenderer {
public:
    // A display texture (an id<MTLTexture>) in the working format and its size in pixels; none when there is nothing to draw into.
    struct Frame {
        void* texture = nullptr;
        uint32_t width = 0, height = 0;
    };

    // Nothing, saying why, when the iPad's GPU does not open.
    static std::unique_ptr<BoardRenderer> open(std::string* error);

    // Draws this world until it leaves it: the world has the system dv.render, last in each step, which runs `render`
    // unless the GPU is far from done with the last frame.
    void show(dv::World& w, const dv::order::Index& order, const dv::input::Picking& picking, std::function<void()> render);
    // Before the world it draws goes.
    void leave();

    // Hands the GPU the board at this time, in seconds of a steady clock, drawn into the frame's texture for the caller to present,
    // and goes on while the GPU draws it. `failed` says why the device cannot take the texture, or why the GPU failed the last frame.
    dv::render::RenderResult draw(const dv::render::ViewParams& view, const Frame& frame, double time);
    // Draws into one of the device's own textures and waits until it is drawn; without a time, what the main node moves is where it came last.
    dv::render::RenderResult draw(const dv::render::ViewParams& view, dv::render::DeviceHandle target, uint32_t width, uint32_t height,
                                  std::optional<double> time = {});
    // The board step the last frame showed.
    uint64_t shown_step() { return renderer_->scene().shown_step(); }

    dv::render::MetalDevice& device() { return *device_; }
    // Of the world it shows.
    dv::render::GpuScene& scene() { return renderer_->scene(); }

private:
    explicit BoardRenderer(std::unique_ptr<dv::render::MetalDevice> device) : device_(std::move(device)) {}

    void use_scene(const dv::render::SceneShaders& scene);

    std::unique_ptr<dv::render::MetalDevice> device_;
    dv::World* world_ = nullptr;
    std::optional<dv::render::Renderer> renderer_;
    dv::render::SceneShaders shaders_;
    dv::Hash128 scene_;
};

} // namespace dvb
