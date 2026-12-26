// node tools/benchmark-shafts.mjs [path/to/original-shafts.js] [iterations]
// CPU only. Vite resolves the actual arena and R16 datasets in memory.
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {fileURLToPath} from 'node:url'
import {build} from 'vite'

const root=fileURLToPath(new URL('../',import.meta.url)).replaceAll('\\','/')
const reference=process.argv[2]&&readFileSync(process.argv[2],'utf8')
const rounds=Number(process.argv[3]||4)
const entry='benchmark-shafts',original=root+'src/benchmark-original.js'
const source="export {shaftsFor as current} from './src/shafts.js'\n"+
  (reference?"export {shaftsFor as before} from './src/benchmark-original.js'":'')
const out=await build({root,configFile:false,logLevel:'error',plugins:[{
  name:entry,
  resolveId(id){
    if(id.replaceAll('\\','/').endsWith(entry))return root+entry+'.js'
    if(id==='./src/benchmark-original.js')return original
  },
  load(id){if(id===root+entry+'.js')return source;if(id===original)return reference}
}],build:{write:false,minify:false,lib:{entry,formats:['es'],fileName:entry}}})
const bytes=out[0].output.find(f=>f.type==='chunk').code
const {current,before}=await import('data:text/javascript;base64,'+Buffer.from(bytes).toString('base64'))

const work=[],k=9.2
const smooth=(t,a,b)=>{const u=Math.max(0,Math.min(1,(t-a)/(b-a)));return u*u*(3-2*u)}
for(let i=0;i<16;i++){
  const t=i*.104,m=smooth(t,0,.58)
  work.push(['sink',{x:-63+25*m,z:97-30*m},k*(.84+3.08*smooth(t,0,.97)),-1.6-107.4*smooth(t,.3,1.72),!i])
}
work.push(['sink',{x:-38,z:67},k*3.92,-109,false],['drill',{x:-38,z:67,y:-109},null,k])
for(let i=1;i<=36;i++){
  const x=-38+i*1.96,z=67-i*1.49,y=-109-i*.86
  work.push(['drill',{x,y,z},{x:x+50+2*Math.sin(i*.25),y:y+16,z:z-35},k])
}
const checks=[...work,['blastAt',{x:26,y:-97,z:22},24],['clear'],
  ['open',{x:157,z:200},32.5,false,-194],['drill',{x:157,y:-191.4,z:200},null,8.75],
  ['open',{x:-271,z:-187},21,true],['open',{x:238,z:320},18,false,-201],['clear']]
function capture(factory){
  const f=factory({}),batches=[]
  f.onVolume((triangles,normals)=>batches.push([triangles,normals]))
  f.onChange(()=>batches.push([]))
  return {f,batches}
}
function compare(){
  const a=capture(before),b=capture(current)
  let volume=0,changed=0,total=0
  const buf=v=>Buffer.from(v.buffer,v.byteOffset,v.byteLength)
  for(const [op,...args] of checks){
    assert.equal(a.f[op](...args),b.f[op](...args),op)
    assert.equal(a.batches.length,b.batches.length,op)
    for(let j=0;j<a.batches.length;j++){
      const x=a.batches[j],y=b.batches[j]
      assert.equal(x.length,y.length)
      if(x.length)volume++
      for(let m=0;m<x.length;m++){
        if(!x[m]){assert(!y[m]);continue}
        assert.deepEqual([...x[m].keys()],[...y[m].keys()])
        for(const [key,data] of x[m]){
          const other=y[m].get(key)
          assert(buf(data).equals(buf(other)),op+' batch '+volume+' #'+key+(m?' normals':' triangles'))
          total+=data.byteLength
          if(!m){
            changed++
            assert.deepEqual(a.f.chunks.get(key)?.ranges,b.f.chunks.get(key)?.ranges)
          }
        }
      }
    }
    a.batches.length=b.batches.length=0
    assert.deepEqual(a.f.holes,b.f.holes)
    for(const p of [args[0],{x:-38,z:67},{x:157,z:200},{x:0,z:0}])if(p){
      assert.equal(a.f.floorAt(p.x,p.z),b.f.floorAt(p.x,p.z))
      for(const y of [-2,-108,-191.9])assert.equal(a.f.solidAt(p.x,y,p.z),b.f.solidAt(p.x,y,p.z))
    }
  }
  console.log('PASS byte equality',JSON.stringify({edits:checks.length,volume,changed,total}))
}
const median=a=>{const s=a.slice().sort((a,b)=>a-b);return .5*(s[(s.length-1)>>1]+s[s.length>>1])}
function run(factory){
  const f=factory({}),s=[],d=[]
  const clock=process.cpuUsage()
  for(const [op,...args] of work){
    const start=performance.now()
    f[op](...args)
    ;(op==='sink'?s:d).push(performance.now()-start)
  }
  const sum=a=>a.reduce((v,x)=>v+x,0)
  const cpu=process.cpuUsage(clock)
  return {total:sum(s)+sum(d),cpu:(cpu.user+cpu.system)/1000,sink:sum(s),drill:sum(d),step:median(d)}
}
function report(rows){
  return Object.fromEntries(Object.keys(rows[0]).map(k=>[k,+median(rows.map(r=>r[k])).toFixed(2)]))
}
const old=[],now=[]
if(before)compare()
else run(current)
for(let i=0;i<rounds;i++){
  if(before&&i%2===0)old.push(run(before))
  now.push(run(current))
  if(before&&i%2===1)old.push(run(before))
  console.log('ms',i+1,JSON.stringify({before:old.length?report(old.slice(-1)):undefined,current:report(now.slice(-1))}))
}
console.log('median ms',JSON.stringify({before:old.length?report(old):undefined,current:report(now)}))
