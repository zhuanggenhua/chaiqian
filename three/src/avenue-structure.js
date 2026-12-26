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

// Length inside an intervening solid, clipped to the actual blast ray.
// A frame surrounding an open window does not protect that opening.
function chord(a,d,{min,max}){
  let enter=0,exit=1
  if(d.x){
    const u=(min.x-a.x)*d.x,w=(max.x-a.x)*d.x
    enter=Math.max(enter,Math.min(u,w));exit=Math.min(exit,Math.max(u,w))
    if(exit<=enter)return 0
  }else if(a.x<min.x||a.x>max.x)return 0
  if(d.z){
    const u=(min.z-a.z)*d.z,w=(max.z-a.z)*d.z
    enter=Math.max(enter,Math.min(u,w));exit=Math.min(exit,Math.max(u,w))
    if(exit<=enter)return 0
  }else if(a.z<min.z||a.z>max.z)return 0
  if(d.y){
    const u=(min.y-a.y)*d.y,w=(max.y-a.y)*d.y
    enter=Math.max(enter,Math.min(u,w));exit=Math.min(exit,Math.max(u,w))
  }else if(a.y<min.y||a.y>max.y)return 0
  return Math.max(0,exit-enter)
}
// The load-bearing frame takes the structural pulse. The more fragile
// finishes behind that frame only receive the transmitted pressure. Read
// every screen before changing HP so cell traversal order cannot open a
// path through a floor or a neighbouring wall in the same explosion.
export function blastMembers(cells,origin,radius,hit,power=.79){
  const set=new Set(cells),losing=[]
  const screens=cells.filter(c=>c.bounds.distanceToPoint(origin)<radius)
  const ray=new V()
  // The 22 m street round was calibrated at .79. Other weapons carry
  // their own yield in addition to their distinct radius.
  const pressure=Math.sqrt(Math.max(0,power)/.79)
  // No point of a cell outside the blast sphere can receive positive
  // pressure. Keep the complete set above for intervening floor checks.
  for(const c of screens){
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
      let loss=pressure*(p===c.slab?179:335)*(1-d/radius)
      if(loss<6)continue
      if(p!==c.slab&&p!==c.pillar){
        const span=ray.subVectors(near,origin).length()
        ray.set(ray.x?1/ray.x:0,ray.y?1/ray.y:0,ray.z?1/ray.z:0)
        let thickness=0
        const x=Math.min(near.x,origin.x),X=Math.max(near.x,origin.x)
        const y=Math.min(near.y,origin.y),Y=Math.max(near.y,origin.y)
        const z=Math.min(near.z,origin.z),Z=Math.max(near.z,origin.z)
        if(span>0)for(const screen of screens){
          const {min,max}=screen.bounds
          if(min.y>Y||max.y<y||min.x>X||max.x<x||min.z>Z||max.z<z)continue
          if(!chord(origin,ray,screen.bounds))continue
          for(const q of screen.members){
            if(!q.alive||q===p)continue
            const depth=chord(origin,ray,q.original)*span
            thickness+=depth*(q.kind==='glass' ? .12 : q===screen.pillar||q===screen.slab ? 1 : .55)
          }
        }
        loss/=1+3.6*thickness
      }
      if(loss>=6)losing.push([p,loss,near])
    }
  }
  for(const [p,loss,near] of losing)hit(p,loss,near)
  return losing.length
}

// Cache per-storey reduced mass and bond capacity. Only the accelerating
// frame and the spin change each step. Tonnes, metres and seconds.
export function sections(cells,prior=[]){
  if(cells.length<2)return []
  const levels=Array.from({length:cells[0].b.levels},()=>({mass:0,first:0,links:0,center:new V(),piers:[]}))
  const present=new Set(cells)
  let total=0,first=0
  for(const c of cells){
    const f=levels[c.k]
    for(const p of c.members)if(p.alive){
      const moment=p.mass*(p.original.min.y+p.original.max.y)*.5
      total+=p.mass;first+=moment;f.mass+=p.mass;f.first+=moment
    }
    if(!c.pillar.alive||!present.has(c.below)||!c.below.slab.alive)continue
    const strengthHere=Math.min(strength(c.pillar),strength(c.below.slab))
    f.links+=strengthHere;f.center.addScaledVector(pos(c.pillar).setY(c.y),strengthHere)
    f.piers.push(c)
  }
  const joints=[]
  let lower=0,lowFirst=0
  for(let k=1;k<levels.length;k++){
    lower+=levels[k-1].mass;lowFirst+=levels[k-1].first
    const upper=total-lower,f=levels[k]
    if(f.links<=0||lower<=0||upper<=0)continue
    const old=prior.find(j=>j.level===k)
    joints.push({level:k,links:f.links,lower,upper,reduced:lower*upper/total,span:(first-lowFirst)/upper-lowFirst/lower,
      center:f.center.divideScalar(f.links),piers:f.piers,damage:old?.damage??0})
  }
  return joints
}

export function bend(g,dt){
  if(dt<=0)return
  if(g.sleeping){g.reaction=0;g.bearingForce.setScalar(0);return}
  // Resolve gravity out of the velocity change. A tilted structure in
  // ballistic flight has no support reaction. Filtering the impulse (not
  // its clipped peak) keeps a short strike visible between solver steps.
  const reaction=g.velocity.clone().sub(g.previousVelocity).divideScalar(9.81*dt).add(up)
  g.bearingForce.lerp(reaction,1-Math.exp(-dt/.08))
  g.reaction=Math.max(0,g.bearingForce.y)
  if(!g.sections.length)return
  const axis=up.clone().applyQuaternion(g.rot)
  const load=g.bearingForce.clone().applyQuaternion(g.rot.clone().invert()).setY(0).negate()
  const lateral=load.length()
  const spin=g.spin.clone().cross(axis).lengthSq()
  let peak=0,broken
  for(const j of g.sections){
    // The bending section is the column width, not the free storey
    // height. Two restrained ends, 145 t axial rating, rectangular
    // section modulus b/6. The spin term loads the same surviving piers.
    const capacity=2*145*.69/6
    const demand=j.reduced/j.links*j.span*(lateral/capacity+spin/(9.81*18))
    if(demand<=1)continue
    j.damage+=dt*Math.min(14,(demand-1)*5)
    if(j.damage>=1&&demand>peak){peak=demand;broken=j}
  }
  if(broken)return {joint:broken,point:broken.center.clone().applyMatrix4(g.transform),
    tilt:Math.acos(T.MathUtils.clamp(axis.y,-1,1))*180/Math.PI,demand:peak,load}
}

// Pick a surviving edge or pier in the *fixed* part of the lot. A seat
// under a whole free-falling stack must not be created out of empty air.
export function seam(g){
  if(g.cells.length<2)return
  let best
  const trySeat=(moving,seat,foot,point,out,span,rating)=>{
    const arm=g.pos.clone().sub(point).dot(out)
    if(arm<.5||point.y>g.pos.y+.5||rating<.04)return
    const score=rating*span*arm/(arm+span)/(1+Math.max(0,point.y-seat.b.base)/3.6)
    if(best&&score<=best.score)return
    best={score,moving,seat,foot,point,rating,axis:up.clone().cross(out).multiplyScalar(span*.45),
      yieldAngle:Math.atan2(.34*rating,Math.max(.9,span*.28)),slip:0}
  }
  for(const c of g.cells){
    if(c.slab.alive)for(const n of c.neighbors){
      if(n.dynamic||!n.slab.alive||!n.supported)continue
      const a=pos(c.slab),b=pos(n.slab)
      const out=a.clone().sub(b).setY(0).normalize()
      trySeat(c.slab,n,false,a.lerp(b,.5),out,Math.abs(out.x)>.5?c.dz:c.dx,
        Math.min(strength(c.slab),strength(n.slab)))
    }
    if(!c.pillar.alive||c.below&&(c.below.dynamic||!c.below.slab.alive||!c.below.supported))continue
    const at=pos(c.pillar).setY(c.y),out=g.pos.clone().sub(at).setY(0).normalize()
    trySeat(c.pillar,c.below??c,!c.below,at,out,.69,
      strength(c.pillar)*(c.below?strength(c.below.slab):(c.bearing??1)))
  }
  return best
}

export function torn(g,dt,soil){
  const s=g.seam,c=s.seat
  if(!s.moving.alive)return 'seat'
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

// A bending break can retain its compressed edge for a while. Pick the
// actual extreme pier in the direction of the transverse load. The joint
// is at the foot of that pier on the slab below it, in building space.
export function compressionSeat(joint,load){
  if(load.lengthSq()<1e-8)return
  const across=Math.abs(load.x)>Math.abs(load.z)?'x':'z'
  let seat,peak=-Infinity
  for(const cell of joint.piers){
    const p=cell.pillar
    if(!p.alive||!cell.below.slab.alive)continue
    const point=pos(p).setY(cell.y)
    const reach=point.clone().sub(joint.center).dot(load)
    if(reach<=peak)continue
    const width=p.original.max[across]-p.original.min[across]
    point[across]+=.5*width*Math.sign(load[across])
    seat={cell,point,width,axis:across==='x'?2:0}
    peak=reach
  }
  return seat
}

// Impact consumes work at the contact patch. The remaining cells may
// still share an unbroken floor. Never pre-slice a fraction of the span.
export function crush(g,point,speed,normal,delta,damage){
  const local=point.clone().applyMatrix4(g.transform.clone().invert())
  const inv=g.rot.clone().invert()
  const radius=T.MathUtils.clamp(speed*.39,1.35,5.2)
  const patch=[]
  let resistance=0
  for(const c of g.cells){
    if(c.bounds.distanceToPoint(local)>radius*1.45)continue
    for(const p of c.members){
      if(!p.alive)continue
      const reach=(p===c.pillar||p===c.slab)?radius:radius*1.45
      const fall=1-p.original.distanceToPoint(local)/reach
      if(fall<=0)continue
      // Failure energy at full HP, in tonne m²/s². A perforated seat
      // absorbs less work than a fresh one at the same approach speed.
      resistance+=fall*strength(p)*p.mass*(p===c.pillar?18:p===c.slab?6:2)
      patch.push({p,fall})
    }
  }
  const work=.5*g.mass*delta*speed
  for(const {p,fall} of patch)damage(p,p.hp*Math.min(1,fall*work/Math.max(.001,resistance)))
  const n=normal.clone().normalize().applyQuaternion(inv)
  const lateral=delta*Math.hypot(n.x,n.z)
  let failure
  const remaining=sections(g.cells,g.sections)
  if(lateral>.25)for(const joint of remaining){
    const far=local.y<g.cells[0].b.base+joint.level*3.6?joint.upper:joint.lower
    const ratio=lateral*Math.min(far,2*joint.reduced)/(38.5*joint.links)
    if(ratio>(failure?.ratio??1))failure={joint,ratio}
  }
  return {remaining,failure,work}
}
