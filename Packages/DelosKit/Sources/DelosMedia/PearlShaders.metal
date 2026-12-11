#include <metal_stdlib>
using namespace metal;

// DELOS Pearl's own passes around the network (PearlNetwork.metal): the luma it reads and the combine that replaces the
// network file's aggregation. Ported from DELOS for Android's Pearl.java (LUMA at Pearl.java:33-34, COMBINE at
// Pearl.java:48-60).

constexpr sampler pearlLinear(filter::linear, address::clamp_to_edge);

// BT.709 luma of the stream picture, the network's input (Pearl.java:33-34).
kernel void pearlLuma(texture2d<float, access::read> source [[texture(0)]],
                      texture2d<half, access::write> luma [[texture(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= luma.get_width() || gid.y >= luma.get_height()) return;
    float3 c = source.read(gid).rgb;
    luma.write(half4(half(dot(c, float3(.2126, .7152, .0722))), 0.0h, 0.0h, 1.0h), gid);
}

struct PearlCombineUniforms {
    // The stream's size (the network's) and the combine's output size, in pixels
    float2 lowSize;
    float2 outSize;
    // Pearl's own sharpening times the bounded filter's gain: MetalPearl.ownSharpness * 0.375
    float sharpen;
};

// Sample (2i+x, 2j+y) of the 2x luma grid: channel x*2+y of the last pass's texel (i, j), clamped into the grid.
static inline float pearlAt(texture2d<half, access::read> sub, int2 q, int2 low) {
    q = clamp(q, int2(0), low * 2 - 1);
    float4 s = float4(sub.read(uint2(q / 2)));
    return s[(q.x & 1) * 2 + (q.y & 1)];
}

// The 2x luma at `t` (0-1), bilinear over the grid.
static inline float pearlLumaAt(texture2d<half, access::read> sub, float2 t, constant PearlCombineUniforms &u) {
    float2 p = t * u.lowSize * 2.0 - 0.5;
    float2 f = fract(p);
    int2 b = int2(floor(p)), low = int2(u.lowSize);
    return mix(mix(pearlAt(sub, b, low), pearlAt(sub, b + int2(1, 0), low), f.x),
               mix(pearlAt(sub, b + int2(0, 1), low), pearlAt(sub, b + int2(1, 1), low), f.x), f.y);
}

// The output pixel's 2x luma, sharpened by the bounded cross filter at the output's pixel spacing; the colour is the
// stream picture's, bilinear, and takes the luma difference (Pearl.java:48-60).
kernel void pearlCombine(texture2d<half, access::read> sub [[texture(0)]],
                         texture2d<float> source [[texture(1)]],
                         texture2d<float, access::write> output [[texture(2)]],
                         constant PearlCombineUniforms &u [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= output.get_width() || gid.y >= output.get_height()) return;
    float2 uv = (float2(gid) + 0.5) / u.outSize, d = 1.0 / u.outSize;
    float y = pearlLumaAt(sub, uv, u);
    float l = pearlLumaAt(sub, uv - float2(d.x, 0), u), r = pearlLumaAt(sub, uv + float2(d.x, 0), u);
    float t = pearlLumaAt(sub, uv - float2(0, d.y), u), w = pearlLumaAt(sub, uv + float2(0, d.y), u);
    float lo = min(y, min(min(l, r), min(t, w))), hi = max(y, max(max(l, r), max(t, w)));
    float lim = min(0.06, (hi - lo) * 0.25);
    y += clamp((y - (l + r + t + w) * 0.25) * u.sharpen, -lim, lim);
    float4 c = source.sample(pearlLinear, uv, level(0));
    float yl = dot(c.rgb, float3(.2126, .7152, .0722));
    output.write(float4(clamp(c.rgb + (y - yl), 0.0, 1.0), 1.0), gid);
}
