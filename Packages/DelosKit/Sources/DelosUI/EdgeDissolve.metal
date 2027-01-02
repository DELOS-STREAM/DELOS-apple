#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// The edge dissolve (EdgeDissolve.swift; `EdgeDissolve.SHADER`, EdgeDissolve.kt:80-106 of DELOS for Android): one pass of a
// Gaussian whose σ is worked out for every pixel. Run twice, along `dir` (1, 0) and then (0, 1), it blurs the faded strips of
// the element's own pixels, nothing behind it.

// σ at `c` (points along the fade's axis, from the element's start) in one strip: `strip` is (drawFrom, drawTo, inner, outer),
// σ 0 at inner growing to `sigma` at outer (DissolveStrip), and 0 outside drawFrom ... drawTo.
static float dissolveSigma(float c, float4 strip, float sigma) {
    if (strip.y <= strip.x || c < strip.x || c > strip.y) return 0.0;
    return sigma * saturate((c - strip.z) / (strip.w - strip.z));
}

// `axis` 0: the fade runs along x, 1: along y. `origin`: where the element starts in the layer along the axis (the layer
// holds room for a ring or glow beyond it). `pixel`: points per device pixel, so there is one tap per pixel out to 3σ on each
// side, at most 16: past that the taps spread evenly over the reach, never more than a fifth of σ apart, which changes no colour by
// more than 2 of 255 (DELOS-apple#88; up to 96 taps filled an iPhone's GPU while the library moved). Taps past 3σ are skipped. Each edge has its own blur
// (`startSigma`, `endSigma`): it scales with how far that edge's fade is shown, so fade and blur come and go together.
[[ stitchable ]] half4 delosEdgeDissolve(float2 position, SwiftUI::Layer layer, float2 dir, float axis, float origin,
                                         float4 start, float4 end, float startSigma, float endSigma, float pixel) {
    float c = (axis < 0.5 ? position.x : position.y) - origin;
    float s = max(dissolveSigma(c, start, startSigma), dissolveSigma(c, end, endSigma));
    if (s < 0.25 * pixel) return layer.sample(position);
    float gap = max(pixel, 3.0 * s / 16.0);
    float n = ceil(3.0 * s / gap);
    float k = -0.5 / (s * s);
    float4 sum = float4(layer.sample(position));
    float total = 1.0;
    for (int i = 1; i <= 16; i++) {
        if (float(i) > n) break;
        float x = float(i) * gap;
        float w = exp(k * x * x);
        float2 o = dir * x;
        sum += w * (float4(layer.sample(position + o)) + float4(layer.sample(position - o)));
        total += 2.0 * w;
    }
    return half4(sum / total);
}
