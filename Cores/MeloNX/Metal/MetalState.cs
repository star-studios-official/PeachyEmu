namespace Ryujinx.Graphics.Metal;

/// <summary>
/// The Metal pixel formats this backend uses. Only the formats a Switch game
/// actually asks for, plus the depth and stencil ones.
///
/// Ryujinx names formats with its own enum. The adapter in MetalPipeline maps
/// one to the other; keeping this enum free of Ryujinx types is what lets the
/// encoder be checked without a Ryujinx tree.
/// </summary>
public enum MetalPixelFormat
{
    Unknown = 0,

    R8Unorm,
    R8Snorm,
    R8Uint,
    R8Sint,

    R16Unorm,
    R16Snorm,
    R16Float,
    R16Uint,
    R16Sint,

    R32Float,
    R32Uint,
    R32Sint,

    Rg8Unorm,
    Rg8Snorm,
    Rg8Uint,
    Rg8Sint,

    Rg16Unorm,
    Rg16Snorm,
    Rg16Float,
    Rg16Uint,
    Rg16Sint,

    Rg32Float,
    Rg32Uint,
    Rg32Sint,

    Rgba8Unorm,
    Rgba8UnormSrgb,
    Rgba8Snorm,
    Rgba8Uint,
    Rgba8Sint,

    Bgra8Unorm,
    Bgra8UnormSrgb,

    Rgba16Unorm,
    Rgba16Snorm,
    Rgba16Float,
    Rgba16Uint,
    Rgba16Sint,

    Rgba32Float,
    Rgba32Uint,
    Rgba32Sint,

    Rgb10a2Unorm,
    Rgb10a2Uint,
    R11g11b10Float,

    Bc1Unorm,
    Bc1UnormSrgb,
    Bc2Unorm,
    Bc2UnormSrgb,
    Bc3Unorm,
    Bc3UnormSrgb,
    Bc4Unorm,
    Bc4Snorm,
    Bc5Unorm,
    Bc5Snorm,
    Bc6Float,
    Bc7Unorm,
    Bc7UnormSrgb,

    Astc4x4,
    Astc8x8,

    Depth16Unorm,
    Depth32Float,
    Depth32FloatStencil8,
    Stencil8,
}

public enum MetalBlendFactor
{
    Zero = 0,
    One,
    SourceColor,
    OneMinusSourceColor,
    SourceAlpha,
    OneMinusSourceAlpha,
    DestinationColor,
    OneMinusDestinationColor,
    DestinationAlpha,
    OneMinusDestinationAlpha,
    SourceAlphaSaturate,
    BlendColor,
    OneMinusBlendColor,
}

public enum MetalBlendOp
{
    Add = 0,
    Subtract,
    ReverseSubtract,
    Min,
    Max,
}

public enum MetalCompare
{
    Never = 0,
    Less,
    Equal,
    LessOrEqual,
    Greater,
    NotEqual,
    GreaterOrEqual,
    Always,
}

public enum MetalStencilOp
{
    Keep = 0,
    Zero,
    Replace,
    IncrementAndClamp,
    DecrementAndClamp,
    Invert,
    IncrementAndWrap,
    DecrementAndWrap,
}

public enum MetalCullMode
{
    None = 0,
    Front,
    Back,
}

public enum MetalWinding
{
    Clockwise = 0,
    CounterClockwise,
}

public enum MetalPrimitive
{
    Points = 0,
    Lines,
    LineStrip,
    Triangles,
    TriangleStrip,
    TriangleFan,
}

public enum MetalIndexType
{
    UInt16 = 0,
    UInt32,
}

/// <summary>Colour attachment blending for one target.</summary>
public readonly record struct MetalBlendState(
    bool Enabled,
    MetalBlendFactor SourceColor,
    MetalBlendFactor DestinationColor,
    MetalBlendOp ColorOp,
    MetalBlendFactor SourceAlpha,
    MetalBlendFactor DestinationAlpha,
    MetalBlendOp AlphaOp,
    uint ComponentMask)
{
    public static MetalBlendState Opaque => new(
        false,
        MetalBlendFactor.One,
        MetalBlendFactor.Zero,
        MetalBlendOp.Add,
        MetalBlendFactor.One,
        MetalBlendFactor.Zero,
        MetalBlendOp.Add,
        ComponentMask: 0xF);
}

/// <summary>Depth test and write.</summary>
public readonly record struct MetalDepthState(
    bool TestEnabled,
    bool WriteEnabled,
    MetalCompare Compare)
{
    public static MetalDepthState Disabled => new(false, false, MetalCompare.Always);
}

public readonly record struct MetalStencilFaceState(
    MetalStencilOp Fail,
    MetalStencilOp DepthFail,
    MetalStencilOp Pass,
    MetalCompare Compare,
    uint Reference,
    uint ReadMask,
    uint WriteMask);

public readonly record struct MetalStencilState(
    bool Enabled,
    MetalStencilFaceState Front,
    MetalStencilFaceState Back)
{
    public static MetalStencilState Disabled => new(false, default, default);
}

/// <summary>What a stage reads, for the pipeline key and the argument buffer.</summary>
public readonly record struct MetalTextureBinding(int Stage, int Slot, ulong Texture, ulong Sampler);

public readonly record struct MetalBufferBinding(int Stage, int Slot, ulong Handle, ulong Offset, int Length);
