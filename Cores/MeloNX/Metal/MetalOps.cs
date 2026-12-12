namespace Ryujinx.Graphics.Metal;

/// <summary>One recorded Metal command.</summary>
public abstract record MetalOp;

public readonly record struct RgbaColor(float R, float G, float B, float A)
{
    public static RgbaColor Black => new(0, 0, 0, 1);
}

/// <summary>A colour attachment and what to do with it at the start of a pass.</summary>
public readonly record struct MetalColorTarget(
    ulong Handle,
    MetalPixelFormat Format,
    bool Load,
    RgbaColor ClearColor);

public readonly record struct MetalDepthTarget(
    ulong Handle,
    MetalPixelFormat Format,
    bool Load,
    float ClearDepth,
    int ClearStencil);

public sealed record BeginPassOp(
    int Width,
    int Height,
    IReadOnlyList<MetalColorTarget> Colors,
    MetalDepthTarget? Depth) : MetalOp;

public sealed record EndPassOp : MetalOp;

public sealed record SetPipelineOp(string Key) : MetalOp;

public sealed record SetDepthStencilOp(string Key) : MetalOp;

public readonly record struct MetalViewport(float X, float Y, float Width, float Height, float Near, float Far);

public sealed record SetViewportOp(MetalViewport Viewport) : MetalOp;

public readonly record struct MetalRect(int X, int Y, int Width, int Height);

public sealed record SetScissorOp(MetalRect Rect) : MetalOp;

public sealed record SetIndexBufferOp(ulong Handle, ulong Offset, bool Wide) : MetalOp;

/// <summary>
/// One argument buffer per stage, bound at a fixed slot. Metal has no descriptor
/// sets, so every binding of a stage goes into this one buffer.
/// </summary>
public sealed record SetArgumentBufferOp(int Stage, ulong Handle, ulong Offset) : MetalOp;

public readonly record struct MetalVertexBuffer(int Index, ulong Handle, ulong Offset, int Stride, int StepRate);

public sealed record SetVertexLayoutOp(IReadOnlyList<MetalVertexBuffer> Buffers) : MetalOp;

public sealed record DrawOp(int VertexCount, int InstanceCount, int FirstVertex, int FirstInstance) : MetalOp;

public sealed record DrawIndexedOp(
    int IndexCount,
    int InstanceCount,
    int FirstIndex,
    int BaseVertex,
    int FirstInstance) : MetalOp;

public sealed record DispatchOp(string Pipeline, int GroupsX, int GroupsY, int GroupsZ) : MetalOp;

public sealed record ClearColorOp(int Attachment, RgbaColor Color) : MetalOp;

public sealed record ClearDepthStencilOp(float Depth, bool DepthMask, int Stencil, int StencilMask) : MetalOp;

public enum MetalCopyFilter
{
    Nearest,
    Linear,
}

public sealed record CopyTextureOp(
    ulong Source,
    int SourceLevel,
    ulong Destination,
    int DestinationLevel,
    MetalRect Region,
    MetalRect DestinationRegion,
    MetalCopyFilter Filter) : MetalOp;

public sealed record PresentOp(ulong Texture, int Width, int Height) : MetalOp;

public sealed record BarrierOp : MetalOp;
