#include <metal_stdlib>
using namespace metal;

struct Vertex {
    float2 position;
};

struct VertexOut {
    float4 position [[position]];
    float4 color;
};

struct InkUniforms {
    float4x4 transform;
    float4 color;
};

vertex VertexOut ink_vertex(uint vertexID [[vertex_id]],
                             const device Vertex *vertices [[buffer(0)]],
                             constant InkUniforms &uniforms [[buffer(1)]]) {
    VertexOut out;
    float4 position = float4(vertices[vertexID].position, 0.0, 1.0);
    out.position = uniforms.transform * position;
    out.color = uniforms.color;
    return out;
}

fragment float4 ink_fragment(VertexOut in [[stage_in]]) {
    return in.color;
}
