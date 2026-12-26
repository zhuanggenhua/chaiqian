import * as T from 'three'
import {unzlibSync} from 'three/addons/libs/fflate.module.js'
import treesURL from '../gz-lab/avenue/street-trees.bin?url&inline'
import fleetURL from '../gz-lab/avenue/Traffic.bin?url&inline'
import wood from '../gz-lab/avenue/Bark.png?inline'
import woodNormal from '../gz-lab/avenue/Bark_N.png?inline'
import leaves from '../gz-lab/avenue/Leaf.png?inline'
import leavesNormal from '../gz-lab/avenue/Leaf_N.png?inline'

const V=T.Vector3,M=T.Matrix4
function read(uri,signature,compressed=false){
  const raw=atob(uri.slice(uri.indexOf(',')+1))
  let bytes=Uint8Array.from(raw,ch=>ch.charCodeAt(0))
  if(compressed)bytes=unzlibSync(bytes)
  const v=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength)
  let i=4
  if(new TextDecoder().decode(bytes.subarray(0,4))!==signature)throw Error('南街模型版本不匹配 '+signature)
  return {u32:()=>v.getUint32((i+=4)-4,true),u16:()=>v.getUint16((i+=2)-2,true),
    s16:()=>v.getInt16((i+=2)-2,true),u8:()=>v.getUint8(i++),s8:()=>v.getInt8(i++),
    f:()=>v.getFloat32((i+=4)-4,true),end(){if(i!==bytes.length)throw Error('南街模型未完整读取')}}
}
function treeGeometry(){
  const r=read(treesURL,'GZT1',true)
  const result=Array.from({length:6},()=>Array.from({length:3},()=>{
    const n=r.u32(),bark=r.u32(),leaf=r.u32()
    const g=new T.BufferGeometry()
    const p=[],uv=[],normal=[],color=[]
    for(let i=0;i<n;i++){
      p.push(r.s16()*.001,r.s16()*.001,r.s16()*.001)
      normal.push(r.s8()/127,r.s8()/127,r.s8()/127)
      uv.push(r.u16()/65535,r.u16()/65535)
      color.push(r.u8()/255,r.u8()/255,r.u8()/255)
    }
    for(const [name,data] of Object.entries({position:p,normal,uv,color}))
      g.setAttribute(name,new T.Float32BufferAttribute(data,name==='uv'?2:3))
    g.setIndex(Array.from({length:bark+leaf},r.u16))
    g.addGroup(0,bark,0)
    if(leaf)g.addGroup(bark,leaf,1)
    g.computeBoundingBox()
    return g
  }))
  r.end()
  return result
}
function cars(){
  const r=read(fleetURL,'CAB1')
  const result=Array.from({length:3},()=>{
    const position=[],normal=[],color=[],coat=[],paint=[]
    for(let section=0;section<2;section++){
      const n=r.u32()
      for(let j=0;j<n;j++){
        const c=[r.f(),r.f(),r.f()],rm=[r.f(),r.f()],body=r.u8()
        const nx=r.f(),nz=r.f(),ny=r.f()
        for(let k=0;k<3;k++){
          const x=r.f(),z=r.f(),y=r.f()
          position.push(x*.01,y*.01,z*.01)
          if(body)paint.push(color.length/3)
          normal.push(nx,ny,nz);color.push(...c);coat.push(...rm)
        }
      }
    }
    const g=new T.BufferGeometry()
    for(const [name,data] of Object.entries({position,normal,color,coat}))
      g.setAttribute(name,new T.Float32BufferAttribute(data,name==='coat'?2:3))
    return {geometry:g,paint}
  })
  r.end()
  return result
}
const paints=[[8,94,64],[182,191,198],[158,148,121],[8,12,17],[15,34,58],[143,19,13],[108,116,123]]
export function streetModels(scene){
  const group=new T.Group()
  group.name='南街车辆与行道设施'
  scene.add(group)
  const loader=new T.TextureLoader()
  function treeMat(color,normal,leaf){
    const map=loader.load(color),normalMap=loader.load(normal)
    map.colorSpace=T.SRGBColorSpace
    map.anisotropy=normalMap.anisotropy=4
    map.wrapS=map.wrapT=normalMap.wrapS=normalMap.wrapT=T.RepeatWrapping
    return new T.MeshStandardMaterial({vertexColors:true,map,normalMap,normalScale:new T.Vector2(.62,-.62),
      roughness:leaf?.66:.86,side:leaf?T.DoubleSide:T.FrontSide,alphaTest:leaf?.32:0})
  }
  const treeMaterials=[treeMat(wood,woodNormal,false),treeMat(leaves,leavesNormal,true)]
  const batches=[]
  function add(mesh){
    mesh.castShadow=mesh.receiveShadow=true
    mesh.matrixAutoUpdate=false
    group.add(mesh)
  }
  function pool(g,m,count){
    const mesh=new T.InstancedMesh(g,m,count)
    mesh.count=0
    mesh.instanceMatrix.setUsage(T.DynamicDrawUsage)
    mesh.frustumCulled=false
    batches.push(mesh)
    add(mesh)
    const temp=new M()
    return (offset=new M())=>{
      if(mesh.count>=count)throw Error('行道物件超出实例容量')
      const index=mesh.count++
      return transform=>mesh.setMatrixAt(index,temp.multiplyMatrices(transform,offset))
    }
  }
  const forest=treeGeometry().map(row=>row.map(g=>({batch:pool(g,treeMaterials,18),g,y:g.boundingBox.max.y})))
  const a=new V(),b=new V(),c=new V(),hit=new V(),treeRay=new T.Ray()
  function woodDistance(g){
    if(!treeRay.intersectsBox(g.boundingBox))return Infinity
    // The FBX's first material group contains the bark mesh. Leaves use
    // separate alpha-tested cards and do not turn the crown into a box.
    const p=g.attributes.position,indices=g.index.array,end=g.groups[0].count
    let best=Infinity
    for(let i=0;i<end;i+=3){
      a.fromBufferAttribute(p,indices[i])
      b.fromBufferAttribute(p,indices[i+1])
      c.fromBufferAttribute(p,indices[i+2])
      if(treeRay.intersectTriangle(a,b,c,false,hit))
        best=Math.min(best,treeRay.origin.distanceToSquared(hit))
    }
    return best
  }
  function tree(id,scale){
    const model=forest[id],local=new M().makeScale(scale,scale,scale)
    const [set,stem,crown]=model.map(m=>m.batch(local))
    const woodTrace=shaft=>(ray,half)=>{
      treeRay.copy(ray)
      treeRay.origin.y+=half
      treeRay.origin.multiplyScalar(1/scale)
      const d2=shaft?Math.min(woodDistance(model[1].g),woodDistance(model[2].g)):woodDistance(model[0].g)
      return Math.sqrt(d2)*scale
    }
    return {height:model[2].y*scale,root:{set,woodTrace:woodTrace(false)},
      shaft:{set(m){stem(m);crown(m)},woodTrace:woodTrace(true)}}
  }
  const fleet=cars()
  const enamel=new T.MeshStandardMaterial({vertexColors:true})
  enamel.onBeforeCompile=s=>{
    s.vertexShader='attribute vec2 coat; varying vec2 vCoat;\n'+s.vertexShader.replace(
      '#include <begin_vertex>','#include <begin_vertex>\nvCoat=coat;')
    s.fragmentShader='varying vec2 vCoat;\n'+s.fragmentShader.replace(
      '#include <metalnessmap_fragment>','#include <metalnessmap_fragment>\nmetalnessFactor=vCoat.y;roughnessFactor=vCoat.x;')
  }
  function car(id,paint){
    const base=fleet[id],g=base.geometry.clone()
    const {position:p,color:c,normal:n}=g.attributes
    for(const i of base.paint)c.setXYZ(i,...paints[paint].map(v=>v/255))
    const original=c.array.slice(),mesh=new T.Mesh(g,enamel)
    add(mesh)
    return {
      set(m){mesh.matrix.copy(m);mesh.matrixWorldNeedsUpdate=true},
      reset(){
        p.copyArray(base.geometry.attributes.position.array)
        n.copyArray(base.geometry.attributes.normal.array)
        c.copyArray(original)
        p.needsUpdate=n.needsUpdate=c.needsUpdate=true
      },
      dent(at,level){
        for(let i=0;i<p.count;i++){
          const x=p.getX(i),y=p.getY(i),z=p.getZ(i)
          const w=level===2?.87:.49*Math.max(0,1-Math.hypot(x-at.x,z-at.z)*.16)
          const wrinkle=Math.sin(x*6.9+z*4.1),bend=Math.max(0,y-.57)*w
          p.setXYZ(i,x+bend*.071,y-bend*(.87+.11*wrinkle),z+bend*.08*wrinkle)
          const factor=1.-w*(.69+.24*wrinkle)
          c.setXYZ(i,c.getX(i)*factor,c.getY(i)*factor,c.getZ(i)*factor)
        }
        g.computeVertexNormals()
        p.needsUpdate=c.needsUpdate=true
      }
    }
  }
  const box=new T.BoxGeometry(),pipe=new T.CylinderGeometry(.5,.5,1,12)
  const steel=new T.MeshStandardMaterial({color:0x889199,metalness:.64,roughness:.36})
  const black=new T.MeshStandardMaterial({color:0x343d43,metalness:.49,roughness:.45})
  const shaft=pool(pipe,steel,80),joint=pool(pipe,black,96),housing=pool(box,black,72)
  const sign=pool(box,new T.MeshStandardMaterial({color:0x075c59,roughness:.44}),16)
  const face=pool(box,new T.MeshStandardMaterial({color:0xd4d7d1,roughness:.38}),96)
  const red=pool(box,new T.MeshStandardMaterial({color:0x920902,emissive:0xff2911,emissiveIntensity:1.2}),16)
  function lamp(x,z){
    const side=-Math.sign(z)
    const part=(pool,d,y,w,h,l,r=0,u=0)=>pool(new M().makeRotationX(side*r)
      .scale(new V(w,h,l)).setPosition(u,y,d*side))
    const base=[part(joint,0,.065,.61,.13,.61),part(joint,0,.29,.36,.46,.36)]
    const arms=[part(shaft,0,5.24,.165,9.5,.165),part(joint,0,.85,.29,.72,.29),
      part(joint,0,9.89,.24,.48,.24),part(shaft,.91,9.91,.11,1.91,.11,1.41),
      part(shaft,.53,9.50,.075,1.35,.075,.91),part(housing,2.13,10.08,.53,.20,1.29),
      part(face,2.14,9.97,.45,.06,1.11)]
    const crossing=x<-28?-64:x<33?8:58
    if(Math.abs(x-crossing)<12){
      const direction=Math.sign(crossing-x)
      arms.push(part(face,.14,4.11,2.25,.72,.10),part(sign,.19,4.11,2.19,.66,.04),
        part(face,.23,4.11,1.44,.09,.05,0,-.06*direction),
        part(housing,1.49,7.08,.15,.15,3.04),part(housing,2.81,6.26,.35,1.52,.56),
        part(red,2.81,6.74,.08,.35,.35,0,.2*side))
      for(const s of [-1,1])arms.push(face(new M().makeRotationZ(-s*direction*.54)
        .scale(new V(.4,.09,.05)).setPosition(.53*direction,4.11+s*.10,.23*side)))
    }
    return {height:10.2,root:{set(m){for(const p of base)p(m)}},shaft:{set(m){for(const p of arms)p(m)}}}
  }
  return {tree,car,lamp,flush(){for(const mesh of batches)mesh.instanceMatrix.needsUpdate=true}}
}
