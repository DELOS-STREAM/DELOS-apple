#include <metal_stdlib>
using namespace metal;

// The PlayStation side's dust and its large lights (PlayStationDust.swift; PsDust.kt), in picture pixels. A compute pass places every mote of
// the population; each of its parts (a point or a soft spot, its halo, its glint) is a quad, one that does not show has no area.

// A mote of the population (PlayStationDust.Mote)
struct DustMote {
    float x, y, threshold, swayA, swayB, twinkle, brightness;
    uint pace, layer, kind;
};

// What is drawn of a mote (PlayStationDust.Part): it shows while its light lies over [least] and not over [most]
struct DustPart {
    uint mote, shape, tint;
    float amp, radius, least, most;
};

struct DustLayer {
    float z, index, periodX, periodY;
    float flowX, flowY, width, sway;
    float2 cloud, clump;
    float bendA, bendB, cloudShift, clumpShift;
};

struct DustFrame {
    // The picture's size and the layer's pixels per picture pixel
    float width, height, scale;
    uint count;
    float swayX, swayY, turn;
    uint turns;
    // The color classes of the soft spots and the glints, premultiplied; without alpha they add up
    float4 tints[6];
    DustLayer layers[9];
};

// A large light (PlayStationLights.sprites)
struct DustLight {
    float x, y, radius, shape;
    float4 color;
    float4 rim;
};

struct DustOut {
    float4 position [[position]];
    // From the middle, in the layer's pixels
    float2 at;
    float4 color [[flat]];
    float4 rim [[flat]];
    float radius [[flat]];
    uint shape [[flat]];
};

// PlayStationDust.Shape; the one after these is a giant light
constant uint dustPoint = 0, dustSoft = 1, dustGlint = 2, dustDisc = 3;

static float dustHash(int x, int y) {
    uint h = uint(x) * 374761393u + uint(y) * 668265263u + 977u * 1274126177u;
    h = (h ^ (h >> 13)) * 1274126177u;
    h ^= h >> 16;
    return float(h & 0xFFFFFFu) / 16777216.0;
}

static float dustNoise(float2 p, float2 size) {
    float2 cell = floor(p), t = p - cell;
    int2 n = int2(size), i = int2(cell) % n, j = (i + 1) % n;
    t = t * t * (3.0 - 2.0 * t);
    return mix(mix(dustHash(i.x, i.y), dustHash(j.x, i.y), t.x), mix(dustHash(i.x, j.y), dustHash(j.x, j.y), t.x), t.y);
}

static float dustTone(float light) { return 1.0 - exp(-1.35 * light); }

// How much of the chance to be seen and of the brightness the stream of dust gives at the mote's height
static float dustStream(DustMote m, DustLayer l, float height) {
    float v = m.y + l.flowY;
    v -= (v >= l.periodY ? l.periodY : 0.0) + height * (600.0 / 1080.0) + 320.0;
    float second = (v + 330.0 / l.z) / (l.width * 0.55);
    return max(exp(-v * v / (2.0 * l.width * l.width)), exp(-second * second / 2.0) * 0.8);
}

static bool dustKept(DustMote m, DustLayer l, float stream) {
    float clump = dustNoise(float2(m.x * l.clump.x / l.periodX + l.index * 7.1, m.y * l.clump.y / l.periodY + l.clumpShift), l.clump);
    if (m.kind == 0) {
        float c = smoothstep(0.62, 0.84, clump);
        return m.threshold <= 0.139 * (0.2 + 0.8 * stream) * c * c;
    }
    float field = dustNoise(float2(m.x * l.cloud.x / l.periodX + l.cloudShift, m.y * l.cloud.y / l.periodY + l.index * 3.0), l.cloud);
    float cloud = pow(smoothstep(0.3, 0.78, field), 1.6);
    if (m.kind == 1) {
        return m.threshold <= 0.0026 + 0.593 * (0.3 + 0.7 * stream) * pow(smoothstep(0.3, 0.62, clump), 1.2) * (0.6 + 0.4 * cloud);
    }
    return m.threshold <= (0.02 + 0.5 * stream * cloud) * (m.kind == 3 ? 0.7 : 0.103);
}

// Where each mote is, its light and its twinkle; a twinkle under nothing: it does not show
kernel void delosPlayStationDustPlace(constant DustFrame &u [[buffer(0)]], device const DustMote *motes [[buffer(1)]],
                                      device float4 *places [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    if (i >= u.count) { return; }
    places[i] = float4(0.0, 0.0, 0.0, -1.0);
    DustMote m = motes[i];
    DustLayer l = u.layers[m.layer];
    float x = m.x + l.flowX;
    x += cos(u.swayX + m.swayA) * l.sway - 80.0 - (x >= l.periodX ? l.periodX : 0.0);
    if (x < -40.0 || x > u.width + 40.0) { return; }
    float v = m.y + l.flowY;
    float y = v - (v >= l.periodY ? l.periodY : 0.0) - 320.0 + sin(u.swayY + m.swayB) * l.sway
        + 170.0 * sin(x * 0.0022 / l.z + l.bendA) + 70.0 * sin(x * 0.0057 + l.bendB);
    if (y < -40.0 || y > u.height + 40.0) { return; }
    float stream = dustStream(m, l, u.height);
    if (!dustKept(m, l, stream)) { return; }
    // The mote twinkles 1 + 3 pace / 2^24 times while the clock turns once. The whole turns count in integers, which lose nothing
    float turns = m.twinkle + u.turn * (1.0 + 3.0 * float(m.pace) / 16777216.0) + float((3u * m.pace * u.turns) & 0xFFFFFFu) / 16777216.0;
    float twinkle = 0.5 + 0.5 * sin(fract(turns) * 2.0 * M_PI_F);
    places[i] = float4(x, y, (0.2 + 0.8 * stream) * m.brightness * twinkle, twinkle);
}

static DustOut dustQuad(uint corner, float2 centre, float reach, constant DustFrame &u) {
    DustOut out;
    out.at = (float2(corner & 1, corner >> 1) * 2.0 - 1.0) * reach;
    out.position = float4((centre * u.scale + out.at) / (float2(u.width, u.height) * u.scale) * float2(2.0, -2.0) + float2(-1.0, 1.0), 0.0, 1.0);
    return out;
}

vertex DustOut delosPlayStationDustVertex(uint corner [[vertex_id]], uint i [[instance_id]], constant DustFrame &u [[buffer(0)]],
                                          device const float4 *places [[buffer(1)]], device const DustPart *parts [[buffer(2)]],
                                          constant float4 *steps [[buffer(3)]]) {
    DustOut hidden = {};
    hidden.position = float4(-2.0, -2.0, 0.0, 1.0);
    DustPart part = parts[i];
    float4 place = places[part.mote];
    if (place.w < 0.0) { return hidden; }
    float amp = part.amp * (part.shape == dustGlint ? place.w : place.z), light = dustTone(part.shape == dustGlint ? amp * 0.6 : amp);
    if (amp <= part.least || amp > part.most || light < 0.008) { return hidden; }
    float radius = part.radius * u.scale;
    float4 color = u.tints[part.tint] * light;
    if (part.shape == dustPoint) {
        // The points' light comes in steps of 0.7
        color = steps[part.tint * 14 + uint(clamp(round(log(light) / log(0.7)), 0.0, 13.0))];
        // The edge is a pixel wide: the circle with one has the light of the sharp circle
        float soft = sqrt(max(radius * radius - 1.0 / 12.0, 0.25));
        color *= min(1.0, radius * radius / (soft * soft + 1.0 / 12.0));
        radius = soft;
    }
    DustOut out = dustQuad(corner, place.xy, part.shape == dustSoft ? radius : radius + 1.0, u);
    out.color = color;
    out.rim = float4(0.7 * u.scale, 0.0, 0.0, 0.0);
    out.radius = radius;
    out.shape = part.shape;
    return out;
}

vertex DustOut delosPlayStationLightVertex(uint corner [[vertex_id]], uint i [[instance_id]], constant DustFrame &u [[buffer(0)]],
                                           constant DustLight *lights [[buffer(1)]]) {
    DustLight light = lights[i];
    DustOut out = dustQuad(corner, float2(light.x, light.y), light.radius * u.scale, u);
    out.color = light.color;
    out.rim = light.rim;
    out.radius = light.radius * u.scale;
    out.shape = uint(light.shape);
    return out;
}

// How much of the pixel at [at] a bar covers that reaches [reach] to both sides
static float dustBar(float at, float reach) { return clamp(min(at + 0.5, reach) - max(at - 0.5, -reach), 0.0, 1.0); }

fragment half4 delosPlayStationDust(DustOut in [[stage_in]]) {
    float share;
    if (in.shape == dustPoint) {
        share = clamp(in.radius - length(in.at) + 0.5, 0.0, 1.0);
    } else if (in.shape == dustGlint) {
        share = max(dustBar(in.at.x, in.radius) * dustBar(in.at.y, in.rim.x), dustBar(in.at.y, in.radius) * dustBar(in.at.x, in.rim.x));
    } else {
        float d = length(in.at) / in.radius;
        if (in.shape == dustSoft) {
            // What is left of the spot's light at its edge, exp(-3.3 * 3.3 / 2), is taken away from all of it
            constexpr float last = 0.00431784;
            share = max(0.0, (exp(-d * d * (3.3 * 3.3 / 2.0)) - last) / (1.0 - last));
        } else {
            float disc = 1.0 - smoothstep(in.rim.x, in.rim.y, d), rim = smoothstep(in.rim.z, in.rim.w, d) * disc;
            share = in.shape == dustDisc ? disc * (0.55 + 0.45 * rim) : (disc * 0.065 + rim * 0.05) / 0.115;
        }
    }
    return half4(in.color * share);
}
