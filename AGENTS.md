# Notes for agents

- **Layout.** `PeachyEngine/` is a separate SwiftPM package with no Apple
  imports (`PeachyCore`, `PeachyFiles`, tests). `Sources/PeachyRenderer/` is
  pure Metal. `Sources/PeachyEmu/` is the SwiftUI app. `Support/` holds an
  Info.plist and entitlements that `xtool.yml` does not enable by default.
- **Checks.** `cd PeachyEngine && swift test` runs the container readers on any
  platform. The app and renderer need the Darwin SDK: `cd PeachyEmu && xtool
  dev`, or `swift build --swift-sdk` through xtool. Do not claim the UI was
  checked unless it was built and run on a device.
- **Language modes.** The engine targets use Swift 6 language mode; the
  Apple-only targets use Swift 5 mode because they touch UIKit and Metal
  objects, which are not all `Sendable`. Keep it that way unless you are
  prepared to audit every boundary.
- **The seam.** A core never touches Metal. It produces `GPUCommand` values and
  the renderer encodes them. Keep new graphics work inside that boundary;
  do not add Metal imports to `PeachyEngine`.
- **Formats.** Every reader validates bounds and sizes before it uses them.
  A new reader follows `NUPReader`: check the magic, check the declared size
  against the file size, check every offset against the file size, and throw
  `ContainerError` with the offset.
- **No game data.** Never add a game, a key, firmware or anything extracted
  from a game to this repository, and never print a key value.
- **Naming.** PeachyEmu is not affiliated with Nintendo, Ryujinx, Eglantine,
  MeloNX, Texel, nxnative or NX2Apple.
