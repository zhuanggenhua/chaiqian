import * as T from 'three'
import source from './avenue-lots.json'
import {surfaceAt} from './plaza-limits.js'

const V=T.Vector3,up=new V(0,1,0)
const pos=p=>p.original.getCenter(new V())
const box=(p,center)=>({offset:pos(p).sub(center),size:p.original.getSize(new V())})
const strength=p=>p.hp/p.max
export const parcelMass=c=>c.members.reduce((sum,p)=>p.alive?sum+p.mass:sum,0)

export function parcels(origin){
  return source.lots.map((lot,index)=>{
    const w=lot.dx*.04,d=lot.dz*.04
    const x=origin.x+lot.x*.01,z=origin.z+lot.front*.01-lot.facing*d*.5
    const lo=surfaceAt(x-w*.5-.5,z-d*.5-.5),hi=surfaceAt(x+w*.5+.5,z+d*.5+.5)
    return {lot,index,types:source.types,x,z,w,d,base:Math.max(lo,hi)+.24,bottom:Math.min(lo,hi)-.26}
  })
}

const cube=new T.BoxGeometry()
export function updateFoundation(b,soil,material){
  const {x,z,w,d,base,bottom}=b.parcel
  const pieces=[]
  soil.rectangles(x-w/2-.5,z-d/2-.5,x+w/2+.5,z+d/2+.5,(l,n,r,s)=>{
    if(r-l>.001&&s-n>.001)pieces.push([l,n,r,s])
  })
  if(b.foundation?.length===pieces.length&&pieces.every((row,i)=>row.every((k,j)=>k===b.foundation[i][j])))return
  if(b.pad){
    b.group.remove(b.pad);b.pad.dispose();b.pad=null
  }
  b.foundation=pieces
  b.baseBoxes=[]
  if(!pieces.length)return
  const pad=b.pad=new T.InstancedMesh(cube,material,pieces.length)
  pad.name='南街 · 剩余地台'
  pad.receiveShadow=pad.castShadow=true
  pieces.forEach(([l,n,r,s],i)=>{
    const center=new V((l+r)*.5,(base+bottom)*.5,(n+s)*.5)
    const size=new V(r-l,base-bottom,s-n)
    pad.setMatrixAt(i,new T.Matrix4().makeScale(size.x,size.y,size.z).setPosition(center))
    b.baseBoxes.push({offset:center.sub(new V(b.x,0,b.z)),size})
  })
  b.group.add(pad)
}

// Sample the actual door-offset column, including its eccentric support.
export function bearing(c,soil){
  const p=pos(c.pillar)
  if(!soil.contains(p.x,p.z)&&!soil.holes.length)return 1
  let wet=0,u=0,v=0
  for(let j=-4;j<=4;j++)for(let i=-4;i<=4;i++){
    const x=p.x+i*.69/9,z=p.z+j*.69/9
    if(soil.contains(x,z)){
      const grade=surfaceAt(x,z)
      if(!soil.solidAt(x,grade-1,z)||soil.floorAt(x,z)<grade-.01)continue
    }
    wet++;u+=i;v+=j
  }
  return wet?wet/81/(1+1.5*Math.max(Math.abs(u),Math.abs(v))/(4.5*wet)):0
}

// Retain each physical pillar and slab. Use the UE moving-lot panel rule
// on small compounds, while the ray test sees every individual trim strip.
export function lotBoxes(cells,center,moving){
  const boxes=[]
  for(const c of cells){
    const start=boxes.length
    for(const p of c.members)if(p.alive){
      if(p===c.slab||p===c.pillar){boxes.push(box(p,center));continue}
      if(moving&&cells.length>10)continue
      const size=p.original.getSize(new V())
      if(size.y>.96&&Math.max(size.x,size.z)>1.3)boxes.push(box(p,center))
    }
    if(moving&&start===boxes.length){
      for(const p of c.members)if(p.alive)boxes.push(box(p,center))
    }
  }
  return boxes
}

// Snapshot the old slabs: the first member in iteration order cannot
// destroy the floor and expose the rest to a second pass of this same shot.
export function blastMembers(cells,origin,radius,hit){
  const set=new Set(cells),losing=[]
  for(const c of cells){
    const from=Math.max(0,Math.min(c.b.levels-1,Math.floor((origin.y-c.b.base)/3.6)))
    let shield=0
    for(let k=Math.min(from,c.k);k<Math.max(from,c.k);k++){
      const q=c.b.cells[16*k+c.id%16]
      if(set.has(q)&&q.slab.alive)shield+=1.85
    }
    for(const p of c.members){
      if(!p.alive)continue
      const near=p.original.clampPoint(origin,new V())
      const cover=shield-(p===c.slab&&from>c.k?1.85:0)
      const d=near.distanceTo(origin)+.17*Math.abs(near.z-origin.z)+cover
      const loss=(p===c.slab?179:335)*(1-d/radius)
      if(loss>=6)losing.push([p,loss,near])
    }
  }
  for(const [p,loss,near] of losing)hit(p,loss,near)
  return losing.length
}

// Cache per-storey reduced mass and bond capacity. Only the accelerating
// frame and the spin change each step. Tonnes, metres and seconds.
export function sections(cells){
  if(cells.length<3)return []
  const levels=Array.from({length:cells[0].b.levels},()=>({mass:0,first:0,links:0,center:new V(),piers:[]}))
  const present=new Set(cells)
  let total=0,first=0
  for(const c of cells){
    const f=levels[c.k],m=parcelMass(c),h=c.y+3.43
    total+=m;first+=m*h;f.mass+=m;f.first+=m*h
    if(!c.pillar.alive||!present.has(c.below)||!c.below.slab.alive)continue
    const strengthHere=Math.min(strength(c.pillar),strength(c.below.slab))
    f.links+=strengthHere;f.center.addScaledVector(pos(c.pillar),strengthHere)
    f.piers.push(c)
  }
  const joints=[]
  let lower=0,lowFirst=0
  for(let k=1;k<levels.length;k++){
    lower+=levels[k-1].mass;lowFirst+=levels[k-1].first
    const upper=total-lower,f=levels[k]
    if(f.links<=0||lower<=0||upper<=0)continue
    joints.push({level:k,links:f.links,lower,upper,reduced:lower*upper/total,span:(first-lowFirst)/upper-lowFirst/lower,
      center:f.center.divideScalar(f.links),piers:f.piers,damage:0})
  }
  return joints
}

export function bend(g,dt){
  if(dt<=0)return
  if(g.sleeping){g.reaction=0;return}
  const axis=up.clone().applyQuaternion(g.rot)
  const support=T.MathUtils.clamp(1+(g.velocity.y-g.previousY)/(9.81*dt),0,2)
  g.reaction+=(support-g.reaction)*(1-Math.exp(-dt/.08))
  if(!g.sections.length)return
  const lateral=g.reaction*Math.hypot(axis.x,axis.z)
  const spin=g.spin.clone().cross(axis).lengthSq()
  let peak=0,broken
  for(const j of g.sections){
    const demand=j.reduced/j.links*j.span*(lateral/(2*15.5*3.26)+spin/(9.81*18))
    if(demand<=1)continue
    j.damage+=dt*Math.min(14,(demand-1)*5)
    if(j.damage>=1&&demand>peak){peak=demand;broken=j}
  }
  if(broken)return {joint:broken,point:broken.center.clone().applyMatrix4(g.transform),
    tilt:Math.acos(T.MathUtils.clamp(axis.y,-1,1))*180/Math.PI,demand:peak}
}

// Pick a surviving edge or pier in the *fixed* part of the lot. A seat
// under a whole free-falling stack must not be created out of empty air.
export function seam(g){
  if(g.cells.length<2)return
  let best
  const trySeat=(seat,foot,point,out,span,rating)=>{
    const arm=g.pos.clone().sub(point).dot(out)
    if(arm<.5||point.y>g.pos.y+.5||rating<.04)return
    const score=rating*span*arm/(arm+span)/(1+Math.max(0,point.y-seat.b.base)/3.6)
    if(best&&score<=best.score)return
    best={score,seat,foot,point,rating,axis:up.clone().cross(out).multiplyScalar(span*.45),
      yieldAngle:Math.atan2(.34*rating,Math.max(.9,span*.28)),slip:0}
  }
  for(const c of g.cells){
    if(c.slab.alive)for(const n of c.neighbors){
      if(n.dynamic||!n.slab.alive||!n.supported)continue
      const a=pos(c.slab),b=pos(n.slab)
      const out=a.clone().sub(b).setY(0).normalize()
      trySeat(n,false,a.lerp(b,.5),out,Math.abs(out.x)>.5?c.dz:c.dx,
        Math.min(strength(c.slab),strength(n.slab)))
    }
    if(!c.pillar.alive||c.below&&(c.below.dynamic||!c.below.slab.alive||!c.below.supported))continue
    const at=pos(c.pillar).setY(c.y),out=g.pos.clone().sub(at).setY(0).normalize()
    trySeat(c.below??c,!c.below,at,out,.69,
      strength(c.pillar)*(c.below?strength(c.below.slab):(c.bearing??1)))
  }
  return best
}

export function torn(g,dt,soil){
  const s=g.seam,c=s.seat
  const capacity=s.foot?bearing(c,soil)*strength(c.pillar):c.dynamic?0:strength(c.slab)
  if(capacity<.04)return 'seat'
  if(g.sleeping)return
  // Ammo does not expose the per-constraint reaction. Use the resolved
  // vertical support acceleration instead of a time-only release.
  const ratio=g.mass*g.reaction/((s.foot?145:42)*capacity)
  s.slip+=dt*T.MathUtils.clamp(ratio-1,0,3)*1.8
  if(s.slip>=1)return 'reaction'
  if(2*Math.acos(Math.min(1,Math.abs(g.rot.w)))>=s.yieldAngle*Math.min(1,capacity/s.rating))return 'bend'
}

// Impact propagates away from the loaded edge. Determine the wedge and
// weakest transverse cross-section after destroying the actual contact patch.
export function crush(g,point,speed,normal,delta,damage){
  const local=point.clone().applyMatrix4(g.transform.clone().invert())
  const inv=g.rot.clone().invert()
  const axis=g.pos.clone().sub(point).normalize().applyQuaternion(inv)
  const along=c=>axis.dot(pos(c.pillar).sub(local))
  const distance=g.cells.map(along)
  const min=Math.min(...distance),span=Math.max(...distance)-min
  const radius=T.MathUtils.clamp(speed*.39,1.35,5.2)
  const plane=min+Math.min(.47*span,Math.max(radius,.22*span))
  const toe=[],back=[]
  for(const c of g.cells){
    for(const p of c.members){
      if(!p.alive)continue
      const reach=(p===c.pillar||p===c.slab)?radius:radius*1.45
      if(p.original.distanceToPoint(local)<=reach)damage(p,p.hp)
    }
    if(c.members.some(p=>p.alive))(along(c)<=plane?toe:back).push(c)
  }
  const n=normal.clone().normalize().applyQuaternion(inv)
  const lateral=delta*Math.hypot(n.x,n.z)
  let failure
  if(lateral>.25)for(const joint of sections(back)){
    const far=local.y<g.cells[0].b.base+joint.level*3.6?joint.upper:joint.lower
    const ratio=lateral*Math.min(far,2*joint.reduced)/(38.5*joint.links)
    if(ratio>(failure?.ratio??1))failure={joint,ratio}
  }
  return {toe,back,failure}
}
