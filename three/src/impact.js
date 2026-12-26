import { makeAudio } from './audio.js'
import * as THREE from 'three';
import {shaftsFor} from './shafts.js'
import {avenue} from './avenue-light.js'
import {avenueBurst,landingDust,flame,soot,soil,cement,skirt,crest} from './avenue-impact.js'

const rand = (a, b) => a + (b - a) * Math.random();
const tau = Math.PI * 2;
const clamp = THREE.MathUtils.clamp;

// Periodic turbulence. The two lower frequencies drive the moving boundary;
// fine octaves are carried by the flow so grains travel with the plume.
function turbulence() {
  const size = 256;
  const data = new Uint8Array(size * size * 4);
  const smooth = t => t * t * (3 - 2 * t);
  const lerp = THREE.MathUtils.lerp;
  for (let octave = 0; octave < 6; octave++) {
    const n = 4 << octave;
    const grid = Float32Array.from({ length: n * n }, () => Math.random());
    for (let y = 0; y < size; y++) {
      const gy = y * n / size, row = Math.floor(gy) * n;
      const next = (row + n) % grid.length, fy = smooth(gy % 1);
      for (let x = 0; x < size; x++) {
        const gx = x * n / size, i = Math.floor(gx), j = (i + 1) % n;
        const fx = smooth(gx % 1), k = (y * size + x) * 4;
        const v = lerp(lerp(grid[row + i], grid[row + j], fx),
          lerp(grid[next + i], grid[next + j], fx), fy);
        data[k] += Math.floor(v * [89, 62, 42, 30, 20, 12][octave]);
        if (octave === 0) data[k + 1] = v * 255;
        if (octave === 1) data[k + 2] = v * 255;
        if (octave === 4) data[k + 3] = v * 255;
      }
    }
  }
  const map = new THREE.DataTexture(data, size, size);
  map.wrapS = map.wrapT = THREE.RepeatWrapping;
  map.generateMipmaps = true;
  map.minFilter = THREE.LinearMipmapLinearFilter;
  map.magFilter = THREE.LinearFilter;
  map.needsUpdate = true;
  return map;
}

function batch(scene, capacity, attributes, material, order) {
  const geometry = new THREE.InstancedBufferGeometry();
  const quad = new THREE.PlaneGeometry(1, 1);
  geometry.setIndex(quad.index);
  geometry.setAttribute('position', quad.attributes.position);
  for (const [name, size] of Object.entries(attributes)) {
    const attribute = new THREE.InstancedBufferAttribute(new Float32Array(size * capacity), size);
    geometry.setAttribute(name, attribute.setUsage(THREE.DynamicDrawUsage));
  }
  geometry.instanceCount = 0;
  const mesh = new THREE.Mesh(geometry, material);
  mesh.frustumCulled = false;
  mesh.renderOrder = order;
  mesh.visible = false;
  scene.add(mesh);
  return {
    data: geometry.attributes,
    flush(count) {
      mesh.visible = count > 0;
      geometry.instanceCount = count;
      if (count) for (const name of Object.keys(attributes)) geometry.attributes[name].needsUpdate = true;
    },
  };
}

function plumeMaterial(copyDepth,scene) {
  const daylight=avenue&&scene.getObjectByName('Daylight')
  const key=daylight?.children?.find(light=>light.isDirectionalLight&&light.castShadow)
  const material=new THREE.ShaderMaterial({
    transparent: true, depthWrite: false,
    defines:avenue?{SOUTH_STREET:1}:{},
    uniforms: {noiseMap:{value:turbulence()},opaqueDepth:{value:null},clip:{value:new THREE.Vector2()},
      ...(avenue?{sunMatrix:{value:new THREE.Matrix4()},daylightDepth:{value:null},
        lightDir:{value:new THREE.Vector3(0,1,0)},shadowOn:{value:0}}:{})},
    vertexShader: `
      attribute vec3 center;
      attribute vec4 shape; // width, height, angle, turbulence offset
      attribute vec4 state; // opacity, heat, ash albedo, relative age
      #ifdef SOUTH_STREET
        #include <packing>
        attribute vec4 drift; // projected axis and source material
        varying float plumeClass;
        varying vec3 daylightSample;
        uniform mat4 sunMatrix;
        uniform sampler2D daylightDepth;
        uniform vec3 lightDir;
        uniform float shadowOn;
      #endif
      varying vec2 uv0;
      varying vec2 local;
      varying vec4 smoke;
      varying float altitude;
      varying float softness;
      void main(){
        vec4 view = viewMatrix * vec4(center, 1.);
        vec2 xy = position.xy * shape.xy;
        float c = cos(shape.z), s = sin(shape.z);
        softness=clamp(shape.x*.16,.38,3.2);
        #ifdef SOUTH_STREET
          plumeClass=drift.w;
          vec3 source=mat3(viewMatrix)*lightDir;
          vec2 incident=source.xy;
          vec3 offset;
          if(plumeClass>4.5&&plumeClass<5.5){
            // Ground spray is a shallow ramp in the actual contact plane.
            // Its footprint foreshortens as the observer drops to the curb.
            vec3 travel=drift.xyz;
            vec3 edge=normalize(cross(travel,vec3(0.,1.,0.)));
            if(dot(cross(edge,travel),cameraPosition-center)<0.)edge=-edge;
            offset=edge*xy.x+travel*xy.y+vec3(0.,shape.x*(.06+.09*position.y),0.);
            view.xyz+=mat3(viewMatrix)*offset;
            incident=vec2(dot(edge,lightDir),dot(travel,lightDir));
            softness=.29;
          }else{
            vec3 axis=mat3(viewMatrix)*drift.xyz;
            vec2 tangent=axis.xy*(-view.z)+view.xy*axis.z;
            if(dot(tangent,tangent)>.0001){
              vec2 up=normalize(tangent);
              mat2 orient=mat2(up.y,-up.x,up.x,up.y);
              xy=orient*xy;
              incident=incident*orient;
            }
            view.xy+=xy;
            offset=vec3(xy,0.)*mat3(viewMatrix);
          }
          // Sample the existing packed directional shadow at the corners.
          // No extra pass or shadow texture fetch per transparent fragment.
          float visible=shadowOn<0.?0.:1.;
          if(shadowOn>0.&&plumeClass>1.5){
            vec4 tc=sunMatrix*vec4(center+offset,1.);
            vec3 coord=tc.xyz/tc.w;
            if(all(greaterThanEqual(coord,vec3(0.)))&&all(lessThanEqual(coord,vec3(1.)))){
              float z=unpackRGBAToDepth(textureLod(daylightDepth,coord.xy,0.));
              visible=smoothstep(-.0012,.0004,z-coord.z);
            }
          }
          daylightSample=vec3(mat2(c,-s,s,c)*incident,visible);
          altitude=center.y+offset.y;
        #else
          view.xy += xy;
          altitude = center.y + dot(xy, viewMatrix[1].xy);
        #endif
        local = position.xy * 2.;
        uv0 = mat2(c, -s, s, c) * local * .42 + vec2(shape.w, shape.w * 7.);
        smoke = state;
        smoke.x *= smoothstep(.8, 5., -view.z);
        gl_Position = projectionMatrix * view;
      }
    `,
    fragmentShader: `
      varying vec2 uv0;
      varying vec2 local;
      varying vec4 smoke;
      varying float altitude;
      uniform sampler2D noiseMap;
      uniform sampler2D opaqueDepth;
      uniform vec2 clip;
      varying float softness;
      #ifdef SOUTH_STREET
        varying float plumeClass;
        varying vec3 daylightSample;
      #endif
      void main(){
        float r2 = dot(local,local);
        #ifdef SOUTH_STREET
          if(plumeClass>4.5)r2=dot(local*local,local*local);
        #endif
        if (r2 >= 1.) discard;
        vec2 flow = texture2D(noiseMap, uv0 * .7 + vec2(.12, -.18) * smoke.w).gb - .5;
        vec2 p = uv0 + flow * (.14 + .12 * smoke.w);
        #ifdef SOUTH_STREET
          if(plumeClass>4.5)p+=vec2(flow.y*.18,-.31*smoke.w);
        #endif
        vec4 n = texture2D(noiseMap, p);
        float n2 = texture2D(noiseMap, p * 2.23 - smoke.w * .13).r;
        float fbm = .78 * n.r + .22 * n2;
        float density = (1. - r2) * .82 + (fbm - .54) * 1.83;
        #ifdef SOUTH_STREET
          if(plumeClass>4.5){
            // Rough wave front, denser on the road than at the rising crest.
            float face=plumeClass<5.5?.11*local.y:-.20*local.y;
            density+=face+(n.g-.5)*.41+(n.b-.5)*.22+.08;
          }
        #endif
        float opacity = smoothstep(.03, .68, density) * (1. - smoothstep(.48,1.,r2)) * smoke.x;
        float depth=texelFetch(opaqueDepth,ivec2(gl_FragCoord.xy),0).r;
        float surface=clip.x*clip.y/(clip.y-depth*(clip.y-clip.x));
        opacity*=smoothstep(0.,softness,surface-1./gl_FragCoord.w);
        #ifndef SOUTH_STREET
          opacity *= smoothstep(-.01, .52, altitude);
        #endif
        if (opacity < .003) discard;
        #ifdef SOUTH_STREET
        float sun=texture2D(noiseMap,p+daylightSample.xy*.059).r;
        #else
        float sun = texture2D(noiseMap, p + vec2(.028,.046)).r;
        #endif
        float shade = clamp(.54 + .3 * local.y + .12 * local.x + 1.7 * (n.r-sun)
                            + .32 * (n2-.5) + .25 * (n.a-.5), .1, 1.);
        vec3 ash = vec3(1., .932, .85) * smoke.z * (.27 + 1.2 * shade) + vec3(.012,.017,.024);
        float h = smoke.y * max(0., .84 + (fbm-.5)*2.5 + (n.a-.5)*.38 - .27*local.y);
        #ifdef SOUTH_STREET
        // An optically thin mineral cloud is lit by sky and sun. Only
        // burning gas emits light. Reuse the turbulence and lighting taps.
        vec3 tint=plumeClass>3.5?vec3(1.,.932,.832):plumeClass>2.5?vec3(1.,.622,.342):vec3(.982,.952,.918);
        float direct=daylightSample.z;
        float roll=plumeClass>4.5&&plumeClass<5.5?.69:1.;
        if(plumeClass>5.5&&plumeClass<6.5)opacity*=1.-.32*smoothstep(-.36,.81,local.y);
        ash=tint*smoke.z*roll*(vec3(.29,.34,.427)+shade*mix(vec3(.26,.28,.31),vec3(1.25,1.16,1.03),direct));
        bool hot=plumeClass>.5&&plumeClass<1.5;
        if(hot){
          float burn=smoothstep(.13,.94,h-.25*r2);
          opacity*=burn;
          float core=smoothstep(.62,1.91,h);
          vec3 fire=mix(vec3(3.4,.82,.103),vec3(10.3,5.18,1.16),core);
          gl_FragColor=vec4(fire+vec3(2.8,3.1,2.1)*core*core,opacity);
        }else{
          float energy=h*h*smoothstep(.11,.42,h);
          vec3 fire=vec3(4.8,1.35,.14)*energy+vec3(2.6,2.31,.92)*energy*energy;
          gl_FragColor=vec4(ash+fire/(1.+.048*fire.r),opacity);
        }
        #else
        // Keep the incandescent pockets bright without feeding hundreds
        // of linear units into every mip of the bloom chain up close.
        float energy = h*h;
        vec3 fire = vec3(5.4,.68,.062)*energy + vec3(2.7,2.3,.82)*energy*energy*h;
        fire *= 1. / (1.+.039*fire.r);
        gl_FragColor = vec4(ash + fire, opacity);
        #endif
        #include <tonemapping_fragment>
        #include <colorspace_fragment>
      }
    `,
  });
  material.onBeforeRender=(_renderer,_scene,camera)=>{
    if(key){
      const u=material.uniforms
      const active=daylight.visible&&key.visible
      const packed=_renderer.shadowMap.enabled&&key.shadow.map&&_renderer.shadowMap.type!==THREE.VSMShadowMap
      u.shadowOn.value=!active?-1:packed?1:0
      u.daylightDepth.value=key.shadow.map?.texture??null
      u.sunMatrix.value=key.shadow.matrix
      u.lightDir.value.subVectors(key.position,key.target.position).normalize()
    }
    material.uniforms.opaqueDepth.value=copyDepth()
    material.uniforms.clip.value.set(camera.near,camera.far)
  }
  return material
}

// The line width is measured in metres perpendicular to the projected
// segment. A zero-length segment yields a depth-tested point flare.
function lightMaterial() {
  return new THREE.ShaderMaterial({
    depthWrite: false, transparent: true, blending: THREE.AdditiveBlending,
    vertexShader: `
      attribute vec3 tail;
      attribute vec3 head;
      attribute vec4 tint;
      attribute float width;
      varying vec4 light;
      varying vec2 local;
      varying float blob;
      void main(){
        vec4 a = viewMatrix * vec4(tail,1.), b = viewMatrix * vec4(head,1.);
        vec2 dir = b.xy * (-a.z) - a.xy * (-b.z);
        float d = length(dir);
        blob = d < .0001 ? 1. : 0.;
        dir = d < .0001 ? vec2(1.,0.) : dir / d;
        vec4 view = mix(a, b, position.x + .5);
        view.xy += (dir * position.x * blob + vec2(-dir.y,dir.x) * position.y) * width;
        gl_Position = projectionMatrix * view;
        local = position.xy * 2.;
        light = tint;
      }
    `,
    fragmentShader: `
      varying vec4 light;
      varying vec2 local;
      varying float blob;
      void main(){
        float r = mix(abs(local.y), length(local), blob);
        float mask = max(0., 1.-r);
        float core = pow(mask, 9.);
        float a = (core + .24 * mask * mask) * light.a;
        gl_FragColor = vec4(light.rgb + core * .75, a);
        #include <tonemapping_fragment>
        #include <colorspace_fragment>
      }
    `,
  });
}

function chipsMesh(scene, capacity, glass) {
  const shape = glass ? new THREE.TetrahedronGeometry(1) : new THREE.DodecahedronGeometry(1);
  const vertices = shape.attributes.position;
  for (let i = 0; i < vertices.count; i++) {
    const x = vertices.getX(i), y = vertices.getY(i), z = vertices.getZ(i);
    const r = 1 + Math.sin(x * 19 + y * 7 + z * 4) * .32;
    vertices.setXYZ(i, x * r, y * r + x * .32, z * r);
  }
  shape.computeVertexNormals();
  const mat = new THREE.MeshStandardMaterial({
    roughness: glass ? .18 : .92, metalness: glass ? .28 : .04, flatShading: true,
  });
  const mesh = new THREE.InstancedMesh(shape, mat, capacity);
  if(avenue){mesh.receiveShadow=true;mesh.castShadow=!glass}
  mesh.instanceMatrix.setUsage(THREE.DynamicDrawUsage);
  mesh.frustumCulled = false;
  mesh.visible = false;
  mesh.count = 0;
  mesh.setColorAt(0,new THREE.Color());
  scene.add(mesh);
  return mesh;
}

export function makeImpact(scene, camera,copyDepth) {
  const shafts=shaftsFor(scene)
  const burning=[]
  const smokeCap = 448, lineCap = 640, chipCap = 768;
  const smoke = batch(scene, smokeCap, { center: 3, shape: 4, state: 4, ...(avenue?{drift:4}:{}) }, plumeMaterial(copyDepth,scene), 5);
  const lights = batch(scene, lineCap, { tail: 3, head: 3, tint: 4, width: 1 }, lightMaterial(), 6);
  const rubble = [chipsMesh(scene, chipCap, false), chipsMesh(scene, chipCap, true)];
  const flash = new THREE.PointLight(0xffa451, 0);
  scene.add(flash);
  const audio = makeAudio(camera);
  const dummy = new THREE.Object3D(), direction = new THREE.Vector3(), endPoint = new THREE.Vector3();
  const clouds = [], fragments = [], streaks = [];
  let flashLife = 0, power = 0, dustBudget = 32, chipBudget = 150;
  let pendingFlash = 0;
  let contactBudget=7
  const landings=avenue?landingDust(puff):null
  const recycled=[]

  function flashAt(p, rgb, strength, reach) {
    // When metal breaks on impact both events share a frame. Light the
    // primary impact, even when ejecting a fragment is the last event.
    if (strength < pendingFlash) return;
    pendingFlash = strength;
    flash.position.copy(p).lerp(camera.position, .035);
    flash.color.setHex(rgb);
    flash.distance = reach;
    flashLife = 1;
    const distance=camera.position.distanceTo(p)
    power = strength*(.46+.54*THREE.MathUtils.smoothstep(distance,8,36));
  }

  function puff(p, v, size, life, ash, opacity, heat = 0, stretch = 1, wait = 0, kind=0, axis=null) {
    let c=recycled.pop()
    if (clouds.length === smokeCap) {
      // Retain fresh explosions over older, mostly transparent dust.
      let oldest = 0;
      for (let i = 1; i < clouds.length; i++) {
        if (Math.max(0, clouds[i].age) / clouds[i].life >
            Math.max(0, clouds[oldest].age) / clouds[oldest].life) oldest = i;
      }
      c=clouds[oldest]
      clouds[oldest]=clouds[clouds.length-1]
      clouds.pop()
    }
    if(!c)c={p:new THREE.Vector3()}
    c.p.copy(p)
    c.v=v;c.size=size;c.life=life;c.ash=ash;c.opacity=opacity;c.heat=heat;c.stretch=stretch
    c.kind=kind;c.axis=axis;c.age=-wait;c.depth=-Infinity;c.base=kind===skirt?p.y:Math.min(.12,p.y)
    c.nextGrade=0
    c.seed=Math.random();c.spin=rand(-.56,.56)
    clouds.push(c)
  }

  function chips(p, count, glass = false) {
    const amount = Math.min(count, Math.floor(chipBudget));
    chipBudget -= amount;
    for (let i = 0; i < amount; i++) {
      const v = new THREE.Vector3().randomDirection().multiplyScalar(rand(3, glass ? 16 : 12));
      v.y = v.y * .84 + 3.5;
      const size = glass ? rand(.055, .26) : rand(.075, .32);
      const scale = new THREE.Vector3(size, size*rand(.55, 1.75), glass ? .012 : size*rand(.32,.92));
      const color = new THREE.Color(glass ? 0xb0dcea : 0x847a70).multiplyScalar(rand(.28,1.25));
      fragments.push({ p: p.clone().addScaledVector(v, .025), v, scale, color, kind: glass ? 1 : 0,
        spin: rand(-17, 17), phase: rand(0, tau), age: 0, life: rand(4.2, 6.2) });
    }
    if (fragments.length > chipCap) fragments.splice(0, fragments.length - chipCap);
  }

  function streak(start, end, width, rgb, life, v = null, beamLayer=false) {
    if (streaks.length === lineCap) streaks.shift();
    streaks.push({ a: start.clone(), b: end.clone(), width, rgb: new THREE.Color(rgb), life, v, age: 0, beamLayer });
  }

  function sparks(p, count, speed) {
    for (let i = 0; i < count; i++) {
      const v = new THREE.Vector3().randomDirection().multiplyScalar(rand(.18, 1) * speed);
      v.y += speed * .18;
      streak(p, p, rand(.12,.28), i % 4 ? 0xff942d : 0xffdc81, rand(.32,1.48), v);
    }
  }

  function launch(p,dir,gun,rail=false,cue=rail?'rail':gun?'cannon':'rocket'){
    const axis=dir.clone().normalize()
    const right=axis.clone().cross(Math.abs(axis.y)>.97?new THREE.Vector3(0,0,1):new THREE.Vector3(0,1,0)).normalize()
    const up=right.clone().cross(axis)
    const hot=rail?new THREE.Color(2,5,10):new THREE.Color(8,3.4,.78)
    const tint=rail?0x73caff:0xff8229
    const mouth=p.clone().addScaledVector(axis,gun?1.35:.48)
    const tip=p.clone().addScaledVector(axis,gun?12.2:4.8)
    const scale=.43+.57*THREE.MathUtils.smoothstep(p.distanceTo(camera.position),7,26)
    streak(p,tip,scale*(gun?6.8:2.65),tint,gun?.17:.15)
    streak(mouth,tip,scale*(gun?3.12:1.14),hot,gun?.12:.11)
    streak(mouth,mouth,scale*(gun?12.2:5.9),hot,.128)
    flashAt(mouth,rail?0x8bd6ff:0xffb664,scale*(gun?6800:1350),gun?39:23)
    // The brake vents sideways, away from the bore. The hot front clears
    // first. Cooler propellant smoke continues moving after the impulse.
    for(const sign of [-1,1]){
      const vent=mouth.clone().addScaledVector(right,sign*(gun?5.9:1.75)).addScaledVector(axis,-.63)
      if(gun)streak(mouth,vent,scale*2.96,tint,.128)
      for(let i=0;i<(gun?10:4);i++){
        const angle=rand(-.8,.8)
        const v=right.clone().multiplyScalar(sign*rand(7,gun?35:15))
          .addScaledVector(up,angle*12).addScaledVector(axis,gun?rand(-6,19):rand(-16,-4))
        if(i%2===0)puff(mouth,v,gun?rand(3.4,6.4):2.1,rand(.5,1.06),.21,.59,rail?.1:i<4?1.68:.25,1,rand(0,.024))
        streak(mouth,mouth,rand(.17,.38),i%2?tint:hot,rand(.15,.32),v)
      }
    }
    audio.play(cue,p)
  }
  // Project hot swarf outside the rotating teeth. Metal follows the
  // tangent, road chips follow the upward stroke. One hit, several cuts.
  function cutting(p,diameter,metal,phase){
    const n=metal?32:17
    const speed=metal?49:31
    const hot=new THREE.Color(9,4.7,1.4)
    const gold=new THREE.Color(5.8,1.34,.12)
    for(let j=0;j<n;j++){
      const a=phase*23+j*2.39996+rand(-.08,.08)
      const x=Math.cos(a),z=Math.sin(a),r=diameter*rand(.39,.51)
      const q=p.clone()
      q.x+=x*r;q.z+=z*r
      const v=q.clone().set(.77*x-.64*z,rand(.04,metal?.86:1.2),.77*z+.64*x)
        .multiplyScalar(rand(speed*.43,speed*1.31))
      streak(q,q,rand(.19,.44),j%3?gold:hot,rand(.31,.71),v)
    }
    if(!phase)chips(p,metal?14:32)
  }
  function armorHit(p,dir,r=6,shield=false){
    const axis=dir.clone().normalize()
    const right=axis.clone().cross(Math.abs(axis.y)>.97?new THREE.Vector3(0,0,1):new THREE.Vector3(0,1,0)).normalize()
    const up=right.clone().cross(axis)
    const origin=p.clone().addScaledVector(axis,-1.42)
    const hot=shield?new THREE.Color(1.8,5.4,8):new THREE.Color(8,3.2,.74)
    const glow=shield?0x7ad9ff:0xff8031
    // Keep the point light on the incoming side of the plate. A long
    // range here lights the thrusters through the torso in chase view.
    if(shield){
      flashAt(origin,0x65d7ff,r*151,6.4)
      streak(origin,origin,r*.92,hot,.091)
    }else{
      flashAt(origin,0xff9341,r*598,18+r*1.55)
      streak(origin,origin,6.1+r*.96,hot,.148)
    }
    // A hot cavity behind the shards cools into a short black plume.
    if(!shield&&r>5){
      for(let i=0;i<11;i++){
        const v=axis.clone().multiplyScalar(-rand(3,12))
          .addScaledVector(right,rand(-9,9)).addScaledVector(up,rand(-5,14))
        puff(origin,v,r*rand(.49,.85),rand(1.06,2.12),.044,.79,
          i<6?rand(1.22,1.88):.21,1.24,i<6?0:rand(.04,.145))
      }
    }
    // Metal ejecta travels back into the incident hemisphere. Use long,
    // fast slivers and short secondary jets instead of a spherical fireball.
    for(let i=0;i<Math.floor(r*6+24);i++){
      const angle=rand(0,tau)
      const speed=shield?rand(23,46+r*3):rand(9,32+r*3.1)
      const v=axis.clone().multiplyScalar(shield?-rand(2,8):-rand(3,25))
        .addScaledVector(right,Math.cos(angle)*speed).addScaledVector(up,Math.sin(angle)*speed+4)
      const q=origin.clone().addScaledVector(v,.018)
      streak(q,q,rand(.23,.56),i%3?glow:hot,rand(.26,.77),v)
      if(i<8){
        puff(q,v.clone().multiplyScalar(.49),rand(1.8,3.8),rand(.38,.96),.09,.52,shield?.17:rand(.42,1.35),1.16)
      }
    }
    chips(origin,12)
  }
  function blast(p, r = 6, sound,contact,incoming) {
    if(sound)audio.play(sound,p)
    else if(r>=4)audio.play('blast',p,clamp(r/10,.45,1.08))
    if(avenue){
      avenueBurst(p,r,contact,incoming,shafts,puff,streak,flashAt)
      chips(p,32)
      return
    }
    flashAt(p, 0xff973e, r * r * 17, r * 3.5);
    const coverage=clamp(camera.position.distanceTo(p)/(3.1*r),.35,1)
    streak(p,p,r*3.6*coverage,0xffae58,.218);
    sparks(p, Math.floor(13*r), 22 + r*2);
    chips(p, 32);
    // Stagger ignition and entrainment: a brief white core, rising flame
    // pockets with cooler edges, then a soot plume sheared by the wind.
    for (let i = 0; i < 19; i++) {
      const v = new THREE.Vector3().randomDirection().multiplyScalar(rand(1.1, 2.7)*r);
      v.y = .75*v.y + r*.58;
      const inner = i < 7;
      puff(p, v, r * rand(.58, 1.12), rand(1.6, 2.8), rand(.04, .11),
        rand(.73,.98), inner ? rand(1.3,1.95) : rand(.45,1.22), rand(.9,1.32), inner ? 0 : rand(.015,.14));
    }
    for (let i = 0; i < 7; i++) {
      const v = new THREE.Vector3().randomDirection().multiplyScalar(r * .74);
      v.y = r * rand(.8,1.68);
      puff(p, v, r*rand(.75,1.3), rand(2.8,4), rand(.044,.095), .75, .23, 1.24, rand(.12,.32));
    }
    if (p.y < .65*r) dust(new THREE.Vector3(p.x,.2,p.z), r*.82);
  }

  function dust(p, radius = 3) {
    const r = clamp(radius, .5, 12);
    if (dustBudget < 2) return;
    const count = Math.min(Math.floor(dustBudget), Math.ceil(avenue?2+.81*r:3+1.6*r));
    dustBudget -= count;
    const earth=avenue&&p.y<.55&&shafts.contains(p.x,p.z)
    for (let i = 0; i < count; i++) {
      const a = (i + Math.random()) * tau / count;
      const speed = r * rand(1.35, 3.2);
      const v = new THREE.Vector3(Math.cos(a)*speed, r*rand(.14,1), Math.sin(a)*speed);
      if(avenue){
        // High-speed grit settles first. The low wake spreads along
        // the broken bay without filling the entire breach with smoke.
        const lift=i%4===0
        if(lift)v.y+=.84*r
        puff(p,v,r*rand(.97,1.92),rand(1.04,2.23),earth?.23:rand(.24,.37),
          rand(.22,.42),0,lift?1.17:rand(.36,.71),rand(0,.068),earth?soil:cement)
      }else puff(p, v, r*rand(1.15,2.65), rand(1.75, 3.7), rand(.31,.5),
        rand(.38,.74), 0, rand(.48, .97), rand(0,.1));
    }
  }

  function steelSpray(p,axis,count,speed){
    const hot=new THREE.Color(7,2.1,.24),white=new THREE.Color(8,5.1,1.45)
    for(let i=0;i<count;i++){
      const v=new THREE.Vector3().randomDirection().multiplyScalar(rand(.52,1)*speed)
      v.addScaledVector(axis,.32*speed)
      v.y=Math.abs(v.y)*.8+2
      streak(p,p,rand(.56,1.02),i%4?hot:white,rand(.43,.94),v)
    }
  }
  function floorDust(p,side,width,impulse,level){
    const r=clamp(width*.29,4.5,10)*clamp(Math.sqrt(impulse/36000),.75,1.3)
    const tangent=new THREE.Vector3(-side.z,0,side.x)
    for(let i=0;i<5;i++){
      const center=p.clone().addScaledVector(tangent,rand(-1.4,1.4)*r)
      const v=side.clone().multiplyScalar(rand(1.8,4.2)*r).addScaledVector(tangent,rand(-2,2)*r)
      v.y=(i?rand(.4,1.1):2.2)*r
      if(avenue){
        // A paving sector already has its own impulse and launch site.
        // Keep one narrow jet in its wake and let the rest hug the lip.
        const earth=p.y<.75
        puff(center,v,r*(i?rand(1.52,2.62):.87),rand(1.42,2.71),earth?.33:.39,
          i?.49:.71,0,i?.62:2.62,rand(0,.092),earth?soil:cement,i?null:v.clone())
      }else puff(center,v,r*rand(1.3,2.5),rand(1.5,2.9),rand(.32,.51),.48,0,i?.59:1.15,rand(0,.08))
    }
    if(level===1||level%3===0)steelSpray(p,side,6,22)
  }
  // Impact fronts spread across the fallen span, then loft above the paving.
  // Each bay emits only once, using the exact contact position and impulse.
  function towerDust(p,axis,size,impulse){
    const width=Math.max(size.x,size.z)
    const r=clamp(width*.46,7,24)*clamp(Math.sqrt(impulse/32),.80,1.28)
    const side=new THREE.Vector3(axis.z,0,-axis.x)
    const count=width<15?7:15
    steelSpray(p,axis,count+5,clamp(impulse*1.3,26,54))
    for(let i=0;i<count;i++){
      const flank=(i%2?1:-1)*rand(.5,1.4)
      const lift=i%4===0
      const center=p.clone().addScaledVector(axis,rand(-.36,.36)*r)
        .addScaledVector(side,flank*r*.24)
      const velocity=side.clone().multiplyScalar(flank*r*(lift?1.1:2.8))
        .addScaledVector(axis,rand(-1.6,2.1)*r)
      velocity.y=lift?rand(1.7,2.8)*r:rand(.44,1.22)*r
      puff(center,velocity,rand(1.8,2.8)*r,rand(2.5,4.1),rand(.32,.48),
        lift?.44:.57,0,lift?1.03:.62,rand(0,lift?.20:.07))
    }
  }

  function vent(p,strength,rupture){
    const lift=rand(10,19)
    puff(p,new THREE.Vector3(rand(1.2,5.6),lift,rand(-4,1.3)),rand(2.7,5.8),
      rand(1.45,2.7),.018,.82*strength,.27*strength,1.39)
    if(strength>.5&&Math.random()<(rupture?.7:.28)){
      puff(p,new THREE.Vector3(rand(-1.5,2),lift*.57,rand(-2,2)),rand(1.1,2.3),
        rand(.35,.67),.023,.89,1.77*strength,1.78)
      if(rupture)sparks(p,3,13)
    }
  }
  function kinetic(a,b,dir,hard){
    const muzzle=a.clone().addScaledVector(dir,4)
    streak(a,muzzle,1.8,0xffbe61,.092)
    streak(muzzle,b,.26,0xff902c,.125)
    streak(muzzle,b,.095,0xfff1b0,.17)
    flashAt(a,0xffad61,1400,27)
    flashAt(b,0xff8833,900,18)
    if(hard)sparks(b,28,28)
    else {chips(b,16);dust(b,3.8)}
    audio.play('machinegun',a)
  }
  function beam(a,b) {
    audio.play('beam',a);
    streak(a,b,1.65,0x36ccff,.26);
    streak(a,b,.54,0xc3ffff,.17);
    streak(a,a,5.6,0x68edff,.16);
    streak(b,b,6,0xffc264,.25);
    flashAt(b,0x77dfff,270,11);
    sparks(b,42,22);
  }

  function lance(a,b,contact,ignite=false){
    // Reposition the emitting core. Accumulating one full ray per frame
    // made a bright fan at 60 Hz while leaving gaps at low frame rates.
    for(let i=streaks.length-1;i>=0;i--)if(streaks[i].beamLayer)streaks.splice(i,1)
    const hot=new THREE.Color(6.4,4.2,9.2),violet=new THREE.Color(1.76,.18,4.8)

    streak(a,b,3.55,violet,.18,null,true)
    streak(a,b,1.62,hot,.18,null,true)
    streak(a,a,6,violet,.18,null,true)
    if(contact){
      streak(contact,contact,6.8,hot,.14,null,true)
      sparks(contact,7,21)
      flashAt(contact,0xcc82ff,1520,23)
      if(ignite){
        puff(contact,new THREE.Vector3(rand(-3,3),5,rand(-3,3)),5,2.5,.08,.8,1.65,1.45)
        chips(contact,12)
      }
    }
  }

  // Residual fires follow the cut through each building rather than the cursor.
  function ignite(point){
    // Keep one burn per stretch of severed structure. Keep the hot cut at
    // the strike for a moment, before unbraced floors fall back to the road.
    if(burning.some(b=>b.p.distanceToSquared(point)<78))return
    if(burning.length===36)return
    burning.push({p:point.clone().lerp(camera.position,.019),age:0,life:rand(6.5,10),next:0,smoke:.075})
  }
  function burn(dt){
    for(let i=burning.length-1;i>=0;i--){
      const b=burning[i]
      b.age+=dt
      if(b.age>=b.life){burning.splice(i,1);continue}
      const ground=shafts.floorAt(b.p.x,b.p.z)
      b.p.y=Math.max(ground+1.15,b.p.y-dt*Math.min(19,Math.max(0,(b.age-.22)*9.81)))
      const f=1-THREE.MathUtils.smoothstep(b.age/b.life,.52,1)
      if(b.age>=b.next){
        b.next=b.age+rand(.145,.235)
        const p=b.p.clone()
        p.x+=rand(-1.7,1.7);p.z+=rand(-1.7,1.7)
        puff(p,new THREE.Vector3(rand(-2,4),rand(9,17),0),rand(4.5,7.6),1.1,.054,.9*f,2.55,1.56)
        streak(p,p,rand(5,10)*f,new THREE.Color(3.7,.43,.02),.38)
        if(Math.random()<.25)sparks(p,3,13)
      }
      if(b.age>=b.smoke){
        b.smoke=b.age+rand(.34,.51)
        puff(b.p,new THREE.Vector3(6,rand(18,26),-2),rand(9,15),3.4,.017,.85*f,.23,1.58)
      }
    }
  }
  function trail(a,b,missile=false,rail=false,flight){
    const d=a.distanceTo(b)
    if(d<.001)return
    const axis=b.clone().sub(a).normalize()
    const exhaust=b.clone().addScaledVector(axis,missile?-.96:0)
    const tail=exhaust.clone().addScaledVector(axis,missile?-7.7:rail?-15:-8.6)
    const color=rail?0x71ceff:0xff9a35
    const core=rail?new THREE.Color(1.1,2.5,5.7):new THREE.Color(3,1,.17)
    streak(tail,exhaust,missile?1.72:2.25,color,missile?.061:.105)
    streak(tail,exhaust,missile?.76:.98,core,missile?.048:.077)
    streak(exhaust,exhaust,missile?3.28:3.95,core,missile?.06:.09)
    // Sample the wake at fixed distances. At 144 Hz, emitting once per
    // frame exhausted the smoke budget before a salvo reached its target.
    const spacing=missile?.82:1.72
    let at=flight.nextPuff??0
    for(;at<d;at+=spacing){
      const p=endPoint.copy(a).addScaledVector(axis,at-(missile?1.36:0))
      const v=new THREE.Vector3().randomDirection().multiplyScalar(missile?1.37:.55)
      puff(p,v,missile?rand(2.15,3.54):rand(.58,.98),missile?rand(1.09,1.76):.46,.48,missile?.74:.36,.13)
    }
    flight.nextPuff=at-d
  }

  function updateClouds(dt) {
    camera.getWorldDirection(direction);
    for (let i = clouds.length - 1; i >= 0; i--) {
      const c = clouds[i];
      c.age += dt;
      if (c.age >= c.life) {
        clouds[i]=clouds[clouds.length-1]
        clouds.pop()
        recycled.push(c)
        continue
      }
      if (c.age < 0) continue;
      const delta = Math.min(c.age,dt);
      if(c.kind===skirt||c.kind===crest){
        // A low-pressure front rolls out first. The return flow climbs
        // behind it after the horizontal impulse has largely dissipated.
        const rising=c.kind===crest
        const damping=rising?1.94:1.52
        const attenuation=Math.exp(-damping*delta)
        c.p.addScaledVector(c.v,(1-attenuation)/damping)
        c.v.multiplyScalar(attenuation)
        if(rising){
          const lift=THREE.MathUtils.smoothstep(c.age,.16,.74)
          c.p.y+=delta*(.21+lift*c.size*.21)
          c.p.x+=delta*lift*.89
        }else{
          // Follow a broken curb or crater lip instead of extrapolating
          // one inclined contact normal across the entire street.
          if(c.age>=c.nextGrade){
            c.nextGrade=c.age+.105+c.seed*.04
            const grade=shafts.floorAt(c.p.x,c.p.z,c.p.y+1.55)
            if(Number.isFinite(grade))c.base=grade+.15
          }
          c.p.y+=clamp(c.base-c.p.y,-delta*8,delta*8)
        }
        c.depth=c.p.dot(direction)
        continue
      }
      const drag = Math.exp(-delta*2.75);
      c.p.addScaledVector(c.v,(1-drag)/2.75);
      c.v.multiplyScalar(drag);
      c.p.y = Math.max(c.base,c.p.y + delta * (c.kind===soot?2.21:c.heat > 0 ? 1.48 : .44));
      c.p.x += delta * .84;
      c.depth = c.p.dot(direction);
    }
    clouds.sort((a,b) => b.depth - a.depth);
    const {center, shape, state,drift} = smoke.data;
    let i = 0;
    for (const c of clouds) {
      if (c.age < 0) continue;
      const t = c.age / c.life;
      const rolling=c.kind===skirt,rising=c.kind===crest
      const size = c.size * (.19 + .57 * (1-Math.exp(-c.age*8)) + .8*t);
      const fade = (1 - THREE.MathUtils.smoothstep(t, rolling?.29:.16, 1)) * Math.min(1,c.age*(rising?5.4:22));
      const rise=rising?THREE.MathUtils.smoothstep(c.age,.17,1.22):0
      const depth=rising?.62+.66*rise:1
      center.setXYZ(i, c.p.x,c.p.y,c.p.z);
      shape.setXYZW(i, size,size*c.stretch*depth,c.spin*c.age+c.seed*tau,c.seed);
      if(avenue){
        const axis=c.axis
        drift.setXYZW(i,axis?.x??0,axis?.y??0,axis?.z??0,c.kind)
      }
      const heat=c.kind===flame?c.heat*(1-.46*t):c.heat*Math.exp(-c.age*3.85)
      state.setXYZW(i, c.opacity*fade,heat,c.ash,t);
      i++;
    }
    smoke.flush(i);
  }

  function updateLights(dt) {
    const {tail,head,tint,width} = lights.data;
    let n = 0;
    for (let i = streaks.length - 1; i >= 0; i--) {
      const s = streaks[i];
      // Give even a short-lived flash its first drawn frame on slow hardware.
      s.age = s.drawn ? s.age + dt : 0
      s.drawn = true
      if (s.age >= s.life) { streaks.splice(i,1); continue; }
      if (s.v) {
        s.v.multiplyScalar(Math.exp(-dt * 1.85));
        s.v.y -= 12*dt;
        s.b.addScaledVector(s.v,dt);
        const floor=shafts.floorAt(s.b.x,s.b.z)+.04
        if (s.b.y < floor) { s.b.y = floor; s.v.y *= -.34; }
        s.a.copy(s.b).addScaledVector(s.v,-Math.min(.073,s.age+.014));
      }
      const fade = 1-s.age/s.life;
      tail.setXYZ(n,s.a.x,s.a.y,s.a.z);
      head.setXYZ(n,s.b.x,s.b.y,s.b.z);
      tint.setXYZW(n,s.rgb.r*2,s.rgb.g*2,s.rgb.b*2,Math.min(1,fade*1.6));
      width.setX(n,s.width*(s.v ? 1 : .14+.86*fade));
      n++;
    }
    lights.flush(n);
    if (!pendingFlash) flashLife = Math.max(0,flashLife - dt*2.8);
    pendingFlash = 0;
    flash.intensity = power * flashLife**3;
  }

  function updateFragments(dt) {
    for (const mesh of rubble) mesh.count = 0;
    for (let i = fragments.length-1; i >= 0; i--) {
      const f = fragments[i];
      f.age += dt;
      if (f.age >= f.life) { fragments.splice(i,1); continue; }
      const {p,v,scale,kind} = f;
      if(f.rest&&p.y-scale.z>shafts.floorAt(p.x,p.z)+.05)f.rest=false
      if (!f.rest) {
        v.y -= 12*dt;
        p.addScaledVector(v,dt);
        f.phase += f.spin * dt;
        const floor=scale.z+shafts.floorAt(p.x,p.z)
        if (p.y <= floor && v.y < 0) {
          p.y = floor;
          // Use the measured first hard contact, including the floor of
          // an excavated crater. No extra collision query or rigid body.
          if(avenue&&!kind&&v.y< -5.6&&contactBudget>=1&&scale.x>.145){
            contactBudget--
            const earth=shafts.contains(p.x,p.z)&&floor<-.18
            const width=clamp(-v.y*scale.x*.72,.72,2.24)
            puff(p,new THREE.Vector3(v.x*.4,Math.min(3,-v.y*.21),v.z*.4),
              width,.52+width*.14,earth?.22:.36,.43,0,.54,0,earth?soil:cement)
          }
          v.y *= -.26;
          v.x *= .64;
          v.z *= .64;
          f.spin *= .6;
          f.rest = v.y < .55;
        }
      }
      dummy.position.copy(p);
      dummy.rotation.set(f.rest ? Math.PI/2 : f.phase*.55, f.rest ? 0 : f.phase, f.phase*.82);
      dummy.scale.copy(scale).multiplyScalar(Math.min(1,f.life-f.age));
      dummy.updateMatrix();
      const mesh = rubble[kind];
      mesh.setMatrixAt(mesh.count,dummy.matrix);
      mesh.setColorAt(mesh.count++,f.color);
    }
    for (const mesh of rubble) {
      mesh.visible = mesh.count > 0;
      if (!mesh.visible) continue;
      mesh.instanceMatrix.needsUpdate = mesh.instanceColor.needsUpdate = true;
    }
  }

  function update(dt) {
    landings?.step(dt)
    contactBudget=Math.min(7,contactBudget+dt*17)
    dustBudget = Math.min(32,dustBudget+dt*42);
    chipBudget = Math.min(150,chipBudget+dt*210);
    burn(dt)
    updateClouds(dt);
    updateLights(dt);
    updateFragments(dt);
  }

  function reset() {
    landings?.reset()
    recycled.push(...clouds)
    burning.length = clouds.length = streaks.length = fragments.length = 0;
    flashLife = pendingFlash = 0;
    dustBudget = 32;
    contactBudget=7
    chipBudget = 150;
    audio.stop();
    update(0);
  }

  return { contactDust:landings?.hit,dustEvents:landings?.counts,kinetic,audio,update, reset, blast, cutting, armorHit, vent, dust, towerDust, floorDust, chips, beam, lance, ignite, trail, launch, cue: audio.play, unlock: audio.unlock, mute: audio.mute };
}
