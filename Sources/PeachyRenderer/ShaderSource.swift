/// Metal Shading Language source, compiled at run time with
/// `MTLDevice.makeLibrary(source:options:)`.
///
/// It lives in a string rather than a `.metal` file because xtool builds with
/// SwiftPM, which has no Metal compiler. Run-time compilation of this small
/// library takes a few milliseconds, once.
enum ShaderSource {
    static let vertexFunction = "peachy_vertex"
    static let solidFragmentFunction = "peachy_fragment_solid"
    static let texturedFragmentFunction = "peachy_fragment_textured"

    static let metal = """
    #include <metal_stdlib>
    using namespace metal;

    struct PeachyVertexOut {
        float4 position [[position]];
        float2 uv;
    };

    // One triangle that covers the screen, for the frame blit.
    vertex PeachyVertexOut peachy_vertex(uint vertexID [[vertex_id]]) {
        const float2 positions[3] = {
            float2(-1.0, -3.0),
            float2( 3.0,  1.0),
            float2(-1.0,  1.0)
        };
        const float2 uvs[3] = {
            float2(0.0, 2.0),
            float2(2.0, 0.0),
            float2(0.0, 0.0)
        };

        PeachyVertexOut out;
        out.position = float4(positions[vertexID], 0.0, 1.0);
        out.uv = uvs[vertexID];
        return out;
    }

    fragment float4 peachy_fragment_solid(
        PeachyVertexOut in [[stage_in]],
        constant float4 &color [[buffer(0)]]
    ) {
        return color;
    }

    fragment float4 peachy_fragment_textured(
        PeachyVertexOut in [[stage_in]],
        texture2d<float> source [[texture(0)]],
        sampler linear [[sampler(0)]]
    ) {
        return source.sample(linear, in.uv);
    }
    """
}
