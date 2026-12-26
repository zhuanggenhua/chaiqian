import * as T from 'three'
import {origin} from './pearl.js'
import roofs from '../gz-lab/pearl-roofs.json'

const V=T.Vector3,up=new V(0,1,0),level=3.6,clamp=T.MathUtils.clamp
const coord=p=>p.toArray().map(x=>+x.toFixed(2))
const cube=new T.BoxGeometry()
const floorMat=new T.MeshStandardMaterial({color:0x716f70,roughness:.92,flatShading:true})
const steelMat=new T.MeshStandardMaterial({color:0x343438,roughness:.79,metalness:.52,flatShading:true})
const unit=new T.Box3(new V(-.5,-.5,-.5),new V(.5,.5,.5))
const ray=new T.Ray(),point=new V()
const corners=[]
for(const y of [-.5,.5])for(const x of [-.5,.5])for(const z of [-.5,.5])corners.push(new V(x,y,z))

function building({id,hull}){
  const [name,instance,index]=id.split('/')
  const v=hull.map(([x,y,z])=>new V(x*.01,z*.01,y*.01).add(origin))
  const w=v[1].clone().sub(v[0]),d=v[3].clone().sub(v[0])
  const width=w.length(),depth=d.length(),base=v[0].y,top=v[4].y
  const q=new T.Quaternion().setFromAxisAngle(up,-Math.atan2(w.z,w.x))
  const box=new T.Box3().setFromPoints(v)
  const center=box.getCenter(new V())
  const matrix=new T.Matrix4().compose(center,q,new V(width,top-base,depth))
  const zones=Array.from({length:4},(_,i)=>{
    const offset=v[0].clone().addScaledVector(w,.25+.5*(i%2)).addScaledVector(d,i<2?.25:.75)
    return {i,offset,matrix:new T.Matrix4(),inverse:new T.Matrix4(),top,steps:0,target:0,body:null}
  })
  return {id,name,instance:+instance,index:+index,base,top,center,q,width,depth,v,box,zones,
    matrix,inverse:matrix.clone().invert(),body:null,active:false}
}
function configure(b,z){
  const h=z.top-b.base
  z.matrix.compose(z.offset.clone().setY(b.base+h/2),b.q,new V(b.width/2,h,b.depth/2))
  z.inverse.copy(z.matrix).invert()
}
function batch(mat,n,parent){
  const m=new T.InstancedMesh(cube,mat,n)
  m.frustumCulled=false;m.receiveShadow=m.castShadow=true;m.count=0
  parent.add(m)
  return m
}
function place(m,matrix){
  m.setMatrixAt(m.count++,matrix)
  m.instanceMatrix.needsUpdate=true
}
function extent(b,p){
  const t=p.clone().applyMatrix4(b.inverse)
  return (t.x>=0?1:0)+(t.z<=0?2:0)
}

// Only change the collided box in each joined legacy mesh. Keep the packed
// index data immutable. Quarter prototypes instead hide only one instance.
function detachFacade(parent,b,restore){
  const m=parent.getObjectByName(b.name)
  if(!m)throw Error('Missing Pearl building '+b.id)
  const material=m.material[0]
  if(b.name.startsWith('SM_PR_Quarter')){
    const saved=new T.Matrix4()
    m.getMatrixAt(b.instance,saved)
    m.setMatrixAt(b.instance,new T.Matrix4().makeScale(0,0,0))
    m.instanceMatrix.needsUpdate=true
    restore.push(()=>{m.setMatrixAt(b.instance,saved);m.instanceMatrix.needsUpdate=true})
  }else{
    removeSolid(m,b.index,restore)
  }
  return material
}
function removeSolid(m,index,restore){
  const g=m.geometry
  if(!g.userData.removable){
    const original=g.index
    g.setIndex(original.clone())
    g.userData.removable=true
    restore.push(()=>{g.setIndex(original);delete g.userData.removable})
  }
  g.index.array.fill(0,index*36,index*36+36)
  g.index.needsUpdate=true
}
function trim(parent,b,restore){
  const low=Math.min(...b.zones.map(z=>z.top))
  const east=b.name==='SM_GZ104'||b.name==='SM_GZ106'
  const names=east?['SM_GZ096','SM_GZ100','SM_GZ107','SM_GZ108','SM_PR_Legacy099','SM_PR_Legacy101','SM_PR_Legacy103']:
    ['SM_GZ146','SM_GZ149','SM_GZ155','SM_GZ157','SM_GZ158','SM_PR_Legacy148','SM_PR_Legacy150','SM_PR_Legacy153']
  const matrix=new T.Matrix4(),p=new V(),local=new V()
  for(const name of names){
    const mesh=parent.getObjectByName(name)
    if(!mesh)continue
    mesh.getMatrixAt(0,matrix)
    const g=mesh.geometry,v=g.attributes.position
    if(v.count%8||g.index.count!==v.count/8*36)continue
    for(let i=0;i<v.count;i+=8){
      p.set(0,0,0)
      for(let j=0;j<8;j++)p.add(local.fromBufferAttribute(v,i+j))
      p.multiplyScalar(.125).applyMatrix4(matrix).add(origin)
      if(p.y<low-1||p.y>b.top+11)continue
      local.copy(p).applyMatrix4(b.inverse)
      if(p.y>b.zones[extent(b,p)].top-.6&&(Math.abs(local.x)-.5)*b.width<=1.35&&(Math.abs(local.z)-.5)*b.depth<=1.35)
        removeSolid(mesh,i/8,restore)
    }
  }
}

export function makeBlocks(parent,physics,fx,report){
  const rows=roofs.map(building),byId=new Map(rows.map(b=>[b.id,b]))
  const active=new Set(),restore=[],fallen=[],group=new T.Group()
  group.name='Pearl · 局部压塌'
  parent.add(group)
  let armed=false,time=0
  const fragments=batch(floorMat,96,group)
  function support(b,z){
    const shape=z||b
    if(shape.body)physics.remove(shape.body)
    const pos=new V().setFromMatrixPosition(shape.matrix)
    const hull=z?corners.map(p=>p.clone().applyMatrix4(z.matrix).sub(pos)):b.v.map(p=>p.clone().sub(pos))
    shape.body=physics.add({pos,mass:0,tower:{support:b.id,hull}})
    shape.body.zone=z?.i
    shape.collisionY=shape.top
  }
  function start(){
    if(armed)return
    armed=true
    for(const b of rows)if(b.active){for(const z of b.zones)if(!z.body)support(b,z)}else support(b)
  }
  function activate(b){
    if(b.active)return
    active.add(b)
    b.active=true
    const material=detachFacade(parent,b,restore)
    if(b.body){physics.remove(b.body);b.body=null}
    b.root=new T.Group()
    b.root.name='Damaged '+b.id
    group.add(b.root)
    b.walls=batch(material,4,b.root)
    b.decks=batch(floorMat,12,b.root)
    b.bars=batch(steelMat,20,b.root)
    b.floors=0;b.pieces=0;b.last=new Map()
    for(const z of b.zones){
      configure(b,z)
      if(armed)support(b,z)
    }
    render(b)
  }
  function render(b){
    b.walls.count=b.decks.count=b.bars.count=0
    const transform=new T.Matrix4()
    for(const z of b.zones){
      place(b.walls,z.matrix)
      const w=b.width*.5,d=b.depth*.5
      function box(batch,x,y,z0,sx,sy,sz,tilt=0){
        const pos=new V(x,0,z0).applyQuaternion(b.q).add(z.offset).setY(y)
        transform.compose(pos,b.q,new V(sx,sy,sz))
        transform.elements[1]=tilt
        place(batch,transform)
      }
      box(b.decks,0,z.top+.14,0,w+.22,.33,d+.22)
      if(z.top>=b.top-.01)continue
      box(b.decks,w*.16,z.top+.53,-d*.1,w*.54,.36,d*.78,.67)
      box(b.decks,-w*.28,z.top+.52,d*.19,w*.35,.49,d*.53,-.44)
      for(let i=0;i<5;i++){
        const h=1.1+1.2*Math.abs(Math.sin((i+4*z.i)*2.83))
        box(b.bars,(i%2?-.41:.41)*w,z.top+h*.5,(i/4-.5)*d,.26,h,.26)
      }
    }
  }
  function event(b,kind,extra={}){
    const heights=b.zones.map(z=>+z.top.toFixed(2))
    report(kind,{building:b.id,group:b.band,source:b.source,at:coord(b.point),impulse:Math.round(b.impulse),
      floors:b.floors,pieces:b.pieces,topBefore:b.top,topAfter:Math.max(...heights),heights,...extra})
  }
  function hit(b,p,energy,source,band,zone){
    activate(b)
    const i=zone??extent(b,p),z=b.zones[i]
    const key=source+'/'+band+'/'+i
    if((b.last.get(key)??-1)>time)return
    b.last.set(key,time+.32)
    const depth=clamp(Math.round(Math.sqrt(energy/5200)),1,9)
    const cap=Math.max(1,Math.floor((b.top-5)/level))
    if(z.target>=cap)return
    z.target=Math.min(cap,z.target+depth)
    b.point=p.clone();b.impulse=energy;b.band=band;b.source=source;b.dirty=true
    event(b,'building',{zone:i,target:z.target})
  }
  function contacts(hits){
    for(const {a,b,impulse,point} of hits){
      const fixed=a?.supportBuilding?a:b,body=fixed===a?b:a
      if(!fixed?.supportBuilding||!body?.towerMass||impulse<5600||impulse/body.towerMass<3.9)continue
      hit(byId.get(fixed.supportBuilding),point,impulse,body.towerDebris?'debris':'storey',body.towerBand,fixed.zone)
    }
  }
  function trace(r,max,hits){
    for(const b of rows){
      if(b.box.distanceToPoint(r.origin)>max||!r.intersectsBox(b.box))continue
      let best=max,contact
      for(const shape of b.active?b.zones:[b]){
        ray.copy(r).applyMatrix4(shape.inverse)
        if(!ray.intersectBox(unit,point))continue
        point.applyMatrix4(shape.matrix)
        const d=point.distanceTo(r.origin)
        if(d>best)continue
        best=d;contact=point.clone()
      }
      if(contact)hits.push({block:b,point:contact,distance:best})
    }
  }
  function blast(p,r,power){
    let count=0
    for(const b of rows){
      if(b.box.distanceToPoint(p)>r)continue
      let best=r
      for(const shape of b.active?b.zones:[b]){
        point.copy(p).applyMatrix4(shape.inverse).clamp(unit.min,unit.max).applyMatrix4(shape.matrix)
        best=Math.min(best,point.distanceTo(p))
      }
      if(best>=r)continue
      hit(b,p,(r-best)*power*2450,'weapon',-1)
      count++
    }
    return count
  }

  function breakFloor(b,z){
    const p=z.offset.clone().setY(z.top)
    const sx=z.i%2?1:-1,sz=z.i<2?1:-1
    const side=new V(sx,0,sz).normalize().applyQuaternion(b.q)
    p.addScaledVector(side,.18*Math.min(b.width,b.depth))
    fx.floorDust(p,side,Math.min(b.width,b.depth),b.impulse,z.steps)
    fx.cue('crush',p)
    if(fallen.length>=96)return
    const tangent=new V(-side.z,0,side.x)
    for(let i=0;i<2&&fallen.length<96;i++){
      const width=Math.min(7,b.width*.22),length=Math.min(5,b.depth*.18)
      const size=new V(width,.49+i*.22,length)
      const pos=p.clone().addScaledVector(tangent,(i?1:-1)*width*.52).setY(p.y+1.4)
      const velocity=side.clone().multiplyScalar(5+2*Math.cos(time*23+i)).setY(2+i*.75)
      const body=physics.add({pos,rot:b.q,boxes:[{offset:new V(),size}],mass:8,velocity,
        spin:new V(side.z,.36,-side.x).multiplyScalar(i?1.75:.85),facade:true})
      fallen.push({body,size})
      b.pieces++
    }
  }
  function update(dt){
    time+=dt
    for(const b of active){
      if(!b.dirty)continue
      let moving=false
      // Unsupported floors transfer compression across the two neighbouring
      // bays. Once a differential exceeds two floors the adjacent stack yields.
      for(const z of b.zones){
        const adjacent=Math.max(b.zones[z.i^1].steps,b.zones[z.i^2].steps)
        z.target=Math.max(z.target,adjacent-2)
      }
      for(const z of b.zones){
        if(z.steps>=z.target)continue
        moving=true
        const to=b.top-(z.steps+1)*level
        z.top=Math.max(to,z.top-dt*Math.min(41,19+2*z.steps))
        if(z.top===to){
          z.steps++;b.floors++
          breakFloor(b,z)
        }
        configure(b,z)
        if(armed&&(z.collisionY-z.top>=1.2||z.top===to))support(b,z)
      }
      if(!moving){
        b.dirty=false
        event(b,'buildingSettled')
      }else{
        render(b)
        if(b.floors!==b.trimmed&&!b.name.startsWith('SM_PR_Quarter')){
          trim(parent,b,restore)
          b.trimmed=b.floors
        }
      }
    }
    if(fallen.length){
      fragments.count=0
      const matrix=new T.Matrix4()
      for(const {body,size} of fallen)place(fragments,matrix.compose(body.pos,body.rot,size))
    }
  }
  function reset(){
    for(const b of rows){
      if(b.body){physics.remove(b.body);b.body=null}
      if(!b.active)continue
      for(const z of b.zones){
        if(z.body)physics.remove(z.body)
        z.body=null;z.top=b.top;z.steps=z.target=0
      }
      b.active=false;b.dirty=false;b.trimmed=-1
      b.root.traverse(o=>{if(o.isInstancedMesh)o.dispose()})
      group.remove(b.root)
      b.root=b.bars=b.walls=b.decks=null
    }
    while(restore.length)restore.pop()()
    for(const f of fallen)physics.remove(f.body)
    fallen.length=0;fragments.count=0;active.clear()
    armed=false;time=0
  }
  return {start,trace,blast,contacts,update,reset,active}
}
