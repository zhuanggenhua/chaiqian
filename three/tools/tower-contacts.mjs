import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
const roofs=JSON.parse(readFileSync(new URL('../gz-lab/pearl-roofs.json',import.meta.url),'utf8'))
assert.equal(roofs.length,100)
const buildings=new Map(roofs.map(({id,hull})=>[id,hull]))
assert.equal(buildings.size,roofs.length)

// Verify each returned point against the actual rotated perimeter of that
// house. Allow Bullet's 25 mm skin and the two-decimal event coordinates.
export function checkContacts(impacts,surfaceAt){
  const struck=new Set()
  let tallest=0
  for(const {at:[x,y,z],surface,building,faces,total} of impacts){
    assert(faces===total&&faces>0,'all member faces must survive the split')
    if(surface==='ground'){
      assert(Math.abs(y-surfaceAt(x,z))<.2&&!building,'ground elevation '+[x,y,z]+' expected '+surfaceAt(x,z))
      continue
    }
    assert(surface==='building'&&buildings.has(building),'unknown collision solid '+building)
    const hull=buildings.get(building)
    const roof=Math.max(...hull.map(q=>q[2]))*.01
    const outline=hull.filter(q=>q[2]===roof*100||Math.abs(q[2]*.01-roof)<1e-6)
      .map(([a,b])=>[a*.01-16,b*.01-57])
    assert.equal(outline.length,4)
    const c=outline.reduce(([a,b],[u,v])=>[a+u/4,b+v/4],[0,0])
    const bearing=([u,v])=>Math.atan2(v-c[1],u-c[0])
    outline.sort((a,b)=>bearing(a)-bearing(b))
    const toSide=outline.map(([a,b],i)=>{
      const [u,v]=outline[(i+1)%4]
      return ((u-a)*(z-b)-(v-b)*(x-a))/Math.hypot(v-b,u-a)
    })
    assert(Math.min(...toSide)>-.08&&y>=-.08&&y<=roof+.08,'outside '+building)
    assert(Math.min(...toSide,roof-y)<.08,'contact must be on roof or wall')
    tallest=Math.max(tallest,roof)
    struck.add(building.split('/')[0])
  }
  assert(struck.has('SM_GZ154')&&struck.has('SM_GZ156'),'both affected residential blocks must stop the tower')
  return tallest
}
