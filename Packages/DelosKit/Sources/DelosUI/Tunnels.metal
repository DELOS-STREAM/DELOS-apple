// The launch tunnels (owner, 2026-12-28; the look of 2026-12-29: prototype `build/tunely-1` of DELOS for Android), one scene each inside the same
// timeline, and the particles that fly in them: Android's GLSL (`TunnelScenes.android.kt`), number for number; keep both in step. What is the same for
// every pixel of the classic tunnel comes from ``ClassicTunnel`` instead. A scene
// writes its picture and, where something solid stands in the way of the particles, its depth. ``TunnelRenderer`` draws them.
//
// Two things must move together: a scene's speed and bends, and `Dust::place()`, which puts a particle through the same mapping.
#include <metal_stdlib>
using namespace metal;

namespace delosTunnels {

// smoothstep() that also runs downwards (a > b), which Metal's own leaves undefined
float ramp(float a, float b, float x) { float t = saturate((x - a) / (b - a)); return t * t * (3. - 2. * t); }

/// How far the tunnel steps back behind the information at raw (``TunnelText/behind(_:_:)``), gone as the exit begins.
float textEase(float t){t=clamp(t,0.,1.);return 1.-t*t*t*(t*(t*6.-15.)+10.);}
float textShade(float2 raw,float4 block,float opening){
 float aside=abs(raw.x-block.x),up=block.y-raw.y,ends=ramp(.08,block.z,aside),from=block.w*.68*(1.-ends*.65);
 float fall=up>0.?(up-from)/(block.w+.085+ends*.075-from):(-up-block.w)/.26;
 return textEase(fall)*textEase((aside-block.z)/.30)*(1.-ramp(0.,.34,clamp(opening,0.,1.)));}

/// The scene of this pipeline: the order of `LaunchTunnel`.
constant int kTunnel [[function_constant(0)]];
constant bool kClassic = kTunnel == 0;

/// What every scene is told: the timeline and the colours of the side (`TunnelColours`). Mirrored by `TunnelRenderer.SceneUniforms`.
struct SceneUniforms {
    float4 resolution;  // width, height, pace, gain
    float4 flight;      // time, progress, opening, travel
    float4 p0, p1, p2, p3, pw, pg;
    float4 text;        // where the information stands (`TunnelText`)
    float4 ceiling;     // the brightest (luminance) the scene may be there
};

/// One light that flies by in the classic tunnel, worked out once a frame (`ClassicTunnel` in Swift).
struct ClassicStreak {
    float4 ray;    // direction, where it begins, how long it is
    float4 light;  // its colour, 1 / width
    float4 split;  // the fine accent beside it, how far beside
};

/// One of the classic tunnel's clouds, worked out once a frame.
struct ClassicPuff {
    float4 place;   // centre, 1 / size
    float4 form;    // the phases of its folds
    float4 shadow;  // its colour, how dense it is
    float4 rim;     // the colour of its edge, the last phase
};

/// What is the same for every pixel of a frame of the classic tunnel. Mirrored by `ClassicTunnel.uniforms`.
struct ClassicUniforms {
    ClassicStreak streaks[24];
    ClassicPuff puffs[12];
};

/// What the dust is told. Mirrored by `TunnelRenderer.DustUniforms`.
struct DustUniforms {
    float4 size;    // width, height, uPx, uMode
    float4 flight;  // time, progress, opening, travel
    float4 stream, kinds;
    float4 r;       // from, to, uPace, uK
    float4 glints;  // the share of the finest particles that are glints
    float4 p1, p2, p3, pw, pg;
};

/// The information for the dust's light. Mirrored by `TunnelRenderer.DustTextUniforms`.
struct DustTextUniforms {
    float4 size;  // width, height, opening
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
    float3 heart [[flat]];
    float2 box [[flat]];
    float kind [[flat]];
    float core [[flat]];
    float soft [[flat]];
    float gold [[flat]];
};

constexpr sampler kLight(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
constexpr sampler kNearest(coord::normalized, address::clamp_to_edge, filter::nearest);

constant float TAU = 6.2831853;
/// How long the exit takes, in seconds (`LaunchLook.openingSeconds`).
constant float OPENING = 1.7;

// GLSL's mod(): the result takes the sign of y
float glMod(float x, float y) { return x - y * floor(x / y); }
float2 glMod(float2 x, float2 y) { return x - y * floor(x / y); }

/// The random numbers in whole numbers of 32 bits, which every GPU works out alike (`TunnelHash`; ``TunnelHash/of(_:)`` is the same for tests).
uint mixed(uint x){x^=x>>16u;x*=2146121005u;x^=x>>15u;x*=2221713035u;return x^(x>>16u);}
float random(uint n){return float(mixed(n)>>8u)/16777216.;}
/// A random number for the whole number n, from 0 on.
float hash(float n){return random(uint(n));}

// The classic tunnel's constants
constant float2 uCenter = float2(.5, .5);
constant float uDepth = .28;
constant float uThroat = .045;
constant float uWallGain = .62;
constant float uSpokes = 44.;
constant float uBandFrequency = 5.2;
constant float uSwirl = .22;

/// The square of the distance from p to the streak on [ray], whose direction has the length 1.
float streakAway(float2 p, float4 ray) {
    float2 off = p - ray.xy * (ray.z + clamp(dot(p, ray.xy) - ray.z, 0., ray.w));
    return dot(off, off);
}
float pow4(float x) { x *= x; return x * x; }
float pow3(float x) { return x * x * x; }
float pow7(float x) { float x3 = pow3(x); return x3 * x3 * x; }
float pow8(float x) { return pow4(x * x); }

/// Light: one curve for all six (owner: the gentle strength). x: exposure, y: the knee where highlights begin to give way, z: the brightest they
/// get, w: how much of its own hue a bright light keeps.
constant float4 TONE=float4(1.42,.62,.93,.45);

/// How lively the sparks are and how bright all of the dust is (owner: the strong and the gentle strength).
constant float LIVE=1.6,DUST=.92;

// Noise
float h21(float2 p){p=fract(p*float2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
float h31(float3 p){p=fract(p*.1031);p+=dot(p,p.zyx+31.32);return fract((p.x+p.y)*p.z);}
float2x2 rot(float a){float c=cos(a),s=sin(a);return float2x2(c,-s,s,c);}
float vn(float3 p){float3 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
 return mix(mix(mix(h31(i),h31(i+float3(1,0,0)),f.x),mix(h31(i+float3(0,1,0)),h31(i+float3(1,1,0)),f.x),f.y),
            mix(mix(h31(i+float3(0,0,1)),h31(i+float3(1,0,1)),f.x),mix(h31(i+float3(0,1,1)),h31(i+float3(1,1,1)),f.x),f.y),f.z);}
float vn2(float2 p){float2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
 return mix(mix(h21(i),h21(i+float2(1,0)),f.x),mix(h21(i+float2(0,1)),h21(i+float2(1,1)),f.x),f.y);}

float lean(float2 s){return .72*exp(-dot(s,s)/.3528);}
/// The bend gives way with the depth, so far rings stay inside one another and the dark end stays round. The same in the scene and the dust.
float ease7(float n){return 1./(1.+.03*n*n);}

// The timeline, the same for every scene and for the particles: its numbers have their twins in ``LaunchLook`` and ``LaunchTravel``
float baseOf(float progress){return .9+progress*progress*2.6;}
/* The arrival, the same for all six and for their particles. o: uOpening, linear over OPENING. The speed only ever grows: the flight's
   own, plus a square; the zoom's rate grows as well. Nothing starts anew and nothing stands. */
float zoomOf(float o){return exp(2.65*o*o);}
float speedOf(float progress,float o){return baseOf(progress)+8.*o*o;}
float calmOf(float opening){float x=clamp(opening/.5,0.,1.);return 1.-x*x*x*(x*(x*6.-15.)+10.);}
/* The far end is black. It comes nearer all the time and the picture opens out of it while the walls still rush by at the edges */
float2 dark(float o){float g=ramp(.10,.75,o);return float2(.030+.15*g,.125+.15*g);}
float blackEnd(float2 s,float2 c,float o){float2 d=dark(o);return ramp(d.x,d.y,length(s-c));}
float picture(float r,float aspect,float o){if(o>=1.)return 0.;float ap=mix(-.161,length(float2(aspect,1.))*.5+.165,pow(clamp((o-.36)/(1.-.36),0.,1.),1.2));return ramp(ap-.16,ap+.16,r);}
float vignette(float2 raw,float aspect){float e=length(raw/float2(aspect*.5,.5));float q=ramp(.55,1.40,e);return 1.-.94*q*(.45+.55*q);}

/// A scene and the timeline around it: GLSL's globals are the members.
struct Tunnel {
    float2 uResolution;
    float uPace, uGain, uTime, uProgress, uOpening, uTravel;
    float3 P0, P1, P2, P3, PW, PG;
    float4 uText;
    float uCeiling;
    /// Where the scene's far end is on the screen, and how deep the nearest solid thing is.
    float2 gC = float2(0.);
    float gD = 99.;

    explicit Tunnel(constant SceneUniforms &u)
        : uResolution(u.resolution.xy), uPace(u.resolution.z), uGain(u.resolution.w), uTime(u.flight.x), uProgress(u.flight.y),
          uOpening(u.flight.z), uTravel(u.flight.w), P0(u.p0.rgb), P1(u.p1.rgb), P2(u.p2.rgb),
          P3(u.p3.rgb), PW(u.pw.rgb), PG(u.pg.rgb), uText(u.text), uCeiling(u.ceiling.x) {}

    float calm(){return calmOf(uOpening);}
    /* The tunnel makes room, never the text: darkened as a whole, its white down to the ceiling. After the tone curve */
    float3 stepBack(float3 c,float2 raw,float o){return c*pow(uCeiling,textShade(raw,uText,o)/2.2);}
    float flown(float o){return (uTravel+OPENING*(baseOf(uProgress)*o+8.*o*o*o/3.))*uPace;}
    /* The glint: a role of its own for a rare flash or one thin line (PlayStation's gold; elsewhere the accent). It covers what lies under it, so gold over blue never turns green */
    float3 lay(float3 c,float3 k,float a){return c*(1.-.9*min(a,1.))+k*a;}
    float3 tone(float3 c){c=max(c,float3(0.))*uGain*TONE.x;float m=max(c.r,max(c.g,c.b))+1e-5;c=mix(1.-exp(-c),c/m*(1.-exp(-m)),TONE.w);c=pow(c,float3(1.12));
     m=max(c.r,max(c.g,c.b))+1e-5;float k=TONE.y,r=TONE.z-k;return m>k?c*(k+r*(1.-exp(-(m-k)/r)))/m:c;}
    /* The end of every scene: the dark far end, the light at the screen's edge, the vignette, the tone, the place behind the information, the grain */
    float3 finish(float3 c,float2 raw,float2 s,float2 end,float aspect,float o,float2 fc){
     /* The colour of the ground glows softly around the far end */
     c+=P0*.22*exp(-length(s-end)*3.2);c*=blackEnd(s,end,o);float edge=ramp(.28,.93,length(raw)),ea=atan2(raw.y,raw.x);
     c+=(P1*pow(.5+.5*sin(ea*2.-uTime*.72),6.)+P3*.5*pow(.5+.5*cos(ea*3.+uTime*.43+1.2),8.))*edge*.13*(1.-ramp(.1,.6,o));
     c=stepBack(tone(c*vignette(raw,aspect)),raw,o);return max(c+(hash(dot(fc,float2(7.,113.)))-.5)/255.,float3(0.));}
    /* One order of colours for all six: the main one in every other place, then the accent, the third and once in eight the main one lit up */
    float3 pal(float k){k=glMod(floor(k),8.);return glMod(k,2.)<1.?P1:k<2.?P2:k<4.?P3:k<6.?P2:mix(P1,PW,.45);}
    float3 sol(float k){return pal(k);}
    float2 path(float z){return calm()*float2(sin(z*.23)+.5*sin(z*.11+1.3),cos(z*.19)+.4*sin(z*.13))*.9;}
    /* A tube that winds: the wall's depth is .5/r, its middle moves off the screen's */
    float2 windOf(float T,float k){return calm()*float2(sin(T*.31)+.5*sin(T*.17+2.),cos(T*.24)+.4*sin(T*.13))*k;}

    float2 gpath(float z){return path(z*.82);}
    float lean(float2 s){return .72*exp(-dot(s,s)/.3528);}
    float2 windSoft(float2 s,float T,float k){float2 w=windOf(T,k);gC=float2(0.);for(int i=0;i<8;i++)gC=mix(gC,-w*lean(gC),.7);return s+w*lean(s);}

    // Divided rings of light in bends.
    float gate(float2 p,float id){float g=TAU/3.,a=abs(glMod(atan2(p.y,p.x)+id*.5,g)-g*.5),h=.80;return a<h?abs(length(p)-1.05):length(length(p)*float2(cos(a),sin(a))-1.05*float2(cos(h),sin(h)));}
    float3 gates(float2 s,float travel,float t,float o){
     float T=travel*1.5,f=fract(T),b=floor(T);float2 cam=gpath(T),look=(gpath(T+5.)-cam)/5.;
     float3 c=P0*(.05+.45*exp(-length(s)*3.));gC=(gpath(T+9.)-cam-look*9.)*.42/9.;float vis=1.;
     for(int i=0;i<20;i++){float n=float(i)+1.-f+.02,id=b+float(i);
      float2 ce=(gpath(T+n)-cam-look*n)*.42/n;float sc=.95/n;float2 p=rot(.42*sin(id*.19)-.34*sin(T*.19))*(s-ce)/sc;
      float here=vis;float3 was=c;vis*=ramp(1.48,1.30,length(p));if(here<.01)break;float d=gate(p,id)*sc,w=.0011+.0105*sc;
      float light=.45+1.2*pow(.5+.5*sin(id*.8-t*2.6),4.);
      float fade=ramp(20.,8.,n)*ramp(.25,.75,n);
      float d2=abs(d-.055*sc);
      /* Detail: a scale of fine ticks inside, a thin dashed ring outside that turns the other way, lights at the ends */
      float pr=length(p),pa=atan2(p.y,p.x),px=.0011/sc,dt=ramp(.35,.9,sc);
      float tk=abs(fract((pa+id*.5+t*.10)*96./TAU)-.5),big=step(.5,abs(fract((pa+id*.5+t*.10)*12./TAU)-.5)*2.-.40);
      c+=pal(id+1.)*ramp(.17+px*8.,.17,.5-tk)*ramp(.93+.03*big+px,.93+.03*big,pr)*ramp(.89-px,.89,pr)*(.30+.5*big)*fade*dt*ramp(.05,.75,n);
      float da=ramp(.30,.24,abs(fract((pa-id*.8-t*.16)*18./TAU)-.5)),l3=abs(pr-1.21);
      float thin=exp(-l3*l3/(.00003+px*px*1.6))*da*.50*fade;if(glMod(id,2.)<1.)c=lay(c,PG*3.4,min(thin*1.6,1.));else c+=pal(id+2.)*thin;
      if(d<w*1.2&&here>.5)gD=min(gD,n);
      c+=pal(id)*(exp(-d*d/(w*w))*1.5+exp(-d2*d2/(w*w*.12))*.45+exp(-d/(.012+.09*sc))*.26)*light*fade;c=mix(was,c,here);}return c;}

    // Walls of hexagonal tiles that light up in waves.
    float3 honeycomb(float2 s,float T,float t,float o){
     s=windSoft(s,T,.15);
     float r=length(s),N=16.,z=.5/(r+.012),u=atan2(s.y,s.x)/TAU*N+T*.12,v=(z+T*1.15)*N/3.14159;
     float2 p=float2(u,v*.55),rep=float2(1.,1.7320508),h=rep*.5;float2 a=glMod(p,rep)-h,b=glMod(p-h,rep)-h;float2 g=dot(a,a)<dot(b,b)?a:b,id=p-g;
     id.x=glMod(floor(id.x*2.+.5),N*2.);id.y=floor(id.y/.8660254+.5);
     float2 q=abs(g);float e=.5-max(dot(q,float2(.5,.8660254)),q.x);
     float aa=clamp(.012+.0045/(r*r+.004),.0,.5),rn=h21(id*.137+3.),rn2=h21(id*.071+9.);
     float wave=pow(.5+.5*sin(id.y*.13-t*1.1+rn*3.2),5.),blink=pow(.5+.5*sin(t*(.5+rn2*1.4)+rn*40.),10.);
     float3 K=sol(rn2*8.);float on=step(.34,rn)*(wave*.80+blink*.50);float dt=ramp(.34,.02,aa);
     float bevel=ramp(0.,.22,e),face=ramp(.02,.05+aa,e);
     float lightside=.5+.5*dot(normalize(g+.0001),normalize(float2(-.4,.9)));
     float3 c=P0*(.08+.17*rn*bevel)+mix(P0,P1,.35)*(1.-bevel)*lightside*.28;
     c+=K*on*face*(.18+.62*ramp(.5,.0,e)*.7+.25*bevel);
     c+=mix(P1,P2,wave)*exp(-pow(e/(.016+aa*.35),2.))*(.26+.85*wave);
     float in1=exp(-pow((e-.115)/(.007+aa*.3),2.)),in2=exp(-pow((e-.17)/(.005+aa*.3),2.))*step(.5,h21(float2(floor(atan2(g.y,g.x)*3.8197+.5),rn*50.)));
     c+=mix(K,PW,.35)*(in1*(.14+.55*on)+in2*(.10+.45*on))*dt;
     float stud=length(float2(e-.065,fract(atan2(g.y,g.x)*.9549297+.5)-.5)*float2(1.,.45));float lamp=ramp(.022+aa*.5,.012,stud)*(.35+on)*dt;if(rn>.72)c=lay(c,PG*1.8,lamp);else c+=mix(P1,PW,.35)*lamp;if(rn2>.66)c=lay(c,PG*2.6,in1*(.25+wave)*dt);
     float brushed=vn2(float2(g.x*70.+rn*99.,g.y*5.));c*=1.+(brushed-.5)*.35*face*dt;
     float gl=pow(max(0.,1.-abs(dot(g,float2(.6,.8))-.32*sin(t*.5+rn*20.+T*.3))*7.),3.);c+=mix(P1,PW,.4)*gl*face*.16*dt;
     float fog=ramp(.05,.42,r);c*=mix(1.,fog,.3+.7*calm());
     return c;}

    // A ride through rings of small lights, thrown from side to side.
    float2 track(float z){return calm()*float2(sin(z*.115)*1.9+sin(z*.047)*2.4,cos(z*.09)*1.25+sin(z*.061)*1.4);}
    float3 coaster(float2 s,float travel,float t,float o){
     float T=travel*4.2,f=fract(T),b=floor(T);float2 cam=track(T),look=(track(T+7.)-cam)/7.;
     s=rot((track(T+9.).x-cam.x)*.055)*s;
     float3 c=P0*(.05+.35*exp(-length(s)*2.5));gC=(track(T+15.)-cam-look*15.)/15.;float vis=1.;
     for(int i=0;i<34;i++){float n=float(i)+1.-f+.05,id=b+float(i);float2 ce=track(T+n)-cam-look*n;
      float Z=n*.62;float2 p=s*Z-ce*.62;float rr=length(p),here=vis;vis*=ramp(1.52,1.34,rr);if(here<.01)break;float3 was=c;if(abs(rr-1.05)>.35+.02*Z)continue;
      float dn=glMod(atan2(p.y,p.x)-1.5708+TAU*.5,TAU)-TAU*.5;float M=30.,an=atan2(p.y,p.x)/TAU*M+glMod(id,2.)*.5,k=floor(an+.5),da=(an-k)/M*TAU*rr;
      float d=length(float2(rr-1.05,da));float hue=h21(float2(glMod(k,M),floor(id/6.)));
      float run=pow(.5+.5*sin(id*.32-t*3.2+hue*1.2),5.);float w=.017+.0014*Z;
      float fade=ramp(22.,8.,n)*ramp(.2,.9,n);bool big=glMod(id,6.)<1.;
      float3 K=big?mix(P2,PW,.08):pal(hue*8.);
      c+=K*(exp(-d*d/(w*w))*2.1+exp(-d/(w*3.2))*.5)*(.35+1.15*run)*fade;
      float lr=abs(rr-1.05),wr=.010+.0014*Z;
      c+=mix(P1,PW,.08)*exp(-lr*lr/(wr*wr))*ramp(.42,.36,abs(dn))*(.35+.9*run)*fade;
      float q2=length(float2(rr-1.05,(abs(dn)-.40)*rr));c+=mix(P2,PW,.10)*(exp(-q2*q2/(wr*wr*5.))*1.9+exp(-q2*22.)*.30)*fade;
      float m2=60.,a2=(atan2(p.y,p.x)/TAU*m2),d5=length(float2(rr-1.17,(fract(a2)-.5)/m2*TAU*rr));float dot_=exp(-d5*d5/(wr*wr*.45))*.55*fade*ramp(20.,6.,n);if(glMod(id,3.)<2.)c=lay(c,PG*4.,min(dot_*1.4,1.));else c+=pal(id*.5+1.)*dot_;
      if(big){float l=abs(rr-1.05);c+=K*(exp(-l*l/(w*w*.2))*.75+exp(-l/.05)*.18)*fade;}
      c=mix(was,c,here);}
     return c;}

    // Rings of bars that move like an equalizer's.
    float3 equalizer(float2 s,float travel,float t,float o){
     float T=travel*2.0,f=fract(T),b=floor(T);float2 cam=path(T*.7),look=(path(T*.7+4.)-cam)/4.;
     float3 c=P0*(.05+.4*exp(-length(s)*3.));gC=(path(T*.7+7.)-cam-look*7.)*.42/10.*ease7(10.);float vis=1.;
     for(int i=0;i<22;i++){float n=float(i)+1.-f+.02,id=b+float(i);float2 ce=(path(T*.7+n*.7)-cam-look*n*.7)*.42/n*ease7(n);
      float Z=n*.95;float2 p=(s-ce)*Z;float r=length(p),here=vis;vis*=ramp(1.52,1.34,r);if(here<.01)break;if(r>1.75||r<.45)continue;float3 was=c;
      float M=64.,an=atan2(p.y,p.x)/TAU*M+id*.0,k=glMod(floor(an),M),g=fract(an)-.5,x=k/M*TAU;
      float beat=pow(.5+.5*sin(id*.55-t*3.),3.);
      float len=.05+.42*pow(.5+.5*sin(x*3.+id*.45+t*1.7),2.)*(.35+.65*vn(float3(cos(x)*3.,sin(x)*3.,id*.35+t*1.4)))+.14*beat;
      /* Far bars are short: what stands around the dark end is the rings' round edge, not the tips of the bars */
      len*=mix(.16,1.,ramp(8.5,3.,n));
      float R=1.16,wx=abs(g)/M*TAU*r,dy=max(max(R-len-r,r-R),0.),dx=max(wx-.026,0.),d=length(float2(dx,dy));
      float px=.0011*Z;if(d<.004&&here>.5)gD=min(gD,n);float bar=ramp(px*2.+.003,0.,d),lev=clamp((R-r)/.5,0.,1.);
      float3 K=mix(mix(P1,P3,ramp(.20,.52,lev)*.9),P2,ramp(.50,.88,lev));
      float seg=.55+.45*ramp(.15,.32,abs(fract((R-r)*26.)-.5)*2.);
      float fade=ramp(14.,5.,n)*ramp(.25,.8,n);
      c+=(K*bar*seg*(.45+.95*beat)+K*exp(-d*24.)*.20+mix(K,PW,.40)*bar*ramp(.035,.0,abs(r-(R-len)))*.6)*fade;
      float pk=R-len-.035-.05*pow(.5+.5*sin(x*5.+id*.9+t*.9),2.);float cap=ramp(px*2.+.004,0.,max(abs(r-pk)-.006,wx-.026))*fade;if(glMod(id,2.)<1.)c=lay(c,PG*2.2,cap);else c+=mix(P2,PW,.2)*cap*.9;
      float sc2=abs(fract(an*.5)-.5)/M*2.*TAU*r;c+=mix(P1,PW,.3)*ramp(px*2.+.003,0.,max(abs(r-R-.075)-.014,sc2-.004))*.55*fade;
      float l=abs(r-R-.035);c+=mix(P1,PW,.3)*exp(-l*l/(.00012+px*px*4.))*.45*fade;c=mix(was,c,here);}
     return c;}

    // Three broad ribbons of light that wind round the tunnel.
    float3 spiral(float2 s,float T,float t,float o){
     s=windSoft(s,T,.17);float r=length(s),u=atan2(s.y,s.x)/TAU,z=.5/(r+.012),v=z+T*1.15,dz=.0024/(r*r+.0025);
     float3 c=P0*(.10+.12*pow(.5+.5*cos(u*TAU*30.),6.));
     /* Three thick turns */
     float a=v*.55-u*3.+t*.10,k=floor(a),g=fract(a)-.5,aa=dz*.55;float turn=glMod(k,3.);float3 K=turn<1.?P1*1.05:turn<2.?P2*.66:P3*.70;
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
     float a2=v*.80+u*5.-t*.22,g2=abs(fract(a2)-.5),w2=.018+aa*.9;float wire=exp(-pow(g2/w2,2.))*(1.-band*.8)*.55*(.4+.8*pow(.5+.5*sin(v*1.7+t*1.5),4.));if(glMod(floor(a2),5.)<2.)c=lay(c,PG*2.8,wire);else c+=mix(P2,PW,.1)*wire;
     float fog=ramp(.04,.32,r);c*=mix(1.,fog,.3+.7*calm());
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

    // The timeline around `scene()`
    TunnelPicture frame(float2 fc){
     float aspect=uResolution.x/uResolution.y,o=clamp(uOpening,0.,1.);
     float2 raw=(fc/uResolution-.5)*float2(aspect,1.),s=raw/zoomOf(o);float opacity=picture(length(raw),aspect,o);
     if(opacity<=0.)return {float4(0.),1.};
     float3 c=scene(s,flown(o),uTime,o);return {float4(finish(c,raw,s,gC,aspect,o,fc),1.)*opacity,min(gD/26.,1.)};}

    // DELOS's first tunnel, with finer grooves
    float4 today(float2 fragCoord, constant ClassicUniforms &frame) {
        float2 uv = fragCoord / uResolution;
        float aspect = uResolution.x / uResolution.y;
        float2 screen = (uv - uCenter) * float2(aspect, 1.);
        float o = clamp(uOpening, 0., 1.);
        // Revealed pixels skip all streaks and clouds. There is no stream child shader.
        if (o >= 1.) return float4(0.);
        float opacity = picture(length(screen), aspect, o);
        if (opacity <= 0.) return float4(0.);
        screen /= zoomOf(o);
        float t = uTime, travel = flown(o);

        float2 q = screen * (1. + 1.15 * float2(screen.y * screen.y, screen.x * screen.x));
        float theta = atan2(abs(q.y), abs(q.x) + .000001);
        float r = length(q);
        float depth = uDepth / (r + .065);
        float wall = ramp(uThroat, .14, r) * (1. - ramp(1.12, 1.75, r));
        float turn = sin(depth * .8 + travel * .30) * uSwirl;
        float groove = .5 + .5 * cos(theta * uSpokes + turn + sin(depth * 1.7) * .55);
        float ribs = pow8(pow4(groove));
        float wave = .5 + .5 * cos(depth * uBandFrequency + travel * 3.4);
        float bands = pow8(wave) * pow4(wave);
        float glow = .035 + .14 * groove + .28 * bands;
        float3 tint = mix((P3*1.0), (P1*1.3), .5 + .5 * cos(theta * 2.));
        float3 color = (P0*.45) * .16 + tint * wall * glow * uWallGain * 2.6;
        color += (P1*1.3) * wall * ribs * (.30 + .50 * uProgress); float fine = pow8(pow3(.5 + .5 * cos(theta * uSpokes * 3. + turn * 2.))), ring = .5 + .5 * cos(depth * 34. + travel * 22.), rings = pow8(ring * ring) * ring * ring * ramp(.10, .5, r); color += mix((P3*1.0), (P1*1.3), .6) * wall * (fine * .11 + rings * .13 + fine * rings * .8); float rib = floor(theta * uSpokes / 6.2831853 + .5), run = pow7(.5 + .5 * sin(depth * 1.1 + travel * 2.2 + rib * 2.4)); run *= run; bool rare = glMod(rib, 3.) < 2.; if (!rare) color += mix((P1*1.3), (P2*1.5), .35) * wall * ribs * run * 1.5; else color = lay(color, PG * 2., wall * ribs * run * 1.3);
        /* The travelling band covers what it crosses (gold over cyan would glow green) and gives way as it comes near and wide */
        color = lay(color, (P2*1.5), wall * pow4(pow7(.5 + .5 * cos(depth * uBandFrequency + travel * 3.4 + .24))) * .42 * (1. - .82 * ramp(.22, .62, r)));
        color += (P3*1.0) * exp(-r * 4.) * .08;

        float2 mirrored = float2(abs(q.x), q.y);
        for (int i = 0; i < 24; i++) {
            constant ClassicStreak &streak = frame.streaks[i];
            float away = streakAway(mirrored, streak.ray);
            // Its glow is under a hundredth of a grey step there
            if (away > .0049) continue;
            float thin = streak.light.w * streak.light.w, bloom = exp(-sqrt(away) * 125.) * .07;
            if (away * thin > 60.) { color += streak.light.rgb * bloom; continue; }
            // The prototype's fine streak accent, not RGB separation of the stream.
            float beside = streakAway(mirrored + float2(streak.split.w, 0.), streak.ray);
            color += streak.light.rgb * (exp(-away * thin) + bloom) + streak.split.rgb * exp(-beside * thin / .64);
        }

        /* Half of the old clouds: they only dim a little, and they pay for the sparks. Deliberately not mirrored */
        for (int j = 0; j < 12; j++) {
            constant ClassicPuff &puff = frame.puffs[j];
            float2 local = (q - puff.place.xy) * puff.place.zw;
            if (dot(local, local) > 12.) continue;
            local.x += .22 * sin(local.y * 2.6 + puff.form.x) + .10 * cos(local.y * 4.1 - puff.form.y);
            float body = exp(-dot(local, local) * 1.35);
            float2 lobe = local - float2(.65, -.24);
            body += .55 * exp(-dot(lobe, lobe) * 2.1);
            lobe = local + float2(.55, .28);
            body += .38 * exp(-dot(lobe, lobe) * 2.4);
            float detail = .72 + .28 * sin(local.x * 7.3 + sin(local.y * 6.2 + puff.form.z) + t * .14);
            float billow = (.52 + .48 * sin(local.x * 3.1 + sin(local.y * 3.5 + puff.form.w) + puff.rim.w)) * detail;
            color = mix(color, puff.shadow.rgb, clamp(body * billow * puff.shadow.w, 0., .91));
            float edge = (body - .32) * 7.;
            color += puff.rim.rgb * exp(-edge * edge) * billow;
        }

        return float4(finish(color, (uv - uCenter) * float2(aspect, 1.), screen, float2(0.), aspect, o, fragCoord), 1.) * opacity;
    }
};

/// A particle is a fixed point of its tunnel; it takes the light and the depth around it from the scene's picture.
struct Dust {
    float2 uSize;
    float uPx, uMode, uTime, uProgress, uOpening, uTravel, uPace;
    float4 uStream, uKinds;
    float2 uR;
    float uK, uGlint;
    float3 P1, P2, P3, PW, PG;
    uint uInstance = 0;

    explicit Dust(constant DustUniforms &u)
        : uSize(u.size.xy), uPx(u.size.z), uMode(u.size.w), uTime(u.flight.x), uProgress(u.flight.y), uOpening(u.flight.z),
          uTravel(u.flight.w), uPace(u.r.z), uStream(u.stream), uKinds(u.kinds), uR(u.r.xy), uK(u.r.w),
          uGlint(u.glints.x), P1(u.p1.rgb), P2(u.p2.rgb), P3(u.p3.rgb), PW(u.pw.rgb), PG(u.pg.rgb) {}

    float calm(){return calmOf(uOpening);}
    /* The particle's own number k, 0 to 5 */
    float H(uint k){return random(uInstance*6u+k+1u);}
    float2 path(float z){return calm()*float2(sin(z*.23)+.5*sin(z*.11+1.3),cos(z*.19)+.4*sin(z*.13))*.9;}
    float2 gpath(float z){return path(z*.82);}
    float2 track(float z){return calm()*float2(sin(z*.115)*1.9+sin(z*.047)*2.4,cos(z*.09)*1.25+sin(z*.061)*1.4);}
    float th0,rad,lane;
    float2 dir2(float a){return float2(cos(a),sin(a));}
    /* A spark's own motion, in the tunnel's own space: across it (off the wall, round it), its rise in warm air, along it. sparkOf() fills them for a moment */
    float2 own=float2(0.);float rise=0.;
    /* Its place in the tunnel's cross-section, the wall at 1: direction and distance. Never through the wall it belongs to, never into the middle */
    float3 across(float a){float2 d=dir2(a),c=d*max(rad+own.x,.12)+float2(-d.y,d.x)*own.y+float2(0.,-rise);float l=max(length(c),1e-4);return float3(c/l,clamp(l,.12,uR.y));}
    /* An air that neighbours share: a slow swirl round the wall (a) and along it (v), free of divergence as the curl of a stream function is. x round, y along */
    float2 air(float a,float v,float t){float p=2.*a+1.7*v+.83*t,q=3.*a-2.3*v-1.31*t+1.9,s=5.*a+3.1*v+2.07*t+4.2;
     return float2(1.7*cos(p)-1.38*cos(q)+.93*cos(s),-(2.*cos(p)+1.8*cos(q)+1.5*cos(s))*.55)*.36;}
    /* Everything at one moment t, so that both ends of the shutter have their own. h: the particle's own numbers, life 0..1 from the far end to the eye. Returns the way along the tunnel */
    float sparkOf(float4 h,float a,float v,float life,float live,float t){float r=.75+.9*h.x;float4 f=TAU*h.wzyx;
     float2 w=air(a,v,t);
     float x=.55*sin(t*1.93*r+f.x)+.30*sin(t*3.37*r+f.y)+.15*sin(t*5.71*r+f.z),y=.55*sin(t*1.61*r+f.y)+.30*sin(t*2.89*r+f.w)+.15*sin(t*5.13*r+f.x),k=.6*sin(t*1.27*r+f.z)+.4*sin(t*2.71*r+f.x);
     /* Now and then a quick swerve aside and back */
     float sw=ramp(.72,1.,sin(t*(.61+.37*h.y)+f.w))*sin(t*2.3*r+f.z);
     own=live*float2(-.055*(1.+x)-.045*(1.+w.y*.7),.070*y+.105*w.x+.13*sw);rise=live*(.075*life+.020*(1.+w.y));
     return live*(.10*k+.16*w.y);}
    /* The inverse of windSoft() in the scenes: where on the screen a point of the straight tube is seen */
    float2 bend(float2 p,float2 w){float2 s=p;for(int i=0;i<8;i++)s=mix(s,p-w*lean(s),.7);return s;}
    float2 windOf(float tr,float k){return calm()*float2(sin(tr*.31)+.5*sin(tr*.17+2.),cos(tr*.24)+.4*sin(tr*.13))*k;}
    /* A tube that winds: the particle stands at rad between the tube's middle and its wall, both at the same depth */
    float2 tube(float a,float r,float tr,float k){float3 c=across(a);float2 w=windOf(tr,k),p=c.xy*max(r,0.),s=bend(p,w),m=(s+bend(-p,w))*.5;return mix(m,s,c.z);}
    float2 at(float a){float3 c=across(a);return c.xy*c.z;}
    /* Screen place (height 1) at depth n of a particle standing at v in the tunnel, after the travel tr */
    float2 place(float n,float v,float tr,float tm){float a=th0+uStream.z*v;
     if(uMode<.5)return tube(a-TAU*.12*tr/16.,.5/n-.012,tr,uK);
     if(uMode>6.5)return tube(TAU*(v*.55+tm*.10-th0)/3.,.5/n-.012,tr,uK);
     if(uMode>4.5){float3 c=across(a);float2 q=c.xy*max(.28/n-.065,0.)*c.z,s=q;for(int i=0;i<12;i++)s=mix(s,q/(1.+1.15*float2(s.y*s.y,s.x*s.x)),.6);return s;}
     float T=v-n;
     if(uMode<1.5){float2 c=gpath(T),l=(gpath(T+5.)-c)/5.;return (gpath(v)-c-l*n)*.42/n+at(a-.34*sin(T*.19))*.95/n;}
     if(uMode<3.5){float2 c=path(T*.7),l=(path(T*.7+4.)-c)/4.;return (path(v*.7)-c-l*n*.7)*.42/n*ease7(n)+at(a)*1.05/n;}
     float2 c=track(T),l=(track(T+7.)-c)/7.,s=(track(v)-c-l*n)/n+at(a)*1.6/n;float b=-(track(T+9.).x-c.x)*.055;return float2x2(cos(b),-sin(b),sin(b),cos(b))*s;}
    /* The black far end of the scene (gC in the scenes) */
    float2 farEnd(float tr,float T){if(uMode<.5||uMode>6.5)return bend(float2(0.),windOf(tr,uK));if(uMode>4.5)return float2(0.);
     if(uMode<1.5){float2 c=gpath(T),l=(gpath(T+5.)-c)/5.;return (gpath(T+9.)-c-l*9.)*.42/9.;}
     if(uMode<3.5){float2 c=path(T*.7),l=(path(T*.7+4.)-c)/4.;return (path(T*.7+7.)-c-l*7.)*.42/10.*ease7(10.);}
     float2 c=track(T),l=(track(T+7.)-c)/7.;return (track(T+15.)-c-l*15.)/15.;}
    DustPoint point(uint vertexID, uint instance, texture2d<float> uScene, texture2d<float> uDepth) {uInstance=instance;float2 corner=float2(vertexID&1,vertexID>>1)*2.-1.;float2 q,box;float4 col;float3 heart;float kind,core,soft,gold;
     float h1=H(0u),h2=H(1u),h3=H(2u),h4=H(3u),h5=H(4u);lane=h4;
     float rate=uMode<.5||uMode>6.5?1.15:uMode<1.5?1.5:uMode<3.5?2.:uMode<4.5?4.2:3.4/5.2,N=uMode<.5||uMode>5.5?7.:uMode<3.5?13.:uMode<4.5?26.:3.2,lens=uMode<.5||uMode>5.5?1.6:uMode>4.5?2.9:1.;
     float T=uTravel*rate,z=fract(h1+T/N),n=N*(1.-z)+.02;
     float o=clamp(uOpening,0.,1.),speed=speedOf(uProgress,o)*rate*uPace;
     float g=(h2+h5+H(5u)-1.5)*uStream.y;th0=uStream.x>.5?floor(h3*uStream.x)/uStream.x*TAU+g*1.5:h3*TAU;if(uMode>6.5)th0=floor(h3*3.)+(h4<.78?.5+(h2-.5)*.38:h5);rad=mix(uR.x,uR.y,h3*7.-floor(h3*7.)<.68?1.-.22*h4*h4:sqrt(h4));
     float zoom=zoomOf(o),zoom0=zoomOf(max(0.,o-.016/OPENING));
     float k=h5;kind=k<uKinds.x?1.:k<uKinds.x+uKinds.y?2.:k<uKinds.x+uKinds.y+uKinds.z?3.:k<uKinds.x+uKinds.y+uKinds.z+uKinds.w?4.:0.;
     float size=(kind==0.?mix(.46,.78,h2*h2):kind==1.?mix(.95,1.75,h2*h2):kind==2.?mix(1.,1.6,h2):kind==3.?mix(1.1,1.7,h2):mix(1.2,2.2,h2))*(kind==0.?clamp(1.15/pow(max(n,.05)*lens,.62),.66,1.12):clamp(1.15/pow(max(n,.05)*lens,.62),.30,2.1));
     /* A few are much larger. What is large on the screen is out of focus: soft, and its light spread over its area */
     float big=kind<1.5?1.+7.5*pow(fract(h2*91.7+h4*37.3+h1*13.1),5.):1.;size=min(size*big,17.);soft=kind<1.5?ramp(1.1,4.6,size):0.;
     /* The smallest are the liveliest, the large soft ones calm; on the way out all give in to the one pull */
     float live=LIVE*mix(1.15,.22,ramp(1.2,4.5,size))*(.65+.7*h4)*(1.-.85*ramp(0.,.45,o));float4 hs=float4(h2,h3,h5,fract(h1*17.3+h4*5.1));
     /* The shutter: how far it flew while the frame was open, its own motion included. A line at speed, a point at rest */
     float dn=speed*.016,v=n+T,along=N/7.,ang=th0,dv=sparkOf(hs,ang,v/along,z,live,uTime)*along;
     float na=max(n+dv,.03);float2 a=place(na,v+dv,uTravel,uTime)*zoom;
     dv=sparkOf(hs,ang,v/along,z-dn/N,live,uTime-.016)*along;float2 b=place(max(n+dv,.03)+dn,v+dv,uTravel-dn/rate,uTime-.016)*zoom0,end=farEnd(uTravel,T);n=na;
     /* The glow of a spark: it breathes unevenly, some nearly die and some flare up; each for itself, so no area flashes */
     float fr=.8+1.1*h3,fl=.5+.27*sin(uTime*2.3*fr+h2*90.)+.15*sin(uTime*4.1*fr+h5*70.)+.08*sin(uTime*7.3*fr+h4*50.),up=max(0.,sin(uTime*.71*fr+h5*60.)*sin(uTime*.43*fr+h2*40.));
     float tw=clamp(1.35*fl*fl*(3.-2.*fl)+1.5*up*up*up*up,0.,2.2),flash=pow(max(0.,sin(uTime*(.5+.9*h2)+h3*80.)),18.);
     gold=fract(h1*31.7+h3*11.3)<uGlint*(kind==0.?1.:.45)?1.:0.;float3 tint=gold>.5?PG:h2<.55?P1:h2<.80?P2:h2<.96?P3:PW;if(soft>.6)tint=P1;
     /* A spark: a tiny core, nearly white in its own colour, and a small soft halo around it. Small and far it is deep (gold turns to amber), near and bright it is pale */
     float pale=clamp(.15+.55*z+.30*ramp(.6,1.6,size),0.,1.),top0=max(tint.r,max(tint.g,tint.b));float3 deep=gold>.5?PG*float3(1.,.80,.46):top0*pow(tint/top0,float3(1.5)),c=mix(deep,tint,pale);heart=mix(c,mix(tint,PW,gold>.5?.12:.62),pale*(1.-soft));
     float light=kind==0.?.35+.75*tw:kind==1.?.55+.75*tw:kind==2.?.35+2.4*flash:kind==4.?.45+.75*tw:0.;
     float px=uSize.y,sp=max(size*uPx,.55);light*=min(1.,size*uPx/.55)*mix(1.,.30,soft)/pow(big,.16);
     float2 dir=(a-b)*px;float len=length(dir);dir=len>.01?dir/len:float2(1.,0.);len=min(len,px*.16);
     if(kind==2.)len*=.25;if(kind==4.)len*=.5;
     if(kind==3.){float turn=uTime*(2.+5.*h2)+h3*50.,face=abs(cos(turn));light=.18+2.1*pow(face,9.);float an=h3*TAU+uTime*(h2-.5)*1.6;dir=float2(cos(an),sin(an));len=sp*mix(1.,4.5,abs(sin(turn*.7+1.)));}
     float reach=kind==2.?sp*(2.+9.*flash):sp*mix(3.6,2.6,soft);box=float2(len*.5+reach,reach);core=sp;float2 centre=mix(a,b,kind==3.?0.:.5)*px;if(kind==3.)centre=a*px;
     q=corner*box;box=float2(len*.5,flash);float2 p=centre+dir*q.x+float2(-dir.y,dir.x)*q.y;
     light/=kind==3.?1.:sqrt(1.+len/(sp*7.));
     float2 raw=centre/px;float asp=uSize.x/uSize.y;
     /* Light: the colour and strength of what glows around it in the tunnel. Depth: nothing in front of it, and the same dark as the walls far away */
     float2 uv=float2(raw.x/asp+.5,.5+raw.y);float3 L=uScene.sample(kLight,uv,level(3.5)).rgb*.75+uScene.sample(kLight,uv,level(5.5)).rgb*.9;float lum=dot(L,float3(.3,.5,.2)),top=max(L.r,max(L.g,L.b));
     c=mix(c,L/max(top,.02),clamp(top*2.2,0.,1.)*(gold>.5?.0:kind==2.?.35:.60));light*=.48+2.7*lum+2.2*dot(uScene.sample(kLight,float2(.5),level(8.)).rgb,float3(.33));
     float wallN=uDepth.sample(kNearest,uv,level(0.)).r*26.;light*=ramp(-.12,.05,wallN-n);
     float R0=length(a/zoom-end);light*=mix(1.,ramp(.03,.24,R0),calm());
     float2 dk=dark(o);light*=DUST*(gold>.5?1.6+2.4*uGlint:1.)*ramp(dk.x+.02,dk.y+.035,length(a/zoom-end*calm()))*(1.-ramp(.985,1.,z));
     /* Each comes into sight at a depth of its own: far away the tunnel stays clear, nearer there are more and more */
     float born=.80*fract(h2*53.1+h4*19.7);light*=ramp(born,born+.14,z);
     /* Nothing beyond the dark end shows beside it when a bend folds the tunnel behind its own wall */
     float last=uMode<.5||uMode>6.5?99.:uMode<1.5?9.:uMode<3.5?10.:uMode<4.5?15.:99.;light*=ramp(last,last*.72,n);
     float e=length(raw/float2(asp*.5,.5)),vg=ramp(.55,1.4,e);light*=1.-.94*vg*(.45+.55*vg);
     light*=picture(length(raw),asp,o);
     col=float4(c,light);if(n<.06||light<.004)p=float2(9e5);return {float4(p/uSize*2.*float2(1.,-1.),0.,1.),q,col,heart,box,kind,core,soft,gold};}
};

}  // namespace delosTunnels

using namespace delosTunnels;

/// A triangle over the whole target.
vertex float4 delosTunnelVertex(uint id [[vertex_id]]) {
    return float4(float2(id & 1, id >> 1) * 4. - 1., 0., 1.);
}

fragment TunnelPicture delosTunnelScene(float4 position [[position]], constant SceneUniforms &u [[buffer(0)]],
                                       constant ClassicUniforms &classic [[buffer(1), function_constant(kClassic)]]) {
    Tunnel tunnel(u);
    if (kClassic) return {tunnel.today(position.xy, classic), 1.};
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

/// A particle's light: a tiny core in a soft halo, a streak at speed, a flare or a sliver; the larger, the softer.
fragment float4 delosTunnelDustLight(DustPoint in [[stage_in]], constant DustTextUniforms &u [[buffer(0)]]) {
    float2 q=in.q,box=in.box,uSize=u.size.xy;float4 col=in.col,uText=u.text;float3 heart=in.heart;float kind=in.kind,core=in.core,soft=in.soft,gold=in.gold,uOpening=u.size.z;
    float dx=max(abs(q.x)-box.x,0.),d=length(float2(dx,q.y)),a,point=0.;
     if(kind==4.){a=ramp(core+.5,core-.5,max(dx,abs(q.y)));}
     else if(kind==3.){a=ramp(core*.55+.6,core*.55-.4,abs(q.y)*(1.)+0.*dx)*ramp(1.2,0.,dx);}
     else{point=ramp(core+.55,core-.55,d)*(1.-soft);a=mix(.26*exp(-d*d/(core*core*3.4)),exp(-d*d/(core*core*.95)),soft);}
     /* A streak is brightest at its head */
     if(kind<1.5&&box.x>1.){float head=mix(.25,1.25,clamp(q.x/box.x*.5+.5,0.,1.));a*=head;point*=head;}
     if(kind==2.){/* A flare is round: no rays, so nothing reads as a cross */
      a+=box.y*.55*exp(-d/(core*1.7));point*=1.+box.y;}
     float3 c=1.-exp(-1.35*(col.rgb*a+heart*point)*col.a);float2 raw=(in.position.xy-uSize*.5)/uSize.y;float4 lit=float4(c*mix(1.,.36,soft)*pow(.008,min(1.,1.6*textShade(raw,uText,uOpening))),0.);
     /* A glint covers what lies under it (blend ONE, ONE_MINUS_SRC_ALPHA); every other particle only adds its light */
     if(gold>.5)lit.a=min(1.,max(lit.r,max(lit.g,lit.b))*.9);
    return lit;
}
