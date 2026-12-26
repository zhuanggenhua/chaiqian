import * as T from 'three'
import {EffectComposer} from 'three/addons/postprocessing/EffectComposer.js'
import {RenderPass} from 'three/addons/postprocessing/RenderPass.js'
import {ShaderPass} from 'three/addons/postprocessing/ShaderPass.js'
import {UnrealBloomPass} from 'three/addons/postprocessing/UnrealBloomPass.js'
import {OutputPass} from 'three/addons/postprocessing/OutputPass.js'
import {FXAAShader} from 'three/addons/shaders/FXAAShader.js'
import {ExposurePass} from './exposure.js'
import {avenue} from './avenue-light.js'

export function makeFilm(renderer,scene,camera,cabin){
  const composer=new EffectComposer(renderer)
  for(const buf of [composer.renderTarget1,composer.renderTarget2]){
    buf.depthTexture=new T.DepthTexture(buf.width,buf.height)
  }
  const bloom=new UnrealBloomPass(new T.Vector2(innerWidth,innerHeight),.49,.58,.91)
  const grade=new ShaderPass({
    uniforms:{
      tDiffuse:{value:null},tDepth:{value:null},exposureEV:{value:null},time:{value:0},storm:{value:1},
      clip:{value:new T.Vector2(camera.near,camera.far)},
      invSize:{value:new T.Vector2()},toView:{value:null},toClip:{value:null},world:{value:null},
      previousVP:{value:new T.Matrix4()},shutter:{value:0},
    },
    vertexShader:`varying vec2 uv0;
    void main(){uv0=uv;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}`,
    fragmentShader:`varying vec2 uv0;
    uniform sampler2D tDiffuse,tDepth,exposureEV;
    uniform vec2 invSize,clip;
    uniform mat4 world,toView,toClip,previousVP;
    uniform float time,storm,shutter;
    float noise(vec2 st){return fract(52.982*fract(dot(st,vec2(.06711056,.00583715))));}
    float streaks(vec2 uv, float size, float speed){
      uv.x-=uv.y*.21;
      vec2 s=uv*vec2(320.,14.)*size;
      float col=floor(s.x);
      s.y+=speed*time+noise(vec2(col,2.))*44.;
      float seed=noise(floor(s));
      float x=abs(fract(s.x)-.5);
      float tail=smoothstep(.1,.76,fract(s.y))*(1.-smoothstep(.76,.94,fract(s.y)));
      return smoothstep(.949,.999,seed)*(1.-smoothstep(.0,max(.087,.45*fwidth(s.x)),x))*tail;
    }
    float meters(vec2 uv){
      float z=textureLod(tDepth,uv,0.).r;
      return clip.x*clip.y/(clip.y-z*(clip.y-clip.x));
    }
    vec3 unprojectView(vec2 uv,float d){
      return (toView*vec4(uv*2.-1.,1.,1.)).xyz*d;
    }
    // Reproject a static world point into the preceding camera. Reject
    // depth discontinuities, so nearby armour never smears across the sky.
    vec3 cameraBlur(vec3 rgb,vec2 uv,vec3 pos){
      if(shutter<=0.)return rgb;
      vec4 old=previousVP*world*vec4(pos,1.);
      if(old.w<=clip.x)return rgb;
      vec2 delta=(.5+.5*old.xy/old.w-uv)*shutter;
      float pixels=length(delta/invSize);
      if(pixels<.7)return rgb;
      delta*=min(1.,4.5/pixels);
      vec3 sum=rgb;
      float weight=1.;
      for(int i=1;i<5;i++){
        vec2 q=uv+delta*(float(i)*.25);
        float separation=abs(meters(q)+pos.z)/max(1.,-pos.z);
        float keep=(1.-smoothstep(.008,.045,separation))*(1.-.14*float(i));
        sum+=textureLod(tDiffuse,q,0.).rgb*keep;
        weight+=keep;
      }
      return sum/weight;
    }
    // Reconstruct a short-range occlusion term from the same depth surface
    // as the lit scene. Reject silhouettes on the far side of a depth jump.
    float cavity(vec3 pos,vec2 uv,vec3 normal){
      float blocked=0.;
      float scale=clamp(3.2*toClip[1][1]/(-pos.z*2.*invSize.y),3.,27.);
      bool day=storm<-.5;
      if(day)scale=clamp(2.25*toClip[1][1]/(-pos.z*2.*invSize.y),3.,26.);
      vec2 dir=vec2(.91,.41);
      mat2 spin=mat2(-.7374,.6755,-.6755,-.7374);
      for(int i=0;i<12;i++){
        float r=(float(i)+.5)/12.;
        vec2 q=uv+dir*invSize*(1.4+scale*r*r);
        vec3 delta=unprojectView(q,meters(q))-pos;
        float len=length(delta);
        float occluder=max(0.,dot(delta,normal)/max(len,.0001)-.13);
        blocked+=occluder*(1.-smoothstep(.61,day?3.6:8.1,len));
        dir=spin*dir;
      }
      return day?clamp(1.-blocked*.185,.47,1.):clamp(1.-blocked*.155,.49,1.);
    }
    // Reflect only the surveyed road and river surfaces. Reject rays
    // behind the camera, near silhouettes and the far side of the bank.
    vec3 wetSurface(vec3 rgb,vec3 pos,vec3 wp,vec3 normal){
      vec3 up=vec3(world[0].y,world[1].y,world[2].y);
      bool river=abs(wp.y+9.2)<.18;
      bool road=abs(wp.y-.055)<.14 && abs(wp.x)<94. && abs(wp.z)<95.;
      if((!road&&!river)||dot(normal,up)<.91)return rgb;
      vec3 line=normalize(pos);
      float wave=sin(8.3*wp.x+sin(3.*wp.z))*.002+sin(44.*wp.z+6.*wp.x)*.003;
      if(river)wave+=.007*sin(wp.x*2.1+wp.z*6.4+time*2.3);
      vec3 dir=reflect(line,normalize(up+vec3(wave,0.,wave)));
      float last=.23;
      for(int j=0;j<20;j++){
        float stepTo=(1.1+.37*float(j)+.32*float(j*j))*(river?3.1:1.);
        vec3 ray=pos+dir*stepTo;
        vec4 p=toClip*vec4(ray,1.);
        if(p.w<=clip.x)break;
        vec2 uv=.5+.5*p.xy/p.w;
        if(any(lessThan(uv,vec2(.002)))||any(greaterThan(uv,vec2(.998))))break;
        float surface=meters(uv);
        if(-ray.z>surface+.035){
          float hi=stepTo,lo=last;
          for(int k=0;k<4;k++){
            float mid=(lo+hi)*.5;
            vec3 sampleAt=pos+dir*mid;
            p=toClip*vec4(sampleAt,1.);
            uv=.5+.5*p.xy/p.w;
            if(-sampleAt.z>meters(uv))hi=mid;else lo=mid;
          }
          if(abs(pos.z+dir.z*hi+meters(uv))>(river?5.1:1.65))break;
          vec3 bounce=textureLod(tDiffuse,uv,0.).rgb*.5;
          vec2 spread=invSize*vec2(1.2,1.7+hi*.16);
          bounce+=.25*(textureLod(tDiffuse,uv+spread,0.).rgb+textureLod(tDiffuse,uv-spread,0.).rgb);
          float edge=smoothstep(0.,.1,min(min(uv.x,uv.y),min(1.-uv.x,1.-uv.y)));
          float fresnel=.20+.51*pow(1.-clamp(-dot(up,line),0.,1.),2.);
          float film=.79+.16*sin(.98*wp.x+sin(1.62*wp.z))+.05*sin(wp.z*44.);
          float fade=1.-smoothstep(50.,126.,hi/(river?3.1:1.));
          return mix(rgb,min(bounce,vec3(3.8)),film*edge*fresnel*fade);
        }
        last=stepTo;
      }
      return rgb;
    }
    void main(){
      vec2 uv=uv0;
      vec3 rgb=texture2D(tDiffuse,uv).rgb;
      float depth=meters(uv);
      vec3 pos=unprojectView(uv,depth);
      vec3 normal=normalize(cross(dFdx(pos),dFdy(pos)));
      rgb=cameraBlur(rgb,uv,pos);
      if(depth<620.){
        vec3 wp=(world*vec4(pos,1.)).xyz;
        if(depth<352.)rgb*=mix(cavity(pos,uv,normal),1.,smoothstep(182.,352.,depth));
        if(storm>.5)rgb=wetSurface(rgb,pos,wp,normal);
      }
      if(storm<-.5){
        // Daylight materials and sky are linear HDR. Neither the night
        // colour split nor the hot rain highlights belong in this pass.
        rgb*=exp2(texture2D(exposureEV,vec2(.5)).r);
        gl_FragColor=vec4(max(rgb,vec3(0.)),1.);
        return;
      }
      // Rain scatters the ground lights most strongly in the street canyons.
      // Integrate across horizontal range so an overhead view stays legible.
      if(storm>.5&&depth<610.){
        vec3 wdir=mat3(world)*pos;
        float h=max(0.,world[3].y+wdir.y);
        float range=length(wdir.xz);
        float veil=smoothstep(51.,262.,range)*(1.-smoothstep(220.,600.,range));
        float air=veil*(.12+.25*exp(-h*.029));
        vec3 transmittance=exp(-air*vec3(1.13,1.,.88));
        vec3 scatter=mix(vec3(.155,.18,.20),vec3(.074,.107,.154),smoothstep(0.,60.,h));
        rgb=rgb*transmittance+scatter*(1.-transmittance);
      }
      rgb*=exp2(texture2D(exposureEV,vec2(.5)).r);
      float L=dot(rgb,vec3(.2126,.7152,.0722));
      vec3 cold=vec3(.94,.99,1.035), hot=vec3(1.061,1.021,.945);
      rgb*=mix(cold,hot,smoothstep(.005,.65,L));
      rgb=mix(vec3(L),rgb,.69+.22*smoothstep(.16,1.3,L));
      // Retain the hot specular edge, deepen only the low end of the curve.
      rgb*=mix(vec3(.82,.87,.91),vec3(1.09,1.06,1.02),smoothstep(.016,.32,L));
      vec2 p=uv-.5;
      rgb*=1.-.42*dot(p,p);
      float rain=streaks(uv,1.62,13.)*.06+streaks(uv,.74,10.)*.055;
      rgb+=vec3(.6,.8,1.)*storm*rain*smoothstep(2.,16.,depth)*(.27+min(L*2.,.82));
      rgb+=(noise(gl_FragCoord.xy+fract(time)*54.)-.5)*.0045;
      gl_FragColor=vec4(max(rgb,vec3(0.)),1.);
    }`
  })
  // The composer targets have only level 0. Avoid implicit derivatives inside
  // r180's data-dependent edge search on ANGLE/D3D, keeping all FXAA samples.
  const aa=new ShaderPass({...FXAAShader,fragmentShader:FXAAShader.fragmentShader
    .replace('texture( tex2D, uv )','textureLod( tex2D, uv, 0.0 )')
    .replace(/if \( ShouldSkipPixel\( luminance \) \) \{\s+return Sample\( tex2D, uv \);\s+\}/,
      'if ( !ShouldSkipPixel( luminance ) ) {')
    .replace(/return Sample\( tex2D, uv \);\s+}\s+void main/, '} return Sample( tex2D, uv ); } void main')})
  // ShaderPass clones uniform values. Rebind the live camera matrices after
  // construction, otherwise wet-surface and fog tests run in view space.
  grade.uniforms.toView.value=camera.projectionMatrixInverse
  grade.uniforms.toClip.value=camera.projectionMatrix
  grade.uniforms.world.value=camera.matrixWorld
  const exposure=new ExposurePass(grade.uniforms.exposureEV)
  const interior=new RenderPass(cabin.scene,cabin.camera)
  interior.clear=false
  interior.clearDepth=true
  for(const pass of [new RenderPass(scene,camera),exposure,bloom,grade,interior,new OutputPass(),aa])composer.addPass(pass)
  function resize(){
    const ratio=renderer.getPixelRatio()
    composer.setPixelRatio(ratio)
    composer.setSize(innerWidth,innerHeight)
    aa.uniforms.resolution.value.set(1/(innerWidth*ratio),1/(innerHeight*ratio))
    grade.uniforms.invSize.value.copy(aa.uniforms.resolution.value)
    cut()
  }
  // The smoke batch is transparent and runs after solid geometry. Blit
  // depth to the idle composer target only when the batch actually draws.
  function copyDepth(){
    const src=composer.readBuffer,dst=composer.writeBuffer
    renderer.initRenderTarget(dst)
    renderer.copyTextureToTexture(src.depthTexture,dst.depthTexture)
    renderer.setRenderTarget(src)
    return dst.depthTexture
  }
  const reduceMotion=matchMedia('(prefers-reduced-motion: reduce)')
  let lastMode,lastCabin,lastFOV
  function cut(){lastMode=undefined}
  function render(dt,mode){
    interior.enabled=cabin.visible
    const switching=dt===0 || mode!==lastMode || lastCabin!==cabin.visible
    exposure.reset=switching
    const blur=!switching&&!reduceMotion.matches&&Math.abs(lastFOV-camera.fov)<.4
    const day=avenue&&mode!=='drill'
    grade.uniforms.shutter.value=blur?(day?Math.min(.22,.0035/dt):Math.min(.42,.006/dt)):0
    exposure.adapt.uniforms.day.value=day
    bloom.strength=day?.17:.49
    bloom.threshold=day?1.55:.91
    lastMode=mode
    lastCabin=cabin.visible
    lastFOV=camera.fov
    grade.uniforms.clip.value.set(camera.near,camera.far)
    grade.uniforms.tDepth.value=composer.readBuffer.depthTexture
    grade.uniforms.time.value+=dt
    grade.uniforms.storm.value=mode==='drill'?0:day?-1:1
    composer.render(dt)
    grade.uniforms.previousVP.value.multiplyMatrices(camera.projectionMatrix,camera.matrixWorldInverse)
  }
  // Compile with the same linear HDR target and actual light sets as the
  // battle. The underground rig changes shadow and point light counts.
  async function prepare(daylight,burrow,prepareCuts){
    const old=renderer.getRenderTarget()
    try{
      renderer.setRenderTarget(composer.readBuffer)
      await renderer.compileAsync(scene,camera)
      await renderer.compileAsync(cabin.scene,cabin.camera)
      await prepareCuts(renderer,camera,scene)
      daylight.visible=false
      burrow.visible=true
      // The plaza, tower and damageable patches remain visible through a
      // drilled aperture. Prepare their programs with the real three shaft
      // lights too, before the first frame of a dive.
      await renderer.compileAsync(scene,camera)
    }finally{
      burrow.visible=false
      daylight.visible=true
      renderer.setRenderTarget(old)
    }
    // Run the actual passes behind the loading screen, including shadow
    // maps, the first environment convolution and the alternating buffers.
    render(0,'pilot')
    render(0,'pilot')
  }
  return {resize,render,prepare,cut,copyDepth}
}
