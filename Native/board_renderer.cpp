#include "board_renderer.hpp"

#include <cstring>
#include <fstream>
#include <iterator>
#include <optional>

#include "davinci/lib/board.hpp"
#include "davinci/render/colour.hpp"
#include "davinci/render/gpu_scene.hpp"
#include "davinci/render/shader.hpp"

namespace dvb {

using namespace dv::render;

namespace {

// The iPad draws the elements rendered on it; elements the node renders reach it as stream surfaces.
constexpr uint32_t kIPadMethods = 1u << uint32_t(dv::RenderMethod::IPadNative);

bool read_file(const std::string& path, std::vector<std::byte>& out) {
    std::ifstream f(path, std::ios::binary);
    if (!f) return false;
    std::vector<char> bytes{std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>()};
    out.resize(bytes.size());
    std::memcpy(out.data(), bytes.data(), bytes.size());
    return true;
}

std::optional<dv::Hash128> library_shader(dv::World& w, const std::string& dir, const char* name, std::string* error) {
    std::string path = dir + "/" + name + kShaderFileExtension;
    std::vector<std::byte> file;
    if (!read_file(path, file)) {
        if (error) *error = "the app has no shader file " + path;
        return std::nullopt;
    }
    std::string why;
    std::optional<dv::Hash128> h = put_shader_file(w, file, &why);
    if (!h && error) *error = "the shader file " + path + ": " + why;
    return h;
}

} // namespace

BoardRenderer::BoardRenderer(dv::World& w, std::unique_ptr<MetalDevice> device, const dv::order::Index& order)
    : w_(w), device_(std::move(device)), renderer_(w, *device_, order) {}

std::unique_ptr<BoardRenderer> BoardRenderer::open(dv::World& w, const dv::order::Index& order, const std::string& shader_dir, std::string* error) {
    std::unique_ptr<MetalDevice> device = MetalDevice::open(error);
    if (!device) return nullptr;
    std::unique_ptr<BoardRenderer> r(new BoardRenderer(w, std::move(device), order));
    if (!r->load_scene(shader_dir, error)) return nullptr;
    return r;
}

// The GPU scene's description, made here from the shipped shaders and kept pinned, since no element names it.
bool BoardRenderer::load_scene(const std::string& shader_dir, std::string* error) {
    std::optional<dv::Hash128> cull = library_shader(w_, shader_dir, kSceneCullShader, error);
    std::optional<dv::Hash128> draw = cull ? library_shader(w_, shader_dir, kSceneDrawShader, error) : std::nullopt;
    if (!draw) return false;
    dv::Hash128 scene = put(w_, scene_description(*cull, *draw, renderer_.scene().kinds()));
    w_.payloads().pin(scene, true);
    renderer_.set_scene(scene);
    return true;
}

RenderResult BoardRenderer::draw(const ViewParams& view, void* texture, uint32_t width, uint32_t height) {
    DeviceHandle target = device_->adopt_texture(texture, {width, height, kWorkingFormat, kUseAttachment});
    if (target == kNoHandle) {
        RenderResult refused;
        refused.failed = "the display's texture is not a working-format target of this GPU";
        return refused;
    }
    RenderResult result = draw(view, target, width, height);
    device_->destroy(target);
    return result;
}

// The board's background first, then the board over it; the renderer itself clears to transparent, as streams need.
RenderResult BoardRenderer::draw(const ViewParams& view, DeviceHandle target, uint32_t width, uint32_t height) {
    RenderPassInfo background;
    background.colors = {{target, Load::Clear, working_colour(dv::board::background(w_))}};
    background.uses = {{target, Access::Color}};
    background.width = width;
    background.height = height;
    device_->begin_render_pass(background);
    device_->end_render_pass();
    RenderOptions options;
    options.clear = false;
    options.methods = kIPadMethods;
    return renderer_.render(view, target, width, height, options);
}

} // namespace dvb
