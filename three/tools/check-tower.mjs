// Replay recorded projectile contacts through the production Ammo solver.
// Node + Vite in memory only. No GPU, browser or prerecorded tower movement.
import {build} from 'vite'
import {readFileSync} from 'node:fs'
import {createRequire} from 'node:module'
import {fileURLToPath} from 'node:url'
import {dirname} from 'node:path'
import assert from 'node:assert/strict'
import {checkContacts} from './tower-contacts.mjs'
const require=createRequire(import.meta.url)
const root=fileURLToPath(new URL('../',import.meta.url)).replaceAll('\\','/')
const ammoPath=require.resolve('three/addons/libs/ammo.wasm.js')
const module={exports:{}}
Function('exports','module','require','__filename','__dirname',readFileSync(ammoPath,'utf8'))(
  module.exports,module,require,ammoPath,dirname(ammoPath))
const ammo=await module.exports({wasmBinary:readFileSync(require.resolve('three/addons/libs/ammo.wasm.wasm'))})
globalThis.window={Ammo:()=>ammo}
globalThis.document={createElement:()=>({}),head:{append:s=>s.onload()}}
const entry='tower-check'
const script=`export {makeLandmark} from './src/landmark.js'
export {installPearl} from './src/pearl.js'
export {makePhysics} from './src/debris-physics.js'
export {surfaceAt} from './src/plaza-limits.js'
export {towerOverview} from './src/tower-view.js'
export {Scene,Vector3,PerspectiveCamera} from 'three'`
const out=await build({root,configFile:false,logLevel:'error',
  plugins:[{name:entry,resolveId:id=>id.replaceAll('\\','/').endsWith(entry)?root+entry+'.js':null,
    load:id=>id===root+entry+'.js'?script:null}],
  build:{write:false,minify:false,lib:{entry,formats:['es'],fileName:entry}}})
const code=out[0].output.find(f=>f.type==='chunk').code
try{
  const {makeLandmark,makePhysics,towerOverview,PerspectiveCamera,installPearl,Scene,Vector3:V,surfaceAt}=await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'))
  const scene=new Scene(),physics=await makePhysics(scene),bodies=new Map()
  const solver={...physics,add(p){
    const h=physics.add(p);bodies.set(h,p);return h
  },remove(h){bodies.delete(h);physics.remove(h)}}
  const events=[]
  console.info=(line)=>{if(line.startsWith('Canton tower event '))events.push(JSON.parse(line.slice(19)))}
  installPearl(scene)
  const sounds=[]
  const tower=makeLandmark(scene,solver,new Proxy({},{get:(_,key)=>key==='cue'?
    (type,point)=>sounds.push({type,point:point.clone()}):()=>{}}))
  const camera=new PerspectiveCamera(52,16/9,.29,2600)
  function track(){
    towerOverview(camera,tower)
    camera.clearViewOffset();camera.updateMatrixWorld()
    assert(Math.abs(camera.projectionMatrix.elements[5]-1/Math.tan(camera.fov*Math.PI/360))<1e-9)
  }
  track()
  assert(camera.fov===58&&camera.position.equals(new V(-551,180,-357)))
  let lastDrop=0,peakX=0,peakY=0
  const hz=Number(process.argv[2])||60
  const costs=[]
  const update=()=>{
    const start=performance.now()
    tower.update(1/hz,physics.step(1/hz))
    costs.push(performance.now()-start)
  }
  tower.blast(new V(-23.429826,60.012444,-29.968521),22)
  for(let i=0;i<6*hz;i++)update()
  assert.equal(tower.stats.columns,29)
  assert.equal(tower.stats.released,0)
  assert(!sounds.some(s=>s.type.startsWith('tower_')),'damaged columns alone cannot sound a collapse')
  tower.blast(new V(-42.103952,59.971029,-55.449019),22)
  assert.equal(tower.stats.columns,50)
  assert.equal(tower.stats.hinge,60)
  assert.equal(tower.stats.released,9)
  assert.deepEqual(sounds.filter(s=>s.type.startsWith('tower_')).map(s=>s.type),['tower_break'])
  const axis=new V(...events.find(e=>e.event==='release').axis).normalize()
  const up=new V(0,1,0),deg=180/Math.PI
  let firstBreak=-1,firstLean=0,flex=0,rise=0,maxHeight=0,maxSpeed=0
  function slope(body){
    const d=up.clone().applyQuaternion(body.rot)
    return Math.atan2(d.dot(axis),d.y)*deg
  }
  for(let f=0;f<=hz*24;f++){
    const t=f/hz
    if(f>0)update()
    track()
    if(t>16&&t<18.3)assert.equal(camera.fov,44)
    if(t>18.3&&t<22.5){
      const u=(t-18.3)/4.2
      assert(Math.abs(camera.fov-(44-6*u*u*(3-2*u)))<.001,'smooth roof approach')
    }
    assert(tower.drop>=lastDrop&&tower.drop<=1)
    lastDrop=tower.drop
    const all=[...bodies.keys()].filter(h=>h.storey!==undefined||h.towerDebris)
    const current=all.filter(h=>h.storey!==undefined).sort((a,b)=>a.storey-b.storey)
    let bend=0
    for(let i=1;i<current.length;i++)if(current[i-1].storey===current[i].storey-1)
      bend=Math.max(bend,current[i-1].rot.angleTo(current[i].rot)*deg)
    const crown=current.at(-1)
    if(crown){
      for(const p of bodies.get(crown).tower.hull){
        const ndc=p.clone().applyQuaternion(crown.rot).add(crown.pos).project(camera)
        peakX=Math.max(peakX,Math.abs(ndc.x));peakY=Math.max(peakY,Math.abs(ndc.y))
      }
    }
    const highest=Math.max(...all.map(h=>h.pos.y))
    if(firstBreak<0){
      flex=Math.max(flex,bend)
      if(tower.stats.split){firstBreak=t;firstLean=slope(crown)}
    }
    rise=Math.max(rise,...all.map(h=>h.velocity.y))
    maxSpeed=Math.max(maxSpeed,...all.map(h=>h.velocity.length()))
    if(t>=21)maxHeight=Math.max(maxHeight,highest)
    if(f%hz===0)console.log(t,'s | tilt',current.map(h=>slope(h).toFixed(1)).join('/'),'| top',highest.toFixed(1),'| pieces',tower.stats.fragments)
  }
  // A detached neighbouring bay may rotate independently only after
  // structural contact. Do not silently accept a tower that fell below
  // the collision slab or broke up near-vertical in the air.
  const impacts=events.filter(e=>e.event==='fracture')
  const landings=sounds.filter(s=>s.type==='tower_land')
  assert.equal(landings.length,impacts.length)
  assert(landings.every((s,i)=>s.point.distanceTo(new V(...impacts[i].at))<.02),'land cues follow real contacts')
  assert(sounds.some(s=>s.type==='crush'),'collapsing floors trigger concrete fractures')
  console.log('塔体音效事件',JSON.stringify(Object.fromEntries([...new Set(sounds.map(s=>s.type))].map(type=>[type,sounds.filter(s=>s.type===type).length]))))
  const joint=events.find(e=>e.event==='yield')
  assert(joint&&joint.tilt>=44.5&&joint.tilt<=46,'hinge must yield under rotation')
  assert.equal(new Set(impacts.map(e=>e.group)).size,tower.stats.released)
  const supportHeight=checkContacts(impacts,surfaceAt)
  console.log('plastic',JSON.stringify(impacts.map(e=>[e.group,e.closing,e.peak,e.rms,e.moved,e.vertices])))
  for(const e of impacts){
    assert(e.moved<=e.vertices&&e.vertices>0&&e.rms<=e.peak&&e.peak<=7.6,'plastic bounds')
    assert(e.compression?e.crushSpeed>=3.9:e.closing===e.crushSpeed,'compression load')
    if(e.group<7)assert(e.moved>0&&e.rms>0,'no permanent set on band '+e.group)
  }
  console.log('rebound',rise,'height',maxHeight)
  const sinks=events.filter(e=>e.event==='buildingSettled')
  const hits=events.filter(e=>e.event==='building')
  assert(hits.some(e=>e.source==='storey')&&hits.some(e=>e.source==='debris'),'tower and its fragments load the blocks')
  assert(hits.every(e=>e.impulse>=5600&&e.at.every(Number.isFinite)),'contact force')
  assert(sinks.some(e=>e.topBefore-e.topAfter>7&&e.pieces>0),'a loaded roof must shed floors and drop')
  const footing=events.filter(e=>e.event==='bearing')
  const base=[...bodies.entries()].filter(([,def])=>def.facade&&def.tower)
  console.log('bearing',tower.stats.swept,tower.stats.sweepFaces,base.length,footing.length)
  assert(footing.length>0&&footing.every(e=>e.total===e.faces&&e.at[1]<=tower.stats.hinge))
  assert.equal(tower.stats.sweepFaces,footing.reduce((n,e)=>n+e.faces,0))
  assert.equal(base.length,footing.reduce((n,e)=>n+e.pieces,0))
  const fallen=[...bodies.entries()].filter(([,def])=>def.facade&&!def.tower)
  assert(fallen.length>0&&fallen.length<=96&&fallen.every(([h])=>h.pos.y>surfaceAt(h.pos.x,h.pos.z)-.01),'settled slabs')
  for(const b of tower.blocks.active){
    const latest=sinks.findLast(e=>e.building===b.id)
    assert(latest&&latest.floors===b.floors&&!b.dirty,'settled block '+b.id)
    assert.equal(b.floors,b.zones.reduce((n,z)=>n+z.steps,0))
    for(const z of b.zones){
      assert.equal(z.body.supportBuilding,b.id)
      assert.equal(z.collisionY,z.top,'final collision and visual roof must match')
      const hull=bodies.get(z.body).tower.hull
      assert(Math.abs(Math.max(...hull.map(p=>p.y+z.body.pos.y))-z.top)<.001)
      assert(Math.abs(z.top-latest.heights[z.i])<.006)
      assert([1,2].every(j=>Math.abs(z.steps-b.zones[z.i^j].steps)<=2),'adjacent bays')
    }
  }
  assert(firstBreak>=10&&firstBreak<16&&firstLean>55,'premature failure or no ground contact')
  assert(flex<2&&maxHeight<supportHeight+20&&rise<16,'excessive flex, bounce or late descent')
  assert(impacts.at(-1).seconds<18&&physics.jointCount===0,'all bays must release on contact')
  const motion=events.filter(e=>e.event==='motion')
  console.log('deep',JSON.stringify(motion.at(-1)))
  assert(motion.filter(e=>e.seconds>17).every(e=>e.minClearance>=-.061),'thin fragments escaping under the pavement')
  const sample=t=>motion.find(e=>e.seconds>=t)
  assert(sample(3).tilt>0&&sample(6).tilt>sample(3).tilt&&sample(10).tilt>sample(6).tilt)
  assert(sample(3).load<sample(9).load&&sample(9).bow>sample(3).bow&&sample(3).bow>0,'progressive steel bending')
  assert(motion.filter(e=>e.seconds<firstBreak).every(e=>e.bow<.5),'skin stays close to the collision geometry')
  assert(sample(10).top>sample(12).top&&sample(12).top>sample(14).top)
  assert(sample(19).top>0&&sample(19).top<supportHeight+45,'landed geometry must remain visible')
  console.log('P camera',camera.fov,peakX,peakY)
  assert(peakX<1&&peakY<1,'tower tip must remain framed')
  const roof=new V(...impacts.find(e=>e.building).at)
  assert(tower.firstRoof.distanceTo(roof)<.01&&camera.fov===38)
  const target=roof.clone().add(new V(0,-12,0))
  assert(camera.position.distanceTo(target.clone().add(new V(-87,116,-112)))<.01)
  assert(target.project(camera).setZ(0).length()<.001,'first roof centered')
  towerOverview(camera,{...tower,firstRoof:null})
  assert.equal(camera.fov,44,'no close view without a building contact')
  costs.sort((a,b)=>a-b)
  const q=p=>+costs[Math.floor(costs.length*p)].toFixed(2)
  const summary={hz,firstBreak,firstLean,flex,rise,maxSpeed,maxHeight,impacts:impacts.map(e=>[e.group,e.at[1]]),
    pieces:tower.stats.fragments,blocks:tower.blocks.active.size,slabs:fallen.length,faces:impacts.reduce((n,e)=>n+e.faces,0),
    bow:[sample(3).bow,sample(9).bow],physicsMs:{median:q(.5),p95:q(.95),p99:q(.99)}}
  tower.reset()
  track()
  assert(camera.fov===58&&camera.position.equals(new V(-551,180,-357)))
  assert.equal(physics.jointCount,0)
  assert.equal(bodies.size,0)
  assert.equal(tower.blocks.active.size,0)
  assert.equal(tower.firstRoof,null)
  assert.equal(tower.age,0)
  assert(!scene.getObjectByName('Damaged SM_GZ154/0/0'))
  // After a reset the city foundation must support a falling storey,
  // a thrown rig and a severed plate at the same surveyed elevation.
  // Test the actual Bullet filter and manifold, independently of locomotion.
  physics.reset()
  const hull=[]
  for(const x of [-1,1])for(const y of [-1,1])for(const z of [-1,1])hull.push(new V(x,y,z))
  const boxes=[{offset:new V(),size:new V(2,2,2)}]
  const segment=physics.add({pos:new V(268,5,29),mass:60,tower:{band:8,hull}})
  const rig=physics.add({pos:new V(275,5,29),mass:42,articulated:true,boxes})
  const foot=physics.add({pos:new V(282,5,29),mass:5,boxes})
  const inner=physics.add({pos:new V(225,5,29),mass:42,articulated:true,boxes})
  let supported=false,insideSupport=false
  const exteriorContacts=new Set()
  for(let i=0;i<240;i++){
    for(const hit of physics.step(1/90)){
      if((hit.a===segment&&hit.b.ground)||(hit.b===segment&&hit.a.ground))supported=true
      if(hit.b.ground)exteriorContacts.add(hit.a)
      if(hit.a.ground)exteriorContacts.add(hit.b)
    }
    // Sleeping pairs stop emitting impulses. Retain the actual support
    // event and separately verify the final resting height.
    if(inner.support?.other.ground)insideSupport=true
  }
  const clearance=h=>h.pos.y-surfaceAt(h.pos.x,h.pos.z)-1
  assert(supported&&Math.abs(clearance(segment))<.1,'tower must contact exterior grade')
  for(const part of [rig,foot])assert(exteriorContacts.has(part)&&Math.abs(clearance(part))<.1,'mech and loose armor must rest on exterior grade')
  assert(Math.abs(clearance(inner))<.1&&insideSupport,'live road must support a chassis '+JSON.stringify({insideSupport,clearance:clearance(inner)}))
  console.log('PASS continuous city bearing',JSON.stringify([segment,rig,foot,inner].map(clearance)))
  console.log(JSON.stringify(summary))
}catch(e){
  console.error(e.name,e.message,String(e.stack).split('\n').slice(1,7).map(line=>line.slice(0,65)+'...'+line.slice(-14)))
  process.exitCode=1
}
