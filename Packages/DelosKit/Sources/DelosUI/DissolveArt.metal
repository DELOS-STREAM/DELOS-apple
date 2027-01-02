// A playing cover at rest in a faded edge (DissolveArt.swift): its frame as the cover shows it, and that picture dissolved as EdgeDissolve.metal
// does it. Drawn into bitmaps a few times a second, never for a frame of a scroll.
#include <metal_stdlib>
using namespace metal;

struct ArtIn {
    float4 position [[position]];
};

// The frame cropped to fill the cover, in the tone of a cover without the focus, on the cover's plate, in the shape of [cover], under [over].
// 0: the target's size in pixels, the part of the frame that shows; 1: the saturation, the brightness; 2: the plate's color
fragment float4 delosArtCover(ArtIn in [[stage_in]], constant float4 *u [[buffer(0)]], texture2d<float> frame [[texture(0)]],
                              texture2d<float> cover [[texture(1)]], texture2d<float> over [[texture(2)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 uv = in.position.xy / u[0].xy;
    float4 c = frame.sample(smooth, (uv - 0.5) * u[0].zw + 0.5);
    float light = dot(c.rgb, float3(0.213, 0.715, 0.072));
    c.rgb = clamp(mix(float3(light), c.rgb, u[1].x), 0.0, c.a) * u[1].y;
    c = (c + float4(u[2].rgb, 1.0) * u[2].a * (1.0 - c.a)) * cover.sample(smooth, uv).a;
    float4 top = over.sample(smooth, uv);
    return top + c * (1.0 - top.a);
}

// One pass of the dissolve over a picture with [margin] pixels of room round it. 0: the direction, the room, whether the source has the room
// already; 1-2: the two strips, from and to (pixels of the target) and how much σ grows a pixel from the inner end
fragment float4 delosArtDissolve(ArtIn in [[stage_in]], constant float4 *u [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
    constexpr sampler smooth(coord::pixel, filter::linear, address::clamp_to_zero);
    float2 p = in.position.xy, at = p - u[0].z * (1.0 - u[0].w);
    float s = 0.0;
    if (p.x >= u[1].x && p.x <= u[1].y) s = u[1].z * (u[1].y - p.x);
    if (p.x >= u[2].x && p.x <= u[2].y) s = max(s, u[2].z * (p.x - u[2].x));
    if (s < 0.25) return picture.sample(smooth, at);
    float gap = max(1.0, 3.0 * s / 16.0), n = ceil(3.0 * s / gap), k = -0.5 / (s * s), total = 1.0;
    float4 sum = picture.sample(smooth, at);
    for (int i = 1; i <= 16; i++) {
        if (float(i) > n) break;
        float x = float(i) * gap, w = exp(k * x * x);
        sum += w * (picture.sample(smooth, at + u[0].xy * x) + picture.sample(smooth, at - u[0].xy * x));
        total += 2.0 * w;
    }
    return sum / total;
}
