import { symbol, hints } from './station-icons.js'
import './gunnery.css'

const clamp = (value,lo,hi) => Math.max(lo,Math.min(hi,value))
const wrap = value => Math.round(((value%360+360)%360)*10)/10
const tau = Math.PI*2
const screws = '<i class="gc-screw"></i>'.repeat(4)
const defaults = () => ({azimuth:12,elevation:20,charge:2,armed:false,loaded:false})

// Each plate is rasterized once at high resolution. Turning the handwheel
// only rotates its own transparent layer, leaving the engraved scale fixed.
function dial(canvas, type) {
  const ctx = canvas.getContext('2d')
  canvas.width = canvas.height = 620
  ctx.scale(2,2)
  ctx.translate(155,155)
  const disc = (r,paint,x=0,y=0) => {
    ctx.fillStyle=paint
    ctx.beginPath()
    ctx.arc(x,y,r,0,tau)
    ctx.fill()
  }
  const bevel = (radius,stops) => {
    const g = ctx.createLinearGradient(-radius*.42,-radius,radius*.38,radius)
    stops.forEach((col,i)=>g.addColorStop(i/(stops.length-1),col))
    return g
  }
  const metal = ['#bfc4bf','#757c7b','#353b3c','#181c1b','#060708']
  const rim = ['#101415','#646e70','#272d2d','#0b0f10','#4f5654','#101313','#939996','#151a1b']
  const steel = ctx.createConicGradient(-.7,0,0)
  rim.forEach((col,i)=>steel.addColorStop(i/(rim.length-1),col))
  if (type==='rotor') {
    for (let i=0; i<3; i++) {
      ctx.save()
      ctx.rotate(tau*i/3+.46)
      ctx.beginPath()
      ctx.moveTo(-21,-23)
      ctx.lineTo(-12,-112)
      ctx.lineTo(12,-112)
      ctx.lineTo(21,-23)
      ctx.closePath()
      ctx.fillStyle=bevel(95,['#161a1a','#606969','#222c2b'])
      ctx.fill()
      ctx.strokeStyle='#969c91'
      ctx.lineWidth=1.6
      ctx.stroke()
      ctx.fillStyle='#131918'
      ctx.fillRect(-6,-91,12,44)
      ctx.fillStyle='#a89862'
      ctx.fillRect(-5,-88,10,2)
      ctx.restore()
    }
    const hoop = (radius,width,paint) => {
      ctx.beginPath()
      ctx.arc(0,0,radius,0,tau)
      ctx.lineWidth=width
      ctx.strokeStyle=paint
      ctx.stroke()
    }
    hoop(109,31,'#080908')
    hoop(109,28,bevel(115,metal))
    hoop(109,24,'#101517')
    hoop(109,19,steel)
    hoop(109,14,bevel(110,['#373838','#111612','#0e0d0c','#232523']))
    for(let k=0;k<114;k++) {
      ctx.save()
      ctx.rotate(k*tau/114)
      ctx.fillStyle='#f7edd31b'
      ctx.fillRect(-1,-118,1.4,17)
      ctx.fillStyle='#0007'
      ctx.fillRect(.5,-118,2,17)
      ctx.restore()
    }
    disc(42,'#0b0e10')
    disc(40,bevel(38,metal))
    disc(36,steel)
    disc(31,'#101515')
    disc(28,bevel(28,['#8b9291','#383e3e','#222627']))
    ctx.fillStyle='#181b1a'
    ctx.beginPath()
    for (let i=0;i<6;i++)ctx.lineTo(19*Math.cos(i*tau/6),19*Math.sin(i*tau/6))
    ctx.closePath()
    ctx.fill()
    disc(13,steel)
    disc(9,'#262e2c')
    ctx.fillStyle='#ffc763'
    ctx.fillRect(-6,-123,12,28)
    ctx.translate(83,70)
    disc(21,'#060808')
    disc(18,bevel(18,metal))
    ctx.translate(-2,-6)
    disc(16,'#0d1111')
    disc(14,bevel(14,['#e9b75a','#bc732c','#673d18']))
    disc(10,bevel(10,['#ffcc6e','#ce872d','#b87422']))
    return
  }

  disc(154,'#070a0b')
  disc(151,bevel(150,metal))
  disc(147,steel)
  disc(142,'#090d0d')
  disc(139,bevel(140,['#202424','#33362f','#1a1d1c']))
  if(type==='plate'){
    for(let k=0;k<120;k++) {
      ctx.save()
      ctx.rotate(k*tau/120)
      ctx.fillStyle=k%10 ? '#c7c8b7' : '#ffb75b'
      ctx.fillRect(-1,-137,k%10?1.2:3,k%5?6:11)
      ctx.restore()
    }
    disc(93,bevel(91,['#080c0d','#303733','#434844']))
    disc(89,'#0a0e0e')
    disc(84,bevel(80,['#101312','#2e302c','#151816']))
    for(let i=0;i<24;i++){
      ctx.save()
      ctx.rotate(i*tau/24)
      ctx.fillStyle='#030808'
      ctx.fillRect(-4,-78,8,14)
      ctx.fillStyle='#49504a'
      ctx.fillRect(-4,-78,1,14)
      ctx.restore()
    }
    return
  }

  const paper=ctx.createRadialGradient(0,20,1,0,0,135)
  paper.addColorStop(0,'#f7c578')
  paper.addColorStop(.77,'#ffa737')
  paper.addColorStop(1,'#7c4d1d')
  disc(130,paper)
  ctx.textAlign='center'
  ctx.textBaseline='middle'
  for(let i=0;i<=40;i++){
    const angle=(i*6-120)*Math.PI/180
    ctx.save()
    ctx.rotate(angle)
    ctx.fillStyle=i>=35?'#981e0c':'#341e0c'
    ctx.fillRect(i%10?-1.4:-2.8,-121,i%10?2.8:5.6,i%10?10:24)
    ctx.restore()
    if(i%10===0){
      ctx.fillStyle='#261e12'
      ctx.font='bold 31px Consolas, monospace'
      ctx.fillText(String(i/10),Math.sin(angle)*79,-Math.cos(angle)*79)
    }
  }
  ctx.fillStyle='#512e18'
  ctx.font='bold 21px "Microsoft YaHei", sans-serif'
  ctx.fillText('装药压力',0,66)
  ctx.font='bold 15px Consolas, monospace'
  ctx.fillText('REL  /  04',0,89)
  const glass=ctx.createLinearGradient(-30,-123,45,98)
  glass.addColorStop(0,'#fff7d780')
  glass.addColorStop(.35,'#fff7d71a')
  glass.addColorStop(.36,'#ffefd000')
  disc(129,glass)
}

function wheel(axis,title,hint) {
  return `<div class="gc-station gc-${axis}">
    <div class="gc-counter">${screws}${symbol(axis)}<output data-value="${axis}"></output><b>°</b></div>
    <div class="gc-wheel" data-wheel="${axis}" role="slider" tabindex="0" aria-label="${title}" data-hint="${title} · 拖动手轮，滚轮微调 0.1°">
      <canvas data-machined="plate"></canvas><canvas data-machined="rotor"></canvas>
    </div>
    <span class="gc-legend">${hint}</span>
  </div>`
}

function finish(host){
  const surface=document.createElement('canvas')
  surface.width=surface.height=256
  const c=surface.getContext('2d')
  const data=c.createImageData(256,256)
  for(let i=0;i<data.data.length;i+=4){
    const shade=Math.random()>.48?255:0
    data.data[i]=data.data[i+1]=data.data[i+2]=shade
    data.data[i+3]=Math.random()*22
  }
  c.putImageData(data,0,0)
  for(let i=0;i<114;i++){
    const x=Math.random()*256, y=Math.random()*256
    c.strokeStyle=i%2?'#dcc39738':'#0c08094d'
    c.lineWidth=.3+Math.random()
    c.beginPath(); c.moveTo(x,y); c.lineTo(x+Math.random()**4*26,y+Math.random()**3*6); c.stroke()
  }
  host.style.setProperty('--gc-wear','url('+surface.toDataURL()+')')
}

export function makeGunnery(host,{fire,close,change,cue}) {
  host.classList.add('gc-console')
  host.innerHTML=`
    <div class="gc-visor"></div>
    <div class="gc-post gc-port"></div><div class="gc-post gc-starboard"></div>
    <button type="button" class="gc-exit" data-gun="close" aria-label="退出炮位" data-hint="退出炮位">${symbol("close")} <span>ESC</span></button>
    <div class="gc-bed">
      ${wheel('azimuth','方位','←　→')}
      <div class="gc-deck">
        <section class="gc-selector">${screws}
          <div class="gc-header" tabindex="0" data-hint="装药量 · 拖动拨杆换档后需要重新装填">${symbol('charge')}</div>
          <div class="gc-slot" role="group" aria-label="装药量">
            ${[4,3,2,1].map(n=>`<button type="button" data-level="${n}" aria-label="装药 ${n} 档" data-hint="装药 ${n} 档 · 换档后重新装填">${n}</button>`).join('')}
            <div class="gc-stick"><i></i></div>
          </div>
        </section>
        <section class="gc-ballistics">${screws}
          <div class="gc-header" tabindex="0" data-hint="射程差 · 预计射程减目标距离，正值表示超出" aria-label="射程差">${symbol('error')}<span data-info="delta"></span></div>
          <div class="gc-screen">
            ${Object.entries({bearing:'目标方位',range:'目标距离',impactRange:'预计射程',flight:'飞行时间'}).map(([key,label])=>`<div tabindex="0" aria-label="${label}" data-hint="${label}">${symbol(key)}<b data-info="${key}"></b></div>`).join('')}
          </div>
        </section>
        <section class="gc-pressure">
          <div class="gc-dial"><canvas data-machined="pressure"></canvas><i></i><b></b></div>
          <span class="gc-points" tabindex="0" data-hint="剩余行动点" aria-label="剩余行动点">${symbol("ap")} <b data-info="ap"></b></span>
        </section>
        <section class="gc-actions">${screws}
          <div class="gc-header" role="status"><i class="gc-light"></i><span class="gc-status"></span></div>
          <div class="gc-controls">
            <button type="button" data-gun="load" aria-label="装填" data-hint="装填炮弹 · L"><i></i><span>${symbol('load')} L</span></button>
            <button type="button" data-gun="safety" aria-label="保险" data-hint="装填后解除保险 · F"><i></i><span>${symbol('locked')} F</span></button>
          </div>
          <div class="gc-guard"><button type="button" data-gun="fire" aria-label="开火" data-hint="开火 · 空格">${symbol("fire")} <span>SPACE</span></button></div>
        </section>
      </div>
      ${wheel('elevation','仰角','↓　↑')}
    </div>`
  const dismiss=hints(host)
  const el = selector=>host.querySelector(selector)
  const buttons = name=>el('[data-gun="'+name+'"]')
  const levels = [...host.querySelectorAll('[data-level]')]
  const fields = Object.fromEntries([...host.querySelectorAll('[data-info]')].map(o=>[o.dataset.info,o]))
  const wheels = [...host.querySelectorAll('[data-wheel]')]
  const lamp=el('.gc-light'), status=el('.gc-status'), needle=el('.gc-dial i')
  for(const [i,key] of ['bearing','delta'].entries()){
    const head=wheels[i].closest('.gc-station').querySelector('.gc-counter')
    const label=i?'预计射程差':'目标方位'
    head.insertAdjacentHTML('beforeend','<span class="gc-goal" tabindex="0" aria-label="'+label+'" data-hint="'+label+'">'+symbol(i?'range':'aim')+'<span></span></span>')
    fields[key+'AtWheel']=head.querySelector('.gc-goal span')
  }
  const slot=el('.gc-slot')
  let settings=defaults(),busy=false,ap=0
  let textKey=''
  const read = ()=>({...settings})
  const setText = (node,value)=>{if(node.textContent!==value)node.textContent=value}
  for(const c of host.querySelectorAll('canvas'))dial(c,c.dataset.machined)
  finish(host)

  function draw(){
    const {charge,armed,loaded}=settings
    for(const wheel of wheels) {
      const field=wheel.dataset.wheel, az=field==='azimuth'
      const value=settings[field]
      const str=(az?'':value<0?'−':'+')+Math.abs(value).toFixed(1).padStart(az?5:4,'0')
      el('[data-value="'+field+'"]').innerHTML=Array.from(str,x=>x==='.'?'<em>.</em>':'<i>'+x+'</i>').join('')
      wheel.querySelector('[data-machined="rotor"]').style.transform='rotate('+value*(az?4:8)+'deg)'
      wheel.setAttribute('aria-valuenow',value)
      wheel.setAttribute('aria-valuemin',az?0:-10)
      wheel.setAttribute('aria-valuemax',az?360:78)
    }
    for(const b of levels) b.setAttribute('aria-pressed',Number(b.dataset.level)===charge)
    slot.style.setProperty('--gc-index',4-charge)
    needle.style.transform='rotate('+(-120+60*(loaded?charge:0))+'deg)'
    buttons('load').setAttribute('aria-pressed',loaded)
    buttons('safety').setAttribute('aria-pressed',armed)
    buttons('safety').querySelector('span').innerHTML=symbol(armed?'unlocked':'locked')+' F'
    buttons('load').querySelector('span').innerHTML=symbol(loaded?'check':'load')+' L'
    buttons('safety').dataset.hint=(armed?'锁定保险':loaded?'解除保险':'装填后解除保险')+' · F'
    buttons('load').dataset.hint=loaded?'炮弹已装填':'装填炮弹 · L'
    const focused=host.querySelector('[aria-describedby]')
    if(focused)el('.rig-hint').textContent=focused.dataset.hint
    indicators()
  }
  function indicators(){
    const {loaded,armed}=settings
    const state=busy?'射击中':ap<=0?'行动点不足':!loaded?'等待装填':!armed?'保险锁定':'允许开火'
    if(textKey===state)return
    textKey=state
    setText(status,state)
    lamp.dataset.state=busy?'busy':ap>0&&armed?'ready':loaded?'safe':'off'
    buttons('fire').setAttribute('aria-disabled',busy||!armed||!loaded||ap<=0)
    buttons('fire').classList.toggle('gc-ready',!busy&&loaded&&armed&&ap>0)
  }
  function notify(){draw();change?.()}
  function aim(azimuth,elevation=settings.elevation) {
    if(busy)return
    const nextAz=wrap(Math.round(azimuth*10)/10),nextEl=clamp(Math.round(elevation*10)/10,-10,78)
    if(settings.azimuth===nextAz&&settings.elevation===nextEl)return
    settings.azimuth=nextAz
    settings.elevation=nextEl
    cue?.('wheel')
    notify()
  }
  function adjust(field,delta) {
    if(field==='azimuth')aim(settings.azimuth+delta)
    else aim(settings.azimuth,settings.elevation+delta)
  }
  function select(level) {
    if(busy || level===settings.charge)return
    settings.charge=level
    cue?.('charge')
    settings.armed=settings.loaded=false
    notify()
  }
  function command(name) {
    if(name==='close'){dismiss();close();return}
    if(busy)return
    if(name==='load'&&!settings.loaded){settings.loaded=true;cue?.('load')}
    if(name==='safety'&&settings.loaded){settings.armed=!settings.armed;cue?.('safety')}
    if(name==='fire') {
      if(settings.loaded&&settings.armed&&ap>0)fire()
      else {
        status.animate([{opacity:.3},{opacity:1}],{duration:180,iterations:2})
      }
      return
    }
    notify()
  }
  for(const wheel of wheels) {
    const field=wheel.dataset.wheel
    let drag=null
    wheel.onpointerdown=e=>{
      if(e.button!==0 || busy)return
      const r=wheel.getBoundingClientRect()
      const x=e.clientX-r.x-r.width/2,y=e.clientY-r.y-r.height/2
      wheel.setPointerCapture(e.pointerId)
      drag={x:e.clientX,y:e.clientY,cx:r.x+r.width/2,cy:r.y+r.height/2,
        round:Math.hypot(x,y)>.22*r.width,angle:Math.atan2(y,x),start:settings[field],sum:0}
    }
    wheel.onpointermove=e=>{
      if(!drag||!wheel.hasPointerCapture(e.pointerId))return
      const angle=Math.atan2(e.clientY-drag.cy,e.clientX-drag.cx)
      const delta=angle-drag.angle
      drag.sum+=Math.atan2(Math.sin(delta),Math.cos(delta))
      drag.angle=angle
      const az=field==='azimuth'
      const shift=drag.round?drag.sum*180/Math.PI/(az?4:8):(az?e.clientX-drag.x:drag.y-e.clientY)*.18
      if(az)aim(drag.start+shift)
      else aim(settings.azimuth,drag.start+shift)
    }
    wheel.onlostpointercapture=()=>{drag=null}
    wheel.addEventListener('wheel',e=>{
      e.preventDefault()
      e.stopPropagation()
      adjust(field,-Math.sign(e.deltaY)*.1)
    },{passive:false})
  }
  const moveLever=e=>{
    const box=slot.getBoundingClientRect()
    select(clamp(4-Math.floor(4*(e.clientY-box.y)/box.height),1,4))
  }
  slot.onpointerdown=e=>{
    if(e.button!==0)return
    // Pointer capture makes the click land on the slot, bypassing the
    // button's normal blur. Keep Space available for the firing switch.
    e.preventDefault()
    dismiss()
    if(host.contains(document.activeElement))document.activeElement.blur()
    slot.setPointerCapture(e.pointerId)
    moveLever(e)
  }
  slot.onpointermove=e=>{if(slot.hasPointerCapture(e.pointerId))moveLever(e)}
  slot.onwheel=e=>{
    e.preventDefault()
    e.stopPropagation()
    if(slot.contains(document.activeElement))document.activeElement.blur()
    dismiss()
    select(clamp(settings.charge-Math.sign(e.deltaY),1,4))
  }
  // A focused button owns native activation, including Enter (end turn in combat).
  host.addEventListener('keydown',e=>{
    if(e.target.closest('button')&&(e.code==='Enter'||e.code==='Space'))e.stopPropagation()
  })
  host.addEventListener('click',e=>{
    const b=e.target.closest('button[data-level],button[data-gun]')
    if(!b)return
    e.stopPropagation()
    if(e.detail)b.blur()
    if(b.dataset.level)select(Number(b.dataset.level))
    else command(b.dataset.gun)
  },true)

  function update(info){
    const number=(x,digits,suffix)=>Number.isFinite(x)?x.toFixed(digits)+suffix:'—'
    const delta=info.impactRange-info.range
    setText(fields.delta,Number.isFinite(info.impactRange)&&Number.isFinite(info.range)?(delta>0?'+':'')+number(delta,1,' m'):'—')
    setText(fields.bearing,number(info.bearing,1,'°'))
    setText(fields.bearingAtWheel,fields.bearing.textContent)
    setText(fields.deltaAtWheel,fields.delta.textContent)
    fields.bearingAtWheel.parentElement.classList.toggle('aligned',Math.abs((info.bearing-settings.azimuth+540)%360-180)<.6)
    fields.deltaAtWheel.parentElement.classList.toggle('aligned',Math.abs(delta)<3)
    setText(fields.range,number(info.range,1,' m'))
    setText(fields.impactRange,number(info.impactRange,1,' m'))
    setText(fields.flight,number(info.flight,2,' s'))
    setText(fields.ap,String(info.ap))
    ap=info.ap
    busy=info.busy
    indicators()
  }
  function keyboard(code) {
    const keys={ArrowLeft:['azimuth',-1],ArrowRight:['azimuth',1],ArrowUp:['elevation',.5],ArrowDown:['elevation',-.5]}
    const actions={KeyL:'load',KeyF:'safety',Space:'fire',Escape:'close'}
    if(keys[code])adjust(...keys[code])
    else if(actions[code])command(actions[code])
    else return false
    return true
  }
  function fired(){settings.armed=settings.loaded=false;notify()}
  function reset(){dismiss();busy=false;settings=defaults();draw()}
  reset()
  return {reset,read,update,fired,keyboard,aim}
}
