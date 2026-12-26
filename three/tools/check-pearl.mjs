// CPU-only. Vite resolves the actual bundled data, Ammo simulates rigid bodies.
// The canvas stub supplies texture handles only. No GPU or browser is started.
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
const context=new Proxy({},{get:(o,k)=>o[k]??(()=>context)})
const surface=()=>({style:{},addEventListener(){},removeEventListener(){},getContext:()=>context})
globalThis.document={createElement:surface,createElementNS:surface,head:{append:s=>s.onload()}}
const entry='pearl-check'
const script=`export {makeGuangzhou} from './src/guangzhou.js'
export {makeDistrict} from './src/structure.js'
export {makePhysics} from './src/debris-physics.js'
export {surfaceAt} from './src/plaza-limits.js'
export {makeBore} from './src/bore.js'
export {makeImpact} from './src/impact.js'
export {shaftsFor} from './src/shafts.js'
export {Scene,Ray,Vector3,ShaderLib,PerspectiveCamera} from 'three'`
const out=await build({root,configFile:false,logLevel:'error',
  plugins:[{name:entry,resolveId:id=>id.replaceAll('\\','/').endsWith(entry)?root+entry+'.js':null,
    load:id=>id===root+entry+'.js'?script:null}],
  build:{write:false,minify:false,lib:{entry,formats:['es'],fileName:entry}}})
const code=out[0].output.find(f=>f.type==='chunk').code
assert(!code.includes('/assets/pearl-'),'new city data must work offline')
try{
  const {makeGuangzhou,makeDistrict,makePhysics,makeBore,makeImpact,PerspectiveCamera,shaftsFor,Scene,Ray,Vector3:V,ShaderLib,surfaceAt}=await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'))
  const scene=new Scene()
  const city=makeGuangzhou(scene)
  const bore=makeBore(scene)
  const physics=await makePhysics(scene)
  const fx=makeImpact(scene,new PerspectiveCamera(),()=>null)
  const world=makeDistrict(scene,physics,fx,()=>{})
  const tower=world.landmark
  const models=city.root.children.find(g=>g.name.includes('PearlFinal'))
  const grids=models.children.filter(m=>m.name.startsWith('Pearl Landscape'))
  const town=models.children.filter(m=>m.name.startsWith('SM_PR_'))
  const visible=models.children.filter(m=>m.name.startsWith('SM_GZ'))
  assert.equal(grids.length,4)
  assert.equal(town.length,156)
  assert.equal(town.reduce((sum,row)=>sum+row.count,0),621)
  const canopies=town.filter(m=>/^SM_PR_Legacy12[56]$/.test(m.name))
  assert.equal(canopies.length,2)
  assert.equal(canopies.reduce((n,m)=>n+m.children[0].count,0),30400)
  for(const mesh of canopies){
    assert(!mesh.material[0].flatShading&&mesh.geometry.attributes.normal)
    const fans=mesh.children[0],matrix=mesh.matrix.clone(),point=new V()
    const bounds=mesh.boundingBox.clone().expandByScalar(.21)
    for(let i=0;i<fans.count;i++){
      fans.getMatrixAt(i,matrix)
      for(let k=0;k<fans.geometry.attributes.position.count;k++)
        assert(bounds.containsPoint(point.fromBufferAttribute(fans.geometry.attributes.position,k).applyMatrix4(matrix)))
    }
  }
  assert.equal(visible.length,48)
  assert.equal(tower.root.children.length,82)
  const mats=new Set()
  for(const root of [models,tower.root]){
    for(const m of root.children){
      const g=m.geometry
      g.computeBoundingBox()
      assert(!g.boundingBox.isEmpty()&&Number.isFinite(g.boundingBox.max.y),m.name)
      for(const mat of [m.material].flat())mats.add(mat)
    }
  }
  for(const mat of mats){
    const shader={...ShaderLib.standard,uniforms:{}}
    mat.onBeforeCompile(shader)
    assert(mat.fog&&shader.fragmentShader.includes('float rainPath='),'aerial perspective '+mat.name)
    if(shader.fragmentShader.includes('vec2 footprint=max(fwidth(frontage.xy)'))
      assert(shader.fragmentShader.includes('vec4 frontage='))
  }
  const check=(label,from,to,field)=>{
    const ray=new Ray(from,to.clone().sub(from).normalize())
    const hit=world.trace(ray,from.distanceTo(to)+5)[0]
    assert(hit&&hit[field],label+' precise mesh trace')
    const target=hit[field]
    console.log(label,'hit',target.kind,hit.point.toArray().map(x=>x.toFixed(2)))
    const lost=world.blast(hit.point,14,1)
    assert(lost>0&&!(hit.p?.alive??!hit.tower.dead),label+' damage')
    for(let i=0;i<16;i++)world.update(1/60)
    const after=world.trace(ray,from.distanceTo(to)+5)
    assert(!after.some(h=>h[field]===target),label+' ghost collision')
    world.reset()
    const restored=world.trace(ray,from.distanceTo(to)+5)[0]
    assert(restored&&Math.abs(restored.distance-hit.distance)<.002,label+' reset')
  }
  const p=(x,y,z)=>new V(x/100-16,z/100,y/100-57)
  check('West',p(-8385,-4520,2290),p(-10985,-3515,76),'p')
  check('South',p(-9290,6830,1950),p(-11809,3900,274),'p')
  check('Tower',p(-5240,8290,4850),p(-1198.43,2493.05,4000),'tower')
  check('High',p(-5240,8290,6800),p(-717,2607,6000),'tower')
  const street=models.getObjectByName('SM_GZ154'),saved=street.geometry.index
  const probe=new Ray(p(-24335,28487,13000),new V(0,-1,0))
  const first=()=>world.trace(probe,120)[0]
  assert.equal(first().block.id,'SM_GZ154/0/0')
  assert(Math.abs(first().point.y-80.9)<.01)
  assert(world.blast(first().point,22,.79)>0)
  assert(street.geometry.index.array.slice(0,36).every(v=>v===0))
  for(let i=0;i<90;i++){world.update(1/60);fx.update(1/60)}
  assert(Math.abs(first().point.y-70.1)<.01,'shot hits lowered roof')
  assert(scene.getObjectByName('Damaged SM_GZ154/0/0').children[0].count===4)
  assert.equal(first().block.floors,5,'one local failure transfers to its two neighbours')
  const clouds=scene.children.find(m=>m.geometry?.attributes?.shape&&m.geometry.attributes.state)
  const sparks=scene.children.find(m=>m.geometry?.attributes?.head&&m.geometry.attributes.tint)
  assert(clouds.geometry.instanceCount>0,'ejected floor dust')
  world.reset();fx.reset()
  assert.equal(clouds.geometry.instanceCount+sparks.geometry.instanceCount,0)
  assert.strictEqual(street.geometry.index,saved)
  assert(Math.abs(first().point.y-80.9)<.01&&!scene.getObjectByName('Damaged SM_GZ154/0/0'))
  // Every source solid must be independently addressable, including the
  // instanced Quarter buildings. Use a small blast to avoid neighbouring bays.
  const source=JSON.parse(readFileSync(root+'gz-lab/pearl-roofs.json','utf8'))
  const copies=models.children.filter(m=>m.isInstancedMesh).map(m=>[m,m.geometry.index,m.instanceMatrix.array.slice()])
  const probes=source.map(({id,hull})=>{
    const v=hull.map(a=>p(...a))
    const aim=v[4].clone().lerp(v[6],.25)
    const ray=new Ray(aim.clone().add(new V(0,2,0)),new V(0,-1,0))
    const trace=()=>{
      const hits=[]
      tower.blocks.trace(ray,7,hits)
      return hits.find(h=>h.block.id===id)
    }
    assert(Math.abs(trace().distance-2)<.001,'initial roof alignment '+id)
    return {id,aim,trace}
  })
  const print=console.info
  try{
    console.info=()=>{}
    for(const {aim} of probes)tower.blocks.blast(aim,.2,1)
    assert.equal(tower.blocks.active.size,100)
    tower.blocks.start()
    for(let i=0;i<18;i++)world.update(1/60)
    for(const {id,trace} of probes){
      assert(Math.abs(trace().distance-5.6)<.001,'failed local quadrant '+id)
      const damaged=scene.getObjectByName('Damaged '+id)
      assert.equal(damaged.children[0].count,4)
      assert.equal(trace().block.zones[0].body.supportBuilding,id)
      const [name,instance,index]=id.split('/'),visible=models.getObjectByName(name)
      if(name.startsWith('SM_PR_Quarter'))assert.equal(visible.instanceMatrix.array[16*instance],0)
      else assert(visible.geometry.index.array.slice(36*index,36*index+36).every(v=>v===0))
    }
    world.reset();fx.reset()
  }finally{console.info=print}
  for(const [m,index,matrices] of copies){
    assert.strictEqual(m.geometry.index,index,'reset mesh '+m.name)
    assert.deepEqual(m.instanceMatrix.array,matrices,'reset instances '+m.name)
  }
  for(const {id,trace} of probes)assert(Math.abs(trace().distance-2)<.001,'reset ray '+id)
  console.log('Roof quadrant shots + reset',probes.length)
  // Paired cases with UE Tools/CheckCantonLattice.py
  for(const [radius,count] of [[5.6,2],[28,43]]){
    tower.blast(p(-717,2607,6000),radius)
    assert.equal(tower.stats.columns,count,'cross-engine contact at '+radius+'m')
    world.reset()
  }
  for(let i=-3;i<=3;i++){
    const angle=(90+15*i)*Math.PI/180
    tower.blast(p(Math.cos(angle)*3200,Math.sin(angle)*3200,1300),13.4)
  }
  console.log('Load path',tower.stats,'joint count',physics.jointCount)
  assert(tower.stats.columns>0&&tower.stats.stress>=1)
  assert.equal(tower.stats.released,10)
  assert.equal(physics.jointCount,9)
  world.reset()
  // Normal two-hit sequence read from the browser's Direct contact events.
  world.blast(new V(-23.431255,59.968669,-29.964200),22,.79)
  assert(tower.stats.stress<1&&tower.stats.released===0)
  for(let i=0;i<60*6;i++)world.update(1/60)
  world.blast(new V(-42.102218,59.957724,-55.460490),22,.79)
  assert(tower.stats.stress>=1&&tower.stats.released>0)
  const tipping=scene.children.filter(m=>m.name.startsWith('Tower135 · '))
  const impacts=[],log=console.info
  console.info=line=>{
    if(line.startsWith('Canton tower event ')){
      const event=JSON.parse(line.slice(19))
      if(event.event==='fracture')impacts.push(event)
    }
    log(line)
  }
  assert.equal(tipping.length,tower.stats.released)
  let top,peakSmoke=0,peakStreaks=0
  for(let i=0;i<60*24;i++){
    world.update(1/60)
    fx.update(1/60)
    if(tower.stats.split){
      peakSmoke=Math.max(peakSmoke,clouds.geometry.instanceCount)
      peakStreaks=Math.max(peakStreaks,sparks.geometry.instanceCount)
    }
    if(i%120===0){
      const all=scene.children.filter(m=>m.name.startsWith('Tower135'))
      top=Math.max(...all.map(m=>m.position.y))
      console.log(i/60,'s',top.toFixed(2),tower.stats.split,physics.jointCount)
    }
  }
  console.info=log
  console.log('Peak smoke and sparks',peakSmoke,peakStreaks)
  assert(peakSmoke>100&&peakSmoke<=448&&peakStreaks>15&&peakStreaks<=640)
  assert.equal(clouds.geometry.instanceCount+sparks.geometry.instanceCount,0,'old impact effects expire')
  const supportHeight=checkContacts(impacts,surfaceAt)
  assert(top<supportHeight+20,'all storeys must land on buildings or ground')
  assert(tower.stats.split>=6&&tower.stats.fragments>15,'secondary impacts must break storeys')
  world.reset()
  assert.equal(tower.stats.lost,0)
  assert.equal(physics.jointCount,0)
  assert(!scene.children.some(m=>m.name.startsWith('Tower135')))
  for(const {geometry:g} of tower.root.children)
    assert(!g.index.array.some((v,i,a)=>i%3===0&&v===a[i+1]&&v===a[i+2]),'dead triangle after reset')
  const origin=p(-5240,8290,6800),shaft=p(-717,2607,6000)
  const ray=new Ray(origin,shaft.clone().sub(origin).normalize())
  const seen=new Set()
  assert(world.sweep(ray,origin.distanceTo(shaft)+2,seen).length>0)
  world.update(1/60)
  assert(tower.stats.columns>0&&tower.stats.stress>0,'swept beam load')
  assert.equal(world.sweep(ray,origin.distanceTo(shaft)+2,seen).length,0)
  world.reset()
  const knee=shaft.clone().setY(55)
  assert(world.ram(knee,knee,1,{Head:1,ArmL:1})>0)
  assert(tower.stats.columns>0&&tower.stats.stress>0,'ram load')
  world.reset()
  const field=shaftsFor(scene)
  const west=world.buildings[1]
  field.open(west,23,true)
  assert(!field.bases.some(box=>box.containsPoint(new V(west.x,-4,west.z))),'foundation must open')
  world.update(1/60)
  assert(world.stats.detached>0&&west.cells.some(c=>c.dynamic),'undercut columns must release real floor bodies')
  world.reset()
  assert.equal(field.bases.length,2)
  assert(world.buildings.every(b=>b.cells.every(c=>!c.dynamic&&!c.undercut)),'support after reset')
  const pavement=city.root.children.find(m=>m.name==='可钻路面')
  const intact=pavement.geometry.index.count
  const down=new Ray(new V(33.1,10,75.2),new V(0,-1,0))
  const traceGround=()=>bore.trace(down,90).point.y
  assert.equal(traceGround(),0)
  field.open(new V(33,0,75),14,true)
  assert(field.contains(33,75)&&pavement.geometry.index.count!==intact,'tunnel aperture')
  assert(traceGround()<-5&&Math.abs(traceGround()-field.floorAt(33.1,75.2))<.01)
  bore.mark(new V(33,0,75),-34,12)
  assert(Math.abs(traceGround()+34)<.1,'drill ray reaches floor')
  assert(!bore.trace(down,20),'no phantom lid')
  const side=bore.trace(new Ray(new V(33,-14,75),new V(1,0,0)),24)
  assert(side&&side.distance>10&&side.distance<14,'drill wall')
  const shard=x=>{
    const hull=[]
    for(const x of [-.44,.44])for(const y of [-.08,.08])for(const z of [-.34,.34])hull.push(new V(x,y,z))
    return physics.add({pos:new V(x,2,75),mass:1,velocity:new V(0,-36,0),tower:{hull},facade:true})
  }
  const pit=shard(33),road=shard(58)
  for(let f=0;f<120;f++)physics.step(1/60)
  console.log('Road and tunnel fragment centers',road.pos.y,pit.pos.toArray())
  assert(pit.pos.y< -25&&pit.pos.y> -35,'physical tunnel remains open down to its floor')
  assert(road.pos.y>=0&&road.pos.y<.25,'intact road catches a fast thin fragment')
  world.reset()
  bore.reset()
  assert.equal(traceGround(),0)
  assert.equal(field.holes.length+field.chunks.size,0)
  assert.equal(pavement.geometry.index.count,intact)
  console.log('PEARL WEB OK',grids.length,town.length,visible.length,tower.root.children.length,world.buildings.map(b=>b.members.length))
}catch(e){
  console.error(e.name,e.message,String(e.stack).split('\n').slice(1,7).map(line=>line.slice(0,65)+'...'+line.slice(-14)))
  process.exitCode=1
}
