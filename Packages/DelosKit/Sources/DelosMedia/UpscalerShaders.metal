#include <metal_stdlib>
using namespace metal;

// Sharpen only's contrast-adaptive sharpening at the stream's size, and the presentation pass of the upscaled picture.

struct VideoVertex {
    float4 position [[position]];
    float2 coordinate;
};

constexpr sampler upscaleLinear(filter::linear, address::clamp_to_edge);

// MARK: Contrast-adaptive sharpen

struct SharpenUniforms {
    // 1 / width, 1 / height of the sampled texture: the distance of the cross's samples
    float2 texelSize;
    // The sharpness, 0-1; 0 samples the picture unchanged
    float strength;
};

// FidelityFX CAS (MIT, AMD) on the five-sample cross at a scale factor of 1, per channel, in the encoded domain (SDR
// gamma, or HDR's PQ/HLG values as decoded). Sharpen only runs it at the stream's size (DELOS for Android's
// sharpen_only.frag).
fragment float4 casFragment(VideoVertex in [[stage_in]],
                            texture2d<float> ps0 [[texture(0)]],
                            constant SharpenUniforms &u [[buffer(0)]]) {
    float2 uv = in.coordinate, stepSize = u.texelSize;
    float3 e = ps0.sample(upscaleLinear, uv, level(0)).rgb;
    float3 result = e;
    if (u.strength > 0.0) {
        float3 b = ps0.sample(upscaleLinear, uv - float2(0, stepSize.y), level(0)).rgb;
        float3 d = ps0.sample(upscaleLinear, uv - float2(stepSize.x, 0), level(0)).rgb;
        float3 f = ps0.sample(upscaleLinear, uv + float2(stepSize.x, 0), level(0)).rgb;
        float3 h = ps0.sample(upscaleLinear, uv + float2(0, stepSize.y), level(0)).rgb;
        float3 mn = min(min(min(d, e), min(f, b)), h);
        float3 mx = max(max(max(d, e), max(f, b)), h);
        float3 amp = sqrt(clamp(min(mn, 1.0 - mx) / max(mx, float3(1e-4)), 0.0, 1.0));
        // 1/5 is CAS's strongest peak; the square root keeps 50 % close to CAS's default of 0.154
        float3 w = -amp * (0.2 * sqrt(clamp(u.strength, 0.0, 1.0)));
        result = clamp(((b + d + f + h) * w + e) / (1.0 + 4.0 * w), 0.0, 1.0);
    }
    return float4(result, 1.0);
}

// MARK: Presentation

// The presentation pass (DELOS for Android's supersample_present.frag): samples the picture DELOS Pearl made at the
// internal size (already sharpened, Sharpness included) or Sharpen only's scaled one into its place on the view, bilinearly;
// with supersampling this is the downscale. The input stays in the encoded domain. Sharpen only at the view's size needs no
// such pass: casFragment draws into the view.
fragment float4 presentFragment(VideoVertex in [[stage_in]],
                                texture2d<float> ps0 [[texture(0)]]) {
    return float4(ps0.sample(upscaleLinear, in.coordinate, level(0)).rgb, 1.0);
}
