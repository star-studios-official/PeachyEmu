namespace Ryujinx.Graphics.Metal;

/// <summary>
/// The Metal calls themselves. One method per kind of command.
///
/// Implemented twice: <see cref="NativeMetalBackend"/> calls the C shim, and
/// <see cref="RecordingMetalBackend"/> records what it was told, so the replay can
/// be checked without a GPU.
/// </summary>
public interface IMetalBackend
{
    /// <summary>Points the backend at the CAMetalLayer the game draws into.</summary>
    void SetLayer(UIntPtr layer, int width, int height);

    /// <summary>Starts a command buffer for this frame.</summary>
    void BeginFrame();

    /// <summary>Commits the frame. Returns 0 on success.</summary>
    int Submit();

    void BeginPass(int width, int height, IReadOnlyList<MetalColorTarget> colors, MetalDepthTarget? depth);
    void EndPass();
    void SetPipeline(string key);
    void SetDepthStencil(string key);
    void SetViewport(MetalViewport viewport);
    void SetScissor(MetalRect rect);
    void SetVertexLayout(IReadOnlyList<MetalVertexBuffer> buffers);
    void SetIndexBuffer(ulong handle, ulong offset, bool wide);
    void SetArgumentBuffer(int stage, ulong handle, ulong offset);
    void Draw(int vertexCount, int instanceCount, int firstVertex, int firstInstance);
    void DrawIndexed(int indexCount, int instanceCount, int firstIndex, int baseVertex, int firstInstance);
    void Dispatch(string pipeline, int groupsX, int groupsY, int groupsZ);
    void ClearColor(int attachment, RgbaColor color);
    void ClearDepthStencil(float depth, bool depthMask, int stencil, int stencilMask);
    void CopyTexture(ulong source, int sourceLevel, ulong destination, int destinationLevel, MetalRect region, MetalRect destinationRegion, MetalCopyFilter filter);
    void Barrier();
    void Present(ulong texture, int width, int height);
}

/// <summary>
/// Plays a recorded command list into a backend.
///
/// This is the one place that knows the rules of ordering, so the encoder and the
/// Metal calls can each be simple. A command that does not fit the current state
/// throws: the replay must never guess.
/// </summary>
public static class MetalReplay
{
    public static void Run(IReadOnlyList<MetalOp> ops, IMetalBackend backend)
    {
        bool inPass = false;

        foreach (MetalOp op in ops)
        {
            switch (op)
            {
                case BeginPassOp begin:
                    if (inPass)
                    {
                        throw new InvalidOperationException("Metal: a pass is already open.");
                    }
                    backend.BeginPass(begin.Width, begin.Height, begin.Colors, begin.Depth);
                    inPass = true;
                    break;

                case EndPassOp:
                    if (inPass)
                    {
                        backend.EndPass();
                        inPass = false;
                    }
                    break;

                case SetPipelineOp setPipeline:
                    RequirePass(inPass, "a pipeline");
                    backend.SetPipeline(setPipeline.Key);
                    break;

                case SetDepthStencilOp setDepthStencil:
                    RequirePass(inPass, "a depth-stencil state");
                    backend.SetDepthStencil(setDepthStencil.Key);
                    break;

                case SetViewportOp setViewport:
                    RequirePass(inPass, "a viewport");
                    backend.SetViewport(setViewport.Viewport);
                    break;

                case SetScissorOp setScissor:
                    RequirePass(inPass, "a scissor");
                    backend.SetScissor(setScissor.Rect);
                    break;

                case SetVertexLayoutOp setLayout:
                    RequirePass(inPass, "a vertex layout");
                    backend.SetVertexLayout(setLayout.Buffers);
                    break;

                case SetIndexBufferOp setIndex:
                    RequirePass(inPass, "an index buffer");
                    backend.SetIndexBuffer(setIndex.Handle, setIndex.Offset, setIndex.Wide);
                    break;

                case SetArgumentBufferOp setArguments:
                    RequirePass(inPass, "an argument buffer");
                    backend.SetArgumentBuffer(setArguments.Stage, setArguments.Handle, setArguments.Offset);
                    break;

                case DrawOp draw:
                    RequirePass(inPass, "a draw");
                    backend.Draw(draw.VertexCount, draw.InstanceCount, draw.FirstVertex, draw.FirstInstance);
                    break;

                case DrawIndexedOp drawIndexed:
                    RequirePass(inPass, "an indexed draw");
                    backend.DrawIndexed(
                        drawIndexed.IndexCount,
                        drawIndexed.InstanceCount,
                        drawIndexed.FirstIndex,
                        drawIndexed.BaseVertex,
                        drawIndexed.FirstInstance);
                    break;

                case DispatchOp dispatch:
                    if (inPass)
                    {
                        throw new InvalidOperationException("Metal: a dispatch needs its own encoder, so end the pass first.");
                    }
                    backend.Dispatch(dispatch.Pipeline, dispatch.GroupsX, dispatch.GroupsY, dispatch.GroupsZ);
                    break;

                case ClearColorOp clearColor:
                    RequirePass(inPass, "a colour clear");
                    backend.ClearColor(clearColor.Attachment, clearColor.Color);
                    break;

                case ClearDepthStencilOp clearDepth:
                    RequirePass(inPass, "a depth clear");
                    backend.ClearDepthStencil(clearDepth.Depth, clearDepth.DepthMask, clearDepth.Stencil, clearDepth.StencilMask);
                    break;

                case CopyTextureOp copy:
                    if (inPass)
                    {
                        throw new InvalidOperationException("Metal: a copy needs a blit encoder, so end the pass first.");
                    }
                    backend.CopyTexture(
                        copy.Source,
                        copy.SourceLevel,
                        copy.Destination,
                        copy.DestinationLevel,
                        copy.Region,
                        copy.DestinationRegion,
                        copy.Filter);
                    break;

                case BarrierOp:
                    if (inPass)
                    {
                        throw new InvalidOperationException("Metal: a barrier ends the pass, so close it first.");
                    }
                    backend.Barrier();
                    break;

                case PresentOp present:
                    if (inPass)
                    {
                        throw new InvalidOperationException("Metal: present needs the pass closed.");
                    }
                    backend.Present(present.Texture, present.Width, present.Height);
                    break;

                default:
                    throw new NotSupportedException($"Metal: no replay for {op.GetType().Name}.");
            }
        }

        if (inPass)
        {
            throw new InvalidOperationException("Metal: the command list ends inside a pass.");
        }
    }

    private static void RequirePass(bool inPass, string what)
    {
        if (!inPass)
        {
            throw new InvalidOperationException($"Metal: {what} needs an open pass.");
        }
    }
}

/// <summary>
/// A backend that records the calls it receives, in order.
/// </summary>
public sealed class RecordingMetalBackend : IMetalBackend
{
    public List<string> Calls { get; } = new();

    public void SetLayer(UIntPtr layer, int width, int height) => Calls.Add($"layer:{layer}:{width}x{height}");

    public void BeginFrame() => Calls.Add("frame");

    public int Submit()
    {
        Calls.Add("submit");
        return 0;
    }

    public void BeginPass(int width, int height, IReadOnlyList<MetalColorTarget> colors, MetalDepthTarget? depth) =>
        Calls.Add($"begin:{width}x{height}:{colors.Count}c:{(depth is null ? "no-depth" : "depth")}");

    public void EndPass() => Calls.Add("end");
    public void SetPipeline(string key) => Calls.Add($"pipeline:{key}");
    public void SetDepthStencil(string key) => Calls.Add($"depth-stencil:{key}");
    public void SetViewport(MetalViewport viewport) => Calls.Add($"viewport:{viewport.Width}x{viewport.Height}");
    public void SetScissor(MetalRect rect) => Calls.Add($"scissor:{rect.X},{rect.Y},{rect.Width},{rect.Height}");

    public void SetVertexLayout(IReadOnlyList<MetalVertexBuffer> buffers) =>
        Calls.Add($"layout:{buffers.Count}");

    public void SetIndexBuffer(ulong handle, ulong offset, bool wide) =>
        Calls.Add($"index:{handle}+{offset}:{(wide ? "u32" : "u16")}");

    public void SetArgumentBuffer(int stage, ulong handle, ulong offset) =>
        Calls.Add($"arguments:{stage}:{handle}+{offset}");

    public void Draw(int vertexCount, int instanceCount, int firstVertex, int firstInstance) =>
        Calls.Add($"draw:{vertexCount}:{instanceCount}:{firstVertex}:{firstInstance}");

    public void DrawIndexed(int indexCount, int instanceCount, int firstIndex, int baseVertex, int firstInstance) =>
        Calls.Add($"draw-indexed:{indexCount}:{instanceCount}:{firstIndex}:{baseVertex}:{firstInstance}");

    public void Dispatch(string pipeline, int groupsX, int groupsY, int groupsZ) =>
        Calls.Add($"dispatch:{pipeline}:{groupsX}x{groupsY}x{groupsZ}");

    public void ClearColor(int attachment, RgbaColor color) => Calls.Add($"clear-color:{attachment}");
    public void ClearDepthStencil(float depth, bool depthMask, int stencil, int stencilMask) => Calls.Add("clear-depth");

    public void CopyTexture(ulong source, int sourceLevel, ulong destination, int destinationLevel, MetalRect region, MetalRect destinationRegion, MetalCopyFilter filter) =>
        Calls.Add($"copy:{source}->{destination}:{filter}");

    public void Barrier() => Calls.Add("barrier");

    public void Present(ulong texture, int width, int height) => Calls.Add($"present:{texture}:{width}x{height}");
}
