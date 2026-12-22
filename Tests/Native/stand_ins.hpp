#pragma once
#include "davinci/lib/board.hpp"
#include "davinci/lib/interact.hpp"

// What the main node itself does from DaVinci's N7 step 2 on; the app's step 3 deletes this file for the core's own.
namespace dvt {

// Q2: names the scene's shader records on an iPad's board element.
struct SceneShaders {
    dv::Hash128 cull, draw;
};

// Q1: pairing makes the iPad's board element once, a child of its machine element.
inline dv::Id make_board(dv::World& w, dv::Id machine) {
    for (dv::Handle kid : w.kids(machine))
        if (w.has<dv::input::Inkable>(kid)) return kid.id;
    const dv::Id board = w.create(machine);
    w.add<dv::input::Inkable>(board);
    w.set(board, dv::Placement{});
    return board;
}

} // namespace dvt

DV_FIELDS(dvt::SceneShaders, cull, draw)
DV_SPARSE(dvt::SceneShaders)
