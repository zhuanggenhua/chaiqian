import {castSurface} from './weathering.js'
import {serviceProgram} from './service-finish.js'
import {MathUtils,Vector3,Vector4} from 'three'

// Fade only street blocks between the chase rig and its subject. The
// projectile, the structural solver and the shadow map retain the full city.
export function makeSight(source,buildings) {
  const plane=new Vector4(0,0,0,-1), materials=[]
  const back=new Vector3(), tmp=new Vector3(), origin=new Vector3()
  let active=false
  function bind(b,index){
    // Reuse the same material variants on each reset. The per-block value
    // keeps street walls at the edge of the image from being sliced open.
    if(!materials[index]){
      const fade={value:0}
      const list=source.map((original,index)=>{
        const material=original.clone()
        const glass=index>=2&&index<=5
        const finish=index===0||index===6||glass
        const panel=material.userData.serviceKind
        material.customProgramCacheKey=()=>panel!==undefined?'service'+panel:glass?'windows':finish?'stone':'trim'
        material.onBeforeCompile=shader=>{
          if(panel!==undefined)serviceProgram(shader,panel)
          else if(finish)castSurface(shader,glass)
          shader.uniforms.hullPlane={value:plane}
          shader.uniforms.occlusion=fade
          shader.fragmentShader='uniform vec4 hullPlane; uniform float occlusion;\n'+shader.fragmentShader.replace(
            '#include <clipping_planes_fragment>',`
            #include <clipping_planes_fragment>
            float nearSide=dot(hullPlane,vec4(-vViewPosition,1.));
            if(occlusion>0.&&nearSide>0.){
              float grain=fract(52.982*fract(dot(gl_FragCoord.xy,vec2(.06711056,.00583715))));
              if(occlusion*smoothstep(.0,2.4,nearSide)>grain)discard;
            }`).replace('#include <emissivemap_fragment>',`
            #include <emissivemap_fragment>
            #if defined(USE_EMISSIVEMAP) && defined(USE_COLOR)
              // The window's own instance loses power with its floor.
              totalEmissiveRadiance *= smoothstep(.12,.92,vColor.r);
              roughnessFactor=max(roughnessFactor,.57*(1.-smoothstep(.12,.68,vColor.r)));
            #endif`)
        }
        return material
      })
      materials[index]={fade,list}
    }
    const {fade,list}=materials[index]
    b.occlusion=fade
    for(const mesh of b.group.children)mesh.material=list[source.indexOf(mesh.material)]
  }
  function update(camera,position,enabled){
    active=enabled
    if(!active){plane.set(0,0,0,-1);return}
    origin.copy(position)
    back.subVectors(camera.position,position).setY(0)
    const offset=back.length()
    back.normalize()
    tmp.copy(back).transformDirection(camera.matrixWorldInverse)
    plane.set(tmp.x,tmp.y,tmp.z,offset)
    for(const b of buildings){
      const x=b.x-position.x,z=b.z-position.z
      const span=2*(Math.abs(back.z)*b.cells[0].dx+Math.abs(back.x)*b.cells[0].dz)
      const gap=Math.abs(x*back.z-z*back.x)-span
      const depth=x*back.x+z*back.z
      const reach=2*(Math.abs(back.x)*b.cells[0].dx+Math.abs(back.z)*b.cells[0].dz)
      const below=position.y+(camera.position.y-position.y)*Math.max(0,(depth-reach)/offset)-b.bounds.max.y
      b.occlusion.value=(1-MathUtils.smoothstep(gap,7,10))*(1-MathUtils.smoothstep(below,-1,2))
    }
  }
  function hidden(hit){
    return active&&!!hit.p?.cell&&hit.p.cell.b.occlusion.value>.5&&tmp.subVectors(hit.point,origin).dot(back)>1.2
  }
  return {bind,update,hidden}
}
