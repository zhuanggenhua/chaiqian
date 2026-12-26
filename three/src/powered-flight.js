import { Vector3 as V, Quaternion as Q, MathUtils } from 'three'

// Bound angular velocity per Bullet step, not per render frame. Contact
// impulses still alter the trajectory and orientation. Only the surviving
// attitude servos try to recover a safe pitch, bank and heading.
function stabilizer(yaw,velocity,side){
  const inv=yaw.clone().invert()
  const travel=velocity.clone().setY(0).applyQuaternion(inv)
  if(travel.lengthSq()<.001)travel.z=1
  travel.normalize()
  const up=new V(0,1,0)
  const axle=new V().crossVectors(up,travel)
  const desired=new Q(),bank=new Q(),error=new Q()
  const rate=new V()
  let t=0
  return (q,w,h)=>{
    t+=h
    const windup=MathUtils.smoothstep(t,0,.48)
    const tuck=MathUtils.smoothstep(t,.78,1.46)
    const angle=.23+.53*windup-.42*tuck
    desired.setFromAxisAngle(axle,angle)
    bank.setFromAxisAngle(travel,-side*(.09+.19*windup-.17*tuck))
    desired.multiply(bank).premultiply(yaw)
    error.copy(q).invert().premultiply(desired).normalize()
    const sign=error.w<0?-1:1
    rate.set(error.x,error.y,error.z).multiplyScalar(2*sign*25)
    rate.addScaledVector(w,-8.6).clampLength(0,14)
    return w.addScaledVector(rate,h).clampLength(0,2.05)
  }
}

// Box centres and sizes are expressed in the same joint-local drawing
// units as the rig. The chest, packs and folded legs form one impact hull.
// Never spawn an extra collider for a part that has already been shot off.
export function poweredHull(unit,physics,velocity,side,yaw,hub){
  const {root,parts}=unit,k=root.scale.x
  const boxes=[]
  function box(x,y,z,w,h,d){
    boxes.push({offset:new V(x,y-5.35,z).multiplyScalar(k),size:new V(w,h,d).multiplyScalar(k)})
  }
  box(0,5.62,.04,3.06,3.15,2.59)
  if(parts.Head.visible)box(0,7.49,-.6,1.19,.91,1.43)
  if(parts.Cannon.visible)box(0,7.48,.36,3.94,1.46,2.89)
  let mass=42
  for(const s of [-1,1]){
    if((s<0?parts.ArmL:parts.ArmR).visible){
      box(s*1.94,5.63,-.23,1.21,2.86,1.65)
      mass+=11
    }
    if(parts.Legs.visible){
      box(s*.91,3.11,-.45,1.29,2.59,1.74)
      mass+=9
      if(unit.hp[s<0?'LegL':'LegR']){
        box(s*.93,1.42,.27,1.28,2.54,1.94)
        mass+=8
      }
    }
  }
  const spin=new V(velocity.z,0,-velocity.x).normalize().multiplyScalar(1.41)
  const body=physics.add({pos:hub,rot:yaw,mass,articulated:true,boxes,velocity,spin})
  body.stabilize=stabilizer(yaw,velocity,side)
  return body
}

export function braceLinks(parts){
  const joints=[]
  const target=new Q()
  function servo(node,s,kind){
    if(node)joints.push({node,s,kind,start:node.quaternion.clone()})
  }
  for(const s of [-1,1]){
    const arm=s<0?parts.ArmL:parts.ArmR
    if(arm.visible){
      servo(arm,s,'shoulder')
      servo(arm.getObjectByName('Elbow'),s,'elbow')
    }
    if(!parts.Legs.visible)continue
    const hip=parts.Legs.children.find(o=>o.name==='Hip'&&o.position.x*s>0)
    servo(hip,s,'hip')
    if(!hip.getObjectByName('Knee').visible)continue
    servo(hip.getObjectByName('Knee'),s,'knee')
    servo(hip.getObjectByName('Ankle'),s,'ankle')
  }
  function pose(age,grounded,side,saved,plant){
    const tuck=MathUtils.smoothstep(age,0,.32)*(1-MathUtils.smoothstep(age,.8,1.42))
    const compress=MathUtils.smoothstep(grounded,0,.16)
    const brace=MathUtils.smoothstep(age,0,.17)
    for(const {node,s,kind,start} of joints){
      const leg=kind==='hip'||kind==='knee'||kind==='ankle'
      const lead=s===side?1:0
      // The leading knee folds first. The opposite leg extends to arrest
      // the fall, then both feet take weight before the torso straightens.
      const flex=.53+tuck*(.32+.38*lead)
      const hip=.5*flex+.09+(lead-.5)*(.19+.17*tuck)
      const command={
        hip:[hip,0,s*(.07+.045*tuck)],
        knee:[-flex,0,0],
        ankle:[flex-hip,-s*.12,0],
        shoulder:[-.14+.24*tuck-.16*compress,0,s*(.16+.13*tuck+.09*compress)],
        elbow:[.48+.26*tuck-.24*compress,0,0]
      }[kind]
      const resume=leg?plant:MathUtils.smoothstep(grounded,.43,1.12)
      if(resume>=1)continue
      const q=node.quaternion.clone()
      saved.push({node,p:node.position.clone(),q})
      node.rotation.set(...command)
      target.copy(node.quaternion)
      node.quaternion.copy(start).slerp(target,brace).slerp(q,resume)
    }
  }
  return pose
}
