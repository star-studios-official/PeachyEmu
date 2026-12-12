using System.Runtime.InteropServices;

namespace Ryujinx.Graphics.Metal;

/// <summary>
/// The Metal calls, through the C shim in <c>Native/peachy_metal_draw.m</c>.
///
/// The shim owns every Metal object and C# carries a handle, so the C# side holds
/// no Objective-C pointer and no object lifetime rule beyond "delete it".
///
/// The structs here are laid out to match <c>peachy_metal_draw.h</c> field for
/// field. Change one and change the other.
/// </summary>
public sealed class NativeMetalBackend : IMetalBackend
{
    private const string Library = "peachy_metal_draw";

    [StructLayout(LayoutKind.Sequential)]
    private struct PcColorTarget
    {
        public ulong Handle;
        public int Format;
        public int Load;
        public float ClearR;
        public float ClearG;
        public float ClearB;
        public float ClearA;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PcDepthTarget
    {
        public ulong Handle;
        public int Format;
        public int Load;
        public float ClearDepth;
        public int ClearStencil;
        public int Reserved;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct PcVertexBuffer
    {
        public int Index;
        public int Reserved;
        public ulong Handle;
        public ulong Offset;
        public int Stride;
        public int StepRate;
    }

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_set_layer(UIntPtr layer, int width, int height);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_begin_frame();

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int pcmetal_submit();

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_begin_pass(
        int width, int height, [In] PcColorTarget[] colors, int colorCount, ref PcDepthTarget depth, int hasDepth);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_end_pass();

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_set_pipeline(
        [MarshalAs(UnmanagedType.LPUTF8Str)] string key);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_set_depth_stencil(
        [MarshalAs(UnmanagedType.LPUTF8Str)] string key);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_set_viewport(float x, float y, float width, float height, float near, float far);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_set_scissor(int x, int y, int width, int height);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_set_vertex_layout([In] PcVertexBuffer[] buffers, int count);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_set_index_buffer(ulong handle, ulong offset, int wide);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_set_argument_buffer(int stage, ulong handle, ulong offset);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_draw(int vertexCount, int instanceCount, int firstVertex, int firstInstance);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_draw_indexed(
        int indexCount, int instanceCount, int firstIndex, int baseVertex, int firstInstance);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_dispatch(
        [MarshalAs(UnmanagedType.LPUTF8Str)] string pipeline, int groupsX, int groupsY, int groupsZ);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_clear_color(int attachment, float r, float g, float b, float a);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_clear_depth(float depth, int depthMask, int stencil, int stencilMask);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_copy_texture(
        ulong source, int sourceLevel, ulong destination, int destinationLevel,
        int sx, int sy, int sw, int sh, int dx, int dy, int dw, int dh, int linear);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pcmetal_barrier();

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int pcmetal_present(ulong texture, int width, int height);

    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr pcmetal_last_error();

    public void SetLayer(UIntPtr layer, int width, int height) => pcmetal_set_layer(layer, width, height);

    public void BeginFrame() => pcmetal_begin_frame();

    public int Submit() => pcmetal_submit();

    public void BeginPass(int width, int height, IReadOnlyList<MetalColorTarget> colors, MetalDepthTarget? depth)
    {
        PcColorTarget[] targets = new PcColorTarget[colors.Count];
        for (int i = 0; i < colors.Count; i++)
        {
            MetalColorTarget color = colors[i];
            targets[i] = new PcColorTarget
            {
                Handle = color.Handle,
                Format = (int)color.Format,
                Load = color.Load ? 1 : 0,
                ClearR = color.ClearColor.R,
                ClearG = color.ClearColor.G,
                ClearB = color.ClearColor.B,
                ClearA = color.ClearColor.A,
            };
        }

        PcDepthTarget depthTarget = default;
        int hasDepth = 0;

        if (depth is { } value)
        {
            depthTarget = new PcDepthTarget
            {
                Handle = value.Handle,
                Format = (int)value.Format,
                Load = value.Load ? 1 : 0,
                ClearDepth = value.ClearDepth,
                ClearStencil = value.ClearStencil,
            };
            hasDepth = 1;
        }

        pcmetal_begin_pass(width, height, targets, targets.Length, ref depthTarget, hasDepth);
    }

    public void EndPass() => pcmetal_end_pass();

    public void SetPipeline(string key) => pcmetal_set_pipeline(key);

    public void SetDepthStencil(string key) => pcmetal_set_depth_stencil(key);

    public void SetViewport(MetalViewport viewport) =>
        pcmetal_set_viewport(viewport.X, viewport.Y, viewport.Width, viewport.Height, viewport.Near, viewport.Far);

    public void SetScissor(MetalRect rect) => pcmetal_set_scissor(rect.X, rect.Y, rect.Width, rect.Height);

    public void SetVertexLayout(IReadOnlyList<MetalVertexBuffer> buffers)
    {
        PcVertexBuffer[] native = new PcVertexBuffer[buffers.Count];
        for (int i = 0; i < buffers.Count; i++)
        {
            MetalVertexBuffer buffer = buffers[i];
            native[i] = new PcVertexBuffer
            {
                Index = buffer.Index,
                Handle = buffer.Handle,
                Offset = buffer.Offset,
                Stride = buffer.Stride,
                StepRate = buffer.StepRate,
            };
        }

        pcmetal_set_vertex_layout(native, native.Length);
    }

    public void SetIndexBuffer(ulong handle, ulong offset, bool wide) =>
        pcmetal_set_index_buffer(handle, offset, wide ? 1 : 0);

    public void SetArgumentBuffer(int stage, ulong handle, ulong offset) =>
        pcmetal_set_argument_buffer(stage, handle, offset);

    public void Draw(int vertexCount, int instanceCount, int firstVertex, int firstInstance) =>
        pcmetal_draw(vertexCount, instanceCount, firstVertex, firstInstance);

    public void DrawIndexed(int indexCount, int instanceCount, int firstIndex, int baseVertex, int firstInstance) =>
        pcmetal_draw_indexed(indexCount, instanceCount, firstIndex, baseVertex, firstInstance);

    public void Dispatch(string pipeline, int groupsX, int groupsY, int groupsZ) =>
        pcmetal_dispatch(pipeline, groupsX, groupsY, groupsZ);

    public void ClearColor(int attachment, RgbaColor color) =>
        pcmetal_clear_color(attachment, color.R, color.G, color.B, color.A);

    public void ClearDepthStencil(float depth, bool depthMask, int stencil, int stencilMask) =>
        pcmetal_clear_depth(depth, depthMask ? 1 : 0, stencil, stencilMask);

    public void CopyTexture(
        ulong source,
        int sourceLevel,
        ulong destination,
        int destinationLevel,
        MetalRect region,
        MetalRect destinationRegion,
        MetalCopyFilter filter) =>
        pcmetal_copy_texture(
            source,
            sourceLevel,
            destination,
            destinationLevel,
            region.X,
            region.Y,
            region.Width,
            region.Height,
            destinationRegion.X,
            destinationRegion.Y,
            destinationRegion.Width,
            destinationRegion.Height,
            filter == MetalCopyFilter.Linear ? 1 : 0);

    public void Barrier() => pcmetal_barrier();

    public void Present(ulong texture, int width, int height) => pcmetal_present(texture, width, height);

    /// <summary>The reason the last native call failed, for a log line.</summary>
    public static string LastError()
    {
        IntPtr pointer = pcmetal_last_error();
        return pointer == IntPtr.Zero ? string.Empty : Marshal.PtrToStringUTF8(pointer) ?? string.Empty;
    }
}
