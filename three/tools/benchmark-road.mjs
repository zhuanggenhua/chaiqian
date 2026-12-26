// CPU-only WebAve contacts. Include the real terrain callbacks, Bullet
// ground and district supports, but exclude the subsequent structure blast,
// browser rendering and sound. Usage: node tools/benchmark-road.mjs [log] [rounds]
import {build} from 'vite'
import {readFileSync} from 'node:fs'
import {createRequire} from 'node:module'
import {fileURLToPath} from 'node:url'
import {dirname} from 'node:path'
import {createHash} from 'node:crypto'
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

const entry='ground-benchmark'
const script=`export {Scene,Vector3} from 'three'
export {makeGuangzhou} from './src/guangzhou.js'
export {makePhysics} from './src/debris-physics.js'
export {makeDistrict} from './src/structure.js'
export {makeBore} from './src/bore.js'
export {shaftsFor} from './src/shafts.js'`
const out=await build({root,configFile:false,logLevel:'error',
  plugins:[{name:entry,resolveId:id=>id.replaceAll('\\','/').endsWith(entry)?root+entry+'.js':null,
    load:id=>id===root+entry+'.js'?script:null}],
  build:{write:false,minify:false,lib:{entry,formats:['es'],fileName:entry}}})
const code=out[0].output.find(f=>f.type==='chunk').code
const {Scene,Vector3:V,makeGuangzhou,makeBore,shaftsFor,makePhysics,makeDistrict}=
  await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'))
const scene=new Scene()
makeGuangzhou(scene)
const fx=new Proxy({},{get:()=>()=>{}})
const bore=makeBore(scene,fx),field=shaftsFor(scene)
const physics=await makePhysics(scene)
makeDistrict(scene,physics,fx,()=>{})
const init=performance.now()
await bore.prepareCuts({compileAsync:async()=>{},initTexture(){}},null,scene)
const preparation=+(performance.now()-init).toFixed(2)
if(field.chunks.size||field.holes.length||bore.roadReport().cuts.length)throw Error('Preparation changed the live ground')
const contacts=process.argv[2]?readFileSync(process.argv[2],'utf8').split(/\r?\n/)
  .filter(s=>s.startsWith('Direct contact ')).map(s=>JSON.parse(s.slice(15)).point):[
    [-24.75842431113211,11.875,298.1098123908856],
    [27.89,15.176517562095462,298.50531283853934],
    [-13.887645989058797,0,257.4974042453695]
  ]
if(contacts.length!==3)throw Error('Expected three WebAve contacts')
const points=contacts.map(a=>new V(...a))
const rounds=Number(process.argv[3]||6),times=[]
let reference
for(let i=0;i<rounds;i++){
  const samples=[],hash=createHash('sha256')
  for(const p of points){
    const t=performance.now()
    bore.blast(p,22)
    samples.push(+(performance.now()-t).toFixed(2))
    const report=bore.roadReport()
    hash.update(JSON.stringify(report))
    for(const {triangles} of field.chunks.values())hash.update(triangles)
    for(const name of ['飞散路面','路面残骸']){
      const mesh=scene.getObjectByName(name)
      if(!mesh.visible)continue
      const g=mesh.geometry,idx=g.index.array.subarray(0,g.drawRange.count)
      hash.update(idx)
      const vertices=idx.reduce((a,b)=>Math.max(a,b+1),0)
      for(const a of Object.values(g.attributes))hash.update(a.array.subarray(0,a.itemSize*vertices))
    }
    for(let f=0;f<480&&bore.roadReport().moving;f++)bore.step(1/60)
  }
  times.push(samples)
  const digest=hash.digest('hex')
  if(!reference)reference=digest
  if(reference!==digest)throw Error('Ground state differs after reset: '+digest)
  bore.reset()
}
const median=points.map((_,i)=>times.map(row=>row[i]).sort((a,b)=>a-b)[Math.floor(times.length/2)])
console.log(JSON.stringify({preparation,times,median,reference}))
