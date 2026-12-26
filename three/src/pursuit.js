import {surfaceAt,canExcavate,confineTunnel} from './plaza-limits.js'
import {supports} from './locomotion.js'

// Follow the last observed pilot path on this turn. Dig to the target's
// actual elevation first, then remove only the volume swept by the chassis.
function landing(from,goal,k,shafts,district){
  const angle=Math.atan2(goal.x-from.x,goal.z-from.z)
  for(const distance of [6.4*k,8*k,10*k,12*k])for(const turn of [0,1,-1,2,-2,3,-3,4,-4,5,-5,6,-6,7,-7,8]){
    const yaw=angle+turn*Math.PI/8
    const p=from.clone()
    p.x+=distance*Math.sin(yaw);p.z+=distance*Math.cos(yaw)
    p.y=surfaceAt(p.x,p.z)
    if(!canExcavate(p)||p.distanceTo(goal)<5*k||district?.occupied(p,k*1.6,k*6.8))continue
    if([0,k,-k].some(x=>[0,k,-k].some(z=>shafts.contains(p.x+x,p.z+z))))continue
    return p
  }
}

export function pursuit(player,enemy,descend,shafts,district){
  const from=enemy.root.position.clone(),goal=player.root.position
  const delta=goal.clone().sub(from).setY(0)
  const k=enemy.root.scale.x
  const distance=delta.length()
  const weapon=enemy.hp.ArmR?'beam':enemy.hp.Cannon?'gun':null
  const destination=from.clone(),mobile=supports(enemy)>0
  if(mobile&&!descend){
    const site=landing(from,goal,k,shafts,district)
    if(site)destination.copy(site)
    else descend=true
  }else if(mobile){
    const stop=3.42*(player.root.scale.x+k)
    const stride=descend?Math.min(77,distance-stop):0
    if(distance>.01)destination.addScaledVector(delta,stride/distance)
    destination.y=descend?goal.y:surfaceAt(destination.x,destination.z)
  }
  if(descend)confineTunnel(destination,k)
  const vertical=mobile?Math.abs(from.y-destination.y)/57:0
  const lateral=Math.hypot(destination.x-from.x,destination.z-from.z)/36
  const walkTime=vertical+lateral
  return {pursuit:true,descend,from,destination,vertical,walkTime,weapon,
    trigger:weapon?walkTime+.58:Infinity,finish:walkTime+(weapon?1.65:.68),
    surface:player.targets.Core,part:'Core'}
}

export function advancePursuit(order,time,p,shafts,k){
  const {from,destination,vertical,walkTime,descend}=order
  if(!walkTime)return false
  const t=Math.min(walkTime,time)
  if(t<vertical){
    p.copy(from);p.y+=(destination.y-from.y)*t/vertical
  }else if(walkTime>vertical){
    const f=(t-vertical)/(walkTime-vertical)
    p.lerpVectors(from,destination,f)
    p.y=destination.y
    if(!descend){
      // Once clear of the outlet, vault to intact pavement. Keep the drill
      // off during this part of the arc so the landing does not cut a new pit.
      p.y+=k*3.2*f*(1-f)
      return true
    }
  }else p.copy(destination)
  if(!order.lastCut||order.lastCut.distanceToSquared(p)>=12||t===walkTime){
    if(vertical>0&&!order.opened&&(!descend||from.y>=surfaceAt(from.x,from.z)-3)){
      // A dive cuts through the road in stages. For an ascent, the same
      // rounded cut advances upwards until the bit reaches the surface.
      if(descend)shafts.sink(from,k*3.92,p.y,!order.lastCut)
      else if(p.y>surfaceAt(p.x,p.z)-k*9.85)shafts.open(p,k*3.92,false,from.y)
      order.opened=descend?t>=vertical:p.y>surfaceAt(p.x,p.z)-k*9.85
    }
    // A vertical exit uses the same narrow shaft as the pilot. Dragging a
    // horizontal mining envelope up the well would undercut the far lip.
    if(descend&&(t>=vertical||from.y<surfaceAt(from.x,from.z)-3))shafts.drill(p,null,k)
    order.lastCut=p.clone()
  }
  return true
}
