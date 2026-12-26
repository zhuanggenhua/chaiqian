import {unzlibSync} from 'three/addons/libs/fflate.module.js'
import url from '../gz-lab/pearl.bin?url&inline'
import site from '../gz-lab/waterfront.json'
import {Box3,Vector3} from 'three'
function unpack(uri){
  const raw=atob(uri.slice(uri.indexOf(',')+1))
  const packed=new Uint8Array(raw.length)
  for(let i=0;i<raw.length;i++)packed[i]=raw.charCodeAt(i)
  const bytes=unzlibSync(packed)
  const n=new DataView(bytes.buffer,bytes.byteOffset).getUint32(0,true)
  const metadata=JSON.parse(new TextDecoder().decode(bytes.subarray(4,n+4)))
  if(metadata.version!==1||metadata.meshes.length!==286)throw Error('广州塔新版场景数据不完整')
  function read(Type,offset,count){
    return new Type(bytes.buffer,bytes.byteOffset+4+n+offset,count)
  }
  return {...metadata,read}
}
export const model=unpack(url)

// The native Landscape tiles, in Web metres. All four consumers read the
// same R16 samples and the same triangle split (west-south to east-north).
const [ox,oz]=site.centre
export const terrain=model.terrain.map(spec=>{
  const [w,h]=spec.size,d=spec.step*.01
  const x=ox+spec.xy[0]-(w-1)*.5*d,z=oz+spec.xy[1]-(h-1)*.5*d
  const X=x+(w-1)*d,Z=z+(h-1)*d
  const grid=model.read(Uint16Array,spec.offset,w*h)
  const y=i=>(grid[i]-32768)*spec.z_scale/12800
  const vertex=(i,p)=>p.set(x+(i%w)*d,y(i),z+Math.floor(i/w)*d)
  const box=new Box3(new Vector3(x,spec.min_m-.01,z),new Vector3(X,spec.max_m+.01,Z))
  // Collapse only perfectly horizontal runs, exactly as in the renderer.
  const tri=[]
  for(let j=0;j<h-1;j++){
    let i=j*w
    const end=i+w-1
    while(i<end){
      let q=i+1
      if(grid[i]===grid[i+w]&&grid[i]===grid[q]&&grid[i]===grid[q+w])
        while(q<end&&grid[i]===grid[q+1]&&grid[i]===grid[q+1+w])q++
      tri.push(i,i+w,q,q,i+w,q+w);i=q
    }
  }
  return {spec,w,h,d,x,z,X,Z,grid,y,vertex,box,tri}
})
export function outerHeight(x,z){
  for(const t of terrain){
    if(x<t.x-1e-6||x>t.X+1e-6||z<t.z-1e-6||z>t.Z+1e-6)continue
    const a=Math.max(0,Math.min(t.w-1,(x-t.x)/t.d)),b=Math.max(0,Math.min(t.h-1,(z-t.z)/t.d))
    const i=Math.min(t.w-2,Math.floor(a)),j=Math.min(t.h-2,Math.floor(b)),m=j*t.w+i
    const u=a-i,v=b-j,y=t.y
    return u+v<=1?y(m)*(1-u-v)+y(m+1)*u+y(m+t.w)*v:
      y(m+1+t.w)*(u+v-1)+y(m+1)*(1-v)+y(m+t.w)*(1-u)
  }
}
const a=new Vector3(),b=new Vector3(),c=new Vector3(),d=new Vector3(),p=new Vector3()
// Visit only grid cells crossed by this ray, not a full R16 mesh per shot.
export function traceLandscape(ray,max,hits){
  const o=ray.origin,v=ray.direction
  for(const t of terrain){
    if(!ray.intersectsBox(t.box))continue
    let lo=0,hi=max
    for(const axis of ['x','y','z']){
      if(!v[axis])continue
      const i=(t.box.min[axis]-o[axis])/v[axis],j=(t.box.max[axis]-o[axis])/v[axis]
      lo=Math.max(lo,Math.min(i,j));hi=Math.min(hi,Math.max(i,j))
    }
    if(lo>hi)continue
    const dx=Math.sign(v.x),dz=Math.sign(v.z)
    let i=Math.max(0,Math.min(t.w-2,Math.floor((o.x+lo*v.x-t.x)/t.d)))
    let j=Math.max(0,Math.min(t.h-2,Math.floor((o.z+lo*v.z-t.z)/t.d)))
    while(i>=0&&j>=0&&i<t.w-1&&j<t.h-1){
      const k=i+j*t.w
      t.vertex(k,a);t.vertex(k+t.w,b);t.vertex(k+1,c);t.vertex(k+t.w+1,d)
      if(ray.intersectTriangle(a,b,c,true,p)||ray.intersectTriangle(c,b,d,true,p)){
        const distance=o.distanceTo(p)
        if(distance<=max+1e-6)hits.push({distance,point:p.clone()})
        break
      }
      const tx=dx?((dx>0?c.x:a.x)-o.x)/v.x:Infinity
      const tz=dz?((dz>0?b.z:a.z)-o.z)/v.z:Infinity
      if(Math.min(tx,tz)>hi||(!dx&&!dz))break
      if(tx<=tz)i+=dx
      if(tz<=tx)j+=dz
    }
  }
}
