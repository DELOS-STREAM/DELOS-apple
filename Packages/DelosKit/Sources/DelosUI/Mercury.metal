// The liquid focus border's mesh (MercuryShape, Mercury.swift): triangles with a colour in each corner, drawn as they are.
#include <metal_stdlib>
using namespace metal;

// MercuryShape.Vertex: pixels, then the colour (RGBA, straight)
struct MercuryVertex {
    packed_float2 position;
    packed_uchar4 color;
};

struct MercuryIn {
    float4 position [[position]];
    half4 color;
};

vertex MercuryIn delosMercuryVertex(uint id [[vertex_id]], constant MercuryVertex *vertices [[buffer(0)]], constant float2 &size [[buffer(1)]]) {
    MercuryVertex v = vertices[id];
    float2 p = float2(v.position) / size * float2(2.0, -2.0) + float2(-1.0, 1.0);
    half4 c = half4(float4(uchar4(v.color)) / 255.0);
    return MercuryIn { float4(p, 0.0, 1.0), half4(c.rgb * c.a, c.a) };
}

fragment half4 delosMercuryFragment(MercuryIn in [[stage_in]]) { return in.color; }
