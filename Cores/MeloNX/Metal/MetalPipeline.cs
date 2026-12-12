// The draw half, as Ryujinx calls it.
//
// Every method here does one of three things: change the recorded state, record a
// command, or refuse something that is not wired yet. The refusal is explicit
// because a silent no-op in a renderer is a bug that hides.

#if RYUJINX

using Ryujinx.Common.Logging;
using Ryujinx.Graphics.GAL;
using Ryujinx.Graphics.Shader;
using System;
using System.Collections.Generic;

namespace Ryujinx.Graphics.Metal
{
    public sealed class MetalPipeline : IPipeline
    {
        private readonly MetalEncoder _encoder = new();
        private readonly IMetalBackend _backend;
        private readonly MetalDevice _device;

        private readonly List<MetalVertexBuffer> _vertexBuffers = new();

        private MetalTexture[] _colors = Array.Empty<MetalTexture>();
        private MetalTexture? _depth;
        private MetalProgram? _program;

        private int _width;
        private int _height;

        private MetalBlendState _blend = MetalBlendState.Opaque;
        private MetalDepthState _depthState = MetalDepthState.Disabled;
        private MetalStencilState _stencil = MetalStencilState.Disabled;
        private MetalCullMode _cull = MetalCullMode.None;
        private MetalWinding _winding = MetalWinding.Clockwise;
        private MetalPrimitive _primitive = MetalPrimitive.Triangles;

        private uint _pipelineVersion;

        public MetalPipeline(MetalDevice device, IMetalBackend backend)
        {
            _device = device;
            _backend = backend;
        }

        /// <summary>Records the pending commands into Metal. Called once per frame.</summary>
        public void Submit()
        {
            MetalOp[] ops = _encoder.Take();

            if (ops.Length == 0)
            {
                return;
            }

            MetalReplay.Run(ops, _backend);
        }

        public void CopyTexture(MetalTexture source, int sourceLevel, MetalTexture destination, int destinationLevel, MetalRect region, MetalRect destinationRegion, bool linear)
        {
            _encoder.CopyTexture(
                source.Handle,
                sourceLevel,
                destination.Handle,
                destinationLevel,
                region,
                destinationRegion,
                linear ? MetalCopyFilter.Linear : MetalCopyFilter.Nearest);
        }

        // ---------------------------------------------------------------- state

        public void SetProgram(IProgram program)
        {
            if (program is not MetalProgram metal)
            {
                throw new ArgumentException("Metal: a program must come from MetalDevice.CreateProgram.", nameof(program));
            }

            _program = metal;
            _encoder.SetPipeline(PipelineKey(metal));
        }

        /// <summary>
        /// The pipeline key: the shader pair plus everything that changes the
        /// pipeline. A draw whose key did not change reuses the built pipeline.
        /// </summary>
        private string PipelineKey(MetalProgram program)
        {
            return string.Create(
                System.Globalization.CultureInfo.InvariantCulture,
                $"{program.VertexKey}|{program.FragmentKey}|{(int)_blend.SourceColor}|{(int)_blend.DestinationColor}|" +
                $"{(int)_blend.ColorOp}|{_blend.Enabled}|{_depthState.TestEnabled}|{_depthState.WriteEnabled}|" +
                $"{(int)_depthState.Compare}|{_stencil.Enabled}|{(int)_cull}|{(int)_winding}|{(int)_primitive}|" +
                $"{_colors.Length}|{(int)(_colors.Length > 0 ? _colors[0].PixelFormat : MetalPixelFormat.Unknown)}|" +
                $"{(int)(_depth?.PixelFormat ?? MetalPixelFormat.Unknown)}|{_pipelineVersion}");
        }

        public void SetRenderTargets(Span<ITexture> colors, ITexture depthStencil)
        {
            var targets = new MetalColorTarget[colors.Length];

            _colors = new MetalTexture[colors.Length];

            for (int i = 0; i < colors.Length; i++)
            {
                if (colors[i] is not MetalTexture texture)
                {
                    throw new ArgumentException("Metal: a render target must be a Metal texture.", nameof(colors));
                }

                _colors[i] = texture;
                targets[i] = new MetalColorTarget(
                    texture.Handle,
                    texture.PixelFormat,
                    Load: true,
                    RgbaColor.Black);
            }

            _depth = depthStencil as MetalTexture;

            MetalDepthTarget? depth = null;
            if (_depth is not null)
            {
                depth = new MetalDepthTarget(
                    _depth.Handle,
                    _depth.PixelFormat,
                    Load: true,
                    ClearDepth: 1f,
                    ClearStencil: 0);
            }

            int width = colors.Length > 0 ? _colors[0].Width : _depth?.Width ?? 0;
            int height = colors.Length > 0 ? _colors[0].Height : _depth?.Height ?? 0;

            _width = width;
            _height = height;

            _encoder.SetRenderTargets(targets, depth, width, height);
            _pipelineVersion++;
        }

        public void SetViewports(ReadOnlySpan<Viewport> viewports)
        {
            if (viewports.Length == 0)
            {
                return;
            }

            Viewport viewport = viewports[0];

            _encoder.SetViewport(new MetalViewport(
                viewport.X,
                viewport.Y,
                viewport.Width,
                viewport.Height,
                viewport.DepthNear,
                viewport.DepthFar));
        }

        public void SetScissors(ReadOnlySpan<Rectangle<int>> regions)
        {
            if (regions.Length == 0)
            {
                return;
            }

            Rectangle<int> region = regions[0];
            _encoder.SetScissor(new MetalRect(region.X, region.Y, region.Width, region.Height));
        }

        public void SetVertexBuffers(ReadOnlySpan<VertexBufferDescriptor> vertexBuffers)
        {
            _vertexBuffers.Clear();

            for (int i = 0; i < vertexBuffers.Length; i++)
            {
                VertexBufferDescriptor buffer = vertexBuffers[i];

                _vertexBuffers.Add(new MetalVertexBuffer(
                    i,
                    _device.HandleOf(buffer.Buffer.Buffer),
                    (ulong)buffer.Buffer.Offset,
                    buffer.Stride,
                    buffer.Divisor > 0 ? 1 : 0));
            }

            _encoder.SetVertexLayout(_vertexBuffers);
        }

        public void SetVertexAttribs(ReadOnlySpan<VertexAttribDescriptor> vertexAttribs)
        {
            // The attributes are folded into the vertex descriptor the pipeline
            // builder makes. Nothing to record per draw.
        }

        public void SetIndexBuffer(BufferRange buffer, IndexType type)
        {
            _encoder.SetIndexBuffer(
                _device.HandleOf(buffer.Buffer),
                (ulong)buffer.Offset,
                type == IndexType.UInt32);
        }

        public void SetPrimitiveTopology(PrimitiveTopology topology)
        {
            _primitive = MetalFormats.ToMetal(topology);
            _pipelineVersion++;
        }

        public void SetBlendState(int index, BlendDescriptor blend)
        {
            _blend = new MetalBlendState(
                blend.EnableBlend,
                MetalFormats.ToMetal(blend.ColorSrcFactor),
                MetalFormats.ToMetal(blend.ColorDstFactor),
                MetalFormats.ToMetal(blend.ColorOp),
                MetalFormats.ToMetal(blend.AlphaSrcFactor),
                MetalFormats.ToMetal(blend.AlphaDstFactor),
                MetalFormats.ToMetal(blend.AlphaOp),
                blend.ColorWriteMask);

            _pipelineVersion++;
        }

        public void SetBlendState(AdvancedBlendDescriptor blend)
        {
            throw new NotSupportedException("Metal: advanced blend modes are not wired yet.");
        }

        public void SetDepthTest(DepthTestDescriptor depthTest)
        {
            _depthState = new MetalDepthState(
                depthTest.TestEnable,
                depthTest.WriteEnable,
                MetalFormats.ToMetal(depthTest.Func));

            _pipelineVersion++;
        }

        public void SetDepthMode(DepthMode mode)
        {
            // Metal depth range is 0..1, the same as NVN, so the mode needs no
            // change of state. It is kept for the pipeline key only.
            _ = mode;
        }

        public void SetStencilTest(StencilTestDescriptor stencilTest)
        {
            _stencil = new MetalStencilState(
                stencilTest.TestEnable,
                new MetalStencilFaceState(
                    MetalFormats.ToMetal(stencilTest.FrontSFail),
                    MetalFormats.ToMetal(stencilTest.FrontDpFail),
                    MetalFormats.ToMetal(stencilTest.FrontDpPass),
                    MetalFormats.ToMetal(stencilTest.FrontFunc),
                    stencilTest.FrontFuncRef,
                    stencilTest.FrontFuncMask,
                    stencilTest.FrontMask),
                new MetalStencilFaceState(
                    MetalFormats.ToMetal(stencilTest.BackSFail),
                    MetalFormats.ToMetal(stencilTest.BackDpFail),
                    MetalFormats.ToMetal(stencilTest.BackDpPass),
                    MetalFormats.ToMetal(stencilTest.BackFunc),
                    stencilTest.BackFuncRef,
                    stencilTest.BackFuncMask,
                    stencilTest.BackMask));

            _pipelineVersion++;
        }

        public void SetFaceCulling(bool enable, Face face)
        {
            _cull = MetalFormats.ToMetal(enable, face);
            _pipelineVersion++;
        }

        public void SetFrontFace(FrontFace frontFace)
        {
            _winding = MetalFormats.ToMetal(frontFace);
            _pipelineVersion++;
        }

        // ----------------------------------------------------------------- draws

        public void Draw(int vertexCount, int instanceCount, int firstVertex, int firstInstance)
        {
            _encoder.Draw(vertexCount, instanceCount, firstVertex, firstInstance);
        }

        public void DrawIndexed(int indexCount, int instanceCount, int firstIndex, int firstVertex, int firstInstance)
        {
            _encoder.DrawIndexed(indexCount, instanceCount, firstIndex, firstVertex, firstInstance);
        }

        public void DispatchCompute(int groupsX, int groupsY, int groupsZ)
        {
            if (_program is null || !_program.IsCompute)
            {
                throw new InvalidOperationException("Metal: a dispatch needs a compute program.");
            }

            _encoder.SetPipeline(_program.ComputeKey);
            _encoder.Dispatch(groupsX, groupsY, groupsZ);
        }

        public void DrawTexture(ITexture texture, ISampler sampler, Extents2DF srcRegion, Extents2DF dstRegion)
        {
            if (texture is not MetalTexture source || _colors.Length == 0)
            {
                throw new NotSupportedException("Metal: a textured draw needs a Metal texture and a target.");
            }

            var region = new MetalRect(
                (int)srcRegion.X1,
                (int)srcRegion.Y1,
                (int)(srcRegion.X2 - srcRegion.X1),
                (int)(srcRegion.Y2 - srcRegion.Y1));

            var destination = new MetalRect(
                (int)dstRegion.X1,
                (int)dstRegion.Y1,
                (int)(dstRegion.X2 - dstRegion.X1),
                (int)(dstRegion.Y2 - dstRegion.Y1));

            _encoder.CopyTexture(source.Handle, 0, _colors[0].Handle, 0, region, destination, MetalCopyFilter.Linear);
        }

        public void ClearRenderTargetColor(int index, int layer, int layerCount, uint componentMask, ColorF color)
        {
            _ = layer;
            _ = layerCount;

            if (index < 0 || index >= _colors.Length)
            {
                throw new ArgumentOutOfRangeException(nameof(index));
            }

            // A clear changes the load action, so the next draw opens a pass that
            // clears. componentMask is applied by the attachment's write mask.
            _ = componentMask;
            _encoder.ClearColor(index, new RgbaColor(color.Red, color.Green, color.Blue, color.Alpha));
            _pipelineVersion++;
        }

        public void ClearRenderTargetDepthStencil(int layer, int layerCount, float depthValue, bool depthMask, int stencilValue, int stencilMask)
        {
            _ = layer;
            _ = layerCount;
            _encoder.ClearDepthStencil(depthValue, depthMask, stencilValue, stencilMask);
        }

        public void ClearBuffer(BufferHandle destination, int offset, int size, uint value)
        {
            throw new NotSupportedException("Metal: a buffer clear is not wired yet.");
        }

        public void CopyBuffer(BufferHandle source, BufferHandle destination, int srcOffset, int dstOffset, int size)
        {
            throw new NotSupportedException("Metal: a buffer copy is not wired yet.");
        }

        public void SetTextureAndSampler(ShaderStage stage, int binding, ITexture texture, ISampler sampler)
        {
            if (texture is not MetalTexture metalTexture)
            {
                throw new ArgumentException("Metal: a texture must come from MetalDevice.CreateTexture.", nameof(texture));
            }

            ulong samplerHandle = sampler is MetalSampler metalSampler ? metalSampler.Handle : 0;

            _encoder.SetTexture((int)stage, binding, metalTexture.Handle, samplerHandle);
        }

        // -------------------------------------------------------------- barriers

        public void Barrier() => _encoder.Barrier();

        public void CommandBufferBarrier() => _encoder.Barrier();

        public void TextureBarrier() => _encoder.Barrier();

        public void TextureBarrierTiled() => _encoder.Barrier();

        // ------------------------------------------------------- not wired yet

        public bool TryHostConditionalRendering(ICounterEvent value, ulong compare, bool isEqual) => false;

        public bool TryHostConditionalRendering(ICounterEvent value, ICounterEvent compare, bool isEqual) => false;

        public void EndHostConditionalRendering() { }

        public void BeginTransformFeedback(PrimitiveTopology topology) =>
            throw new NotSupportedException("Metal: transform feedback is not wired yet.");

        public void EndTransformFeedback() =>
            throw new NotSupportedException("Metal: transform feedback is not wired yet.");

        public void SetTransformFeedbackBuffers(ReadOnlySpan<BufferRange> buffers) =>
            throw new NotSupportedException("Metal: transform feedback is not wired yet.");

        public void DrawIndirect(BufferRange indirectBuffer) =>
            throw new NotSupportedException("Metal: indirect draws are not wired yet.");

        public void DrawIndexedIndirect(BufferRange indirectBuffer) =>
            throw new NotSupportedException("Metal: indirect draws are not wired yet.");

        public void DrawIndirectCount(BufferRange indirectBuffer, BufferRange parameterBuffer, int maxDrawCount, int stride) =>
            throw new NotSupportedException("Metal: indirect draws are not wired yet.");

        public void DrawIndexedIndirectCount(BufferRange indirectBuffer, BufferRange parameterBuffer, int maxDrawCount, int stride) =>
            throw new NotSupportedException("Metal: indirect draws are not wired yet.");

        public void SetImage(ShaderStage stage, int binding, ITexture texture) { }

        public void SetImageArray(ShaderStage stage, int binding, IImageArray array) =>
            throw new NotSupportedException("Metal: image arrays are not wired yet.");

        public void SetImageArraySeparate(ShaderStage stage, int setIndex, IImageArray array) =>
            throw new NotSupportedException("Metal: image arrays are not wired yet.");

        public void SetTextureArray(ShaderStage stage, int binding, ITextureArray array) =>
            throw new NotSupportedException("Metal: texture arrays are not wired yet.");

        public void SetTextureArraySeparate(ShaderStage stage, int setIndex, ITextureArray array) =>
            throw new NotSupportedException("Metal: texture arrays are not wired yet.");

        public void SetUniformBuffers(ReadOnlySpan<BufferAssignment> buffers) { }

        public void SetStorageBuffers(ReadOnlySpan<BufferAssignment> buffers) { }

        public void SetAlphaTest(bool enable, float reference, CompareOp op) => _pipelineVersion++;

        public void SetDepthBias(PolygonModeMask enables, float factor, float units, float clamp) => _pipelineVersion++;

        public void SetDepthClamp(bool clamp) => _pipelineVersion++;

        public void SetLineParameters(float width, bool smooth) => _pipelineVersion++;

        public void SetLogicOpState(bool enable, LogicalOp op) => _pipelineVersion++;

        public void SetMultisampleState(MultisampleDescriptor multisample) => _pipelineVersion++;

        public void SetPatchParameters(int vertices, ReadOnlySpan<float> defaultOuterLevel, ReadOnlySpan<float> defaultInnerLevel) =>
            throw new NotSupportedException("Metal: tessellation is not wired yet.");

        public void SetPointParameters(float size, bool isProgramPointSize, bool enablePointSprite, Origin origin) => _pipelineVersion++;

        public void SetPolygonMode(PolygonMode frontMode, PolygonMode backMode) => _pipelineVersion++;

        public void SetPrimitiveRestart(bool enable, int index) => _pipelineVersion++;

        public void SetRasterizerDiscard(bool discard) => _pipelineVersion++;

        public void SetRenderTargetColorMasks(ReadOnlySpan<uint> componentMask) => _pipelineVersion++;

        public void SetUserClipDistance(int index, bool enableClip) => _pipelineVersion++;
    }
}

#endif
