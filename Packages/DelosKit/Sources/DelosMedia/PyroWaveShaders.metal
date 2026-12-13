// PyroWave's decoder on the GPU (PyroWaveDecoder.swift): the dequantiser, the inverse CDF 9/7 wavelet transform and the
// chroma interleave into the decoded pixel buffer's CbCr plane.
//
// `dequantKernel` is a port of `shaders/wavelet_dequant.comp` and `idwtKernel` of `shaders/idwt.comp` and `dwt_common.h`
// of PyroWave (Themaister/pyrowave 186f0393b77f7755953b5ecde994bb1cec2e4155 as DELOS for Android vendors it in
// app/src/main/jni/pyrowave/pyrowave, with Nonary's patches), under this notice:
//
//     Copyright (c) 2025 Hans-Kristian Arntzen
//
//     Permission is hereby granted, free of charge, to any person obtaining
//     a copy of this software and associated documentation files (the
//     "Software"), to deal in the Software without restriction, including
//     without limitation the rights to use, copy, modify, merge, publish,
//     distribute, sublicense, and/or sell copies of the Software, and to
//     permit persons to whom the Software is furnished to do so, subject to
//     the following conditions:
//
//     The above copyright notice and this permission notice shall be
//     included in all copies or substantial portions of the Software.
//
//     THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
//     EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
//     MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
//     IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
//     CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
//     TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
//     SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
//
// The arithmetic is Android's default, `PYROWAVE_PRECISION=1`: fp16 band images for the two finest levels and fp32 below,
// fp32 arithmetic, fp16 threadgroup memory. The payload is read as bytes, 16-bit and 32-bit words of one buffer
// (`STORAGE_MODE == 0`). The SIMD-group scans need Apple GPU family 7 (A14, M1) or newer, with SIMD groups of 32 threads:
// a 128-thread threadgroup has four, which is the path `wavelet_dequant.comp` takes for subgroups of up to 32 lanes.
// Writes outside a texture are skipped explicitly; Vulkan discards them, Metal does not promise to.

#include <metal_stdlib>
using namespace metal;

constant bool DCShift [[function_constant(0)]];
// The plane is a 10-bit format with its samples in the high bits of 16-bit words (`xf20`, `x420`, `xf44`, `x444`)
constant bool TenBitOutput [[function_constant(1)]];

inline int2 unswizzle8x8(uint index) {
    uint y = extract_bits(index, 0, 1);
    uint x = extract_bits(index, 1, 2);
    y |= extract_bits(index, 3, 2) << 1;
    x |= extract_bits(index, 5, 1) << 2;
    return int2(int(x), int(y));
}

// A decoded sample as the plane stores it: 10-bit planes get the 10-bit code in the high bits.
template <typename T>
inline T planeValue(T v) {
    if (TenBitOutput) {
        return T(rint(saturate(float(v)) * 1023.0f) * (64.0f / 65535.0f));
    }
    return v;
}

// MARK: Dequantisation (wavelet_dequant.comp)

struct DequantParams {
    int2 resolution;
    int outputLayer;
    int blockOffset32x32;
    int blockStride32x32;
};

// Bits [0, count) of v; count may be 0.
inline uint lowBits(uint v, uint count) { return v & ((1u << count) - 1u); }

constant int kMaxScaleExp = 4;

inline float decodeQuant(uint quantCode) {
    // Custom FP formulation: (8 + m) * 2^(20 + e) / 2^23, written as a power of two so that no code shifts out of range
    int e = kMaxScaleExp - int(quantCode >> 3);
    int m = int(quantCode) & 0x7;
    return ldexp(float(8 + m), e - 3);
}

inline float decodeQuantScale(uint code) { return float(code) / 8.0f + 0.25f; }

// The eight magnitudes of one 4 x 2 subblock, with the deadzone's half added to the non-zero ones; v[j][i] is pixel
// (i, j) of the subblock.
inline void decodePayload(device const uchar* payload8, uint codeWord, uint qBits, uint offset, uint blockIndex,
                          thread float (&v)[2][4]) {
    for (int j = 0; j < 2; j++) for (int i = 0; i < 4; i++) v[j][i] = 0.0f;
    if (codeWord == 0) {
        return;
    }
    uint bitOffset = 2 * blockIndex;

    // First, the offset that our 4 x 2 block starts on
    uint lsbs = codeWord & 0x5555u;
    uint msbs = codeWord & 0xaaaau;
    msbs |= msbs >> 1;
    uint byteOffset = popcount(lowBits(lsbs, bitOffset)) + popcount(lowBits(msbs, bitOffset)) + qBits * blockIndex + offset;

    uint payload = uint(payload8[byteOffset]);
    uint localControlWord = extract_bits(codeWord, bitOffset, 2);
    uint decodedAbs[8] = {0, 0, 0, 0, 0, 0, 0, 0};
    int planeIterations = int(qBits + localControlWord);

    for (int q = planeIterations - 1; q >= 0; q--) {
        for (int b = 0; b < 8; b++) {
            decodedAbs[b] |= ((payload >> b) & 1u) << q;
        }
        byteOffset++;
        payload = uint(payload8[byteOffset]);
    }

    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 2; j++) {
            float value = float(decodedAbs[i * 2 + j]);
            if (value != 0.0f) value += 0.5f;
            v[j][i] = value;
        }
    }
}

// One threadgroup decodes one 32 x 32 block of one band: each thread a 4 x 2 subblock.
template <typename T>
kernel void dequantKernel(texture2d_array<T, access::write> out [[texture(0)]],
                          device const uint* payloadOffsets [[buffer(0)]],
                          device const uint* payload32 [[buffer(1)]],
                          constant DequantParams& p [[buffer(2)]],
                          uint2 wg [[threadgroup_position_in_grid]],
                          uint localIndex [[thread_index_in_threadgroup]],
                          uint simdLane [[thread_index_in_simdgroup]],
                          uint simdIndex [[simdgroup_index_in_threadgroup]],
                          uint simdWidth [[threads_per_simdgroup]],
                          uint simdCount [[simdgroups_per_threadgroup]]) {
    threadgroup uint sharedSignOffset;
    threadgroup uint sharedPlaneByteOffsets[16];
    threadgroup uint sharedSignScan[128 / 4];

    device const ushort* payload16 = reinterpret_cast<device const ushort*>(payload32);
    device const uchar* payload8 = reinterpret_cast<device const uchar*>(payload32);

    int blockIndex32x32 = p.blockOffset32x32 + int(wg.y) * p.blockStride32x32 + int(wg.x);

    uint blockLocalIndex = extract_bits(localIndex, 0, 3);
    uint blockX = extract_bits(localIndex, 3, 2);
    uint blockY = extract_bits(localIndex, 5, 2);
    uint linearBlock = blockY * 4 + blockX;

    // Each thread decodes 8 values
    int2 coord = int2(wg) * 32 + 8 * int2(int(blockX), int(blockY)) + unswizzle8x8(blockLocalIndex << 3);
    uint layer = uint(p.outputLayer);

    uint offsetU32 = payloadOffsets[blockIndex32x32];
    if (offsetU32 == ~0u) {
        // A missing block is all zeros; every thread of the threadgroup sees the same offset, so no barrier follows
        for (int j = 0; j < 2; j++) {
            for (int i = 0; i < 4; i++) {
                int2 c = coord + int2(i, j);
                if (c.x < p.resolution.x && c.y < p.resolution.y) out.write(vec<T, 4>(T(0)), uint2(c), layer);
            }
        }
        return;
    }

    uint ballot = payload32[offsetU32] & 0xffffu;
    uint qCode = payload32[offsetU32 + 1] & 0xffu;
    uint ballotCount = popcount(ballot);

    // The first 16 threads find where the bit planes of each 8 x 8 block start (all threads take part in the scan, the
    // others with nothing to add, so the SIMD-group function never runs in divergent control flow)
    {
        uint controlWord = 0;
        uint qBits = 0;
        if (localIndex < 16 && extract_bits(ballot, localIndex, 1) != 0) {
            uint localCodeOffset = popcount(lowBits(ballot, localIndex));
            controlWord = uint(payload16[offsetU32 * 2 + 4 + localCodeOffset]);
            qBits = uint(payload8[offsetU32 * 4 + 8 + ballotCount * 2 + localCodeOffset]) & 0xfu;
        }
        uint lsbs = controlWord & 0x5555u;
        uint msbs = controlWord & 0xaaaau;
        msbs |= msbs >> 1;
        uint byteCost = popcount(lsbs) + popcount(msbs) + qBits * 8;
        uint byteScan = offsetU32 * 4 + 8 + 3 * ballotCount + simd_prefix_inclusive_sum(byteCost);
        if (localIndex < 16) {
            if (localIndex == 15) sharedSignOffset = 8 * byteScan;
            sharedPlaneByteOffsets[localIndex] = byteScan - byteCost;
        }
    }

    threadgroup_barrier(mem_flags::mem_threadgroup);

    float v[2][4];
    uint significantCount = 0;

    if (extract_bits(ballot, linearBlock, 1) != 0) {
        uint localCodeOffset = popcount(lowBits(ballot, linearBlock));
        uint controlWord = uint(payload16[offsetU32 * 2 + 4 + localCodeOffset]);
        uint controlWord2 = uint(payload8[offsetU32 * 4 + 8 + ballotCount * 2 + localCodeOffset]);

        decodePayload(payload8, controlWord, controlWord2 & 0xfu, sharedPlaneByteOffsets[linearBlock], blockLocalIndex, v);

        for (int j = 0; j < 2; j++) {
            for (int i = 0; i < 4; i++) significantCount += v[j][i] != 0.0f ? 1u : 0u;
        }

        // QUANT_SCALE_OFFSET - 16 = 4, QUANT_SCALE_BITS = 4 (constants.h)
        float invScale = decodeQuant(qCode) * decodeQuantScale(extract_bits(controlWord2, 4, 4));
        for (int j = 0; j < 2; j++) {
            for (int i = 0; i < 4; i++) v[j][i] *= invScale;
        }
    } else {
        for (int j = 0; j < 2; j++) for (int i = 0; i < 4; i++) v[j][i] = 0.0f;
    }

    // How many significant coefficients come before this thread's: within the SIMD group, then across them
    uint significantScan = simd_prefix_inclusive_sum(significantCount);
    if (simdLane == simdWidth - 1) sharedSignScan[simdIndex] = significantScan;

    threadgroup_barrier(mem_flags::mem_threadgroup);
    {
        uint total = localIndex < simdCount ? sharedSignScan[localIndex] : 0u;
        uint scanned = simd_prefix_inclusive_sum(total);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (localIndex < simdCount) sharedSignScan[localIndex] = scanned;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    // Where this thread's sign bits start
    uint signOffset = sharedSignOffset + significantScan - significantCount;
    if (simdIndex != 0) signOffset += sharedSignScan[simdIndex - 1];

    uint signWord = payload32[signOffset / 32 + 0];
    uint signWordUpper = payload32[signOffset / 32 + 1];
    uint maskedSignOffset = signOffset & 31u;
    if (maskedSignOffset != 0) {
        signWord >>= maskedSignOffset;
        signWord |= signWordUpper << (32 - maskedSignOffset);
    }

    // Clock out the sign bits as needed
    uint signCounter = 0;
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 2; j++) {
            if (v[j][i] != 0.0f) {
                v[j][i] *= 1.0f - 2.0f * float((signWord >> signCounter) & 1u);
                signCounter++;
            }
        }
    }

    for (int j = 0; j < 2; j++) {
        for (int i = 0; i < 4; i++) {
            int2 c = coord + int2(i, j);
            if (c.x < p.resolution.x && c.y < p.resolution.y) out.write(vec<T, 4>(T(v[j][i])), uint2(c), layer);
        }
    }
}

template [[host_name("pyrowave_dequant_h")]] kernel void dequantKernel<half>(
    texture2d_array<half, access::write>, device const uint*, device const uint*, constant DequantParams&, uint2, uint, uint,
    uint, uint, uint);
template [[host_name("pyrowave_dequant_f")]] kernel void dequantKernel<float>(
    texture2d_array<float, access::write>, device const uint*, device const uint*, constant DequantParams&, uint2, uint, uint,
    uint, uint, uint);

// MARK: Inverse wavelet transform (idwt.comp)

struct IDWTParams {
    int2 resolution;       // transposed, as in PyroWave: x = band height, y = band width
    float2 invResolution;
};

constant int kApronHalf = 2;
constant int kRowStride = 41;  // (32 + 2 * 4) interleaved samples per row, plus one to spread the banks
constexpr sampler mirrorSampler(coord::normalized, address::mirrored_repeat, filter::nearest);

// The 2 x 2 texels of one band around an integer position, in the order PyroWave's `.wxzy` swizzle gives them. The
// coordinate tweaks turn the sampler's mirrored repeat (edge texel repeated) into the whole-sample symmetric extension
// of JPEG 2000 for the interleaved signal.
template <typename T>
inline vec<T, 4> gatherBand(texture2d_array<T, access::sample> tex, int2 coord, bool evenX, bool evenY,
                            int2 res, float2 inv, uint layer) {
    coord -= int2(evenX && coord.x < 0, evenY && coord.y < 0);
    coord += 1;
    coord += int2(!evenX && coord.x >= res.x, !evenY && coord.y >= res.y);
    float2 uv = float2(coord) * inv;
    return tex.gather(mirrorSampler, uv.yx, layer).wxzy;
}

template <typename T>
inline void loadQuad(texture2d_array<T, access::sample> tex, threadgroup half2* sb, int2 base, int2 local,
                     int2 res, float2 inv) {
    int2 c = base + local;
    vec<T, 4> t0 = gatherBand(tex, c, true, true, res, inv, 0);
    vec<T, 4> t1 = gatherBand(tex, c, false, true, res, inv, 2);
    vec<T, 4> t2 = gatherBand(tex, c, true, false, res, inv, 1);
    vec<T, 4> t3 = gatherBand(tex, c, false, false, res, inv, 3);
    threadgroup half2* r0 = sb + (local.y + 0) * kRowStride + 2 * local.x;
    threadgroup half2* r1 = sb + (local.y + 1) * kRowStride + 2 * local.x;
    r0[0] = half2(half(t0.x), half(t2.x));
    r0[1] = half2(half(t1.x), half(t3.x));
    r0[2] = half2(half(t0.y), half(t2.y));
    r0[3] = half2(half(t1.y), half(t3.y));
    r1[0] = half2(half(t0.z), half(t2.z));
    r1[1] = half2(half(t1.z), half(t3.z));
    r1[2] = half2(half(t0.w), half(t2.w));
    r1[3] = half2(half(t1.w), half(t3.w));
}

// CDF 9/7 synthesis: the four lifting steps of ITU-T T.800 F.4.8.2 on a run of interleaved samples.
template <int P>
inline void lift(thread float2 (&v)[P]) {
    const float alpha = -1.586134342059924f;
    const float beta = -0.052980118572961f;
    const float gamma = 0.882911075530934f;
    const float delta = 0.443506852043971f;
    #pragma unroll
    for (int i = 2; i < P - 1; i += 2) v[i] -= delta * (v[i - 1] + v[i + 1]);
    #pragma unroll
    for (int i = 3; i < P - 2; i += 2) v[i] -= gamma * (v[i - 1] + v[i + 1]);
    #pragma unroll
    for (int i = 4; i < P - 3; i += 2) v[i] -= beta * (v[i - 1] + v[i + 1]);
    #pragma unroll
    for (int i = 5; i < P - 4; i += 2) v[i] -= alpha * (v[i - 1] + v[i + 1]);
}

template <int P>
inline void loadScaled(threadgroup half2* sb, int2 lc, thread float2 (&v)[P]) {
    const float k = 1.230174104914001f;
    const float invK = 1.0f / 1.230174104914001f;
    #pragma unroll
    for (int i = 0; i < P; i += 2) {
        v[i + 0] = float2(sb[lc.y * kRowStride + lc.x + i + 0]) * k;
        v[i + 1] = float2(sb[lc.y * kRowStride + lc.x + i + 1]) * invK;
    }
}

// Stores the inner samples of `v` transposed: the pair axis and the run axis swap places.
template <int P>
inline void storeTransposed(threadgroup half2* sb, int2 lc, thread float2 (&v)[P]) {
    #pragma unroll
    for (int i = kApronHalf; i < P / 2 - kApronHalf; i++) {
        float2 a = v[2 * i + 0];
        float2 b = v[2 * i + 1];
        int row = (lc.x >> 1) + (i - kApronHalf);
        sb[row * kRowStride + 2 * lc.y + 0] = half2(float2(a.x, b.x));
        sb[row * kRowStride + 2 * lc.y + 1] = half2(float2(a.y, b.y));
    }
}

inline void inverse8x2(threadgroup half2* sb, uint li) {
    float2 v[16];
    int2 lc = int2(8 * int(li % 4), int(li / 4));
    loadScaled<16>(sb, lc, v);
    lift<16>(v);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    storeTransposed<16>(sb, lc, v);
}

inline void inverse4x2(threadgroup half2* sb, uint li, bool active, int yOffset) {
    float2 v[12];
    int2 lc = int2(4 * int(li % 8), int(li / 8) + yOffset);
    if (active) {
        loadScaled<12>(sb, lc, v);
        lift<12>(v);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (active) {
        storeTransposed<12>(sb, lc, v);
    }
}

// One 64-thread threadgroup turns a 16 x 16 block of each of the four bands of a level into 32 x 32 output samples:
// the LL band of the next finer level, or (with `DCShift`) the decoded plane.
template <typename TIn, typename TOut>
kernel void idwtKernel(texture2d_array<TIn, access::sample> tex [[texture(0)]],
                       texture2d<TOut, access::write> out [[texture(1)]],
                       constant IDWTParams& p [[buffer(0)]],
                       uint3 wg [[threadgroup_position_in_grid]],
                       uint li [[thread_index_in_threadgroup]]) {
    threadgroup half2 sb[20 * kRowStride];

    int2 base = int2(wg.xy) * 16 - kApronHalf;
    loadQuad(tex, sb, base, 2 * unswizzle8x8(li), p.resolution, p.invResolution);
    int2 horiz = int2(16 + 2 * int(li % 2), 2 * int(li / 2));
    if (horiz.y < 16 + 2 * kApronHalf) {
        loadQuad(tex, sb, base, horiz, p.resolution, p.invResolution);
    }
    int2 vert = horiz.yx;
    if (vert.x < 16) {
        loadQuad(tex, sb, base, vert, p.resolution, p.invResolution);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    // Horizontal transform, the apron too, then the vertical one
    inverse8x2(sb, li);
    inverse4x2(sb, li, li < 32, 16);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    inverse8x2(sb, li);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    int2 lc = unswizzle8x8(li);
    int2 origin = 32 * int2(int(wg.y), int(wg.x));
    uint width = out.get_width(), height = out.get_height();
    for (int y = lc.y; y < 16; y += 8) {
        for (int x = lc.x; x < 32; x += 8) {
            float2 v = float2(sb[y * kRowStride + x]);
            if (DCShift) {
                v += 0.5f;
            }
            uint2 c0 = uint2(origin + int2(2 * y + 0, x));
            uint2 c1 = uint2(origin + int2(2 * y + 1, x));
            if (c0.x < width && c0.y < height) out.write(vec<TOut, 4>(planeValue(TOut(v.x))), c0);
            if (c1.x < width && c1.y < height) out.write(vec<TOut, 4>(planeValue(TOut(v.y))), c1);
        }
    }
}

// host_name: pyrowave_idwt_<input>_<output>, h = half, f = float.
template [[host_name("pyrowave_idwt_h_h")]] kernel void idwtKernel<half, half>(
    texture2d_array<half, access::sample>, texture2d<half, access::write>, constant IDWTParams&, uint3, uint);
template [[host_name("pyrowave_idwt_h_f")]] kernel void idwtKernel<half, float>(
    texture2d_array<half, access::sample>, texture2d<float, access::write>, constant IDWTParams&, uint3, uint);
template [[host_name("pyrowave_idwt_f_h")]] kernel void idwtKernel<float, half>(
    texture2d_array<float, access::sample>, texture2d<half, access::write>, constant IDWTParams&, uint3, uint);
template [[host_name("pyrowave_idwt_f_f")]] kernel void idwtKernel<float, float>(
    texture2d_array<float, access::sample>, texture2d<float, access::write>, constant IDWTParams&, uint3, uint);

// MARK: Chroma interleave (DELOS's own)

// The decoded Cb and Cr planes into the two-channel CbCr plane of the pixel buffer the renderer draws.
kernel void pyrowaveInterleave(texture2d<float, access::read> cb [[texture(0)]],
                               texture2d<float, access::read> cr [[texture(1)]],
                               texture2d<float, access::write> cbcr [[texture(2)]],
                               uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= cbcr.get_width() || gid.y >= cbcr.get_height()) {
        return;
    }
    float2 v = saturate(float2(cb.read(gid).r, cr.read(gid).r));
    cbcr.write(float4(planeValue(v.x), planeValue(v.y), 0.0f, 1.0f), gid);
}
