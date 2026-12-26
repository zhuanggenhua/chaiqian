import * as T from 'three'
import {cutFinish,panelColor} from './service-finish.js'

const V=T.Vector3, unit=new T.BoxGeometry()
const edge=new T.MeshStandardMaterial({color:0x35241c,roughness:.96,side:T.DoubleSide})
const lining=new T.MeshStandardMaterial({color:0x592b19,emissive:0x923509,roughness:.83,side:T.DoubleSide})
const cutConcrete=cutFinish(false),cutSteel=cutFinish(true)

// Keep the outside of a polygon against a convex cutter. The first plane
// that excludes a point owns it, so the returned faces do not overlap.
function split(face,plane){
  const outside=[],inside=[]
  for(let i=0;i<face.length;i++){
    const a=face[i],b=face[(i+1)%face.length]
    const da=plane.distanceToPoint(a.v),db=plane.distanceToPoint(b.v)
    if(da<=0)inside.push(a)
    else outside.push(a)
    if((da<0&&db>0)||(da>0&&db<0)){
      const t=da/(da-db)
      const cross={v:a.v.clone().lerp(b.v,t),uv:a.uv.clone().lerp(b.uv,t)}
      inside.push(cross);outside.push(cross)
    }else if(da===0)outside.push(a)
  }
  return [inside,outside]
}
function subtract(faces,planes){
  const result=[]
  for(let f of faces)for(const plane of planes){
    const [left,right]=split(f,plane)
    if(right.length>=3)result.push(right)
    if(left.length<3)break
    f=left
  }
  return result
}
function clip(face,planes){
  for(const plane of planes){
    face=split(face,plane)[0]
    if(face.length<3)return []
  }
  return [face]
}
function cutter(ray,point,radius){
  const forward=ray.direction
  const u=new V().crossVectors(forward,Math.abs(forward.y)<.9?new V(0,1,0):new V(1,0,0)).normalize()
  const w=new V().crossVectors(forward,u)
  const ring=Array.from({length:11},(_,i)=>{
    const a=2*Math.PI*i/11,r=radius*(1+.061*Math.sin(i*4))
    return point.clone().addScaledVector(u,r*Math.cos(a)).addScaledVector(w,r*Math.sin(a))
  })
  const sides=[],planes=[]
  for(let i=0;i<ring.length;i++){
    const a=ring[i],b=ring[(i+1)%ring.length]
    const normal=b.clone().sub(a).cross(forward).normalize()
    planes.push(new T.Plane().setFromNormalAndCoplanarPoint(normal,a))
    sides.push([a,a,b,b].map((v,j)=>({v:v.clone().addScaledVector(forward,j===1||j===2?18:-18),uv:new T.Vector2()})))
  }
  return {sides,planes}
}
function boxPlanes(bounds){
  const planes=[]
  for(const n of [new V(1,0,0),new V(0,1,0),new V(0,0,1)]){
    planes.push(new T.Plane().setFromNormalAndCoplanarPoint(n,bounds.max))
    planes.push(new T.Plane().setFromNormalAndCoplanarPoint(n.clone().negate(),bounds.min))
  }
  return planes
}
function facesOf(part){
  const {position,uv}=unit.attributes
  const faces=[]
  for(let i=0;i<24;i+=4)faces.push([i,i+2,i+3,i+1].map(j=>({
    v:new V().fromBufferAttribute(position,j).applyMatrix4(part.m),
    uv:new T.Vector2().fromBufferAttribute(uv,j)
  })))
  return faces
}
function meshGeometry(faces,rims,sides){
  const xyz=[],uv=[],g=new T.BufferGeometry()
  for(const [index,polygons] of [faces,rims,sides].entries()){
    const start=xyz.length/3
    for(const f of polygons)for(let i=2;i<f.length;i++)for(const p of [f[0],f[i-1],f[i]]){
      xyz.push(p.v.x,p.v.y,p.v.z);uv.push(p.uv.x,p.uv.y)
    }
    g.addGroup(start,xyz.length/3-start,index)
  }
  g.setAttribute('position',new T.Float32BufferAttribute(xyz,3))
  g.setAttribute('uv',new T.Float32BufferAttribute(uv,2))
  g.computeVertexNormals()
  return g
}
export function punch(p,worldRay,point){
  const ray=worldRay.clone(),origin=point.clone()
  if(p.cell.dynamic){
    const inverse=p.cell.dynamic.transform.clone().invert()
    ray.applyMatrix4(inverse);origin.applyMatrix4(inverse)
  }
  const radius=p.kind==='glass'?.69:.54
  const cut=cutter(ray,origin,radius),border=cutter(ray,origin,radius+.13)
  for(const part of p.parts){
    if(part.removed)continue
    const bounds=unitBounds.clone().applyMatrix4(part.m)
    if(!ray.intersectsBox(bounds.clone().expandByScalar(radius)))continue
    const prior=part.cuts??=[]
    const faces=part.faces??facesOf(part)
    const scar=faces.flatMap(f=>clip(f,border.planes))
    if(!scar.length)continue
    part.faces=subtract(faces,border.planes)
    part.rims=subtract([...(part.rims||[]),...scar],cut.planes)
    const sides=cut.sides.flatMap(f=>clip(f,boxPlanes(bounds)))
    let newSides=sides
    for(const old of prior)newSides=subtract(newSides,old)
    part.sides=[...subtract(part.sides||[],cut.planes),...newSides]
    prior.push(cut.planes)
    if(part.patch){
      part.patch.geometry.dispose()
      part.patch.removeFromParent()
      part.patch=null
    }
    if(!part.faces.length&&!part.rims.length){
      part.removed=true
      continue
    }
    const geo=meshGeometry(part.faces,part.rims,part.sides)
    if(!part.finish){
      part.finish=part.mesh.material.clone()
      if(part.panel){
        part.finish.color.copy(panelColor(part,1,!p.cell.dynamic))
        part.finish.onBeforeCompile=part.mesh.material.onBeforeCompile
        part.finish.customProgramCacheKey=part.mesh.material.customProgramCacheKey
      }else part.finish.color.setHex(part.col)
    }
    const cutFace=part.panel?(part.panel.kind===0?cutConcrete:cutSteel):lining
    const patch=part.patch=new T.Mesh(geo,[part.finish,edge,cutFace])
    patch.matrixAutoUpdate=false
    patch.castShadow=patch.receiveShadow=true
    p.cell.b.group.add(patch)
  }
  return p.parts.some(part=>!part.removed)
}

const unitBounds=new T.Box3(new V(-.5,-.5,-.5),new V(.5,.5,.5))
const va=new V(),vb=new V(),vc=new V(),hit=new V()
export function rayPart(ray,part){
  if(part.removed)return null
  if(!part.patch&&part.m.elements[1]){
    const local=ray.clone().applyMatrix4(part.m.clone().invert())
    return local.intersectBox(unitBounds,new V())?.applyMatrix4(part.m)
  }
  if(!part.patch)return ray.intersectBox(unitBounds.clone().applyMatrix4(part.m),new V())
  const xyz=part.patch.geometry.attributes.position
  let nearest=null
  for(let i=0;i<xyz.count;i+=3){
    va.fromBufferAttribute(xyz,i);vb.fromBufferAttribute(xyz,i+1);vc.fromBufferAttribute(xyz,i+2)
    if(ray.intersectTriangle(va,vb,vc,false,hit)&&(!nearest||hit.distanceToSquared(ray.origin)<nearest.distanceToSquared(ray.origin)))nearest=hit.clone()
  }
  return nearest
}
export function discardPatch(part){
  if(part.patch){
    part.patch.removeFromParent()
    part.patch.geometry.dispose()
    part.patch=null
  }
  part.finish?.dispose()
  part.finish=null
  part.faces=part.rims=part.sides=part.cuts=null
}
