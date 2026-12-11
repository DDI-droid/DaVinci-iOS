#pragma once
#include <memory>
#include <string>

#include "apple/metal_device.hpp"
#include "davinci/lib/order.hpp"
#include "davinci/render/renderer.hpp"

namespace dvb {

// The library's shaders an app build ships, as shader files the node's compiler wrote (dv-shaderc).
constexpr const char* kSceneCullShader = "scene_cull";
constexpr const char* kSceneDrawShader = "scene";
constexpr const char* kShaderFileExtension = ".shader";

// The board as this iPad draws it: the core's renderer through the Metal device, over the board's background, for the
// elements drawn on the iPad. Every call is made on the thread that steps the board.
class BoardRenderer {
public:
    // Opens the GPU and the library's shader files in `shader_dir`; nothing, saying why, when either fails.
    static std::unique_ptr<BoardRenderer> open(dv::World& w, const dv::order::Index& order, const std::string& shader_dir, std::string* error);

    // Draws into a texture made outside the device, such as a display drawable's (an id<MTLTexture> of width x height
    // pixels in the working format); a texture the device cannot take is reported in the result's `failed`.
    dv::render::RenderResult draw(const dv::render::ViewParams& view, void* texture, uint32_t width, uint32_t height);
    // Draws into one of the device's own textures.
    dv::render::RenderResult draw(const dv::render::ViewParams& view, dv::render::DeviceHandle target, uint32_t width, uint32_t height);

    dv::render::MetalDevice& device() { return *device_; }

private:
    BoardRenderer(dv::World& w, std::unique_ptr<dv::render::MetalDevice> device, const dv::order::Index& order);
    bool load_scene(const std::string& shader_dir, std::string* error);

    dv::World& w_;
    std::unique_ptr<dv::render::MetalDevice> device_;
    dv::render::Renderer renderer_;
};

} // namespace dvb
