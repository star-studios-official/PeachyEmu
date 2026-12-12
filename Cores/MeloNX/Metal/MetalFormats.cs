// Ryujinx enums to Metal enums.
//
// Every mapping here is one switch. They live together because they are the only
// place the backend mentions a Ryujinx type, and because a wrong entry is a
// visual bug that is easy to find in one file.
//
// The compiler inside MeloNX will name any enum member that has been renamed
// upstream: fix the name here and nothing else.

#if RYUJINX

using Ryujinx.Graphics.GAL;
using Ryujinx.Graphics.Shader;

namespace Ryujinx.Graphics.Metal
{
    internal static class MetalFormats
    {
        /// <summary>
        /// Guest pixel format to Metal. Returns Unknown for a format that is not
        /// handled, and the caller refuses it with a message that names it. A
        /// silent fallback would draw the wrong colours and look like a game bug.
        /// </summary>
        public static MetalPixelFormat ToMetal(Format format) => format switch
        {
            Format.R8Unorm => MetalPixelFormat.R8Unorm,
            Format.R8Snorm => MetalPixelFormat.R8Snorm,
            Format.R8Uint => MetalPixelFormat.R8Uint,
            Format.R8Sint => MetalPixelFormat.R8Sint,

            Format.R16Unorm => MetalPixelFormat.R16Unorm,
            Format.R16Snorm => MetalPixelFormat.R16Snorm,
            Format.R16Float => MetalPixelFormat.R16Float,
            Format.R16Uint => MetalPixelFormat.R16Uint,
            Format.R16Sint => MetalPixelFormat.R16Sint,

            Format.R32Float => MetalPixelFormat.R32Float,
            Format.R32Uint => MetalPixelFormat.R32Uint,
            Format.R32Sint => MetalPixelFormat.R32Sint,

            Format.R8G8Unorm => MetalPixelFormat.Rg8Unorm,
            Format.R8G8Snorm => MetalPixelFormat.Rg8Snorm,
            Format.R8G8Uint => MetalPixelFormat.Rg8Uint,
            Format.R8G8Sint => MetalPixelFormat.Rg8Sint,

            Format.R16G16Unorm => MetalPixelFormat.Rg16Unorm,
            Format.R16G16Snorm => MetalPixelFormat.Rg16Snorm,
            Format.R16G16Float => MetalPixelFormat.Rg16Float,
            Format.R16G16Uint => MetalPixelFormat.Rg16Uint,
            Format.R16G16Sint => MetalPixelFormat.Rg16Sint,

            Format.R32G32Float => MetalPixelFormat.Rg32Float,
            Format.R32G32Uint => MetalPixelFormat.Rg32Uint,
            Format.R32G32Sint => MetalPixelFormat.Rg32Sint,

            Format.R8G8B8A8Unorm => MetalPixelFormat.Rgba8Unorm,
            Format.R8G8B8A8Srgb => MetalPixelFormat.Rgba8UnormSrgb,
            Format.R8G8B8A8Snorm => MetalPixelFormat.Rgba8Snorm,
            Format.R8G8B8A8Uint => MetalPixelFormat.Rgba8Uint,
            Format.R8G8B8A8Sint => MetalPixelFormat.Rgba8Sint,

            Format.B8G8R8A8Unorm => MetalPixelFormat.Bgra8Unorm,
            Format.B8G8R8A8Srgb => MetalPixelFormat.Bgra8UnormSrgb,

            Format.R16G16B16A16Unorm => MetalPixelFormat.Rgba16Unorm,
            Format.R16G16B16A16Snorm => MetalPixelFormat.Rgba16Snorm,
            Format.R16G16B16A16Float => MetalPixelFormat.Rgba16Float,
            Format.R16G16B16A16Uint => MetalPixelFormat.Rgba16Uint,
            Format.R16G16B16A16Sint => MetalPixelFormat.Rgba16Sint,

            Format.R32G32B32A32Float => MetalPixelFormat.Rgba32Float,
            Format.R32G32B32A32Uint => MetalPixelFormat.Rgba32Uint,
            Format.R32G32B32A32Sint => MetalPixelFormat.Rgba32Sint,

            Format.A2B10G10R10Unorm => MetalPixelFormat.Rgb10a2Unorm,
            Format.A2B10G10R10Uint => MetalPixelFormat.Rgb10a2Uint,
            Format.R11G11B10Float => MetalPixelFormat.R11g11b10Float,

            Format.Bc1Unorm => MetalPixelFormat.Bc1Unorm,
            Format.Bc1Srgb => MetalPixelFormat.Bc1UnormSrgb,
            Format.Bc2Unorm => MetalPixelFormat.Bc2Unorm,
            Format.Bc2Srgb => MetalPixelFormat.Bc2UnormSrgb,
            Format.Bc3Unorm => MetalPixelFormat.Bc3Unorm,
            Format.Bc3Srgb => MetalPixelFormat.Bc3UnormSrgb,
            Format.Bc4Unorm => MetalPixelFormat.Bc4Unorm,
            Format.Bc4Snorm => MetalPixelFormat.Bc4Snorm,
            Format.Bc5Unorm => MetalPixelFormat.Bc5Unorm,
            Format.Bc5Snorm => MetalPixelFormat.Bc5Snorm,
            Format.Bc6HRgbFloat => MetalPixelFormat.Bc6Float,
            Format.Bc7Unorm => MetalPixelFormat.Bc7Unorm,
            Format.Bc7Srgb => MetalPixelFormat.Bc7UnormSrgb,

            Format.Astc4x4Unorm => MetalPixelFormat.Astc4x4,
            Format.Astc8x8Unorm => MetalPixelFormat.Astc8x8,

            Format.D16Unorm => MetalPixelFormat.Depth16Unorm,
            Format.D32Float => MetalPixelFormat.Depth32Float,
            // Metal has no 24-bit depth. The 32-bit form with stencil is the
            // closest thing the hardware has, and it is what the guest expects.
            Format.D24UnormS8Uint => MetalPixelFormat.Depth32FloatStencil8,
            Format.D32FloatS8Uint => MetalPixelFormat.Depth32FloatStencil8,
            Format.S8Uint => MetalPixelFormat.Stencil8,

            _ => MetalPixelFormat.Unknown,
        };

        public static MetalBlendFactor ToMetal(BlendFactor factor) => factor switch
        {
            BlendFactor.Zero => MetalBlendFactor.Zero,
            BlendFactor.One => MetalBlendFactor.One,
            BlendFactor.SrcColor => MetalBlendFactor.SourceColor,
            BlendFactor.OneMinusSrcColor => MetalBlendFactor.OneMinusSourceColor,
            BlendFactor.SrcAlpha => MetalBlendFactor.SourceAlpha,
            BlendFactor.OneMinusSrcAlpha => MetalBlendFactor.OneMinusSourceAlpha,
            BlendFactor.DstAlpha => MetalBlendFactor.DestinationAlpha,
            BlendFactor.OneMinusDstAlpha => MetalBlendFactor.OneMinusDestinationAlpha,
            BlendFactor.DstColor => MetalBlendFactor.DestinationColor,
            BlendFactor.OneMinusDstColor => MetalBlendFactor.OneMinusDestinationColor,
            BlendFactor.SrcAlphaSaturate => MetalBlendFactor.SourceAlphaSaturate,
            BlendFactor.Src1Color => MetalBlendFactor.SourceColor,
            BlendFactor.OneMinusSrc1Color => MetalBlendFactor.OneMinusSourceColor,
            BlendFactor.Src1Alpha => MetalBlendFactor.SourceAlpha,
            BlendFactor.OneMinusSrc1Alpha => MetalBlendFactor.OneMinusSourceAlpha,
            BlendFactor.ConstantColor => MetalBlendFactor.BlendColor,
            BlendFactor.OneMinusConstantColor => MetalBlendFactor.OneMinusBlendColor,
            _ => MetalBlendFactor.One,
        };

        public static MetalBlendOp ToMetal(BlendOp op) => op switch
        {
            BlendOp.Add => MetalBlendOp.Add,
            BlendOp.Subtract => MetalBlendOp.Subtract,
            BlendOp.ReverseSubtract => MetalBlendOp.ReverseSubtract,
            BlendOp.Minimum => MetalBlendOp.Min,
            BlendOp.Maximum => MetalBlendOp.Max,
            _ => MetalBlendOp.Add,
        };

        public static MetalCompare ToMetal(CompareOp op) => op switch
        {
            CompareOp.Never => MetalCompare.Never,
            CompareOp.Less => MetalCompare.Less,
            CompareOp.Equal => MetalCompare.Equal,
            CompareOp.LessOrEqual => MetalCompare.LessOrEqual,
            CompareOp.Greater => MetalCompare.Greater,
            CompareOp.NotEqual => MetalCompare.NotEqual,
            CompareOp.GreaterOrEqual => MetalCompare.GreaterOrEqual,
            CompareOp.Always => MetalCompare.Always,
            _ => MetalCompare.Always,
        };

        public static MetalStencilOp ToMetal(StencilOp op) => op switch
        {
            StencilOp.Keep => MetalStencilOp.Keep,
            StencilOp.Zero => MetalStencilOp.Zero,
            StencilOp.Replace => MetalStencilOp.Replace,
            StencilOp.IncrementAndClamp => MetalStencilOp.IncrementAndClamp,
            StencilOp.DecrementAndClamp => MetalStencilOp.DecrementAndClamp,
            StencilOp.Invert => MetalStencilOp.Invert,
            StencilOp.IncrementAndWrap => MetalStencilOp.IncrementAndWrap,
            StencilOp.DecrementAndWrap => MetalStencilOp.DecrementAndWrap,
            _ => MetalStencilOp.Keep,
        };

        public static MetalPrimitive ToMetal(PrimitiveTopology topology) => topology switch
        {
            PrimitiveTopology.Points => MetalPrimitive.Points,
            PrimitiveTopology.Lines => MetalPrimitive.Lines,
            PrimitiveTopology.LineLoop => MetalPrimitive.LineStrip,
            PrimitiveTopology.LineStrip => MetalPrimitive.LineStrip,
            PrimitiveTopology.Triangles => MetalPrimitive.Triangles,
            PrimitiveTopology.TriangleStrip => MetalPrimitive.TriangleStrip,
            // Metal has no triangle fan. The guest's fan is turned into a list by
            // the pipeline builder before it reaches here.
            PrimitiveTopology.TriangleFan => MetalPrimitive.TriangleFan,
            _ => MetalPrimitive.Triangles,
        };

        public static MetalCullMode ToMetal(bool enable, Face face)
        {
            if (!enable)
            {
                return MetalCullMode.None;
            }

            return face == Face.Back ? MetalCullMode.Back : MetalCullMode.Front;
        }

        public static MetalWinding ToMetal(FrontFace frontFace) =>
            frontFace == FrontFace.CounterClockwise ? MetalWinding.CounterClockwise : MetalWinding.Clockwise;
    }
}

#endif
