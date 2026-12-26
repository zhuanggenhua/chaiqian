import arena from './canton-arena.json'
import {Box3,Matrix4,Ray,Vector3} from 'three'

const ox=arena.webOriginX, lane=328+arena.webOriginZ
export function deployStreet(player,rival){
  player.set(ox-72,0,lane)
  rival.set(ox+72,0,lane)
}

// Same map coordinates, vertical FOV and unobstructed street viewpoints
// as the UE impact observer. Web Y is elevation; UE Y runs along web Z.
export function streetLens(camera,anchor,player,rival,dt=0,district){
  if(!anchor||Math.abs(anchor.z-lane)>=41||Math.abs(anchor.x-ox)>=98)return false
  const x=anchor.x-ox,side=x<0?1:-1,sign=anchor.z<lane?1:-1
  const look=anchor.clone()
  if(Math.abs(anchor.z-lane)<16.6){
    camera.position.set(anchor.x+side*26.3,24.3,lane+sign*7.4)
    look.y-=2.75
    camera.fov=60
  }else{
    look.z+=sign*2.8
    if(anchor.y>13.5){
      camera.position.set(anchor.x+side*37.8,8.9,lane+sign*13.4)
      look.y+=2.4
      camera.fov=58
    }else{
      camera.position.set(ox+Math.max(-18.5,Math.min(17.6,x+side*19.1)),
        Math.max(21.5,anchor.y+7),lane+sign*10.4)
      look.y+=anchor.y<3?-1.75:4.3
      camera.fov=54
    }
  }
  if(player||rival||district) frameImpact(camera,anchor,look,player,rival,dt,sign,district)
  camera.lookAt(look)
  return true
}

// A long, tilted drill has a large world AABB. Keep the actual oriented
// bounds so the camera can still see past the sides of the spindle.
function armorBounds(camera,...rigs){
  const parts=[]
  for(const rig of rigs){
    if(!rig)continue
    rig.updateWorldMatrix(true,true)
    rig.traverseVisible(mesh=>{
      if(!mesh.isMesh||!camera.layers.test(mesh.layers)||mesh.material?.visible===false)return
      const geo=mesh.geometry
      if(!geo.boundingBox)geo.computeBoundingBox()
      if(geo.boundingBox.isEmpty()||!mesh.matrixWorld.determinant())return
      let tool=false
      for(let n=mesh;n&&n!==rig;n=n.parent)
        if(n.name==='Cutter'||n.name?.startsWith('Auger')){tool=true;break}
      // Allow for a wrist returning from recoil between the launch and hit.
      // The allowance follows chassis scale and is applied before rotation.
      if(tool)parts.push({box:geo.boundingBox.clone().expandByScalar(.5),local:new Matrix4().copy(mesh.matrixWorld).invert()})
      else parts.push({box:new Box3().copy(geo.boundingBox).applyMatrix4(mesh.matrixWorld).expandByScalar(.75)})
    })
  }
  return parts
}

const holds=new WeakMap()
function frameImpact(camera,anchor,look,player,rival,dt,sign,district){
  const road=camera.fov===60,tall=camera.fov===58
  const old=holds.get(camera)
  // A contact may replace the predicted point with a new Vector3. Do not
  // restart the camera or re-test a collapsing wall for numerical roundoff.
  const same=old&&old.aspect===camera.aspect&&old.target.distanceToSquared(look)<.01
  const state=same?old:{target:look.clone(),aspect:camera.aspect,goal:camera.position.clone(),eye:camera.position.clone(),delay:0}
  holds.set(camera,state)
  // Only re-evaluate a composed shot for a moving rig crossing the centre.
  // Passing rubble and dust never move the lens.
  state.delay-=dt
  if(state.delay<=0){
    state.delay=.1
    const parts=armorBounds(camera,player,rival)
    const ray=new Ray(),end=new Vector3(),hit=new Vector3()
    function blocked(p,fraction){
      ray.origin.copy(p)
      ray.direction.subVectors(end,p)
      const length=ray.direction.length()*fraction
      ray.direction.normalize()
      return district.trace(ray,length).length>0
    }
    function score(p,limit,foreground){
      let cost=0
      const forward=look.clone().sub(p)
      const halfH=forward.length()*Math.tan(camera.fov*Math.PI/360)
      const right=forward.clone().cross(camera.up).normalize()
      const up=right.clone().cross(forward).normalize()
      for(const {box,local} of parts){
        ray.origin.copy(p)
        if(local)ray.origin.applyMatrix4(local)
        if(box.containsPoint(ray.origin))return 100000
        const span=local?2:1
        for(let i=-span;i<=span;i++)for(let j=-1;j<=span;j++){
          end.copy(look).addScaledVector(right,i*(local&&!road?halfH*camera.aspect*.38:8.2))
          if(local&&!road)end.addScaledVector(up,j*halfH*.405)
          else end.y+=j*7.5
          if(local)end.applyMatrix4(local)
          ray.direction.subVectors(end,ray.origin).normalize()
          if(!ray.intersectBox(box,hit)||hit.distanceToSquared(ray.origin)>end.distanceToSquared(ray.origin))continue
          // Protect the expanding plume above the contact as the arm swings.
          cost+=!i&&!j?1000:local?(j>=0&&(!road||Math.abs(i)<=1)?120:6):!i||!j?16:3
          if(cost>=limit)return cost
        }
      }
      if(district&&foreground){
        // Test the actual surviving facade, road slabs and already fallen
        // structures, first to the near plane of the subject and then
        // almost to the road surface. Never chase debris in a held shot.
        for(const i of [0,-1,1]){
          end.copy(look).addScaledVector(right,i*8.2)
          if(blocked(p,.58))cost+=i?85:4000
          if(cost>=limit)return cost
          if(road)for(let j=0;j<=2;j++){
            end.copy(anchor).addScaledVector(right,i*3.936)
            end.y+=j*2.3
            if(blocked(p,.94))cost+=i?160:j?900:10000
            if(cost>=limit)return cost
          }
        }
      }
      return cost
    }
    let best=score(state.goal,Infinity,!same)
    const consider=(x,y,z)=>{
      if(!best)return
      const p=new Vector3(x,Math.max(7.2,y),z)
      const cost=score(p,best,true)
      if(cost<best){state.goal.copy(p);best=cost}
    }
    if(best&&(!same||best>=120)){
      const base=camera.position
      if(road){
        for(const y of [26.5,33.7,44.3,53.2])for(const dx of [-26.4,26.4,-12.7,12.7])for(const dz of [0,-9.5,9.5])
          consider(anchor.x+dx,y,lane+dz)
      }else if(tall){
        for(const dx of [-21.8,21.8])for(const y of [11.8,18.7,31.5,46.8])for(const dz of [7.9,14.5,20.1])
          consider(anchor.x+dx,y,lane-sign*dz)
        for(const dz of [13.4,4.5])for(const y of [8.9,11.7,15.6,21.7,34,48.2,63.5])for(const dx of [-18,-28,-11.5,-37.8,0,11.5,23.7])
          consider(anchor.x+dx,y,lane+sign*dz)
      }
      if(!road&&!tall){
        const x=base.x
        for(const y of [21.5,17.2,27.1,36])for(const dx of [0,-6.2,6.2,-11.5,11.5])
          consider(x+dx,y,base.z)
      }
      for(const dx of [0,-6.2,6.2,-11.5,11.5])for(const dy of [0,-4.3,5.6,14.5])
        consider(base.x+dx,base.y+dy,base.z)
    }
  }
  state.eye.lerp(state.goal,same&&dt>0?1-Math.exp(-dt*14):1)
  camera.position.copy(state.eye)
}
