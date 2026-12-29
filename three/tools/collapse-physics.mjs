// node tools/collapse-physics.mjs <trace-directory> <new-report.json>
// Paired floor-drop benchmark. Only Bullet stepping and the pose readback
// of the sixteen floors are timed. This does not run the damage model.
import assert from 'node:assert/strict'
import {readFileSync,writeFileSync} from 'node:fs'
import {join} from 'node:path'
import {loadAmmo} from './collapse-trace.mjs'

const [, ,directory,output]=process.argv
assert(directory&&output,'Provide trace directory and new JSON report path')
const {boxes}=JSON.parse(readFileSync(join(directory,'trace.json'),'utf8'))
const hz=90,steps=540,levels=16,mass=100
const floors=Array.from({length:levels},()=>[])
const seen=new Map()
for(const [x,y,z,w,h,d,,id] of boxes){
  const index=seen.get(id)??0
  seen.set(id,index+1)
  if(index>=2)continue // the exporter verifies pillar, slab, then cladding
  const floor=Math.floor(id/16)
  floors[floor].push([x,y-(3.6*floor+1.8),z,w,h,d])
}
assert.equal(seen.size,244)
assert.equal(floors.flat().length,488)
assert(floors.every(f=>f.length>0))
const A=await loadAmmo()

function summary(samples){
  const sorted=[...samples].sort((a,b)=>a-b)
  const n=sorted.length
  const medianMs=(sorted[Math.floor((n-1)*.5)]+sorted[Math.floor(n*.5)])*.5
  return {medianMs,p95Ms:sorted[Math.ceil(n*.95)-1],maxMs:sorted.at(-1)}
}

function run(){
  const owned=[],bodies=[]
  const own=o=>{owned.push(o);return o}
  const config=own(new A.btDefaultCollisionConfiguration())
  const dispatcher=own(new A.btCollisionDispatcher(config))
  const broadphase=own(new A.btDbvtBroadphase())
  const solver=own(new A.btSequentialImpulseConstraintSolver())
  const world=own(new A.btDiscreteDynamicsWorld(dispatcher,broadphase,solver,config))
  const vector=own(new A.btVector3(0,-9.81,0))
  world.setGravity(vector)
  const pose=own(new A.btTransform())
  function at(x,y,z){
    pose.setIdentity()
    vector.setValue(x,y,z)
    pose.setOrigin(vector)
    return pose
  }
  function box(w,h,d){
    vector.setValue(w/2,h/2,d/2)
    const child=own(new A.btBoxShape(vector))
    child.setMargin(0)
    return child
  }
  function add(shape,y,weight){
    const state=own(new A.btDefaultMotionState(at(0,y,0)))
    vector.setValue(0,0,0)
    if(weight)shape.calculateLocalInertia(weight,vector)
    const info=new A.btRigidBodyConstructionInfo(weight,state,shape,vector)
    const body=own(new A.btRigidBody(info))
    A.destroy(info)
    body.setFriction(.6)
    body.setRestitution(0)
    body.setDamping(0,0)
    world.addRigidBody(body)
    bodies.push(body)
    return body
  }
  try{
    add(box(200,1,200),-.5,0)
    const active=floors.map((children,k)=>{
      const shapes=children.map(([x,y,z,w,h,d])=>({x,y,z,shape:box(w,h,d)}))
      const compound=own(new A.btCompoundShape())
      for(const {x,y,z,shape} of shapes)compound.addChildShape(at(x,y,z),shape)
      const body=add(compound,3.6*k+1.8+3+.12*k,mass)
      body.setActivationState(4) // DISABLE_DEACTIVATION
      const sign=k%2*2-1
      vector.setValue(.15*(k%3-1),0,.28*sign)
      body.setLinearVelocity(vector)
      vector.setValue(0,0,.03*sign)
      body.setAngularVelocity(vector)
      return body
    })
    const poses=new Float32Array(levels*7),times=new Float64Array(steps)
    for(let i=0;i<steps;i++){
      const start=performance.now()
      world.stepSimulation(1/hz,0)
      for(let k=0;k<levels;k++){
        const transform=active[k].getWorldTransform()
        const p=transform.getOrigin(),r=transform.getRotation()
        const n=k*7
        poses[n]=p.x();poses[n+1]=p.y();poses[n+2]=p.z()
        poses[n+3]=r.x();poses[n+4]=r.y();poses[n+5]=r.z();poses[n+6]=r.w()
      }
      times[i]=performance.now()-start
      assert(poses.every(Number.isFinite),'Non-finite pose at step '+i)
    }
    const finalHeights=active.map((_,k)=>poses[7*k+1])
    assert(finalHeights[0]<4.8,'Base did not descend')
    assert(active.every(body=>body.isActive()))
    return {...summary(times),finalHeights,finalPoses:[...poses],samplesMs:[...times]}
  }finally{
    for(const body of bodies)world.removeRigidBody(body)
    for(const item of owned.reverse())A.destroy(item)
  }
}

run() // one complete warm-up in a separate world
const runs=Array.from({length:3},run)
const pooled=summary(runs.flatMap(r=>r.samplesMs))
const report={engine:'Ammo.js / Bullet',node:process.version,hz,steps,levels,mass,
  boxesPerFloor:floors.map(f=>f.length),warmups:1,runs,pooled}
writeFileSync(output,JSON.stringify(report),{flag:'wx'})
console.log(JSON.stringify({output,pooled,runs:runs.map(({samplesMs,finalPoses,...stats})=>stats)}))
