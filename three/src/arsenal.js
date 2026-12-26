import * as T from 'three'
const V=T.Vector3
const smooth=T.MathUtils.smoothstep
const axis=new V(0,0,-1)
export const charges={charge:1,sweep:2,barrage:1}
export const rounds={rocket:4,gun:3,barrage:2,burst:18}
export function armory(scene,pilot,fx){
  const steel=new T.MeshStandardMaterial({color:0x667a85,metalness:.84,roughness:.35})
  const carbon=new T.MeshStandardMaterial({color:0x141d28,metalness:.63,roughness:.48})
  const paint=new T.MeshStandardMaterial({color:0xdf8430,metalness:.52,roughness:.39})
  const strip=new T.MeshBasicMaterial({color:new T.Color(.19,2.7,3.6)})
  const block=new T.BoxGeometry(),shaft=new T.CylinderGeometry(1,1,1,12)
  function add(parent,mat,x,y,z,w,h,d,geo=block){
    const part=new T.Mesh(geo,mat)
    part.position.set(x,y,z);part.scale.set(w,h,d)
    part.castShadow=part.receiveShadow=!mat.transparent&&mat!==strip
    parent.add(part)
    return part
  }
  // The pivot is carried by the wrist. The same head and joints fit all frames.
  const hammer=new T.Group(),wrist=pilot.parts.ArmR.getObjectByName('Elbow')
  hammer.name='Breaker';wrist.add(hammer)
  hammer.position.set(.42,-1.49,-1.48)
  add(hammer,steel,0,1.61,0,.146,5.12,.146,shaft)
  for(let j=0;j<10;j++)add(hammer,carbon,0,j*.27-.77,0,.2,.188,.2,shaft)
  add(hammer,carbon,0,3.88,0,1.43,1.49,2.47)
  for(const s of [-1,1]){
    add(hammer,steel,0,3.88,1.3*s,1.69,1.74,.42)
    add(hammer,paint,0,3.88,s*.89,1.54,1.57,.24)
    for(let i=-1;i<=1;i++)add(hammer,carbon,0,3.88+i*.51,s*1.55,1.5,.4,.18)
    add(hammer,steel,.74*s,3.88,0,.14,1.17,1.62)
    for(let j=-1;j<=1;j++)add(hammer,strip,.825*s,3.88,j*.27,.035,.55,.106).rotation.x=-.23
    add(hammer,paint,0,2.94+s*.15,0,.26,.14,.26,shaft)
  }
  // A torso mount stays operational after losing either arm.
  const gun=new T.Group(),rotary=new T.Group()
  gun.name='Autocannon';pilot.parts.Core.add(gun)
  gun.position.set(.86,5.62,-1.11)
  gun.add(rotary)
  const barrel=(mat,x,y,z,r,h,parent=gun)=>{
    const n=add(parent,mat,x,y,z,r,h,r,shaft)
    n.rotation.x=Math.PI/2
    return n
  }
  barrel(carbon,0,0,-.08,.38,.56)
  barrel(steel,0,0,-.34,.33,.23)
  for(let i=0;i<6;i++){
    const a=i*Math.PI/3,x=.168*Math.cos(a),y=.168*Math.sin(a)
    barrel(steel,x,y,-.93,.067,1.2,rotary)
    barrel(carbon,x,y,-1.48,.08,.22,rotary)
    barrel(steel,x,y,-1.57,.072,.06,rotary)
    barrel(carbon,x,y,-1.601,.052,.016,rotary)
  }
  for(const z of [-.61,-1.23,-1.31])barrel(z===-1.23?paint:carbon,0,0,z,.255,.075,rotary)
  const muzzle=new T.Group()
  muzzle.position.z=-1.62;rotary.add(muzzle)
  function trackGun(goal,recoil){
    const v=gun.parent.worldToLocal(goal.clone()).sub(gun.position).normalize()
    gun.quaternion.setFromUnitVectors(axis,v)
    rotary.position.z=recoil*.48
  }
  function spin(){rotary.rotation.z+=Math.PI/6}
  hammer.visible=false
  // Machined corners, friction sleeves and recessed transverse head fasteners.
  for(const side of [-1,1]){
    for(const y of [3.35,4.41])for(const z of [-.64,.64]){
      const pin=add(hammer,carbon,.838*side,y,z,.125,.13,.125,shaft)
      pin.rotation.z=Math.PI/2
      add(hammer,steel,.909*side,y,z,.08,.052,.08,shaft).rotation.z=Math.PI/2
    }
    for(let j=0;j<4;j++)add(hammer,paint,.85*side,3.3+j*.34,-1.28,.055,.146,.35).rotation.x=.36
  }
  for(let i=0;i<7;i++)add(hammer,i%2?steel:carbon,0,1.86+i*.12,0,.22,.086,.22,shaft)
  const wall=new T.Group(),panels=[],anchors=[]
  wall.name='Aegis';scene.add(wall)
  const grid=new T.MeshBasicMaterial({color:0x67cee1,transparent:true,opacity:.27,depthWrite:false})
  const pane=new T.MeshBasicMaterial({transparent:true,depthWrite:false,side:T.DoubleSide,color:0x33bad2,opacity:.22})
  for(const side of [-1,1]){
    const wing=new T.Group()
    wall.add(wing);panels.push(wing)
    add(wing,pane,2.5*side,3.78,0,5,7.56,.14)
    for(const y of [.13,7.42]){
      add(wing,steel,side*2.5,y,0,5,.27,.4)
      add(wing,strip,side*2.5,y,.235,5,.087,.07)
    }
    for(let j=1;j<=8;j++){
      add(wing,grid,side*2.5,j*.835,0,5,.014,.18)
      add(wing,grid,side*j*.6,3.78,0,.012,7.33,.18)
    }
    const p=new T.Group();wall.add(p);anchors.push(p)
    add(p,carbon,0,3.71,0,.43,7.56,.68)
    for(let j=0;j<5;j++){
      add(p,steel,0,.88+j*1.46,0,.55,1.32,.77)
      add(p,strip,0,.88+j*1.46,.4,.19,1.03,.08)
    }
    add(p,paint,0,.25,0,.92,.82,1.55)
  }
  wall.visible=false
  const bit=new T.Group()
  scene.add(bit)
  const rotor=pilot.root.getObjectByName('Auger')
  const cutter=rotor.parent
  let plates=[],crest=null,health=0
  function reset(rig){
    wall.visible=bit.visible=hammer.visible=false
    bit.clear();health=0
    gun.rotation.set(0,0,0);rotary.position.z=0
    if(crest){wall.remove(crest);crest=null}
    plates=[]
    pilot.shield=rig.layout.ArmL==='shield'
    cutter.visible=rig.drill
    rotor.visible=true
    pilot.parts.ArmL.traverse(n=>{if(n.userData.shield){plates.push(n);n.visible=pilot.shield}})
    hammer.scale.setScalar(({heavy:1,medium:.88,light:.78})[rig.layout.Core])
  }
  function wield(active,smash){
    hammer.visible=active
    if(active){
      const {wind=0,drive=0}=smash||{}
      // World-space swing relative to the hull. Cancel elbow rotation so the
      // forearm and hammer don't sum their wind-up angles into a full spin.
      const q=new T.Quaternion().setFromEuler(new T.Euler(-.92+1.17*wind-1.55*drive,.23+.35*drive,-.20+.31*drive,'YXZ'))
      hammer.quaternion.copy(wrist.getWorldQuaternion(new T.Quaternion()).invert())
        .multiply(pilot.root.quaternion).multiply(q)
    }
  }
  const samples=[]
  for(const z of [-1.57,0,1.57])for(const x of [-.69,0,.69])
    for(const y of [3.19,4.57])samples.push(new V(x,y,z))
  samples.push(new V(0,3.88,0))
  function sweepHead(s,cast){
    hammer.updateWorldMatrix(true,false)
    const points=samples.map(p=>p.clone().applyMatrix4(hammer.matrixWorld))
    let best,first=Infinity
    if(s.prevHead)for(let i=0;i<points.length;i++){
      const p=s.prevHead[i],delta=points[i].clone().sub(p),d=delta.length()
      if(d<.001)continue
      const hit=cast(new T.Ray(p,delta.divideScalar(d)),d)
      if(hit.point!==hit.unit?.point&&hit.point!==hit.structures[0]?.point&&hit.point!==hit.terrain?.point)continue
      const fraction=hit.point.distanceTo(p)/d
      if(fraction<first){best=hit;first=fraction}
    }
    s.prevHead=points
    return best
  }
  function beginWall(goal,k){
    wall.position.copy(goal);wall.rotation.copy(pilot.root.rotation);wall.scale.setScalar(k)
    const plate=plates.find(n=>n.name==='shield/metal')
    if(plate){
      crest=plate.clone(false)
      crest.position.set(0,3.84,.17);crest.rotation.set(0,Math.PI,0);crest.layers.set(0)
      wall.add(crest)
    }
    plates.forEach(n=>n.visible=false)
    pilot.shield=false
    wall.visible=true;health=66
    grid.opacity=.27;grid.color.setHex(0x67cee1);pane.opacity=.16
    expand(0)
  }
  function expand(age){
    const t=smooth(age,.13,.72)
    wall.position.y=(1-smooth(age,0,.22))*10
    panels.forEach((wing,i)=>{
      wing.scale.x=Math.max(.002,t)
      anchors[i].position.x=(i?1:-1)*5*t
    })
  }
  function wallHit(ray,max){
    if(!wall.visible)return
    const dir=axis.clone().applyQuaternion(wall.quaternion)
    const n=dir.dot(ray.direction)
    if(Math.abs(n)<1e-6)return
    const distance=dir.dot(wall.position.clone().sub(ray.origin))/n
    if(distance<0||distance>max)return
    const point=ray.at(distance,new V())
    const v=wall.worldToLocal(point.clone())
    if(Math.abs(v.x)<=5*panels[0].scale.x+.22&&v.y>=0&&v.y<=7.57)return {point,distance,barrier:true}
  }
  function blockHit(point,dir,power){
    if(!wall.visible)return
    health=Math.max(0,health-power)
    fx.armorHit(point,dir,10,true);fx.cue('block',point)
    pane.opacity=.52
    grid.opacity=.88
    grid.color.setHex(health<24?0xff9442:0xbeefff)
    if(health===0){wall.visible=false;fx.blast(point,9);fx.chips(point,32,true)}
  }
  function crosses(a,b,pad=0){
    if(!wall.visible)return false
    const p=wall.worldToLocal(a.clone()),q=wall.worldToLocal(b.clone())
    const t=p.z*q.z<=0&&p.z!==q.z?p.z/(p.z-q.z):1
    return Math.abs(T.MathUtils.lerp(p.x,q.x,t))<5+pad&&
      (p.z*q.z<=0||Math.abs(q.z)<pad&&Math.abs(q.z)<Math.abs(p.z))
  }
  function eject(dir){
    const drill=rotor.clone()
    drill.traverse(n=>n.layers.set(0))
    drill.rotation.set(0,0,0);drill.position.set(0,0,0)
    bit.add(drill);bit.visible=true
    rotor.getWorldPosition(bit.position);rotor.getWorldScale(bit.scale)
    bit.quaternion.setFromUnitVectors(axis,dir)
    cutter.visible=false
    return bit.position.clone()
  }
  function tick(dt){
    pane.opacity=T.MathUtils.damp(pane.opacity,.135,6,dt)
    grid.opacity=T.MathUtils.damp(grid.opacity,.26,5,dt)
  }
  return {reset,wield,hammer,muzzle,trackGun,spin,sweepHead,wall,beginWall,expand,wallHit,blockHit,crosses,bit,eject,tick,get health(){return health}}
}