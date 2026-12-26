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
  let capacity=0,dirty=true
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
  function rebuild(){
    let sides=0,caps=0
    for(const item of parts){
      sides+=item.ring.length
      caps+=3*(item.ring.length-2)
    }
    allocate(6*sides)
    const g=mesh.geometry,{uv,color}=g.attributes,indices=g.index.array
    const road=field.paving
    mesh.material[0]=road?.mat??rock
    let base=0,cap=0,stone=caps
    for(const item of parts){
      const {ring,thick,source}=item,n=ring.length
      let along=0
      for(let i=0;i<n;i++){
        const a=ring[i],b=ring[(i+1)%n],k=base+i*2,s=base+n*2+i*4
        const len=Math.hypot(b.x-a.x,b.z-a.z)
        const u=road ? .5+(source.x+a.x-road.x)/road.w : a.x
        const v=road ? .5-(source.z+a.z-road.z)/road.d : a.z
        uv.setXY(k,u,v);uv.setXY(k+1,a.x*.45,a.z*.45)
        color.setXYZ(k,1,1,1);color.setXYZ(k+1,.56,.53,.50)
        if(i>1){
          indices[cap++]=base;indices[cap++]=k;indices[cap++]=k-2
          indices[stone++]=base+1;indices[stone++]=k-1;indices[stone++]=k+1
        }
        for(let j=0;j<4;j++){
          const high=j===1||j===2,l=high ? .94 : .59
          uv.setXY(s+j,(along+(j>=2?len:0))*.63,high?thick*1.6:0)
          color.setXYZ(s+j,l,l*.97,l*.91)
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
    uv.needsUpdate=color.needsUpdate=g.index.needsUpdate=true
  }
  function update(){
    if(!dirty&&!moving)return
    mesh.visible=parts.size>0
    if(!mesh.visible)return
    if(dirty)rebuild()
    dirty=false
    const {position,normal}=mesh.geometry.attributes
    let base=0
    for(const {p,q,ring,thick} of parts){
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
    position.needsUpdate=normal.needsUpdate=true
  }
  return {update,changed(){dirty=true},draws:()=>mesh.visible?mesh.geometry.groups.length:0}
}
