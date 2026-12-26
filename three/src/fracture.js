import * as T from 'three'

const V = T.Vector3, Q = T.Quaternion
const random = (a,b) => a + Math.random()*(b-a)
const up = new V(0,1,0)
const batchSize = 128

// The two ragged rings form a broken perimeter between the cast faces.
// A few fragments retain bent, rusted steel, baked into the same mesh.
function fragmentShape(variant) {
  const vertices = [], colors = [], tint = new T.Color()
  function face(a,b,c,col) {
    vertices.push(a.x,a.y,a.z,b.x,b.y,b.z,c.x,c.y,c.z)
    for (let i=0;i<3;i++) colors.push(col.r,col.g,col.b)
  }
  const n = 7 + variant
  const top = [], bottom = [], seam = []
  for (let i=0;i<n;i++) {
    const a = (i+random(-.2,.2))*Math.PI*2/n
    const r = i%3 ? random(.42,.57) : random(.28,.44)
    const x = Math.sin(a)*r, z = Math.cos(a)*r
    top.push(new V(x*random(.76,1.12),.46+.17*x,z))
    bottom.push(new V(x-.054,-.46+random(-.12,.09),z*random(.71,1.2)))
    seam.push(new V(x*random(.89,1.24),random(-.28,.31),z*random(.94,1.31)))
  }
  for (let i=0;i<n;i++) {
    const j = (i+1)%n
    face(new V(0,.46,0),top[i],top[j],tint.setHex(0xfff9f1))
    face(new V(0,-.45,0),bottom[j],bottom[i],tint.setHex(0xbdb9b5))
    for (const [high,low] of [[top,seam],[seam,bottom]]) {
      face(high[i],low[i],high[j],tint.setHex(0xd2cabb).multiplyScalar(random(.45,1.02)))
      face(high[j],low[i],low[j],tint.setHex(0xb5aca2).multiplyScalar(random(.52,1.07)))
    }
  }
  if (variant===3) {
    for (const z of [-.19,.105]) {
      const a = new V(.11,.06,z), b = new V(.65,random(-.1,.17),z)
      const c = new V(random(.79,1.15),random(-.64,.58),z+random(-.14,.17))
      for (const [start,end] of [[a,b],[b,c]]) {
        const bar = new T.CylinderGeometry(.027,.027,start.distanceTo(end),5)
        bar.applyQuaternion(new Q().setFromUnitVectors(up,end.clone().sub(start).normalize()))
        const mid = start.clone().lerp(end,.5)
        bar.translate(mid.x,mid.y,mid.z)
        const xyz = bar.attributes.position
        const pt = i => new V().fromBufferAttribute(xyz,bar.index.getX(i))
        for(let k=0;k<bar.index.count;k+=3)face(pt(k),pt(k+1),pt(k+2),tint.setHex(0x714937))
        bar.dispose()
      }
    }
  }
  const g = new T.BufferGeometry()
  g.setAttribute('position',new T.Float32BufferAttribute(vertices,3))
  g.setAttribute('color',new T.Float32BufferAttribute(colors,3))
  g.computeVertexNormals()
  return {g, points:[...top,...seam,...bottom]}
}

import {shaftsFor} from './shafts.js'
import {cutFinish} from './service-finish.js'
export function makeFracture(root,scene) {
  const field=shaftsFor(scene??root)
  const finish = cutFinish(false,true), steelFinish=cutFinish(true,true)
  const batches = Array.from({length:5},(_,index)=>{
    const {g,points} = fragmentShape(index===4?1:index)
    const mesh = new T.InstancedMesh(g,index===4?steelFinish:finish,batchSize)
    mesh.name = '断面碎块 '+index
    mesh.frustumCulled = false
    mesh.castShadow = mesh.receiveShadow = true
    mesh.instanceMatrix.setUsage(T.DynamicDrawUsage)
    mesh.visible = false
    mesh.count = 0
    mesh.setColorAt(0,new T.Color())
    root.add(mesh)
    return {mesh,points,cursor:0,active:new Map()}
  })
  const matrix = new T.Matrix4(), rotation = new Q(), sample = new V()
  // A new opening can remove support from fragments already at rest.
  field.onChange(()=>{
    if(!field.holes.length)return
    for(const {mesh,active} of batches)for(let i=0;i<mesh.count;i++){
      if(active.has(i))continue
      mesh.getMatrixAt(i,matrix)
      sample.setFromMatrixPosition(matrix)
      if(sample.y<=field.floorAt(sample.x,sample.z)+.1||!field.contains(sample.x,sample.z))continue
      const p=new V(),q=new Q(),scale=new V()
      matrix.decompose(p,q,scale)
      active.set(i,{p,q,scale,v:new V(),axis:new V(1,0,0),spin:.9,bounces:0})
    }
  })
  let budget = 112

  function breakAt(member,point) {
    const {kind,cell,parts} = member
    const slab = kind==='slab', pillar = kind==='pillar'
    if (!(slab || pillar || kind==='wall')) return
    const count = Math.min(Math.floor(budget),slab ? 9 : pillar ? 5 : 2)
    if (!count) return
    budget -= count
    const body = cell.dynamic
    const base = parts[0].m.elements
    const size = new V(base[0],base[5],base[10])
    const center = new V(base[12],base[13],base[14])
    const color = new T.Color(parts[0].col)
    if (kind==='wall') color.lerp(new T.Color(0xb8b1a4),.46)
    for (let i=0;i<count;i++) {
      const length = i===0 ? random(.96,1.28) : random(.34,1.07)
      const steel = i===0 && (slab || pillar) && Math.random() < .39
      const index = parts[0].panel?.kind===3?4:steel?3:Math.floor(Math.random()*3)
      const batch = batches[index], {mesh} = batch
      // Use a ring buffer per shape. Once at rest, a shard costs no more
      // integration work and stays in its slot until a later blast reuses it.
      const slot = batch.cursor++ % batchSize
      const p = new V(random(-.46,.46),random(-.46,.46),random(-.46,.46)).multiply(size).add(center)
      if (body) p.applyMatrix4(body.transform)
      const normal = p.clone().sub(point)
      const distance = normal.length()
      if (distance<.15) normal.randomDirection()
      else normal.divideScalar(distance)
      const v = new V().randomDirection().multiplyScalar(random(.68,2.6))
      v.addScaledVector(normal,random(2.2,5.4)/(1+distance*.21))
      v.y += random(.65,2.8)
      if (body) {
        v.add(body.velocity)
        v.add(sample.copy(p).sub(body.pos).cross(body.spin).negate())
      }
      const scale = new V(length,pillar ? random(.33,.64) : random(.16,.37),length*random(.46,.91))
      const q = new Q().setFromEuler(new T.Euler(0,random(0,Math.PI*2),0))
      if (pillar) q.premultiply(new Q().setFromAxisAngle(new V(0,0,1),Math.PI*.5))
      else if (!slab) q.premultiply(new Q().setFromAxisAngle(size.x<size.z ? new V(0,0,1) : new V(1,0,0),Math.PI*.5))
      if (body) q.premultiply(body.rot)
      const axis = new V().randomDirection()
      batch.active.set(slot,{p,v,q,scale,axis,spin:random(1.8,6.9),bounces:0})
      mesh.setMatrixAt(slot,matrix.compose(p,q,scale))
      mesh.setColorAt(slot,color.clone().multiplyScalar(random(.58,1.02)))
      mesh.count = Math.min(batchSize,mesh.count+1)
      mesh.visible = true
      mesh.instanceColor.needsUpdate = true
      mesh.instanceMatrix.needsUpdate = true
    }
  }

  // Resting chips keep their original draw slot. Apply a second blast
  // to both those slots and airborne chips before spawning fresh rubble.
  function blast(origin,radius,power){
    let count=0
    for(const {mesh,active} of batches)for(let i=0;i<mesh.count;i++){
      const old=active.get(i)
      if(!old)mesh.getMatrixAt(i,matrix)
      const p=old?.p??sample.setFromMatrixPosition(matrix)
      const distance=p.distanceTo(origin)
      if(distance>=radius)continue
      const speed=power*(1-distance/radius)**2*17
      if(speed<.28)continue
      let chunk=old
      if(!chunk){
        chunk={p:new V(),q:new Q(),scale:new V(),v:new V(),axis:new V().randomDirection(),spin:0}
        matrix.decompose(chunk.p,chunk.q,chunk.scale)
        active.set(i,chunk)
      }
      const dir=chunk.p.clone().sub(origin).normalize()
      dir.y+=.45
      chunk.v.addScaledVector(dir,speed)
      chunk.spin+=speed*.57
      chunk.bounces=0
      count++
    }
    return count
  }
  function update(dt) {
    budget = Math.min(112,budget + dt*104)
    for (const {mesh,points,active} of batches) {
      if (!active.size) continue
      for (const [slot,chunk] of active) {
        const {p,v,q,scale,axis} = chunk
        v.y -= 13.8*dt
        const x=p.x,z=p.z
        p.addScaledVector(v,dt)
        if(p.y<-.2&&!field.contains(p.x,p.z)){
          p.x=x;p.z=z;v.x*=-.23;v.z*=-.23
        }
        q.premultiply(rotation.setFromAxisAngle(axis,chunk.spin*dt))
        if (p.y < 1.35) {
          // Use actual rotated vertices so a thin floor splinter does not hover.
          matrix.compose(p,q,scale)
          let bottom = Infinity
          for (const vertex of points) bottom = Math.min(bottom,sample.copy(vertex).applyMatrix4(matrix).y)
          const ground=.055+field.floorAt(p.x,p.z)
          if (bottom < ground) {
            p.y += ground-bottom
            if (v.y <= 0) {
              v.y *= -.23
              v.x *= .53
              v.z *= .53
              chunk.spin *= .45
              if (++chunk.bounces>=3 || v.y<.49) active.delete(slot)
            }
          }
        }
        mesh.setMatrixAt(slot,matrix.compose(p,q,scale))
      }
      mesh.instanceMatrix.needsUpdate = true
    }
  }

  function reset() {
    budget=112
    for (const batch of batches) {
      batch.active.clear()
      batch.mesh.count=0
      // A zero instance count keeps the material eligible for shader warm-up.
      batch.mesh.visible=true
      batch.cursor=0
    }
  }
  return {breakAt,blast,update,reset}
}
