#include <time.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <optional>
#include <thread>

#include "apple/surface_textures.hpp"
#include "davinci/lib/media.hpp"
#include "davinci/lib/routing.hpp"
#include "davinci/lib/wires.hpp"
#include "davinci/net/streams.hpp"
#include "davinci/render/video_player.hpp"
#include "drawing.hpp"
#include "node_drawing.hpp"

// What a node draws for the iPad, sent as its records over a stream and checked by the pixels of the iPad's frames.
namespace dvt {

namespace {

using Goes = NodeDrawing::Goes;
using namespace std::chrono_literals;

// A picture whose squares at the right and bottom edge are cut, and a video with room for it.
constexpr uint32_t kWide = 200, kHigh = 130, kVideoWide = 256, kVideoHigh = 192;
constexpr dv::Vec2 kCorner{-100, -65};
constexpr Rgba8 kSolid{10, 60, 200, 255}, kGlass{90, 30, 0, 128}, kOrange{230, 120, 20, 255}, kTeal{20, 150, 140, 255};
// The most that video changes a colour on average, in linear light.
constexpr float kVideoError = 0.02f;
constexpr double kFrame = 1.0 / kRefresh;
// A video that is played over and over, each time from a picture that needs no other.
constexpr uint32_t kHdWide = 1280, kHdHigh = 720;
constexpr int kHdPictures = 24;

dv::Vec4 over(dv::Vec4 top, dv::Vec4 under) {
    const float rest = 1 - top.w;
    return {top.x + under.x * rest, top.y + under.y * rest, top.z + under.z * rest, top.w + under.w * rest};
}

dv::Vec4 paper() { return dv::render::working_colour(kPaper); }

constexpr dv::Vec4 kGreen{40 / 255.0f, 160 / 255.0f, 90 / 255.0f, 1};

// An image on the board where the pictures go, all in that green.
dv::Id green_image(dv::World& w, dv::Id board) {
    std::vector<uint8_t> green;
    for (uint32_t i = 0; i < kWide * kHigh; ++i) green.insert(green.end(), {40, 160, 90, 255});
    const std::vector<std::byte> file = png(green, kWide, kHigh);
    return dv::image::create(w, file.data(), file.size(), placed(kCorner.x, kCorner.y), board);
}
bool shows_green(const Pixels& px) { return px.is({0, 40}, kGreen); }
bool shows_teal(const Pixels& px) { return px.is_working({0, 40}, linear(kTeal)); }
bool either(const Pixels& px) { return shows_green(px) || shows_teal(px); }
bool shows_paper(const Pixels& px) { return px.is({0, 40}, kPaper); }
Painting all_teal() {
    return painted(kWide, kHigh, [](uint32_t, uint32_t) { return kTeal; });
}

// How far a colour on the frame is from this one, in linear light.
float away(const Pixels& px, dv::Vec2 board, dv::Vec4 want) {
    const dv::Vec4 got = px.at(board);
    return std::max({std::abs(got.x - want.x), std::abs(got.y - want.y), std::abs(got.z - want.z)});
}

// How far the frame's pixels are from the painting's on paper, on average and at most, below the red line, where nothing else is.
struct Error {
    double average = 0;
    float most = 0;
};
Error error(const Pixels& px, const Painting& p, dv::Vec2 corner) {
    Error e;
    int count = 0;
    for (uint32_t y = 0; y < p.height; ++y) {
        if (std::abs(corner.y + float(y)) < kStrokeSize) continue;
        for (uint32_t x = 0; x < p.width; ++x, ++count) {
            const float d = away(px, {corner.x + float(x), corner.y + float(y)}, over(linear(p.at(x, y)), paper()));
            e.average += d;
            e.most = std::max(e.most, d);
        }
    }
    e.average /= count;
    return e;
}

auto shows_exactly(const Painting& p, dv::Vec2 corner = kCorner) {
    return [&p, corner](const Pixels& px) { return error(px, p, corner).most < kTolerance; };
}

// An iPad with the main node's board open: its paper, and a red line from left to right through the middle.
struct OpenBoard {
    explicit OpenBoard(Checks& checks, dvb::Surfaces::Around around_decoder = {})
        : c(checks), ipad(open_at_canvas_size(folder, node.endpoint(), std::move(around_decoder))), canvas(c, *ipad) {
        if (!shows_a_board(c, node, *ipad, canvas, "node-picture-0-before")) return;
        display.emplace(c, *ipad);
        // The app draws from its first step on, so what the node sends for its pictures is here before any of them.
        open = DVT_EXPECT(c, until([&] { return has_shaders(); }));
    }

    bool has_shaders() {
        dv::World& w = ipad->world();
        const auto* scene = w.get<dv::render::SceneShaders>(ipad->board());
        const auto here = [&](dv::Hash128 h) { return w.payloads().get(h) != nullptr; };
        return scene && here(scene->video) && std::ranges::all_of(scene->msl, here);
    }

    // Steps both until a frame of the iPad shows it, and keeps that frame as a picture.
    template <class Shows> bool shows(const std::string& picture, Shows what) {
        std::optional<Pixels> frame;
        const bool shown = run_until(&node, *ipad, [&] { return (frame = display->step()) && what(*frame); });
        if (frame) keep_picture(picture, frame->rgba, kWidth, kHeight);
        if (!shown) c.failures.push_back("never drew " + picture);
        return shown;
    }
    // Puts a picture as a node does, whole again whenever the iPad asks for a beginning, until a frame shows it.
    bool puts(NodeDrawing& drawing, const std::string& picture, const Painting& p) {
        bool put = false;
        return shows(picture, [&](const Pixels& px) {
            if (drawing.beginning_wanted()) put = drawing.put_exact(p, Goes::Anew);
            else if (!put) put = drawing.put_exact(p, Goes::On);
            return shows_exactly(p)(px);
        });
    }
    // Whether every frame of this time shows it; a step that finds the GPU busy draws none, and the display keeps the one before.
    template <class Shows> bool keeps_showing(Clock::duration time, Shows what) {
        bool always = true;
        int frames = 0;
        const auto end = Clock::now() + time;
        run_until(&node, *ipad, [&] {
            if (const auto frame = display->step()) {
                ++frames;
                always = always && what(*frame);
            }
            return Clock::now() >= end;
        });
        return always && frames > 0;
    }
    // Steps without a frame, as when the app draws late.
    void steps_unseen(Clock::duration time) {
        const auto end = Clock::now() + time;
        run_until(&node, *ipad, [&] { return Clock::now() >= end; });
    }
    // Steps and draws until something is so.
    template <class Done> bool until(Done done) {
        return run_until(&node, *ipad, [&] {
            display->step();
            return done();
        });
    }

    // Steps with a frame callback only, as in the foreground app.
    template <class Done> bool until_video(Done done) {
        for (const auto end = Clock::now() + kPatience; Clock::now() < end; std::this_thread::sleep_for(kTick)) {
            node.step();
            display->step();
            if (done()) return true;
        }
        return false;
    }
    template <class Shows> bool shows_video(const std::string& picture, Shows what) {
        std::optional<Pixels> frame;
        bool shown = false;
        for (const auto end = Clock::now() + kPatience; Clock::now() < end; std::this_thread::sleep_for(kTick)) {
            node.step();
            if ((frame = display->step()) && what(*frame)) { shown = true; break; }
        }
        if (frame) keep_picture(picture, frame->rgba, kWidth, kHeight);
        if (!shown) c.failures.push_back("never drew " + picture);
        return shown;
    }

    Checks& c;
    MainNode node;
    Folder folder;
    std::unique_ptr<dvb::BoardSession> ipad;
    Canvas canvas;
    std::optional<Display> display;
    bool open = false;
};

// Every pixel is another colour, and see-through towards the right if it is to be.
Painting many_colours(uint8_t seed, bool alpha = false, uint32_t width = kWide, uint32_t height = kHigh) {
    return painted(width, height, [&](uint32_t x, uint32_t y) {
        const uint8_t a = alpha ? uint8_t(255 - x) : 255;
        const auto most = [&](uint32_t v) { return uint8_t((v + seed) % 256 * a / 255 / 2); };
        return Rgba8{most(x), most(y * 2), most(x + y), a};
    }, alpha);
}

// A box that goes from left to right over a soft ground.
Painting moving_box(int i, bool alpha, uint32_t width = kWide, uint32_t height = kHigh) {
    const uint32_t left = 8 + uint32_t(i) * 8 % (width - 56);
    return painted(width, height, [&](uint32_t x, uint32_t y) {
        if (x >= left && x < left + 40 && y >= 8 && y < 40) return kOrange;
        if (alpha && x >= width / 2) return kGlass;
        return Rgba8{uint8_t(30 + x / 4), uint8_t(60 + y / 4), 120, 255};
    }, alpha);
}

// What the iPad tells the main node of an entity's picture.
const dv::PictureState* told(OpenBoard& b, const NodeDrawing& drawing) { return b.node.world().get<dv::PictureState>(drawing.entity); }

// The board step that the iPad's picture of it shows.
uint64_t shown_step(OpenBoard& b, const NodeDrawing& drawing) {
    const dv::render::NodePicture* picture = b.ipad->renderer()->scene().picture(drawing.entity);
    return picture ? picture->step : 0;
}

// Moves the iPad's view so far that nothing on the board is in it, and gives the view it had.
dv::ViewState look_elsewhere(dvb::BoardSession& ipad) {
    const dv::ViewState here = *ipad.world().get<dv::ViewState>(ipad.view_entity());
    dv::ViewState elsewhere = here;
    elsewhere.camera.x += 4 * kWidth;
    ipad.world().set(ipad.view_entity(), elsewhere);
    return here;
}

Painting hd_box(int i) { return moving_box(i, false, kHdWide, kHdHigh); }

std::vector<std::vector<std::byte>> hd_video(Checks& c) {
    HevcMaker maker(kHdWide, kHdHigh, false);
    std::vector<std::vector<std::byte>> video;
    for (int i = 0; i < kHdPictures; ++i) video.push_back(maker.encode(hd_box(i), i == 0));
    if (std::ranges::any_of(video, [](const auto& picture) { return picture.empty(); })) c.failures.push_back("no video was made");
    return video;
}

// An entity whose video the iPad decodes.
struct OpenVideo {
    explicit OpenVideo(Checks& checks) : c(checks), b(checks) {
        if (!b.open) return;
        drawing.emplace(b.node, b.ipad->board(), kCorner, dv::Vec2{kWide, kHigh});
        open = begins();
    }

    // The node's next picture of it.
    void put(Goes goes) {
        const Painting p = moving_box(pictures++, false);
        const auto hevc = maker.encode(p, goes == Goes::Anew);
        put_at = Clock::now();
        DVT_EXPECT(c, drawing->put_video(p, hevc, goes));
    }
    // From a beginning that the iPad asks for, until the iPad has decoded it.
    bool begins() {
        if (!DVT_EXPECT(c, b.until([&] { return drawing->beginning_wanted(); }))) return false;
        put(Goes::Anew);
        return DVT_EXPECT(c, b.until([&] { return told(b, *drawing) && told(b, *drawing)->video_ms > 0; }));
    }

    Checks& c;
    OpenBoard b;
    std::optional<NodeDrawing> drawing;
    HevcMaker maker{kVideoWide, kVideoHigh, false};
    int pictures = 0;
    Clock::time_point put_at;
    bool open = false;
};

void shows_a_video(Checks& c, bool alpha) {
    const std::string name = alpha ? "node-video-with-alpha" : "node-video";
    OpenBoard b(c);
    if (!b.open) return;
    NodeDrawing drawing(b.node, b.ipad->board(), kCorner, {kWide, kHigh});
    if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
    HevcMaker maker(kVideoWide, kVideoHigh, alpha);
    constexpr int kPictures = 60;
    for (int i = 0; i < kPictures; ++i) {
        const Painting p = moving_box(i, alpha);
        const auto hevc = maker.encode(p, i == 0);
        if (!DVT_EXPECT(c, !hevc.empty() && b.until([&] { return drawing.ready(); }))) return;
        DVT_EXPECT(c, drawing.put_video(p, hevc, i == 0 ? Goes::Anew : Goes::On));
    }
    const Painting last = moving_box(kPictures - 1, alpha);
    Error e;
    b.shows(name, [&](const Pixels& px) {
        e = error(px, last, kCorner);
        return e.average < kVideoError;
    });
    std::fprintf(stderr, "session report: %s: on average %.4f away from what was encoded, %.4f at most\n", name.c_str(), e.average, e.most);
    DVT_EXPECT(c, b.until([&] { return told(b, drawing) && told(b, drawing)->videos == 1 && told(b, drawing)->video_ms > 0; }));

    // Once it is still, its pixels come exactly, over what the video left.
    const Painting still = many_colours(3, alpha);
    DVT_EXPECT(c, drawing.put_exact(still, Goes::On));
    b.shows(name + "-sharp", shows_exactly(still));
}

} // namespace

void shows_what_a_node_draws_between_the_boards_ink(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    dv::World& w = b.node.world();
    NodeDrawing drawing(b.node, b.ipad->board(), kCorner, {kWide, kHigh});
    const dv::Id above = line(w, b.ipad->board(), {-200, 30}, {200, 30}, kInkBlue);
    if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
    const Painting p = painted(kWide, kHigh, [](uint32_t x, uint32_t) { return x < kWide / 2 ? kSolid : kGlass; }, true);
    DVT_EXPECT(c, drawing.put_exact(p, Goes::Anew));
    const dv::Vec4 red = dv::render::working_colour(kRed), glass = linear(kGlass);
    b.shows("node-picture-1-between-ink", [&](const Pixels& px) {
        return px.is_working({-50, -40}, linear(kSolid)) && px.is_working({50, -40}, over(glass, paper())) && px.is_working({-50, 0}, linear(kSolid)) &&
               px.is_working({50, 0}, over(glass, red)) && px.is({-50, 30}, kInkBlue) && px.is({50, 30}, kInkBlue) && px.is({-150, 0}, kRed);
    });
    w.destroy(above);

    dv::Placement at = *w.get<dv::Placement>(drawing.entity);
    at.pos.x += 200;
    w.set(drawing.entity, at);
    b.shows("node-picture-2-moved", shows_exactly(p, {kCorner.x + 200, kCorner.y}));
    w.destroy(drawing.entity);
    b.shows("node-picture-3-deleted", [](const Pixels& px) { return px.is({150, 0}, kRed) && px.is({150, -40}, kPaper); });
}

void a_nodes_picture_keeps_the_squares_that_did_not_change(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    NodeDrawing drawing(b.node, b.ipad->board(), kCorner, {kWide, kHigh});
    if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
    Painting now = many_colours(0, true);
    DVT_EXPECT(c, drawing.put_exact(now, Goes::Anew));
    if (!b.shows("node-squares-1", shows_exactly(now))) return;
    // Each one is another square, so what an older texture lacks has to come from the newest.
    for (uint32_t square : {0u, 5u, 11u, 0u, 7u}) {
        const Painting next = many_colours(uint8_t(40 + square), true);
        const dv::surface::Area a = dv::surface::square_area(kWide, kHigh, square);
        for (uint32_t y = a.y; y < a.y + a.height; ++y)
            std::copy_n(&next.rgba[(size_t(y) * kWide + a.x) * 4], size_t(a.width) * 4, &now.rgba[(size_t(y) * kWide + a.x) * 4]);
        DVT_EXPECT(c, drawing.put_exact(now, Goes::On, {square}));
        if (!b.shows("node-squares-2-changed", shows_exactly(now))) return;
    }
    // Half of a step's squares are never shown.
    const Painting before = now, whole = many_colours(200, true);
    DVT_EXPECT(c, drawing.put_exact(whole, Goes::On, {0, 1, 2, 3, 4, 5}, false));
    DVT_EXPECT(c, b.keeps_showing(200ms, shows_exactly(before)));
    DVT_EXPECT(c, drawing.put_exact(whole, Goes::On, {6, 7, 8, 9, 10, 11}));
    b.shows("node-squares-3-all-changed", shows_exactly(whole));
}

void shows_a_nodes_video(Checks& c) { shows_a_video(c, false); }
void shows_a_nodes_video_that_is_see_through(Checks& c) { shows_a_video(c, true); }

void draws_a_nodes_video_with_the_shader_that_the_node_sent(Checks& c) {
    using namespace dv::render;
    OpenBoard b(c);
    if (!b.open) return;
    dv::World& w = b.node.world();
    Shader all_green = *get_shader(w, w.get<SceneShaders>(b.ipad->board())->video);
    const std::string code = "#include <metal_stdlib>\nusing namespace metal;\nfragment float4 video_fragment() { return float4(0, 1, 0, 1); }\n";
    for (EntryPoint& entry : all_green.entries)
        if (entry.stage == Stage::Fragment) entry.msl = w.payloads().put(code.data(), code.size(), w.step_number());
    if (!give_scene(c, b.node, put(w, all_green))) return;

    NodeDrawing drawing(b.node, b.ipad->board(), kCorner, {kWide, kHigh});
    HevcMaker maker(kVideoWide, kVideoHigh, false);
    const Painting p = moving_box(0, false);
    const auto hevc = maker.encode(p, true);
    b.shows("node-video-with-the-nodes-shader", [&](const Pixels& px) {
        if (drawing.beginning_wanted()) drawing.put_video(p, hevc, Goes::Anew);
        return px.is_working({0, 40}, {0, 1, 0, 1});
    });
}

void an_entity_goes_to_a_node_and_back_without_a_gap(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    dv::World& w = b.node.world();
    const dv::Id image = green_image(w, b.ipad->board());
    if (!b.shows("to-a-node-1-drawn-here", shows_green)) return;

    NodeDrawing drawing(b.node, image);
    if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
    DVT_EXPECT(c, b.keeps_showing(200ms, shows_green));
    DVT_EXPECT(c, drawing.put_exact(all_teal(), Goes::Anew));
    DVT_EXPECT(c, b.keeps_showing(300ms, either));
    if (!b.shows("to-a-node-2-drawn-there", shows_teal)) return;
    DVT_EXPECT(c, b.until([&] { return told(b, drawing) != nullptr; }));

    w.remove<dv::RenderOn>(image);
    DVT_EXPECT(c, b.keeps_showing(300ms, either));
    b.shows("to-a-node-3-drawn-here-again", shows_green);
    DVT_EXPECT(c, b.until([&] { return told(b, drawing) == nullptr; }));
}

void a_nodes_picture_goes_with_its_wire_and_the_entity_always_shows_something(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    dv::World& w = b.node.world();
    // Drawn by the node from its first step on, so this iPad has never drawn it.
    const dv::Id image = green_image(w, b.ipad->board());
    for (const std::string time : {"wired-1", "wired-2-again"}) {
        NodeDrawing drawing(b.node, image);
        if (!b.shows(time + "-no-picture-yet", shows_green)) return;
        if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
        DVT_EXPECT(c, drawing.put_exact(all_teal(), Goes::Anew));
        if (!b.shows(time + "-the-nodes-picture", shows_teal)) return;
        DVT_EXPECT(c, b.until([&] { return told(b, drawing) != nullptr; }));
        // So long that the iPad has let go of what it drew the image with.
        uint64_t frames = 0;
        DVT_EXPECT(c, run_until(&b.node, *b.ipad, [&] {
            frames += b.display->draw();
            return frames > dv::render::kKeepRenderings + 30;
        }));

        w.remove<dv::StreamSink>(image);
        DVT_EXPECT(c, b.keeps_showing(300ms, either));
        if (!b.shows(time + "-wire-taken-away", shows_green)) return;
        DVT_EXPECT(c, b.ipad->renderer()->scene().picture(image) == nullptr);
        DVT_EXPECT(c, b.until([&] { return told(b, drawing) == nullptr; }));
    }
}

void a_nodes_picture_goes_with_its_wire_from_an_entity_that_only_shows_it(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    dv::World& w = b.node.world();
    const auto goes = [&](const std::string& how, auto take_away) {
        const dv::Id entity = w.create(b.ipad->board());
        w.set(entity, placed(kCorner.x, kCorner.y));
        NodeDrawing drawing(b.node, entity);
        if (!b.puts(drawing, how + "-1-the-nodes-picture", all_teal())) return;
        take_away(drawing);
        b.shows(how + "-2-paper", shows_paper);
        DVT_EXPECT(c, b.ipad->renderer()->scene().picture(entity) == nullptr);
    };
    goes("wire-and-render-on-removed", [&](NodeDrawing& drawing) {
        w.remove<dv::RenderOn>(drawing.entity);
        w.remove<dv::StreamSink>(drawing.entity);
    });
    goes("render-on-removed-before-the-wire", [&](NodeDrawing& drawing) {
        w.remove<dv::RenderOn>(drawing.entity);
        DVT_EXPECT(c, b.until([&] { return !b.ipad->world().has<dv::RenderOn>(drawing.entity); }));
        b.keeps_showing(50ms, [](const Pixels&) { return true; });
        w.remove<dv::StreamSink>(drawing.entity);
    });
    goes("stream-deleted", [&](NodeDrawing& drawing) { w.destroy(drawing.stream); });
}

void a_deleted_streams_picture_never_comes_back(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    dv::World& w = b.node.world();
    const dv::Id entity = w.create(b.ipad->board());
    w.set(entity, placed(kCorner.x, kCorner.y));
    NodeDrawing first(b.node, entity);
    if (!b.puts(first, "stream-replaced-1-the-first", many_colours(0))) return;

    // One more is whole on the iPad when the stream goes, and no frame has taken it.
    DVT_EXPECT(c, first.put_exact(all_teal(), Goes::On));
    b.steps_unseen(200ms);
    w.destroy(first.stream);
    DVT_EXPECT(c, run_until(&b.node, *b.ipad, [&] { return !b.ipad->world().has<dv::StreamEnd>(entity); }));
    if (!b.shows("stream-replaced-2-paper", shows_paper)) return;

    NodeDrawing second(b.node, entity);
    DVT_EXPECT(c, b.keeps_showing(300ms, shows_paper));
    const Painting next = many_colours(90);
    if (!b.puts(second, "stream-replaced-3-the-second", next)) return;

    // The first picture of one that is wired as soon as the one before is gone, which the iPad asks for once more at most.
    w.destroy(second.stream);
    DVT_EXPECT(c, run_until(&b.node, *b.ipad, [&] { return !b.ipad->world().has<dv::StreamEnd>(entity); }));
    NodeDrawing third(b.node, entity);
    int beginnings = 0;
    b.shows("stream-replaced-4-the-third", [&](const Pixels& px) {
        if (third.beginning_wanted()) beginnings += third.put_exact(all_teal(), Goes::Anew);
        return shows_teal(px);
    });
    DVT_EXPECT(c, beginnings <= 2);
}

void a_video_that_cannot_be_decoded_leaves_the_last_picture_and_asks_for_a_beginning(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    NodeDrawing drawing(b.node, b.ipad->board(), kCorner, {kWide, kHigh});
    if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
    const Painting good = many_colours(0), next = many_colours(90);
    DVT_EXPECT(c, drawing.put_exact(good, Goes::Anew));
    if (!b.shows("node-video-broken-1-before", shows_exactly(good))) return;
    const std::vector<std::byte> noise(400, std::byte(0x5a));
    DVT_EXPECT(c, drawing.put_video(next, noise, Goes::On));
    DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }));
    DVT_EXPECT(c, b.keeps_showing(100ms, shows_exactly(good)));
    DVT_EXPECT(c, b.until([&] { return told(b, drawing) && told(b, drawing)->failed; }));
    DVT_EXPECT(c, drawing.put_exact(next, Goes::Anew));
    b.shows("node-video-broken-2-begun-again", shows_exactly(next));
}

void decodes_nothing_that_is_out_of_view(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    NodeDrawing drawing(b.node, b.ipad->board(), kCorner, {kWide, kHigh});
    if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
    const Painting first = many_colours(0), newest = many_colours(90);
    float most = 0;
    b.node.world().on_set<dv::PictureState>([&](dv::World&, dv::Id, const dv::PictureState& state) { most = std::max(most, state.pictures_per_second); });
    DVT_EXPECT(c, drawing.put_exact(first, Goes::Anew));
    if (!b.shows("node-picture-in-view", shows_exactly(first))) return;
    // The iPad counts this picture in its next report, which may come after the frame that shows it.
    if (!DVT_EXPECT(c, b.until([&] { return most > 0; }))) return;

    const dv::ViewState here = look_elsewhere(*b.ipad);
    b.keeps_showing(300ms, [](const Pixels&) { return true; });
    if (!DVT_EXPECT(c, b.until([&] { return told(b, drawing) && told(b, drawing)->pictures_per_second == 0; }))) return;
    most = 0;
    int put = 0;
    const auto until = Clock::now() + 2s;
    b.until([&] {
        put += drawing.put_exact(many_colours(uint8_t(put)), Goes::On, {uint32_t(put % 12)});
        return Clock::now() >= until;
    });
    std::fprintf(stderr, "session report: out of view the iPad was sent %d pictures and showed %.0f a second\n", put, most);
    DVT_EXPECT(c, put > 0 && most == 0);
    DVT_EXPECT(c, !drawing.beginning_wanted());

    b.ipad->world().set(b.ipad->view_entity(), here);
    b.puts(drawing, "node-picture-in-view-again", newest);
}

void decodes_nothing_for_steps_without_a_frame(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    NodeDrawing drawing(b.node, b.ipad->board(), kCorner, {kWide, kHigh});
    if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
    const Painting before = many_colours(0), next = many_colours(90);
    DVT_EXPECT(c, drawing.put_exact(before, Goes::Anew));
    if (!b.shows("node-picture-frames-1-before", shows_exactly(before))) return;
    const uint64_t shown = shown_step(b, drawing);
    b.ipad->step();
    // By now its thread no longer waits for a record.
    std::this_thread::sleep_for(200ms);
    b.node.step();
    DVT_EXPECT(c, drawing.put_exact(next, Goes::On));
    std::this_thread::sleep_for(300ms);
    b.display->step();
    DVT_EXPECT(c, shown_step(b, drawing) == shown);
    b.shows("node-picture-frames-2-again", shows_exactly(next));
}

void decodes_nothing_while_dv_render_is_off(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    NodeDrawing drawing(b.node, b.ipad->board(), kCorner, {kWide, kHigh});
    if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
    const Painting before = many_colours(0), next = many_colours(90);
    DVT_EXPECT(c, drawing.put_exact(before, Goes::Anew));
    if (!b.shows("node-picture-render-off-1-before", shows_exactly(before))) return;
    const uint64_t shown = shown_step(b, drawing);
    b.ipad->world().enable_system("dv.render", false);
    run_for(&b.node, *b.ipad, 1s);
    DVT_EXPECT(c, drawing.put_exact(next, Goes::On));
    run_for(&b.node, *b.ipad, 300ms);
    b.ipad->world().enable_system("dv.render", true);
    DVT_EXPECT(c, b.display->step().has_value());
    DVT_EXPECT(c, shown_step(b, drawing) == shown);
    b.shows("node-picture-render-off-2-on-again", shows_exactly(next));
}

void a_decoder_closes_on_its_own_thread(Checks& c) {
    OpenVideo v(c);
    if (!v.open) return;
    decoders_closed();
    v.b.node.world().destroy(v.drawing->entity);
    std::vector<std::thread::id> closed;
    DVT_EXPECT(c, v.b.until([&] { return !(closed = decoders_closed()).empty(); }));
    DVT_EXPECT(c, std::ranges::find(closed, std::this_thread::get_id()) == closed.end());
}

void a_decoder_without_video_closes_after_a_while(Checks& c) {
    OpenVideo v(c);
    if (!v.open) return;
    for (bool in_view : {true, false}) {
        decoders_closed();
        const dv::ViewState here = in_view ? *v.b.ipad->world().get<dv::ViewState>(v.b.ipad->view_entity()) : look_elsewhere(*v.b.ipad);
        const auto from = Clock::now();
        if (!DVT_EXPECT(c, v.b.until([&] { return !decoders_closed().empty(); }))) return;
        const auto closed = Clock::now();
        std::fprintf(stderr, "session report: %s view the decoder closed %.1f s after the last picture was sent\n", in_view ? "in" : "out of",
                     std::chrono::duration<double>(closed - v.put_at).count());
        DVT_EXPECT(c, closed - v.put_at > 3s && closed - from < 6s);

        // A picture that builds on what it had finds no decoder, which is no failure of this iPad.
        v.b.ipad->world().set(v.b.ipad->view_entity(), here);
        v.put(Goes::On);
        if (!DVT_EXPECT(c, v.b.until([&] { return v.drawing->beginning_wanted(); }))) return;
        v.b.keeps_showing(700ms, [](const Pixels&) { return true; });
        DVT_EXPECT(c, !told(v.b, *v.drawing)->failed);
        if (!v.begins()) return;
    }
}

void a_still_picture_sends_nothing(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    NodeDrawing drawing(b.node, b.ipad->board(), kCorner, {kWide, kHigh});
    if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
    const Painting p = many_colours(0);
    DVT_EXPECT(c, drawing.put_exact(p, Goes::Anew));
    if (!b.shows("node-picture-still", shows_exactly(p))) return;
    if (!DVT_EXPECT(c, b.until([&] { return told(b, drawing) && told(b, drawing)->pictures_per_second > 0; }))) return;
    if (!DVT_EXPECT(c, b.until([&] { return told(b, drawing)->pictures_per_second == 0; }))) return;
    int written = 0;
    b.node.world().on_set<dv::PictureState>([&](dv::World&, dv::Id, const dv::PictureState&) { ++written; });
    b.keeps_showing(100ms, shows_exactly(p));
    written = 0;
    DVT_EXPECT(c, b.keeps_showing(1500ms, shows_exactly(p)));
    DVT_EXPECT(c, written == 0);
}

// Without the shader for video, which comes with the scene, the iPad takes nothing from a stream.
void a_nodes_picture_that_comes_before_the_scene_is_asked_for_again(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    const dv::Id board = ready_board(c, node, *ipad);
    if (!board) return;
    Display display(c, *ipad);
    std::optional<Pixels> frame;
    const auto until = [&](auto done) {
        return DVT_EXPECT(c, run_until(&node, *ipad, [&] {
            frame = display.step();
            return done();
        }));
    };
    NodeDrawing drawing(node, board, kCorner, {kWide, kHigh});
    const auto arrived = [&] {
        const dv::StreamState* state = ipad->world().get<dv::StreamState>(drawing.entity);
        return state && state->newest > 0;
    };
    if (!until([&] { return drawing.beginning_wanted(); })) return;
    DVT_EXPECT(c, drawing.put_exact(many_colours(0), Goes::Anew));
    if (!until(arrived)) return;
    DVT_EXPECT(c, !drawing.beginning_wanted());

    // Nothing takes from the stream before the display's next step, which then has all of the scene.
    if (!shows_a_board(c, node, *ipad, canvas, "node-picture-early-1-scene")) return;
    DVT_EXPECT(c, !drawing.beginning_wanted());
    if (!until([&] { return drawing.beginning_wanted(); })) return;
    const Painting again = many_colours(90);
    DVT_EXPECT(c, drawing.put_exact(again, Goes::Anew));
    until([&] { return frame && shows_exactly(again)(*frame); });
    expect_frame(c, frame, "node-picture-early-2-put-again", shows_exactly(again));
}

void a_nodes_picture_goes_on_after_the_background(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    NodeDrawing drawing(b.node, b.ipad->board(), kCorner, {kWide, kHigh});
    if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
    const Painting before = many_colours(0), after = many_colours(90);
    DVT_EXPECT(c, drawing.put_exact(before, Goes::Anew));
    if (!b.shows("node-picture-background-1-before", shows_exactly(before))) return;
    b.ipad->suspend();
    run_for(&b.node, *b.ipad, 200ms);
    b.ipad->resume();
    b.shows("node-picture-background-2-back", shows_exactly(before));
    b.puts(drawing, "node-picture-background-3-goes-on", after);
}

void a_touch_on_a_nodes_picture_says_the_step_it_showed(Checks& c) {
    using namespace dv::input;
    OpenBoard b(c);
    if (!b.open) return;
    dv::World& w = b.node.world();
    NodeDrawing drawing(b.node, b.ipad->board(), kCorner, {kWide, kHigh});
    w.set(drawing.entity, Gestures{gesture_bit(GestureKind::Tap)});
    w.set(drawing.entity, dv::SendTo<Tap>{dv::kMainMachine});
    if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
    const Painting p = many_colours(0);
    const uint64_t drawn_in = w.step_number();
    DVT_EXPECT(c, drawing.put_exact(p, Goes::Anew));
    if (!b.shows("node-picture-touched", shows_exactly(p))) return;
    b.keeps_showing(100ms, shows_exactly(p));

    std::vector<uint64_t> heard;
    w.on<Tap>([&](dv::World&, dv::Id id, const Tap& tap) {
        if (id == drawing.entity) heard.push_back(tap.step);
    });
    b.ipad->frame_shown();
    for (Phase phase : {Phase::Down, Phase::Up}) b.ipad->feed(touch(phase, 1, kWidth / 2, kHeight / 2 - 40, phase == Phase::Up ? kSampleGapNs : 0), Source::Finger);
    if (!DVT_EXPECT(c, b.until([&] { return !heard.empty(); }))) return;
    std::fprintf(stderr, "session report: the main node drew the picture in step %llu, and heard of a tap on step %llu of it in step %llu\n",
                 static_cast<unsigned long long>(drawn_in), static_cast<unsigned long long>(heard.front()), static_cast<unsigned long long>(w.step_number()));
    DVT_EXPECT(c, heard == std::vector<uint64_t>{drawn_in});
}

void a_picture_is_drawn_over_only_once_no_frame_can_show_it(Checks& c) {
    std::string error;
    const auto device = dv::render::MetalDevice::open(&error);
    if (!DVT_EXPECT(c, device != nullptr)) return;
    MainNode node;
    const auto gpu = media_gpu(c, node, *device);
    if (!gpu) return;
    dv::render::SurfaceTextures textures(gpu);
    dv::surface::Follower follower(textures);
    dv::surface::Head head = beginning(dv::surface::kSquare, dv::surface::kSquare);
    // The node's next picture, and the texture of it that the iPad's next frame shows.
    const auto next_frame = [&]() -> void* {
        ++head.step;
        const Painting p = many_colours(uint8_t(head.step), false, dv::surface::kSquare, dv::surface::kSquare);
        DVT_EXPECT(c, follower.take(exact_record(p, head, {0})));
        head.begins = false;
        const auto shown = textures.take();
        return DVT_EXPECT(c, shown.has_value()) ? shown->texture : nullptr;
    };
    void* first = next_frame();
    void* second = next_frame();
    // Now the GPU may still have both frames to do.
    void* third = next_frame();
    DVT_EXPECT(c, third != first && third != second);
    DVT_EXPECT(c, next_frame() == first);
}

// A media thread opens the decoder, compiles the shader and decodes a whole video, while frames ask for the newest picture all the time.
void a_frame_never_waits_for_the_picture_that_is_decoded(Checks& c) {
    std::string error;
    const auto device = dv::render::MetalDevice::open(&error);
    if (!DVT_EXPECT(c, device != nullptr)) return;
    MainNode node;
    const auto gpu = media_gpu(c, node, *device);
    if (!gpu) return;
    dv::render::SurfaceTextures textures(gpu);
    const auto video = hd_video(c);

    struct Span {
        Clock::time_point from, to;
        double ms() const { return std::chrono::duration<double, std::milli>(to - from).count(); }
    };
    std::vector<Span> pictures, asked;
    std::atomic<bool> over = false;
    std::thread media([&] {
        dv::surface::Follower follower(textures);
        dv::surface::Head head = beginning(kHdWide, kHdHigh);
        for (const auto& hevc : video) {
            const auto from = Clock::now();
            if (!follower.take(video_record(head, uint32_t(head.step), hevc))) break;
            pictures.push_back({from, Clock::now()});
            head.begins = false;
            ++head.step;
        }
        over = true;
    });
    while (!over) {
        const auto from = Clock::now();
        textures.take();
        textures.work();
        asked.push_back({from, Clock::now()});
        std::this_thread::sleep_for(100us);
    }
    media.join();
    if (!DVT_EXPECT(c, pictures.size() == video.size())) return;

    // One that a single call spent much of its time waiting for; now and then the machine itself stops a thread that long.
    const auto waited_for = [&](const Span& picture) {
        return std::ranges::any_of(asked, [&](const Span& call) { return std::min(call.to, picture.to) - std::max(call.from, picture.from) > (picture.to - picture.from) / 4; });
    };
    const auto waited = std::ranges::count_if(pictures, waited_for);
    std::fprintf(stderr, "session report: the first picture took %.1f ms and the last %.1f ms, while %zu calls asked for the newest, the longest for %.2f ms; %d of %zu pictures were waited for\n",
                 pictures.front().ms(), pictures.back().ms(), asked.size(), std::ranges::max_element(asked, {}, &Span::ms)->ms(), int(waited), pictures.size());
    DVT_EXPECT(c, !waited_for(pictures.front()));
    DVT_EXPECT(c, waited < kHdPictures / 4);
}

// What a video of 720p costs the steps beside it: no wait for its pictures, and little work of their own.
void a_step_does_not_wait_for_a_nodes_video(Checks& c) {
    OpenBoard b(c);
    if (!b.open) return;
    NodeDrawing drawing(b.node, b.ipad->board(), {-640, -360}, {kHdWide, kHdHigh});
    if (!DVT_EXPECT(c, b.until([&] { return drawing.beginning_wanted(); }))) return;
    const Painting painting = hd_box(0);
    const auto video = hd_video(c);

    // They come while the iPad takes hardly a step: one that decoded them itself would show them one by one, or take as long as they do.
    for (const auto& picture : video) {
        b.node.step();
        DVT_EXPECT(c, drawing.put_video(painting, picture, &picture == &video.front() ? Goes::Anew : Goes::On));
    }
    const uint64_t newest = b.node.world().step_number();
    // Counted from the first that shows one, as compiling the shader for it can take CI's simulator 8 s.
    int steps = 0;
    double longest = 0;
    const auto latest = Clock::now() + kPatience;
    do {
        std::this_thread::sleep_for(400ms);
        const auto from = Clock::now();
        b.ipad->step([&] { return b.display->frame(); });
        longest = std::max(longest, std::chrono::duration<double, std::milli>(Clock::now() - from).count());
        steps += shown_step(b, drawing) != 0;
    } while (shown_step(b, drawing) != newest && steps < kHdPictures / 2 && Clock::now() < latest);
    DVT_EXPECT(c, shown_step(b, drawing) == newest);
    if (!DVT_EXPECT(c, b.until([&] { return told(b, drawing) && told(b, drawing)->video_ms > 0; }))) return;
    const double all_of_them = kHdPictures * double(told(b, drawing)->video_ms);
    std::fprintf(stderr, "session report: %d pictures of a video took %.1f ms to decode, and step %d showed the last; the longest step took %.2f ms\n", kHdPictures, all_of_them,
                 steps, longest);
    // CI's simulator alone has held one step for 100 ms, with a still board and no video.
    DVT_EXPECT(c, longest < std::min(all_of_them / 2, 30 * kFrame * 1000));

    // The steps of one second at the display's rate: all their time, which is mostly the wait for the GPU, and the thread's own.
    struct Times {
        double median, late, own;
        int drawn = 0;
    };
    const auto a_second = [&](bool plays) {
        std::vector<double> ms, own;
        Times t{};
        const auto began = Clock::now();
        for (int i = 0; i < int(kRefresh); ++i) {
            std::this_thread::sleep_until(began + std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(i * kFrame)));
            b.node.step();
            const int picture = i / 2 % kHdPictures;
            if (plays && i % 2 == 0) drawing.put_video(painting, video[size_t(picture)], picture == 0 ? Goes::Anew : Goes::On);
            const auto from = Clock::now();
            const uint64_t own_from = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID);
            t.drawn += b.ipad->step([&] { return b.display->frame(); }).has_value();
            own.push_back(double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - own_from) * 1e-6);
            ms.push_back(std::chrono::duration<double, std::milli>(Clock::now() - from).count());
        }
        std::ranges::sort(ms);
        std::ranges::sort(own);
        t.median = ms[ms.size() / 2];
        t.late = ms[ms.size() * 95 / 100];
        t.own = own[own.size() / 2];
        return t;
    };
    const Times still = a_second(false), playing = a_second(true);
    if (!DVT_EXPECT(c, b.until([&] { return told(b, drawing) && told(b, drawing)->video_ms > 0; }))) return;
    const float decoding = told(b, drawing)->video_ms;
    std::fprintf(stderr, "session report: a step takes %.2f ms (95%%: %.2f, its own %.2f, %d frames) beside a still board, %.2f ms (95%%: %.2f, its own %.2f, %d frames) beside a 720p video at 60 a second, whose pictures take %.2f ms each\n",
                 still.median, still.late, still.own, still.drawn, playing.median, playing.late, playing.own, playing.drawn, decoding);
    DVT_EXPECT(c, playing.own < still.own + 1);
    DVT_EXPECT(c, playing.late < 4 * kFrame * 1000);
}

namespace {

// The board's film, with a line of ink over it.
dv::Id film_on(Checks& c, OpenBoard& b) {
    dv::World& w = b.node.world();
    const std::vector<char> file = read_file(c.resources + "/colours.mp4");
    if (!DVT_EXPECT(c, !file.empty())) return {};
    const dv::Id film = dv::video::create(w, file.data(), file.size(), placed(-480, -300), b.ipad->board());
    line(w, b.ipad->board(), {-500, -200}, {0, -200}, kInkBlue);
    return film;
}

auto film_shows(dv::Vec4 colour) {
    return [colour](const Pixels& px) { return away(px, {-300, -250}, dv::render::working_colour(colour)) < kVideoError; };
}

// While the app is away iPadOS takes its decoders, and one that is asked then gives nothing until it is opened again.
struct Decoders {
    std::atomic<bool> away = false;
    std::atomic<int> begun = 0, begun_away = 0, opened = 0;
};

class TakenDecoder final : public dv::render::PictureDecoder {
public:
    TakenDecoder(Decoders& all, std::unique_ptr<PictureDecoder> real) : all_(all), real_(std::move(real)) {}
    Opened open(const dv::video::File& file, std::span<const std::byte> bytes) override {
        ++all_.opened;
        taken_ = false;
        return real_->open(file, bytes);
    }
    std::shared_ptr<const dv::render::DecodedPicture> decode(size_t picture, std::optional<uint32_t> halvings) override {
        ++all_.begun;
        all_.begun_away += all_.away;
        std::this_thread::sleep_for(20ms);
        taken_ = taken_ || all_.away;
        return taken_ ? nullptr : real_->decode(picture, halvings);
    }

private:
    Decoders& all_;
    const std::unique_ptr<PictureDecoder> real_;
    bool taken_ = false;
};

} // namespace

// The main node only puts the file on the board; the iPad decodes it, beside a video that a node sends.
void shows_a_video_of_the_board_and_tells_how_many_it_decodes(Checks& c) {
    OpenVideo v(c);
    if (!v.open) return;
    dv::World& w = v.b.node.world();
    const dv::Id film = film_on(c, v.b);
    if (!film) return;
    const auto beside_it = [](const Pixels& px) { return px.is({-300, -200}, kInkBlue) && px.is({-490, -250}, kPaper); };
    v.b.shows_video("board-video-1-red", [&](const Pixels& px) { return film_shows({1, 0, 0, 1})(px) && beside_it(px); });
    dv::video::seek(w, film, 0.25);
    v.b.shows_video("board-video-2-blue", [&](const Pixels& px) { return film_shows({0, 0, 1, 1})(px) && beside_it(px); });
    dv::video::loop(w, film, true);
    dv::video::play(w, film, true);
    DVT_EXPECT(c, v.b.until_video([&] {
        if (v.drawing->ready()) v.put(v.drawing->beginning_wanted() ? Goes::Anew : Goes::On);
        return told(v.b, *v.drawing)->videos == 2;
    }));
}

// A picture that fails twice is left out, so one that is asked for in the background could be missing for good.
void a_video_of_the_board_decodes_nothing_in_the_background_and_goes_on_after_it(Checks& c) {
    Decoders decoders;
    OpenBoard b(c, [&](auto real) { return std::make_unique<TakenDecoder>(decoders, std::move(real)); });
    if (!b.open) return;
    const dv::Id film = film_on(c, b);
    if (!film || !b.shows_video("board-video-away-0-red", film_shows({1, 0, 0, 1}))) return;
    const int opened = decoders.opened;
    bool asked = false;
    for (const auto end = Clock::now() + kPatience; !asked && Clock::now() < end; std::this_thread::sleep_for(kTick)) {
        b.node.step();
        b.ipad->step([&] { asked = true; return dvb::BoardRenderer::Frame{}; });
    }
    if (!DVT_EXPECT(c, asked)) return;
    dv::video::seek(b.node.world(), film, 0.25);
    if (!b.shows_video("board-video-missed-blue", film_shows({0, 0, 1, 1}))) return;
    DVT_EXPECT(c, decoders.opened == opened);
    // The app is left while the way to a picture far from its key picture is under way.
    const auto away_during = [&](double seek, auto&& leave) {
        const int before = decoders.begun;
        dv::video::seek(b.node.world(), film, seek);
        if (!DVT_EXPECT(c, b.until_video([&] { return decoders.begun > before + 1; }))) return;
        leave();
        decoders.begun_away = 0;
        decoders.away = true;
        run_for(&b.node, *b.ipad, 500ms);
        DVT_EXPECT(c, decoders.begun_away <= 1);
        decoders.away = false;
    };
    // At first it still sends what was changed, in steps without a frame.
    away_during(0.45, [&] { b.ipad->step(); });
    b.shows_video("board-video-away-1-magenta", film_shows({1, 0, 1, 1}));
    away_during(0.95, [&] { b.ipad->suspend(); });
    b.ipad->resume();
    b.shows_video("board-video-away-2-black", film_shows({0, 0, 0, 1}));
    DVT_EXPECT(c, !b.ipad->world().has<dv::RenderFailure>(film));
}

} // namespace dvt
