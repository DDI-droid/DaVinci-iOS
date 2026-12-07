# DaVinci iOS

The iPad app for DaVinci. The iPad is the interface; the node ([DaVinci](https://github.com/DDI-droid/DaVinci)) holds
each board's world and renders heavy content. Both sides compile the same C++20 core.

The app before the v1 rewrite is archived on the `archive/pre-v1` branch.

## Layout

| Path | What |
|---|---|
| `App/` | The Swift app: a full-screen Metal view with a small status overlay |
| `Bridge/` | Plain C++ classes Swift calls (with a module map), so Swift never imports the core's template headers |
| `Vendor/DaVinci/` | The node repo as a git submodule; the app compiles its `core/src/*.cpp` directly |
| `project.yml` | XcodeGen spec; the Xcode project is generated from it and not committed |

## How the core comes in

`Vendor/DaVinci` tracks the node repo's `main`. The app target compiles `Vendor/DaVinci/core/src/*.cpp` as C++20 with
`Vendor/DaVinci/core/include` and `Vendor/DaVinci/third_party/xxhash` on the header path and `XXH_INLINE_ALL` defined
(xxHash is the core's only dependency, a submodule of the node repo). Swift talks to C++ through Swift/C++ interop
(`SWIFT_OBJC_INTEROP_MODE = objcxx`) and imports only `Bridge/`.

To move to a newer core:

```
git submodule update --remote --recursive Vendor/DaVinci
git add Vendor/DaVinci
```

## Build

GitHub Actions builds an unsigned `DaVinci.ipa` on every push to `main` (`.github/workflows/build.yml`) and uploads it
as the `DaVinci-ipa` artifact.

On a Mac:

```
git clone --recursive https://github.com/DDI-droid/DaVinci-iOS
cd DaVinci-iOS
brew install xcodegen
xcodegen generate
open DaVinci.xcodeproj
```

For an existing clone, `git submodule update --init --recursive` fetches the core and xxHash.
