// Pearl's maths are those of Android's highp GLSL and of the reference: no reassociation, IEEE powers and logarithms. Fast
// math (the compiler's default) moved single pixels by up to 4e-4 against the reference. Divisions and square roots take
// the fast variants by name (fast::divide, fast::sqrt, fast::rsqrt; a few units in the last place, as GLSL's highp ones):
// the IEEE ones cost the upscale and the detail pass over a quarter of their GPU time, and the whole chain stays within
// 6e-5 of the reference (1.7e-3 at the starved end of the bit-rate input, as before).
#pragma METAL fp math_mode(safe)
#include <metal_stdlib>
using namespace metal;

// DELOS Pearl's compute passes, ported from DELOS for Android's pearl_deblock.frag, pearl_net_features.frag,
// pearl_net_context.frag, pearl_net_heads.frag, pearl_mix.frag, pearl_cdef_stats.frag, pearl_cdef_dir.frag,
// pearl_smooth.frag, pearl_change.frag, pearl_detail.frag, pearl_carry.frag, pearl_grain_measure.frag,
// pearl_grain_detect.frag and pearl_upscale.frag (issue #116). PearlFilter.swift, PearlNet.swift and PearlSteps.swift are
// their CPU reference and explain the constants; keep them in step. Values stay in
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

// How far p0 moves towards q0 (and q0 back towards p0) across the border p1 p0 | q0 q1; zero unless it is a block edge.
// `scale`: the three limits' scale (PearlSteps.qpScale: the picture's quantiser against the stream's; 1 while that is off)
static inline float3 borderShift(float3 p1, float3 p0, float3 q0, float3 q1, float scale) {
    float lp1 = dot(p1, LUMA), lp0 = dot(p0, LUMA), lq0 = dot(q0, LUMA), lq1 = dot(q1, LUMA);
    float edge = BLOCK_STEP * scale, flatness = BLOCK_FLAT * scale, most = BLOCK_SHIFT * scale;
    bool blockEdge = abs(lp0 - lq0) < edge && abs(lp1 - lp0) < flatness && abs(lq1 - lq0) < flatness;
    return blockEdge ? clamp(((q0 - p0) * 4.0 + (p1 - q1)) * 0.125, -most, most) : float3(0.0);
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
static inline float3 acrossColumns(texture2d<float, access::read> source, int x, int y, int2 size, float scale) {
    float sx = side(x, size.x);
    int first = x - (sx < 0.0 ? 2 : 1);
    float3 p1 = at(source, first, y, size), p0 = at(source, first + 1, y, size);
    float3 q0 = at(source, first + 2, y, size), q1 = at(source, first + 3, y, size);
    return (sx < 0.0 ? q0 : p0) + sx * borderShift(p1, p0, q0, q1, scale);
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

// MARK: The steps around the net (PearlSteps)

constant int CDEF_BLOCK = 8;
constant int CDEF_CELL = 4;
constant float CDEF_SECONDARY = 0.25;
constant float CDEF_DAMPING = 4.0;
constant float CDEF_EDGE_LO = 0.08;
constant float CDEF_EDGE_HI = 0.2;
// The eight directions' taps at distance 1 and 2: dy1, dx1, dy2, dx2 (picture rows down)
constant int4 CDEF_DIRS[8] = {int4(-1, 1, -2, 2), int4(0, 1, -1, 2), int4(0, 1, 0, 2), int4(0, 1, 1, 2),
        int4(1, 1, 2, 2), int4(1, 0, 2, 1), int4(1, 0, 2, 0), int4(1, 0, 2, -1)};
constant float CARRY_LIMIT = 0.03137254901960784;
constant float CARRY_ENERGY_LO = 1.1;
constant float CARRY_ENERGY_HI = 1.6;
constant float CARRY_FLOOR = 0.0001;
constant float DEBAND_RADIUS = 8.0;
constant float DEBAND_DITHER = 0.00196078431372549;
constant float GRAIN_MID_LO = 0.0058823529411764705;
constant float GRAIN_MID_HI = 0.0196078431372549;
constant float GRAIN_RATIO_LO = 0.35;
constant float GRAIN_RATIO_HI = 0.75;
constant float GRAIN_EDGE_LO = 0.08;
constant float GRAIN_EDGE_HI = 0.2;
constant float GRAIN_FLOOR = 0.0001;
constant int GRAIN_TILE = 64;
constant float GRAIN_DARK_LO = 0.03;
constant float GRAIN_DARK_HI = 0.15;
// Deband and grain are compiled in only while on (PearlSteps.debandK, PearlSteps.grainAmplitude: 0), as Android defines
// PEARL_DEBAND and PEARL_GRAIN only then: unused, their code still costs the detail pass registers
constant bool DEBAND [[function_constant(2)]];
constant bool GRAIN [[function_constant(3)]];

// PearlSteps.hash: the fixed pattern of a picture position
static inline uint hash(int2 p, uint salt) {
    uint h = (uint(p.x) * 0x8DA6B343u) ^ (uint(p.y) * 0xD8163841u) ^ (salt * 0xCB1AB31Fu);
    h ^= h >> 16u;
    h *= 0x7FEB352Du;
    h ^= h >> 15u;
    h *= 0x846CA68Bu;
    return h ^ (h >> 16u);
}

static inline float unit(uint h) { return float(h >> 8u) / 16777216.0; }

// AV1's constrain in 8-bit code values: a difference kept while small, faded out above the strength s (> 0)
static inline float3 constrain(float3 d, float s) {
    int e;
    frexp(max(s, 1.0), e);
    float shift = max(0.0, CDEF_DAMPING - float(e - 1));
    return sign(d) * min(abs(d), max(float3(0.0), s - abs(d) / exp2(shift)));
}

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
                         constant float &qpScale [[buffer(0)]],
                         uint2 group [[threadgroup_position_in_grid]],
                         uint2 local [[thread_position_in_threadgroup]],
                         uint index [[thread_index_in_threadgroup]]) {
    threadgroup float3 across[(TILE + 4) * TILE];
    threadgroup float luma[TILE * TILE];
    int2 size = int2(source.get_width(), source.get_height());
    int2 origin = int2(group) * TILE;
    int x = origin.x + int(local.x), y = origin.y + int(local.y);
    for (int r = int(local.y); r < TILE + 4; r += TILE)
        across[r * TILE + local.x] = acrossColumns(source, x, origin.y - 2 + r, size, qpScale);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    // The pixel's column in the four rows p1 p0 q0 q1 of its horizontal border, as across columns
    float sy = side(y, size.y);
    int first = (y - (sy < 0.0 ? 2 : 1) - origin.y + 2) * TILE + int(local.x);
    float3 p1 = across[first], p0 = across[first + TILE], q0 = across[first + 2 * TILE], q1 = across[first + 3 * TILE];
    float3 c = (sy < 0.0 ? q0 : p0) + sy * borderShift(p1, p0, q0, q1, qpScale);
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

// The deblock mix at picture pixel p (inside the picture): the deblocked picture mixed into the stream picture by the net's
// deblock map (Android pearl_mix.frag, PearlFilter.mix). Away from the grid's borders the deblocked picture is the stream
// picture itself, whatever the mix: the map is read only next to a border.
static inline float3 mixedAt(texture2d<float, access::read> source, texture2d<float, access::read> deblocked,
                             texture2d<float, access::read> mixing, int2 size, int2 p, thread bool &border) {
    int2 m = p % BLOCK;
    border = m.x == 0 || m.x == BLOCK - 1 || m.y == 0 || m.y == BLOCK - 1;
    float3 d = deblocked.read(uint2(p)).rgb;
    if (border) {
        float3 s = source.read(uint2(p)).rgb;
        d = s + DEBLOCK_MAX * sigmoid(bilinear(mixing, size, p).x) * (d - s);
    }
    return d;
}

// The CDEF statistics, per 4x4 cell of the deblock mix (two cells per 8x8 block each way, counted from the picture's top
// left; reads beyond the picture repeat its edge pixel): the luma's minimum and maximum over the cell, and its pixels'
// structure tensor sums (gx^2, gy^2, gx gy of each pixel's gradient at its upper left corner), for pearlCdefDirections.
// A threadgroup makes the deblock mix's lumas of its TILE x TILE pixels and the row and column before them once into
// threadgroup memory (mixedAt, as pearlSmooth makes the mix; Android reads pearl_mix.frag's picture), then one thread per
// cell sums from there (one thread per cell reading its 5x5 cost twice the time). PearlSteps.cdefCodes is the CPU
// reference.
kernel void pearlCdefStats(texture2d<float, access::read> source [[texture(0)]],
                           texture2d<float, access::read> deblocked [[texture(1)]],
                           texture2d<float, access::read> mixing [[texture(2)]],
                           texture2d<float, access::write> stats [[texture(3)]],
                           texture2d<float, access::write> crossTerm [[texture(4)]],
                           uint2 group [[threadgroup_position_in_grid]],
                           uint index [[thread_index_in_threadgroup]]) {
    constexpr int M = TILE + 1, CELLS = TILE / CDEF_CELL;
    threadgroup float lumas[M * M];
    int2 size = int2(source.get_width(), source.get_height());
    int2 origin = int2(group) * TILE - 1;
    bool border;
    for (int i = int(index); i < M * M; i += TILE * TILE) {
        int2 p = clamp(origin + int2(i % M, i / M), int2(0), size - 1);
        lumas[i] = dot(mixedAt(source, deblocked, mixing, size, p, border), LUMA);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (index >= uint(CELLS * CELLS)) return;
    int2 local = int2(index % CELLS, index / CELLS) * CDEF_CELL;
    uint2 cell = group * uint(CELLS) + uint2(index % CELLS, index / CELLS);
    if (cell.x >= stats.get_width() || cell.y >= stats.get_height()) return;
    float lo = 1e9, hi = -1e9, xx = 0.0, yy = 0.0, xy = 0.0;
    for (int j = 1; j <= CDEF_CELL; j++)
        for (int i = 1; i <= CDEF_CELL; i++) {
            int k = (local.y + j) * M + local.x + i;
            float l = lumas[k], left = lumas[k - 1], up = lumas[k - M], diagonal = lumas[k - M - 1];
            lo = min(lo, l);
            hi = max(hi, l);
            // The gradient at the pixel's upper left corner, from the 2x2 around it
            float gx = (l + up - left - diagonal) * 0.5, gy = (l + left - up - diagonal) * 0.5;
            xx += gx * gx;
            yy += gy * gy;
            xy += gx * gy;
        }
    stats.write(float4(lo, hi, xx, yy), cell);
    crossTerm.write(float4(xy, 0.0, 0.0, 1.0), cell);
}

// The CDEF directions, at an eighth of the stream's size (rounded up): per 8x8 block of the deblock mix (counted from the
// picture's top left, the last ones partial), from its cells' statistics: 0 where the block with a 4 px apron (the cells
// around it) spans less than CDEF_EDGE_LO of luma (no pixel there mixes the filter in), else 1 + the block's direction. The
// direction runs along the block's structure: of the eight, the one whose doubled angle lies closest to the opposite of the
// structure tensor's (Jxx - Jyy, 2 Jxy) (the first on a tie). PearlSteps.cdefCodes and cdefDirection are the CPU reference.
kernel void pearlCdefDirections(texture2d<float, access::read> stats [[texture(0)]],
                                texture2d<float, access::read> crossTerm [[texture(1)]],
                                texture2d<uint, access::write> codes [[texture(2)]],
                                uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= codes.get_width() || gid.y >= codes.get_height()) return;
    int2 last = int2(stats.get_width(), stats.get_height()) - 1;
    int2 cell = int2(gid) * 2;
    float lo = 1e9, hi = -1e9, xx = 0.0, yy = 0.0, xy = 0.0;
    for (int j = -1; j <= 2; j++)
        for (int i = -1; i <= 2; i++) {
            uint2 c = uint2(clamp(cell + int2(i, j), int2(0), last));
            float4 s = stats.read(c);
            lo = min(lo, s.x);
            hi = max(hi, s.y);
            if (i >= 0 && i <= 1 && j >= 0 && j <= 1) {
                xx += s.z;
                yy += s.w;
                xy += crossTerm.read(c).x;
            }
        }
    uint code = 0;
    if (hi - lo >= CDEF_EDGE_LO) {
        float best = -3.4e38;
        for (int k = 0; k < 8; k++) {
            float dy = float(CDEF_DIRS[k].z), dx = float(CDEF_DIRS[k].w), n = dx * dx + dy * dy;
            float score = -((xx - yy) * (dx * dx - dy * dy) / n + 2.0 * xy * (2.0 * dx * dy) / n);
            if (score > best) {
                best = score;
                code = uint(k + 1);
            }
        }
    }
    codes.write(uint4(code, 0, 0, 0), gid);
}

// The smoothing, at the stream's size: the deblock mix (mixedAt), next to edges the CDEF-like constrained directional
// filter of it along its 8x8 block's direction (pearlCdefDirections), mixed in by smoothstep of the luma range of the pixel
// and its twelve taps; then a 3x3 blur (1 2 1 by 1 2 1, the edge repeated) of the deblock mix mixed in by the net's
// smoothing map (PearlSteps.smooth, PearlFilter.smooth). A threadgroup mixes its tile and the two rings of pixels around it
// once into threadgroup memory, reading the net's maps once per pixel (the deblock map next to the grid's borders, the
// smoothing map for the tile's own pixels), filters from there, then writes the tile's part of the smoothed picture's local
// mean (the clarity's), from the smoothed values before they are stored (Android: pearl_mean.frag of the stored picture).
// `cdefStrength`: CDEF's primary strength in 8-bit code values (PearlSteps.cdefStrength); 0: off, `codes` not read.
kernel void pearlSmooth(texture2d<float, access::read> source [[texture(0)]],
                        texture2d<float, access::read> deblocked [[texture(1)]],
                        texture2d<float, access::read> mixing [[texture(2)]],
                        texture2d<float, access::write> smoothed [[texture(3)]],
                        texture2d<float, access::write> mean [[texture(4)]],
                        texture2d<uint, access::read> codes [[texture(5)]],
                        constant float &cdefStrength [[buffer(0)]],
                        uint2 group [[threadgroup_position_in_grid]],
                        uint2 local [[thread_position_in_threadgroup]],
                        uint index [[thread_index_in_threadgroup]]) {
    constexpr int R = 2, M = TILE + 2 * R;
    threadgroup float3 tile[M * M];
    threadgroup float smoothing[TILE * TILE];
    threadgroup float luma[TILE * TILE];
    int2 size = int2(source.get_width(), source.get_height());
    int2 origin = int2(group) * TILE;
    for (int i = int(index); i < M * M; i += TILE * TILE) {
        int2 t = int2(i % M, i / M) - R;
        int2 p = clamp(origin + t, int2(0), size - 1), m = p % BLOCK;
        bool own = all(t >= 0) && all(t < TILE), border = m.x == 0 || m.x == BLOCK - 1 || m.y == 0 || m.y == BLOCK - 1;
        // mixedAt, reading the net's maps once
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
        int centre = (int(local.y) + R) * M + int(local.x) + R;
        float3 e = tile[centre], blur = float3(0.0);
        for (int dy = -1; dy <= 1; dy++)
            for (int dx = -1; dx <= 1; dx++) blur += tile[centre + dy * M + dx] * float((2 - abs(dx)) * (2 - abs(dy)));
        float3 c = e;
        uint code = cdefStrength > 0.0 ? codes.read(uint2(q / CDEF_BLOCK)).r : 0u;
        if (code > 0u) {
            // The pixel along its block's direction k: primary taps at distance 1 and 2, secondary ones 45 degrees either
            // side at a quarter of the strength, each difference constrained, kept within the taps' range, in 8-bit units
            int k = int(code) - 1;
            int dirs[6] = {k, k, (k + 2) % 8, (k + 2) % 8, (k + 6) % 8, (k + 6) % 8};
            float weights[6] = {4.0, 2.0, 2.0, 1.0, 2.0, 1.0};
            float3 x = e * 255.0, sum = float3(0.0), mn = x, mx = x;
            float lo = dot(e, LUMA), hi = lo;
            for (int t = 0; t < 6; t++) {
                int4 d = CDEF_DIRS[dirs[t]];
                int o2 = (t & 1) == 0 ? d.x * M + d.y : d.z * M + d.w;
                float s = t < 2 ? cdefStrength : cdefStrength * CDEF_SECONDARY;
                float3 ta = tile[centre + o2], tb = tile[centre - o2];
                lo = min(lo, min(dot(ta, LUMA), dot(tb, LUMA)));
                hi = max(hi, max(dot(ta, LUMA), dot(tb, LUMA)));
                float3 a = ta * 255.0, b = tb * 255.0;
                sum += weights[t] * constrain(a - x, s);
                sum += weights[t] * constrain(b - x, s);
                mn = min(mn, min(a, b));
                mx = max(mx, max(a, b));
            }
            float amount = smoothstep(CDEF_EDGE_LO, CDEF_EDGE_HI, hi - lo);
            c = e + (clamp(x + sum / 16.0, mn, mx) / 255.0 - e) * amount;
        }
        float m = SMOOTH_MAX * sigmoid(smoothing[local.y * TILE + local.x]);
        o = c + m * (blur / 16.0 - c);
        smoothed.write(float4(o, 1.0), uint2(q));
    }
    luma[local.y * TILE + local.x] = dot(o, LUMA);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    tileMean(luma, origin, size, mean, index);
}

// The change, at the 4 px means' size: per texel the largest |now - before| of the deblocked picture's luma means (of this
// picture and of the previous one) over its 3x3, the edge repeated: where the picture stayed still, for the detail pass's
// still blend. PearlSteps.change is the CPU reference.
kernel void pearlChange(texture2d<float, access::read> now [[texture(0)]],
                        texture2d<float, access::read> before [[texture(1)]],
                        texture2d<float, access::write> change [[texture(2)]],
                        uint2 gid [[thread_position_in_grid]]) {
    int2 last = int2(now.get_width(), now.get_height()) - 1;
    int2 q = int2(gid);
    if (any(q > last)) return;
    float most = 0.0;
    for (int j = -1; j <= 1; j++)
        for (int i = -1; i <= 1; i++) {
            uint2 k = uint2(clamp(q + int2(i, j), int2(0), last));
            most = max(most, abs(now.read(k).r - before.read(k).r));
        }
    change.write(float4(most, 0.0, 0.0, 1.0), gid);
}

// pearlDetail's settings (MetalPearl.DetailUniforms)
struct DetailUniforms {
    // The Sharpness setting, 0-1
    float sharpness;
    // The gate's per-frame scale (PearlSteps.qpScale) and deband's threshold (PearlSteps.debandThreshold; 0: off)
    float qpScale;
    float debandThreshold;
    // The still blend's share of the previous picture (0: off, `previous` and `change` not read) and its threshold t
    // (PearlSteps.stillT x sigma)
    float stillBlend;
    float stillT;
    // Whether the result's luma is written (DELOS Tide runs: the carry's inputs)
    uint writeLuma;
};

// The smoothed picture read bilinearly at picture position p (pixel centres on integers), the edge repeated
// (PearlSteps.sample)
static inline float3 tapAt(texture2d<float, access::read> source, int2 size, float2 p) {
    float2 base = floor(p), a = p - base;
    int x = int(base.x), y = int(base.y);
    float3 t00 = at(source, x, y, size), t10 = at(source, x + 1, y, size);
    float3 t01 = at(source, x, y + 1, size), t11 = at(source, x + 1, y + 1, size);
    float3 top = t00 + (t10 - t00) * a.x, bottom = t01 + (t11 - t01) * a.x;
    return top + (bottom - top) * a.y;
}

// PearlSteps.deband: two rounds of four taps at the pixel's fixed angle and radius, the dither where the last changed it
static inline float3 deband(texture2d<float, access::read> source, int2 size, int2 q, float3 e, float threshold) {
    float3 v = e;
    bool moved = false;
    for (int k = 0; k < 2; k++) {
        float a = unit(hash(q, uint(2 * k + 1))) * 6.283185307179586;
        float r = (DEBAND_RADIUS + DEBAND_RADIUS * unit(hash(q, uint(2 * k + 2)))) / float(1 << k);
        float2 d = r * float2(precise::cos(a), precise::sin(a)), p = float2(q);
        float3 t0 = tapAt(source, size, p + d), t1 = tapAt(source, size, p - d);
        float3 t2 = tapAt(source, size, p + float2(-d.y, d.x)), t3 = tapAt(source, size, p + float2(d.y, -d.x));
        float3 most = max(max(abs(t0 - v), abs(t1 - v)), max(abs(t2 - v), abs(t3 - v)));
        float largest = max(most.r, max(most.g, most.b));
        moved = largest < threshold && largest > 0.0;
        if (largest < threshold) v = (t0 + t1 + t2 + t3) / 4.0;
    }
    if (moved) v += (unit(hash(q, 5u)) - unit(hash(q, 6u))) * DEBAND_DITHER;
    return v;
}

// The detail step on the smoothed picture: Sharpen only's contrast-adaptive sharpen at the net's strength, then the
// clarity lift of the result's luma against the local mean (`mean`, read bilinearly with the edge texel repeated),
// soft-limited by CLARITY_KNEE and added to R, G and B alike; both faded in by the noise gate of the five-pixel luma range,
// its thresholds scaled by the net's gate map and the frame's QP scale; then the net's residual (PearlFilter.detail,
// PearlNet.params). The gate's shut share starts from the debanded pixel while deband is on. Then the still blend: where the
// deblocked picture's 4 px means did not change (`change`, read bilinearly), a share of the previous Pearl picture
// (PearlSteps.still). Writes the gate into alpha and, with `writeLuma`, the result's luma (the detail carry's inputs).
kernel void pearlDetail(texture2d<float, access::read> source [[texture(0)]],
                        texture2d<float, access::read> mean [[texture(1)]],
                        texture2d<float, access::read> strengths [[texture(2)]],
                        texture2d<float, access::read> residual [[texture(3)]],
                        texture2d<float, access::write> detailed [[texture(4)]],
                        texture2d<float, access::read> previous [[texture(5)]],
                        texture2d<float, access::read> change [[texture(6)]],
                        texture2d<float, access::write> luma [[texture(7)]],
                        constant DetailUniforms &u [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(source.get_width(), source.get_height());
    int2 q = int2(gid);
    if (any(q >= size)) return;
    float4 z = bilinear(strengths, size, q);
    float strength = min(DETAIL_MAX * sigmoid(z.x) + SHARPNESS_DETAIL * u.sharpness, DETAIL_MAX);
    // GATE_SCALE ^ tanh: 4^t is 2^(2t), exactly
    float gateScale = exp2(log2(GATE_SCALE) * squash(z.y)) * u.qpScale;
    float amount = CLARITY_MAX * sigmoid(z.z) + SHARPNESS_CLARITY * u.sharpness;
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
    // A branch, not a select: the deband's taps are read only while it is on, where the gate is not fully open
    float3 base = e;
    if (DEBAND && u.debandThreshold > 0.0 && g < 1.0) base = deband(source, size, q, e, u.debandThreshold);
    float3 o = base + (cas - base) * g;
    float diff = dot(o, LUMA) - bilinear(mean, size, q).r;
    o += amount * fast::divide(diff, 1.0 + fast::divide(abs(diff), CLARITY_KNEE)) * g + rho;
    o = clamp(o, 0.0, 1.0);
    if (u.stillBlend > 0.0) {
        float changed = bilinear(change, size, q).r;
        float share = u.stillBlend * (1.0 - smoothstep(u.stillT, 2.0 * u.stillT, changed));
        if (share > 0.0) o += share * (previous.read(gid).rgb - o);
    }
    detailed.write(float4(o, g), gid);
    if (u.writeLuma != 0u) luma.write(float4(dot(o, LUMA), 0.0, 0.0, 1.0), gid);
}

// pearlCarry's settings (MetalPearl.CarryUniforms)
struct CarryUniforms {
    // The field's vectors times this are the pixel's motion back to the previous picture in stream pixels
    float2 motionScale;
    // CARRY_WEIGHT, and the agreement's threshold t (PearlSteps.carryAgree x sigma)
    float carryWeight;
    float carryT;
    // 0: no motion (the same picture again), `motion` not read
    uint motionOn;
};

// The 3x3 lumas around q in l (the edge repeated): the 1 2 1 blur, the fine band (centre - blur), the mean |luma - blur|
static inline float3 band(texture2d<float, access::read> l, int2 q) {
    int2 last = int2(l.get_width(), l.get_height()) - 1;
    float v[9];
    float g = 0.0;
    for (int j = 0; j < 3; j++)
        for (int i = 0; i < 3; i++) {
            v[j * 3 + i] = l.read(uint2(clamp(q + int2(i - 1, j - 1), int2(0), last))).r;
            g += v[j * 3 + i] * float((2 - abs(i - 1)) * (2 - abs(j - 1))) / 16.0;
        }
    float e = 0.0;
    for (int i = 0; i < 9; i++) e += abs(v[i] - g);
    return float3(g, v[4] - g, e / 9.0);
}

// The detail carry, at the stream's size, after the detail pass, while DELOS Tide's motion is there: per pixel the previous
// Pearl picture's finest band at the pixel moved by Tide's motion (one integer vector per field cell, where the pixel's
// content was before), where the previous picture holds more fine detail than this one (the 3x3's mean |luma - its 1 2 1
// blur|), the coarse bands (the blurs) agree within carryT and the noise gate (the detail pass's, in alpha) is open; added
// to R, G and B, at most CARRY_LIMIT. PearlSteps.carry is the CPU reference. Writes the result and its luma, the next
// picture's history.
kernel void pearlCarry(texture2d<float, access::read> detailed [[texture(0)]],
                       texture2d<float, access::read> lumaNow [[texture(1)]],
                       texture2d<float, access::read> lumaBefore [[texture(2)]],
                       texture2d<float, access::read> motion [[texture(3)]],
                       texture2d<float, access::write> picture [[texture(4)]],
                       texture2d<float, access::write> luma [[texture(5)]],
                       constant CarryUniforms &u [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(detailed.get_width(), detailed.get_height());
    int2 q = int2(gid);
    if (any(q >= size)) return;
    float4 d = detailed.read(gid);
    float3 o = d.rgb;
    float centre = lumaNow.read(gid).r;
    // The gate shut: nothing to carry (most of a flat picture)
    if (d.a > 0.0) {
        int2 v = int2(0);
        if (u.motionOn != 0u) {
            int2 cells = int2(motion.get_width(), motion.get_height());
            int2 cell = clamp(int2((float2(q) + 0.5) * float2(cells) / float2(size)), int2(0), cells - 1);
            v = int2(floor(motion.read(uint2(cell)).rg * u.motionScale + 0.5));
        }
        float3 now = band(lumaNow, q), before = band(lumaBefore, q + v);
        float agree = 1.0 - smoothstep(u.carryT, 3.0 * u.carryT, abs(now.x - before.x));
        float energy = smoothstep(CARRY_ENERGY_LO, CARRY_ENERGY_HI, before.z / (now.z + CARRY_FLOOR));
        float dl = clamp(u.carryWeight * agree * energy * d.a * (before.y - now.y), -CARRY_LIMIT, CARRY_LIMIT);
        o = clamp(o + dl, 0.0, 1.0);
        centre = dot(o, LUMA);
    }
    picture.write(float4(o, d.a), gid);
    luma.write(float4(centre, 0.0, 0.0, 1.0), gid);
}

// The grain's measures, at half the stream's size (rounded up): per 2x2 block of Pearl's result its luma mean, mean
// deviation and range (the edge repeated), for pearlGrainDetect (PearlSteps.grainSmear). Only while the grain is on.
kernel void pearlGrainMeasure(texture2d<float, access::read> picture [[texture(0)]],
                              texture2d<float, access::write> measures [[texture(1)]],
                              uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= measures.get_width() || gid.y >= measures.get_height()) return;
    int2 size = int2(picture.get_width(), picture.get_height()), p = 2 * int2(gid);
    float a = dot(at(picture, p.x, p.y, size), LUMA), b = dot(at(picture, p.x + 1, p.y, size), LUMA);
    float c = dot(at(picture, p.x, p.y + 1, size), LUMA), d = dot(at(picture, p.x + 1, p.y + 1, size), LUMA);
    float m = (a + b + c + d) / 4.0;
    float fine = (abs(a - m) + abs(b - m) + abs(c - m) + abs(d - m)) / 4.0;
    measures.write(float4(m, fine, max(max(a, b), max(c, d)) - min(min(a, b), min(c, d)), 1.0), gid);
}

// The smear map, at half the stream's size: over each texel's 3x3 of measures (the edge repeated), mid-sized structure
// without a matching fine band, away from edges, times the quantiser term (PearlSteps.grainSmear)
kernel void pearlGrainDetect(texture2d<float, access::read> measures [[texture(0)]],
                             texture2d<float, access::write> smear [[texture(1)]],
                             constant float &grainQ [[buffer(0)]],
                             uint2 gid [[thread_position_in_grid]]) {
    int2 last = int2(measures.get_width(), measures.get_height()) - 1;
    int2 q = int2(gid);
    if (any(q > last)) return;
    float4 s[9];
    float sum = 0.0, f = 0.0, lo = 1e9, hi = -1e9;
    for (int j = -1; j <= 1; j++)
        for (int i = -1; i <= 1; i++) {
            float4 v = measures.read(uint2(clamp(q + int2(i, j), int2(0), last)));
            s[(j + 1) * 3 + i + 1] = v;
            sum += v.x;
            f += v.y;
            lo = min(lo, v.x - v.z / 2.0);
            hi = max(hi, v.x + v.z / 2.0);
        }
    float b = sum / 9.0, mid = 0.0;
    for (int i = 0; i < 9; i++) mid += abs(s[i].x - b);
    mid /= 9.0;
    float value = smoothstep(GRAIN_MID_LO, GRAIN_MID_HI, mid)
            * (1.0 - smoothstep(GRAIN_RATIO_LO, GRAIN_RATIO_HI, f / 9.0 / (mid + GRAIN_FLOOR)))
            * (1.0 - smoothstep(GRAIN_EDGE_LO, GRAIN_EDGE_HI, hi - lo)) * grainQ;
    smear.write(float4(value, 0.0, 0.0, 1.0), gid);
}

// The edge-adaptive upscale of the detailed picture into the output: twelve source pixels around the 2x2 quad of the target position;
// the gradient of a cheap luma gives the edge's direction and how much of an edge it is, the Lanczos-2-like kernel
// narrows across the edge and lengthens along it, and the result is clamped to the quad's range so this pass never rings
// (PearlFilter.upscalePixel). `scale`: the source size over the target size, target pixel centres on source pixel centres.
// `T` holds the taps' offsets in the kernel's frame and the kernel's weights: `pearlUpscale` in float for a float picture
// (the tests' exact comparison), `pearlUpscaleHalf` in half for the app's 8-bit and half-float pictures (Android: mediump;
// 14 % less GPU time). The colours and their sum stay in float (in half no faster, 4-5 dB further from the reference for
// 8-bit pictures), and so does the edge analysis: its gradients and floors would underflow in half. Then the smear-targeted
// grain while it is on (PearlSteps.grain): the tile at the picture's offset, times the amplitude, the smear map (read
// bilinearly) and a fade-in from dark.
struct UpscaleUniforms {
    float2 scale;
    int2 grainOffset;
    float grainAmplitude;
};

template <typename T>
static void upscale(texture2d<float, access::read> source, texture2d<float, access::write> output, constant UpscaleUniforms &u,
                    texture2d<float, access::read> grainTile, texture2d<float, access::read> smear, uint2 gid) {
    if (gid.x >= output.get_width() || gid.y >= output.get_height()) return;
    float2 scale = u.scale;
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
    float3 o = clamp(fast::divide(sum, float3(total)), lo, hi);
    if (GRAIN && u.grainAmplitude > 0.0) {
        float n = grainTile.read(uint2((int2(gid) + u.grainOffset) & (GRAIN_TILE - 1))).r;
        float s = bilinear(smear, int2(output.get_width(), output.get_height()), int2(gid)).r;
        o = clamp(o + u.grainAmplitude * s * smoothstep(GRAIN_DARK_LO, GRAIN_DARK_HI, dot(o, LUMA)) * n, 0.0, 1.0);
    }
    output.write(float4(o, 1.0), gid);
}

kernel void pearlUpscale(texture2d<float, access::read> source [[texture(0)]],
                         texture2d<float, access::write> output [[texture(1)]],
                         texture2d<float, access::read> grainTile [[texture(2), function_constant(GRAIN)]],
                         texture2d<float, access::read> smear [[texture(3), function_constant(GRAIN)]],
                         constant UpscaleUniforms &u [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    upscale<float>(source, output, u, grainTile, smear, gid);
}

kernel void pearlUpscaleHalf(texture2d<float, access::read> source [[texture(0)]],
                             texture2d<float, access::write> output [[texture(1)]],
                             texture2d<float, access::read> grainTile [[texture(2), function_constant(GRAIN)]],
                             texture2d<float, access::read> smear [[texture(3), function_constant(GRAIN)]],
                             constant UpscaleUniforms &u [[buffer(0)]],
                             uint2 gid [[thread_position_in_grid]]) {
    upscale<half>(source, output, u, grainTile, smear, gid);
}
