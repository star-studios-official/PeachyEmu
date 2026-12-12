# Ryujinx.Graphics.Metal

The Metal backend for MeloNX, built the way nxnative builds its NVN layer.

## The idea, in one paragraph

A game's shaders are not compiled while the game runs. They are translated and
compiled before the first frame, from a list that ships with the app and grows as
the game is played. nxnative does this with `pso_manifest.tsv` (the seed),
`pso_user.tsv` (recorded on the device) and `pso_archive/`. iBuilder does it on
the phone by translating during conversion. This backend does the same for
Ryujinx, with the same file names, so the two projects can be compared line by
line.

## What is done

| Piece | File | Checked on Linux |
| --- | --- | --- |
| Shader key, nxnative's hash | `Metal/ShaderKey.cs` | yes |
| Chain version and `b-<V>/` folders | `Metal/ShaderKey.cs`, `Metal/MetalShaderCache.cs` | yes |
| Warm-up manifest, seed and device | `Metal/PsoManifest.cs` | yes |
| Disk cache, source, library, reflection | `Metal/MetalShaderCache.cs` | yes |
| Ahead-of-time build, parallel, one per key | `Metal/ShaderPrewarmer.cs` | yes |
| SPIR-V to Metal, in-app and as a program | `Metal/ShaderTranslation.cs` | interface only |
| SPIRV-Cross C shim | `Metal/Native/peachy_spvc.c` | no, needs the library |
| Metal library table and binary archive | `Metal/Native/peachy_metal.m` | no, needs Metal |
| The `IRenderer` seam | `Metal/MetalRenderer.cs` | no, needs Ryujinx |
| Command model, encoder, replay | `Metal/MetalOps.cs`, `MetalEncoder.cs`, `MetalBackend.cs` | yes |
| Pass, draw and present in Metal | `Metal/Native/peachy_metal_draw.m` | no, needs Metal |
| Buffers, textures, samplers, programs | `Metal/MetalDevice.cs`, `Metal/MetalObjects.cs` | no, needs Ryujinx |
| `IPipeline`: state, draws, barriers | `Metal/MetalPipeline.cs` | no, needs Ryujinx |
| `IWindow`: present to the layer | `Metal/MetalWindow.cs` | no, needs Ryujinx |
| Guest formats to Metal formats | `Metal/MetalFormats.cs` | no, needs Ryujinx |

Run the checks:

```
cd Cores/MeloNX/Metal/Harness && dotnet run
```

## The prewarm, step by step

1. The app reads the seed manifest beside the game data.
2. It reads the device manifest, `pso_user.tsv`, if it exists.
3. Both are merged. The order is the order of first use and is kept.
4. For each shader key, if `b-<chain>/<key>_b.metallib` exists, skip it.
5. Otherwise ask Ryujinx for the guest shader, get its SPIR-V, translate it to
   Metal, compile it, and write the three files.
6. Report progress, so the app can count up behind a "Preparing shaders" screen.
7. Write `_b_build.json`, so the next run knows what worked.

The game starts after step 7. The first draw of a new effect then compiles
nothing, so the frame time does not jump.

A shader that fails is recorded once, with its reason, and never stops the
others. Its source is kept, so the next run compiles it without translating
again.

## The build chain

```
guest shader (Maxwell)
  -> Ryujinx.Graphics.Shader            already in MeloNX, produces SPIR-V
  -> peachy_spvc.c / spirv-cross        SPIR-V to Metal Shading Language
  -> peachy_metal.m / MTLDevice         Metal source to a library
  -> b-<V>/<key>_b.metallib             the cache the game reads
```

The chain version hashes the inputs of the chain. Change one file and every
cached library is stale, in a new folder. Nothing stale is ever loaded.

On a build machine, `SpirvCrossProcess` runs the `spirv-cross` program and
`SourceOnlyCompiler` writes the source alone. Ship the `b-<V>` folder with the
app and the phone has every shader premade, with no translation on device at all.

## Filling the cache before shipping

nxnative builds its libraries during IPA packing. The same applies here:

1. Run the game on a desktop MeloNX with the shader dump turned on. Ryujinx
   writes each guest shader it meets.
2. Run the prewarm with `SpirvCrossProcess` over that dump. It fills `b-<V>/`.
3. Copy `b-<V>/` and `pso_user.tsv` into the app bundle.
4. On the phone, the prewarm finds everything ready and returns in milliseconds.

That is the "premade shaders" path. The device can still translate, for a shader
the seed does not name.

## Fitting it into MeloNX

1. Add `Cores/MeloNX/Metal/Ryujinx.Graphics.Metal.csproj` to MeloNX's solution.
2. Add a project reference to it from `Ryujinx.Library.csproj`.
3. In the backend selector, where `Ryujinx.Graphics.Vulkan` is chosen, add
   `Ryujinx.Graphics.Metal`.
4. Build the two shims into the framework:
   - `peachy_spvc.c` with SPIRV-Cross,
   - `peachy_metal.m` with Metal and Foundation.
5. Call `MetalRenderer.Prewarm` from the window layer before the first frame.
6. Define `RYUJINX` and reference `Ryujinx.Graphics.GAL` to compile
   `MetalRenderer.cs` for real.

## The draw path

A frame goes through four layers. Each one is a separate file, so a bug has one
place to be.

```
Ryujinx calls IPipeline
  -> MetalPipeline.cs      records the state, turns it into commands
  -> MetalEncoder.cs       puts the commands in order and checks the rules
  -> MetalReplay.cs        turns each command into one IMetalBackend call
  -> peachy_metal_draw.m   makes the Metal pass, binds, draws, presents
```

`MetalEncoder` is pure C#: no Metal, no Ryujinx. It is the file the harness
checks, so the order of a frame is tested on a machine with no GPU. It enforces
the rules a Metal pass has:

- a draw or a clear needs an open pass;
- a pass is opened once, and closed before the next one;
- a dispatch, a copy, a barrier and a present need no pass, and are refused
  inside one;
- a pipeline is set before a draw;
- attachment counts, sizes and index widths are checked.

`MetalReplay` refuses a command list that breaks a rule at the end, so a broken
frame fails at the source instead of corrupting the screen.

### A frame, in order

1. `PreFrame` submits the last frame's commands and opens a command buffer.
2. `SetRenderTargets` starts a pass with the colour and depth textures.
3. `SetProgram`, `SetVertexBuffers`, `SetIndexBuffer` record the draw.
4. `Draw` or `DrawIndexed` records the draw, with the pipeline key of the state.
5. `Present` copies the last texture to the drawable and commits.

### The pipeline key

A draw's key is the vertex and fragment shader keys plus the blend, depth,
stencil, cull, winding, primitive and attachment formats. A draw whose key did
not change reuses the built pipeline. The shader keys are the same ones the
warm-up used, so no draw ever translates or compiles a shader.

## What is not done

| Part | State |
| --- | --- |
| Shader translation and ahead-of-time compile | written, checked on Linux |
| Command model, encoder, replay, harness checks | written, checked on Linux |
| Metal objects, pipeline, window, formats | written, **not compiled** |
| Running a game | not started |

The four C# files that need Ryujinx (`MetalDevice`, `MetalObjects`,
`MetalPipeline`, `MetalWindow`) and the one that needs Metal
(`peachy_metal_draw.m`) are written from the interface definitions. They cannot
be compiled on this machine: there is no Ryujinx.Graphics.GAL reference, no
Xcode, no Metal, and no SPIRV-Cross. Build them inside MeloNX on a Mac and the
compiler will name anything that has moved upstream.

Known gaps, each with an explicit refusal in the code:

- transform feedback, indirect draws, tessellation, image arrays;
- buffer clears and buffer copies;
- read-back of a texture;
- MetalFX upscale and crop in `Present`;
- texture views share a new object instead of a real Metal view;
- stencil masks and advanced blend modes.

Each of these throws with its own name, so a game that needs one stops there and
says which, instead of drawing the wrong thing.

## Reading list

- `nxnative/dm/gfx/README.md`: the whole chain, and the manifest and archive
  design. The best reference in the tree.
- `nxnative/dm/gfx/nvn/nvn_mtl.m`: the replay layer. What to copy for draws.
- `iosnativeporting/iBuilder/app/c/spvc_cli.c`: SPIRV-Cross used in an app.
- `iosemu/MeloNX/src/Ryujinx.Graphics.GAL/IRenderer.cs`: the seam.
- `iosemu/MeloNX/src/Ryujinx.Graphics.Vulkan/`: the project to mirror.
