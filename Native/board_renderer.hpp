#pragma once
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
    // A texture made outside the device, such as a display drawable's (an id<MTLTexture> of width x height pixels in the
    // working format); none when there is nothing to draw into.
    struct Frame {
        void* texture = nullptr;
        uint32_t width = 0, height = 0;
    };

    // Nothing, saying why, when the iPad's GPU does not open.
    static std::unique_ptr<BoardRenderer> open(std::string* error);

    // The world it draws from now on, until it leaves it, which it must before that world goes.
    void show(dv::World& w, const dv::order::Index& order);
    void leave();

    // Draws into a texture made outside the device, such as a display drawable's (an id<MTLTexture> of width x height
    // pixels in the working format); a texture the device cannot take is reported in the result's `failed`.
    dv::render::RenderResult draw(const dv::render::ViewParams& view, void* texture, uint32_t width, uint32_t height);
    // Draws into one of the device's own textures.
    dv::render::RenderResult draw(const dv::render::ViewParams& view, dv::render::DeviceHandle target, uint32_t width, uint32_t height);

    dv::render::MetalDevice& device() { return *device_; }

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
