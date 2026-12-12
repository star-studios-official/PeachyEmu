namespace Ryujinx.Graphics.Metal;

/// <summary>
/// Turns emulator state changes into a flat list of Metal commands.
///
/// The split matters: this class holds all of the translation and none of the
/// Metal calls, so every rule below can be checked on a machine with no GPU.
/// <see cref="IMetalBackend"/> then replays the list into Metal encoders.
///
/// The rules it keeps:
///
/// - A draw needs a pipeline, a render target and a pass size. Anything else is a
///   bug in the caller, so it throws instead of drawing nothing.
/// - A render pass opens on the first draw after a target change, and closes on
///   <see cref="EndPass"/> or <see cref="Present"/>. Metal wants one encoder per
///   pass, and reopening is what a target switch means.
/// - A pipeline, viewport or scissor that did not change is not emitted twice.
///   The command list stays short, which keeps the CPU cost per frame low.
/// - A clear changes the attachment's load action, so one pass both clears and
///   draws. Metal has no clear command outside a pass.
/// </summary>
public sealed class MetalEncoder
{
    private readonly List<MetalOp> _ops = new();
    private readonly SortedDictionary<int, (ulong Handle, ulong Offset)> _arguments = new();
    private readonly Dictionary<(int Stage, int Slot), (ulong Texture, ulong Sampler)> _bindings = new();

    private MetalColorTarget[] _colors = Array.Empty<MetalColorTarget>();
    private MetalDepthTarget? _depth;
    private int _width;
    private int _height;

    private string? _pipelineKey;
    private string? _depthStencilKey;
    private MetalVertexBuffer[] _vertexBuffers = Array.Empty<MetalVertexBuffer>();
    private (ulong Handle, ulong Offset, bool Wide)? _indexBuffer;
    private MetalViewport? _viewport;
    private MetalRect? _scissor;

    private bool _passOpen;
    private string? _passPipeline;
    private string? _passDepthStencil;
    private bool _layoutEmitted;
    private bool _viewportEmitted;
    private bool _scissorEmitted;
    private bool _argumentsEmitted;
    private bool _indexEmitted;

    /// <summary>Every command recorded so far, in order.</summary>
    public IReadOnlyList<MetalOp> Ops => _ops;

    public bool IsPassOpen => _passOpen;

    /// <summary>The texture and sampler bound to a stage slot, for the argument buffer builder.</summary>
    public IReadOnlyDictionary<(int Stage, int Slot), (ulong Texture, ulong Sampler)> Bindings => _bindings;

    // ----------------------------------------------------------- render targets

    /// <summary>
    /// Sets the attachments. The size may be left as zero and given later with
    /// <see cref="SetTargetSize"/>: a render-to-texture pass asks the texture.
    /// </summary>
    public void SetRenderTargets(IReadOnlyList<MetalColorTarget> colors, MetalDepthTarget? depth = null, int width = 0, int height = 0)
    {
        if (colors.Count == 0 && depth is null)
        {
            throw new InvalidOperationException("Metal: a pass needs a colour or a depth attachment.");
        }

        EndPass();

        _colors = colors.ToArray();
        _depth = depth;
        _width = width;
        _height = height;

        // A new target set is a new pass: everything bound to the old encoder is
        // gone, so the next draw emits it again.
        _passPipeline = null;
        _layoutEmitted = false;
        _viewportEmitted = false;
        _scissorEmitted = false;
        _argumentsEmitted = false;
        _indexEmitted = false;
    }

    public void SetTargetSize(int width, int height)
    {
        if (width <= 0 || height <= 0)
        {
            throw new ArgumentOutOfRangeException(nameof(width), "Metal: a pass size must be positive.");
        }

        _width = width;
        _height = height;
        _viewportEmitted = false;
        _scissorEmitted = false;
    }

    // -------------------------------------------------------------------- state

    public void SetPipeline(string key)
    {
        if (string.IsNullOrEmpty(key))
        {
            throw new ArgumentException("Metal: a pipeline key is empty.", nameof(key));
        }

        _pipelineKey = key;
        _passPipeline = null;
    }

    public void SetDepthStencil(string key)
    {
        _depthStencilKey = key;
        _passDepthStencil = null;
    }

    /// <summary>Blend, depth, stencil and culling go into the pipeline key.</summary>
    public void SetRenderState(MetalBlendState blend, MetalDepthState depth, MetalStencilState stencil, MetalCullMode cull, MetalWinding winding, MetalPrimitive primitive)
    {
        _ = blend;
        _ = depth;
        _ = stencil;
        _ = cull;
        _ = winding;
        _ = primitive;
    }

    public void SetVertexLayout(IReadOnlyList<MetalVertexBuffer> buffers)
    {
        _vertexBuffers = buffers.ToArray();
        _layoutEmitted = false;
    }

    public void SetIndexBuffer(ulong handle, ulong offset, bool wide)
    {
        _indexBuffer = (handle, offset, wide);
        _indexEmitted = false;
    }

    /// <summary>Binds the argument buffer of one stage. 0 is vertex, 1 fragment.</summary>
    public void SetArgumentBuffer(int stage, ulong handle, ulong offset)
    {
        _arguments[stage] = (handle, offset);
        _argumentsEmitted = false;
    }

    /// <summary>Records a texture binding, for the argument buffer builder.</summary>
    public void SetTexture(int stage, int slot, ulong texture, ulong sampler)
    {
        _bindings[(stage, slot)] = (texture, sampler);
    }

    /// <summary>
    /// Sets the viewport, clamped to the pass. A Metal viewport outside the
    /// attachment is a validation error, and the guest can ask for one that is
    /// partly outside.
    /// </summary>
    public void SetViewport(MetalViewport viewport)
    {
        float width = _width > 0 ? Math.Min(viewport.Width, _width) : viewport.Width;
        float height = _height > 0 ? Math.Min(viewport.Height, _height) : viewport.Height;

        _viewport = viewport with
        {
            X = Math.Max(0, viewport.X),
            Y = Math.Max(0, viewport.Y),
            Width = Math.Max(0, width),
            Height = Math.Max(0, height),
        };
        _viewportEmitted = false;
    }

    /// <summary>Sets the scissor, clipped to the pass.</summary>
    public void SetScissor(MetalRect rect)
    {
        int x = Math.Max(0, rect.X);
        int y = Math.Max(0, rect.Y);

        int right = rect.X + rect.Width;
        int bottom = rect.Y + rect.Height;

        if (_width > 0)
        {
            right = Math.Min(right, _width);
        }
        if (_height > 0)
        {
            bottom = Math.Min(bottom, _height);
        }

        _scissor = new MetalRect(x, y, Math.Max(0, right - x), Math.Max(0, bottom - y));
        _scissorEmitted = false;
    }

    // ------------------------------------------------------------------- passes

    /// <summary>Closes the open pass, if there is one.</summary>
    public void EndPass()
    {
        if (!_passOpen)
        {
            return;
        }

        _ops.Add(new EndPassOp());
        _passOpen = false;
        _passPipeline = null;
        _passDepthStencil = null;
        _layoutEmitted = false;
        _viewportEmitted = false;
        _scissorEmitted = false;
        _argumentsEmitted = false;
        _indexEmitted = false;
    }

    /// <summary>
    /// Opens the encoder and emits everything a draw needs. This is where the
    /// "emit once" rules live: each block below runs only when the value changed
    /// since the last draw in this pass.
    /// </summary>
    private void BindForDraw(bool indexed)
    {
        if (!_passOpen)
        {
            if (_colors.Length == 0 && _depth is null)
            {
                throw new InvalidOperationException("Metal: a draw needs a render target.");
            }

            _ops.Add(new BeginPassOp(_width, _height, _colors, _depth));
            _passOpen = true;
        }

        if (_pipelineKey is not null && _passPipeline != _pipelineKey)
        {
            _ops.Add(new SetPipelineOp(_pipelineKey));
            _passPipeline = _pipelineKey;
        }

        if (_depthStencilKey is not null && _passDepthStencil != _depthStencilKey)
        {
            _ops.Add(new SetDepthStencilOp(_depthStencilKey));
            _passDepthStencil = _depthStencilKey;
        }

        if (!_layoutEmitted && _vertexBuffers.Length > 0)
        {
            _ops.Add(new SetVertexLayoutOp(_vertexBuffers));
            _layoutEmitted = true;
        }

        if (!_viewportEmitted && _viewport is not null)
        {
            _ops.Add(new SetViewportOp(_viewport.Value));
            _viewportEmitted = true;
        }

        if (!_scissorEmitted && _scissor is not null)
        {
            _ops.Add(new SetScissorOp(_scissor.Value));
            _scissorEmitted = true;
        }

        if (!_argumentsEmitted && _arguments.Count > 0)
        {
            foreach (KeyValuePair<int, (ulong Handle, ulong Offset)> argument in _arguments)
            {
                _ops.Add(new SetArgumentBufferOp(argument.Key, argument.Value.Handle, argument.Value.Offset));
            }
            _argumentsEmitted = true;
        }

        if (indexed && !_indexEmitted && _indexBuffer is { } index)
        {
            _ops.Add(new SetIndexBufferOp(index.Handle, index.Offset, index.Wide));
            _indexEmitted = true;
        }
    }

    // -------------------------------------------------------------------- draws

    public void Draw(int vertexCount, int instanceCount = 1, int firstVertex = 0, int firstInstance = 0)
    {
        if (vertexCount <= 0)
        {
            return;
        }

        RequirePipeline();
        BindForDraw(indexed: false);

        _ops.Add(new DrawOp(vertexCount, instanceCount, firstVertex, firstInstance));
    }

    public void DrawIndexed(int indexCount, int instanceCount = 1, int firstIndex = 0, int baseVertex = 0, int firstInstance = 0)
    {
        if (indexCount <= 0)
        {
            return;
        }

        RequirePipeline();

        if (_indexBuffer is null)
        {
            throw new InvalidOperationException("Metal: an indexed draw needs an index buffer.");
        }

        BindForDraw(indexed: true);

        _ops.Add(new DrawIndexedOp(indexCount, instanceCount, firstIndex, baseVertex, firstInstance));
    }

    public void Dispatch(int groupsX, int groupsY, int groupsZ)
    {
        if (_pipelineKey is null)
        {
            throw new InvalidOperationException("Metal: a dispatch needs a compute pipeline.");
        }

        EndPass();
        _ops.Add(new DispatchOp(_pipelineKey, groupsX, groupsY, groupsZ));
    }

    private void RequirePipeline()
    {
        if (_pipelineKey is null)
        {
            throw new InvalidOperationException("Metal: a draw needs a pipeline.");
        }

        if (_width <= 0 || _height <= 0)
        {
            throw new InvalidOperationException("Metal: a draw needs the pass size.");
        }
    }

    // -------------------------------------------------------------------- clear

    /// <summary>
    /// Clears one colour attachment. The pass reopens with a clear load action,
    /// which is how Metal clears: there is no clear command outside an encoder.
    /// </summary>
    public void ClearColor(int attachment, RgbaColor color)
    {
        if (attachment < 0 || attachment >= _colors.Length)
        {
            throw new ArgumentOutOfRangeException(nameof(attachment), "Metal: no such colour attachment.");
        }

        EndPass();

        _colors[attachment] = _colors[attachment] with { Load = false, ClearColor = color };
        _ops.Add(new ClearColorOp(attachment, color));
    }

    public void ClearDepthStencil(float depth, bool depthMask, int stencil, int stencilMask)
    {
        if (_depth is null)
        {
            throw new InvalidOperationException("Metal: there is no depth attachment to clear.");
        }

        EndPass();

        _depth = _depth.Value with { Load = false, ClearDepth = depth, ClearStencil = stencil };
        _ops.Add(new ClearDepthStencilOp(depth, depthMask, stencil, stencilMask));
    }

    // --------------------------------------------------------------- copy, end

    public void CopyTexture(
        ulong source,
        int sourceLevel,
        ulong destination,
        int destinationLevel,
        MetalRect region,
        MetalRect destinationRegion,
        MetalCopyFilter filter)
    {
        EndPass();
        _ops.Add(new CopyTextureOp(source, sourceLevel, destination, destinationLevel, region, destinationRegion, filter));
    }

    public void Barrier()
    {
        EndPass();
        _ops.Add(new BarrierOp());
    }

    public void Present(ulong texture, int width, int height)
    {
        EndPass();
        _ops.Add(new PresentOp(texture, width, height));
    }

    /// <summary>Takes the recorded commands and clears the list.</summary>
    public MetalOp[] Take()
    {
        EndPass();
        MetalOp[] ops = _ops.ToArray();
        _ops.Clear();
        return ops;
    }
}
