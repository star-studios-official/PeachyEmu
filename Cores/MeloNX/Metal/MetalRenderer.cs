// The encoder half of Ryujinx.Graphics.Metal.
//
// This file only compiles inside MeloNX, where Ryujinx.Graphics.GAL exists. The
// shader half (keys, manifest, cache, prewarm) and the command encoder build
// anywhere and are checked by Harness/Program.cs.
//
// Define RYUJINX and reference Ryujinx.Graphics.GAL to build it.
//
// Frames: PreFrame opens a command buffer, the pipeline records a pass and draws,
// the window presents the last texture. A frame is one command buffer, and
// nothing waits on the CPU except the present itself.

#if RYUJINX

using Ryujinx.Common.Logging;
using Ryujinx.Graphics.GAL;
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

namespace Ryujinx.Graphics.Metal
{
    public sealed class MetalRenderer : IRenderer
    {
        public event EventHandler<ScreenCaptureImageInfo> ScreenCaptured;

        public bool PreferThreading => true;

        public IPipeline Pipeline { get; private set; }

        public IWindow Window { get; private set; }

        public uint ProgramCount { get; private set; }

        private readonly MetalDevice _device = new();
        private readonly IMetalBackend _backend = new NativeMetalBackend();
        private readonly MetalShaderCache _cache;
        private readonly ShaderPrewarmer _prewarmer;

        private ulong _syncId;
        private bool _disposed;

        public MetalRenderer(string cacheDirectory, IShaderTranslator translator, IMetalCompiler compiler)
        {
            _cache = new MetalShaderCache(
                cacheDirectory,
                ShaderKey.ChainVersion(new[] { "peachy-metal", "spirv-cross", "msl 2.1" }));
            _prewarmer = new ShaderPrewarmer(_cache, translator, compiler);
        }

        /// <summary>
        /// Builds every shader the game will need, before the first frame.
        ///
        /// The host calls this while the "Preparing shaders" screen is up. It reads
        /// the seed manifest that ships with the app and the device manifest that
        /// grows as shaders are met, and leaves the cache full, so the game itself
        /// compiles nothing.
        /// </summary>
        public PrewarmReport Prewarm(
            PsoManifest seed,
            PsoManifest user,
            Func<string, ReadOnlyMemory<byte>?> spirvFor,
            IProgress<PrewarmProgress> progress,
            CancellationToken cancellationToken)
        {
            var records = new List<PsoRecord>(seed.Records);
            records.AddRange(user.Records);

            Logger.Info?.PrintMsg(LogClass.Gpu, $"Metal: preparing {records.Count} shader(s)");

            PrewarmReport report = _prewarmer.Run(records, spirvFor, progress, cancellationToken);

            _cache.WriteBuildReport(report);

            Logger.Info?.PrintMsg(
                LogClass.Gpu,
                $"Metal: {report.Built} built, {report.Skipped} cached, {report.Failed} failed in {report.Milliseconds} ms");

            foreach (PrewarmEntry entry in report.Shaders)
            {
                if (entry.Status == PrewarmStatus.Failed)
                {
                    Logger.Warning?.PrintMsg(LogClass.Gpu, $"Metal: shader {entry.Key} failed: {entry.Error}");
                }
            }

            return report;
        }

        public void Initialize(GraphicsDebugLevel logLevel)
        {
            _device.Initialize();

            Pipeline = new MetalPipeline(_device, _backend);
            Window = new MetalWindow(_device, _backend);
        }

        /// <summary>Hands the app's CAMetalLayer to the window. Call after Initialize.</summary>
        public void SetLayer(UIntPtr layer, int width, int height) =>
            ((MetalWindow)Window).SetLayer(layer, width, height);

        public void RunLoop(ThreadStart gpuLoop) => gpuLoop();

        // ------------------------------------------------------------- buffers

        public BufferHandle CreateBuffer(int size, BufferAccess access = BufferAccess.Default) =>
            _device.CreateBuffer(size);

        public BufferHandle CreateBuffer(nint pointer, int size) => _device.CreateBuffer(pointer, size);

        public BufferHandle CreateBufferSparse(ReadOnlySpan<BufferRange> storageBuffers) =>
            throw new NotSupportedException("Metal: sparse buffers are not wired yet.");

        public void DeleteBuffer(BufferHandle buffer) => _device.DeleteBuffer(buffer);

        public void SetBufferData(BufferHandle buffer, int offset, ReadOnlySpan<byte> data) =>
            _device.SetBufferData(buffer, offset, data);

        public PinnedSpan<byte> GetBufferData(BufferHandle buffer, int offset, int size) =>
            _device.GetBufferData(buffer, offset, size);

        /// <summary>The guest address is a host address on iOS, so nothing to map.</summary>
        public bool PrepareHostMapping(nint address, ulong size) => true;

        // ------------------------------------------------------------- objects

        public IProgram CreateProgram(ShaderSource[] shaders, ShaderInfo info)
        {
            ProgramCount++;
            return _device.CreateProgram(shaders, info);
        }

        public IProgram LoadProgramBinary(byte[] programBinary, bool hasFragmentShader, ShaderInfo info) =>
            throw new NotSupportedException("Metal: loading a program binary is not wired yet.");

        public ISampler CreateSampler(SamplerCreateInfo info) => new MetalSampler(_device, info);

        public ITexture CreateTexture(TextureCreateInfo info)
        {
            var texture = new MetalTexture(_device, info);
            texture.Attach((MetalPipeline)Pipeline);
            return texture;
        }

        public ITextureArray CreateTextureArray(int size, bool isBuffer) =>
            throw new NotSupportedException("Metal: texture arrays are not wired yet.");

        public IImageArray CreateImageArray(int size, bool isBuffer) =>
            throw new NotSupportedException("Metal: image arrays are not wired yet.");

        // --------------------------------------------------------------- frame

        public void PreFrame()
        {
            // The previous frame's commands go to the GPU here, so the CPU never
            // sits inside a draw.
            ((MetalPipeline)Pipeline).Submit();
            _backend.BeginFrame();
        }

        public void Screenshot()
        {
            ScreenCaptured?.Invoke(this, new ScreenCaptureImageInfo(1280, 720, new byte[1280 * 720 * 4], false, false));
        }

        // -------------------------------------------------------------- syncs

        public void CreateSync(ulong id, bool strict) { }

        public void WaitSync(ulong id) { }

        public ulong GetCurrentSync() => Interlocked.Increment(ref _syncId);

        public void BackgroundContextAction(Action action, bool alwaysBackground = false) => action();

        public void SetInterruptAction(Action<Action> interruptAction) { }

        public void UpdateCounters() { }

        public void ResetCounter(CounterType type) { }

        public ICounterEvent ReportCounter(CounterType type, EventHandler<ulong> resultHandler, float divisor, bool hostReserved) =>
            throw new NotSupportedException("Metal: counters are not wired yet.");

        // --------------------------------------------------------------- info

        public Capabilities GetCapabilities() => MetalCapabilities.Query();

        public HardwareInfo GetHardwareInfo() => _device.HardwareInfo();

        public void Dispose()
        {
            if (_disposed)
            {
                return;
            }

            _disposed = true;
            _backend.Submit();
            _device.Dispose();
        }
    }
}

#endif
