#include <fstream>
#include <iterator>
#include <vector>

#include "../../Vendor/DaVinci/tests/ipad_code/code/fall.hpp"
#include "davinci/lib/tree_systems.hpp"
#include "davinci/payloads.hpp"
#include "rig.hpp"

// Agents' systems in this iPad's tree: C++ that CI's Linux job compiled to WebAssembly as the main node does, and that comes from the main node.
namespace dvt {

using namespace std::chrono_literals;

namespace {

constexpr const char* kFall = "fall";
constexpr double kHigh = 100;

double height(dv::World& w, dv::Id id) {
    const dv::Placement* at = w.alive(id) ? w.get<dv::Placement>(id) : nullptr;
    return at ? at->pos.y : kHigh;
}

// Puts the code into the iPad's tree, as the main node does when an agent's code calls w.system with that iPad.
bool put_system(Checks& c, MainNode& node, dv::Id ipad) {
    dv::World& w = node.world();
    std::ifstream file(c.resources + "/fall.wasm", std::ios::binary);
    const std::vector<char> code{std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>()};
    auto systems = dv::tree_systems::list(w, ipad);
    if (!DVT_EXPECT(c, !code.empty() && systems)) return false;
    dv::tree_systems::Listed& fall = systems->emplace_back();
    fall.name = kFall;
    fall.code = w.payloads().put(code.data(), code.size(), w.step_number());
    fall.since = w.step_number();
    fall.author.agent = 1;
    dv::tree_systems::set_list(w, ipad, *systems);
    return true;
}

// A thing on the iPad's board that the agent's system lets fall and bounce, as high each time; none if it doesn't fall there.
dv::Id falling_thing(Checks& c, MainNode& node, dvb::BoardSession& ipad) {
    const dv::Id board = ready_board(c, node, ipad);
    if (!board) return {};
    dv::World& w = node.world();
    const dv::Id thing = w.create(board);
    dv::Placement at;
    at.pos.y = kHigh;
    w.set(thing, at);
    w.set(thing, falling::Falls{0, 1});
    if (!put_system(c, node, ipad.machine())) return {};
    return DVT_EXPECT(c, run_until(&node, ipad, [&] { return height(ipad.world(), thing) < kHigh / 2; })) ? thing : dv::Id{};
}

} // namespace

void an_agents_system_from_the_main_node_moves_something_here(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    const dv::Id thing = falling_thing(c, node, *ipad);
    if (!thing) return;
    // It runs on the iPad alone, and the main node has where that moved the thing.
    DVT_EXPECT(c, ipad->world().has_system(kFall) && !node.world().has_system(kFall));
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return height(node.world(), thing) < kHigh / 2; }));
    // Down and up again while the main node does nothing.
    DVT_EXPECT(c, run_until(nullptr, *ipad, [&] { return height(ipad->world(), thing) > kHigh / 2; }));
    DVT_EXPECT(c, run_until(nullptr, *ipad, [&] { return height(ipad->world(), thing) < kHigh / 2; }));
}

void an_agents_system_that_is_taken_away_stops_here(Checks& c) {
    MainNode node;
    Folder folder;
    auto ipad = open_ipad(folder, node.endpoint());
    const dv::Id thing = falling_thing(c, node, *ipad);
    if (!thing) return;
    dv::World& mine = ipad->world();
    DVT_EXPECT(c, mine.has_system(kFall));
    node.world().remove_system(dv::Machine{ipad->machine()}, kFall);
    DVT_EXPECT(c, run_until(&node, *ipad, [&] { return !mine.has_system(kFall); }));
    const double stopped = height(mine, thing);
    run_for(&node, *ipad, 200ms);
    DVT_EXPECT(c, height(mine, thing) == stopped);
}

} // namespace dvt
