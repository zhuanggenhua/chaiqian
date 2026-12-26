import {terrain as landscapes} from './pearl-survey.js'
import { Vector3, Quaternion } from 'three';
import {shaftsFor,intactDepth} from './shafts.js'
import {surfaceAt,xs,zs} from './plaza-limits.js'
import loaderURL from 'three/addons/libs/ammo.wasm.js?url';
import binaryURL from 'three/addons/libs/ammo.wasm.wasm?url';

// The bundled Emscripten loader exposes a classic script factory. Both URLs
// are emitted by Vite, including when the build has a non-root base path.
let runtime;
function loadBullet() {
  if (!runtime) {
    runtime = new Promise((resolve, reject) => {
      const script = document.createElement('script');
      script.src = loaderURL;
      script.onload = () => resolve(window.Ammo);
      script.onerror = () => reject(new Error('无法载入本地 Ammo 物理模块'));
      document.head.append(script);
    }).then(factory => factory({ locateFile: () => binaryURL }));
  }
  return runtime;
}

const tick = 1 / 90;

function readVector(out, v) {
  out.set(v.x(), v.y(), v.z());
}

export async function makePhysics(scene) {
  const A = await loadBullet();
  const config = new A.btDefaultCollisionConfiguration();
  const dispatcher = new A.btCollisionDispatcher(config);
  const broadphase = new A.btDbvtBroadphase();
  const solver = new A.btSequentialImpulseConstraintSolver();
  const world = new A.btDiscreteDynamicsWorld(dispatcher, broadphase, solver, config);
  const v = new A.btVector3(0, -9.81, 0);
  world.setGravity(v);
  const transform = new A.btTransform();
  const rotation = new A.btQuaternion(0, 0, 0, 1);
  const records = new Map();
  const handles = new Map();
  const joints = new Map();
  // Collect changes until the next solver step. Replacing several pieces
  // of terrain (or a compound building and its children) is one wake pass.
  const regions=[],seeds=new Set()
  const aabbMin=new A.btVector3(0,0,0),aabbMax=new A.btVector3(0,0,0)
  let resetting=false
  function region(x,y,z,X,Y,Z){
    // Include Bullet's shape margins and the resting contact gap.
    regions.push(x-.1,y-.1,z-.1,X+.1,Y+.1,Z+.1)
  }
  function overlaps(body){
    body.getAabb(aabbMin,aabbMax)
    const x=aabbMin.x(),y=aabbMin.y(),z=aabbMin.z()
    const X=aabbMax.x(),Y=aabbMax.y(),Z=aabbMax.z()
    for(let i=0;i<regions.length;i+=6){
      if(regions[i]<=X&&regions[i+3]>=x&&regions[i+2]<=Z&&regions[i+5]>=z&&
         regions[i+1]<=Y&&regions[i+4]>=y)return true
    }
    return false
  }
  function wakeAffected(){
    if(!regions.length&&!seeds.size)return
    let sleeping=false
    for(const r of records.values())if(r.mass>0&&!r.body.isActive()){sleeping=true;break}
    if(!sleeping){regions.length=0;seeds.clear();return}
    // A section may span the crater while its centre is well outside.
    if(regions.length)for(const [h,r] of records)if(r.mass>0&&overlaps(r.body))seeds.add(h)
    regions.length=0
    if(!seeds.size)return
    // Follow real dynamic contacts (including zero-impulse sleeping
    // manifolds) and live joints. Static bodies do not transmit wakeups:
    // two piles standing on the same street are independent islands.
    const neighbours=new Map()
    function edge(a,b){
      if(!records.get(a)?.mass||!records.get(b)?.mass)return
      if(!neighbours.has(a))neighbours.set(a,[])
      if(!neighbours.has(b))neighbours.set(b,[])
      neighbours.get(a).push(b);neighbours.get(b).push(a)
    }
    for(const [a,b] of joints.values())edge(a,b)
    for(let i=0,n=dispatcher.getNumManifolds();i<n;i++){
      const m=dispatcher.getManifoldByIndexInternal(i)
      if(m.getNumContacts())edge(handles.get(m.getBody0().getUserIndex()),handles.get(m.getBody1().getUserIndex()))
    }
    // Set iteration visits inserted neighbours exactly once, including
    // overhanging members whose other end carries a second pile.
    for(const h of seeds){
      const r=records.get(h)
      if(!r?.mass)continue
      if(!r.body.isActive())r.body.activate(true)
      const adjacent=neighbours.get(h)
      if(adjacent)for(const next of adjacent)seeds.add(next)
    }
    seeds.clear()
  }
  function link(a,b,anchor,low,high) {
    function frame(handle){
      const p=anchor.clone().sub(handle.pos).applyQuaternion(handle.rot.clone().invert())
      const t=new A.btTransform()
      t.setIdentity()
      v.setValue(p.x,p.y,p.z)
      t.setOrigin(v)
      // Align the two constraint frames in the current pose.
      const q=handle.rot.clone().invert().multiply(a.rot)
      rotation.setValue(q.x,q.y,q.z,q.w)
      t.setRotation(rotation)
      return t
    }
    const fa=frame(a),fb=frame(b)
    const joint=new A.btGeneric6DofConstraint(records.get(a).body,records.get(b).body,fa,fb,true)
    A.destroy(fa);A.destroy(fb)
    v.setValue(0,0,0)
    joint.setLinearLowerLimit(v);joint.setLinearUpperLimit(v)
    v.setValue(...low);joint.setAngularLowerLimit(v)
    v.setValue(...high);joint.setAngularUpperLimit(v)
    world.addConstraint(joint,true)
    joints.set(joint,[a,b])
    return joint
  }
  function unlink(joint) {
    if(!joints.has(joint))return
    if(!resetting)for(const h of joints.get(joint))seeds.add(h)
    world.removeConstraint(joint)
    joints.delete(joint)
    A.destroy(joint)
  }
  function flex(joint,bend){
    v.setValue(-bend,-bend,-bend);joint.setAngularLowerLimit(v)
    v.setValue(bend,bend,bend);joint.setAngularUpperLimit(v)
  }
  let id = 0;
  let elapsed = 0, advanced = 0;

  function add({ terrain=null, articulated=false, pos, rot = new Quaternion(), boxes=[], mass, velocity = new Vector3(), spin = new Vector3(), tower=null, facade=false }) {
    if ((!boxes.length && !terrain?.length && !tower?.hull.length) || !Number.isFinite(mass) || mass < 0) throw new RangeError('刚体需要碰撞体及非负质量');
    const handle = { pos: pos.clone(), rot: rot.clone().normalize(), velocity: velocity.clone(), spin: spin.clone() };
    const shape = new A.btCompoundShape();
    const children = [];
    transform.setIdentity();
    if(tower){
      const hull=new A.btConvexHullShape()
      const points=tower.hull
      for(let i=0;i<points.length;i++){
        const p=points[i]
        v.setValue(p.x,p.y,p.z)
        hull.addPoint(v,i===points.length-1)
      }
      hull.setMargin(.025)
      shape.addChildShape(transform,hull)
      children.push(hull)
    }
    for (const { offset, size } of boxes) {
      v.setValue(size.x * .5, size.y * .5, size.z * .5);
      const child = new A.btBoxShape(v);
      child.setMargin(Math.min(.025, .1 * Math.min(size.x, size.y, size.z)));
      children.push(child);
      v.setValue(offset.x, offset.y, offset.z);
      transform.setOrigin(v);
      shape.addChildShape(transform, child);
    }
    if(terrain?.length){
      const mesh=new A.btTriangleMesh(true,false)
      const a=new A.btVector3(0,0,0),b=new A.btVector3(0,0,0)
      for(let n=0;n<terrain.length;n+=9){
        a.setValue(terrain[n],terrain[n+1],terrain[n+2])
        b.setValue(terrain[n+3],terrain[n+4],terrain[n+5])
        v.setValue(terrain[n+6],terrain[n+7],terrain[n+8])
        mesh.addTriangle(a,b,v,false)
      }
      A.destroy(a);A.destroy(b)
      const surface=new A.btBvhTriangleMeshShape(mesh,true,true)
      surface.setMargin(.012)
      transform.setIdentity()
      shape.addChildShape(transform,surface)
      children.push(surface,mesh)
    }
    v.setValue(pos.x, pos.y, pos.z);
    transform.setOrigin(v);
    const q = handle.rot;
    rotation.setValue(q.x, q.y, q.z, q.w);
    transform.setRotation(rotation);
    const motion = new A.btDefaultMotionState(transform);
    v.setValue(0, 0, 0);
    if (mass > 0) shape.calculateLocalInertia(mass, v);
    const info = new A.btRigidBodyConstructionInfo(mass, motion, shape, v);
    let sweep
    if(facade||tower?.fragment){
      const points=tower?.hull??[]
      if(!tower)for(const {offset,size} of boxes){
        for(const x of [-.5,.5])for(const y of [-.5,.5])for(const z of [-.5,.5])
          points.push(new Vector3(x,y,z).multiply(size).add(offset))
      }
      const inv=new Vector3()
      readVector(inv,v)
      inv.set(inv.x?1/inv.x:0,inv.y?1/inv.y:0,inv.z?1/inv.z:0)
      sweep={points,inv,previous:pos.clone(),attitude:rot.clone(),fresh:true}
    }
    const body = new A.btRigidBody(info);
    A.destroy(info);
    body.setFriction(.83);
    body.setRestitution(.055);
    body.setUserIndex(++id);
    if (mass > 0) {
      body.setDamping(.025, .12);
      v.setValue(velocity.x, velocity.y, velocity.z);
      body.setLinearVelocity(v);
      v.setValue(spin.x, spin.y, spin.z);
      body.setAngularVelocity(v);
    }
    if(articulated){
      // Ignore self contacts, keep ground, debris and static building collisions.
      world.addRigidBody(body,8,-9)
      v.setValue(0,-58,0)
      body.setGravity(v)
      body.setDamping(.055,.52)
      handle.articulated=true
      handle.mass=mass
    }else if(tower?.support){
      // These static load paths only collide with falling tower sections
      // and their fragments. They do not change navigation or drill rays.
      world.addRigidBody(body,2,4|0x3ff0|0x4000)
      handle.supportBuilding=tower.support
    }else if(facade){
      world.addRigidBody(body,0x4000,1|2)
      body.setDamping(.17,.54)
      body.setRestitution(.02)
    }else if(tower){
      // Adjacent storeys already share a connection. Suppress contact among
      // overlapping sibling hulls produced by partitioning that same body.
      const family=tower.fragment?16<<tower.band:4
      handle.towerMass=mass
      handle.towerBand=tower.band
      world.addRigidBody(body,family,~family)
      body.setRestitution(0)
      body.setDamping(tower.fragment?.21:.024,tower.fragment?.57:.03)
      if(tower.fragment)body.setRollingFriction(.15)
    }else world.addRigidBody(body);
    handles.set(id, handle);
    records.set(handle, { id, body, motion, shape, children, mass, facade, sweep });
    return handle;
  }

  // World-space support at the uncut side of the failing section.
  function pin(handle,point,axis){
    const record=records.get(handle)
    // A pair of distinct seats along a seam leaves only twist about that
    // line free. A tower joint without a specified axis stays spherical.
    record.pins=[]
    for(const side of (axis?[-1,1]:[0])){
      const local=point.clone().sub(handle.pos)
      if(axis)local.addScaledVector(axis,side)
      local.applyQuaternion(handle.rot.clone().invert())
      v.setValue(local.x,local.y,local.z)
      const joint=new A.btPoint2PointConstraint(record.body,v)
      world.addConstraint(joint,true)
      record.pins.push(joint)
    }
  }
  function unpin(handle){
    const record=records.get(handle)
    if(!record?.pins)return
    for(const joint of record.pins){
      world.removeConstraint(joint)
      A.destroy(joint)
    }
    record.pins=null
    record.body.activate(true)
  }

  // Keep the road skin out of the working volume. Each rock block owns a
  // separate static BVH, built from exactly the render position buffer.
  let ground,outerFoundation
  const blocks=new Map()
  const shafts=scene && shaftsFor(scene)
  function buildLandscape(){
    const data=new Float32Array(landscapes.reduce((n,t)=>n+t.tri.length*3,0))
    let at=0
    const vertex=new Vector3()
    for(const tile of landscapes)for(const index of tile.tri){
      tile.vertex(index,vertex).toArray(data,at)
      at+=3
    }
    const surface=add({pos:new Vector3(),mass:0,terrain:data})
    surface.ground=true
    return surface
  }
  function buildSurface(){
    const boxes=[],terrain=[]
    function slab(x,z,X,Z){
      const a=surfaceAt(x,z),b=surfaceAt(x,Z),c=surfaceAt(X,Z),d=surfaceAt(X,z)
      if(a===b&&b===c&&c===d)boxes.push({
        offset:new Vector3((x+X)/2,a-intactDepth/2,(z+Z)/2),size:new Vector3(X-x,intactDepth,Z-z)})
      else terrain.push(x,a,z,x,b,Z,X,d,z, X,d,z,x,b,Z,X,c,Z)
    }
    // Only the editable section is rebuilt after a cut. Both surfaces
    // collide equally with mechs, structural debris and detached armor.
    const X=xs,Z=zs
    for(let i=1;i<X.length;i++)for(let j=1;j<Z.length;j++){
      if(shafts)shafts.rectangles(X[i-1],Z[j-1],X[i],Z[j],slab)
      else slab(X[i-1],Z[j-1],X[i],Z[j])
    }
    if(shafts)for(const box of shafts.bases)boxes.push({offset:box.getCenter(new Vector3()),size:box.getSize(new Vector3())})
    const surface=add({pos:new Vector3(),mass:0,boxes,terrain})
    surface.ground=true
    return surface
  }
  let pads=[]
  function rebuildGround(road){
    if(road&&!road.length)return
    if(road&&!resetting)for(let i=0;i<road.length;i+=4){
      const x=road[i],z=road[i+1],X=road[i+2],Z=road[i+3]
      const a=surfaceAt(x,z),b=surfaceAt(x,Z),c=surfaceAt(X,Z),d=surfaceAt(X,z)
      region(x,Math.min(a,b,c,d)-intactDepth,z,X,Math.max(a,b,c,d),Z)
      for(const set of [pads,shafts.bases])for(const {min,max} of set)
        if(min.x<X&&max.x>x&&min.z<Z&&max.z>z)region(x,min.y,z,X,max.y,Z)
    }
    pads=shafts?.bases.slice()??[]
    const old=ground
    ground=buildSurface()
    if(old)remove(old)
  }
  // Discard matching triangles at both ends of each vertical column.
  // An edit far below a sealed road must not disturb the roof or the
  // upper street. A normal-only rebuild needs no new Bullet BVH at all.
  function changedColumn(a,b,c){
    let [i,end]=a?.ranges.get(c)??[0,0]
    let [j,last]=b?.ranges.get(c)??[0,0]
    const A=a?.triangles,B=b?.triangles
    while(i<end&&j<last&&A[i]===B[j]){i++;j++}
    if(i===end&&j===last)return false
    i-=i%9;j-=j%9
    while(end>i&&last>j&&A[end-1]===B[last-1]){end--;last--}
    function mark(data,start,stop){
      if(start===stop)return
      const limit=Math.ceil(stop/9)*9
      let x=Infinity,y=Infinity,z=Infinity,X=-Infinity,Y=-Infinity,Z=-Infinity
      for(let k=start;k<limit;k+=3){
        x=Math.min(x,data[k]);X=Math.max(X,data[k])
        y=Math.min(y,data[k+1]);Y=Math.max(Y,data[k+1])
        z=Math.min(z,data[k+2]);Z=Math.max(Z,data[k+2])
      }
      region(x,y,z,X,Y,Z)
    }
    mark(A,i,end);mark(B,j,last)
    return true
  }
  outerFoundation=buildLandscape()
  rebuildGround()
  shafts?.onChange(rebuildGround)
  shafts?.onVolume(changes=>{
    for(const [key,terrain] of changes){
      const old=blocks.get(key),before=old?.chunk,after=shafts.chunks.get(key)
      if(!resetting){
        let edited=false
        if(before)for(const c of before.ranges.keys())edited=changedColumn(before,after,c)||edited
        if(after)for(const c of after.ranges.keys())
          if(!before?.ranges.has(c))edited=changedColumn(null,after,c)||edited
        if(!edited){
          if(old)old.chunk=after
          continue
        }
      }
      if(old){remove(old.handle);blocks.delete(key)}
      if(!terrain.length)continue
      const h=add({pos:new Vector3(),mass:0,boxes:[],terrain})
      h.ground=true
      blocks.set(key,{handle:h,chunk:after})
    }
  })

  // A lost window frame or a change in bearing load need not change
  // any collision box. Compare world-space boxes, independent of the
  // order of surviving members. Preserve duplicate boxes as a multiset.
  function compareBox(a,b){
    return a.x-b.x||a.z-b.z||a.y-b.y||a.w-b.w||a.d-b.d||a.h-b.h
  }
  function markBox({x,y,z,w,h,d}){
    region(x-w*.5,y-h*.5,z-d*.5,x+w*.5,y+h*.5,z+d*.5)
  }
  function replaceFixed(old,pos,boxes,building){
    const before=records.get(old)?.fixed
    const after=boxes.map(({size:s,offset:o})=>({
      x:pos.x+o.x,y:pos.y+o.y,z:pos.z+o.z,w:s.x,h:s.y,d:s.z
    })).sort(compareBox)
    if(before){
      let changed=false,i=0,j=0
      while(i<before.length||j<after.length){
        const order=i===before.length?1:j===after.length?-1:compareBox(before[i],after[j])
        if(!order){i++;j++;continue}
        markBox(order<0?before[i++]:after[j++])
        changed=true
      }
      if(!changed)return old
      retire(old,true)
    }else if(old)remove(old)
    if(!boxes.length)return null
    const next=add({pos,boxes,mass:0})
    next.building=building
    records.get(next).fixed=after
    return next
  }

  function remove(handle){retire(handle,false)}
  function retire(handle,changesMarked) {
    const record = records.get(handle);
    if (!record || handle === ground || handle === outerFoundation) return;
    unpin(handle)
    const { id, body, motion, shape, children } = record;
    // Ground bodies often contain the entire district: their changed
    // columns, registered above, are the only affected area. For other
    // removals include the full compound/hull at its actual physics pose.
    if(!resetting&&!changesMarked&&!handle.ground&&!handle.articulated){
      body.getAabb(aabbMin,aabbMax)
      region(aabbMin.x(),aabbMin.y(),aabbMin.z(),aabbMax.x(),aabbMax.y(),aabbMax.z())
    }
    for(const [joint,pair] of joints)if(pair.includes(handle))unlink(joint)
    world.removeRigidBody(body);
    handle.removed=true;
    records.delete(handle);
    handles.delete(id);
    A.destroy(body);
    A.destroy(motion);
    A.destroy(shape);
    for (const child of children) A.destroy(child);
  }

  function reset() {
    resetting=true
    try{
      for (const handle of records.keys()) remove(handle)
      shafts?.clear()
    }finally{
      resetting=false;regions.length=0;seeds.clear();elapsed=advanced=0
    }
  }

  const impactVelocity=new Vector3(),arm=new Vector3(),otherVelocity=new Vector3()
  function contacts(events) {
    for (let i = 0, count=dispatcher.getNumManifolds(); i < count; i++) {
      const manifold = dispatcher.getManifoldByIndexInternal(i);
      const points=manifold.getNumContacts()
      if(!points)continue
      const bodyA = manifold.getBody0(), bodyB = manifold.getBody1();
      if (!bodyA.isActive() && !bodyB.isActive()) continue;
      const ia = bodyA.getUserIndex(), ib = bodyB.getUserIndex();
      // Several box pairs can strike at once. Sum their contact impulses at
      // the impulse-weighted centroid, retaining a single event per body pair.
      let hit,first
      for (let j = 0; j < points; j++) {
        const contact = manifold.getContactPoint(j);
        const impulse = contact.getAppliedImpulse();
        if (impulse <= 0 || contact.getDistance() > .01) continue;
        if (!hit) {
          first=handles.get(ia)
          const key = Math.min(ia, ib) + '/' + Math.max(ia, ib)
          hit=events.get(key)
          if(!hit){
            hit = { a:first, b:handles.get(ib), point:new Vector3(), normal:new Vector3(), impulse:0, closing:0 }
            events.set(key, hit)
          }
        }
        const tower=hit.a?.storey!==undefined||hit.b?.storey!==undefined
        const street=hit.a?.sections||hit.b?.sections
        const p=tower&&(first?.ground||first?.supportBuilding)?contact.getPositionWorldOnA():contact.getPositionWorldOnB()
        const px=p.x(),py=p.y(),pz=p.z()
        // Bullet's normal points from B to A. Some compound manifolds swap
        // the pair order, so orient every contribution towards the same body.
        if (hit.a?.articulated || hit.b?.articulated || tower || street) {
          const n = contact.get_m_normalWorldOnB();
          const nx=n.x(),ny=n.y(),nz=n.z()
          if(tower){
            const falling=hit.a?.storey!==undefined?hit.a:hit.b
            const other=falling===hit.a?hit.b:hit.a
            const initial=falling.incoming
            arm.set(px,py,pz)
            arm.sub(initial.pos)
            impactVelocity.crossVectors(initial.spin,arm).add(initial.velocity).sub(other.velocity)
            const speed=impactVelocity.x*nx+impactVelocity.y*ny+impactVelocity.z*nz
            hit.closing=Math.max(hit.closing,first===falling?-speed:speed)
          }
          if(street){
            // Compare the *two* material points at the contact, including
            // rotation. Rigid neighbours travelling together do not crush.
            const a=hit.a.incoming??hit.a,b=hit.b.incoming??hit.b
            arm.set(px,py,pz)
            impactVelocity.crossVectors(a.spin,arm.sub(a.pos)).add(a.velocity)
            arm.set(px,py,pz)
            otherVelocity.crossVectors(b.spin,arm.sub(b.pos)).add(b.velocity)
            impactVelocity.sub(otherVelocity)
            const speed=impactVelocity.x*nx+impactVelocity.y*ny+impactVelocity.z*nz
            const closing=Math.max(0,first===hit.a?-speed:speed)
            hit.closing=Math.max(hit.closing,closing)
            if(hit.a.building?.parcel||hit.b.building?.parcel){
              // The impulse centroid may lie in the hole between two
              // columns. Preserve each actual seat for bearing failure.
              const seats=hit.seats??=[]
              seats.push({point:new Vector3(px,py,pz),impulse,closing})
            }
          }
          const weight = hit.a === first ? impulse : -impulse;
          hit.normal.x += nx * weight;
          hit.normal.y += ny * weight;
          hit.normal.z += nz * weight;
        }
        hit.point.x += px * impulse;
        hit.point.y += py * impulse;
        hit.point.z += pz * impulse;
        hit.impulse += impulse;
      }
    }
  }

  // Bullet's convex CCD does not sweep the child hulls of compound bodies.
  // Test their support vertices across each substep. A crossing is valid
  // only from above. In excavated columns the receiving height is the
  // actual upward-facing voxel triangle below the previous support point.
  const current=new Vector3(),candidate=new Vector3(),prior=new Vector3(),lever=new Vector3()
  const twist=new Vector3(),speed=new Vector3(),localAxis=new Vector3(),inverse=new Quaternion()
  const armA=new A.btVector3(0,0,0)
  function sweepRoad({body,sweep:s,mass}){
    if(!s||!body.isActive())return
    const pose=body.getWorldTransform(),q=pose.getRotation()
    attitude.set(q.x(),q.y(),q.z(),q.w())
    readVector(current,pose.getOrigin())
    let low=-.06
    for(const p of s.points){
      candidate.copy(p).applyQuaternion(attitude).add(current)
      if(candidate.y>=low)continue
      prior.copy(p).applyQuaternion(s.attitude).add(s.previous)
      const from=s.fresh?s.previous.y:prior.y
      const floor=shafts?shafts.floorAt(candidate.x,candidate.z,from+.061):0
      if(from<floor-.061||candidate.y-floor>=low)continue
      if(floor===surfaceAt(candidate.x,candidate.z)&&prior.y>floor){
        prior.lerp(candidate,(prior.y-floor)/(prior.y-candidate.y))
        if(shafts?.contains(prior.x,prior.z))continue
      }
      low=candidate.y-floor
      lever.subVectors(candidate,current)
    }
    if(low<-.06){
      current.y-=low
      v.setValue(current.x,current.y,current.z)
      pose.setOrigin(v)
      body.setWorldTransform(pose)
      // A single inelastic contact impulse at the actual crossed point,
      // with angular inertia in the local principal frame. Preserve sliding.
      readVector(speed,body.getLinearVelocity())
      readVector(twist,body.getAngularVelocity())
      const closing=-(speed.y+twist.z*lever.x-twist.x*lever.z)
      if(closing>0){
        localAxis.set(-lever.z,0,lever.x).applyQuaternion(inverse.copy(attitude).invert())
        const angularMass=localAxis.multiply(localAxis).dot(s.inv)
        v.setValue(0,closing/(1/mass+angularMass),0)
        armA.setValue(lever.x,lever.y,lever.z)
        body.applyImpulse(v,armA)
      }
    }
    s.previous.copy(current);s.attitude.copy(attitude);s.fresh=false
  }

  const attitude=new Quaternion(),angular=new Vector3()
  function step(dt) {
    advanced=0
    elapsed += Math.max(0, Math.min(dt, .2));
    const events = new Map();
    const stepped = elapsed + 1e-10 >= tick;
    if(stepped)wakeAffected()
    if (stepped) for (const h of records.keys()) if (h.articulated) {
      if (records.get(h).body.isActive()) h.support = null;
      h.preSpeed = h.velocity.length();
    }
    // Sample after every Bullet tick so even an impact followed by separation
    // inside one render frame remains observable to the structural solver.
    while (elapsed + 1e-10 >= tick) {
      for(const [handle,record] of records)if(handle.storey!==undefined||handle.sections){
        // Use the pose immediately before each solver tick. A frame can
        // contain several contacts with different speeds and normals.
        const sample=handle.incoming??={pos:new Vector3(),velocity:new Vector3(),spin:new Vector3()}
        readVector(sample.pos,record.body.getWorldTransform().getOrigin())
        readVector(sample.velocity,record.body.getLinearVelocity())
        readVector(sample.spin,record.body.getAngularVelocity())
      }else if(handle.stabilize){
        const body=record.body
        const q=body.getWorldTransform().getRotation()
        attitude.set(q.x(),q.y(),q.z(),q.w())
        readVector(angular,body.getAngularVelocity())
        handle.stabilize(attitude,angular,tick)
        v.setValue(angular.x,angular.y,angular.z)
        body.setAngularVelocity(v)
      }
      world.stepSimulation(tick, 0);
      contacts(events);
      for(const record of records.values())if(record.sweep)sweepRoad(record)
      elapsed -= tick;
      advanced += tick;
    }
    for (const [handle, record] of records) {
      if (!record.mass) continue;
      const body = record.body;
      if(handle.sections)handle.sleeping=!body.isActive()
      const pose = body.getWorldTransform();
      readVector(handle.pos, pose.getOrigin());
      const q = pose.getRotation();
      handle.rot.set(q.x(), q.y(), q.z(), q.w());
      readVector(handle.velocity, body.getLinearVelocity());
      readVector(handle.spin, body.getAngularVelocity());
    }
    const hits = Array.from(events.values());
    for (const hit of hits) {
      hit.point.divideScalar(hit.impulse);
      const {a,b,normal,impulse,point} = hit;
      const link = a?.articulated ? a : b?.articulated ? b : null;
      if (!link) continue;
      const other = link === a ? b : a;
      normal.normalize();
      if (link === b) normal.negate();
      // Wall scrapes and unconnected armour pieces are never floors.
      if (normal.y < .56 || !(other?.ground || other?.building || other?.cells)) continue;
      if (impulse > (link.support?.impulse || 0)) link.support = {impulse,point,other};
    }
    return hits;
  }

  // Re-fire on an already detached assembly. Hand the fresh velocity to
  // both Bullet and any children that split off before the next substep.
  function kick(handle,delta,point){
    const record=records.get(handle)
    if(!record?.mass)return
    const arm=point.clone().sub(handle.pos)
    const span=handle.bounds.getSize(new Vector3()).lengthSq()
    handle.velocity.add(delta)
    handle.spin.addScaledVector(arm.cross(delta),6/Math.max(1,span))
    record.body.activate(true)
    v.setValue(handle.velocity.x,handle.velocity.y,handle.velocity.z)
    record.body.setLinearVelocity(v)
    v.setValue(handle.spin.x,handle.spin.y,handle.spin.z)
    record.body.setAngularVelocity(v)
  }

  return { add, remove, replaceFixed, get advanced(){return advanced}, link, unlink, flex, pin, unpin, step, reset, kick, get jointCount(){return joints.size} };
}
