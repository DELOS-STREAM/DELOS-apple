// Aurora, Tide and Silk drawn outside SwiftUI (AmbientMetal.swift, DELOS-apple#93, #102): full-screen fragment functions that draw
// what CanvasBackgrounds.swift draws on a SwiftUI Canvas (ports of drawAurora, drawTide and drawSilk in DELOS for Android); keep both
// in step. Coordinates are pixels of the 960 x 540 background canvas.
//
// The uniforms (AmbientRenderer.uniforms): 0-1 the view's size in points, 2 pixels per point, 3 unit (points per canvas pixel), 4-5 the
// canvas size, 7 dark, 8 the base gradient's opacity, 12-14 and 16-18 the base gradient's top and bottom colors (straight), 15 the whole
// background's opacity, then the shapes from 20 on, each `stride` floats: listed at its function and filled in AmbientCanvas (AmbientMetal.swift).
#include <metal_stdlib>
using namespace metal;

// Outside the namespace: a fragment function that takes a type of it is not in the library
struct CanvasIn {
    float4 position [[position]];
};

namespace {

float4 at(constant float *u, int i) { return float4(u[i], u[i + 1], u[i + 2], u[i + 3]); }

// Where a fragment lies, in canvas pixels
float2 canvasPoint(CanvasIn in, constant float *u) { return in.position.xy / (u[2] * u[3]); }

// The base gradient (top to bottom) at its opacity, premultiplied
float4 canvasBase(constant float *u, float2 p) { return float4(mix(at(u, 12).rgb, at(u, 16).rgb, clamp(p.y / u[5], 0.0, 1.0)), 1.0) * u[8]; }

// A straight color [c] covering [coverage] of the pixel, over [d]; [plus]: the lights add up (plus-lighter)
float4 paint(float4 c, float coverage, float4 d, bool plus) {
    float4 s = float4(c.rgb * c.a, c.a) * coverage;
    return plus ? min(s + d, float4(1.0)) : s + d * (1.0 - s.a);
}

// How much of the pixel lies on the positive side of an edge [distance] canvas pixels away; [scale]: device pixels per canvas pixel
float side(float distance, float scale) { return clamp(distance * scale + 0.5, 0.0, 1.0); }

} // namespace

// Four soft lights. A shape: 0-1 the centre, 2 the radius, 4-7 the color at the centre (it fades to clear at the radius)
fragment half4 delosAmbientAurora(CanvasIn in [[stage_in]], constant float *u [[buffer(0)]]) {
    float2 p = canvasPoint(in, u);
    bool dark = u[7] > 0.5;
    float4 d = canvasBase(u, p);
    for (int i = 0; i < 4; i++) {
        constant float *s = u + 20 + i * 8;
        float r = clamp(length(p - float2(s[0], s[1])) / s[2], 0.0, 1.0);
        d = paint(at(s, 4), 1.0 - r, d, dark);
    }
    return half4(d * u[15]);
}

// Six waves, each filled down to the bottom, sampled every 12 canvas pixels like the Canvas path. A shape: 0 the mean height, 1 and 2
// the two sines' amplitudes, 3 and 4 their frequencies, 5 and 6 their phases, 8-11 the color
static float tideWave(constant float *s, float x) { return s[0] + sin(x * s[3] + s[5]) * s[1] + sin(x * s[4] + s[6]) * s[2]; }

fragment half4 delosAmbientTide(CanvasIn in [[stage_in]], constant float *u [[buffer(0)]]) {
    float2 p = canvasPoint(in, u);
    float scale = u[2] * u[3];
    float4 d = canvasBase(u, p);
    float x0 = floor(p.x / 12.0) * 12.0, x1 = min(x0 + 12.0, u[4]);
    float along = x1 > x0 ? (p.x - x0) / (x1 - x0) : 0.0;
    for (int i = 0; i < 6; i++) {
        constant float *s = u + 20 + i * 12;
        float y0 = tideWave(s, x0), y1 = tideWave(s, x1);
        float slope = x1 > x0 ? (y1 - y0) / (x1 - x0) : 0.0;
        d = paint(at(s, 8), side((p.y - mix(y0, y1, along)) / sqrt(1.0 + slope * slope), scale), d, false);
    }
    return half4(d * u[15]);
}

// Four ribbons on a canvas turned by -0.21 about its middle, sampled every 16 canvas pixels from -80. A shape: 0 the mean height,
// 1-2 the first sine's frequency and phase, 3-4 the second's, 5-6 the width's first sine, 7 the phase of its second (frequency 0.02),
// 8-11 the color at 30 % of the canvas's width, 12-15 at 70 % (both fade to clear at the ends), 16-19 the sheen's
static float2 silkEdges(constant float *s, float x) {
    float y = s[0] + sin(x * s[1] + s[2]) * 46.0 + sin(x * s[3] + s[4]) * 18.0;
    float w = 64.0 * sin(x * s[5] + s[6]) + 10.0 * sin(x * 0.02 + s[7]);
    return float2(y - w / 2.0, y + w / 2.0);
}

fragment half4 delosAmbientSilk(CanvasIn in [[stage_in]], constant float *u [[buffer(0)]]) {
    float2 size = float2(u[4], u[5]);
    float2 p = canvasPoint(in, u);
    bool dark = u[7] > 0.5;
    float scale = u[2] * u[3];
    float4 d = canvasBase(u, p);
    float2 q = p - size / 2.0;
    q = float2(q.x * cos(0.21) - q.y * sin(0.21), q.x * sin(0.21) + q.y * cos(0.21)) + size / 2.0;
    float last = -80.0 + floor((size.x + 160.0) / 16.0) * 16.0;
    if (q.x < -80.0 || q.x > last) return half4(d * u[15]);
    float x0 = min(-80.0 + floor((q.x + 80.0) / 16.0) * 16.0, last - 16.0);
    float along = (q.x - x0) / 16.0, g = clamp(q.x / size.x, 0.0, 1.0);
    for (int i = 0; i < 4; i++) {
        constant float *s = u + 20 + i * 20;
        float2 e0 = silkEdges(s, x0), e1 = silkEdges(s, x0 + 16.0);
        float2 edge = mix(e0, e1, along), slope = (e1 - e0) / 16.0;
        // Each edge's distance across it; between them the ribbon, whichever of the two is above
        float2 away = (q.y - edge) / sqrt(1.0 + slope * slope);
        float inside = abs(side(away.x, scale) - side(away.y, scale));
        float4 c1 = at(s, 8), c2 = at(s, 12);
        float4 c = g < 0.3 ? float4(c1.rgb, c1.a * g / 0.3) : g < 0.7 ? mix(c1, c2, (g - 0.3) / 0.4) : float4(c2.rgb, c2.a * (1.0 - g) / 0.3);
        d = paint(c, inside, d, dark);
        // The sheen along the first edge, 1.2 wide
        d = paint(at(s, 16), max(side(0.6 - away.x, scale) + side(0.6 + away.x, scale) - 1.0, 0.0), d, dark);
    }
    return half4(d * u[15]);
}
