import { avenue } from './avenue-light.js'
import { deployStreet,streetLens } from './avenue-route.js'
import {bounds,canExcavate,confineTunnel,surfaceAt,spendRange} from './plaza-limits.js'
import {expose,settleChassis,watchImmersion} from './thermal.js'
import {pursuit,advancePursuit} from './pursuit.js'
import {armory,rounds,charges} from './arsenal.js'
import {reactions} from './reactions.js'
import {combatHP,supports,mobility,nearLeg} from './locomotion.js'
import { knockdown } from './knockdown.js'
import * as T from 'three'
import {pilotShadow} from './pilot-shadow.js'
import { makeGuangzhou } from './guangzhou.js'
import { makeTacticalMap } from './tactical-map.js'
import { groundContact } from './contact.js'
import { makeTitan,loadTitan } from './titan.js'
import { battleWear } from './battle-wear.js'
import { makeImpact } from './impact.js'
import { shaftsFor,shaftDepth } from './shafts.js'
import { makeBore } from './bore.js'
import { warmPaving } from './paving-cuts.js'
import { makePhysics } from './debris-physics.js'
import { makeSky } from './sky.js'
import { makeDistrict } from './structure.js'
import {towerOverview} from './tower-view.js'
import './styles.css'
import {mountHud} from './hud.js'
import {makeHangar,opponentLayout,initialBuild} from './hangar.js'
import {dressTitan} from './modules.js'
import {makeHelm} from './helm.js'
import {makeCockpit} from './cockpit.js'
import {makeFilm} from './film.js'
import {makeSchematic} from './schematic.js'
import {symbol} from './station-icons.js'
import {makeMissile,barrageRadius,lineRig,planLength,trajectory} from './ordnance.js'
import {response,aimResponse,contactPoint} from './opponent.js'

const $ = id => document.getElementById(id)
const V=T.Vector3, axis=new V(0,1,0), clamp=T.MathUtils.clamp
const reducedMotion=matchMedia('(prefers-reduced-motion: reduce)').matches
const eruptionRadius=32
const repair=()=>combatHP({Core:100,Head:46,Cannon:46,ArmL:40,ArmR:48,Legs:60})
const scale=8.75,depth=-shaftDepth,rad=Math.PI/180
const headingOf=d=>(Math.atan2(d.x,-d.z)/rad+360)%360
const horizontal=(a,b)=>Math.hypot(a.x-b.x,a.z-b.z)
let diagram
const scene=new T.Scene()
const renderer=new T.WebGLRenderer({antialias:true,powerPreference:'high-performance'})
renderer.outputColorSpace=T.SRGBColorSpace
renderer.toneMapping=T.ACESFilmicToneMapping
renderer.toneMappingExposure=1.05
renderer.shadowMap.enabled=true
renderer.shadowMap.type=T.PCFSoftShadowMap
const camera=new T.PerspectiveCamera(52,1,.29,2600)
const cabin=makeCockpit()
const film=makeFilm(renderer,scene,camera,cabin)
const canvas=renderer.domElement
$('app').append(canvas)
function resize(){
  renderer.setPixelRatio(Math.min(devicePixelRatio,1.35,1920/innerWidth))
  renderer.setSize(innerWidth,innerHeight)
  camera.aspect=innerWidth/innerHeight
  camera.updateProjectionMatrix();film.resize()
}
resize()
window.addEventListener('resize',resize)
const followSun=makeSky(scene,renderer)
const sunlight=scene.getObjectByName('Daylight')
const daylight={fog:scene.fog,background:scene.background}
const city=makeGuangzhou(scene)
const fx=makeImpact(scene,camera,film.copyDepth)
const bore=makeBore(scene,fx)
const shafts=shaftsFor(scene)
const keys=new Set(),pointer=new T.Vector2()
await loadTitan().catch(error=>{
  $('loading').querySelector('span').textContent=error.message
  throw error
})
const player=makeTitan(),enemy=makeTitan(true)
Object.assign(cabin.metal,{bumpMap:player.materials.metal.map,bumpScale:.0042,roughness:.54})
for(const mech of [player,enemy]){
  mech.root.scale.setScalar(scale)
  mech.wear=battleWear(mech,fx)
}
const helm=makeHelm(camera,player,cabin,reducedMotion)
const updateContact=groundContact(scene,[player,enemy],shafts)
const line=lineRig(scene)
const auger=player.root.getObjectByName('Auger')
const gear=armory(scene,player,fx)
const casterRig=pilotShadow(scene,camera,player.root)
const position=player.root.position,foe=enemy.root.position
// UE BuildZH places the two chassis in metres at (-33,136) and (34,66).
// Project the same bearing to the 120 m opening range, then change origin.
function deployment(){
  if(avenue)deployStreet(position,foe)
  else{
    foe.set(34-16,0,66-57)
    position.set(-67,0,70).setLength(120).add(foe)
  }
  player.root.rotation.y=Math.atan2(position.x-foe.x,position.z-foe.z)
  enemy.root.rotation.y=Math.atan2(foe.x-position.x,foe.z-position.z)
}
dressTitan(enemy,{layout:opponentLayout})
const enemyDiagram=makeSchematic($('enemyParts'),enemy,$('enemyBack'))
const ground=new T.Plane(axis,0)
const shell=new T.Mesh(new T.SphereGeometry(.54,12,8),new T.MeshBasicMaterial({color:0xffd880}))
const missiles=Array.from({length:3},()=>makeMissile(scene))
for(const missile of missiles)missile.scale.setScalar(2.25)
shell.scale.setScalar(1.9)
const scrap=new T.Group()
scene.add(player.root,enemy.root,shell,scrap)
let rig,hangar,game,district,physics,shot,grab,muted=false,elapsed=0
const downed=[]
const hitIndicators=new Map()
const hitMark=$('reticle').querySelector('.confirm')
let markUntil=0
let route=[]

function signal(message,icon,value='',seconds=1.65,warning=false,cue='ui_error'){
  const box=$('signal')
  box.replaceChildren()
  game.signal=message?seconds:0
  if(!message)return
  if(warning)fx.cue(cue)
  const label=document.createElement('span')
  label.className='hud-sr'
  label.textContent=message
  box.append(label)
  box.classList.toggle('warning',warning)
  box.insertAdjacentHTML('beforeend',symbol(icon))
  const number=document.createElement('b')
  number.setAttribute('aria-hidden','true')
  number.textContent=value
  box.append(number)
}
function lowPower(cost){
  signal('需要 '+cost+' 点行动力，回车结束回合','power',game.ap+' / '+cost+'　↵',1.55,true)
}
let fall=null,reaction
function clearFall(){
  reaction?.clear()
  fall?.restore()
  fall?.release()
  fall=null
}
function reset(rebuild=true){
  film.cut()
  clearFall()
  if(rebuild)district.reset()
  game={external:game?.external??false,phase:'player',round:1,ap:3,move:rig.move,mode:'pilot',weapon:rig.rocket?'rocket':rig.laser?'laser':'gun',recoil:0,quake:0,flash:0,delay:0,signal:0,enemyTimer:0,pitch:-.165,walkView:0,zoom:false}
  for(const u of [player,enemy]){
    u.wear.restore();u.downSpeed=0
    u.immersions=new Map();u.steamDelay=0;u.heatDisplayAt=0
    city.heat.disturb(u===player?0:1,u.root.position,0)
    u.hp=u===player?combatHP(rig.hp):repair();u.invulnerable=0
    u.root.visible=true
    u.root.rotation.set(0,0,0)
    u.restoreParts()
    u.update(1,false,false,0)
  }
  gear.reset(rig)
  game.energy=3;game.ammo={...rounds}
  game.leftSpent=false
  document.querySelector('.callsign').textContent=rig.name+'　'+(rig.scale*8.7).toFixed(1)+' m'
  deployment()
  $('hud').style.visibility=''
  route=[];line.hide();gate.visible=false
  for(const {row} of hitIndicators.values())row.remove()
  hitIndicators.clear()
  markUntil=0
  hitMark.style.opacity=0
  keys.clear();shot=grab=null;shell.visible=false;pointer.set(0,0)
  for(const m of missiles)m.visible=false
  $('hud').classList.remove('watch-strike')
  $('reticle').classList.remove('tracking')
  fx.reset();bore.reset();scrap.clear();downed.length=0
  $('end').hidden=$('help').hidden=true
  $('ops').inert=document.querySelector('footer').inert=false
  $('reticle').style.left=$('reticle').style.top='50%'
  setView('pilot')
  track(0)
  hud()
}
function bindPilotedHull(){
  player.root.traverse(n=>{if(n.isMesh)n.layers.set(1)})
  auger.parent.traverse(n=>{if(n.isMesh)n.layers.set(0)})
  player.parts.ArmL.getObjectByName('shield/metal')?.layers.set(0)
  casterRig.bind()
}
function perspective(){
  const external=(game.external||game.sinking)&&(game.mode==='pilot'||game.mode==='drill')
  document.body.classList.toggle('chase',external)
  const toggle=document.querySelector('[data-action=perspective]')
  toggle.setAttribute('aria-pressed',String(game.external))
  toggle.disabled=['plan','drone'].includes(game.mode)
  if(!external&&(game.mode==='pilot'||game.mode==='drill'))camera.layers.disable(1)
  else camera.layers.enable(1)
  $('view').textContent=game.mode==='pilot'&&external?'第三人称':{pilot:'驾驶舱',drone:'空中侦察',drill:'地下掘进',plan:'弹群规划'}[game.mode]
}
function setView(mode){
  game.mode=mode
  if(mode==='drill')game.pitch=-.17
  const digging=mode==='drill'
  document.body.dataset.mode=mode
  city.root.visible=district.root.visible=enemy.root.visible=scrap.visible=true
  sunlight.visible=!digging
  player.root.visible=true
  // Hide the pilot's own casting from the optic, preserving ray tests,
  // external views and the real silhouette in the directional shadow pass.
  perspective()
  game.zoom=false
  scene.fog=digging?new T.FogExp2(0x0e1922,.0128):daylight.fog
  scene.background=digging?new T.Color(0x101a26):daylight.background
  $('route').hidden=mode!=='plan'
  $('planCard').hidden=mode!=='plan'&&!digging
  $('planCard').classList.remove('inReach')
  $('planCard').querySelector('strong').textContent=digging?'地下声呐':'弹群标定'
  $('reticle').hidden=mode==='plan'

  keys.clear();grab=null;line.hide();hud()
}
function hud(){
  $('reactor').innerHTML=[0,1,2].map(i=>'<i class="'+(i<game.energy?'live':'')+'"></i>').join('')
  $('reactor').title='能量 '+game.energy+' / 3 · 每回合恢复 1'
  $('hp').textContent=Math.ceil(player.hp.Core)
  $('health').style.width=100*player.hp.Core/rig.hp.Core+'%'
  diagram(player.hp,combatHP(rig.hp))
  enemyDiagram(enemy.hp,repair())
  $('target').textContent='赤隼　'+Math.ceil(enemy.hp.Core)
  document.querySelector('.enemy-hp i').style.width=enemy.hp.Core+'%'
  $('hud').dataset.phase=game.phase
  $('hud').dataset.spent=String(game.phase==='player'&&game.ap===0)
  const endTurn=document.querySelector('[data-action="end-turn"]')
  endTurn.disabled=game.phase!=='player'
  $('turn').textContent='回合 '+String(game.round).padStart(2,'0')+'　'+({player:'我方',enemy:'敌方',win:'胜利',loss:'战败'}[game.phase])
  $('ap').innerHTML=[0,1,2].map(i=>'<i class="'+(game.ap>i&&game.phase==='player'?'on':'')+'"></i>').join('')
  if(game.signal<=0)$('signal').replaceChildren()
  document.querySelectorAll('#weapons button').forEach(el=>{
    const a=el.dataset.action
    const reserve=el.querySelector('.reserve')
    if(reserve)reserve.textContent=game.ammo[a]??(a==='wall'&&gear.health?gear.health:'')
    el.hidden=(a==='wall'||a==='charge')&&!rig.armor||a==='throwBit'&&!rig.drill
    el.disabled=!available(a)
    el.classList.toggle('depleted',Number(el.dataset.cost)>game.ap||game.energy<(charges[a]||0))
    el.classList.toggle('active',!el.disabled&&(shot?.kind==='barrage'?a==='barrage':a===game.mode||game.mode==='plan'&&a==='barrage'||game.mode!=='plan'&&game.weapon===a))
  })
}
function end(result){
  fx.audio.stopLoops()
  fx.cue(result==='win'?'victory':'defeat')
  game.phase=result;hud()
  $('end').hidden=false
  $('end').querySelector('h1').textContent=result==='win'?'战区肃清':'机体停机'
  $('end').dataset.result=result
  $('roundCount').textContent=String(game.round).padStart(2,'0')
  $('myCore').textContent=Math.ceil(player.hp.Core)
  $('foeCore').textContent=Math.ceil(enemy.hp.Core)
  $('ops').inert=true
  document.querySelector('footer').inert=true
  document.activeElement?.blur()
}
function detach(u,id,thermal){
  const original=id.startsWith('Leg')?u.targets[id].getObjectByName('Knee'):u.targets[id]
  const mesh=original.clone()
  mesh.name=id
  original.updateWorldMatrix(true,true)
  original.matrixWorld.decompose(mesh.position,mesh.quaternion,mesh.scale)
  original.visible=false
  mesh.traverse(n=>n.layers.set(0))
  const pos=new T.Box3().setFromObject(mesh).getCenter(new V())
  mesh.position.sub(pos)
  const group=new T.Group()
  group.position.copy(pos);group.add(mesh);scrap.add(group)
  const size=new T.Box3().setFromObject(group).getSize(new V()).multiplyScalar(.74)
  const velocity=thermal?(fall?.unit===u?fall.velocity:new V(0,-u.downSpeed,0)):new V((pos.x-u.root.position.x)*2,2,1)
  const body=physics.add({pos,mass:5,boxes:[{size,offset:new V()}],velocity,spin:new V(1,.4,-1.2)})
  downed.push({group,body})
  if(thermal)fx.vent(pos,1,true)
  else fx.blast(pos,2.2)
}
function hurt(u,id,damage,p,incoming=null,splash=false,blocked=false,thermal=false){
  if(game.phase==='loss'||game.phase==='win')return
  const old=u.hp[id]
  if(!old||damage<=0)return
  u.hp[id]=Math.max(0,old-damage)
  if(u===player&&id==='Core'&&old>rig.hp.Core*.25&&u.hp.Core>0&&u.hp.Core<=rig.hp.Core*.25)fx.cue('warning')
  if(!thermal)u.strike(p,damage,id,blocked,incoming)
  if(incoming&&!splash&&damage>8)hitStop(damage>=28?.064:.037)
  if(!thermal||!u.hp[id])u.wear.contact(id,p,damage,blocked,!!incoming&&!splash)
  if(!thermal&&u===player){game.flash=reducedMotion?.12:.39;game.quake=Math.max(game.quake,blocked?.34:.53)}
  if(id!=='Core'&&old&&u.hp[id]===0){
    detach(u,id,thermal)
    if(id.startsWith('Leg'))u.hp['Foot'+id.at(-1)]=0
    if(u===player&&id==='Head'&&game.mode==='drone')setView('pilot')
    if((id.startsWith('Leg')||id.startsWith('Foot'))&&u===player)game.move=Math.min(game.move,rig.move*mobility(u))
  }
  // Heat is integrated every simulation step. Do not issue a recoil, a new
  // impact sound or a HUD animation per vertex or per rendered frame.
  if(thermal&&u.hp[id]){
    if(elapsed>=u.heatDisplayAt){u.heatDisplayAt=elapsed+.15;hud()}
    return
  }
  hud()
  // Show damage at the affected machine, leaving the centre sight clear.
  if(!u.hp[id]&&id!=='Core')fx.cue('sever',p)
  else if(!splash)fx.cue(blocked?'block':'impact',p)
  let receipt=hitIndicators.get(u)
  if(!receipt){
    const row=document.createElement('span')
    row.className='part-hits'
    ;(u===player?$('unit'):$('lock')).append(row)
    receipt={row,parts:new Map()}
    hitIndicators.set(u,receipt)
  }
  const {row,parts}=receipt
  let entry=parts.get(id)
  if(!entry){
    const hit=document.createElement('span')
    hit.className='part-hit'
    hit.dataset.part=id
    hit.innerHTML=symbol(id)+'<b></b>'
    row.append(hit)
    entry={hit,loss:0}
    parts.set(id,entry)
  }
  entry.start=elapsed
  entry.loss+=old-u.hp[id]
  entry.hit.classList.toggle('severed',!u.hp[id])
  entry.hit.lastElementChild.textContent=u.hp[id]?'−'+Math.ceil(entry.loss):'×'
  if(u===enemy&&!thermal)markUntil=elapsed+.37
  if(!u.hp.Core){
    const core=u.parts.Core.localToWorld(new V(0,5.5,0))
    if(thermal){
      const cause='lava'
      game.eliminated={cause,actor:u===player?'player':'enemy',position:p.toArray()}
      console.info('Canton arena '+JSON.stringify({event:'core-failure',...game.eliminated}))
      clearFall();shot=null;game.response=null;keys.clear()
      shell.visible=gate.visible=false
      for(const missile of missiles)missile.visible=false
      fx.vent(core,1,true)
    }else fx.blast(core,12,'terminal')
    end(u===player?'loss':'win')
    if(thermal)$('end').querySelector('h1').textContent=(u===player?'我方':'敌方')+'核心熔毁'
  }
}
// Keep feedback on the simulation clock, including pausing and repeat
// hits. No animation layers or GPU filters are allocated on the trigger.
function showHits(){
  if(markUntil){
    const remaining=markUntil-elapsed
    hitMark.style.opacity=clamp(remaining/.23,0,1)
    if(remaining<=0)markUntil=0
  }
  for(const [unit,{row,parts}] of hitIndicators){
    for(const [id,{hit,start}] of parts){
      const age=elapsed-start
      if(age>=1.15){hit.remove();parts.delete(id);continue}
      hit.style.opacity=clamp((1.15-age)/.36,0,1)
      if(!reducedMotion)hit.style.transform='translateY('+(-6*(1-Math.exp(-age*21)))+'px)'
    }
    if(!parts.size){row.remove();hitIndicators.delete(unit)}
  }
}
function collision(point,force){
  fx.cue('debris',point,force)
  game.quake=Math.max(game.quake,force*clamp(12/position.distanceTo(point),0,1))
  if(force<.64||point.y<2.5)return
  for(const u of [player,enemy])if(horizontal(u.root.position,point)<7.8&&point.y<22&&u.root.position.y>=-9&&!u.invulnerable){
    hurt(u,'Core',Math.round(6*force),point)
    u.invulnerable=1.45
  }
}
function excavate(point,radius){
  bore.blast(point,radius)
}
function fireBlast(point,radius,owner,power=1,direct=null,contact,incoming){
  if(direct){
    fx.armorHit(point,direct.direction,radius*.78)
    fx.cue('blast',point,Math.min(.81,radius/22))
  }
  else fx.blast(point,radius,undefined,contact,incoming)
  // Test cover against the pre-impact cavity, before excavating the blast.
  const shielded=new Set()
  for(const u of [player,enemy]){
    const q=u.root.position.clone()
    q.y=clamp(point.y,q.y+3,q.y+u.root.scale.x*7)
    const delta=q.sub(point),distance=delta.length()
    if(distance<.4)continue
    const direction=delta.normalize()
    const start=point.clone().addScaledVector(direction,.12)
    if(shafts.solidAt(start.x,start.y,start.z)||bore.trace(new T.Ray(start,direction),distance-.25))shielded.add(u)
  }
  const measure=import.meta.env.DEV&&avenue
  const before=measure&&performance.now()
  excavate(point,radius)
  const afterCut=measure&&performance.now()
  const count=district.blast(point,radius,power)
  if(measure)console.info('Avenue work',JSON.stringify({ground:afterCut-before,structures:performance.now()-afterCut}))
  game.quake=Math.max(game.quake,clamp(37/position.distanceTo(point),.18,1))
  if(count&&shot?.kind!=='barrage')signal('爆破波及 '+count+' 个构件','break','×'+count,1.25)
  for(const u of [enemy,player]){
    if(u===owner&&shot?.kind==='burrow')continue
    const distance=Math.max(0,point.distanceTo(new V(u.root.position.x,clamp(point.y,u.root.position.y+3,u.root.position.y+(8.15-u.sink)*u.root.scale.x),u.root.position.z))-1.72*u.root.scale.x)
    const contact=direct&&u!==owner?direct:null
    if(!contact&&(distance>radius+1||shielded.has(u)))continue
    const damage=Math.max(contact?Math.ceil(31*power):0,Math.ceil(39*power*(1-distance/(radius+2))))
    // Preserve the mesh that actually stopped the projectile. A nearby
    // head pivot is not a headshot when the shell hit a breastplate.
    let nearest='Core'
    if(contact)nearest=contact.part
    else{
      let min=Infinity
      for(const [id,part] of Object.entries(u.targets))if(u.hp[id]){
        const d=new T.Box3().setFromObject(part).getCenter(new V()).distanceTo(point)
        if(d<min){nearest=id;min=d}
      }
    }
    // A projectile that strikes the tip of a long weapon still hits that
    // part at zero range. Distance falloff applies to the hull behind it.
    if(nearest!=='Core')hurt(u,nearest,(contact?Math.ceil(39*power):damage)+8,point,contact?.direction)
    // A precision leg hit disables the drive without dealing full hull damage.
    const hull=contact&&(nearest.startsWith('Leg')||nearest.startsWith('Foot'))?Math.ceil(damage*.38):damage
    hurt(u,'Core',hull,point,contact?.direction,nearest!=='Core')
    const direction=contact?.direction??u.root.position.clone().sub(point)
    if(!fall&&game.phase!=='win'&&game.phase!=='loss')
      reaction.push(u,direction,contact?power:power*damage/39)
  }
}
function spend(cost=1){
  if(game.ap<cost){lowPower(cost);return false}
  game.ap-=cost;hud();return true
}
function pay(action,cost){
  const energy=charges[action]||0
  if(game.energy<energy){signal('反应堆能量不足','power',game.energy+' / '+energy,1.2,true);return false}
  if(game.ammo[action]===0){signal('弹药耗尽，切换战锤','break','0  ·  F',1.3,true);return false}
  if(!spend(cost))return false
  game.energy-=energy
  if(action in game.ammo)game.ammo[action]--
  hud()
  return true
}
function target(ray,victim,max=355,fromEye=false){
  let structures=district.trace(ray,max)
  if(fromEye)structures=structures.filter(hit=>!district.sight.hidden(hit))
  const cover=gear.wallHit(ray,max)
  if(cover&&cover.distance<(structures[0]?.distance??Infinity))structures.unshift(cover)
  const caster=new T.Raycaster(ray.origin,ray.direction,0,max)
  caster.layers.enable(1)
  const visible=Object.values(victim.parts).filter(o=>o.visible)
  const unit=caster.intersectObjects(visible,true).find(h=>{
    for(let n=h.object;n&&n!==victim.root;n=n.parent)if(!n.visible)return false
    return true
  })
  if(unit){
    let node=unit.object
    while(node&&!node.userData.part)node=node.parent
    const slot=node?.userData.part
    unit.id=slot&&victim.hp[slot]?slot:'Core'
  }
  const terrain=bore.trace(ray,max)
  const limit=terrain?.distance??max
  const point=unit&&unit.distance<limit&&unit.distance<(structures[0]?.distance??Infinity)?unit.point:
    structures[0]?.distance<limit?structures[0].point:terrain?.point??ray.at(limit,new V())
  return {unit,structures,point,limit,terrain}
}
function aim(){
  const caster=new T.Raycaster()
  caster.setFromCamera(pointer,camera)
  return target(caster.ray,enemy,320,true)
}

// Keep the sweep on one screen-parallel plane. Near façades otherwise
// pull the far end of the beam back past the shoulder as the arm turns.
function sweepPoint(ndc){
  const forward=camera.getWorldDirection(new V())
  const depth=Math.max(foe.clone().sub(camera.position).dot(forward),
    position.clone().sub(camera.position).dot(forward)+24)
  const ray=new T.Raycaster()
  ray.setFromCamera(ndc,camera)
  return ray.ray.at(depth/ray.ray.direction.dot(forward),new V())
}
function ready(){return !reaction.busy&&game?.phase==='player'&&!shot&&game.delay<=0&&$('help').hidden}
function launcher(barrage=false){
  if(player.hp.Cannon&&rig.layout.Cannon==='pod')return 'pod'
  if(!barrage&&player.hp.Cannon&&rig.layout.Cannon==='siege')return 'rack'
  return 'salvo'
}
function bearing(goal,port){
  const delta=goal.clone().sub(player.support(port))
  const yaw=-headingOf(delta)*rad-player.root.rotation.y
  return {yaw:Math.atan2(Math.sin(yaw),Math.cos(yaw)),pitch:Math.atan2(delta.y,Math.hypot(delta.x,delta.z)),
    arm:port==='beam'||port==='salvo',rack:port==='rack'||port==='pod'}
}
function align(goal,port){
  // Trunnion direction converges even when the target is closer than a
  // barrel length. Aiming from the moving muzzle would oscillate there.
  let action
  for(let i=0;i<3;i++){
    action=bearing(goal,port)
    action.snap=true
    player.update(0,false,false,0,0,action)
  }
  return action
}
function clearance(owner,port,victim){
  const support=owner.support(port),end=owner.port(port)
  const segment=end.clone().sub(support),len=segment.length()
  if(len<.08)return
  const ray=new T.Ray(support,segment.normalize())
  const {unit,structures,point,terrain}=target(ray,victim,len)
  const wall=structures[0]
  if(unit?.point===point)return {point,id:unit.id,shield:!!unit.object.userData.shield,direction:ray.direction,distance:unit.distance}
  if(wall?.point===point)return wall
  if(terrain?.point===point)return terrain
}
function blockedLaunch(u,owner,gun,rail=false){
  const at=u.point.clone()
  if(u.direction)at.addScaledVector(u.direction,-.05)
  fx.launch(at,u.direction||at.clone().sub(owner.support(gun?'gun':launcher())).normalize(),gun,rail)
  if(u.barrier)gear.blockHit(at,at.clone().sub(owner.root.position).normalize(),30)
  else fireBlast(at,gun?28:22,owner,gun?1.52:.79,u.id?{part:u.id,direction:u.direction}:null)
  game.recoil=gun?1:.63
  game.delay=.32
}
function fire(drag){
  if(!ready()||fall)return
  if(game.ammo[game.weapon]===0){signal('弹药耗尽','break','0 · F',1,true);return}
  if(!available(game.weapon)){signal('武器损毁','error','×',1.25,true);return}
  if(['burst','charge','wall','throwBit','hammer'].includes(game.weapon))
    return startSkill(game.weapon,aim().point)
  if(game.weapon==='gun')return shootGun(aim().point)
  if(game.weapon==='laser'&&!drag?.drag)return startSkill('pulse',aim().point)
  const sweeping=game.weapon==='laser'
  if(!pay(sweeping?'sweep':'rocket',sweeping?2:1))return
  game.delay=.12
  const drawn=sweeping&&drag?.drag
  const dest=drawn?sweepPoint(pointer):aim().point
  if(sweeping&&!drawn&&game.mode==='pilot'&&dest.clone().sub(position).dot(camera.getWorldDirection(new V()))<14){
    dest.copy(sweepPoint(pointer))
  }
  const near=drawn?sweepPoint(drag.ndc):dest
  const port=sweeping?'beam':launcher()
  game.lastMount=port==='beam'||port==='salvo'?'ArmR':'Cannon'
  const pose=align(near,port)
  const start=player.port(port)
  if(!sweeping){
    const block=clearance(player,port,enemy)
    if(block)return blockedLaunch(block,player,false)
    const ray=new T.Ray(start,dest.clone().sub(start).normalize())
    const {point,unit,structures}=target(ray,enemy)
    game.recoil=.63
    game.impactPoint=point.clone()
    console.info('Direct launch',JSON.stringify({origin:start.toArray(),goal:point.toArray(),ap:game.ap,missiles:game.ammo.rocket,eye:camera.position.toArray(),pitch:game.pitch,yaw:player.root.rotation.y,scale:rig.scale}))
    missiles[0].position.copy(start)
    shot={kind:'rocket',barrier:structures[0]?.point===point&&structures[0].barrier,start,point,pose,direct:unit?.point===point?{part:unit.id,direction:ray.direction}:null,age:0,duration:Math.max(.35,point.distanceTo(start)/129)}
    fx.launch(start,ray.direction,false)
    return
  }
  const auto=!drawn
  const arc=auto?1.28:near.clone().sub(start).angleTo(dest.clone().sub(start))
  shot={kind:'sweep',start,focus:near,goal:dest,auto,arc,beamScale:rig.beamScale,age:0,duration:1.96,
    seen:new Set(),victims:new Set(),step:0,steps:2*Math.max(18,Math.ceil(arc*35))}
  fx.cue('charge',start)
  signal('光束蓄能','laser','',.38)
}
function beamDirection(s,f){
  if(!s.auto)return s.focus.clone().lerp(s.goal,f).sub(s.start).normalize()
  const d=s.goal.clone().sub(s.start).normalize()
  return d.applyAxisAngle(axis,(.5-f)*s.arc)
}
function scanBeam(s,dt){
  s.start=player.port('beam')
  if(s.age<.37){
    fx.lance(s.start,s.start.clone().add(new V(.1,.15,-.2)),null,false)
    return
  }
  const t=Math.min(1,(s.age-.37)/s.duration)
  game.recoil=.34;game.quake=Math.max(game.quake,.092)
  if(!s.sounding){fx.cue('sweep');s.sounding=true}
  const last=Math.floor(t*s.steps)
  for(;s.step<=last;s.step++){
    const f=s.step/s.steps
    const dir=beamDirection(s,f)
    const ray=new T.Ray(s.start,dir)
    const soil=bore.trace(ray,265)
    let range=soil?.distance??265
    const wall=gear.wallHit(ray,range)
    if(wall){
      range=wall.distance
      if(!s.wall){gear.blockHit(wall.point,dir,38);s.wall=true}
    }
    const first=target(ray,enemy,range)
    const unit=first.unit?.point===first.point?first.unit:null
    if(unit&&!s.victims.has(unit.id)){
      s.victims.add(unit.id)
      hurt(enemy,unit.id,Math.round((unit.id==='Core'?42:50)*s.beamScale),unit.point,dir)
      fx.armorHit(unit.point,dir,3.4)
    }
    const struck=district.sweep(ray,range,s.seen)
    const impact=struck.sort((a,b)=>a.distanceToSquared(s.start)-b.distanceToSquared(s.start))[0]
    if(impact&&s.step%4===0)fx.blast(impact,3.3)
    for(const pt of struck)fx.ignite(pt)
    s.head=ray.at(range,new V());s.contact=impact||unit?.point||wall?.point
    if(!wall&&soil&&(!s.scored||s.scored.distanceTo(s.head)>6)){
      s.scored=s.head.clone();excavate(s.head,5.6);fx.cutting(s.head,5,false,s.step)
    }
  }
  if(s.head)fx.lance(s.start,s.head,s.contact,last%5===0&&last!==s.lastSpark)
  s.lastSpark=last
  if(t===1){
    signal('扫射结束，切断 '+s.seen.size+' 个构件','break','×'+s.seen.size)
    game.delay=.12;shot=null
  }
}
function previewRoute(extra=null){
  const points=extra?[...route,extra]:route
  const n=planLength(points),distance=horizontal(foe,points.at(-1))
  const ok=n<=155&&n>=5
  line.draw(points,true,ok)
  $('length').textContent=Math.round(n)+' / '+155+' m'
  const count=points.length-1
  $('hint').innerHTML='<span class="salvo-nodes">'+'<i></i>'.repeat(count)+'<i class="empty"></i>'.repeat(4-count)+'</span>'+
    (n>155?'超程　⌫':n<5?'左键标定':symbol('aim')+(distance<=barrageRadius?'✓':Math.round(distance)+' m'))
  $('planCard').classList.toggle('inReach',ok&&distance<=barrageRadius)
  $('route').querySelector('[data-action=execute]').disabled=!ok
  $('route').querySelector('[data-action=undo]').disabled=!count
  return ok
}
function planPoint(){
  const ray=new T.Raycaster()
  ray.setFromCamera(pointer,camera)
  const p=ray.ray.intersectPlane(ground,new V())
  if(!p)return null
  p.x=clamp(p.x,-108,76);p.z=clamp(p.z,-118.5,132)
  // The enemy marker already locks the target. Map clicks preserve the
  // selected road position, including the pavement in front of its feet.
  return p
}
function addPoint(p){
  if(!p||route.at(-1).distanceTo(p)<1)return
  if(route.length>=5){signal('最多标定 4 处轰击点','barrage','4 / 4　⌫',1.4,true);return}
  route.push(p)
  fx.cue('ui_confirm')
  previewRoute()
}
function executeRoute(){
  if(!ready())return
  if(!previewRoute()){fx.cue('ui_error');return}
  if(!pay('barrage',2))return
  fx.cue('ui_confirm')
  shot={kind:'barrage',age:0,points:route.slice(1),index:0}
  setView('pilot')
  $('hud').classList.add('watch-strike')
  nextSalvo(shot)
}
function nextSalvo(s){
  const point=s.points[s.index]
  s.port=launcher(true)
  game.lastMount=s.port==='pod'?'Cannon':'ArmR'
  s.pose=align(point,s.port)
  s.pose.pitch=.91
  s.paths=[]
  s.duration=.79+horizontal(position,point)/175
  // World-space route guides belong to the tactical map. The pilot
  // follows the actual tracks and the impact footprints on the repeater.
  signal('弹群投放，第 '+(s.index+1)+' 个目标','barrage',(s.index+1)+' / '+s.points.length,1.1)
}
function salvo(s){
  // Let the last impact settle before returning control.
  if(s.index>=s.points.length){
    if(s.age>.94){
      shot=null;game.delay=.18;hud()
      $('hud').classList.remove('watch-strike')
    }
    return
  }
  const p=s.points[s.index]
  for(let i=0;i<missiles.length;i++){
    const age=s.age-i*.075
    if(age<0)continue
    const missile=missiles[i]
    if(!s.paths[i]){
      const start=player.port(s.port,i)
      const dir=p.clone().sub(start).setY(0).normalize()
      const side=new V(-dir.z,0,dir.x).multiplyScalar((i-1)*9)
      const lift=start.clone().addScaledVector(dir,9).add(side).setY(start.y+32)
      const apex=p.clone().addScaledVector(dir,-4).addScaledVector(side,1.45).setY(start.y+54)
      const end=p.clone().addScaledVector(side,.76)
      end.y=Math.max(bounds.lava,shafts.floorAt(end.x,end.z))
      s.paths[i]=new T.CubicBezierCurve3(start,lift,apex,end)
      s.paths[i].delay=i*.075
      missile.position.copy(start)
      fx.launch(start,s.paths[i].getTangent(0),false,false,'volley')
      game.recoil=.38
    }
    const t=Math.min(1,age/s.duration)
    const old=missile.position.clone(),path=s.paths[i]
    const next=path.getPoint(t)
    if(t>.51&&!path.hit){
      const step=next.clone().sub(old),len=step.length()
      const ray=new T.Ray(old,step.normalize())
      const wall=[gear.wallHit(ray,len),district.trace(ray,len)[0]].filter(Boolean).sort((a,b)=>a.distance-b.distance)[0],rock=bore.trace(ray,len)
      const contact=wall&&wall.distance<(rock?.distance??Infinity)?wall:rock
      if(contact){path.hit=contact.point;path.block=contact.barrier}
    }
    if(!path.done){
      missile.position.copy(path.hit||next)
      missile.lookAt(missile.position.clone().add(path.getTangent(t)))
      missile.visible=true
      fx.trail(old,missile.position,true,false,path)
      if(t>=1||path.hit){
        missile.visible=false;path.done=true
        if(path.block)gear.blockHit(missile.position,path.getTangent(t),13)
        else if(i===1)fireBlast(missile.position,barrageRadius,player,.77)
        else {
          excavate(missile.position,6.8)
          fx.blast(missile.position,5.5,'satellite')
          district.blast(missile.position,6.8,.58)
        }
      }
    }
  }
  if(s.paths.length===3&&s.paths.every(path=>path.done)){
    s.age=0
    s.index++
    if(game.phase!=='player')s.index=s.points.length
    if(s.index<s.points.length)nextSalvo(s)
    else line.hide()
  }
}
function hitStop(seconds){
  if(!reducedMotion)game.stop=Math.max(game.stop||0,seconds)
}
function site(){
  const ray=new T.Raycaster()
  ray.setFromCamera(pointer,camera)
  const point=ray.ray.intersectPlane(ground,new V())
  const dir=point?point.sub(position).setY(0):new V(0,0,-1).applyAxisAngle(axis,player.root.rotation.y)
  const n=clamp(dir.length(),rig.scale*3.3,rig.scale*5.5)
  const p=dir.normalize().multiplyScalar(n).add(position)
  p.y=surfaceAt(p.x,p.z)
  return p
}
const gate=new T.Mesh(new T.RingGeometry(.93,1,64),new T.MeshBasicMaterial({color:0xffbd57,transparent:true,opacity:.88,side:T.DoubleSide,depthWrite:false}))
gate.rotation.x=-Math.PI/2
gate.visible=false
scene.add(gate)
function selectBore(){
  if(!ready())return
  if(game.ap<2){lowPower(2);return}
  fx.cue('ui_select')
  setView('pilot')
  game.pick=true
  signal('左键选点下钻','drill','',1.4)
  gate.visible=true
  gate.scale.setScalar(3.4*rig.scale)
  $('reticle').classList.add('tracking')
}
function dive(){
  if(!ready()||!game.pick)return
  const entry=site()
  if(horizontal(entry,foe)<10||horizontal(entry,position)<3){fx.cue('ui_error');signal('落点过近','drill');return}
  if(!spend(2))return
  game.pick=gate.visible=false
  $('reticle').classList.remove('tracking')
  grab=null
  game.lastMount='ArmL'
  fx.cue('wind',position)
  game.fuel=game.fuelMax=game.move+65
  game.move=0
  const yaw=Math.atan2(position.x-entry.x,position.z-entry.z)
  const startYaw=player.root.rotation.y
  shot={kind:'burrow',stage:'dive',age:0,start:position.clone(),entry,startYaw,
    turn:Math.atan2(Math.sin(yaw-startYaw),Math.cos(yaw-startYaw)),pass:0}
  game.turnGoal=null
  $('hud').classList.add('watch-strike')
  signal('')
}
function emerge(){
  if(game.mode!=='drill'||shot)return
  shot={kind:'burrow'}
  startEruption(shot)
}
function eruptionInReach(){
  return horizontal(position,foe)<=eruptionRadius&&Math.abs(foe.y-surfaceAt(position.x,position.z))<rig.scale
}
function startEruption(s){
  game.turnGoal=null
  s.stage='rise';s.age=0;s.base=position.y
  const p=position.clone().setY(surfaceAt(position.x,position.z))
  bore.exit();setView('pilot')
  const d=horizontal(p,foe)
  const vec=foe.clone().sub(p).setY(0)
  if(vec.length()<2)vec.set(0,0,-1).applyAxisAngle(axis,player.root.rotation.y)
  vec.normalize()
  if(eruptionInReach()){
    const end=foe.clone().addScaledVector(vec,51-d*.48)
    const velocity=end.clone().sub(foe).multiplyScalar(1/1.46).setY(42.1)
    const side=Math.cos(enemy.root.rotation.y)*velocity.x-Math.sin(enemy.root.rotation.y)*velocity.z
    s.launch={end,velocity,side:side>0?1:-1}
  }
  // Vault clear of the rim, checking the landing footprint before touchdown.
  s.mouth=p.clone()
  s.reach=s.launch?d/rig.scale:2.9
  fx.cue('wind')
  let fallback
  for(const radius of [38,45,53,62,75,89]) {
    for(const offset of [0,1,-1,2,-2,3,-3,4,-4,5,-5,6,-6,7,-7,8]){
      const site=p.clone().addScaledVector(vec.clone().applyAxisAngle(axis,offset*Math.PI/8),radius)
      site.y=surfaceAt(site.x,site.z)
      if(!canExcavate(site)||horizontal(p,site)<rig.scale*3.84||shafts.holes.some(h=>horizontal(h,site)<h.radius+2.15))continue
      // A building can stop the launched chassis anywhere along the arc.
      // Reserve space for its whole path, including a near-side landing.
      const closest=s.launch?new T.Line3(foe,s.launch.end).closestPointToPoint(site,true,new V()):foe
      if(horizontal(site,closest)<(rig.scale+scale)*(s.launch?3.55:2.3))continue
      fallback??=site
      if(!district.occupied(site,rig.scale*1.6,rig.scale*6.8)){s.landing=site;break}
    }
    if(s.landing)break
  }
  s.landing??=fallback??p
  player.root.rotation.y=Math.atan2(-vec.x,-vec.z)
  game.pitch=-.14
  game.quake=.13
}
function tunnel(s,dt){
  if(s.stage==='dive'){
    const t=s.age,smooth=T.MathUtils.smoothstep
    player.root.rotation.y=s.startYaw+s.turn*smooth(t,0,.54)
    const tip=auger.localToWorld(new V(0,0,-8.4))
    const pavement=surfaceAt(tip.x,tip.z)
    if(!s.bite&&tip.y<=pavement&&t>.26){
      s.bite=t
      s.contact=tip.clone().setY(pavement+.14)
      game.entryContact=s.contact.clone()
      fx.cue('dive',s.contact);hitStop(.048);game.quake=.42
    }
    if(!s.bite)return
    const a=t-s.bite
    if(a>=.28&&a-dt<.28)fx.cue('jet')
    const run=smooth(a,.14,1.45)
    position.lerpVectors(s.start,s.entry,run)
    position.y=T.MathUtils.lerp(s.start.y,depth,smooth(a,.3,1.72))
    if(a>=s.pass*.104&&a<1.66){
      const p=s.contact.clone().lerp(s.entry,smooth(a,0,.58))
      const radius=rig.scale*(.84+3.08*smooth(a,0,.97))
      const bottom=Math.max(depth,Math.min(-1.6,tip.y-1.35,position.y-2.1))
      shafts.sink(p,radius,bottom,s.pass===0)
      if(a<1.12){
        fx.cutting(p,radius*1.68,false,s.pass)
        if(s.pass%3===0){fx.dust(p,radius*.46);fx.chips(p,11)}
        if(s.pass===4)district.blast(p,radius+3,1.3)
      }
      game.quake=Math.max(game.quake,.19)
      s.pass++
    }
    if(a>=1.72){
      position.copy(s.entry).setY(depth)
      shafts.sink(s.entry,rig.scale*3.92,depth,false)
      setView('drill');bore.enter(position,rig.scale)
      shot=null;hud()
    }
  }else{
    const t=s.age
    const launch=s.launch
    if(t>=.74&&t-dt<.74)fx.cue('jet')
    // Index the wrist underground. The bit advances through the road
    // first, then the chassis climbs over the rim without a free jump.
    const smooth=T.MathUtils.smoothstep
    const lift=smooth(t,.36,1.56)
    const step=smooth(t,1.02,1.82)
    const crown=rig.scale*.62
    position.lerpVectors(s.mouth,s.landing,step)
    // Feed the spindle along its axis until loaded, then let the legs
    // drive the rest of the stroke. Both frame sizes meet the road at
    // the same point in the cycle without moving the wrist off the arm.
    // Guide the entire chassis by the tip while it is cutting. The rotor
    // travels with the wrist at its manufactured radius and length.
    const full=auger.localToWorld(new V(0,0,-8.4)).y-position.y
    const travel=s.base+(s.mouth.y+crown-s.base)*lift+(s.landing.y-s.mouth.y-crown)*smooth(t,1.56,1.82)
    const feed=-5.6+5.6*smooth(t,.08,.33)+4.5*smooth(t,.33,.58)
    const bias=smooth(t,0,.33)*(1-smooth(t,.58,1.03))
    position.y=Math.max(s.base,T.MathUtils.lerp(travel,s.mouth.y+feed-full,bias))
    const tip=auger.localToWorld(new V(0,0,-8.4))
    const wasOpen=s.open
    if(!s.open&&tip.y>=s.mouth.y){
      s.open=true
      bore.mark(s.mouth,s.base,rig.scale*3.52)
      const contact=tip.clone().setY(s.mouth.y+.18)
      fx.cutting(contact,13,false,0);fx.dust(contact,12)
      game.quake=.37
      district.blast(s.mouth,rig.scale*3.72,1.32)
    }
    if(!s.open&&t>=1.52){s.open=true;bore.mark(s.mouth,s.base,rig.scale*3.52)}
    if(!wasOpen&&s.open)fx.cue('emerge')
    if(s.open&&!s.hit&&tip.y>=s.mouth.y+4.4){
      s.hit=true
      const contact=tip.clone().setY(4.4)
      district.blast(s.mouth.clone().setY(10),12.6,1.55)
      player.invulnerable=1.6
      if(launch){
        const part=nearLeg(enemy,contact)
        s.cutPart=part
        const damage=Math.round(20+17*(1-s.reach*rig.scale/eruptionRadius))
        fx.armorHit(contact,axis,12.5);hitStop(.088);fx.cue('clash',contact)
        s.cutAt=t
        s.pass=0
        if(part!=='Core')hurt(enemy,part,damage+8,contact,axis)
        hurt(enemy,'Core',damage,contact,axis,part!=='Core')
        fall=knockdown(enemy,physics,launch.velocity,launch.side,shafts)
        game.quake=.85
      }else fx.chips(contact,18)
    }
    if(s.cutAt&&t-s.cutAt<.36){
      const stroke=t-s.cutAt
      const joint=enemy.targets[s.cutPart]
      const plate=s.cutPart==='Core'?enemy.parts.Core.localToWorld(new V(0,4.45,0)):
        (enemy.hp[s.cutPart]?joint.getObjectByName('Ankle'):joint.getObjectByName('Knee')).getWorldPosition(new V())
      if(plate&&Math.abs(plate.y-tip.y)<7&&horizontal(plate,tip)<9){
        while(s.pass<=Math.floor(stroke/.048)){
          const spot=tip.clone().lerp(plate,.45)
          fx.cutting(spot,4.1+stroke*7,true,s.pass++)
        }
      }
    }
    if(!s.touchdown&&t>=1.82){
      s.touchdown=true
      fx.cue('land',s.landing)
      player.land(1)
      fx.dust(s.landing,4)
      game.quake=Math.max(.43,game.quake)
      if(district.occupied(s.landing,rig.scale*1.6,rig.scale*6.8)){
        district.blast(s.landing.clone().setY(6),10,1.4)
      }
    }
    if(t>=2.04&&(!fall||game.phase==='win')){
      position.y=s.landing.y
      const range=horizontal(position,foe)
      const parallax=game.external?Math.atan2(4.1*rig.scale,Math.max(range,12)):0
      player.root.rotation.y=Math.atan2(position.x-foe.x,position.z-foe.z)+parallax
      enemy.root.rotation.x=enemy.root.rotation.z=0
      $('hud').classList.remove('watch-strike')
      shot=null;game.delay=.28
    }
  }
}
function startSkill(kind,goal){
  const dir=goal.clone().sub(position).setY(0).normalize()
  const forward=new V(0,0,-1).applyQuaternion(player.root.quaternion)
  // Shoulder parallax at melee distance is much larger than at the gun zero.
  // Project onto the striking plane when looking past a nearby silhouette.
  if(kind==='hammer'&&game.mode==='pilot'){
    const lateral=new V(-forward.z,0,forward.x)
    const strike=rig.scale*5.75
    const toward=goal.clone().sub(position)
    if(game.external&&(toward.dot(forward)>strike*1.38||Math.abs(pointer.x)<.06)){
      // The centre of the third-person reticle follows the chassis bearing.
      // Preserve manual horizontal aim on either side of centre.
      const x=pointer.x/camera.projectionMatrix.elements[0]
      dir.copy(forward).addScaledVector(lateral,x*2.25).normalize()
    }
  }
  if(!dir.lengthSq()||dir.dot(forward)<.48)dir.copy(forward)
  const anchor=position.clone().addScaledVector(forward,rig.scale*3.64)
  if(kind==='wall'&&(shafts.blocks(anchor.x,anchor.z)||horizontal(anchor,foe)<scale*2||
    district.occupied(anchor,1,rig.scale*6))){
    signal('掩体前方需要平整空地','break','×',1,true);return
  }
  if(!pay(kind,kind==='charge'?2:1))return
  const duration=({burst:.55,pulse:.46,hammer:1.32,charge:1.54,wall:1.04,throwBit:1.6})[kind]
  shot={skill:true,kind,age:0,goal,dir,anchor,origin:position.clone(),duration,index:0}
  game.lastMount=['wall','charge','throwBit'].includes(kind)?'ArmL':kind==='burst'?'Core':'ArmR'
  if(kind==='charge'||kind==='hammer'){
    game.turnGoal=null
    shot.startYaw=player.root.rotation.y
    const a=Math.atan2(-dir.x,-dir.z)-shot.startYaw
    shot.turn=Math.atan2(Math.sin(a),Math.cos(a))
  }
  if(kind==='pulse')shot.pose=align(goal,'beam')
  if(kind==='charge'||kind==='wall'||kind==='hammer')fx.cue('equip',position)
  if(kind==='throwBit')fx.cue('wind',position)
}
function skillPose(s,dt){
  const t=s.age+dt,f=T.MathUtils.smoothstep
  if(s.kind==='hammer'){
    const swing=f(Math.min(t,s.contactTime??t),.49,.77)
    const recover=1-f(t,.9,1.32)
    const drive=swing*recover
    const wind=f(t,0,.48)*(1-swing)*recover
    return {yaw:0,pitch:0,smash:{drive,wind}}
  }
  if(s.kind==='wall'||s.kind==='charge')return {guard:true,yaw:0,pitch:0,rush:f(t,.08,.34)*(1-f(t,1.2,1.54))}
  return s.pose||{yaw:0,pitch:0}
}
function skillStep(s,dt){
  const t=s.age,k=rig.scale,f=T.MathUtils.smoothstep
  if(s.turn!==undefined)player.root.rotation.y=s.startYaw+s.turn*f(t,0,.24)
  function finish(){
    shot=null;game.delay=.14
    if(!available(game.weapon))game.weapon=available('laser')?'laser':available('burst')?'burst':'hammer'
    hud()
  }
  if(s.kind==='pulse'||s.kind==='burst'){
    const pulse=s.kind==='pulse'
    if(t>=.075+s.index*.145&&s.index<(pulse?1:3)){
      const a=pulse?player.port('beam'):gear.muzzle.getWorldPosition(new V())
      const b=s.goal.clone()
      if(!pulse){
        b.x+=(s.index-1)*3.74;b.z+=s.index===1?0:1.44
        if(s.index>0)game.ammo.burst--
        gear.spin()
        hud()
      }
      const dir=b.sub(a).normalize()
      const {unit,point,structures,terrain}=target(new T.Ray(a,dir),enemy,355)
      if(pulse)fx.beam(a,point)
      else fx.kinetic(a,point,dir,unit?.point===point||structures[0]?.point===point)
      game.recoil=pulse?.41:.24;game.quake=Math.max(game.quake,.18)
      if(unit?.point===point){
        const damage=pulse?Math.round(15*rig.beamScale):4
        fx.armorHit(point,dir,pulse?7:3.8)
        hurt(enemy,unit.id,damage,point,dir)
        if(unit.id!=='Core')hurt(enemy,'Core',pulse?6:2,point,dir,true)
      }else if(structures[0]?.barrier&&structures[0].point===point)gear.blockHit(point,dir,pulse?14:4)
      else if(terrain?.point===point||structures[0]?.point===point){
        district.blast(point,pulse?7.7:4.6,pulse?.76:.44)
        if(terrain?.point===point){
          const p=point.clone()
          excavate(p,pulse?6:3.84)
          fx.cutting(p,pulse?5.9:3.6,false,s.index)
        }
      }
      s.index++
    }
  }else if(s.kind==='wall'){
    if(t>=.24&&!s.spent){
      game.leftSpent=s.spent=true
      gear.beginWall(s.anchor,k);hud()
    }
    if(s.spent)gear.expand(t-.24)
    if(t>.46&&!s.hit){
      s.hit=true
      fx.dust(s.anchor,8);fx.cue('block',s.anchor);hitStop(.052);game.quake=.48
    }
  }else if(s.kind==='throwBit'){
    if(t>=.24&&!s.spent){
      game.leftSpent=s.spent=true
      const pivot=auger.getWorldPosition(new V())
      s.dir=s.goal.clone().sub(pivot).normalize()
      s.start=gear.eject(s.dir)
      const {point,unit}=target(new T.Ray(s.start,s.dir),enemy,328)
      s.point=point;s.part=unit?.point===point?unit.id:null
      s.length=point.distanceTo(s.start);s.bitLength=gear.bit.scale.z*8.4
      s.duration=.24+Math.max(0,(s.length-s.bitLength)/151)
      game.recoil=.7;fx.launch(s.start,s.dir,false,false,'throw');hud()
    }
    if(s.spent){
      const p=gear.bit.position,old=p.clone()
      p.copy(s.start).addScaledVector(s.dir,Math.max(0,s.length-s.bitLength)*(s.duration<=.24?1:Math.min(1,(t-.24)/(s.duration-.24))))
      gear.bit.rotateZ(dt*29)
      fx.trail(old,p,true,false,s)
      if(t>=s.duration){
        gear.bit.visible=false
        fx.cutting(s.point,15,!!s.part,1);hitStop(.096)
        fireBlast(s.point,24,player,1.36,s.part?{part:s.part,direction:s.dir}:null)
      }
    }
  }else if(s.kind==='hammer'){
    if(!s.hit&&t>=.43&&t<.93){
      const contact=gear.sweepHead(s,(ray,d)=>target(ray,enemy,d))
      if(contact){
        s.hit=true;s.contactTime=t
        const {point:p,unit,structures,terrain}=contact
        if(structures[0]?.barrier&&structures[0].point===p)gear.blockHit(p,s.dir,55)
        else if(unit?.point===p){
          const damage=rig.layout.Core==='heavy'?39:32
          if(unit.id!=='Core')hurt(enemy,unit.id,Math.round(damage*.42),p,s.dir,true)
          hurt(enemy,'Core',damage,p,s.dir)
          fx.armorHit(p,s.dir,14);reaction.push(enemy,s.dir,2.45)
        }else{
          if(terrain?.point===p)excavate(p,17)
          district.blast(p,21,1.4);fx.dust(p,13);fx.cutting(p,9,false,0)
        }
        fx.cue('hammer',p)
        game.quake=.91;hitStop(.099)
      }
    }
  }else if(s.kind==='charge'){
    if(!s.hit){
      const travel=99*f(t,.24,1.28)
      if(!s.index&&travel>0)fx.cue('jet',position)
      const n=Math.ceil((travel-s.index)/1.7)
      const from=position.clone()
      for(let i=1;i<=n;i++){
        const p=s.origin.clone().addScaledVector(s.dir,s.index+(travel-s.index)*i/n)
        if(shafts.solidAt(p.x,position.y+2.5,p.z)){fx.cue('clash',p);s.hit=true;break}
        position.copy(p.setY(position.y))
        if(position.distanceTo(foe)<(k+scale)*2.48){
          s.hit=true
          const normal=foe.clone().sub(position).setY(0).normalize()
          const point=foe.clone().addScaledVector(normal,-scale*1.9).setY(scale*4.72)
          hurt(enemy,'Core',40,point,normal)
          fx.armorHit(point,normal,16);fx.cutting(point,10,true,1)
          fx.cue('clash',point);hitStop(.108);game.quake=1
          if(enemy.hp.Core)fall=knockdown(enemy,physics,normal.multiplyScalar(29).setY(17),1,shafts)
          break
        }
      }
      s.index=travel
      if(!position.equals(from)){
        scrape(player,from,position)
        if(!s.dust||t>s.dust){
          s.dust=t+.11
          for(const side of [-1,1]){
            const p=from.clone().add(new V(s.dir.z*side*7,0,-s.dir.x*side*7))
            fx.dust(p,8);fx.cutting(p,3.1,false,side)
          }
        }
      }
    }
    if(fall)return
  }
  if(t>=s.duration&&shot===s)finish()
}

function shootGun(goal){
  if(!pay('gun',2))return
  game.lastMount='Cannon'
  const pose=align(goal,'gun')
  // The shell leaves the actual muzzle, including elevation for gravity.
  // A surface between the shoulder bearing and the port intercepts it first.
  const speed=rig.layout.Cannon==='rail'?216:145
  const pivot=player.support('gun')
  const delta=goal.clone().sub(pivot)
  const distance=Math.hypot(delta.x,delta.z)
  const span=player.muzzle().distanceTo(pivot)
  let pitch=pose.pitch
  for(let i=0;i<3;i++){
    const run=Math.max(0,distance-Math.cos(pitch)*span)
    const fall=4.905*(run/(speed*Math.max(.05,Math.cos(pitch))))**2
    pitch=Math.atan2(delta.y+fall,distance)
  }
  pose.pitch=clamp(pitch,-1.39,1.35)
  pose.barrel=true
  player.update(0,false,false,0,0,pose)
  const block=clearance(player,'gun',enemy)
  if(block)return blockedLaunch(block,player,true,rig.layout.Cannon==='rail')
  const start=player.muzzle()
  const axisLine=start.clone().sub(player.support('gun'))
  const path=trajectory(start,{azimuth:headingOf(axisLine),elevation:pose.pitch/rad,speed},(ray,len)=>{
    const {point,unit,structures,terrain}=target(ray,enemy,len)
    if(unit?.point===point)return unit
    return structures[0]?.point===point?structures[0]:terrain
  })
  const direct=path.hit?.id?{part:path.hit.id,direction:path.velocity.clone().setY(path.velocity.y-9.81*path.flight)}:null
  shot={kind:'shell',age:0,pose,...path,rail:rig.layout.Cannon==='rail',direct}
  fx.launch(start,path.velocity.clone().normalize(),true,rig.layout.Cannon==='rail')
  shell.position.copy(start);shell.visible=true
  game.recoil=1;game.quake=.48
}
function updateShot(dt){
  if(!shot)return
  const s=shot
  s.age+=dt
  if(s.skill)return skillStep(s,dt)
  if(s.kind==='barrage')return salvo(s)
  if(s.kind==='sweep')return scanBeam(s,dt)
  if(s.kind==='burrow')return tunnel(s,dt)
  const ballistic=s.kind==='shell'
  const projectile=ballistic?shell:missiles[0]
  const prev=projectile.position.clone()
  const t=ballistic?Math.min(1,s.age*1.32/s.flight):Math.min(1,s.age/s.duration)
  if(ballistic){
    const u=t*s.flight
    shell.position.copy(s.origin).addScaledVector(s.velocity,u)
    shell.position.y-=4.905*u*u
  }else{
    projectile.visible=true
    projectile.position.lerpVectors(s.start,s.point,avenue?t:t*(.6+.4*t))
    if(avenue){
      // The cover seen at launch can be moving. Sweep each flight segment
      // against the current building, road fragments, soil and opponent.
      const delta=projectile.position.clone().sub(prev)
      const distance=delta.length()
      if(distance>1e-6){
        const ray=new T.Ray(prev,delta.normalize())
        const hit=target(ray,enemy,distance+.005)
        const unit=hit.unit?.point===hit.point
        const wall=hit.structures[0]?.point===hit.point
        const soil=hit.terrain?.point===hit.point
        if(unit||wall||soil){
          s.point=hit.point.clone()
          s.contact=unit?'armor':wall?'structure':'terrain'
          s.barrier=wall&&hit.structures[0].barrier
          s.direct=unit?{part:hit.unit.id,direction:ray.direction}:null
          projectile.position.copy(s.point)
          game.impactPoint=s.point.clone()
        }
      }
    }
    if(projectile.position.distanceToSquared(s.point)>1e-8)projectile.lookAt(s.point)
  }
  fx.trail(prev,projectile.position,!ballistic,s.rail,s)
  const impact=ballistic?s.end:s.point,radius=ballistic?28:22
  if(t>=1||s.contact){
    if(!ballistic)console.info('Direct contact',JSON.stringify({point:projectile.position.toArray(),ap:game.ap,missiles:game.ammo.rocket,contact:s.contact||'fuse'}))
    projectile.visible=false;shot=null
    if(s.barrier||s.hit?.barrier)gear.blockHit(ballistic?s.end:s.point,projectile.position.clone().sub(prev).normalize(),32)
    else fireBlast(impact,radius,player,ballistic?1.52:.79,s.direct,
      s.contact,avenue?projectile.position.clone().sub(prev):undefined)
    game.delay=.125
  }else if(avenue&&!s.barrier&&!s.hit?.barrier){
    if(s.warmPaving===undefined){
      const h=impact.y-surfaceAt(impact.x,impact.z)
      s.warmPaving=Math.abs(h)<radius?warmPaving(impact,Math.sqrt(radius*radius-h*h)):null
    }
    if(s.warmPaving&&!s.warmPaving())s.warmPaving=null
  }
}
function openHangar(){
  clearFall()
  keys.clear();grab=null;fx.reset()
  $('hud').hidden=true
  hangar.open()
}
function outfit(build){
  const reuse=diagram&&Object.keys(build.layout).every(key=>build.layout[key]===rig.layout[key])
  rig=build
  player.wear.restore()
  dressTitan(player,rig)
  player.restoreParts()
  player.update(1)
  if(!reuse)diagram=makeSchematic($('parts'),player,$('rear'))
  player.root.scale.setScalar(rig.scale)
  bindPilotedHull()
}
function launch(build){
  $('hud').hidden=false
  fx.unlock()
  outfit(build)
  reset(!!game)
  fx.cue('deploy')
  signal('')
}
function available(a){
  if(game.mode==='drill'){
    if(a==='drill')return true
    if(!['laser','rocket','gun','burst','end-turn'].includes(a))return false
  }
  if(a==='hammer')return !!player.hp.ArmR
  if(a==='burst')return player.hp.Core&&game.ammo.burst>0
  if(a==='charge'||a==='wall')return player.shield&&player.hp.ArmL&&(a==='wall'||supports(player)===2)
  if(a==='throwBit')return rig.drill&&player.hp.ArmL&&!game.leftSpent
  if(game.ammo[a]===0)return false
  if(a==='drill')return rig.drill&&!game.leftSpent&&player.hp.ArmL&&supports(player)===2
  if(a==='gun')return rig.gun&&player.hp.Cannon
  if(a==='laser')return rig.laser&&player.hp.ArmR
  if(a==='drone')return rig.drone&&player.hp.Head
  if(a==='rocket')return rig.rocket&&((rig.layout.Cannon!=='rail'&&player.hp.Cannon)||(rig.layout.ArmR==='salvo'&&player.hp.ArmR))
  if(a==='barrage')return rig.barrage&&(rig.layout.Cannon==='pod'&&player.hp.Cannon||rig.layout.ArmR==='salvo'&&player.hp.ArmR)
  return true
}
function command(action){
  if(!game||!$('hangar').hidden)return
  fx.unlock()
  if(!$('help').hidden&&!['help','cancel','mute'].includes(action))return
  if(action==='perspective'){
    if(['pilot','drill'].includes(game.mode)&&$('end').hidden){
      game.external=!game.external
      fx.cue('engage')
      if(grab?.button===0)line.hide()
      grab=null
      perspective()
      track(0)
      instruments()
    }
    return
  }
  if(action==='zoom'&&game.mode==='pilot'){
    if(grab?.button===0)return
    if(!game.zoom)game.zoomPoint=pointer.clone()
    game.zoom=!game.zoom
    fx.cue('ui_select')
    return
  }
  if(action==='reset'){
    reset()
    fx.cue('deploy')
    return
  }
  if(action==='hangar'){openHangar();fx.cue('ui_confirm');return}
  if(action==='mute'){
    muted=!muted;fx.mute(muted)
    if(!muted)fx.cue('ui_confirm')
    const sound=document.querySelector('[data-action="mute"]')
    sound.setAttribute('aria-pressed',String(muted))
    sound.dataset.hint=muted?'打开声音':'静音'
    sound.setAttribute('aria-label',sound.dataset.hint)
    return
  }
  if(action==='help'||action==='cancel'&&!$('help').hidden){
    if($('end').hidden){
      $('help').hidden=!$('help').hidden;keys.clear();grab=null
      fx.audio.pause(!$('help').hidden)
      if($('help').hidden)fx.cue('ui_select')
      $('ops').inert=document.querySelector('footer').inert=!$('help').hidden
    }
    return
  }
  if(!$('help').hidden||game.phase!=='player'||shot)return
  if(game.pick){
    if(action==='execute'||action==='drill'){dive();return}
    game.pick=gate.visible=false
    $('reticle').classList.remove('tracking')
  }
  if(game.mode==='drill'){
    if(['drill','execute'].includes(action)){emerge();return}
    if(action==='cancel')return
  }
  if(action==='end-turn'){
    if(fall)return
    if(reaction.busy){game.finishAfterImpact=true;return}
    if(game.mode==='plan')setView('pilot')
    grab=null;game.phase='enemy';game.enemyTimer=0
    fx.cue('ui_confirm')
    game.response=game.mode==='drill'||game.enemyBuried
      ?pursuit(player,enemy,game.mode==='drill',shafts,district)
      :response(player,enemy,shafts,district,game.round,game.lastMount)
    game.lastMount=null
    hud();return
  }
  if(action==='cancel'){fx.cue('ui_select');setView('pilot');return}
  if(action==='undo'&&game.mode==='plan'){
    if(route.length>1){route.pop();fx.cue('ui_select')}
    previewRoute();return
  }
  if(action==='execute'&&game.mode==='plan'){executeRoute();return}
  if(game.ammo[action]===0){signal('弹药耗尽','break','0 · F',1,true);return}
  if(!available(action)){signal('该功能未装配或对应部位已损毁','error','×',1.15,true);return}
  if(action==='drill'){selectBore();return}
  if(action==='barrage'){
    if(game.mode==='plan'){fx.cue('ui_select');setView('pilot');return}
    if(game.energy<1){signal('反应堆能量不足','power','0 / 1',1,true);return}
    if(game.ap<2){lowPower(2);return}
    fx.cue('ui_select')
    route=[position.clone().setY(0)];setView('plan');track();previewRoute();return
  }
  if(action==='drone'){fx.cue('ui_select');setView(game.mode==='drone'?'pilot':'drone')}
  if(['laser','rocket','gun','burst','hammer','charge','wall','throwBit'].includes(action)){
    if(game.mode==='plan')setView('pilot')
    fx.cue('ui_select')
    game.weapon=action;hud()
  }
}
const mapKeys={KeyF:'hammer',KeyG:'throwBit',KeyC:'charge',KeyX:'wall',Digit7:'burst',KeyV:'perspective',KeyZ:'zoom',Digit1:'laser',Digit2:'rocket',Digit3:'drill',Digit4:'drone',Digit5:'gun',Digit6:'barrage',Space:'execute',KeyB:'hangar',Escape:'cancel',Backspace:'undo',KeyR:'reset',KeyH:'help',KeyM:'mute',Enter:'end-turn'}
window.addEventListener('keydown',e=>{
  if(e.altKey||e.ctrlKey||e.metaKey||!game||!$('hangar').hidden)return
  if(['KeyP','KeyO','Escape'].includes(e.code)&&$('help').hidden&&game.mode==='pilot'&&
      !grab&&(!shot||shot.kind==='rocket')&&$('end').hidden&&(game.observer||e.code!=='Escape')){
    e.preventDefault()
    if(e.repeat||(e.code==='KeyO'&&!game.impactPoint))return
    observe(e.code===game.observer||e.code==='Escape'?null:e.code)
    return
  }
  if(game.observer)return
  if(mapKeys[e.code]){
    e.preventDefault()
    if(!e.repeat)command(mapKeys[e.code])
  }else if($('help').hidden)keys.add(e.code)
})
window.addEventListener('keyup',e=>keys.delete(e.code))
window.addEventListener('blur',()=>{keys.clear();grab=null})
document.querySelectorAll('#hud button[data-action]').forEach(button=>button.onclick=()=>{button.blur();command(button.dataset.action)})
function aimAt(e){
  pointer.set(e.clientX/innerWidth*2-1,1-e.clientY/innerHeight*2)
  $('reticle').style.left=e.clientX+'px'
  $('reticle').style.top=e.clientY+'px'
}
$('lock').onclick=()=>{if(game.mode==='plan'&&ready())addPoint(foe.clone().setY(0))}
canvas.oncontextmenu=e=>e.preventDefault()
canvas.onpointerdown=e=>{
  if(game.observer||!ready()||![0,2].includes(e.button))return
  fx.unlock();aimAt(e)
  if(game.mode==='plan'){
    if(e.button===2)command('undo')
    else addPoint(planPoint())
    return
  }
  if(game.pick&&e.button===0){dive();return}
  if(e.button===0&&game.weapon!=='laser'){
    fire(null)
    return
  }
  canvas.setPointerCapture(e.pointerId)
  grab={x:e.clientX,y:e.clientY,yaw:player.root.rotation.y,pitch:game.mode==='drone'?game.scoutPitch||0:game.pitch,drag:false,button:e.button,ndc:pointer.clone()}
}
canvas.onpointermove=e=>{
  aimAt(e)
  if(!grab||game.phase!=='player')return
  const x=e.clientX-grab.x,y=e.clientY-grab.y
  if(!grab.drag&&Math.hypot(x,y)<5)return
  grab.drag=true
  if(!grab.button){
    if(game.weapon!=='laser')return
    line.draw([sweepPoint(grab.ndc),sweepPoint(pointer)],true,true,false)
    return
  }
  const gain=game.zoom?.42:1
  game.turnGoal=grab.yaw-x*.0045*gain
  if(game.mode==='drone')game.scoutPitch=clamp(grab.pitch-y*.003,-.58,.52)
  else game.pitch=clamp(grab.pitch-y*.003*gain,-1.15,.98)
}
canvas.addEventListener('wheel',e=>{
  if(!game?.observer&&game?.mode==='pilot'&&$('help').hidden&&$('hangar').hidden){
    aimAt(e)
    if(game.zoom!==(e.deltaY<0))command('zoom')
    e.preventDefault()
  }
},{passive:false})
canvas.onpointercancel=()=>{grab=null;line.hide()}
canvas.onpointerup=e=>{
  if(!grab)return
  if(grab.button===2&&game.mode==='pilot'){
    aimAt(e)
    if(!grab.drag)command('zoom')
  }else aimAt(e)
  line.hide()
  if(grab.button===0)fire(grab)
  grab=null
}
function counterHit(order,hit,dir){
  const {id,point,shield}=hit
  const gun=order.weapon==='gun'
  fx.armorHit(point,dir,shield?6.1:gun?6.6:4.9,shield)
  hurt(player,id,shield?(gun?11:5):gun?(enemy.hp.Head?24:15):9,point,dir,false,shield)
  if(gun)reaction.push(player,dir,.82,shield)
}
// The intended target only sets the aim. Resolve the first solid surface
// along each segment, including an intact shield, scenery or an exposed limb.
function intercept(start,dir,length){
  const {point,unit,structures,terrain}=target(new T.Ray(start,dir),player,length)
  if(unit?.point===point)return {id:unit.id,point,shield:!!unit.object.userData.shield}
  if(structures[0]?.point===point||terrain?.point===point)return {point,barrier:structures[0]?.point===point&&structures[0].barrier}
}
function counterFire(order){
  const start=enemy.port(order.weapon)
  const obstruction=clearance(enemy,order.weapon,player)
  if(obstruction){
    const dir=obstruction.point.clone().sub(enemy.support(order.weapon)).normalize()
    if(order.weapon==='beam')fx.beam(enemy.support(order.weapon),obstruction.point)
    else fx.launch(obstruction.point,dir,true)
    if(obstruction.barrier)gear.blockHit(obstruction.point,dir,27)
    else if(obstruction.id)counterHit(order,obstruction,dir)
    else fireBlast(obstruction.point,6.8,enemy)
    return
  }
  const p=contactPoint(start,order)
  const delta=p.clone().sub(start)
  if(order.weapon==='beam'){
    const dir=delta.normalize()
    const hit=intercept(start,dir,220)
    fx.beam(start,hit?.point||start.clone().addScaledVector(dir,220))
    if(hit?.barrier)gear.blockHit(hit.point,dir,27)
    else if(hit?.id)counterHit(order,hit,dir)
    else if(hit)fireBlast(hit.point,6.8,enemy)
    return
  }
  // Use the same world shell as the pilot. The two turns cannot overlap.
  const flight=Math.max(.07,delta.length()/85)
  const velocity=delta.divideScalar(flight)
  velocity.y+=4.905*flight
  order.shell={start,flight:flight+.36,velocity,age:0}
  shell.position.copy(start);shell.visible=true
  fx.launch(start,velocity,true)
}
function advanceCounter(order,dt){
  const s=order.shell
  const t=s.age=Math.min(s.flight,s.age+dt)
  const next=s.start.clone().addScaledVector(s.velocity,t)
  next.y-=4.905*t*t
  const delta=next.clone().sub(shell.position)
  const len=delta.length()
  if(!len)return
  const dir=delta.normalize()
  const hit=intercept(shell.position,dir,len)
  if(hit)next.copy(hit.point)
  fx.trail(shell.position,next,false,false,s)
  shell.position.copy(next)
  if(!hit&&t<s.flight)return
  shell.visible=false;order.shell=null
  if(hit?.barrier)gear.blockHit(hit.point,dir,27)
  else if(hit?.id)counterHit(order,hit,dir)
  else if(hit)fireBlast(hit.point,6.8,enemy)
}
function playEnemy(dt){
  if(game.phase!=='enemy')return
  player.root.updateWorldMatrix(true,true)
  const order=game.response
  const t=game.enemyTimer
  game.enemyTimer+=dt
  let walking=false
  if(order.pursuit&&t<order.walkTime){
    const opened=order.opened
    walking=advancePursuit(order,game.enemyTimer,foe,shafts,scale)
    if(!opened&&order.opened)fx.cue(order.descend?'dive':'emerge',foe)
    game.enemyBuried=order.descend||game.enemyTimer<order.walkTime
    if(walking&&Math.floor(t*6)!==Math.floor(game.enemyTimer*6))fx.cutting(foe,5,false,Math.floor(t*6))
  }else if(t<order.walkTime&&supports(enemy)){
    const next=order.from.clone().lerp(order.destination,Math.min(1,game.enemyTimer/order.walkTime))
    if(foe.distanceToSquared(next)>1e-9&&!shafts.blocks(next.x,next.z)&&!gear.crosses(foe,next,1.35)){
      scrape(enemy,foe,next)
      foe.copy(next)
      suitContact(enemy,player)
      walking=true
    }
  }
  const dir=position.clone().sub(foe)
  enemy.root.rotation.y=Math.atan2(-dir.x,-dir.z)
  if(t<order.trigger&&order.weapon)order.pose=aimResponse(enemy,order)
  const recoil=t<order.trigger?0:Math.max(0,1-(t-order.trigger)*3.6)
  enemy.update(dt,walking,!!order.pursuit&&walking,recoil,0,order.pose)
  const foot=enemy.footfall
  if(foot)stepAt(foot,scale)
  if(t<order.trigger&&game.enemyTimer>=order.trigger)counterFire(order)
  if(order.shell)advanceCounter(order,Math.min(dt,game.enemyTimer-order.trigger))
  if(game.enemyTimer>(order.finish??(order.weapon?2.15:1))&&!order.shell&&!reaction.busy&&game.phase==='enemy'){
    game.phase='player';game.response=null;game.round++;game.ap=3;game.energy=Math.min(3,game.energy+1);game.move=rig.move*mobility(player)
    fx.cue('turn')
    if(game.mode==='drill'){game.fuel=game.fuelMax=game.move;game.move=0}
    hud()
    $('ap').animate([{filter:'brightness(3)'},{filter:'brightness(1)'}],{duration:600})
  }
}
function stepAt(foot,k){
  foot.y=.18
  fx.cue('step',foot,k/8.4)
  fx.dust(foot,k*.81)
  if(horizontal(position,foot)<32)game.quake=Math.max(game.quake,k*.034)
}
function clash(u,v,p,n,part,other){
  if(game.clash>0)return
  game.clash=.29
  u.strike(p,27,part,false,n.clone().negate())
  if(v){
    v.strike(p,32,other,false,n)
    reaction.push(v,n,.95)
  }
  fx.armorHit(p,n,3.8);fx.cutting(p,1.6,true,1)
  fx.cue('clash',p);fx.cue('debris',p,.63)
  game.quake=Math.max(game.quake,.54);hitStop(.061)
  game.contacts=(game.contacts||0)+1
  game.lastCollision={part,other,point:p.clone()}
}
function shoulder(u,id){
  return u.parts[id].localToWorld(new V(id==='ArmL'?-.38:.38,-.33,-.21))
}
function brushShoulders(u,turn){
  for(const id of ['ArmL','ArmR']){
    if(!u.hp[id])continue
    const end=shoulder(u,id)
    const start=end.clone().sub(u.root.position).applyAxisAngle(axis,-turn).add(u.root.position)
    const delta=end.clone().sub(start),len=delta.length()
    if(!len)continue
    const ray=new T.Ray(start,delta.normalize())
    const hit=district.trace(ray,len+u.root.scale.x*.97)[0]
    if(hit){
      district.blast(hit.point,2.65,.85)
      clash(u,null,hit.point,delta,id)
    }
  }
  suitContact(u,u===player?enemy:player)
}
function suitContact(u,v){
  if(u.root.position.distanceTo(v.root.position)>62||game.clash>0)return
  const step=u.root.scale.x+v.root.scale.x
  let best=Infinity,point,first,second
  for(const a of ['ArmL','ArmR'])for(const b of ['ArmL','ArmR']){
    if(!u.hp[a]||!v.hp[b])continue
    const p=shoulder(u,a),q=shoulder(v,b)
    const d=p.distanceTo(q)
    if(d<best){best=d;first=a;second=b;point=p.lerp(q,.5)}
  }
  const dir=v.root.position.clone().sub(u.root.position).setY(0)
  if(best>step*1.38&&dir.length()>step*2.31)return
  if(best>step*1.38){
    point=u.root.position.clone().lerp(v.root.position,.5).setY(step*2.92)
    first=second='Core'
  }
  clash(u,v,point,dir.normalize(),first,second)
}
function scrape(u,from,to){
  return district.ram(from,to,u.root.scale.x,u.hp,(p,a,b,load)=>{
    u.contact(p,a,b,load)
    const side=u.root.worldToLocal(p.clone()).x<0?'ArmL':'ArmR'
    clash(u,null,p,to.clone().sub(from).normalize(),side)
  })
}
function drive(dt){
  const pressed=k=>Number(keys.has('Key'+k))
  const drill=game.mode==='drill'
  if(game.clash>0)game.clash-=dt
  const grade=drill?clamp(game.pitch+.17,-.43,.43):0
  let moving=false,forward=1,lateral=0
  game.speed=0
  const freeToMove=!shot||['shell','rocket','sweep'].includes(shot.kind)
  if(game.phase==='player'&&!reaction.has(player)&&freeToMove&&game.mode!=='plan'){
    const steer=pressed('Q')-pressed('E')
    if(steer)game.turnGoal=null
    const turn=steer?dt*steer*1.45:clamp((game.turnGoal??player.root.rotation.y)-player.root.rotation.y,-dt*2.8,dt*2.8)
    player.root.rotation.y+=turn
    if(!drill&&Math.abs(turn)>.00001)brushShoulders(player,turn)
    const vel=new V(pressed('D')-pressed('A'),0,pressed('S')-pressed('W'))
    if(vel.lengthSq()&&(drill?game.fuel:game.move)>0&&supports(player)){
      vel.normalize()
      forward=-vel.z;lateral=vel.x
      if(drill){
        vel.y=forward*Math.sin(grade)
        vel.z*=Math.cos(grade)
      }
      vel.applyAxisAngle(axis,player.root.rotation.y)
      vel.multiplyScalar(Math.min(drill?game.fuel:game.move,dt*(drill?36:18.6*mobility(player)*player.driveScale)))
      const before=position.clone()
      for(const key of ['x','z']){
        const old=position[key]
        position[key]=old+vel[key]
        if((!drill&&(gear.crosses(before,position,1.28)||shafts.solidAt(position.x,position.y+2.5,position.z)))||
          (position.distanceTo(foe)<(rig.scale+scale)*2.22&&position.distanceTo(foe)<before.distanceTo(foe)))position[key]=old
      }
      if(drill){
        confineTunnel(position,rig.scale)
        const run=horizontal(position,before)
        const slope=vel.y/Math.max(.001,Math.hypot(vel.x,vel.z))
        position.y=Math.min(before.y+run*slope,surfaceAt(position.x,position.z)-rig.scale*9.85-2.35)
      }
      if(!drill)suitContact(player,enemy)
      const travel=before.distanceTo(position)
      moving=travel>.0001
      game.speed=dt?travel/dt:0
      if(drill)game.fuel=spendRange(game.fuel,travel)
      else if(moving){
        const impact=scrape(player,before,position)
        if(impact)game.quake=Math.max(game.quake,impact)
        game.move=spendRange(game.move,travel)
      }
    }
  }
  if(freeToMove)game.walkView=T.MathUtils.damp(game.walkView,moving?1:0,6.7,dt)
  const spin=shot?.kind==='burrow'
  const tilt=spin?(shot.stage==='dive'?-1:1):0
  let action=shot?.pose
  if(shot?.kind==='sweep'){
    const f=clamp((shot.age+dt-.37)/shot.duration,0,1)
    const dir=beamDirection(shot,f)
    const angle=-headingOf(dir)*rad-player.root.rotation.y
    action={arm:true,yaw:Math.atan2(Math.sin(angle),Math.cos(angle)),pitch:Math.asin(dir.y),snap:shot.age>.32}
  }else if(!drill&&game.phase==='enemy'&&player.shield&&player.hp.ArmL){
    const delta=foe.clone().sub(position)
    const yaw=-headingOf(delta)*rad-player.root.rotation.y
    const angle=Math.atan2(Math.sin(yaw),Math.cos(yaw))
    if(Math.abs(angle)<1.48)action={yaw:angle,pitch:.13,guard:true}
  }else if(!shot&&game.phase==='player'&&(game.mode==='pilot'||drill)&&available(game.weapon)){
    const port=game.weapon==='laser'?'beam':game.weapon==='gun'?'gun':launcher()
    const point=aim().point
    // Traverse from the bearing. Close walls are resolved by clearance().
    const aimPose=bearing(point,port)
    if(Math.abs(aimPose.yaw)<1.67)action=aimPose
  }
  if(moving)action={yaw:0,pitch:.13,...action,forward,lateral}
  if(drill)action={...action,borePitch:grade}
  if(spin&&shot.stage==='dive'){
    const t=shot.age+dt,smooth=T.MathUtils.smoothstep
    const a=shot.bite?t-shot.bite:0
    const plunge=smooth(t,.16,.64)*(1-smooth(a,.92,1.66))
    const dir=shot.entry.clone().sub(position).applyAxisAngle(axis,-player.root.rotation.y)
    const wrist=player.root.worldToLocal(auger.getWorldPosition(new V()))
    dir.divideScalar(rig.scale).sub(wrist)
    dir.y=-Math.max(.1,wrist.y+1.38)
    action={plunge,entryAxis:dir.normalize(),align:smooth(t,.25,.7)*(1-smooth(a,.58,1.58)),
      borePitch:-.09-.88*plunge,flight:.73*smooth(a,.28,.82)*(1-smooth(a,1.15,1.7))}
  }
  if(spin&&shot.stage==='rise'){
    const t=shot.age+dt,smooth=T.MathUtils.smoothstep
    action={yaw:0,pitch:0,reach:shot.reach,thrust:smooth(t,.09,.41)*(1-smooth(t,1.04,1.52)),
      flight:.59*smooth(t,.74,1.19)*(1-smooth(t,1.4,1.82))}
  }
  if(shot?.skill)action=skillPose(shot,dt)
  else if(!shot&&['hammer','charge','wall','throwBit','burst'].includes(game.weapon)&&game.phase==='player'&&!drill)action={yaw:0,pitch:0,guard:['wall','charge'].includes(game.weapon)}
  player.update(dt,moving||shot?.kind==='charge',drill||spin&&(shot.stage==='dive'||shot.age<1.41),game.recoil,tilt,action)
  gear.wield(game.weapon==='hammer'&&!drill&&player.hp.ArmR>0,action?.smash)
  if(game.weapon==='burst')gear.trackGun(shot?.goal||aim().point,game.recoil)
  const foot=player.footfall
  const biting=drill&&bore.update(dt,position,player.root.rotation.y,moving,auger.localToWorld(new V(0,0,-8.4)))
  fx.audio.listen(position)
  if(game.phase==='player'||game.phase==='enemy'){
    const underground=drill||spin&&position.y<surfaceAt(position.x,position.z)-rig.scale
    const interior=!game.external&&!game.observer&&(game.mode==='pilot'||drill)
    const cutting=biting||spin&&(shot.stage==='dive'?!!shot.bite:shot.age<1.39)
    const pursuing=game.response?.pursuit&&game.enemyTimer<game.response.walkTime
    fx.audio.sustain('city_loop',!underground,interior?.53:1)
    fx.audio.sustain('cockpit_loop',interior)
    fx.audio.sustain('tunnel_loop',underground)
    fx.audio.sustain('engine_loop',moving||shot?.kind==='charge'&&!shot.hit)
    fx.audio.sustain('drill',cutting||pursuing,cutting?1:.34)
  }
  if(biting&&elapsed>=(game.swarf||0)){
    game.swarf=elapsed+.088
    const chip=auger.localToWorld(new V(0,0,-7.05))
    fx.cutting(chip,rig.scale*.95,false,1)
    game.quake=Math.max(game.quake,.078)
  }
  if(foot){
    if(drill)fx.cue('step',foot,.49*rig.scale/scale)
    else stepAt(foot,rig.scale)
  }
  if(game.phase!=='enemy')enemy.update(dt,false,false,0,0,fall?.unit===enemy?{yaw:0,pitch:0,recovery:fall.grounded}:null)
}
function observe(mode){
  if(game.phase==='player'||game.phase==='enemy')fx.cue('ui_select')
  game.observer=mode
  keys.clear();game.turnGoal=null;game.zoom=false
  $('hud').style.visibility=mode?'hidden':''
  if(mode){camera.layers.enable(1);cabin.visible=false}
  else perspective()
  film.cut()
}
function track(dt=0){
  const sinking=(game.mode==='pilot'||game.mode==='drill')&&position.y< -30&&
    ((game.mode==='pilot'&&player.downSpeed>0)||position.y<=bounds.lava||game.eliminated?.actor==='player')
  if(sinking!==game.sinking){game.sinking=sinking;perspective()}
  if(sinking){
    cabin.visible=false
    watchImmersion(player,camera,bore)
    city.sight(camera,position,false);district.sight.update(camera,position,false)
    return
  }
  if(game.observer&&(game.phase==='win'||game.phase==='loss'||game.mode!=='pilot'))observe(null)
  if(game.observer){
    if(game.observer==='KeyP')towerOverview(camera,district.landmark)
    else if(!avenue||!streetLens(camera,game.impactPoint,player.root,enemy.root,dt,district)){
      const anchor=game.impactPoint,upper=anchor.y>27
      camera.fov=upper?52:46
      camera.position.copy(anchor).add(upper?new V(-84,25,105):new V(33.5,23,39.5))
      camera.lookAt(anchor.clone().add(new V(0,upper?11:2.5,0)))
    }
    // Three's clearViewOffset also recomputes the projection for this FOV.
    camera.clearViewOffset()
    camera.updateMatrixWorld()
    city.sight(camera,position,false);district.sight.update(camera,position,false)
    return
  }
  if(helm.update(game,rig,shot,enemy,elapsed,dt)){
    const behind=game.external&&game.mode==='pilot'
    city.sight(camera,position,behind)
    district.sight.update(camera,position,behind)
    return
  }
  const yaw=player.root.rotation.y
  const local=(x,y,z)=>new V(x,y,z).applyAxisAngle(axis,yaw).add(position)
  let eye=local(40,198,-43),look=local(0,0,-78)
  if(game.mode==='plan'){eye=new V(-16,343,7.001);look=new V(-16,0,7)}
  else if(game.mode==='drone')look.y+=Math.tan(game.scoutPitch||0)*look.distanceTo(eye)
  camera.position.copy(eye);camera.lookAt(look)
  const strength=game.quake**2*(reducedMotion?.12:1)
  const jolt=(Math.sin(elapsed*56)+.47*Math.sin(elapsed*103))*.67
  camera.rotateZ(strength*(.012*jolt+.01*Math.sin(elapsed*34)))
  camera.translateY(.41*strength*jolt)
  camera.translateX(.27*strength*Math.cos(elapsed*71))
  camera.translateZ((reducedMotion?.1:1)*game.recoil**2*.88)
  camera.updateMatrixWorld()
  city.sight(camera,position,false)
  district.sight.update(camera,position,false)
}
let drawTacticalMap
function instruments(){
  const panel=$('hud').style
  panel.setProperty('--head-turn',helm.deck.sway.toFixed(2))
  panel.setProperty('--head-tilt',helm.deck.pitch.toFixed(2))
  const yaw=player.root.rotation.y
  const heading=((Math.round(-yaw*180/Math.PI)%360)+360)%360
  for(const button of document.querySelectorAll('#weapons button')){
    const key=button.dataset.action
    const fired=shot?.kind==='barrage'?'barrage':shot?.kind==='burrow'?'drill':game.weapon
    const full=shot?.kind==='sweep'?shot.duration+.37:shot?.flight?shot.flight/1.32:shot?.duration||1
    const ratio=shot&&fired===key?clamp(shot.age/full,0,1):1
    button.querySelector('.gunCycle i').style.width=button.disabled?'0':ratio*100+'%'
  }
  $('bearing').textContent=String(heading).padStart(3,'0')+'°'
  $('course').innerHTML=[-60,-30,0,30,60].map(d=>{
    const deg=(Math.round(heading/30)*30+d+360)%360
    return '<span>'+({0:'N',90:'E',180:'S',270:'W'}[deg]??deg)+'</span>'
  }).join('')
  const remaining=game.mode==='drill'?game.fuel:game.move
  const capacity=game.mode==='drill'?game.fuelMax:rig.move
  $('distance').textContent=Math.ceil(remaining)+' m'
  document.querySelector('#mobility i').style.width=(capacity>0?100*remaining/capacity:0)+'%'
  const inReach=game.mode==='drill'&&eruptionInReach()
  if(game.mode==='drill'){
    const d=horizontal(position,foe), offset=(headingOf(foe.clone().sub(position))-heading+540)%360-180
    $('length').textContent=Math.round(d)+' m'
    $('hint').innerHTML=(inReach?symbol('aim')+'✓':d<=eruptionRadius?'高度差':(Math.abs(offset)<4?'↑':(offset<0?'↶ ':'↷ ')+Math.abs(Math.round(offset))+'°'))+'<kbd>空格</kbd>破土'
    $('planCard').classList.toggle('inReach',inReach)
  }
  const plan=game.mode==='plan',dive=game.mode==='drill'
  const red=foe.clone().add(new V(0,plan?0:(9.1-enemy.sink)*scale,0)).project(camera)
  const contact=$('contactSign')
  const center=foe.clone().add(new V(0,(5.2-enemy.sink)*scale,0)).sub(camera.position)
  const clear=!dive&&!plan&&!district.trace(new T.Ray(camera.position,center.clone().normalize()),Math.max(0,center.length()-4)).length
  contact.hidden=!clear||Math.abs(red.x)>.91||Math.abs(red.y)>.79||Math.abs(red.z)>1||!!shot?.stage
  if(!contact.hidden){
    contact.style.left=(red.x+1)*50+'%'
    contact.style.top=(1-red.y)*50+'%'
  }
  $('lock').hidden=false
  $('lock').style.left=plan?((red.x+1)*50)+'%':''
  $('lock').style.top=plan?((1-red.y)*50)+'%':''
  $('status').textContent=Math.round(position.distanceTo(foe))+' m'
  $('velocity').textContent=Math.round(game.speed||0)+' m/s'
  $('optic').textContent=(1+helm.zoom*1.5).toFixed(1)+'×'
  const relative=(headingOf(foe.clone().sub(position))-heading+540)%360-180
  $('foeHeading').style.left=clamp(50+relative/1.2,0,100)+'%'
  $('course').style.transform='translateX('+((Math.round(heading/30)*30-heading)/1.2)+'%)'
  if(!plan&&!['burrow','barrage'].includes(shot?.kind)){
    const a=aim()
    const onEnemy=a.unit&&a.unit.point===a.point
    $('reticle').classList.toggle('tracking',!!onEnemy)
    const port=game.weapon==='gun'?'gun':game.weapon==='rocket'?launcher():null
    const obstruction=port&&!shot&&game.phase==='player'&&available(game.weapon)?clearance(player,port,enemy):null
    $('reticle').classList.toggle('obstructed',!!obstruction&&!obstruction.id)
    const info=onEnemy?symbol(a.unit.id)+Math.ceil(enemy.hp[a.unit.id]):''
    const meters=camera.position.distanceTo(a.point)
    const range=onEnemy?info:meters>=319.99?'—':Math.round(meters)+' m'
    if($('range').dataset.last!==range){$('range').innerHTML=range;$('range').dataset.last=range}
  }
  if(!plan)drawTacticalMap({position,foe,yaw,camera,district,shot,missiles,barrageRadius,
    drill:dive,eruptionRadius,inReach,scale:rig.scale})
}
let last=0,uiAt=0
function burnPlate(unit,id,amount,p){
  hurt(unit,id,amount,p,null,true,false,true)
}
function settleActors(dt){
  if(game.phase==='win'||game.phase==='loss')return
  for(const u of [player,enemy]){
    const p=u.root.position
    confineTunnel(p,u.root.scale.x)
    const controlled=u===player?(shot?.kind==='burrow'||game.mode==='drill'):game.enemyBuried
    if(fall?.unit===u||controlled&&p.y>bounds.lava){
      u.downSpeed=0
      continue
    }
    settleChassis(u,shafts,dt)
  }
}
function updateDepthAlert(){
  const meter=$('depthAlert'),clearance=position.y-bounds.lava
  const visible=clearance>=0&&clearance<26&&!player.immersions.size&&
    game.mode!=='plan'&&game.phase!=='win'&&game.phase!=='loss'
  if(visible&&meter.hidden)fx.cue('warning')
  if(meter.hidden===visible)meter.hidden=!visible
  if(visible){
    const digits=meter.firstElementChild,value=clearance.toFixed(1)
    if(digits.textContent!==value)digits.textContent=value
  }
}
function animate(time){
  let dt=clamp((time-last)*.001,0,.085);last=time
  if(!$('hangar').hidden){
    fx.audio.sustain('hangar_loop',true)
    hangar.update(dt);$('loading').hidden=true;return
  }
  if(!game||!$('help').hidden)return
  if(game.stop>0){
    const held=Math.min(game.stop,dt)
    game.stop-=held
    dt-=held
    if(dt<=0)return
  }
  if(game.pick){gate.position.copy(site());gate.position.y+=.24}
  elapsed+=dt
  game.quake=Math.max(0,game.quake-dt*2.06)
  game.recoil=Math.max(0,game.recoil-dt*3.6)
  game.flash=Math.max(0,game.flash-dt*2)
  $('damage').style.opacity=game.flash
  game.delay-=dt
  if(game.signal>0&&(game.signal-=dt)<=0)signal('')
  for(const u of [enemy,player])u.invulnerable=Math.max(0,(u.invulnerable||0)-dt)
  // Preserve the last rendered pose when the reactor fails in flight.
  // Rebuild the inert joints before restoring the animation transforms.
  if(fall?.powered&&!fall.unit.hp.Core){
    const old=fall
    fall=knockdown(old.unit,physics,old.velocity,1)
    old.restore()
    old.release()
  }
  fall?.restore()
  reaction.restore()
  if(game.finishAfterImpact&&!reaction.busy&&game.phase==='player'&&!shot){
    game.finishAfterImpact=false;command('end-turn')
  }
  const timed=import.meta.env.DEV&&avenue
  const begin=timed&&performance.now()
  gear.tick(dt);drive(dt)
  if(game.phase!=='win'&&game.phase!=='loss'){playEnemy(dt);updateShot(dt)}
  if(!game.eliminated&&game.phase==='win'&&!fall)fall=knockdown(enemy,physics,new V(0,1,2).applyQuaternion(enemy.root.quaternion),1,shafts)
  if(!game.eliminated&&game.phase==='loss'&&!fall)fall=knockdown(player,physics,new V(0,1,2).applyQuaternion(player.root.quaternion),-1,shafts)
  if(game.phase==='win'||game.phase==='loss')reaction.clear()
  else reaction.step(dt,player,enemy,game)
  settleActors(dt)
  const beforeBreak=timed&&performance.now()
  district.update(dt)
  const afterBreak=timed&&performance.now()
  bore.step(dt)
  const afterRoad=timed&&performance.now()
  if(fall){
    const result=fall.apply(dt,game.phase==='win'||game.phase==='loss')
    if(shot?.launch)shot.launch.recovery=fall.grounded
    if(result.impact){
      const p=result.point
      fx.dust(p,7);game.quake=.69
      fx.cue('land',p)
      if(game.phase==='player'&&fall.unit===enemy){
        hurt(enemy,'Core',13,p)
      }
    }
    if(result.regain>0){
      const u=fall.unit
      const base=u.root.position
      district.ram(base,base,u.root.scale.x,u.hp,null,2.1+6.1*result.regain)
    }
    if(result.done)clearFall()
  }
  // Read the final posed joints, including a thrown or recovering chassis,
  // exactly once after all movement, and before rendering its damaged plates.
  if(dt>0&&game.phase!=='win'&&game.phase!=='loss'){
    expose(player,0,city.heat,fx,dt,burnPlate)
    if(player.hp.Core)expose(enemy,1,city.heat,fx,dt,burnPlate)
  }
  updateDepthAlert()
  player.wear.update(dt);enemy.wear.update(dt)
  for(const {group,body} of downed){
    group.position.copy(body.pos)
    group.quaternion.copy(body.rot)
  }
  showHits()
  updateContact()
  city.update(dt);followSun(dt,position);track(dt);fx.update(dt)
  if(elapsed>=uiAt){instruments();uiAt=elapsed+.075}
  casterRig.update()
  const beforeView=timed&&performance.now()
  film.render(dt,game.mode)
  if(timed){
    const end=performance.now()
    if(end-begin>50)console.info('Avenue slow',JSON.stringify({t:elapsed,flight:beforeBreak-begin,buildings:afterBreak-beforeBreak,
      road:afterRoad-afterBreak,stage:beforeView-afterRoad,view:end-beforeView,programs:renderer.info.programs.length}))
  }
  $('loading').hidden=true
}
async function start(){
  physics=await makePhysics(scene)
  district=makeDistrict(scene,physics,fx,collision)
  reaction=reactions(shafts,district,fx)
  $('loading').querySelector('span').textContent='正在准备战场'
  // Warm up the actual first-person render, including the interior pass,
  // shadow-only hull and street shaders visible from the driver's seat.
  deployment()
  bindPilotedHull()
  casterRig.update()
  cabin.visible=true
  camera.position.set(0,57.87,-13.06).applyAxisAngle(axis,player.root.rotation.y).add(position)
  camera.rotation.set(-.165,player.root.rotation.y,0,'YXZ')
  camera.updateMatrixWorld()
  followSun(0,position)
  ;[drawTacticalMap]=await Promise.all([makeTacticalMap($('map'),shafts),film.prepare(sunlight,bore.root,bore.prepareCuts)])
  mountHud()
  // Paint the real projected instruments under the loading glass. CSS
  // filter pipelines are compiled by the compositor on the first paint.
  const initial=initialBuild()
  outfit(initial)
  reset(false)
  instruments()
  casterRig.update()
  film.render(0,'pilot')
  for(let i=0;i<4;i++)await new Promise(requestAnimationFrame)
  game=null
  hangar=makeHangar($('hangar'),launch,initial,fx.cue)
  document.addEventListener('pointerdown',fx.unlock,{capture:true})
  document.addEventListener('keydown',fx.unlock,{capture:true})
  openHangar()
  renderer.setAnimationLoop(animate)
  if(import.meta.env.DEV)window.__mechaDebug={gear,get fall(){return fall},reaction,bore,physics,cabin,helm,aim,casterRig,clearance,city,camera,renderer,player,enemy,district,hangar,scrap,shafts,fx,get rig(){return rig},get game(){return game},get shot(){return shot},get elapsed(){return elapsed}}
}
start().catch(error=>{console.error(error);$('loading').querySelector('span').textContent=error.message})
