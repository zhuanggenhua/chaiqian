import {roadNormal} from './shaft-rim.js'
import * as THREE from 'three';
import {rainSurface} from './weathering.js'
import {shaftsFor} from './shafts.js'
import {installPearl} from './pearl.js'
import site from '../gz-lab/waterfront.json'
import finish from '../gz-lab/apron-map.png?inline'
import {surfaceAt,xs,zs} from './plaza-limits.js'
import {makeMagma} from './magma.js'
import lightmap from '../gz-lab/apron-glow.png?inline'
const [cx,cz]=site.centre
function plaza(ground){
  const [x,z,w,d]=site.extent
  const loader=new THREE.TextureLoader()
  const map=loader.load(finish)
  map.colorSpace=THREE.SRGBColorSpace
  map.anisotropy=8
  const slab=new THREE.MeshStandardMaterial({map,color:0xb2acaa,alphaTest:.5,emissive:0xffac5e,emissiveMap:loader.load(lightmap),emissiveIntensity:.87,roughness:.69,metalness:.105})
  rainSurface(slab,'yard')
  ground.add(slab,x+w/2+cx,0,z+d/2+cz,w,d)
}

function streetSurfaces(root,field) {
  const groups=new Map()
  function add(mat,x,y,z,w,d,color=0xffffff) {
    if(!groups.has(mat)){
      mat.vertexColors=true
      const mesh=new THREE.Mesh(new THREE.BufferGeometry(),mat)
      mesh.name='可钻路面'
      mesh.receiveShadow=true
      root.add(mesh)
      groups.set(mat,{mesh,planes:[]})
    }
    groups.get(mat).planes.push({x,y,z,w,d,tint:new THREE.Color(color)})
    // Reuse this material on the road triangles of the actual cut mesh.
    // They meet the rock along a shared edge, without a lifted second skin.
    field.paving={mat,x,z,w,d}
  }
  function rebuild() {
    for(const {mesh,planes} of groups.values()){
      const xyz=[],colors=[],uv=[],index=[],normals=[]
      for(const {x,y,z,w,d,tint} of planes){
        const left=x-w/2,top=z-d/2
        for(let i=1;i<xs.length;i++)for(let j=1;j<zs.length;j++)
        field.rectangles(xs[i-1],zs[j-1],xs[i],zs[j],(a,b,c,e)=>{
          const n=xyz.length/3
          xyz.push(a,surfaceAt(a,b),b,a,surfaceAt(a,e),e,c,surfaceAt(c,e),e,c,surfaceAt(c,b),b)
          normals.push(...roadNormal(a,b),...roadNormal(a,e),...roadNormal(c,e),...roadNormal(c,b))
          const u=(a-left)/w,v=1-(b-top)/d,U=(c-left)/w,V=1-(e-top)/d
          uv.push(u,v,u,V,U,V,U,v)
          for(let i=0;i<4;i++)colors.push(tint.r,tint.g,tint.b)
          index.push(n,n+1,n+3,n+3,n+1,n+2)
        })
      }
      const g=new THREE.BufferGeometry()
      g.setIndex(index)
      g.setAttribute('position',new THREE.Float32BufferAttribute(xyz,3))
      g.setAttribute('color',new THREE.Float32BufferAttribute(colors,3))
      g.setAttribute('uv',new THREE.Float32BufferAttribute(uv,2))
      g.setAttribute('normal',new THREE.Float32BufferAttribute(normals,3))
      mesh.geometry.dispose()
      mesh.geometry=g
    }
  }
  field.onChange(rebuild)
  return {add,rebuild}
}

export function makeGuangzhou(scene){
  const root=new THREE.Group()
  root.name='广州塔 · 滨江平台与南广场'
  scene.add(root)
  const ground=streetSurfaces(root,shaftsFor(scene))
  plaza(ground)
  ground.rebuild()
  const city=installPearl(root,shaftsFor(scene)),heat=makeMagma(root)
  return {root,...city,heat,update(dt){city.update(dt);heat.update(dt)}}
}
