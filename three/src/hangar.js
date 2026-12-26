import { symbol, hints } from './station-icons.js'
import * as T from 'three'
import { makeTitan } from './titan.js'
import { dressTitan } from './modules.js'
import {reflections} from './sky.js'
import './hangar.css'

const labels = { Head:'头部', Core:'核心', Cannon:'炮架', ArmL:'左臂', ArmR:'右臂', Legs:'腿部' }
const slots = ['ArmR','ArmL','Cannon','Head','Core','Legs']
const equipment = {
  Head: {
    radar: { name:'巡空雷达', hp:38, mass:4, draw:13, note:'解锁无人机侦察' },
    scope: { name:'双目观瞄器', hp:48, mass:2, draw:6, note:'轻量防护，无法侦察' },
  },
  Core: {
    heavy:  { name:'重型反应堆 · 破城锤', hp:100, mass:31, draw:0, limit:92, supply:90, scale:9.2,  move:74, series:'ZH-01', title:'铁隼' },
    medium: { name:'中型动力舱 · 战锤', hp:86,  mass:22, draw:0, limit:76, supply:78, scale:8.45, move:82, series:'MV-02', title:'潮汐' },
    light:  { name:'轻型动力舱 · 短锤', hp:72,  mass:14, draw:0, limit:56, supply:66, scale:7.5,  move:93, series:'LV-03', title:'掠影' },
  },
  Cannon: {
    siege: { name:'攻城复合炮', hp:46, mass:17, draw:22, note:'重炮与直射火箭' },
    pod:   { name:'蜂巢发射巢', hp:42, mass:9,  draw:13, note:'火箭直射和弹群，需搭配光束炮' },
    rail:  { name:'磁轨长炮',   hp:52, mass:10, draw:20, note:'鼠标瞄准直击，无直射火箭' },
  },
  ArmL: {
    drill:  { name:'螺旋钻头', hp:40, mass:11, draw:12, note:'实时掘进，破土顶飞。发射钻头后本局无法掘进' },
    shield: { name:'复合臂盾', hp:65, mass:8,  draw:5,  note:'自动格挡，推进冲撞，或消耗臂盾展开掩体' },
  },
  ArmR: {
    beam:  { name:'脉冲光束炮', hp:40, mass:8, draw:28, note:'点射不耗能，拖拽消耗能量横扫' },
    salvo: { name:'联装火箭筒', hp:46, mass:6, draw:11, note:'直射和弹群，取消光束' },
  },
  Legs: {
    braced: { name:'重装支撑腿', hp:60, mass:17, draw:7,  note:'重甲防护，标准移速' },
    stride: { name:'疾行推进腿', hp:44, mass:10, draw:15, note:'每回合移动增加 10 米' },
  },
}
export const fieldModules={
  Head:{id:'falcon', base:'radar', name:'赤隼复眼', hp:46, mass:3, draw:9, note:'侦察雷达，功耗降低 4 MW'},
  ArmR:{id:'corona', base:'beam', name:'日冕光束炮', hp:48, mass:9, draw:25, note:'光束对机体伤害提高 25%'},
  Legs:{id:'raptor', base:'braced', name:'赤隼推进腿', hp:60, mass:15, draw:10, note:'每回合移动增加 8 米'},
}
export const opponentLayout=Object.fromEntries(Object.entries(fieldModules).map(([slot,item])=>[slot,item.id]))
for (const [slot,item] of Object.entries(fieldModules)) equipment[slot][item.id]=item
// Backward compatibility for previously saved builds. Battle never writes inventory.
const salvageKey='mechaMayhem.recovered.v1'
const recovered=new Set()
try {
  const ids=JSON.parse(localStorage.getItem(salvageKey))
  if(Array.isArray(ids)) for(const id of Object.values(opponentLayout)) if(ids.includes(id)) recovered.add(id)
} catch { /* Recovered equipment stays usable in this session. */ }
const unlocked=part=>!part.base||recovered.has(part.id)
const presets = [
  { type:'重装全能', layout:{ Head:'radar', Core:'heavy', Cannon:'siege', ArmL:'drill', ArmR:'beam', Legs:'braced' } },
  { type:'防御支援', layout:{ Head:'radar', Core:'medium', Cannon:'pod', ArmL:'shield', ArmR:'beam', Legs:'stride' } },
  { type:'高速突袭', layout:{ Head:'scope', Core:'light', Cannon:'rail', ArmL:'drill', ArmR:'salvo', Legs:'stride' } },
]
const saveKey = 'mechaMayhem.hangar.v1'

function configure(layout) {
  const frame = equipment.Core[layout.Core]
  const hp = {}
  let mass=0, draw=0
  for (const id of slots) {
    const part=equipment[id][layout[id]]
    hp[id]=part.hp
    mass+=part.mass
    draw+=part.draw
  }
  const gun=layout.Cannon!=='pod', laser=layout.ArmR==='beam'||layout.ArmR==='corona'
  const errors=[]
  if(mass>frame.limit) errors.push(`超重 ${mass-frame.limit} t`)
  if(draw>frame.supply) errors.push(`缺电 ${draw-frame.supply} MW`)
  if(!gun && !laser) errors.push('需装备重炮或光束炮')
  return {
    name:frame.title, series:frame.series, scale:frame.scale, move:frame.move+(layout.Legs==='stride'?10:layout.Legs==='raptor'?8:0),
    hp, gun, laser, barrage:layout.Cannon==='pod'||layout.ArmR==='salvo', rocket:layout.Cannon!=='rail'||layout.ArmR==='salvo',
    drill:layout.ArmL==='drill', drone:layout.Head==='radar'||layout.Head==='falcon', beamScale:layout.ArmR==='corona'?1.25:1, armor:layout.ArmL==='shield'?hp.ArmL:0,
    layout:{...layout}, mass, draw, limit:frame.limit, supply:frame.supply, errors,
  }
}

function restore() {
  try {
    const data=JSON.parse(localStorage.getItem(saveKey))
    if(data && slots.every(id=>typeof data[id]==='string' && Object.hasOwn(equipment[id],data[id]) && unlocked(equipment[id][data[id]]))) {
      const layout=Object.fromEntries(slots.map(id=>[id,data[id]]))
      if(!configure(layout).errors.length) return layout
    }
  } catch { /* Storage may be unavailable in embedded previews. */ }
  return {...presets[0].layout}
}

export function initialBuild(){
  return configure(restore())
}

const tau=2*Math.PI
function paintMap(w,h,draw) {
  const c=document.createElement('canvas')
  c.width=w
  c.height=h
  draw(c.getContext('2d'))
  const map=new T.CanvasTexture(c)
  map.colorSpace=T.SRGBColorSpace
  map.anisotropy=4
  return map
}

// Stationary gantry and service lights share two instanced draw calls.
function factory(scene) {
  const steel=[], lamps=[]
  function box(x,y,z,w,h,d,color,lit=false,rz=0,ry=0) {
    const q=new T.Quaternion().setFromEuler(new T.Euler(0,ry,rz))
    const m=new T.Matrix4().compose(new T.Vector3(x,y,z),q,new T.Vector3(w,h,d))
    ;(lit?lamps:steel).push([m,new T.Color(color).multiplyScalar(lit?.17:.45)])
  }
  const dark=0x101922, iron=0x283b48, edge=0x465561, safety=0xbb601e
  const ice=0xa8e5ff, orange=0xff9f3c
  box(0,6,-11,38,21,1,dark)
  box(0,-.95,0,42,.5,36,dark)
  for(let i=0;i<28;i++) box(0,i*.44,-10.37,13,.39,.15,i%4===0?dark:iron)
  for(let i=-12;i<=12;i++) {
    box(i*1.4,-.67,0,1.36,.06,32,iron)
    box(i*1.6,11.4,-5.6,.18,.3,19,iron)
  }
  for(const s of [-1,1]) {
    for(const x of [4.9,7.6,10.3,13]) {
      box(x*s,5.1,-8.5,1.26,15,1.08,dark)
      box(x*s,5.1,-7.92,.85,15,.3,iron)
      box((x-.48)*s,5.1,-7.8,.11,15,.12,edge)
      for(let i=0;i<5;i++) {
        box(x*s,1.1+2.5*i,-7.69,1.13,.27,.15,edge)
        box(x*s,.17+2.5*i,-7.66,.12,1.28,.13,i===0?orange:ice,true)
      }
    }
    for(const y of [1.1,6.7,10.45]) {
      box(9.45*s,y,-6.6,10, .58, 2,dark)
      box(9.45*s,y,-5.59,10,.15,.1,edge)
      box(9.45*s,y-.24,-5.52,9.93,.047,.1,safety)
      for(let i=0;i<11;i++) box((4.5+i)*s,y+.72,-5.65,.042,.94,.04,edge)
      for(const d of [.62,1.12]) box(9.45*s,y+d,-5.65,10,.05,.04,edge)
      for(let i=0;i<4;i++) box((5.5+2.4*i)*s,y-.35,-5.65,1.43,.075,.15,orange,true)
    }
    for(const z of [-5,-2,1,4,7]) {
      box(s*8.46,5.1,z,.85,13,.76,iron)
      box(s*7.19,9.4,z,.47,4.8,.6,iron,false,.73*s)
      box(s*7.98,4.4,z,.14,4,.19,ice,true)
      box(s*7.52,.08,z,.48,1.4,.63,safety)
      box(s*7.52,.79,z,.32,.078,.46,orange,true)
      box(s*3.56,10.58,z,4.4,.21,.68,dark)
      box(s*3.56,10.43,z,3.76,.076,.39,ice,true)
    }
    for(let i=0;i<6;i++) {
      box(s*(5.2+i*.18),4.1,-5.47,.105,4.92,.11,i%3===0?safety:dark)
      box(s*(5.38+i*.18),2,-5.44,.105,1.12,.13,iron)
    }
    box(s*3.88,6.36,-8.4,.14,12,.16,safety)
    box(s*3.63,4.77,-8.36,.048,9.46,.1,edge)
    box(s*3.17,1.3,-6,.21,3.8,.24,orange,true)
    box(s*5.47,1.43,-3.48,1.07,3.76,1.03,dark)
    box(s*5.47,2.38,-2.93,.83,.86,.12,safety)
    for(let j=0;j<8;j++) box(s*5.47,.32+j*.18,-2.93,.73,.06,.12,edge)
    box(s*5.47,3.36,-3.42,.18,.69,.18,orange,true)
  }
  for(let i=0;i<80;i++) {
    const a=i*tau/80
    const marker=i%5===0
    box(Math.sin(a)*5.21,.017,Math.cos(a)*5.21,marker?.29:.077,.028,marker?.41:.23,marker?orange:edge,marker,0,a)
    if(i%2===0) box(Math.sin(a)*5.68,-.25,Math.cos(a)*5.68,.74,.46,.47,i%10?iron:safety,false,0,a)
    if(i%4===0) box(Math.sin(a)*5.93,-.18,Math.cos(a)*5.93,.5,.065,.07,ice,true,0,a)
  }
  for(const [list,material] of [[steel,new T.MeshStandardMaterial({roughness:.65,metalness:.5})],[lamps,new T.MeshBasicMaterial({toneMapped:false})]]) {
    const group=new T.InstancedMesh(new T.BoxGeometry(),material,list.length)
    list.forEach(([matrix,color],i)=>{group.setMatrixAt(i,matrix); group.setColorAt(i,color)})
    scene.add(group)
  }
  const base=new T.Mesh(new T.CylinderGeometry(5.55,5.55,.68,96),new T.MeshStandardMaterial({color:0x314353,roughness:.58,metalness:.42}))
  base.position.y=-.34
  base.receiveShadow=true
  scene.add(base)
  for(const [r,w,color] of [[2.95,.034,0x789299],[4.28,.09,safety],[4.52,.03,edge],[4.88,.034,0xacc3c8],[5.46,.072,safety]]) {
    const ring=new T.Mesh(new T.RingGeometry(r-w,r,128),new T.MeshBasicMaterial({ color }))
    ring.rotation.x=-Math.PI/2
    ring.position.y=.01
    scene.add(ring)
  }
    const shadow=paintMap(256,256,ctx=>{
    const g=ctx.createRadialGradient(128,128,12,128,128,126)
    g.addColorStop(0,'#010711fa')
    g.addColorStop(.55,'#010711b8')
    g.addColorStop(1,'#01071100')
    ctx.fillStyle=g
    ctx.fillRect(0,0,256,256)
  })
  const ao=new T.Mesh(new T.PlaneGeometry(8,6),new T.MeshBasicMaterial({map:shadow,transparent:true,depthWrite:false}))
  ao.rotation.x=-Math.PI/2
  ao.position.y=.022
  scene.add(ao)
  const halo=paintMap(128,128,ctx=>{
    const g=ctx.createRadialGradient(64,64,0,64,64,64)
    for(const [t,alpha] of [[0,1],[.09,.64],[.33,.18],[1,0]])g.addColorStop(t,`rgba(255,255,255,${alpha})`)
    ctx.fillStyle=g
    ctx.fillRect(0,0,128,128)
  })
  for(const s of [-1,1]) {
    for(const [x,y,z,w,h,color] of [[3.16,1.35,-5.8,3.5,7,0xff8323],[4.9,8.4,-7.56,5,7,0x6dcafa],[5.46,3.51,-3.26,2.4,2.4,0xff7a13],[3.55,10.26,-2,7,3,0x73bdf8]]) {
      const glow=new T.Sprite(new T.SpriteMaterial({map:halo,color,transparent:true,depthWrite:false,blending:T.AdditiveBlending,opacity:.34}))
      glow.position.set(s*x,y,z)
      glow.scale.set(w,h,1)
      scene.add(glow)
    }
    const welder=new T.PointLight(0xffa060,34,9)
    welder.position.set(4.6*s,2.26,-1.36)
    scene.add(welder)
  }
}

function lightRig(scene,shadows) {
  scene.environment=reflections(new T.Vector3(.24,.79,.55).normalize())
  scene.environmentIntensity=1.53
  const sky=new T.HemisphereLight(0xe1edff,0xaf9182,1.63)
  const key=new T.DirectionalLight(0xfff0db,3.9)
  key.position.set(4,12,5)
  if(shadows) {
    key.castShadow=true
    Object.assign(key.shadow.camera,{left:-7,right:7,top:8,bottom:-6,near:.5,far:31})
    key.shadow.mapSize.set(1024,1024)
    key.shadow.normalBias=.024
    key.shadow.bias=-.0003
  }
  const rim=new T.DirectionalLight(0xb4dcff,5.85)
  rim.position.set(-5,6,-5)
  const softbox=new T.DirectionalLight(0xe4eeff,1.8)
  softbox.position.set(-8,5,9)
  scene.add(sky,key,rim,softbox)
}

function makeStudio(host) {
  const scene=new T.Scene(), camera=new T.PerspectiveCamera(32,1,.1,60)
  const renderer=new T.WebGLRenderer({antialias:true,alpha:true})
  renderer.toneMapping=T.ACESFilmicToneMapping
  renderer.toneMappingExposure=1.14
  renderer.shadowMap.enabled=true
  renderer.shadowMap.type=T.PCFSoftShadowMap
  const canvas=renderer.domElement
  canvas.className='hg-stage'
  canvas.setAttribute('aria-label','拖动旋转机甲，双击复位')
  host.prepend(canvas)
  scene.background=new T.Color(0x101e2a)
  scene.fog=new T.Fog(0x192535,23,34)
  lightRig(scene,true)
  factory(scene)
  const mech=makeTitan()
  scene.add(mech.root)
  let yaw=0, drag=null, active=false, height=1, width=1, hasDrill=false
  const face=Math.PI-.39
  const reduced=matchMedia('(prefers-reduced-motion: reduce)').matches
  const center=new T.Vector3(),focusPoint=new T.Vector3()
  const atRest={turn:0,range:22.6,anchor:[0,4.06,0],lift:1.49,offset:.026}
  // Part centres are expressed in the unscaled chassis coordinates, not
  // screen pixels. Orbit follows the selected mount even after a refit.
  const inspection={
    Head:{turn:.17,range:7.8,anchor:[0,6.95,-1.39],lift:.64,offset:.13},
    Core:{turn:.63,range:13.8,anchor:[0,5.94,-.89],lift:.91,offset:.143},
    ArmR:{turn:1.43,range:12.75,anchor:[2.54,4.2,-.81],lift:1.4,offset:.119},
    ArmL:{turn:-.79,range:17.8,anchor:[-2.84,5.04,-.9],lift:1.6,offset:.1},
    Cannon:{turn:1.44,range:14.6,anchor:[1.4,7.2,-1.6],lift:2.35,offset:.113},
    Legs:{turn:.13,range:13.6,anchor:[0,2.48,0],lift:.25,offset:.138},
  }
  let focus=null,range=atRest.range,lift=atRest.lift,offset=atRest.offset
  center.fromArray(atRest.anchor)
  function inspect(id){
    focus=id
    const goal=inspection[id]||atRest
    // Take the shortest arc when returning from a manual orbit.
    yaw=goal.turn
    const angle=mech.root.rotation.y-face-yaw
    mech.root.rotation.y=face+yaw+Math.atan2(Math.sin(angle),Math.cos(angle))
    host.querySelector('.hg-hint').setAttribute('aria-pressed',String(!!id))
  }
  mech.root.rotation.y=face
  canvas.onpointerdown=e=>{
    if(e.button!==0 || drag) return
    canvas.setPointerCapture(e.pointerId)
    drag={id:e.pointerId,x:e.clientX,y:e.clientY,start:yaw}
  }
  canvas.onpointermove=e=>{
    if(drag?.id===e.pointerId) yaw=drag.start+(e.clientX-drag.x)*tau/Math.min(innerWidth,innerHeight*1.2)
  }
  const picker=new T.Raycaster()
  canvas.onpointerup=e=>{
    if(!drag||drag.id!==e.pointerId||Math.hypot(e.clientX-drag.x,e.clientY-drag.y)>5)return
    const rect=canvas.getBoundingClientRect()
    picker.setFromCamera({x:(e.clientX-rect.left)*2/rect.width-1,y:1-(e.clientY-rect.top)*2/rect.height},camera)
    for(const hit of picker.intersectObjects(Object.values(mech.parts),true)){
      let slot,seen=true
      for(let n=hit.object;n&&n!==mech.root;n=n.parent){
        if(!n.visible){seen=false;break}
        if(mech.parts[n.name]===n)slot=n.name
      }
      if(seen&&slot){host.querySelector('[data-slot="'+slot+'"]').click();break}
    }
  }
  canvas.onlostpointercapture=()=>{drag=null}
  canvas.ondblclick=()=>inspect(null)
  function size() {
    if(!active || !host.clientWidth || !host.clientHeight) return
    width=host.clientWidth
    height=host.clientHeight
    renderer.setPixelRatio(Math.min(devicePixelRatio,1.5,2200/width))
    renderer.setSize(width,height,false)
    camera.aspect=width/height
    frame(0)
  }
  new ResizeObserver(()=>{
    if(active && (width!==host.clientWidth || height!==host.clientHeight)) {
      size()
      update(0)
    }
  }).observe(host)
  const preview=new T.Scene()
  const lens=new T.OrthographicCamera(-1,1,1,-1,.01,80)
  lightRig(preview,false)
  const images=new Map()

  // Render each real attachment once, using the same context as the turntable.
  function thumbnail(slot,id,build) {
    const key=slot==='preset'?id:build.layout.Core+'-'+slot+'-'+id
    if(images.has(key))return images.get(key)
    dressTitan(mech,{layout:{...build.layout,[slot]:id}})
    mech.update(1)
    const group=slot==='preset'?mech.root.clone():mech.parts[slot].clone()
    if(slot==='preset')group.scale.setScalar(1)

    if(slot==='Cannon')group.getObjectByName('Turret').rotation.x=.07
    group.position.setScalar(0)
    group.rotation.y=Math.PI+(slot==='ArmR' ? .64 : slot==='Cannon' ? -1.10 : -.64)
    preview.add(group)
    const bounds=new T.Box3().setFromObject(group,true)
    group.position.sub(bounds.getCenter(new T.Vector3()))
    group.updateMatrixWorld()
    const target=new T.Vector3()
    lens.position.set(0,5,22)
    lens.lookAt(target)
    lens.updateMatrixWorld()
    const frame=new T.Box3()
    group.traverseVisible(obj=>{
      if(!obj.isMesh) return
      const matrix=new T.Matrix4().multiplyMatrices(lens.matrixWorldInverse,obj.matrixWorld)
      const p=obj.geometry.attributes.position
      for(let i=0;i<p.count;i++) frame.expandByPoint(target.fromBufferAttribute(p,i).applyMatrix4(matrix))
    })
    const center=frame.getCenter(target)
    const extent=frame.getSize(new T.Vector3())
    const half=Math.max(extent.x,extent.y)*.54
    Object.assign(lens,{left:center.x-half,right:center.x+half,bottom:center.y-half,top:center.y+half})
    lens.updateProjectionMatrix()
    const px=Math.min(292,canvas.width,canvas.height)
    const dim=px/renderer.getPixelRatio()
    renderer.setViewport(0,0,dim,dim)
    renderer.render(preview,lens)
    const image=document.createElement('canvas')
    image.width=image.height=px
    image.getContext('2d').drawImage(canvas,0,canvas.height-px,px,px,0,0,px,px)
    preview.remove(group)
    images.set(key,image)
    renderer.setViewport(0,0,width,height)
    return image
  }
  function frame(dt) {
    const target=inspection[focus]||atRest
    const k=reduced?1:1-Math.exp(-dt*11.5)
    const s=focus?mech.root.scale.x:1
    focusPoint.fromArray(target.anchor).multiplyScalar(s).applyQuaternion(mech.root.quaternion)
    if(focus==='ArmL'&&hasDrill)focusPoint.y-=1.35*s
    if(focus==='ArmL'&&!hasDrill)focusPoint.set(-3.45,4.19,-2.03).multiplyScalar(s).applyQuaternion(mech.root.quaternion)
    center.lerp(focusPoint,drag?Math.max(k,.44):k)
    const inspectRange=focus==='ArmL'&&hasDrill?13.5:target.range
    range+=(inspectRange*s-range)*k
    offset+=((focus?.038:target.offset)-offset)*k
    lift+=(target.lift*s-lift)*k
    const z=range*Math.max(1,1.53/camera.aspect)
    camera.position.copy(center)
    camera.position.z+=z
    camera.position.y+=lift
    camera.lookAt(center)
    camera.setViewOffset(width,height,-width*offset,0,width,height)
    scene.fog.near=z+.9
    scene.fog.far=z+10.6
  }
  function update(dt) {
    if(!active) return
    mech.update(dt,false,false,0)

    mech.root.rotation.y=reduced?face+yaw:T.MathUtils.damp(mech.root.rotation.y,face+yaw,drag?24:12,dt)
    frame(dt)
    renderer.render(scene,camera)
  }
  function show(build,slot,buttons) {
    for(const button of host.querySelectorAll('[data-preset]'))if(!button.querySelector('canvas')){
      const index=Number(button.dataset.preset)
      button.querySelector('svg').replaceWith(thumbnail('preset','preset'+index,presets[index]))
    }
    for(const button of buttons) button.prepend(thumbnail(slot,button.dataset.module,build))
    fitPreview(build)
  }
  function fitPreview(build){
    dressTitan(mech,build)
    hasDrill=build.drill
    mech.root.scale.setScalar(.72+.28*build.scale/9.2)
    update(0)
  }
  function setActive(enabled) {
    active=enabled
    if(enabled){
      inspect(null)
      center.fromArray(atRest.anchor)
      range=atRest.range;lift=atRest.lift;offset=atRest.offset
      mech.root.rotation.y=face
      size()
    }
    else if(drag) {
      if(canvas.hasPointerCapture(drag.id)) canvas.releasePointerCapture(drag.id)
      drag=null
    }
  }
  return {show,fitPreview,update,setActive,inspect,get focus(){return focus}}
}

export function makeHangar(host,onLaunch,initial,cue) {
  let layout={...initial.layout}, selected='Cannon', visible=false
  const find=selector=>host.querySelector(selector)
  host.innerHTML=`
    <div class="hg-shade"></div>
    <header class="hg-top"><span>机体组装</span><div class="hg-serial"></div></header>
    <aside class="hg-left">
      <div class="hg-parts"></div>
      <div class="hg-heading"></div><div class="hg-modules"></div>
    </aside>
    <section class="hg-info"><div class="hg-id"></div><div class="hg-actions"></div></section>
    <section class="hg-metrics">
      <div class="hg-partstats"></div>
      <div class="hg-total"><div class="hg-stats"></div><div class="hg-budget"></div><div role="status" class="hg-warning"></div></div>
    </section>
    <button class="hg-hint" data-hint="切换部件近看和整机，拖动旋转，双击复位" aria-label="切换部件近看和整机">${symbol('rotate')}</button>
    <div class="hg-bottom">
      <div class="hg-presets">
        ${presets.map(({type,layout},i)=>{
          const f=equipment.Core[layout.Core]
          return `<button data-preset="${i}" data-hint="${f.title} · ${type} · 套用整套配装" aria-label="${f.title} ${type}">${symbol(layout.Core)}<div><small>${f.series}</small><b>${f.title}</b></div></button>`
        }).join('')}
      </div>
      <button class="hg-launch">出击 ${symbol('launch')}</button>
    </div>`
  const studio=makeStudio(host)
  const dismiss=hints(host)
  const list=find('.hg-modules')
  const capabilities={gun:'重炮',rocket:'火箭',laser:'光束',drill:'钻地',drone:'侦察',barrage:'弹群'}
  let shown
  function preview(button){
    if(!visible)return
    const id=button?.dataset.module??layout[selected]
    if(shown===id)return
    shown=id
    const trial=configure({...layout,[selected]:id}),current=configure(layout)
    const p=equipment[selected][id],was=equipment[selected][layout[selected]]
    const trying=id!==layout[selected]
    host.classList.toggle('trying',trying)
    find('.hg-id').innerHTML=`<small>${labels[selected]}　/　${trying?'试装':'已装'}</small><strong>${p.name}</strong>`
    const meter=(icon,label,n,old,max,unit='',budget=false,lower=false)=>{
      const diff=n-old,sign=diff>0?'+':''
      const cls=diff===0?'':(lower?diff<0:diff>0)?'better':'worse'
      return `<div class="metric ${budget&&n>max?'hg-alert':''}">${symbol(icon)}<span>${label}</span>
      <i>${diff?'<u style="left:'+Math.min(100,old*100/max)+'%"></u>':''}<b class="${cls}" style="width:${Math.min(100,n*100/max)}%"></b></i>
      <strong>${n}<small>${budget?' / '+max:''}${unit}</small></strong>
      <em class="${cls}">${diff?sign+diff:''}</em></div>`
    }
    find('.hg-partstats').innerHTML=meter('hp',selected==='Legs'?'单腿':'耐久',p.hp,was.hp,100)+meter('mass','重量',p.mass,was.mass,32,' t',false,true)+
      (p.supply?meter('power','供电',p.supply,was.supply,90,' MW'):meter('power','功耗',p.draw,was.draw,30,' MW',false,true))
    find('.hg-stats').innerHTML=meter('hp','核心',trial.hp.Core,current.hp.Core,100)+meter('move','移动',trial.move,current.move,103,' m')+meter('armor','盾耐久',trial.armor,current.armor,65)
    find('.hg-budget').innerHTML=meter('mass','负载',trial.mass,current.mass,trial.limit,' t',true,true)+meter('power','能源',trial.draw,current.draw,trial.supply,' MW',true,true)
    find('.hg-actions').innerHTML=Object.entries(capabilities).map(([key,label])=>{
      const state=trial[key]===current[key]?trial[key]?'hg-on':'':trial[key]?'gained':'lost'
      return `<span class="${state}" data-hint="${label} · ${trial[key]?'可用':'未配备'}" aria-label="${label}${trial[key]?'可用':'未配备'}">${symbol(key)}</span>`
    }).join('')
    find('.hg-warning').textContent=trial.errors.join(' · ')
    find('.hg-serial').innerHTML=`<b>${trial.name}</b><small>${trial.series}　${(trial.scale*8.7).toFixed(1)} m</small>`
    studio.fitPreview(trial)
  }
  for(const event of ['pointerover','focusin'])list.addEventListener(event,e=>preview(e.target.closest('[data-module]')))
  for(const event of ['pointerleave','focusout'])list.addEventListener(event,e=>{
    if(!list.contains(e.relatedTarget))preview()
  })
  function refresh(){
    dismiss()
    const build=configure(layout)
    find('.hg-parts').innerHTML=slots.map((slot,i)=>{
      const piece=equipment[slot][layout[slot]]
      const heading=i===0?'武装':i===3?'机架':''
      return (heading?'<div class="hg-kind">'+heading+'</div>':'')+
        `<button data-slot="${slot}" aria-pressed="${selected===slot}" aria-label="${labels[slot]} ${piece.name}">
        ${symbol(slot)}<span>${labels[slot]}</span><b>${piece.name}</b></button>`
    }).join('')
    const options=Object.entries(equipment[selected]).filter(([,item])=>unlocked(item))
    find('.hg-heading').innerHTML=`<b>${labels[selected]}</b><small>${String(options.length).padStart(2,'0')}</small>`
    list.innerHTML=options.map(([id,p])=>{
      const note=p.note??`承重 ${p.limit} t · 供电 ${p.supply} MW`
      return `<button data-module="${id}" aria-pressed="${layout[selected]===id}" aria-label="${p.name}，${note}">
        <span><b>${p.name}</b><em>${symbol('hp')}${p.hp} ${symbol('mass')}${p.mass} ${symbol(p.supply?'move':'power')}${p.supply?p.move:p.draw}</em></span>
        ${layout[selected]===id?symbol('check'):''}
      </button>`
    }).join('')
    find('.hg-launch').disabled=!!build.errors.length
    for(const el of host.querySelectorAll('[data-preset]')){
      const preset=presets[el.dataset.preset]
      el.setAttribute('aria-pressed',slots.every(id=>preset.layout[id]===layout[id]))
    }
    studio.show(build,selected,list.querySelectorAll('[data-module]'))
    shown=null
    preview()
  }
  function close() {
    dismiss()
    visible=false
    studio.setActive(false)
    host.hidden=true
  }
  function open() {
    if(visible) return
    host.hidden=false
    visible=true
    studio.setActive(true)
    refresh()
  }
  host.addEventListener('click',event=>{
    const button=event.target.closest('button')
    if(!visible || !button || button.disabled) return
    const {slot,module,preset}=button.dataset
    if(button.matches('.hg-hint')){
      cue('ui_select')
      studio.inspect(studio.focus?null:selected)
      return
    }
    if(slot){
      cue('ui_select')
      const repeat=selected===slot
      selected=slot
      studio.inspect(repeat&&!studio.focus?slot:null)
    }else if(module){
      cue(layout[selected]===module?'ui_select':'equip')
      layout[selected]=module
      if(studio.focus)studio.inspect(selected)
    }else if(preset!==undefined){
      cue('engage')
      layout={...presets[preset].layout}
      studio.inspect(null)
    }
    else if(button.matches('.hg-launch')) {
      const build=configure(layout)
      if(build.errors.length) return
      try { localStorage.setItem(saveKey,JSON.stringify(layout)) } catch { /* A session can launch without persistence. */ }
      close()
      onLaunch(build)
      return
    } else return
    refresh()
    if(find('.hg-launch').disabled&&(module||preset!==undefined))cue('ui_error')
    if(!event.detail) find(slot?`[data-slot="${slot}"]`:module?`[data-module="${module}"]`:`[data-preset="${preset}"]`).focus()
  })
  open()
  return {open,close,update:studio.update,read:()=>({...configure(layout),visible,selected})}
}
