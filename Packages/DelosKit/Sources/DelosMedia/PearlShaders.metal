// Pearl's maths are those of Android's highp GLSL and of the reference: IEEE division, square roots and powers, no
// reassociation. Fast math (the compiler's default) moved single pixels by up to 4e-4 against the reference.
#pragma METAL fp math_mode(safe)
#include <metal_stdlib>
using namespace metal;

// DELOS Pearl's compute passes, ported 1:1 from DELOS for Android's pearl_deblock.frag, pearl_detail.frag and
// pearl_upscale.frag (issue #116), plus `pearlMean`, which makes the clarity's local mean (Android: the deblocked picture's
// mip level CLARITY_LEVEL from glGenerateMipmap; a blit can't run inside the compute encoder). PearlFilter.swift is their
// CPU reference and explains the constants; keep the two in step. Values stay in the stream's encoding (SDR gamma or HDR code values), per colour channel. The stream picture's top
// row is the texture's first row (the conversion draws it upright), so the block grid starts at row 0.

namespace pearl {

// MARK: Pass 1 of 3: deblocking, at the stream's size

constant int BLOCK = 8;
constant float BLOCK_STEP = 0.06;
constant float BLOCK_FLAT = 0.012;
constant float BLOCK_SHIFT = 0.03;
constant float3 LUMA = float3(0.2126, 0.7152, 0.0722);

// A pixel by picture position, the nearest edge pixel outside the picture
static inline float3 at(texture2d<float, access::read> source, int x, int y, int2 size) {
    return source.read(uint2(clamp(int2(x, y), int2(0), size - 1))).rgb;
}

// How far p0 moves towards q0 (and q0 back towards p0) across the border p1 p0 | q0 q1; zero unless it is a block edge
static inline float3 borderShift(float3 p1, float3 p0, float3 q0, float3 q1) {
    float lp1 = dot(p1, LUMA), lp0 = dot(p0, LUMA), lq0 = dot(q0, LUMA), lq1 = dot(q1, LUMA);
    bool blockEdge = abs(lp0 - lq0) < BLOCK_STEP && abs(lp1 - lp0) < BLOCK_FLAT && abs(lq1 - lq0) < BLOCK_FLAT;
    return blockEdge ? clamp(((q0 - p0) * 4.0 + (p1 - q1)) * 0.125, -BLOCK_SHIFT, BLOCK_SHIFT) : float3(0.0);
}

// The pixel once the vertical borders (between columns 8k-1 and 8k, up to the second last column) are smoothed
static inline float3 acrossColumns(texture2d<float, access::read> source, int x, int y, int2 size) {
    float3 c = at(source, x, y, size);
    int m = x % BLOCK;
    if (m == BLOCK - 1 && x + 1 <= size.x - 2)
        return c + borderShift(at(source, x - 1, y, size), c, at(source, x + 1, y, size), at(source, x + 2, y, size));
    if (m == 0 && x >= BLOCK && x <= size.x - 2)
        return c - borderShift(at(source, x - 2, y, size), at(source, x - 1, y, size), c, at(source, x + 1, y, size));
    return c;
}

// MARK: Pass 3 of 3: edge-adaptive upscale, at the target's size

constant float LOBE_FLAT = 0.5;
constant float LOBE_EDGE = 0.21;
constant float WINDOW = 0.4;
constant float DIRECTION_FLOOR = 0.000030517578125;
constant float RATIO_FLOOR = 0.000001;
constant int2 TAPS[12] = {int2(0, -1), int2(1, -1), int2(-1, 0), int2(0, 0), int2(1, 0), int2(2, 0),
        int2(-1, 1), int2(0, 1), int2(1, 1), int2(2, 1), int2(0, 2), int2(1, 2)};

// Adds one quad pixel's gradient and edge length (a steady ramp counts, a lone spike does not), weighted by w
static inline void analyse(thread float3 &acc, float w, float up, float left, float centre, float right, float down) {
    float gx = right - left, gy = down - up;
    float ex = min(1.0, abs(gx) / max(max(abs(right - centre), abs(centre - left)), RATIO_FLOOR));
    float ey = min(1.0, abs(gy) / max(max(abs(down - centre), abs(centre - up)), RATIO_FLOOR));
    acc += float3(gx, gy, ex * ex + ey * ey) * w;
}

// MARK: Pass 2 of 3: detail (sharpen and clarity behind the noise gate), at the stream's size

constant float GATE_LOW = 0.00392156862745098;
constant float GATE_HIGH = 0.023529411764705882;
// PearlFilter.maxPeak and PearlFilter.minMax: the sharpen is Sharpen only's filter (casFragment)
constant float MAX_PEAK = 0.2;
constant float MIN_MAX = 0.0001;
constant int CLARITY_LEVEL = 2;
constant float CLARITY_KNEE = 0.06;

// One texel of the next mip level of a luma level of size `size` (`level(q)` reads it): the mean of the 2x2 below it,
// an odd last row or column left out (PearlFilter.Mip.of)
#define PEARL_MIP_TEXEL(level, size, q) \
    ((level(min(2 * (q), (size) - 1)) + level(int2(min(2 * (q).x + 1, (size).x - 1), min(2 * (q).y, (size).y - 1))) \
      + level(int2(min(2 * (q).x, (size).x - 1), min(2 * (q).y + 1, (size).y - 1))) + level(min(2 * (q) + 1, (size) - 1))) * 0.25)

// Mip level CLARITY_LEVEL (2) of `source`'s luma at texel q: sizes halved and rounded down (at least 1) per level
static_assert(CLARITY_LEVEL == 2, "meanLuma makes two levels");
static inline float meanLuma(texture2d<float, access::read> source, int2 size, int2 q) {
    int2 size1 = max(int2(1), size / 2);
    auto level0 = [&](int2 p) { return dot(source.read(uint2(p)).rgb, LUMA); };
    auto level1 = [&](int2 p) { return PEARL_MIP_TEXEL(level0, size, p); };
    return PEARL_MIP_TEXEL(level1, size1, q);
}

} // namespace pearl

using namespace pearl;

// Smooths the decoder's 8 px block borders where the picture is flat on both sides and the step is small (a block edge,
// not a real edge): vertical borders first, then horizontal ones on that result, as PearlFilter.deblock does.
kernel void pearlDeblock(texture2d<float, access::read> source [[texture(0)]],
                         texture2d<float, access::write> deblocked [[texture(1)]],
                         uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(source.get_width(), source.get_height());
    if (int(gid.x) >= size.x || int(gid.y) >= size.y) return;
    int x = int(gid.x), y = int(gid.y);
    float3 c = acrossColumns(source, x, y, size);
    int m = y % BLOCK;
    if (m == BLOCK - 1 && y + 1 <= size.y - 2)
        c += borderShift(acrossColumns(source, x, y - 1, size), c, acrossColumns(source, x, y + 1, size),
                         acrossColumns(source, x, y + 2, size));
    else if (m == 0 && y >= BLOCK && y <= size.y - 2)
        c -= borderShift(acrossColumns(source, x, y - 2, size), acrossColumns(source, x, y - 1, size), c,
                         acrossColumns(source, x, y + 1, size));
    deblocked.write(float4(c, 1.0), gid);
}

// The edge-adaptive upscale of the detailed picture into the output: twelve source pixels around the 2x2 quad of the target position;
// the gradient of a cheap luma gives the edge's direction and how much of an edge it is, the Lanczos-2-like kernel
// narrows across the edge and lengthens along it, and the result is clamped to the quad's range so this pass never rings
// (PearlFilter.upscalePixel). `scale`: the source size over the target size, target pixel centres on source pixel centres.
kernel void pearlUpscale(texture2d<float, access::read> source [[texture(0)]],
                         texture2d<float, access::write> output [[texture(1)]],
                         constant float2 &scale [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= output.get_width() || gid.y >= output.get_height()) return;
    int2 last = int2(source.get_width(), source.get_height()) - 1;
    float2 p = (float2(gid) + 0.5) * scale - 0.5;
    float2 base = floor(p);
    float2 a = p - base;
    int2 b = int2(base);
    float3 c[12];
    float l[12];
    for (int i = 0; i < 12; i++) {
        c[i] = source.read(uint2(clamp(b + TAPS[i], int2(0), last))).rgb;
        l[i] = c[i].r * 0.5 + c[i].g + c[i].b * 0.5;
    }
    // Quad pixels (0,0) (1,0) (0,1) (1,1) are taps 3, 4, 7, 8
    float3 acc = float3(0.0);
    analyse(acc, (1.0 - a.x) * (1.0 - a.y), l[0], l[2], l[3], l[4], l[7]);
    analyse(acc, a.x * (1.0 - a.y), l[1], l[3], l[4], l[5], l[8]);
    analyse(acc, (1.0 - a.x) * a.y, l[3], l[6], l[7], l[8], l[10]);
    analyse(acc, a.x * a.y, l[4], l[7], l[8], l[9], l[11]);
    float2 dir = acc.xy;
    float d2 = dot(dir, dir);
    dir = d2 < DIRECTION_FLOOR ? float2(1.0, 0.0) : dir * rsqrt(d2);
    float edge = acc.z * 0.5;
    edge *= edge;
    float stretch = 1.0 / max(abs(dir.x), abs(dir.y));
    float2 axes = float2(1.0 + (stretch - 1.0) * edge, 1.0 - 0.5 * edge);
    float lobe = LOBE_FLAT + (LOBE_EDGE - LOBE_FLAT) * edge;
    float reach = 1.0 / lobe;
    float3 sum = float3(0.0);
    float total = 0.0;
    for (int i = 0; i < 12; i++) {
        float2 off = float2(TAPS[i]) - a;
        float2 v = float2(dot(off, dir), dot(off, float2(-dir.y, dir.x))) * axes;
        float r2 = min(dot(v, v), reach);
        float window = WINDOW * r2 - 1.0;
        window = 25.0 / 16.0 * window * window - 9.0 / 16.0;
        float shape = lobe * r2 - 1.0;
        float w = window * shape * shape;
        sum += c[i] * w;
        total += w;
    }
    float3 lo = min(min(c[3], c[4]), min(c[7], c[8]));
    float3 hi = max(max(c[3], c[4]), max(c[7], c[8]));
    output.write(float4(clamp(sum / total, lo, hi), 1.0), gid);
}

// The clarity's local mean: mip level CLARITY_LEVEL of the deblocked picture's luma (PearlFilter.Mip.of), one texel of
// `mean` (floor(w/4) x floor(h/4), at least 1 x 1) per thread.
kernel void pearlMean(texture2d<float, access::read> source [[texture(0)]],
                      texture2d<float, access::write> mean [[texture(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= mean.get_width() || gid.y >= mean.get_height()) return;
    int2 size = int2(source.get_width(), source.get_height());
    mean.write(float4(meanLuma(source, size, int2(gid)), 0.0, 0.0, 1.0), gid);
}

// The detail step on the deblocked picture: Sharpen only's contrast-adaptive sharpen at `detail.x` (the strength), then
// the clarity lift of the result's luma against the local mean (`mean`, read bilinearly with the edge texel repeated),
// soft-limited by CLARITY_KNEE, at `detail.y` (the amount) and added to R, G and B alike; both faded in by the noise gate
// of the five-pixel luma range (PearlFilter.detail).
kernel void pearlDetail(texture2d<float, access::read> source [[texture(0)]],
                        texture2d<float, access::read> mean [[texture(1)]],
                        texture2d<float, access::write> detailed [[texture(2)]],
                        constant float2 &detail [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(source.get_width(), source.get_height());
    if (int(gid.x) >= size.x || int(gid.y) >= size.y) return;
    int x = int(gid.x), y = int(gid.y);
    float3 e = at(source, x, y, size), b = at(source, x, y - 1, size), d = at(source, x - 1, y, size);
    float3 f = at(source, x + 1, y, size), h = at(source, x, y + 1, size);
    float le = dot(e, LUMA), lb = dot(b, LUMA), ld = dot(d, LUMA), lf = dot(f, LUMA), lh = dot(h, LUMA);
    float g = smoothstep(GATE_LOW, GATE_HIGH, max(max(max(le, lb), max(ld, lf)), lh) - min(min(min(le, lb), min(ld, lf)), lh));
    float3 mn = min(min(min(d, e), min(f, b)), h), mx = max(max(max(d, e), max(f, b)), h);
    float3 amp = sqrt(clamp(min(mn, 1.0 - mx) / max(mx, float3(MIN_MAX)), 0.0, 1.0));
    float3 w = -amp * (MAX_PEAK * sqrt(detail.x));
    float3 cas = clamp(((b + d + f + h) * w + e) / (1.0 + 4.0 * w), 0.0, 1.0);
    float3 o = e + (cas - e) * g;
    // Mip.sample at the pixel's centre
    int2 ms = int2(mean.get_width(), mean.get_height());
    float sx = (float(x) + 0.5) / float(size.x) * float(ms.x) - 0.5, sy = (float(y) + 0.5) / float(size.y) * float(ms.y) - 0.5;
    int mx0 = int(floor(sx)), my0 = int(floor(sy));
    float ax = sx - float(mx0), ay = sy - float(my0);
    int2 lo = clamp(int2(mx0, my0), int2(0), ms - 1), hi = clamp(int2(mx0 + 1, my0 + 1), int2(0), ms - 1);
    float m00 = mean.read(uint2(lo.x, lo.y)).r, m10 = mean.read(uint2(hi.x, lo.y)).r;
    float m01 = mean.read(uint2(lo.x, hi.y)).r, m11 = mean.read(uint2(hi.x, hi.y)).r;
    float top = m00 + (m10 - m00) * ax, bottom = m01 + (m11 - m01) * ax;
    float diff = dot(o, LUMA) - (top + (bottom - top) * ay);
    o += detail.y * diff / (1.0 + abs(diff) / CLARITY_KNEE) * g;
    detailed.write(float4(clamp(o, 0.0, 1.0), 1.0), gid);
}
