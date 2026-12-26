import * as THREE from 'three';
import {avenue} from './avenue-light.js'

// Blurred skyline and cool sky for the painted armour, metalwork and water.
// This small equirectangular panorama is filtered once by the renderer.
export function reflections(sun) {
  const canvas = document.createElement('canvas');
  canvas.width = 256;
  canvas.height = 128;
  const ctx = canvas.getContext('2d');
  ctx.scale(.5,.5);
  const gradient = ctx.createLinearGradient(0, 0, 0, 256);
  for (const [t, colour] of [[0,'#151b37'],[.32,'#628bb1'],[.49,'#7897b3'],
    [.51,'#445473'],[.68,'#242d49'],[1,'#0d1017']]) gradient.addColorStop(t,colour);
  ctx.fillStyle = gradient;
  ctx.fillRect(0, 0, 512, 256);
  const x = (Math.atan2(sun.z, sun.x) / (2 * Math.PI) + .5) * 512;
  const y = (.5 - Math.asin(sun.y) / Math.PI) * 256;
  const glow = ctx.createRadialGradient(x,y,2,x,y,55);
  glow.addColorStop(0,'#ffffff');
  glow.addColorStop(.32,'#86c3ffbd');
  glow.addColorStop(1,'#87ccff00');
  ctx.fillStyle = glow;
  ctx.fillRect(0, 0, 512, 256);
  for (let u=0; u<512; u+=13) {
    const h = 36 + 26 * Math.sin(u * .414);
    ctx.fillStyle = '#0a1022';
    ctx.fillRect(u,138-h,10,h+6);
    ctx.fillStyle = '#627789';
    ctx.fillRect(u,138-h,2,h+6);
    ctx.fillStyle = u%4===0 ? '#ffaf5b' : u%3===0 ? '#34c9f2' : '#9ac4df';
    for(let row = 142-h; row<135; row+=5) ctx.fillRect(u+3,row,5,1);
  }
  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.mapping = THREE.EquirectangularReflectionMapping;
  return texture;
}

function noiseMap() {
  const size = 256;
  const texels = new Uint8Array(size * size);
  let state = 4821;
  for (let i=0; i<texels.length; i++) {
    state = (Math.imul(1664525,state) + 1013904223) >>> 0;
    texels[i] = state >>> 24;
  }
  const tex = new THREE.DataTexture(texels, size, size, THREE.RedFormat);
  tex.wrapS = tex.wrapT = THREE.RepeatWrapping;
  tex.minFilter = THREE.LinearMipmapLinearFilter;
  tex.magFilter = THREE.LinearFilter;
  tex.generateMipmaps = true;
  tex.needsUpdate = true;
  return tex;
}

function skyShell(sun,day=false) {
  const mat = new THREE.ShaderMaterial({
    side: THREE.BackSide, depthWrite: false,
    defines: day ? {SOUTH_STREET:1} : {},
    uniforms: {
      sunlight: {value:sun},
      noiseField: {value:noiseMap()},
      drift: {value:0},
    },
    vertexShader: `
      varying vec3 viewRay;
      void main(){
        viewRay = position;
        vec4 clip = projectionMatrix * vec4(mat3(viewMatrix) * position, 1.);
        gl_Position = clip.xyww;
      }`,
    fragmentShader: `
      varying vec3 viewRay;
      uniform vec3 sunlight;
      uniform sampler2D noiseField;
      uniform float drift;

      float field(vec2 p) {
        return texture2D(noiseField, p / 256.).r;
      }
      float mass(vec2 p) {
        mat2 rot = mat2(1.91, .76, -.76, 1.91);
        float v = .46 * field(p);
        p = rot*p+13.;
        v += .25 * field(p);
        p = rot*p+11.;
        v += .14 * field(p);
        p = rot*p+27.;
        v += .085 * field(p);
        p = rot*p;
        v += .043 * field(p);
        v += .022 * field(rot*p);
        return v;
      }

      void main(){
        vec3 d = normalize(viewRay);
        float above = max(0., d.y);
        float mu = clamp(dot(d, sunlight), 0., 1.);
        #ifdef SOUTH_STREET
        // Linear sky energy is shared with the filtered environment probe.
        // A lower-hemisphere ground return avoids blue light from below.
        vec3 horizon=vec3(.63,.762,.897);
        vec3 sky=mix(horizon,vec3(.058,.178,.414),1.-exp(-4.53*above));
        // Rounded cumulus with hazier lower edges. A finite deck distance
        // avoids long white ribbons at the skyline in street-level shots.
        vec2 weather=d.xz*(5.07/(above+.295))+vec2(drift,23.18);
        float coverage=mass(weather*.33+vec2(12.2,8.9));
        vec2 warp=vec2(field(weather*2.21),field(weather*2.21+21.));
        vec2 p=weather+.52*(warp-.5);
        float density=mass(p)*.79+.21*coverage;
        float cloud=smoothstep(.466,.607,density)*smoothstep(.023,.21,above);
        float shade=mass(p+sunlight.xz*.36);
        float scattering=clamp(.56+2.52*(density-shade),0.,1.);
        vec3 billow=mix(vec3(.295,.359,.452),vec3(1.29,1.264,1.21),scattering);
        float silver=pow(mu,15.)*(1.-smoothstep(.481,.67,density));
        sky=mix(sky,billow+.59*silver,cloud);
        sky+=vec3(1.,.917,.782)*(.36*pow(mu,7.)+.63*pow(mu,140.)
             +5.2*smoothstep(.99983,.99997,mu))*(1.-.84*cloud);
        sky=mix(vec3(.151,.131,.109),sky,smoothstep(-.19,.009,d.y));
        #else
        // The humid horizon catches more light than the zenith.
        vec3 mist = vec3(.055,.095,.153);
        vec3 zenith = vec3(.004,.011,.033);
        vec3 sky = mix(mist, zenith, 1.-exp(-4.8*above));
        vec3 cloudDeck = normalize(vec3(-.25,.47,-1.));
        float moon = max(0.,dot(d,cloudDeck));
        vec2 p = d.xz * (1.63/(above+.145)) + vec2(drift, 13.78);
        float density = mass(p);
        float light = clamp(.31+(density-mass(p+sunlight.xz*.32))*2.8,0.,1.);
        float edges = smoothstep(.27,.65,density);
        vec3 cloud = mix(vec3(.009,.016,.034), vec3(.064,.096,.15), light);
        sky = mix(sky,cloud,edges*smoothstep(.02,.28,above));
        sky += vec3(.055,.104,.158) * pow(moon,13.) * (1.-edges*.69);
        sky += vec3(.03,.052,.084)*pow(mu, 8.);
        #endif
        gl_FragColor = vec4(sky, 1.);
        #include <tonemapping_fragment>
        #include <colorspace_fragment>
      }`,
  });
  const mesh = new THREE.Mesh(new THREE.SphereGeometry(1,32,16), mat);
  mesh.frustumCulled = false;
  // Opaque city geometry already fills most pixels and rejects their sky work.
  mesh.renderOrder = 900;
  mesh.name = '珠江云层';
  return mesh;
}


// Rain is drawn in a moving volume around the camera. Keep it in world axes
// so the streaks maintain their direction even while the pilot turns.
function drizzle() {
  const geometry = new THREE.BufferGeometry();
  const count = 3900, positions = new Float32Array(count*6);
  const phases = new Float32Array(count*2);
  for (let i=0;i<count;i++) {
    const x = Math.random()*110-55;
    const y = Math.random()*58-29;
    const z = Math.random()*110-55;
    positions.set([x,y,z,x,y,z],i*6);
    phases.set([0,1],i*2);
  }
  geometry.setAttribute('position', new THREE.BufferAttribute(positions,3));
  geometry.setAttribute('tail', new THREE.BufferAttribute(phases,1));
  const shader = new THREE.ShaderMaterial({
    transparent:true, depthWrite:false, blending:THREE.AdditiveBlending,
    uniforms:{elapsed:{value:0}},
    vertexShader:`
      attribute float tail;
      uniform float elapsed;
      varying float a;
      void main(){
        vec3 size = vec3(110.,58.,110.);
        float speed = .85+.34*fract(position.x*7.3);
        vec3 wind = vec3(-4.5,-37.,2.5);
        vec3 drop = position+wind*elapsed*speed-cameraPosition;
        vec3 rel = mod(drop+size*.5,size)-size*.5;
        a = (1.-tail*.89)*smoothstep(1.2,6.,length(rel))*(1.-smoothstep(19.,54.,length(rel)));
        rel-=wind*tail*speed*.031;
        gl_Position=projectionMatrix*vec4(mat3(viewMatrix)*rel,1.);
      }`,
    fragmentShader:`
      varying float a;
      void main(){
        gl_FragColor=vec4(.36,.60,.84,.142*a);
        #include <tonemapping_fragment>
        #include <colorspace_fragment>
      }`
  });
  const streaks = new THREE.LineSegments(geometry,shader);
  streaks.frustumCulled=false;
  return streaks;
}

export function makeSky(scene, renderer) {
  const rig = new THREE.Group();
  rig.name = 'Daylight';
  scene.add(rig);
  // UE directional lights store the direction of propagation. In Three
  // the vector points back from the target to the source (X/Z/Y, metres).
  const az=70*Math.PI/180,el=41*Math.PI/180
  const direction = avenue?new THREE.Vector3(-Math.cos(az)*Math.cos(el),Math.sin(el),-Math.sin(az)*Math.cos(el)):new THREE.Vector3(60,80,40).normalize();
  const shell = skyShell(direction,avenue);
  const sun = avenue?new THREE.DirectionalLight(0xfff2e0,5.16):new THREE.DirectionalLight(0xa1c8e9,1.53);
  const fill = avenue?new THREE.HemisphereLight(0xc4dbff,0xffdec1,.49):new THREE.HemisphereLight(0xc2d8f5,0x897f77,.46);
  const rim = new THREE.DirectionalLight(0x9edbff,2.75);
  rim.position.set(-48,62,-66);
  const rain = avenue?null:drizzle();
  const amber = new THREE.DirectionalLight(0xff9e67,.6);
  amber.position.set(-72,18,42);
  if(avenue){
    const probe=new THREE.Scene()
    probe.add(shell)
    const generator=new THREE.PMREMGenerator(renderer)
    const daylightSky=generator.fromScene(probe,0,.1,20)
    generator.dispose()
    scene.environment=daylightSky.texture
    rig.add(shell,sun,sun.target,fill)
  }else{
    scene.environment=reflections(direction)
    rig.add(shell,sun,sun.target,fill,rim,amber,rain)
  }
  scene.background = new THREE.Color(avenue?0xd8ebf5:0x23384e);
  scene.fog = new THREE.FogExp2(avenue?0xc0d4e6:0x374c65,avenue?.00145:.00269);
  const daylight = avenue?.758:.96;
  scene.environmentIntensity = daylight;

  sun.castShadow = true;
  const span = avenue?131:145;
  const pixels = Math.min(avenue?4096:2048,renderer.capabilities.maxTextureSize);
  sun.shadow.mapSize.set(pixels,pixels);
  Object.assign(sun.shadow.camera,{
    left:-span, right:span, bottom:-span, top:span, near:4, far:420,
  });
  sun.shadow.camera.updateProjectionMatrix();
  sun.shadow.bias = avenue?-.000038:-.00019;
  sun.shadow.normalBias = avenue?.024:.045;
  // Snap the follow point on the light plane so a walk down the road does
  // not cause stationary edges to shimmer across the depth texture.
  const right = new THREE.Vector3().crossVectors(new THREE.Vector3(0,1,0),direction).normalize();
  const up = new THREE.Vector3().crossVectors(direction,right);
  const center = new THREE.Vector3();
  const texel = span*2/pixels;
  const axes = [right,up];
  function follow(dt, playerPosition) {
    scene.environmentIntensity = rig.visible ? daylight : .16;
    if (!rig.visible) return;
    shell.material.uniforms.drift.value += dt*(avenue?.006:.027);
    if(rain)rain.material.uniforms.elapsed.value += dt;
    if(avenue){
      // Both sidewalks and the far end of the avenue must stay inside the
      // light frustum for the full first-person sortie, including launch.
      center.set(-16+Math.sign(playerPosition.x+16)*Math.max(0,Math.abs(playerPosition.x+16)-76),
        30,271+Math.sign(playerPosition.z-271)*Math.max(0,Math.abs(playerPosition.z-271)-72))
    }else center.set(playerPosition.x, 34, playerPosition.z-42);
    for(const axis of axes) {
      const distance = axis.dot(center);
      center.addScaledVector(axis, Math.round(distance/texel)*texel-distance);
    }
    sun.position.copy(center).addScaledVector(direction,avenue?201:150);
    sun.target.position.copy(center);
  }
  follow(0, new THREE.Vector3(0,0,34));
  return follow;
}
