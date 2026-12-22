# N7 step 1: progress note

Branch `pi/N7-ios` (DaVinci-iOS), brief `davinci-pi/briefs/N7.md`.
Push with `git push origin HEAD:refs/heads/pi/N7-ios`: this worktree's branch tracks origin/main, so a bare push goes to the wrong place.

## Written

- Build route: `Tools/build-core.sh` runs the core's own CMake; `Tools/SceneShaders` compiles the scene shaders for the tests on Linux. Both work in CI.
- `Vendor/DaVinci` pinned to `pi/N4` head ccc4ffd.
- `Native/`: `network_setup` (key, certificate, queue limits), `board_session` (world, QUIC, network, tree sync, saver, parts, router), `board_renderer`. `nw_link` is gone.
- `Bridge/`: the board without a mouse or a dev link; keys and hashes.
- `App/`: `Keychain`, `DeviceKey`, `MainNode`, `Pairing`, `NodeFinder`, `BoardFiles`, `BoardHost`, `BoardView`, `FrameLink`, `BoardViewController`.
- `Tests/Native`: `rig` (a main node and iPads in one process), `session_scenarios`, `drawing_scenarios`, `pictures` (PNG files), `stand_ins.hpp`.
- `Tests/App`: key, links, finder, pairing, files, lifecycle, touch.

## Departures from the first plan

- The queue limits and identity sit in `Native/network_setup`.
- No `buildMenu` item: "Pair with link…" is only in the status button's menu, which touch reaches.
- `Boards/<main node key>-<iPad key hash>` lives beside `Identity/` in `Application Support/DaVinci`.

## Step 3 drops

- `Tests/Native/stand_ins.hpp`, for the board element pairing makes (Q1) and the component that names the scene (Q2, `render::SceneShaders`). The app then reads that component on its board element and calls `BoardRenderer::use_scene`; `BoardSession::board()` finds the element by the core's tag (`machines::board_of`); until then a real iPad draws only the background.
- The three `XCTExpectFailure` marks for row 25 (drawing, pan and zoom, erasers) in `Tests/Native/SessionTests.mm`.
- `queue_limits()` in `Native/network_setup`, once the core shares one set (row 27, `net::default_limits`).

## For step 2 (core)

- The scene's shader records and Metal code are payloads nested under the scene's description. Nothing references them, so the main node must keep them pinned.
- Bonjour: `_davinci._udp`, TXT `key` = the main node's key hash in hex. The app resolves the service over IPv4.

## State

- Step 1's simulator tests are green on a320274 (run 51006320306), with row 25's two as expected failures.
- Step 1b (row 29): `App/Palette`, `App/BoardTool`, `BoardSession::use_tool`, on this branch.

## Next

`build.yml` green on the head, then the PR to `main` with Design changes, the ledger and the pictures' link.

Recheck `git ls-remote https://github.com/DDI-droid/DaVinci refs/heads/pi/N4` and move the pin if it moved.
