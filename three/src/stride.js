import {Vector3,Quaternion,MathUtils} from 'three'

const up=new Vector3(0,1,0), side=new Vector3(1,0,0)
const pi=Math.PI
const smooth=t=>t*t*(3-2*t)

// Foot positions are fixed on the road, in world metres. The moving hip
// solves back to the planted foot through the two actual rigid leg lengths.
export function makeStride(root,pelvis,limbs){
  const legs=limbs.map(({s,hip,knee,ankle})=>({
    s,hip,knee,ankle,base:new Vector3(),pin:new Vector3(),local:new Vector3(),
    lift:0,roll:0,
  }))
  const last=new Vector3(),travel=new Vector3(),heading=new Vector3(),right=new Vector3(),next=new Vector3(),gap=new Vector3()
  const from=new Vector3(),to=new Vector3(),toe=new Quaternion(),flat=new Quaternion()
  let advancing=null,previous=1,duration=0,t=0,started=false,pace=0
  let frame,stepping=false,phase=0,contact=0
  let releaseLift=0,releaseRoll=0,releasePhase=0
  let catchStep=null
  const state={advance,solve,phase:0,contact:0,get bracing(){return !!catchStep}}
  function balance(dt,load,yaw,sx,sz){
    // SIMBICON §3: feedback from hip displacement and velocity relative
    // to the stance ankle. Only the free foot moves, never the world root.
    const x=load.lateral.x+.19*load.lateral.v
    const z=load.longitudinal.x+.19*load.longitudinal.v
    const reach=Math.hypot(x,z)
    if(!catchStep&&reach>.365){
      const sign=Math.abs(x)>.13?Math.sign(x):(load.left.v<load.right.v?1:-1)
      const leg=legs.find(l=>l.s===sign)
      const target=new Vector3(sign*Math.max(.12,sign*x*1.46),0,z*1.74)
      target.clampLength(.54,1.03)
      target.x*=sx;target.z*=sz
      target.applyAxisAngle(up,yaw).add(leg.base)
      catchStep={leg,target,time:0}
    }
    if(!catchStep)return
    const {leg,target}=catchStep
    const age=catchStep.time+=dt
    const t=Math.min(1,age/.215),back=MathUtils.clamp((age-.44)/.31,0,1)
    leg.pin.lerpVectors(leg.base,target,smooth(t)*(1-smooth(back)))
    leg.lift=.31*Math.sin(pi*t)+.18*Math.sin(pi*back)
    leg.roll=-.12*Math.sin(pi*2*t)+.07*Math.sin(pi*2*back)
    if(age>=.215&&age-dt<.215)contact=leg.s
    if(back>=1)catchStep=null
  }
  function plant(){
    advancing=null
    started=false
    phase=0
    for(const leg of legs){
      leg.pin.copy(leg.base)
      leg.lift=leg.roll=0
    }
  }
  function advance(dt,moving,drilling,load){
    const yaw=root.rotation.y,scale=root.scale.x,kind=pelvis.userData.reverse
    const sx=pelvis.scale.x*scale,sz=pelvis.scale.z*scale
    travel.subVectors(root.position,last).setY(0)
    last.copy(root.position)
    const dist=travel.length()
    contact=0
    state.contact=0
    if(!dt&&frame!==undefined)return state.extra
    right.copy(side).applyAxisAngle(up,yaw)
    for(const leg of legs){
      leg.base.set(leg.hip.position.x*sx,0,0).applyAxisAngle(up,yaw)
      leg.base.add(root.position).setY(0)
    }
    const single=legs.find(l=>!l.knee.visible||!l.ankle.visible)
    if(single){
      catchStep=null
      const stance=legs.find(l=>l.knee.visible&&l.ankle.visible)
      if(!stance||dt>=1||dist>scale*1.4||drilling||advancing===single)plant()
      if(stance){
        const gap=stance.pin.distanceTo(stance.base)
        if(!advancing&&gap>scale*(moving?.43:.09)){
          advancing=stance;from.copy(stance.pin);t=0
          to.copy(stance.base).addScaledVector(travel,moving?.31/Math.max(.001,dt):0)
        }
        if(advancing){
          const f=Math.min(1,t+=dt/.29)
          stance.pin.lerpVectors(from,to,smooth(f))
          stance.lift=.16*Math.sin(pi*f)
          phase=f*pi
          if(f===1){contact=stance.s;advancing=null;stance.lift=0;phase=0}
        }
      }
    }else if(dt>=1||dist>2.5||frame!==kind||!pelvis.visible||drilling||!moving&&dist>.05){
      frame=kind
      catchStep=null
      plant()
    }else if(dt>0){
      const walking=moving&&dist>.00001
      if(walking){
        if(catchStep){previous=catchStep.leg.s;started=true;catchStep=null}
        heading.copy(travel).divideScalar(dist).applyAxisAngle(up,-yaw)
        // A side step is shorter than a forward stride to avoid crossed feet.
        const span=1/Math.hypot(heading.x/(1.135*sx),heading.z/(2.06*sz))
        pace=span/Math.max(.001,dist/dt)
        heading.applyAxisAngle(up,yaw)
        if(!started)previous=travel.dot(right)>=0?-1:1
      }
      if(!advancing){
        if(!walking&&!started&&!catchStep){
          // Keep the supporting boot planted while the hip turns over it.
          const drift=legs.map(l=>l.pin.distanceTo(l.base))
          if(Math.max(...drift)>scale*.22){
            const turnFoot=drift[0]>drift[1]?legs[0]:legs[1]
            previous=-turnFoot.s
            started=true
          }
        }
        if(!walking&&started){
          const far=legs[0].pin.distanceTo(legs[0].base)>legs[1].pin.distanceTo(legs[1].base)?legs[0]:legs[1]
          if(far.pin.distanceTo(far.base)>scale*.08)previous=-far.s
          else started=false
        }
        if(walking||started){
          advancing=legs.find(l=>l.s!==previous)
          from.copy(advancing.pin)
          to.copy(from)
          t=0
          duration=walking?MathUtils.clamp(pace*(started?1:.54),.17,.87):.245
          stepping=walking
          releaseLift=releaseRoll=0
          releasePhase=phase
          started=true
        }else if(!moving){
          if(!catchStep&&legs.every(l=>l.pin.distanceTo(l.base)<.001))plant()
          if(load)balance(dt,load,yaw,sx,sz)
        }
      }
      if(advancing){
        let f=Math.min(1,t+=dt/duration)
        const leg=advancing
        if(stepping&&walking){
          const speed=dist/dt
          next.copy(leg.base).addScaledVector(heading,((1-f)*duration+pace*.48)*speed)
          const width=(1.49*leg.ankle.scale.x+.115)*sx
          const cross=Math.abs(heading.dot(right))*pace*speed
          next.addScaledVector(right,leg.s*Math.max(0,(cross+width-2*Math.abs(leg.hip.position.x)*sx)*.5))
          const held=legs[0]===leg?legs[1]:legs[0]
          const clearance=leg.s*gap.subVectors(next,held.pin).dot(right)
          if(clearance<width)next.addScaledVector(right,leg.s*(width-clearance))
          // Reversals and turns retarget the swing gradually. A foot already
          // in contact is only released by its own next swing.
          if(f===dt/duration)to.copy(next)
          else to.lerp(next,1-Math.exp(-dt*20))
        }else{
          if(stepping){
            from.copy(leg.pin)
            releaseLift=leg.lift
            releaseRoll=leg.roll
            releasePhase=phase
            t=f=0
            duration=MathUtils.clamp(.16+releaseLift*.16,.17,.26)
            stepping=false
          }
          to.copy(leg.base)
        }
        const weight=smooth(f)
        leg.pin.lerpVectors(from,to,weight)
        // Braking never moves the root. Finish from the exact pose at key-up,
        // reducing the recovery arc when the boot is already in the air.
        const arc=stepping?.61:Math.max(0,.27-releaseLift*.69)
        leg.lift=releaseLift*(1-weight)+Math.sin(pi*f)**1.35*arc
        leg.roll=releaseRoll*(1-weight)+Math.sin(2*pi*f)*arc*.27
        phase=stepping?pi*(f+(leg.s===1?-.5:.5)):releasePhase
        if(f===1){
          leg.roll=leg.lift=0
          previous=leg.s
          if(stepping||releaseLift>.24||from.distanceTo(to)>scale*.18)contact=leg.s
          advancing=null
        }
      }
    }
    let extra=0
    for(const leg of legs){
      if(!leg.knee.visible||!leg.ankle.visible)continue
      const v=leg.local.subVectors(leg.pin,leg.base).applyAxisAngle(up,-yaw)
      v.x=v.x/sx-pelvis.position.x/pelvis.scale.x
      v.z=v.z/sz-pelvis.position.z/pelvis.scale.z
      // Reserve travel for the knee joint at extension. Only a sharp player
      // reversal or a very fast yaw can move the hip outside the step span.
      if(v.lengthSq()>1.58**2){
        v.setLength(1.58)
        leg.pin.set(v.x*sx+pelvis.position.x*scale,0,v.z*sz+pelvis.position.z*scale).applyAxisAngle(up,yaw).add(leg.base)
      }
      extra=Math.max(extra,3.94-leg.lift-Math.sqrt(4.115**2-v.lengthSq()))
    }
    state.phase=phase;state.contact=contact
    state.extra=Math.max(0,extra)*pelvis.scale.y
    return state.extra
  }
  function solve(dip){
    for(const {hip,knee,ankle,local,lift,roll,s} of legs){
      if(!knee.visible||!ankle.visible)continue
      const vertical=3.94-lift-(dip+.076/root.scale.x)/pelvis.scale.y
      const drop=Math.hypot(vertical,local.x)
      const d=Math.hypot(drop,local.z)
      const bend=(pelvis.userData.reverse?-1:1)*Math.acos(MathUtils.clamp(
        (d*d-2.07**2-2.05**2)/(2*2.07*2.05),-1,1))
      const pitch=Math.atan2(-local.z,drop)+Math.atan2(2.05*Math.sin(bend),2.07+2.05*Math.cos(bend))
      hip.rotation.set(pitch,0,Math.atan2(local.x,vertical),'ZXY')
      knee.rotation.x=-bend
      flat.setFromAxisAngle(up,-s*(pelvis.userData.reverse?.09:.153))
      toe.setFromAxisAngle(side,-roll)
      ankle.quaternion.multiplyQuaternions(hip.quaternion,knee.quaternion).invert().multiply(flat).multiply(toe)
    }
  }
  return state
}
