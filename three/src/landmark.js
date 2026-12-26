import * as T from 'three'
import {shaftsFor} from './shafts.js'
import {surfaceAt} from './plaza-limits.js'
import {origin,structureMeshes,finish} from './pearl.js'
import {pearlAir} from './pearl-air.js'
import {makeBlocks} from './pearl-blocks.js'
import {bearingSweep} from './tower-bearing.js'
import {sections,ring,solidTube,loadPath,rayContact,hitSphere,crushStorey,fractureStorey,supportHull} from './tower-sections.js'

const V=T.Vector3,up=new V(0,1,0),center=origin.clone()
const lampIds=new Set([4,5,9,10,11,13])
const jointIds=new Set([2,15,16,18])
const bandHeight=60
function coordinates(p){return p.toArray().map(x=>Number(x.toFixed(2)))}
const dark=new T.MeshStandardMaterial({color:0x465361,roughness:.56,metalness:.47,flatShading:true,side:T.DoubleSide})
dark.onBeforeCompile=pearlAir

function coating(id,key,power){
  if(id>=19)return finish(key)
  const mat=finish(key).clone()
  // Fine fixtures lose coverage at a distance. Compensate their radiance
  // independently of the reflected spill on cables, structure and glazing.
  const lamp=lampIds.has(id)
  const glow=lamp?1.75:id===12?.23:.37
  const far=lamp?3.75:id===17?1.13:id===8?.90:id===6?.38:id===3||id===12?.18:.53
  const beacon=id===0||id===11
  const mast=id===1
  mat.customProgramCacheKey=()=>'Canton tower '+[glow,far,beacon,mast].join('/')
  mat.onBeforeCompile=shader=>{
    pearlAir(shader)
    shader.uniforms.towerPower=power
    shader.vertexShader='varying vec3 towerLocal;\n'+shader.vertexShader.replace('#include <begin_vertex>',`
      #include <begin_vertex>
      towerLocal=(modelMatrix*vec4(position,1.)).xyz;`)
    shader.fragmentShader='varying vec3 towerLocal; uniform float towerPower;\n'+shader.fragmentShader.replace('#include <emissivemap_fragment>',`
      #include <emissivemap_fragment>
      vec2 q=towerLocal.xz-vec2(${center.x.toFixed(2)},${center.z.toFixed(2)});
      float h=towerLocal.y;
      float phase=h*.019+sin(atan(q.y,q.x))*.96;
      vec3 neon=.5+.49*cos(phase+vec3(0.,2.1,4.2));
      vec3 crown=vec3(.07,.58,1.);
      float farLight=smoothstep(145.,550.,length(vViewPosition));
      vec3 lobby=vec3(.16,.53,.74)*(.45+.55*step(.96,fract(atan(q.y,q.x)*17.)));
      vec3 spectrum=mix(neon*neon,crown,smoothstep(427.,453.,h));
      float flux=mix(${glow.toFixed(3)},${far.toFixed(3)},farLight);
      vec3 spill=mix(lobby*(1.-smoothstep(4.,12.,h)),spectrum,smoothstep(22.,68.,h));
      totalEmissiveRadiance=${beacon?'vec3(3.9,.085,.032)':mast?'mix(crown,vec3(.56,.75,1.),smoothstep(465.,567.,h))*1.45':'spill*flux'};
      totalEmissiveRadiance*=towerPower;`)
  }
  return mat
}

function registerDependencies(byId){
  const columns=byId.get(17).parts,hoops=byId.get(8).parts
  const column=(i,k)=>k<0||k>=45?null:columns[i*45+k]
  for(const id of [4,5,9,10,2,15,16,18]){
    for(const p of byId.get(id).parts){
      const k=T.MathUtils.clamp(Math.round(p.p.y/10),0,45)
      const isHoop=id===4||id===5
      let best,distance=Infinity
      for(let i=0;i<24;i++){
        const owner=isHoop?hoops[k*24+i]:column(i,Math.min(k,44))
        const d=owner.p.distanceToSquared(p.p)
        if(d<distance){best=owner;distance=d}
      }
      p.supports=jointIds.has(id)?[column(best.cell,k-1),column(best.cell,k)].filter(Boolean):[best]
      for(const owner of p.supports)(owner.attachments??=[]).push(p)
    }
  }
}

function combine(list,origin,streams){
  const batches=new Map()
  for(const piece of list){
    const {surface,first,n,offset,count}=piece
    const mat=lampIds.has(piece.id)?dark:surface.cold
    if(!batches.has(mat))batches.set(mat,{v:[],i:[],members:[]})
    const {v,i,members}=batches.get(mat),base=v.length/3
    if(streams)members.push([piece,v.length])
    for(let j=first*3;j<(first+n)*3;j+=3)
      v.push(surface.pos[j]-origin.x,surface.pos[j+1]-origin.y,surface.pos[j+2]-origin.z)
    for(let j=offset;j<offset+count;j++)i.push(base+surface.index[j]-first)
  }
  const group=new T.Group()
  for(const [mat,{v,i,members}] of batches){
    const geo=new T.BufferGeometry()
    geo.setAttribute('position',new T.Float32BufferAttribute(v,3))
    for(const [piece,base] of members)streams.set(piece,{array:geo.attributes.position.array,base})
    geo.setIndex(i)
    const m=new T.Mesh(geo,mat)
    m.castShadow=m.receiveShadow=true
    group.add(m)
  }
  return group
}

// Interpolate adjoining rigid poses over a single structural span. Each side
// uses the same rest height, including braces that cross the band boundary.
function steelSkin(mesh,pivot,base){
  const streams=mesh.children.map(m=>{
    const data=m.geometry.attributes.position
    data.setUsage(T.DynamicDrawUsage)
    const rest=data.array.slice(),weights=new Float32Array(data.count)
    for(let i=0;i<data.count;i++){
      const t=(rest[i*3+1]+pivot.y-base)/bandHeight-.5
      weights[i]=Math.sign(t)*T.MathUtils.smoothstep(Math.abs(t),0,1)
    }
    return {data,rest,weights}
  })
  const inverse=new T.Matrix4(),left=new T.Matrix4(),right=new T.Matrix4()
  const delta=new V()
  let deformed=false
  return (body,lower,upper)=>{
    if(!upper&&!lower&&!deformed)return 0
    inverse.makeRotationFromQuaternion(body.rot).setPosition(body.pos).invert()
    function relative(peer,mat){
      if(!peer)return null
      delta.copy(pivot).sub(peer.pivot).applyQuaternion(peer.body.rot).add(peer.body.pos)
      mat.makeRotationFromQuaternion(peer.body.rot).setPosition(delta).premultiply(inverse)
      const e=mat.elements
      e[0]--;e[5]--;e[10]--
      return e
    }
    const low=relative(lower,left),high=relative(upper,right)
    deformed=!!(low||high)
    let peak=0
    for(const {data,rest,weights} of streams){
      const out=data.array
      for(let i=0,j=0;i<weights.length;i++,j+=3){
        const w=weights[i],e=w<0?low:high
        const x=rest[j],y=rest[j+1],z=rest[j+2]
        if(!e){out[j]=x;out[j+1]=y;out[j+2]=z;continue}
        const s=Math.abs(w)
        const dx=s*(x*e[0]+y*e[4]+z*e[8]+e[12])
        const dy=s*(x*e[1]+y*e[5]+z*e[9]+e[13])
        const dz=s*(x*e[2]+y*e[6]+z*e[10]+e[14])
        out[j]=x+dx;out[j+1]=y+dy;out[j+2]=z+dz
        peak=Math.max(peak,dx*dx+dy*dy+dz*dz)
      }
      data.needsUpdate=true
    }
    return Math.sqrt(peak)
  }
}

export function makeLandmark(parent,physics,fx){
  const root=new T.Group(),falling=[],batches=[],field=shaftsFor(parent)
  root.name='广州塔 · Tower135 与可破坏平台'
  parent.add(root)
  const surfaces=new Map(),lost=new Uint32Array(24)
  const stats={lost:0,columns:0,stress:0,hinge:0,released:0,split:0,fragments:0,swept:0,sweepFaces:0}
  const power={value:1},storeys=new Map(),connections=new Map()
  const blocks=makeBlocks(parent,physics,fx,(type,event)=>report(type,{...event,seconds:+age.toFixed(3)}))
  let support=null,sweep=null,nextDust=0
  let crown=null,drop=0,firstRoof=null
  let age=0,nextSample=0,heading
  let nextSkin=0,bow=0,load=0
  function bendSteel(){
    if(!storeys.size){bow=load=0;return}
    load=0
    for(const [k,joint] of connections){
      const body=storeys.get(k).body
      direction.copy(up).applyQuaternion(body.rot)
      // The transverse component of weight and the remaining length above
      // this connection determine how far the joint yields under gravity.
      const lateral=Math.hypot(direction.x,direction.z)*Math.sqrt(1-k/stats.released)
      load=Math.max(load,lateral)
      physics.flex(joint,(.21+.36*lateral)*Math.PI/180)
    }
    if(age<nextSkin)return
    nextSkin=age+1/40
    bow=0
    for(const [k,g] of storeys)bow=Math.max(bow,g.skin(g.body,
      connections.has(k)&&storeys.get(k-1),connections.has(k+1)&&storeys.get(k+1)))
  }
  const direction=new V(),sample=new V()
  function tilt(body){
    direction.copy(up).applyQuaternion(body.rot)
    return +(180/Math.PI*Math.atan2(direction.dot(heading),direction.y)).toFixed(2)
  }
  function recordMotion(){
    let top=-Infinity,minY=Infinity,minClearance=Infinity,minCOM=Infinity,peakRise=-Infinity,maxSpeed=0,lean=null,flex=0,fastest
    for(const {body,hull} of falling)if(hull){
      for(const p of hull){
        const y=sample.copy(p).applyQuaternion(body.rot).y+body.pos.y
        top=Math.max(top,y);minY=Math.min(minY,y)
        minClearance=Math.min(minClearance,y-surfaceAt(sample.x+body.pos.x,sample.z+body.pos.z))
      }
      minCOM=Math.min(minCOM,body.pos.y)
      peakRise=Math.max(peakRise,body.velocity.y)
      if(body.velocity.length()>maxSpeed){
        maxSpeed=body.velocity.length()
        fastest={group:body.towerBand??'bearing',at:coordinates(body.pos),velocity:coordinates(body.velocity)}
      }
      if(body.storey!==undefined){
        lean=tilt(body)
        const lower=storeys.get(body.storey-1)
        if(lower&&connections.has(body.storey))flex=Math.max(flex,body.rot.angleTo(lower.body.rot)*180/Math.PI)
      }
    }
    report('motion',{seconds:+age.toFixed(3),tilt:lean,top:+top.toFixed(2),flex:+flex.toFixed(2),pinned:!!support,drop:+drop.toFixed(4),
      bow:+bow.toFixed(3),load:+load.toFixed(3),speed:+maxSpeed.toFixed(2),rise:+peakRise.toFixed(2),
      minY:+minY.toFixed(3),minClearance:+minClearance.toFixed(3),minCOM:+minCOM.toFixed(3),fastest})
  }
  function report(event,details={}){
    console.info('Canton tower event '+JSON.stringify({event,...stats,joints:connections.size,...details}))
  }
  let changed=false
  for(const row of structureMeshes){
    const s=sections(row),id=s.id,mat=row.groups[0][0]
    s.cold=finish(mat)
    if(id<19){
      s.cold=s.cold.clone()
      s.cold.emissiveIntensity=0
      s.cold.roughness=Math.max(.54,s.cold.roughness)
      s.cold.onBeforeCompile=pearlAir
    }
    const mesh=new T.Mesh(s.g,coating(id,mat,power))
    mesh.name=row.name
    mesh.castShadow=mesh.receiveShadow=true
    root.add(mesh)
    surfaces.set(id,s)
    const bands=new Map()
    for(const piece of s.parts){
      piece.surface=s
      const key=[Math.floor(piece.p.x/40),Math.floor(piece.p.z/40),Math.floor(piece.p.y/30)].join('/')
      if(!bands.has(key))bands.set(key,{bounds:new T.Box3(),parts:[]})
      const band=bands.get(key)
      band.bounds.union(piece.bounds)
      band.parts.push(piece)
    }
    batches.push(...bands.values())
  }
  registerDependencies(surfaces)

  function trace(ray,max=200){
    const hits=[]
    for(const batch of batches){
      if(batch.bounds.distanceToPoint(ray.origin)>max||!ray.intersectsBox(batch.bounds))continue
      for(const p of batch.parts){
        if(p.dead||!ray.intersectsBox(p.bounds))continue
        const h=rayContact(p,ray,max)
        if(h)hits.push(h)
      }
    }
    return hits.sort((a,b)=>a.distance-b.distance)
  }
  function hide(p){
    if(p.dead)return
    p.dead=true
    stats.lost++
    const index=p.surface.g.index
    index.array.fill(0,p.offset,p.offset+p.count)
    index.needsUpdate=true
  }
  function loose(mesh,params,lifetime){
    const body=physics.add(params)
    mesh.position.copy(body.pos);mesh.quaternion.copy(body.rot)
    parent.add(mesh)
    falling.push({body,mesh,age:0,lifetime,hull:params.tower?.hull})
    return body
  }
  function clearPart(i){
    const {mesh,body}=falling[i]
    parent.remove(mesh);physics.remove(body)
    mesh.traverse(o=>{if(o.isMesh)o.geometry.dispose()})
    falling.splice(i,1)
  }
  function splitRod(a,contact){
    const n=a.n/2
    const start=ring(a.surface.pos,a.first,n),end=ring(a.surface.pos,a.first+n,n)
    const mid=points=>points.reduce((p,q)=>p.add(q),new V()).multiplyScalar(1/points.length)
    const dir=mid(end).sub(mid(start)),radius=start[0].distanceTo(mid(start))
    const rot=new T.Quaternion().setFromUnitVectors(up,dir.clone().normalize())
    const inv=rot.clone().invert()
    let lower=start
    for(let i=1;i<=6;i++){
      const upper=i===6?end:start.map((v,k)=>v.clone().lerp(end[k],(i+.19*Math.cos(2*Math.PI*k/n+i))/6))
      const p=mid(upper).lerp(mid(lower),.5)
      const local=v=>v.clone().sub(p).applyQuaternion(inv)
      const {xyz,tri}=solidTube(lower.map(local),upper.map(local))
      const geo=new T.BufferGeometry()
      geo.setAttribute('position',new T.Float32BufferAttribute(xyz,3))
      geo.setIndex(tri)
      const m=new T.Mesh(geo,a.surface.cold)
      m.castShadow=true
      const velocity=p.clone().sub(contact).normalize().multiplyScalar(4.4)
      velocity.y+=1.65
      loose(m,{pos:p,rot,mass:a.id===17?3.5:.7,
        boxes:[{offset:new V(),size:new V(radius*1.74,dir.length()*.146,radius*1.74)}],
        velocity,spin:new V(Math.sin(i),.43,Math.cos(i)).multiplyScalar(1.65)},11)
      lower=upper
    }
  }
  function sever(a,p){
    if(a.dead)return
    hide(a)
    if(a.id===17){
      lost[Math.floor(a.level/2)]|=1<<a.cell
      stats.columns++;changed=true
    }
    for(const child of a.attachments||[])if(child.supports.every(owner=>owner.dead))hide(child)
    if(a.id>=110&&a.id<=112)return
    if(lampIds.has(a.id)||jointIds.has(a.id))return
    if([6,8,17].includes(a.id)){
      if(falling.length<=144-6)splitRod(a,p)
      return
    }
    if(falling.length>=144)return
    const m=combine([a],a.p)
    loose(m,{pos:a.p,mass:4,
      boxes:[{offset:new V(),size:a.size.clone().multiplyScalar(.78).max(new V(.09,.09,.09))}],
      velocity:a.p.clone().sub(p).normalize().multiplyScalar(2.4),
      spin:new V(Math.sin(a.cell)*.37,.11,.53*Math.cos(a.cell))},9)
  }
  function settle(){
    if(!changed||stats.released)return
    changed=false
    const {stress,hinge,axis}=loadPath(lost,surfaces.get(17).parts)
    stats.stress=stress;stats.hinge=hinge
    report('support',{masks:[...lost],axis:coordinates(axis)})
    if(stress<1)return
    const bands=new Map()
    for(const s of surfaces.values())if(s.id<19)for(const a of s.parts){
      if(a.dead||a.p.y<hinge)continue
      hide(a)
      const k=Math.floor((a.p.y-hinge)/bandHeight)
      if(!bands.has(k))bands.set(k,[])
      bands.get(k).push(a)
    }
    power.value=.055
    // One convex body per real building volume. Retire them on reset with
    // their supported debris. Coordinates in the shared file are UE cm.
    blocks.start()
    heading=axis
    const bend=.22*Math.PI/180
    // A single velocity field about the remaining load-bearing side prevents
    // adjoining bays from wrenching each other apart at the instant of failure.
    const spin=new V().crossVectors(up,axis).multiplyScalar(.052)
    const pin=center.clone().setY(hinge).addScaledVector(axis,-12)
    for(const [k,list] of [...bands].sort(([a],[b])=>a-b)){
      const bounds=list.reduce((b,p)=>b.union(p.bounds),new T.Box3())
      const p=bounds.getCenter(new V())
      const streams=new Map(),m=combine(list,p,streams)
      m.name='Tower135 · '+k
      const mass=Math.max(1250,list.length*3)
      const body=loose(m,{pos:p,mass,
        tower:{band:k,hull:supportHull(list,p)},
        velocity:new V().crossVectors(spin,p.clone().sub(pin)),spin},Infinity)
      if(k===0){
        physics.pin(body,pin)
        support=body
      }
      const previous=storeys.get(k-1)
      if(previous)connections.set(k,physics.link(previous.body,body,new V(center.x,hinge+k*bandHeight,center.z),[-bend,-bend,-bend],[bend,bend,bend]))
      body.storey=k
      storeys.set(k,{body,mass,list,pivot:p,bounds,streams,skin:steelSkin(m,p,hinge+k*bandHeight)})
      crown=storeys.get(k)
      stats.released++
    }
    sweep=bearingSweep(storeys.get(0),surfaces,hinge)
    report('release',{axis:coordinates(axis),pin:coordinates(pin)})
    fx.cue('tower_break',pin)
  }
  function shearBearing(){
    if(!sweep)return
    const base=storeys.get(0)
    if(!base){sweep=null;return}
    const hits=sweep(age)
    if(!hits?.size)return
    const groups=new Map(),contact=new V()
    let total=0,kept=0
    for(const member of hits){
      hide(member)
      for(const child of member.attachments||[]){
        if(!child.dead&&child.supports.every(owner=>owner.dead))hits.add(child)
      }
      const p=member.p
      const k=(Math.floor((p.x-center.x)/22)*128+Math.floor((p.z-center.z)/22))*128+Math.floor(p.y/21)
      if(!groups.has(k))groups.set(k,{members:[],bounds:new T.Box3()})
      const g=groups.get(k)
      g.members.push(member);g.bounds.union(member.bounds)
      contact.add(p)
      total+=member.count/3
    }
    contact.multiplyScalar(1/hits.size)
    for(const {members,bounds} of groups.values()){
      const p=bounds.getCenter(new V()),m=combine(members,p)
      m.name='Tower135 footing'
      for(const child of m.children)kept+=child.geometry.index.count/3
      const velocity=new V().crossVectors(base.body.spin,p.clone().sub(base.body.pos))
        .add(base.body.velocity).multiplyScalar(.36)
      loose(m,{pos:p,mass:members.length*1.7,velocity,spin:base.body.spin.clone().multiplyScalar(1.85),
        tower:{hull:supportHull(members,p)},facade:true},Infinity)
    }
    if(kept!==total)throw Error('承压塔脚构件表面缺失')
    if(age>=nextDust){
      nextDust=age+.31
      fx.cue('debris',contact)
      fx.dust(contact,Math.min(4.5,1.5+.16*hits.size))
    }
    stats.swept+=hits.size;stats.sweepFaces+=kept
    report('bearing',{seconds:+age.toFixed(3),at:coordinates(contact),pieces:groups.size,count:hits.size,faces:kept,total})
  }
  function impactStoreys(contacts){
    if(!storeys.size)return
    for(const {a,b,point,impulse,normal,closing} of contacts){
      const body=a?.storey!==undefined?a:b
      const k=body?.storey,group=storeys.get(k)
      const other=body===a?b:a
      if(!group||!(other?.ground||other?.building||other?.supportBuilding)||impulse<3.9*group.mass)continue
      const {pos,rot,velocity,spin}=body
      const inverse=rot.clone().invert()
      const local=point.clone().sub(pos).applyQuaternion(inverse).add(group.pivot)
      const outward=normal.clone().normalize().multiplyScalar(body===a?1:-1)
      // A trapped bay can carry a large load at low approach speed. In
      // compression use the measured change in momentum per unit mass and
      // retain the independent pre-solver speed in the diagnostic record.
      const compression=closing<3.9
      const crushSpeed=compression?impulse/group.mass:closing
      const compressed=crushStorey(group,local,outward.clone().applyQuaternion(inverse),crushSpeed)
      const chunks=fractureStorey(compressed,compressed.site)
      if(!chunks.length)continue
      const total=group.list.reduce((n,a)=>n+a.count/3,0)
      const kept=chunks.reduce((n,c)=>n+c.faces,0)
      if(total!==kept)throw Error('广州塔断裂构件表面缺失')
      // A severe ground strike shears the joints into the neighbouring
      // bay as well. The next member is free to continue its own descent
      // instead of acting as a lever that catapults the mast.
      const links=impulse>group.mass*12?[k-1,k,k+1,k+2]:[k,k+1]
      for(const index of links)if(connections.has(index)){
        physics.unlink(connections.get(index))
        connections.delete(index)
      }
      if(support===body)support=null
      clearPart(falling.findIndex(f=>f.body===body))
      storeys.delete(k)
      const tumble=spin.clone().multiplyScalar(.4)
      for(const {members,bounds,faces} of chunks){
        const p=bounds.getCenter(new V())
        const lever=p.clone().sub(group.pivot).applyQuaternion(rot)
        const m=combine(members,p)
        m.name='Tower135 debris · '+k
        // Crushing absorbs rebound, while the remaining tangential velocity
        // and rotation still come from the struck body at this exact point.
        const v=velocity.clone().add(new V().crossVectors(tumble,lever))
        v.addScaledVector(outward,-.89*Math.max(0,v.dot(outward)))
        const part=loose(m,{pos:pos.clone().add(lever),rot,mass:group.mass*faces/total,
          tower:{band:k,fragment:true,hull:supportHull(members,p)},
          velocity:v,spin:tumble},Infinity)
        part.towerDebris=true
      }
      stats.split++;stats.fragments+=chunks.length
      if(!firstRoof&&other.supportBuilding)firstRoof=point.clone()
      report('fracture',{group:k,at:coordinates(point),pieces:chunks.length,faces:kept,total,...compressed.stats,
        seconds:+age.toFixed(3),tilt:tilt(body),compression,closing:+closing.toFixed(2),
        surface:other.ground?'ground':'building',building:other.supportBuilding})
      if(other.ground||other.supportBuilding)fx.towerDust(point,heading,group.bounds.getSize(new V()),impulse/group.mass)
      else fx.dust(point,6)
      fx.cue('tower_land',point)
    }
  }

  function blast(p,r,ram=false){
    let count=0,contact
    const parts={}
    for(const batch of batches){
      if(batch.bounds.distanceToPoint(p)>r)continue
      for(const a of batch.parts){
        if(a.dead||ram&&a.bounds.max.y<1.05||a.bounds.distanceToPoint(p)>r)continue
        const hit=hitSphere(a,p,r)
        if(!hit)continue
        if(!contact)contact=hit
        parts[a.kind]=(parts[a.kind]||0)+1
        sever(a,ram?hit:p)
        count++
      }
    }
    if(count)report('hit',{p:coordinates(p),radius:r,ram,count,parts})
    settle()
    if(count){fx.cutting(contact,ram?7.1:3.8,true,1);fx.cue('clash',contact)}
    return count
  }
  function occupied(area){
    return batches.some(b=>b.bounds.intersectsBox(area)&&b.parts.some(a=>!a.dead&&a.bounds.intersectsBox(area)))
  }
  field.onChange(()=>{
    for(const s of surfaces.values())if(s.id>=54)for(const a of s.parts)
      if(!a.dead&&field.contains(a.p.x,a.p.z))sever(a,a.p)
  })
  function reset(){
    for(const s of surfaces.values()){
      for(const a of s.parts)a.dead=false
      s.g.index.array.set(s.index);s.g.index.needsUpdate=true
    }
    while(falling.length)clearPart(falling.length-1)
    blocks.reset()
    storeys.clear();connections.clear();support=crown=heading=firstRoof=null;drop=0;power.value=1
    age=nextSample=nextSkin=bow=load=nextDust=0;sweep=null
    for(const key in stats)stats[key]=0
    lost.fill(0);changed=false
  }
  function update(dt,contacts=[]){
    settle()
    if(stats.released)age+=dt
    // Observe the actual highest group's descent before it can be divided.
    // Remember the furthest fall even while P is off or the mast rebounds.
    if(crown&&!crown.body.removed){
      const t=1-(crown.body.pos.y-stats.hinge)/(crown.pivot.y-stats.hinge)
      drop=Math.max(drop,T.MathUtils.clamp(t,0,1))
    }
    if(support&&up.clone().applyQuaternion(support.rot).y<Math.SQRT1_2){
      report('yield',{seconds:+age.toFixed(3),tilt:tilt(support)})
      physics.unpin(support)
      support=null
    }
    blocks.contacts(contacts)
    shearBearing()
    impactStoreys(contacts)
    bendSteel()
    blocks.update(dt)
    if(stats.released&&age>=nextSample&&nextSample<=24){
      recordMotion()
      nextSample+=.5
    }
    for(let i=falling.length-1;i>=0;i--){
      const f=falling[i]
      f.age+=dt
      if(f.age>f.lifetime){clearPart(i);continue}
      f.mesh.position.copy(f.body.pos);f.mesh.quaternion.copy(f.body.rot)
    }
  }
  return {root,center,occupied,stats,trace,sever,blast,reset,update,blocks,
    *brokenColumnCenters(){
      if(!stats.columns)return
      for(const part of surfaces.get(17).parts){
        // hide() also retires the intact geometry handed to the rigid-body
        // solver. Only report broken spans still in the static tower.
        if(!part.dead||(stats.released&&part.p.y>=stats.hinge))continue
        if(lost[Math.floor(part.level/2)]&(1<<part.cell))yield part.p
      }
    },
    get movingSections(){return falling.values()},
    get drop(){return drop},get heading(){return heading},get age(){return age},get firstRoof(){return firstRoof}}
}
