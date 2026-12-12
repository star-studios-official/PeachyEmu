// The objects Ryujinx holds while a game runs: textures, samplers, programs.

#if RYUJINX

using Ryujinx.Common.Memory;
using Ryujinx.Graphics.GAL;
using System;

namespace Ryujinx.Graphics.Metal
{
    /// <summary>
    /// One texture. The Metal object is in the native shim; this holds its handle
    /// and the size, which a render pass needs.
    /// </summary>
    public sealed class MetalTexture : ITexture
    {
        private readonly MetalDevice _device;
        private readonly TextureCreateInfo _info;
        private MetalPipeline? _owner;

        public ulong Handle { get; }

        public MetalPixelFormat PixelFormat { get; }

        public int Width => _info.Width;

        public int Height => _info.Height;

        public TextureCreateInfo Info => _info;

        public MetalTexture(MetalDevice device, TextureCreateInfo info)
        {
            _device = device;
            _info = info;
            Handle = device.CreateTexture(info, out MetalPixelFormat format);
            PixelFormat = format;
        }

        /// <summary>The pipeline records copies, so the texture needs it.</summary>
        internal void Attach(MetalPipeline pipeline) => _owner = pipeline;

        public void CopyTo(ITexture destination, int firstLayer, int firstLevel)
        {
            CopyTo(destination, 0, 0, firstLevel, firstLevel);
        }

        public void CopyTo(ITexture destination, int srcLayer, int dstLayer, int srcLevel, int dstLevel)
        {
            if (destination is not MetalTexture target || _owner is null)
            {
                throw new NotSupportedException("Metal: a copy needs two Metal textures.");
            }

            var region = new MetalRect(0, 0, Math.Min(Width, target.Width), Math.Min(Height, target.Height));
            _owner.CopyTexture(this, srcLevel, target, dstLevel, region, region, linear: false);
        }

        public void CopyTo(ITexture destination, Extents2D srcRegion, Extents2D dstRegion, bool linearFilter)
        {
            if (destination is not MetalTexture target || _owner is null)
            {
                throw new NotSupportedException("Metal: a copy needs two Metal textures.");
            }

            var source = new MetalRect(
                srcRegion.X1,
                srcRegion.Y1,
                srcRegion.X2 - srcRegion.X1,
                srcRegion.Y2 - srcRegion.Y1);

            var destinationRect = new MetalRect(
                dstRegion.X1,
                dstRegion.Y1,
                dstRegion.X2 - dstRegion.X1,
                dstRegion.Y2 - dstRegion.Y1);

            _owner.CopyTexture(this, 0, target, 0, source, destinationRect, linearFilter);
        }

        public void CopyTo(BufferRange range, int layer, int level, int stride)
        {
            throw new NotSupportedException("Metal: a texture-to-buffer copy is not wired yet.");
        }

        /// <summary>
        /// A view over the same pixels. It gets its own Metal texture for now; a
        /// true view costs nothing and is the next step for render-to-texture.
        /// </summary>
        public ITexture CreateView(TextureCreateInfo info, int firstLayer, int firstLevel) =>
            new MetalTexture(_device, info);

        public PinnedSpan<byte> GetData() =>
            throw new NotSupportedException("Metal: reading a whole texture back is not wired yet.");

        public PinnedSpan<byte> GetData(int layer, int level) =>
            throw new NotSupportedException("Metal: reading a texture back is not wired yet.");

        public void SetData(MemoryOwner<byte> data) =>
            SetData(data, 0, 0, new Rectangle<int>(0, 0, Width, Height));

        public void SetData(MemoryOwner<byte> data, int layer, int level) =>
            SetData(data, layer, level, new Rectangle<int>(0, 0, Width, Height));

        public void SetData(MemoryOwner<byte> data, int layer, int level, Rectangle<int> region)
        {
            try
            {
                _device.UploadTexture(Handle, level, layer, data.Span, region.Width, region.Height);
            }
            finally
            {
                data.Dispose();
            }
        }

        public void SetStorage(BufferRange buffer) =>
            throw new NotSupportedException("Metal: a texture over a buffer is not wired yet.");

        public void Release() => _device.DeleteTexture(Handle);
    }

    /// <summary>
    /// One sampler. Metal samplers are immutable and cheap, so one is made per
    /// request and kept by the device.
    /// </summary>
    public sealed class MetalSampler : ISampler
    {
        private readonly MetalDevice _device;

        public ulong Handle { get; }

        public MetalSampler(MetalDevice device, SamplerCreateInfo info)
        {
            _device = device;
            Handle = device.CreateSampler(info);
        }

        public void Dispose() => _device.DeleteSampler(Handle);
    }

    /// <summary>
    /// One shader pair, already translated.
    ///
    /// Both keys name libraries built at the warm-up, so a program costs no
    /// translation and no compile while a game runs. The pipeline is built on the
    /// first draw that uses it, from these two keys and the render state.
    /// </summary>
    public sealed class MetalProgram : IProgram
    {
        public string VertexKey { get; }

        public string FragmentKey { get; }

        public string ComputeKey { get; }

        public bool IsCompute => ComputeKey.Length > 0;

        public bool CanBindWhileIncomplete => false;

        public MetalProgram(string vertexKey, string fragmentKey)
        {
            VertexKey = vertexKey;
            FragmentKey = fragmentKey;
            ComputeKey = string.Empty;
        }

        public MetalProgram(string computeKey)
        {
            VertexKey = string.Empty;
            FragmentKey = string.Empty;
            ComputeKey = computeKey;
        }

        /// <summary>The shader libraries are ready: they were built before the game started.</summary>
        public ProgramLinkStatus CheckProgramLink(bool blocking) => ProgramLinkStatus.Success;

        public byte[] GetBinary() => Array.Empty<byte>();

        public void Dispose()
        {
            // The libraries live in the shader cache, not here.
        }
    }
}

#endif
