import {Vector3 as V,Box3} from 'three'
import {hitSphere} from './tower-sections.js'

// The pinned end and the stump share a plane initially. A second closed
// collision body there would create an artificial impulse. Instead sweep
// samples of the actual moving steel through the remaining member triangles.
const cell=x=>Math.floor(x/5)
const key=(x,y,z)=>x*32768+y*128+z
export function bearingSweep(lower,surfaces,hinge){
  if(!lower||hinge<=0)return
  const residual=new Map(),b=new Box3(),limit=hinge-.85
  for(const s of surfaces.values())if(s.id<19)for(const a of s.parts){
    if(a.dead||a.bounds.max.y<hinge-95||a.bounds.min.y>limit)continue
    b.copy(a.bounds).expandByScalar(1.5)
    for(let x=cell(b.min.x);x<=cell(b.max.x);x++)
      for(let y=cell(b.min.y);y<=cell(b.max.y);y++)
        for(let z=cell(b.min.z);z<=cell(b.max.z);z++){
          const k=key(x,y,z)
          if(!residual.has(k))residual.set(k,[])
          residual.get(k).push(a)
        }
  }
  const probes=[],p=new V(),a=new V(),b0=new V()
  for(const piece of lower.list){
    const {surface,first,n,id}=piece
    if(![3,6,8,17].includes(id))continue
    let radius=.55
    if(id===3){
      a.fromArray(surface.pos,first*3)
      b0.fromArray(surface.pos,(first+3)*3)
    }else{
      a.set(0,0,0);b0.set(0,0,0)
      for(let i=0;i<n/2;i++){
        a.add(p.fromArray(surface.pos,(first+i)*3))
        b0.add(p.fromArray(surface.pos,(first+i+n/2)*3))
      }
      a.multiplyScalar(2/n);b0.multiplyScalar(2/n)
      radius=Math.min(1.48,.19+a.distanceTo(p.fromArray(surface.pos,first*3)))
    }
    const count=Math.ceil(a.distanceTo(b0)/Math.max(.64,1.3*radius))
    for(let i=0;i<=count&&count;i++){
      const local=a.clone().lerp(b0,i/count).sub(lower.pivot)
      probes.push({local,radius,previous:local.clone().add(lower.pivot)})
    }
  }
  let next=.08
  const end=new V(),hits=new Set()
  return seconds=>{
    if(seconds<next)return
    next=seconds+.19
    hits.clear()
    for(const {local,radius,previous} of probes){
      end.copy(local).applyQuaternion(lower.body.rot).add(lower.body.pos)
      if(Math.min(end.y,previous.y)<limit){
        const steps=Math.ceil(end.distanceTo(previous)/Math.max(.48,radius))
        for(let j=1;j<=steps;j++){
          p.lerpVectors(previous,end,j/steps)
          if(p.y>limit)continue
          const set=residual.get(key(cell(p.x),cell(p.y),cell(p.z)))
          if(!set)continue
          for(const piece of set){
            if(piece.dead||hits.has(piece)||piece.bounds.distanceToPoint(p)>radius)continue
            if(hitSphere(piece,p,radius))hits.add(piece)
          }
        }
      }
      previous.copy(end)
    }
    return hits
  }
}
