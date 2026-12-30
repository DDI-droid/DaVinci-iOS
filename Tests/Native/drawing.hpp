#pragma once
#include <cmath>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "apple/surface_textures.hpp"
#include "board_renderer.hpp"
#include "davinci/lib/ink.hpp"
#include "davinci/render/colour.hpp"
#include "pictures.hpp"
#include "rig.hpp"

// The iPad's tree drawn on the simulator's GPU, for tests that check its pixels.
namespace dvt {

// The view in points, one pixel each, with the board's origin at its centre.
constexpr uint32_t kWidth = 1024, kHeight = 768;
constexpr float kTolerance = 2e-3f;
constexpr float kStrokeSize = 8;
constexpr dv::Vec4 kPaper{0.97f, 0.95f, 0.88f, 1}, kRed{0.85f, 0.1f, 0.1f, 1}, kInkBlue{0.1f, 0.2f, 0.7f, 1};
// The library's brush.
constexpr dv::Vec4 kBlack{0, 0, 0, 1};

std::vector<char> read_file(const std::string& path);
// The main node shares the scene with every iPad, as davinci-node does when it starts; its shader for video is the library's unless a test has its own.
bool give_scene(Checks& c, MainNode& node, dv::Hash128 own_video = {});
// What media threads draw with, from the main node's shader for video.
std::shared_ptr<dv::render::SurfaceGpu> media_gpu(Checks& c, MainNode& node, dv::render::MetalDevice& device);

struct Pixels {
    std::vector<float> rgba;
    dv::Vec4 at(dv::Vec2 board) const {
        const float* p = &rgba[(size_t(board.y + kHeight / 2.0f) * kWidth + size_t(board.x + kWidth / 2.0f)) * 4];
        return {p[0], p[1], p[2], p[3]};
    }
    bool is(dv::Vec2 board, dv::Vec4 srgb) const { return is_working(board, dv::render::working_colour(srgb)); }
    // In the working space itself: linear Display P3.
    bool is_working(dv::Vec2 board, dv::Vec4 want) const {
        const dv::Vec4 got = at(board);
        return std::abs(got.x - want.x) < kTolerance && std::abs(got.y - want.y) < kTolerance && std::abs(got.z - want.z) < kTolerance &&
               std::abs(got.w - want.w) < kTolerance;
    }
};

// What a texture of the canvas's size holds now.
std::optional<Pixels> pixels_in(Checks& c, dv::render::MetalDevice& device, dv::render::DeviceHandle texture);

// What the iPad's renderer draws of the board it has open, read back from a texture instead of shown.
class Canvas {
public:
    Canvas(Checks& c, dvb::BoardSession& ipad) : c_(c), ipad_(ipad) {
        std::string error;
        if (!ipad.open_renderer(&error)) c.failures.push_back("the GPU did not open: " + error);
        else target_ = ipad.renderer()->device().create_texture({kWidth, kHeight, dv::render::kWorkingFormat, dv::render::kUseAttachment});
    }
    ~Canvas() {
        if (ipad_.renderer()) ipad_.renderer()->device().destroy(target_);
    }

    // One frame with everything in it drawn, or nothing while something still has to arrive; `last` says what.
    std::optional<Pixels> draw() {
        if (!ipad_.renderer()) return std::nullopt;
        const dv::render::RenderResult result = ipad_.renderer()->draw(ipad_.view(), target_, kWidth, kHeight);
        last = !result.failed.empty() ? result.failed : !result.refused.empty() ? result.refused.front().reason : std::string();
        if (!last.empty()) return std::nullopt;
        return pixels_in(c_, ipad_.renderer()->device(), target_);
    }
    std::string last;

private:
    Checks& c_;
    dvb::BoardSession& ipad_;
    dv::render::DeviceHandle target_ = dv::render::kNoHandle;
};

// The display as the app has it: a frame made outside the iPad's renderer, which is open already, for each step to draw into.
class Display {
public:
    Display(Checks& c, dvb::BoardSession& ipad)
        : c_(c), ipad_(ipad), texture_(display_texture(device().native_device(), kWidth, kHeight)),
          readable_(device().adopt_texture(texture_.get(), {kWidth, kHeight, dv::render::kWorkingFormat, dv::render::kUseAttachment})) {}
    ~Display() { device().destroy(readable_); }

    dvb::BoardRenderer::Frame frame() {
        ++asked;
        return {texture_.get(), kWidth, kHeight};
    }
    // Steps the iPad once; whether that step drew a frame.
    bool draw() {
        const auto drawn = ipad_.step([this] { return frame(); });
        return drawn && DVT_EXPECT(c_, drawn->failed.empty() && drawn->refused.empty());
    }
    // The frame such a step drew, or nothing when it drew none.
    std::optional<Pixels> step() { return draw() ? pixels_in(c_, device(), readable_) : std::nullopt; }
    int asked = 0;

private:
    dv::render::MetalDevice& device() { return ipad_.renderer()->device(); }

    Checks& c_;
    dvb::BoardSession& ipad_;
    std::shared_ptr<void> texture_;
    dv::render::DeviceHandle readable_;
};

// One step's frame, kept as a picture, shows what it should.
template <class Shows> void expect_frame(Checks& c, const std::optional<Pixels>& frame, const std::string& picture, Shows shows) {
    if (!frame) return c.failures.push_back("the step drew no frame for " + picture);
    keep_picture(picture, frame->rgba, kWidth, kHeight);
    if (!shows(*frame)) c.failures.push_back("the step's frame does not show " + picture);
}

// Steps and draws until the frame shows what the test waits for, then keeps that frame as a picture.
template <class Shows> std::optional<Pixels> draw_until(Checks& c, MainNode* node, dvb::BoardSession& ipad, Canvas& canvas, const char* picture, Shows shows) {
    std::optional<Pixels> frame;
    const bool shown = run_until(node, ipad, [&] {
        frame = canvas.draw();
        return frame && shows(*frame);
    });
    if (frame) keep_picture(picture, frame->rgba, kWidth, kHeight);
    if (!shown) c.failures.push_back(std::string("never drew ") + picture + (canvas.last.empty() ? "" : ": " + canvas.last));
    return shown ? frame : std::nullopt;
}

// An even, opaque line that follows the pen exactly.
dv::Id line(dv::World& w, dv::Id parent, dv::Vec2 from, dv::Vec2 to, dv::Vec4 colour);
dv::Placement placed(double x, double y);

std::unique_ptr<dvb::BoardSession> open_at_canvas_size(const Folder& folder, const std::string& endpoint, dvb::Surfaces::Around around_decoder = {});
// The main node gives the open iPad the scene, its paper and a red line, and the iPad shows them.
bool shows_a_board(Checks& c, MainNode& node, dvb::BoardSession& ipad, Canvas& canvas, const char* picture);
bool shows_the_left_board(const Pixels& px);

} // namespace dvt
