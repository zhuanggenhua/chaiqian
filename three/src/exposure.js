import * as T from 'three'
import {FullScreenQuad,Pass} from 'three/addons/postprocessing/Pass.js'

const vertexShader=`varying vec2 vUv;
  void main(){vUv=uv;gl_Position=vec4(position.xy,0.,1.);}`

// Measure the linear scene before bloom, cockpit and instruments. Keep the
// adapted EV on the GPU. A mode cut resets history rather than exposing a
// tunnel with the previous sky's meter reading.
export class ExposurePass extends Pass {
  constructor(output){
    super()
    this.needsSwap=false
    this.output=output
    this.reset=true
    this.field=new T.WebGLRenderTarget(32,32,{
      type:T.HalfFloatType,depthBuffer:false,generateMipmaps:true,minFilter:T.LinearMipmapLinearFilter
    })
    this.current=new T.WebGLRenderTarget(1,1,{type:T.HalfFloatType,depthBuffer:false})
    this.previous=this.current.clone()
    this.meter=new T.ShaderMaterial({
      name:'Street luminance',vertexShader,depthWrite:false,depthTest:false,
      uniforms:{sceneColor:{value:null}},
      fragmentShader:`varying vec2 vUv;
        uniform sampler2D sceneColor;
        void main(){
          vec2 q=vUv-.5;
          float weight=.16+exp(-9.*dot(q,q));
          float logY=0.;
          for(int k=0;k<4;k++){
            vec2 offset=vec2(k%2,k/2)-.5;
            vec3 rgb=texture2D(sceneColor,vUv+offset/64.).rgb;
            // Caps prevent a hot tracer or black silhouette driving the iris.
            logY+=log2(clamp(dot(rgb,vec3(.2126,.7152,.0722)),.007,1.2));
          }
          gl_FragColor=vec4(.25*logY*weight,weight,0.,1.);
        }`
    })
    this.adapt=new T.ShaderMaterial({
      name:'Iris adaptation',vertexShader,depthWrite:false,depthTest:false,
      uniforms:{field:{value:this.field.texture},prior:{value:null},dt:{value:0},cut:{value:true},day:{value:false}},
      fragmentShader:`uniform sampler2D field,prior;
        uniform bool cut,day;
        uniform float dt;
        void main(){
          vec2 avg=textureLod(field,vec2(.5),5.).rg;
          float target=clamp((log2(.066)-avg.r/max(.01,avg.g))*.44,-.58,.74);
          // Keep the exposure stable as the lens moves from a bright roof
          // to the street. A short blast should not darken the next floor.
          if(day)target=clamp((log2(.172)-avg.r/max(.01,avg.g))*.21,-.21,.23);
          float last=texture2D(prior,vec2(.5)).r;
          float response=1.-exp(-(target<last?3.1:1.5)*dt);
          if(day)response=1.-exp(-(target<last?1.46:1.15)*dt);
          gl_FragColor=vec4(cut?target:mix(last,target,response),0.,0.,1.);
        }`
    })
    this.quad=new FullScreenQuad(this.meter)
  }
  render(renderer,writeBuffer,readBuffer,dt){
    this.meter.uniforms.sceneColor.value=readBuffer.texture
    this.quad.material=this.meter
    renderer.setRenderTarget(this.field)
    this.quad.render(renderer)
    const u=this.adapt.uniforms
    u.prior.value=this.previous.texture
    u.dt.value=dt
    u.cut.value=this.reset
    this.quad.material=this.adapt
    renderer.setRenderTarget(this.current)
    this.quad.render(renderer)
    this.output.value=this.current.texture
    this.reset=false
    const swap=this.previous
    this.previous=this.current
    this.current=swap
  }
  dispose(){
    this.field.dispose()
    this.previous.dispose()
    this.current.dispose()
    this.meter.dispose()
    this.adapt.dispose()
    this.quad.dispose()
  }
}
