import * as T from 'three'

// SM_PR_Legacy153 packs 45 separate cuboids. Keep the other 43 in the
// original instanced draw and carve only the two traced service foundations.
export function serviceBases(root,field,row,positions,indices,origin,material){
  const [[x,y,z,a,sx,sy,sz]]=row.instances
  if(row.instances.length!==1||a||sx!==1||sy!==1||sz!==1||row.groups.length!==1)
    throw Error('服务楼基础的源变换已改变')
  const shift=origin.clone().add(new T.Vector3(x,z,-y))
  const block=new T.Box3(),pads=[],point=new T.Vector3()
  for(let i=0;i<positions.length/3;i+=8){
    block.makeEmpty()
    for(let n=i;n<i+8;n++)block.expandByPoint(point.fromArray(positions,3*n).add(shift))
    if(Math.abs(block.max.y+3.445)<.002&&Math.abs(block.min.y+5.495)<.002)pads.push({box:block.clone(),index:i/8})
  }
  if(pads.length!==2||pads.some(({index},i)=>index!==43+i))throw Error('服务楼基础尺寸或拓扑已改变')
  const intact=indices.filter(i=>!pads.some(p=>Math.floor(i/8)===p.index))
  if(intact.length!==indices.length-72)throw Error('服务楼基础不是两组各 12 面的盒体')
  const cube=new T.BoxGeometry().toNonIndexed().attributes.position
  const mesh=new T.Mesh(new T.BufferGeometry(),material)
  mesh.name='服务楼 · 可贯穿基础'
  mesh.receiveShadow=mesh.castShadow=true
  root.add(mesh)
  function rebuild(){
    const xyz=[]
    field.bases.length=0
    for(const {box:{min,max}} of pads)field.rectangles(min.x,min.z,max.x,max.z,(l,n,r,s)=>{
      if(r-l<.001||s-n<.001)return
      const b=new T.Box3(new T.Vector3(l,min.y,n),new T.Vector3(r,max.y,s))
      const center=b.getCenter(new T.Vector3()),size=b.getSize(new T.Vector3())
      field.bases.push(b)
      for(let i=0;i<cube.count;i++){
        point.fromBufferAttribute(cube,i).multiply(size).add(center)
        xyz.push(point.x,point.y,point.z)
      }
    })
    const g=new T.BufferGeometry()
    g.setAttribute('position',new T.Float32BufferAttribute(xyz,3));g.computeVertexNormals()
    mesh.geometry.dispose();mesh.geometry=g;mesh.visible=xyz.length>0
  }
  field.onChange(rebuild);rebuild()
  return intact
}
