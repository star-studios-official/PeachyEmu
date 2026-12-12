# Graphics: from Vulkan to Metal

PeachyEmu wants one renderer, in Metal, for both cores. This page records what
nxnative and NX2Apple do, and the exact work needed to take MeloNX and lichii off
Vulkan and MoltenVK.

## What the guest sends

A Switch game rarely speaks Vulkan. It speaks NVN, Nintendo's own API, which
looks like Vulkan in structure: pipelines, descriptor sets, command buffers,
textures, buffers. Ryujinx calls this layer `Ryujinx.Graphics.Gpu`, and lichii
calls it a GPU interpreter. Everything above it is a guest API; everything below
it is a host API.

```
game
  -> NVN / Vulkan / OpenGL calls        (guest)
  -> GPU interpreter: state, command buffer, texture and buffer cache
  -> shaders: Maxwell bytecode -> IR -> SPIR-V     (guest shaders)
  -> host renderer
```

The host renderer is the only part that touches the device API. MeloNX and
lichii each have a Vulkan one. That is the file set to replace.

## What nxnative does

nxnative does not carry a Vulkan driver. It translates ahead of time, per game:

1. `dm/gfx/dmsh_xlate` takes the guest shader, runs Ryujinx's shader translator
   and gets SPIR-V, and keeps a cache keyed by the SHA-256 of the control
   section plus the shader code.
2. `spirv-cross` turns that SPIR-V into Metal Shading Language.
3. `xcrun metal` and `metallib` compile the MSL ahead of time. Nothing is
   compiled while the game runs.
4. `dm/gfx/msl/*.metal` holds the helper shaders: blit, clear, copy, the fixed
   function replacements that a driver would normally supply.
5. `dm/gfx/nvn_mtl.m` is the replay layer: it takes the recorded NVN command
   stream and issues Metal encoders.
6. `dm/gfx/README.md` documents the whole chain, and is the best single
   reference in the tree.

The important idea: **the shader work is offline, and the command stream is
replayed into Metal encoders.** There is no guest driver at run time.

iBuilder does the same on the iPhone itself. Its build replaces step 3 with an
in-app compiler, and it ships its own copies of the translators
(`iosnativeporting/iBuilder/app/c/spvc_cli.c` for SPIRV-Cross,
`app/c/glslang_cli.cpp` for GLSL to SPIR-V). It converts on device, not on a PC.

## MeloNX: replace the Vulkan backend

MeloNX is Ryujinx, so the seam already exists. Ryujinx separates the emulated GPU
from the host renderer with `Ryujinx.Graphics.GAL.IRenderer`. Two backends
implement it today: `Ryujinx.Graphics.OpenGL` and `Ryujinx.Graphics.Vulkan`.

The work, in order:

1. **New project** `src/Ryujinx.Graphics.Metal`, implementing `IRenderer`.
   Copy `Ryujinx.Graphics.Vulkan` as the starting shape: it is the closest in
   model, because NVN and Vulkan are near neighbours. The parts to keep nearly as
   they are: pipeline state objects, descriptor sets, the memory allocator's
   shape. The parts to rewrite: `Vk*` objects become `MTL*` objects.
2. **Shaders.** Ryujinx already emits SPIR-V from `Ryujinx.Graphics.Shader`. Add
   SPIRV-Cross as a static library and translate SPIR-V to MSL when a pipeline is
   created, the same way nxnative does. Cache on the SPIR-V module hash. Do the
   compile on a worker queue: `MTLDevice.makeLibrary(source:)` blocks.
3. **Fixed functions.** Metal has no geometry shaders, and its tessellation API
   is not Vulkan's. Ryujinx emulates geometry shaders on the CPU for OpenGL; reuse
   that path rather than translating them.
4. **Textures and buffers.** Metal has no image layouts and no descriptor sets in
   the Vulkan sense. Use one argument buffer per pipeline, and `MTLHeap` for the
   guest memory the emulator maps.
5. **Synchronisation.** Vulkan barriers become `MTLCommandBuffer` ordering plus
   one shared event. Guest memory is host memory on iOS, so there is no staging
   copy for buffers; textures still need one.
6. **window layer.** MeloNX presents through MoltenVK's `Window/MoltenVKWindow.cs`.
   A Metal backend presents through `CAMetalLayer`, which MeloNX already accepts
   through `set_native_window`.

Do step 2 first. Shader translation is where most of the visual bugs live, and it
is checkable without a working backend: dump the MSL and compile it.

## lichii: replace the Vulkan backend

lichii is yuzu, whose layout is:

```
src/video_core/
  renderer_vulkan/     the backend to copy
  renderer_opengl/     the second backend
  shader_recompiler/   guest shader -> SPIR-V
  host_shaders/        helper shaders
  rasterizer_interface.h   the seam
  gpu.cpp              the GPU thread
```

`RasterizerInterface` is the seam. A `renderer_metal` implements it, and
`gpu.cpp` does not change.

lichii's `shader_recompiler` already targets SPIR-V, so the same SPIRV-Cross step
applies. yuzu's Vulkan backend is closer to Vulkan than Ryujinx's because it was
written for it, so expect more DirectX-style state to unwind.

Do the same six steps as MeloNX. The difference is the size of the file set: yuzu's
Vulkan backend is one folder, Ryujinx's is one project, and neither is small.

## Which comes first

1. MeloNX on MoltenVK, running a homebrew NSP. This proves the core bridge, the
   input map and the layer. It needs no renderer work.
2. Dump SPIR-V and MSL for one homebrew shader, and compile the MSL with
   `xtool metal-toolchain`. This proves the chain.
3. `Ryujinx.Graphics.Metal` with clear, blit, one draw. This proves the seam.
4. lichii's shim, then lichii on MoltenVK.
5. lichii's Metal backend.

Steps 1 and 2 are the useful near-term work. Steps 3 and 5 are months, not days,
and pretending otherwise would be dishonest.

## What PeachyEmu already has

`PeachyRenderer` is a pure Metal renderer: `MetalContext`, `FrameRenderer`,
`MetalSurfaceView`, `ShaderSource`. It compiles MSL at run time and draws the
`GPUCommand` stream from `PeachyCore`. It is not the renderer either core needs:
it draws a simple stream, not guest NVN. It is the piece that proves Metal works
on the device, and the place a guest translator can feed later.

## Entitlements

No renderer works on a real game without memory. `Support/PeachyEmu.entitlements`
already carries:

- `com.apple.developer.kernel.increased-memory-limit`
- `com.apple.developer.kernel.extended-virtual-addressing`

The second is what lets the guest memory map be large. MoltenVK and a Metal
backend both need it, and so does the hypervisor route.
