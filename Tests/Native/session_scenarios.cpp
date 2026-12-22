#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>

#include "davinci/lib/ink.hpp"
#include "davinci/lib/machines.hpp"
#include "davinci/lib/media.hpp"
#include "davinci/lib/text.hpp"
#include "network_setup.hpp"
#include "pictures.hpp"
#include "rig.hpp"

namespace dvt {

using namespace std::chrono_literals;

namespace {

constexpr const char* kFont = "InterVariable.ttf";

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

// How many elements stand at x.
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

void makes_its_parts_once_under_its_machine_element(Checks& c) {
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
        DVT_EXPECT(c, shows && shows->view == views.front() && ipad->view_element() == views.front());

        std::vector<dv::Id> parts = sources;
        parts.push_back(screens.front());
        parts.push_back(views.front());
        if (first.empty()) first = parts;
        DVT_EXPECT(c, std::is_permutation(parts.begin(), parts.end(), first.begin(), first.end()));
    }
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
        const dv::Id view = ipad->view_element();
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
        const dv::ViewState* view = w.get<dv::ViewState>(ipad->view_element());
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
    if (!settle(c, node, *ipad)) return;
    const dv::Id mine = make_at(ipad->world(), ipad->machine(), 1);
    ipad->step();
    DVT_EXPECT(c, !ipad->drained());
    if (!settle(c, node, *ipad)) return;
    DVT_EXPECT(c, x_of(node.world(), mine) == 1);

    ipad->suspend();
    DVT_EXPECT(c, ipad->suspended() && !ipad->joined());
    const uint64_t frozen = ipad->world().step_number();
    const dv::Id theirs = make_at(node.world(), ipad->machine(), 3);
    run_for(&node, *ipad, 200ms);
    DVT_EXPECT(c, ipad->world().step_number() == frozen && !ipad->world().alive(theirs));

    ipad->resume();
    DVT_EXPECT(c, !ipad->suspended());
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return x_of(ipad->world(), theirs) == 3 && ipad->joined(); }));
    DVT_EXPECT(c, x_of(node.world(), mine) == 1);
}

void a_relaunch_sends_changes_made_offline_and_catches_up(Checks& c) {
    MainNode node;
    Folder folder;
    dv::Id mine, theirs, machine;
    {
        auto ipad = open_ipad(folder, node.endpoint());
        if (!settle(c, node, *ipad)) return;
        machine = ipad->machine();
        mine = make_at(ipad->world(), machine, 1);
        ipad->step();
        if (!settle(c, node, *ipad)) return;
        // Out of reach: what it does now waits in its session file.
        SilentPort nowhere;
        ipad->set_address(nowhere.address);
        place(ipad->world(), mine, 9);
        ipad->step();
        DVT_EXPECT(c, !ipad->drained());
        theirs = make_at(node.world(), machine, 4);
        node.step();
    }
    auto ipad = open_ipad(folder, node.endpoint());
    DVT_EXPECT(c, ipad->machine() == machine && x_of(ipad->world(), mine) == 9 && !ipad->drained());
    if (!settle(c, node, *ipad)) return;
    DVT_EXPECT(c, x_of(node.world(), mine) == 9);
    DVT_EXPECT(c, x_of(ipad->world(), theirs) == 4);
}

void a_new_ipad_asks_which_board_is_open_and_opens_its_folder(Checks& c) {
    MainNode node;
    Folder folder;
    const std::string boards = folder.path + "/boards";
    {
        auto ipad = open_ipad(folder, node.endpoint());
        ipad->set_screen(kScreen, kScale, kRefresh);
        run_for(nullptr, *ipad, 100ms);
        DVT_EXPECT(c, ipad->board_id() == 0 && !ipad->router());
        DVT_EXPECT(c, !std::filesystem::exists(boards));
        // A new iPad may be closed and opened before it knows its board.
        ipad->suspend();
        DVT_EXPECT(c, ipad->suspended());
        ipad->resume();
        DVT_EXPECT(c, !ipad->suspended() && !std::filesystem::exists(boards));
        if (!ready_board(c, node, *ipad) || !settle(c, node, *ipad)) return;
        DVT_EXPECT(c, ipad->board_id() == kFirstBoard);
        // The parts are of the world it keeps, made once.
        DVT_EXPECT(c, children_with<dv::InputSource>(node.world(), ipad->machine()).size() == 2);
        DVT_EXPECT(c, children_with<dv::ViewState>(node.world(), ipad->machine()).size() == 1);
    }
    DVT_EXPECT(c, dv::save::load(boards + "/000000000000000a/world").board_id == kFirstBoard);
    node.stop();
    auto ipad = open_ipad(folder, "127.0.0.1:9#" + dvb::key_hash(ipad_key()));
    DVT_EXPECT(c, ipad->board_id() == kFirstBoard && ipad->machine());
}

void two_boards_of_one_main_node_stay_apart(Checks& c) {
    MainNode node;
    Folder folder;
    constexpr double kSaved = 101, kOffline = 102, kTurnedAway = 103, kSecond = 104;
    const std::string address = node.address(), endpoint = node.endpoint();
    dv::Id mine;
    {
        auto ipad = open_ipad(folder, endpoint);
        if (!settle(c, node, *ipad)) return;
        mine = make_at(ipad->world(), ipad->machine(), kSaved);
        ipad->step();
        if (!settle(c, node, *ipad)) return;
        // The main node goes, and the iPad works on.
        node.stop();
        place(ipad->world(), mine, kOffline);
        run_for(nullptr, *ipad, 50ms);
        DVT_EXPECT(c, !ipad->drained());
    }
    auto ipad = open_ipad(folder, endpoint);
    DVT_EXPECT(c, ipad->board_id() == kFirstBoard && x_of(ipad->world(), mine) == kOffline);
    make_at(ipad->world(), ipad->machine(), kTurnedAway);
    run_for(nullptr, *ipad, 50ms);

    // It is back with another board open: the iPad goes there by itself and leaves its changes behind.
    node.start(address, kSecondBoard);
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->board_id() == kSecondBoard; }))) return;
    // The app may be killed before it joins, and must not open the first board again then.
    uint64_t last = 0;
    std::ifstream(folder.path + "/boards/last") >> std::hex >> last;
    DVT_EXPECT(c, last == kSecondBoard && !ipad->joined());
    if (!settle(c, node, *ipad)) return;
    make_at(ipad->world(), ipad->machine(), kSecond);
    ipad->step();
    if (!settle(c, node, *ipad)) return;
    for (dv::World* w : {&node.world(), &ipad->world()}) {
        DVT_EXPECT(c, count_at(*w, kSaved) == 0 && count_at(*w, kOffline) == 0 && count_at(*w, kTurnedAway) == 0);
        DVT_EXPECT(c, count_at(*w, kSecond) == 1);
    }

    // The first board again, while the iPad runs: its own changes come now, once, and nothing of the second.
    switch_board(node, kFirstBoard);
    if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->board_id() == kFirstBoard; }))) return;
    if (!settle(c, node, *ipad)) return;
    DVT_EXPECT(c, x_of(node.world(), mine) == kOffline);
    for (dv::World* w : {&node.world(), &ipad->world()}) {
        DVT_EXPECT(c, count_at(*w, kSaved) == 0 && count_at(*w, kOffline) == 1 && count_at(*w, kTurnedAway) == 1);
        DVT_EXPECT(c, count_at(*w, kSecond) == 0);
    }
}

void the_last_board_opens_with_no_main_node(Checks& c) {
    MainNode node;
    Folder folder;
    const std::string endpoint = node.endpoint();
    const auto x_on = [](uint64_t board) { return board == kFirstBoard ? 1.0 : 2.0; };
    {
        auto ipad = open_ipad(folder, endpoint);
        for (const uint64_t board : {kFirstBoard, kSecondBoard}) {
            if (board != kFirstBoard) switch_board(node, board);
            if (!DVT_EXPECT(c, run_until(&node, *ipad, [&] { return ipad->board_id() == board; }))) return;
            if (!settle(c, node, *ipad)) return;
            make_at(ipad->world(), ipad->machine(), x_on(board));
            ipad->step();
            if (!settle(c, node, *ipad)) return;
        }
    }
    node.stop();
    auto ipad = open_ipad(folder, endpoint);
    run_for(nullptr, *ipad, 50ms);
    DVT_EXPECT(c, ipad->board_id() == kSecondBoard && !ipad->joined());
    DVT_EXPECT(c, count_at(ipad->world(), x_on(kSecondBoard)) == 1 && count_at(ipad->world(), x_on(kFirstBoard)) == 0);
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
    DVT_EXPECT(c, ipad->problem().find(address) != std::string::npos && ipad->problem().find("UDP") != std::string::npos);
    // Later attempts fail without another word.
    run_for(nullptr, *ipad, 4s);
    DVT_EXPECT(c, reports.size() == 1);
    DVT_EXPECT(c, !ipad->joined());

    silent.reset();
    MainNode node(key, address);
    if (!settle(c, node, *ipad)) return;
    DVT_EXPECT(c, ipad->problem().empty());
}

void a_main_node_with_another_key_is_refused(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.address() + "#" + dvb::key_hash(dvb::make_key()));
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return !ipad->problem().empty(); }));
    run_for(&node, *ipad, 1s);
    DVT_EXPECT(c, !ipad->joined() && !ipad->machine());
    if (ipad->problem().find("key is not accepted") == std::string::npos) c.failures.push_back("the refusal does not name the key: " + ipad->problem());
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
    node.start("127.0.0.1:0");
    if (!DVT_EXPECT(c, node.address() != before)) return;
    ipad->set_address(node.address());
    DVT_EXPECT(c, ipad->address() == node.address());
    if (!settle(c, node, *ipad)) return;
    DVT_EXPECT(c, ipad->machine() == machine && x_of(ipad->world(), mine) == 1);
}

void input_waits_for_the_view_and_carries_the_step_on_screen(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    DVT_EXPECT(c, !ipad->router());
    ipad->feed(touch(dv::input::Phase::Down, 1, 500, 400, 0, 0.5f), dv::input::Source::Pencil);
    if (!ready_board(c, node, *ipad)) return;
    DVT_EXPECT(c, ipad->router()->viewer() == ipad->view_element());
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
