import {outerHeight} from './pearl-survey.js'
import rules from './canton-arena.json'
const {west,east,north,south,webOriginX:ox,webOriginZ:oz,lava}=rules
export const bounds={x:[west+ox,east+ox],z:[north+oz,south+oz],lava}
export const inPlaza=(x,z)=>x>=bounds.x[0]&&x<=bounds.x[1]&&z>=bounds.z[0]&&z<=bounds.z[1]
export const canExcavate=p=>p.y>lava&&inPlaza(p.x,p.z)
export function confineTunnel(p,scale){
  if(p.y>=surfaceAt(p.x,p.z)-5)return
  const halfStance=scale*1.2
  for(const axis of ['x','z'])p[axis]=Math.max(bounds[axis][0]+halfStance,Math.min(bounds[axis][1]-halfStance,p[axis]))
}

// Original survey profile in local metres, shared by the uncut pavement,
// rock lip, weapon rays and pilot foot contacts.
export const xs=[west,-132,-112,-96,-92,-74,94,96,108,123,east].map(x=>x+ox)
export const zs=[north,-119,-104,-80,-64,-58,125,156,192,220,374,south].map(z=>z+oz)
const sat=x=>Math.min(1,Math.max(0,x))
function profile(x,z){
  x-=ox;z-=oz
  const edge=-96+4*sat((z-192)/28)
  const skirt=sat(Math.max((edge-x)/(edge+112),(x-108)/15,(-z-104)/15))
  const lane=-2.416*sat((-74-x)/18)-2.462*sat((x-94)/14)
  const grade=(lane+(-3.14-lane)*sat((-z-80)/24))*(1-skirt)-5.10*skirt
  return z>=south?Math.round(grade*512)/512:grade
}
const heights=xs.map(x=>zs.map(z=>profile(x,z)))
export function surfaceAt(x,z){
  if(!inPlaza(x,z)){
    const surveyed=outerHeight(x,z)
    if(surveyed!==undefined)return surveyed
  }
  let a=1,b=1
  while(a<xs.length-1&&x>xs[a])a++
  while(b<zs.length-1&&z>zs[b])b++
  const u=sat((x-xs[a-1])/(xs[a]-xs[a-1])),v=sat((z-zs[b-1])/(zs[b]-zs[b-1]))
  const lo=heights[a-1],hi=heights[a]
  const level=u+v<1?lo[b-1]*(1-u-v)+hi[b-1]*u+lo[b]*v:hi[b]*(u+v-1)+hi[b-1]*(1-v)+lo[b]*(1-u)
  return level===0?0:level
}
// A final 3D step can leave a sub-millimetre residue after the distance
// calculation. Budget, movement and HUD agree on a spent turn.
export function spendRange(budget,travel){
  const left=budget-travel
  return left>.001?left:0
}
export function moveOnGrade(p,floor,dt,down){
  // Deep openings have no virtual support. A sealed pit can only catch
  // the pilot at the actual lower surface, while open shafts reach lava.
  if(p.y<=floor+.02){p.y=floor;return 0}
  const velocity=down+28*dt
  p.y=Math.max(floor,p.y-velocity*dt)
  return p.y===floor?0:velocity
}
