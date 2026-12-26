import {traceLandscape} from './pearl-survey.js'
import strata from './surfaces/strata.webp?inline'
import strataNormal from './surfaces/strata-normal.webp?inline'
import * as THREE from 'three';
import {shaftsFor,shaftDepth} from './shafts.js'
import {surfaceAt,xs,zs} from './plaza-limits.js'
import {roadDebris} from './road-debris.js'

const V = THREE.Vector3;
const {sin,cos,PI} = Math;
const hash = (x,z) => THREE.MathUtils.euclideanModulo(Math.sin(x*16.473 + z*73.935) * 42365.382,1);

function stoneTexture(normal=false){
  const map=new THREE.TextureLoader().load(normal?strataNormal:strata)
  map.wrapS=map.wrapT=THREE.RepeatWrapping
  map.anisotropy=4
  return map
}

function rockFaces(root,field) {
  const material=new THREE.MeshStandardMaterial({vertexColors:true,roughness:.92})
  const stoneMap=stoneTexture(),detailMap=stoneTexture(true)
  material.onBeforeCompile=shader=>{
    shader.uniforms.stoneMap={value:stoneMap}
    shader.uniforms.detailMap={value:detailMap}
    shader.vertexShader='varying vec3 cutPosition,cutNormal;\n'+shader.vertexShader.replace(
      '#include <begin_vertex>','#include <begin_vertex>\ncutPosition=position;cutNormal=normal;')
    shader.fragmentShader='varying vec3 cutPosition,cutNormal; uniform sampler2D stoneMap,detailMap;\n'+shader.fragmentShader
      .replace('#include <map_fragment>',`
        vec3 cutN=normalize(cutNormal);
        vec3 wt=pow(abs(cutN),vec3(4.));
        wt/=max(.001,wt.x+wt.y+wt.z);
        vec3 rockUV=cutPosition*vec3(.126,.15,.126);
        rockUV.y+=.041*(sin(.39*cutPosition.x+.156*cutPosition.z)+.49*cos(.65*cutPosition.z-.17*cutPosition.x));
        vec3 stone=texture2D(stoneMap,rockUV.zy).rgb*wt.x+texture2D(stoneMap,rockUV.xz).rgb*wt.y
                  +texture2D(stoneMap,rockUV.xy).rgb*wt.z;
        // Vary the broad soil/bedrock contact with exposed seams.
        // Use the triplanar aggregate itself, including on vertical walls.
        vec3 bed=texture2D(stoneMap,rockUV.xz*.29+rockUV.y*vec2(.24,-.31)).rgb;
        float fracture=smoothstep(.405,.595,.61*bed.g+.39*stone.r);
        float fines=smoothstep(.32,.63,cutN.y)*fracture;
        vec3 grit=mix(vec3(.76,.81,.90),vec3(1.24,1.15,1.),fracture);
        vec3 aggregate=clamp((stone-.5)*1.56+.52,.09,1.);
        diffuseColor.rgb*=aggregate*grit*mix(.84,1.18,fines);`)
      .replace('#include <normal_fragment_maps>',`
        vec2 nx=texture2D(detailMap,rockUV.zy).rg*2.-1.;
        vec2 ny=texture2D(detailMap,rockUV.xz).rg*2.-1.;
        vec2 nz=texture2D(detailMap,rockUV.xy).rg*2.-1.;
        vec3 delta=vec3(0.,nx.y,nx.x)*wt.x+vec3(ny.x,0.,ny.y)*wt.y+vec3(nz,0.)*wt.z;
        vec3 rockNormal=normalize(cutN+.8*(delta-cutN*dot(delta,cutN)));
        normal=transformDirection(rockNormal,viewMatrix);`)
  }
  const meshes=new Map(),tint=new THREE.Color()
  const asphalt=new THREE.Color(0x39393b),soil=new THREE.Color(0x9b775b),rock=new THREE.Color(0x827a71)
  function cutGeometry(xyz,normals,paved,road){
      const g=new THREE.BufferGeometry()
      const colors=new Float32Array(xyz.length),n=xyz.length/3
      g.setAttribute('position',new THREE.BufferAttribute(xyz,3))
      g.setAttribute('normal',new THREE.BufferAttribute(normals,3))
      const mixed=road&&paved.length
      const index=mixed?(n>65535?new Uint32Array(n):new Uint16Array(n)):null
      const uv=mixed?new Float32Array(n*2):null
      let next=0
      for(let j=0;j<n;j++){
        const i=3*j
        const x=xyz[i],y=xyz[i+1],z=xyz[i+2]
        if(mixed){
          if(j===paved[next]){
            index[n-paved.length+next++]=j
            uv[j*2]=.5+(x-road.x)/road.w
            uv[j*2+1]=.5-(z-road.z)/road.d
            colors[i]=colors[i+1]=colors[i+2]=1
            continue
          }
          index[j-next]=j
        }
        const vein=sin(.39*x+.156*z)+.49*cos(.65*z-.17*x)
        const depth=surfaceAt(x,z)-y
        const band=sin(y*1.84+vein)
        const bed=-depth+1.44*vein
        const luma=.89+.074*band+.1*THREE.MathUtils.smoothstep(band,.65,.98)
        tint.copy(rock).lerp(soil,THREE.MathUtils.smoothstep(bed,-6,-1))
          .lerp(asphalt,THREE.MathUtils.smoothstep(-depth,-1.03,-.14))
          .multiplyScalar(luma*(1-.24*THREE.MathUtils.smoothstep(depth,2,16)))
        tint.toArray(colors,i)
      }
      g.setAttribute('color',new THREE.BufferAttribute(colors,3))
      if(mixed){
        if(n>next)g.addGroup(0,n-next,0)
        g.addGroup(n-next,next,1)
        g.setIndex(new THREE.BufferAttribute(index,1))
        g.setAttribute('uv',new THREE.BufferAttribute(uv,2))
      }
      return g
  }
  field.onVolume((changes,normalData)=>{
    for(const [id,xyz] of changes){
      let mesh=meshes.get(id)
      if(mesh)mesh.geometry.dispose()
      if(!xyz.length){
        if(mesh){root.remove(mesh);meshes.delete(id)}
        continue
      }
      const {paved}=field.chunks.get(id),road=field.paving
      const g=cutGeometry(xyz,normalData.get(id),paved,road)
      const mats=road&&paved.length?[material,road.mat]:material
      if(mesh){mesh.geometry=g;mesh.material=mats}
      else{
        mesh=new THREE.Mesh(g,mats)
        mesh.name='岩层切面'
        mesh.receiveShadow=mesh.castShadow=true
        root.add(mesh);meshes.set(id,mesh)
      }
    }
  })
  const stone=new THREE.DodecahedronGeometry()
  const finish=new THREE.MeshStandardMaterial({roughness:.91,flatShading:true})
  let mound
  field.onChange(()=>{
    if(mound){root.remove(mound);mound.dispose();mound=null}
    const chips=[],o=new THREE.Object3D()
    field.boundary((x,z,X,Z)=>{
      const n=Math.ceil(Math.hypot(X-x,Z-z))
      for(let j=0;j<n;j++){
        const a=x+(X-x)*j/n,b=z+(Z-z)*j/n
        if(hash(a,b)<.49+.32*sin(.48*a+.35*b))continue
        for(let k=0;k<6;k++){
          const px=a+3.8*(hash(a+k,b)-.5),pz=b+3.8*(hash(b+k,a)-.5)
          const y=field.floorAt(px,pz)
          if(Math.abs(y-surfaceAt(px,pz))<.12)chips.push([px,y,pz])
        }
      }
    })
    if(!chips.length)return
    mound=new THREE.InstancedMesh(stone,finish,chips.length)
    chips.forEach(([x,y,z],i)=>{
      const s=.08+hash(x,z)**3*.67
      o.position.set(x,y+s*.16,z)
      o.rotation.set(.4*hash(x,z),3*hash(z,x),.62*hash(i,z)-.31)
      o.scale.set(s*1.28,s*.38,s*.87)
      o.updateMatrix()
      mound.setMatrixAt(i,o.matrix)
      mound.setColorAt(i,tint.setHex(i%4?0x55535a:0x836c52).multiplyScalar(.63+hash(z,x)*.68))
    })
    mound.castShadow=mound.receiveShadow=true
    root.add(mound)
  })
  // Cut surfaces are created only after impact. Compile their actual
  // vertex layouts under the surface lighting before the player can fire.
  async function prepareCuts(renderer,camera,scene,brokenStone,prepareGround){
    const g=new THREE.PlaneGeometry()
    g.setAttribute('color',new THREE.Float32BufferAttribute(new Float32Array(12).fill(1),3))
    const variants=new THREE.Group()
    const rim=new THREE.InstancedMesh(stone,finish,1)
    rim.setColorAt(0,new THREE.Color(1,1,1))
    variants.add(new THREE.Mesh(g,material),new THREE.Mesh(g,brokenStone),rim)
    try{
      const shaders=renderer.compileAsync(variants,camera,scene)
      prepareGround(cutGeometry)
      await shaders
      for(const tex of [stoneMap,detailMap,brokenStone.map,brokenStone.normalMap]){
        if(tex.image?.complete)renderer.initTexture(tex)
      }
    }finally{
      rim.dispose()
      g.dispose()
    }
  }
  return {meshes,prepareCuts}
}

function cuttingSpray(root) {
  const n = 128, o = new THREE.Object3D(), tint = new THREE.Color();
  const sparks = new THREE.InstancedMesh(new THREE.OctahedronGeometry(1),new THREE.MeshBasicMaterial({
    blending:THREE.AdditiveBlending,transparent:true,depthWrite:false,
  }),n);
  const chips = new THREE.InstancedMesh(new THREE.DodecahedronGeometry(1),
    new THREE.MeshStandardMaterial({color:0x706359,flatShading:true}),n);
  const fog = new THREE.InstancedMesh(new THREE.PlaneGeometry(),
    new THREE.MeshBasicMaterial({transparent:true,opacity:.21,depthWrite:false,color:0xb1b5c7}),n);
  const pixels = new Uint8Array(64*64*4);
  for (let i=0;i<64*64;i++) {
    const u = (i%64-32)/32,v = ((i>>6)-32)/32;
    pixels.fill(255,i*4,i*4+3);
    pixels[i*4+3] = Math.max(0,1-u*u-v*v)**2 * (175+80*Math.random());
  }
  const map = new THREE.DataTexture(pixels,64,64);
  map.needsUpdate = true;
  fog.material.map = map;
  const particles = [sparks,chips,fog];
  for(const m of particles) {
    m.frustumCulled=false;
    m.count = 0;
    root.add(m);
  }
  fog.onBeforeRender = (_,__,camera) => {
    for(let i=0;i<fog.count;i++) {
      fog.getMatrixAt(i,o.matrix);
      o.matrix.decompose(o.position,o.quaternion,o.scale);
      o.quaternion.copy(camera.quaternion);
      o.updateMatrix();
      fog.setMatrixAt(i,o.matrix);
    }
    fog.instanceMatrix.needsUpdate = true;
  };
  const alive = [], up = new V(0,1,0), axis = new V();
  let carry=0;
  function step(dt,tip,yaw,rate,floorY) {
    carry = Math.min(20,carry + dt*rate);
    const count = Math.floor(carry);
    carry -= count;
    for (let i=0;i<count;i++) {
      const k = Math.random();
      const type = k>.87 ? 2 : k>.65 ? 1 : 0;
      const speed = [15,7,2][type]*(.4+.87*Math.random());
      const v = new V().randomDirection();
      v.z = Math.abs(v.z)+.22;
      v.y += .41;
      v.applyAxisAngle(up,yaw).multiplyScalar(speed);
      alive.push({p:tip.clone().addScaledVector(v,.016),v,type,life:[.43,.79,1.57][type]*(.58+.58*Math.random()),age:0});
    }
    for (const m of particles) m.count=0;
    for (let i=alive.length-1; i>=0; i--) {
      const item = alive[i];
      const {p,v,type,life} = item;
      const t = (item.age+=dt)/life;
      if (t>=1 || p.y<floorY) {alive.splice(i,1);continue;}
      const m = particles[type];
      if (m.count>=n) continue;
      if (type!==2) v.y-=16*dt;
      else v.y+=.48*dt;
      p.addScaledVector(v,dt);
      o.position.copy(p);
      if (type===0) {
        o.quaternion.setFromUnitVectors(up,axis.copy(v).normalize());
        o.scale.set(.04,.019*v.length(),.04).multiplyScalar(1-t);
        m.setColorAt(m.count,tint.setRGB(4,1.72*(1-t),.24*(1-t)));
      } else if(type===1) {
        o.rotation.set(t*8,t*12,0);
        o.scale.set(.1,.16,.11).multiplyScalar(1-t*t);
      } else {
        o.rotation.set(0,0,0);
        o.scale.setScalar(2.6*sin(PI*t));
      }
      o.updateMatrix();
      m.setMatrixAt(m.count++,o.matrix);
    }
    for (const m of particles) {
      m.instanceMatrix.needsUpdate=true;
      if(m.instanceColor)m.instanceColor.needsUpdate=true;
    }
  }
  function clear() {
    carry=0;
    alive.length=0;
    for (const m of particles) m.count=0;
  }
  return {step,clear};
}

export function makeBore(scene,fx) {
  const root = new THREE.Group(), surface = new THREE.Group();
  const scale=8.8, local=new V(), cutter=new V();
  root.scale.setScalar(scale);
  root.name='地下巷道';
  surface.name='钻孔与碎石';
  root.visible=false;
  scene.add(root,surface);
  const shafts=shaftsFor(scene), spray=cuttingSpray(root)
  const {meshes:rocks,prepareCuts}=rockFaces(surface,shafts)
  const brokenStone=new THREE.MeshStandardMaterial({map:stoneTexture(),normalMap:stoneTexture(true),
    roughness:.91,vertexColors:true,color:0x74665a})
  const road=roadDebris(surface,shafts,brokenStone,fx)
  // Compile the procedural surface kernels alongside their materials.
  // A detached field has no game listeners, renderer, audio or Bullet
  // bodies. It shares only immutable world joints, never damage state.
  let groundPrepared=false
  function prepareGround(cutGeometry){
    if(groundPrepared)return
    const staging=new THREE.Group()
    const field=shaftsFor(staging)
    field.paving=shafts.paving
    field.onVolume((changes,normals)=>{
      for(const [id,xyz] of changes)if(xyz.length)
        cutGeometry(xyz,normals.get(id),field.chunks.get(id).paved,field.paving).dispose()
    })
    const sample=roadDebris(staging,field,brokenStone)
    try{
      sample.blast(new V(0,4,0),16)
      sample.blast(new V(17,0,0),12)
      groundPrepared=true
    }finally{
      for(const mesh of staging.children)mesh.geometry.dispose()
    }
  }
  const cast=new THREE.Raycaster(),crossing=new V(),pavement=[]
  const vertex=(x,z)=>new V(x,surfaceAt(x,z),z)
  for(let i=1;i<xs.length;i++)for(let j=1;j<zs.length;j++){
    const a=vertex(xs[i-1],zs[j-1]),b=vertex(xs[i-1],zs[j])
    const c=vertex(xs[i],zs[j]),d=vertex(xs[i],zs[j-1])
    pavement.push([a,b,d],[d,b,c])
  }
  function trace(ray,max){
    const hits=[]
    road.trace(ray,max,hits)
    traceLandscape(ray,max,hits)
    for(const base of shafts.bases)if(ray.intersectBox(base,crossing)){
      const distance=crossing.distanceTo(ray.origin)
      if(distance<=max+1e-6)hits.push({distance,point:crossing.clone()})
    }
    if(ray.origin.y>=-5.11)for(const [a,b,c] of pavement){
      if(!ray.intersectTriangle(a,b,c,true,crossing)||shafts.contains(crossing.x,crossing.z))continue
      const distance=crossing.distanceTo(ray.origin)
      if(distance<=max+1e-6)hits.push({distance,point:crossing.clone()})
    }
    cast.ray.copy(ray);cast.far=max
    for(const mesh of rocks.values())mesh.raycast(cast,hits)
    return hits.sort((a,b)=>a.distance-b.distance)[0]
  }
  const mark=(p,base=-shaftDepth,r=32)=>shafts.open(p,r,false,base)
  const cold = new THREE.PointLight(0x78dbff,1560,120);
  const hot = new THREE.PointLight(0xff8b24,545,25);
  const back = new THREE.PointLight(0x318cff,1460,120);
  root.add(cold,hot,back)
  const contact=new V(),up=new V(0,1,0)
  let size=1,cutTime=0,last=null,lastTip=null
  function enter(position,frameScale){
    size=frameScale/scale
    cutTime=0;last=lastTip=null
    root.visible=true
    shafts.drill(position,null,frameScale)
  }
  function update(dt,position,yaw,moving,tip){
    if(!root.visible)return
    if(!last||last.distanceToSquared(position)>.81||lastTip.distanceToSquared(tip)>1.44){
      const cut=shafts.drill(position,tip,size*scale)
      if(cut&&(moving||lastTip&&lastTip.distanceToSquared(tip)>1.44))cutTime=.22
      last=position.clone();lastTip=tip.clone()
    }
    cutTime=Math.max(0,cutTime-dt)
    position=local.copy(position).divideScalar(scale)
    tip=cutter.copy(tip).divideScalar(scale)
    contact.copy(tip)
    hot.position.copy(contact);
    hot.position.y+=.52;
    hot.position.lerp(position,.21);
    const floorY=position.y
    contact.lerp(position,.18);
    const biting=cutTime>0
    hot.intensity=(biting?6100:730)*size*size*(.83+.27*Math.random());
    cold.position.set(-2.75,6.85,-3.1).multiplyScalar(size).applyAxisAngle(up,yaw).add(position);
    back.position.set(-2,4.4,5.4).multiplyScalar(size).applyAxisAngle(up,yaw).add(position);
    cold.intensity=4720*size*size
    back.intensity=9030*size*size
    spray.step(dt,contact,yaw,biting?460:0,Math.min(floorY,contact.y-2));
    return biting
  }
  function exit() {
    root.visible=false;
    spray.clear();
  }
  function reset() {
    root.visible=false;
    spray.clear();
    last=lastTip=null
    road.reset()
    shafts.clear();
  }
  return {root,prepareCuts:(renderer,camera,scene)=>prepareCuts(renderer,camera,scene,brokenStone,prepareGround),
    trace,enter,update,exit,reset,mark,blast:road.blast,step:road.step,roadReport:road.report};
}
