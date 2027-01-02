#include <metal_stdlib>
using namespace metal;

// DELOS Tide, frame generation by interpolation between the two newest game pictures, ported from Android
// (app/src/main/java/com/limelight/binding/video/Tide.java and TideCamera.java; docs/FRAME_GENERATION.md there).
// Android draws these passes as GLES fragment shaders; here the passes on the luma and the vector fields are compute
// kernels with the same arithmetic: a texel's centre is gid + 0.5 (gl_FragCoord), texture() is a bilinear,
// clamp-to-edge sample and texelFetch() a read. Vectors are kept as the motion source gives them ("raw") and read with
// `scale` = sign / luma size, as Android reads its driver's vectors after their orientation.
//
// The motion source differs (a technical limit): Android's block vectors come from the Adreno driver's motion
// estimation (GL_QCOM_motion_estimation, 8 × 8 luma px blocks on the Odin); Apple has no such API, so the pyramidal
// Lucas-Kanade flow below gives one vector per 8 × 8 luma px block on the same grid. Everything after it is Android's.

struct VideoVertex {
    float4 position [[position]];
    float2 coordinate;
};

constexpr sampler tideLinear(filter::linear, address::clamp_to_edge);
// Bilinear within one pyramid level, the level chosen by the caller
constexpr sampler pyramidLinear(filter::linear, mip_filter::nearest, address::clamp_to_edge);

// MARK: The motion source (Apple's stand-in for glTexEstimateMotionQCOM)

struct TideLumaUniforms {
    float2 range;
    float2 sign;
    int shifted;
};

// The luma at its size (half the video's, whole 8 × 8 blocks, Tide.java:1032-1033): `sharp` as sampled (Android's LUMA
// pass, the window costs read it unblurred since d5063460a), `luma` with a 3 × 3 binomial filter for the flow and its
// 2 × 2 box averages at levels 1-3, built in threadgroup memory. With `shifted` the source is an older picture's sharp
// luma moved by the pre-shift (Android's LUMA_SHIFT, Tide.java:144), and `sharp` is not written.
kernel void tideLumaPyramid(texture2d<float, access::write> luma [[texture(0)]],
                            texture2d<float> source [[texture(1)]],
                            texture2d<float, access::write> sharp [[texture(2)]],
                            texture2d<float> shift [[texture(3)]],
                            constant TideLumaUniforms &u [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]],
                            uint2 local [[thread_position_in_threadgroup]],
                            uint index [[thread_index_in_threadgroup]],
                            uint2 group [[threadgroup_position_in_grid]]) {
    threadgroup float tile[10][10];
    threadgroup float block[8][8];
    int2 size = int2(luma.get_width(), luma.get_height());
    float2 g = u.shifted != 0 ? shift.read(uint2(0)).rg * u.sign : float2(0.0);
    for (uint i = index; i < 100; i += 64) {
        int2 q = clamp(int2(group * 8) + int2(i % 10, i / 10) - 1, int2(0), size - 1);
        float raw = source.sample(tideLinear, (float2(q) + 0.5 - g) / float2(size)).r;
        tile[i / 10][i % 10] = saturate((raw - u.range.x) * u.range.y);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float value = 0.0;
    for (uint y = 0; y < 3; y++) for (uint x = 0; x < 3; x++) {
        value += tile[local.y + y][local.x + x] * float((2 - abs(int(x) - 1)) * (2 - abs(int(y) - 1)));
    }
    value /= 16.0;
    if (all(int2(gid) < size)) {
        luma.write(float4(value), gid, 0);
        if (u.shifted == 0) sharp.write(float4(tile[local.y + 1][local.x + 1]), gid);
    }
    block[local.y][local.x] = value;
    for (uint lod = 1, span = 4; lod <= 3; lod++, span /= 2) {
        threadgroup_barrier(mem_flags::mem_threadgroup);
        float average = 0.0;
        if (all(local < uint2(span))) {
            uint2 c = local * 2;
            average = 0.25 * (block[c.y][c.x] + block[c.y][c.x + 1] + block[c.y + 1][c.x] + block[c.y + 1][c.x + 1]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (all(local < uint2(span))) {
            block[local.y][local.x] = average;
            uint2 texel = group * span + local;
            if (all(texel < uint2(luma.get_width(lod), luma.get_height(lod)))) luma.write(float4(average), texel, lod);
        }
    }
}

struct TideFlowUniforms {
    int level;
    int coarsest;
    int2 levelSize;
};

// The previous picture at `position` (pixels of the pyramid level `lod`), from that level, as the current picture is read
static float flowPrevious(texture2d<float> previousLuma, float2 position, float2 levelSize, int lod) {
    return previousLuma.sample(pyramidLinear, (position + 0.5) / levelSize, level(float(lod))).r;
}

// The summed absolute luma difference of the cell's 16 samples, `center` moved by `motion`
static float flowCost(texture2d<float> currentLuma, texture2d<float> previousLuma, int2 center, float2 motion, constant TideFlowUniforms &u) {
    float cost = 0.0;
    for (int y = -3; y <= 3; y += 2) for (int x = -3; x <= 3; x += 2) {
        int2 p = clamp(center + int2(x, y), int2(0), u.levelSize - 1);
        cost += abs(currentLuma.read(uint2(p), uint(u.level)).r - flowPrevious(previousLuma, float2(p) + motion, float2(u.levelSize), u.level));
    }
    return cost;
}

// Integer matches cache the current patch, use point reads, and stop as soon as a candidate cannot beat the best cost.
static float flowSearchCost(texture2d<float> previousLuma, thread const float *values,
                            int2 center, int2 motion, float limit, constant TideFlowUniforms &u) {
    float cost = 0.0;
    for (int i = 0; i < 16; i++) {
        int2 p = clamp(center + int2((i & 3) * 2 - 3, (i >> 2) * 2 - 3), int2(0), u.levelSize - 1);
        int2 q = clamp(p + motion, int2(0), u.levelSize - 1);
        cost += abs(values[i] - previousLuma.read(uint2(q), uint(u.level)).r);
        if (cost >= limit) break;
    }
    return cost;
}

// Pyramidal Lucas-Kanade flow on an 8-pixel grid, from `currentLuma` to `previousLuma`, in the inverse compositional form
// (the current picture's gradients and their matrix once per cell, then only the previous picture per iteration): RG =
// where the cell's centre was in the previous picture, relative to now, in pixels of this level. The coarsest level starts
// from a bounded block match (±24 luma px), then every finer one starts from twice the coarser level's, or from zero
// motion where that matches better. At level 0 a cell is one 8 × 8 luma px block, Tide's block grid.
kernel void tideFlow(texture2d<float, access::write> flowOutput [[texture(0)]],
                     texture2d<float> currentLuma [[texture(1)]],
                     texture2d<float> previousLuma [[texture(2)]],
                     texture2d<float> coarseFlow [[texture(3)]],
                     constant TideFlowUniforms &u [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    int2 cell = int2(gid);
    if (any(cell >= int2(flowOutput.get_width(), flowOutput.get_height()))) return;
    int2 center = min(cell * 8 + int2(4), u.levelSize - 1);
    float2 motion = float2(0.0);
    if (u.coarsest == 0) {
        // Grid centers are at 4,12,..., rather than at uniformly stretched image boundaries.
        float2 parentPixel = (float2(center) + 0.5) * 0.5 - 0.5;
        float2 gridUv = (parentPixel / 8.0) / float2(coarseFlow.get_width(), coarseFlow.get_height());
        motion = coarseFlow.sample(tideLinear, gridUv, level(0)).xy * 2.0;
        if (flowCost(currentLuma, previousLuma, center, float2(0.0), u) < flowCost(currentLuma, previousLuma, center, motion, u)) {
            motion = float2(0.0);
        }
    } else {
        // Only one cell per 64 × 64 luma px pays for the wide search (three texels of this coarsest level).
        float values[16];
        for (int i = 0; i < 16; i++) {
            int2 p = clamp(center + int2((i & 3) * 2 - 3, (i >> 2) * 2 - 3), int2(0), u.levelSize - 1);
            values[i] = currentLuma.read(uint2(p), uint(u.level)).r;
        }
        float best = flowSearchCost(previousLuma, values, center, int2(0), 16.0, u);
        for (int y = -3; y <= 3 && best > 0.0; y++) for (int x = -3; x <= 3 && best > 0.0; x++) {
            float cost = flowSearchCost(previousLuma, values, center, int2(x, y), best, u);
            if (cost < best) {
                best = cost;
                motion = float2(x, y);
            }
        }
    }
    float2 levelSize = float2(u.levelSize);
    uint lod = uint(u.level);
    int2 last = u.levelSize - 1;
    float values[16];
    float2 gradients[16];
    float3 matrix = float3(0.0);
    for (int i = 0; i < 16; i++) {
        int2 p = clamp(center + int2((i & 3) * 2 - 3, (i >> 2) * 2 - 3), int2(0), last);
        values[i] = currentLuma.read(uint2(p), lod).r;
        float2 gradient = 0.5 * float2(currentLuma.read(uint2(clamp(p + int2(1, 0), int2(0), last)), lod).r -
                                           currentLuma.read(uint2(clamp(p - int2(1, 0), int2(0), last)), lod).r,
                                       currentLuma.read(uint2(clamp(p + int2(0, 1), int2(0), last)), lod).r -
                                           currentLuma.read(uint2(clamp(p - int2(0, 1), int2(0), last)), lod).r);
        gradients[i] = gradient;
        matrix += float3(gradient.x * gradient.x, gradient.x * gradient.y, gradient.y * gradient.y);
    }
    float determinant = matrix.x * matrix.z - matrix.y * matrix.y;
    if (determinant >= 1e-8) {
        for (int iteration = 0; iteration < 6; iteration++) {
            float2 rhs = float2(0.0);
            for (int i = 0; i < 16; i++) {
                int2 p = clamp(center + int2((i & 3) * 2 - 3, (i >> 2) * 2 - 3), int2(0), last);
                rhs += gradients[i] * (flowPrevious(previousLuma, float2(p) + motion, levelSize, u.level) - values[i]);
            }
            float2 delta = float2(matrix.z * rhs.x - matrix.y * rhs.y, matrix.x * rhs.y - matrix.y * rhs.x) / determinant;
            motion -= delta / max(1.0, length(delta) / 2.0);
            if (dot(delta, delta) < 0.0001) break;
        }
    }
    flowOutput.write(float4(motion, 0.0, 0.0), uint2(cell));
}

// MARK: The block field (Tide.java)

struct TideBlockUniforms {
    // One block in luma uv, and sign / luma size
    float2 block;
    float2 scale;
};

// 16 samples of the block at `origin` (luma uv): newer against older moved back by `v` (Tide.java CHOOSE/BEST `miss`)
static float tideMiss(texture2d<float> older, texture2d<float> newer, float2 origin, float2 v, constant TideBlockUniforms &u) {
    float e = 0.0;
    for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) {
        float2 uv = origin + (float2(i, j) * 0.25 + 0.125) * u.block;
        e += abs(newer.sample(tideLinear, uv).r - older.sample(tideLinear, uv - v * u.scale).r);
    }
    return e;
}

// The pre-shift: the mean vector of the previous pair's field (the camera's motion), held inside `limit` (CAP_X, CAP_Y)
// so that "no motion" stays within the search's reach around it (Tide.java SHIFT, :150). One thread.
kernel void tideShift(texture2d<float, access::write> result [[texture(0)]],
                      texture2d<float> field [[texture(1)]],
                      constant float2 &limit [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (any(gid != uint2(0))) return;
    uint2 size = uint2(field.get_width(), field.get_height());
    float2 s = float2(0.0);
    float n = 0.0;
    for (uint y = 0; y < size.y; y++) for (uint x = 0; x < size.x; x++) {
        float2 v = field.read(uint2(x, y)).rg;
        if (abs(v.x) < 1000.0 && abs(v.y) < 1000.0) { s += v; n += 1.0; }
    }
    result.write(float4(clamp(s / max(n, 1.0), -limit, limit), 0.0, 1.0), uint2(0));
}

// Per block, the better of the plain estimate and the pre-shifted one with its shift added back; the shifted one only when
// its difference is smaller (Tide.java CHOOSE, :160)
kernel void tideChoose(texture2d<float, access::write> result [[texture(0)]],
                       texture2d<float> plain [[texture(1)]],
                       texture2d<float> shifted [[texture(2)]],
                       texture2d<float> shift [[texture(3)]],
                       texture2d<float> older [[texture(4)]],
                       texture2d<float> newer [[texture(5)]],
                       constant TideBlockUniforms &u [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (any(gid >= uint2(result.get_width(), result.get_height()))) return;
    float2 a = plain.read(gid).rg;
    float2 b = shifted.read(gid).rg + shift.read(uint2(0)).rg;
    float2 origin = float2(gid) * u.block;
    bool keep = !(tideMiss(older, newer, origin, b, u) < tideMiss(older, newer, origin, a, u));
    result.write(float4(keep ? a : b, 0.0, 1.0), gid);
}

// The 3 × 3 vector median: the neighbour's vector (its own first) with the smallest summed distance to the other eight
// (Tide.java MEDIAN, :171)
kernel void tideMedian(texture2d<float, access::write> result [[texture(0)]],
                       texture2d<float> motion [[texture(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (any(gid >= uint2(result.get_width(), result.get_height()))) return;
    int2 p = int2(gid);
    int2 last = int2(motion.get_width(), motion.get_height()) - 1;
    float2 n[9];
    for (int j = 0; j < 3; j++) for (int i = 0; i < 3; i++) n[j * 3 + i] = motion.read(uint2(clamp(p + int2(i - 1, j - 1), int2(0), last))).rg;
    float2 best = n[4];
    float least = 1e30;
    for (int a = 0; a < 9; a++) {
        float s = 0.0;
        for (int b = 0; b < 9; b++) { float2 d = abs(n[a] - n[b]); s += d.x + d.y; }
        if (s < least || (a == 4 && s <= least)) { least = s; best = n[a]; }
    }
    result.write(float4(best, 0.0, 1.0), gid);
}

// After the median each block keeps the vector among its own and its eight neighbours' that explains it best on the pair
// (Tide.java BEST, :127)
kernel void tideBest(texture2d<float, access::write> result [[texture(0)]],
                     texture2d<float> motion [[texture(1)]],
                     texture2d<float> older [[texture(2)]],
                     texture2d<float> newer [[texture(3)]],
                     constant TideBlockUniforms &u [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (any(gid >= uint2(result.get_width(), result.get_height()))) return;
    int2 p = int2(gid);
    int2 last = int2(motion.get_width(), motion.get_height()) - 1;
    float2 origin = float2(p) * u.block;
    float2 best = motion.read(gid).rg;
    float least = tideMiss(older, newer, origin, best, u);
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        if (i == 0 && j == 0) continue;
        float2 v = motion.read(uint2(clamp(p + int2(i, j), int2(0), last))).rg;
        float e = tideMiss(older, newer, origin, v, u);
        if (e < least) { least = e; best = v; }
    }
    result.write(float4(best, 0.0, 1.0), gid);
}

struct TideLumaSizeUniforms {
    float2 lumaSize;
    float2 scale;
};

// The still mask: per luma texel, whether holding still explains the pair better than the field's vector, a soft step from
// 0 to 2/255 per sample over the 3 × 3 neighbourhood (Tide.java STILL, :114)
kernel void tideStill(texture2d<float, access::write> result [[texture(0)]],
                      texture2d<float> newer [[texture(1)]],
                      texture2d<float> older [[texture(2)]],
                      texture2d<float> motion [[texture(3)]],
                      constant TideLumaSizeUniforms &u [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (any(gid >= uint2(result.get_width(), result.get_height()))) return;
    float2 uv = (float2(gid) + 0.5) / u.lumaSize;
    float e0 = 0.0, ev = 0.0;
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        float2 q = uv + float2(i, j) / u.lumaSize;
        float b = newer.sample(tideLinear, q).r;
        e0 += abs(b - older.sample(tideLinear, q).r);
        ev += abs(b - older.sample(tideLinear, q - motion.sample(tideLinear, q).rg * u.scale).r);
    }
    result.write(float4(clamp((ev - e0) / (9.0 * 2.0 / 255.0), 0.0, 1.0), 0.0, 0.0, 1.0), gid);
}

// The still mask's soft edge: a 3 × 3 box, read bilinearly by the interpolation (Tide.java STILL_SOFT, :138)
kernel void tideStillSoft(texture2d<float, access::write> result [[texture(0)]],
                          texture2d<float> raw [[texture(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (any(gid >= uint2(result.get_width(), result.get_height()))) return;
    int2 p = int2(gid);
    int2 last = int2(raw.get_width(), raw.get_height()) - 1;
    float s = 0.0;
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) s += raw.read(uint2(clamp(p + int2(i, j), int2(0), last))).r;
    result.write(float4(s / 9.0, 0.0, 0.0, 1.0), gid);
}

struct TideDenseUniforms {
    float2 lumaSize;
    float2 blockPx;
    float2 scale;
    float tau;
};

// |older(q − τd) − newer(q + (1 − τ)d)| summed over the 3 × 3 texels q around `uv`, unblurred luma (d5063460a)
static float tideDenseCost(texture2d<float> older, texture2d<float> newer, float2 uv, float2 d, constant TideDenseUniforms &u) {
    float e = 0.0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 q = uv + float2(x, y) / u.lumaSize;
        e += abs(older.sample(tideLinear, q - d * u.tau).r - newer.sample(tideLinear, q + d * (1.0 - u.tau)).r);
    }
    return e;
}

// Interpolation's dense field: per luma texel, of its block's vector and its eight neighbours' (its own first on a tie), the
// one whose two samples agree best at τ (Tide.java DENSE, :96)
kernel void tideDense(texture2d<float, access::write> result [[texture(0)]],
                      texture2d<float> motion [[texture(1)]],
                      texture2d<float> older [[texture(2)]],
                      texture2d<float> newer [[texture(3)]],
                      constant TideDenseUniforms &u [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (any(gid >= uint2(result.get_width(), result.get_height()))) return;
    float2 coord = float2(gid) + 0.5;
    float2 uv = coord / u.lumaSize;
    int2 b = int2(floor(coord / u.blockPx));
    int2 last = int2(motion.get_width(), motion.get_height()) - 1;
    float2 best = motion.read(uint2(clamp(b, int2(0), last))).rg;
    float least = tideDenseCost(older, newer, uv, best * u.scale, u);
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        if (i == 0 && j == 0) continue;
        float2 v = motion.read(uint2(clamp(b + int2(i, j), int2(0), last))).rg;
        float e = tideDenseCost(older, newer, uv, v * u.scale, u);
        if (e < least) { least = e; best = v; }
    }
    result.write(float4(best, 0.0, 1.0), gid);
}

// MARK: The frame (Tide.java INTERP)

struct TideInterpUniforms {
    // The picture's rectangle on the output and the part of the video it shows (uv), as the drawer places it
    float4 viewport;
    float4 crop;
    float2 scale;
    float tau;
    int stillOn;
    int denseOn;
};

// The frame at τ between the two newest pictures (Tide.java INTERP, :77): the pair's field read where the newer
// picture's content comes from at τ, the newer picture moved back by (1 − τ) of it and the older one forward by τ, blended
// τ : 1 − τ; where the two samples clearly disagree (16 to 48 of 255 in luma, a double image), the one nearer its own
// picture unmoved instead of the blend; where the still mask says the content stands still, the two pictures unmoved,
// blended the same way. Android's pictures and luma share one uv; here the pictures are at the output's size with the scale
// mode's viewport and crop, so luma uv is crop.xy + local · crop.zw and a luma uv offset is viewport.zw / crop.zw times
// as long on the output. Samples stay inside the viewport; outside it (the bars, which Ambient mode fills) the pictures are
// blended unmoved.
fragment float4 tideInterpFragment(VideoVertex in [[stage_in]],
                                   texture2d<float> older [[texture(0)]],
                                   texture2d<float> newer [[texture(1)]],
                                   texture2d<float> motion [[texture(2)]],
                                   texture2d<float> still [[texture(3)]],
                                   texture2d<float> dense [[texture(4)]],
                                   constant TideInterpUniforms &u [[buffer(0)]]) {
    float2 uv = in.coordinate;
    float tau = u.tau;
    float4 o = older.sample(tideLinear, uv);
    float4 n = newer.sample(tideLinear, uv);
    float2 local = (uv - u.viewport.xy) / u.viewport.zw;
    if (any(local < 0.0) || any(local > 1.0)) return mix(o, n, tau);
    float2 size = float2(newer.get_width(), newer.get_height());
    float2 low = u.viewport.xy + 0.5 / size, high = u.viewport.xy + u.viewport.zw - 0.5 / size;
    float2 l = u.crop.xy + local * u.crop.zw;
    float2 k = u.viewport.zw / u.crop.zw;
    float b = 1.0 - tau;
    float2 d;
    float2 x;
    if (u.denseOn == 1) {
        d = dense.sample(tideLinear, l).rg * u.scale;
        x = l + d * b;
    } else {
        x = l + motion.sample(tideLinear, l).rg * u.scale * b;
        x = l + motion.sample(tideLinear, x).rg * u.scale * b;
        d = motion.sample(tideLinear, x).rg * u.scale;
        x = l + d * b;
    }
    float4 s0 = older.sample(tideLinear, clamp(uv - d * k * tau, low, high));
    float4 s1 = newer.sample(tideLinear, clamp(uv + (x - l) * k, low, high));
    float4 c = mix(s0, s1, tau);
    const float3 Y = float3(0.299, 0.587, 0.114);
    float y0 = dot(s0.rgb, Y), y1 = dot(s1.rgb, Y);
    float choice = clamp(0.5 + (abs(y1 - dot(n.rgb, Y)) - abs(y0 - dot(o.rgb, Y))) * 255.0 / 16.0, 0.0, 1.0);
    c = mix(c, mix(s1, s0, choice), clamp((abs(y0 - y1) - 16.0 / 255.0) * 255.0 / 32.0, 0.0, 1.0));
    if (u.stillOn == 1) c = mix(c, mix(o, n, tau), still.sample(tideLinear, l).r);
    return c;
}

// A picture of the ring as it is: the newest one on its own step, or every picture while there is no pair
fragment float4 tideCopyFragment(VideoVertex in [[stage_in]], texture2d<float> source [[texture(0)]]) {
    return source.sample(tideLinear, in.coordinate);
}

// MARK: Fast camera motion (TideCamera.java)

// The field's summed vector length, vectors at the search's edge and vectors, per tile of 8 × 8 blocks (TideCamera.java STAT, :37)
kernel void tideCameraStat(texture2d<float, access::write> tiles [[texture(0)]],
                           texture2d<float> field [[texture(1)]],
                           constant float2 &cap [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (any(gid >= uint2(tiles.get_width(), tiles.get_height()))) return;
    int2 size = int2(field.get_width(), field.get_height());
    int2 o = int2(gid) * 8;
    float3 s = float3(0.0);
    for (int y = 0; y < 8; y++) for (int x = 0; x < 8; x++) {
        int2 q = o + int2(x, y);
        if (q.x >= size.x || q.y >= size.y) continue;
        float2 v = field.read(uint2(q)).rg;
        s += float3(length(v), (abs(v.x) >= cap.x || abs(v.y) >= cap.y) ? 1.0 : 0.0, 1.0);
    }
    tiles.write(float4(s, 1.0), gid);
}

// Over the tiles (STAT_SUM, :43), into a buffer the CPU reads a pair later. One thread.
kernel void tideCameraStatSum(texture2d<float> tiles [[texture(0)]],
                              device float4 *sum [[buffer(1)]],
                              uint2 gid [[thread_position_in_grid]]) {
    if (any(gid != uint2(0))) return;
    float3 s = float3(0.0);
    for (uint y = 0; y < tiles.get_height(); y++) for (uint x = 0; x < tiles.get_width(); x++) s += tiles.read(uint2(x, y)).rgb;
    sum[0] = float4(s, 1.0);
}

// Half size: the mean of 2 × 2 texels (POOL, :47)
kernel void tideCameraPool(texture2d<float, access::write> result [[texture(0)]],
                           texture2d<float> source [[texture(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (any(gid >= uint2(result.get_width(), result.get_height()))) return;
    uint2 p = gid * 2;
    result.write(float4(0.25 * (source.read(p).r + source.read(p + uint2(1, 0)).r + source.read(p + uint2(0, 1)).r
                                + source.read(p + uint2(1, 1)).r), 0.0, 0.0, 1.0), gid);
}

struct TideSearchUniforms {
    int blk;
    int stride;
    int2 range;
    int useBase;
    // The search grid (blocks across, down)
    int2 grid;
};

// Per block of `blk` × `blk` texels of the newer level (sampled every `stride` texels) and one row dy of the search: the
// integer offset within base ± range on that row with the least mean |newer(x) − older(x − v)| (×255), and on the first row
// that of no motion; base is the coarser level's vector, doubled (SEARCH, :55)
kernel void tideCameraSearch(texture2d<float, access::write> result [[texture(0)]],
                             texture2d<float> older [[texture(1)]],
                             texture2d<float> newer [[texture(2)]],
                             texture2d<float> base [[texture(3)]],
                             constant TideSearchUniforms &u [[buffer(0)]],
                             uint2 gid [[thread_position_in_grid]]) {
    int rows = 2 * u.range.y + 1;
    if (int(gid.x) >= u.grid.x || int(gid.y) >= u.grid.y * rows) return;
    int2 f = int2(gid);
    int2 p = int2(f.x, f.y / rows);
    int dy = f.y - p.y * rows - u.range.y;
    int2 last = int2(newer.get_width(), newer.get_height()) - 1;
    int2 o = p * u.blk;
    int side = u.blk / u.stride;
    int2 b0 = u.useBase == 1 ? int2(round(base.read(uint2(p)).rg * 2.0)) : int2(0);
    float b[64];
    int n = 0;
    for (int j = 0; j < side; j++) for (int i = 0; i < side; i++) { b[n] = newer.read(uint2(min(o + int2(i, j) * u.stride, last))).r; n++; }
    float best = 1e9;
    int2 bv = b0;
    for (int dx = -u.range.x; dx <= u.range.x; dx++) {
        int2 v = b0 + int2(dx, dy);
        float s = 0.0;
        int k = 0;
        for (int j = 0; j < side; j++) for (int i = 0; i < side; i++) {
            s += abs(b[k] - older.read(uint2(clamp(o + int2(i, j) * u.stride - v, int2(0), last))).r);
            k++;
        }
        if (s < best) { best = s; bv = v; }
    }
    float z = 0.0;
    if (dy == -u.range.y) {
        int k = 0;
        for (int j = 0; j < side; j++) for (int i = 0; i < side; i++) {
            z += abs(b[k] - older.read(uint2(min(o + int2(i, j) * u.stride, last))).r);
            k++;
        }
    }
    float m = float(n) / 255.0;
    result.write(float4(float2(bv), best / m, z / m), gid);
}

// Each block's best row (the first on a tie) and the no-motion difference (ROWS, :70)
kernel void tideCameraRows(texture2d<float, access::write> result [[texture(0)]],
                           texture2d<float> rowsBest [[texture(1)]],
                           constant int &rows [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
    if (any(gid >= uint2(result.get_width(), result.get_height()))) return;
    float4 first = rowsBest.read(uint2(gid.x, gid.y * rows));
    float4 best = first;
    for (int r = 1; r < rows; r++) {
        float4 c = rowsBest.read(uint2(gid.x, gid.y * rows + r));
        if (c.b < best.b) best = c;
    }
    result.write(float4(best.rg, best.b, first.a), gid);
}

struct TideLadderUniforms {
    float3x3 camera;
    TideBlockUniforms blocks;
    float2 sgn;
    float2 blockPx;
    float2 span;
    float2 lumaSize;
};

// Per block: the camera's motion (the homography), the search's local vector (median, bilinear) and the block's own vector;
// the camera's motion if it explains the block as well as the best, else the local vector if it does, else the block's
// own (LADDER, :78)
kernel void tideCameraLadder(texture2d<float, access::write> result [[texture(0)]],
                             texture2d<float> own [[texture(1)]],
                             texture2d<float> localField [[texture(2)]],
                             texture2d<float> older [[texture(3)]],
                             texture2d<float> newer [[texture(4)]],
                             constant TideLadderUniforms &u [[buffer(0)]],
                             uint2 gid [[thread_position_in_grid]]) {
    if (any(gid >= uint2(result.get_width(), result.get_height()))) return;
    float2 origin = float2(gid) * u.blocks.block;
    float2 vo = own.read(gid).rg;
    float2 c = (float2(gid) + 0.5) * u.blockPx;
    float s = u.lumaSize.x * 0.5;
    float2 pn = (c - u.lumaSize * 0.5) / s;
    float3 q = u.camera * float3(pn, 1.0);
    float2 vg = (pn - q.xy / q.z) * s * u.sgn;
    float2 vl = localField.sample(tideLinear, c / u.span).rg * u.sgn;
    float eo = tideMiss(older, newer, origin, vo, u.blocks);
    float eg = tideMiss(older, newer, origin, vg, u.blocks);
    float el = tideMiss(older, newer, origin, vl, u.blocks);
    float best = min(min(eg, el), eo);
    float2 v = vo;
    if (el <= best) v = vl;
    if (eg <= best) v = vg;
    result.write(float4(v, 0.0, 1.0), gid);
}

// Work without a result for GpuClockKeeper: one threadgroup's arithmetic, each step on the one before it
kernel void tideKeepClock(device float *output [[buffer(0)]], constant uint &iterations [[buffer(1)]], uint id [[thread_position_in_threadgroup]]) {
    float value = float(id) * 0.01f;
    for (uint i = 0; i < iterations; i++) value = fma(value, 0.999f, 0.001f);
    output[id] = value;
}
