#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// The PlayStation side's light background, "Veil" (PlayStationVeil.swift): the program of DELOS for Android's ps/PsVeil.kt · PROGRAM.
// Everything is in units, [unit] is a unit's size in points and in pixels.

static float veilCurve(float2 size, float time, float x, float i) {
    float sp = 0.16 + i * 0.07;
    return size.y * (0.58 + i * 0.16) + sin(x * 0.0052 + time * sp + i * 2.1) * 52.0 + sin(x * 0.011 - time * sp * 1.4) * 16.0;
}

static float veilSlope(float time, float x, float i) {
    float sp = 0.16 + i * 0.07;
    return cos(x * 0.0052 + time * sp + i * 2.1) * 52.0 * 0.0052 + cos(x * 0.011 - time * sp * 1.4) * 16.0 * 0.011;
}

static float3 veilLine(float3 c, float2 p, float2 size, float unit, float time, float i, float3 ink, float3 sheet, float fade,
                       float4 look, float4 fall, float3 width) {
    float g = veilSlope(time, p.x, i);
    // Pixels from the line, positive under it
    float s = (p.y - veilCurve(size, time, p.x, i)) / sqrt(1.0 + g * g) * unit;
    float d = abs(s);
    float under = s > 0.0 ? exp(-s / (fall.y * unit)) : 0.0;
    c = mix(c, sheet, under * smoothstep(-0.8, 0.8, s) * fall.x * fade);
    float w = width.y * unit;
    c = mix(c, ink, exp(-d * d / (2.0 * w * w)) * look.w * fade);
    c = mix(c, float3(1.0), clamp(width.x * unit - abs(s + width.x * unit) + 0.5, 0.0, 1.0) * fall.z * fade);
    return mix(c, ink, clamp(width.z * unit - d + 0.5, 0.0, 1.0) * look.z * fade);
}

[[ stitchable ]] half4 delosVeil(float2 position, half4 color, float2 size, float2 unit, float time,
                                 float3 top, float3 bottom, float3 glowBlue, float3 glowCyan,
                                 float3 line0, float3 line1, float3 sheet0, float3 sheet1,
                                 float4 look, float4 fall, float3 width) {
    float2 p = position / unit.x;
    float3 c = mix(top, bottom, p.y / size.y);
    float a = max(0.0, 1.0 - length(p - size * float2(0.62 + 0.14 * sin(time * 0.07), 0.42 + 0.12 * cos(time * 0.05))) / (size.x * 0.55));
    float b = max(0.0, 1.0 - length(p - size * float2(0.22 + 0.1 * cos(time * 0.06), 0.8 + 0.08 * sin(time * 0.08))) / (size.x * 0.42));
    c = mix(c, glowBlue, a * a * (3.0 - 2.0 * a) * look.x);
    c = mix(c, glowCyan, b * b * (3.0 - 2.0 * b) * look.y);
    float fade = smoothstep(0.0, fall.w, 1.0 - abs(p.x / size.x * 2.0 - 1.0));
    c = veilLine(c, p, size, unit.y, time, 0.0, line0, sheet0, fade, look, fall, width);
    c = veilLine(c, p, size, unit.y, time, 1.0, line1, sheet1, fade, look, fall, width);
    // The pale gradients would show their steps without it
    float grain = fract(sin(dot(p * unit.y, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    return half4(half3(clamp(c + grain / 255.0, 0.0, 1.0)), 1.0h);
}
