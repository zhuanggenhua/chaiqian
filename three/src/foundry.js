import * as T from 'three'
import {GLTFLoader} from 'three/addons/loaders/GLTFLoader.js'
import frameURL from '../forge/ZH-01.glb.gz?url&inline'
import surfaceURL from './steel-wear.webp?url&inline'

// The Blender model is a posed service assembly. Geometry is exported
// joint-local. Only the simulation supplies the deployed joint transforms.
const oxide = {
  Porcelain:0xb0402c,Clay:0x7c3329,Cinder:0xe6a75a,
  Chalk:0xddd7c6,Signal:0xe99837,Lamp:0xff4d22,Pilot:0xffad55,
}
const naval = {Porcelain:0x587996,Clay:0x81959e,Cinder:0xeab45e,Lamp:0x65cfff}
const recon = {Porcelain:0x57726b,Clay:0x869282,Cinder:0xd5b268,Lamp:0x61ffc1}

function assemble(node,byLamp,paint) {
  const parts=[]
  let count=0,length=0
  node.traverse(o=>{
    if(!o.isMesh)return
    const shade=o.material.name.replace(/^ZH_/,'')
    if(['Pilot','Lamp'].includes(shade)!==byLamp)return
    const {geometry:g,material:m}=o
    const type=m.metalness>.8?1:['Coal','Gasket'].includes(shade)?0:.5
    const color=paint[shade]?new T.Color(paint[shade]):m.color
    parts.push({g,color,type})
    count+=g.attributes.position.count
    length+=g.index.count
  })
  if(!count)return
  const geo=new T.BufferGeometry()
  const pos=new Float32Array(count*3),norm=new Float32Array(count*3),uv=new Float32Array(count*2)
  const rgb=new Float32Array(count*3),finish=new Float32Array(count*3)
  const index=count>65535?new Uint32Array(length):new Uint16Array(length)
  let base=0,at=0
  for(const {g,color,type} of parts){
    const {position:p,normal:n,uv:u,uv1:wear}=g.attributes
    if(!wear)throw Error('缺少装甲表面数据 '+node.name)
    for(let i=0;i<p.count;i++){
      const j=base+i,k=j*3
      pos[k]=p.getX(i)/2.8;pos[k+1]=p.getY(i)/2.8;pos[k+2]=p.getZ(i)/2.8
      norm[k]=n.getX(i);norm[k+1]=n.getY(i);norm[k+2]=n.getZ(i)
      uv[j*2]=u.getX(i);uv[j*2+1]=u.getY(i)
      const ambient=wear.getX(i)
      rgb[k]=color.r*ambient;rgb[k+1]=color.g*ambient;rgb[k+2]=color.b*ambient
      finish[k]=type;finish[k+1]=.075*(1-wear.getY(i));finish[k+2]=ambient
    }
    for(let i=0;i<g.index.count;i++)index[at++]=g.index.getX(i)+base
    base+=p.count
  }
  for(const [name,data] of Object.entries({position:pos,normal:norm,color:rgb,finish,uv})){
    geo.setAttribute(name,new T.BufferAttribute(data,name==='uv'?2:3))
  }
  geo.setIndex(new T.BufferAttribute(index,1))
  geo.computeBoundingSphere()
  geo.computeBoundingBox()
  geo.name=node.name
  return geo
}

export async function openFoundry(){
  const [res,map]=await Promise.all([fetch(frameURL),new T.TextureLoader().loadAsync(surfaceURL)])
  if(!res.ok)throw Error('机体资源读取失败 '+res.status)
  const bytes=await new Response(res.body.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer()
  const {scene}=await new GLTFLoader().parseAsync(bytes,'')
  const nodes=new Map(scene.children.map(n=>[n.userData.joint,n]))
  if(nodes.size!==19)throw Error('机体装配节点缺失')
  map.wrapS=map.wrapT=T.RepeatWrapping
  map.anisotropy=4
  map.flipY=false
  map.needsUpdate=true
  const cache=new Map()
  function attach(parent,id,materials,enemy=false,name=parent.name){
    const node=nodes.get(id)
    if(!node)throw Error('未找到机体节点 '+id)
    for(const type of ['metal','lamp']){
      const key=id+type+enemy
      if(!cache.has(key))cache.set(key,assemble(node,type==='lamp',enemy?oxide:{}))
      const geo=cache.get(key)
      if(!geo)continue
      const o=new T.Mesh(geo,materials[type])
      o.castShadow=o.receiveShadow=type==='metal'
      o.name=name+'/'+type
      o.userData.casting=id
      parent.add(o)
    }
  }
  function livery(root,frame){
    const paint=frame==='light'?recon:frame==='medium'?naval:null
    root.traverse(o=>{
      const id=o.userData.casting
      if(!id)return
      const lamp=!!o.material.isMeshBasicMaterial
      const key=id+(lamp?'lamp':'metal')
      if(!paint){o.geometry=cache.get(key+false);return}
      if(!cache.has(key+frame))cache.set(key+frame,assemble(nodes.get(id),lamp,paint))
      o.geometry=cache.get(key+frame)
    })
  }
  return {map,attach,livery}
}
