import * as T from 'three'

// One mesh for moving pieces and one for sleeping ones, each with two
// draw ranges. Only positions and normals stream during uninterrupted flight.
export function pavingBatch(root,field,rock,parts,name,moving){
  const mesh=new T.Mesh(new T.BufferGeometry(),[field.paving?.mat??rock,rock])
  mesh.name=name
  mesh.castShadow=mesh.receiveShadow=true
  mesh.frustumCulled=false
  mesh.visible=false
  root.add(mesh)
  let capacity=0,dirty=true,vertices=0
  // Set iteration preserves insertion order. A sleeping plate can only
  // change pose after removal, which invalidates the whole packed prefix.
  const landed=[]
  function append(item){if(!dirty)landed.push(item)}
  function changed(){dirty=true;landed.length=0}
  function upload(attr,from,end){
    // Several blasts can run before the next render. Keep pending writes
    // from earlier calls in that frame, clipped to the live draw range.
    const begin=Math.min(from*attr.itemSize,attr.updateRanges[0]?.start??Infinity)
    attr.clearUpdateRanges()
    attr.addUpdateRange(begin,end*attr.itemSize-begin)
    attr.needsUpdate=true
  }
  const matrix=new T.Matrix4()
  function allocate(required){
    if(required<=capacity)return
    capacity=T.MathUtils.ceilPowerOfTwo(required)
    mesh.geometry.dispose()
    const g=mesh.geometry=new T.BufferGeometry()
    const usage=moving?T.DynamicDrawUsage:T.StaticDrawUsage
    for(const [key,size] of [['position',3],['normal',3],['uv',2],['color',3]]){
      const a=new T.BufferAttribute(new Float32Array(size*capacity),size)
      if(key==='position'||key==='normal')a.setUsage(usage)
      g.setAttribute(key,a)
    }
    g.setIndex(new T.BufferAttribute(new Uint32Array(capacity*2),1))
  }
  function update(){
    if(!dirty&&!moving&&!landed.length)return
    mesh.visible=parts.size>0
    if(!mesh.visible){vertices=0;changed();return}
    let entries=dirty||moving?parts:landed
    let first=dirty||moving?0:vertices
    const topology=dirty||landed.length>0
    if(topology){
      let required=first
      for(const item of entries)required+=6*item.ring.length
      if(required>capacity){
        allocate(required)
        first=0;entries=parts
      }
      rebuild(entries,first)
      vertices=required
    }
    dirty=false
    pose(entries,first)
    landed.length=0
  }
  function rebuild(entries,first){
    const g=mesh.geometry,{uv,color}=g.attributes,indices=g.index.array
    const road=field.paving
    mesh.material[0]=road?.mat??rock
    const oldCaps=first?g.groups[0].count:0,oldCount=first?g.drawRange.count:0
    let caps=oldCaps
    for(const item of entries)caps+=3*(item.ring.length-2)
    // Grow the cap range in-place. Only the old stone INDEX stream moves.
    if(first)indices.copyWithin(caps,oldCaps,oldCount)
    let base=first,cap=oldCaps,stone=caps+oldCount-oldCaps
    for(const item of entries){
      const {ring,thick,source}=item,n=ring.length
      // Keep a spatially continuous aggregate texture on the underside,
      // even when the old slab splits and each half gets a new origin.
      const tone=.86+.12*Math.sin(1.73*source.x-2.11*source.z)
      let along=source.x*.31+source.z*.79
      for(let i=0;i<n;i++){
        const a=ring[i],b=ring[(i+1)%n],k=base+i*2,s=base+n*2+i*4
        const len=Math.hypot(b.x-a.x,b.z-a.z)
        const u=road ? .5+(source.x+a.x-road.x)/road.w : a.x
        const v=road ? .5-(source.z+a.z-road.z)/road.d : a.z
        uv.setXY(k,u,v);uv.setXY(k+1,(source.x+a.x)*.45,(source.z+a.z)*.45)
        color.setXYZ(k,tone,tone,tone);color.setXYZ(k+1,.65,.57,.47)
        if(i>1){
          indices[cap++]=base;indices[cap++]=k;indices[cap++]=k-2
          indices[stone++]=base+1;indices[stone++]=k-1;indices[stone++]=k+1
        }
        for(let j=0;j<4;j++){
          const high=j===1||j===2,l=high ? .52 : 1.08
          uv.setXY(s+j,(along+(j>=2?len:0))*.63,high?thick*1.6:0)
          color.setXYZ(s+j,l*tone,l*tone*(high?1.17:.96),l*tone*(high?1.32:.84))
        }
        indices[stone++]=s;indices[stone++]=s+1;indices[stone++]=s+2
        indices[stone++]=s;indices[stone++]=s+2;indices[stone++]=s+3
        along+=len
      }
      base+=n*6
    }
    g.clearGroups()
    g.addGroup(0,caps,0)
    g.addGroup(caps,stone-caps,1)
    g.setDrawRange(0,stone)
    upload(uv,first,base);upload(color,first,base);upload(g.index,oldCaps,stone)
  }
  function pose(entries,first){
    const {position,normal}=mesh.geometry.attributes
    let base=first
    for(const {p,q,ring,thick} of entries){
      const m=matrix.makeRotationFromQuaternion(q).elements,n=ring.length
      const dx=m[4]*thick*.5,dy=m[5]*thick*.5,dz=m[6]*thick*.5
      for(let i=0;i<n;i++){
        const {x,z}=ring[i],k=base+2*i
        const X=p.x+x*m[0]+z*m[8],Y=p.y+x*m[1]+z*m[9],Z=p.z+x*m[2]+z*m[10]
        position.setXYZ(k,X+dx,Y+dy,Z+dz)
        position.setXYZ(k+1,X-dx,Y-dy,Z-dz)
        normal.setXYZ(k,m[4],m[5],m[6])
        normal.setXYZ(k+1,-m[4],-m[5],-m[6])
      }
      for(let i=0;i<n;i++){
        const k=base+2*n+4*i,a=base+i*2,b=base+2*((i+1)%n)
        position.copyAt(k,position,a+1)
        position.copyAt(k+1,position,a)
        position.copyAt(k+2,position,b)
        position.copyAt(k+3,position,b+1)
        const {nx,nz}=ring[i]
        const X=nx*m[0]+nz*m[8],Y=nx*m[1]+nz*m[9],Z=nx*m[2]+nz*m[10]
        for(let j=k;j<k+4;j++)normal.setXYZ(j,X,Y,Z)
      }
      base+=6*n
    }
    upload(position,first,base);upload(normal,first,base)
  }
  return {update,changed,append,draws:()=>mesh.visible?mesh.geometry.groups.length:0}
}
