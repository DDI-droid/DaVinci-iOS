#pragma once
#include "davinci/lib/board.hpp"
#include "davinci/lib/interact.hpp"

// What the main node itself does from DaVinci's N7 step 2 on; the app's step 3 deletes this file for the core's own.
namespace dvt {

// Q2: names the scene's render description on an iPad's board element.
struct SceneName {
    dv::Hash128 description;
};

// Q1: pairing makes the iPad's board element, a child of its machine element.
inline dv::Id make_board(dv::World& w, dv::Id machine) {
    const dv::Id board = w.create(machine);
    w.add<dv::input::Inkable>(board);
    w.set(board, dv::Placement{});
    return board;
}

} // namespace dvt

DV_FIELDS(dvt::SceneName, description)
DV_DELIVERY(dvt::SceneName, ::dv::Delivery::Pushed, description)
DV_SPARSE(dvt::SceneName)
