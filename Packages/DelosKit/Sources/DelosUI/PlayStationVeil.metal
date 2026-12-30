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
                       float3 look, float4 fall, float2 width, float2 line) {
    float g = veilSlope(time, p.x, i);
    // Pixels from the line, positive under it
    float s = (p.y - veilCurve(size, time, p.x, i)) / sqrt(1.0 + g * g) * unit;
    float d = abs(s);
    float under = s > 0.0 ? exp(-s / (fall.y * unit)) : 0.0;
    c = mix(c, sheet, under * smoothstep(-0.8, 0.8, s) * fall.x * fade);
    float w = width.y * unit;
    c = mix(c, ink, exp(-d * d / (2.0 * w * w)) * look.z * fade);
    c = mix(c, float3(1.0), clamp(width.x * unit - abs(s + width.x * unit) + 0.5, 0.0, 1.0) * fall.z * fade);
    return mix(c, ink, clamp(line.y * unit - d + 0.5, 0.0, 1.0) * line.x * fade);
}

[[ stitchable ]] half4 delosVeil(float2 position, half4 color, float2 size, float2 unit, float time,
                                 float3 top, float3 bottom, float3 glowBlue, float3 glowCyan,
                                 float3 line0, float3 line1, float3 sheet0, float3 sheet1,
                                 float3 look, float4 fall, float2 width, float2 lookOf0, float2 lookOf1) {
    float2 p = position / unit.x;
    float3 c = mix(top, bottom, p.y / size.y);
    float a = max(0.0, 1.0 - length(p - size * float2(0.62 + 0.14 * sin(time * 0.07), 0.42 + 0.12 * cos(time * 0.05))) / (size.x * 0.55));
    float b = max(0.0, 1.0 - length(p - size * float2(0.22 + 0.1 * cos(time * 0.06), 0.8 + 0.08 * sin(time * 0.08))) / (size.x * 0.42));
    c = mix(c, glowBlue, a * a * (3.0 - 2.0 * a) * look.x);
    c = mix(c, glowCyan, b * b * (3.0 - 2.0 * b) * look.y);
    float fade = smoothstep(0.0, fall.w, 1.0 - abs(p.x / size.x * 2.0 - 1.0));
    c = veilLine(c, p, size, unit.y, time, 0.0, line0, sheet0, fade, look, fall, width, lookOf0);
    c = veilLine(c, p, size, unit.y, time, 1.0, line1, sheet1, fade, look, fall, width, lookOf1);
    // The pale gradients would show their steps without it
    float grain = fract(sin(dot(p * unit.y, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    return half4(half3(clamp(c + grain / 255.0, 0.0, 1.0)), 1.0h);
}

// The dark picture's wide soft gold light along its second line (PsBackground.kt · PsGoldLight), to add to what is there. The line stands at
// [line].x with its phase [line].y at [line].z of its own time; reach: how far the light goes over and under it, all in picture pixels.
[[ stitchable ]] half4 delosGoldLight(float2 position, float width, float4 line, float2 reach, float3 colour) {
    float x = position.x, unit = 2.0;
    float y = line.x + sin(x * 0.0026 + line.y) * 104.0 + sin(x * 0.0055 - line.z) * 32.0;
    float s = (position.y - y) / unit, up = reach.x, down = reach.y;
    if (s < -up || s > down) { return half4(0.0h); }
    // To exactly nothing at the lower edge
    float fall = s > 0.0 ? exp(-s / 70.0) - exp(-down / 70.0) * s / down : exp(-s * s / 60.0);
    float light = clamp(fall, 0.0, 1.0) * line.w * max(0.0, 1.0 - abs(2.0 * x / width - 1.0));
    return half4(half3(colour * light), 0.0h);
}
