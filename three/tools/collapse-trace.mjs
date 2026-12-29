// node --random-seed=1623 tools/collapse-trace.mjs <fresh-directory>
// Headless structural replay. Use the same district, damage, solver and
// member transforms as South Street. The road stays intact for both viewers.
import assert from 'node:assert/strict'
import {mkdirSync,readFileSync,writeFileSync} from 'node:fs'
import {createRequire} from 'node:module'
import {endianness} from 'node:os'
import {dirname,join,resolve} from 'node:path'
import {fileURLToPath} from 'node:url'
import {build} from 'vite'

export async function loadAmmo(){
  const require=createRequire(import.meta.url)
  const path=require.resolve('three/addons/libs/ammo.wasm.js')
  const module={exports:{}}
  Function('exports','module','require','__filename','__dirname',readFileSync(path,'utf8'))(
    module.exports,module,require,path,dirname(path))
  return module.exports({wasmBinary:readFileSync(require.resolve('three/addons/libs/ammo.wasm.wasm'))})
}

async function street(){
  const ammo=await loadAmmo()
  globalThis.window={Ammo:()=>ammo}
  globalThis.location={search:'?avenue=1'}
  const paint=new Proxy({},{get:()=>()=>paint})
  globalThis.document={createElement:()=>({getContext:()=>paint}),head:{append:s=>s.onload()},
    createElementNS:()=>({addEventListener(){},removeEventListener(){}})}
  const root=fileURLToPath(new URL('../',import.meta.url)).replaceAll('\\','/')
  const entry='collapse-trace'
  const source=`export {makeDistrict} from './src/structure.js'
export {makePhysics} from './src/debris-physics.js'
export {installPearl} from './src/pearl.js'
export {Scene,Vector3,Matrix4} from 'three'`
  const out=await build({root,configFile:false,logLevel:'error',
    plugins:[{name:entry,resolveId:id=>id.replaceAll('\\','/').endsWith(entry)?root+entry+'.js':null,
      load:id=>id===root+entry+'.js'?source:null}],
    build:{write:false,minify:false,lib:{entry,formats:['es'],fileName:entry}}})
  const code=out[0].output.find(f=>f.type==='chunk').code
  return import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'))
}

async function capture(destination){
  assert(destination,'Provide a new output directory')
  assert.equal(endianness(),'LE')
  const {makeDistrict,makePhysics,installPearl,Scene,Vector3,Matrix4}=await street()
  const scene=new Scene(),physics=await makePhysics(scene)
  installPearl(scene)
  const fx=new Proxy({},{get:()=>()=>{}})
  const district=makeDistrict(scene,physics,fx,()=>{})
  const lotX=4400
  const b=district.buildings.find(b=>b.parcel?.lot.x===lotX)
  const cells=b.cells.filter(c=>!c.vacant)
  assert.equal(b.levels,16)
  assert.equal(cells.length,244)
  assert.equal(b.members.length,3921)
  for(const c of cells){
    assert.equal(c.members[0],c.pillar)
    assert.equal(c.members[1],c.slab)
  }
  const origin=new Vector3(b.x,b.base,b.z)
  const worldHit=new Vector3(27.89,15.19,298.506)
  const hit=worldHit.clone().sub(origin).toArray()
  const radius=22,power=.79,frames=180,fps=30,hz=90,hitFrame=15
  const boxes=b.members.map(p=>{
    assert.equal(p.parts.length,1)
    const pos=p.original.getCenter(new Vector3()).sub(origin)
    const size=p.original.getSize(new Vector3())
    return [...pos.toArray(),...size.toArray(),p.parts[0].panel.kind,p.cell.id]
  })
  // Column-major scaled basis followed by position. A destroyed member
  // keeps its stable index and the preallocated twelve zero floats.
  const poses=new Float32Array(frames*boxes.length*12)
  const transform=new Matrix4(),alive=[]
  let peakGroups=0
  for(let frame=0;frame<frames;frame++){
    if(frame)for(let tick=0;tick<hz/fps;tick++)district.update(1/hz)
    if(frame===hitFrame)district.blast(worldHit,radius,power)
    let visible=0
    for(let i=0;i<boxes.length;i++){
      const p=b.members[i]
      if(!p.alive)continue
      visible++
      const part=p.parts[0],group=p.cell.dynamic
      const m=group?transform.multiplyMatrices(group.transform,part.m):part.m
      const a=m.elements,offset=(frame*boxes.length+i)*12
      for(let j=0;j<9;j++)poses[offset+j]=a[j+Math.floor(j/3)]
      poses[offset+9]=a[12]-origin.x
      poses[offset+10]=a[13]-origin.y
      poses[offset+11]=a[14]-origin.z
      if(frame===0){
        const [x,y,z,w,h,d]=boxes[i]
        const rest=[w,0,0,0,h,0,0,0,d,x,y,z]
        assert(rest.every((value,j)=>Math.abs(value-poses[offset+j])<1e-5),'Rest pose mismatch at '+i)
      }
    }
    alive.push(visible)
    peakGroups=Math.max(peakGroups,[...district.clusters].filter(g=>g.cells[0].b===b).length)
  }
  assert(poses.every(Number.isFinite))
  assert.equal(alive[hitFrame-1],boxes.length)
  assert(alive[hitFrame]<boxes.length)
  const releases=district.stats.sequence.filter(e=>e.type==='release'&&e.site===lotX)
  const ids=new Set(releases.map(e=>e.id))
  const events=district.stats.sequence.filter(e=>e.site===lotX||ids.has(e.id))
  const count=type=>events.filter(e=>e.type===type).length
  const stats={peakGroups,largestBays:Math.max(0,...releases.map(e=>e.bays)),folds:count('fold'),
    tears:count('tear'),flexures:count('flexure'),shears:count('shear'),remaining:alive.at(-1)}
  assert(stats.folds>0&&stats.tears>0,'Expected a folding and tearing office building')
  const meta={frames,fps,hz,hitFrame,boxes,hit,radius,power,lotX,origin:origin.toArray(),alive,stats,events}
  mkdirSync(destination)
  writeFileSync(join(destination,'poses.bin'),new Uint8Array(poses.buffer),{flag:'wx'})
  writeFileSync(join(destination,'trace.json'),JSON.stringify(meta),{flag:'wx'})
  console.log(JSON.stringify({destination,frames,fps,boxes:boxes.length,bytes:poses.byteLength,hit,stats}))
}

if(process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url)){
  capture(process.argv[2]).catch(error=>{
    console.error(String(error.stack).replaceAll(/data:text[^)\s]*/g,'bundle').slice(0,1800))
    process.exitCode=1
  })
}
