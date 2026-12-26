import {MathUtils,Vector3} from 'three'

const up=new Vector3(0,1,0)
const clamp=MathUtils.clamp
const ease=MathUtils.smoothstep

// All hand-controlled modes share the same seated eye and heading.
// The optical zoom changes the lens. It never translates through a wall.
export function makeHelm(camera,player,cabin,reduced){
  const deck={sway:0,pitch:0}
  let zoom=0,step=0,feedback=0,yawRate=0,bounce=0,roll=0,priorYaw=0
  let guardAngle=0,volleyTilt=0, previous, lastFov=0, lastZoom=-1, lastAspect=0
  const facing=new Vector3()
  const angles=new Vector3()
  // Magnify the ray under the pointer. An asymmetric frustum keeps the
  // same surface under the cursor and never rotates the pilot's chassis.
  function lens(fov,amount,focus){
    const a=camera.aspect
    if(camera.fov===fov&&fov===lastFov&&amount===lastZoom&&a===lastAspect)return
    camera.fov=lastFov=fov
    lastZoom=amount
    lastAspect=a
    if(amount>0&&focus){
      const factor=1+amount*1.5
      camera.setViewOffset(a*factor,factor,a*(factor-1)*(1+focus.x)*.5,
        (factor-1)*(1-focus.y)*.5,a,1)
    }else camera.clearViewOffset()
  }
  function update(game,rig,shot,enemy,time,dt) {
    const pilot=game.mode==='pilot'||game.mode==='drill'
    const yaw=player.root.rotation.y,k=rig.scale
    const digging=game.mode==='drill',moving=game.walkView
    if(previous!==game){
      previous=game
      priorYaw=yaw
      feedback=bounce=step=roll=zoom=yawRate=guardAngle=volleyTilt=0
    }
    const magnify=pilot&&game.zoom&&!digging&&shot?.kind!=='burrow'
    zoom=magnify||pilot&&!digging&&!shot?.stage?MathUtils.damp(zoom,magnify?1:0,19,dt):0
    if(zoom<.0001)zoom=0
    else if(zoom>.9999)zoom=1
    const aspect=camera.aspect
    const fov=2*Math.atan(Math.tan((digging?(game.external?88:65):game.external?59:66)*Math.PI/360)*Math.max(1,1.32/aspect))*180/Math.PI
    lens(pilot?fov:52,zoom,game.zoomPoint)
    if(!pilot){cabin.visible=false;priorYaw=yaw;return false}
    const moveScale=reduced?.1:1
    const root=player.root
    const diff=Math.atan2(Math.sin(yaw-priorYaw),Math.cos(yaw-priorYaw))
    priorYaw=yaw
    yawRate=MathUtils.damp(yawRate,clamp(diff/Math.max(.003,dt),-3,3),10,dt)
    if(player.footfall)step=1
    step=Math.max(0,step-dt*3.65)
    feedback=MathUtils.damp(feedback,game.recoil,game.recoil>feedback?51:12,dt)
    bounce=MathUtils.damp(bounce,game.quake,game.quake>bounce?48:9,dt)
    const wave=Math.sin(time*51)+.42*Math.sin(time*93)
    const phase=player.stridePhase??time*4.8
    const sway=moving*Math.sin(phase),foot=step*step
    const impact=moveScale*(.5*foot+.44*bounce*bounce)
    // The eyepiece and the glass read the same footfall, angular velocity,
    // kick and impact signals. The reticle itself stays in camera pixels.
    deck.sway=reduced?0:clamp(-yawRate*.82-sway*.54,-2,2)
    deck.pitch=reduced?0:clamp(feedback*1.55-foot*.48+impact*wave*.21,-1,2)
    // A small look up catches departing contrails. Settle back onto
    // the street while the submunitions are coming down.
    const salvo=shot?.kind==='barrage'&&shot.index<shot.points.length
    const t=salvo?Math.min(shot.age/shot.duration,1):0
    const lift=salvo?Math.sin(t*Math.PI*1.86)*(.265-.143*t):0
    volleyTilt=MathUtils.damp(volleyTilt,moveScale*lift,10,dt)
    let pitch=game.pitch+volleyTilt+.29*(player.down||0)*moveScale
    // The pilot remains seated throughout the dive, the exposed drill run
    // and the break through the rim. Follow the thrown target during recovery.
    if(shot?.kind==='burrow'){
      if(shot.stage==='dive'){
        const t=ease(shot.age,0,1.92)
        pitch=MathUtils.lerp(pitch,-.215,t)-.64*Math.sin(t*Math.PI)
      }else{
        const t=shot.age
        facing.subVectors(enemy.root.position,root.position)
        const follow=Math.atan2(facing.y+5.25*enemy.root.scale.x-6.25*k,Math.hypot(facing.x,facing.z))
        pitch=MathUtils.lerp(1.02,shot.launch?clamp(follow,-.39,.54):-.11,ease(t,.56,1.32))
        pitch=MathUtils.lerp(pitch,game.pitch,ease(t,1.49,2))
      }
    }
    roll=MathUtils.damp(roll,(-.006*yawRate+.003*sway+.004*feedback)*moveScale,11,dt)
    const rise=moveScale*(.035*moving*Math.cos(phase*2)+.013*Math.sin(time*1.53)-.063*foot-.046*feedback)
    angles.set(.043*sway*moveScale,(digging?5.94:6.29-player.sink-3.1*(player.down||0))+rise+.31*player.guard,-1.42+.12*feedback*moveScale)
    if(shot?.stage==='rise'){
      const lean=ease(shot.age,0,.18)*(1-ease(shot.age,1.12,1.69))
      angles.x+=.82*lean
      angles.z+=.56*lean
    }
    camera.position.copy(angles).multiplyScalar(k).applyAxisAngle(up,yaw).add(root.position)
    camera.position.y+=.135*impact*wave
    camera.rotation.set(pitch+.021*feedback*moveScale+.006*impact*wave,yaw,roll+.008*impact*wave,'YXZ')
    camera.updateMatrixWorld()
    if(game.external){
      // Keep the crosshair clear of the shield when it hangs beside the hip.
      // Clip the underground boom inside the excavated chamber.
      const rise=shot?.stage==='rise', dive=shot?.stage==='dive'
      const elevated=rise||dive
      const boom=digging?2.3:dive?12.3:elevated?18.5:12.8
      const offset=digging?-4.05:elevated?4.85:rig.armor?-8.48:8.72
      const tilt=dive?-.59:digging?clamp(game.pitch-.14,-.64,.17):elevated?-.36:clamp(game.pitch-.026,-1.07,.39)
      const focusY=digging?5.3*k:rise?k*(3.3+2.3*ease(shot.age,.43,1.23)):dive?5.6*k:root.position.y+(5.25-player.sink)*k
      const height=Math.max(2,focusY-k*boom*Math.sin(tilt))
      const lift=digging?root.position.y+k*6.95:height
      angles.set(offset*k,lift-root.position.y,k*(boom*Math.cos(tilt)+.37*feedback*moveScale))
      // During an enemy turn the shoulder camera can see past the shield arm.
      // Fade the offset out before control returns. The reticle stays fixed
      // throughout the player's free aim, including a rapid turn hand-off.
      const guardView=game.phase==='enemy'&&!reduced&&player.shield&&!digging
        ?player.guard*ease(game.enemyTimer,0,.84)*(1-ease(game.enemyTimer,1.64,2.05)):0
      const orbit=rise&&shot.launch?(shot.landing.clone().sub(shot.mouth).dot(facing.set(Math.cos(yaw),0,-Math.sin(yaw)))>0?-1:1)*.94*ease(shot.age,0,.52)*(1-ease(shot.launch.recovery||0,.46,1.22)):0
      // Retain the last bearing through shield separation. Damp before the
      // enemy releases control, including a death during the countershot.
      guardAngle=MathUtils.damp(guardAngle,-.73*guardView,guardView>0?15:21,dt)
      if(Math.abs(guardAngle)<.001||game.phase==='player')guardAngle=0
      const guardOrbit=guardAngle
      camera.position.copy(angles).applyAxisAngle(up,yaw+orbit+guardOrbit).add(root.position)
      if(orbit){
        const center=ease(shot.age,0,.5)*(1-ease(shot.launch.recovery||0,.46,1.22))
        facing.subVectors(enemy.root.position,root.position)
        facing.y=clamp(facing.y,0,14)
        camera.position.addScaledVector(facing,.4*center)
        camera.position.addScaledVector(angles.set(Math.cos(yaw+orbit),0,-Math.sin(yaw+orbit)),-offset*k*center)
      }
      // Converge the shoulder boom onto a fixed point down the hull's heading.
      // The sight still follows the mouse, without snapping the camera onto a target.
      const toeIn=elevated||digging?0:Math.atan2(offset*k,Math.cos(tilt)*boom*k+120)
      camera.rotation.set(tilt+.014*feedback*moveScale,yaw+toeIn+orbit+guardOrbit+(digging?-.23:0),roll*.57,'YXZ')
      // Once input is committed, move out along the striking side. Keep
      // the centre of the exchange in frame, then restore the aimed lens.
      if(!reduced&&(shot?.kind==='hammer'||shot?.kind==='charge')){
        const bash=shot.kind==='charge'
        const blend=ease(shot.age,.05,bash?.86:.55)*(1-ease(shot.age,bash?1.1:.91,shot.duration))
        const focus=root.position.clone().addScaledVector(shot.dir,k*3)
        focus.y+=k*(bash?4.52:5.37)
        const eye=focus.clone().addScaledVector(shot.dir,-k*6.6)
        eye.addScaledVector(angles.set(-shot.dir.z,0,shot.dir.x),k*(bash?-12.8:12.8))
        eye.y+=k*3.52
        const start=camera.quaternion.clone()
        const origin=camera.position.clone()
        camera.position.copy(eye);camera.lookAt(focus)
        camera.quaternion.slerp(start,1-blend)
        camera.position.lerp(origin,1-blend)
      }
      camera.translateY(moveScale*(.076*sway+.15*impact*wave-.16*foot))
      camera.updateMatrixWorld()
      cabin.visible=false
      return true
    }
    cabin.visible=true
    cabin.update({time,zoom,game,shot,aspect,dt,roll,step:foot*moveScale,
      pitch,slide:moveScale*(sway*.006+yawRate*.008),feedback:feedback*moveScale,
      shock:impact*wave,damage:1-player.hp.Core/rig.hp.Core,digging})
    return true
  }
  return {update,deck,get zoom(){return zoom}}
}
