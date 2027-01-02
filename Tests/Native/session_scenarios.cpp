#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <fstream>
#include <iterator>

#include "davinci/lib/ink.hpp"
#include "davinci/lib/machines.hpp"
#include "davinci/lib/media.hpp"
#include "davinci/lib/text.hpp"
#include "davinci/lib/wires.hpp"
#include "network_setup.hpp"
#include "pictures.hpp"
#include "rig.hpp"

namespace dvt {

using namespace std::chrono_literals;

namespace {

constexpr const char* kFont = "InterVariable.ttf";
// How wide and high a button is.
constexpr uint32_t kButton = 100;

double x_of(dv::World& w, dv::Id id) {
    const dv::Placement* p = w.alive(id) ? w.get<dv::Placement>(id) : nullptr;
    return p ? p->pos.x : NAN;
}

void place(dv::World& w, dv::Id id, double x) {
    dv::Placement p;
    p.pos.x = x;
    w.set(id, p);
}

dv::Id make_at(dv::World& w, dv::Id parent, double x) {
    const dv::Id id = w.create(parent);
    place(w, id, x);
    return id;
}

// How many entities stand at x.
size_t count_at(dv::World& w, double x) {
    size_t found = 0;
    w.query<const dv::Placement>().each([&](dv::Id, const dv::Placement& p) { found += p.pos.x == x ? 1 : 0; });
    return found;
}

template <class T> std::vector<dv::Id> children_with(dv::World& w, dv::Id parent) {
    std::vector<dv::Id> found;
    for (dv::Handle kid : w.kids(parent))
        if (w.has<T>(kid)) found.push_back(kid.id);
    return found;
}

std::vector<dv::ink::Sample> pen_line(int n) {
    std::vector<dv::ink::Sample> out;
    for (int i = 0; i < n; ++i) out.push_back({float(i) * 3, std::sin(float(i) * 0.2f) * 20, 0.5f, float(i) * 4});
    return out;
}

// A picture of one colour, as a PNG file's bytes.
std::vector<std::byte> plain_png(uint32_t width, uint32_t height) {
    std::vector<uint8_t> rgba;
    for (uint32_t i = 0; i < width * height; ++i) rgba.insert(rgba.end(), {40, 160, 90, 255});
    return png(rgba, width, height);
}

// An image centred on the board's origin, as the main node makes it.
dv::Id centred_image(dv::World& w, dv::Id board, uint32_t width, uint32_t height) {
    const std::vector<std::byte> file = plain_png(width, height);
    dv::Placement at;
    at.pos = {-double(width) / 2, -double(height) / 2, 0};
    return dv::image::create(w, file.data(), file.size(), at, board);
}

// A picture that asks for taps, its left edge at x, as an agent on the main node makes a button; none if the iPad never gets it.
dv::Id make_button(Checks& c, MainNode& node, dvb::BoardSession& ipad, dv::Id board, double x, bool wired) {
    dv::World& w = node.world();
    const dv::Id button = centred_image(w, board, kButton, kButton);
    place(w, button, x);
    w.set(button, dv::input::Gestures{dv::input::gesture_bit(dv::input::GestureKind::Tap)});
    if (wired) w.set(button, dv::SendTo<dv::input::Tap>{dv::kMainMachine});
    dv::World& mine = ipad.world();
    const bool here = run_until(&node, ipad, [&] {
        return mine.alive(button) && mine.get<dv::Bounds>(button) && mine.has<dv::input::Gestures>(button) &&
               mine.has<dv::SendTo<dv::input::Tap>>(button) == wired;
    });
    run_for(&node, ipad, 50ms);
    return DVT_EXPECT(c, here) ? button : dv::Id{};
}

// A finger goes down on the middle of the button and up again.
void tap(dvb::BoardSession& ipad, dv::Id button, uint32_t contact) {
    const float x = kScreen.x / 2 + float(x_of(ipad.world(), button)) + kButton / 2.0f, y = kScreen.y / 2 + kButton / 2.0f;
    ipad.frame_shown();
    ipad.feed(touch(dv::input::Phase::Down, contact, x, y, 0), dv::input::Source::Finger);
    ipad.feed(touch(dv::input::Phase::Up, contact, x, y, kSampleGapNs), dv::input::Source::Finger);
}

// The entities tapped on the board open now, as the iPad and the main node hear them.
struct Taps {
    Taps(MainNode& node, dvb::BoardSession& ipad) {
        listen(ipad.world(), on_ipad);
        listen(node.world(), on_main);
    }
    static void listen(dv::World& w, std::vector<dv::Id>& heard) {
        w.on<dv::input::Tap>([&heard](dv::World&, dv::Id id, const dv::input::Tap&) { heard.push_back(id); });
    }
    std::vector<dv::Id> on_ipad, on_main;
};

// Whether exactly these taps are heard, with time for one too many to come.
bool hears(MainNode& node, dvb::BoardSession& ipad, const std::vector<dv::Id>& heard, const std::vector<dv::Id>& expected) {
    run_until(&node, ipad, [&] { return heard.size() >= expected.size(); });
    run_for(&node, ipad, 100ms);
    return heard == expected;
}

// Drawn through the router on this iPad, the stroke is on the main node while it is drawn, then finished there.
void draws_a_stroke_the_main_node_gets(Checks& c, MainNode& node, dvb::BoardSession& ipad, dv::Id board) {
    const PencilLine line{{450, 400}, {550, 440}};
    line.begin(ipad);
    const std::vector<dv::Id> drawn = strokes_of(ipad.world());
    if (!DVT_EXPECT(c, drawn.size() == 1)) return;
    const dv::Id stroke = drawn.front();
    DVT_EXPECT(c, ipad.world().parent(stroke) == board);
    DVT_EXPECT(c, stroke.device() == ipad.machine().device());
    DVT_EXPECT(c, run_until(&node, ipad, [&] {
        return node.world().alive(stroke) && node.world().has<dv::ink::Unfinished>(stroke) && !dv::ink::outline(node.world(), stroke).empty();
    }));
    line.finish(ipad);
    DVT_EXPECT(c, run_until(&node, ipad, [&] {
        const dv::ink::Stroke* there = node.world().get<dv::ink::Stroke>(stroke);
        const dv::ink::Stroke* here = ipad.world().get<dv::ink::Stroke>(stroke);
        return there && here && there->complete && there->outline == here->outline && node.world().payloads().get(there->outline);
    }));
    DVT_EXPECT(c, node.world().parent(stroke) == board);
}

// A UDP port that takes every packet and answers none, as a network that blocks QUIC looks to the iPad.
class SilentPort {
public:
    SilentPort() : socket_(::socket(AF_INET, SOCK_DGRAM, 0)) {
        sockaddr_in at{};
        at.sin_family = AF_INET;
        at.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        ::bind(socket_, reinterpret_cast<sockaddr*>(&at), sizeof(at));
        socklen_t size = sizeof(at);
        ::getsockname(socket_, reinterpret_cast<sockaddr*>(&at), &size);
        address = "127.0.0.1:" + std::to_string(ntohs(at.sin_port));
    }
    ~SilentPort() { ::close(socket_); }
    std::string address;

private:
    int socket_;
};

// The main node starts again while the iPad is away from where it was paired, so another address leads there, such as Tailscale's; no board is open until the iPad asks.
void expect_found_away(Checks& c, MainNode& node, dvb::BoardSession& ipad) {
    const std::string away = "[::1]" + node.address().substr(node.address().rfind(':'));
    node.stop();
    make_at(ipad.world(), ipad.machine(), 1);
    node.board_listens = {"[::1]:0"};
    node.start(away, 0);
    if (settle(c, node, ipad)) DVT_EXPECT(c, ipad.board_id() == kFirstBoard && count_at(node.world(), 1) == 1);
}

} // namespace

void joins_as_an_ipad_with_its_commit(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    DVT_EXPECT(c, !ipad->machine());
    if (!settle(c, node, *ipad)) return;
    const dv::Id machine = ipad->machine();
    dv::World& w = node.world();
    DVT_EXPECT(c, machine && machine != dv::kMainMachine && machine.device() == ipad->world().device());
    DVT_EXPECT(c, w.has<dv::IPad>(machine));
    const dv::Version* version = w.get<dv::Version>(machine);
    DVT_EXPECT(c, version && std::string(dv::net::build_commit()) == std::string(version->commit, sizeof(version->commit)));
    // Its world holds its own tree and nothing else.
    ipad->world().query<const dv::MachineKey>().each([&](dv::Id id, const dv::MachineKey&) { DVT_EXPECT(c, id == machine); });
    DVT_EXPECT(c, !dv::root(ipad->world()));
}

void a_relaunch_with_the_same_key_is_the_same_machine(Checks& c) {
    MainNode node;
    Folder folder, reinstalled, other;
    dv::Id machine;
    {
        auto ipad = open_ipad(folder, node.endpoint());
        if (!settle(c, node, *ipad)) return;
        machine = ipad->machine();
    }
    for (const Folder* at : {&folder, &reinstalled}) {
        auto ipad = open_ipad(*at, node.endpoint());
        if (!settle(c, node, *ipad)) return;
        DVT_EXPECT(c, ipad->machine() == machine);
    }
    auto another = open_ipad(other, node.endpoint(), dvb::make_key());
    if (!settle(c, node, *another)) return;
    DVT_EXPECT(c, another->machine() != machine);
}

void a_relaunch_starts_with_nothing_selected(Checks& c) {
    MainNode node;
    Folder folder;
    dv::Id line;
    const auto selected = [](dv::World& w) { return w.query<const dv::input::Selected>().count(); };
    {
        auto ipad = open_ipad(folder, node.endpoint());
        const dv::Id board = ready_board(c, node, *ipad);
        if (!board) return;
        line = dv::ink::create(node.world(), pen_line(40), dv::ink::Brush{}, {}, dv::Placement{}, board);
        if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->world().alive(line); }))) return;
        ipad->world().set(line, dv::input::Selected{ipad->view_entity()});
        if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return selected(node.world()) == 1; }))) return;
    }
    auto ipad = open_ipad(folder, node.endpoint());
    if (!ready_board(c, node, *ipad)) return;
    run_for(&node, *ipad, 200ms);
    DVT_EXPECT(c, ipad->world().alive(line));
    DVT_EXPECT(c, selected(ipad->world()) == 0);
    DVT_EXPECT(c, selected(node.world()) == 0);
}

void makes_its_parts_once_under_its_machine_entity(Checks& c) {
    MainNode node;
    dv::World& w = node.world();
    Folder folder, reinstalled;
    std::vector<dv::Id> first;
    for (const Folder* at : {&folder, &folder, &reinstalled}) {
        auto ipad = open_ipad(*at, node.endpoint());
        ipad->set_screen(kScreen, kScale, kRefresh);
        if (!settle(c, node, *ipad)) return;
        run_for(&node, *ipad, 100ms);
        if (!settle(c, node, *ipad)) return;
        const dv::Id machine = ipad->machine();
        const auto sources = children_with<dv::InputSource>(w, machine);
        const auto screens = children_with<dv::OutputPort>(w, machine);
        const auto views = children_with<dv::ViewState>(w, machine);
        if (!DVT_EXPECT(c, sources.size() == 2 && screens.size() == 1 && views.size() == 1)) return;
        uint32_t categories = 0;
        for (dv::Id source : sources) {
            if (const auto category = dv::input::source_category(w, source)) categories |= dv::input::bit(*category);
            const dv::InputBinding* binding = w.get<dv::InputBinding>(source);
            DVT_EXPECT(c, binding && binding->target == dv::InputBindingTarget::UnderPointer);
        }
        DVT_EXPECT(c, categories == dv::input::kPointerSources);
        const dv::Screen* screen = w.get<dv::Screen>(screens.front());
        DVT_EXPECT(c, screen && screen->size.x == kScreen.x && screen->size.y == kScreen.y && screen->scale == kScale && screen->refresh_hz == kRefresh);
        const dv::ScreenView* shows = w.get<dv::ScreenView>(screens.front());
        DVT_EXPECT(c, shows && shows->view == views.front() && ipad->view_entity() == views.front());

        std::vector<dv::Id> parts = sources;
        parts.push_back(screens.front());
        parts.push_back(views.front());
        if (first.empty()) first = parts;
        DVT_EXPECT(c, std::is_permutation(parts.begin(), parts.end(), first.begin(), first.end()));
    }
}

void a_tap_reaches_the_main_node_once_and_only_from_an_entity_wired_to_it(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    const dv::Id board = ready_board(c, node, *ipad);
    if (!board) return;
    const dv::Id plain = make_button(c, node, *ipad, board, -200, false);
    const dv::Id wired = make_button(c, node, *ipad, board, 100, true);
    if (!plain || !wired) return;
    Taps taps(node, *ipad);
    tap(*ipad, plain, 1);
    tap(*ipad, wired, 2);
    DVT_EXPECT(c, hears(node, *ipad, taps.on_ipad, {plain, wired}));
    DVT_EXPECT(c, hears(node, *ipad, taps.on_main, {wired}));
}

void a_wired_tap_still_arrives_once_after_the_background_and_on_another_board(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    const dv::Id board = ready_board(c, node, *ipad);
    if (!board) return;
    const dv::Id button = make_button(c, node, *ipad, board, 0, true);
    if (!button) return;
    Taps taps(node, *ipad);

    ipad->suspend();
    const dv::Id meanwhile = make_at(node.world(), ipad->machine(), 3);
    run_for(&node, *ipad, 200ms);
    ipad->resume();
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return x_of(ipad->world(), meanwhile) == 3 && ipad->joined(); }))) return;
    tap(*ipad, button, 1);
    DVT_EXPECT(c, hears(node, *ipad, taps.on_ipad, {button}));
    DVT_EXPECT(c, hears(node, *ipad, taps.on_main, {button}));

    switch_board(node, *ipad, kSecondBoard);
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->board_id() == kSecondBoard; }))) return;
    const dv::Id next_board = ready_board(c, node, *ipad);
    if (!next_board) return;
    const dv::Id next_button = make_button(c, node, *ipad, next_board, 0, true);
    if (!next_button) return;
    Taps next_taps(node, *ipad);
    tap(*ipad, next_button, 2);
    DVT_EXPECT(c, hears(node, *ipad, next_taps.on_ipad, {next_button}));
    DVT_EXPECT(c, hears(node, *ipad, next_taps.on_main, {next_button}));
}

void a_pencil_stroke_over_an_image_reaches_the_main_node_live_and_finished(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    const dv::Id board = ready_board(c, node, *ipad);
    if (!board) return;
    const dv::Id image = centred_image(node.world(), board, 400, 300);
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->world().alive(image) && ipad->world().get<dv::Bounds>(image); }))) return;
    run_for(&node, *ipad, 50ms);
    ipad->frame_shown();
    draws_a_stroke_the_main_node_gets(c, node, *ipad, board);
}

void a_pencil_stroke_on_the_empty_board_reaches_the_main_node_live_and_finished(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    if (const dv::Id board = ready_board(c, node, *ipad)) draws_a_stroke_the_main_node_gets(c, node, *ipad, board);
}

void the_palettes_tool_is_used_and_kept_once(Checks& c) {
    MainNode node;
    Folder folder;
    dv::ink::Brush red;
    red.size = 7;
    red.color = {1, 0, 0, 0.5f};
    const auto tools = [&](dv::World& w, dv::Id view) { return children_with<dv::ink_input::InkTool>(w, view); };
    for (int launch = 0; launch < 2; ++launch) {
        auto ipad = open_ipad(folder, node.endpoint());
        // Picked before the view is here, as the palette does when the app opens.
        ipad->use_tool(dv::ink_input::InkTool{});
        ipad->use_tool(dv::ink_input::InkTool{red});
        const dv::Id board = ready_board(c, node, *ipad);
        if (!board) return;
        const dv::Id view = ipad->view_entity();
        const auto pens = tools(ipad->world(), view);
        if (!DVT_EXPECT(c, pens.size() == 1)) return;
        DVT_EXPECT(c, run_until(&node, *ipad, [&] {
            const dv::input::ActiveTool* active = node.world().get<dv::input::ActiveTool>(view);
            const dv::ink_input::InkTool* pen = active ? node.world().get<dv::ink_input::InkTool>(active->tool) : nullptr;
            return pen && active->tool == pens.front() && pen->brush.size == red.size;
        }));
        if (launch) return;

        const dv::Id image = centred_image(node.world(), board, 400, 300);
        if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->world().alive(image) && ipad->world().get<dv::Bounds>(image); }))) return;
        run_for(&node, *ipad, 50ms);
        ipad->frame_shown();
        const PencilLine line{{450, 400}, {550, 440}};
        line.begin(*ipad);
        line.finish(*ipad);
        const auto drawn = strokes_of(ipad->world());
        if (!DVT_EXPECT(c, drawn.size() == 1)) return;
        const dv::ink::Brush& brush = ipad->world().get<dv::ink::Stroke>(drawn.front())->brush;
        DVT_EXPECT(c, brush.size == red.size && brush.color.x == 1 && brush.color.w == 0.5f);
        settle(c, node, *ipad);
    }
}

void a_lasso_picked_again_looks_as_code_made_it(Checks& c) {
    MainNode node;
    Folder folder;
    dv::input::Lasso look;
    look.color = {1, 0.5f, 0, 1};
    look.margin = 30;
    for (int launch = 0; launch < 2; ++launch) {
        auto ipad = open_ipad(folder, node.endpoint());
        ipad->use_tool(dv::input::Lasso{});
        if (!ready_board(c, node, *ipad)) return;
        const auto lassos = children_with<dv::input::Lasso>(ipad->world(), ipad->view_entity());
        if (!DVT_EXPECT(c, lassos.size() == 1)) return;
        const auto looks_so = [&](dv::World& w) {
            const dv::input::Lasso* lasso = w.alive(lassos.front()) ? w.get<dv::input::Lasso>(lassos.front()) : nullptr;
            return lasso && lasso->color.y == look.color.y && lasso->margin == look.margin;
        };
        if (!launch) node.world().set(lassos.front(), look);
        if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return looks_so(ipad->world()); }))) return;
        ipad->use_tool(dv::ink_input::InkTool{});
        run_for(&node, *ipad, 50ms);
        ipad->use_tool(dv::input::Lasso{});
        run_for(&node, *ipad, 100ms);
        DVT_EXPECT(c, looks_so(ipad->world()) && looks_so(node.world()));
        settle(c, node, *ipad);
    }
}

void erasers_erase_on_the_board(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    const dv::Id board = ready_board(c, node, *ipad);
    if (!board) return;
    const dv::Id stroke = dv::ink::create(node.world(), pen_line(40), dv::ink::Brush{}, {}, dv::Placement{}, board);
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->world().alive(stroke) && ipad->world().get<dv::Bounds>(stroke); }))) return;
    ipad->use_tool(dv::input::ObjectEraser{});
    run_for(&node, *ipad, 50ms);
    ipad->frame_shown();
    const PencilLine across{{530, 360}, {530, 440}};
    across.begin(*ipad);
    across.finish(*ipad);
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return !node.world().alive(stroke); }, 3s));
}

void two_fingers_pan_and_zoom_the_view(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    if (!ready_board(c, node, *ipad)) return;
    using dv::input::Phase;
    const auto finger = [&](Phase phase, uint32_t pointer, float x, uint64_t sample) {
        ipad->feed(touch(phase, pointer, x, 400, sample * kSampleGapNs), dv::input::Source::Finger);
    };
    finger(Phase::Down, 1, 400, 0);
    finger(Phase::Down, 2, 600, 0);
    finger(Phase::Move, 1, 300, 1);
    finger(Phase::Move, 2, 700, 1);
    finger(Phase::Up, 1, 300, 2);
    finger(Phase::Up, 2, 700, 2);
    const auto zoomed = [&](dv::World& w) {
        const dv::ViewState* view = w.get<dv::ViewState>(ipad->view_entity());
        return view && std::abs(view->zoom - 2) < 1e-4;
    };
    DVT_EXPECT(c, strokes_of(ipad->world()).empty());
    if (!DVT_EXPECT(c, zoomed(ipad->world()))) return;
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return zoomed(node.world()); }));
}

void ink_text_and_an_image_from_the_main_node_arrive(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    const dv::Id board = ready_board(c, node, *ipad);
    if (!board) return;
    std::ifstream file(c.resources + "/" + kFont, std::ios::binary);
    const std::vector<char> font{std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>()};
    if (!DVT_EXPECT(c, !font.empty())) return;
    dv::World& w = node.world();
    dv::World& mine = ipad->world();
    const dv::Id stroke = dv::ink::create(w, pen_line(40), dv::ink::Brush{}, {}, dv::Placement{}, board);
    const dv::Id text = dv::text::create(w, "DaVinci", dv::text::add_font(w, font.data(), font.size()), dv::text::Style{24}, dv::Placement{}, board);
    const dv::Id image = centred_image(w, board, 64, 48);
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return mine.alive(stroke) && dv::ink::outline(mine, stroke).size() == w.get<dv::ink::Stroke>(stroke)->noutline; }));
    // The iPad lays the text out, as it is in its tree, and the main node gets the layout.
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return mine.alive(text) && dv::text::glyph_runs(mine, text).glyphs.size() == 7; }));
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return dv::text::glyph_runs(w, text).glyphs.size() == 7; }));
    // The image's file comes when the iPad asks for it, as drawing does.
    const auto bytes = [&] {
        const dv::image::Image* i = mine.alive(image) ? mine.get<dv::image::Image>(image) : nullptr;
        return i ? mine.payloads().fetch(i->encoded, mine.step_number()) : nullptr;
    };
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return bytes() != nullptr; }))) return;
    std::vector<uint8_t> rgba;
    uint32_t width = 0, height = 0;
    DVT_EXPECT(c, dv::image::decode_rgba(*bytes(), rgba, width, height) && width == 64 && height == 48);
}

void suspends_once_the_main_node_has_saved_everything_and_resumes(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    if (!ready_board(c, node, *ipad)) return;
    // Drawn just before the app is left. The iPad stores nothing, so only waiting for the main node keeps it.
    const PencilLine line{{450, 400}, {550, 440}};
    line.begin(*ipad);
    line.finish(*ipad);
    const auto drawn = strokes_of(ipad->world());
    if (!DVT_EXPECT(c, drawn.size() == 1)) return;
    const dv::Id mine = drawn.front();
    ipad->step();
    DVT_EXPECT(c, ipad->joined() && !ipad->ready_to_suspend());
    // Suspended now, the app would hold the only copy.
    DVT_EXPECT(c, !node.world().alive(mine));
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->ready_to_suspend(); }))) return;
    DVT_EXPECT(c, ipad->joined() && holds_finished(node.world(), mine));

    ipad->suspend();
    DVT_EXPECT(c, ipad->suspended() && !ipad->joined());
    const uint64_t frozen = ipad->world().step_number();
    const dv::Id theirs = make_at(node.world(), ipad->machine(), 3);
    run_for(&node, *ipad, 200ms);
    DVT_EXPECT(c, ipad->world().step_number() == frozen && !ipad->world().alive(theirs));

    ipad->resume();
    DVT_EXPECT(c, !ipad->suspended() && ipad->board_id() == kFirstBoard && holds_finished(ipad->world(), mine));
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return x_of(ipad->world(), theirs) == 3 && ipad->joined(); }));
    DVT_EXPECT(c, holds_finished(node.world(), mine));
}

// The app is left mid-stroke, and iPadOS ends the touch only once the board is suspended.
void a_stroke_that_ends_while_suspended_lets_the_next_one_draw(Checks& c) {
    using dv::input::Phase;
    for (const Phase end : {Phase::Cancel, Phase::Up}) {
        MainNode node;
        Folder folder;
        auto ipad = open_ipad(folder, node.endpoint());
        if (!ready_board(c, node, *ipad)) return;
        const PencilLine left{{450, 400}, {550, 440}, 1}, next{{450, 500}, {550, 540}, 2};
        left.begin(*ipad);
        const auto begun = strokes_of(ipad->world());
        if (!DVT_EXPECT(c, begun.size() == 1)) return;
        if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return node.world().alive(begun.front()); }))) return;

        ipad->suspend();
        ipad->feed(touch(end, left.pointer, 520, 428, 20 * kSampleGapNs), dv::input::Source::Pencil);
        ipad->resume();
        next.begin(*ipad);
        next.finish(*ipad);
        // The cancelled stroke goes, the lifted one stays, and the next one is there either way.
        const size_t expected = end == Phase::Up ? 2 : 1;
        for (dv::World* w : {&ipad->world(), &node.world()})
            DVT_EXPECT(c, run_until(&node, *ipad, [&] {
                const auto strokes = strokes_of(*w);
                return strokes.size() == expected && std::ranges::all_of(strokes, [&](dv::Id s) { return holds_finished(*w, s); });
            }));
        DVT_EXPECT(c, ipad->world().alive(begun.front()) == (end == Phase::Up));
    }
}

void two_boards_of_one_main_node_stay_apart(Checks& c) {
    MainNode node;
    Folder folder;
    constexpr double kSaved = 101, kUnsent = 102, kSecond = 103;
    const std::string address = node.address();
    auto ipad = open_ipad(folder, node.endpoint());
    if (!settle(c, node, *ipad)) return;
    make_at(ipad->world(), ipad->machine(), kSaved);
    ipad->step();
    if (!settle(c, node, *ipad)) return;

    // The main node goes, the iPad works on, and the main node is back with another board open: the iPad goes on with its own.
    node.stop();
    make_at(ipad->world(), ipad->machine(), kUnsent);
    run_for(nullptr, *ipad, 50ms);
    DVT_EXPECT(c, !ipad->drained() && ipad->board_id() == kFirstBoard);
    ipad->leave();
    ipad->step();
    DVT_EXPECT(c, !ipad->ready_to_switch_cluster());
    node.start(address, kSecondBoard);
    if (!settle(c, node, *ipad)) return;
    DVT_EXPECT(c, ipad->ready_to_switch_cluster());
    DVT_EXPECT(c, ipad->board_id() == kFirstBoard && count_at(node.world(), kUnsent) == 1);

    switch_board(node, *ipad, kSecondBoard);
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->board_id() == kSecondBoard; }))) return;
    if (!settle(c, node, *ipad)) return;
    make_at(ipad->world(), ipad->machine(), kSecond);
    ipad->step();
    if (!settle(c, node, *ipad)) return;
    for (dv::World* w : {&node.world(), &ipad->world()})
        DVT_EXPECT(c, count_at(*w, kSaved) == 0 && count_at(*w, kUnsent) == 0 && count_at(*w, kSecond) == 1);

    // The first board again, with all that was made on it and nothing of the second.
    switch_board(node, *ipad, kFirstBoard);
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->board_id() == kFirstBoard; }))) return;
    if (!settle(c, node, *ipad)) return;
    for (dv::World* w : {&node.world(), &ipad->world()})
        DVT_EXPECT(c, count_at(*w, kSaved) == 1 && count_at(*w, kUnsent) == 1 && count_at(*w, kSecond) == 0);
}

// Another board at the old port refuses the connection before the cluster says where this one is, or that it cannot open.
void what_was_drawn_meanwhile_outlives_another_board_at_the_old_port(Checks& c) {
    constexpr double kUnsent = 102;
    for (const std::string why : {"", "the main node cannot open this board; its log says why"}) {
        MainNode node;
        Folder folder;
        auto ipad = open_ipad(folder, node.endpoint());
        if (!settle(c, node, *ipad)) return;
        const std::string address = node.address();
        const std::vector<std::string> old_port = node.board_addresses(), any_port = std::exchange(node.board_listens, old_port);
        node.stop();
        make_at(ipad->world(), ipad->machine(), kUnsent);
        run_for(nullptr, *ipad, 50ms);
        node.loads = true;
        node.start(address, kSecondBoard);
        node.board_listens = any_port;
        if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return node.board_packets_received() > 0; }))) return;
        run_for(&node, *ipad, 200ms);
        DVT_EXPECT(c, !ipad->joined() && ipad->sync()->other_board() == 0 && ipad->board_id() == kFirstBoard);
        DVT_EXPECT(c, !ipad->drained() && count_at(ipad->world(), kUnsent) == 1 && count_at(node.world(), kUnsent) == 0);
        node.cannot_open = why;
        node.loads = false;
        if (!why.empty()) {
            DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->problem() == why; }));
            run_for(&node, *ipad, 200ms);
            DVT_EXPECT(c, ipad->problem() == why && !ipad->joined() && !ipad->drained() && count_at(ipad->world(), kUnsent) == 1);
            node.stop();
            node.cannot_open.clear();
            node.start(address);
        }
        if (!settle(c, node, *ipad)) return;
        DVT_EXPECT(c, ipad->board_id() == kFirstBoard && count_at(ipad->world(), kUnsent) == 1 && count_at(node.world(), kUnsent) == 1);
    }
}

void launch_lists_boards_without_opening_or_making_one(Checks& c) {
    for (const uint64_t initial : {uint64_t{0}, kFirstBoard}) {
        MainNode node({}, "127.0.0.1:0", initial);
        node.machines = {{.key = "main-key", .name = "Studio", .kind = dv::MachineKind::Node, .main = true, .connected = true},
                         {.key = "ipad-key", .name = "iPad", .kind = dv::MachineKind::IPad, .connected = false, .since_ms = 123, .boards = {kFirstBoard}}};
        Folder folder;
        auto ipad = open_ipad(folder, node.endpoint(), ipad_key(), {}, Timers::Quick, {}, {}, false);
        if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return node.list_requests > 0; }))) return;
        run_for(&node, *ipad, 2s);
        DVT_EXPECT(c, node.make_requests == 0 && node.open_requests == 0);
        DVT_EXPECT(c, node.boards().size() == (initial ? 1u : 0u));
        DVT_EXPECT(c, ipad->boards().size() == (initial ? 1u : 0u));
        DVT_EXPECT(c, ipad->machines() == node.machines);
        DVT_EXPECT(c, !ipad->board_id());
    }
}

void a_refused_board_can_be_selected_again_without_losing_the_old_one(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    ipad->open_board(kFirstBoard);
    if (!settle(c, node, *ipad)) return;
    const auto machine = ipad->machine();
    const auto mark = make_at(ipad->world(), machine, 701);
    node.cannot_open = "the main node cannot open this board";
    ipad->open_board(kSecondBoard);
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->problem() == node.cannot_open; }))) return;
    DVT_EXPECT(c, ipad->board_id() == kFirstBoard && ipad->world().alive(mark));
    node.cannot_open.clear();
    ipad->open_board(kSecondBoard);
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->joined() && ipad->board_id() == kSecondBoard; }));
}

void choosing_another_board_keeps_the_old_one_while_it_loads(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    ipad->open_board(kFirstBoard);
    if (!settle(c, node, *ipad)) return;
    const auto old = ipad->board_id();
    const auto machine = ipad->machine();
    node.loads = true;
    ipad->open_board(kSecondBoard);
    DVT_EXPECT(c, ipad->selecting());
    DVT_EXPECT(c, ipad->board_id() == old && ipad->machine() == machine);
    run_for(&node, *ipad, 6s);
    DVT_EXPECT(c, ipad->board_id() == old && ipad->machine() == machine);
    DVT_EXPECT(c, ipad->problem() == "The main node has not supplied a port for this board after 5 seconds.");
    node.loads = false;
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->joined() && ipad->board_id() == kSecondBoard; }));
    DVT_EXPECT(c, !ipad->selecting() && ipad->problem().empty());
}

void makes_a_board_only_when_asked(Checks& c) {
    MainNode node({}, "127.0.0.1:0", 0);
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint(), ipad_key(), {}, Timers::Quick, {}, {}, false);
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return node.list_requests > 0; }))) return;
    DVT_EXPECT(c, node.boards().empty());
    ipad->make_board();
    if (!settle(c, node, *ipad)) return;
    DVT_EXPECT(c, node.boards().size() == 1 && node.boards().front().id == ipad->board_id());
}

// The app is left while the main node loads the board, which listens by the time the app is back.
void suspends_while_a_board_loads_and_opens_it_when_it_is_back(Checks& c) {
    MainNode node;
    Folder folder;
    node.loads = true;
    auto ipad = open_ipad(folder, node.endpoint());
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->reached(); }))) return;
    run_for(&node, *ipad, 200ms);
    DVT_EXPECT(c, !ipad->joined() && ipad->problem().empty() && ipad->ready_to_suspend());
    ipad->suspend();
    DVT_EXPECT(c, !ipad->reached());
    node.loads = false;
    run_for(&node, *ipad, 200ms);
    DVT_EXPECT(c, !ipad->board_id());
    ipad->resume();
    if (settle(c, node, *ipad)) DVT_EXPECT(c, ipad->board_id() == kFirstBoard);
}

void a_board_that_cannot_open_says_why_and_opens_when_the_main_node_starts_again(Checks& c) {
    MainNode node;
    Folder folder;
    node.cannot_open = "the main node cannot open this board; its log says why";
    auto ipad = open_ipad(folder, node.endpoint());
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return !ipad->problem().empty(); }));
    if (ipad->problem() != node.cannot_open) c.failures.push_back("it says something else: " + ipad->problem());
    const std::string address = node.address();
    node.stop();
    node.cannot_open.clear();
    node.start(address);
    if (settle(c, node, *ipad)) DVT_EXPECT(c, ipad->problem().empty());
}

void a_board_that_cannot_open_is_asked_for_again_until_it_opens(Checks& c) {
    MainNode node;
    Folder folder;
    const std::string why = node.cannot_open = "the main node cannot open this board; its log says why";
    auto ipad = open_ipad(folder, node.endpoint());
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->problem() == why; }))) return;
    bool says_why = true;
    const auto run_on_until = [&](auto done) {
        return run_until(&node, *ipad, [&] {
            says_why &= ipad->problem() == why;
            return done();
        });
    };
    const auto run_on = [&] { return run_on_until([end = Clock::now() + 200ms] { return Clock::now() >= end; }); };
    node.loads = true;
    if (!DVT_EXPECT(c, run_on_until([&] { return node.is_waited_for(); }))) return;
    run_on();
    node.loads = false;
    run_on();
    DVT_EXPECT(c, says_why);
    node.cannot_open.clear();
    if (settle(c, node, *ipad)) DVT_EXPECT(c, ipad->board_id() == kFirstBoard && ipad->problem().empty());
}

void a_main_node_that_answers_nothing_is_reported_once_and_joined_when_it_comes(Checks& c) {
    const std::string key = dvb::make_key();
    Folder folder;
    std::vector<std::string> reports;
    auto silent = std::make_unique<SilentPort>();
    const std::string address = silent->address;
    auto ipad = open_ipad(folder, address + "#" + dvb::key_hash(key), ipad_key(), [&](const std::string& m) {
        if (m.starts_with("network:")) reports.push_back(m);
    });
    DVT_EXPECT(c, run_until(nullptr, *ipad, [&] { return !ipad->problem().empty(); }));
    const std::string out_of_reach = "The cluster can't be reached from here.";
    if (ipad->problem() != out_of_reach + "\nIf it is running, allow DaVinci in Settings › Privacy & Security › Local Network.")
        c.failures.push_back("it says something else: " + ipad->problem());
    // Later attempts fail without another word.
    run_for(nullptr, *ipad, 4s);
    if (DVT_EXPECT(c, reports.size() == 1)) DVT_EXPECT(c, reports.front().find(address + " over UDP: ") != std::string::npos);
    DVT_EXPECT(c, !ipad->joined());

    silent.reset();
    MainNode node(key, address);
    if (!settle(c, node, *ipad)) return;
    DVT_EXPECT(c, ipad->problem().empty());

    // It has been there, so the local network isn't what keeps it away.
    node.stop();
    DVT_EXPECT(c, run_until(nullptr, *ipad, [&] { return !ipad->problem().empty(); }));
    if (ipad->problem() != out_of_reach) c.failures.push_back("away again it says something else: " + ipad->problem());
}

void a_main_node_with_another_key_is_refused(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.address() + "#" + dvb::key_hash(dvb::make_key()));
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return !ipad->problem().empty(); }));
    run_for(&node, *ipad, 1s);
    DVT_EXPECT(c, !ipad->joined() && !ipad->machine());
    if (ipad->problem().find("key is not accepted") == std::string::npos) c.failures.push_back("the refusal does not name the key: " + ipad->problem());
    // It answered, so the network lets the iPad through.
    DVT_EXPECT(c, ipad->problem().find("Local Network") == std::string::npos);
}

void a_main_node_found_at_a_new_address_is_the_same_board(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    if (!settle(c, node, *ipad)) return;
    const dv::Id machine = ipad->machine();
    const dv::Id mine = make_at(ipad->world(), machine, 1);
    ipad->step();
    if (!settle(c, node, *ipad)) return;

    const std::string before = node.address();
    node.stop();
    // Made while it is away, so it must still be here to send once the main node is found.
    const dv::Id meanwhile = make_at(ipad->world(), machine, 2);
    run_for(nullptr, *ipad, 50ms);
    node.start("127.0.0.1:0");
    if (!DVT_EXPECT(c, node.address() != before)) return;
    ipad->set_address(node.address());
    DVT_EXPECT(c, ipad->address() == node.address());
    if (!settle(c, node, *ipad)) return;
    DVT_EXPECT(c, ipad->machine() == machine && x_of(ipad->world(), mine) == 1);
    DVT_EXPECT(c, x_of(node.world(), meanwhile) == 2 && count_at(node.world(), 2) == 1);
}

// The iPad was given one address and reaches its main node at another, as at home and away, or on Wi-Fi beside Docker.
void another_board_opens_at_the_address_in_use_when_the_known_one_is_dead(Checks& c) {
    MainNode node;
    Folder folder;
    const SilentPort dead;
    const std::string live = node.address();
    auto ipad = open_ipad(folder, node.endpoint(), ipad_key(), {}, Timers::Apps);
    if (!settle(c, node, *ipad)) return;
    ipad->set_address(dead.address);
    run_for(&node, *ipad, 50ms);
    DVT_EXPECT(c, ipad->joined() && ipad->address() == dead.address);

    node.stop();
    node.start(live, kSecondBoard);
    ipad->open_board(kSecondBoard);
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->joined() && ipad->board_id() == kSecondBoard && ipad->board(); }, 5s));
}

// The app keeps what the cluster names, and the next launch starts away from home with nothing else.
void the_next_launch_finds_the_cluster_at_every_address_it_named(Checks& c) {
    MainNode node;
    Folder folder;
    const std::string home = node.address(), away = "[::1]" + home.substr(home.rfind(':')), endpoint = node.endpoint();
    node.also_at = {away};
    node.outside = "[::1]:9";
    std::string kept;
    {
        auto ipad = open_ipad(folder, endpoint);
        DVT_EXPECT(c, ipad->cluster().empty());
        if (!settle(c, node, *ipad)) return;
        kept = ipad->cluster();
    }
    if (kept != home + "," + away + ",[::1]:9" + endpoint.substr(endpoint.find('#'))) c.failures.push_back("it keeps " + kept);
    node.stop();
    node.also_at.clear();
    node.outside.clear();
    node.board_listens = {"[::1]:0"};
    node.start(away);
    auto ipad = open_ipad(folder, kept);
    DVT_EXPECT(c, ipad->address() == home);
    if (settle(c, node, *ipad)) DVT_EXPECT(c, ipad->board_id() == kFirstBoard);
}

// As when Tailscale is switched on; or the iPad is paired again, which begins its connection to the cluster anew.
void the_cluster_is_found_at_an_address_that_it_names_while_joined(Checks& c) {
    for (const bool paired_again : {false, true}) {
        MainNode node;
        Folder folder;
        auto ipad = open_ipad(folder, node.endpoint());
        if (!settle(c, node, *ipad)) return;
        const std::string away = "[::1]" + node.address().substr(node.address().rfind(':'));
        node.also_at = {away};
        node.look_where();
        DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->cluster().find(away) != std::string::npos; }));
        node.also_at.clear();
        if (paired_again) ipad->pair(kCode);
        expect_found_away(c, node, *ipad);
    }
}

// Bonjour finds it at an address that it doesn't name itself, and there again once it has named its own.
void a_main_node_is_found_again_where_it_was_found_before(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    if (!settle(c, node, *ipad)) return;
    const std::string home = node.address(), found = "[::1]" + home.substr(home.rfind(':'));
    ipad->set_address(found);
    DVT_EXPECT(c, ipad->address() == found);
    node.also_at = {"127.0.0.1:9"};
    node.look_where();
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->address() == home; }));
    node.also_at.clear();
    ipad->set_address(found);
    expect_found_away(c, node, *ipad);
}

// The iPad reaches the cluster at the address that this names as the one outside. There the board's own number is another machine's.
void from_outside_a_board_is_dialed_only_where_the_router_has_it(Checks& c) {
    MainNode node;
    Folder folder;
    node.outside = node.address();
    node.board_port_at_home = 9;
    auto ipad = open_ipad(folder, node.endpoint());
    if (settle(c, node, *ipad)) DVT_EXPECT(c, ipad->board_id() == kFirstBoard && ipad->problem().empty());
}

void a_stopped_main_node_is_noticed_with_the_apps_own_timers(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint(), ipad_key(), {}, Timers::Apps);
    if (!settle(c, node, *ipad)) return;
    const std::string address = node.address();
    node.stop();
    // The stack's idle timeout alone would take 30 s.
    DVT_EXPECT(c, run_until(nullptr, *ipad, [&] { return !ipad->joined(); }, 5s));
    node.start(address);
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->joined() && ipad->board_id() == kFirstBoard; }));
}

void input_waits_for_the_view_and_carries_the_step_on_screen(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    DVT_EXPECT(c, !ipad->router());
    ipad->feed(touch(dv::input::Phase::Down, 1, 500, 400, 0, 0.5f), dv::input::Source::Pencil);
    if (!ready_board(c, node, *ipad)) return;
    DVT_EXPECT(c, ipad->router()->viewer() == ipad->view_entity());
    DVT_EXPECT(c, ipad->router()->screen_step() == ipad->world().board_step());
    DVT_EXPECT(c, ipad->input_time(0) == 0);
}

void pointers_are_never_reused_across_launches(Checks& c) {
    MainNode node;
    Folder folder;
    constexpr uint32_t kContact = 7;
    dv::input::PointerId first;
    {
        auto ipad = open_ipad(folder, node.endpoint());
        first = ipad->pointer(kContact);
        DVT_EXPECT(c, (first & 0xFFFFFFFFu) == kContact && ipad->pointer(kContact + 1) != first);
    }
    DVT_EXPECT(c, open_ipad(folder, node.endpoint())->pointer(kContact) != first);
}

void a_key_is_read_back_and_named_by_its_hash(Checks& c) {
    const std::string key = dvb::make_key();
    DVT_EXPECT(c, key.find("PRIVATE KEY") != std::string::npos);
    DVT_EXPECT(c, dvb::key_hash(key).size() == 64 && dvb::key_hash(key) != dvb::key_hash(dvb::make_key()));
    DVT_EXPECT(c, dvb::key_hash("no key").empty());
    // The stack names itself by the same hash, so a pin made from it matches.
    MainNode node(key);
    DVT_EXPECT(c, node.endpoint().ends_with("#" + dvb::key_hash(key)));
}

} // namespace dvt
