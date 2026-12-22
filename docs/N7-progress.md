# N7 step 1: progress note

Branch `pi/N7-ios` (DaVinci-iOS), brief `davinci-pi/briefs/N7.md`. No PR yet.
Push with `git push origin HEAD:refs/heads/pi/N7-ios`: this worktree's branch tracks origin/main, so a bare push goes to the wrong place.

## Done

- Read the brief and every source it lists, the core at DaVinci `pi/N4`, the old app on `main` and the board view on `ios-board-view` (6ebd17c).
- `Vendor/DaVinci` pinned to `pi/N4` head 09fed98 (this commit). The app on this commit is still the old TCP app, so `build.yml` on it is expected to fail: the core no longer has `sync_client` or `Viewer`.
- No app code written yet. Everything below is the plan, checked against the core.

## Build route (chosen)

The core's own CMake, run in the app's CI the way DaVinci's CI runs it, then linked into the app:

- `Tools/build-core.sh iphoneos|iphonesimulator`:
  - OpenSSL from `Vendor/DaVinci/.github/apple/openssl.sh` (`ios` / `ios-simulator`), cached with actions/cache keyed on that script's hash.
  - iphoneos: the `ios-core` job's own configure (Xcode generator, `-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DDV_BUILD_TESTS=OFF -DDV_BUILD_BENCH=OFF -DDV_BUILD_QUIC=ON`), building `dv_core dv_quic dv_render_metal` with `-- -sdk iphoneos CODE_SIGNING_ALLOWED=NO`.
  - iphonesimulator: `quic.yml`'s simulator configure (Ninja, `CMAKE_OSX_SYSROOT=iphonesimulator`, arm64, `CMAKE_MACOSX_BUNDLE=OFF`, RelWithDebInfo), same targets, `-j 4`.
  - Every `.a` the build made, plus `libssl.a` and `libcrypto.a`, merged with `libtool -static` into `Build/Core/<sdk>/libdavinci_core.a`. OpenSSL's headers are copied to `Build/Core/<sdk>/include`.
- `project.yml`:
  - `DaVinciNative` compiles only `Native/` and `Bridge/`, with header paths `core`, `core/include`, `third_party/xxhash` and `Build/Core/$(PLATFORM_NAME)/include`.
  - It keeps `XXH_INLINE_ALL` (dv_xxhash INTERFACE) and `-ffp-contract=off` (dv_exact_float PUBLIC). The core's headers have no NDEBUG-dependent layout.
  - The app and `DaVinciNativeTests` link with `LIBRARY_SEARCH_PATHS=$(SRCROOT)/Build/Core/$(PLATFORM_NAME)` and `-ldavinci_core`, plus Network, Metal and QuartzCore.
  - iPadOS target stays 17.0.
- Why: the core's own build is the only one its CI checks, so the app gets exactly the flags, defines, DV_COMMIT and submodule set DaVinci tests. Listing the core's sources in xcodegen (the old way) cannot follow picoquic/picotls/miniupnpc/pcpnatpmp's own CMake.
- Scene shaders for the tests only (Q2: nothing bundled in the app):
  - A Linux job builds `Tools/SceneShaders` (a CMake project that `add_subdirectory`s the core, with Slang 2026.23.1 linux-x86_64-glibc-2.28, sha256 1027518f8cb6930142f5dd6323bb22151c6cf0faa24dd0cd83c80f3ee8522f42, as DaVinci's `gpu` job pins it). Force `DV_BUILD_TESTS/BENCH/BOARD_PROCESS=OFF`.
  - That project's `scene-shaders` tool links `dv_shader_compiler`. It compiles `shaders/scene_cull.slang` and `shaders/scene.slang` (search paths `shaders`, `third_party/harfbuzz/src`), calls `dv::render::store(world, compiled)` to fill the payload hashes, and writes `<name>.shader` in `tests/gpu/exchange.cpp`'s format: (uint64 length, bytes) blobs, record `encode(shader)` first, then the SPIR-V and each entry's MSL.
  - Uploaded as an artifact, downloaded into the native test bundle's resources.
  - The tests' main node imports them as `exchange.cpp import_shader` does (`payloads().put` each blob, `decode_shader` + `render::put`), and pins them so nothing sweeps them.
  - `put_shader_file` is gone on pi/N4, and `dv-shaderc` there writes `.spv`/`.metal` files only, hence the small tool.

## Design readings to state in the PR's "Design changes"

- Row 13 folder keying: `Boards/<main node key hex>-<own key hex>`. A new main node key (a new board) or a new iPad key (Keychain wiped) means a new folder, so a copy never mixes. Other folders are left alone, so switching back finds the old copy. No claim file.
- Fresh world device is `dv::kLocalDevice` (0xFFFF), never 0 (0 is the main node). Nothing is created before `TreeSync::joined()`. TreeSync sets the device on join.
- Commit in the first message: `dv::net::build_commit()` (the core's DV_COMMIT at the pinned submodule).
- Board element (Q1) on the iPad: the machine element's child that carries `input::Inkable`. The background is its `board::Background` or white (`board::background(w)` reads Root, which an iPad's world lacks).
- Input: only Pencil and touch (row 10). Indirect pointer and mouse are dropped: `InputSource.mouse` is removed from the bridge, and `TouchTranslator.source(of:)` returns nil for indirect touches. `Input.source` is the touch or Pencil part's Id.
- Queue limits: the iPad's stack uses a copy of `node_limits()` from DaVinci `node/main.cpp`. **Core finding:** it should move into the core so both sides share one set.

## Native design (to write)

- `Native/identity.{hpp,cpp}`, OpenSSL as `node/main.cpp make_identity` does it:
  - `make_key()` returns a P-256 PEM.
  - `key_hash(pem)` is `key_fingerprint(i2d_PUBKEY)`, the same as the stack's `certificate_key`.
  - `write_identity(pem, dir, QuicIdentity&)` writes the key (mode 0600) and a fresh self-signed certificate (the certificate is only a carrier) each launch.
- `Native/board_session.{hpp,cpp}`. The order is forest.hpp's:
  - `open_world` loads `folder/world` if it exists, else `World::create(kLocalDevice)`. Then `on_error`, then `payloads().backing = save::payload_reader(world dir)`. That must come before TreeSync, which captures it. Then `register_framework`.
  - `open_link` builds `QuicStack` (limits, identity, `accept_peer = Network::peer_hook(false)`, commit, a test `tune` hook; it listens nowhere), then `Network` (IPad, commit, `main_endpoint = host:port#key`), then `TreeSync` (`session_file = folder/session`, timing).
  - Then `board::Library(w).open()` (a machine's library makes no root), then the `Saver(w, folder/world, 0)`.
  - `close_link()` is `flush_storage()`, then reset sync, network and stack (forest.hpp `leave()`).
  - `suspend()` is `close_link()` then the saver's flush and reset. `resume()` reopens the saver and the link.
  - `set_address(host:port)` re-points: it keeps the pinned key, then closes and reopens the link.
  - `machine()` is `Id(device,1)` once the device is known.
  - `tend_parts()` (row 9): find the existing parts among the machine's children:
    - touch and Pencil: `InputSource` + `InputCategory` Finger/Pencil;
    - screen: `OutputPort` + `Screen`;
    - view: the screen's `ScreenView`, else a child with `ViewState`.
  - Only when joined, make the missing ones:
    - view: `ViewState{}`;
    - screen: `OutputPort` + `Screen{points,scale,refresh,P3}` + `ScreenView{view}`;
    - each source: `InputSource` + `InputCategory` + `InputBinding{{},UnderPointer}`.
  - Write `Screen` when the view lays out.
  - Router: `Router(w, library.picking(), view, settings)`, then `LocalHolds`, `input::install`, `ink_input::install`. Leave `may_change` at its default (the N4 report says every element may change by default).
  - `feed()` sets `in.source` to the part and `in.at = board_point(ViewState, *screen_for_view(w, view), in.screen)`.
  - `problem()`, in order: stack error, network error, joined, otherwise `stack.link_stats(QuicStack::reach_link(key,true))->last_failure`. It is reported only when it changes (keeps trying quietly). Still to check: the `last_failure` texts in `core/src/net/quic/*.cpp` stay stable across retries.
  - `drained()` is `sync.outbox()==0`.
- `Native/board_renderer.{hpp,cpp}`, from 6ebd17c:
  - `open(world, order, &error)` takes no shader dir.
  - `use_scene(cull, draw)` puts `scene_description(cull, draw, renderer.scene().kinds())` and pins it.
  - `draw(view, texture|handle, w, h, background)` draws the background pass, then the renderer with `clear=false` and `methods=IPadNative`.
  - Production has no scene source until step 2's core component, so `renderProblem` says so.
- `Native/nw_link.*` deleted.
- Bridge:
  - `makeKey()`, `keyHash(pem)`.
  - `Board::open(keyPem, launch, identityDir, folder, mainEndpoint)` is always non-null and carries `error()`.
  - `setAddress`, `address`, `problem`, `joined`, `drained`, `device`, `suspend`, `resume`, `feed` (no mouse), `setScreen(w,h,scale,hz)`, `openRenderer`, `gpu`, `draw`, `renderProblem`.
- App:
  - `DeviceKey` keeps the PEM in the Keychain (ThisDeviceOnly) and keeps the launch counter.
  - `BoardFiles`: identity dir and board folders out of backups.
  - `BoardView` and `BoardViewController` from 6ebd17c, with UIUpdateLink only under `#available(iOS 18)` and a CADisplayLink fallback on 17.
  - `BoardHost` drains while joined and `!drained()`.

## Q3 pairing (user 12-22): app side in step 1

- Register the `davinci` URL scheme. `davinci://join?address=<host:port>&key=<64 hex>` comes from a camera QR, AirDrop or a tap, through `scene(_:openURLContexts:)` and `connectionOptions.urlContexts`.
- The link pins the key and saves the last address in the Keychain (the same service as DeviceKey), then opens that main node's board folder (a new BoardHost and root view controller).
- A "Pair with link…" item goes in the app menu (`buildMenu`). The status label becomes a button whose menu has the same item, for touch. It presents an alert with a text field. Build no other UI.
- If the pinned node does not answer (the board reports a problem and has not joined), browse Bonjour `_davinci._udp` with `NWBrowser(.bonjourWithTXTRecord)`. Take the result whose TXT `key` equals the pinned key, resolve it to host:port (`NWConnection` UDP, `currentPath.remoteEndpoint`), then call `board.setAddress` and save the address.
  - **Contract for step 2's advertiser:** TXT key `key` = main node key hex.
- Info.plist: `NSLocalNetworkUsageDescription`, `NSBonjourServices = [_davinci._udp]`, `CFBundleURLTypes` with scheme `davinci`.
- `DAVINCI_NODE` stays the CI default. It accepts the link or `host:port#key`.
- Tests:
  - a link parses and joins;
  - a wrong key is refused (C++: an endpoint with another key never joins, and `problem()` names the refused key; Swift: a Bonjour result with another key is ignored);
  - re-finding works through a stub browse result (Swift: a stub browser feeds BoardHost, then `board.address()` and the saved address change; C++: `set_address` from a dead address to the real one joins the same machine).
- Add ledger rows with the source "user 12-22, Q3".

## Tests to write first (Native, XCTest .mm over C++ scenarios, in-process main node over loopback QUIC)

The main node: `World(kNodeDevice)`, `register_framework`, `QuicStack` (limits, identity from `make_key` + `write_identity`, `peer_hook(true)`, listen `127.0.0.1:0`, fast reconnect). Then `Network(main)` (installs pairing), `TreeSync(main)` and `Library.open()`. A helper makes Q1's board element under a machine: `create(machine)` + `Inkable` + `Placement` (+`Background`). A test-local stand-in component `{Hash128 cull, draw}` on it names the imported scene shaders (Q2).

1. Joins and is paired as an iPad with its build commit (`IPad`, `Version.commit == build_commit()`, device = machine's).
2. A relaunch with the same Keychain key gets the same machine element and device number (same folder, and a fresh folder).
3. Screen, touch, Pencil and view are made once under the machine element and reach the main node. A relaunch does not duplicate them.
4. A Pencil stroke through the router reaches the main node live and finished. **Expected to fail on pi/N4** (see findings); mark it `XCTExpectFailure` naming the gap.
5. Ink, text and image made by the main node under the board element arrive. Text is laid out on the iPad (glyph runs non-empty). The image's bytes arrive (PNG made with UIGraphicsImageRenderer in the .mm).
6. Suspend waits for `outbox()==0`, then closes the link and saver cleanly. Resume, and a relaunch on the same folder, catch up on what the main node changed meanwhile.
7. A main node answering nothing fails clearly (`problem()` non-empty, reported once) and keeps trying. It joins once a main node with that key starts listening on that port (key known in advance from `key_hash`).
8. Wrong key refused; re-finding by `set_address` (Q3).
9. Pointers never reused across launches.
10. Drawing on the simulator GPU: the board view draws the main node's red line on the board element's blue background with the stand-in scene; text draws glyph pixels.

Also update the Swift tests: DeviceKey (PEM; the reinstall check prints `DAVINCI_DEVICE_KEY=<key hash>`), BoardFiles (folder keying), the pairing link, the finder, BoardHost and TouchTranslator (no mouse).

## Open findings (core, to report; do not work around)

1. **Router has no target on empty space on a machine.** `routing.cpp` `path_of`, `handler_target` and Focus fall back to `root(w)` (the element with `Root`), and an iPad's world has none. The recognizers `dv.navigate`, `dv.erase` and `dv.ink.cut` are keyed to `Root` too. So on pi/N4 a Pencil stroke on empty board space, two-finger pan and zoom, and the erasers do nothing on the iPad.
   Recommendation for step 2: on a machine, the fallback is its board element (the `Inkable` child of `Id(device,1)`), and those recognizers key to it. Root stays the fallback on the main node.
2. **Q2's carrier component is not in the core yet.** The tests use a stand-in. Production reads nothing until step 2 adds the component, so a real iPad draws only the background.
3. **`node_limits()` lives in `node/main.cpp`.** The iPad copies it; it belongs in the core.

## Next, in order

1. Write the tests above and the headers, then commit and push.
2. Write `Tools/build-core.sh`, `Tools/SceneShaders`, `build.yml` and `project.yml`.
3. Write the Native, Bridge and App code, delete `nw_link`, then commit and push.
4. Open the PR to main with the progress note, Design changes and ledger.
5. Iterate CI to green (poll at most every 150 s).
6. Step 1b (the PKToolPicker palette), after step 1 is green.

Recheck `git ls-remote https://github.com/DDI-droid/DaVinci refs/heads/pi/N4` and move the pin if it moved.

## CI

The push of this commit runs `build.yml` on the old app code with the new pin. Expect a failure: the old app uses the removed TCP sync client. Leave it.
