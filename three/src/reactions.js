import {Vector3,Quaternion,MathUtils} from 'three'
import {supports} from './locomotion.js'

const up=new Vector3(0,1,0)
const smooth=MathUtils.smoothstep

// Grounded reactions displace the actual pilot. Tilt only the rigid assemblies,
// preserving the live joint pose for the next update.
export function reactions(shafts,district,fx){
  const active=new Map()
  function restore(){
    for(const r of active.values()){
      for(const {node,p,q} of r.saved){node.position.copy(p);node.quaternion.copy(q)}
      r.saved.length=0
    }
  }
  function clear(){
    restore()
    for(const unit of active.keys())unit.down=0
    active.clear()
  }
  function push(u,direction,force,blocked=false){
    if(!u.hp.Core||force<.12)return
    const dir=direction.clone().setY(0)
    if(dir.lengthSq()<1e-6)return
    dir.normalize()
    const legs=supports(u)
    const impulse=force*(blocked?.24:1)*(8.8/u.root.scale.x)**.63
    const old=active.get(u)
    if(old&&old.force>impulse)return
    const span=Math.min(6.8,impulse*3.75)*(legs===0?.31:1)
    active.set(u,{dir,force:impulse,span,age:0,saved:[],travel:0})
  }
  function step(dt,player,enemy,game){
    for(const [u,r] of active){
      if(!u.hp.Core){active.delete(u);u.down=0;continue}
      const {root,parts}=u,k=root.scale.x
      const other=u===player?enemy:player
      const t=r.age+=dt
      const duration=.33
      const f=Math.min(1,t/duration)
      const distance=r.span*(1-(1-f)**2.35)
      const p=root.position,from=p.clone()
      const steps=Math.max(1,Math.ceil((distance-r.travel)/.27))
      const ds=(distance-r.travel)/steps
      for(let i=0;i<steps&&!r.stopped&&ds>0;i++){
        const v=p.clone().addScaledVector(r.dir,ds)
        if(shafts.solidAt(v.x,v.y+2.5,v.z)||
           (v.distanceTo(other.root.position)<(k+other.root.scale.x)*2.1&&v.distanceTo(other.root.position)<p.distanceTo(other.root.position))){
          r.stopped=true
          break
        }
        p.copy(v)
      }
      r.travel=distance
      if(!from.equals(p)){
        district.ram(from,p,k,u.hp,u.contact)
        if(Math.floor((t-dt)*10)!==Math.floor(t*10))fx.dust(p,Math.min(3.8,1+r.force))
      }
      const stand=smooth(t,.13,.53)
      if(stand>=1){active.delete(u);continue}
      const weight=smooth(t,0,.112)*(1-stand)
      const angle=weight*Math.min(.21,.16*r.force)
      const local=r.dir.clone().applyQuaternion(root.quaternion.clone().invert())
      const spin=new Quaternion().setFromAxisAngle(new Vector3().crossVectors(up,local),angle)
      const hinge=new Vector3(0,1.18,0)
      const body=[parts.Core.parent,parts.Legs]
      for(const node of body){
        r.saved.push({node,p:node.position.clone(),q:node.quaternion.clone()})
        node.position.sub(hinge).applyQuaternion(spin).add(hinge)
        node.quaternion.premultiply(spin)
      }

      root.updateWorldMatrix(true,true)
    }
  }
  return {push,step,restore,clear,get busy(){return active.size>0},has:u=>active.has(u)}
}
