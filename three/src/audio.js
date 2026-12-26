import {Vector3} from 'three'
import manifest from './resonance/manifest.json'
import {bindCues} from './audio-cues.mjs'

const files=import.meta.glob('./resonance/*.ogg',{query:'?inline',import:'default',eager:true})
const recordings=new Map(Object.entries(files).map(([path,uri])=>[path.split('/').pop().slice(0,-4),uri]))
const cues=bindCues(manifest,recordings)
const foreground=new Set(['block','cannon','rail','sever','hammer','tower_land','victory','defeat'])

export function makeAudio(camera){
  let ctx,bus,master,limit,ready,muted=false,paused=false
  const voices=new Set(),loops=new Map(),bank=new Map(),pending=new Map(),index={},last={}
  const listener=new Vector3(),right=new Vector3(),offset=new Vector3()
  function syncPause(){
    if(!ctx)return
    if(paused||document.hidden)ctx.suspend()
    else ctx.resume()
  }
  function unlock(){
    if(!globalThis.AudioContext)return
    if(!ctx){
      ctx=new AudioContext({latencyHint:'interactive'})
      document.addEventListener('visibilitychange',syncPause)
      limit=ctx.createDynamicsCompressor()
      limit.threshold.value=-12
      limit.knee.value=8
      limit.ratio.value=6
      limit.attack.value=.003
      limit.release.value=.18
      bus=ctx.createGain();bus.gain.value=.84
      master=ctx.createGain();master.gain.value=muted?0:.89
      bus.connect(limit).connect(master).connect(ctx.destination)
      ready=Promise.all([...recordings].map(async([id,uri])=>{
        const bytes=await (await fetch(uri)).arrayBuffer()
        bank.set(id,await ctx.decodeAudioData(bytes))
        // The first click can be an actual refit or launch. Keep its attack
        // through decoding, but never replay an event discarded by reset/mute.
        for(const [event,request] of pending)if(request.id===id){
          pending.delete(event)
          play(event,request.point,request.level)
        }
      }))
      ready.catch(error=>console.error('战斗音频加载失败',error))
    }
    if(!paused&&!document.hidden&&ctx.state!=='running')ctx.resume()
    return ready
  }
  function fade(v,time=.035){
    if(!v||!voices.delete(v))return
    if(v.src.loop)loops.delete(v.type)
    const now=ctx.currentTime
    v.amp.gain.cancelScheduledValues(now)
    v.amp.gain.setTargetAtTime(0,now,time*.27)
    v.src.stop(now+time)
  }
  function play(type,point,level=1){
    if(!ctx||muted||paused||document.hidden)return
    const {variants,gain,cool,priority,max,loop}=cues.get(type)
    const now=ctx.currentTime
    if(now-(last[type]??-4)<cool)return
    const count=index[type]??0,id=variants[count%variants.length],buffer=bank.get(id)
    if(!buffer){
      // Loops are reconciled from current gameplay state every frame.
      if(!loop)pending.set(type,{id,point:point?.clone(),level})
      return
    }
    if(loop&&loops.has(type))return
    if(!loop){
      let similar=0,first,quietest
      for(const v of voices){
        if(v.src.loop)continue
        if(v.type===type){similar++;first??=v}
        if(!quietest||v.priority<quietest.priority)quietest=v
      }
      if(similar>=max)fade(first,.055)
      else if(voices.size-loops.size>=14){
        if(quietest.priority>=priority)return
        fade(quietest)
      }
      if(foreground.has(type))for(const v of voices)if(v.priority<=2){
        const g=v.amp.gain
        g.cancelScheduledValues(now)
        g.setTargetAtTime(v.level*.25,now,.013)
        g.setTargetAtTime(v.level,now+.18,.12)
      }
    }
    index[type]=count+1
    last[type]=now
    const src=ctx.createBufferSource(),amp=ctx.createGain(),pan=ctx.createStereoPanner()
    src.buffer=buffer
    src.loop=loop
    if(!loop&&point&&type!=='charge')src.playbackRate.value=.976+Math.random()*.048
    let intensity=gain*level
    if(point){
      right.setFromMatrixColumn(camera.matrixWorld,0)
      offset.copy(point).sub(listener)
      const distance=offset.length()
      pan.pan.value=offset.dot(right)/Math.max(18,distance)*.72
      const tower=type==='tower_land'||type==='tower_break'
      intensity/=1+Math.max(0,distance-16)*(tower?.003:.011)
      if(distance>36){
        const eq=ctx.createBiquadFilter()
        eq.type='lowpass';eq.frequency.value=Math.max(1700,12000/(1+distance*.014))
        src.connect(eq).connect(amp)
      }else src.connect(amp)
    }else src.connect(amp)
    amp.gain.value=loop?0:intensity
    if(loop)amp.gain.setTargetAtTime(intensity,now,.09)
    if(type==='satellite'){
      amp.gain.setValueAtTime(intensity,now+.075)
      amp.gain.exponentialRampToValueAtTime(.0001,now+.58)
    }
    amp.connect(pan).connect(bus)
    const voice={type,src,amp,priority,level:intensity}
    src.onended=()=>{
      if(loops.get(type)===voice)loops.delete(type)
      voices.delete(voice);src.disconnect();amp.disconnect();pan.disconnect()
    }
    voices.add(voice)
    if(loop)loops.set(type,voice)
    src.start(now)
    if(type==='satellite')src.stop(now+.60)
    return voice
  }
  function sustain(type,enabled,level=1){
    const v=loops.get(type)
    if(!enabled){fade(v,.19);return}
    if(!v){play(type,null,level);return}
    const next=cues.get(type).gain*level
    if(next!==v.level){
      v.level=next
      v.amp.gain.cancelScheduledValues(ctx.currentTime)
      v.amp.gain.setTargetAtTime(next,ctx.currentTime,.12)
    }
  }
  function listen(position){
    listener.copy(position);listener.y+=11
  }
  function stopLoops(){
    for(const v of loops.values())fade(v,.22)
  }
  function stop(){
    pending.clear()
    for(const v of voices)fade(v,.026)
    for(const k in last)delete last[k]
  }
  function mute(value){
    muted=value
    if(muted)stop()
    if(master)master.gain.setTargetAtTime(value?0:.89,ctx.currentTime,.007)
  }
  function pause(value){
    paused=value
    syncPause()
  }
  // The comparison recorder taps this game's post-limiter mix. It never
  // needs a microphone, system loopback, or access to another tab.
  function captureMix(){
    const tap=ctx.createMediaStreamDestination()
    master.connect(tap)
    return {stream:tap.stream,close(){master.disconnect(tap);tap.stream.getTracks().forEach(t=>t.stop())}}
  }
  return {unlock,play,stop,stopLoops,mute,pause,listen,sustain,captureMix,get loaded(){return bank.size},
    get starts(){return {...index}},get loops(){return [...loops.keys()]},
    get active(){return [...voices].map(v=>v.type)},get reduction(){return limit?.reduction??0}}
}
