import * as T from 'three';
import {surfaceType} from './titan.js'

const defaults = {Head:'radar',Core:'heavy',Cannon:'siege',ArmL:'drill',ArmR:'beam',Legs:'braced'};
const fittings = new WeakMap();
const sides = [-1,1], pi = Math.PI;
const steel = 0x81919a, carbon = 0x19232b, gun = 0x445564, silver = 0xb5c3c9, brass = 0xad6e40;
const orange = 0xbb6b30, ivory = 0xced4d1, teal = 0x326263, blue = 0x3a5872, red = 0x963b2c;
const ice = -0x62cfff, gold = -0xffad54, green = -0x72ffd9;

// A fitting is baked per joint, not per fastener. Negative swatches mark lamps.
// All meshes use local coordinates so scaling, aiming and limb recoil stay on
// the original rig. No z-fighting replacement shells on top of inactive weapons.
function fit(parent, name, kit, draw) {
  const batches = new Map();
  const matrix = new T.Matrix4();
  function stamp(paint,geometry,x,y,z,rx=0,ry=0,rz=0,profile) {
    const key = paint < 0 ? 'lamp' : 'metal';
    if (!batches.has(key)) batches.set(key,{position:[],normal:[],color:[],uv:[],finish:[]});
    const data = batches.get(key), color = new T.Color(Math.abs(paint));
    const type=surfaceType(paint)
    const local=geometry.attributes.position
    for(let k=0;k<(geometry.index?.count??local.count);k++){
      const i=geometry.index?geometry.index.getX(k):k
      const edge=profile && Math.abs(local.getZ(i))>profile.half-.003 && profile.half>.024
      const bevel=edge&&Math.abs(geometry.attributes.normal.getZ(i))<.999
      data.finish.push(type,bevel?.004:1,1)
    }
    matrix.makeRotationFromEuler(new T.Euler(rx,ry,rz)).setPosition(x,y,z);
    geometry.applyMatrix4(matrix);
    const {position,normal} = geometry.attributes;
    for(let k=0;k<(geometry.index?.count ?? position.count);k++) {
      const i = geometry.index ? geometry.index.getX(k) : k;
      const nx=normal.getX(i), ny=normal.getY(i), nz=normal.getZ(i);
      const px=position.getX(i), py=position.getY(i), pz=position.getZ(i);
      data.position.push(px,py,pz);
      data.normal.push(nx,ny,nz);
      data.color.push(color.r,color.g,color.b);
      data.uv.push(Math.abs(nx)>.7 ? pz : px, Math.abs(ny)>.7 ? pz : py);
    }
    geometry.dispose();
  }

  // Extrude a tapered octagonal face. Slant narrows one end of a plate.
  function plate(c,x,y,z,w,h,d,rx=0,ry=0,rz=0,slant=0) {
    const a=w/2, b=h/2, m=Math.min(a,b)*.34, t=slant*a;
    const bevel=Math.min(.043,d*.18,m*.45);
    const s=new T.Shape();
    s.moveTo(-a+t+m,-b); s.lineTo(a-t-m,-b);
    s.lineTo(a-t,-b+m); s.lineTo(a,b-m); s.lineTo(a-m,b);
    s.lineTo(-a+m,b); s.lineTo(-a,b-m); s.lineTo(-a+t,-b+m); s.closePath();
    const g=new T.ExtrudeGeometry(s,{depth:d-2*bevel,bevelThickness:bevel,bevelSize:bevel,bevelSegments:1});
    g.translate(0,0,bevel-d/2);
    stamp(c,g,x,y,z,rx,ry,rz,{half:d/2});
  }
  function tube(c,x,y,z,r,length,rx=0,ry=0,rz=0,end=r,n=14) {
    const g = new T.CylinderGeometry(end,r,length,n);
    g.rotateX(pi/2);
    stamp(c,g,x,y,z,rx,ry,rz);
  }
  function vent(x,y,z,w,h,count,light,side=1) {
    plate(carbon,x,y,z,w,h,.07);
    for(let i=0;i<count;i++) plate(i===count-1?light:silver,x,y+h*((i+.5)/count-.5),z+side*.049,w*.82,h/count*.34,.034);
  }
  function launcher(x,y,z,r,rows,cols) {
    const w=cols*r*2.32,h=rows*r*2.32;
    plate(carbon,x,y,z,w+.13,h+.13,.18);
    for(let i=0;i<cols;i++) for(let j=0;j<rows;j++) {
      const px=x+(i-(cols-1)/2)*r*2.32,py=y+(j-(rows-1)/2)*r*2.32;
      tube(silver,px,py,z-.125,r,.12,0,0,0,r,8);
      tube(carbon,px,py,z-.20,r*.78,.055);
      tube((i+j)%2?orange:red,px,py,z-.29,.024,.19,0,0,0,r*.61);
    }
  }
  draw({plate,tube,vent,launcher,stamp});
  for(const [finish,attrs] of batches) {
    const geometry=new T.BufferGeometry();
    for(const [key,values] of Object.entries(attrs)) geometry.setAttribute(key,new T.Float32BufferAttribute(values,key==='uv'?2:3));
    geometry.computeBoundingSphere();
    const mesh=new T.Mesh(geometry,kit[finish]);
    mesh.name=name+'/'+finish;
    mesh.castShadow=mesh.receiveShadow=finish==='metal';
    parent.add(mesh);
    kit.meshes.push(mesh);
  }
}

function head(parent,choice,kit) {
  fit(parent,choice,kit,({plate,tube})=>{
    if(kit.frame==='medium'&&choice==='radar'){
      // Raised sensor brow with a recessed, continuous optical slit.
      plate(0x223b50,0,7.592,-1.203,1.198,.498,.447,-.128,0,0,.224)
      plate(carbon,0,7.558,-1.46,1.053,.221,.104,-.066)
      plate(ice,0,7.57,-1.522,.747,.069,.03)
      plate(0xb6c6c8,0,7.794,-1.332,1.198,.183,.529,-.226,0,0,.129)
      for(const s of sides){
        plate(blue,s*.56,7.488,-1.097,.234,.553,.55,.148,-s*.15,-s*.126,.21)
        tube(steel,s*.65,7.58,-1.095,.116,.073,0,pi/2)
        tube(gun,s*.534,7.986,-.761,.037,s>0?.793:.443,pi/2)
      }
      return
    }
    if(choice==='scope'){
      plate(blue,0,7.51,-1.383,1.01,.265,.455,-.105,0,0,.13)
      plate(carbon,0,7.49,-1.608,.84,.211,.137)
      for(const s of sides){
        tube(steel,.233*s,7.49,-1.698,.129,.127)
        tube(carbon,.233*s,7.49,-1.749,.103,.088)
        tube(green,.233*s,7.49,-1.799,.067,.031)
      }
    }else for(const s of sides){
      const hot=choice==='falcon'
      const x=(hot?.57:.526)*s
      plate(hot?red:gun,x,7.51,-.64,.229,.6,.48,.238,.08*s,-.12*s,.23)
      plate(carbon,x,7.846,-.549,.127,.54,.213,.19,0,-.16*s,.196)
      tube(steel,x+s*.053,8.116,-.481,.047,.266,pi/2)
      tube(gun,x+s*.053,8.25,-.481,.031,s>0?.56:.29,pi/2)
      plate(hot?gold:ice,x,7.65,-.895,.107,.058,.035)
      if(hot){
        for(let i=0;i<3;i++){
          const y=7.34+.159*i
          tube(gun,.621*s,y,-.988,.088,.29)
          tube(gold,.621*s,y,-1.135,.051,.036)
        }
      }
    }
  })
}

// MV-02. Independent castings on the same six service interfaces.
// Shells are in the owning joint's coordinates, including the moving scapula.
function tideBody(part,kit){
  fit(part,'breakwater',kit,({plate,tube,vent})=>{
    const shell=0xa3b9be,navy=0x25425b
    plate(carbon,0,5.95,-.47,1.89,2.16,1.11,-.08,0,0,.36)
    plate(navy,0,6.16,-1.05,1.52,1.69,.69,-.21,0,0,.48)
    plate(shell,0,6.26,-1.399,1.03,1.48,.207,-.21,0,0,.48)
    plate(carbon,0,6.46,-1.547,.71,.52,.113,-.21,0,0,.21)
    for(let i=0;i<4;i++)plate(i===0?ice:gun,0,6.614-i*.106,-1.624+i*.022,.566-i*.03,.046,.06,-.25)
    plate(orange,0,5.94,-1.463,.307,.119,.048,-.21)
    // Retain clearance for the sensor block, underarm joint and yaw ring.
    for(const s of sides){
      plate(navy,s*.991,6.35,-.85,1.222,1.32,.83,-.21,-s*.31,s*.256,.19)
      plate(shell,s*1.073,6.634,-1.211,1.21,.514,.282,-.27,-s*.36,s*.255,.09)
      plate(blue,s*1.052,6.094,-1.204,1.048,.502,.183,-.22,-s*.36,s*.255,.3)
      for(let i=0;i<4;i++){
        const x=.79+i*.157
        plate(carbon,x*s,6.385+i*.043,-1.423+i*.061,.081,.304,.055,-.233,-s*.32,-s*.28)
      }
      tube(brass,.512*s,6.08,-1.437,.085,.081,0,0,0,.085,8)
      tube(carbon,.512*s,6.08,-1.483,.048,.025)
      tube(steel,s*.811,5.19,-.609,.132,1.13,1.57,0,-s*.284)
      tube(carbon,s*.867,5.423,-.608,.194,.65,1.57,0,-s*.284)
      plate(navy,s*1.252,5.811,1.485,1.093,2.36,1.344,.21,0,-s*.167,.26)
      plate(shell,s*1.392,6.295,2.138,.866,1.465,.35,.21,0,-s*.167,.17)
      vent(s*1.394,6.343,2.356,.583,.857,6,gun)
      plate(orange,s*1.419,6.912,2.451,.493,.075,.052)
      for(const [r,z,len,c] of [[.464,1.962,.66,gun],[.391,2.187,.47,steel],[.328,2.338,.257,carbon],[.241,2.439,.094,ice]]){
        tube(c,s*1.178,5.27-(z-1.962)*.61,z,r,len,.555,0,0,r*.92,12)
      }
    }
    plate(carbon,0,5.916,1.64,1.264,1.881,.579,0,0,0,.34)
    for(let i=0;i<5;i++)plate(i===0?steel:blue,0,6.512-i*.299,1.971,1.127-i*.088,.239,.193,-.37)
  })
}
function tideArm(arm,s,kit){
  fit(arm,'pauldron',kit,({plate,tube})=>{
    const x=v=>v*s
    plate(0x243d52,x(.37),.064,-.034,1.416,1.25,1.738,-.066,0,-s*.315,.16)
    plate(0x9fb8c2,x(.51),.422,-.052,1.436,.667,1.867,-.066,0,-s*.315,.18)
    plate(blue,x(.925),-.143,.016,.779,1.225,1.547,0,0,-s*.311,.21)
    plate(orange,x(.827),.298,-1.005,.442,.1,.06,0,0,-s*.315)
    for(const [r,d,c] of [[.491,1.182,carbon],[.414,1.273,steel],[.305,1.35,gun],[.184,1.404,brass],[.114,1.445,carbon]]){
      tube(c,x(d),-.201,.037,r,.115,0,pi/2,0,r,12)
    }
    for(let i=0;i<3;i++)plate(i===2?ice:gun,x(.766),.36-i*.127,.918,.602,.065,.105,0,0,-s*.315)
    for(const sign of [-1,1]){
      tube(gun,x(.36+sign*.19),-1.026,.427,.126,.807,1.57)
      tube(steel,x(.36+sign*.19),-1.285,.427,.085,.45,1.57)
    }
  })
}
function tideLegs(part,kit){
  for(const hip of part.children.filter(o=>o.name==='Hip')){
    const s=Math.sign(hip.position.x)
    fit(hip,'greave',kit,({plate,tube})=>{
      plate(0x29485e,s*.366,-.696,-.101,.86,1.66,1.21,.095,0,s*.111,.18)
      plate(0x96afb8,s*.446,-.61,-.71,.72,1.176,.238,.095,0,s*.111,.27)
      plate(blue,s*.428,-.863,-.876,.421,.279,.048,.093,0,s*.111)
      for(let i=0;i<3;i++)plate(steel,s*.428,-.776-i*.081,-.912,.32,.031,.019,.093,0,s*.111)
      for(const a of [-1,1])tube(gun,s*(.475+a*.19),-.247,-.818,.051,.047,0,0,0,.051,6)
      for(const a of [-1,1]){
        tube(steel,s*(.38+.194*a),-1.21,.576,.082,1.29,1.57)
        tube(gun,s*(.38+.194*a),-.94,.576,.127,.824,1.57)
      }
    })
    fit(hip.getObjectByName('Knee'),'tibia',kit,({plate,tube})=>{
      plate(0x27465d,0,-.476,-.752,1.139,1.601,.502,.083,0,0,.33)
      plate(0xa6bbc0,0,-.344,-1.027,.957,1.257,.191,.083,0,0,.35)
      plate(orange,0,-.114,-1.159,.628,.147,.042,.083)
      for(let i=0;i<3;i++)plate(carbon,0,-.344-i*.117,-1.143+i*.01,.557-i*.061,.049,.04,.083)
      for(const [r,off,c] of [[.427,.621,carbon],[.354,.705,steel],[.271,.765,blue],[.113,.81,brass]]){
        tube(c,s*off,-.025,.01,r,.126,0,pi/2,0,r,12)
      }
    })
  }
}

function chassis(part,choice,kit){
  if(choice==='medium')return tideBody(part,kit)
  if(choice==='heavy')return
  fit(part,choice,kit,({plate})=>{
    for(const s of sides)for(const i of [0,1]){
      plate(gun,(2.06+i*.48)*s,6.67-i*.59,1.82,.59,3.92-i*.82,.74,.44,0,-s*.67,.48)
      plate(teal,(2.14+i*.48)*s,6.77-i*.59,2.02,.51,3.94-i*.8,.56,.44,0,-s*.67,.45)
      plate(green,(2.21+i*.48)*s,6.87-i*.59,2.31,.083,2.84-i*.76,.12,.44,0,-s*.67,.48)
    }
  })
}

function stow(kit,mesh){
  kit.originals.push({mount:mesh.parent,mesh})
  mesh.removeFromParent()
}

function shoulderWeapon(part,choice,kit) {
  const breech=part.getObjectByName('Breech'), rack=part.getObjectByName('Rack');
  const muzzle=breech.getObjectByName('Muzzle');
  kit.muzzle=muzzle;
  kit.rest=muzzle.position.clone();
  if(choice==='siege')return
  // Remove whole batches instead of only flipping visibility. The collision
  // bounds and recursive picking code must see the selected barrel length too.
  for(const mount of [breech,rack]) {
    for(const mesh of [...mount.children]) if(mesh.isMesh) {
      kit.originals.push({mount,mesh});
      mount.remove(mesh);
    }
  }
  if(choice==='pod') {
    muzzle.position.set(0,0,-1.94);
    for(const mount of [breech,rack]) fit(mount,choice,kit,({plate,tube,vent,launcher})=>{
      plate(gun,0,.07,0,1.53,1.46,2.86);
      if(kit.frame==='medium'){
        plate(0x223b52,0,.692,.05,1.58,.32,2.93)
        for(const s of sides){
          plate(blue,.771*s,.052,.043,.19,1.296,2.657)
          for(let i=0;i<3;i++)plate(i===0?0x9fb3bf:blue,.422*s,.818,-.993+i*.908,.765,.185,.831,.049,0,-s*.081)
          for(let i=0;i<5;i++)plate(gun,.886*s,.133,.832-i*.311,.084,.669,.141,.382)
          plate(steel,.538*s,.052,1.584,.118,1.142,.181)
        }
        plate(orange,0,.383,1.617,.694,.107,.056)
      }else{
        plate(red,0,.69,.03,1.61,.38,2.85)
        for(const s of sides){
          plate(orange,.79*s,.05,-.02,.17,1.15,2.18)
          tube(brass,.47*s,.89,.02,.058,2.22)
        }
      }
      launcher(0,0,-1.53,.197,3,3);
      vent(0,.04,1.49,1.18,1.02,7,kit.frame==='medium'?ice:gold);
    });
  } else {
    muzzle.position.set(0,0,-6.45);
    fit(breech,choice,kit,({plate,tube,vent})=>{
      plate(blue,0,0,.08,1.28,1.15,2.40);
      plate(ivory,0,.51,-.47,.76,.30,2.37);
      tube(carbon,0,0,-1.76,.46,1.74);
      for(const s of sides) {
        plate(gun,.28*s,0,-4.16,.33,.56,4.62);
        plate(ice,.46*s,0,-4.27,.045,.084,4.18);
        plate(blue,.32*s,0,-6.22,.36,.68,.56);
        for(let i=0;i<6;i++) plate(i%2?blue:silver,.48*s,.03,-2.12-i*.32,.10,.68,.14);
      }
      vent(0,0,1.34,.93,.69,5,ice);
    });
    fit(rack,choice,kit,({plate,tube})=>{
      plate(gun,0,0,0,.91,.75,1.89);
      for(let i=0;i<3;i++) {
        tube(blue,0,.11,.72-i*.69,.56,.53);
        tube(ice,0,.11,.46-i*.69,.55,.095);
      }
      tube(carbon,0,.11,1.04,.41,.17);
      tube(ice,0,.11,1.14,.27,.067);
      tube(gun,0,.11,1.19,.18,.07);
    });
  }
}

function leftTool(part,choice,kit) {
  const wrist=part.getObjectByName('Elbow');
  const cutter=wrist.getObjectByName('Cutter');
  cutter.visible=choice==='drill'&&!kit.enemy
  if(choice==='shield') {
    for(const mesh of [...wrist.children])if(mesh.userData.casting==='Coupling')stow(kit,mesh)
    // A trunnion at the end of the forearm carries the full plate and its ribs.
    fit(wrist,'trunnion',kit,({plate,tube})=>{
      plate(gun,-.2,-.87,-.76,.81,.73,1.52,.08,0,0,.13)
      tube(carbon,-.2,-.87,-1.46,.43,.62)
      tube(steel,-.2,-.87,-1.61,.46,.16)
      tube(gun,-.2,-.87,-1.74,.31,1.31,pi/2)
      for(const s of sides)tube(brass,-.2,-.87+s*.58,-1.74,.33,.09,pi/2)
    })
    fit(wrist,choice,kit,({plate,tube,stamp})=>{
      // Back: boxed hinge, two vertical rails and locking ribs, visible in chase view.
      for(const s of sides){
        plate(steel,0,s*.5,-.24,.87,.18,.78)
        plate(gun,s*.46,.4,-.29,.182,3.54,.2,0,0,-s*.14)
        for(const y of [-.76,0,.76,1.52]){
          plate(gun,0,y,-.27,1.34+y*.31,.15,.16)
          tube(steel,s*(.52+y*.147),y,-.16,.09,.09,0,0,0,.076,6)
        }
      }
      // A broad shoulder and a taper below the fist leave the knee free.
      const shell=(paint,z,width,height,depth,cut)=>{
        const outline=new T.Shape()
        const path=[[-.34,1],[.34,1],[.5,.55],[.46,.19],[.19,-.93],[0,-1],[-.19,-.93],[-.46,.19],[-.5,.55]]
        for(const [i,[x,y]] of path.entries())outline[i?'lineTo':'moveTo'](x*width,y*height*.5)
        outline.closePath()
        const g=new T.ExtrudeGeometry(outline,{depth,bevelThickness:cut,bevelSize:cut,bevelSegments:2})
        stamp(paint,g,0,0,z-depth,0,0,0,{half:depth})
      }
      shell(steel,-.32,3.12,5.38,.18,.043)
      shell(0x202c40,-.53,2.99,5.26,.21,.048)
      shell(0x394962,-.76,2.64,4.93,.13,.045)
      for(const side of sides){
        plate(gun,side*.99,1.46,-.932,.39,1.6,.16,0,0,side*.29,.32)
        plate(brass,side*1.21,1.31,-1.035,.061,1.32,.048,0,0,side*.32)
        plate(steel,side*.78,-.86,-.924,.115,2.63,.112,0,0,-side*.265)
        for(let i=0;i<4;i++)plate(carbon,side*.67,1.49-i*.16,-1.015,.37,.073,.081,0,0,side*.29)
        for(const y of [.34,1.82])tube(silver,side*.85,y,-1.047,.065,.085,0,0,0,.065,6)
      }
      plate(carbon,0,.08,-.941,.86,4.58,.174,0,0,0,.76)
      plate(steel,0,.17,-1.049,.57,4.18,.12,0,0,0,.81)
      plate(orange,0,1.52,-1.128,.187,1.26,.058,0,0,0,.48)
      tube(gun,0,.34,-1.105,.39,.18,0,0,0,.32,8)
      tube(brass,0,.34,-1.22,.21,.106,0,0,0,.18,8)
      tube(carbon,0,.34,-1.289,.125,.049,0,0,0,.125,6)
    })
    for(const mesh of kit.meshes)if(mesh.name.startsWith('shield/')){
      mesh.position.set(-.2,-.87,-1.74)
      mesh.userData.shield=true
    }
  }
}

function rightTool(part,choice,kit) {
  const wrist=part.getObjectByName('Elbow')
  if(choice==='beam')return
  if(choice==='corona'){
    fit(wrist,choice,kit,({plate,tube})=>{
      for(const s of sides){
        plate(red,.29+s*.421,-1.181,-2.509,.207,.559,1.396,.084,0,0,.186)
        plate(gun,.29+s*.477,-1.217,-2.749,.136,.294,1.026,0,0,0,.17)
        for(let i=0;i<5;i++)plate(i===1?gold:steel,.29+s*.559,-1.234,-2.413-i*.148,.061,.212,.069,.215)
      }
      tube(red,.29,-1.22,-3.692,.286,.219)
      tube(brass,.29,-1.22,-3.832,.267,.068)
      tube(gold,.29,-1.22,-3.887,.248,.033)
    })
    return
  }
  for(const mesh of [...wrist.children])if(mesh.userData.casting==='Rifle')stow(kit,mesh)
  fit(wrist,choice,kit,({plate,tube,launcher,vent})=>{
    plate(red,.54,-1.09,-.47,1.14,1.46,1.84)
    plate(gun,.54,-1.09,-1.31,1.24,1.52,.54)
    launcher(.54,-1.09,-1.61,.20,3,2)
    for(let i=0;i<3;i++)plate(orange,1.12,-1.09,.07-i*.39,.13,1.20,.14)
    vent(.54,-1.09,.49,.78,.82,5,gold)
    for(const t of sides)tube(steel,.54+t*.43,-.39,-.609,.086,1.54)
  })
}

function drive(part,choice,kit) {
  const hips=part.children.filter(o=>o.name==='Hip');
  for(const hip of hips) {
    const side=Math.sign(hip.position.x);
    const knee=hip.getObjectByName('Knee');
    fit(knee,choice,kit,({plate,tube,vent})=>{
      if(choice==='braced')return
      if(choice==='raptor'){
        plate(red,.849*side,-.75,.17,.377,1.487,.903,.186,0,side*.107,.17)
        plate(gun,.862*side,-.843,.824,.465,1.28,.702,.366,0,side*.092,.19)
        tube(gun,.87*side,-1.291,1.115,.268,.812,.951)
        tube(gold,.87*side,-1.643,1.362,.21,.068,.951)
        for(let i=0;i<4;i++)plate(i===1?gold:steel,1.046*side,-.521-.164*i,.044,.072,.087,.506,.356)
      } else {
        plate(teal,side*.68,-.56,.66,.38,1.66,.65,.55,0,-side*.25,.45);
        tube(gun,side*.54,-1.06,1.08,.32,1.21,.69);
        tube(green,side*.54,-1.46,1.57,.24,.085,.69);
        plate(teal,0,-.39,-.93,.47,1.14,.16,.08,0,0,.45);
        plate(green,0,-.39,-1.035,.09,.73,.049,.08);
      }
    });
  }
}

function release(kit) {
  for(const mesh of kit.meshes) {
    mesh.removeFromParent();
    mesh.geometry.dispose();
  }
  for(const {mesh,mount} of kit.originals) mount.add(mesh);
  if(kit.muzzle)kit.muzzle.position.copy(kit.rest);
}

// Called by both the hangar and combat. Top-level part visibility belongs to
// damage/reset logic; changing a loadout must never repair a destroyed limb.
export function dressTitan(mech,build={}) {
  const layout={...defaults,...build.layout};
  const old=fittings.get(mech);
  if(old && Object.keys(defaults).every(id=>old.layout[id]===layout[id])) return mech;
  const sameFrame=old&&old.layout.Core===layout.Core;
  if(old&&!sameFrame){
    for(const kit of Object.values(old.mounts))release(kit)
    old.metal.dispose()
    old.lamp.dispose()
  }
  const p=mech.parts;
  const light=layout.Core==='light', heavy=layout.Core==='heavy'
  const upper=p.Core.parent
  upper.scale.set(heavy?1:light?.845:.955,1,light?.914:1)
  upper.userData.frame=layout.Core
  p.Legs.userData.stride=layout.Legs==='stride'
  p.Legs.userData.reverse=light&&layout.Legs==='stride'
  p.Legs.scale.set(light?.87:1,1,light?.95:1)
  mech.frame=layout.Core
  mech.shield=layout.ArmL==='shield'
  const model=sameFrame?old:{
    mounts:{},metal:mech.materials.metal.clone(),lamp:mech.materials.lamp.clone()
  }
  function mount(slot,buildSlot){
    if(sameFrame&&old.layout[slot]===layout[slot])return
    if(model.mounts[slot])release(model.mounts[slot])
    const kit={meshes:[],originals:[],metal:model.metal,lamp:model.lamp,enemy:mech.enemy,frame:layout.Core}
    buildSlot(kit)
    model.mounts[slot]=kit
  }
  mount('Head',kit=>head(p.Head,layout.Head,kit))
  mount('Core',kit=>chassis(p.Core,layout.Core,kit))
  mount('Cannon',kit=>shoulderWeapon(p.Cannon,layout.Cannon,kit))
  for(const slot of ['ArmL','ArmR'])mount(slot,kit=>{
    const left=slot==='ArmL'
    if(kit.frame==='medium')tideArm(p[slot],left?-1:1,kit)
    if(left)leftTool(p[slot],layout[slot],kit)
    else rightTool(p[slot],layout[slot],kit)
  })
  mount('Legs',kit=>{
    drive(p.Legs,layout.Legs,kit)
    if(kit.frame==='medium')tideLegs(p.Legs,kit)
  })
  mech.paint(layout.Core)
  model.layout=layout
  fittings.set(mech,model)
  return mech
}
