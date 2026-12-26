import * as T from 'three'
import {shaftsFor} from './shafts.js'
import {surfaceAt} from './plaza-limits.js'
import {streetModels} from './avenue-models.js'
import {model,outerHeight} from './pearl-survey.js'
import {vergeCount} from './avenue-survey.js'
import arena from './canton-arena.json'

const V=T.Vector3,Q=T.Quaternion,M=T.Matrix4
const yAxis=new V(0,1,0),one=new V(1,1,1)
const parking=[
  [-51,13.42,1,1,1],[-43.85,13.43,-1,1,3],[-30.4,13.57,0,2,2],
  [-21.7,13.60,-2,0,0],[-12.4,13.57,0,1,4],[-5.7,13.60,2,0,0],
  [19,13.36,0,2,1],[32,13.55,1,1,3],[40,13.67,2,1,5],[50,13.43,0,0,0],
  [68,13.55,1,2,6],[-46,-13.62,180,0,0],[-34,-13.47,178,1,5],
  [-26,-13.61,180,2,1],[-12.5,-13.58,179,1,6],[-5.4,-13.46,181,1,1],
  [17,-13.54,180,1,4],[26.5,-13.46,183,0,0],[42.5,-13.5,180,2,2],
  [49,-13.6,180,1,3],[71,-13.6,179,1,1]
]

export function makeAvenueProps(scene,physics,fx){
  const field=shaftsFor(scene),models=streetModels(scene)
  const pieces=[],sites=[],stats={}
  const position=(x,z)=>{
    x+=arena.webOriginX;z+=328+arena.webOriginZ
    return new V(x,surfaceAt(x,z),z)
  }
  const pose=new M(),matrix=new M()
  const rotated=(y,q)=>new V(0,y,0).applyQuaternion(q)
  function piece(kind,base,rot,half,size,mass,draw,initiallyLoose=false){
    const p={kind,rot,base,half,size,mass,draw,initiallyLoose,initialHalf:half,initialSize:size}
    p.target={kind:'streetProp',streetProp:p}
    pieces.push(p)
    return p
  }
  for(const [x,z,yaw,id,paint] of parking){
    const rot=new Q().setFromAxisAngle(yAxis,-yaw*Math.PI/180)
    const half=[.83,.865,1.125][id]
    piece('car',position(x,z),rot,half,new V([4.62,4.5,5.02][id],2*half,1.86),
      [1.61,1.48,2.59][id],models.car(id,paint),true)
  }
  function plant(x,z,lamp){
    const base=position(x,z),n=sites.length
    const yaw=lamp?0:n*2.39996,rot=new Q().setFromAxisAngle(yAxis,yaw)
    const scale=.924+.094*Math.sin(n*14.157)
    const model=lamp?models.lamp(x,z):models.tree((n*5+Math.floor(n/5))%6,scale)
    const rootH=lamp?.50:.56*scale
    const h=model.height
    const stump=piece('root',base,rot,.5*rootH,new V(.41,rootH,.41),lamp?.113:.28,model.root)
    const shaftH=lamp?h-rootH:.68*h-rootH
    const shaft=piece(lamp?'lamp':'tree',base,rot,rootH+.5*shaftH,
      new V(lamp?.19:.4,shaftH,lamp?.19:.4),lamp?.139:.443,model.shaft)
    if(!lamp)shaft.crown={size:new V(2.1*scale,h*.38,2.1*scale),offset:new V(0,h*.77-shaft.half,0)}
    else shaft.crown={size:new V(.46,.24,2.66),offset:new V(0,h-.17-shaft.half,-Math.sign(z)*1.28)}
    sites.push({stump,shaft})
  }
  for(const side of [-1,1]){
    for(const x of [-87,-77,-69,-59,-49,-39,-29,-19,-9,1,14,24,34,44,53,63,73,83])plant(x,side*21.3,false)
    for(const x of [-82,-54,-34,-14,19,39,68,88])plant(x,side*17.8,true)
  }
  // Off-field trees keep the original non-colliding landscape behaviour.
  let mature=0
  for(const row of model.meshes)if(row.name.startsWith('SM_PR_Grove')){
    for(const instance of row.instances){
      const [x,y,,yaw,sx]=instance
      const angle=yaw*Math.PI/180
      for(let i=0;i<vergeCount(row.name,instance);i++){
        const px=x+arena.webOriginX+i*10*sx*Math.cos(angle)
        const pz=-y+arena.webOriginZ-i*10*sx*Math.sin(angle)+.7*Math.sin(mature*1.36)
        const h=outerHeight(px,pz)
        if(!Number.isFinite(h))throw Error('南侧树木缺失实测地形')
        const tree=models.tree(mature%6,.85+.19*Math.sin(mature*1.73))
        const m=new M().makeRotationY(mature*2.39).setPosition(px,h-.03,pz)
        tree.root.set(m);tree.shaft.set(m);mature++
      }
    }
  }
  function sync(p){
    const h=p.handle
    pose.compose(h.pos,h.rot,one)
    matrix.makeTranslation(0,-p.half,0).premultiply(pose)
    p.draw.set(matrix)
  }
  function replace(p,pos,rot,loose,velocity,spin){
    if(p.handle&&!p.handle.removed)physics.remove(p.handle)
    const boxes=[{size:p.size,offset:new V()}]
    if(p.crown)boxes.push(p.crown)
    const h=p.handle=physics.add({pos,rot,boxes,mass:loose?p.mass:0,velocity,spin})
    h.streetProp=p
    p.loose=loose
    sync(p)
  }
  function reset(){
    Object.assign(stats,{parked:parking.length,trees:36,verge:mature,lamps:16,broken:0,dents:0,crushed:0,uprooted:0,relifted:0})
    for(const p of pieces){
      p.draw.reset?.()
      p.dent=0;p.tossed=false
      p.half=p.initialHalf;p.size=p.initialSize
      replace(p,p.base.clone().add(rotated(p.half+(p.initiallyLoose?.018:0),p.rot)),p.rot,p.initiallyLoose)
    }
    models.flush()
  }
  function release(p,velocity,spin){
    if(!p.loose){
      if(p.kind==='root')stats.uprooted++
      else stats.broken++
    }else if(p.tossed)stats.relifted++
    const h=p.handle
    p.tossed=true
    replace(p,h.pos,h.rot,true,velocity.add(h.velocity),spin.add(h.spin))
  }
  function dent(p,point,level){
    if(level<=p.dent)return
    if(!p.dent)stats.dents++
    const h=p.handle
    p.draw.dent(point.clone().sub(h.pos).applyQuaternion(h.rot.clone().invert()).add(new V(0,p.half,0)),level)
    if(level===2){
      stats.crushed++
      const pos=h.pos.clone().sub(rotated(p.half-.43,h.rot))
      p.size=p.size.clone().setY(.86)
      p.half=.43
      replace(p,pos,h.rot,true,h.velocity,h.spin)
    }
    p.dent=level
  }
  // Query solid trunks, lamp heads and the current, possibly crushed, body
  // of each car. A crown volume is useful for supporting a fallen tree,
  // but it is mostly open air, not a solid wall in a weapon trace.
  const localRay=new T.Ray(),inverse=new Q(),box=new T.Box3(),zero=new V(),intersection=new V()
  function trace(ray,max,hits){
    for(const p of pieces){
      const h=p.handle
      if(!p.draw.woodTrace&&ray.distanceSqToPoint(h.pos)>Math.max(12,p.half*p.half*4))continue
      inverse.copy(h.rot).invert()
      localRay.origin.subVectors(ray.origin,h.pos).applyQuaternion(inverse)
      localRay.direction.copy(ray.direction).applyQuaternion(inverse)
      function distance(offset,size){
        box.setFromCenterAndSize(offset,size)
        return localRay.intersectBox(box,intersection)?intersection.distanceTo(localRay.origin):Infinity
      }
      let t=p.draw.woodTrace?p.draw.woodTrace(localRay,p.half):distance(zero,p.size)
      if(p.kind==='lamp')t=Math.min(t,distance(p.crown.offset,p.crown.size))
      if(Number.isFinite(t)&&t<=max)hits.push({p:p.target,distance:t,point:ray.at(t,new V())})
    }
  }
  function damage(p,point,level=1){
    const push=p.handle.pos.clone().sub(point).setY(0)
    if(push.lengthSq()<.001)push.set(.73,0,.62)
    push.normalize()
    if(p.kind==='car')dent(p,point,level)
    release(p,push.clone().setY(.24).multiplyScalar(2.2*level),new V(push.z,0,-push.x).multiplyScalar(level))
    fx.chips?.(point,6,false)
  }
  function ram(from,to,scale){
    if(from.equals(to))return
    const leg=new T.Line3(from,to),near=new V()
    for(const p of pieces){
      if(p.kind==='root'||p.loose&&p.kind!=='car'||p.dent===2)continue
      const c=p.handle.pos
      leg.closestPointToPoint(c,true,near)
      if(c.y<near.y-1||c.y>near.y+2.65*scale)continue
      if(Math.hypot(c.x-near.x,c.z-near.z)<scale*1.06+p.size.z*.5)damage(p,near,2)
    }
  }
  function screened(point,target){
    const distance=point.distanceTo(target)
    if(Math.min(point.y,target.y)>.12)return false
    for(let t=.32;t<distance-.15;t+=.49){
      const at=intersection.lerpVectors(point,target,t/distance)
      if(field.solidAt(at.x,at.y,at.z))return true
    }
    return false
  }
  function blast(point,radius,power=1){
    let count=0
    for(const p of pieces){
      const h=p.handle
      const local=point.clone().sub(h.pos).applyQuaternion(h.rot.clone().invert())
      const near=local.clone().clamp(p.size.clone().multiplyScalar(-.5),p.size.clone().multiplyScalar(.5))
      const distance=local.distanceTo(near)
      const force=power*Math.max(0,1-distance/radius)
      if(force<(p.kind==='car'?.09:p.kind==='root'?.79:.26))continue
      if(screened(point,h.pos))continue
      if(p.kind==='car')dent(p,point,force>.65?2:1)
      const away=h.pos.clone().sub(point)
      away.y=0
      away.normalize().setY(.52)
      const spin=new V(away.z,.34,-away.x).multiplyScalar(force*(p.kind==='car'?1.85:3.74))
      release(p,away.multiplyScalar(force*(p.kind==='car'?13.7:22.4)),spin)
      count++
    }
    return count
  }
  function update(contacts){
    for(const {a,b,impulse,point} of contacts){
      for(const h of [a,b]){
        const p=h?.streetProp
        if(!p||p.handle!==h||impulse<2.6)continue
        const other=h===a?b:a
        if(p.kind==='car'&&!other?.ground&&impulse>5.4)dent(p,point,impulse>17?2:1)
        if(p.kind==='root'||p.loose||impulse<4.8)continue
        const push=h.pos.clone().sub(point).setY(0).normalize()
        release(p,push.clone().setY(.41).multiplyScalar(Math.min(8,impulse*.29)),new V(push.z,0,-push.x).multiplyScalar(1.72))
      }
    }
    for(const {stump,shaft} of sites){
      const at=stump.base
      if(!stump.loose&&field.floorAt(at.x,at.z,at.y+.12)<at.y-.29)release(stump,new V(),new V())
      if(stump.loose&&!shaft.loose)release(shaft,new V(),new V(.29,0,.37))
    }
    for(const p of pieces)if(p.loose)sync(p)
    models.flush()
  }
  return {reset,blast,update,trace,damage,ram,stats,pieces}
}
