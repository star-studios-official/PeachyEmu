# PeachyEmu

A Nintendo Switch 1 and Switch 2 player for iPhone, with a pure Metal renderer.

**This is the app shell, the file readers, the renderer and the bridge to two
real emulator cores. The cores are not in this package: MeloNX and lichii are
built as frameworks and loaded at run time.** Read [What is here](#what-is-here)
and [What is missing](#what-is-missing) before you build it.

It reads its reference material from the projects beside it in this repository:
MeloNX and Texel (`iosemu/`), Ryubing (`switch1/`), Eglantine and lichii
(`switch2/`), nxnative and NX2Apple.

---

## What is here

```
PeachyEmu/
├── Package.swift              the iOS app, built by xtool
├── xtool.yml                  bundle id, and optional Info.plist / entitlements
├── Sources/
│   ├── PeachyEmu/             the SwiftUI app: library, detail, player, settings
│   ├── PeachyRenderer/        pure Metal: device, swapchain, pipelines, MetalFX
│   └── ...
├── PeachyEngine/              a second SwiftPM package, with no Apple imports
│   ├── Sources/PeachyCore/    console families, game entry, keys, GPU commands,
│   │                          the EmulatorCore protocol, the core registry
│   ├── Sources/PeachyFiles/   NSP, XCI and NUP readers, prod.keys parser
│   ├── Sources/PeachyCores/   the run-time bridge to MeloNX and lichii
│   └── Tests/                 21 tests, all passing on Linux
├── Cores/                     the shim added to each core, and its build script
├── Docs/                      CORES.md, GRAPHICS.md, METAL_BACKEND.md,
│                              XNU_ON_LINUX.md
└── Support/                   the Info.plist (on) and the entitlements (off)
```

### The file layer

`PeachyFiles` reads the three containers, with real bounds checks:

| Format | What is read |
|---|---|
| **NSP** | the PFS0 table: every entry's name, offset and size, the ticket, the largest NCA as a hint for the program |
| **XCI** | the `HEAD` card header, the clear-text root HFS0, and each section (`secure`, `update`, `normal`, `logo`) as a nested HFS0 |
| **NUP** | the superblock, the table of contents with its SHA-256, every package (base, update, DLC), and each package's NACP name/author/version and JPEG or PNG icon |

The NUP reader needs no keys: a NUP is not encrypted. NSP and XCI names and
icons sit inside an encrypted NCA, so for those the title comes from the file
name (`Game [010015100B514000][v0].nsp`) until an NCA reader exists.

A compressed `.nsz` or `.xcz` is recognised and refused with a clear message.

### The cores

PeachyEmu does not contain an emulator. It loads one:

| Console | Core | Form |
|---|---|---|
| Switch 1 | MeloNX (Ryujinx) | `PeachyMeloNX.framework`, a .NET library |
| Switch 2 | lichii (yuzu) | `PeachyLichii.framework`, a C++ library |

Each core gets one small added file (`Cores/MeloNX/melonx_peachy.cs`,
`Cores/lichii/peachy_lichii.h`). It exposes ten plain C functions.
`PeachyCores` loads the framework with `dlopen`, checks all ten symbols, and
implements `EmulatorCore`. No core in the bundle means the console is greyed
out, not a crash.

Status, the missing pieces and the exact build commands are in
[Docs/CORES.md](Docs/CORES.md).

### The renderer

`PeachyRenderer` uses Metal only. There is no MoltenVK, no Vulkan and no
OpenGL anywhere in the project.

- a `CAMetalLayer` swapchain driven by `CADisplayLink`
- one triangle that covers the screen, so a frame is one draw
- a texture format table that maps NVN formats to Metal, including BC1 to BC7
  for the compressed textures most games ship
- `supportsBCTextureCompression` is checked at run time
- MetalFX spatial upscaling, for frames drawn below the display size
- shaders compiled from source at launch, because xtool's SwiftPM build has no
  Metal compiler

The seam between a core and the GPU is `GPUCommand` in `PeachyCore`: a short
command stream (render pass, pipeline, buffers, textures, draws). A core turns
the guest's NVN or Vulkan calls into that stream. This is the same design as
nxnative's NVN-on-Metal layer, and it is why one renderer can serve both
consoles.

---

### The player

- **Landscape.** The app turns with the phone. Settings has a **Landscape only**
  switch that holds it there. The Info.plist now lists all four orientations.
- **Controller.** A GameSir X5 Lite is an MFi extended gamepad, so it needs no
  code of its own. `GamepadManager` reads it and does two jobs: it moves the
  library menu (D-pad or left stick, A to open, B to close, left to Settings,
  right to Add) and it feeds the running core with the same
  `ControllerState` type touch input uses.
- **Core settings.** Each installed core gets its own section in Settings, built
  from `CoreSettingCatalog`. MeloNX: docked, render scale, vsync, frame cap,
  hypervisor. lichii: docked, render scale, vsync. Shared: picture mode.
- **JIT.** Settings checks whether this process may make memory executable, and
  says what to do when it may not.
- **Cores folder.** Copy `PeachyMeloNX.framework` into `Documents/Cores/` with
  the Files app, then tap **Reload cores**. No rebuild needed.

## What is missing

The core. PeachyEmu has no CPU, no kernel, no system services and no shader
translator. That is not a small gap: it is tens of person-years of work, and it
is why no pure-Swift Switch emulator exists.

The `EmulatorCore` protocol in `PeachyCore` marks the boundary. Four methods:
`boot`, `stepFrame`, `feed(input:)`, `shutdown`. A core registers itself in
`CoreRegistry` and the Play button starts working. The three realistic ways to
fill it:

1. **Ryujinx as an iOS framework** for Switch 1 (MIT). MeloNX in `iosemu/`
   already does exactly this on iOS; read how it hosts the .NET runtime and
   translates its Vulkan calls. This is the shortest path to a Switch 1 game
   running.
2. **Eglantine** for Switch 2 (`switch2/Eglantine`, MIT). It is C++ and it
   targets the Switch 2 GPU, so it is the closest thing to a core for that
   console. Its `NX2_GPU_THREAD_SPLIT.md` is worth reading before designing the
   renderer seam.
3. **nxnative's approach**: do not emulate. Rewrite the game's own code and run
   it natively with NVN on Metal. That is what `nxnative/` and `NX2Apple/` do,
   and it is the only route that currently plays Switch 2 games on an iPhone
   with usable speed.

Also missing:

- NCA decryption (`prod.keys` are parsed and stored, not used) and ticket
  parsing
- `.nsz` and `.xcz` decompression
- audio
- touch controls and controller mapping
- a shader translator (Maxwell to MSL): Ryujinx's translator plus SPIRV-Cross is
  the reference

---

## Build

xtool replaces Xcode. It needs Swift 6.4, the Darwin SDK and `usbmuxd`, all set
up with `xtool setup`.

### On Linux, with no device

This is checked: the app builds on Arch Linux with nothing from Apple.

```sh
xtool sdk status          # the Darwin Swift SDK
xtool metal-toolchain status
cd PeachyEmu
xtool dev build           # debug
xtool dev build -c release
```

That writes `PeachyEmu/xtool/PeachyEmu.app`, a bundle with an arm64 iOS
executable, `Info.plist`, `PkgInfo` and an empty `_CodeSignature`. It runs on a
device after it is signed. `xtool dev build` builds only; it does not install.

### On a device

```sh
cd PeachyEmu
xtool dev
```

`xtool dev` builds the package, signs it with your Apple ID and installs it on
the connected device. Your phone is an iPhone 16, so it runs the app natively on
A18. Add `--ipa` to `xtool dev build` for a `.ipa` file.

### Build the MeloNX core without a Mac

`.github/workflows/melonx-core.yml` builds `PeachyMeloNX.framework` on GitHub's
macOS runner. Open the **Actions** tab, pick **MeloNX core**, then **Run
workflow**. Download the **PeachyMeloNX** artifact when it finishes, unzip it,
and copy the framework into `Documents/Cores/` on the phone.

The runner has Xcode, so no `.nupkg` upload is needed: the job runs `dotnet
workload install ios`, which fetches the packs from NuGet.

### What Linux needs

| Piece | Command | State on this machine |
|---|---|---|
| xtool | `xtool setup` | installed, `/usr/local/bin/xtool` |
| Darwin Swift SDK | `xtool sdk install` | installed |
| Metal toolchain | `xtool metal-toolchain install` | installed, Metal 32023.850 |
| `usbmuxd` | your package manager | installed, for the device only |

Two fixes were needed for the first Linux build, and both are in the tree: an
`import QuartzCore` for `CAMetalDrawable`, and no `public` on `deinit`.

The shaders are still compiled from source at launch. The Metal toolchain above
can compile them ahead of time instead; that is the next step for the renderer,
not a requirement to build.

### Tests, anywhere

The engine's tests run anywhere, with no SDK and no device:

```sh
cd PeachyEmu/PeachyEngine
swift test
```

### Memory entitlements

Big games need `com.apple.developer.kernel.increased-memory-limit`. The files
are in `Support/`. Enable them by uncommenting the two lines at the end of
`xtool.yml`:

```yaml
infoPath: Support/Info.plist
entitlementsPath: Support/PeachyEmu.entitlements
```

Leave them off until `xtool dev` works without them, so that a plist problem is
not confused with a code problem. A free Apple ID cannot always sign the
increased-memory entitlement; a paid developer account can.

---

## Try it

1. Run `xtool dev` with the phone connected.
2. Tap **+** and pick an NSP, XCI or NUP file you made from your own game. It is
   copied into the app's `Documents/Games` folder.
3. Open the game. The detail screen lists what the readers found.
4. Tap **Play**. It shows the Metal test frame, and says that no core is
   running. A triangle on the screen means the GPU path works end to end.
5. Tap the key button to paste your own `prod.keys` and `title.keys`.

---

## Legal

You need your own game dumps and, for NSP and XCI, your own `prod.keys` from
your own console. PeachyEmu ships no games, no keys, no firmware and no
Nintendo code, and it never downloads any. Building a backup copy is not legal
everywhere; you are responsible for the law where you live. Not affiliated with
Nintendo.
