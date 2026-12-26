import {surfaceAt} from './plaza-limits.js'
import { Vector3 as V, Quaternion as Q, MathUtils } from 'three'
import {poweredHull,braceLinks} from './powered-flight.js'

// A live reactor holds the limb drives. Only a disabled chassis hands its
// surviving links to the passive solver.
export function knockdown(unit,physics,velocity,side,shafts){
  const {parts,root}=unit
  const powered=unit.hp.Core>0
  const command=powered?braceLinks(parts):null
  const k=root.scale.x, upper=parts.Core.parent, pelvis=parts.Legs
  const links=[],saved=[]
  const yaw=root.quaternion.clone(), inv=yaw.clone().invert()
  const spin=new V(-1.05,.18,-side*1.28).applyQuaternion(yaw)
  const hub=root.localToWorld(new V(0,5.35,0))
  function piece(node,center,size,mass,parent,lo,hi,extra=0){
    const pos=node.localToWorld(new V(...center))
    const rot=node.getWorldQuaternion(new Q())
    const body=physics.add({pos,rot,articulated:true,mass,
      boxes:[{offset:new V(),size:new V(...size).multiplyScalar(k)}],
      velocity:velocity.clone().add(new V().crossVectors(spin,pos.clone().sub(hub))),
      spin:spin.clone().add(new V(extra,0,extra*.31).applyQuaternion(yaw))})
    if(parent)physics.link(parent.body,body,node.getWorldPosition(new V()),lo,hi)
    const link={node,body,parent}
    links.push(link)
    return link
  }
  let main
  if(powered){
    main={node:root,body:poweredHull(unit,physics,velocity,side,yaw,hub)}
    links.push(main)
  }else{
    main=piece(root,[0,5.35,0],[2.97,4.38,2.42],42)
    for(const s of [-1,1]){
      const arm=s<0?parts.ArmL:parts.ArmR
      if(arm.visible){
        const shoulder=piece(arm,[0,-.56,0],[1.13,1.65,1.3],6,main,[-.84,-.4,-.68],[.96,.4,.68],s*.8)
        piece(arm.getObjectByName('Elbow'),[0,-.88,-.56],[.94,1.99,1.26],5,shoulder,[-.24,-.13,-.12],[1.19,.14,.12],1.8)
      }
      if(!pelvis.visible)continue
      const hip=pelvis.children.find(o=>o.name==='Hip'&&o.position.x*s>0)
      const thigh=piece(hip,[0,-1,0],[1.16,2,1.1],9,main,[-.52,-.22,-.34],[.89,.22,.34],1.1+s*.8)
      if(hip.getObjectByName('Knee').visible)piece(hip.getObjectByName('Knee'),[0,-1.21,-.08],[1.12,2.55,1.48],8,thigh,[-1.02,-.1,-.1],[.48,.1,.1],-1.6)
    }
  }
  const nodes=[upper,pelvis,...links.slice(1).map(l=>l.node)]
  const bind=nodes.map(node=>({node,p:node.position.clone(),q:node.quaternion.clone()}))
  let released=false,age=0,grounded=0,touched=false,unsupported=0,settled=0
  const destination=new V()
  const anchor=new V(),center=new V(0,5.35,0)
  function release(){
    if(released)return
    released=true
    for(const l of links)physics.remove(l.body)
  }
  function restore(){
    for(const {node,p,q} of saved){node.position.copy(p);node.quaternion.copy(q)}
    saved.length=0
  }
  // Recover directly over the support below the physical centre. No sideways
  // rescue onto the road and no snapping from a lower tunnel to its roof.
  const ground=()=>shafts?shafts.floorAt(anchor.x,anchor.z,anchor.y):surfaceAt(anchor.x,anchor.z)
  function apply(dt,terminal){
    age+=dt
    const b=main.body
    let support=null
    if(!released){
      anchor.copy(b.pos)
      for(const {body} of links){
        const h=body.support
        if(h&&!h.other.removed&&h.impulse>(support?.impulse||0))support=h
      }
      // Airborne after a bounce: keep simulating. Allow small gaps between
      // solver contacts but do not start standing without a fresh support.
      // The upper face of a wall fragment can briefly support the hull
      // near the apex. A real elevated landing must carry a settled load.
      const steady=support&&Math.abs(b.velocity.y)<1.8&&b.spin.length()<1.3
      settled=steady?settled+dt:0
      if(support&&!support.other.ground&&settled<.34)support=null
      if(support&&Math.abs(b.velocity.y)<5.8&&b.spin.length()<3.5){
        unsupported=0
        grounded+=dt
      }else if((unsupported+=dt)>.062)grounded=0
      if(support&&grounded>=.27&&!terminal&&!unsupported){
        const y=ground()
        if(Number.isFinite(y)){
          destination.copy(anchor).setY(y)
          release()
        }
      }
    }else grounded+=dt
    const impact=!touched&&age>.18&&!!support&&(
      support.other.ground&&support.impulse>22 || grounded>=.12
    )
    if(impact)touched=true
    const regain=terminal?0:MathUtils.smoothstep(grounded,.27,1.23)
    const weight=1-regain
    const floor=released?destination.y:ground()
    const floorY=Number.isFinite(floor)?floor:anchor.y-5.35*k
    root.position.set(anchor.x,Math.max(floor,anchor.y-5.35*k),anchor.z)
    if(released)root.position.lerp(destination,regain)
    const chassis=inv.clone().multiply(b.rot)
    const pivot=anchor.clone().sub(root.position).applyQuaternion(inv).multiplyScalar(1/k)
    // Rotate about the mass centre through recovery, never about the feet.
    const tilt=new Q().slerp(chassis,weight)
    const base=pivot.lerp(center,regain).sub(center.clone().applyQuaternion(tilt))
    // The rigid impact hull encloses the boots in flight. On descent the
    // ankle targets take over before contact. The chest banks around the
    // hip ring while the existing two-link leg solver carries the load.
    const landing=powered&&pelvis.visible&&(released||grounded>0||b.velocity.y<0&&age>.3)
    const plant=landing?(released||grounded>0?1:1-MathUtils.smoothstep(anchor.y-5.35*k,.05*k,2.65*k)):0
    const ring=new V(0,4.43,0)
    const seated=tilt.clone()
    const livePelvis=pelvis.position.clone()
    for(const {node,p,q} of bind){
      saved.push({node,p:node.position.clone(),q:node.quaternion.clone()})
      if(node===upper||node===pelvis){
        if(node===pelvis&&plant===1)continue
        const live=node.position.clone()
        node.position.lerp(p.clone().applyQuaternion(chassis),weight).add(base)
        if(plant&&node===upper){
          const hinge=livePelvis.clone().add(ring)
          const bank=1-MathUtils.smoothstep(grounded,0,.36)
          seated.identity().slerp(tilt,bank)
          node.position.lerp(live.sub(hinge).applyQuaternion(seated).add(hinge),plant)
          node.quaternion.slerp(chassis.clone().multiply(q),weight*(1-plant))
          node.quaternion.premultiply(new Q().slerp(seated,plant))
        }else{
          node.position.lerp(live,plant)
          node.quaternion.slerp(chassis.clone().multiply(q),weight*(1-plant))
        }
      }else{
        const l=links.find(item=>item.node===node)
        const local=l.parent.body.rot.clone().invert().multiply(l.body.rot)
        if(l.parent===main)local.premultiply((node.parent===upper?bind[0]:bind[1]).q.clone().invert())
        node.quaternion.slerp(local,weight)
      }
    }
    if(command)command(age,grounded,side,saved,plant)
    if((powered||regain>0)&&regain<1&&pelvis.visible){
      root.updateMatrixWorld(true)
      let low=0
      for(const ankle of unit.feet){
        if(ankle.visible&&ankle.parent.visible)for(const z of [-.72,1.16])low=Math.min(low,ankle.localToWorld(new V(0,-.46,z)).y)
        low=Math.min(low,ankle.parent.getWorldPosition(new V()).y-.45*k)
      }
      const raise=Math.max(0,floorY*weight-low)/k*Math.min(1,weight*10,powered?1:regain*12)
      upper.position.y+=raise
      pelvis.position.y+=raise
    }
    return {impact,point:support?.point.clone(),regain,done:regain>=1}
  }
  return {unit,powered,apply,restore,release,get center(){return main.body.pos},get velocity(){return main.body.velocity.clone()},get age(){return age},get grounded(){return grounded},get count(){return links.length}}
}
