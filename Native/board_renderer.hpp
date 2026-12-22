#pragma once
#include <memory>
#include <string>

#include "apple/metal_device.hpp"
#include "davinci/lib/order.hpp"
#include "davinci/render/renderer.hpp"

namespace dvb {

// This iPad's tree as it draws it: the core's renderer through the Metal device, over the board's background, for the elements drawn natively here.
// Every call is made on the thread that steps the board.
class BoardRenderer {
public:
    // Nothing, saying why, when the iPad's GPU does not open.
    static std::unique_ptr<BoardRenderer> open(dv::World& w, const dv::order::Index& order, std::string* error);

    // The scene's shader records, which the main node names in this iPad's tree; ink, text and images draw with them.
    void use_scene(dv::Hash128 cull, dv::Hash128 draw);

    // Draws into a texture made outside the device, such as a display drawable's (an id<MTLTexture> of width x height
    // pixels in the working format); a texture the device cannot take is reported in the result's `failed`.
    dv::render::RenderResult draw(const dv::render::ViewParams& view, dv::Vec4 background, void* texture, uint32_t width, uint32_t height);
    // Draws into one of the device's own textures.
    dv::render::RenderResult draw(const dv::render::ViewParams& view, dv::Vec4 background, dv::render::DeviceHandle target, uint32_t width, uint32_t height);

    dv::render::MetalDevice& device() { return *device_; }

private:
    BoardRenderer(dv::World& w, std::unique_ptr<dv::render::MetalDevice> device, const dv::order::Index& order);

    dv::World& world_;
    std::unique_ptr<dv::render::MetalDevice> device_;
    dv::render::Renderer renderer_;
    dv::Hash128 cull_, draw_, scene_;
};

} // namespace dvb
