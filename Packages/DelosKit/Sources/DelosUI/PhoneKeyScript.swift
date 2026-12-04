import CryptoKit
import Foundation

/// The phone page's script (`PhoneKeyScript` of DELOS for Android, PhoneKeyScript.kt, copied unchanged): the WebGL Contour
/// background (a port of BackgroundShaders.kt and Backdrop.kt) and the same-origin form. The page's Content-Security-Policy
/// allows exactly this script by its hash.
enum PhoneKeyScript {
    static let source = """
        (() => {
          (() => {
            const cv=document.getElementById('contour');
            const gl=cv.getContext('webgl',{alpha:false});
            if(!gl)return;
            const vs='attribute vec2 p;void main(){gl_Position=vec4(p,0.,1.);}';
            const fs=`precision highp float;uniform vec2 res;uniform float t,unit;uniform vec3 c1,c2,glowc,bgTop,bgBottom;
            float field(vec2 p){return sin(p.x*0.0062+t*0.07)+sin(p.y*0.0081-t*0.05+p.x*0.002)+0.7*sin((p.x-p.y)*0.0047+t*0.09)
             +0.5*cos(length(p-vec2(res.x*0.66,res.y*0.5))*0.011-t*0.12);}
            void main(){
             vec2 fc=vec2(gl_FragCoord.x,res.y*unit-gl_FragCoord.y)/unit;
             vec3 col=mix(bgTop,bgBottom,clamp(fc.y/res.y,0.,1.));
             float g=clamp(1.-length(fc-vec2(res.x*.66,res.y*.5))/(res.x*.55),0.,1.);col+=glowc*.14*g;
             float f=field(fc);vec2 grad=vec2(field(fc+vec2(1.,0.))-f,field(fc+vec2(0.,1.))-f);
             float k=(f+2.8)/0.35;float level=floor(k+0.5);
             if(level>=0.&&level<=16.){
              float dist=abs(k-level)*0.35/max(length(grad),0.0001);
              bool major=mod(level,4.)<0.5;float w=major?1.7:1.0;
              float line=1.-smoothstep(w*.5-.45,w*.5+.45,dist);float u=level/16.;
              float a=((major?0.46:0.16)+u*0.18)*line;col+=mix(c1,c2,u*(0.4+0.6*u))*a;}
             gl_FragColor=vec4(col,1.);}`;
            const compile=(type,source)=>{
              const shader=gl.createShader(type);if(!shader)return null;
              gl.shaderSource(shader,source);gl.compileShader(shader);
              return gl.getShaderParameter(shader,gl.COMPILE_STATUS)?shader:null;
            };
            const vertex=compile(gl.VERTEX_SHADER,vs),fragment=compile(gl.FRAGMENT_SHADER,fs),program=gl.createProgram();
            if(!vertex||!fragment||!program){cv.hidden=true;return;}
            gl.attachShader(program,vertex);gl.attachShader(program,fragment);gl.linkProgram(program);
            if(!gl.getProgramParameter(program,gl.LINK_STATUS)){cv.hidden=true;return;}
            gl.deleteShader(vertex);gl.deleteShader(fragment);gl.useProgram(program);
            const buffer=gl.createBuffer();gl.bindBuffer(gl.ARRAY_BUFFER,buffer);
            gl.bufferData(gl.ARRAY_BUFFER,new Float32Array([-1,-1,1,-1,-1,1,1,1]),gl.STATIC_DRAW);
            const position=gl.getAttribLocation(program,'p');gl.enableVertexAttribArray(position);gl.vertexAttribPointer(position,2,gl.FLOAT,false,0,0);
            const uniform=name=>gl.getUniformLocation(program,name);
            const hsl=(h,s,l)=>{s/=100;l/=100;const k=n=>(n+h/30)%12,a=s*Math.min(l,1-l),f=n=>l-a*Math.max(-1,Math.min(k(n)-3,9-k(n),1));return[f(0),f(8),f(4)]};
            const [base,a,b]=cv.dataset.hues.split(',').map(Number);
            gl.uniform3fv(uniform('c1'),hsl(a,80,68));gl.uniform3fv(uniform('c2'),hsl(b,80,68));
            gl.uniform3fv(uniform('glowc'),hsl(a,80,50));
            gl.uniform3fv(uniform('bgTop'),hsl(base,40,8));gl.uniform3fv(uniform('bgBottom'),hsl(base,38,5));
            const resolution=uniform('res'),pixelsPerUnit=uniform('unit'),time=uniform('t');
            const reduced=matchMedia('(prefers-reduced-motion: reduce)'), start=performance.now();
            let frame=0,lost=false;
            const draw=now=>{
              gl.uniform1f(time,reduced.matches?40:40+(now-start)/1000*.96);
              gl.drawArrays(gl.TRIANGLE_STRIP,0,4);
              if(!reduced.matches)frame=requestAnimationFrame(draw);
            };
            const resize=()=>{
              if(lost)return;
              cancelAnimationFrame(frame);
              const r=cv.getBoundingClientRect(),dpr=devicePixelRatio||1;
              cv.width=Math.max(1,Math.round(r.width*dpr));cv.height=Math.max(1,Math.round(r.height*dpr));
              const unit=cv.width/960;
              gl.viewport(0,0,cv.width,cv.height);gl.uniform2f(resolution,960,cv.height/unit);gl.uniform1f(pixelsPerUnit,unit);
              draw(performance.now());
            };
            cv.addEventListener('webglcontextlost',()=>{lost=true;cancelAnimationFrame(frame);cv.hidden=true;});
            addEventListener('resize',resize);reduced.addEventListener('change',resize);resize();
          })();
          const form=document.querySelector('form'); if(!form)return;
          const button=form.querySelector('button'), warning=document.getElementById('rejected'), input=form.elements.key;
          const label=button.querySelector('span');
          const enable=()=>{button.disabled=input.value.trim().length===0;};
          input.addEventListener('input',enable);enable();
          function show(id){input.value='';document.getElementById('entry').hidden=true;document.getElementById(id).hidden=false;document.getElementById(id).focus();}
          form.addEventListener('submit',async e=>{
            e.preventDefault();if(button.disabled)return;
            button.disabled=true;input.readOnly=true;label.textContent=button.dataset.sending;warning.hidden=true;
            try {
              const result=await fetch(location.pathname,{method:'POST',headers:{Accept:'application/json'},body:new URLSearchParams(new FormData(form)),cache:'no-store',redirect:'error'});
              if(result.ok)show('saved');else if(result.status===400)warning.hidden=false;else show('closed');
            } catch (_) {show('closed');}
            finally {input.readOnly=false;enable();label.textContent=button.dataset.send;}
          });
        })();
        """

    static let cspSource = "'sha256-" + Data(SHA256.hash(data: Data(source.utf8))).base64EncodedString() + "'"
}
