// The Contour background: topographic lines over slowly shifting terrain, every fourth line stronger, like on a map.
// A line-by-line port of the AGSL shader BackgroundKind.CONTOUR in DELOS for Android (shell/ui/BackgroundShaders.kt);
// keep both in step. Coordinates are pixels of the 960 x 540 background canvas (scaled to the screen by the caller).
#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

static float contourField(float2 p, float2 res, float t) {
    return sin(p.x * 0.0062 + t * 0.07) + sin(p.y * 0.0081 - t * 0.05 + p.x * 0.002) + 0.7 * sin((p.x - p.y) * 0.0047 + t * 0.09)
        + 0.5 * cos(length(p - float2(res.x * 0.66, res.y * 0.5)) * 0.011 - t * 0.12);
}

// position: the pixel in points; unit: points per canvas pixel; res: the canvas size in canvas pixels; c1 and c2: the
// colors of the lowest and the highest level; dark: 1 in the dark theme. Returns a premultiplied color.
[[ stitchable ]] half4 delosContour(float2 position, half4 color, float unit, float2 res, float t, half4 c1, half4 c2, float dark) {
    float2 fc = position / unit;
    float f = contourField(fc, res, t);
    float2 grad = float2(contourField(fc + float2(1.0, 0.0), res, t) - f, contourField(fc + float2(0.0, 1.0), res, t) - f);
    float k = (f + 2.8) / 0.35;
    float level = floor(k + 0.5);
    if (level < 0.0 || level > 16.0) return half4(0.0);
    // Distance to the nearest line in canvas pixels: the field's distance divided by its slope
    float dist = abs(k - level) * 0.35 / max(length(grad), 0.0001);
    bool major = fmod(level, 4.0) < 0.5;
    float width = major ? 1.7 : 1.0;
    float line = 1.0 - smoothstep(width * 0.5 - 0.45, width * 0.5 + 0.45, dist);
    float u = level / 16.0;
    float a = ((major ? 0.46 : 0.16) + u * (dark > 0.5 ? 0.18 : 0.14)) * line;
    float3 col = mix(float3(c1.rgb), float3(c2.rgb), u * (0.4 + 0.6 * u));
    return half4(half3(col * a), half(a));
}

// The animated background drawn outside SwiftUI (AmbientMetal.swift, DELOS-apple#102): a full-screen triangle, and the
// fragment functions that composite exactly what the SwiftUI layers did in Backdrop.animated.
struct AmbientVertexOut {
    float4 position [[position]];
};

vertex AmbientVertexOut delosAmbientVertex(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    return AmbientVertexOut { float4(p * float2(2.0, -2.0) + float2(-1.0, 1.0), 0.0, 1.0) };
}

// The uniforms (AmbientRenderer.uniforms): 0-1 the view's size in points, 2 pixels per point, 3 unit, 4-5 res, 6 t, 7 dark,
// 8 the base gradient's opacity, 9 per kind, 10 per kind, 12-14 and 16-18 the base gradient's top and bottom colors
// (straight), 15 the whole background's opacity (the theme's change fades it in), then four colors per kind.
static float4 ambientColor(constant float *u, int i) { return float4(u[i], u[i + 1], u[i + 2], u[i + 3]); }

// The base gradient (a LinearGradient top to bottom) at its opacity, premultiplied; [point] in points.
static float4 delosAmbientBase(constant float *u, float2 point) {
    float3 rgb = mix(ambientColor(u, 12).rgb, ambientColor(u, 16).rgb, clamp(point.y / u[1], 0.0, 1.0));
    return float4(rgb, 1.0) * u[8];
}

// [s] over [d] (premultiplied): plus-lighter in the dark theme, source-over in the light one.
static float4 delosAmbientBlend(float4 s, float4 d, bool dark) {
    return dark ? min(s + d, float4(1.0)) : s + d * (1.0 - s.a);
}

fragment half4 delosAmbientContour(AmbientVertexOut in [[stage_in]], constant float *u [[buffer(0)]]) {
    float2 point = in.position.xy / u[2];
    bool dark = u[7] > 0.5;
    float4 d = delosAmbientBase(u, point);
    // The glow under the lines: a RadialGradient centred at (0.66, 0.5) of the view, out to u[9] points
    float r = clamp(length(point - float2(u[0] * 0.66, u[1] * 0.5)) / u[9], 0.0, 1.0);
    float4 inner = ambientColor(u, 28), outer = ambientColor(u, 32);
    float4 glow = mix(float4(inner.rgb * inner.a, inner.a), float4(outer.rgb * outer.a, outer.a), r);
    d = delosAmbientBlend(glow, d, dark);
    half4 lines = delosContour(point, half4(0.0), u[3], float2(u[4], u[5]), u[6], half4(ambientColor(u, 20)), half4(ambientColor(u, 24)), u[7]);
    return half4(delosAmbientBlend(float4(lines), d, dark) * u[15]);
}

// The light look's still background: its pattern in code colours (AmbientPattern.swift), [first] and for Silk [second], given the
// lights it stands for. Pure red, green and blue become the three lights, and any mix of them the same mix of the lights, so the picture
// is the one the background's own function draws. Uniforms: 9 Contour's glow radius (0: none), 10 the parts, 11 whether the lights add
// up, 20-31 and 32-43 the parts' lights, 44-51 the glow's two colors.
static float4 recoloured(texture2d<float> pattern, float2 uv, constant float *u, int lights) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float4 s = pattern.sample(smooth, uv);
    return float4(s.r * ambientColor(u, lights).rgb + s.g * ambientColor(u, lights + 4).rgb + s.b * ambientColor(u, lights + 8).rgb, s.a);
}

fragment half4 delosAmbientRecolour(AmbientVertexOut in [[stage_in]], constant float *u [[buffer(0)]],
                                    texture2d<float> first [[texture(0)]], texture2d<float> second [[texture(1)]]) {
    float2 point = in.position.xy / u[2], uv = point / float2(u[0], u[1]);
    bool plus = u[11] > 0.5;
    float4 d = delosAmbientBase(u, point);
    if (u[9] > 0.0) {
        float r = clamp(length(point - float2(u[0] * 0.66, u[1] * 0.5)) / u[9], 0.0, 1.0);
        float4 inner = ambientColor(u, 44), outer = ambientColor(u, 48);
        d = delosAmbientBlend(mix(float4(inner.rgb * inner.a, inner.a), float4(outer.rgb * outer.a, outer.a), r), d, plus);
    }
    if (u[10] > 0.5) d = delosAmbientBlend(recoloured(first, uv, u, 20), d, plus);
    if (u[10] > 1.5) d = delosAmbientBlend(recoloured(second, uv, u, 32), d, plus);
    return half4(d * u[15]);
}
