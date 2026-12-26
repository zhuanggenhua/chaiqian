// Exercise normal street blast contacts through the production Ammo solver.
// Node + Vite in memory. Rendering and audio are absent. The ray, lot,
// contact patches, terrain cuts, street props and rigid bodies are live.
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
const entry='avenue-check'
const script=`export {makeDistrict,support} from './src/structure.js'
export {blastMembers,sections,bend,compressionSeat,crush} from './src/avenue-structure.js'
export {installPearl} from './src/pearl.js'
export {makePhysics} from './src/debris-physics.js'
export {landingDust,skirt,crest} from './src/avenue-impact.js'
export {shaftsFor} from './src/shafts.js'
export {Scene,Vector3,Ray,Matrix4,Quaternion} from 'three'`
const out=await build({root,configFile:false,logLevel:'error',
  plugins:[{name:entry,resolveId:id=>id.replaceAll('\\','/').endsWith(entry)?root+entry+'.js':null,
    load:id=>id===root+entry+'.js'?script:null}],
  build:{write:false,minify:false,lib:{entry,formats:['es'],fileName:entry}}})
const code=out[0].output.find(f=>f.type==='chunk').code
try{
  const {makeDistrict,makePhysics,support,installPearl,Scene,Vector3:V,Ray,Matrix4,Quaternion,shaftsFor,
    blastMembers,sections,bend,compressionSeat,crush,landingDust,skirt,crest}=await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'))
  // A striking slab can vent concrete high up. Only an actual ground
  // contact may generate the shallow plume, including on a crater floor.
  const kinds=[]
  const dust=landingDust((p,v,w,life,ash,opacity,heat,aspect,delay,kind)=>{
    assert(Number.isFinite(p.length()+v.length()+w+life+ash+opacity+heat+aspect+delay))
    kinds.push(kind)
  })
  const site={normal:new V(0,1,0),center:new V(),impulse:300,closing:11,bays:8}
  assert(dust.hit(new V(0,18,0),{...site,concrete:true}))
  assert(kinds.includes(crest)&&!kinds.includes(skirt))
  assert(dust.hit(new V(0,-8,0),{...site,ground:true}))
  assert(kinds.includes(skirt))
  const count=kinds.length
  dust.hit(new V(.01,-8,0),{...site,ground:true})
  assert.equal(kinds.length,count,'duplicate plume at the same landing')
  assert.deepEqual(dust.counts,{crushes:1,fronts:1})
  dust.reset()
  assert.deepEqual(dust.counts,{crushes:0,fronts:0})
  const scene=new Scene(),physics=await makePhysics(scene)
  installPearl(scene)
  const fx=new Proxy({},{get:()=>()=>{}})
  const d=makeDistrict(scene,physics,fx,()=>{})
  const lots=d.buildings.filter(b=>b.parcel)
  assert.equal(lots.length,12)
  assert.equal(d.stats.members,27760)
  assert.equal(d.stats.bays,1775)
  for(const b of lots){
    assert.equal(support(b).groups.length,0)
    const indexed=b.bearingRows.flatMap(row=>row.cells)
    assert.equal(indexed.length,b.cells.length)
    assert(indexed.every((c,i)=>c===b.cells[i]))
    for(const row of b.bearingRows)for(const c of row.cells)
      assert(row.bounds.containsBox(c.bounds),'bearing filter excludes a reachable bay')
    for(const m of b.members){
      assert.ok(m.mass>0)
      assert.ok(m.parts[0].mesh.geometry.hasAttribute('restCentre'))
      assert.ok(Number.isFinite(m.parts[0].panel.height))
    }
  }
  // Isolate load cases on one real column run without changing the live
  // building. The calibrated shot still has its full contact pressure.
  const apartment=lots.find(b=>b.parcel.lot.x===-700)
  const run=apartment.cells.filter(c=>c.id%16===5&&c.k<8)
  assert.equal(run.length,8)
  assert(run.every(c=>!c.vacant))
  {
    const c=run[0],pier=c.pillar,slab=c.slab
    const point=pier.original.getCenter(new V()).add(new V(-2,0,0))
    const panel={kind:'wall',alive:true,original:pier.original.clone().translate(new V(1.5,0,0))}
    const test={...c,members:[pier,slab,panel],bounds:c.bounds.clone().union(panel.original)}
    function pulse(power,parts=test.members){
      const losses=new Map()
      blastMembers([{...test,members:parts}],point,22,(p,a)=>losses.set(p,a),power)
      return losses
    }
    const full=pulse(.79)
    assert(Math.abs(full.get(pier)-335*(1-pier.original.distanceToPoint(point)/22))<1e-6)
    assert(full.get(pier)>pulse(.25).get(pier))
    assert(full.get(panel)>0&&full.get(panel)<pulse(.79,[panel]).get(panel))
    assert.equal(full.get(panel),pulse(.79,[...test.members].reverse()).get(panel))
  }
  {
    const tilt=new Quaternion().setFromAxisAngle(new V(0,0,1),.32)
    const dt=1/90
    const body=()=>({rot:tilt,transform:new Matrix4().makeRotationFromQuaternion(tilt),
      velocity:new V(),previousVelocity:new V(),spin:new V(),bearingForce:new V(),
      sections:sections(run),reaction:0})
    const falling=body()
    for(let i=0;i<90;i++){
      falling.previousVelocity.copy(falling.velocity);falling.velocity.y-=9.81*dt
      assert.equal(bend(falling,dt),undefined)
    }
    assert(falling.sections.every(j=>j.damage===0),'free fall loaded a tilted shaft')
    function deflect(level,ticks){
      const frame=body()
      const weak=frame.sections.find(j=>j.level===level)
      weak.links*=.22
      for(let i=0;i<90;i+=ticks){
        const failed=bend(frame,ticks*dt)
        if(failed){
          assert.equal(failed.joint.level,level)
          const seat=compressionSeat(failed.joint,failed.load)
          assert.equal(seat.cell.k,level)
          assert.equal(seat.point.y,seat.cell.y)
          assert(seat.point.x<seat.cell.pillar.original.getCenter(new V()).x)
          const next=sections(run.slice(1),frame.sections)
          assert.equal(next.find(j=>j.level===level).damage,failed.joint.damage)
          return i+ticks
        }
      }
      assert.fail('sustained bending failed to break the weakened pier')
    }
    for(const level of [2,6])assert(Math.abs(deflect(level,1)-deflect(level,3))<=3)
    const point=run[0].pillar.original.getCenter(new V())
    const g={cells:run,mass:72,transform:new Matrix4(),rot:new Quaternion(),sections:sections(run)}
    const damage=[]
    const result=crush(g,point,2.56,new V(0,1,0),.33,(p,loss)=>damage.push([p,loss]))
    assert(damage.length>0&&damage.every(([p,loss])=>loss>0&&loss<p.hp))
    assert.equal(result.failure,undefined)
    assert.equal(result.remaining.length,g.sections.length,'a glancing impact sliced an intact floor')
    console.log('pressure, partial crush, free fall, weak sections and retained strain verified')
  }
  const hz=Number(process.argv[2])||60
  const step=(s)=>{for(let i=0;i<Math.round(s*hz);i++)d.update(1/hz)}
  function shoot(x,z,h){
    const start=new V(-88,9,271)
    const ray=new Ray(start,new V(x-16,h,z-57).sub(start).normalize())
    const hit=d.trace(ray,260)[0]
    if(hit?.p?.streetProp)console.log(hit.p.streetProp.kind,hit.point.toArray())
    assert.equal(hit?.p?.cell?.b.parcel.lot.x,-700)
    console.log('hit',hit.p.cell.b.parcel.lot.x,hit.point.toArray())
    const startTime=performance.now()
    d.blast(hit.point,22,.79)
    console.log("blast ms",+(performance.now()-startTime).toFixed(2))
    return hit.point
  }
  step(.1)
  const first=shoot(-7,356,9.92)
  step(7)
  assert.ok(d.stats.largest>30)
  assert.ok(d.stats.detached>d.stats.largest)
  assert.ok(d.stats.secondary>0)
  assert.ok(d.stats.shears+d.stats.flexures>0)
  assert.ok(d.stats.sequence.some(e=>e.type==='unpin'))
  const joints=d.stats.sequence.filter(e=>e.type==='fold')
  for(const f of joints){
    assert(f.lower!==f.upper&&f.level>0&&Number.isFinite(f.maxAngle))
    const children=d.stats.sequence.filter(e=>e.type==='release'&&e.from===f.id)
    assert(children.some(e=>e.id===f.lower)&&children.some(e=>e.id===f.upper))
    const tear=d.stats.sequence.find(e=>e.type==='tear'&&e.id===f.id)
    if(tear?.reason==='opening')assert(tear.angle>0&&tear.t>=f.t)
  }
  console.log('folds',JSON.stringify(joints))
  for(const b of lots)for(const c of b.cells)if(c.dynamic){
    assert.ok(d.clusters.has(c.dynamic))
    assert.ok(c.dynamic.cells.includes(c))
    for(const p of c.members)if(p.alive)assert.ok(p.bounds.min.toArray().every(Number.isFinite))
  }
  const report=()=>({...d.stats,sequence:undefined,live:d.clusters.size,
      largestRemaining:Math.max(0,...[...d.clusters].map(g=>g.cells.length))})
  console.log('single shot',JSON.stringify(report()))
  assert.ok(d.stats.bearingBreaks>0)
  assert.ok(d.stats.buildingContacts>0)
  const g=[...d.clusters].sort((a,b)=>b.cells.length-a.cells.length)[0]
  assert.ok(g)
  const target=g.cells.flatMap(c=>c.members).find(p=>p.alive)
  const point=target.bounds.clampPoint(first,new V())
  d.blast(point,22,.79)
  step(.25)
  assert.ok(d.stats.rehits>0)
  // A rolling floor and settled chips can be tens of metres apart.
  // Aim at a real fragment instead of assuming both share the same radius.
  let fragment
  d.root.traverse(m=>{
    if(!m.isInstancedMesh||!m.name.startsWith('断面碎块')||fragment)return
    const pose=new Matrix4()
    for(let i=0;i<m.count;i++){
      m.getMatrixAt(i,pose)
      const p=new V().setFromMatrixPosition(pose)
      if(p.y>=-.2&&p.y<2){fragment=p;break}
    }
  })
  assert.ok(fragment)
  const prior=d.stats.shardRehits
  d.blast(fragment,3.5,.79)
  assert.ok(d.stats.shardRehits>prior)
  const ground=shaftsFor(scene)
  const base=lots[0].cells[5]
  ground.open(new V(base.x,base.y,base.z),8,true)
  step(.35)
  assert.ok(d.stats.foundationLoss>0)
  console.log('re-hit and footing cut',JSON.stringify(report()))
  d.reset()
  assert.equal(d.stats.lots,12)
  assert.equal(d.stats.members,27760)
  assert.equal(d.clusters.size,0)
  assert.equal(d.stats.sequence.length,0)
  assert.equal(ground.holes.length,0)
  // A vehicle query and direct counter-hit should affect the object in the
  // ray, even with the render shader and canvas omitted.
  const car=d.props.pieces.find(p=>p.kind==='car')
  const start=car.handle.pos.clone().add(new V(0,5,0))
  const ray=new Ray(start,new V(0,-1,0))
  const hit=d.trace(ray,8)[0]
  assert.equal(hit.p?.streetProp===car,true)
  d.laser([hit],ray)
  assert.equal(car.dent,1)
  step(.15)
  assert.equal(d.clusters.size,0)
  console.log('restored and interactive')
}catch(e){
  console.error(String(e.stack).replaceAll(/data:text[^)\s]*/g,'bundle').slice(0,1400))
  process.exitCode=1
}
