#include <metal_stdlib>
using namespace metal;

// The effect frames of the video-layer output (VideoLayerSink.swift): the RGB the drawer wrote goes back to the
// two-plane 4:2:0 Y'CbCr the decoder gave, with the same matrix, range and bit depth, so plain and effect frames reach
// AVSampleBufferDisplayLayer in one format with the same colour tags. The inverse of `videoFragment`: `range` is the
// picture's VideoUniforms.range (the sampled value v = code / codeMax), `weights` its matrix's Kr and Kb.
struct PackUniforms {
    float4 range;
    float2 weights;
    // 255 at 8 bits, 65535 / 64 at 10 bits (the code in the high bits of a 16-bit word)
    float codeMax;
    float unused;
};

static float packQuantized(float value, float codeMax) {
    return round(saturate(value) * codeMax) / codeMax;
}

// One thread per chroma sample: its 2 x 2 luma samples, and their mean chroma.
kernel void packBiplanar(texture2d<float, access::read> rgb [[texture(0)]],
                         texture2d<float, access::write> luma [[texture(1)]],
                         texture2d<float, access::write> chroma [[texture(2)]],
                         constant PackUniforms &u [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= chroma.get_width() || gid.y >= chroma.get_height()) return;
    uint2 size = uint2(luma.get_width(), luma.get_height());
    float kr = u.weights.x, kb = u.weights.y;
    float3 weights = float3(kr, 1.0 - kr - kb, kb);
    float2 sum = float2(0.0);
    float count = 0.0;
    for (uint dy = 0; dy < 2; dy++) {
        for (uint dx = 0; dx < 2; dx++) {
            uint2 p = gid * 2 + uint2(dx, dy);
            if (p.x >= size.x || p.y >= size.y) continue;
            float3 c = rgb.read(min(p, uint2(rgb.get_width() - 1, rgb.get_height() - 1))).rgb;
            float y = dot(c, weights);
            sum += float2((c.b - y) / (2.0 * (1.0 - kb)), (c.r - y) / (2.0 * (1.0 - kr)));
            count += 1.0;
            luma.write(float4(packQuantized(y / u.range.y + u.range.x, u.codeMax)), p);
        }
    }
    float2 cbcr = sum / max(count, 1.0) / u.range.w + u.range.z;
    chroma.write(float4(packQuantized(cbcr.x, u.codeMax), packQuantized(cbcr.y, u.codeMax), 0.0, 0.0), gid);
}
