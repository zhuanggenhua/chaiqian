import * as T from 'three'
import {bounds} from './plaza-limits.js'
import mineral from './surfaces/mineral.webp?inline'
import strata from './surfaces/strata.webp?inline'
import melt from './magma.glsl?raw'

const {x:[w,e],z:[n,s],lava}=bounds
// CC0 scans already used on the bore walls and service facades. Sample the
// channels as linear masks. Keep the melt lit by the same probes as rock.
function scan(url){
  const image=new T.TextureLoader().load(url)
  image.wrapS=image.wrapT=T.RepeatWrapping
  image.flipY=false
  return image
}
function makeSurface(clock,wakes){
  const crust=scan(mineral),rock=scan(strata)
  const mat=new T.MeshStandardMaterial({side:T.DoubleSide,roughness:.72})
  mat.onBeforeCompile=shader=>{
    Object.assign(shader.uniforms,{crust:{value:crust},wallRock:{value:rock},clock,wakes:{value:wakes}})
    shader.vertexShader='varying vec3 vLava;\n'+shader.vertexShader.replace('#include <begin_vertex>',
      '#include <begin_vertex>\n vLava=(modelMatrix*vec4(position,1.)).xyz;')
    shader.fragmentShader='varying vec3 vLava; uniform sampler2D crust,wallRock; uniform float clock; uniform vec4 wakes[2];\n'+
      shader.fragmentShader.replace('#include <normal_fragment_maps>',melt)
  }
  return mat
}

export function poolGeometry(){
  const pos=[]
  function quad(a,b,c,d){pos.push(...a,...b,...c,...c,...d,...a)}
  quad([w,lava,n],[w,lava,s],[e,lava,s],[e,lava,n])
  const g=new T.BufferGeometry()
  g.setAttribute('position',new T.Float32BufferAttribute(pos,3))
  g.computeVertexNormals()
  return g
}

export function makeMagma(root){
  const clock={value:0},wakes=[new T.Vector4(0,0,0,0),new T.Vector4(0,0,0,0)]
  const mesh=new T.Mesh(poolGeometry(),makeSurface(clock,wakes))
  mesh.name='CantonMagma'
  mesh.receiveShadow=true
  root.add(mesh)
  const lights=wakes.map(()=>{
    const bulb=new T.PointLight(new T.Color(1,.147,.024),0,34,2)
    root.add(bulb)
    return bulb
  })
  function disturb(i,p,count){
    const light=lights[i]
    const area=Math.min(2.5,Math.sqrt(count))
    wakes[i].set(p.x,p.y,p.z,8.15*area)
    light.position.copy(p);light.position.y+=2.35
    light.intensity=460*area
    light.distance=22.1+8.5*area
  }
  return {disturb,update(dt){clock.value+=dt}}
}
