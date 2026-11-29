#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

static float radians(float degrees) { return degrees * (M_PI_F / 180.0f); }

// [size]: the layer's size. A sample bent past the screen's edge is taken from the edge (clamped, as Android's shader does),
// never from outside the layer, where nothing is drawn and the background looked torn off the edges in black.
[[ stitchable ]] half4 delosIntroWave(float2 p, SwiftUI::Layer content, float2 center, float radius, float progress, float scale, float2 size) {
    float2 d = p - center;
    float dist = length(d);
    float x = (dist - radius) / ((90.0 + 220.0 * progress) * scale);
    float bend = x * exp(-x * x) * 1.65;
    float fade = pow(1.0 - progress, 1.4);
    float2 dir = dist > 0.001 ? d / dist : float2(0);
    half4 c = content.sample(clamp(p - dir * bend * 90.0 * scale * fade, float2(0.5), size - 0.5));
    c.rgb += half3(exp(-x * x * 2.0) * 0.14 * fade);
    return c;
}

[[ stitchable ]] half4 delosIntroCurtain(float2 p, half4 color, float2 center, float radius, float edge, float progress) {
    if (progress <= 0) return half4(0, 0, 0, 1);
    if (progress >= 1) return half4(0);
    return half4(0, 0, 0, clamp((distance(p, center) - max(radius - edge, 0.0)) / (2.0 * edge), 0.0, 1.0));
}

float introHash(uint i, uint k) {
    uint x = i * 374761393u + k * 668265263u;
    x = (x ^ (x >> 13u)) * 1274126177u;
    return float((x ^ (x >> 16u)) & 0xFFFFu) / 65535.0;
}
float introFront(float p) { return p < .2 ? .38 * (p / .2) : .38 + .62 * (1 - pow(1 - (p - .2) / .8, 2.4)); }
struct IntroDustOut {
    float4 position [[position]];
    float2 uv;
    float4 color;
    float4 glow;
    float2 shape; // disc radius relative to quad, rare glint
};

vertex IntroDustOut delosIntroDustVertex(uint vertexID [[vertex_id]], uint i [[instance_id]], constant float4 *u [[buffer(0)]]) {
    const float2 corners[6] = {float2(-1,-1), float2(1,-1), float2(-1,1), float2(-1,1), float2(1,-1), float2(1,1)};
    float2 uv = corners[vertexID], viewport = u[0].xy, center = u[1].xy;
    float t = u[0].z, unit = u[0].w / 40.0, stroke = 3 * unit, radius = 18.5 * unit, bump = u[1].w;
    float2 pos = center, axis = float2(1,0), halfSize = float2(1);
    float4 core = u[2], glow = u[2];
    float bright = 0, grain = 0, dotR = 1, glint = 0;
    if (i < 800) {
        float r1 = introHash(i,1), r2 = introHash(i,2), r3 = introHash(i,3), r4 = introHash(i,4), r5 = introHash(i,5);
        float along = float(i) / 800.0;
        float land = 3800 + 300 + along * 2100 + (r1 - .5) * 300;
        float flight = 3200 + r2 * 1000;
        float p = clamp((t - (land - flight)) / flight, 0.0, 1.0);
        float target = 135 + 360 * along;
        float home = radius * (1 + (r3 - .5) * .16);
        float r0 = radius * (6.5 + 2.5 * r5);
        float from = 90 + (r3 - .5) * 30;
        float laps = 360 * (1 + floor(r2 * 2.99));
        float turn = 1 - pow(1 - pow(p,2.8),1.6);
        float deg = radians(from + (target + laps - from) * turn);
        float wobble = sin(p * 3.1416 * (2 + 2 * r1) + r4 * 6.28) * radius * .16 * pow(1 - p,1.5);
        float r = home + (r0 - home) * pow(1 - p,2.6) + wobble;
        pos = center + float2(cos(deg),sin(deg)) * r * (p >= 1 ? bump : 1);
        float z = introHash(i,9), loose = pow(1 - p,1.3);
        float2 home2 = center + float2(cos(radians(target)),sin(radians(target))) * home;
        if (p < 1) {
            pos = home2 + (pos - home2) * (1 + (z - .45) * 1.1 * loose);
            pos += float2(introHash(i,10) - .5,introHash(i,11) - .5) * radius * float2(3.4,2.6) * loose * (.5 + z);
        }
        float fade = min(p / .12,1.0) * (.75 + .25 * sin(t * (.004 + .006 * r2) + r3 * 6.28));
        if (t > 6850) {
            float wave = clamp((t - 6850) / 3600,0.0,1.0);
            float reach = length(max(center,viewport - center)) + 160 * u[1].z;
            float waveRadius = radius + (reach - radius) * introFront(wave);
            float out = (waveRadius - radius) * (.4 + .35 * r4 + .6 * z);
            pos += float2(cos(radians(target)),sin(radians(target))) * out;
            fade *= 1 - clamp((t - 6850) / 1500,0.0,1.0);
        }
        grain = introHash(i,6);
        bool blue = introHash(i,12) < .07;
        bool warm = !blue && r4 < .3;
        core = blue ? mix(u[3],float4(1),.3) : warm ? u[2] : mix(u[2],float4(1),.6 + .35 * introHash(i,7));
        dotR = stroke * (.03 + .15 * pow(grain,3)) * (.55 + 1.1 * z) * (blue ? 1.6 : 1);
        bright = fade * (.45 + .55 * introHash(i,8)) * (.6 + .4 * grain) * (.4 + .6 * z) * (blue ? .5 : 1);
        glow = (blue || (z > .6 && grain > .35)) ? (blue ? core : u[2]) * float4(1,1,1,.15) : float4(0);
        glint = !blue && introHash(i,13) > .975 ? 1 : 0;
        halfSize = float2(dotR * (glint > 0 ? 7 : 4.5));
    } else {
        uint j = i - 800;
        float s1 = introHash(j,11), s2 = introHash(j,12), s3 = introHash(j,13), s4 = introHash(j,14), s5 = introHash(j,15);
        float since = max(t - 6850,0.0), life = 900 + 1700 * s1, age = since / life;
        float angle = s2 * 6.2832;
        float2 dir = float2(cos(angle),sin(angle));
        float v0 = unit * (.15 + .8 * pow(s3,1.6)), decay = exp(-.0028 * since), gust = since / 2000;
        float2 wind = float2(40,-26) * unit * gust * gust;
        float sway = sin(since * (.003 + .004 * s4) + s5 * 6.28) * unit * 4 * age;
        pos = center + dir * radius * bump + dir * (v0 / .0028 * (1 - decay)) + wind + float2(-dir.y,dir.x) * sway;
        float2 vel = dir * v0 * decay + float2(80,-52) * unit * gust / 2000;
        axis = normalize(vel + float2(.00001,0));
        float speed = length(vel);
        pos -= vel * 13;
        dotR = unit * (.2 + .35 * s3) * .5;
        halfSize = float2(speed * 13 + dotR,dotR);
        core = s5 < .55 ? u[2] : mix(u[2],float4(1),.8);
        bright = (t > 6850 && age < 1) ? pow(1 - age,1.3) * (.55 + .45 * sin(since * (.02 + .03 * s4) + s5 * 40)) : 0;
        glow = float4(0);
    }
    float2 offset = axis * uv.x * halfSize.x + float2(-axis.y,axis.x) * uv.y * halfSize.y;
    float2 point = pos + offset;
    IntroDustOut result;
    result.position = float4(point / viewport * float2(2,-2) + float2(-1,1),0,1);
    result.uv = uv;
    result.color = float4(core.rgb,clamp(bright,0.0,1.0));
    result.glow = float4(glow.rgb,glow.a * bright);
    result.shape = float2(i < 800 ? dotR / halfSize.x : -1,glint);
    return result;
}

fragment float4 delosIntroDustFragment(IntroDustOut in [[stage_in]]) {
    if (in.shape.x < 0) return in.color;
    float d = length(in.uv), r = in.shape.x;
    float aa = max(fwidth(d),.003);
    float disc = 1 - smoothstep(r - aa,r + aa,d);
    float halo = d < r * 4.5 ? 1 : 0;
    float arms = in.shape.y * .55 * ((abs(in.uv.x) < r * .25 || abs(in.uv.y) < r * .25) ? 1 : 0);
    float alpha = in.color.a * max(disc,arms) + in.glow.a * halo;
    float3 rgb = (in.color.rgb * in.color.a * max(disc,arms) + in.glow.rgb * in.glow.a * halo) / max(alpha,.00001);
    return float4(rgb,alpha);
}
