// The same source mesh IDs, local transforms, material slots and R16 grids as
// /Game/Maps/Canton. Data is inlined, including in the file:// edition.
import * as T from 'three'
import {model,terrain} from './pearl-survey.js'
import site from '../gz-lab/waterfront.json'
import {officeWindows} from './weathering.js'
import {pearlAir} from './pearl-air.js'
import {leafShader,leafEdges} from './pearl-leaves.js'
import {serviceBases} from './service-base.js'
import {avenue} from './avenue-light.js'
import {retainedStreetIndices,vergeCount} from './avenue-survey.js'
import {dryGrass} from './weathering.js'

const {centre:[cx,cz]}=site
export const origin=new T.Vector3(cx,0,cz)
export const structureMeshes=model.meshes.filter(m=>m.damage)
export function geometry(row){
  const {n}=row,xyz=model.read(Int32Array,row.xyz,3*n)
  const positions=new Float32Array(n*3)
  for(let i=0;i<n;i++){
    positions[3*i]=xyz[i]*.001
    positions[3*i+1]=xyz[n+i]*.001
    positions[3*i+2]=xyz[n*2+i]*.001
  }
  const indices=model.read(n<=65535?Uint16Array:Uint32Array,row.faces,3*row.tri)
  const spans=row.damage&&model.read(Uint16Array,row.damage.offset,row.damage.count*2)
  return {positions,indices,spans}
}

const time={value:0}
const finishes=new Map()
function color(rgb){return new T.Color().fromArray(rgb)}
export function finish(id){
  if(finishes.has(id))return finishes.get(id)
  const info=model.materials[id]
  const tint=color(info.rgb||info.base)
  const lit=info.strength??info.radiance
  const material=new T.MeshStandardMaterial({name:id,color:tint,roughness:info.rough,metalness:info.metal,
    emissive:info.emit?color(info.emit):tint,emissiveIntensity:lit||0,
    flatShading:true,side:T.DoubleSide})
  if(info.leaf||id==='Old125'||id==='Old126'){
    material.flatShading=false
    material.onBeforeCompile=leafShader
  }else if(info.river){
    material.emissive.setHex(0x133550)
    material.emissiveIntensity=avenue?.048:.68
    material.customProgramCacheKey=()=>'Pearl water'
    material.onBeforeCompile=shader=>{
      shader.uniforms.pearlTime=time
      shader.vertexShader='varying vec3 riverWorld;\n'+shader.vertexShader.replace('#include <begin_vertex>',`
        #include <begin_vertex>
        riverWorld=(modelMatrix*instanceMatrix*vec4(position,1.)).xyz;`)
      shader.fragmentShader='varying vec3 riverWorld;uniform float pearlTime;\n'+shader.fragmentShader.replace(
        '#include <normal_fragment_maps>',`#include <normal_fragment_maps>
        vec2 p=riverWorld.xz;
        float t=pearlTime;
        float wave=sin(p.x*.32+p.y*1.4+t)+sin(p.x*.72-p.y*3.1+.8*t)*.47+sin(p.y*5.7+p.x*.17-1.2*t)*.24;
        float ripple=1.-smoothstep(.14,1.3,length(fwidth(p)));
        wave*=ripple;
        normal=normalize(normal+mat3(viewMatrix)*vec3(.015*wave,0.,.07*wave));
        diffuseColor.rgb*=.8+.14*wave;
        totalEmissiveRadiance*=.8+.14*wave;`)
    }
  }else if(info.floor>0||[ 'GZ_035','GZ_039','GZ_046' ].includes(id)){
    material.emissive.setHex(0xffe4c9)
    material.emissiveIntensity=avenue?.095:.85
    // Survey buildings are not unit cubes. Project windows by world position
    // using the actual façade normal, while sharing the original room shader.
    const floor=Number(info.floor||3.6).toFixed(3)
    material.customProgramCacheKey=()=>'Pearl glass '+floor
    material.onBeforeCompile=shader=>{
      const vertex=shader.vertexShader
      officeWindows(shader)
      shader.vertexShader='varying vec3 townWorld;varying float townLot;\n'+vertex.replace('#include <begin_vertex>',`
        #include <begin_vertex>
        townWorld=(modelMatrix*instanceMatrix*vec4(position,1.)).xyz;
        townLot=fract(sin(dot(floor(instanceMatrix[3].xz),vec2(.57,7.09)))*783.41);`)
      shader.fragmentShader=shader.fragmentShader.replace('varying vec4 frontage;', 'varying vec3 townWorld;varying float townLot;')
        .replace('vec2 footprint=max(fwidth(frontage.xy)',`
        vec3 facing=inverseTransformDirection(normal,viewMatrix);
        float across=abs(facing.x)>abs(facing.z)?townWorld.z:townWorld.x;
        vec4 frontage=vec4(across/3.45,(townWorld.y+.28)/${floor},townLot,abs(facing.y));
        vec2 footprint=max(fwidth(frontage.xy)`)
        .replace('totalEmissiveRadiance*=mix(litRoom,litBlock,lod);',`
          float groupLight=.3+1.4*office+.5*floorLight;
          float bank=smoothstep(240.,1300.,length(vViewPosition));
          totalEmissiveRadiance*=mix(litRoom,litBlock*groupLight,lod)*(1.+bank*.88);`)
    }
  }
  if(avenue&&!info.river&&!(info.floor>0))material.emissiveIntensity*=.085
  const original=material.onBeforeCompile
  const key=material.customProgramCacheKey()
  material.customProgramCacheKey=()=>'Pearl air '+key
  material.onBeforeCompile=shader=>{original(shader);pearlAir(shader)}
  finishes.set(id,material)
  return material
}

function landscape({spec,grid,tri},mat){
  const [w,h]=spec.size,[x,z]=spec.xy,step=spec.step*.01
  const v=new Float32Array(grid.length*3)
  for(let j=0,i=0;j<h;j++)for(let k=0;k<w;k++,i++){
    v[3*i]=x+(k-(w-1)*.5)*step
    v[3*i+1]=(grid[i]-32768)*spec.z_scale/12800
    v[3*i+2]=z+(j-(h-1)*.5)*step
  }
  const g=new T.BufferGeometry()
  g.setAttribute('position',new T.BufferAttribute(v,3))
  g.setIndex(tri)
  const mesh=new T.Mesh(g,mat)
  mesh.name='Pearl Landscape '+spec.name
  mesh.receiveShadow=true
  return mesh
}

export function installPearl(root,field){
  const city=new T.Group()
  city.name='PearlFinal · 广州塔周边'
  city.position.copy(origin)
  root.add(city)
  const soil=new T.MeshStandardMaterial({name:'PearlGrass',color:0x526048,roughness:.88,flatShading:true})
  soil.onBeforeCompile=avenue?s=>{dryGrass(s);pearlAir(s)}:pearlAir
  for(const tile of terrain)city.add(landscape(tile,soil))
  const blockers=[],matrix=new T.Matrix4(),up=new T.Vector3(0,1,0)
  const near=new T.Box3(new T.Vector3(-160,-20,avenue?179:-140),new T.Vector3(160,120,avenue?454:230))
  for(const row of model.meshes){
    if(row.damage)continue
    let {indices,positions}=geometry(row)
    if(avenue){
      indices=retainedStreetIndices(row,positions,indices)
      if(!indices.length)continue
    }
    if(field&&row.name==='SM_PR_Legacy153')
      indices=serviceBases(root,field,row,positions,indices,origin,finish(row.groups[0][0]))
    const g=new T.BufferGeometry()
    g.setAttribute('position',new T.BufferAttribute(positions,3))
    g.setIndex(new T.BufferAttribute(indices,1))
    const materials=[]
    let start=0
    for(const [id,count] of row.groups){
      g.addGroup(start,Math.min(count*3,indices.length-start),materials.length)
      materials.push(finish(id))
      start+=count*3
    }
    const original=row.instances||[[0,0,0,0,1,1,1]]
    const instances=avenue&&row.name.startsWith('SM_PR_Grove')?
      original.filter(p=>!vergeCount(row.name,p)):original
    if(!instances.length)continue
    if(materials.some(m=>!m.flatShading))g.computeVertexNormals()
    const mesh=new T.InstancedMesh(g,materials,instances.length)
    mesh.name=row.name
    g.computeBoundingBox()
    instances.forEach(([x,y,z,a,sx,sy,sz],i)=>{
      matrix.compose(new T.Vector3(x,z,-y),new T.Quaternion().setFromAxisAngle(up,T.MathUtils.degToRad(a)),
                     new T.Vector3(sx,sz,sy))
      mesh.setMatrixAt(i,matrix)
      if(!/^SM_PR_(Quarter|Podium|CBD|Grove)/.test(row.name))return
      const bounds=g.boundingBox.clone().applyMatrix4(matrix)
      if(near.intersectsBox(bounds)&&bounds.max.y>3)
        blockers.push({bounds:bounds.translate(origin),mesh,i,matrix:matrix.clone(),hidden:false})
    })
    mesh.computeBoundingBox()
    mesh.castShadow=near.intersectsBox(mesh.boundingBox)&&!materials.some(m=>m.name==='P_Water')
    mesh.receiveShadow=mesh.castShadow
    if(/^SM_PR_Legacy12[56]$/.test(row.name))leafEdges(mesh)
    city.add(mesh)
  }
  const ray=new T.Ray(),hit=new T.Vector3(),hidden=new T.Matrix4().makeScale(0,0,0)
  function sight(camera,subject,enabled){
    ray.origin.copy(subject)
    ray.direction.subVectors(camera.position,subject)
    const distance=ray.direction.length()
    ray.direction.normalize()
    for(const b of blockers){
      const hide=!!(enabled&&ray.intersectBox(b.bounds,hit)&&hit.distanceTo(subject)<distance+1)
      if(hide===b.hidden)continue
      b.mesh.setMatrixAt(b.i,hide?hidden:b.matrix)
      b.mesh.instanceMatrix.needsUpdate=true
      b.hidden=hide
    }
  }
  return {sight,update(dt){time.value+=dt}}
}

