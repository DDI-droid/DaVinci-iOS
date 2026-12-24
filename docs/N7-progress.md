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
- The stand-ins are gone: pairing makes the board entity (`machines::own_board`), `render::SceneShaders` on it names the scene, and `net::default_limits()` replaces the app's copy.
- `BoardRenderer` reads the scene and the background from the board entity each frame.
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
- Pinned to DaVinci `main` 14cb816, where step 2 merged as PR 35. Its tree is that of `pi/N7` 6ade542, which was green (ci 51571805573, quic 51571805525). Its network version is 2, so an older main node turns the app away and the status says why.

## Last round, with the core on `main`

- The iPad looks for its main node over Bonjour a second after it dials without joining, not only once that dial has failed, up to 5 s later (`BoardHost.looksAfter`). An iPad that joins sooner, as over Tailscale, doesn't look, so iPadOS doesn't ask it about the local network. That holds for the first join only: from then on the iPad knows the main node's home address too, and a reconnect tries it.
- No keyboard on the iPad (user, 12-24). "Pair with link…" opens `PasteLinkViewController`, with iPadOS's paste button (`UIPasteControl`) and no text field. `Tests/UI` taps it in the app, where a link pasted moves the dial to its address.
- Apple's colour picker, behind the palette's colour wheel, has text fields on its Sliders tab, and it runs outside the app. The one switch Apple documents, `allowsColorSelection` on a pen, takes away the choice of colour as a whole. The user decided on it; see below.
- Our word is "entity": the status, the app's own names, comments and this repo's texts say it.

## After the review of a486e97, which was clean

- OPEN, the colour wheel (user, 12-24: "remove the wheel"). `allowsColorSelection = false` on every ink, which Apple documents as "Present color selection UI to the user", does not hide the colours or the wheel beside the tools: on iPadOS 26.5 (run 51604101288) both are still there. PencilKit has no public switch for them. In the simulator with 26.5 a touch on the red colour changes nothing and the first touch on the wheel only selects it, but the second one opens Apple's colour picker with its text fields (run 51610755560, `palette-wheel-again.png`). So a way to the keyboard is left, and `testThePalettesColoursAndWheelDoNothing` is red until that is settled; every other test passes. Whether the app gets a small palette of its own instead is the user's decision.
- `Palette.tools()` lists seven inks, each with its own colour and identifier and `allowsColorSelection = false`, and the eraser. That switch takes the opacity slider away too; the thickness stays.
- The green is darker than Apple's swatch (#53D769), which is hard to see on white paper (contrast 1.9 to 1; ours has 3.5).
- The palette saves under a new name, `DaVinci.fixed-colours`. PencilKit gives a tool it doesn't know what it saved for one of the same ink, so under the old name all four pens would get the old pen's thickness, and the first start could pick another than the black one. The colour would stay ours even then, and a test checks that.
- iPadOS 18 is the minimum (user, 12-24), because `allowsColorSelection` came with it. The branches for 17 are gone from `Palette`, `FrameLink` and `TouchInput`. `Vendor/DaVinci/.github/apple/openssl.sh` still builds OpenSSL for 17.0 and later, which 18 can use.
- A pairing link opened while the paste button is open closes it and then replaces the old screen (`SceneDelegate.show`).
- `BoardHost.pen` says which pen the core has, for the test that picks every tool. Swift hides `BoardHost.board` from the tests, since its type is a C++ class, so what they check needs a property of its own. `DAVINCI_PALETTE_SECONDS` in the environment keeps the palette up for the UI tests, whose steps take several seconds each.
- Squeeze: PencilKit has a palette of its own for it, with a colour button. As PencilKit's code reads, it is only a fallback, for a squeeze no app takes, and this app takes them. To be checked with a Pencil Pro.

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
- Green on 17c1074 (run 51128193310), on `pi/N7` 8491e76, with that fix; reviewed clean.
- Green on a486e97 (run 51589211307), on DaVinci `main` 14cb816, 59 tests; reviewed clean.
- Red on b2a6ba1 (run 51610755560), same pin: 66 tests pass, and the one for the colour wheel fails, as above.
- PR 2 is open to `main`.

## Next

The user's decision on the colour wheel, and what it needs. `build.yml` green on the head (PR 2's description names the run), and the PR's ledger filled for it. Then step 4, the measurement on the real iPad (row 22).
