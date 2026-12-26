// CPU-only, real Ammo collision world and actual terrain edits. Run with
// node tools/check-support-wake.mjs. No browser, GPU or asset export.
import {build} from 'vite'
import {readFileSync} from 'node:fs'
import {createRequire} from 'node:module'
import {fileURLToPath} from 'node:url'
import {dirname} from 'node:path'
import assert from 'node:assert/strict'
const require=createRequire(import.meta.url)
const root=fileURLToPath(new URL('../',import.meta.url)).replaceAll('\\','/')
const ammoPath=require.resolve('three/addons/libs/ammo.wasm.js')
const module={exports:{}}
Function('exports','module','require','__filename','__dirname',readFileSync(ammoPath,'utf8'))(
  module.exports,module,require,ammoPath,dirname(ammoPath))
const ammo=await module.exports({wasmBinary:readFileSync(require.resolve('three/addons/libs/ammo.wasm.wasm'))})
globalThis.window={Ammo:()=>ammo}
globalThis.location={search:'?avenue=1'}
const paint=new Proxy({},{get:()=>()=>paint})
globalThis.document={createElement:()=>({getContext:()=>paint}),head:{append:s=>s.onload()},
  createElementNS:()=>({addEventListener(){},removeEventListener(){}})}

const entry='support-wake-check'
const script=`export {makePhysics} from './src/debris-physics.js'
export {shaftsFor} from './src/shafts.js'
export {Scene,Vector3} from 'three'`
const out=await build({root,configFile:false,logLevel:'error',
  plugins:[{name:entry,resolveId:id=>id.replaceAll('\\','/').endsWith(entry)?root+entry+'.js':null,
    load:id=>id===root+entry+'.js'?script:null}],
  build:{write:false,minify:false,lib:{entry,formats:['es'],fileName:entry}}})
const code=out[0].output.find(f=>f.type==='chunk').code
const {Scene,Vector3:V,makePhysics,shaftsFor}=await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'))
const scene=new Scene(),physics=await makePhysics(scene),field=shaftsFor(scene)
function box(x,y,z,w=1,h=1,d=1,mass=1){
  const handle=physics.add({pos:new V(x,y,z),mass,boxes:[{offset:new V(),size:new V(w,h,d)}]})
  // Use the same sleeping and contact reporting path as a street section.
  if(mass)handle.sections=[]
  return handle
}
function advance(ticks){
  let impacts=0
  for(let i=0;i<ticks;i++)impacts+=physics.step(1/90).length
  return impacts
}
function sleep(...items){
  advance(540)
  for(const h of items)assert.equal(h.sleeping,true,'not at rest '+h.pos.toArray())
}
function awake(...items){
  for(const h of items)assert.equal(h.sleeping,false,'missed support loss '+h.pos.toArray())
}
function still(item,at){
  assert(item.sleeping,'unrelated body woke '+item.pos.toArray())
  assert(item.pos.distanceTo(at)<1e-5,'unrelated body moved')
}

// Removing one wing from a compound cannot wake a load at the other
// end of the same building. A visual-only edit preserves the rigid body.
{
  const building={parcel:true},pos=new V(0,0,16)
  const towers=[-12,12].map(x=>({offset:new V(x,2,0),size:new V(4,4,4)}))
  let fixed=physics.replaceFixed(null,pos,towers,building)
  const a=box(-12,4.51,16),b=box(12,4.51,16)
  sleep(a,b)
  const keep=b.pos.clone()
  assert.equal(physics.replaceFixed(fixed,pos,[...towers].reverse(),building),fixed)
  physics.step(1/270)
  assert.equal(physics.advanced,0)
  fixed=physics.replaceFixed(fixed,pos,towers.slice(1),building)
  physics.step(5/270)
  assert.equal(physics.advanced,2/90)
  awake(a);still(b,keep)
  advance(70)
  assert(a.pos.y<3)
  still(b,keep)
  assert.equal(physics.replaceFixed(fixed,pos,[],building),null)
  advance(1);awake(b)
  console.log('PASS fixed compound unchanged, partial and final support loss, physics clock')
}
physics.reset()

// A stack is one contact island, not the whole street it stands on.
{
  const stack=[box(0,.53,0),box(0,1.55,0),box(0,2.57,0)]
  const remote=box(56,.53,0),nearby=box(15,.53,0)
  sleep(...stack,remote,nearby)
  const a=remote.pos.clone(),b=nearby.pos.clone()
  field.open({x:0,z:0},5,true)
  advance(1)
  awake(...stack);still(remote,a);still(nearby,b)
  const contacts=advance(140)
  assert(contacts>0&&stack.every(h=>h.pos.y<0),'missing impact with the new crater floor')
  still(remote,a);still(nearby,b)
  field.open({x:0,z:0},5,true)
  field.open({x:1,z:1},6,true)
  advance(5)
  still(remote,a);still(nearby,b)
  console.log('PASS stack fell, crater caught debris, adjacent and distant islands remained asleep')
}
physics.reset()

// The beam's centre and load are outside the removed pier's AABB.
// The other pier is still present, so the assembly rotates after release.
{
  const pier=box(-24,2,30,2,4,3,0)
  box(0,2,30,2,4,3,0)
  const beam=box(-12,4.51,30,26,1,2,28)
  const payload=box(-.6,5.54,30)
  const remote=box(56,.53,30)
  sleep(beam,payload,remote)
  const far=remote.pos.clone()
  physics.remove(pier)
  advance(1)
  awake(beam,payload);still(remote,far)
  advance(60)
  assert(beam.pos.y<4&&Math.abs(beam.rot.z)>.01,'beam failed to rotate about its remaining support')
  still(remote,far)
  console.log('PASS remote end of bridge and its payload reacted to local pier removal')
}
physics.reset()

// Excavate underneath just one foot of a single compound span. Neither
// its centre nor the load at the opposite end are in the crater.
{
  const beam=physics.add({pos:new V(-12,2.51,10),mass:28,boxes:[
    {offset:new V(),size:new V(26,1,2)},
    ...[-12,12].map(x=>({offset:new V(x,-1.5,0),size:new V(2,2,2)}))
  ]})
  beam.sections=[]
  const payload=box(-.6,3.54,10),remote=box(56,.53,10)
  sleep(beam,payload,remote)
  const far=remote.pos.clone()
  field.open({x:-24,z:10},4.5,true)
  advance(1)
  awake(beam,payload);still(remote,far)
  advance(60)
  assert(beam.pos.y<2.2&&Math.abs(beam.rot.z)>.01,'compound bridge ignored crater under its foot')
  still(remote,far)
  console.log('PASS excavating one foot tipped the compound bridge and woke the opposite payload')
}
physics.reset()

// Shared joints transmit release even when the endpoints have no contact.
{
  const base=box(0,1,60,2,2,2,0)
  box(13,1,60,2,2,2,0)
  const a=box(0,2.51,60),b=box(13,2.51,60),far=box(45,.5,60)
  const joint=physics.link(a,b,new V(6.5,2.51,60),[0,0,0],[0,0,0])
  sleep(a,b,far)
  const pos=far.pos.clone()
  physics.remove(base);advance(1)
  awake(a,b);still(far,pos)
  assert.equal(physics.jointCount,1)
  physics.unlink(joint);advance(60)
  assert.equal(physics.jointCount,0)
  assert(a.pos.y<1&&b.pos.y>2)
  still(far,pos)
  console.log('PASS constraint island and independent supports')
}
physics.reset()

// At the same XZ, deep excavation must not wake an intact street roof.
{
  const upper=box(0,.53,90)
  field.blastAt({x:0,y:-35,z:90},6)
  const floor=field.floorAt(0,90,-32)
  assert(Number.isFinite(floor)&&floor< -35)
  const lower=box(0,floor+.56,90)
  sleep(upper,lower)
  const street=upper.pos.clone(),initial=lower.pos.clone()
  field.blastAt({x:0,y:-35,z:90},6)
  advance(1);still(upper,street);still(lower,initial)
  field.blastAt({x:0,y:floor,z:90},6)
  advance(1);awake(lower);still(upper,street)
  assert(advance(140)>0&&lower.pos.y<floor-1)
  still(upper,street)
  console.log('PASS repeated excavation, underground support loss and intact road above')
}
physics.reset()
assert.equal(field.chunks.size,0)
assert.equal(physics.jointCount,0)
