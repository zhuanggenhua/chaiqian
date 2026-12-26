// All polygons use positive signed area in the street's XZ plane.
// The mesh renderer chooses winding separately for top, bottom and cut walls.
const pitch=1.76, extent=1.24*pitch
const cross=(a,b,c)=>(b.x-a.x)*(c.z-a.z)-(b.z-a.z)*(c.x-a.x)
export function measure(v){
  let x=0,z=0,area=0
  for(let i=2;i<v.length;i++){
    const a=v[0],b=v[i-1],c=v[i],s=cross(a,b,c)*.5
    x+=(a.x+b.x+c.x)*s;z+=(a.z+b.z+c.z)*s;area+=s
  }
  return {x:x/(3*area),z:z/(3*area),area}
}

export function halfPlane(v,nx,nz,d){
  // Retain n dot p <= d. Adjacent cells use the same bisector.
  if(!v.length)return v
  // Most neighbouring bisectors miss the cell. Reuse its immutable ring
  // instead of allocating a second array for an identical polygon.
  let positive=false,negative=false
  for(let i=0;i<v.length;i++){
    const side=v[i].x*nx+v[i].z*nz-d
    if(side>0)positive=true
    else negative=true
    if(positive&&negative)break
  }
  if(!positive)return v
  if(!negative)return []
  let a=v[v.length-1],s=a.x*nx+a.z*nz-d
  const out=[]
  for(const b of v){
    const t=b.x*nx+b.z*nz-d
    if(s*t<0){
      const u=s/(s-t)
      out.push({x:a.x+(b.x-a.x)*u,z:a.z+(b.z-a.z)*u})
    }
    if(t<=0)out.push(b)
    a=b;s=t
  }
  return out
}

export function clean(v){
  const distinct=v.filter((b,i)=>{
    const a=v[(i+v.length-1)%v.length]
    return Math.abs(b.x-a.x)+Math.abs(b.z-a.z)>1e-8
  })
  return distinct.filter((b,i)=>{
    const a=distinct[(i+distinct.length-1)%distinct.length],c=distinct[(i+1)%distinct.length]
    return cross(a,b,c)>1e-9
  })
}

function hull(v){
  const sorted=v.slice().sort((a,b)=>a.x-b.x||a.z-b.z)
  function chain(points){
    const side=[]
    for(const p of points){
      while(side.length>1&&cross(side.at(-2),side.at(-1),p)<=1e-9)side.pop()
      side.push(p)
    }
    side.pop();return side
  }
  return chain(sorted).concat(chain(sorted.reverse()))
}

// Keep complete joints intact. At the lip, rebuild adjacent cap fragments
// into a single convex plate only if no gap or earlier hole is filled.
function join(parts){
  for(let i=0;i<parts.length;i++)for(let j=i+1;j<parts.length;j++){
    const a=parts[i],b=parts[j]
    const merged=hull([...a,...b])
    if(Math.abs(measure(merged).area-measure(a).area-measure(b).area)>1e-6)continue
    parts[i]=merged;parts.splice(j,1)
    i=-1;break
  }
  return parts
}

function clipState(ring,key,sign){
  const kept=[]
  let a=ring.at(-1)
  for(const b of ring){
    if(a[key]*b[key]<0){
      const u=a[key]/(a[key]-b[key])
      kept.push({x:a.x+(b.x-a.x)*u,z:a.z+(b.z-a.z)*u,
        old:a.old+(b.old-a.old)*u,next:a.next+(b.next-a.next)*u})
    }
    if(b[key]*sign>=0)kept.push(b)
    a=b
  }
  return kept
}

function removedCells({i0,k0,width,step,before,after}){
  const cells=Array(width*width)
  let area=0
  for(let k=0;k<width-1;k++)for(let i=0;i<width-1;i++){
    const n=k*width+i,p=n*2,far=p+width*2
    const x=(i+i0)*step,z=(k+k0)*step
    // Evaluate the common uncut/fully removed cases directly in the
    // sample arrays. Only the rim needs interpolated vertex objects.
    const beforeMax=Math.max(before[p],before[p+2],before[far],before[far+2],before[p+1])
    const afterMin=Math.min(after[p],after[p+2],after[far],after[far+2],after[p+1])
    if(beforeMax>=0&&Math.min(before[p],before[p+2],before[far],before[far+2],before[p+1])>=0)continue
    if(afterMin<=0&&Math.max(after[p],after[p+2],after[far],after[far+2],after[p+1])<=0)continue
    const full=beforeMax<0&&afterMin>0
    if(full){
      cells[n]={full,x,z}
      area+=step*step
      continue
    }
    const keys=[p,p+2,far+2,far,p+1]
    if(keys.every(j=>before[j]===after[j]))continue
    const points=keys.map((j,t)=>({x:x+[0,1,1,0,.5][t]*step,z:z+[0,0,1,1,.5][t]*step,
      old:before[j],next:after[j]}))
    const parts=[]
    for(let t=0;t<4;t++){
      const tri=[points[t],points[(t+1)%4],points[4]]
      const exposed=clean(clipState(clipState(tri,'old',-1),'next',1))
      if(exposed.length>=3){parts.push(exposed);area+=measure(exposed).area}
    }
    if(parts.length)cells[n]={full,x,z,parts:join(parts)}
  }
  return {cells,area}
}

function clipToPatch(ring,patch){
  let a=patch.at(-1)
  for(const b of patch){
    const nx=b.z-a.z,nz=a.x-b.x
    ring=halfPlane(ring,nx,nz,nx*a.x+nz*a.z)
    if(ring.length<3)return []
    a=b
  }
  return ring
}

// World joints depend only on integer site coordinates. Never cache a
// brush result or a removed polygon: subsequent hits still use the live
// before/after samples. Eviction only triggers an identical recalculation.
const sites=new Map(),addresses=new Int32Array(8192)
let oldest=0
function seed(i,k){
  const key=i*4096+k
  let site=sites.get(key)
  if(site)return site
  // Deterministic world coordinates, independent of attack order.
  let s=(Math.imul(i,0x9e3779b1)^Math.imul(k,0x85ebca6b)^0x734a59)>>>0
  const jitter=()=>{
    s=Math.imul(s^(s>>>16),0x7feb352d)
    s=Math.imul(s^(s>>>15),0x846ca68b)
    return (((s^(s>>>16))>>>0)/4294967296-.5)*.74
  }
  site={x:(i+.5+jitter())*pitch,z:(k+.5+jitter())*pitch,ring:null}
  if(sites.size===addresses.length)sites.delete(addresses[oldest])
  addresses[oldest]=key
  oldest=(oldest+1)%addresses.length
  sites.set(key,site)
  return site
}

function joint(site,i,k){
  if(site.ring)return site.ring
  const {x,z}=site
  let ring=[{x:x-extent,z:z-extent},{x:x+extent,z:z-extent},
    {x:x+extent,z:z+extent},{x:x-extent,z:z+extent}]
  // The nearest seed is within sqrt(2)*(.5+.37) pitches. Only neighbours
  // less than twice that distance away can share an edge with this cell.
  for(let u=-3;u<=3;u++)for(let v=-3;v<=3;v++){
    if(!u&&!v)continue
    const near=seed(i+u,k+v),nx=near.x-x,nz=near.z-z
    const l2=nx*nx+nz*nz
    if(l2<=4*extent*extent)ring=halfPlane(ring,nx,nz,nx*x+nz*z+l2*.5)
  }
  site.ring=clean(ring)
  let minX=Infinity,maxX=-Infinity,minZ=Infinity,maxZ=-Infinity
  for(const p of site.ring){
    minX=Math.min(minX,p.x);maxX=Math.max(maxX,p.x)
    minZ=Math.min(minZ,p.z);maxZ=Math.max(maxZ,p.z)
  }
  site.bounds={minX,maxX,minZ,maxZ}
  return site.ring
}

// Only the world-space Voronoi cells are independent of the detonation.
// Start in the centre so even a short flight warms the most likely cells.
// A missile intercepted early simply discards its cursor. fracturePaving
// still clips against the actual hit and computes any missing joint there.
export function warmPaving({x,z},radius){
  const centreX=Math.floor(x/pitch),centreZ=Math.floor(z/pitch)
  const reach=radius+2*extent
  let left=(2*Math.ceil(reach/pitch)+1)**2
  let i=0,k=0,di=0,dk=-1
  return function advance(){
    if(!left)return false
    const until=performance.now()+.45
    // The count bound also spreads work on browsers with coarse clocks.
    for(let n=0;n<64;n++){
      const u=centreX+i,v=centreZ+k,site=seed(u,v)
      if(!site.ring&&(site.x-x)**2+(site.z-z)**2<=reach*reach)joint(site,u,v)
      // Turn at the four corners of an expanding square spiral.
      if(i===k||(i<0&&i===-k)||(i>0&&i===1-k)){
        const next=-dk
        dk=di;di=next
      }
      i+=di;k+=dk
      if(!--left||performance.now()>=until)break
    }
    return left>0
  }
}

export function fracturePaving(edit,emit){
  if(!edit)return 0
  const {i0,k0,width,step}=edit
  const {cells,area}=removedCells(edit)
  if(area<1e-7)return 0
  const baseX=Math.floor((i0*step-extent)/pitch)-3
  const baseZ=Math.floor((k0*step-extent)/pitch)-3
  const size=Math.ceil((width*step+2*extent)/pitch)+8
  for(let k=3;k<size-3;k++)for(let i=3;i<size-3;i++){
    const site=seed(baseX+i,baseZ+k),{x,z}=site
    const loX=Math.floor((x-extent)/step)-i0,hiX=Math.floor((x+extent)/step)-i0
    const loZ=Math.floor((z-extent)/step)-k0,hiZ=Math.floor((z+extent)/step)-k0
    const hits=[]
    let full=true
    for(let u=loX;u<=hiX;u++)for(let v=loZ;v<=hiZ;v++){
      const hit=u>=0&&u<width-1&&v>=0&&v<width-1&&cells[v*width+u]
      if(!hit?.full)full=false
      if(hit)hits.push(hit)
    }
    if(!hits.length)continue
    const ring=joint(site,baseX+i,baseZ+k)
    if(full){emit(ring);continue}
    const parts=[]
    const {minX,maxX,minZ,maxZ}=site.bounds
    for(const hit of hits){
      if(hit.x>maxX||hit.z>maxZ||hit.x+step<minX||hit.z+step<minZ)continue
      if(hit.full){
        let part=halfPlane(ring,-1,0,-hit.x)
        part=halfPlane(part,1,0,hit.x+step)
        part=halfPlane(part,0,-1,-hit.z)
        part=clean(halfPlane(part,0,1,hit.z+step))
        if(part.length>=3)parts.push(part)
      }else for(const patch of hit.parts){
        const part=clean(clipToPatch(ring,patch))
        if(part.length>=3)parts.push(part)
      }
    }
    for(const part of join(parts))emit(part)
  }
  return area
}
