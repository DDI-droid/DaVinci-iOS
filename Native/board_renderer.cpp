#include "board_renderer.hpp"

#include "davinci/render/colour.hpp"
#include "davinci/render/gpu_scene.hpp"

namespace dvb {

using namespace dv::render;

namespace {

// The iPad draws the elements rendered on it; elements the main node renders reach it as stream surfaces.
constexpr uint32_t kIPadMethods = 1u << uint32_t(dv::RenderMethod::IPadNative);

} // namespace

BoardRenderer::BoardRenderer(dv::World& w, std::unique_ptr<MetalDevice> device, const dv::order::Index& order)
    : world_(w), device_(std::move(device)), renderer_(w, *device_, order) {}

std::unique_ptr<BoardRenderer> BoardRenderer::open(dv::World& w, const dv::order::Index& order, std::string* error) {
    std::unique_ptr<MetalDevice> device = MetalDevice::open(error);
    return device ? std::unique_ptr<BoardRenderer>(new BoardRenderer(w, std::move(device), order)) : nullptr;
}

// The description is this iPad's own and no component names it, so it is pinned while in use.
void BoardRenderer::use_scene(dv::Hash128 cull, dv::Hash128 draw) {
    if (cull == cull_ && draw == draw_) return;
    if (scene_) world_.payloads().pin(scene_, false);
    cull_ = cull;
    draw_ = draw;
    scene_ = put(world_, scene_description(cull, draw, renderer_.scene().kinds()));
    world_.payloads().pin(scene_, true);
    renderer_.set_scene(scene_);
}

RenderResult BoardRenderer::draw(const ViewParams& view, dv::Vec4 background, void* texture, uint32_t width, uint32_t height) {
    DeviceHandle target = device_->adopt_texture(texture, {width, height, kWorkingFormat, kUseAttachment});
    if (target == kNoHandle) {
        RenderResult refused;
        refused.failed = "the display's texture is not a working-format target of this GPU";
        return refused;
    }
    RenderResult result = draw(view, background, target, width, height);
    device_->destroy(target);
    return result;
}

// The board's background first, then its elements over it; the renderer itself clears to transparent, as streams need.
RenderResult BoardRenderer::draw(const ViewParams& view, dv::Vec4 background, DeviceHandle target, uint32_t width, uint32_t height) {
    RenderPassInfo under;
    under.colors = {{target, Load::Clear, working_colour(background)}};
    under.uses = {{target, Access::Color}};
    under.width = width;
    under.height = height;
    device_->begin_render_pass(under);
    device_->end_render_pass();
    RenderOptions options;
    options.clear = false;
    options.methods = kIPadMethods;
    return renderer_.render(view, target, width, height, options);
}

} // namespace dvb
