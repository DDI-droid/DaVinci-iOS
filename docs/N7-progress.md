# N7 step 1: progress note

Branch `pi/N7-ios` (DaVinci-iOS), brief `davinci-pi/briefs/N7.md`.
Push with `git push origin HEAD:refs/heads/pi/N7-ios`: this worktree's branch tracks origin/main, so a bare push goes to the wrong place.

## Written

- Build route: `Tools/build-core.sh` runs the core's own CMake; `Tools/SceneShaders` compiles the scene shaders for the tests on Linux. Both work in CI.
- `Native/`: `network_setup` (key, certificate), `board_session` (world, QUIC, network, tree sync, saver, parts, router), `board_renderer`. `nw_link` is gone.
- `Bridge/`: the board without a mouse or a dev link; keys and hashes.
- `App/`: `Keychain`, `DeviceKey`, `MainNode`, `Pairing`, `NodeFinder`, `AppFiles`, `BoardHost`, `BoardView`, `FrameLink`, `BoardViewController`.
- `Tests/Native`: `rig` (a main node and iPads in one process), `session_scenarios`, `drawing_scenarios`, `pictures` (PNG files).
- `Tests/App`: key, links, finder, pairing, files, lifecycle, touch.

## Departures from the first plan

- The identity sits in `Native/network_setup`.
- No `buildMenu` item: "Pair with link…" is only in the status button's menu, which touch reaches.

## Step 3, on the same branch

- Pinned to `pi/N7` (it contains `pi/N4`). The final pin moves to DaVinci's `main` once PR 33 and step 2 merge.
- The stand-ins are gone: pairing makes the board element (`machines::own_board`), `render::SceneShaders` on it names the scene, and `net::default_limits()` replaces the app's copy.
- `BoardRenderer` reads the scene and the background from the board element each frame.
- Drawing, pan and zoom, and erasing on the empty board run as ordinary tests; the `XCTExpectFailure` marks are gone.
- `NodeFinder` looks afresh every 10 s until the node is reached, because Bonjour's listing says nothing when a listed node only changes address.

## Step 3b, on the same branch: the iPad stores nothing of a board

- Gone: the saver, the saved world, the session file, `Boards/`, `last`, and their tests. `Application Support/DaVinci` holds only `Identity/`.
- `BoardSession` keeps its world, `TreeSync` and `Network` for as long as the board is open. `suspend()`/`resume()` are the core's `QuicStack::pause()`/`unpause()` (row 33), and a new address is `Network::set_main_endpoint` (row 34). Another board open on the main node: everything closes and opens again without a board.
- Tests: `draws_on_while_its_main_node_is_away`, the same through the background, `shows_no_board_until_its_main_node_is_there`, `two_boards_of_one_main_node_stay_apart`, and `a_stopped_main_node_is_noticed_with_the_apps_own_timers` (row 32).
- From the review of d060765: the status names Settings › Privacy & Security › Local Network while nothing has ever answered; the palette test hides it by a touch on the board.
- From the review of 6c2d4db: when the app may be suspended is `BoardSession::ready_to_suspend()`, tested with a stroke finished just before leaving. A touch that ends while the board is suspended still gets through, so the next stroke draws.
- When the main node has another board open, the new session dials the address in use, not the one given: that one may be dead while another of the main node's addresses works (row 35). Test `another_board_opens_at_the_address_in_use_when_the_known_one_is_dead`.
- An address found over Bonjour is dialed while the app runs and never saved: it holds on that network only. The saved address changes only from a pairing link.
- `QuicStack::unpause()` can fail only on an address the stack listens on, and the app listens on none, so `resume()` does not try it again. Its dials open their own sockets and retry by themselves.
- Pinned to `pi/N7` 8491e76, which has rows 32 to 37 and is green itself (ci 51124223396, quic 51124223554). Its network version is 2, so an older main node turns the app away and the status says why.

## State

- Step 1 green on a320274 (run 51006320306), on `pi/N4` ccc4ffd.
- Step 1b (row 29) green on 83413d2 (run 51017972377): `App/Palette`, `App/BoardTool`, `BoardSession::use_tool`.
- Step 3 green on e5d292c (run 51018132518), on `pi/N7` 03d0505.
- Pin moved to `pi/N7` cd388b3: green on 958f0e0 (run 51023578504), with `draws_its_saved_board_with_no_main_node`.
- The works-alone test found that an iPad kept the main node's component numbers nowhere, so ink drawn after an offline start was lost. The core fixed it (`b550962`).
- Row 31 with a folder per board green on d060765 (run 51059630408), on `pi/N7` 781ed4f; reviewed clean, then replaced by step 3b. `BoardRenderer` keeps the GPU and moves between worlds.
- Step 3b green on ff5dcbf (run 51072196144), on `pi/N7` 148fe2b. That core could stop or pause without sending its close while a record waited; e6a101c fixes it, so only the pin moved after.
- The pin at e6a101c green on 6c2d4db (run 51081671305); its review found no wrong behaviour.
- Red on afca303 (run 51112189992), on `pi/N7` 6121e89: a stroke cancelled before the iPad heard back from the main node came back unfinished. The core sent a new stroke before its order key, so the main node gave it one and then refused the delete. Fixed in the core (row 37); the app's test is unchanged.
- PR 2 is open to `main`.

## Next

`build.yml` green on the head (PR 2's description names the run), and the PR's ledger filled for it. Then the pin moves to DaVinci's `main` after PR 33 and step 2 merge.
