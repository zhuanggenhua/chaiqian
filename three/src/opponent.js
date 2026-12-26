import {inPlaza} from './plaza-limits.js'
import {mobility} from './locomotion.js'
import { Box3, Ray, Raycaster, Vector3 } from 'three'

const up = new Vector3(0,1,0)
const walkTime=.68
const priorities=['Core','ArmR','Core','LegL','Head','Core','Cannon','ArmL']

// Try to keep a firing line without walking into an open bore. Walls can
// be shouldered through. Holes cannot, so check the entire stride.
export function response(player,enemy,shafts,district,round,lastMount){
  const from=enemy.root.position, goal=player.root.position
  const toward=goal.clone().sub(from).setY(0)
  const distance=toward.length()
  const range=Math.min(10.4*mobility(enemy),Math.max(0,distance-2.5*(player.root.scale.x+enemy.root.scale.x)))
  const weapon=enemy.hp.Cannon?'gun':enemy.hp.ArmR?'beam':null
  let focus=priorities[(round-1)%priorities.length]
  if(focus==='LegL'&&!player.hp.LegL)focus='LegR'
  const pick=focus!=='Core'&&lastMount&&player.hp[lastMount]?lastMount:focus
  const part=player.hp[pick]?pick:'Core'
  const surface=player.targets[part]
  const destination=from.clone()
  if(range){
    toward.normalize()
    const head=weapon?enemy.port(weapon).sub(from):null
    const center=new Box3().setFromObject(surface).getCenter(new Vector3())
    let best=Infinity
    for(const a of [0,.62,-.62,1.13,-1.13,1.48,-1.48]){
      const delta=toward.clone().applyAxisAngle(up,a).multiplyScalar(range)
      const next=from.clone().add(delta)
      if(!inPlaza(next.x,next.z))continue
      let safe=true
      for(let j=1;j<=12;j++)if(shafts.blocks(from.x+delta.x*j/12,from.z+delta.z*j/12)){
        safe=false
        break
      }
      if(!safe)continue
      let score=Math.abs(a)
      if(weapon){
        const origin=next.clone().add(head)
        const path=new Ray(origin,center.clone().sub(origin).normalize())
        if(district.trace(path,origin.distanceTo(center)).length)score+=2
      }
      if(score<best){best=score;destination.copy(next)}
      if(!a&&!score)break
    }
  }
  return {weapon,part,surface,from:from.clone(),destination,walkTime,trigger:weapon?.95:Infinity}
}

export function aimResponse(enemy,order){
  const {weapon,surface}=order
  surface.updateWorldMatrix(true,true)
  const center=new Box3().setFromObject(surface).getCenter(new Vector3())
  const origin=enemy.support(weapon)
  const dir=center.clone().sub(origin)
  const angle=Math.atan2(-dir.x,-dir.z)-enemy.root.rotation.y
  const yaw=Math.atan2(Math.sin(angle),Math.cos(angle))
  const pitch=Math.atan2(dir.y,Math.hypot(dir.x,dir.z))
  return {arm:weapon==='beam',barrel:weapon==='gun',yaw,pitch,center}
}

export function contactPoint(origin,order){
  const {surface,pose}=order
  const ray=new Raycaster(origin,pose.center.clone().sub(origin).normalize())
  ray.layers.enable(1)
  const hit=ray.intersectObject(surface,true).find(({object})=>{
    for(let node=object;node;node=node.parent)if(!node.visible)return false
    return true
  })
  return hit?.point||pose.center.clone()
}