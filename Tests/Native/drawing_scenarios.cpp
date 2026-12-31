#include <algorithm>
#include <cmath>
#include <filesystem>
#include <iterator>
#include <numbers>
#include <optional>
#include <string>
#include <thread>
#include <vector>

#include "../../Bridge/DaVinciBridge.hpp"
#include "davinci/lib/ink.hpp"
#include "davinci/lib/lasso.hpp"
#include "davinci/lib/machines.hpp"
#include "davinci/lib/media.hpp"
#include "davinci/lib/text.hpp"
#include "davinci/render/shader.hpp"
#include "drawing.hpp"

// The iPad's tree drawn by the core's renderer on the simulator's GPU, checked by pixels the tests work out.
namespace dvt {

namespace {

using namespace dv::render;

constexpr float kGlyphSize = 96;
constexpr int kLeastGlyphPixels = 200;
constexpr const char* kFont = "InterVariable.ttf";
constexpr uint8_t kGreen[3] = {40, 160, 90};

// How far a test moves the board's one line down.
constexpr double kMoved = 100;

double line_y(dv::World& w) { return w.get<dv::Placement>(strokes_of(w).front())->pos.y; }

void move_line(dv::World& w) {
    const dv::Id line = strokes_of(w).front();
    dv::Placement at = *w.get<dv::Placement>(line);
    at.pos.y += kMoved;
    w.set(line, at);
}

// Records a sum that takes the iPad's GPU at least this long, which goes to the GPU with the next frame.
bool slow_the_next_frame(Checks& c, MetalDevice& device, Clock::duration at_least) {
    constexpr uint32_t kFirstTurns = 1u << 18, kMostTurns = 1u << 30;
    const std::string source = R"(#include <metal_stdlib>
using namespace metal;
kernel void sum(device uint* turns [[buffer(0)]]) {
    uint x = 1;
    for (uint n = turns[0]; n > 0; --n) {
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
    }
    turns[1] = x;
})";
    Shader shader;
    shader.entries = {{"sum", Stage::Compute, {1, 1, 1}, {}}};
    shader.params = {{"turns", ParamKind::StorageRW}};
    Pipeline state;
    state.compute = "sum";
    std::string error;
    const DeviceHandle pipeline = device.create_pipeline({&shader, {{Stage::Compute, "sum", std::as_bytes(std::span(source))}}, &state, {}, false}, &error);
    const DeviceHandle turns = device.create_buffer({2 * sizeof(uint32_t), kUseStorage});
    if (!pipeline || !turns) c.failures.push_back("no slow work for the GPU: " + error);
    bool slow = false;
    for (uint32_t n = kFirstTurns; pipeline && turns && !slow && n < kMostTurns; n *= 2) {
        const auto record = [&] {
            device.write_buffer(turns, 0, std::as_bytes(std::span(&n, 1)));
            Call call;
            call.action = Action::Dispatch;
            call.pipeline = pipeline;
            call.bindings = {{&shader.params[0], turns, 0, 2 * sizeof(uint32_t)}};
            call.counts[0] = 1;
            device.execute(call);
        };
        const auto looks_slow = [&] {
            record();
            const auto began = Clock::now();
            return device.submit(&error) && Clock::now() - began > at_least;
        };
        // Short work can look slow once, when the machine stalls.
        slow = looks_slow() && looks_slow();
        if (slow) record();
    }
    device.destroy(pipeline);
    device.destroy(turns);
    return DVT_EXPECT(c, slow);
}

bool shows_the_moved_line(const Pixels& px) { return px.is({0, float(kMoved)}, kRed) && px.is({0, 0}, kPaper); }

// How many of the columns around a point have the lasso's blue in them, a few pixels up or down.
constexpr int kColumns = 40;

int blue_columns(const Pixels& px, dv::Vec2 around) {
    int blue = 0;
    for (int x = -kColumns / 2; x < kColumns / 2; ++x)
        for (int y = -3; y <= 3; ++y) {
            const dv::Vec4 p = px.at({around.x + float(x), around.y + float(y)});
            if (p.z < p.x + 0.3f) continue;
            ++blue;
            break;
        }
    return blue;
}

enum class Away { InTheForeground, InTheBackground };

// The open app loses its main node, a stroke is drawn meanwhile, and once the main node is back both have the stroke, once.
void draws_through_a_drop(Checks& c, Away away, const std::string& name) {
    const auto picture = [&](const char* what) { return name + "-" + what; };
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    if (!shows_a_board(c, node, *ipad, canvas, picture("1-before").c_str())) return;
    const std::string address = node.address();
    node.stop();
    if (!DVT_EXPECT(c, run_until(nullptr, *ipad, [&] { return !ipad->joined(); }))) return;

    const PencilLine pencil{{kWidth / 2.0f - 200, kHeight / 2.0f + 150}, {kWidth / 2.0f + 200, kHeight / 2.0f + 250}};
    const auto shows_its_start = [](const Pixels& px) { return shows_the_left_board(px) && px.is({-100, 175}, kBlack); };
    const auto shows_all_of_it = [&](const Pixels& px) { return shows_its_start(px) && px.is({100, 225}, kBlack); };
    ipad->frame_shown();
    pencil.begin(*ipad);
    dv::Id stroke;
    for (dv::Id id : strokes_of(ipad->world()))
        if (id.device() == ipad->machine().device()) stroke = id;
    if (!DVT_EXPECT(c, bool(stroke))) return;
    if (!draw_until(c, nullptr, *ipad, canvas, picture("2-stroke-being-drawn").c_str(), shows_its_start)) return;
    pencil.finish(*ipad);
    if (!draw_until(c, nullptr, *ipad, canvas, picture("3-stroke-finished").c_str(), shows_all_of_it)) return;
    DVT_EXPECT(c, !ipad->joined() && !ipad->drained());
    // There is no one to wait for, so the background suspends at once.
    DVT_EXPECT(c, ipad->ready_to_suspend());
    if (away == Away::InTheBackground) {
        ipad->suspend();
        run_for(nullptr, *ipad, std::chrono::milliseconds(200));
        ipad->resume();
        if (!draw_until(c, nullptr, *ipad, canvas, picture("4-from-the-background").c_str(), shows_all_of_it)) return;
    }

    // The same main node, from its saved board; nobody tells the iPad.
    node.start(address);
    if (!give_scene(c, node) || !settle(c, node, *ipad)) return;
    dv::World& w = node.world();
    DVT_EXPECT(c, run_until(&node, *ipad, [&] {
        const dv::ink::Stroke* there = w.get<dv::ink::Stroke>(stroke);
        const dv::ink::Stroke* here = ipad->world().get<dv::ink::Stroke>(stroke);
        return there && here && there->complete && there->outline == here->outline && w.payloads().get(there->outline);
    }));
    DVT_EXPECT(c, w.parent(stroke) == dv::machines::board_of(w, ipad->machine()));
    DVT_EXPECT(c, strokes_of(w).size() == 2 && strokes_of(ipad->world()).size() == 2);
    draw_until(c, &node, *ipad, canvas, picture("5-back").c_str(), shows_all_of_it);
}

} // namespace

void near_view_follows_the_session_board(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    const dv::Id board = ready_board(c, node, *ipad);
    if (!board || !give_scene(c, node)) return;
    Canvas canvas(c, *ipad);
    if (!ipad->renderer()) return;
    auto& scene = ipad->renderer()->scene();
    scene.atlas().at_most(6 << 20);
    dv::World& w = node.world();
    w.set(board, dv::board::Background{kPaper});
    const auto stroke = [&](int n) {
        std::vector<dv::ink::Sample> points;
        for (int i = 0; i <= 40; ++i)
            points.push_back({float(i - 20), 20 * std::sin(float(i * (std::abs(n) % 7 + 3)) / 10) + float(n) / 100, 0.5f, float(i) * 8});
        dv::ink::Brush brush;
        brush.color = kRed;
        brush.size = kStrokeSize;
        return dv::ink::create(w, points, brush, {}, placed(n * 100, 0), board);
    };
    std::vector<dv::Id> row;
    for (int n = -30; n <= 30; ++n) row.push_back(stroke(n));
    const auto drawn = [&](dv::Id id) {
        for (const uint32_t item : scene.order()) {
            const auto& e = scene.elements()[scene.items()[item].element];
            if ((uint64_t(e.id[0]) | uint64_t(e.id[1]) << 32) == id.v) return true;
        }
        return false;
    };
    const auto frame_until = [&](auto done) {
        return run_until(&node, *ipad, [&] { canvas.draw(); return done(); });
    };
    if (!DVT_EXPECT(c, frame_until([&] { return std::all_of(row.begin(), row.end(), drawn); }))) return;
    for (int n = -400; n < -30; ++n) stroke(n);
    dv::Id far;
    for (int n = 31; n <= 400; ++n) {
        const dv::Id id = stroke(n);
        if (n == 400) far = id;
    }
    dv::ViewState view;
    view.zoom = 0.01f;
    ipad->world().set(ipad->view_entity(), view);
    if (!DVT_EXPECT(c, frame_until([&] { return scene.atlas().half_full(); }))) return;
    view.zoom = 1;
    ipad->world().set(ipad->view_entity(), view);
    if (!DVT_EXPECT(c, frame_until([&] { return drawn(row[30]) && !drawn(far); }))) return;
    view.camera.x = 40000;
    ipad->world().set(ipad->view_entity(), view);
    if (!DVT_EXPECT(c, frame_until([&] { return drawn(far); }))) return;
    draw_until(c, &node, *ipad, canvas, "near-view-far", [](const Pixels& px) { return px.is({0, 4}, kRed); });
    switch_board(node, *ipad, kSecondBoard);
    const dv::Id next = ready_board(c, node, *ipad);
    if (!next || !give_scene(c, node)) return;
    DVT_EXPECT(c, ipad->renderer()->scene().size() == 0);
    const dv::Id fresh = line(node.world(), next, {-100, 0}, {100, 0}, kRed);
    DVT_EXPECT(c, frame_until([&] { return ipad->world().alive(fresh) && ipad->renderer()->scene().size() == 1; }));
}

void draws_what_the_main_node_makes_with_its_scene_over_the_boards_background(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    const dv::Id board = ready_board(c, node, *ipad);
    if (!board) return;
    ipad->set_screen({float(kWidth), float(kHeight)}, 1, kRefresh);
    Canvas canvas(c, *ipad);
    dv::World& w = node.world();
    if (!give_scene(c, node)) return;
    w.set(board, dv::board::Background{kPaper});

    line(w, board, {-400, -250}, {400, -250}, kRed);
    const std::vector<char> font = read_file(c.resources + "/" + kFont);
    if (!DVT_EXPECT(c, !font.empty())) return;
    dv::text::Style style;
    style.size = kGlyphSize;
    style.color = kInkBlue;
    dv::text::create(w, "DaVinci", dv::text::add_font(w, font.data(), font.size()), style, placed(-400, -180), board);
    constexpr uint32_t kImageWidth = 240, kImageHeight = 160;
    std::vector<uint8_t> green;
    for (uint32_t i = 0; i < kImageWidth * kImageHeight; ++i) green.insert(green.end(), {kGreen[0], kGreen[1], kGreen[2], 255});
    const std::vector<std::byte> file = png(green, kImageWidth, kImageHeight);
    dv::image::create(w, file.data(), file.size(), placed(-400, 60), board);

    const dv::Vec4 image_colour{kGreen[0] / 255.0f, kGreen[1] / 255.0f, kGreen[2] / 255.0f, 1};
    const auto glyph_pixels = [](const Pixels& px) {
        int covered = 0;
        for (float y = -180; y < -40; ++y)
            for (float x = -400; x < 100; ++x) covered += px.is({x, y}, kInkBlue) ? 1 : 0;
        return covered;
    };
    const auto frame = draw_until(c, &node, *ipad, canvas, "board-from-the-main-node", [&](const Pixels& px) {
        return px.is({0, -250}, kRed) && px.is({-280, 140}, image_colour) && glyph_pixels(px) > kLeastGlyphPixels;
    });
    if (!frame) return;
    DVT_EXPECT(c, frame->is({0, -250 + 4 * kStrokeSize}, kPaper));
    DVT_EXPECT(c, frame->is({-400 - 3 * kStrokeSize, -250}, kPaper));
    DVT_EXPECT(c, frame->is({300, 300}, kPaper));

    // Ink drawn on the iPad joins what the main node made.
    ipad->frame_shown();
    const PencilLine under{{kWidth / 2.0f - 60, kHeight / 2.0f + 60}, {kWidth / 2.0f + 380, kHeight / 2.0f + 200}};
    under.begin(*ipad);
    under.finish(*ipad);
    draw_until(c, &node, *ipad, canvas, "board-with-ink-drawn-on-the-ipad", [&](const Pixels& px) {
        return px.is({160, 130}, kBlack) && px.is({0, -250}, kRed) && px.is({-280, 140}, image_colour) && glyph_pixels(px) > kLeastGlyphPixels;
    });
}

void draws_on_while_its_main_node_is_away(Checks& c) { draws_through_a_drop(c, Away::InTheForeground, "away"); }

void draws_on_through_the_background_while_its_main_node_is_away(Checks& c) { draws_through_a_drop(c, Away::InTheBackground, "away-background"); }

void shows_no_board_until_its_main_node_is_there(Checks& c) {
    MainNode node;
    Folder folder;
    const std::string address = node.address(), endpoint = node.endpoint();
    {
        auto ipad = open_at_canvas_size(folder, endpoint);
        Canvas canvas(c, *ipad);
        if (!shows_a_board(c, node, *ipad, canvas, "opened-1-before-closing")) return;
    }
    // The app was closed, and all it kept is the key's files.
    for (const auto& file : std::filesystem::recursive_directory_iterator(folder.path))
        if (file.is_regular_file() && file.path().parent_path().filename() != "identity") c.failures.push_back("the app kept " + file.path().string());
    node.stop();

    auto ipad = open_at_canvas_size(folder, endpoint);
    Canvas canvas(c, *ipad);
    if (!DVT_EXPECT(c, run_until(nullptr, *ipad, [&] { return !ipad->problem().empty(); }))) return;
    DVT_EXPECT(c, ipad->problem().starts_with("The cluster can't be reached from here."));
    DVT_EXPECT(c, !ipad->joined() && ipad->board_id() == 0);
    const PencilLine ignored{{kWidth / 2.0f - 200, kHeight / 2.0f}, {kWidth / 2.0f + 200, kHeight / 2.0f}};
    ignored.begin(*ipad);
    ignored.finish(*ipad);
    DVT_EXPECT(c, strokes_of(ipad->world()).empty());
    if (!draw_until(c, nullptr, *ipad, canvas, "opened-2-no-main-node", [](const Pixels& px) {
        const dv::Vec4 paper = px.at({0, 100});
        const dv::Vec4 middle = px.at({0, 0});
        return middle.x == paper.x && middle.y == paper.y && middle.z == paper.z;
    })) return;

    node.start(address);
    if (!give_scene(c, node)) return;
    if (!draw_until(c, &node, *ipad, canvas, "opened-3-main-node-there", shows_the_left_board)) return;
    DVT_EXPECT(c, ipad->joined() && ipad->problem().empty() && ipad->board_id() == kFirstBoard);
    DVT_EXPECT(c, strokes_of(node.world()).size() == 1 && strokes_of(ipad->world()).size() == 1);
}

void draws_whichever_board_the_main_node_has_open(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    // The app draws from its first frame, before it knows its board.
    Canvas canvas(c, *ipad);
    if (!DVT_EXPECT(c, canvas.draw().has_value())) return;
    Display display(c, *ipad);
    const struct {
        uint64_t id;
        dv::Vec4 ink;
        const char* picture;
    } boards[] = {{kFirstBoard, kRed, "first-board"}, {kSecondBoard, kInkBlue, "second-board"}, {kFirstBoard, kRed, "first-board-again"}};
    for (const auto& board : boards) {
        const bool running = ipad->board_id() != 0;
        if (running) switch_board(node, *ipad, board.id);
        if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return canvas.draw() && ipad->board_id() == board.id; }))) return;
        const dv::Id entity = ready_board(c, node, *ipad);
        if (!entity || !give_scene(c, node)) return;
        ipad->set_screen({float(kWidth), float(kHeight)}, 1, kRefresh);
        node.world().set(entity, dv::board::Background{kPaper});
        if (strokes_of(node.world()).empty()) line(node.world(), entity, {-200, 0}, {200, 0}, board.ink);
        const auto shows_it = [&](const Pixels& px) { return px.is({0, 0}, board.ink) && px.is({0, 100}, kPaper); };
        if (!draw_until(c, &node, *ipad, canvas, board.picture, shows_it)) return;
        expect_frame(c, display.step(), board.picture + std::string("-drawn-by-a-step"), shows_it);
        DVT_EXPECT(c, strokes_of(ipad->world()).size() == 1);
    }
}

void draws_a_pencil_stroke_as_it_is_drawn(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    const dv::Id board = ready_board(c, node, *ipad);
    if (!board) return;
    ipad->set_screen({float(kWidth), float(kHeight)}, 1, kRefresh);
    if (!give_scene(c, node)) return;
    node.world().set(board, dv::board::Background{kPaper});
    Canvas canvas(c, *ipad);
    if (!draw_until(c, &node, *ipad, canvas, "empty-board", [&](const Pixels& px) { return px.is({0, 0}, kPaper); })) return;
    ipad->frame_shown();

    const PencilLine stroke{{kWidth / 2.0f - 200, kHeight / 2.0f - 100}, {kWidth / 2.0f + 200, kHeight / 2.0f + 100}};
    stroke.begin(*ipad);
    // Ink under the Pencil's path so far, before it lifts.
    if (!draw_until(c, &node, *ipad, canvas, "pencil-stroke-being-drawn", [&](const Pixels& px) { return px.is({-100, -50}, kBlack); })) return;
    stroke.finish(*ipad);
    const auto done = draw_until(c, &node, *ipad, canvas, "pencil-stroke-finished", [&](const Pixels& px) { return px.is({100, 50}, kBlack); });
    if (done) DVT_EXPECT(c, done->is({100, -50}, kPaper));
}

void draws_a_touch_in_the_frame_of_the_step_after_it(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    if (!shows_a_board(c, node, *ipad, canvas, "same-step-touch-1-before")) return;
    Display display(c, *ipad);
    ipad->frame_shown();
    const PencilLine pencil{{kWidth / 2.0f - 200, kHeight / 2.0f + 100}, {kWidth / 2.0f + 200, kHeight / 2.0f + 200}};
    pencil.begin(*ipad);
    expect_frame(c, display.step(), "same-step-touch-2-one-step-later", [](const Pixels& px) { return px.is({-100, 125}, kBlack) && px.is({0, 0}, kRed); });
}

void draws_what_a_step_changes_in_that_steps_frame(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    if (!shows_a_board(c, node, *ipad, canvas, "same-step-change-1-before")) return;
    Display display(c, *ipad);
    // As late in a step as anything changes the board.
    bool moved = false;
    ipad->world().system(dv::World::Phase::Observers, "test.move", [&](dv::World& w) {
        if (!moved) move_line(w);
        moved = true;
    });
    expect_frame(c, display.step(), "same-step-change-2-that-steps-frame", shows_the_moved_line);
}

// The first frame after the main node's move arrived shows the line between its two places, and input carries that frame's step.
void draws_what_the_main_node_moves_on_its_way_there(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    if (!shows_a_board(c, node, *ipad, canvas, "main-nodes-move-1-before")) return;
    Display display(c, *ipad);
    expect_frame(c, display.step(), "main-nodes-move-2-still", shows_the_left_board);

    std::optional<Pixels> frame;
    const auto shown_step = [&] {
        ipad->frame_shown();
        return ipad->router()->screen_step();
    };
    move_line(node.world());
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] {
        frame = display.step();
        return line_y(ipad->world()) == kMoved;
    }))) return;
    expect_frame(c, frame, "main-nodes-move-3-on-its-way", [](const Pixels& px) {
        bool between = false;
        for (float y = kStrokeSize; y < float(kMoved); ++y) between |= px.is({0, y}, kRed);
        return between && !px.is({0, float(kMoved)}, kRed);
    });
    DVT_EXPECT(c, shown_step() < ipad->world().board_step());

    DVT_EXPECT(c, run_until(&node, *ipad, [&] {
        frame = display.step();
        return frame && shows_the_moved_line(*frame);
    }));
    expect_frame(c, frame, "main-nodes-move-4-there", shows_the_moved_line);
    // Steps that move nothing may have come meanwhile; at rest a frame shows the newest.
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return display.step() && shown_step() == ipad->world().board_step(); }));
}

void goes_on_while_the_gpu_draws_a_steps_frame(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    if (!shows_a_board(c, node, *ipad, canvas, "slow-gpu-1-before")) return;
    Display display(c, *ipad);
    MetalDevice& device = ipad->renderer()->device();
    constexpr auto kSlow = std::chrono::milliseconds(200);
    if (!slow_the_next_frame(c, device, kSlow)) return;

    const auto began = Clock::now();
    const auto drawn = ipad->step([&] { return display.frame(); });
    DVT_EXPECT(c, drawn && drawn->failed.empty());
    // What a step changes meanwhile waits for the next frame, and the step doesn't.
    move_line(ipad->world());
    const uint64_t before = ipad->world().step_number();
    DVT_EXPECT(c, !ipad->step([&] { return display.frame(); }));
    DVT_EXPECT(c, ipad->world().step_number() == before + 1);
    const auto stepped = Clock::now() - began;

    DVT_EXPECT(c, device.submit(nullptr));
    DVT_EXPECT(c, Clock::now() - began > kSlow / 2);
    DVT_EXPECT(c, stepped < kSlow / 4);
    expect_frame(c, display.step(), "slow-gpu-2-once-it-is-done", shows_the_moved_line);
}

void steps_at_once_while_the_gpu_is_far_from_done(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    if (!shows_a_board(c, node, *ipad, canvas, "far-gpu-1-before")) return;
    Display display(c, *ipad);
    if (!slow_the_next_frame(c, ipad->renderer()->device(), std::chrono::milliseconds(200))) return;
    const auto drawn = ipad->step([&] { return display.frame(); });
    DVT_EXPECT(c, drawn && drawn->failed.empty());

    const auto began = Clock::now();
    int steps = 0;
    while (!ipad->step([&] { return display.frame(); })) ++steps;
    // A step that waits for the GPU takes 4 ms or more.
    const auto took = Clock::now() - began;
    DVT_EXPECT(c, took < steps * std::chrono::milliseconds(4));
}

void asks_for_its_whole_scene_in_one_frame(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    if (!ready_board(c, node, *ipad) || !give_scene(c, node)) return;
    dv::World& w = ipad->world();
    const auto named = [&] { return w.get<SceneShaders>(ipad->board()); };
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return named() != nullptr; }))) return;
    std::vector<dv::Hash128> asked;
    const auto ask = w.payloads().ask_peers;
    w.payloads().ask_peers = [&](dv::Hash128 h) {
        asked.push_back(h);
        ask(h);
    };
    canvas.draw();
    w.payloads().ask_peers = ask;
    std::vector<dv::Hash128> scene{named()->cull, named()->draw};
    std::ranges::copy(named()->msl, std::back_inserter(scene));
    const auto missed = std::ranges::count_if(scene, [&](dv::Hash128 h) { return h && !w.payloads().get(h) && std::ranges::find(asked, h) == asked.end(); });
    if (missed) c.failures.push_back("the frame left out " + std::to_string(missed) + " of the scene's payloads");
}

void draws_last_in_a_step_when_its_changes_are_sent(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    if (!ready_board(c, node, *ipad)) return;
    dv::World& w = ipad->world();
    DVT_EXPECT(c, w.has_system("dv.render"));
    std::string ran;
    for (const std::string name : {"dv.payloads", "dv.text.changed", "dv.derive", "dv.sync.send", "dv.send_events", "dv.scene"}) {
        if (!DVT_EXPECT(c, w.has_system(name))) return;
        w.system_after(name, "test.after." + name, [&ran, name](dv::World&) { ran += name + " "; });
    }
    ipad->step([&] {
        ran += "dv.render";
        return dvb::BoardRenderer::Frame{};
    });
    if (ran != "dv.payloads dv.text.changed dv.derive dv.sync.send dv.send_events dv.scene dv.render") c.failures.push_back("Publish ran " + ran);
}

void draws_nothing_while_dv_render_is_off_and_the_board_goes_on(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    if (!shows_a_board(c, node, *ipad, canvas, "render-off-1-before")) return;
    Display display(c, *ipad);
    expect_frame(c, display.step(), "render-off-2-still-on", shows_the_left_board);

    const int asked = display.asked;
    ipad->world().enable_system("dv.render", false);
    move_line(ipad->world());
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return !display.step() && line_y(node.world()) == kMoved; }));
    if (!settle(c, node, *ipad)) return;
    DVT_EXPECT(c, display.asked == asked);

    ipad->world().enable_system("dv.render", true);
    expect_frame(c, display.step(), "render-off-3-on-again", shows_the_moved_line);
}

void steps_on_without_a_gpu_and_without_a_frame(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    if (!ready_board(c, node, *ipad)) return;
    int asked = 0;
    const auto steps_and_draws_nothing = [&] {
        const uint64_t before = ipad->world().step_number();
        const auto drawn = ipad->step([&] {
            ++asked;
            return dvb::BoardRenderer::Frame{};
        });
        return !drawn && ipad->world().step_number() == before + 1;
    };
    DVT_EXPECT(c, steps_and_draws_nothing() && asked == 0);
    std::string error;
    if (!DVT_EXPECT(c, ipad->open_renderer(&error))) return;
    DVT_EXPECT(c, steps_and_draws_nothing() && asked == 1);
}

// By the class that Swift calls, as the app shows what this says.
void a_shader_that_is_still_being_compiled_is_no_problem(Checks& c) {
    MainNode node;
    Folder folder;
    const std::shared_ptr<dvb::Board> app(dvb::Board::open(ipad_key().c_str(), 1, (folder.path + "/identity").c_str(), node.endpoint().c_str(), ""), dvbRelease);
    app->setScreen(float(kWidth), float(kHeight), 1, kRefresh);
    if (!DVT_EXPECT(c, app->openRenderer())) return;
    const auto texture = display_texture(app->gpu(), kWidth, kHeight);
    const auto until = [&](auto done) {
        for (const auto deadline = Clock::now() + kPatience; Clock::now() < deadline; std::this_thread::sleep_for(kTick)) {
            const dvb::Frame frame{texture.get(), kWidth, kHeight};
            node.step();
            app->step(^dvb::Frame { return frame; });
            if (done()) return true;
        }
        c.failures.push_back("in vain; the app says: " + app->renderProblem());
        return false;
    };
    dv::World& w = node.world();
    dv::Id board;
    if (!until([&] {
        w.query<const dv::IPad>().each([&](dv::Id ipad, const dv::IPad&) { board = dv::machines::board_of(w, ipad); });
        return board && app->joined() && app->hasBoard();
    })) return;

    line(w, board, {-200, 0}, {200, 0}, kRed);
    if (!give_scene(c, node)) return;
    // The iPad has to ask for the scene's code, and compiles it in the first frame that finds all of it here.
    const auto on_its_way = [&] { return app->renderProblem().find("not here") != std::string::npos; };
    if (!until(on_its_way) || !until([&] { return !on_its_way(); })) return;
    if (const std::string problem = app->renderProblem(); !problem.empty()) c.failures.push_back("the app says: " + problem);
}

// With iPadOS's "Only Draw with Apple Pencil" off.
void draws_a_line_of_one_finger_that_stays(Checks& c) {
    using dv::input::Phase;
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    if (!shows_a_board(c, node, *ipad, canvas, "finger-line-1-before")) return;
    dv::input::RouterSettings settings = ipad->input_settings();
    settings.pencil_only_draws = false;
    ipad->set_input_settings(settings);
    ipad->frame_shown();

    constexpr int kMoves = 20;
    const auto finger = [&](Phase phase, int sample) {
        const float x = kWidth / 2.0f - 200 + 400.0f * float(sample) / kMoves;
        ipad->feed(touch(phase, 1, x, kHeight / 2.0f + 100, uint64_t(sample) * kSampleGapNs), dv::input::Source::Finger);
    };
    finger(Phase::Down, 0);
    for (int i = 1; i < kMoves; ++i) finger(Phase::Move, i);
    finger(Phase::Up, kMoves);
    if (!draw_until(c, &node, *ipad, canvas, "finger-line-2-after-the-lift",
                    [](const Pixels& px) { return px.is({-100, 100}, kBlack) && px.is({100, 100}, kBlack) && px.is({0, 0}, kRed); })) return;
    for (dv::World* w : {&ipad->world(), &node.world()})
        DVT_EXPECT(c, run_until(&node, *ipad, [&] {
            const auto strokes = strokes_of(*w);
            return strokes.size() == 2 && std::ranges::all_of(strokes, [&](dv::Id s) { return w->get<dv::ink::Stroke>(s)->complete; });
        }));
}

// The Pencil circles the board's line, and a finger inside the frame around it drags it.
void draws_the_lassos_loop_and_the_frame_around_what_it_picks(Checks& c) {
    using dv::input::Phase;
    using dv::input::Source;
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    if (!shows_a_board(c, node, *ipad, canvas, "lasso-1-before")) return;
    ipad->use_tool(dv::input::Lasso{});
    ipad->frame_shown();

    constexpr int kPoints = 60, kDrawn = 45, kSteps = 10;
    constexpr float kLoopHeight = 120, kAcross = 60;
    constexpr float kFrameHeight = kStrokeSize / 2 + dv::input::Lasso{}.margin;
    const auto feed = [&](Source source, Phase phase, uint32_t contact, float x, float y, int sample) {
        ipad->feed(touch(phase, contact, kWidth / 2.0f + x, kHeight / 2.0f + y, uint64_t(sample) * kSampleGapNs), source);
    };
    const auto pencil = [&](Phase phase, int point) {
        const float turn = 2 * std::numbers::pi_v<float> * float(point) / kPoints;
        feed(Source::Pencil, phase, 1, 300 * std::cos(turn), kLoopHeight * std::sin(turn), point);
    };
    pencil(Phase::Down, 0);
    for (int i = 1; i <= kDrawn; ++i) pencil(Phase::Move, i);
    // Its dashes, with gaps between them.
    if (!draw_until(c, &node, *ipad, canvas, "lasso-2-loop", [](const Pixels& px) {
            const int blue = blue_columns(px, {0, kLoopHeight});
            return shows_the_left_board(px) && blue > kColumns / 3 && blue < kColumns;
        })) return;
    for (int i = kDrawn + 1; i < kPoints; ++i) pencil(Phase::Move, i);
    pencil(Phase::Up, kPoints);
    const auto frame_at = [](const Pixels& px, float y) { return blue_columns(px, {0, y - kFrameHeight}) == kColumns && blue_columns(px, {0, y + kFrameHeight}) == kColumns; };
    if (!draw_until(c, &node, *ipad, canvas, "lasso-3-frame", [&](const Pixels& px) {
            return shows_the_left_board(px) && frame_at(px, 0) && blue_columns(px, {0, kLoopHeight}) == 0;
        })) return;

    feed(Source::Finger, Phase::Down, 2, 0, 0, 0);
    for (int i = 1; i <= kSteps; ++i) feed(Source::Finger, Phase::Move, 2, kAcross * float(i) / kSteps, float(kMoved) * float(i) / kSteps, i);
    if (!draw_until(c, &node, *ipad, canvas, "lasso-4-dragged", [&](const Pixels& px) { return shows_the_moved_line(px) && frame_at(px, float(kMoved)); })) return;
    feed(Source::Finger, Phase::Up, 2, kAcross, float(kMoved), kSteps + 1);
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return std::abs(line_y(node.world()) - kMoved) < 0.01; }));
}

// The primaries of Display P3, which sRGB lacks, as Apple's colour picker gives them: sRGB below 0 and above 1.
void draws_vivid_colours_as_picked(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_at_canvas_size(folder, node.endpoint());
    Canvas canvas(c, *ipad);
    if (!shows_a_board(c, node, *ipad, canvas, "vivid-colours-1-before")) return;
    const struct {
        dv::Vec4 picked, drawn;
        float y;
    } inks[] = {{{1.093066f, -0.226742f, -0.150135f, 1}, {1, 0, 0, 1}, -200},
                {{-0.511605f, 1.018266f, -0.310675f, 1}, {0, 1, 0, 1}, -100},
                {{0, 0, 1.042022f, 1}, {0, 0, 1, 1}, 200}};
    uint32_t contact = 0;
    for (const auto& ink : inks) {
        dv::ink::Brush brush;
        brush.size = 4 * kStrokeSize;
        brush.color = ink.picked;
        ipad->use_tool(dv::ink_input::InkTool{brush});
        ipad->frame_shown();
        const float y = kHeight / 2.0f + ink.y;
        const PencilLine pencil{{kWidth / 2.0f - 200, y}, {kWidth / 2.0f + 200, y}, ++contact};
        pencil.begin(*ipad);
        pencil.finish(*ipad);
    }
    draw_until(c, &node, *ipad, canvas, "vivid-colours-2-drawn", [&](const Pixels& px) {
        return std::ranges::all_of(inks, [&](const auto& ink) { return px.is_working({0, ink.y}, ink.drawn); });
    });
}

} // namespace dvt
