import * as T from 'three'
import {bounds} from './plaza-limits.js'
const V=T.Vector3
const cyan=0x54ebff, gold=0xffb046
export const barrageRadius=23
export function lineRig(scene){
  const group=new T.Group()
  const overlay={fog:false,depthTest:false,depthWrite:false,transparent:true}
  // Instance colours multiply the material, so keep the base neutral.
  const nodes=new T.InstancedMesh(new T.SphereGeometry(.52,10,8),new T.MeshBasicMaterial(overlay),190)
  nodes.frustumCulled=false;nodes.renderOrder=123;nodes.count=0
  group.add(nodes)
  const rim=new T.RingGeometry(barrageRadius-.32,barrageRadius,84)
  const tick=new T.BoxGeometry(.36,.05,1.85)
  const markers=Array.from({length:4},()=>{
    const material=new T.MeshBasicMaterial({...overlay,side:T.DoubleSide})
    const ring=new T.Mesh(rim,material)
    ring.rotation.x=-Math.PI/2
    ring.renderOrder=125
    for(let i=0;i<4;i++){
      const arm=new T.Mesh(tick,material)
      const angle=i*Math.PI/2
      arm.rotation.x=Math.PI/2
      arm.rotation.y=-angle
      arm.position.set(Math.sin(angle)*2.2,Math.cos(angle)*2.2,0)
      arm.renderOrder=126
      ring.add(arm)
    }
    group.add(ring)
    return ring
  })
  group.visible=false
  scene.add(group)
  const dummy=new T.Object3D(),color=new T.Color(),sample=new V()
  function dot(pt,s,tone){
    if(nodes.count>=190)return
    dummy.position.copy(pt);dummy.scale.setScalar(s);dummy.updateMatrix()
    nodes.setMatrixAt(nodes.count,dummy.matrix)
    nodes.setColorAt(nodes.count++,color.setHex(tone))
  }
  function draw(points,plan=true,valid=true,impactZone=true,activeIndex){
    const barrage=plan&&impactZone
    const count=barrage?Math.min(4,points.length-1):points.length-1
    // points[0] is the launcher. An explicit target index starts playback.
    const active=activeIndex??count-1
    const first=barrage&&activeIndex!==undefined?activeIndex:0
    const tint=valid?(plan?cyan:gold):0xff5345
    group.visible=true
    nodes.count=0
    for(const ring of markers)ring.visible=false
    for(let i=first;i<count;i++){
      const a=points[i],b=points[i+1]
      if(!plan){
        if(i%2===1)dot(b,.42,tint)
        continue
      }
      const current=barrage&&i===active
      const tone=current&&valid?gold:tint
      if(barrage){
        const ring=markers[i]
        ring.visible=true
        ring.position.copy(b)
        ring.material.color.setHex(tone)
        ring.material.opacity=current?1:.54
        ring.renderOrder=current?127:125
      }
      // Skip the link from an already hit target during the replay.
      if(!first||i>first){
        const n=Math.ceil(a.distanceTo(b)/1.9)
        for(let j=0;j<n;j++)dot(sample.copy(a).lerp(b,j/n),barrage?.66:.9,tint)
      }
      dot(b,barrage?(current?1.65:1.03):2.2,tone)
    }
    if(!plan&&points.length)dot(points.at(-1),1.4,0xff5936)
    nodes.instanceMatrix.needsUpdate=true
    if(nodes.instanceColor)nodes.instanceColor.needsUpdate=true
  }
  return {draw,hide(){group.visible=false}}
}
export function planLength(points){
  let length=0
  for(let i=1;i<points.length;i++)length+=points[i-1].distanceTo(points[i])
  return length
}
const RAD=Math.PI/180
export function trajectory(origin,settings,trace){
  const {azimuth,elevation,speed}=settings
  const a=azimuth*RAD,e=elevation*RAD
  const velocity=new V(Math.sin(a)*Math.cos(e),Math.sin(e),-Math.cos(a)*Math.cos(e)).multiplyScalar(speed)
  const points=[origin.clone()]
  let previous=origin,flight=0,hit=null
  // Stop at the arena's molten layer unless a real surface intercepts first.
  const groundTime=(velocity.y+Math.sqrt(velocity.y**2+19.62*Math.max(0,origin.y-bounds.lava)))/9.81
  for(let i=1;i<=88;i++){
    flight=groundTime*i/88
    const p=origin.clone().addScaledVector(velocity,flight)
    p.y-=4.905*flight*flight
    const path=p.clone().sub(previous),len=path.length()
    hit=trace(new T.Ray(previous,path.normalize()),len)
    if(hit){
      flight=groundTime*(i-1+hit.distance/len)/88
      points.push(hit.point.clone());break
    }
    points.push(p);previous=p
  }
  const end=points.at(-1)
  const impactRange=Math.hypot(end.x-origin.x,end.z-origin.z)
  return {points,impactRange,flight,hit,velocity,origin,end}
}

export function makeMissile(scene){
  const root=new T.Group()
  // Local +Z is the nose. Keep fins and exhaust aligned along the flight tangent.
  function section(geometry,color,z,hot=false){
    const material=hot?new T.MeshBasicMaterial({color}):new T.MeshStandardMaterial({color,metalness:.45,roughness:.36})
    const mesh=new T.Mesh(geometry,material)
    mesh.position.z=z
    root.add(mesh)
    return mesh
  }
  section(new T.CylinderGeometry(.19,.2,1.78,10),0xe6dac4,0).rotation.x=Math.PI/2
  section(new T.ConeGeometry(.2,.61,10),0xc34d23,1.18).rotation.x=Math.PI/2
  for(let i=0;i<2;i++)section(new T.BoxGeometry(.77,.05,.48),0x35434c,-.61).rotation.z=i*Math.PI/2
  section(new T.ConeGeometry(.18,1.42,10),0xffce77,-1.57,true).rotation.x=-Math.PI/2
  scene.add(root)
  root.visible=false
  return root
}
