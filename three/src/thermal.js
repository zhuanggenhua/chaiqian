import {Box3,Vector3,Ray} from 'three'
import {bounds,inPlaza,moveOnGrade} from './plaza-limits.js'

const {lava}=bounds
const probe=new Vector3(),box=new Box3()
function section(mesh,unit){
  for(let node=mesh;node&&node!==unit.root;node=node.parent){
    const id=node.userData.part
    if(id)return id==='Legs'?'Core':id
  }
}
// The thermal interface is exactly the horizontal mesh on the bottom.
export function penetration({x,y,z}){
  return inPlaza(x,z)?lava-y:-Infinity
}
export function hotPlates(unit){
  const plates=[]
  unit.root.updateWorldMatrix(true,true)
  unit.root.traverseVisible(mesh=>{
    if(!mesh.isMesh||!mesh.geometry?.attributes.position)return
    const id=section(mesh,unit)
    if(!id||!unit.hp[id])return
    const geometry=mesh.geometry
    if(!geometry.boundingBox)geometry.computeBoundingBox()
    box.copy(geometry.boundingBox).applyMatrix4(mesh.matrixWorld)
    if(box.min.y>=lava)return
    const vertices=geometry.attributes.position
    let depth=-1,point
    for(let i=0;i<vertices.count;i++){
      probe.fromBufferAttribute(vertices,i).applyMatrix4(mesh.matrixWorld)
      const d=penetration(probe)
      if(d<=0||d<=depth)continue
      depth=d
      if(!point)point=new Vector3()
      point.copy(probe)
    }
    if(!point)return
    const level=lava
    const band=point.clone().setY(Math.min(level,box.max.y))
    plates.push({id,mesh,depth,point,band,level,exposed:box.max.y>=level-2.2})
  })
  return plates
}

export function settleChassis(u,shafts,dt){
  const p=u.root.position
  const floorAt=point=>shafts.floorAt(point.x,point.z,p.y+2.5)
  let floor=floorAt(p)
  if(!Number.isFinite(floor)||shafts.contains(p.x,p.z)){
    const stance=u.feet.filter(ankle=>ankle.visible&&ankle.parent.visible)
    if(stance.length){
      floor=-Infinity
      for(const ankle of stance)floor=Math.max(floor,floorAt(ankle.getWorldPosition(probe)))
    }
  }
  if(Number.isFinite(floor)&&floor>lava){
    u.downSpeed=moveOnGrade(p,floor,dt,u.downSpeed)
    return
  }
  const level=lava
  if(p.y>level){
    u.downSpeed+=9.81*dt
    p.y=Math.max(level,p.y-u.downSpeed*dt)
    return
  }
  const drag=1.75,terminal=9.81/drag,excess=u.downSpeed-terminal,decay=Math.exp(-drag*dt)
  p.y-=terminal*dt+excess*(1-decay)/drag
  u.downSpeed=terminal+excess*decay
}

// Match the UE recovery camera above the active contact band. Probe the
// ceiling and then the lateral boom, so a shaft is not treated as open sky.
export function watchImmersion(unit,camera,bore){
  const p=unit.root.position,k=unit.root.scale.x/9.2,level=lava
  const focus=p.clone().setY(Math.max(level+1.5,p.y+40.7*k))
  function extend(from,delta){
    const length=delta.length(),direction=delta.normalize()
    const hit=bore.trace(new Ray(from,direction),length)
    return from.clone().addScaledVector(direction,hit?Math.max(0,hit.distance-.7):length)
  }
  const rise=Math.max(level+59,p.y+108*k)-focus.y
  const pivot=extend(focus,new Vector3(0,rise,0))
  const eye=extend(pivot,new Vector3(-8.1,0,-21.4).applyQuaternion(unit.root.quaternion))
  camera.fov=2*Math.atan(Math.tan(47*Math.PI/180)/camera.aspect)*180/Math.PI
  camera.clearViewOffset()
  camera.position.copy(eye)
  camera.lookAt(focus)
  camera.updateMatrixWorld()
}

export function expose(unit,slot,pool,fx,dt,damage){
  const zones=new Map(),center=new Vector3()
  let count=0
  for(const plate of hotPlates(unit)){
    const {id,mesh,depth,band,level,exposed}=plate
    // Each visibly heated piece carries its own mask. Only the deepest
    // sample of an HP zone contributes to its damage during this step.
    unit.wear.heat(mesh,id,band,depth,dt)
    if(exposed){center.add(band);center.y+=level-band.y;count++}
    if(!zones.has(id)||zones.get(id).depth<depth)zones.set(id,plate)
  }
  if(count)center.multiplyScalar(1/count)
  pool.disturb(slot,center,count)
  const previous=unit.immersions
  unit.immersions=zones
  if(!zones.size)return
  if(!previous.size)fx.cue('magma',zones.values().next().value.point)
  unit.steamDelay-=dt
  if(count&&unit.steamDelay<=0){
    for(const {band,level,exposed} of zones.values())if(exposed)
      fx.vent(band.clone().setY(level+.36),.94,true)
    unit.steamDelay=.19
  }
  for(const [id,zone] of zones){
    const prior=previous.get(id)
    zone.seconds=(prior?.seconds??0)+dt
    damage(unit,id,(12+24*Math.min(1,zone.depth/6.4))*dt,zone.point)
    if(!unit.hp.Core)break
  }
}
