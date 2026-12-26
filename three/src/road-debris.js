import {Vector3 as V,Quaternion as Q,MathUtils} from 'three'
import {surfaceAt,bounds} from './plaza-limits.js'
import {fracturePaving,measure,halfPlane,clean} from './paving-cuts.js'
import {pavingBatch} from './paving-batch.js'

const up=new V(0,1,0),clamp=MathUtils.clamp
const bin=(i,k)=>i*4096+k
const cell=x=>Math.floor(x/2.5)
const tally=(counts,n)=>{counts[n]=(counts[n]||0)+1}
function inside(ring,x,z){
  for(const a of ring)if((x-a.x)*a.nx+(z-a.z)*a.nz>1e-6)return false
  return true
}

// Resolve the actual closest point on the extruded perimeter, including
// the empty corners that a bounding box would incorrectly count as hits.
function nearest(part,local){
  const x=local.x,z=local.z
  local.y=clamp(local.y,-part.thick*.5,part.thick*.5)
  if(inside(part.ring,x,z))return
  let best=Infinity
  for(const a of part.ring){
    const t=clamp(((x-a.x)*a.dx+(z-a.z)*a.dz)/a.len2,0,1)
    const X=a.x+a.dx*t,Z=a.z+a.dz*t,d=(X-x)**2+(Z-z)**2
    if(d<best){best=d;local.x=X;local.z=Z}
  }
}

export function roadDebris(root,field,rock,fx){
  const mobile=new Set(),resting=new Set(),piles=new Map()
  const air=pavingBatch(root,field,rock,mobile,'飞散路面',true)
  const ground=pavingBatch(root,field,rock,resting,'路面残骸',false)
  const inv=new Q(),rot=new Q(),point=new V(),axis=new V(),work=new V()
  const direction=new V(),local=new V(),upFace=new V(),normal=new V()
  const fresh=()=>({stacked:0,unsupported:0,airHits:0,revived:0,recuts:0,landings:0,
    submerged:0,cuts:[],pulses:[],peakMoving:0,dust:0})
  let stats=fresh(),elapsed=0,impactTime=0,bestForce=0
  const impactSite=new V()
  function report(){
    return {...stats,cuts:stats.cuts.slice(),pulses:stats.pulses.slice(),
      moving:mobile.size,sleeping:resting.size,draws:ground.draws()+air.draws()}
  }
  function reset(){
    stats=fresh()
    mobile.clear();resting.clear();piles.clear()
    air.changed();ground.changed()
    air.update();ground.update()
    elapsed=impactTime=bestForce=0
  }
  function launch(v,section,p,q,velocity,spin,thick,source){
    let r2=0
    const ring=v.map(({x,z})=>({x:x-section.x,z:z-section.z}))
    for(let i=0;i<ring.length;i++){
      const a=ring[i],b=ring[(i+1)%ring.length]
      const dx=b.x-a.x,dz=b.z-a.z,len2=dx*dx+dz*dz,len=Math.sqrt(len2)
      Object.assign(a,{dx,dz,len2,nx:dz/len,nz:-dx/len})
      r2=Math.max(r2,a.x*a.x+a.z*a.z)
    }
    mobile.add({ring,p,q,v:velocity,w:spin,thick,source,area:section.area,bounces:0,
      radius:Math.sqrt(r2+thick*thick*.25),parent:null,keys:[]})
    air.changed()
  }

  // Only supported plates enter the broad phase. Children retain object
  // references, so removing a parent cannot retarget an unrelated slab.
  function park(item,parent){
    mobile.delete(item);resting.add(item)
    item.parent=parent
    item.v.set(0,0,0);item.w.set(0,0,0)
    item.face=new V(0,1,0).applyQuaternion(item.q)
    if(item.face.y<0)item.face.negate()
    item.inverse=item.q.clone().invert()
    const {p,radius:r}=item
    for(let i=cell(p.x-r);i<=cell(p.x+r);i++)for(let k=cell(p.z-r);k<=cell(p.z+r);k++){
      const id=bin(i,k)
      if(!piles.has(id))piles.set(id,new Set())
      piles.get(id).add(item);item.keys.push(id)
    }
    stats.landings++
    if(parent)stats.stacked++
    ground.append(item);air.changed()
  }
  function lift(item){
    for(const id of item.keys){
      const pile=piles.get(id)
      pile.delete(item)
      if(!pile.size)piles.delete(id)
    }
    item.keys.length=0
    item.parent=item.inverse=item.face=null
    resting.delete(item);ground.changed()
    item.bounces=0
  }
  function supports(x,z,from,floor){
    const pile=piles.get(bin(cell(x),cell(z)))
    if(!pile)return null
    let best=null
    for(const item of pile){
      const {p,face:n,thick,inverse,ring}=item
      const h=p.y+(thick*.5-(x-p.x)*n.x-(z-p.z)*n.z)/n.y
      if(h<=floor||h>from+.045)continue
      work.set(x-p.x,h-p.y,z-p.z).applyQuaternion(inverse)
      if(!inside(ring,work.x,work.z))continue
      floor=h;best={floor,item}
    }
    return best
  }
  function recheck(){
    // Parents are inserted before their children. One pass propagates a
    // support loss through the entire pile after either digging or impact.
    for(const item of resting){
      if(item.parent&&resting.has(item.parent))continue
      const {p,face,thick}=item
      const underside=p.y-thick*.5/face.y
      if(field.floorAt(p.x,p.z,underside+.16)>=underside-.14){item.parent=null;continue}
      const contact=supports(p.x,p.z,underside,underside-.14)
      if(contact&&contact.item!==item){item.parent=contact.item;continue}
      lift(item);mobile.add(item);air.changed();stats.unsupported++
    }
  }
  // Deepening an existing cavity can remove a bearing face without
  // changing the surface opening or triggering a road redraw.
  field.onVolume(recheck)
  function split(item,load,at,pulse){
    if(load<.31||item.radius<.64||item.area<.18)return false
    const {ring,p,q,v,w,source,thick}=item
    let x=0,z=0,max=0
    for(let i=0;i<ring.length;i++)for(let j=i+1;j<ring.length;j++){
      const dx=ring[i].x-ring[j].x,dz=ring[i].z-ring[j].z
      const d=dx*dx+dz*dz
      if(d>max){x=dx;z=dz;max=d}
    }
    const span=Math.sqrt(max)
    const aim=work.subVectors(at,p).applyQuaternion(inv)
    const length=Math.max(.001,Math.hypot(aim.x,aim.z))
    x=x/span+.29*aim.x/length;z=z/span+.29*aim.z/length
    const offset=clamp(.18*(aim.x*x+aim.z*z),-.11*span,.11*span)
    const parts=[clean(halfPlane(ring,x,z,offset)),clean(halfPlane(ring,-x,-z,-offset))]
    const sections=parts.map(measure)
    const [a,b]=sections
    if(a.area<.01||b.area<.01)return false
    const error=Math.abs(a.area+b.area-item.area)
    if(error>1e-6)throw Error('路皮二次断裂面积不守恒')
    pulse.areaErrorM2+=error
    const rate=load*2.36/Math.hypot(a.x-b.x,a.z-b.z)
    for(let i=0;i<2;i++){
      const section=sections[i]
      const arm=new V(section.x,0,section.z).applyQuaternion(q)
      // Preserve source UVs and the parent's velocity field. Radial
      // separation sums to zero when weighted by child mass.
      const velocity=new V().crossVectors(w,arm).add(v).addScaledVector(arm,rate)
      launch(parts[i],section,p.clone().add(arm),q.clone(),velocity,w.clone(),thick,
        {x:source.x+section.x,z:source.z+section.z})
      tally(pulse.sides,parts[i].length)
    }
    pulse.recut++
    return true
  }
  function disturb(at,radius){
    const pulse={airborne:0,resting:0,recut:0,sides:{},areaErrorM2:0}
    // Snapshot membership once per hit. Split children are eligible for a
    // second impact in the same frame without receiving this impulse twice.
    for(const item of [...mobile,...resting]){
      if(at.distanceToSquared(item.p)>(radius+item.radius)**2)continue
      inv.copy(item.q).invert()
      point.subVectors(at,item.p).applyQuaternion(inv)
      nearest(item,point)
      point.applyQuaternion(item.q)
      const load=1-work.copy(item.p).add(point).distanceTo(at)/radius
      if(load<=0)continue
      if(resting.has(item)){pulse.resting++;lift(item)}
      else{pulse.airborne++;mobile.delete(item)}
      const speed=Math.sqrt(radius*9.81)*(.32+.62*load)*load*Math.sqrt(.28/item.thick)
      direction.subVectors(item.p,at).normalize().addScaledVector(up,.62).multiplyScalar(speed)
      item.v.add(direction)
      item.w.add(work.crossVectors(point,direction).multiplyScalar(2.4/(item.radius**2+.01)).clampLength(0,12))
      item.bounces=0
      if(!split(item,load,at,pulse))mobile.add(item)
    }
    if(pulse.airborne+pulse.resting){
      stats.pulses.push(pulse)
      stats.airHits+=pulse.airborne;stats.revived+=pulse.resting;stats.recuts+=pulse.recut
      air.changed();recheck()
    }
  }
  function blast(at,radius){
    if(!(radius>0))return
    disturb(at,radius)
    const edit=field.strike(at,radius)
    let s=(Math.round(at.x*53)^Math.imul(Math.round(at.z*73),431)^Math.round(radius*193))>>>0
    const rand=()=>((s=Math.imul(1664525,s)+1013904223>>>0)/4294967296)
    const cut={solidM2:0,pieces:0,sides:{}},jets=[]
    let represented=0
    const area=fracturePaving(edit,ring=>{
      const section=measure(ring)
      const {x,z,area}=section
      represented+=area
      if(area<1e-6)return
      const y=surfaceAt(x,z),p=new V(x,y,z)
      const dx=x-at.x,dz=z-at.z
      const angle=Math.atan2(dz,dx),cx=Math.cos(angle),cz=Math.sin(angle)
      const sector=Math.floor((angle+Math.PI)*4/Math.PI)%8
      const jet=jets[sector]??={area:0,center:new V(),side:new V()}
      jet.area+=area;jet.center.addScaledVector(p,area)
      jet.side.x+=cx*area;jet.side.z+=cz*area
      if(area<.15)return
      const load=clamp(1-p.distanceTo(at)/(radius*1.27),.04,1)
      if(load>.21+.71*rand())return
      let span=0
      for(const a of ring)for(const b of ring)
        span=Math.max(span,(b.x-a.x)**2+(b.z-a.z)**2)
      span=Math.sqrt(span)
      if(area<span*.12)return
      const thick=Math.min(.16+.23*rand(),area/span)
      const energy=Math.sqrt(radius*9.81*load)*(.62+.56*rand())
      const v=new V(cx*(1.08-.52*load),.52+.86*load,cz*(1.08-.52*load)).multiplyScalar(energy)
      const spin=new V(cz+rand()-.5,rand()-.5,-cx+rand()-.5).multiplyScalar(clamp(energy/span*.86,1.3,11))
      normal.set(surfaceAt(x-.25,z)-surfaceAt(x+.25,z),.5,surfaceAt(x,z-.25)-surfaceAt(x,z+.25)).normalize()
      const q=new Q().setFromUnitVectors(up,normal)
      launch(ring,section,p.addScaledVector(normal,-thick*.5),q,v,spin,thick,{x,z})
      cut.solidM2+=area;cut.pieces++;tally(cut.sides,ring.length)
    })
    if(area>0){
      cut.newAreaM2=area;cut.finesM2=area-cut.solidM2;cut.partitionErrorM2=Math.abs(represented-area)
      stats.cuts.push(cut)
      for(const jet of jets)if(jet&&jet.area>.3){
        jet.center.multiplyScalar(1/jet.area);jet.side.normalize()
        fx?.floorDust(jet.center,jet.side,Math.min(radius*.86,Math.sqrt(jet.area)),jet.area*230,2)
        stats.dust++
      }
      fx?.cue('rubble',at,clamp(Math.sqrt(area)/46,.14,.92))
    }
    stats.peakMoving=Math.max(stats.peakMoving,mobile.size)
    air.update();ground.update()
  }
  function move(item,dt){
    const {p,q,v,w,ring,thick}=item
    const oldX=p.x,oldY=p.y,oldZ=p.z
    v.y-=9.81*dt
    p.addScaledVector(v,dt)
    const spin=w.length()
    if(spin>.001)q.premultiply(rot.setFromAxisAngle(axis.copy(w).multiplyScalar(1/spin),spin*dt)).normalize()
    if(p.y+item.radius<bounds.lava){
      mobile.delete(item);air.changed();stats.submerged++;return
    }
    const from=oldY+.08
    let floor=field.floorAt(p.x,p.z,from)
    // A height query limited to the previous Y intentionally ignores roofs,
    // so it cannot catch a sideways crossing of a steep wall. Bracket entry
    // in the same solid field instead of tunnelling underneath intact road.
    // The trilinear volume can differ by a few centimetres from the
    // rendered marching surface. A vertical descent follows that surface;
    // only lateral travel and upward roof strikes need a wall sweep.
    const crossing=v.y>0||Math.abs(p.x-oldX)+Math.abs(p.z-oldZ)>1e-5
    if(crossing&&p.y<0&&p.y>floor+.001&&field.solidAt(p.x,p.y,p.z)){
      let free=0,solid=1
      const dx=p.x-oldX,dy=p.y-oldY,dz=p.z-oldZ
      for(let i=0;i<6;i++){
        const t=(free+solid)*.5
        if(field.solidAt(oldX+t*dx,oldY+t*dy,oldZ+t*dz))solid=t
        else free=t
      }
      p.set(oldX+free*dx,oldY+free*dy,oldZ+free*dz)
      v.x*=-.32;v.z*=-.32
      if(v.y>0)v.y*=-.27
      w.multiplyScalar(.68)
      floor=field.floorAt(p.x,p.z,from)
    }
    if(v.y>=0)return
    if(floor===-Infinity&&p.y<0){
      const crossed=field.floorAbove(p.x,p.y,p.z)
      if(crossed>p.y&&crossed<from+item.radius*2)floor=crossed
    }
    const support=supports(p.x,p.z,from,floor)
    if(support)floor=support.floor
    if(p.y-item.radius>floor)return
    axis.copy(up).applyQuaternion(inv.copy(q).invert())
    let low=Infinity
    for(const a of ring)low=Math.min(low,a.x*axis.x+a.z*axis.z)
    low-=Math.abs(axis.y)*thick*.5
    if(p.y+low>floor)return
    if(support)normal.copy(support.item.face)
    else{
      const dx=field.floorAt(p.x+.25,p.z,floor+1)-floor
      const dz=field.floorAt(p.x,p.z+.25,floor+1)-floor
      normal.set(clamp(-dx,-.28,.28),.25,clamp(-dz,-.28,.28)).normalize()
    }
    const speed=Math.max(0,-v.dot(normal))
    p.y=floor-low+.006
    if(!item.bounces&&speed>1.3){
      const force=speed*speed*item.area*thick
      if(force>bestForce){bestForce=force;impactSite.set(p.x,floor,p.z)}
    }
    v.addScaledVector(normal,speed*1.22).multiplyScalar(.53)
    w.multiplyScalar(.38)
    if(++item.bounces<3&&v.lengthSq()>.6)return
    upFace.copy(up).applyQuaternion(q)
    if(upFace.dot(normal)<0)upFace.negate()
    q.premultiply(rot.setFromUnitVectors(upFace,normal)).normalize()
    p.y=floor+thick*.5/normal.y+.006
    park(item,support?.item??null)
  }
  function step(dt){
    impactTime-=dt
    elapsed+=dt
    if(mobile.size&&elapsed>=1/30-1e-6){
      const n=Math.ceil(elapsed/.04)
      for(let i=0;i<n;i++)for(const item of mobile)move(item,elapsed/n)
      air.update();elapsed=0
    }
    if(!mobile.size)elapsed=0
    ground.update()
    if(impactTime<=0&&bestForce){
      const strength=clamp(Math.sqrt(bestForce)/16,.1,1)
      fx?.cue('debris',impactSite,strength)
      if(strength>.45){fx?.dust(impactSite,1+strength*2);stats.dust++}
      impactTime=.14;bestForce=0
    }
  }
  // Clip a weapon segment against both caps and every side plane. Hits
  // use the live transform even between two uploads of the shared mesh.
  function trace(ray,limit,hits){
    let found=false
    for(const group of [mobile,resting])for(const item of group){
      const {p,q,ring,radius,thick}=item
      if(ray.distanceSqToPoint(p)>radius*radius||p.distanceToSquared(ray.origin)>(limit+radius)**2)continue
      inv.copy(q).invert()
      local.subVectors(ray.origin,p).applyQuaternion(inv)
      direction.copy(ray.direction).applyQuaternion(inv)
      let lo=-Infinity,hi=Infinity
      if(Math.abs(direction.y)>1e-8){
        const a=(-thick*.5-local.y)/direction.y,b=(thick*.5-local.y)/direction.y
        lo=Math.min(a,b);hi=Math.max(a,b)
      }else if(Math.abs(local.y)>thick*.5)continue
      for(const a of ring){
        const side=(local.x-a.x)*a.nx+(local.z-a.z)*a.nz
        const dot=direction.x*a.nx+direction.z*a.nz
        if(dot>1e-8)hi=Math.min(hi,-side/dot)
        else if(dot< -1e-8)lo=Math.max(lo,-side/dot)
        else if(side>0){hi=-Infinity;break}
        if(lo>hi)break
      }
      const t=lo<0?hi:lo
      if(lo>hi||t<0||t>limit)continue
      limit=t;found=true
    }
    if(found)hits.push({distance:limit,point:ray.at(limit,new V()),paving:true})
  }
  return {blast,trace,step,reset,report}
}
