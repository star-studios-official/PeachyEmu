# Cores

PeachyEmu runs a game by loading an outside emulator as a framework and talking
to it through a small C API. This page says which core plays which console, what
is built, and what is still missing.

## Which core, which console

| Console | Core | Upstream | Language | State |
| --- | --- | --- | --- | --- |
| Switch 1 | MeloNX | Ryujinx fork | C# / .NET | Bridge written. Framework build needs macOS. |
| Switch 2 | lichii | yuzu fork | C++ / CMake | Contract written. Adapter not written yet. |

One game, one core. Each core is a separate framework in the app bundle:

```
PeachyEmu.app/
  Frameworks/
    PeachyMeloNX.framework
    PeachyLichii.framework
```

The app opens either way. A missing framework means the console is greyed out,
not a crash.

## The seam

Both cores export the same ten functions with their own prefix
(`melonx_*` and `lichii_*`):

| Function | Meaning |
| --- | --- |
| `initialize()` | Create the system and the data folders. |
| `set_layer(uintptr_t layer, int w, int h)` | Draw into this CAMetalLayer. |
| `load_keys(const char *path)` | Install prod.keys and reload it. |
| `start(const char *game, const char *data, int docked, float scale)` | Play. Blocks. |
| `stop()` | Stop playing. |
| `pause(int paused)` | Pause or resume. |
| `button(int id, int pressed)` | One button. |
| `stick(int id, float x, float y)` | One stick. |
| `is_running()` | 1 while a game runs. |
| `last_error(char *buffer, int len)` | Why the last call failed. |

Swift side: `PeachyEngine/Sources/PeachyCores/HostCore.swift`.
It loads the framework with `dlopen`, checks every symbol, and implements
`EmulatorCore`. `stepFrame()` returns no commands, because the core draws into
the layer on its own thread.

## MeloNX

The bridge is `Cores/MeloNX/melonx_peachy.cs`. Copy it into
`iosemu/MeloNX/src/Ryujinx.Library/` and the project picks it up.

It calls only entry points that MeloNX already has:

- `Library.Initialize()`
- `Library.SetNativeWindow(nint)` — the layer
- `Library.ReloadKeySet()`
- `Library.MainExternal(OptionsNative*)` — start
- `Library.StopEmulation()`
- `Library.TogglePauseEmulation(bool)`
- `Library.SetButtonState` / `Library.SetStickAxis`

The bridge builds `OptionsNative` in C#. Swift never touches that struct: it has
about forty fields, and one wrong `bool` offset would corrupt memory.

Build: `Cores/build-melonx-core.sh`, on macOS, after
`dotnet workload install ios`.

### Build it without a Mac

`.github/workflows/melonx-core.yml` builds it on GitHub's own macOS runner:

1. Open the **Actions** tab, pick **MeloNX core**, then **Run workflow**.
   You can name a branch, tag or commit of the fork to build.
2. Wait for the job. A first run takes about 20 minutes.
3. Open the finished run and download the **PeachyMeloNX** artifact.
4. Unzip it. Copy `PeachyMeloNX.framework` into `Documents/Cores/` on the
   phone with the Files app.
5. In PeachyEmu, open Settings and tap **Reload cores**.

The runner has Xcode, so you do not need to upload any `.nupkg` file. The job
runs `dotnet workload install ios`, which fetches the same packs from NuGet.

The job fails if any of the ten `melonx_*` entry points is missing. That is on
purpose: a framework without them makes the app grey out the core.

Known gap: `WindowBase.set_view_size` is private, so the view size does not reach
the core yet. Make it `internal` in MeloNX and call it from the bridge.

## lichii

The contract is `Cores/lichii/peachy_lichii.h`. It is final.

What is missing is `src/peachy_lichii.cpp`. lichii has no `System` wrapper like
yuzu's that a front end can drive, so the file must do this work:

1. `initialize` — build `Core::System`, create the data folders.
2. `set_layer` — hand the CAMetalLayer to the future `renderer_metal`.
3. `start` — load the NSP/XCI, start the CPU and the GPU thread, block until stop.
4. `button` / `stick` — write into `Core::HID::EmulatedController`.
5. `stop` — stop the threads, destroy the system, in that order.

Build: `Cores/build-lichii-core.sh`, with `-DBUILD_PEACHY_SHIM=ON` added to
lichii's `CMakeLists.txt` so the shim becomes a library target.

## iOS has no JIT

This is the constraint that shapes both cores.

Ryujinx and yuzu translate guest ARM64 code at run time. iOS does not allow a
process to map writable memory as executable, so that path is closed. Two ways
out:

1. **Hypervisor.** Run the guest code as it is. MeloNX has
   `Options.UseHypervisor` for this. It needs
   `com.apple.developer.hypervisor` in the entitlements.
2. **Ahead-of-time rewrite.** Rewrite the guest ARM64 into native code at import
   time, as iBuilder does on device. Nothing is translated while the game runs.

PeachyEmu plans route 1 for MeloNX, because the code already exists. Route 2 is
the long-term answer for both cores.

## Where a core comes from

The loader looks in two places, in this order:

1. the app bundle: `@rpath/PeachyMeloNX.framework/PeachyMeloNX`;
2. the player's own folder: `Documents/Cores/PeachyMeloNX.framework/PeachyMeloNX`.

The second one matters because a framework is built on a Mac, and a phone has no
Mac. Copy the framework into `Documents/Cores/` with the Files app (file sharing
is on), open Settings, tap **Reload cores**, and the core is there. No rebuild
and no Xcode.

## Settings, per core

Every core's choices come from `CoreSettingCatalog` in `PeachyCore`:

| Core | Settings |
| --- | --- |
| MeloNX | docked, render scale, vertical sync, frame cap, hypervisor |
| lichii | docked, render scale, vertical sync |
| Shared | picture: fit, fill, stretch |

The app turns them into `CoreOptions` when it makes the session, so a game boots
with the values that were on screen. 7 tests check the mapping.

## JIT

iOS refuses executable memory unless a debugger attached the process. The app
checks this itself (`Sources/PeachyEmu/JIT.swift`): it maps one page, writes a
`nop`, and asks the kernel to make it executable. Settings shows the result.

- **Available:** a core may translate guest code.
- **Blocked:** the core must use the hypervisor path. MeloNX has one, behind its
  `hypervisor` setting.

The app cannot grant JIT to itself. A JIT launcher or a debugger does that.

## Status

- [x] Core seam and loader (`HostCore`, `CoreFactory`), with 8 tests.
- [x] MeloNX C# bridge.
- [x] Build scripts for both cores.
- [x] Metal backend: shader keys, warm-up manifest, disk cache, ahead-of-time
  prewarm. See `Docs/METAL_BACKEND.md`.
- [x] Metal draw path: `MetalDevice`, `MetalObjects`, `MetalPipeline`,
  `MetalWindow`, `MetalFormats`, and the Objective-C encoder.
- [x] `GPUCommand` to Metal: passes, pipelines, buffers, textures, indexed and
  non-indexed draws, present (`Sources/PeachyRenderer/FrameRenderer.swift`).
- [x] Load a core from `Documents/Cores/`, with a Reload button.
- [x] Per-core settings screen, and the JIT check.
- [ ] Build `PeachyMeloNX.framework`. The workflow is ready; wait for the
  first green run on the macOS runner.
- [ ] Write `peachy_lichii.cpp`.
- [ ] Move `melonx_start` off the calling thread: the C# bridge must return as
  soon as its own worker is running, because the app calls it on the main
  thread.
- [ ] Metal backend for lichii. See `Docs/GRAPHICS.md`.
