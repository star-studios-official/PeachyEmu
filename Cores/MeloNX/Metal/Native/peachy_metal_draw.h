/* The Metal draw API that Ryujinx.Graphics.Metal calls.
 *
 * Every Metal object lives in a table inside peachy_metal_draw.m and C# carries a
 * 64-bit handle. That keeps C# free of Objective-C, and keeps the Metal code in
 * one file that can be read on its own.
 *
 * All sizes are bytes, all offsets are bytes, all coordinates are pixels with the
 * origin at the top left, the same as Ryujinx and the same as Metal.
 */

#ifndef PEACHY_METAL_DRAW_H
#define PEACHY_METAL_DRAW_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ---------------------------------------------------------------- structures */

typedef struct {
    uint64_t handle;
    int32_t  format;       /* PeachyPixelFormat */
    int32_t  load;         /* 0 = clear, 1 = load */
    float    clearR, clearG, clearB, clearA;
} PcColorTarget;

typedef struct {
    uint64_t handle;
    int32_t  format;
    int32_t  load;
    float    clearDepth;
    int32_t  clearStencil;
    int32_t  reserved;
} PcDepthTarget;

typedef struct {
    int32_t  index;
    int32_t  reserved;
    uint64_t handle;
    uint64_t offset;
    int32_t  stride;
    int32_t  stepRate;     /* 0 = per vertex, 1 = per instance */
} PcVertexBuffer;

typedef struct {
    int32_t  blendEnabled;
    int32_t  srcColor, dstColor, colorOp;
    int32_t  srcAlpha, dstAlpha, alphaOp;
    uint32_t componentMask;
    int32_t  depthTest, depthWrite, depthCompare;
    int32_t  stencilEnabled;
    int32_t  frontFail, frontDepthFail, frontPass, frontCompare;
    int32_t  backFail, backDepthFail, backPass, backCompare;
    int32_t  cullMode, winding, primitive;
    int32_t  colorFormat0, colorFormat1, colorFormat2, colorFormat3;
    int32_t  colorCount;
    int32_t  depthFormat;
    int32_t  sampleCount;
} PcPipelineState;

/* ------------------------------------------------------------------- a frame */

void pcmetal_set_layer(uintptr_t layer, int width, int height);
void pcmetal_begin_frame(void);
int  pcmetal_submit(void);          /* 0 on success, non-zero when the GPU refused */

void pcmetal_begin_pass(int width, int height, const PcColorTarget *colors, int colorCount, const PcDepthTarget *depth, int hasDepth);
void pcmetal_end_pass(void);

void pcmetal_set_pipeline(const char *key);
void pcmetal_set_depth_stencil(const char *key);
void pcmetal_set_viewport(float x, float y, float width, float height, float near, float far);
void pcmetal_set_scissor(int x, int y, int width, int height);
void pcmetal_set_vertex_layout(const PcVertexBuffer *buffers, int count);
void pcmetal_set_index_buffer(uint64_t handle, uint64_t offset, int wide);
void pcmetal_set_argument_buffer(int stage, uint64_t handle, uint64_t offset);

void pcmetal_draw(int vertexCount, int instanceCount, int firstVertex, int firstInstance);
void pcmetal_draw_indexed(int indexCount, int instanceCount, int firstIndex, int baseVertex, int firstInstance);
void pcmetal_dispatch(const char *pipeline, int groupsX, int groupsY, int groupsZ);

void pcmetal_clear_color(int attachment, float r, float g, float b, float a);
void pcmetal_clear_depth(float depth, int depthMask, int stencil, int stencilMask);

void pcmetal_copy_texture(uint64_t source, int sourceLevel, uint64_t destination, int destinationLevel,
                          int sx, int sy, int sw, int sh, int dx, int dy, int dw, int dh, int linear);
void pcmetal_barrier(void);
int  pcmetal_present(uint64_t texture, int width, int height);

/* ------------------------------------------------------------------- objects */

uint64_t pcmetal_create_buffer(const void *pointer, size_t size, int shared);
void     pcmetal_delete_buffer(uint64_t handle);
void    *pcmetal_buffer_contents(uint64_t handle);
size_t   pcmetal_buffer_length(uint64_t handle);

/* format: PeachyPixelFormat. type: 0 = 1D, 1 = 2D, 2 = 3D, 3 = cube, 4 = array. */
uint64_t pcmetal_create_texture(int format, int type, int width, int height, int depth,
                                int levels, int layers, int usage, int shared);
void     pcmetal_delete_texture(uint64_t handle);
int      pcmetal_upload_texture(uint64_t handle, int level, int layer,
                                const void *bytes, size_t length,
                                int x, int y, int width, int height);

uint64_t pcmetal_create_sampler(int minFilter, int magFilter, int mipFilter,
                                int wrapS, int wrapT, int wrapR,
                                float lodBias, float minLod, float maxLod,
                                int compare, int maxAnisotropy, int reserved);
void     pcmetal_delete_sampler(uint64_t handle);

/* Creates a render pipeline from two shader keys and a state. Returns 0 when the
 * state cannot be built; the reason is in pcmetal_last_error.
 *
 * cacheKey is the name the pipeline builder made from the pair and the whole
 * state. psmetal_set_pipeline looks the pipeline up by that same name, so the
 * second draw of an effect costs one dictionary lookup. */
uint64_t pcmetal_create_pipeline(const char *cacheKey, const char *vertexKey, const char *fragmentKey, const PcPipelineState *state);
uint64_t pcmetal_create_compute_pipeline(const char *key);
void     pcmetal_delete_pipeline(uint64_t handle);

/* A pipeline state is cached by its own hash, so the second draw of an effect
 * costs one lookup. */
const char *pcmetal_last_error(void);
void        pcmetal_release_all(void);

#ifdef __cplusplus
}
#endif

#endif /* PEACHY_METAL_DRAW_H */
