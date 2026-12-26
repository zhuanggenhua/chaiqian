import {triTable} from 'three/addons/objects/MarchingCubes.js'
import {surfaceAt,bounds,inPlaza} from './plaza-limits.js'
import {surfaceCuts} from './shaft-rim.js'

// Metres. Only changed samples are stored. A cell belongs to the block
// containing its lower corner, including cells across negative coordinates.
export const shaftDepth = 109
const fields=new WeakMap()
const step=2.35, half=step/2, span=8
// A road cell is removed when any sample in its first rock layer changes.
// On the uncut cells that entire half-step is still continuous solid rock.
export const intactDepth=half
const corners=[[0,0,0],[1,0,0],[1,1,0],[0,1,0],[0,0,1],[1,0,1],[1,1,1],[0,1,1]]
const pitch=span+1
const offsets=corners.map(([x,y,z])=>(x*pitch+z)*pitch+y)
const edges=[[0,1],[1,2],[3,2],[0,3],[4,5],[5,6],[7,6],[4,7],[0,4],[1,5],[2,6],[3,7]]
// Every edge above runs from its lower endpoint in the positive direction.
// Its local grid address and axis identify a crossing shared by adjacent cells.
const edgeOffsets=edges.map(([a,b])=>{
  const axis=corners[a].findIndex((v,i)=>v!==corners[b][i])
  return 3*offsets[a]+axis
})
const {floor,min,max,sqrt,sin,cos}=Math
const id=(x,y,z)=>(x*4096+z)*1024+y
const column=(x,z)=>x*4096+z
// The rendered mesh and the Bullet BVH both use Float32 coordinates.
// Pick the same side of a grid seam, including a negative rounded border.
function cellAt(x){
  const i=floor(x/step)
  if(x<Math.fround(i*step))return i-1
  return x>=Math.fround((i+1)*step)?i+1:i
}
const columnAt=(x,z)=>column(cellAt(x),cellAt(z))
const block=i=>floor(i/span)
const bottom=floor((bounds.lava-half)/step)
const height=(y,grade)=>y+grade*max(0,1-Math.abs(y)/24)
const grain=(x,y,z)=>.44*sin(.59*x+.21*y+.48*z)+.31*cos(.72*z-.82*y-.31*x)+.25*sin(2.33*x+1.67*y-2.06*z)

export function shaftsFor(scene){
  if(fields.has(scene))return fields.get(scene)
  const samples=new Map(), chunks=new Map(), dirty=new Map(), columns=new Map()
  const holes=[], bases=[], rows=new Map(), listeners=new Set(), volumeListeners=new Set()
  const sample=(i,j,k)=>j>=0?half:samples.get(id(i,j,k))??(j===-1?-half:-2)
  const patch=new Set()
  // A completely opened column has no cap triangles to report. Keep
  // its removed street footprint for the collision solver as well.
  let roadChanges=[]
  const cap=surfaceCuts(step,column)
  let surfaceChanged=false

  function touch(i,j,k){
    // A changed point affects cells [i-1, i]. Centred gradients also
    // sample [i-2, i+1]. Only existing surfaces need that extra ring.
    const x0=block(i-1),x1=block(i),y0=block(j-1),y1=block(j),z0=block(k-1),z1=block(k)
    for(let x=block(i-2);x<=block(i+1);x++)
      for(let y=block(j-2);y<=block(j+1);y++)
        for(let z=block(k-2);z<=block(k+1);z++){
          const key=id(x,y,z)
          if((x<x0||x>x1||y<y0||y>y1||z<z0||z>z1)&&!chunks.has(key))continue
          if(!dirty.has(key))dirty.set(key,[x*span,y*span,z*span])
        }
    if(j===-1){
      for(let x=i-1;x<=i;x++)for(let z=k-1;z<=k;z++){
        const key=column(x,z)
        if(!patch.has(key)){
          patch.add(key);surfaceChanged=true
          roadChanges.push(x*step,z*step,(x+1)*step,(z+1)*step)
        }
      }
    }
  }

  // Positive values are empty space. Union is monotone, so recutting air
  // does not add an internal shell or overwrite an earlier passage.
  function brush(x,y,z,rx,ry,shape){
    const pad=step*2
    let removed=false
    for(let i=floor((x-rx-pad)/step);i*step<=x+rx+pad;i++){
      const X=i*step,dx=X-x
      for(let k=floor((z-rx-pad)/step);k*step<=z+rx+pad;k++){
        const Z=k*step,dz=Z-z
        // Keep a solid boundary sample. The marching surface closes against
        // that sample, never making a side opening into the city foundation.
        if(!inPlaza(X-step,Z-step)||!inPlaza(X+step,Z+step)||dx*dx+dz*dz>(rx+pad)**2)continue
        const grade=surfaceAt(X,Z)
        let stamped=false
        if(y+ry+pad>=grade){
          const corner=cap.stamp(i*2,k*2,shape,x,y,z)
          const centre=cap.stamp(i*2+1,k*2+1,shape,x,y,z)
          if(corner||centre){touch(i,-1,k);surfaceChanged=true;stamped=true}
        }
        for(let j=max(bottom,floor((y-ry-pad-half)/step));j<0&&j*step+half<=y+ry+pad-grade;j++){
          const Y=height(j*step+half,grade)
          const old=sample(i,j,k)
          if(old>=2)continue
          let d=shape(dx,Y-y,dz,X,Y,Z)
          if(j===bottom&&d>=-step)d=2
          if(d<=old)continue
          d=min(2,Math.abs(d)<.001?.001:d)
          samples.set(id(i,j,k),d)
          if(old<=0&&d>0)removed=true
          if(j!==-1||!stamped)touch(i,j,k)
        }
      }
    }
    return removed
  }

  // Each 8³ block has only 9³ distinct corner samples. Keep the original
  // double precision and fill this scratch space again for every block.
  // The innermost sweep is vertical, as in the cell loop below.
  const grid=new Float64Array(pitch**3),values=new Float64Array(8)
  const crossings=new Int32Array(3*grid.length)
  function rebuild(key,[x0,y0,z0],normalData,gradient){
    const xyz=[],normals=[],ranges=new Map(),paved=[],rim=[]
    crossings.fill(-1)
    let cursor=0
    for(let i=x0;i<=x0+span;i++)for(let k=z0;k<=z0+span;k++)
      for(let j=y0;j<=y0+span;j++)grid[cursor++]=sample(i,j,k)
    for(let i=x0;i<x0+span;i++)for(let k=z0;k<z0+span;k++){
      const c=column(i,k),begin=xyz.length
      const start=((i-x0)*pitch+(k-z0))*pitch
      for(let j=y0;j<y0+span;j++){
        if(j<bottom)continue
        // Perfectly flat pavement stays with the existing road renderer.
        if(j===-1){
          if(patch.has(c))cap.mesh(i,k,sample,gradient,xyz,normals,paved,rim)
          continue
        }
        const index=start+(j-y0)
        let mask=0
        for(let n=0;n<8;n++){
          const d=grid[index+offsets[n]]
          values[n]=d
          if(d>0)mask|=1<<n
        }
        if(!mask||mask===255)continue
        for(let t=mask*16;triTable[t]!==-1;t++){
          const edge=triTable[t],slot=3*index+edgeOffsets[edge],previous=crossings[slot]
          if(previous>=0){
            // Preserve the original triangle stream, including duplicate
            // vertices and winding, without repeating the interpolation.
            xyz.push(xyz[previous],xyz[previous+1],xyz[previous+2])
            normals.push(normals[previous],normals[previous+1],normals[previous+2])
            continue
          }
          crossings[slot]=xyz.length
          const [a,b]=edges[edge],u=corners[a],v=corners[b]
          const f=values[a]/(values[a]-values[b])
          const X=(i+u[0]+(v[0]-u[0])*f)*step,Z=(k+u[2]+(v[2]-u[2])*f)*step
          xyz.push(X,height((j+u[1]+(v[1]-u[1])*f)*step+half,surfaceAt(X,Z)),Z)
          const g=gradient(i+u[0],j+u[1],k+u[2]),h=gradient(i+v[0],j+v[1],k+v[2])
          const nx=g[0]+(h[0]-g[0])*f,ny=g[1]+(h[1]-g[1])*f,nz=g[2]+(h[2]-g[2])*f
          const length=sqrt(nx*nx+ny*ny+nz*nz)
          if(length>.00001)normals.push(nx/length,ny/length,nz/length)
          else{
            // At a saddle the interpolated gradients can cancel. The actual
            // sign change along this edge still points into the cavity.
            const sign=values[b]>values[a]?1:-1
            normals.push(sign*(v[0]-u[0]),sign*(v[1]-u[1]),sign*(v[2]-u[2]))
          }
        }
      }
      if(xyz.length>begin)ranges.set(c,[begin,xyz.length])
    }
    const old=chunks.get(key)
    if(old)for(const c of old.ranges.keys()){
      const row=columns.get(c)
      row.delete(key)
      if(!row.size)columns.delete(c)
    }
    const triangles=new Float32Array(xyz)
    if(triangles.length){
      normalData.set(key,new Float32Array(normals))
      chunks.set(key,{triangles,ranges,paved,rim})
      for(const [c,[begin,end]] of ranges){
        if(!columns.has(c))columns.set(c,new Map())
        columns.get(c).set(key,triangles.subarray(begin,end))
      }
    }else chunks.delete(key)
    return triangles
  }

  function refreshRoad(){
    rows.clear()
    const lines=new Map()
    for(const c of patch){
      const x=Math.round(c/4096),z=c-4096*x
      if(!lines.has(z))lines.set(z,[])
      lines.get(z).push(x)
    }
    for(const [k,xs] of lines){
      const row=[]
      for(const x of xs.sort((a,b)=>a-b)){
        if(row.length&&row.at(-1)[1]===x)row.at(-1)[1]=x+1
        else row.push([x,x+1])
      }
      rows.set(k,row.map(([a,b])=>[a*step,b*step]))
    }
  }
  function flush(){
    if(!dirty.size)return
    // Interpolate the gradient of the same density field used by marching
    // cubes. Cache only during this edit, never resample in the render loop.
    const changes=new Map(),normalData=new Map(),gradients=new Map()
    function gradient(x,y,z){
      const key=id(x,y,z)
      if(!gradients.has(key))gradients.set(key,[
        sample(x+1,y,z)-sample(x-1,y,z),sample(x,y+1,z)-sample(x,y-1,z),sample(x,y,z+1)-sample(x,y,z-1)
      ])
      return gradients.get(key)
    }
    for(const [key,start] of dirty)changes.set(key,rebuild(key,start,normalData,gradient))
    dirty.clear()
    const road=roadChanges
    roadChanges=[]
    if(road.length)refreshRoad()
    for(const update of volumeListeners)update(changes,normalData)
    if(surfaceChanged)for(const update of listeners)update(road)
    surfaceChanged=false
  }

  // Capture only the affected road samples. Both states use the same
  // corners and centre as surfaceCuts.mesh, including earlier drill holes.
  function strike({x,y,z},radius){
    const grade=surfaceAt(x,z)
    if(!(radius>0)||y-grade>=radius||y+radius<=bounds.lava)return
    const r=radius*.89,seed=Math.round(x*2)*13+Math.round(z*2)*37
    const shapes=[[x,y,z,r]]
    let reach=r
    // Local chip-outs and short branches joined to the primary charge.
    // All edits enter one dirty-volume flush and one structural update.
    if(y>grade-.66*r&&r>2.5){
      const count=Math.min(13,Math.ceil(r*.56)+2)
      for(let i=0;i<count;i++){
        const angle=(i+.44*sin(seed+i*11))*Math.PI*2/count
        let size=r*(.21+.11*sin(seed*.1+i*15.1)),distance=r*(.92+.06*cos(seed+i*12))
        const chain=i%4===0&&r>8?3:1
        for(let j=0;j<chain;j++){
          const a=angle+j*.08*sin(seed+i*17)
          shapes.push([x+distance*cos(a),y+.14*r*sin(seed-i*11),z+distance*sin(a),size])
          reach=max(reach,distance+size)
          distance+=size*.84;size*=.81
        }
      }
    }
    const i0=floor((x-reach)/step)-3,k0=floor((z-reach)/step)-3
    const width=Math.ceil(2*reach/step)+8
    const snapshot=()=>{
      const scores=new Float64Array(2*width*width)
      for(let i=0;i<width;i++)for(let k=0;k<width;k++){
        const X=2*(i0+i),Z=2*(k0+k),p=(k*width+i)*2
        scores[p]=cap.score(X,Z);scores[p+1]=cap.score(X+1,Z+1)
      }
      return scores
    }
    const before=y+reach+2*step>=-5.11?snapshot():null
    for(const [X,Y,Z,size] of shapes){
      // Large shots cross several bedding planes. Skew the excavation
      // across world-space joints. Bound displacement for the brush
      // and all its gradient probes.
      const fault=size===r?min(2.65,max(0,(size-4)*.135)):0
      const chip=min(.83,size*.13),rough=chip+fault
      // The edited road profile never rises above Y=0. An airborne
      // branch further than a full sample interval above it cannot
      // alter either the top mask or any underground gradient.
      if(Y-size-rough>step)continue
      // Include the central-difference probes used by cap.stamp.
      const reach2=(size+rough+step+.05)**2
      brush(X,Y,Z,size+rough,size+rough,(a,b,c,u,v,w)=>{
        const d2=a*a+b*b+c*c
        if(d2>reach2)return -Infinity
        let relief=chip*grain(u,v,w)
        if(fault){
          const joint=.58*sin(.249*u+.19*v+.141*w)+.42*cos(.122*u-.21*v-.303*w)
          relief+=fault*joint*(1.5-.5*joint*joint)
        }
        return size-sqrt(d2)+relief
      })
    }
    const changed=surfaceChanged&&before
    if(changed&&!holes.some(h=>h.x===x&&h.z===z&&h.radius===r&&h.blast))
      holes.push({x,z,radius:r,blast:true})
    flush()
    if(changed)return {i0,k0,width,step,before,after:snapshot()}
  }

  function blastAt({x,y,z},r){
    // Detonation in a previous cut. The remaining roof is removed only
    // where the new volume actually intersects the pavement.
    const h=min(13,r*.57)
    brush(x,y,z,r,h,(a,b,c,X,Y,Z)=>
      h*(1-sqrt((a*a+c*c)/(r*r)+b*b/(h*h)))+.38*grain(X,Y,Z))
    flush()
  }

  function sink(p,radius,base,first){
    if(first)holes.push({x:p.x,z:p.z,radius,blast:false})
    const h=holes.at(-1)
    h.x=p.x;h.z=p.z;h.radius=radius
    brush(p.x,base/2,p.z,radius,-base/2,(x,y,z,X,Y,Z)=>
      min(radius-sqrt(x*x+z*z)+grain(X,Y,Z)*.45,Y-base))
    flush()
  }
  function open({x,z},radius=10.35,blast=false,base=-shaftDepth){
    const depth=blast?min(13,radius*.57):-base
    if(!holes.some(h=>h.x===x&&h.z===z&&h.radius===radius&&h.blast===blast))holes.push({x,z,radius,blast})
    const road=surfaceAt(x,z)
    const bottomY=blast?road-depth:-depth
    brush(x,(road+bottomY)/2,z,radius,(road-bottomY)/2,(dx,dy,dz,X,Y,Z)=>{
      const r=sqrt(dx*dx+dz*dz)
      const rough=grain(X,Y,Z)
      if(blast){
        const t=r/radius
        return min(radius-r+rough*.91,Y-surfaceAt(X,Z)+depth*(1-t*t)+.35+rough*.47)
      }
      return min(radius-r+rough*.76,Y+depth)
    })
    flush()
  }

  // A rounded clearance volume surrounds the chassis. A tapered sweep
  // following the actual wrist-to-bit line cuts ahead of it.
  function drill(p,tip,k){
    const r=5.68*k,h=9.85*k
    const y=p.y+h*.5
    brush(p.x,y,p.z,r,h*.5,(x,v,z,X,Y,Z)=>{
      const side=sqrt(x*x+z*z)
      const wall=side-r,cap=Math.abs(v)-h*.5
      const round=1.77*k
      const a=max(0,wall+round),b=max(0,cap+round)
      const noise=grain(X,Y,Z)
      return round-sqrt(a*a+b*b)+noise*(v<0&&cap>wall?.16:1.04)
    })
    let cutting=false
    if(tip){
      const dx=tip.x-p.x,dy=tip.y-(p.y+3.55*k),dz=tip.z-p.z
      const len=sqrt(dx*dx+dy*dy+dz*dz),m=3.35*k
      const reach=max(.1,1-1.28*k/len)
      const width=Math.hypot(dx,dz)*.5+m
      cutting=brush(p.x+dx/2,tip.y-dy/2,p.z+dz/2,width,Math.abs(dy)/2+m,(a,b,c,X,Y,Z)=>{
        const x=a+dx/2,v=b+dy/2,z=c+dz/2
        const t=max(0,min(reach,(x*dx+v*dy+z*dz)/(len*len)))
        return m-1.98*k*t-sqrt((x-t*dx)**2+(v-t*dy)**2+(z-t*dz)**2)+.35*grain(X,Y,Z)
      })
    }
    flush()
    return cutting
  }
  function blocks(x,z){return contains(x,z)&&floorAt(x,z)<surfaceAt(x,z)-4.2}
  function contains(x,z){return patch.has(columnAt(x,z))}
  // The nearest face above the point is upward only when this column
  // has entered solid rock. A tunnel ceiling has the opposite winding.
  function floorAbove(x,y,z){
    let nearest=Infinity,solid=false
    const list=columns.get(columnAt(x,z))
    if(list)for(const a of list.values())for(let i=0;i<a.length;i+=9){
      const u=a[i+3]-a[i],v=a[i+5]-a[i+2],s=a[i+6]-a[i],t=a[i+8]-a[i+2]
      const det=v*s-u*t
      if(Math.abs(det)<=1e-10)continue
      const dx=x-a[i],dz=z-a[i+2]
      const b=(s*dz-t*dx)/det,d=(v*dx-u*dz)/det
      if(b< -1e-6||d< -1e-6||b+d>1.000001)continue
      const h=a[i+1]*(1-b-d)+a[i+4]*b+a[i+7]*d
      if(h>y&&h<nearest){nearest=h;solid=det>0}
    }
    return solid?nearest:-Infinity
  }
  // Invert the near-surface height warp, then query the same eight samples
  // as marching cubes. A closed tunnel wall is distinct from an open drop.
  function solidAt(x,y,z){
    const road=surfaceAt(x,z)
    if(y<=bounds.lava)return false
    if(!inPlaza(x,z))return y<road
    const changed=contains(x,z)
    if(!changed&&y>=road)return false
    const local=y<=-24?y:(y-road)/(1+road/24)
    if(local>=-half&&changed)return floorAbove(x,y,z)>y
    const u=x/step,v=(local-half)/step,w=z/step,i=floor(u),j=floor(v),k=floor(w)
    let value=0
    for(const [a,b,c] of corners){
      const weight=(a?u-i:1-u+i)*(b?v-j:1-v+j)*(c?w-k:1-w+k)
      value+=sample(i+a,j+b,k+c)*weight
    }
    return value<0
  }
  // Resolve the first upward-facing triangle below the caller, even when
  // a road, a tunnel roof and multiple floors share the same projection.
  function floorAt(x,z,from=Infinity){
    const c=columnAt(x,z)
    const road=surfaceAt(x,z)
    if(!inPlaza(x,z))return road
    if(from>=road&&!patch.has(c)){
      for(const {min:a,max:b} of bases)if(from>=b.y&&x>=a.x&&x<=b.x&&z>=a.z&&z<=b.z)return max(road,b.y)
      return road
    }
    let highest=-Infinity
    const list=columns.get(c)
    if(list)for(const a of list.values())for(let i=0;i<a.length;i+=9){
      const u=a[i+3]-a[i],v=a[i+5]-a[i+2],s=a[i+6]-a[i],t=a[i+8]-a[i+2]
      const det=v*s-u*t
      if(det<=1e-10)continue
      const dx=x-a[i],dz=z-a[i+2]
      const b=(s*dz-t*dx)/det,d=(v*dx-u*dz)/det
      if(b< -1e-6||d< -1e-6||b+d>1.000001)continue
      const y=a[i+1]*(1-b-d)+a[i+4]*b+a[i+7]*d
      if(y<=from+.0001)highest=max(highest,y)
    }
    return highest
  }
  function clear(){
    if(!samples.size&&!holes.length&&!patch.size)return
    const changes=new Map()
    for(const key of chunks.keys())changes.set(key,new Float32Array())
    const road=[]
    for(const c of patch){
      const x=Math.round(c/4096),z=c-x*4096
      road.push(x*step,z*step,(x+1)*step,(z+1)*step)
    }
    chunks.clear();columns.clear();samples.clear();dirty.clear();patch.clear();rows.clear();cap.clear()
    holes.length=0
    for(const update of volumeListeners)update(changes)
    for(const update of listeners)update(road)
  }
  // Visit the actual cut cells, including surface openings that have no
  // remaining floor triangles. The display chooses a vertical slice.
  function mapCells(visit){
    function cell(c,surface){
      const x=Math.round(c/4096),z=c-x*4096
      visit(x*step,z*step,step,surface)
    }
    for(const c of patch)cell(c,true)
    for(const c of columns.keys())if(!patch.has(c))cell(c,false)
  }
  function outside(i,x0,x1,emit) {
    let x=x0
    for(const [a,b] of rows.get(i)??[]) {
      if(a>=x1)break
      if(a>x)emit(x,a)
      x=Math.max(b,x)
    }
    if(x<x1)emit(x,x1)
  }
  function rectangles(x0,z0,x1,z1,emit) {
    if(!rows.size){emit(x0,z0,x1,z1);return}
    let start=z0
    for(let i=Math.floor(z0/step);i*step<z1;i++) {
      const row=rows.get(i)
      if(!row?.some(([a,b])=>a<x1&&b>x0))continue
      const top=Math.max(z0,i*step),bottom=Math.min(z1,(i+1)*step)
      if(top>start)emit(x0,start,x1,top)
      outside(i,x0,x1,(a,b)=>emit(a,top,b,bottom))
      start=bottom
    }
    if(start<z1)emit(x0,start,x1,z1)
  }
  function boundary(emit) {
    for(const {rim} of chunks.values())for(let i=0;i<rim.length;i+=4)
      emit(rim[i],rim[i+1],rim[i+2],rim[i+3])
  }
  const field={open,sink,blastAt,strike,drill,mapCells,floorAt,floorAbove,solidAt,clear,contains,blocks,rectangles,boundary,holes,chunks,bases,
    onChange(fn){listeners.add(fn)},onVolume(fn){volumeListeners.add(fn)}}
  fields.set(scene,field)
  return field
}
