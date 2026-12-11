# DaVinci iOS

The iPad app for DaVinci. The iPad is the interface; the node ([DaVinci](https://github.com/DDI-droid/DaVinci)) holds
each board's world and renders heavy content. Both sides compile the same C++20 core.

The app before the v1 rewrite is archived on the `archive/pre-v1` branch.

## Layout

| Path | What |
|---|---|
| `App/` | The Swift app: the board view (a Metal layer UIKit's update link drives) with a small status overlay |
| `Native/` | The iPad's C++: the board session (world, library, saving, sync client) and the dev link over Network.framework |
| `Bridge/` | Plain C++ classes Swift calls (with a module map), so Swift never imports the core's template headers |
| `Tests/App/` | Swift tests hosted by the app: the Keychain device key, board folders, lifecycle, touch translation |
| `Tests/Native/` | The board session and dev link against a node in the same process, over real loopback connections; the board drawn by the core's renderer on the simulator's GPU |
| `Vendor/DaVinci/` | The node repo as a git submodule; the app compiles its `core/src` and the core's libraries directly |
| `project.yml` | XcodeGen spec; the Xcode project is generated from it and not committed |

## How the core comes in

`Vendor/DaVinci` tracks the node repo's `main`. One static library target, `DaVinciNative`, holds all of the app's C++:
the core's `core/src` as C++20, the core's libraries (xxHash inline, HarfBuzz from its single-file `harfbuzz.cc` with
its hb-gpu encoders, SheenBidi, libunibreak, stb_image and cgltf, all submodules of the node repo under `third_party/`),
the core's Metal backend (`core/apple`, Objective-C++ with ARC), and `Bridge/`. Like the core's own build, it compiles with `-ffp-contract=off`, so floats match the node's to the bit.
The app links it. Swift talks to C++ through Swift/C++ interop (`SWIFT_OBJC_INTEROP_MODE = objcxx`) and imports only
`Bridge/`.

To move to a newer core:

```
git submodule update --remote --recursive Vendor/DaVinci
git add Vendor/DaVinci
```

## The board on the iPad

- **Device key.** 64 random bits in the Keychain (`AfterFirstUnlockThisDeviceOnly`, never synced), made on first launch.
  Keychain items outlive the app, so a reinstalled iPad keeps its key and the node gives it the same device number.
  Beside it the Keychain keeps the last launch's number, raised each time a board opens.
- **Board folder.** `Application Support/DaVinci/Boards/<board>/` holds the saved world (`world/`) and the sync
  client's session file (`session/`), out of backups. A folder written under another device key starts over.
- **Dev link.** One TCP connection to the node per link, through Network.framework. Attempts that wait or fail are
  replaced after a jittered backoff; a path that stays unusable is given up; a better path is dialed and swapped in once
  ready. The build setting `DAVINCI_NODE` (`host:port`) names the node; empty keeps the board offline.
- **Input.** The board view reads every coalesced touch sample (predicted ones marked as preview only), Pencil
  hover, double-tap and squeeze, and the final values of estimated Pencil samples, numbers each contact once (64 bits:
  the launch's number above the launch's count of contacts, so no number repeats on the iPad) and feeds the core's
  router, which runs the library's recognizers (ink, navigation, manipulation, erasers, gestures). Records
  carry nanoseconds since the board opened, never the device's uptime itself. The system's "Only Draw with Apple
  Pencil" setting feeds the router's setting of the same name.
- **Drawing.** Each UIKit update (UIUpdateLink, at the display's full rate) steps the board once and draws one frame
  after that update's touches; while the Pencil is down the link asks for iPadOS's low-latency mode for drawing apps.
  The core's renderer draws through its Metal device straight into the display layer's drawable, which is in the
  working space (16-bit float, extended linear Display P3), over the board's background; the submit waits for the GPU,
  so one frame is in flight. The library's shaders ship in the app as shader files the node's dv-shaderc writes (CI's
  `shaders` job), so a board draws before the iPad has reached a node.
- **Background.** On entering the background the app keeps stepping the board, under a background task, until the
  node has its changes on disk, then closes the link and saves cleanly; it reconnects in the foreground.

## Build

GitHub Actions builds an unsigned `DaVinci.ipa` on every push (`.github/workflows/build.yml`) and uploads it as the
`DaVinci-ipa` artifact. The same workflow runs both test bundles on an iPad simulator and checks that the device key
survives uninstalling the app.

On a Mac:

```
git clone --recursive https://github.com/DDI-droid/DaVinci-iOS
cd DaVinci-iOS
brew install xcodegen
xcodegen generate
open DaVinci.xcodeproj
```

For an existing clone, `git submodule update --init --recursive` fetches the core and its libraries.
