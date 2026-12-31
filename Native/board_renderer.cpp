#include "board_renderer.hpp"

#include "davinci/lib/board.hpp"
#include "davinci/lib/machines.hpp"
#include "davinci/render/colour.hpp"

namespace dvb {

using namespace dv::render;

namespace {

// The iPad draws the entities rendered on it; what a node renders reaches it only over a stream that an agent's code wired.
constexpr uint32_t kIPadMethods = 1u << uint32_t(dv::RenderMethod::IPadNative);
constexpr const char* kSystem = "dv.render";
// Half an update at 120 a second: a frame goes to a GPU that is done with the last one within this time, and else is left out.
constexpr std::chrono::milliseconds kPatience{4};

} // namespace

std::unique_ptr<BoardRenderer> BoardRenderer::open(std::string* error) {
    std::unique_ptr<MetalDevice> device = MetalDevice::open(error);
    return device ? std::unique_ptr<BoardRenderer>(new BoardRenderer(std::move(device))) : nullptr;
}

// The renderer's scene adds dv.scene, which takes in what the step changed.
void BoardRenderer::show(dv::World& w, const dv::order::Index& order, const dv::input::Picking& picking, std::function<void()> render) {
    leave();
    world_ = &w;
    renderer_.emplace(w, *device_, order, &picking);
    w.system_after("dv.scene", kSystem, [this, render = std::move(render)](dv::World&) {
        if (!device_->busy(kPatience)) render();
    });
}

void BoardRenderer::leave() {
    if (world_) world_->remove_system(kSystem);
    renderer_.reset();
    world_ = nullptr;
    shaders_ = {};
    scene_ = {};
}

// The description is this iPad's own and no component names it, so it is pinned while in use.
void BoardRenderer::use_scene(const SceneShaders& scene) {
    if (scene.cull == shaders_.cull && scene.draw == shaders_.draw) return;
    if (scene_) world_->payloads().pin(scene_, false);
    shaders_ = scene;
    // All at once: the renderer would ask for one after another, each a round trip later.
    for (const dv::Hash128 h : {scene.cull, scene.draw}) world_->payloads().fetch(h, world_->step_number());
    for (const dv::Hash128 h : scene.msl) world_->payloads().fetch(h, world_->step_number());
    scene_ = put(*world_, scene_description(scene.cull, scene.draw, renderer_->scene().kinds()));
    world_->payloads().pin(scene_, true);
    renderer_->set_scene(scene_);
}

RenderResult BoardRenderer::draw(const ViewParams& view, const Frame& frame, double time) {
    DeviceHandle target = device_->adopt_texture(frame.texture, {frame.width, frame.height, kWorkingFormat, kUseAttachment});
    if (target == kNoHandle) {
        RenderResult refused;
        refused.failed = "the display's texture is not a working-format target of this GPU";
        return refused;
    }
    device_->hold(true);
    RenderResult result = draw(view, target, frame.width, frame.height, time);
    device_->hold(false);
    device_->destroy(target);
    device_->send(&result.failed);
    return result;
}

// The board's background first, then its entities over it; the renderer itself clears to transparent, as streams need.
RenderResult BoardRenderer::draw(const ViewParams& view, DeviceHandle target, uint32_t width, uint32_t height, std::optional<double> time) {
    const dv::Id board = dv::machines::own_board(*world_);
    if (const SceneShaders* scene = board ? world_->get<SceneShaders>(board) : nullptr) use_scene(*scene);
    RenderPassInfo under;
    under.colors = {{target, Load::Clear, working_colour(dv::board::background(*world_))}};
    under.uses = {{target, Access::Color}};
    under.width = width;
    under.height = height;
    device_->begin_render_pass(under);
    device_->end_render_pass();
    RenderOptions options;
    options.clear = false;
    options.methods = kIPadMethods;
    options.shown_at = time;
    return renderer_->render(view, target, width, height, options);
}

} // namespace dvb
