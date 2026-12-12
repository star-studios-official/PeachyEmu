// What this Metal device can do, in the form Ryujinx asks for.

#if RYUJINX

using Ryujinx.Graphics.GAL;
using Ryujinx.Graphics.Shader.Translation;

namespace Ryujinx.Graphics.Metal
{
    internal static class MetalCapabilities
    {
        /// <summary>
        /// The capabilities of an Apple GPU.
        ///
        /// Every value below is a fact about Apple GPUs, not a guess about one
        /// model: no geometry shader, no transform feedback, no quads, and a
        /// reduced float precision only where the guest expects it.
        /// </summary>
        public static Capabilities Query()
        {
            return new Capabilities(
                api: TargetApi.Metal,
                vendorName: "Apple",
                memoryType: SystemMemoryType.UnifiedMemory,
                hasFrontFacingBug: false,
                hasVectorIndexingBug: false,
                needsFragmentOutputSpecialization: false,
                reduceShaderPrecision: true,
                supportsAstcCompression: true,
                supportsBc123Compression: true,
                supportsBc45Compression: true,
                supportsBc67Compression: true,
                supportsEtc2Compression: false,
                supports3DTextureCompression: false,
                supportsBgraFormat: true,
                supportsR4G4Format: false,
                supportsR4G4B4A4Format: false,
                supportsScaledVertexFormats: true,
                supportsSnormBufferTextureFormat: true,
                supportsSparseBuffer: false,
                supports5BitComponentFormat: true,
                supportsBlendEquationAdvanced: false,
                supportsFragmentShaderInterlock: false,
                supportsFragmentShaderOrderingIntel: false,
                supportsGeometryShader: false,
                supportsGeometryShaderPassthrough: false,
                supportsTransformFeedback: false,
                supportsImageLoadFormatted: true,
                supportsLayerVertexTessellation: false,
                supportsMismatchingViewFormat: true,
                supportsCubemapView: true,
                supportsNonConstantTextureOffset: true,
                supportsQuads: false,
                supportsShaderBallot: false,
                supportsTextureShadowLod: true,
                supportsViewportSwizzle: false,
                supportsIndirectParameters: true,
                maximumUniformBuffersPerStage: 31,
                maximumStorageBuffersPerStage: 31,
                maximumTexturesPerStage: 128,
                maximumImagesPerStage: 8,
                maximumComputeSharedMemorySize: 32 * 1024,
                maximumSupportedAnisotropy: 16,
                shaderSubgroupSize: 32,
                storageBufferAlignment: 16);
        }
    }
}

#endif
