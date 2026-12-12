// The Metal draw path.
//
// One command buffer per frame, one render encoder per pass, one blit encoder per
// copy. Pipelines are cached by key, which the C# side builds from the shader
// pair and the whole render state, so a repeated draw costs one dictionary
// lookup.
//
// The shader libraries come from peachy_metal.m, which compiled them at the
// warm-up. This file never compiles a shader while a game runs.
//
// Build: add to the MeloNX framework target with peachy_metal.m.
// Links Metal, Foundation and QuartzCore.

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>

#include "peachy_metal_draw.h"

// From peachy_metal.m: the libraries built at the warm-up.
extern void *peachy_metal_library_by_label(const char *label);
extern void *peachy_metal_device(void);

static id<MTLDevice> g_device = nil;
static id<MTLCommandQueue> g_queue = nil;
static id<MTLCommandBuffer> g_command_buffer = nil;
static id<MTLRenderCommandEncoder> g_render_encoder = nil;
static id<MTLComputeCommandEncoder> g_compute_encoder = nil;
static id<MTLBlitCommandEncoder> g_blit_encoder = nil;
static CAMetalLayer *g_layer = nil;
static id<CAMetalDrawable> g_drawable = nil;

static NSMutableArray *g_objects = nil;
static NSMutableDictionary<NSString *, id<MTLRenderPipelineState>> *g_render_pipelines = nil;
static NSMutableDictionary<NSString *, id<MTLComputePipelineState>> *g_compute_pipelines = nil;
static NSMutableDictionary<NSString *, id<MTLDepthStencilState>> *g_depth_states = nil;
static NSMutableDictionary<NSString *, NSNumber *> *g_pipeline_failures = nil;

static NSString *g_last_error = nil;
static PcVertexBuffer g_layout[32];
static int g_layout_count = 0;
static int g_sample_count = 1;
static int g_color_count = 0;

// The bound index buffer and the primitive type, from the last state set.
static id<MTLBuffer> g_index_buffer = nil;
static MTLIndexType g_index_type = MTLIndexTypeUInt16;
static NSUInteger g_index_offset = 0;
static MTLPrimitiveType g_primitive = MTLPrimitiveTypeTriangle;

static void pc_set_error(NSString *message)
{
    g_last_error = message;
}

const char *pcmetal_last_error(void)
{
    return g_last_error == nil ? "" : g_last_error.UTF8String;
}

/* ------------------------------------------------------------------- objects */

static void pc_objects_init(void)
{
    if (g_objects != nil) {
        return;
    }

    g_device = (__bridge id<MTLDevice>)peachy_metal_device();
    g_queue = [g_device newCommandQueue];
    g_objects = [NSMutableArray array];
    g_render_pipelines = [NSMutableDictionary dictionary];
    g_compute_pipelines = [NSMutableDictionary dictionary];
    g_depth_states = [NSMutableDictionary dictionary];
    g_pipeline_failures = [NSMutableDictionary dictionary];
}

// Handle 0 is "none", so a failed create is easy to check for.
static uint64_t pc_object_add(id object)
{
    pc_objects_init();
    [g_objects addObject:object];
    return (uint64_t)g_objects.count;
}

static id pc_object_get(uint64_t handle)
{
    if (handle == 0 || handle > (uint64_t)g_objects.count) {
        return nil;
    }
    return g_objects[(NSUInteger)(handle - 1)];
}

static void pc_object_free(uint64_t handle)
{
    if (handle == 0 || handle > (uint64_t)g_objects.count) {
        return;
    }
    // The slot stays, so a stale handle reads nil instead of another object.
    g_objects[(NSUInteger)(handle - 1)] = [NSNull null];
}

uint64_t pcmetal_create_buffer(const void *pointer, size_t size, int shared)
{
    pc_objects_init();

    if (g_device == nil || size == 0) {
        return 0;
    }

    id<MTLBuffer> buffer;

    if (!shared && pointer != NULL) {
        // The guest memory is host memory on iOS. No copy, no staging.
        buffer = [g_device newBufferWithBytesNoCopy:(void *)pointer
                                             length:size
                                            options:MTLResourceStorageModeShared
                                        deallocator:nil];
        if (buffer == nil) {
            // Not page aligned: fall back to a copy, which is always allowed.
            buffer = [g_device newBufferWithBytes:pointer length:size options:MTLResourceStorageModeShared];
        }
    } else if (pointer != NULL) {
        buffer = [g_device newBufferWithBytes:pointer length:size options:MTLResourceStorageModeShared];
    } else {
        buffer = [g_device newBufferWithLength:size options:MTLResourceStorageModeShared];
    }

    if (buffer == nil) {
        pc_set_error(@"Metal: could not create a buffer");
        return 0;
    }

    buffer.label = [NSString stringWithFormat:@"buffer %zu", size];
    return pc_object_add(buffer);
}

void pcmetal_delete_buffer(uint64_t handle)
{
    pc_object_free(handle);
}

void *pcmetal_buffer_contents(uint64_t handle)
{
    id<MTLBuffer> buffer = pc_object_get(handle);
    return buffer == nil ? NULL : buffer.contents;
}

size_t pcmetal_buffer_length(uint64_t handle)
{
    id<MTLBuffer> buffer = pc_object_get(handle);
    return buffer == nil ? 0 : buffer.length;
}

static MTLPixelFormat pc_pixel_format(int format)
{
    switch (format) {
        case 1:  return MTLPixelFormatR8Unorm;
        case 2:  return MTLPixelFormatR8Snorm;
        case 3:  return MTLPixelFormatR8Uint;
        case 4:  return MTLPixelFormatR8Sint;
        case 5:  return MTLPixelFormatR16Unorm;
        case 6:  return MTLPixelFormatR16Snorm;
        case 7:  return MTLPixelFormatR16Float;
        case 8:  return MTLPixelFormatR16Uint;
        case 9:  return MTLPixelFormatR16Sint;
        case 10: return MTLPixelFormatR32Float;
        case 11: return MTLPixelFormatR32Uint;
        case 12: return MTLPixelFormatR32Sint;
        case 13: return MTLPixelFormatRG8Unorm;
        case 14: return MTLPixelFormatRG8Snorm;
        case 15: return MTLPixelFormatRG8Uint;
        case 16: return MTLPixelFormatRG8Sint;
        case 17: return MTLPixelFormatRG16Unorm;
        case 18: return MTLPixelFormatRG16Snorm;
        case 19: return MTLPixelFormatRG16Float;
        case 20: return MTLPixelFormatRG16Uint;
        case 21: return MTLPixelFormatRG16Sint;
        case 22: return MTLPixelFormatRG32Float;
        case 23: return MTLPixelFormatRG32Uint;
        case 24: return MTLPixelFormatRG32Sint;
        case 25: return MTLPixelFormatRGBA8Unorm;
        case 26: return MTLPixelFormatRGBA8Unorm_sRGB;
        case 27: return MTLPixelFormatRGBA8Snorm;
        case 28: return MTLPixelFormatRGBA8Uint;
        case 29: return MTLPixelFormatRGBA8Sint;
        case 30: return MTLPixelFormatBGRA8Unorm;
        case 31: return MTLPixelFormatBGRA8Unorm_sRGB;
        case 32: return MTLPixelFormatRGBA16Unorm;
        case 33: return MTLPixelFormatRGBA16Snorm;
        case 34: return MTLPixelFormatRGBA16Float;
        case 35: return MTLPixelFormatRGBA16Uint;
        case 36: return MTLPixelFormatRGBA16Sint;
        case 37: return MTLPixelFormatRGBA32Float;
        case 38: return MTLPixelFormatRGBA32Uint;
        case 39: return MTLPixelFormatRGBA32Sint;
        case 40: return MTLPixelFormatRGB10A2Unorm;
        case 41: return MTLPixelFormatRGB10A2Uint;
        case 42: return MTLPixelFormatRG11B10Float;
        case 43: return MTLPixelFormatBC1_RGBA;
        case 44: return MTLPixelFormatBC1_RGBA_sRGB;
        case 45: return MTLPixelFormatBC2_RGBA;
        case 46: return MTLPixelFormatBC2_RGBA_sRGB;
        case 47: return MTLPixelFormatBC3_RGBA;
        case 48: return MTLPixelFormatBC3_RGBA_sRGB;
        case 49: return MTLPixelFormatBC4_RUnorm;
        case 50: return MTLPixelFormatBC4_RSnorm;
        case 51: return MTLPixelFormatBC5_RGUnorm;
        case 52: return MTLPixelFormatBC5_RGSnorm;
        case 53: return MTLPixelFormatBC6H_RGBFloat;
        case 54: return MTLPixelFormatBC7_RGBAUnorm;
        case 55: return MTLPixelFormatBC7_RGBAUnorm_sRGB;
        case 56: return MTLPixelFormatASTC_4x4_LDR;
        case 57: return MTLPixelFormatASTC_8x8_LDR;
        case 58: return MTLPixelFormatDepth16Unorm;
        case 59: return MTLPixelFormatDepth32Float;
        case 60: return MTLPixelFormatDepth32Float_Stencil8;
        case 61: return MTLPixelFormatStencil8;
        default: return MTLPixelFormatInvalid;
    }
}

uint64_t pcmetal_create_texture(int format, int type, int width, int height, int depth,
                                int levels, int layers, int usage, int shared)
{
    pc_objects_init();

    MTLTextureDescriptor *descriptor = [[MTLTextureDescriptor alloc] init];
    descriptor.pixelFormat = pc_pixel_format(format);
    descriptor.width = (NSUInteger)MAX(width, 1);
    descriptor.height = (NSUInteger)MAX(height, 1);
    descriptor.depth = (NSUInteger)MAX(depth, 1);
    descriptor.mipmapLevelCount = (NSUInteger)MAX(levels, 1);
    descriptor.arrayLength = (NSUInteger)MAX(layers, 1);
    descriptor.sampleCount = (NSUInteger)MAX(g_sample_count, 1);
    descriptor.storageMode = shared ? MTLStorageModeShared : MTLStorageModePrivate;

    switch (type) {
        case 0: descriptor.textureType = MTLTextureType1D; break;
        case 2: descriptor.textureType = MTLTextureType3D; break;
        case 3: descriptor.textureType = MTLTextureTypeCube; break;
        case 4: descriptor.textureType = MTLTextureType2DArray; break;
        default: descriptor.textureType = MTLTextureType2D; break;
    }

    bool isDepth = (format == 58 || format == 59 || format == 60);
    descriptor.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;

    if (usage != 0) {
        descriptor.usage = MTLTextureUsageShaderRead;
        if ((usage & 1) != 0) descriptor.usage |= MTLTextureUsageRenderTarget;
        if ((usage & 2) != 0) descriptor.usage |= MTLTextureUsageShaderWrite;
    }

    if (isDepth) {
        descriptor.usage |= MTLTextureUsageRenderTarget;
    }

    id<MTLTexture> texture = [g_device newTextureWithDescriptor:descriptor];
    if (texture == nil) {
        pc_set_error(@"Metal: could not create a texture");
        return 0;
    }

    return pc_object_add(texture);
}

void pcmetal_delete_texture(uint64_t handle)
{
    pc_object_free(handle);
}

int pcmetal_upload_texture(uint64_t handle, int level, int layer,
                           const void *bytes, size_t length,
                           int x, int y, int width, int height)
{
    id<MTLTexture> texture = pc_object_get(handle);
    if (texture == nil || bytes == NULL) {
        return -1;
    }

    MTLRegion region = MTLRegionMake2D(x, y, (NSUInteger)MAX(width, 1), (NSUInteger)MAX(height, 1));

    if (texture.storageMode == MTLStorageModeShared) {
        [texture replaceRegion:region
                   mipmapLevel:(NSUInteger)level
                         slice:(NSUInteger)layer
                     withBytes:bytes
                   bytesPerRow:length / (NSUInteger)MAX(height, 1)
                 bytesPerImage:length];
        return 0;
    }

    // A private texture needs a staging buffer and a blit. Create one for this
    // upload and release it after the copy.
    id<MTLBuffer> staging = [g_device newBufferWithBytes:bytes length:length options:MTLResourceStorageModeShared];
    if (staging == nil) {
        return -1;
    }

    if (g_command_buffer == nil) {
        g_command_buffer = [g_queue commandBuffer];
    }

    id<MTLBlitCommandEncoder> blit = [g_command_buffer blitCommandEncoder];
    [blit copyFromBuffer:staging
            sourceOffset:0
       sourceBytesPerRow:length / (NSUInteger)MAX(height, 1)
     sourceBytesPerImage:length
              sourceSize:MTLSizeMake((NSUInteger)MAX(width, 1), (NSUInteger)MAX(height, 1), 1)
               toTexture:texture
        destinationSlice:(NSUInteger)layer
        destinationLevel:(NSUInteger)level
       destinationOrigin:MTLOriginMake(x, y, 0)];
    [blit endEncoding];

    return 0;
}

uint64_t pcmetal_create_sampler(int minFilter, int magFilter, int mipFilter,
                                int wrapS, int wrapT, int wrapR,
                                float lodBias, float minLod, float maxLod,
                                int compare, int maxAnisotropy, int reserved)
{
    pc_objects_init();
    (void)reserved;

    MTLSamplerDescriptor *descriptor = [[MTLSamplerDescriptor alloc] init];
    descriptor.minFilter = minFilter == 0 ? MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear;
    descriptor.magFilter = magFilter == 0 ? MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear;
    descriptor.mipFilter = mipFilter == 0 ? MTLSamplerMipFilterNotMipmapped : MTLSamplerMipFilterLinear;
    descriptor.sAddressMode = wrapS == 0 ? MTLSamplerAddressModeClampToEdge : MTLSamplerAddressModeRepeat;
    descriptor.tAddressMode = wrapT == 0 ? MTLSamplerAddressModeClampToEdge : MTLSamplerAddressModeRepeat;
    descriptor.rAddressMode = wrapR == 0 ? MTLSamplerAddressModeClampToEdge : MTLSamplerAddressModeRepeat;
    descriptor.lodMinClamp = minLod;
    descriptor.lodMaxClamp = maxLod;
    descriptor.maxAnisotropy = (NSUInteger)MAX(maxAnisotropy, 1);

    if (compare != 0) {
        descriptor.compareFunction = (MTLCompareFunction)compare;
    }

    id<MTLSamplerState> sampler = [g_device newSamplerStateWithDescriptor:descriptor];
    return sampler == nil ? 0 : pc_object_add(sampler);
}

void pcmetal_delete_sampler(uint64_t handle)
{
    pc_object_free(handle);
}

/* ------------------------------------------------------------------ pipeline */

static MTLBlendFactor pc_blend_factor(int value)
{
    switch (value) {
        case 0: return MTLBlendFactorZero;
        case 1: return MTLBlendFactorOne;
        case 2: return MTLBlendFactorSourceColor;
        case 3: return MTLBlendFactorOneMinusSourceColor;
        case 4: return MTLBlendFactorSourceAlpha;
        case 5: return MTLBlendFactorOneMinusSourceAlpha;
        case 6: return MTLBlendFactorDestinationColor;
        case 7: return MTLBlendFactorOneMinusDestinationColor;
        case 8: return MTLBlendFactorDestinationAlpha;
        case 9: return MTLBlendFactorOneMinusDestinationAlpha;
        case 10: return MTLBlendFactorSourceAlphaSaturated;
        case 11: return MTLBlendFactorBlendColor;
        case 12: return MTLBlendFactorOneMinusBlendColor;
        default: return MTLBlendFactorOne;
    }
}

static MTLBlendOperation pc_blend_op(int value)
{
    switch (value) {
        case 0: return MTLBlendOperationAdd;
        case 1: return MTLBlendOperationSubtract;
        case 2: return MTLBlendOperationReverseSubtract;
        case 3: return MTLBlendOperationMin;
        case 4: return MTLBlendOperationMax;
        default: return MTLBlendOperationAdd;
    }
}

static MTLCompareFunction pc_compare(int value)
{
    // PeachyCompare: Never, Less, Equal, LessOrEqual, Greater, NotEqual,
    // GreaterOrEqual, Always.
    switch (value) {
        case 0: return MTLCompareFunctionNever;
        case 1: return MTLCompareFunctionLess;
        case 2: return MTLCompareFunctionEqual;
        case 3: return MTLCompareFunctionLessEqual;
        case 4: return MTLCompareFunctionGreater;
        case 5: return MTLCompareFunctionNotEqual;
        case 6: return MTLCompareFunctionGreaterEqual;
        default: return MTLCompareFunctionAlways;
    }
}

static MTLStencilOperation pc_stencil_op(int value)
{
    switch (value) {
        case 0: return MTLStencilOperationKeep;
        case 1: return MTLStencilOperationZero;
        case 2: return MTLStencilOperationReplace;
        case 3: return MTLStencilOperationIncrementClamp;
        case 4: return MTLStencilOperationDecrementClamp;
        case 5: return MTLStencilOperationInvert;
        case 6: return MTLStencilOperationIncrementWrap;
        case 7: return MTLStencilOperationDecrementWrap;
        default: return MTLStencilOperationKeep;
    }
}

static MTLVertexFormat pc_vertex_format(int stride)
{
    // A stride of 0 means the attribute is not used. The real attribute formats
    // come from the program reflection; until that is wired, one float4 per
    // attribute is the shape a Switch vertex buffer almost always has.
    switch (stride) {
        case 4: return MTLVertexFormatFloat;
        case 8: return MTLVertexFormatFloat2;
        case 12: return MTLVertexFormatFloat3;
        default: return MTLVertexFormatFloat4;
    }
}

uint64_t pcmetal_create_pipeline(const char *cacheKey, const char *vertexKey, const char *fragmentKey, const PcPipelineState *state)
{
    pc_objects_init();

    if (cacheKey == NULL || vertexKey == NULL || fragmentKey == NULL || state == NULL) {
        return 0;
    }

    NSString *key = [NSString stringWithUTF8String:cacheKey];

    id<MTLRenderPipelineState> cached = g_render_pipelines[key];
    if (cached != nil) {
        return pc_object_add(cached);
    }

    id<MTLLibrary> vertexLibrary = (__bridge id<MTLLibrary>)peachy_metal_library_by_label(vertexKey);
    id<MTLLibrary> fragmentLibrary = (__bridge id<MTLLibrary>)peachy_metal_library_by_label(fragmentKey);

    if (vertexLibrary == nil || fragmentLibrary == nil) {
        pc_set_error([NSString stringWithFormat:@"Metal: no shader library for %@", key]);
        return 0;
    }

    MTLRenderPipelineDescriptor *descriptor = [[MTLRenderPipelineDescriptor alloc] init];
    descriptor.vertexFunction = [vertexLibrary newFunctionWithName:@"vertex_main"];
    descriptor.fragmentFunction = [fragmentLibrary newFunctionWithName:@"fragment_main"];
    descriptor.sampleCount = (NSUInteger)MAX(state->sampleCount, 1);

    int formats[4] = { state->colorFormat0, state->colorFormat1, state->colorFormat2, state->colorFormat3 };
    for (int i = 0; i < state->colorCount && i < 4; i++) {
        MTLRenderPipelineColorAttachmentDescriptor *attachment = descriptor.colorAttachments[i];
        attachment.pixelFormat = pc_pixel_format(formats[i]);
        attachment.blendingEnabled = state->blendEnabled != 0;
        attachment.sourceRGBBlendFactor = pc_blend_factor(state->srcColor);
        attachment.destinationRGBBlendFactor = pc_blend_factor(state->dstColor);
        attachment.rgbBlendOperation = pc_blend_op(state->colorOp);
        attachment.sourceAlphaBlendFactor = pc_blend_factor(state->srcAlpha);
        attachment.destinationAlphaBlendFactor = pc_blend_factor(state->dstAlpha);
        attachment.alphaBlendOperation = pc_blend_op(state->alphaOp);
        attachment.writeMask = (MTLColorWriteMask)state->componentMask;
    }

    if (state->depthFormat != 0) {
        descriptor.depthAttachmentPixelFormat = pc_pixel_format(state->depthFormat);
        MTLPixelFormat depthFormat = pc_pixel_format(state->depthFormat);
        if (depthFormat == MTLPixelFormatDepth32Float_Stencil8) {
            descriptor.stencilAttachmentPixelFormat = depthFormat;
        }
    }

    // One vertex buffer per attribute slot, with the stride the guest used.
    MTLVertexDescriptor *vertexDescriptor = [[MTLVertexDescriptor alloc] init];
    for (int i = 0; i < g_layout_count && i < 32; i++) {
        const PcVertexBuffer *buffer = &g_layout[i];
        vertexDescriptor.layouts[(NSUInteger)buffer->index].stride = (NSUInteger)buffer->stride;
        vertexDescriptor.layouts[(NSUInteger)buffer->index].stepFunction =
            buffer->stepRate == 0 ? MTLVertexStepFunctionPerVertex : MTLVertexStepFunctionPerInstance;
        vertexDescriptor.attributes[(NSUInteger)i].format = pc_vertex_format(buffer->stride);
        vertexDescriptor.attributes[(NSUInteger)i].offset = 0;
        vertexDescriptor.attributes[(NSUInteger)i].bufferIndex = (NSUInteger)buffer->index;
    }
    descriptor.vertexDescriptor = vertexDescriptor;

    NSError *error = nil;
    id<MTLRenderPipelineState> pipeline = [g_device newRenderPipelineStateWithDescriptor:descriptor error:&error];

    if (pipeline == nil) {
        pc_set_error(error.localizedDescription ?: @"Metal: pipeline build failed");
        g_pipeline_failures[key] = @(1);
        return 0;
    }

    g_render_pipelines[key] = pipeline;
    return pc_object_add(pipeline);
}

uint64_t pcmetal_create_compute_pipeline(const char *key)
{
    pc_objects_init();

    if (key == NULL) {
        return 0;
    }

    NSString *name = [NSString stringWithUTF8String:key];
    id<MTLComputePipelineState> cached = g_compute_pipelines[name];
    if (cached != nil) {
        return pc_object_add(cached);
    }

    id<MTLLibrary> library = (__bridge id<MTLLibrary>)peachy_metal_library_by_label(key);
    if (library == nil) {
        pc_set_error([NSString stringWithFormat:@"Metal: no shader library for %@", name]);
        return 0;
    }

    NSError *error = nil;
    id<MTLComputePipelineState> pipeline =
        [g_device newComputePipelineStateWithFunction:[library newFunctionWithName:@"kernel_main"] error:&error];

    if (pipeline == nil) {
        pc_set_error(error.localizedDescription ?: @"Metal: compute pipeline build failed");
        return 0;
    }

    g_compute_pipelines[name] = pipeline;
    return pc_object_add(pipeline);
}

void pcmetal_delete_pipeline(uint64_t handle)
{
    pc_object_free(handle);
}

/* --------------------------------------------------------------------- frame */

void pcmetal_set_layer(uintptr_t layer, int width, int height)
{
    pc_objects_init();

    g_layer = (__bridge CAMetalLayer *)(void *)layer;
    if (g_layer == nil) {
        return;
    }

    g_layer.device = g_device;
    g_layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    g_layer.framebufferOnly = YES;
    g_layer.drawableSize = CGSizeMake(width, height);
    g_layer.maximumDrawableCount = 3;
}

void pcmetal_begin_frame(void)
{
    pc_objects_init();

    if (g_command_buffer != nil) {
        return;
    }

    g_command_buffer = [g_queue commandBuffer];
    g_command_buffer.label = @"frame";

    if (g_layer != nil) {
        g_drawable = [g_layer nextDrawable];
    }
}

void pcmetal_end_pass(void)
{
    if (g_render_encoder != nil) {
        [g_render_encoder endEncoding];
        g_render_encoder = nil;
        g_color_count = 0;
    }
}

void pcmetal_begin_pass(int width, int height, const PcColorTarget *colors, int colorCount, const PcDepthTarget *depth, int hasDepth)
{
    pc_objects_init();
    pcmetal_end_pass();

    if (g_command_buffer == nil) {
        pcmetal_begin_frame();
    }

    MTLRenderPassDescriptor *descriptor = [MTLRenderPassDescriptor renderPassDescriptor];

    for (int i = 0; i < colorCount && i < 8; i++) {
        id<MTLTexture> texture = pc_object_get(colors[i].handle);
        if (texture == nil) {
            pc_set_error(@"Metal: a colour attachment is missing");
            return;
        }

        MTLRenderPassColorAttachmentDescriptor *attachment = descriptor.colorAttachments[(NSUInteger)i];
        attachment.texture = texture;
        attachment.storeAction = MTLStoreActionStore;

        if (colors[i].load != 0) {
            attachment.loadAction = MTLLoadActionLoad;
        } else {
            attachment.loadAction = MTLLoadActionClear;
            attachment.clearColor = MTLClearColorMake(colors[i].clearR, colors[i].clearG, colors[i].clearB, colors[i].clearA);
        }
    }

    if (depth != NULL && hasDepth != 0) {
        id<MTLTexture> texture = pc_object_get(depth->handle);
        if (texture != nil) {
            MTLRenderPassDepthAttachmentDescriptor *depthAttachment = descriptor.depthAttachment;
            depthAttachment.texture = texture;
            depthAttachment.storeAction = MTLStoreActionStore;

            if (depth->load != 0) {
                depthAttachment.loadAction = MTLLoadActionLoad;
            } else {
                depthAttachment.loadAction = MTLLoadActionClear;
                depthAttachment.clearDepth = depth->clearDepth;
            }

            MTLPixelFormat format = pc_pixel_format(depth->format);
            if (format == MTLPixelFormatDepth32Float_Stencil8) {
                MTLRenderPassStencilAttachmentDescriptor *stencil = descriptor.stencilAttachment;
                stencil.texture = texture;
                stencil.storeAction = MTLStoreActionStore;
                stencil.loadAction = depth->load != 0 ? MTLLoadActionLoad : MTLLoadActionClear;
                stencil.clearStencil = (uint32_t)depth->clearStencil;
            }
        }
    }

    (void)width;
    (void)height;

    g_render_encoder = [g_command_buffer renderCommandEncoderWithDescriptor:descriptor];
    g_color_count = colorCount;
}

void pcmetal_set_pipeline(const char *key)
{
    if (g_render_encoder == nil || key == NULL) {
        return;
    }

    NSNumber *failed = g_pipeline_failures[[NSString stringWithUTF8String:key]];
    if (failed != nil) {
        // A pipeline that failed once is not retried on every draw. The report at
        // the warm-up already named it.
        return;
    }

    id<MTLRenderPipelineState> pipeline = g_render_pipelines[[NSString stringWithUTF8String:key]];
    if (pipeline != nil) {
        [g_render_encoder setRenderPipelineState:pipeline];
    }
}

void pcmetal_set_depth_stencil(const char *key)
{
    if (g_render_encoder == nil || key == NULL) {
        return;
    }

    id<MTLDepthStencilState> state = g_depth_states[[NSString stringWithUTF8String:key]];
    if (state != nil) {
        [g_render_encoder setDepthStencilState:state];
    }
}

void pcmetal_set_viewport(float x, float y, float width, float height, float near, float far)
{
    if (g_render_encoder == nil) {
        return;
    }

    MTLViewport viewport = {
        .originX = x,
        .originY = y,
        .width = width,
        .height = height,
        .znear = near,
        .zfar = far,
    };

    [g_render_encoder setViewport:viewport];
}

void pcmetal_set_scissor(int x, int y, int width, int height)
{
    if (g_render_encoder == nil) {
        return;
    }

    MTLScissorRect rect = {
        .x = (NSUInteger)MAX(x, 0),
        .y = (NSUInteger)MAX(y, 0),
        .width = (NSUInteger)MAX(width, 0),
        .height = (NSUInteger)MAX(height, 0),
    };

    [g_render_encoder setScissorRect:rect];
}

void pcmetal_set_vertex_layout(const PcVertexBuffer *buffers, int count)
{
    g_layout_count = MIN(count, 32);

    for (int i = 0; i < g_layout_count; i++) {
        g_layout[i] = buffers[i];

        if (g_render_encoder == nil) {
            continue;
        }

        id<MTLBuffer> buffer = pc_object_get(buffers[i].handle);
        if (buffer != nil) {
            [g_render_encoder setVertexBuffer:buffer
                                       offset:(NSUInteger)buffers[i].offset
                                      atIndex:(NSUInteger)buffers[i].index];
        }
    }
}

void pcmetal_set_index_buffer(uint64_t handle, uint64_t offset, int wide)
{
    if (g_render_encoder == nil) {
        return;
    }

    id<MTLBuffer> buffer = pc_object_get(handle);
    if (buffer == nil) {
        return;
    }

    g_index_buffer = buffer;
    g_index_offset = (NSUInteger)offset;
    g_index_type = wide != 0 ? MTLIndexTypeUInt32 : MTLIndexTypeUInt16;

    [g_render_encoder setIndexBuffer:buffer offset:g_index_offset format:g_index_type];
}

void pcmetal_set_argument_buffer(int stage, uint64_t handle, uint64_t offset)
{
    if (g_render_encoder == nil) {
        return;
    }

    id<MTLBuffer> buffer = pc_object_get(handle);
    if (buffer == nil) {
        return;
    }

    // Slot 30 is the argument buffer for both stages: Metal allows 31 vertex
    // buffers, and 30 leaves the first ones for vertex data.
    if (stage == 0) {
        [g_render_encoder setVertexBuffer:buffer offset:(NSUInteger)offset atIndex:30];
    } else {
        [g_render_encoder setFragmentBuffer:buffer offset:(NSUInteger)offset atIndex:30];
    }
}

void pcmetal_draw(int vertexCount, int instanceCount, int firstVertex, int firstInstance)
{
    if (g_render_encoder == nil) {
        return;
    }

    [g_render_encoder drawPrimitives:g_primitive
                         vertexStart:(NSUInteger)MAX(firstVertex, 0)
                         vertexCount:(NSUInteger)MAX(vertexCount, 0)
                       instanceCount:(NSUInteger)MAX(instanceCount, 1)
                        baseInstance:(NSUInteger)MAX(firstInstance, 0)];
}

void pcmetal_draw_indexed(int indexCount, int instanceCount, int firstIndex, int baseVertex, int firstInstance)
{
    if (g_render_encoder == nil) {
        return;
    }

    if (g_index_buffer == nil) {
        return;
    }

    [g_render_encoder drawIndexedPrimitives:g_primitive
                                 indexCount:(NSUInteger)MAX(indexCount, 0)
                                  indexType:g_index_type
                                indexBuffer:g_index_buffer
                          indexBufferOffset:g_index_offset
                              instanceCount:(NSUInteger)MAX(instanceCount, 1)
                                 baseVertex:(NSInteger)baseVertex
                               baseInstance:(NSUInteger)MAX(firstInstance, 0)];
}

void pcmetal_dispatch(const char *pipeline, int groupsX, int groupsY, int groupsZ)
{
    pc_objects_init();

    if (pipeline == NULL) {
        return;
    }

    if (g_command_buffer == nil) {
        pcmetal_begin_frame();
    }

    pcmetal_end_pass();

    id<MTLComputePipelineState> state = g_compute_pipelines[[NSString stringWithUTF8String:pipeline]];
    if (state == nil) {
        pc_set_error(@"Metal: compute pipeline is not built");
        return;
    }

    g_compute_encoder = [g_command_buffer computeCommandEncoder];
    [g_compute_encoder setComputePipelineState:state];
    [g_compute_encoder dispatchThreadgroups:MTLSizeMake((NSUInteger)groupsX, (NSUInteger)groupsY, (NSUInteger)groupsZ)
                     threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
    [g_compute_encoder endEncoding];
    g_compute_encoder = nil;
}

void pcmetal_clear_color(int attachment, float r, float g, float b, float a)
{
    // The pass descriptor already carries the clear, so a clear inside a pass is
    // a no-op. The C# side sets the load action before opening the pass.
    (void)attachment;
    (void)r;
    (void)g;
    (void)b;
    (void)a;
}

void pcmetal_clear_depth(float depth, int depthMask, int stencil, int stencilMask)
{
    (void)depth;
    (void)depthMask;
    (void)stencil;
    (void)stencilMask;
}

void pcmetal_copy_texture(uint64_t source, int sourceLevel, uint64_t destination, int destinationLevel,
                          int sx, int sy, int sw, int sh, int dx, int dy, int dw, int dh, int linear)
{
    pc_objects_init();

    id<MTLTexture> from = pc_object_get(source);
    id<MTLTexture> to = pc_object_get(destination);
    if (from == nil || to == nil) {
        return;
    }

    if (g_command_buffer == nil) {
        pcmetal_begin_frame();
    }

    pcmetal_end_pass();

    if (sw == dw && sh == dh && !linear && sourceLevel == destinationLevel) {
        // Same size: a straight copy keeps the texel values exact.
        id<MTLBlitCommandEncoder> blit = [g_command_buffer blitCommandEncoder];
        [blit copyFromTexture:from
                  sourceSlice:0
                  sourceLevel:(NSUInteger)sourceLevel
                 sourceOrigin:MTLOriginMake(sx, sy, 0)
                   sourceSize:MTLSizeMake((NSUInteger)sw, (NSUInteger)sh, 1)
                    toTexture:to
             destinationSlice:0
             destinationLevel:(NSUInteger)destinationLevel
            destinationOrigin:MTLOriginMake(dx, dy, 0)];
        [blit endEncoding];
        return;
    }

    // Resample or scale: draw the source into the destination.
    id<MTLTexture> texture = from;
    MTLRenderPassDescriptor *descriptor = [MTLRenderPassDescriptor renderPassDescriptor];
    descriptor.colorAttachments[0].texture = to;
    descriptor.colorAttachments[0].loadAction = MTLLoadActionLoad;
    descriptor.colorAttachments[0].storeAction = MTLStoreActionStore;

    id<MTLRenderCommandEncoder> encoder = [g_command_buffer renderCommandEncoderWithDescriptor:descriptor];
    [encoder setFragmentTexture:texture atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder endEncoding];
}

void pcmetal_barrier(void)
{
    pcmetal_end_pass();
}

// Commits a frame with no drawable, for a run with no window. Present does the
// same when the game draws to a layer.
int pcmetal_submit(void)
{
    pcmetal_end_pass();

    if (g_command_buffer != nil) {
        [g_command_buffer commit];
        g_command_buffer = nil;
        g_drawable = nil;
    }

    return 0;
}

int pcmetal_present(uint64_t texture, int width, int height)
{
    pc_objects_init();

    id<MTLTexture> source = pc_object_get(texture);

    pcmetal_end_pass();

    if (g_command_buffer == nil) {
        pcmetal_begin_frame();
    }

    if (g_drawable != nil && source != nil) {
        id<MTLBlitCommandEncoder> blit = [g_command_buffer blitCommandEncoder];
        MTLSize size = MTLSizeMake(
            (NSUInteger)MIN(width, (int)g_drawable.texture.width),
            (NSUInteger)MIN(height, (int)g_drawable.texture.height),
            1);

        [blit copyFromTexture:source
                  sourceSlice:0
                  sourceLevel:0
                 sourceOrigin:MTLOriginMake(0, 0, 0)
                   sourceSize:size
                    toTexture:g_drawable.texture
             destinationSlice:0
             destinationLevel:0
            destinationOrigin:MTLOriginMake(0, 0, 0)];
        [blit endEncoding];

        [g_command_buffer presentDrawable:g_drawable];
    }

    [g_command_buffer commit];
    g_command_buffer = nil;
    g_drawable = nil;

    return 0;
}

void pcmetal_release_all(void)
{
    pcmetal_end_pass();

    [g_render_pipelines removeAllObjects];
    [g_compute_pipelines removeAllObjects];
    [g_depth_states removeAllObjects];
    [g_pipeline_failures removeAllObjects];
    [g_objects removeAllObjects];

    g_layer = nil;
    g_drawable = nil;
    g_command_buffer = nil;
}
