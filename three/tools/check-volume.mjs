// node tools/check-volume.mjs <trace-directory>
// Read-only checks. A face is an outward-oriented rectangle tagged by
// the member that owns the solid cell, even across a sparse grid seam.
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {join} from 'node:path'
import {Volume,meshBlock,strikes} from '../lab/volume.mjs'
import {relax} from '../lab/rim.mjs'

assert(process.argv[2],'Provide a directory containing trace.json')
const {boxes}=JSON.parse(readFileSync(join(process.argv[2],'trace.json'),'utf8'))
assert.equal(boxes.length,3921)

function units(value){
  const rounded=Math.round(value)
  assert(Math.abs(rounded-value)<1e-6,'Face is off the voxel lattice')
  return rounded
}

// Expand the merged rectangles to six direction bits per solid voxel.
// Compare to a separate six-neighbour walk, including empty neighbours.
function verifyFaces({sz,step,at,cells,stride,near,faces}){
  assert.equal(faces.length%7,0)
  const seen=new Uint8Array(cells.length)
  let area=0
  for(let i=0;i<faces.length;i+=7){
    const tag=faces[i],d=faces[i+1],u=(d+1)%3,v=(d+2)%3
    assert(tag!==0&&Number.isInteger(d)&&d>=0&&d<=2)
    const q=units((faces[i+2]-at[d])/step[d])-(tag>0?1:0)
    const x=units((faces[i+3]-at[u])/step[u]),y=units((faces[i+4]-at[v])/step[v])
    const w=units(faces[i+5]/step[u]),h=units(faces[i+6]/step[v])
    assert(q>=0&&q<sz[d]&&x>=0&&y>=0&&w>0&&h>0&&x+w<=sz[u]&&y+h<=sz[v])
    const bit=1<<(2*d+Number(tag>0))
    for(let j=y;j<y+h;j++)for(let k=x;k<x+w;k++){
      const p=q*stride[d]+k*stride[u]+j*stride[v]
      if(cells[p]!==Math.abs(tag)||seen[p]&bit)assert.fail('Incorrect owner, normal or duplicate surface')
      seen[p]|=bit
    }
    area+=w*h
  }
  for(let p=0;p<cells.length;p++)if(cells[p]){
    let expected=0
    for(let d=0;d<3;d++){
      const s=stride[d],a=Math.floor(p/s)%sz[d],wrap=(sz[d]-1)*s
      if(!(a?cells[p-s]:near[2*d]?.cells[p+wrap]))expected|=1<<(2*d)
      if(!(a+1<sz[d]?cells[p+s]:near[2*d+1]?.cells[p-wrap]))expected|=2<<(2*d)
    }
    if(seen[p]!==expected)assert.fail('Missing face, inward normal or hidden interior face')
  }
  return area
}

function repeat(v,hit){
  const before=[v.bytes,v.deleted,v.blocks.size]
  const {dirty,changed}=v.edit(hit)
  assert.equal(changed,0)
  assert.equal(dirty.size,0)
  assert.deepEqual([v.bytes,v.deleted,v.blocks.size],before)
}

// For a tiny cut the guaranteed inner shell is empty. Squaring a
// negative inner radius used to remove the voxel at 15 cm distance.
for(const mode of ['grid','local']){
  const v=new Volume([[.05,.05,.05,.1,.1,.1]],mode,.1)
  for(const r of [0,-.2,Infinity,NaN])repeat(v,[.05,.05,.05,r])
  repeat(v,[.2,.05,.05,.01])
  assert.equal(v.edit([.05,.05,.05,.01]).changed,1)
  repeat(v,[.05,.05,.05,.01])
}

// Two touching four-cell bars with distinct owners straddle the zero
// page boundary. A single-cell cut exposes a face on the uncut page.
for(let d=0;d<3;d++)for(const side of [-1,1]){
  const pair=[-2,2].map(center=>{
    const box=[.5,.5,.5,1,1,1]
    box[d]=center;box[d+3]=4
    return box
  })
  const v=new Volume(pair,'grid',1),pages=[...v.blocks.values()]
  assert.equal(pages.length,2)
  assert.equal(pages[0].near[d*2+1],pages[1])
  assert.equal(pages[1].near[d*2],pages[0])
  const area=()=>pages.reduce((n,b)=>n+verifyFaces(b),0)
  assert.equal(area(),34)
  const hit=[.5,.5,.5,.55]
  hit[d]=side*.5
  const {dirty,changed}=v.edit(hit)
  assert.equal(changed,1)
  assert(pages.every(b=>dirty.has(b)),'Missed the adjacent page')
  assert.equal(area(),32)
  repeat(v,hit)
}

function inspect(v){
  let bytes=0,solid=0,quads=0
  const owners=new Set()
  for(const [key,b] of v.blocks){
    assert(b.cells instanceof Uint16Array)
    assert.equal(b.cells.length,b.sz[0]*b.sz[1]*b.sz[2])
    bytes+=b.cells.byteLength
    quads+=b.faces.length/7
    for(const owner of b.cells)if(owner){
      if(owner>boxes.length||v.mode!=='grid'&&owner!==key+1)assert.fail('Invalid member ID')
      owners.add(owner)
      solid++
    }
  }
  assert.equal(bytes,v.bytes)
  return {blocks:v.blocks.size,bytes,solid,quads,owners:owners.size}
}

for(const [mode,pitch,bytes,initialSolid,directCuts] of [
  ['grid',.1,74953728,4606834,[3186,1171,395]],
  ['local',.1,44532,0,[4334,1626,510]],
  ['fine',.05,307668,0,[28690,10921,3572]],
  ['coarse',.1,44532,0,[4349,1625,510]],
  ['detail',.05,307668,0,[28733,10922,3578]]
]){
  const v=new Volume(boxes,mode,pitch),before=inspect(v)
  assert.equal(before.solid,initialSolid)
  assert.equal(before.owners,mode==='grid'?3858:0)
  if(mode==='grid'){
    const present=new Set()
    for(const b of v.blocks.values()){
      verifyFaces(b)
      for(const id of b.cells)if(id)present.add(id)
    }
    const missing=boxes.filter((_,i)=>!present.has(i+1))
    assert.equal(missing.length,63)
    assert(missing.every(b=>b[6]===3),'Missing an owner outside the steel slot')
  }
  let prior=before
  const cuts=[]
  for(const [index,hit] of strikes.entries()){
    const {changed,dirty}=v.edit(hit)
    const after=inspect(v)
    // Newly converted local components start full. Whole-grid sparse
    // pages were already allocated, including their initial voids.
    assert.equal(changed,prior.solid+(after.bytes-prior.bytes)/2-after.solid)
    assert.equal(changed,directCuts[index])
    assert.equal(v.deleted,initialSolid+(after.bytes-before.bytes)/2-after.solid)
    for(const b of dirty)verifyFaces(b)
    repeat(v,hit)
    cuts.push(changed)
    prior=after
  }
  for(const hit of strikes)repeat(v,hit)
  assert.equal(prior.bytes,bytes)
  if(mode!=='grid')assert.deepEqual(v.removed,new Set(v.blocks.keys()))
  // A full remesh must also match the blocks the incremental path skipped.
  for(const b of v.blocks.values()){
    const cached=b.faces.slice()
    assert.deepEqual(meshBlock(b),cached)
    if(!b.relax)continue
    for(let i=0;i<cached.length;i+=7){
      const d=cached[i+1],u=(d+1)%3,v=(d+2)%3
      for(let y=0;y<=units(cached[i+6]/b.step[v]);y++)
      for(let x=0;x<=units(cached[i+5]/b.step[u]);x++){
        const p=[]
        p[d]=cached[i+2]
        p[u]=cached[i+3]+x*b.step[u]
        p[v]=cached[i+4]+y*b.step[v]
        const q=p.slice()
        relax(q,0,b)
        for(let j=0;j<3;j++){
          assert(Math.abs(q[j]-p[j])<=b.step[j]*.501)
          const lattice=units((p[j]-b.at[j])/b.step[j])
          if(lattice===0||lattice===b.sz[j])assert.equal(q[j],p[j],'Moved the outer plane')
        }
        if(cached[i+5]>b.step[u]*1.01||cached[i+6]>b.step[v]*1.01)
          assert.deepEqual(q,p,'Relaxation could open a crack on a merged edge')
      }
    }
  }
  console.log(JSON.stringify({mode,pitch,before,cuts,after:prior,deleted:v.deleted}))
}
