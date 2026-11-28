#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

[[ stitchable ]] half4 delosScreenshotWave(float2 position, SwiftUI::Layer picture, float2 center,
                                           float radius, float width, float strength, float light, float appear) {
    float2 delta = position - center;
    float distance = length(delta);
    float x = (distance - radius) / width;
    float bend = x * exp(-x * x) * 1.65;
    float2 direction = distance > 0.001 ? delta / distance : float2(0);
    half4 color = picture.sample(position - direction * bend * strength);
    color.rgb += half3(exp(-x * x * 2) * light) * color.a;
    return color * half(exp(-x * x * 0.35) * appear);
}
