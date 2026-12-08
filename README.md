# DaVinci iOS

The iPad app for DaVinci. The iPad is the interface; the node ([DaVinci](https://github.com/DDI-droid/DaVinci)) holds
each board's world and renders heavy content. Both sides compile the same C++20 core.

The app before the v1 rewrite is archived on the `archive/pre-v1` branch.

## Layout

| Path | What |
|---|---|
| `App/` | The Swift app: a full-screen Metal view with a small status overlay |
| `Bridge/` | Plain C++ classes Swift calls (with a module map), so Swift never imports the core's template headers |
| `Vendor/DaVinci/` | The node repo as a git submodule; the app compiles its `core/src` and the core's libraries directly |
| `project.yml` | XcodeGen spec; the Xcode project is generated from it and not committed |

## How the core comes in

`Vendor/DaVinci` tracks the node repo's `main`. One static library target, `DaVinciNative`, holds all of the app's C++:
the core's `core/src` as C++20, the core's libraries (xxHash inline, HarfBuzz from its single-file `harfbuzz.cc`,
stb_image and cgltf, all submodules of the node repo under `third_party/`), and `Bridge/`. The app links it. Swift talks
to C++ through Swift/C++ interop (`SWIFT_OBJC_INTEROP_MODE = objcxx`) and imports only `Bridge/`.

To move to a newer core:

```
git submodule update --remote --recursive Vendor/DaVinci
git add Vendor/DaVinci
```

## Build

GitHub Actions builds an unsigned `DaVinci.ipa` on every push (`.github/workflows/build.yml`) and uploads it as the
`DaVinci-ipa` artifact.

On a Mac:

```
git clone --recursive https://github.com/DDI-droid/DaVinci-iOS
cd DaVinci-iOS
brew install xcodegen
xcodegen generate
open DaVinci.xcodeproj
```

For an existing clone, `git submodule update --init --recursive` fetches the core and its libraries.
