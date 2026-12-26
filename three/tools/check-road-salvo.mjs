// CPU regression of actual shot excavations, re-hits and indexed geometry.
import assert from 'node:assert/strict'
import {fileURLToPath} from 'node:url'
import {build} from 'vite'
const root=fileURLToPath(new URL('../',import.meta.url)).replaceAll('\\','/')
const entry='road-batch-check'
const script=`export {Scene,Vector3,Quaternion,Ray} from 'three'
export {pavingBatch} from './src/paving-batch.js'
export {makeGuangzhou} from './src/guangzhou.js'
export {makeBore} from './src/bore.js'
export {shaftsFor} from './src/shafts.js'
export {warmPaving,fracturePaving} from './src/paving-cuts.js'
export {fracturePaving as coldPaving} from './src/paving-cuts.js?cold'
export {surfaceAt} from './src/plaza-limits.js'`
const out=await build({root,configFile:false,logLevel:'error',
  plugins:[{name:entry,resolveId:id=>id.replaceAll('\\','/').endsWith(entry)?root+entry+'.js':null,
    load:id=>id===root+entry+'.js'?script:null}],
  build:{write:false,minify:false,lib:{entry,formats:['es'],fileName:entry}}})
const ctx=new Proxy({},{get:(o,k)=>o[k]??(()=>ctx)})
const surface=()=>({style:{},addEventListener(){},removeEventListener(){},getContext:()=>ctx})
globalThis.document={createElement:surface,createElementNS:surface}
globalThis.location={search:'?avenue=1'}
const code=out[0].output.find(f=>f.type==='chunk').code
const {Scene,Vector3:V,Quaternion,pavingBatch,Ray,makeGuangzhou,makeBore,shaftsFor,surfaceAt,warmPaving,fracturePaving,coldPaving}=
  await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'))
const scene=new Scene()
makeGuangzhou(scene)
let jets=0,contacts=0
const fx={
  floorDust(p,dir){assert(Number.isFinite(p.length()+dir.length()));jets++},
  dust(p){assert(Number.isFinite(p.length()));contacts++},
  cue(){}
}
const bore=makeBore(scene,fx),field=shaftsFor(scene)

const at=new V(-26.1,0,261.3),near=new V(-.3,0,260.8)
const start=performance.now(),frames=[]
function shot(p){
 const t=performance.now()
 bore.blast(p,22)
 console.log("impact ms",performance.now()-t)
}
function advance(seconds){
 for(let i=0;i<60*seconds;i++){
   const t=performance.now()
   bore.step(1/60)
   frames.push(performance.now()-t)
 }
}
// A partial upload must be byte-identical to repacking every plate.
function checkLandings(){
  const group=new Scene(),parts=new Set()
  const batch=pavingBatch(group,field,null,parts,'incremental',false)
  const ref=pavingBatch(group,field,null,parts,'repacked',false)
  const [actual,expected]=group.children
  let appended=0
  for(let i=0;i<17;i++){
    const item={p:new V(i,0,.7*i),q:new Quaternion(),source:{x:i,z:7},thick:.21,
      ring:[{x:-1,z:-1,nx:0,nz:-1},{x:1,z:-1,nx:1,nz:0},
            {x:1,z:1,nx:0,nz:1},{x:-1,z:1,nx:-1,nz:0}]}
    parts.add(item);batch.append(item)
    if(i===11){parts.delete(parts.values().next().value);batch.changed()}
    batch.update();ref.changed();ref.update()
    const a=actual.geometry,b=expected.geometry
    assert.deepEqual(a.groups,b.groups)
    assert.deepEqual(a.index.array,b.index.array)
    for(const [key,attr] of Object.entries(a.attributes)){
      assert.deepEqual(attr.array,b.attributes[key].array)
      if(key==='position'&&attr.updateRanges[0].start>0){
        assert.equal(attr.updateRanges[0].start,24*3*(parts.size-1))
        appended++
      }
      attr.clearUpdateRanges()
    }
    a.index.clearUpdateRanges()
  }
  assert(appended>=8)
}
checkLandings()
function checkBatches(){
  let drawn=0
  for(const name of ['飞散路面','路面残骸']){
    const mesh=scene.getObjectByName(name)
    if(!mesh.visible)continue
    const g=mesh.geometry
    const {count}=g.drawRange
    assert.equal(g.groups.length,2)
    assert.equal(count,g.groups[0].count+g.groups[1].count)
    let highest=-1
    for(let i=0;i<count;i++)highest=Math.max(highest,g.index.array[i])
    const n=highest+1
    assert(n<=g.attributes.position.count)
    for(const key of ['position','normal','uv','color']){
      const attr=g.attributes[key]
      assert(attr.array.subarray(0,n*attr.itemSize).every(Number.isFinite))
    }
    // Each prism has 6n vertices and 12n-12 indices.
    drawn+=(2*n-count)/12
  }
  const stats=bore.roadReport()
  assert.equal(drawn,stats.moving+stats.sleeping)
  assert(stats.draws<=4)
}
shot(at)
// Real-time interval between contacts in the recorded daylight street run.
advance(2.6)
checkBatches()
shot(near)
advance(8.2)
checkBatches()
const deep=new V(-11,0,260.1)
deep.y=field.floorAt(deep.x,deep.z)
shot(deep)
advance(9)
const result=bore.roadReport()
checkBatches()
assert.equal(result.cuts.length,2,'a deep shot minted another layer of pavement')
assert(field.floorAt(deep.x,deep.z)<deep.y-10)
assert(result.stacked>0&&result.airHits>0&&result.revived>0&&result.recuts>0)
assert.equal(result.submerged,0,'a plate passed through an intact crater floor')
assert.equal(result.moving,0)
assert(jets&&contacts)
const sum=counts=>Object.values(counts).reduce((a,b)=>a+b,0)
for(const c of result.cuts){
  assert(c.partitionErrorM2<.001&&c.solidM2>0&&c.finesM2>0)
  assert.equal(sum(c.sides),c.pieces)
  assert((c.sides[3]||0)<c.pieces)
}
for(const e of result.pulses){
  assert.equal(sum(e.sides),e.recut*2)
  assert(e.areaErrorM2<.00001)
  if(e.recut)assert((e.sides[3]||0)<e.recut*2)
}
assert.equal(result.cuts.reduce((a,c)=>a+c.pieces,0)+result.recuts,result.sleeping)
let blocked=false
for(let x=-35;x<4&&!blocked;x+=2)for(let z=240;z<280&&!blocked;z+=2){
  const hit=bore.trace(new Ray(new V(x,20,z),new V(0,-1,0)),70)
  if(hit?.paving)blocked=true
}
assert(blocked,'the normal weapon path ignored the resting pile')
frames.sort((a,b)=>a-b)
console.log(JSON.stringify({elapsed:performance.now()-start,p95:frames[Math.floor(.95*frames.length)],peak:frames.at(-1),deep,floor:field.floorAt(deep.x,deep.z),result},null,2))
// A drill removes support without any weapon impulse or new road debris.
field.open(at,15,false,-61)
bore.step(1/30)
const unsupported=bore.roadReport()
assert(unsupported.unsupported>result.unsupported&&unsupported.moving>0)
assert.equal(unsupported.recuts,result.recuts)
checkBatches()
bore.reset()
assert.equal(bore.roadReport().draws,0)
assert.equal(field.floorAt(at.x,at.z),surfaceAt(at.x,at.z))
shot(at)
shot(at)
assert.equal(bore.roadReport().cuts.length,1,'repeating a cut generated old material twice')
assert(bore.roadReport().airHits>0,'a second blast in the same frame missed live plates')
checkBatches()

function checkWarmJoints(){
  // Independent module caches. Compare the full emission order and vertices:
  // the debris impulse and material sampling depend on both.
  assert.notEqual(fracturePaving,coldPaving)
  const soil=shaftsFor(new Scene())
  const target=new V(-24.76,11.875,298.11)
  const advance=warmPaving(target,Math.sqrt(22**2-target.y**2))
  assert(advance(),'a single frame warmed the entire blast')
  let frames=1
  while(advance())assert(++frames<2048,'joint warming did not finish')
  assert.equal(soil.chunks.size,0)
  function compare(at,radius){
    const edit=soil.strike(at,radius)
    const collect=fracture=>{
      const rings=[]
      const area=fracture(edit,ring=>rings.push(ring))
      assert(area>0&&rings.length)
      return {area,rings}
    }
    assert.deepEqual(collect(fracturePaving),collect(coldPaving))
  }
  compare(target,22)
  // A short flight ends away from the forecast, overlapping the first hole.
  assert(warmPaving(new V(12,0,292),28)())
  compare(new V(-4,0,294),28)
}
checkWarmJoints()
