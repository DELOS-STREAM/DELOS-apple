// The backdrop's one pass (AmbientRenderer, BackdropPicture.swift): over the theme color the game background, its fade into the theme color,
// the animated background and the vignette, each blended by the render target the way Core Animation blended the layers they were. Colors are
// gamma encoded and premultiplied.
#include <metal_stdlib>
using namespace metal;

struct BackdropIn {
    float4 position [[position]];
};

struct HeroIn {
    float4 position [[position]];
    float2 uv;
};

// The hero area as a quad round the middle of the screen. 0: the area's and the view's size in points; [pose] is HeroTilt.transform's matrix
vertex HeroIn delosHeroVertex(uint id [[vertex_id]], constant float4 *u [[buffer(0)]], constant float4x4 &pose [[buffer(1)]]) {
    float2 corner = float2(id & 1, id >> 1);
    float4 p = pose * float4((corner - 0.5) * u[0].xy, 0.0, 1.0);
    return HeroIn { float4(p.x * 2.0 / u[0].z, -p.y * 2.0 / u[0].w, 0.0, p.w), corner };
}

// The games' backgrounds, the oldest first, as the group they are: the new one over those that fade out, the group at its opacity. Every game
// has three textures: its still picture, and the animated one's older and newer pass. 0: the target's size in pixels, the group's opacity, the
// number of games; then for each game 1 how much of it shows, of its still, of the animated one and of the newer pass, 2 whether its picture
// has the screen's shape and does not tilt (a placeholder)
fragment half4 delosHero(HeroIn in [[stage_in]], constant float4 *u [[buffer(0)]], array<texture2d<float>, 12> pictures [[texture(0)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 screen = in.position.xy / u[0].xy;
    float4 group = float4(0.0);
    for (int i = 0; i < int(u[0].w); i++) {
        float4 shares = u[1 + i * 2];
        float2 uv = u[2 + i * 2].x > 0.5 ? screen : in.uv;
        float4 game = float4(0.0);
        if (shares.y > 0.0) game = pictures[i * 3].sample(smooth, uv, level(0.0)) * shares.y;
        if (shares.z > 0.0) {
            float4 live = pictures[i * 3 + 1].sample(smooth, uv, level(0.0));
            if (shares.w > 0.0) {
                float4 next = pictures[i * 3 + 2].sample(smooth, uv, level(0.0)) * shares.w;
                live = next + live * (1.0 - next.a);
            }
            live *= shares.z;
            game = live + game * (1.0 - live.a);
        }
        game *= shares.x;
        group = game + group * (1.0 - game.a);
    }
    return half4(group * u[0].z);
}

// The theme color over the game background at the bottom and at the leading edge (HeroFade.share). 0: the target's size in pixels, how much of
// the fade shows, its strength; 1: the theme color; 2: where the lower fade starts; 3-4: the leading edge's stops as (place, share)
fragment half4 delosHeroFade(BackdropIn in [[stage_in]], constant float4 *u [[buffer(0)]]) {
    float2 p = in.position.xy / u[0].xy;
    float2 stops[4] = { u[3].xy, u[3].zw, u[4].xy, u[4].zw };
    float side = stops[0].y;
    for (int i = 1; i < 4; i++) {
        if (p.x >= stops[i - 1].x) side = mix(stops[i - 1].y, stops[i].y, clamp((p.x - stops[i - 1].x) / max(stops[i].x - stops[i - 1].x, 1e-5), 0.0, 1.0));
    }
    float below = clamp((p.y - u[2].x) / (1.0 - u[2].x), 0.0, 1.0);
    float share = u[0].w * (1.0 - (1.0 - below) * (1.0 - side)) * u[0].z;
    return half4(half3(u[1].rgb * share), half(share));
}

// The vignette (Vignette.swift's shape in Backdrop.swift). 0: the target's size in pixels, then how the layer is zoomed round its middle and how
// far it is moved down, as a share of its height: the vignette stays where it is on the screen; 1: the scrim
fragment half4 delosVignette(BackdropIn in [[stage_in]], constant float4 *u [[buffer(0)]]) {
    float2 p = (in.position.xy / u[0].xy - 0.5) * u[0].z + 0.5 + float2(0.0, u[0].w);
    float share = clamp((length((p - float2(0.5, 0.4)) / float2(1.2, 0.9)) - 0.55) / 0.45, 0.0, 1.0) * u[1].a;
    return half4(half3(u[1].rgb * share), half(share));
}

// The background that is only the base gradient. The uniforms of Contour.metal's head
fragment half4 delosAmbientStill(BackdropIn in [[stage_in]], constant float *u [[buffer(0)]]) {
    float3 rgb = mix(float3(u[12], u[13], u[14]), float3(u[16], u[17], u[18]), clamp(in.position.y / u[2] / u[1], 0.0, 1.0));
    return half4(float4(rgb, 1.0) * u[8] * u[15]);
}

// An animated background drawn smaller than the screen (AmbientMetalBackground.canvasShare), scaled up to it. 0: the target's size in pixels
fragment half4 delosAmbientPicture(BackdropIn in [[stage_in]], constant float4 *u [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    return half4(picture.sample(smooth, in.position.xy / u[0].xy, level(0.0)));
}
