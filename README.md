# DaVinci iOS

The iPad app for DaVinci, for iPadOS 18 and later. The iPad is the interface; the main node
([DaVinci](https://github.com/DDI-droid/DaVinci)) holds the board, keeps a copy of each iPad's tree and renders heavy
content. Both sides run the same C++20 core.

The app before the v1 rewrite is archived on the `archive/pre-v1` branch.

## Layout

| Path | What |
|---|---|
| `App/` | The Swift app: the board view, touch and Pencil input, the Keychain key, pairing and finding the main node |
| `Native/` | The iPad's C++: the board session (world, library, QUIC, tree sync) and the board renderer |
| `Bridge/` | Plain C++ classes Swift calls (with a module map), so Swift never imports the core's template headers |
| `Tests/App/` | Swift tests hosted by the app: the Keychain key, pairing links, finding the main node, files, lifecycle, the palette, touch translation |
| `Tests/UI/` | The app touched as a person does: pairing with the paste button, the palette, and the pen and the finger's line a main node in the test's process gets from it |
| `Tests/Native/` | The board session and renderer against a main node in the same process, over QUIC on the loopback address, drawn on the simulator's GPU |
| `Tests/Upload/` | A stand-in for `xcodebuild` whose upload fails, and what the upload's log may show of it |
| `Tools/build-core.sh` | Builds the core for the iPad or the simulator with the core's own CMake |
| `Tools/archive.sh` | Archives the app for the iPad, unsigned |
| `Tools/need-keys.sh` | Stops an upload that lacks one of its keys, and names it |
| `Tools/upload.sh`, `Tools/export-options.plist` | Signs the archive and uploads it to TestFlight, and how Xcode does that |
| `Tools/check-app.py` | Checks that a built app is for the iPad alone, and has its icon and the reasons Apple asks for |
| `Tools/SceneShaders/` | A Linux tool that compiles the core's scene shaders for the tests' main node |
| `Vendor/DaVinci/` | The core, as a git submodule |
| `project.yml` | XcodeGen spec; the Xcode project is generated from it and not committed |

## How the core comes in

`Tools/build-core.sh iphoneos` (or `iphonesimulator`) builds OpenSSL and then the core's own targets (`dv_core`, `dv_quic`
with picoquic and picotls, `dv_render_metal`, `dv_ipad_code` with Wasmi) the way the core's CI builds them, and merges
everything into `build/core/<sdk>/libdavinci_core.a`. The app and the native tests link that one library, so floats and
protocol match the main node's. `DaVinciNative` holds only this repo's C++. Swift talks to it through Swift/C++ interop
(`SWIFT_OBJC_INTEROP_MODE = objcxx`) and imports only `Bridge/`.

To move to a newer core:

```
git submodule update --remote --recursive Vendor/DaVinci
git add Vendor/DaVinci
```

## The board on the iPad

- **Identity.** A P-256 key, made on the first launch and kept in the Keychain (`AfterFirstUnlockThisDeviceOnly`, never
  synced). Its hash names this iPad to the main node. Keychain items outlive the app, so a reinstalled iPad gets its
  machine entity and device number back. Beside it: the last launch's number, and the main node the iPad is paired with.
- **Pairing.** `davinci-node pair` prints `davinci://join?address=<host:port>&code=<hex>&key=<hex>`, also as a QR code.
  Opening it, or pasting it with the button under "Pair with link…" in the menu at the top left, pins the main node's key;
  a node with another key is refused. The code, good for one iPad, puts this one on the main node's list. The app never
  saves, shows or logs it, and forgets it once it is in. One pairing covers every board of that main node, the later ones
  too. When the app has not reached it after a second, it also looks for the key over Bonjour (`_davinci._udp`, TXT
  `key`) and dials the address it finds, for as long as it runs. A main node advertises itself when it runs with
  `--all-interfaces`. The build setting `DAVINCI_NODE` (the link, or `host:port#key`) names a main node for an iPad that is
  not paired yet.
- **From anywhere.** The main node tells the app every address it is reached at, the one that its router gives it outside
  too, and the app keeps them with the pairing and dials them all; another link of the same main node only goes in front
  of them. Away from home a board opens at its own port on that router. An iPad that changes networks with the app open
  looks for its main node at all of them again and goes on. While nothing answers, the status says "The cluster can't be
  reached from here."; it names the Local Network permission only until this iPad has been there once.
- **Turned away.** An iPad that is not on the main node's list, or was taken off it, says in the status to run
  `davinci-node pair` and scan its QR code, and goes on trying. Any new link of the open main node will do. The code is used
  up only if that main node had turned the iPad away.
- **Which board.** The app keeps one connection to the main node, asks it for its boards and opens one; the main node says
  on which port that board listens, and starts it first if it has to. Until there is a screen with the boards, the app
  opens the one that was opened last, and makes one if there is none (`BoardSession::open_last`, the one place that a screen
  replaces). After a lost connection and after the background it asks again, as the board may listen elsewhere by then,
  and every 5 seconds while the main node says that it can't open the board.
- **Its tree.** The iPad holds its own machine entity's tree and no other entity. It makes its touch, Pencil, screen and
  view entities once; the main node makes its board entity, names the scene's shaders on it, and draws there what agent
  code asks for.
- **Agents' systems.** A system or an observer that an agent's code puts into this iPad's tree comes from the main node as
  WebAssembly and runs here, over this tree only, also while the main node is away. None is part of the app. One that
  crashes or runs too long is off, and its author is told.
- **Nothing of a board is saved here.** Opening the app connects to the main node and gets the board from it; until
  then there is no board, and the status at the top left says why. While the app is in memory, a dropped connection loses
  nothing: drawing goes on, and every change is sent once when the main node is back, also after a trip to the background.
  Changes the main node does not have yet are gone when the app is closed. On disk there is only
  `Application Support/DaVinci/Identity/`, out of backups: the key's files as the network stack reads them.
- **Input.** Touch and the Pencil only: the app adds no way to type. The one place where a keyboard can come up is Apple's
  colour picker, behind the palette's colour wheel, which has number fields. The board view reads every coalesced sample
  (predicted ones marked as preview only), Pencil hover, double-tap and squeeze, and the final values of estimated Pencil
  samples, and feeds the core's router, which runs the library's recognizers. Contact numbers carry the launch's number,
  so none repeats on the iPad. With the system's "Only Draw with Apple Pencil" setting on, one finger pans the board. With it
  off, one finger draws, and its line stays when the finger lifts. Two fingers pan and zoom either way.
- **Tools.** Apple's tool picker is the palette, with its colours and its colour wheel: a pen, a monoline, a marker, an
  eraser for whole entities or parts of strokes, and the lasso, which circles things to move them together. Each ink's
  colour, opacity and thickness can be chosen, and a later start has them again. A vivid colour from the wheel, one that
  Display P3 has and sRGB lacks, is drawn as picked. The palette only sets the active tool on the iPad's view entity; the
  core's ink draws. It comes up when the board opens, on a Pencil squeeze or double-tap, and from the menu, and goes away
  when the board is touched or after 10 seconds without a choice. While Apple's colour picker or a popover is open, it
  stays, and the 10 seconds start once that closes.
- **Drawing.** The system `dv.render`, the last of each step, draws the board, so what a step changes is in the frame it
  draws, and a stroke shows in the frame its touch arrived in. Like any system it can be switched off by name, and the board
  goes on. The core's renderer draws into a Metal layer in its working space (16-bit float, linear Display P3), one frame per
  display update, at the display's full rate. On very large boards, heavy drawing data stays near the view; smaller boards stay loaded whole.
  It uses iPadOS's low-latency mode while the Pencil is down.
- **Background.** The app keeps stepping the board, under a background task, until the main node has saved what was changed
  before the app was left, then closes the connection and its sockets, which iPadOS may take from a suspended app. The board
  stays in memory and stands still, agents' systems too. In the foreground the app connects again, sends what changed since,
  and what was moving goes on from where it was.

## Build

GitHub Actions builds an unsigned `DaVinci.ipa` on every push (`.github/workflows/build.yml`, artifact `DaVinci-ipa`), runs
the three test bundles on an iPad simulator and checks that the key survives uninstalling the app. The drawing tests' renderings
and screenshots of the app are the artifact `board-pictures`. It also checks that the app has its icon, and that
`App/PrivacyInfo.xcprivacy` gives a reason for each API it uses that Apple wants one for (`Tools/check-app.py`).

To put the app on TestFlight, for internal testers, run the workflow `testflight` on `main`: on GitHub under Actions, with
"Run workflow", or

```
gh workflow run testflight.yml -R DDI-droid/DaVinci-iOS
```

Apple's cloud-managed certificate signs it, so no certificate is kept. The build number is the number of the run. The bundle
ID `com.ddidroid.davinci` has to be registered on developer.apple.com and have its app in App Store Connect, and the
repository's environment `testflight` needs:

| Name | What |
|---|---|
| `ASC_KEY_ID`, a secret | The ID of a team key with the Admin role, from App Store Connect, Users and Access, Integrations |
| `ASC_ISSUER_ID`, a secret | The issuer ID, on the same page |
| `ASC_PRIVATE_KEY`, a secret | The text of that key's `.p8` file, which Apple lets you download once |
| `APPLE_TEAM_ID`, a secret | The team ID, from developer.apple.com/account, Membership details |

On a Mac (CMake, Ninja and XcodeGen from Homebrew, and Rust from rustup.rs):

```
git clone --recursive https://github.com/DDI-droid/DaVinci-iOS
cd DaVinci-iOS
Tools/build-core.sh iphoneos
xcodegen generate
open DaVinci.xcodeproj
```

The drawing tests also need the scene shaders in `build/shaders`, and the tests of agents' systems their code in
`build/agent-code`; CI compiles both on Linux (artifacts `scene-shaders` and `agent-code`).
