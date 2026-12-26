import {suspension} from './suspension.js'
import * as THREE from 'three';
import {makeStride} from './stride.js'
import {openFoundry} from './foundry.js'
import {damageFinish} from './battle-wear.js'

const PI = Math.PI;
const TAU = PI * 2;
const { sin, cos } = Math;
const vec = (x, y, z) => new THREE.Vector3(x, y, z);
const axisZ = vec(0, 0, 1);
const sides = [-1, 1];

function joint(parent, name, x = 0, y = 0, z = 0) {
  const node = new THREE.Group();
  node.name = name;
  node.position.set(x, y, z);
  parent.add(node);
  return node;
}

let workshop
export async function loadTitan(){
  workshop=await openFoundry()
}

// Shared by the permanent chassis and all detachable fittings. The last
// two components are physical distances to a rolled edge, in local units.
// Dark gaskets, painted steel and lathed surfaces respond differently to
// the same light. The edge mask doesn't trace triangulation diagonals.
class Armour extends THREE.MeshStandardMaterial {
  onBeforeCompile(shader) {
    shader.vertexShader='attribute vec3 finish; varying vec3 vFinish;\n'+shader.vertexShader.replace(
      '#include <begin_vertex>', '#include <begin_vertex>\n vFinish=finish;')
    shader.fragmentShader='varying vec3 vFinish;\n'+shader.fragmentShader.replace(
      '#include <map_fragment>', `
        vec3 scan=texture2D(map,vMapUv).rgb;
        float grain=.52+.44*scan.r+.075*scan.g;
        float rust=smoothstep(.73,.98,scan.b);
        diffuseColor.rgb*=grain*mix(vec3(1.),vec3(.74,.65,.54),rust*.59);
      `).replace(
      '#include <metalnessmap_fragment>',`#include <metalnessmap_fragment>
        float polished = smoothstep(.65,.96,vFinish.x);
        float paint = smoothstep(.08,.32,vFinish.x)-polished;

        float dist = vFinish.y;
        float bevel = (1.0-smoothstep(.002,.021,dist))*smoothstep(.48,.94,grain);
        float scratch = (1.-smoothstep(.0,.058,dist))*smoothstep(.15,.44,1.-grain);
        float exposed = clamp((.26*bevel+.84*scratch+.45*rust*bevel)*paint,0.,1.);
        diffuseColor.rgb=mix(diffuseColor.rgb,vec3(.48,.50,.52),exposed);
        roughnessFactor=clamp(roughnessFactor + .146*(scan.g-.47) + .24*(1.-paint-polished) + .032*paint
           - .095*polished - exposed*.17, .23, .88);
        metalnessFactor=mix(.07,metalnessFactor*.92,paint);
        metalnessFactor=mix(metalnessFactor,.96,max(exposed,polished));
      `).replace('#include <opaque_fragment>',`
        // Warm reflected light on red oxide paint keeps the large moving
        // plates distinct against blue street lighting, even in shadow.
        float oxide=smoothstep(.09,.33,diffuseColor.r-diffuseColor.g*2.35)*paint;
        float rim=pow(1.-clamp(dot(normal,normalize(vViewPosition)),0.,1.),3.);
        outgoingLight+=diffuseColor.rgb*oxide*(.28+.16*rim);
        outgoingLight+=vec3(.055,.095,.14)*rim*(.12+.78*polished+.6*paint);
        #include <opaque_fragment>
      `)
    damageFinish(shader,this)
  }
}

export function surfaceType(paint) {
  if(paint===deep||paint===rubber||paint===0x19232b)return 0
  if(paint===titanium||paint===steel||paint===bronze||paint===0x81919a||
     paint===0xb5c3c9||paint===0xad6e40)return 1
  return .5
}

// Bake a rigid assembly into a single batch per finish. No per-bolt scene nodes.
// Loft rings can be offset, tapered and chamfered independently at every station.
class Assembly {
  constructor(node, materials) {
    this.node = node;
    this.materials = materials;
    this.batches = new Map();
    this.frame = new THREE.Matrix4();
  }

  place(x, y, z, rx, ry, rz, draw) {
    const old = this.frame;
    const local = new THREE.Matrix4().makeRotationFromEuler(new THREE.Euler(rx, ry, rz));
    this.frame = old.clone().multiply(local.setPosition(x, y, z));
    draw();
    this.frame = old;
  }

  select(paint) {
    const finish = paint < 0 ? 'lamp' : 'metal';
    if (!this.batches.has(finish)) this.batches.set(finish, { position: [], color: [], uv: [], finish: [] });
    this.out = this.batches.get(finish);
    this.finish=surfaceType(paint)
    this.paint = new THREE.Color(Math.abs(paint));
  }

  triangle(p, q, r, shade = 1, edges=null) {
    const { position, color, uv, finish } = this.out;
    const u = q.clone().sub(p), v = r.clone().sub(p);
    const normal = u.cross(v).normalize();
    const top = Math.abs(normal.y) > .69;
    const side = !top && Math.abs(normal.x) > .69;
    const light = shade * (.89 + .11 * normal.y);
    let i=0
    for (const t of [p, q, r]) {
      position.push(t.x, t.y, t.z);
      finish.push(this.finish,edges?edges[i++]:1,edges?edges[i++]:1)
      color.push(this.paint.r * light, this.paint.g * light, this.paint.b * light);
      uv.push((side ? t.z : t.x) * .71, (top ? t.z : t.y) * .71);
    }
  }

  // Cross sections ordered bottom to top. The winding in XZ faces -Y.
  plate(paint, rows) {
    this.select(paint);
    const rings = rows.map(([y, width, depth, x = 0, z = 0, bevel = .18]) => {
      const a = width * .5, b = depth * .5, c = Math.min(a, b) * bevel * 2;
      return [[-a + c,-b],[a - c,-b],[a,-b + c],[a,b - c],[a - c,b],[-a + c,b],[-a,b - c],[-a,-b + c]]
        .map(([dx, dz]) => vec(x + dx, y, z + dz).applyMatrix4(this.frame));
    });
    for (let i = 0; i < rings.length - 1; i++) {
      const a = rings[i], b = rings[i + 1];
      for (let j = 0; j < 8; j++) {
        const k = (j + 1) % 8;
        const shade = j % 2 ? 1.11 : 1;
        const h = a[j].distanceTo(b[j]), w=a[j].distanceTo(a[k])
        if(w>.12 && h>.095) {
          this.triangle(a[j], b[j], a[k], shade,[0,0,0,h,w,0]);
          this.triangle(a[k], b[j], b[k], shade,[0,h,w,0,0,0]);
        } else {
          this.triangle(a[j], b[j], a[k], shade)
          this.triangle(a[k], b[j], b[k], shade)
        }
      }
    }
    const a = rings[0], b = rings.at(-1);
    for (let i = 1; i < 7; i++) {
      this.triangle(a[0], a[i], a[i + 1]);
      this.triangle(b[0], b[i + 1], b[i]);
    }
  }

  // Elliptical armour shells. Each station controls the sweep, the shoulder
  // ridge and its own offset, producing overlapping cast sections.
  shell(paint, rows, n = 16) {
    this.select(paint);
    const rings = rows.map(([y, w, d, x = 0, z = 0, tilt = 0]) =>
      Array.from({length:n}, (_,i) => {
        const a = TAU * i/n;
        return vec(x + .5*w*cos(a), y + tilt*cos(a), z + .5*d*sin(a)).applyMatrix4(this.frame);
      }));
    for (let i=0; i<rings.length-1; i++) {
      const bottom = rings[i], top = rings[i+1];
      for (let j=0; j<n; j++) {
        const k = (j+1)%n;
        this.triangle(bottom[j],top[j],bottom[k]);
        this.triangle(bottom[k],top[j],top[k]);
      }
    }
    const base = rings[0], cap = rings.at(-1);
    for (let i=1; i<n-1; i++) {
      this.triangle(base[0],base[i],base[i+1]);
      this.triangle(cap[0],cap[i+1],cap[i]);
    }
  }

  panel(paint, x, y, z, w, h, d, bevel = .1) {
    const e = Math.min(w, h, d) * bevel;
    const ring = (at, cut) => [at, w - cut, d - cut, x, z, bevel];
    const a = y - h / 2, b = y + h / 2;
    if (e < .018) this.plate(paint, [ring(a, 0), ring(b, 0)]);
    else this.plate(paint, [ring(a, 2 * e), ring(a + e, 0), ring(b - e, 0), ring(b, 2 * e)]);
  }

  // Axial profile is a list of [distance along local +Z, radius]. An inward
  // return along the profile produces open exhaust bells with a visible bore.
  turn(paint, x, y, profile, count = 16) {
    this.select(paint);
    const rings = profile.map(([z, r]) => Array.from({ length: count }, (_, i) => {
      const a = TAU * (i + .5) / count;
      return vec(x + r * cos(a), y + r * sin(a), z).applyMatrix4(this.frame);
    }));
    for (let k = 1; k < rings.length; k++) {
      const a = rings[k - 1], b = rings[k];
      for (let i = 0; i < count; i++) {
        const j = (i + 1) % count;
        if (profile[k - 1][1]) this.triangle(a[i], a[j], b[i]);
        if (profile[k][1]) this.triangle(a[j], b[j], b[i]);
      }
    }
  }

  rod(paint, from, to, radius, n = 10) {
    const p = vec(...from), d = vec(...to).sub(p);
    const length = d.length(), old = this.frame;
    const rotation = new THREE.Quaternion().setFromUnitVectors(axisZ, d.normalize());
    this.frame = old.clone().multiply(new THREE.Matrix4().makeRotationFromQuaternion(rotation).setPosition(p));
    this.turn(paint, 0, 0, [[0,0],[0,radius],[length,radius],[length,0]], n);
    this.frame = old;
  }

  cable(paint, radius, points) {
    const curve = new THREE.CatmullRomCurve3(points.map(p => vec(...p)));
    const geometry = new THREE.TubeGeometry(curve, 12, radius, 6);
    const attr = geometry.attributes.position;
    this.select(paint);
    const v = i => new THREE.Vector3().fromBufferAttribute(attr, geometry.index.getX(i)).applyMatrix4(this.frame);
    for (let i = 0; i < geometry.index.count; i += 3) this.triangle(v(i), v(i + 1), v(i + 2));
    geometry.dispose();
  }

  bake() {
    for (const [finish, data] of this.batches) {
      const geo = new THREE.BufferGeometry();
      for (const [key, values] of Object.entries(data)) {
        geo.setAttribute(key, new THREE.Float32BufferAttribute(values, key === 'uv' ? 2 : 3));
      }
      geo.computeVertexNormals();
      geo.computeBoundingSphere();
      const part = new THREE.Mesh(geo, this.materials[finish]);
      part.name = this.node.name + '/' + finish;
      part.castShadow = part.receiveShadow = finish === 'metal';
      this.node.add(part);
    }
    this.batches.clear();
  }
}

const gun = 0x647985, deep = 0x141d24, rubber = 0x2a323a, steel = 0x8e9da9;
const titanium = 0xb9c2c6, bronze = 0x9f6842;

function auger(b, { trim }) {
  // Local -Z is the bore axis. The apex stays fixed while the spindle turns.
  b.turn(0x465262,0,0,[[-8.40,0],[-1.26,2.29],[-1.10,2.26],[-.95,2.08],[-.95,0]],64);
  b.turn(gun,0,0,[[-1.28,2.30],[-1.19,2.43],[-1.06,2.43],[-.95,2.34],[-.90,1.79],[-.83,1.48],[-.83,0]],48);
  b.turn(-0x21ffe1,0,0,[[-1.15,2.44],[-1.09,2.44],[-1.06,2.40]],48);
  b.turn(trim,0,0,[[-.99,2.32],[-.93,2.27],[-.90,2.06],[-.94,1.98]],48);
  for(let i=0;i<20;i++) {
    b.place(0,0,0,0,0,i*PI/10,()=>{
      b.panel(i%5===0 ? trim : steel,0,1.88,-.885,.19,.32,.15);
      b.panel(-0x37ffd6,0,1.92,-.789,.09,.19,.046);
    });
  }
  // Sweep an asymmetric carbide edge and a recessed plasma channel along
  // one conical helix. Shared stations keep the ridge continuous to the nose.
  const finish = [deep,0x272934,0x878b92,0xc5cbd1,0x4e525a,-0x1da99a,0x242433];
  const profile = [[-.58,-.04],[-.46,.015],[-.32,.28],[-.122,.36],[.03,.378],[.094,.20],[.132,.18],[.21,-.04]];
  let previous;
  for (let i=0;i<=400;i++) {
    const u=i/400, angle=TAU*(3.92*u+.79*u*u);
    const z=-1.59-6.81*u;
    const taper=(1-u)**.78;
    const row=profile.map(([offset,relief])=>{
      const depth=z+offset*taper;
      const r=(8.4+depth)*2.29/7.14+relief*taper;
      return vec(cos(angle)*r,sin(angle)*r,depth);
    });
    if (previous) for (let k=0;k<finish.length;k++) {
      b.select(finish[k]);
      b.triangle(previous[k],row[k],previous[k+1],1.29);
      if (i<400) b.triangle(previous[k+1],row[k],row[k+1],1.29);
    }
    previous=row;
  }
}

export function makeTitan(enemy = false) {
  const colors = {trim:enemy ? 0xffaf71 : 0x956136}
  const map = workshop.map;
  const materials = {
    metal: new Armour({vertexColors:true,map,roughness:.37,metalness:.72,bumpMap:map,bumpScale:.014}),
    lamp: new THREE.MeshBasicMaterial({vertexColors:true,color:new THREE.Color().setScalar(enemy?5.2:3.35)}),
  };
  const root = new THREE.Group();
  root.name = enemy ? 'ZH-07' : 'ZH-01';
  const upper = joint(root,'Upper');
  const parts = {};
  for (const id of ['Core','Head','ArmL','ArmR','Cannon','Legs']) {
    parts[id] = joint(id==='Legs' ? root : upper, id);
    parts[id].userData.part = id;
  }
  function build(node, draw) {
    const b = new Assembly(node, materials);
    draw(b);
    b.bake();
  }
  const cast=(parent,id,name)=>workshop.attach(parent,id,materials,enemy,name)
  cast(parts.Head,'Skull')
  cast(parts.Core,'Body')
  cast(parts.Legs,'Basin')
  const limbs=sides.map(s=>{
    const side=s<0?'L':'R'
    const arm=parts['Arm'+side]
    arm.position.set(1.696*s,6.452,0)
    const elbow=joint(arm,'Elbow',.16*s,-1.43,.115)
    const hip=joint(parts.Legs,'Hip',.88*s,4.43,0)
    hip.userData.part='Leg'+side
    const knee=joint(hip,'Knee',0,-2.07,0)
    const ankle=joint(knee,'Ankle',0,-2.05,0)
    ankle.userData.part='Foot'+side
    cast(arm,'Upper'+side)
    cast(elbow,'Fore'+side)
    cast(hip,'Femur'+side)
    cast(knee,'Calf'+side)
    cast(ankle,'Foot'+side)
    cast(elbow,s<0?'Coupling':'Rifle',s<0?'Collar':'Emitter')
    const base=joint(parts.Cannon,'Pivot'+side,1.17*s,7.451,.57)
    cast(base,'Mount'+side)
    return {arm,elbow,hip,knee,ankle,s,base}
  })
  const carrier=joint(limbs[1].base,'Turret')
  const breech=joint(carrier,'Breech')
  cast(breech,'Gun')
  const bore=joint(breech,'Muzzle',0,0,-5.416)
  const rack=joint(limbs[0].base,'Rack')
  cast(rack,'Cells')
  const drill=joint(limbs[0].elbow,'Cutter',-.252,-1.642,-1.06)
  // Fixed spindle. Both the bay and the battlefield use this geometry.
  drill.scale.set(.79,.79,1)
  build(drill,b=>{
    b.turn(deep,0,0,[[-1.23,1.54],[-.88,1.73],[-.72,1.63],[-.54,1.10],[-.37,1.02],[.02,.85],[.18,.74],[.18,0]],32);
    b.turn(steel,0,0,[[-.87,1.75],[-.78,1.79],[-.71,1.71],[-.61,1.32]],32);
    b.turn(-0x00eaff,0,0,[[-.65,1.42],[-.60,1.39],[-.57,1.22]],32);
    for(let k=0;k<12;k++) {
      b.place(0,0,0,0,0,k*PI/6,()=>{
        b.rod(k%3===0?colors.trim:gun,[0,.74,.08],[0,1.53,-.72],.109,8);
        b.rod(titanium,[0,.86,-.02],[0,1.31,-.47],.117,8);
      });
    }
    b.turn(colors.trim,0,0,[[-.40,.85],[-.35,.92],[-.13,.92],[-.09,.85]],20);
  });
  const rotor = joint(drill,'Auger');
  build(rotor,b=>auger(b,colors));
  const edge = rotor.getObjectByName('Auger/metal');
  edge.material = materials.metal.clone();
  edge.material.metalness = .76;
  edge.material.roughness = .34;
  edge.material.emissive.setHex(0x0b141a);
  const channel = rotor.getObjectByName('Auger/lamp');
  channel.material = materials.lamp.clone();
  const pitchAxis = vec(0,0,-1), aim = vec(0,0,-1);
  const inverse = new THREE.Quaternion();
  let inclination = 0;
  const gait = parts.Legs
  const {Legs,...targets}=parts
  for(const {hip,ankle} of limbs){
    targets[hip.userData.part]=hip
    targets[ankle.userData.part]=ankle
  }
  function restoreParts(){
    for(const part of Object.values(parts))part.visible=true
    for(const {knee,ankle} of limbs)knee.visible=ankle.visible=true
  }
  let sink=0,bank=0,driveScale=1,legsLast=2,collapse=0

  // Mechanical witness marks survive on the attachment points after a module
  // is torn away. They share the core's transform, not the detached mesh.
  const scars = [];
  for (const [id,x,y,z] of [
    ['ArmL',-1.696,6.452,0], ['ArmR',1.696,6.452,0], ['Head',0,6.94,-.17],
    ['Cannon',1.17,7.24,.57], ['Cannon',-1.17,7.24,.57], ['LegL',0,-2.04,0], ['LegR',0,-2.04,0],
    ['FootL',0,-2.05,0], ['FootR',0,-2.05,0],
  ]) {
    const ankle=id.startsWith('Foot'),leg=id.startsWith('Leg')
    const scar = joint(ankle?targets[id].parent:leg?targets[id]:parts.Core,'Ruptured '+id,x,y,z);
    scar.rotation.y = id.startsWith('Arm') ? Math.sign(x)*PI/2 : 0;
    scar.rotation.x = ankle||leg ? PI/2 : id.startsWith('Arm') ? 0 : -PI/2;
    build(scar,b=>{
      b.turn(deep,0,0,[[-.12,.49],[.13,.47],[.16,.35],[.17,0]],12);
      for (let i=0; i<9; i++) {
        const a = TAU*i/9;
        b.place(.30*cos(a),.30*sin(a),.13,.1*sin(i),.4*cos(i),a,()=>{
          b.rod(i%3 ? gun : bronze,[0,0,0],[.07,0,.15+.06*cos(i)],.069,6);
          b.rod(i%3 ? steel : -0xff4306,[.07,0,.15+.06*cos(i)],[.08,0,.18+.06*cos(i)],.044,6);
        });
      }
      for(let s of sides) b.cable(rubber,.044,[[s*.20,.07,.09],[s*.17,.27,.41],[s*.21,.09,.59],[s*.28,-.10,.67]]);
    });
    scars.push({scar,part:leg?targets[id].getObjectByName('Knee'):targets[id]});
  }
  const walker=makeStride(root,gait,limbs)
  let phase = 0, time = 0, stride = 0, dig = 0;
  let twist=0, raise=0, brace=0, guard=0, kick=0, slide=0
  const dampers=suspension(root)
  let shieldImpact=false, shockAge=1, impulse=0, sideHit=0, push=0, stagger=0, footfall=0, lateralHit=0
  const localImpact=vec(0,0,0)
  function strike(point,amount,id,guarded,incoming){
    const local=root.worldToLocal(point.clone())
    const strength=THREE.MathUtils.clamp(.26+amount/62,.25,1.16)*(guarded?.49:1)
    if(shockAge<.058&&strength<=impulse)return
    impulse=strength;shockAge=0;shieldImpact=guarded
    if(incoming)localImpact.copy(incoming).applyQuaternion(inverse.copy(root.quaternion).invert())
    else localImpact.set(-local.x,0,-local.z)
    localImpact.y=0
    if(localImpact.lengthSq()<.001)localImpact.z=1
    localImpact.normalize()
    dampers.strike(local,localImpact,amount,guarded,id)
    push=localImpact.z
    lateralHit=localImpact.x
    sideHit=THREE.MathUtils.clamp((local.x*push-local.z*lateralHit)/2.25,-1,1)
  }
  function update(dt, moving=false, drilling=false, recoil=0, tilt=0, action=null) {
    const tracking=action&&!drilling
    const turnRate=dt>0&&dt<1?THREE.MathUtils.clamp((root.rotation.y-(root.userData.lastYaw??root.rotation.y))/dt,-2.4,2.4):0
    if(dt>0)root.userData.lastYaw=root.rotation.y
    const twistGoal=tracking ? THREE.MathUtils.clamp(action.yaw,-1.38,1.38)*.77 : 0
    const armShot=tracking&&action.arm
    const follow=tracking&&action.snap?1:1-Math.exp(-dt*14)
    twist+=(twistGoal-twist)*follow
    raise+=((armShot?1:0)-raise)*follow
    // The breech takes the impulse first. Torso and knee dampers carry the
    // load later, independent of whether the mount is locked on a target.
    const travel=action?.barrel?recoil:0
    slide=THREE.MathUtils.damp(slide,travel,travel>slide?69:14,dt)
    kick=THREE.MathUtils.damp(kick,recoil,recoil>kick?69:18,dt)
    recoil=kick
    brace=THREE.MathUtils.damp(brace,recoil,recoil>brace?11:7.6,dt)
    guard=THREE.MathUtils.damp(guard,action?.guard?1:0,action?.guard?7.4:5.7,dt)
    if(dt>=1){
      twist=raise=brace=guard=phase=dig=inclination=stride=footfall=impulse=kick=slide=0;shockAge=1
    }
    dampers.advance(dt)
    const lift=action?.flight||0
    shockAge+=dt
    const frame=upper.userData.frame,low=frame==='heavy',lean=frame==='light'
    const shock=impulse*(1-Math.exp(-shockAge*28))*Math.exp(-shockAge*3.92)
    const flinch=shock*(1.26*Math.cos((shockAge-.10)*8.05))
    stagger=shock*(.25+1.24*Math.sin(Math.min(PI,shockAge*6.8)))
    const crouch=gait.userData.reverse?.33:low?.11:0
    footfall=0
    time += dt;
    for (const {scar,part} of scars) scar.visible = !part.visible;
    stride = THREE.MathUtils.damp(stride,moving?1:0,11,dt);
    dig = THREE.MathUtils.damp(dig,drilling?1:0,drilling?9:14,dt);
    inclination = THREE.MathUtils.damp(inclination,drilling ? THREE.MathUtils.clamp(tilt,-1,1) : 0,15,dt);
    const airborne=lift>0||drilling&&tilt!==0
    const supported=gait.visible&&!airborne&&!action?.recovery
    const [left,right]=limbs.map(({knee,ankle})=>Number(knee.visible&&ankle.visible))
    const legs=left+right
    if(legs!==legsLast||dt>=1){
      collapse=0;legsLast=legs
      if(legs===2){sink=bank=0;driveScale=1}
    }
    collapse+=dt
    const loss=THREE.MathUtils.smoothstep(collapse,0,legs?.32:.48)
    const settle=THREE.MathUtils.smoothstep(collapse,.32,.83)
    driveScale=legs===1?.1+.9*settle:legs===2?1:0
    const shinSupport=limbs.some(l=>l.knee.visible)
    sink=legs===2?0:legs===1?loss*(.92-.29*settle):sink+((shinSupport?.44:1.88)-sink)*Math.min(1,dt*loss*19)
    bank=THREE.MathUtils.damp(bank,(right-left)*loss*(.21-.126*settle),11,dt)
    gait.position.x=(supported?dampers.lateral.x:0)-(right-left)*.55*settle
    gait.position.z=supported?dampers.longitudinal.x:0
    const extend=walker.advance(dt,moving,airborne,supported?dampers:null)
    phase=airborne?phase+dt*5.4:walker.phase
    footfall=walker.contact
    const transfer = cos(phase)*stride;
    const compression = (.5-.5*cos(2*phase-.46))*stride;
    const getUp=action?.recovery?THREE.MathUtils.smoothstep(action.recovery,0,.145)*(1-THREE.MathUtils.smoothstep(action.recovery,.34,1.12)):0
    // Reserve at least 2.91 units between the hip and planted ankle.
    // Landing and the damage flinch can otherwise stack beyond 90 degrees.
    const demand = .76*getUp+.32*guard+dampers.squat.x+.24*lift+extend+.265*brace + .10*raise + .14*compression + (.28-.14*inclination)*dig + .52*stagger+crouch;
    const plunge=action?.plunge||0
    const dip=.56*plunge+(legs===0?sink:legs===1?sink+Math.min(.35,demand*.47):action?.recovery?Math.min(demand,(3.94-2.92)*gait.scale.y-.076/root.scale.x):demand)
    // Keep the pelvis over the planted foot. A narrow waist swings against the
    // direction of the step, while the sight stays nearly level.
    gait.position.y = -dip;
    upper.position.y = (low?0:lean?.042:.028) + .016*sin(time*1.25) - dip - .052*recoil;
    upper.position.x = -.19*transfer-.14*raise+(.19*lateralHit+.08*sideHit)*flinch+gait.position.x;
    upper.position.z = .43*brace+.17*push*flinch+gait.position.z+(lean?.36:low?.135:.17);
    upper.rotation.x = (lean?-.085:low?-.036:-.044)-.09*stride-(.11-.15*inclination)*dig+.082*recoil+.126*brace+.09*push*flinch;
    upper.rotation.y = twist+.087*sin(phase-.28)*stride-.115*sideHit*flinch-.075*brace;
    upper.rotation.z = .032*transfer+(.064*sideHit-.08*lateralHit)*flinch+.052*brace;
    upper.rotation.x-=.132*getUp+.46*plunge
    upper.position.z-=1.84*plunge
    upper.rotation.z+=.14*plunge
    root.userData.steer=THREE.MathUtils.damp(root.userData.steer||0,turnRate,10,dt)
    upper.rotation.z+=.034*root.userData.steer
    upper.rotation.y+=.085*root.userData.steer
    upper.rotation.y-=.23*plunge
    upper.rotation.x+=dampers.pitch.x-.17*lift
    upper.rotation.y+=dampers.yaw.x+.21*lift
    upper.rotation.z+=dampers.roll.x+bank
    if(action?.smash){
      const {wind,drive}=action.smash
      upper.rotation.y+=-.28*wind+.86*drive
      upper.rotation.x+=.12*wind-.29*drive
      upper.position.y-=.38*drive
    }
    if(action?.rush)upper.rotation.x-=.23*action.rush
    // Pivot the cuirass around the hip ring, not the street origin.
    upper.position.x+=4.43*(dampers.roll.x+bank)
    upper.position.z-=4.43*dampers.pitch.x
    parts.Head.rotation.y = (twist-upper.rotation.y)*.7;
    carrier.rotation.order='YXZ'
    if(tracking&&!armShot){
      const a=action.yaw,p=action.pitch
      aim.set(-sin(a)*cos(p),sin(p),-cos(a)*cos(p))
        .applyQuaternion(inverse.copy(upper.quaternion).invert()).divide(upper.scale).normalize()
      carrier.rotation.y=THREE.MathUtils.clamp(Math.atan2(-aim.x,-aim.z),-1.06,1.06)
      carrier.rotation.x=THREE.MathUtils.clamp(Math.asin(aim.y)+.07*slide,-1.39,1.35)
    }else carrier.rotation.set(.131+.08*dig+(lean?.137:0),0,0,'YXZ')
    // Only a fired shoulder barrel recoils. A laser on the forearm and a
    // missile from the opposite rack must not drive the unused cannon.
    breech.position.z=1.26*slide
    rack.rotation.order='YXZ'
    rack.rotation.y = carrier.rotation.y
    rack.rotation.x = tracking&&action.rack?carrier.rotation.x:.24+.08*dig;
    const thrust=action?.thrust??0

    rotor.rotation.z = (rotor.rotation.z + dt*(moving?15:6+16*thrust)*dig) % TAU;
    const pulse = .5+.5*sin(time*(moving?22:10));
    channel.material.color.setScalar(.06+dig*(1.18+2.12*pulse+(moving ? .65 : 0)));
    edge.material.emissiveIntensity = .47+.38*pulse;
    walker.solve(dip)
    for (const {arm,elbow,hip,knee,ankle,s} of limbs) {
      if(!knee.visible)hip.rotation.set(legs?-.32-.09*sin(phase)*stride:-.14,0,s*.09,'ZXY')
      if(lift&&knee.visible){
        const fold=lift*(.41+.18*s)
        hip.rotation.x+=fold
        hip.rotation.z+=s*.19*lift
        knee.rotation.x-=fold*1.47
        ankle.rotation.x+=.32*lift
      }
      const swing=s*sin(phase)*stride
      const deflect=(s<0?dampers.left:dampers.right).x
      const cutting = s<0 ? dig : 0;
      arm.rotation.x = deflect+lift*(.36+s*.49)+(lean?-.35:low?-.161:-.211)-.4*swing*(1-cutting)+(.236+.098*inclination)*cutting+.53*flinch*push*(s*sideHit>0?1:.52);
      arm.rotation.z = s*(.095+.66*lift+Math.abs(deflect)*.44+.112*cutting+.27*stagger+(lean?.12:0));
      elbow.rotation.set((lean?.47:low?.237:.29) + .14*swing*(1-cutting) + (.142+.076*inclination)*cutting,0,0)
      elbow.rotation.x+=.52*lift-.47*deflect
      if(plunge){
        arm.rotation.x+=plunge*(s<0?.52:-.86)
        arm.rotation.z+=plunge*s*.26
        elbow.rotation.x+=plunge*(s<0?-.35:.7)
      }
      if(s<0){
        if(thrust){
          arm.rotation.x=THREE.MathUtils.lerp(arm.rotation.x,low?.60:1.11,thrust)
          arm.rotation.z-=.14*thrust
          elbow.rotation.x=THREE.MathUtils.lerp(elbow.rotation.x,low?.72:1.19,thrust)
        }
        const shield=elbow.getObjectByName('shield/metal')
        arm.rotation.y=0
        if(shield?.visible){
          // Fold across the chest. Decouple wrist pitch from stride so the
          // plate stays upright while the shoulder and knees take the load.
          const load=shieldImpact?flinch:0
          arm.rotation.x+=.19+.45*guard-.25*load+.29*swing
          arm.rotation.z+=-.06+.34*guard
          arm.rotation.y=-.18*guard
          elbow.rotation.x=-arm.rotation.x+.06-.152*guard+.13*load
          elbow.rotation.y=.10-.38*guard
          shield.rotation.set(-.085+.17*load,1.26*(1-guard),-.05-.08*guard,'YXZ')
          shield.quaternion.premultiply(inverse.copy(arm.quaternion).invert())
          shield.quaternion.premultiply(inverse.copy(elbow.quaternion).invert())
        }
      }
      if(s>0&&action?.smash){
        const {wind,drive}=action.smash
        arm.rotation.x+=1.68*wind+.53*drive
        arm.rotation.z+=.19*wind-.33*drive
        elbow.rotation.x+=.31*wind-.09*drive
      }
      if(s>0&&raise>.001){
        arm.rotation.x+=raise*(.89+.18*recoil)
        arm.rotation.z+=.13*raise
        const pitch=armShot?action.pitch:0, yaw=armShot?action.yaw:twist
        aim.set(-sin(yaw)*cos(pitch),sin(pitch),-cos(yaw)*cos(pitch))
          .applyQuaternion(inverse.copy(upper.quaternion).invert()).divide(upper.scale)
          .applyQuaternion(inverse.copy(arm.quaternion).invert()).divide(arm.scale).normalize()
        elbow.quaternion.slerp(inverse.setFromUnitVectors(pitchAxis,aim),raise)
      }
    }
    // Remove the torso sway and shoulder twist from the commanded direction.
    // Respect the upper body's nonuniform scale so level drilling stays level.
    const pitch = action?.borePitch??inclination * .892;
    aim.set(-.85,-.16,-1).normalize().lerp(
      vec(.334-.149*Math.abs(inclination),sin(pitch)+.026,-cos(pitch)).normalize(),dig).normalize()
    if(action?.entryAxis)aim.lerp(action.entryAxis,action.align).normalize()
    if(thrust){
      // Aim from the actual wrist. Keep the tool clear of the head even
      // when the victim is directly over the bore.
      const wrist=root.worldToLocal(limbs[0].elbow.localToWorld(drill.position.clone()))
      const reach=THREE.MathUtils.clamp(action.reach+wrist.z,1.35,6.5)
      const x=-wrist.x
      const y=Math.sqrt(Math.max(1,8.4**2-reach**2-x*x))
      aim.lerp(vec(x,y,-reach).normalize(),thrust).normalize()
    }
    aim
      .applyQuaternion(inverse.copy(upper.quaternion).invert()).divide(upper.scale)
      .applyQuaternion(inverse.copy(limbs[0].arm.quaternion).invert()).divide(limbs[0].arm.scale)
      .applyQuaternion(inverse.copy(limbs[0].elbow.quaternion).invert()).normalize();
    drill.quaternion.setFromUnitVectors(pitchAxis,aim);
    // A narrower light chassis must not shear the cutter as it swings.
    if(upper.scale.x!==1||upper.scale.z!==1){
      const hinge=limbs[0].elbow
      const anchor=root.worldToLocal(hinge.localToWorld(drill.position.clone()))
      const direction=aim.applyQuaternion(hinge.quaternion).applyQuaternion(limbs[0].arm.quaternion)
        .multiply(upper.scale).applyQuaternion(upper.quaternion).normalize()
      const inverseParent=hinge.matrixWorld.clone().invert().multiply(root.matrixWorld)
      drill.matrixAutoUpdate=false
      drill.matrix.compose(anchor,inverse.setFromUnitVectors(pitchAxis,direction),drill.scale).premultiply(inverseParent)
      drill.matrixWorldNeedsUpdate=true
    }else drill.matrixAutoUpdate=true
  }
  update(0);
  function support(kind){
    const pivot=kind==='rack'?rack:kind==='beam'||kind==='salvo'?limbs[1].elbow:carrier
    return pivot.getWorldPosition(new THREE.Vector3())
  }
  function port(kind,index=0){
    if(kind==='beam')return limbs[1].elbow.localToWorld(vec(.29,-1.22,-4.103))
    if(kind==='salvo')return limbs[1].elbow.localToWorld(vec(.54+(index%2-.5)*.46,-1.09+(.5-Math.floor(index/2))*.46,-2))
    if(kind==='rack')return rack.localToWorld(vec((index%2-.5)*.471,(1-Math.floor(index/2)%3)*.366+.062,-1.52))
    if(kind==='pod')return (index%2?rack:breech).localToWorld(vec((Math.floor(index/2)%3-1)*.46,.45,-1.96))
    return bore.getWorldPosition(new THREE.Vector3())
  }
  return {root,parts,targets,restoreParts,get sink(){return sink},get driveScale(){return driveScale},port,support,strike,contact:dampers.contact,land:dampers.land,enemy,materials,
    paint:frame=>{if(!enemy)workshop.livery(root,frame)},
    get bracing(){return walker.bracing},get guard(){return guard},get stridePhase(){return phase},feet:limbs.map(l=>l.ankle),get footfall(){
    return footfall?limbs[footfall>0?1:0].ankle.localToWorld(vec(0,-.5,-.24)):null
  },muzzle:()=>bore.getWorldPosition(new THREE.Vector3()),update};
}
