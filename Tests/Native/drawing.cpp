#include "drawing.hpp"

#include <cstring>
#include <fstream>
#include <iterator>

#include "davinci/render/gpu_scene.hpp"
#include "davinci/render/shader.hpp"

namespace dvt {

using namespace dv::render;

namespace {

// A shader as CI's Linux job wrote it: its record, then each payload it names, every part behind its 64-bit length.
std::optional<dv::Hash128> import_shader(dv::World& w, const std::string& path) {
    const std::vector<char> file = read_file(path);
    std::vector<std::span<const std::byte>> parts;
    for (size_t at = 0; at + sizeof(uint64_t) <= file.size();) {
        uint64_t length;
        std::memcpy(&length, file.data() + at, sizeof(length));
        at += sizeof(length);
        if (length > file.size() - at) return std::nullopt;
        parts.push_back(std::as_bytes(std::span(file)).subspan(at, length));
        at += length;
    }
    std::optional<Shader> shader = parts.empty() ? std::nullopt : decode_shader(parts.front());
    if (!shader) return std::nullopt;
    for (size_t i = 1; i < parts.size(); ++i) w.payloads().put(parts[i].data(), parts[i].size(), w.step_number());
    return put(w, *shader);
}

} // namespace

std::vector<char> read_file(const std::string& path) {
    std::ifstream f(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>()};
}

bool give_scene(Checks& c, MainNode& node, dv::Hash128 own_video) {
    dv::World& w = node.world();
    const auto cull = import_shader(w, c.resources + "/scene_cull.shader");
    const auto draw = import_shader(w, c.resources + "/scene.shader");
    const auto video = import_shader(w, c.resources + "/video.shader");
    const auto model = import_shader(w, c.resources + "/model.shader");
    if (!DVT_EXPECT(c, cull && draw && video && model)) return false;
    return DVT_EXPECT(c, share_scene(w, *cull, *draw, own_video ? own_video : *video, *model).empty());
}

std::shared_ptr<SurfaceGpu> media_gpu(Checks& c, MainNode& node, MetalDevice& device) {
    const auto video = import_shader(node.world(), c.resources + "/video.shader");
    auto gpu = video ? open_surface_gpu(device.native_device(), node.world(), *video) : nullptr;
    DVT_EXPECT(c, gpu != nullptr);
    return gpu;
}

std::optional<Pixels> pixels_in(Checks& c, MetalDevice& device, DeviceHandle texture) {
    std::vector<std::byte> bytes;
    if (!DVT_EXPECT(c, device.read_texture(texture, bytes))) return std::nullopt;
    Pixels px;
    px.rgba.resize(bytes.size() / sizeof(uint16_t));
    for (size_t i = 0; i < px.rgba.size(); ++i) {
        uint16_t half;
        std::memcpy(&half, bytes.data() + i * sizeof(half), sizeof(half));
        px.rgba[i] = from_half(half);
    }
    return px;
}

dv::Id line(dv::World& w, dv::Id parent, dv::Vec2 from, dv::Vec2 to, dv::Vec4 colour) {
    constexpr int kPoints = 200;
    std::vector<dv::ink::Sample> pen;
    for (int i = 0; i <= kPoints; ++i) {
        const float t = float(i) / kPoints;
        pen.push_back({from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t, 0.5f, float(i) * 4});
    }
    dv::ink::Brush brush;
    brush.size = kStrokeSize;
    brush.thinning = 0;
    brush.streamline = 0;
    brush.color = colour;
    return dv::ink::create(w, pen, brush, {}, dv::Placement{}, parent);
}

dv::Placement placed(double x, double y) {
    dv::Placement p;
    p.pos = {x, y, 0};
    return p;
}

std::unique_ptr<dvb::BoardSession> open_at_canvas_size(const Folder& folder, const std::string& endpoint, dvb::Surfaces::Around around_decoder) {
    auto ipad = open_ipad(folder, endpoint, ipad_key(), {}, Timers::Quick, {}, std::move(around_decoder));
    ipad->set_screen({float(kWidth), float(kHeight)}, 1, kRefresh);
    return ipad;
}

bool shows_the_left_board(const Pixels& px) { return px.is({0, 0}, kRed) && px.is({0, 100}, kPaper); }

bool shows_a_board(Checks& c, MainNode& node, dvb::BoardSession& ipad, Canvas& canvas, const char* picture) {
    const dv::Id board = ready_board(c, node, ipad);
    if (!board || !give_scene(c, node)) return false;
    ipad.set_screen({float(kWidth), float(kHeight)}, 1, kRefresh);
    node.world().set(board, dv::board::Background{kPaper});
    line(node.world(), board, {-200, 0}, {200, 0}, kRed);
    return draw_until(c, &node, ipad, canvas, picture, shows_the_left_board) && settle(c, node, ipad);
}

} // namespace dvt
