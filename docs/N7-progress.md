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
- Pinned to DaVinci `main` 678652d (ci 51918839468 and quic 51918839433 green), which adds faster turns and queries to 14cb816, where step 2 merged as PR 35. The tree of 14cb816 is that of `pi/N7` 6ade542, which was green (ci 51571805573, quic 51571805525). The network version is 2, so an older main node turns the app away and the status says why.

## Last round, with the core on `main`

- The iPad looks for its main node over Bonjour a second after it dials without joining, not only once that dial has failed, up to 5 s later (`BoardHost.looksAfter`). An iPad that joins sooner, as over Tailscale, doesn't look, so iPadOS doesn't ask it about the local network. That holds for the first join only: from then on the iPad knows the main node's home address too, and a reconnect tries it.
- No keyboard on the iPad (user, 12-24). "Pair with link…" opens `PasteLinkViewController`, with iPadOS's paste button (`UIPasteControl`) and no text field. `Tests/UI` taps it in the app, where a link pasted moves the dial to its address.
- Apple's colour picker, behind the palette's colour wheel, has text fields on its Sliders tab, and it runs outside the app. The one switch Apple documents, `allowsColorSelection` on a pen, takes away the choice of colour as a whole. The user chose to keep the wheel; see below.
- Our word is "entity": the status, the app's own names, comments and this repo's texts say it.

## After the review of a486e97, which was clean

- Apple's palette stays as it is, with its colours and its wheel (user, 12-26: "keep apples with the wheel"). It replaces "remove the wheel" of 12-24. The seven tools with fixed colours are gone: `allowsColorSelection = false` left the colours and the wheel in place, and a second touch on the wheel still opened Apple's colour picker (run 51610755560).
- That picker has number fields, so it is the one place in the app where a keyboard can come up. The user knows and chose it. The app itself adds no way to type.
- The palette hides after 10 seconds without a choice, and not while something is open over it: Apple's colour picker, a tool's popover, its own menu or the app's paste button. The 10 seconds start over once that closes. PencilKit presents its popovers from a window UIKit adds to the app's scene (`UITextEffectsWindow`), which the public `UIWindowScene.windows` lists, so `Palette` finds them by `presentedViewController`, with no private API. Before, someone who opened the picker 8 seconds after the last choice lost it 2 seconds later (review of a77dc5b).
- `testAChosenColourBecomesTheCoresPenAndALaterStartKeepsIt` runs the native tests' main node in the UI test's process (`Tests/UI/LiveMainNode`). The app pairs with it, and the main node says which pen it has: a colour touched beside the tools, one from Apple's picker while the picker is still open, and that one again after another start. That a Pencil stroke has the pen's colour is `the_palettes_tool_is_used_and_kept_once`.
- OPEN, in the core: by its code, a line drawn with one finger is deleted when the finger lifts. It shows only where "Only Draw with Apple Pencil" is off; the Pencil isn't affected. For a finger, `Navigate` and `InkStroke` are both in the arena, neither accepts, and at the lift `Arena::sweep` takes the first one, `Navigate`, so `InkStroke::lost` deletes the stroke (`routing.cpp`, `interact.cpp`, `ink_interact.cpp`, the same at 14cb816 and 678652d). Found when a UI test's finger line never reached the main node (run 51919888750). No core test of it has run yet. The core's own finger test never lifts a lone finger. Until it is fixed the UI tests can't draw: they have no Pencil.
- iPadOS 18 is the minimum (user, 12-24). The low-latency Pencil mode needs it. The branches for 17 are gone from `Palette`, `FrameLink` and `TouchInput`. `Vendor/DaVinci/.github/apple/openssl.sh` still builds OpenSSL for 17.0 and later, which 18 can use.
- A pairing link opened while the paste button is open closes it first (`SceneDelegate.join`). A link for another main node then replaces the old screen; one for the same main node moves the open board and keeps the screen.
- `BoardHost.pen` says which pen the core has, for the test that picks every tool. Swift hides `BoardHost.board` from the tests, since its type is a C++ class, so what they check needs a property of its own. `DAVINCI_PALETTE_SECONDS` in the environment keeps the palette up for the UI tests, whose steps take several seconds each.
- Squeeze: PencilKit has a palette of its own for it, with a colour button. As PencilKit's code reads, it is only a fallback, for a squeeze no app takes, and this app takes them. To be checked with a Pencil Pro.

## Drawing is a system (branch `pi/render-system`)

- `BoardRenderer::show` adds `dv.render` to the board's world right after `dv.scene`, the last of the core's own systems in Publish; `leave` removes it. So a step ends by drawing, after it has sent its changes.
- The app hands a step the way to its next frame, `BoardHost.displayTick(nextFrame:)`, and `dv.render` asks for it when it runs. The display's drawable is then taken as late as before. The app still presents it and says which step is on screen.
- In the background a step gets no way to a frame, so none is asked for. Without a GPU the world has no `dv.render`.
- When the main node has opened another board, the step that notices it still draws the old one. The next step draws the new one.
- The direct `BoardRenderer::draw` into the device's own texture stays for the tests that read pictures back.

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
- Red on b2a6ba1 (run 51610755560), same pin: 66 tests passed, and the one that said the colour wheel does nothing failed.
- Green on e2e1c20 (run 51922839916), same pin, 66 tests, with Apple's colours and wheel.
- Green on a77dc5b (run 51927067999), on DaVinci `main` 678652d, 66 tests. Its review found that the palette closed Apple's colour picker, and that a link for the same main node left the paste button open; 7c013d7 has the tests for both without the fix (run 51931357633).
- PR 2 is open to `main`.

## Next

`build.yml` green on the head (PR 2's description names the run), and the PR's ledger filled for it. Then step 4, the measurement on the real iPad (row 22).
