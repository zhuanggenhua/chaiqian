import * as T from 'three'
import {geometry,origin} from './pearl.js'

const v=(a,i)=>new T.Vector3().fromArray(a,i*3)
const cap=(idx,n,off)=>{
  for(let i=1;i<n-1;i++)idx.push(off,off+i+1,off+i,off+n,off+i+n,off+i+n+1)
}
export function solidTube(start,end){
  const xyz=[],tri=[],n=start.length
  for(const ring of [start,end])for(const p of ring)xyz.push(p.x,p.y,p.z)
  for(let i=0;i<n;i++){
    const j=(i+1)%n
    tri.push(i,j,j+n,i,j+n,i+n)
  }
  cap(tri,n,0)
  return {xyz,tri}
}

export function ring(a,base,n){
  return Array.from({length:n},(_,i)=>v(a,base+i))
}
function mean(points){
  return points.reduce((p,q)=>p.add(q),new T.Vector3()).multiplyScalar(1/points.length)
}
function sliced(a,b,t){return a.map((p,i)=>p.clone().lerp(b[i],t))}

// Indices refer to the exported model, never a second invisible damage mesh.
// Long columns use interpolated original 12-sided rims, not new cylinders.
// Floor plates and the curtain wall are independent pieces, as in Canton.
export function sections(row){
  const src=geometry(row)
  const {id,kind}=row.damage
  const vertices=[],indices=[],parts=[]
  function append(xyz,tri,cell,level){
    const first=vertices.length/3,offset=indices.length
    for(const value of xyz)vertices.push(value)
    for(const index of tri)indices.push(first+index)
    parts.push({id,kind,first,n:xyz.length/3,offset,count:tri.length,cell,level,dead:false})
  }
  let vo=0,io=0
  for(let block=0;block<src.spans.length/2;block++){
    const n=src.spans[2*block],count=src.spans[2*block+1]*3
    if(id===17||id===3||id===7||id===12){
      const r0=ring(src.positions,vo,n/2),r1=ring(src.positions,vo+n/2,n/2)
      const layers=id===17?45:id===3?46:1
      const total=mean(r1).y-mean(r0).y
      let bottom=r0
      for(let level=0;level<layers;level++){
        const top=level+1===layers?r1:sliced(r0,r1,id===3?(level+1)*10/total:(level+1)/layers)
        if(id===17){
          const {xyz,tri}=solidTube(bottom,top)
          append(xyz,tri,block,level)
        }else{
          const lo=mean(bottom),hi=mean(top)
          for(let i=0;i<n/2;i++){
            const j=(i+1)%(n/2)
            const points=[bottom[i],bottom[j],top[j],top[i]]
            const tri=[0,1,2,0,2,3]
            if(id!==12){
              points.push(lo,hi)
              tri.push(4,1,0,5,3,2)
            }
            append(points.flatMap(p=>p.toArray()),tri,i,level)
          }
        }
        bottom=top
      }
    }else{
      const xyz=src.positions.subarray(vo*3,(vo+n)*3)
      const tri=src.indices.slice(io,io+count)
      for(let i=0;i<count;i++)tri[i]-=vo
      append(xyz,tri,block%24,Math.floor(block/24))
    }
    vo+=n;io+=count
  }
  const index=vertices.length/3<=65535?new Uint16Array(indices):new Uint32Array(indices)
  const pos=new Float32Array(vertices)
  for(let i=0;i<pos.length;i+=3){
    pos[i]+=origin.x
    pos[i+2]+=origin.z
  }
  const g=new T.BufferGeometry()
  g.setAttribute('position',new T.BufferAttribute(pos,3))
  g.setIndex(new T.BufferAttribute(index.slice(),1).setUsage(T.DynamicDrawUsage))
  g.computeBoundingBox()
  for(const p of parts){
    p.bounds=new T.Box3()
    for(let i=0;i<p.n;i++)p.bounds.expandByPoint(v(pos,p.first+i))
    p.p=p.bounds.getCenter(new T.Vector3())
    p.size=p.bounds.getSize(new T.Vector3())
  }
  return {g,index,pos,parts,id}
}

const a=new T.Vector3(),b=new T.Vector3(),c=new T.Vector3(),hit=new T.Vector3(),tri=new T.Triangle(a,b,c)
export function rayContact(piece,ray,max){
  const {pos,index}=piece.surface
  let nearest=max,point
  for(let i=piece.offset;i<piece.offset+piece.count;i+=3){
    a.fromArray(pos,index[i]*3);b.fromArray(pos,index[i+1]*3);c.fromArray(pos,index[i+2]*3)
    if(ray.intersectTriangle(a,b,c,false,hit)){
      const d=ray.origin.distanceTo(hit)
      if(d<=nearest){nearest=d;point=hit.clone()}
    }
  }
  return point&&{point,distance:nearest,tower:piece}
}
export function hitSphere(piece,p,radius){
  const {pos,index}=piece.surface
  for(let i=piece.offset;i<piece.offset+piece.count;i+=3){
    a.fromArray(pos,index[i]*3);b.fromArray(pos,index[i+1]*3);c.fromArray(pos,index[i+2]*3)
    if(tri.closestPointToPoint(p,hit).distanceToSquared(p)<=radius*radius)return hit.clone()
  }
}

export function loadPath(lost,columns){
  // Same dimensionless column reactions and consecutive-gap test as
  // ACantonPlaza::SolveSupports. Every 20 m layer spans two column segments.
  let carry=new Float64Array(24),stress=0,hinge=0
  const axis=new T.Vector3()
  for(let layer=23;layer>=0;--layer){
    const mask=lost[layer],reaction=new Float64Array(24),moment=new T.Vector3()
    const missing=i=>mask&(1<<((i+24)%24))
    let longest=0
    for(let i=0;i<24;i++){
      const load=carry[i]+1
      if(!missing(i)){reaction[i]+=load;continue}
      let l=1,r=1
      while(l<24&&missing(i-l))l++
      while(r<24&&missing(i+r))r++
      longest=Math.max(longest,l+r-1)
      const p=columns[i*45+Math.min(44,layer*2)].p
      const length=Math.hypot(p.x-origin.x,p.z-origin.z)
      moment.x+=(p.x-origin.x)/length*load;moment.z+=(p.z-origin.z)/length*load
      if(l===24)continue
      reaction[(i+24-l)%24]+=load*r/(l+r)
      reaction[(i+r)%24]+=load*l/(l+r)
    }
    carry=reaction
    if(!mask)continue
    const peak=Math.max(Math.max(...carry)/(4.5*(24-layer)),longest/12)
    if(peak>stress){stress=peak;hinge=20*layer;axis.copy(moment).normalize()}
  }
  if(axis.lengthSq()<.01)axis.set(1,0,0)
  return {stress,hinge,axis}
}

// Plastic compression in the moving frame (same units-adjusted profile as
// CantonBending::FCrush). Build both fragments and support hulls from the
// changed vertices, leaving the source and the restart geometry untouched.
export function crushStorey(group,impact,normal,crushSpeed){
  const span=group.bounds.getSize(new T.Vector3()).multiplyScalar(.5)
  const depth=Math.max(.01,Math.abs(normal.x)*span.x+Math.abs(normal.y)*span.y+Math.abs(normal.z)*span.z)
  const width=Math.max(.01,span.length()*.85),energy=(crushSpeed/26.5)**2
  const stroke=Math.min(7.6,depth*.3)*energy/(1+energy)
  const delta=new T.Vector3(),vertex=new T.Vector3()
  let vertices=0,moved=0,squares=0,peak=0
  function apply(p){
    delta.copy(p).sub(impact)
    const inward=delta.dot(normal)
    const side=Math.max(0,1-(delta.lengthSq()-inward*inward)/(width*width))
    const d=stroke*side*side*(1-T.MathUtils.smoothstep(inward,0,depth))
    p.addScaledVector(normal,d)
    return d
  }
  const copies=new Map(),bounds=new T.Box3()
  const list=group.list.map(piece=>{
    const s=piece.surface
    if(!copies.has(s))copies.set(s,{...s,pos:new Float32Array(s.pos.length)})
    const surface=copies.get(s)
    const {array,base}=group.streams.get(piece)
    const box=new T.Box3()
    for(let j=0;j<piece.n;j++){
      vertex.fromArray(array,base+j*3).add(group.pivot)
      const d=apply(vertex)
      peak=Math.max(peak,d)
      squares+=d*d
      if(d>.01)moved++
      vertices++
      box.expandByPoint(vertex)
      vertex.toArray(surface.pos,(piece.first+j)*3)
    }
    bounds.union(box)
    return {...piece,surface,bounds:box,p:box.getCenter(new T.Vector3())}
  })
  const site=impact.clone()
  apply(site)
  const stats={crushSpeed:+crushSpeed.toFixed(2),moved,vertices,peak:+peak.toFixed(3),rms:+Math.sqrt(squares/vertices).toFixed(3)}
  return {list,bounds,pivot:group.pivot,site,stats}
}

// Cluster the released members around the actual point of impact plus four
// sites spaced around the storey, in the same moving frame as UE SplitStorey.
// Full member faces move to a single child; luminaires ride with real steel.
export function fractureStorey({list,pivot,bounds},impact){
  const angle=Math.atan2(impact.z-pivot.z,impact.x-pivot.x)
  const extent=bounds.getSize(new T.Vector3()).multiplyScalar(.5)
  const groups=[]
  for(let i=0;i<5;i++){
    const a=angle+i*Math.PI*2/5
    const site=i===0?impact:new T.Vector3(.68*Math.cos(a),i%2?.49:-.43,.68*Math.sin(a)).multiply(extent).add(pivot)
    groups.push({site,bounds:new T.Box3(),members:[],faces:0,physical:false})
  }
  const nearest=(sites,p)=>{
    let best,min=Infinity
    for(const group of sites){
      const d=group.site.distanceToSquared(p)
      if(d<min){best=group;min=d}
    }
    return best
  }
  function transfer(group,piece){
    group.members.push(piece)
    group.bounds.union(piece.bounds)
    group.faces+=piece.count/3
  }
  for(const a of list){
    const group=nearest(groups,a.p)
    transfer(group,a)
    if([0,1,3,6,7,8,12,14,17].includes(a.id))group.physical=true
  }
  const real=groups.filter(g=>g.physical)
  if(real.length<2)return []
  for(const g of groups)if(!g.physical&&g.members.length){
    const to=nearest(real,g.bounds.getCenter(new T.Vector3()))
    for(const piece of g.members)transfer(to,piece)
  }
  return real
}

// A sparse set of support vertices bounds each actual moving piece. Use
// diagonal as well as axial extremes so a curved or wedge-shaped fragment
// never gets a solid rectangular corner that can prop it up above the floor.
const directions=[]
for(const y of [-1,-.45,0,.45,1])for(let i=0;i<12;i++){
  const a=i*Math.PI/6
  directions.push(new T.Vector3(Math.cos(a),y,Math.sin(a)))
}
directions.push(new T.Vector3(0,1,0),new T.Vector3(0,-1,0))
export function supportHull(list,pivot){
  const max=new Float64Array(directions.length).fill(-Infinity)
  const points=directions.map(()=>new T.Vector3())
  for(const {surface,first,n} of list){
    const vertices=surface.pos
    for(let i=first*3;i<(first+n)*3;i+=3){
      const x=vertices[i]-pivot.x,y=vertices[i+1]-pivot.y,z=vertices[i+2]-pivot.z
      for(let j=0;j<directions.length;j++){
        const d=directions[j]
        const projection=d.x*x+d.y*y+d.z*z
        if(projection>max[j]){
          points[j].set(x,y,z)
          max[j]=projection
        }
      }
    }
  }
  return points.filter((p,i)=>!points.slice(0,i).some(q=>q.distanceToSquared(p)<.00001))
}
