# N7 step 1: progress note

Branch `pi/N7-ios` (DaVinci-iOS), brief `davinci-pi/briefs/N7.md`.
Push with `git push origin HEAD:refs/heads/pi/N7-ios`: this worktree's branch tracks origin/main, so a bare push goes to the wrong place.

## Written

- Build route: `Tools/build-core.sh` runs the core's own CMake; `Tools/SceneShaders` compiles the scene shaders for the tests on Linux. Both work in CI.
- `Native/`: `network_setup` (key, certificate), `board_session` (world, QUIC, network, tree sync, saver, parts, router), `board_renderer`. `nw_link` is gone.
- `Bridge/`: the board without a mouse or a dev link; keys and hashes.
- `App/`: `Keychain`, `DeviceKey`, `MainNode`, `Pairing`, `NodeFinder`, `BoardFiles`, `BoardHost`, `BoardView`, `FrameLink`, `BoardViewController`.
- `Tests/Native`: `rig` (a main node and iPads in one process), `session_scenarios`, `drawing_scenarios`, `pictures` (PNG files).
- `Tests/App`: key, links, finder, pairing, files, lifecycle, touch.

## Departures from the first plan

- The identity sits in `Native/network_setup`.
- No `buildMenu` item: "Pair with link…" is only in the status button's menu, which touch reaches.
- `Boards/<main node key>-<iPad key hash>` lives beside `Identity/` in `Application Support/DaVinci`.

## Step 3, on the same branch

- Pinned to `pi/N7` head cd388b3 (it contains `pi/N4`). The final pin moves to DaVinci's `main` once PR 33 and step 2 merge.
- The stand-ins are gone: pairing makes the board element (`machines::own_board`), `render::SceneShaders` on it names the scene, and `net::default_limits()` replaces the app's copy.
- `BoardRenderer` reads the scene and the background from the board element each frame.
- Drawing, pan and zoom, and erasing on the empty board run as ordinary tests; the `XCTExpectFailure` marks are gone.
- The iPad alone (the user's rule: after its first connection it works with the main node off): `works_alone_until_its_main_node_is_back`, with a main node that really stops and loads its save.
- `NodeFinder` looks afresh every 10 s until the node is reached, because Bonjour's listing says nothing when a listed node only changes address.

## State

- Step 1 green on a320274 (run 51006320306), on `pi/N4` ccc4ffd.
- Step 1b (row 29) green on 83413d2 (run 51017972377): `App/Palette`, `App/BoardTool`, `BoardSession::use_tool`.
- Step 3 green on e5d292c (run 51018132518), on `pi/N7` 03d0505.
- Pin moved to `pi/N7` cd388b3: green on 958f0e0 (run 51023578504), with `draws_its_saved_board_with_no_main_node`.
- Open: `works_alone_until_its_main_node_is_back` fails (runs 51029073200, 51029285543). Drawing alone and a relaunch work; once the main node is back the stroke is gone from both sides, and `drained()` says all was saved. Reading the core at cd388b3: an iPad's component numbers (`Store::wire_of`) are filled only by a join's types (`tree_sync.cpp:863`) and saved nowhere, so after a relaunch with no main node `each_component` (`sync.hpp:174`) and `write_values` (`tree_sync.cpp:2418`) skip every component. The fix belongs in the core.
- `PaletteTests` failed once in five runs (51029073200): it sleeps a fixed 1 s, on a runner where the whole test took 3.6 s.
- PR 2 is open to `main`.

## Next

`build.yml` green on the head (PR 2's description names the run), and the PR's ledger filled for it. Then the pin moves to DaVinci's `main` after PR 33 and step 2 merge.
