// The launch tunnels (owner, 2026-12-28; prototype `build/loader-proto` of DELOS for Android), one scene each inside the same timeline, and the
// dust that flies in them: Android's GLSL (`TunnelScenes.android.kt`), number for number; keep both in step. A scene writes its picture and,
// where something solid stands in the way of the dust, its depth. ``TunnelRenderer`` draws them.
//
// Two things must move together: a scene's speed and bends, and `Dust::place()`, which puts a particle through the same mapping.
#include <metal_stdlib>
using namespace metal;

namespace delosTunnels {

/// How far the tunnel steps back behind the information at raw (heights of the screen from its middle): wholly under the block (its middle and half
/// its size), not at all .16 beyond it, and gone with the text as the exit begins.
float behindText(float2 raw, float4 block, float opening) {
    float2 out = max(abs(raw - block.xy) - block.zw, 0.);
    float t = saturate(length(out) / .16), o = saturate(opening / .34);
    return (1. - t * t * (3. - 2. * t)) * (1. - o * o * (3. - 2. * o));
}

/// The scene of this pipeline: the order of `LaunchTunnel`.
constant int kTunnel [[function_constant(0)]];

/// What every scene is told: the timeline and the colours of the side (`TunnelColours`). Mirrored by `TunnelRenderer.SceneUniforms`.
struct SceneUniforms {
    float4 resolution;  // width, height
    float4 flight;      // time, progress, opening, travel
    float4 ground, accent, body, deep;
    float4 p0, p1, p2, p3, pw;
    float4 text;        // where the information stands: its middle and half its size, in heights of the screen from the middle
    float4 ceiling;     // the brightest (luminance) the scene may be there
};

/// What the dust is told. Mirrored by `TunnelRenderer.DustUniforms`.
struct DustUniforms {
    float4 size;    // width, height, uPx, uMode
    float4 flight;  // time, progress, opening, travel
    float4 stream, kinds;
    float4 r;       // from, to, size, uK
    float4 p1, p2, p3, pw;
};

/// The information for the dust's light. Mirrored by `TunnelRenderer.DustTextUniforms`.
struct DustTextUniforms {
    float4 size;  // width, height, opening, the share a particle keeps
    float4 text;
};

struct TunnelPicture {
    float4 color [[color(0)]];
    float depth [[color(1)]];
};

struct DustPoint {
    float4 position [[position]];
    float2 q;
    float4 col [[flat]];
    float2 box [[flat]];
    float kind [[flat]];
    float core [[flat]];
    float soft [[flat]];
};

constexpr sampler kLight(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
constexpr sampler kNearest(coord::normalized, address::clamp_to_edge, filter::nearest);

constant float TAU = 6.2831853;

// GLSL's mod(): the result takes the sign of y
float glMod(float x, float y) { return x - y * floor(x / y); }
float2 glMod(float2 x, float2 y) { return x - y * floor(x / y); }

// smoothstep() that also runs downwards (a > b), which Metal's own leaves undefined
float ramp(float a, float b, float x) { float t = saturate((x - a) / (b - a)); return t * t * (3. - 2. * t); }

// The classic tunnel's constants and hash. precise::sin: a hash needs the full precision of a large argument, as GLSL's highp gives it
constant float2 uCenter = float2(.5, .5);
constant float uDepth = .28;
constant float uThroat = .045;
constant float uWallGain = .62;
constant float uSpokes = 44.;
constant float uBandFrequency = 5.2;
constant float uSwirl = .22;
constant float uVelocity = .9;
constant float uAcceleration = 2.6;
constant float uStreakLength = .78;
constant float uAberration = .0016;
constant float uOpeningAcceleration = 5.5;

float hash(float n) { return fract(precise::sin(n * 127.1 + 311.7) * 43758.5453); }
float segment(float2 p, float2 a, float2 b) {
    float2 ab = b - a;
    return length(p - a - ab * clamp(dot(p - a, ab) / max(dot(ab, ab), .000001), 0., 1.));
}

// Noise
float h21(float2 p){p=fract(p*float2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
float h31(float3 p){p=fract(p*.1031);p+=dot(p,p.zyx+31.32);return fract((p.x+p.y)*p.z);}
float2x2 rot(float a){float c=cos(a),s=sin(a);return float2x2(c,-s,s,c);}
float vn(float3 p){float3 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
 return mix(mix(mix(h31(i),h31(i+float3(1,0,0)),f.x),mix(h31(i+float3(0,1,0)),h31(i+float3(1,1,0)),f.x),f.y),
            mix(mix(h31(i+float3(0,0,1)),h31(i+float3(1,0,1)),f.x),mix(h31(i+float3(0,1,1)),h31(i+float3(1,1,1)),f.x),f.y),f.z);}
float vn2(float2 p){float2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
 return mix(mix(h21(i),h21(i+float2(1,0)),f.x),mix(h21(i+float2(0,1)),h21(i+float2(1,1)),f.x),f.y);}

/// A scene and the timeline around it: GLSL's globals are the members.
struct Tunnel {
    float2 uResolution;
    float uTime, uProgress, uOpening, uTravel;
    float3 uGround, uAccent, uBody, uDeep;
    float3 P0, P1, P2, P3, PW;
    float4 uText;
    float uCeiling;
    /// Where the scene's far end is on the screen, and how deep the nearest solid thing is.
    float2 gC = float2(0.);
    float gD = 99.;

    explicit Tunnel(constant SceneUniforms &u)
        : uResolution(u.resolution.xy), uTime(u.flight.x), uProgress(u.flight.y), uOpening(u.flight.z), uTravel(u.flight.w),
          uGround(u.ground.rgb), uAccent(u.accent.rgb), uBody(u.body.rgb), uDeep(u.deep.rgb),
          P0(u.p0.rgb), P1(u.p1.rgb), P2(u.p2.rgb), P3(u.p3.rgb), PW(u.pw.rgb), uText(u.text), uCeiling(u.ceiling.x) {}

    float calm(){return 1.-ramp(.0,.42,clamp(uOpening,0.,1.));}
    /* The platform's colours in turn; every fifth is nearly white */
    float3 pal(float k){k=glMod(floor(k),5.);return k<1.?P1:k<2.?P2:k<3.?P1:k<4.?P3:PW;}
    /* The same for solid things: white alone would look grey */
    float3 sol(float k){float3 c=pal(k);return glMod(floor(k),5.)>3.5?mix(P1,PW,.42):c;}
    float2 path(float z){return calm()*float2(sin(z*.23)+.5*sin(z*.11+1.3),cos(z*.19)+.4*sin(z*.13))*.9;}
    /* A tube that winds: the wall's depth is .5/r, its middle moves off the screen's */
    float2 windOf(float T,float k){return calm()*float2(sin(T*.31)+.5*sin(T*.17+2.),cos(T*.24)+.4*sin(T*.13))*k;}
    float2 wind(float2 s,float T,float k){float2 w=windOf(T,k);gC=float2(0.);for(int i=0;i<4;i++)gC=-w*exp(-length(gC)*3.2);return s+w*exp(-length(s)*3.2);}

    /// The background steps back behind the information, never the text: what is dim stays, what is bright nears the ceiling and never passes it
    float3 stepBack(float3 c, float2 raw, float o) {
        float light = dot(pow(c, float3(2.2)), float3(.2126, .7152, .0722));
        return c * pow(mix(1., 1. / (1. + light / uCeiling), behindText(raw, uText, o)), 1. / 2.2);
    }

    // One vignette on every screen shape, and the black far end that grows with the exit
    /* The far end is black and grows as the exit begins: the flight ends in the dark and the stream opens out of it */
    float blackEnd(float2 s,float2 c,float o){float g=ramp(.2,.85,o),r=length(s-c);return ramp(.030+.10*g,.125+.15*g,r);}
    float vignette(float2 raw,float aspect){float e=length(raw/float2(aspect*.5,.5));float q=ramp(.55,1.40,e);return 1.-.94*q*(.45+.55*q);}

    // Divided rings of light in bends.
    float gate(float2 p,float id){float g=TAU/3.,a=abs(glMod(atan2(p.y,p.x)+id*.5,g)-g*.5),h=.80;return a<h?abs(length(p)-1.05):length(length(p)*float2(cos(a),sin(a))-1.05*float2(cos(h),sin(h)));}
    float3 gates(float2 s,float travel,float t,float o){
     float T=travel*1.5,f=fract(T),b=floor(T);float2 cam=path(T),look=(path(T+5.)-cam)/5.;
     float3 c=P0*(.05+.45*exp(-length(s)*3.));gC=(path(T+15.)-cam-look*15.)*.42/15.;
     for(int i=0;i<20;i++){float n=float(i)+1.-f+.02,id=b+float(i);
      float2 ce=(path(T+n)-cam-look*n)*.42/n;float sc=.95/n;float2 p=rot(.42*sin(id*.19)-.34*sin(T*.19))*(s-ce)/sc;
      float d=gate(p,id)*sc,w=.0011+.0105*sc;
      float light=.45+1.2*pow(.5+.5*sin(id*.8-t*2.6),4.);
      float fade=ramp(20.,8.,n)*ramp(.25,.75,n);
      float d2=abs(d-.055*sc);
      /* Detail: a scale of fine ticks inside, a thin dashed ring outside that turns the other way, lights at the ends */
      float pr=length(p),pa=atan2(p.y,p.x),px=.0011/sc,dt=ramp(.35,.9,sc);
      float tk=abs(fract((pa+id*.5+t*.10)*96./TAU)-.5),big=step(.5,abs(fract((pa+id*.5+t*.10)*12./TAU)-.5)*2.-.40);
      c+=pal(id+1.)*ramp(.17+px*8.,.17,.5-tk)*ramp(.93+.03*big+px,.93+.03*big,pr)*ramp(.89-px,.89,pr)*(.30+.5*big)*fade*dt*ramp(.05,.75,n);
      float da=ramp(.30,.24,abs(fract((pa-id*.8-t*.16)*18./TAU)-.5)),l3=abs(pr-1.21);
      c+=pal(id+2.)*exp(-l3*l3/(.00003+px*px*1.6))*da*.50*fade;
      if(d<w*1.2)gD=min(gD,n);
      c+=pal(id)*(exp(-d*d/(w*w))*1.5+exp(-d2*d2/(w*w*.12))*.45+exp(-d/(.012+.09*sc))*.26)*light*fade;}return c;}

    // Walls of hexagonal tiles that light up in waves.
    float3 honeycomb(float2 s,float T,float t,float o){
     s=wind(s,T,.15);
     float r=length(s),N=16.,z=.5/(r+.012),u=atan2(s.y,s.x)/TAU*N+T*.12,v=(z+T*1.15)*N/3.14159;
     float2 p=float2(u,v*.55),rep=float2(1.,1.7320508),h=rep*.5;float2 a=glMod(p,rep)-h,b=glMod(p-h,rep)-h;float2 g=dot(a,a)<dot(b,b)?a:b,id=p-g;
     id.x=glMod(floor(id.x*2.+.5),N*2.);id.y=floor(id.y/.8660254+.5);
     float2 q=abs(g);float e=.5-max(dot(q,float2(.5,.8660254)),q.x);
     float aa=clamp(.012+.0045/(r*r+.004),.0,.5),rn=h21(id*.137+3.),rn2=h21(id*.071+9.);
     float wave=pow(.5+.5*sin(id.y*.23-t*1.5+rn*1.6),7.),blink=pow(.5+.5*sin(t*(.5+rn2*1.4)+rn*40.),10.);
     float3 K=sol(rn2*5.);float on=step(.34,rn)*(wave*1.3+blink*.55);float dt=ramp(.34,.02,aa);
     float bevel=ramp(0.,.22,e),face=ramp(.02,.05+aa,e);
     float lightside=.5+.5*dot(normalize(g+.0001),normalize(float2(-.4,.9)));
     float3 c=P0*(.08+.17*rn*bevel)+mix(P0,P1,.35)*(1.-bevel)*lightside*.28;
     c+=K*on*face*(.18+.62*ramp(.5,.0,e)*.7+.25*bevel);
     c+=mix(P1,P2,wave)*exp(-pow(e/(.016+aa*.35),2.))*(.26+.85*wave);
     float in1=exp(-pow((e-.115)/(.007+aa*.3),2.)),in2=exp(-pow((e-.17)/(.005+aa*.3),2.))*step(.5,h21(float2(floor(atan2(g.y,g.x)*3.8197+.5),rn*50.)));
     c+=mix(K,PW,.35)*(in1*(.14+.55*on)+in2*(.10+.45*on))*dt;
     float stud=length(float2(e-.065,fract(atan2(g.y,g.x)*.9549297+.5)-.5)*float2(1.,.45));c+=mix(P1,PW,.5)*ramp(.022+aa*.5,.012,stud)*(.35+on)*dt;
     float brushed=vn2(float2(g.x*70.+rn*99.,g.y*5.));c*=1.+(brushed-.5)*.35*face*dt;
     float gl=pow(max(0.,1.-abs(dot(g,float2(.6,.8))-.32*sin(t*.5+rn*20.+T*.3))*7.),3.);c+=mix(P1,PW,.4)*gl*face*.16*dt;
     float fog=ramp(.05,.42,r);c*=mix(1.,fog,calm());
     return c;}

    // A ride through rings of small lights, thrown from side to side.
    float2 track(float z){return calm()*float2(sin(z*.115)*1.9+sin(z*.047)*2.4,cos(z*.09)*1.25+sin(z*.061)*1.4);}
    float3 coaster(float2 s,float travel,float t,float o){
     float T=travel*4.2,f=fract(T),b=floor(T);float2 cam=track(T),look=(track(T+7.)-cam)/7.;
     s=rot((track(T+9.).x-cam.x)*.055)*s;
     float3 c=P0*(.05+.35*exp(-length(s)*2.5));gC=(track(T+24.)-cam-look*24.)/24.;
     for(int i=0;i<34;i++){float n=float(i)+1.-f+.05,id=b+float(i);float2 ce=track(T+n)-cam-look*n;
      float Z=n*.62;float2 p=s*Z-ce*.62;float rr=length(p);if(abs(rr-1.05)>.35+.02*Z)continue;
      float dn=glMod(atan2(p.y,p.x)-1.5708+TAU*.5,TAU)-TAU*.5;float M=30.,an=atan2(p.y,p.x)/TAU*M+glMod(id,2.)*.5,k=floor(an+.5),da=(an-k)/M*TAU*rr;
      float d=length(float2(rr-1.05,da));float hue=h21(float2(glMod(k,M),floor(id/6.)));
      float run=pow(.5+.5*sin(id*.32-t*3.2+hue*1.2),5.);float w=.017+.0014*Z;
      float fade=ramp(34.,14.,n)*ramp(.2,.9,n);bool big=glMod(id,6.)<1.;
      float3 K=big?mix(P2,PW,.25):pal(hue*4.);
      c+=K*(exp(-d*d/(w*w))*2.1+exp(-d/(w*3.2))*.5)*(.35+1.15*run)*fade;
      float lr=abs(rr-1.05),wr=.010+.0014*Z;
      c+=mix(P1,PW,.25)*exp(-lr*lr/(wr*wr))*ramp(.42,.36,abs(dn))*(.35+.9*run)*fade;
      float q2=length(float2(rr-1.05,(abs(dn)-.40)*rr));c+=mix(P2,PW,.35)*(exp(-q2*q2/(wr*wr*5.))*1.9+exp(-q2*22.)*.30)*fade;
      float m2=60.,a2=(atan2(p.y,p.x)/TAU*m2),d5=length(float2(rr-1.17,(fract(a2)-.5)/m2*TAU*rr));c+=pal(id*.5+1.)*exp(-d5*d5/(wr*wr*.45))*.55*fade*ramp(20.,6.,n);
      if(big){float l=abs(rr-1.05);c+=K*(exp(-l*l/(w*w*.2))*.75+exp(-l/.05)*.18)*fade;}}
     return c;}

    // Rings of bars that jump like music.
    float3 equalizer(float2 s,float travel,float t,float o){
     float T=travel*2.0,f=fract(T),b=floor(T);float2 cam=path(T*.7),look=(path(T*.7+4.)-cam)/4.;
     float3 c=P0*(.05+.4*exp(-length(s)*3.));gC=(path(T*.7+12.)-cam-look*12.)*.42/18.;
     for(int i=0;i<22;i++){float n=float(i)+1.-f+.02,id=b+float(i);float2 ce=(path(T*.7+n*.7)-cam-look*n*.7)*.42/n;
      float Z=n*.95;float2 p=(s-ce)*Z;float r=length(p);if(r>1.75||r<.45)continue;
      float M=64.,an=atan2(p.y,p.x)/TAU*M+id*.0,k=glMod(floor(an),M),g=fract(an)-.5,x=k/M*TAU;
      float beat=pow(.5+.5*sin(id*.55-t*3.),3.);
      float len=.05+.42*pow(.5+.5*sin(x*3.+id*.45+t*1.7),2.)*(.35+.65*vn(float3(cos(x)*3.,sin(x)*3.,id*.35+t*1.4)))+.14*beat;
      float R=1.16,wx=abs(g)/M*TAU*r,dy=max(max(R-len-r,r-R),0.),dx=max(wx-.026,0.),d=length(float2(dx,dy));
      float px=.0011*Z;if(d<.004)gD=min(gD,n);float bar=ramp(px*2.+.003,0.,d),lev=clamp((R-r)/.5,0.,1.);
      float3 K=mix(mix(P1,P3,ramp(0.,.45,lev)),P2,ramp(.40,.85,lev));
      float seg=.55+.45*ramp(.15,.32,abs(fract((R-r)*26.)-.5)*2.);
      float fade=ramp(22.,9.,n)*ramp(.25,.8,n);
      c+=(K*bar*seg*(.45+.95*beat)+K*exp(-d*24.)*.20+PW*bar*ramp(.035,.0,abs(r-(R-len)))*.9)*fade;
      float pk=R-len-.035-.05*pow(.5+.5*sin(x*5.+id*.9+t*.9),2.);c+=mix(P2,PW,.45)*ramp(px*2.+.004,0.,max(abs(r-pk)-.006,wx-.026))*1.1*fade;
      float sc2=abs(fract(an*.5)-.5)/M*2.*TAU*r;c+=mix(P1,PW,.3)*ramp(px*2.+.003,0.,max(abs(r-R-.075)-.014,sc2-.004))*.55*fade;
      float l=abs(r-R-.035);c+=mix(P1,PW,.3)*exp(-l*l/(.00012+px*px*4.))*.45*fade;}
     return c;}

    // Turns of light like a screw, thinner ones against them.
    float3 spiral(float2 s,float T,float t,float o){
     s=wind(s,T,.17);float r=length(s),u=atan2(s.y,s.x)/TAU,z=.5/(r+.012),v=z+T*1.15,dz=.0024/(r*r+.0025);
     float3 c=P0*(.10+.12*pow(.5+.5*cos(u*TAU*30.),6.));
     /* Three thick turns */
     float a=v*.55-u*3.+t*.10,k=floor(a),g=fract(a)-.5,aa=dz*.55;float turn=glMod(k,3.);float3 K=turn<1.?P1:turn<2.?P2:P3;
     float d=abs(g),band=ramp(.17+aa,.17,d);float run=pow(.5+.5*sin(v*.9-u*TAU+t*2.4),5.);
     float tube=sqrt(max(0.,1.-pow(d/.17,2.)));
     c=mix(c,mix(P0,K,.5)*(.10+.32*tube)+K*tube*tube*.18,band*.95);
     float dt=ramp(.30,.02,aa);
     c+=mix(K,PW,.35)*pow(.5+.5*cos(g*150.+sin(v*2.)*1.5),12.)*band*.20*dt*(.5+run);
     float al=u*3.+v*2.6;c+=K*pow(.5+.5*cos(al*TAU*1.0*4.),30.)*band*.26*dt;
     float st=length(float2(d-.205,(fract(al*8.)-.5)*.12));c+=mix(K,PW,.5)*(ramp(.016+aa*.4,.008,st)*.9+exp(-st*60.)*.18)*dt*(.4+run);
     c+=mix(P1,P3,.5+.5*sin(v))*pow(.5+.5*cos(u*TAU*72.),18.)*(1.-band)*.075*(.4+run);
     float e=abs(d-.17);c+=K*(exp(-pow(e/(.016+aa*.5),2.))*1.35+exp(-e*15.)*.24)*(.55+.9*run);
     c+=mix(K,PW,.55)*exp(-pow((g+.05)/(.028+aa),2.))*band*(.25+1.1*run);
     /* The thin counter turns */
     float a2=v*.80+u*5.-t*.22,g2=abs(fract(a2)-.5),w2=.018+aa*.9;c+=mix(P2,PW,.2)*exp(-pow(g2/w2,2.))*(1.-band*.8)*.55*(.4+.8*pow(.5+.5*sin(v*1.7+t*1.5),4.));
     float fog=ramp(.04,.32,r);c*=mix(1.,fog,calm());
     return c;}

    float3 scene(float2 s, float travel, float t, float o) {
        switch (kTunnel) {
            case 1: return gates(s, travel, t, o);
            case 2: return honeycomb(s, travel, t, o);
            case 3: return coaster(s, travel, t, o);
            case 4: return equalizer(s, travel, t, o);
            default: return spiral(s, travel, t, o);
        }
    }

    // The timeline around `scene()`: exit zoom and iris, the travel's integral, edge light, grain and tone curve
    TunnelPicture frame(float2 fc){
     float2 uv=fc/uResolution;float aspect=uResolution.x/uResolution.y;
     float2 raw=(uv-.5)*float2(aspect,1.),s=raw;float o=clamp(uOpening,0.,1.);
     float iris=clamp((o-.66)/.28,0.,1.);iris=iris*iris*iris*(iris*(iris*6.-15.)+10.);
     float ap=mix(-.161,length(float2(aspect,1.))*.5+.165,iris),opacity=ramp(ap-.16,ap+.16,length(raw));
     if(o>=1.||opacity<=0.)return {float4(0.),1.};
     float zp=clamp((o-.1)/.9,0.,1.);s/=1.+10.*zp*zp;
     float k=3.2,travel=uTravel+2.2*((.9+uProgress*uProgress*2.6)*o+3.*5.5*(1.-(1.+k*o)*exp(-k*o))/(k*k));
     float3 c=scene(s,travel,uTime,o);
     c*=blackEnd(s,gC,o);
     float edge=ramp(.28,.93,length(raw)),ea=atan2(raw.y,raw.x);
     c+=(P1*pow(.5+.5*sin(ea*2.-uTime*.72),6.)+P3*.5*pow(.5+.5*cos(ea*3.+uTime*.43+1.2),8.))*edge*.13*(1.-ramp(.25,.7,o));
     c*=vignette(raw,aspect);
     c+=float3((hash(dot(fc,float2(1.,31.)))-.5)*.002);
     c=stepBack(pow(max(float3(0.),1.-exp(-c*1.55)),float3(1.12)),raw,o);
     return {float4(c*opacity,opacity),min(gD/26.,1.)};}

    // DELOS's first tunnel, brighter and with finer grooves
    float4 today(float2 fragCoord) {
        float2 uv = fragCoord / uResolution;
        float aspect = uResolution.x / uResolution.y;
        float2 screen = (uv - uCenter) * float2(aspect, 1.);
        float o = clamp(uOpening, 0., 1.);
        // Revealed pixels skip all 48 streak/cloud iterations. There is no stream child shader.
        if (o >= 1.) return float4(0.);
        float iris = clamp((o - .66) /
            .28, 0., 1.);
        iris = iris * iris * iris * (iris * (iris * 6. - 15.) + 10.);
        float apertureRadius = mix(-.161,
            length(float2(aspect, 1.)) * .5 + .165, iris);
        float opacity = ramp(apertureRadius - .16,
            apertureRadius + .16, length(screen));
        if (opacity <= 0.) return float4(0.);

        // Pure accelerating tunnel zoom; no spring or stream deformation belongs here.
        float zoomPhase = clamp((o - .10) /
            (1. - .10), 0., 1.);
        float expansion = zoomPhase * zoomPhase;
        float zoom = 1. + (11. - 1.) * expansion;
        screen /= zoom;
        float baseSpeed = uVelocity + uProgress * uProgress * uAcceleration;
        float k = 3.2;
        float t = uTime;
        // Integrated exponential acceleration/deceleration, continuous at exit takeover.
        float arrivalSeconds = 2.2;
        float travel = uTravel + arrivalSeconds *
            (baseSpeed * o + 3. * uOpeningAcceleration * (1. - (1. + k * o) * exp(-k * o)) / (k * k));

        float2 q = screen * (1. + 1.15 * float2(screen.y * screen.y, screen.x * screen.x));
        float theta = atan2(abs(q.y), abs(q.x) + .000001);
        float r = length(q);
        float depth = uDepth / (r + .065);
        float wall = ramp(uThroat, .14, r) * (1. - ramp(1.12, 1.75, r));
        float turn = sin(depth * .8 + travel * .30) * uSwirl;
        float groove = .5 + .5 * cos(theta * uSpokes + turn + sin(depth * 1.7) * .55);
        float ribs = pow(max(groove, 0.), 32.);
        float wave = .5 + .5 * cos(depth * uBandFrequency + travel * 3.4);
        float bands = pow(max(wave, 0.), 12.);
        float glow = .035 + .14 * groove + .28 * bands;
        float3 tint = mix(uDeep, uBody, .5 + .5 * cos(theta * 2.));
        float3 color = uGround * .16 + tint * wall * glow * uWallGain * 2.6;
        color += uBody * wall * ribs * (.30 + .50 * uProgress); float fine = pow(.5 + .5 * cos(theta * uSpokes * 3. + turn * 2.), 24.), rings = pow(.5 + .5 * cos(depth * 34. + travel * 22.), 18.) * ramp(.10, .5, r); color += mix(uDeep, uBody, .6) * wall * (fine * .11 + rings * .13 + fine * rings * .8); float run = pow(.5 + .5 * sin(depth * 1.1 + travel * 2.2 + floor(theta * uSpokes / 6.2831853 + .5) * 2.4), 14.); color += mix(uBody, uAccent, .35) * wall * ribs * run * 1.5;
        color += uAccent * wall * pow(max(.5 + .5 * cos(depth * uBandFrequency + travel * 3.4 + .24), 0.), 28.) * .55;
        color += uDeep * exp(-r * 4.) * .08;

        float2 mirrored = float2(abs(q.x), q.y);
        for (int i = 0; i < 24; i++) {
            float fi = float(i);
            float angle = hash(fi + 1.) * 6.2831853;
            float2 direction = float2(abs(cos(angle)), sin(angle));
            float z = fract(hash(fi + 19.) + travel * (.12 + hash(fi + 53.) * .10));
            float radius = .045 + pow(z, 2.8) * 2.1;
            float tail = radius * (.06 + uProgress * uProgress * uStreakLength + o * 1.1);
            float2 a = direction * radius, b = direction * (radius + tail);
            float width = .0005 + radius * .0008;
            float d = segment(mirrored, a, b);
            float core = exp(-d * d / (width * width));
            float bloom = exp(-d * 125.) * .07;
            // The prototype's fine streak accent, not RGB separation of the stream.
            float split = exp(-pow(segment(mirrored + float2(uAberration * radius, 0.), a, b) / (width * .8), 2.));
            float3 streak = glMod(fi, 6.) < 1. ? uAccent : (glMod(fi, 6.) > 4. ? uDeep : uBody);
            float gain = 1.7 * ramp(.04, .16, radius) * (1. - ramp(1.8, 4., radius)) * (.45 + .8 * uProgress);
            color += (streak * (core + bloom) + float3(.08, .015, .16) * split) * gain;
        }

        // Unzoomed viewport-periphery light, before cloud occlusion.
        float2 framePoint = (uv - uCenter) * float2(aspect, 1.);
        float edge = ramp(.28, .93, length(framePoint));
        float edgeAngle = atan2(framePoint.y, framePoint.x);
        float sweep = pow(.5 + .5 * sin(edgeAngle * 2. - t * .72), 6.);
        float counter = pow(.5 + .5 * cos(edgeAngle * 3. + t * .43 + 1.2), 8.);
        color += (uBody * sweep + uDeep * counter + uAccent * counter * .18) * edge * .16;

        for (int j = 0; j < 24; j++) {
            // Independent seeds, one jittered angular stratum per puff; deliberately not mirrored.
            float f = float(j), seed = hash(f + 231.), layer = glMod(f, 3.);
            float z = fract(hash(f + 87.) + travel * .04 * (.6 + layer * .22));
            float angle = (f + hash(f + 141.)) * 6.2831853 / 24.;
            float radius = .13 + pow(z, 1.6) * (1.05 + layer * .10);
            float2 center = float2(cos(angle), sin(angle)) * radius;
            float size = (.025 + pow(z, 1.8) * .19) * (.70 + layer * .45);
            float2 local = (q - center) / float2(size * (1.5 + seed * .8), size * (.7 + seed * .35));
            if (dot(local, local) > 12.) continue;
            local.x += .22 * sin(local.y * 2.6 + seed * 11.) + .10 * cos(local.y * 4.1 - seed * 7.);
            float body = exp(-dot(local, local) * 1.35);
            float2 lobe = local - float2(.65, -.24);
            body += .55 * exp(-dot(lobe, lobe) * 2.1);
            lobe = local + float2(.55, .28);
            body += .38 * exp(-dot(lobe, lobe) * 2.4);
            float detail = .72 + .28 * sin(local.x * 7.3 + sin(local.y * 6.2 + seed * 13.) + t * .14);
            float billow = (.52 + .48 * sin(local.x * 3.1 + sin(local.y * 3.5 + seed * 9.) + seed * 17.)) * detail;
            float pulse = pow(max(0., sin(t * (1.35 + seed * .55) + seed * 31.)), 5.);
            float envelope = pow(max(0., sin(z * 3.14159265)), 1.5);
            float density = body * billow * envelope;
            float3 shadow = mix(uGround * .075, uDeep * .012, seed);
            float veil = clamp(density * .20 * (1.35 + pulse * .11), 0., .91);
            color = mix(color, shadow, veil);
            float rim = exp(-pow((body - .32) * 7., 2.)) * billow * envelope;
            color += mix(uDeep, uBody, seed) * rim * .028 * (.5 + .5 * pulse);
        }

        color *= blackEnd(screen, float2(0.), o); color *= vignette((uv - uCenter) * float2(aspect, 1.), aspect); float throat = 0.;
        color *= 1. - throat * .94;

        // The prototype counts its rows from the bottom: the grain keeps its seed
        float2 grainCoord = float2(fragCoord.x, uResolution.y - fragCoord.y);
        color += float3((hash(dot(grainCoord, float2(1., 31.))) - .5) * .002);
        color = stepBack(pow(max(float3(0.), 1. - exp(-color * 1.55)), float3(1.12)), (uv - uCenter) * float2(aspect, 1.), o);
        return float4(float3(color * opacity), opacity);
    }
};

float H(float n){return fract(precise::sin(n*127.1+311.7)*43758.5453);}

/// A particle is a fixed point of its tunnel; it takes the light and the depth around it from the scene's picture.
struct Dust {
    float2 uSize;
    float uPx, uMode, uTime, uProgress, uOpening, uTravel;
    float4 uStream, uKinds;
    float3 uR;
    float uK;
    float3 P1, P2, P3, PW;

    explicit Dust(constant DustUniforms &u)
        : uSize(u.size.xy), uPx(u.size.z), uMode(u.size.w), uTime(u.flight.x), uProgress(u.flight.y), uOpening(u.flight.z), uTravel(u.flight.w),
          uStream(u.stream), uKinds(u.kinds), uR(u.r.xyz), uK(u.r.w), P1(u.p1.rgb), P2(u.p2.rgb), P3(u.p3.rgb), PW(u.pw.rgb) {}

    float calm(){return 1.-ramp(0.,.42,uOpening);}
    float2 path(float z){return calm()*float2(sin(z*.23)+.5*sin(z*.11+1.3),cos(z*.19)+.4*sin(z*.13))*.9;}
    float2 track(float z){return calm()*float2(sin(z*.115)*1.9+sin(z*.047)*2.4,cos(z*.09)*1.25+sin(z*.061)*1.4);}
    float th0,rad,lane,layer;
    float2 dir2(float a){return float2(cos(a),sin(a));}
    /* The inverse of wind() in the scenes: where on the screen a point of the straight tube is seen */
    float2 bend(float2 p,float2 w){float2 s=p;for(int i=0;i<12;i++)s=mix(s,p-w*exp(-length(s)*3.2),.6);return s;}
    float2 windOf(float tr,float k){return calm()*float2(sin(tr*.31)+.5*sin(tr*.17+2.),cos(tr*.24)+.4*sin(tr*.13))*k;}
    /* A tube that winds: the particle stands at rad between the tube's middle and its wall, both at the same depth */
    float2 tube(float a,float r,float tr,float k){float2 w=windOf(tr,k),p=dir2(a)*max(r,0.),s=bend(p,w),m=(s+bend(-p,w))*.5;return mix(m,s,rad);}
    /* Screen place (height 1) at depth n of a particle standing at v in the tunnel, after the travel tr */
    float2 place(float n,float v,float tr,float tm){float a=th0+uStream.z*v;
     if(uMode<.5)return tube(a-TAU*.12*tr/16.,.5/n-.012,tr,uK);
     if(uMode>6.5)return tube(TAU*(v*.55+tm*.10-th0)/3.,.5/n-.012,tr,uK);
     if(uMode>5.5)return tube(a,(.22+.13*layer)/n-.01,tr,.10+.045*layer);
     if(uMode>4.5){float2 q=dir2(a)*max(.28/n-.065,0.)*rad,s=q;for(int i=0;i<12;i++)s=mix(s,q/(1.+1.15*float2(s.y*s.y,s.x*s.x)),.6);return s;}
     float T=v-n;
     if(uMode<1.5){float2 c=path(T),l=(path(T+5.)-c)/5.;return (path(v)-c-l*n)*.42/n+dir2(a-.34*sin(T*.19))*rad*.95/n;}
     if(uMode<2.5){float2 c=path(T*.6),l=(path(T*.6+5.)-c)/5.;return (path(v*.6)-c-l*n*.6)*.36/n+dir2(a)*rad*.86/n;}
     if(uMode<3.5){float2 c=path(T*.7),l=(path(T*.7+4.)-c)/4.;return (path(v*.7)-c-l*n*.7)*.42/n+dir2(a)*rad*1.05/n;}
     float2 c=track(T),l=(track(T+7.)-c)/7.,s=(track(v)-c-l*n)/n+dir2(a)*rad*1.6/n;float b=-(track(T+9.).x-c.x)*.055;return float2x2(cos(b),-sin(b),sin(b),cos(b))*s;}
    /* The black far end of the scene (gC in the scenes) */
    float2 farEnd(float tr,float T){if(uMode<.5||uMode>6.5)return bend(float2(0.),windOf(tr,uK));if(uMode>4.5)return float2(0.);
     if(uMode<1.5){float2 c=path(T),l=(path(T+5.)-c)/5.;return (path(T+15.)-c-l*15.)*.42/15.;}
     if(uMode<2.5){float2 c=path(T*.6),l=(path(T*.6+5.)-c)/5.;return (path(T*.6+7.2)-c-l*7.2)*.36/12.;}
     if(uMode<3.5){float2 c=path(T*.7),l=(path(T*.7+4.)-c)/4.;return (path(T*.7+12.)-c-l*12.)*.42/18.;}
     float2 c=track(T),l=(track(T+7.)-c)/7.;return (track(T+24.)-c-l*24.)/24.;}

    DustPoint point(uint vertexID, uint instance, texture2d<float> uScene, texture2d<float> uDepth) {
     float i=float(instance);float2 corner=float2(vertexID&1,vertexID>>1)*2.-1.;DustPoint out;
     float h1=H(i),h2=H(i+9000.),h3=H(i+18000.),h4=H(i+27000.),h5=H(i+36000.);lane=h4;
     layer=floor(fract(h3*57.3+h5*23.9)*6.);float rate=uMode<.5||uMode>6.5?1.15:uMode<1.5?1.5:uMode<2.5?2.3:uMode<3.5?2.:uMode<4.5?4.2:uMode<5.5?3.4/5.2:1.05-.05*layer,N=uMode<.5||uMode>5.5?7.:uMode<3.5?13.:uMode<4.5?26.:3.2,lens=uMode<.5||uMode>5.5?1.6:uMode>4.5?2.9:1.;
     float T=uTravel*rate,z=fract(h1+T/N),n=N*(1.-z)+.02;
     float o=clamp(uOpening,0.,1.),speed=(.9+uProgress*uProgress*2.6+16.5*o*exp(-3.2*o)*2.2)*rate;
     float g=(h2+h5+H(i+45000.)-1.5)*uStream.y;th0=uStream.x>.5?floor(h3*uStream.x)/uStream.x*TAU+g*1.5:h3*TAU;if(uMode>6.5)th0=floor(h3*3.)+(h4<.78?.5+(h2-.5)*.38:h5);rad=mix(uR.x,uR.y,h3*7.-floor(h3*7.)<.68?1.-.22*h4*h4:sqrt(h4));
     float zp=clamp((o-.1)/.9,0.,1.),zoom=1.+10.*zp*zp;
     /* The shutter: how far it flew while the frame was open. A line at speed, a point at rest */
     float dn=speed*.016,v=n+T;float2 a=place(n,v,uTravel,uTime)*zoom,b=place(n+dn,v,uTravel-dn/rate,uTime-.016)*zoom,end=farEnd(uTravel,T);
     float k=h5;float kind=k<uKinds.x?1.:k<uKinds.x+uKinds.y?2.:k<uKinds.x+uKinds.y+uKinds.z?3.:k<uKinds.x+uKinds.y+uKinds.z+uKinds.w?4.:0.;
     float size=(kind==0.?mix(.62,1.05,h2):kind==1.?mix(.95,1.75,h2*h2):kind==2.?mix(1.,1.6,h2):kind==3.?mix(1.1,1.7,h2):mix(1.2,2.2,h2))*clamp(1.15/pow(max(n,.05)*lens,.62),.30,2.1)*uR.z;
     /* A few are much larger. What is large on the screen is out of focus: soft, and its light spread over its area */
     float big=kind<1.5?1.+7.5*pow(fract(h2*91.7+h4*37.3+h1*13.1),5.):1.;size=min(size*big,17.);float soft=kind<1.5?ramp(1.1,4.6,size):0.;
     float tw=.55+.45*sin(uTime*(1.+3.*h2)+h3*60.),flash=pow(max(0.,sin(uTime*(.5+.9*h2)+h3*80.)),18.);
     float3 tint=h2<.34?P1:h2<.62?P2:h2<.80?P3:PW;float3 c=kind==0.?mix(tint,PW,.62):kind==2.?mix(tint,PW,.75):kind==4.?tint:mix(tint,PW,.18);
     float light=kind==0.?.35+.75*tw:kind==1.?.55+.75*tw:kind==2.?.35+2.4*flash:kind==4.?.45+.75*tw:0.;
     float px=uSize.y,sp=max(size*uPx,.55);light*=min(1.,size*uPx/.55)*mix(1.,.46,soft)/pow(big,.16);
     float2 dir=(a-b)*px;float len=length(dir);dir=len>.01?dir/len:float2(1.,0.);len=min(len,px*.16);
     if(kind==2.)len*=.25;if(kind==4.)len*=.5;
     if(kind==3.){float turn=uTime*(2.+5.*h2)+h3*50.,face=abs(cos(turn));light=.18+2.1*pow(face,9.);float an=h3*TAU+uTime*(h2-.5)*1.6;dir=float2(cos(an),sin(an));len=sp*mix(1.,4.5,abs(sin(turn*.7+1.)));}
     float reach=kind==2.?sp*(2.+9.*flash):sp*2.6;float2 box=float2(len*.5+reach,reach);out.core=sp;out.soft=soft;out.kind=kind;float2 centre=mix(a,b,kind==3.?0.:.5)*px;if(kind==3.)centre=a*px;
     float2 q=corner*box;out.q=q;out.box=float2(len*.5,flash);float2 p=centre+dir*q.x+float2(-dir.y,dir.x)*q.y;
     light/=kind==3.?1.:sqrt(1.+len/(sp*7.));
     float2 raw=centre/px;float asp=uSize.x/uSize.y;
     /* Light: the colour and strength of what glows around it in the tunnel. Depth: nothing in front of it, and the same dark as the walls far away */
     float2 uv=float2(raw.x/asp+.5,.5+raw.y);float3 L=uScene.sample(kLight,uv,level(3.5)).rgb*.75+uScene.sample(kLight,uv,level(5.5)).rgb*.9;float lum=dot(L,float3(.3,.5,.2)),top=max(L.r,max(L.g,L.b));
     c=mix(c,L/max(top,.02),clamp(top*2.2,0.,1.)*(kind==2.?.45:.72));light*=.34+4.6*lum+2.2*dot(uScene.sample(kLight,float2(.5),level(8.)).rgb,float3(.33));
     float wallN=uDepth.sample(kNearest,uv,level(0.)).r*26.;light*=ramp(-.12,.05,wallN-n);
     float R0=length(a/zoom-end);light*=mix(1.,ramp(.03,.24,R0),calm());
     float gz=ramp(.2,.85,o),rs=length(a/zoom-end*calm());light*=ramp(.05+.10*gz,.16+.15*gz,rs)*ramp(0.,.10,z)*(1.-ramp(.985,1.,z));
     float e=length(raw/float2(asp*.5,.5)),vg=ramp(.55,1.4,e);light*=1.-.94*vg*(.45+.55*vg);
     float iris=clamp((o-.66)/.28,0.,1.);iris=iris*iris*iris*(iris*(iris*6.-15.)+10.);float ap=mix(-.161,length(float2(asp,1.))*.5+.165,iris);light*=ramp(ap-.16,ap+.16,length(raw));
     out.col=float4(c,light);if(n<.06||light<.004)p=float2(9e5);out.position=float4(p/uSize*2.*float2(1.,-1.),0.,1.);return out;}
};

}  // namespace delosTunnels

using namespace delosTunnels;

/// A triangle over the whole target.
vertex float4 delosTunnelVertex(uint id [[vertex_id]]) {
    return float4(float2(id & 1, id >> 1) * 4. - 1., 0., 1.);
}

fragment TunnelPicture delosTunnelScene(float4 position [[position]], constant SceneUniforms &u [[buffer(0)]]) {
    Tunnel tunnel(u);
    if (kTunnel == 0) return {tunnel.today(position.xy), 1.};
    return tunnel.frame(position.xy);
}

/// The tunnel's picture over the full resolution.
fragment float4 delosTunnelCopy(float4 position [[position]], constant float2 &size [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
    return picture.sample(kLight, position.xy / size);
}

vertex DustPoint delosTunnelDust(uint id [[vertex_id]], uint instance [[instance_id]], constant DustUniforms &u [[buffer(0)]],
                                 texture2d<float> scene [[texture(0)]], texture2d<float> depth [[texture(1)]]) {
    return Dust(u).point(id, instance, scene, depth);
}

/// A particle's light: a disc, a streak at speed, a glint or a sliver; the larger, the softer.
fragment float4 delosTunnelDustLight(DustPoint in [[stage_in]], constant DustTextUniforms &u [[buffer(0)]]) {
    float2 q=in.q,box=in.box;float4 col=in.col;float kind=in.kind,core=in.core,soft=in.soft;
    float dx=max(abs(q.x)-box.x,0.),d=length(float2(dx,q.y)),a;
     if(kind==4.){a=ramp(core+.5,core-.5,max(dx,abs(q.y)));}
     else if(kind==3.){a=ramp(core*.55+.6,core*.55-.4,abs(q.y)*(1.)+0.*dx)*ramp(1.2,0.,dx);}
     else a=mix(ramp(core+.55,core-.55,d)+.22*exp(-d*d/(core*core*2.2)),exp(-d*d/(core*core*.95)),soft);
     /* A streak is brightest at its head */
     if(kind<1.5&&box.x>1.)a*=mix(.25,1.25,clamp(q.x/box.x*.5+.5,0.,1.));
     if(kind==2.){float l=core*9.*box.y+.001;a+=box.y*(exp(-abs(q.y)*1.9)*ramp(l,0.,abs(q.x))+exp(-abs(q.x)*1.9)*ramp(l,0.,abs(q.y)));}
     float3 c=1.-exp(-1.35*col.rgb*col.a*a);float2 raw=(in.position.xy-u.size.xy*.5)/u.size.y;
     // Behind the information a particle is a hint: its light adds to the scene's ceiling
     return float4(c*mix(1.,.36,soft)*mix(1.,u.size.w,behindText(raw,u.text,u.size.z)),0.);
    }
