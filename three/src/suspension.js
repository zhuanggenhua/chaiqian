// Angular response in chassis space. The active suspension returns to the
// commanded pose. Limit force and stroke so repeated contacts cannot wind it up.
export function suspension(root){
  const axis=()=>({x:0,v:0})
  const pitch=axis(),yaw=axis(),roll=axis(),squat=axis(),left=axis(),right=axis()
  const lateral=axis(),longitudinal=axis()
  const channels=[pitch,yaw,roll,squat,left,right,lateral,longitudinal]
  function strike(point,dir,amount,guarded,part){
    const high=limit((point.y-3.5)/3.1,1)
    const torque=limit((point.z*dir.x-point.x*dir.z)/2.5,1)
    const drive=Math.min(1.35,amount/25)*(guarded?.67:1)
    // Legs absorb low hits. Upper hits have a longer lever about the hips.
    const moment=drive*(1.35+.83*high)
    impulse(pitch,dir.z*moment)
    impulse(roll,-dir.x*moment)
    impulse(yaw,torque*drive*2.42)
    impulse(squat,drive*(guarded?3.3:2.3))
    impulse(lateral,dir.x*drive*5.8)
    impulse(longitudinal,dir.z*drive*5.8)
    if(guarded||part==='ArmL'||part==='ArmR'){
      impulse(guarded||part==='ArmL'?left:right,-drive*(guarded?5.2:3.45))
    }
  }
  const limit=(x,n)=>Math.max(-n,Math.min(n,x))
  function impulse(a,n){a.v=limit(a.v+n,6)}
  function contact(p,from,to,load){
    const dx=from.x-to.x,dz=from.z-to.z,s=Math.sin(root.rotation.y),c=Math.cos(root.rotation.y)
    const len=Math.max(.001,Math.hypot(dx,dz)), k=root.scale.x
    const x=(dx*c-dz*s)/len,z=(dz*c+dx*s)/len
    const side=limit(((p.x-to.x)*c-(p.z-to.z)*s)/(2.34*k),1)
    const high=Math.min(1,Math.max(.25,(p.y-to.y)/(5.7*k)))
    const power=Math.min(2.85,.47+Math.sqrt(load)*.63)
    impulse(lateral,x*power*.96)
    impulse(longitudinal,z*power*.96)
    impulse(pitch,z*power*high)
    impulse(roll,-x*power*high)
    impulse(yaw,-side*z*power*.93)
    impulse(squat,power*.72)
    impulse(side<0?left:right,-power*(.38+high))
  }
  function land(amount){
    impulse(squat,amount*5)
    impulse(pitch,-1.8*amount)
    impulse(left,1.4*amount)
    impulse(right,1.8*amount)
  }
  function advance(dt){
    if(dt>=1){for(const a of channels)a.v=a.x=0;return}
    const steps=Math.ceil(dt*120)
    for(let i=0;i<steps;i++)for(const a of channels){
      const h=dt/steps,arm=a===left||a===right,w=a===lateral||a===longitudinal?7.4:arm?10:a===squat?15:13
      a.v-=h*(w*w*a.x+(arm?1.03:1.29)*w*a.v)
      a.x=limit(a.x+h*a.v,w===7.4?.43:arm?.39:.29)
    }
  }
  return {strike,lateral,longitudinal,pitch,yaw,roll,squat,left,right,advance,land,contact}
}
