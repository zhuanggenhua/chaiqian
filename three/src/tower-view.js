import {Vector3,MathUtils} from 'three'

const high=new Vector3(-535,-81,-300),low=new Vector3(-265,290,-338)
const look=new Vector3(),focus=new Vector3(),eye=new Vector3(),closeOffset=new Vector3(-87,116,-112)

export function towerOverview(camera,{center,stats,heading,drop,age,firstRoof}){
  const p=MathUtils.smoothstep(drop,0,1)
  look.copy(center)
  if(heading)look.addScaledVector(heading,.47*(600-stats.hinge)*Math.sin(Math.acos(1-drop)))
  look.y=MathUtils.lerp(261,60,drop)
  camera.position.lerpVectors(high,low,p).add(look)
  camera.fov=58-14*p
  if(firstRoof&&age>18.3){
    const t=MathUtils.smoothstep(age,18.3,22.5)
    focus.copy(firstRoof);focus.y-=12
    look.lerp(focus,t)
    camera.position.lerp(eye.copy(focus).add(closeOffset),t)
    camera.fov=MathUtils.lerp(camera.fov,38,t)
  }
  camera.lookAt(look)
}
