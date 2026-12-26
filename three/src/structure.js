import {avenue} from './avenue-light.js'
import {makeAvenueProps} from './avenue-props.js'
import {parcels,parcelMass,updateFoundation,bearing,lotBoxes,blastMembers,sections,bend,seam,torn,crush,compressionSeat} from './avenue-structure.js'
import {makeLandmark} from './landmark.js'
import {shaftsFor} from './shafts.js'
import * as T from 'three'
import {makeSight} from './sight.js'
import {makeFracture} from './fracture.js'
import {discardPatch,punch,rayPart} from './perforation.js'
import {H, dress, makeMaterials, syncMember, scorch} from './facade.js'

const V=T.Vector3, M=T.Matrix4, B=T.Box3
const unit=new V(1,1,1)
const center=p=>p.bounds.getCenter(new V())
const position=c=>new V(c.x,c.y+H/2,c.z)
const massOf=c=>c.b.parcel?parcelMass(c):(c.slab.alive?7:0)+(c.pillar.alive?2:0)+c.members.filter(p=>p.alive).length*.18
const alive=c=>c.members.some(p=>p.alive)
const adjacent=(a,b)=>Math.abs(a.i-b.i)+Math.abs(a.j-b.j)+Math.abs(a.k-b.k)===1

// A vertical joint needs a slab below and a column or wall above.
// Adjoining intact plates share their edge. Debris cannot bridge a hole.
function connected(cells){
  const pending=new Set(cells.filter(alive)), groups=[]
  while(pending.size){
    const start=pending.values().next().value
    pending.delete(start)
    const stack=[start]
    for(const c of stack){
      const add=n=>{if(pending.delete(n))stack.push(n)}
      if(c.slab.alive){
        for(const n of c.neighbors)if(n.slab.alive)add(n)
        const above=c.b.cells[c.id+16]
        if(above&&(above.pillar.alive||!c.b.parcel&&above.members.some(p=>p.alive&&p.kind==='wall')))add(above)
      }
      if(c.below?.slab.alive&&(c.pillar.alive||!c.b.parcel&&c.members.some(p=>p.alive&&p.kind==='wall')))add(c.below)
    }
    groups.push(stack)
  }
  return groups
}

function build(x,z,levels,w,d,style,mats,section,base=0,parcel=null) {
  const b={x,z,levels,style,base,parcel,section,service:!section,cells:[],group:new T.Group(),cooldown:0,dirty:false}
  b.bounds=new B(new V(x-w/2-1,base,z-d/2-1),new V(x+w/2+1,base+levels*H+2,z+d/2+1))
  for(let k=0;k<levels;k++)for(let j=0;j<4;j++)for(let i=0;i<4;i++){
    const id=b.cells.length
    b.cells.push({id,b,i,j,k,x:x+(i-1.5)*w/4,z:z+(j-1.5)*d/4,y:base+k*H,dx:w/4,dz:d/4,
      members:[],below:b.cells[id-16],dynamic:null})
  }
  for(const c of b.cells)c.neighbors=b.cells.filter(n=>n.k===c.k&&adjacent(n,c))
  dress(b,mats)
  b.members=b.cells.flatMap(c=>c.members)
  for(const p of b.members)b.bounds.union(p.bounds)
  for(const p of b.members)p.original=p.bounds.clone()
  if(parcel){
    // Only fixed cells bear a static seat, so these original row bounds
    // remain conservative after detachment. Include cantilevered panels.
    b.bearingRows=[]
    for(const c of b.cells){
      if(c.i===0)b.bearingRows.push({bounds:new B(),cells:[]})
      const row=b.bearingRows.at(-1)
      c.bounds=new B()
      for(const p of c.members)c.bounds.union(p.bounds)
      row.cells.push(c)
      row.bounds.union(c.bounds)
    }
  }
  return b
}

// Carry upper-floor weight down each shaft. A surviving slab can bridge one bay,
// transferring the missing reaction into the nearest standing columns.
export function support(b){
  const lost=new Set(), stressed=[]
  let worst=1,bearing=false
  for(const c of b.cells){
    if(c.dynamic||c.vacant)continue
    c.weight=massOf(c)/9
    const seat=(b.levels+1)*1.47*c.pillar.hp/c.pillar.max*(c.bearing??1)
    c.supported=c.pillar.alive&&(c.k!==0||!b.parcel||seat>=c.weight)&&(c.below?(!c.below.dynamic&&c.below.supported&&c.below.slab.alive):!c.undercut)
    if(!c.k&&c.supported)bearing=true
  }
  for(let k=b.levels-1;k>=0;k--){
    const layer=b.cells.slice(k*16,k*16+16).filter(c=>!c.dynamic&&!c.vacant&&(!b.parcel||alive(c)))
    for(const c of layer){
      if(c.supported)continue
      const links=c.neighbors.filter(n=>!n.dynamic&&n.supported&&n.slab.alive)
      const capacity=links.length*.57*c.slab.hp/c.slab.max
      if(!c.slab.alive||c.weight>capacity){
        if(alive(c))lost.add(c)
        if(capacity>0)worst=Math.max(worst,c.weight/capacity)
      }else for(const n of links)n.weight+=c.weight*1.35/links.length
    }
    for(const c of layer)if(c.supported){
      // A row which has lost transverse bracing for several storeys
      // buckles well before the same posts in an intact frame.
      let freeX=0,freeZ=0
      for(let u=c;!b.parcel&&u&&!u.dynamic&&u.supported;u=b.cells[u.id+16]){
        const braces=u.neighbors.filter(n=>!n.dynamic&&n.supported&&n.slab.alive&&u.slab.alive)
        if(freeX===u.k-k&&!braces.some(n=>n.i!==u.i))freeX++
        if(freeZ===u.k-k&&!braces.some(n=>n.j!==u.j))freeZ++
        if(Math.max(freeX,freeZ)<=u.k-k)break
      }
      const unbraced=Math.max(0,Math.max(freeX,freeZ)-2)
      const capacity=(b.levels+1)*1.47*c.pillar.hp/c.pillar.max*(c.bearing??1)/(1+.21*unbraced*unbraced)
      c.utilization=c.weight/capacity
      if(c.utilization>1){
        if(b.parcel){worst=Math.max(worst,c.utilization);lost.add(c);continue}
        stressed.push(c)
      }
      if(c.below)c.below.weight+=c.weight
    }
  }
  // A detached lower bay cannot suspend a stack above it by its cladding.
  for(const c of b.cells)if(!c.dynamic&&c.below&&(lost.has(c.below)||!b.parcel&&c.below.dynamic)&&alive(c))lost.add(c)
  return {groups:connected([...lost]),stressed,worst,bearing}
}

export function makeDistrict(parent,physics,fx,impact){
  const landmark=makeLandmark(parent,physics,fx)
  const mats=makeMaterials(), buildings=[], clusters=new Set(), folds=new Set()
  const sight=makeSight(mats,buildings)
  const props=avenue?makeAvenueProps(parent,physics,fx):null
  const stats={bodyStrikes:0,bodyBroken:0,detached:0,secondary:0,shattered:0,
    lots:0,members:0,bays:0,flexures:0,shears:0,seams:0,bearingBreaks:0,buildingContacts:0,rehits:0,shardRehits:0,foundationLoss:0,largest:0,sequence:[]}
  const tempSize=new V()
  let clock=0,serial=0
  function event(type,data){
    const item={type,t:+clock.toFixed(3),...data}
    stats.sequence.push(item)
    return item
  }
  const root=new T.Group()
  parent.add(root)
  const shards=new T.Group()
  const rubble=makeFracture(shards,parent)
  const soil=shaftsFor(parent)
  soil.onChange(()=>{
    for(const b of buildings){
      if(b.parcel){
        const prior=b.foundation
        updateFoundation(b,soil,mats[0])
        if(prior!==b.foundation)b.dirty=true
      }
      for(const c of b.cells){
        if(c.k||c.dynamic)continue
        if(b.parcel){
          const support=bearing(c,soil)
          if(support!==(c.bearing??1)){
            if(!support)stats.foundationLoss++
            c.bearing=support;c.undercut=!support;b.dirty=true
          }
          continue
        }
        const undercut=soil.contains(c.x,c.z)&&soil.floorAt(c.x,c.z)<c.y-.25
        if(undercut!==!!c.undercut){c.undercut=undercut;b.dirty=true}
      }
    }
  })
  function reset(){
    landmark.reset()
    physics.reset()
    for(const b of buildings){
      for(const p of b.members)for(const part of p.parts)if(part.patch)discardPatch(part)
      b.group.traverse(o=>{if(o.isInstancedMesh){o.dispose();if(b.parcel&&o!==b.pad)o.geometry.dispose()}})
    }
    root.clear();clusters.clear();folds.clear();buildings.length=0
    root.add(shards);rubble.reset()
    for(const key of Object.keys(stats))if(key!=='sequence')stats[key]=0
    clock=serial=stats.sequence.length=0
    // The survey puts the closest apartment blocks beyond the plaza.
    // The tower, skylights and entry pavilions share the landmark solver.
    // These service buildings sit just west of the plaza, beyond the roof edge.
    for(const [u,v,levels,w,d,style] of [[432,646,1,16,11,2],[417,781,2,26,21,3]]){
      const b=build((u-632)*.54925+landmark.center.x,(v-710)*.54925+landmark.center.z,levels,w,d,style,mats,undefined,-3.445)
      sight.bind(b,buildings.length)
      buildings.push(b);root.add(b.group);rebuildFixed(b)
    }
    if(avenue){
      for(const parcel of parcels(landmark.center)){
        const {x,z,w,d,base,lot}=parcel
        const b=build(x,z,lot.floors,w,d,lot.use,mats,undefined,base,parcel)
        sight.bind(b,buildings.length)
        buildings.push(b);root.add(b.group)
        updateFoundation(b,soil,mats[0])
        rebuildFixed(b)
        stats.lots++;stats.members+=b.members.length
        stats.bays+=b.cells.filter(c=>!c.vacant).length
      }
      props.reset()
      console.info('Avenue parcels',stats.lots,'members',stats.members,'bays',stats.bays)
    }
  }
  // One static compound per building. Only rebuild a building whose load path changed.
  function rebuildFixed(b){
    const pos=new V(b.x,0,b.z)
    const boxes=b.parcel?lotBoxes(b.cells.filter(c=>!c.dynamic&&!c.vacant),pos,false).concat(b.baseBoxes):[]
    if(!b.parcel)for(const c of b.cells)if(!c.dynamic){
      if(c.slab.alive)boxes.push({offset:new V(c.x,c.y+H-.17,c.z).sub(pos),size:new V(c.dx-.02,.34,c.dz-.02)})
      if(c.pillar.alive)boxes.push({offset:new V(c.x,c.y+1.63,c.z).sub(pos),size:new V(.69,3.26,.69)})
    }
    b.fixed=physics.replaceFixed(b.fixed,pos,boxes,b)
  }
  function hit(p,amount,point,show=true){
    if(!p.alive)return
    p.hp=Math.max(0,p.hp-amount)
    if(!p.hp){
      p.alive=false;syncMember(p);stats.shattered++
      if(show||!p.cell.b.parcel)fx.cue(p.kind==='glass'?'glass':'crush',point,.84)
      if(p.kind!=='glass')rubble.breakAt(p,point)
      if(show)fx.chips(point, p.kind==='glass'?14:10,p.kind==='glass')
    }else scorch(p)
    if(!p.cell.dynamic&&(['pillar','slab'].includes(p.kind)||p.cell.b.parcel&&!p.alive))p.cell.b.dirty=true
  }
  function spawn(cells,source,from=null,split=false){
    const pos=new V(), boxes=[]
    let mass=0
    for(const c of cells){
      const m=massOf(c)
      if(c.b.parcel){
        for(const p of c.members)if(p.alive)pos.addScaledVector(p.original.getCenter(tempSize),p.mass)
      }else pos.addScaledVector(position(c),m)
      mass+=m
    }
    if(!mass)return
    pos.divideScalar(mass)
    const street=cells[0].b.parcel
    if(street)boxes.push(...lotBoxes(cells,pos,true))
    else for(const c of cells){
      const offset=position(c).sub(pos)
      if(c.pillar.alive)boxes.push({offset:offset.clone(),size:new V(.65,3.45,.65)})
      if(c.slab.alive)boxes.push({offset:offset.clone().add(new V(0,H*.5-.17,0)),size:new V(c.dx-.12,.31,c.dz-.12)})
      if(!c.slab.alive&&!c.pillar.alive)for(const p of c.members)if(p.alive){
        boxes.push({offset:p.original.getCenter(new V()).sub(pos),size:p.original.getSize(new V()).multiplyScalar(.91)})
      }
    }
    const pivot=pos.clone(),velocity=new V(),spin=new V()
    if(from){
      pos.applyMatrix4(from.transform)
      spin.copy(from.spin)
      velocity.copy(from.velocity).add(new V().crossVectors(spin,pos.clone().sub(from.pos)))
    }else if(street){
      if(cells[0].b.blastLoad){
        const arm=pos.clone().sub(source).normalize(),response=1/Math.sqrt(cells.length)
        velocity.copy(arm).multiplyScalar(1.65*response)
        spin.set(arm.z,0,-arm.x).multiplyScalar(.8*response)
      }
    }else{
      // Estimate torque about the remaining support edge, towards the missing face.
      const b=cells[0].b
      const edge=new V(pos.x-b.x,0,pos.z-b.z)
      if(edge.lengthSq()<.5)edge.copy(source).sub(pos).setY(0)
      edge.normalize()
      spin.set(edge.z,0,-edge.x).multiplyScalar(.17+Math.min(.35,4/Math.max(5,pos.y)))
      velocity.copy(edge).multiplyScalar(.68)
      velocity.y=-.3
    }
    const handle=physics.add({pos,boxes,mass,rot:from?.rot,velocity,spin})
    Object.assign(handle,{cells,mass,pivot,age:0,transform:new M(),lastImpact:-1})
    if(street){
      handle.serial=++serial;handle.sections=sections(cells,from?.sections)
      handle.generation=from?from.generation+Number(split):0
      handle.reaction=from?.reaction??0
      handle.bearingForce=from?.bearingForce.clone()??new V()
      handle.previousVelocity=velocity.clone()
      if(from){
        // A change of collision shape cannot erase the impulse that
        // caused it, the existing support load or the age of that load.
        handle.previousVelocity.add(from.previousVelocity).sub(from.velocity)
        handle.age=from.age
        handle.lastImpact=from.lastImpact
      }
      stats.largest=Math.max(stats.largest,cells.length)
      event('release',{id:serial,from:from?.serial??null,site:street.lot.x,bays:cells.length})
    }
    clusters.add(handle)
    for(const c of cells){
      c.dynamic=handle
      if(!from)for(const member of c.members)if(member.alive)scorch(member)
    }
    sync(handle)
    return handle
  }
  function sync(g){
    g.transform.compose(g.pos,g.rot,unit).multiply(new M().makeTranslation(-g.pivot.x,-g.pivot.y,-g.pivot.z))
    g.bounds??=new B()
    g.bounds.makeEmpty()
    for(const c of g.cells)for(const p of c.members)if(p.alive){
      syncMember(p,g.transform)
      p.bounds.copy(p.original).applyMatrix4(g.transform)
      g.bounds.union(p.bounds)
    }
  }
  function replaceBody(g,point,pieces){
    clusters.delete(g)
    physics.remove(g)
    for(const c of g.cells)c.dynamic=null
    for(const cells of pieces)spawn(cells,point,g,pieces.length>1)
    // Replacing the collider of one bay does not release a surviving
    // bearing on another. Reattach it only to its actual moving member.
    const anchor=g.seam?.moving
    const child=anchor?.cell.dynamic
    if(anchor?.alive&&child){
      child.seam=g.seam
      physics.pin(child,g.seam.point,g.seam.axis)
    }else if(anchor)event('unpin',{id:g.serial,reason:'seat'})
  }
  function fracture(g,point,force,rebuild=false){
    if(!clusters.has(g))return
    g.lastImpact=g.age
    const local=point.clone().applyMatrix4(g.transform.clone().invert())
    const hard=force>4, radius=Math.min(8,2.1+force*.38)
    const before=stats.shattered
    for(const c of g.cells)for(const p of c.members){
      if(!p.alive)continue
      const distance=p.original.distanceToPoint(local)
      if(p.kind==='glass'){
        if(distance<radius*1.46)hit(p,100,center(p),true)
        continue
      }
      if(!hard||distance>=radius)continue
      const strength=Math.min(16,force)*(1-distance/radius)
      const amount=strength*({wall:24,pillar:22,slab:14}[p.kind])
      if(amount>8)hit(p,amount,point,false)
    }
    // Propagate a shear break out from the contact patch. Separate islands
    // inherit the old centre-of-mass velocity plus their local spin velocity.
    const crushed=[],rest=[]
    for(const c of g.cells)if(alive(c)){
      const near=hard&&position(c).distanceTo(local)<radius+1.6
      if(near)crushed.push(c)
      else rest.push(c)
    }
    if(!rebuild&&before===stats.shattered&&(!crushed.length||!rest.length))return
    const pieces=[...connected(crushed),...connected(rest)]
    if(pieces.length>1)stats.secondary++
    replaceBody(g,point,pieces)
  }
  function sever(joint,rack,preserve){
    for(const c of joint.piers){
      if(c!==preserve)hit(c.pillar,c.pillar.hp,center(c.pillar),false)
      for(const p of c.members)if(p.alive&&p.kind==='glass')hit(p,32*rack,center(p),false)
    }
  }
  // Folded halves are real Ammo bodies. A surviving compression pier
  // carries their common edge while gravity and impacts rotate the two
  // spans independently. An intervening re-hit can replace either body.
  function bindFold(s){
    const upper=s.cell.dynamic,lower=s.cell.below.dynamic
    if(!upper||!lower||upper===lower||!s.cell.pillar.alive||!s.cell.below.slab.alive)return false
    if(upper===s.upper&&lower===s.lower)return true
    const at=s.point.clone().applyMatrix4(lower.transform)
    const limit=[.03,.03,.03]
    limit[s.axis]=Math.PI*.45
    s.link=physics.link(lower,upper,at,limit.map(a=>-a),limit)
    s.upper=upper;s.lower=lower
    return true
  }
  function checkFolds(){
    for(const s of folds){
      const p=s.cell.pillar,slab=s.cell.below.slab
      const joined=bindFold(s)
      const angle=s.upper.rot.angleTo(s.lower.rot)
      if(angle>s.maximum){
        s.maximum=angle
        s.record.maxAngle=+T.MathUtils.radToDeg(angle).toFixed(2)
      }
      const rating=Math.min(p.hp/p.max,slab.hp/slab.max)
      // Opening across the pier at this angle consumes the remaining
      // depth of its slab seat. Shortening either seat weakens the fold.
      const depth=slab.original.max.y-slab.original.min.y
      if(joined&&2*s.width*Math.sin(angle*.5)<depth*rating)continue
      physics.unlink(s.link)
      folds.delete(s)
      event('tear',{id:s.id,level:s.cell.k,angle:+T.MathUtils.radToDeg(angle).toFixed(2),
        reason:joined?'opening':'seat'})
      if(!joined)continue
      const point=s.point.clone().applyMatrix4(s.upper.transform)
      hit(p,p.hp,point,false)
      fx.cue('crush',point,.75)
      fx.dust(point,1.65)
      replaceBody(s.upper,point,connected(s.upper.cells))
    }
  }
  function carryLoads(contacts,dt){
    const loads=new Map()
    for(const {a,b,seats} of contacts){
      if(!seats)continue
      const fixed=a.building?a:b
      for(const {point,impulse,closing} of seats){
        const blow=closing>.85,energy=.5*impulse*closing
        const radius=blow?T.MathUtils.clamp(.36+.034*Math.sqrt(energy),.38,2.35):.55
        for(const row of fixed.building.bearingRows){
          if(row.bounds.distanceToPoint(point)>=radius)continue
          for(const c of row.cells){
            if(c.vacant||c.dynamic||c.bounds.distanceToPoint(point)>=radius)continue
            for(const p of c.members){
              if(!p.alive)continue
              const fall=1-p.bounds.distanceToPoint(point)/radius
              if(fall<=0)continue
              const limit=p===c.slab?42:p===c.pillar?145:9
              let load=loads.get(p)
              if(!load){load={loss:0,reaction:0,point};loads.set(p,load)}
              if(blow)load.loss+=Math.min(240,energy*36/limit)*fall
              else load.reaction+=impulse*fall/(9.81*dt*limit)
            }
          }
        }
      }
    }
    for(const [p,{loss,reaction,point}] of loads){
      const amount=loss+Math.min(310,90*Math.max(0,reaction-1))*dt
      if(amount<.01)continue
      hit(p,amount,point,false)
      p.cell.b.lastPoint=point
      if(!p.alive)stats.bearingBreaks++
    }
  }
  function streetImpact(g,other,point,normal,impulse,closing){
    const delta=impulse/Math.max(.001,g.mass)
    if(closing<=1.7||delta<=.18)return
    stats.buildingContacts++
    event('impact',{id:g.serial,site:g.cells[0].b.parcel.lot.x,other:other?.serial??null,
      bays:g.cells.length,impulse:+impulse.toFixed(3),speed:+closing.toFixed(3)})
    // Meter physical contact dust per site. A wall scrape must not
    // silence a floor strike just because its sound is still playing.
    const plume=fx.contactDust?.(point,{normal,impulse,closing,ground:!!other?.ground,
      concrete:!!(other?.building||other?.sections),bays:g.cells.length,center:g.pos})
    if(g.age-g.lastImpact>.25){
      g.lastImpact=g.age
      const energy=Math.min(1,closing*Math.sqrt(impulse)/60)
      fx.cue('rubble',point,energy)
      if(!plume)fx.dust(point,1.1+energy*4.9)
      fx.chips(point,18,false)
      impact(point,energy)
    }
    const hard=g.cells.length===1?closing>7.4&&delta>1.6:
      closing>2.55+Math.min(g.generation,3)*.96&&delta>.32
    if(!hard)return
    const before=stats.shattered
    const {remaining,failure}=crush(g,point,closing,normal,delta,(p,hp)=>hit(p,hp,center(p),false))
    g.sections=remaining
    // A contact patch that has already severed a span cannot transmit
    // the same impulse a second time through the disconnected frame.
    const separated=before!==stats.shattered?connected(g.cells):null
    if(failure&&(!separated||separated.length===1)){
      const {joint,ratio}=failure
      const edge=joint.center.clone().applyMatrix4(g.transform)
      sever(joint,Math.min(1,(ratio-1)*.65))
      stats.shears++
      event('shear',{id:g.serial,level:joint.level,ratio:+ratio.toFixed(3)})
      fx.cue('crush',edge,.92)
    }
    if(before===stats.shattered)return
    const parts=separated&&separated.length!==1?separated:connected(g.cells)
    if(parts.length>1)stats.secondary++
    replaceBody(g,point,parts)
  }
  function evaluate(b){
    b.dirty=false
    const {groups,stressed,worst,bearing}=support(b)
    if(b.parcel&&groups.length&&bearing&&!b.pending){
      b.pending=b.dirty=true
      b.cooldown=T.MathUtils.clamp(.22/Math.sqrt(worst),.055,.22)
      rebuildFixed(b)
      return
    }
    b.pending=false
    const source=b.lastPoint||new V(b.x,0,b.z)
    // Failed floors fracture along damaged bays. Keep adjacent intact
    // members together until bending or a second impact separates them.
    const islands=[]
    for(const cells of groups){
      if(b.parcel||cells.length<15){islands.push(cells);continue}
      const pending=new Set(cells)
      while(pending.size){
        const seed=pending.values().next().value
        const patch=[seed]
        pending.delete(seed)
        const capacity=4+((seed.id*17+Math.round(Math.abs(b.x)))%9)
        for(const c of patch){
          const adjacent=[...c.neighbors,c.below,b.cells[c.id+16]].filter(Boolean)
          adjacent.sort((a,b)=>position(a).distanceToSquared(source)-position(b).distanceToSquared(source))
          for(const n of adjacent){
            if(!pending.has(n)||patch.length>=capacity)continue
            if(n.k!==c.k&&(!c.pillar.alive||!n.pillar.alive||Math.abs(n.k-seed.k)>1))continue
            pending.delete(n);patch.push(n)
          }
        }
        islands.push(...connected(patch))
      }
    }
    const fresh=[]
    for(const cells of islands){
      const group=spawn(cells,source)
      if(group){
        if(b.parcel)fresh.push(group)
        stats.detached+=cells.length
        fx.cue('crush',source)
        fx.dust(position(cells[0]),Math.min(4,cells.length*.65))
      }
    }
    if(stressed.length){
      const weak=stressed.sort((a,b)=>b.utilization-a.utilization)[0]
      hit(weak.pillar,145,center(weak.pillar));fx.dust(center(weak.pillar),2.5)
    }
    for(const g of fresh){
      g.seam=seam(g)
      if(!g.seam)continue
      physics.pin(g,g.seam.point,g.seam.axis)
      stats.seams++
      event('bind',{id:g.serial,seat:g.seam.seat.id,foot:g.seam.foot})
    }
    b.blastLoad=false
    if(groups.length)b.dirty=true
    b.cooldown=b.parcel?.19*Math.sqrt((b.cells[0].dx+b.cells[0].dz)/11):.125
    rebuildFixed(b)
  }
  function blast(point,radius,power=1){
    const affected=new Set()
    props?.blast(point,radius,power)
    if(avenue)stats.shardRehits+=rubble.blast(point,radius,power)
    for(const b of buildings)if(b.bounds.distanceToPoint(point)<radius){
      if(b.parcel){
        const before=stats.shattered
        const struck=blastMembers(b.cells.filter(c=>!c.dynamic&&!c.vacant),point,radius,(p,amount,near)=>{
          hit(p,amount,near,affected.size<6)
          affected.add(p)
        },power)
        if(struck){
          b.lastPoint=point.clone()
          b.blastLoad=true;b.cooldown=0
          event('blast',{site:b.parcel.lot.x,struck,broken:stats.shattered-before})
        }
        continue
      }
      for(const p of b.members){
        if(!p.alive||p.cell.dynamic)continue
        const dist=p.bounds.distanceToPoint(point)
        if(dist>=radius)continue
        const amount=(p.kind==='slab'?179:335)*power*(1-dist/radius)
        if(amount<6)continue
        hit(p,amount,p.bounds.clampPoint(point,new V()),affected.size<6)
        affected.add(p)
      }
      if(b.dirty)b.lastPoint=point.clone()
    }
    for(const g of [...clusters])if(g.bounds.distanceToPoint(point)<radius){
      if(g.sections){
        const local=point.clone().applyMatrix4(g.transform.clone().invert())
        const before=stats.shattered
        const struck=blastMembers(g.cells,local,radius,(p,amount,near)=>{
          hit(p,amount,near.applyMatrix4(g.transform),false);affected.add(p)
        },power)
        if(struck){
          stats.rehits++
          event('rehit',{id:g.serial,struck,broken:stats.shattered-before})
          const blast=g.pos.clone().sub(point)
          const speed=3.1*Math.max(.1,1-g.bounds.distanceToPoint(point)/radius)
          blast.y+=.4;blast.normalize().multiplyScalar(speed)
          if(g.seam){physics.unpin(g);g.seam=null}
          physics.kick(g,blast,point)
          if(stats.shattered>before)replaceBody(g,point,connected(g.cells))
          else g.sections=sections(g.cells,g.sections)
        }
        continue
      }
      for(const c of g.cells)for(const p of c.members)if(p.alive&&p.bounds.distanceToPoint(point)<radius*.52)hit(p,155,center(p),false)
      fracture(g,point,9,true)
    }
    return affected.size+landmark.blast(point,radius)+landmark.blocks.blast(point,radius,power)
  }
  function trace(ray,max=200){
    const hits=landmark.trace(ray,max)
    landmark.blocks.trace(ray,max,hits)
    props?.trace?.(ray,max,hits)
    function test(p){
      if(!p.alive||!ray.intersectsBox(p.bounds))return
      const t=p.cell.dynamic?.transform
      const local=t?ray.clone().applyMatrix4(t.clone().invert()):ray
      let best=null
      for(const part of p.parts){
        const pt=rayPart(local,part)
        if(pt&&(!best||local.origin.distanceToSquared(pt)<local.origin.distanceToSquared(best)))best=pt
      }
      if(!best)return
      if(t)best.applyMatrix4(t)
      const distance=best.distanceTo(ray.origin)
      if(distance<=max)hits.push({point:best,distance,p})
    }
    for(const b of buildings)if(ray.intersectsBox(b.bounds))for(const p of b.members)if(!p.cell.dynamic)test(p)
    for(const g of clusters)if(ray.intersectsBox(g.bounds))for(const c of g.cells)for(const p of c.members)test(p)
    return hits.sort((a,b)=>a.distance-b.distance)
  }
  function laser(hits,ray){
    const changed=new Set()
    for(const {p,point} of hits){
      if(p.streetProp){props.damage(p.streetProp,point,1);continue}
      if((p.kind==='glass'||p.kind==='wall')&&punch(p,ray,point)){
        syncMember(p,p.cell.dynamic?.transform)
        if(p.kind==='glass')fx.cue('glass',point)
        fx.chips(point,16,p.kind==='glass')
        hit(p,p.max*.22,point)
      }else hit(p,p.kind==='pillar'?155:119,point)
      p.cell.b.lastPoint=point.clone()
      if(p.cell.dynamic)changed.add(p.cell.dynamic)
      if(p.kind!=='glass')fx.dust(point,1.2)
    }
    for(const g of changed)replaceBody(g,g.pos,connected(g.cells))
  }
  // Distance to the swept ray segment in the building frame. Dynamic
  // sections also use their local geometry, so a rotated panel can be cut.
  function sweep(ray,range,seen){
    const moved=new Set(),impacts=[]
    const streets=[]
    if(props){
      const objects=[]
      props.trace?.(ray,range,objects)
      for(const {p:{streetProp},point} of objects)if(!seen.has(streetProp)){
        seen.add(streetProp);impacts.push(point)
        props.damage(streetProp,point,1)
      }
    }
    landmark.blocks.trace(ray,range,streets)
    for(const {block,point} of streets)if(!seen.has(block)){
      seen.add(block);impacts.push(point)
      landmark.blocks.blast(point,7,.8)
    }
    for(const {tower,point} of landmark.trace(ray,range)){
      if(seen.has(tower))continue
      seen.add(tower);landmark.sever(tower,point)
      impacts.push(point)
      if(tower.kind==='Shaft'||tower.kind==='Diagrid')fx.cutting(point,1.15,true,1)
    }
    const test=(p,local)=>{
      if(!p.alive||seen.has(p))return
      const margin=p.kind==='slab'?1.18:1.62
      const hitBox=p.original.clone().expandByScalar(margin)
      const strike=local.intersectBox(hitBox,new V())
      if(!strike||strike.distanceTo(local.origin)>range)return
      seen.add(p)
      p.original.clampPoint(strike,strike)
      if(p.cell.dynamic){
        moved.add(p.cell.dynamic)
        strike.applyMatrix4(p.cell.dynamic.transform)
      }
      if(p.kind==='pillar'||p.kind==='slab')p.cell.b.lastPoint=strike.clone()
      hit(p,185,strike,false)
      impacts.push(strike)
    }
    for(const b of buildings)if(ray.intersectsBox(b.bounds.clone().expandByScalar(2))){
      for(const p of b.members)if(!p.cell.dynamic)test(p,ray)
    }
    for(const g of clusters)if(ray.intersectsBox(g.bounds.clone().expandByScalar(2))){
      const local=ray.clone().applyMatrix4(g.transform.clone().invert())
      for(const c of g.cells)for(const p of c.members)test(p,local)
    }
    for(const g of moved)replaceBody(g,g.pos,connected(g.cells))
    return impacts
  }
  // The falling rig and the blocks share Bullet. Resolve only the strongest
  // contact per building this frame, so multiple limbs cannot multiply damage.
  function chassisHit(link,block,point,impulse,dt){
    if(block.cooldown>0||link.preSpeed<3.2)return
    const speed=(impulse-58*dt*link.mass)/Math.max(8,link.mass)
    if(speed<2.35)return
    const energy=Math.min(1.65,Math.sqrt(impulse*Math.min(speed,link.preSpeed)/9200))
    const radius=1.45+energy*3.8
    const before=stats.shattered
    let count=0
    for(const p of block.members){
      if(!p.alive||p.cell.dynamic)continue
      const d=p.bounds.distanceToPoint(point)
      if(d>=radius)continue
      const armor=p.kind==='slab'?215:p.kind==='pillar'?265:390
      hit(p,armor*energy*(1-d/radius),p.bounds.clampPoint(point,new V()),count++<2)
    }
    if(!count)return
    stats.bodyStrikes++
    stats.bodyBroken+=stats.shattered-before
    block.lastPoint=point.clone()
    if(block.dirty)evaluate(block)
    block.cooldown=.125
    fx.dust(point,1.2+energy*3)
    fx.cue('crush',point,Math.min(1,energy))
  }
  function update(dt){
    clock+=dt
    for(const b of buildings){
      b.cooldown-=dt
      if(b.dirty&&b.cooldown<=0)evaluate(b)
    }
    // Detached mech limbs also share this physics world.
    rubble.update(dt)
    for(const g of clusters){
      g.preSpeed=g.velocity.length()+g.spin.length()*g.bounds.getSize(tempSize).length()*.5
    }
    if(folds.size)checkFolds()
    const contacts=physics.step(dt)
    const advanced=physics.advanced
    props?.update(contacts)
    landmark.update(dt,contacts)
    for(const g of clusters){
      g.age+=g.sections?advanced:dt
      if(g.age<3||g.velocity.lengthSq()+g.spin.lengthSq()>.00001)sync(g)
    }
    if(avenue&&advanced>0)carryLoads(contacts,advanced)
    let dust=0
    for(const {a,b,point,normal,impulse,closing} of contacts.sort((a,b)=>b.impulse-a.impulse)){
      for(const [g,other] of [[a,b],[b,a]]){
        if(g?.articulated&&other?.building&&!other.removed){
          chassisHit(g,other.building,point,impulse,dt)
          continue
        }
        if(!clusters.has(g))continue
        if(g.sections){
          streetImpact(g,other,point,g===a?normal:normal.clone().negate(),impulse,closing)
          continue
        }
        if(g.age-g.lastImpact<.25||g.age<.065)continue
        const force=Math.max(0,impulse-9.81*dt*g.mass)/Math.max(1,Math.sqrt(g.mass)*2)
        // Static resting loads on a buried slab are not new collisions.
        if(force<1.7||Math.max(g.preSpeed,other?.preSpeed||0)<1.05)continue
        if(dust++<4){
          fx.cue('rubble',point,Math.min(1,force/6))
          fx.dust(point,Math.min(6,1.5+force*.45));fx.chips(point,18,false)
        }
        impact(point,Math.min(1,force/10))
        if(other?.building&&force>3){
          const block=other.building
          block.lastPoint=point.clone()
          for(const p of block.members)if(!p.cell.dynamic&&p.alive&&p.bounds.distanceToPoint(point)<Math.min(4,force*.42)){
            hit(p,force*16,point,false)
          }
        }
        fracture(g,point,force)
      }
    }
    if(advanced>0)for(const g of [...clusters])if(g.sections&&g.age>0){
      const failed=bend(g,advanced)
      g.previousVelocity.copy(g.velocity)
      if(g.seam){
        const reason=torn(g,advanced,soil)
        if(reason){
          physics.unpin(g);g.seam=null
          event('unpin',{id:g.serial,reason})
        }
      }
      if(!failed)continue
      const {joint,point,tilt,demand,load}=failed
      const seat=compressionSeat(joint,load)
      sever(joint,Math.min(1,demand*.7),seat?.cell)
      const parts=seat?[...connected(g.cells.filter(c=>c.k<joint.level)),
        ...connected(g.cells.filter(c=>c.k>=joint.level))]:connected(g.cells)
      stats.flexures++;if(parts.length>1)stats.secondary++
      event('flexure',{id:g.serial,site:g.cells[0].b.parcel.lot.x,bays:g.cells.length,level:joint.level,
        children:parts.length,tilt:+tilt.toFixed(2),ratio:+demand.toFixed(3),height:+point.y.toFixed(2)})
      fx.dust(point,Math.min(5,joint.piers.length))
      fx.cue('crush',point,.92)
      replaceBody(g,point,parts)
      if(seat&&bindFold(seat)){
        seat.id=g.serial;seat.maximum=0
        folds.add(seat)
        seat.record=event('fold',{id:g.serial,level:joint.level,lower:seat.lower.serial,upper:seat.upper.serial,
          pier:seat.cell.id,tilt:+tilt.toFixed(2),maxAngle:0})
      }
    }
    if(folds.size)checkFolds()
  }
  // Sweep the leg, chest and shoulder sections through a step. The skin
  // reaches beyond the load-bearing footprint, allowing glancing scrapes.
  function ram(from,to,k,hp,react,reachHeight=Infinity){
    props?.ram?.(from,to,k)
    const mid=from.clone().lerp(to,.5),reach=k*3.3+from.distanceTo(to)*.5
    const path=from.equals(to)?null:new T.Line3(from,to),probe=new V(),nearest=new V()
    let peeled=0,broken=0,load=0
    const centerOfLoad=new V()
    const moved=new Set()
    function contact(p){
      if(!p.alive)return
      const box=p.bounds
      if(box.max.y<to.y+.18||box.min.y>to.y+k*Math.min(reachHeight,hp.Head?8.2:7.4))return
      const height=(box.min.y-to.y)/k
      const skin=p.kind==='wall'||p.kind==='glass'
      const radius=k*(height<3.2?1.54:height<6.95&&(hp.ArmL||hp.ArmR)?2.55:1.62)
      box.clampPoint(mid,probe)
      // Standing up sweeps height at a single position. Projecting onto a
      // zero-length Line3 divides by zero and contaminates debris and audio.
      if(path)path.closestPointToPoint(probe,true,nearest)
      else nearest.copy(to)
      nearest.y=probe.y
      box.clampPoint(nearest,probe)
      if(nearest.distanceToSquared(probe)>(skin?radius+.42:radius*.81)**2)return
      if(p.cell.dynamic)moved.add(p.cell.dynamic)
      else p.cell.b.lastPoint=probe.clone()
      const weight=p.kind==='pillar'?2:p.kind==='slab'?1:.24
      centerOfLoad.addScaledVector(probe,weight)
      load+=weight
      hit(p,p.hp,probe,peeled+broken<2)
      if(skin)peeled++
      else broken++
      if((skin?peeled:broken)===1)fx.dust(probe,skin?1.3:3.2)
    }
    for(const b of buildings)if(b.bounds.distanceToPoint(mid)<reach)
      for(const p of b.members)if(!p.cell.dynamic)contact(p)
    for(const g of clusters)if(g.bounds.distanceToPoint(mid)<reach)
      for(const c of g.cells)for(const p of c.members)contact(p)
    for(const g of moved)replaceBody(g,g.pos,connected(g.cells))
    if(Math.hypot(to.x-landmark.center.x,to.z-landmark.center.z)<151){
      // Sample the shins, shoulder band and head separately. A sphere as
      // tall as a mech also used to destroy a second building on its flank.
      for(const [height,radius] of [[1.37,1.46],[3.38,1.55],[5.56,hp.ArmL||hp.ArmR?2.21:1.54],[7.32,1.23]]){
        if(height-radius>reachHeight)continue
        const point=to.clone().setY(to.y+height*k)
        const loss=landmark.blast(point,k*radius,true)
        if(loss){broken+=loss;centerOfLoad.addScaledVector(point,loss);load+=loss}
      }
    }
    if(broken)fx.cue('crush',to)
    if(load&&react)react(centerOfLoad.multiplyScalar(1/load),from,to,load)
    return broken?.17:peeled?.045:0
  }
  function occupied(pos,r=2.6,h=7){
    const area=new B(new V(pos.x-r,pos.y+.7,pos.z-r),new V(pos.x+r,pos.y+h,pos.z+r))
    if(landmark.occupied(area))return true
    for(const b of buildings)if(area.intersectsBox(b.bounds)&&b.members.some(p=>p.alive&&!p.cell.dynamic&&p.bounds.intersectsBox(area)))return true
    for(const g of clusters)if(g.bounds.intersectsBox(area)&&g.cells.some(c=>c.members.some(p=>p.alive&&p.bounds.intersectsBox(area))))return true
    return false
  }
  reset()
  return {landmark,buildings,clusters,stats,props,sight,trace,laser,sweep,blast,reset,update,occupied,ram,root}
}
