#include <metal_stdlib>
using namespace metal;

// The PlayStation side's light background, "Veil" (PlayStationVeil.swift), drawn over the whole layer: the program of DELOS for Android's
// ps/PsVeil.kt · PROGRAM. Everything is in the backgrounds' units.
//
// The uniforms (PlayStationVeil.uniforms): 0 the size and a unit's pixels, 1 the centres of the two glows, 2 the two sines' phases of each
// line, 3-4 the gradient, 5-6 the glows with their strength, 7-8 the lines with theirs, 9-10 their sheets with half the line's width, 11 the
// sheet's strength and reach, the white edge's strength and the share of the ends, 12 the shade's strength, half the edge's width, the
// shade's spread.

struct VeilIn {
    float4 position [[position]];
};

static float3 veilLine(float3 c, float2 p, float fade, float i, float2 phase, float4 ink, float4 sheet, constant float4 *u) {
    float unit = u[0].z;
    float curve = u[0].y * (0.58 + i * 0.16) + sin(p.x * 0.0052 + phase.x) * 52.0 + sin(p.x * 0.011 - phase.y) * 16.0;
    float slope = cos(p.x * 0.0052 + phase.x) * 52.0 * 0.0052 + cos(p.x * 0.011 - phase.y) * 16.0 * 0.011;
    // Pixels from the line, positive under it
    float s = (p.y - curve) / sqrt(1.0 + slope * slope) * unit;
    float d = abs(s);
    float under = s > 0.0 ? exp(-s / (u[11].y * unit)) : 0.0;
    c = mix(c, sheet.rgb, under * smoothstep(-0.8, 0.8, s) * u[11].x * fade);
    float spread = u[12].z * unit, edge = u[12].y * unit;
    c = mix(c, ink.rgb, exp(-d * d / (2.0 * spread * spread)) * u[12].x * fade);
    c = mix(c, float3(1.0), clamp(edge - abs(s + edge) + 0.5, 0.0, 1.0) * u[11].z * fade);
    return mix(c, ink.rgb, clamp(sheet.a * unit - d + 0.5, 0.0, 1.0) * ink.a * fade);
}

fragment half4 delosPlayStationVeil(VeilIn in [[stage_in]], constant float4 *u [[buffer(0)]]) {
    float2 size = u[0].xy, p = in.position.xy / u[0].z;
    float3 c = mix(u[3].rgb, u[4].rgb, p.y / size.y);
    float a = max(0.0, 1.0 - length(p - u[1].xy) / (size.x * 0.55)), b = max(0.0, 1.0 - length(p - u[1].zw) / (size.x * 0.42));
    c = mix(c, u[5].rgb, a * a * (3.0 - 2.0 * a) * u[5].a);
    c = mix(c, u[6].rgb, b * b * (3.0 - 2.0 * b) * u[6].a);
    float fade = smoothstep(0.0, u[11].w, 1.0 - abs(p.x / size.x * 2.0 - 1.0));
    c = veilLine(c, p, fade, 0.0, u[2].xy, u[7], u[9], u);
    c = veilLine(c, p, fade, 1.0, u[2].zw, u[8], u[10], u);
    // The pale gradients would show their steps without it
    float grain = fract(sin(dot(in.position.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    return half4(half3(clamp(c + grain / 255.0, 0.0, 1.0)), 1.0h);
}

// The shell's vignette (Backdrop.swift · Vignette) over the veil and its dust. 0: the picture's size in pixels, 1: the scrim
fragment half4 delosPlayStationVignette(VeilIn in [[stage_in]], constant float4 *u [[buffer(0)]]) {
    float share = clamp((length((in.position.xy / u[0].xy - float2(0.5, 0.4)) / float2(1.2, 0.9)) - 0.55) / 0.45, 0.0, 1.0) * u[1].a;
    return half4(half3(u[1].rgb * share), half(share));
}
