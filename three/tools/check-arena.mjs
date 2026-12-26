// Exercise the bundled scene and actual volume code on CPU, including re-entry
// after reset. No overrides of game state or fallback geometry.
import assert from 'node:assert/strict'
import {fileURLToPath} from 'node:url'
import {build} from 'vite'
const root=fileURLToPath(new URL('../',import.meta.url)).replaceAll('\\','/')
const entry='arena-check'
const script=`export {Scene,Group,Vector3,Ray,Raycaster} from 'three'
export * from './src/plaza-limits.js'
export {combatHP} from './src/locomotion.js'
export {penetration,settleChassis} from './src/thermal.js'
export {reactions} from './src/reactions.js'
export {makeGuangzhou} from './src/guangzhou.js'
export {makeBore} from './src/bore.js'
export {shaftsFor} from './src/shafts.js'
export {pursuit,advancePursuit} from './src/pursuit.js'
export {trajectory} from './src/ordnance.js'`
const out=await build({root,configFile:false,logLevel:'error',
  plugins:[{name:entry,resolveId:id=>id.replaceAll('\\','/').endsWith(entry)?root+entry+'.js':null,
    load:id=>id===root+entry+'.js'?script:null}],
  build:{write:false,minify:false,lib:{entry,formats:['es'],fileName:entry}}})
const code=out[0].output.find(f=>f.type==='chunk').code
const context=new Proxy({},{get:(o,k)=>o[k]??(()=>context)})
const surface=()=>({style:{},addEventListener(){},removeEventListener(){},getContext:()=>context})
globalThis.document={createElement:surface,createElementNS:surface}
try{
  const {Scene,Group,Ray,Raycaster,Vector3:V,reactions,canExcavate,inPlaza,confineTunnel,bounds,moveOnGrade,spendRange,surfaceAt,makeGuangzhou,combatHP,penetration,settleChassis,
    makeBore,shaftsFor,pursuit,advancePursuit,trajectory}=await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'))
  assert.equal(spendRange(139,138.99999999999997),0)
  assert.equal(spendRange(74,74.01),0)
  assert.equal(Math.ceil(spendRange(74,73.98)),1)
  assert.deepEqual(bounds,{x:[-272,240],z:[-189,323],lava:-192})
  for(const axis of ['x','z'])for(const side of [0,1]){
    const p=new V();p[axis]=bounds[axis][side];assert(canExcavate(p))
    p[axis]+=side?.01:-.01;assert(!canExcavate(p))
    p.y=surfaceAt(p.x,p.z)
    const before=p.clone()
    confineTunnel(p,9.2)
    assert(p.equals(before)&&penetration(p)<0)
    p.y=-42
    confineTunnel(p,9.2)
    assert(canExcavate(p))
  }
  for(const y of [-156,-191.99])assert(canExcavate(new V(0,y,0)))
  assert(!canExcavate(new V(0,-192,0)))
  const scene=new Scene(),city=makeGuangzhou(scene),bore=makeBore(scene),field=shaftsFor(scene)
  const bank=[-170.6666666667-16,-245.777777778-57]
  assert(Math.abs(surfaceAt(...bank)+15)<.001,'north riverbed must use actual R16 Landscape')
  const pool=city.root.getObjectByName('CantonMagma')
  assert(pool)
  const vertices=pool.geometry.attributes.position
  assert.equal(vertices.count,6)
  for(let i=0;i<vertices.count;i++){
    assert.equal(vertices.getY(i),bounds.lava)
    assert(inPlaza(vertices.getX(i),vertices.getZ(i)))
  }
  for(const [x,z] of [[268,29],[-279,-204],[269,-194],[-286,348],[251,357],[-80,341],[38,-202],[37,91],[490,73],bank]){
    const ray=new Raycaster(new V(x,50,z),new V(0,-1,0))
    const grade=surfaceAt(x,z)
    assert(Math.abs(bore.trace(ray.ray,300).point.y-grade)<.001)
    assert.equal(field.floorAt(x,z),grade)
    if(!inPlaza(x,z)){
      const tiles=city.root.getObjectsByProperty('isMesh',true).filter(m=>m.name.startsWith('Pearl Landscape '))
      city.root.updateMatrixWorld(true)
      assert(Math.abs(ray.intersectObjects(tiles)[0].point.y-grade)<.001,'mapped grade must match the rendered R16 terrain')
      assert.equal(ray.intersectObject(pool).length,0)
      assert(penetration(new V(x,grade-1,z))<0)
      const rig={root:new Group(),downSpeed:0,feet:[]}
      rig.root.position.set(x,grade+1,z)
      for(let i=0;i<60;i++)settleChassis(rig,field,1/60)
      assert.equal(rig.root.position.y,grade)
      assert.equal(rig.downSpeed,0)
    }else{
      assert(Math.abs(ray.intersectObject(pool)[0].point.y-bounds.lava)<.001)
      assert.equal(penetration(new V(x,bounds.lava,z)),0)
      assert(penetration(new V(x,bounds.lava-.01,z))>0)
    }
  }
  field.open(new V(bounds.x[1]-5,0,10),25,false,bounds.lava-3)
  assert(field.solidAt(bounds.x[1]+.1,-42,10),'lateral bedrock')
  assert.equal(field.floorAt(bounds.x[1]+.1,10),surfaceAt(bounds.x[1]+.1,10))
  field.clear()
  const recoil=reactions(field,{ram(){}},{dust(){}})
  const bot=()=>({root:new Group(),parts:{Core:{parent:new Group()},Legs:new Group()},hp:combatHP({Core:100,Legs:1})})
  const a=bot(),b=bot()
  a.root.scale.setScalar(8.75)
  for(const axis of ['x','z'])for(const side of [0,1]){
    const p=a.root.position.set(0,0,0),dir=new V()
    dir[axis]=side?1:-1
    p[axis]=bounds[axis][side]-dir[axis]*1.2;p.y=surfaceAt(p.x,p.z)
    recoil.push(a,dir,1)
    for(let i=0;i<12&&inPlaza(p.x,p.z);i++){recoil.restore();recoil.step(1/60,a,b,{})}
    assert(!inPlaza(p.x,p.z),'knockback blocked on '+axis+side)
    assert(penetration(p)<0)
    recoil.clear()
  }
  const foundation=city.root.getObjectByName('服务楼 · 可贯穿基础')
  const uncut=city.root.getObjectByName('SM_PR_Legacy153')
  assert.equal(uncut.geometry.index.count,43*12*3)
  const down=new V(0,-1,0)
  const shot=(x,z)=>bore.trace(new Ray(new V(x,24,z),down),280)?.point.y
  const floor=(x,z)=>field.floorAt(x,z)
  for(const [x,z] of [[0,0],[-97,140],[-185,255],[212,-172],[-229,-135],[203,284],[-125.85,-92.15],[-134.09,-18]]){
    const pad=z===-92.15||z===-18
    const grade=pad?-3.445:surfaceAt(x,z)
    assert(Math.abs(shot(x,z)-grade)<.01&&Math.abs(floor(x,z)-grade)<.01,'grade '+[x,z,grade,shot(x,z),floor(x,z)])
    const caster=new Raycaster(new V(x,24,z),down)
    if(pad)assert(caster.intersectObject(foundation).length)
    field.open({x,z},12,true)
    assert(floor(x,z)<grade-5&&Math.abs(shot(x,z)-floor(x,z))<.05,'exposed soil '+[x,z,shot(x,z),floor(x,z)])
    if(pad)assert.equal(caster.intersectObject(foundation).length,0,'foundation lid')
    field.clear()
    assert.equal(field.bases.length,2)
    assert(Math.abs(shot(x,z)-grade)<.01,'uncut after reset')
  }
  const player={root:{position:new V(2,-145,236),scale:{x:8.75}},targets:{Core:{}}}
  const enemy={root:{position:new V(2,0,-19),scale:{x:8.75}},hp:combatHP({Legs:1,ArmR:1})}
  field.drill(player.root.position,null,8.75)
  const path=()=>new Ray(player.root.position.clone().add(new V(0,43,0)),new V(0,0,-1))
  assert(field.solidAt(2,-102,122)&&!field.solidAt(2,-102,236))
  assert(!field.contains(2,236),'isolated tunnel must retain the roof')
  const cannon=trajectory(path().origin,{azimuth:0,elevation:0,speed:145},(r,d)=>bore.trace(r,d))
  assert(Number.isFinite(cannon.flight)&&cannon.hit&&cannon.impactRange>46&&cannon.impactRange<53,'cannon reaches tunnel wall')
  for(let i=0;i<3;i++){
    const order=pursuit(player,enemy,true,field)
    for(let n=1;n<=30;n++)advancePursuit(order,order.walkTime*n/30,enemy.root.position,field,8.75)
    const range=player.root.position.distanceTo(enemy.root.position)
    const wall=bore.trace(path(),range)
    if(!i)assert(wall&&wall.distance<range,'stone must intercept fire between separated shafts')
    if(i===2)assert(!wall,'following turns can join the swept volume')
    console.log('enemy pursuit',i+1,range,'rock',wall?.distance)
  }
  field.clear()
  // The pilot lands 43 m from the enemy shaft. A horizontal drill envelope
  // dragged upwards here used to cut away the pilot's freshly planted feet.
  const pilot=player.root.position,foe=enemy.root.position
  pilot.set(-38.291,-109,67.492)
  player.root.scale.x=9.2
  foe.set(18,0,9)
  field.open(pilot,3.92*9.2,false,-109)
  field.drill(pilot,null,9.2)
  const follow=descend=>{
    const order=pursuit(player,enemy,descend,field)
    let speed=0
    for(let frame=0,dt=1/60;frame*dt<order.finish;frame++){
      const t=(frame+1)*dt
      if(t-dt<order.walkTime)advancePursuit(order,t,foe,field,8.75)
      if(!descend&&t>=order.walkTime)speed=moveOnGrade(foe,field.floorAt(foe.x,foe.z,foe.y+2.5),dt,speed)
    }
  }
  follow(true)
  assert.equal(foe.y,-109)
  pilot.set(6.701,0,66.629)
  follow(false)
  for(const at of [pilot,foe]){
    assert(!field.contains(at.x,at.z),'a drill envelope reached a landing')
    assert(Math.abs(floor(at.x,at.z)-at.y)<.02&&at.y>=-5.12,'unsupported landing')
  }
  console.log('surface return',pilot.toArray(),foe.toArray())
  field.clear()
  const p=new V(55,0,42)
  field.open(p,15,false,-200)
  assert(!Number.isFinite(floor(p.x,p.z))&&shot(p.x,p.z)===undefined,'no artificial catch floor')
  let speed=0
  for(let i=0;i<300&&penetration(p)<=0;i++)speed=moveOnGrade(p,floor(p.x,p.z),1/60,speed)
  assert(penetration(p)>0)
  field.clear()
  assert.equal(field.chunks.size,0)
  console.log('ARENA CPU OK',JSON.stringify(bounds),p.toArray())
}catch(e){
  console.error(e.name,e.message,e.stack.split('\n').slice(1,4).map(s=>s.slice(0,120)+'…'+s.slice(-15)))
  process.exitCode=1
}
