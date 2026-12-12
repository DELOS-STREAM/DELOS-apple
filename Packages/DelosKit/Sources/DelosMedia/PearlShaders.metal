// Pearl's maths are those of Android's highp GLSL and of the reference: no reassociation, IEEE powers and logarithms. Fast
// math (the compiler's default) moved single pixels by up to 4e-4 against the reference. Divisions and square roots take
// the fast variants by name (fast::divide, fast::sqrt, fast::rsqrt; a few units in the last place, as GLSL's highp ones):
// the IEEE ones cost the upscale and the detail pass over a quarter of their GPU time, and the whole chain stays within
// 6e-5 of the reference (1.7e-3 at the starved end of the bit-rate input, as before).
#pragma METAL fp math_mode(safe)
#include <metal_stdlib>
using namespace metal;

// DELOS Pearl's compute passes, ported from DELOS for Android's pearl_deblock.frag, pearl_net_features.frag,
// pearl_net_context.frag, pearl_net_heads.frag, pearl_smooth.frag, pearl_detail.frag and pearl_upscale.frag (issue #116).
// PearlFilter.swift and PearlNet.swift are their CPU reference and explain the constants; keep them in step. Values stay in
// the stream's encoding (SDR gamma or HDR code values), per colour channel. The stream picture's top row is the texture's
// first row (the conversion draws it upright), so the block grid starts at row 0 and the net's textures need no flip.

namespace pearl {

// MARK: Deblocking, at the stream's size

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

// The pixel's role at the borders along one axis, by its picture position v in a picture n long: 1 when it is p0 (the last
// pixel before a border, up to the second last pixel's border), -1 when it is q0, 0 elsewhere
static inline float side(int v, int n) {
    int m = v % BLOCK;
    return m == BLOCK - 1 && v + 1 <= n - 2 ? 1.0 : m == 0 && v >= BLOCK && v <= n - 2 ? -1.0 : 0.0;
}

// The pixel once the vertical borders (between columns 8k-1 and 8k, up to the second last column) are smoothed. Every
// pixel runs the same code on the four pixels p1 p0 q0 q1 of its border, the pixel at p0 or q0 (Android's
// pearl_deblock.frag): a SIMD group always straddles the grid, so branches would make it run every path. At no border the
// pixel is p0 and the others do not count (0 x the shift).
static inline float3 acrossColumns(texture2d<float, access::read> source, int x, int y, int2 size) {
    float sx = side(x, size.x);
    int first = x - (sx < 0.0 ? 2 : 1);
    float3 p1 = at(source, first, y, size), p0 = at(source, first + 1, y, size);
    float3 q0 = at(source, first + 2, y, size), q1 = at(source, first + 3, y, size);
    return (sx < 0.0 ? q0 : p0) + sx * borderShift(p1, p0, q0, q1);
}

// MARK: Edge-adaptive upscale, at the target's size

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
    float ex = min(1.0, fast::divide(abs(gx), max(max(abs(right - centre), abs(centre - left)), RATIO_FLOOR)));
    float ey = min(1.0, fast::divide(abs(gy), max(max(abs(down - centre), abs(centre - up)), RATIO_FLOOR)));
    acc += float3(gx, gy, ex * ex + ey * ey) * w;
}

// MARK: Detail (sharpen, clarity and residual behind the noise gate), at the stream's size

constant float GATE_LOW = 0.00392156862745098;
constant float GATE_HIGH = 0.023529411764705882;
// PearlFilter.maxPeak and PearlFilter.minMax: the sharpen is Sharpen only's filter (casFragment)
constant float MAX_PEAK = 0.2;
constant float MIN_MAX = 0.0001;
constant int CLARITY_LEVEL = 2;
constant float CLARITY_KNEE = 0.06;
// PearlNet's bounds of the parameter maps and the Sharpness setting's increments
constant float DETAIL_MAX = 1.4;
constant float GATE_SCALE = 4.0;
constant float CLARITY_MAX = 0.8;
constant float RESIDUAL_MAX = 0.023529411764705882;
constant float SHARPNESS_DETAIL = 0.3;
constant float SHARPNESS_CLARITY = 0.15;

// MARK: Smoothing, at the stream's size

constant float DEBLOCK_MAX = 2.0;
constant float SMOOTH_MAX = 1.0;

// MARK: The net, at half the stream's size

constant int FEATURES = 10;
constant float FEATURE_SCALE = 16.0;
constant int GRID = 4;
// The most channels and heads the kernels hold (PearlNet.maxChannels; PearlNet.parameterCount + residualCount)
constant int MAX_CHANNELS = 8;
constant int MAX_HEADS = 9;
// The net's channels and heads (PearlNet.channels, PearlNet.headCount), set when the pipelines are made
constant int CHANNELS [[function_constant(0)]];
constant int HEADS [[function_constant(1)]];
// The weights in their constant buffer (PearlNet.constants): each layer's weights row by row, then its biases; layer 1 has
// the features' columns only and no bias: its bias, with the stream's bit rate and the upscale's scale folded in, comes per
// frame (PearlNet.l1Bias)
#define L1_WEIGHT 0
#define DW2_WEIGHT (L1_WEIGHT + CHANNELS * FEATURES)
#define DW2_BIAS (DW2_WEIGHT + CHANNELS * 9)
#define PW2_WEIGHT (DW2_BIAS + CHANNELS)
#define PW2_BIAS (PW2_WEIGHT + CHANNELS * CHANNELS)
#define DW3_WEIGHT (PW2_BIAS + CHANNELS)
#define DW3_BIAS (DW3_WEIGHT + CHANNELS * 9)
#define HEAD_WEIGHT (DW3_BIAS + CHANNELS)
#define HEAD_BIAS (HEAD_WEIGHT + HEADS * CHANNELS)

// The heads' squeezes take the GPU's fast exponentials (a few units in the last place, as GLSL's highp ones): they shape
// strengths, not the picture's values
static inline float sigmoid(float z) { return fast::divide(1.0, 1.0 + fast::exp(-z)); }

// tanh of a head; the clamp keeps it finite on large inputs (tanh(10) is 1 in float)
static inline float squash(float z) { return fast::tanh(clamp(z, -10.0, 10.0)); }

// A bilinear read of `t` (a smaller picture over the same area, the edge repeated) at the centre of the picture pixel p of a
// picture of `size` (PearlFilter.bilinear, PearlFilter.Mip.sample)
static inline float4 bilinear(texture2d<float, access::read> t, int2 size, int2 p) {
    int2 small = int2(t.get_width(), t.get_height());
    float2 s = fast::divide(float2(p) + 0.5, float2(size)) * float2(small) - 0.5;
    float2 base = floor(s);
    float2 a = s - base;
    int2 lo = clamp(int2(base), int2(0), small - 1), hi = clamp(int2(base) + 1, int2(0), small - 1);
    float4 t00 = t.read(uint2(lo.x, lo.y)), t10 = t.read(uint2(hi.x, lo.y));
    float4 t01 = t.read(uint2(lo.x, hi.y)), t11 = t.read(uint2(hi.x, hi.y));
    float4 top = t00 + (t10 - t00) * a.x, bottom = t01 + (t11 - t01) * a.x;
    return top + (bottom - top) * a.y;
}

// The features of the deblocked picture's 2x2 block at half-size pixel q (PearlNet.features): the 4x4 window around the
// block, the edge repeated (picture columns and rows 2q - 1 ... 2q + 2); on an odd last column (row) the block's second
// pixel is its first one again. `mean`: the deblocked picture's local mean (mip level CLARITY_LEVEL of its luma).
static inline void features(texture2d<float, access::read> deblocked, texture2d<float, access::read> mean, int2 size, int2 q,
                            float hdr, thread float *f) {
    float l[16];
    for (int j = 0; j < 4; j++) {
        int y = clamp(2 * q.y - 1 + j, 0, size.y - 1);
        for (int i = 0; i < 4; i++) l[j * 4 + i] = dot(at(deblocked, 2 * q.x - 1 + i, y, size), LUMA);
    }
    int lastColumn = 1 + min(1, size.x - 1 - 2 * q.x), lastRow = 1 + min(1, size.y - 1 - 2 * q.y);
    float mu = 0.0, range = 0.0, detail = 0.0;
    for (int k = 0; k < 4; k++) {
        int wx = (k & 1) == 0 ? 1 : lastColumn, wy = (k >> 1) == 0 ? 1 : lastRow;
        float e = l[wy * 4 + wx], b = l[(wy - 1) * 4 + wx], d = l[wy * 4 + wx - 1], r = l[wy * 4 + wx + 1], h = l[(wy + 1) * 4 + wx];
        f[k] = e;
        mu += e * 0.25;
        range = max(range, max(max(max(e, b), max(d, r)), h) - min(min(min(e, b), min(d, r)), h));
        detail += abs(e - bilinear(mean, size, min(2 * q + int2(k & 1, k >> 1), size - 1)).r) * 0.25;
    }
    for (int k = 0; k < 4; k++) f[k] = (f[k] - mu) * FEATURE_SCALE;
    f[4] = mu;
    f[5] = range * FEATURE_SCALE;
    f[6] = detail * FEATURE_SCALE;
    f[7] = (q.x % GRID) % 3 == 0 ? 1.0 : 0.0;
    f[8] = (q.y % GRID) % 3 == 0 ? 1.0 : 0.0;
    f[9] = hdr;
}

// The net's first 1x1 layer with ReLU, its bias that of the frame
static inline void layer1(constant float *weights, constant float *bias, thread const float *f, thread float *a) {
    for (int o = 0; o < CHANNELS; o++) {
        float v = bias[o];
        for (int k = 0; k < FEATURES; k++) v += weights[L1_WEIGHT + o * FEATURES + k] * f[k];
        a[o] = max(v, 0.0);
    }
}

// The second 1x1 layer with ReLU on the depthwise 3x3's output d
static inline void layer2(constant float *weights, thread const float *d, thread float *b) {
    for (int o = 0; o < CHANNELS; o++) {
        float v = weights[PW2_BIAS + o];
        for (int k = 0; k < CHANNELS; k++) v += weights[PW2_WEIGHT + o * CHANNELS + k] * d[k];
        b[o] = max(v, 0.0);
    }
}

// The 1x1 heads, raw, on the dilated depthwise 3x3's output d (ReLU first); heads the net lacks stay 0
static inline void heads(constant float *weights, thread const float *d, thread float *z) {
    for (int o = 0; o < MAX_HEADS; o++) z[o] = 0.0;
    for (int o = 0; o < HEADS; o++) {
        float v = weights[HEAD_BIAS + o];
        for (int k = 0; k < CHANNELS; k++) v += weights[HEAD_WEIGHT + o * CHANNELS + k] * max(d[k], 0.0);
        z[o] = v;
    }
}

// MARK: The clarity's local mean

// One texel of the next mip level of a luma level of size `size` (`level(q)` reads it): the mean of the 2x2 below it,
// an odd last row or column left out (PearlFilter.Mip.of)
#define PEARL_MIP_TEXEL(level, size, q) \
    ((level(min(2 * (q), (size) - 1)) + level(int2(min(2 * (q).x + 1, (size).x - 1), min(2 * (q).y, (size).y - 1))) \
      + level(int2(min(2 * (q).x, (size).x - 1), min(2 * (q).y + 1, (size).y - 1))) + level(min(2 * (q) + 1, (size) - 1))) * 0.25)

// The stream pixels a threadgroup of pearlDeblock and pearlSmooth writes: TILE x TILE, one per thread. A tile starts on the
// 8 px grid and holds whole 4x4 blocks of the clarity's mean.
constant int TILE = 16;

// The mean's texels of the tile at `origin`: mip level CLARITY_LEVEL (2) of the picture's luma (PearlFilter.Mip.of), sizes
// halved and rounded down (at least 1) per level, from the tile's lumas `luma` (TILE x TILE, row by row). A texel's 2x2 of
// 2x2 lies in the tile; the reads an odd last row or column clamps to the picture's last one stay in it (the tile is the
// picture's first then).
static_assert(CLARITY_LEVEL == 2 && TILE % 4 == 0, "tileMean makes two levels of whole 4x4 blocks");
static inline void tileMean(threadgroup const float *luma, int2 origin, int2 size, texture2d<float, access::write> mean,
                            uint index) {
    constexpr int TEXELS = TILE / 4;
    if (index >= TEXELS * TEXELS) return;
    int2 q = origin / 4 + int2(index % TEXELS, index / TEXELS);
    if (q.x >= int(mean.get_width()) || q.y >= int(mean.get_height())) return;
    int2 size1 = max(int2(1), size / 2);
    auto level0 = [&](int2 p) { p -= origin; return luma[p.y * TILE + p.x]; };
    auto level1 = [&](int2 p) { return PEARL_MIP_TEXEL(level0, size, p); };
    mean.write(float4(PEARL_MIP_TEXEL(level1, size1, q), 0.0, 0.0, 1.0), uint2(q));
}

} // namespace pearl

using namespace pearl;

// Smooths the decoder's 8 px block borders where the picture is flat on both sides and the step is small (a block edge,
// not a real edge): vertical borders first, then horizontal ones on that result, as PearlFilter.deblock does. A threadgroup
// smooths the vertical borders of its tile and the two rows above and below it into threadgroup memory, then the
// horizontal ones from there; it then writes the tile's part of the deblocked picture's local mean (the net's features),
// from the deblocked values before they are stored (Android: glGenerateMipmap of the stored picture).
kernel void pearlDeblock(texture2d<float, access::read> source [[texture(0)]],
                         texture2d<float, access::write> deblocked [[texture(1)]],
                         texture2d<float, access::write> mean [[texture(2)]],
                         uint2 group [[threadgroup_position_in_grid]],
                         uint2 local [[thread_position_in_threadgroup]],
                         uint index [[thread_index_in_threadgroup]]) {
    threadgroup float3 across[(TILE + 4) * TILE];
    threadgroup float luma[TILE * TILE];
    int2 size = int2(source.get_width(), source.get_height());
    int2 origin = int2(group) * TILE;
    int x = origin.x + int(local.x), y = origin.y + int(local.y);
    for (int r = int(local.y); r < TILE + 4; r += TILE)
        across[r * TILE + local.x] = acrossColumns(source, x, origin.y - 2 + r, size);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    // The pixel's column in the four rows p1 p0 q0 q1 of its horizontal border, as across columns
    float sy = side(y, size.y);
    int first = (y - (sy < 0.0 ? 2 : 1) - origin.y + 2) * TILE + int(local.x);
    float3 p1 = across[first], p0 = across[first + TILE], q0 = across[first + 2 * TILE], q1 = across[first + 3 * TILE];
    float3 c = (sy < 0.0 ? q0 : p0) + sy * borderShift(p1, p0, q0, q1);
    if (x < size.x && y < size.y) deblocked.write(float4(c, 1.0), uint2(x, y));
    luma[local.y * TILE + local.x] = dot(c, LUMA);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    tileMean(luma, origin, size, mean, index);
}

// The net, pass 1 of 3, at half the stream's size: the features of the deblocked picture's 2x2 block, then the first 1x1
// layer with ReLU into `channels0` and `channels1` (channels 0-3 and 4-7)
kernel void pearlNetFeatures(texture2d<float, access::read> deblocked [[texture(0)]],
                             texture2d<float, access::read> mean [[texture(1)]],
                             texture2d<float, access::write> channels0 [[texture(2)]],
                             texture2d<float, access::write> channels1 [[texture(3)]],
                             constant float &hdr [[buffer(0)]],
                             constant float *weights [[buffer(1)]],
                             constant float *l1Bias [[buffer(2)]],
                             uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= channels0.get_width() || gid.y >= channels0.get_height()) return;
    float f[FEATURES], a[MAX_CHANNELS] = {0.0};
    features(deblocked, mean, int2(deblocked.get_width(), deblocked.get_height()), int2(gid), hdr, f);
    layer1(weights, l1Bias, f, a);
    channels0.write(float4(a[0], a[1], a[2], a[3]), gid);
    channels1.write(float4(a[4], a[5], a[6], a[7]), gid);
}

// The net, pass 2 of 3: the depthwise 3x3 layer (the edge repeated), the 1x1 layer, ReLU
kernel void pearlNetContext(texture2d<float, access::read> layer0 [[texture(0)]],
                            texture2d<float, access::read> layer1 [[texture(1)]],
                            texture2d<float, access::write> out0 [[texture(2)]],
                            texture2d<float, access::write> out1 [[texture(3)]],
                            constant float *weights [[buffer(1)]],
                            uint2 gid [[thread_position_in_grid]]) {
    int2 last = int2(layer0.get_width(), layer0.get_height()) - 1;
    if (int(gid.x) > last.x || int(gid.y) > last.y) return;
    float d[MAX_CHANNELS], b[MAX_CHANNELS] = {0.0};
    for (int o = 0; o < CHANNELS; o++) d[o] = weights[DW2_BIAS + o];
    for (int ky = 0; ky < 3; ky++)
        for (int kx = 0; kx < 3; kx++) {
            uint2 p = uint2(clamp(int2(gid) + int2(kx - 1, ky - 1), int2(0), last));
            float4 c0 = layer0.read(p), c1 = layer1.read(p);
            float v[8] = {c0.x, c0.y, c0.z, c0.w, c1.x, c1.y, c1.z, c1.w};
            for (int o = 0; o < CHANNELS; o++) d[o] += weights[DW2_WEIGHT + o * 9 + ky * 3 + kx] * v[o];
        }
    layer2(weights, d, b);
    out0.write(float4(b[0], b[1], b[2], b[3]), gid);
    out1.write(float4(b[4], b[5], b[6], b[7]), gid);
}

// The net, pass 3 of 3: the depthwise 3x3 layer with its taps two pixels apart, ReLU, the 1x1 heads, raw: heads 0-1
// (deblock, smoothing) to `mixing` for the smoothing pass, 2-4 (detail strength, gate scale, clarity) to `strengths` and
// 5-8 (the residual of the block's four pixels, top left first, row by row; zero without the residual heads) to `residual`
// for the detail pass (Android: heads 0-3, 4 and 5-8 in three RGBA16F targets)
kernel void pearlNetHeads(texture2d<float, access::read> layer0 [[texture(0)]],
                          texture2d<float, access::read> layer1 [[texture(1)]],
                          texture2d<float, access::write> mixing [[texture(2)]],
                          texture2d<float, access::write> strengths [[texture(3)]],
                          texture2d<float, access::write> residual [[texture(4)]],
                          constant float *weights [[buffer(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    int2 last = int2(layer0.get_width(), layer0.get_height()) - 1;
    if (int(gid.x) > last.x || int(gid.y) > last.y) return;
    float d[MAX_CHANNELS], z[MAX_HEADS];
    for (int o = 0; o < CHANNELS; o++) d[o] = weights[DW3_BIAS + o];
    for (int ky = 0; ky < 3; ky++)
        for (int kx = 0; kx < 3; kx++) {
            uint2 p = uint2(clamp(int2(gid) + 2 * int2(kx - 1, ky - 1), int2(0), last));
            float4 c0 = layer0.read(p), c1 = layer1.read(p);
            float v[8] = {c0.x, c0.y, c0.z, c0.w, c1.x, c1.y, c1.z, c1.w};
            for (int o = 0; o < CHANNELS; o++) d[o] += weights[DW3_WEIGHT + o * 9 + ky * 3 + kx] * v[o];
        }
    heads(weights, d, z);
    mixing.write(float4(z[0], z[1], 0.0, 0.0), gid);
    strengths.write(float4(z[2], z[3], z[4], 0.0), gid);
    residual.write(float4(z[5], z[6], z[7], z[8]), gid);
}

// The smoothing, at the stream's size: the deblocked picture mixed into the stream picture by the net's deblock map, then
// a 3x3 blur (1 2 1 by 1 2 1, the edge repeated) of that mixed in by the net's smoothing map (PearlFilter.smooth). A
// threadgroup mixes its tile and the ring of pixels around it once into threadgroup memory, reading the net's maps once
// per pixel (the deblock map next to the grid's borders, the smoothing map for the tile's own pixels), blurs from there,
// then writes the tile's part of the smoothed picture's local mean (the clarity's), from the smoothed values before they
// are stored (Android: glGenerateMipmap of the stored picture).
kernel void pearlSmooth(texture2d<float, access::read> source [[texture(0)]],
                        texture2d<float, access::read> deblocked [[texture(1)]],
                        texture2d<float, access::read> mixing [[texture(2)]],
                        texture2d<float, access::write> smoothed [[texture(3)]],
                        texture2d<float, access::write> mean [[texture(4)]],
                        uint2 group [[threadgroup_position_in_grid]],
                        uint2 local [[thread_position_in_threadgroup]],
                        uint index [[thread_index_in_threadgroup]]) {
    constexpr int M = TILE + 2;
    threadgroup float3 tile[M * M];
    threadgroup float smoothing[TILE * TILE];
    threadgroup float luma[TILE * TILE];
    int2 size = int2(source.get_width(), source.get_height());
    int2 origin = int2(group) * TILE;
    // The stream picture with the deblocking mixed in by the net's deblock map, the edge repeated. Away from the grid's
    // borders the deblocked picture is the stream picture itself, whatever the mix: the map is read only next to a border.
    for (int i = int(index); i < M * M; i += TILE * TILE) {
        int2 t = int2(i % M, i / M) - 1;
        int2 p = clamp(origin + t, int2(0), size - 1), m = p % BLOCK;
        bool own = all(t >= 0) && all(t < TILE), border = m.x == 0 || m.x == BLOCK - 1 || m.y == 0 || m.y == BLOCK - 1;
        float2 z = own || border ? bilinear(mixing, size, p).xy : float2(0.0);
        float3 d = deblocked.read(uint2(p)).rgb;
        if (border) {
            float3 s = source.read(uint2(p)).rgb;
            d = s + DEBLOCK_MAX * sigmoid(z.x) * (d - s);
        }
        tile[i] = d;
        if (own) smoothing[t.y * TILE + t.x] = z.y;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int2 q = origin + int2(local);
    float3 o = float3(0.0);
    if (all(q < size)) {
        int centre = (int(local.y) + 1) * M + int(local.x) + 1;
        float3 e = tile[centre], blur = float3(0.0);
        for (int dy = -1; dy <= 1; dy++)
            for (int dx = -1; dx <= 1; dx++) blur += tile[centre + dy * M + dx] * float((2 - abs(dx)) * (2 - abs(dy)));
        float m = SMOOTH_MAX * sigmoid(smoothing[local.y * TILE + local.x]);
        o = e + m * (blur / 16.0 - e);
        smoothed.write(float4(o, 1.0), uint2(q));
    }
    luma[local.y * TILE + local.x] = dot(o, LUMA);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    tileMean(luma, origin, size, mean, index);
}

// The detail step on the smoothed picture: Sharpen only's contrast-adaptive sharpen at the net's strength, then the
// clarity lift of the result's luma against the local mean (`mean`, read bilinearly with the edge texel repeated),
// soft-limited by CLARITY_KNEE and added to R, G and B alike; both faded in by the noise gate of the five-pixel luma range,
// its thresholds scaled by the net's gate map; then the net's residual (PearlFilter.detail, PearlNet.params). `sharpness`:
// the Sharpness setting, 0-1, added to the net's strength and clarity.
kernel void pearlDetail(texture2d<float, access::read> source [[texture(0)]],
                        texture2d<float, access::read> mean [[texture(1)]],
                        texture2d<float, access::read> strengths [[texture(2)]],
                        texture2d<float, access::read> residual [[texture(3)]],
                        texture2d<float, access::write> detailed [[texture(4)]],
                        constant float &sharpness [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(source.get_width(), source.get_height());
    int2 q = int2(gid);
    if (any(q >= size)) return;
    float4 z = bilinear(strengths, size, q);
    float strength = min(DETAIL_MAX * sigmoid(z.x) + SHARPNESS_DETAIL * sharpness, DETAIL_MAX);
    // GATE_SCALE ^ tanh: 4^t is 2^(2t), exactly
    float gateScale = exp2(log2(GATE_SCALE) * squash(z.y));
    float amount = CLARITY_MAX * sigmoid(z.z) + SHARPNESS_CLARITY * sharpness;
    float4 r = residual.read(uint2(q / 2));
    int k = 2 * (q.y & 1) + (q.x & 1);
    float rho = RESIDUAL_MAX * squash(k == 0 ? r.x : k == 1 ? r.y : k == 2 ? r.z : r.w);

    int x = q.x, y = q.y;
    float3 e = at(source, x, y, size), b = at(source, x, y - 1, size), d = at(source, x - 1, y, size);
    float3 f = at(source, x + 1, y, size), h = at(source, x, y + 1, size);
    float le = dot(e, LUMA), lb = dot(b, LUMA), ld = dot(d, LUMA), lf = dot(f, LUMA), lh = dot(h, LUMA);
    float range = max(max(max(le, lb), max(ld, lf)), lh) - min(min(min(le, lb), min(ld, lf)), lh);
    float g = smoothstep(GATE_LOW * gateScale, GATE_HIGH * gateScale, range);
    float3 mn = min(min(min(d, e), min(f, b)), h), mx = max(max(max(d, e), max(f, b)), h);
    float3 amp = fast::sqrt(clamp(fast::divide(min(mn, 1.0 - mx), max(mx, float3(MIN_MAX))), 0.0, 1.0));
    float3 w = -amp * (MAX_PEAK * fast::sqrt(strength));
    float3 cas = clamp(fast::divide((b + d + f + h) * w + e, 1.0 + 4.0 * w), 0.0, 1.0);
    float3 o = e + (cas - e) * g;
    float diff = dot(o, LUMA) - bilinear(mean, size, q).r;
    o += amount * fast::divide(diff, 1.0 + fast::divide(abs(diff), CLARITY_KNEE)) * g + rho;
    detailed.write(float4(clamp(o, 0.0, 1.0), 1.0), gid);
}

// The edge-adaptive upscale of the detailed picture into the output: twelve source pixels around the 2x2 quad of the target position;
// the gradient of a cheap luma gives the edge's direction and how much of an edge it is, the Lanczos-2-like kernel
// narrows across the edge and lengthens along it, and the result is clamped to the quad's range so this pass never rings
// (PearlFilter.upscalePixel). `scale`: the source size over the target size, target pixel centres on source pixel centres.
// `T` holds the taps' offsets in the kernel's frame and the kernel's weights: `pearlUpscale` in float for a float picture
// (the tests' exact comparison), `pearlUpscaleHalf` in half for the app's 8-bit and half-float pictures (Android: mediump;
// 14 % less GPU time). The colours and their sum stay in float (in half no faster, 4-5 dB further from the reference for
// 8-bit pictures), and so does the edge analysis: its gradients and floors would underflow in half.
template <typename T>
static void upscale(texture2d<float, access::read> source, texture2d<float, access::write> output, float2 scale, uint2 gid) {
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
    dir = d2 < DIRECTION_FLOOR ? float2(1.0, 0.0) : dir * fast::rsqrt(d2);
    float edge = acc.z * 0.5;
    edge *= edge;
    float stretch = fast::divide(1.0, max(abs(dir.x), abs(dir.y)));
    float2 axes = float2(1.0 + (stretch - 1.0) * edge, 1.0 - 0.5 * edge);
    float lobe = LOBE_FLAT + (LOBE_EDGE - LOBE_FLAT) * edge;
    float reach = fast::divide(1.0, lobe);
    // A tap's offset from the position in the kernel's frame (along the edge, across it), scaled by its axes: linear in
    // the tap's whole-pixel offset, so each tap adds multiples of ex and ey to that of the base pixel
    float2 along = dir * axes.x, across = float2(-dir.y, dir.x) * axes.y;
    vec<T, 2> ex = vec<T, 2>(along.x, across.x), ey = vec<T, 2>(along.y, across.y);
    vec<T, 2> origin = -(T(a.x) * ex + T(a.y) * ey);
    T lobeT = T(lobe), reachT = T(reach);
    float3 sum = float3(0.0);
    float total = 0.0;
    for (int i = 0; i < 12; i++) {
        vec<T, 2> v = origin + T(TAPS[i].x) * ex + T(TAPS[i].y) * ey;
        T r2 = min(dot(v, v), reachT);
        T window = T(WINDOW) * r2 - T(1.0);
        window = T(25.0 / 16.0) * window * window - T(9.0 / 16.0);
        T shape = lobeT * r2 - T(1.0);
        T w = window * shape * shape;
        sum += c[i] * float(w);
        total += float(w);
    }
    float3 lo = min(min(c[3], c[4]), min(c[7], c[8]));
    float3 hi = max(max(c[3], c[4]), max(c[7], c[8]));
    output.write(float4(clamp(fast::divide(sum, float3(total)), lo, hi), 1.0), gid);
}

kernel void pearlUpscale(texture2d<float, access::read> source [[texture(0)]],
                         texture2d<float, access::write> output [[texture(1)]],
                         constant float2 &scale [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    upscale<float>(source, output, scale, gid);
}

kernel void pearlUpscaleHalf(texture2d<float, access::read> source [[texture(0)]],
                             texture2d<float, access::write> output [[texture(1)]],
                             constant float2 &scale [[buffer(0)]],
                             uint2 gid [[thread_position_in_grid]]) {
    upscale<half>(source, output, scale, gid);
}
