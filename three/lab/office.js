import * as T from 'three'
import data from '../src/avenue-lots.json'
import {bindServicePanels, serviceMaterials, serviceProgram, panelColor,cutFinish} from '../src/service-finish.js'
import {blastMembers} from '../src/avenue-structure.js'
import {Volume} from './volume.mjs'
import {relax} from './rim.mjs'

const V=T.Vector3, M=T.Matrix4, unit=new T.BoxGeometry()
const hidden=new M().makeScale(0,0,0)
const materials=serviceMaterials()
for(const [i,m] of materials.entries()){
  m.onBeforeCompile=s=>serviceProgram(s,i)
  m.customProgramCacheKey=()=>'south-office-'+i
}
const patchMaterials=materials.map((m,i)=>{
  const p=m.clone()
  p.vertexColors=true
  p.onBeforeCompile=m.onBeforeCompile
  p.customProgramCacheKey=()=>'south-patch-'+i
  return p
})
patchMaterials.push(new T.MeshStandardMaterial({vertexColors:true,roughness:.94}))
const fineMaterials=[...patchMaterials.slice(0,4),cutFinish(false,true),cutFinish(true,true),
  new T.MeshStandardMaterial({vertexColors:true,flatShading:true,roughness:.23,metalness:.25})]

// Reuse the source slots, room keys, material shader and dimensions. The
// metadata also provides the column and slab links for blastMembers.
export function members(trace){
  const lot=data.lots.find(l=>l.x===trace.lotX)
  const building={levels:lot.floors,base:0,cells:[]}
  const parts=trace.boxes.map((b,id)=>{
    const [x,y,z,w,h,d,kind,cellId]=b
    const c=building.cells[cellId]??={id:cellId,b:building,k:cellId>>4,members:[],bounds:new T.Box3()}
    const index=c.members.length
    const [slot,detail,hp]=data.types[lot.cells[cellId][index]]
    if(kind!==slot)throw Error('Incompatible lot data')
    const room=(Math.abs(lot.x/100)*43+cellId*37+kind*13+(z<0?29:17)+(x<0?59:7))%97/97
    const panel={kind,detail,room,palette:lot.palette,height:h,span:Math.max(w,d)}
    const original=new T.Box3().setFromCenterAndSize(new V(x,y,z),new V(w,h,d))
    const p={id,panel,m:new M().makeScale(w,h,d).setPosition(x,y,z),box:b,
      original,kind:index===0?'pillar':index===1?'slab':slot===1||slot===2?'glass':'wall',
      alive:true,hp,max:hp,cell:c}
    if(!index)c.pillar=p
    if(index===1)c.slab=p
    p.color=panelColor(p)
    c.bounds.union(original);c.members.push(p)
    return p
  })
  return {parts,cells:building.cells.filter(Boolean)}
}
function instances(parts,group){
  const batches=[]
  for(const [kind,mat] of materials.entries()){
    const list=parts.filter(p=>p.panel.kind===kind)
    if(!list.length)continue
    const mesh=new T.InstancedMesh(unit,mat,list.length)
    bindServicePanels(mesh,list)
    mesh.castShadow=mesh.receiveShadow=true;mesh.frustumCulled=false
    list.forEach((p,i)=>{
      p.mesh=mesh;p.index=i
      mesh.setMatrixAt(i,p.m);mesh.setColorAt(i,p.color)
    })
    batches.push(mesh);group.add(mesh)
  }
  return batches
}
function hide(p){
  p.mesh.setMatrixAt(p.index,hidden)
  p.mesh.instanceMatrix.needsUpdate=true
}
// A quad owns four vertices. Its uncut faces have the original UV interval,
// not a copy of the entire window on every surviving voxel.
function geometry(pages,parts,snap){
  const byKind=[[],[],[],[],[],[],[]]
  let count=0
  for(const page of pages){
    const a=page.faces
    for(let o=0;o<a.length;o+=7){
      const p=parts[Math.abs(a[o])-1],d=a[o+1],side=Math.sign(a[o])
      const interior=Math.abs(a[o+2]-p.box[d]-side*p.box[d+3]*.5)>snap
      const kind=interior?(page.relax&&p.panel.kind?(p.panel.kind===3?5:6):4):p.panel.kind
      byKind[kind].push(page,o);count++
    }
  }
  if(!count)return null
  const g=new T.BufferGeometry(),positions=new Float32Array(count*12),normals=new Float32Array(count*12),
    colors=new Float32Array(count*12),uv=new Float32Array(count*8),
    index=count*4>65535?new Uint32Array(count*6):new Uint16Array(count*6)
  let n=0
  for(const [kind,list] of byKind.entries()){
    if(!list.length)continue
    g.addGroup(n*6,list.length*3,kind)
    for(let i=0;i<list.length;i+=2,n++){
      const page=list[i],a=page.faces,o=list[i+1],d=a[o+1],u=(d+1)%3,v=(d+2)%3
      const p=parts[Math.abs(a[o])-1],b=p.box,sign=Math.sign(a[o])
      const tone=.22+.125*Math.sin(42*a[o+2]+13*a[o+3]+14*a[o+4])
      for(let j=0;j<4;j++){
        const t=n*4+j,k=t*3
        positions[k+d]=a[o+2]
        positions[k+u]=a[o+3]+(j===1||j===2?a[o+5]:0)
        positions[k+v]=a[o+4]+(j>1?a[o+6]:0)
        if(page.relax)relax(positions,k,page)
        normals[k+d]=sign
        const U=d===0?2:0,W=d===1?2:1
        const s=.5+(positions[k+U]-b[U])/b[3+U],l=.5+(positions[k+W]-b[W])/b[3+W]
        uv[t*2]=T.MathUtils.clamp((d===0?sign>0:d===2&&sign<0)?1-s:s,0,1)
        uv[t*2+1]=T.MathUtils.clamp(d===1&&sign>0?1-l:l,0,1)
        if(kind===6){
          colors[k]=.085;colors[k+1]=.16;colors[k+2]=.158
        }else if(kind===5){
          colors[k]=.44;colors[k+1]=.46;colors[k+2]=.49
        }else if(kind===4){
          const c=b[6]===0?tone:b[6]===3?.068:.094
          colors[k]=c;colors[k+1]=c*.935;colors[k+2]=c*.86
        }else p.color.toArray(colors,k)
      }
      const q=n*4
      index.set(sign>0?[q,q+1,q+2,q,q+2,q+3]:[q,q+2,q+1,q,q+3,q+2],n*6)
    }
  }
  g.setAttribute('position',new T.BufferAttribute(positions,3))
  g.setAttribute('normal',new T.BufferAttribute(normals,3))
  g.setAttribute('uv',new T.BufferAttribute(uv,2))
  g.setAttribute('color',new T.BufferAttribute(colors,3))
  g.setIndex(new T.BufferAttribute(index,1))
  g.computeBoundingSphere()
  return g
}

export class Office {
  constructor(trace,mode){
    this.mode=mode
    this.group=new T.Group()
    const {parts,cells}=members(trace)
    this.parts=parts;this.cells=cells
    this.sectors=new Map()
    this.batches=mode==='grid'?[]:instances(parts,this.group)
    this.detailed=mode==='coarse'||mode==='detail'
    if(['grid','local','fine','detail','coarse'].includes(mode)){
      const pitch=(mode==='fine'||mode==='detail') ? .05 : .10
      const volume=this.volume=new Volume(trace.boxes,mode,pitch)
      if(mode==='grid'){
        for(const b of volume.blocks.values()){
          const key=b.at.map(x=>Math.floor(x/12)).join('/')
          if(!this.sectors.has(key))this.sectors.set(key,{pages:[]})
          b.sector=this.sectors.get(key);b.sector.pages.push(b)
        }
        for(const s of this.sectors.values())this.bake(s)
      }
    }
  }
  bake(s){
    if(s.mesh){
      this.group.remove(s.mesh);s.mesh.geometry.dispose()
      s.mesh=null
    }
    const g=geometry(s.pages,this.parts,this.mode==='grid'?.1001:.0001)
    if(!g)return
    s.mesh=new T.Mesh(g,this.detailed?fineMaterials:patchMaterials)
    s.mesh.castShadow=s.mesh.receiveShadow=true
    this.group.add(s.mesh)
  }
  apply(hit){
    const started=performance.now(),v=this.volume
    let dirty=0,changed=0,editMs
    if(!v){
      blastMembers(this.cells,new V(...hit.slice(0,3)),hit[3],(p,loss)=>{
        p.hp=Math.max(0,p.hp-loss)
        if(p.hp===0){p.alive=false;hide(p);changed++}
        else{
          p.mesh.setColorAt(p.index,panelColor(p,.14+.56*p.hp/p.max))
          p.mesh.instanceColor.needsUpdate=true
        }
      },.79)
      editMs=performance.now()-started
    }else{
      const out=v.edit(hit)
      editMs=performance.now()-started
      dirty=out.dirty.size;changed=out.changed
      if(this.mode==='grid'){
        for(const sector of new Set([...out.dirty].map(b=>b.sector)))this.bake(sector)
      }else if(changed){
        // Cache older patches. Rebuilding all previous impacts every
        // time made the last opening much costlier than the first.
        const changedSectors=new Set()
        for(const page of out.dirty){
          if(!page.sector){
            const part=this.parts[page.owner]
            hide(part)
            const key=Math.floor((part.cell.id>>4)/3)
            if(!this.sectors.has(key))this.sectors.set(key,{pages:[]})
            page.sector=this.sectors.get(key)
            page.sector.pages.push(page)
          }
          changedSectors.add(page.sector)
        }
        for(const s of changedSectors)this.bake(s)
      }
    }
    return {dirty,changed,editMs,totalMs:performance.now()-started}
  }
  pose(array,frame){
    for(let i=0,o=frame*this.parts.length*12;i<this.parts.length;i++,o+=12){
      const p=this.parts[i],a=p.mesh.instanceMatrix.array,t=p.index*16
      for(let j=0;j<4;j++){
        a[t+4*j]=array[o+3*j];a[t+4*j+1]=array[o+3*j+1];a[t+4*j+2]=array[o+3*j+2]
      }
    }
    for(const m of this.batches)m.instanceMatrix.needsUpdate=true
  }
  report(){
    let quads=0,buffers=0
    this.group.traverse(m=>{
      const g=m.geometry
      if(!g)return
      const bytes=a=>a?.array?.byteLength||0
      buffers+=bytes(m.instanceMatrix)+bytes(m.instanceColor)+bytes(g.index)+Object.values(g.attributes).reduce((a,b)=>a+bytes(b),0)
      quads+=g.index.count/6*(m.isInstancedMesh?m.count:1)
    })
    return {quads,buffers,voxelBytes:this.volume?.bytes||0,blocks:this.volume?.blocks.size||0}
  }
  dispose(){
    this.group.removeFromParent()
    this.group.traverse(m=>{if(m.isInstancedMesh)m.dispose();m.geometry?.dispose()})
  }
}
