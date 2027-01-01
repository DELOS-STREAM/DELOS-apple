#include <metal_stdlib>
using namespace metal;

// The PlayStation side's dark background (PlayStationNavy.swift), drawn over the whole layer: the navy, the two wandering glows, the two
// lines with their glow and the second one's gold light (PsBackground.kt). Everything is in picture pixels, 1920 x 1080 and wider or higher.
//
// The uniforms (PlayStationNavy.uniforms): 0 the picture's size and the layer's pixels per picture pixel, 1 the centres of the two glows,
// 2 the two sines' phases of each line, 3-4 the gradient, 5-6 the glows, 7-8 the first line's glow and line, 9-10 the second's, 11 its light.

struct NavyIn {
    float4 position [[position]];
};

static float navyCurve(float2 phase, float x) { return sin(x * 0.0026 + phase.x) * 104.0 + sin(x * 0.0055 - phase.y) * 32.0; }

// How far [p] lies from a line, which is straight between points 32 pixels apart
static float navyDistance(float2 p, float middle, float2 phase) {
    float x = floor((p.x + 80.0) / 32.0) * 32.0 - 80.0;
    float from = navyCurve(phase, x), to = navyCurve(phase, x + 32.0), slope = (to - from) / 32.0;
    return abs(p.y - middle - from - slope * (p.x - x)) / sqrt(1.0 + slope * slope);
}

// The gold line's wide soft light: how far it goes over and under the line, in units of two pixels, and its strength
constant float navyLightUp = 24.0, navyLightDown = 300.0, navyLightStrength = 0.34;

static float navyLight(float s) {
    if (s < -navyLightUp || s > navyLightDown) { return 0.0; }
    // To exactly nothing at the lower edge
    float fall = s > 0.0 ? exp(-s / 70.0) - exp(-navyLightDown / 70.0) * s / navyLightDown : exp(-s * s / 60.0);
    return clamp(fall, 0.0, 1.0) * navyLightStrength;
}

fragment half4 delosPlayStationNavy(NavyIn in [[stage_in]], constant float4 *u [[buffer(0)]]) {
    float2 size = u[0].xy, p = in.position.xy / u[0].z;
    float3 c = mix(u[3].rgb, u[4].rgb, clamp(p.y / size.y, 0.0, 1.0));
    c += u[5].rgb * max(0.0, 1.0 - length(p - u[1].xy) / (size.x * 0.55));
    c += u[6].rgb * max(0.0, 1.0 - length(p - u[1].zw) / (size.x * 0.42));
    float along = p.x / size.x, share = max(0.0, 1.0 - abs(2.0 * along - 1.0));
    for (int i = 0; i < 2; i++) {
        float middle = size.y * (0.58 + float(i) * 0.16);
        float2 phase = i == 0 ? u[2].xy : u[2].zw;
        // The line swings 136 pixels at most
        if (abs(p.y - middle) < 150.0) {
            float d = navyDistance(p, middle, phase);
            c += u[7 + i * 2].rgb * clamp((7.0 - d) * u[0].z + 0.5, 0.0, 1.0) * share;
            float line = clamp(((i == 0 ? 1.4 : 1.6) - d) * u[0].z + 0.5, 0.0, 1.0);
            // The second line is gold: it covers what is under it, for gold added to the blue turns white
            if (i == 0) { c += u[8].rgb * line * share; }
            else { c = mix(min(c, 1.0), u[10].rgb, u[10].a * line * clamp(min(along, 1.0 - along) / 0.435, 0.0, 1.0)); }
        }
        if (i == 1) { c += u[11].rgb * navyLight((p.y - middle - navyCurve(phase, p.x)) / 2.0) * share; }
    }
    // The dark gradients would show their steps without it
    float grain = fract(sin(dot(in.position.xy, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    return half4(half3(clamp(c + grain / 255.0, 0.0, 1.0)), 1.0h);
}
