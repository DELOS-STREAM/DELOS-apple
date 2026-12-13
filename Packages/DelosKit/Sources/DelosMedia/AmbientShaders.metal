#include <metal_stdlib>
using namespace metal;

// Ambient mode (DELOS-android #174): the bars of a fitted picture filled from the game itself. MetalAmbient.swift fills the
// uniforms below; keep the two in step. Every pass draws one triangle through `videoVertex` (VideoShaders.metal).

struct AmbientVertex {
    float4 position [[position]];
    float2 coordinate;
};

// One direction of a Gaussian blur (CSS `blur()`: the radius is the standard deviation), clamped at the texture's edges so
// the screen's own edges do not darken.
struct AmbientBlurUniforms {
    // One texel along the blur's direction, in texture coordinates
    float2 step;
    float sigma;
    float radius;
};

fragment float4 ambientBlurFragment(AmbientVertex in [[stage_in]],
                                    texture2d<float> source [[texture(0)]],
                                    constant AmbientBlurUniforms &u [[buffer(0)]]) {
    constexpr sampler linearClamp(filter::linear, address::clamp_to_edge);
    float3 sum = source.sample(linearClamp, in.coordinate).rgb;
    float total = 1.0;
    int radius = int(u.radius);
    float k = -0.5 / (u.sigma * u.sigma);
    // Two texels per sample: the linear filter weighs the pair
    for (int i = 1; i <= radius; i += 2) {
        float w0 = exp(float(i * i) * k), w1 = exp(float((i + 1) * (i + 1)) * k);
        float w = w0 + w1;
        float2 offset = u.step * (float(i) + w1 / w);
        sum += (source.sample(linearClamp, in.coordinate + offset).rgb + source.sample(linearClamp, in.coordinate - offset).rgb) * w;
        total += 2.0 * w;
    }
    return float4(sum / total, 1.0);
}

// Glow, step 1: the average colour of each slice of the two edge bands. The target is N × 2 pixels: x is the slice, y the
// edge (0: top or left, 1: bottom or right). `source` is a small copy of the whole picture.
struct AmbientBandUniforms {
    // 1 when the bars are above and below (the edges are the picture's top and bottom)
    float topAndBottom;
    float slices;
    // The band's depth, in picture coordinates
    float band;
    float padding;
};

fragment float4 ambientBandFragment(AmbientVertex in [[stage_in]],
                                    texture2d<float> source [[texture(0)]],
                                    constant AmbientBandUniforms &u [[buffer(0)]]) {
    constexpr sampler linearClamp(filter::linear, address::clamp_to_edge);
    float slice = floor(in.position.x), edge = floor(in.position.y);
    float3 sum = 0.0;
    // 4 × 3 samples per slice, as the prototype's bins of 4 × 3 pixels
    for (int a = 0; a < 4; a++) {
        for (int d = 0; d < 3; d++) {
            float along = (slice + (float(a) + 0.5) / 4.0) / u.slices;
            float depth = (float(d) + 0.5) / 3.0 * u.band;
            if (edge > 0.5) depth = 1.0 - depth;
            float2 p = u.topAndBottom > 0.5 ? float2(along, depth) : float2(depth, along);
            sum += source.sample(linearClamp, p).rgb;
        }
    }
    return float4(sum / 12.0, 1.0);
}

// Glow, step 6: the light field, additive over black. Each slice of each edge that faces a bar draws one soft elliptical
// lobe anchored at its own place on the edge (AmbientGlow.lobe in Swift computes the same). Only the ±8 slices around the
// pixel's place along the edge can reach it.
struct AmbientGlowUniforms {
    // The target's size in pixels
    float2 size;
    float2 padding;
    // The picture's rectangle on the target: origin, size (pixels)
    float4 viewport;
    float topAndBottom;
    float slices;
    float time;
    float margin;
    // The two bars' thickness (top or left, bottom or right)
    float2 bars;
    float2 seeds;
};

static float ambientNoise(float x, float t, float seed) {
    return 0.5 * sin(x * 0.9 + t * 0.23 + seed) + 0.3 * sin(x * 2.3 - t * 0.41 + seed * 1.7)
        + 0.2 * sin(x * 4.1 + t * 0.67 + seed * 2.9);
}

// AmbientGlow.falloffStops: 0 → 1, 0.25 → 0.75, 0.6 → 0.35, 1 → 0
static float ambientFalloff(float r) {
    if (r <= 0.25) return 1.0 - 0.25 * r / 0.25;
    if (r <= 0.6) return 0.75 - 0.4 * (r - 0.25) / 0.35;
    if (r < 1.0) return 0.35 * (1.0 - (r - 0.6) / 0.4);
    return 0.0;
}

// `slices`: per slice of edge 0 then edge 1, colour in rgb and strength in a; then the flares, four to an entry.
fragment float4 ambientGlowFragment(AmbientVertex in [[stage_in]],
                                    constant AmbientGlowUniforms &u [[buffer(0)]],
                                    constant float4 *slices [[buffer(1)]]) {
    float2 p = in.coordinate * u.size;
    bool tb = u.topAndBottom > 0.5;
    int count = int(u.slices);
    float slice = (tb ? u.viewport.z : u.viewport.w) / u.slices;
    float start = tb ? u.viewport.x : u.viewport.y;
    float along = tb ? p.x : p.y;
    int centre = int(floor((along - start) / slice));
    float3 light = 0.0;
    // Each edge lights only its own half of the target, so a long reach never spills into the opposite bar
    bool firstHalf = (tb ? p.y : p.x) < (tb ? u.viewport.y + 0.5 * u.viewport.w : u.viewport.x + 0.5 * u.viewport.z);
    for (int e = 0; e < 2; e++) {
        float bar = e == 0 ? u.bars.x : u.bars.y;
        if (bar <= 0.0 || (e == 0) != firstHalf) continue;
        float reachBase = bar + u.margin;
        float seed = e == 0 ? u.seeds.x : u.seeds.y;
        float edgeLine = tb ? (e == 0 ? u.viewport.y : u.viewport.y + u.viewport.w)
                            : (e == 0 ? u.viewport.x : u.viewport.x + u.viewport.z);
        for (int i = max(0, centre - 8); i <= min(count - 1, centre + 8); i++) {
            float4 s = slices[e * count + i];
            float strength = s.a;
            if (strength < 0.01) continue;
            int f = 8 * count + (e * count + i);
            float flare = slices[f / 4][f % 4];
            float x = float(i);
            float pulse = 1.0 + 0.05 * sin(u.time * 2.1 + x * 0.7);
            float reach = reachBase * (0.45 + 1.22 * pow(strength, 0.6))
                * (1.0 + 0.25 * ambientNoise(x * 0.21, u.time, seed) + 0.35 * flare) * pulse;
            float halfWidth = slice * (1.8 + 1.4 * strength) * (1.0 + 0.25 * ambientNoise(x * 0.3, u.time * 0.8, seed + 5.0));
            float intensity = min(1.0, 2.6 * (slice / halfWidth) * pow(strength, 0.6) * (1.0 + 0.3 * flare));
            float tilt = 0.25 * ambientNoise(x * 0.25, u.time * 0.6, seed + 3.0);
            float position = start + (x + 0.5) * slice;
            float2 anchor = tb ? float2(position, edgeLine) : float2(edgeLine, position);
            float2 d = p - anchor;
            float c = cos(tilt), sn = sin(tilt);
            // Into the lobe's own frame: rotated back by its tilt
            float2 local = float2(c * d.x + sn * d.y, -sn * d.x + c * d.y);
            float2 axes = tb ? float2(halfWidth, reach) : float2(reach, halfWidth);
            light += s.rgb * intensity * ambientFalloff(length(local / axes));
        }
    }
    // Exposure: the brightest channel m becomes 1 − e^(−1.6 m) and the others follow it, so faint light is lifted, light
    // that adds up past full rolls off softly instead of flattening, and the colour keeps its hue (clipping each channel
    // would turn orange into yellow)
    float m = max(light.r, max(light.g, light.b));
    return float4(m > 0.0 ? light * ((1.0 - exp(-1.6 * m)) / m) : light, 1.0);
}

// Remove letterboxing (DELOS-android #289): the profiles LetterboxDetector reads. The target is L × 2 pixels (L the longer
// of the luma plane's sides): row 0 holds, for each of the plane's rows, the brightest of `samples` samples spread across
// it; row 1 the same for each column. Luma 0–1 with the plane's range taken off, as DELOS Tide reads it.
struct AmbientLetterboxUniforms {
    float rows;
    float columns;
    // The codes' black and the scale to 0–1
    float2 range;
    float samples;
    float3 padding;
};

fragment float4 ambientLetterboxFragment(AmbientVertex in [[stage_in]],
                                         texture2d<float> luma [[texture(0)]],
                                         constant AmbientLetterboxUniforms &u [[buffer(0)]]) {
    bool rows = in.position.y < 1.0;
    float index = floor(in.position.x);
    float count = rows ? u.rows : u.columns;
    if (index >= count) return 0.0;
    float across = rows ? u.columns : u.rows;
    int samples = int(u.samples);
    float brightest = 0.0;
    for (int j = 0; j < samples; j++) {
        uint at = uint(min(across - 1.0, floor((float(j) + 0.5) / u.samples * across)));
        uint2 p = rows ? uint2(at, uint(index)) : uint2(uint(index), at);
        brightest = max(brightest, saturate((luma.read(p).r - u.range.x) * u.range.y));
    }
    return float4(brightest, 0.0, 0.0, 1.0);
}

// The fill drawn into one bar: the ambient layer (the whole target's) with Blur's colour lift and the opacity, over black.
struct AmbientCompositeUniforms {
    float opacity;
    float saturation;
    float2 padding;
};

fragment float4 ambientCompositeFragment(AmbientVertex in [[stage_in]],
                                         texture2d<float> layer [[texture(0)]],
                                         constant AmbientCompositeUniforms &u [[buffer(0)]]) {
    constexpr sampler linearClamp(filter::linear, address::clamp_to_edge);
    float3 rgb = layer.sample(linearClamp, in.coordinate).rgb;
    // CSS saturate(): away from the colour's luminance
    float luma = dot(rgb, float3(0.2126, 0.7152, 0.0722));
    rgb = saturate(mix(float3(luma), rgb, u.saturation));
    return float4(rgb * u.opacity, 1.0);
}
