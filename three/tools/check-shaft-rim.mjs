// Compare the actual road/rock stream, raycast and support queries on
// flat pavement, on the west ramp, and after a second intersecting blast.
import assert from 'node:assert/strict'
import {fileURLToPath} from 'node:url'
import {build} from 'vite'
const root=fileURLToPath(new URL('../',import.meta.url)).replaceAll('\\','/')
const entry='rim-check'
const script=`export {Scene,Vector3,Ray} from 'three'
export {makeGuangzhou} from './src/guangzhou.js'
export {makeBore} from './src/bore.js'
export {shaftsFor} from './src/shafts.js'
export {surfaceAt} from './src/plaza-limits.js'`
const out=await build({root,configFile:false,logLevel:'error',
  plugins:[{name:entry,resolveId:id=>id.replaceAll('\\','/').endsWith(entry)?root+entry+'.js':null,
    load:id=>id===root+entry+'.js'?script:null}],
  build:{write:false,minify:false,lib:{entry,formats:['es'],fileName:entry}}})
const ctx=new Proxy({},{get:(o,k)=>o[k]??(()=>ctx)})
const surface=()=>({style:{},addEventListener(){},removeEventListener(){},getContext:()=>ctx})
globalThis.document={createElement:surface,createElementNS:surface}
const code=out[0].output.find(f=>f.type==='chunk').code
const {Scene,Vector3:V,Ray,makeGuangzhou,makeBore,shaftsFor,surfaceAt}=
  await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'))
const scene=new Scene()
makeGuangzhou(scene)
const bore=makeBore(scene),field=shaftsFor(scene)
const down=new V(0,-1,0)
const normals=new Map()
field.onVolume((changes,ns)=>{
  for(const [key,a] of changes)if(a.length)normals.set(key,ns.get(key));else normals.delete(key)
})
for(const [x,z,r,overlap] of [[17.93,31.86,3.84],[17.93,31.86,6],[-123.1,101.6,10],[-109.2,155.9,12,true]]){
  field.open({x,z},r,true)
  if(overlap)field.open({x:x+3,z:z-1.2},r*.8,true)
  const line=new Map(),surfaces=new Map(),faces=new Map(),smooth=new Map()
  const mark=(x,z)=>Math.fround(x)+','+Math.fround(z)
  field.boundary((x,z,X,Z)=>{
    for(const p of [mark(x,z),mark(X,Z)])line.set(p,(line.get(p)||0)+1)
  })
  assert(line.size>3)
  for(const n of line.values())assert.equal(n,2,'open or branching lip')
  for(const [key,{triangles:a,paved}] of field.chunks){
    const n=normals.get(key),road=new Set(paved)
    assert.equal(n.length,a.length)
    for(let i=0;i<a.length;i+=3){
      const pos=mark(a[i],a[i+2]),point=pos+','+a[i+1]
      const type=road.has(i/3)?1:2
      if(line.has(pos)&&Math.abs(a[i+1]-surfaceAt(a[i],a[i+2]))<.001)
        surfaces.set(pos,(surfaces.get(pos)||0)|type)
      const normal=[n[i],n[i+1],n[i+2]]
      assert(Math.abs(Math.hypot(...normal)-1)<.0001)
      const joint=point+'@'+type
      if(smooth.has(joint)){
        const old=smooth.get(joint)
        assert(normal.every((v,j)=>Math.abs(v-old[j])<.0001),'discontinuous vertex normal')
      }else smooth.set(joint,normal)
      const next=i%9===6?i-6:i+3,q=mark(a[next],a[next+2])+','+a[next+1]
      const edge=point<q?point+'|'+q:q+'|'+point
      const pair=faces.get(edge)||{count:0,road:true}
      pair.count++
      pair.road&&=type===1
      faces.set(edge,pair)
    }
  }
  for(const p of line.keys())assert.equal(surfaces.get(p),3,'missing road/rock crossing '+p)
  for(const [edge,pair] of faces)if(!pair.road)assert.equal(pair.count,2,'open rock edge '+edge)
  const radii=[...line.keys()].map(p=>{const [X,Z]=p.split(',').map(Number);return Math.hypot(X-x,Z-z)})
  const spread=Math.max(...radii)-Math.min(...radii)
  if(!overlap)assert(spread<1.8,'excessive rim distortion')
  let error=0
  for(let i=0;i<72;i++)for(const scale of [.1,.55,.9,1.05,1.22]){
    const X=x+Math.cos(i*Math.PI/36)*scale*r,Z=z+Math.sin(i*Math.PI/36)*scale*r
    const y=field.floorAt(X,Z),hit=bore.trace(new Ray(new V(X,30,Z),down),80)
    assert(hit&&Number.isFinite(y),'missing ground '+JSON.stringify({X,y,Z,hit:hit?.point.y,survey:surfaceAt(X,Z),changed:field.contains(X,Z)}))
    error=Math.max(error,Math.abs(y-hit.point.y))
    assert(error<.002,'mesh/feet disagreement '+error)
    if(y>surfaceAt(X,Z)-.8){
      assert(!field.solidAt(X,y+.01,Z),'blocked above real lip')
      assert(field.solidAt(X,y-.01,Z),'no rock below real lip '+JSON.stringify({X,y,Z,survey:surfaceAt(X,Z),changed:field.contains(X,Z)}))
    }
  }
  console.log('PASS',JSON.stringify({x,z,r,vertices:line.size,spread,error}))
  field.clear()
}
