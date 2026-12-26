// Event -> recordings, gain, minimum interval (s), priority, simultaneous voices.
// Loop ownership is checked against the shared recording manifest at build time.
const shots={
  cannon:['main',.91,.22,5,2], machinegun:['mainB',.59,.05,4,3],
  rail:['rail',.94,.24,5,2], rocket:['rocket',.72,.06,4,2], volley:['rocketB',.51,0,4,3],
  blast:['explode',.78,.14,3,3], satellite:['explodeB',.4,0,3,2], terminal:['explodeB',1,0,6,1],
  impact:['strike',.67,.095,4,2], sever:['strikeB',.85,.08,5,2], block:['shield',.73,.14,4,2],
  step:[['step0','step1','step2','step3'],.51,.15,2,2], land:['land',.78,.25,4,1],
  glass:[['glass','glassB'],.31,.23,1,2], crush:['collapse',.46,.36,2,2],
  rubble:['collapseB',.37,.34,1,2], debris:['rattle',.32,.51,1,1],
  tower_break:['tower_break',1,.8,5,1], tower_land:['tower_land',1,1.4,5,1],
  beam:['beam',.71,.15,4,2], charge:['charge',.54,.24,4,1], sweep:['laser',.62,1.55,4,1],
  wind:['wind',.53,.46,3,1], dive:['dive',.78,.42,4,1], emerge:['earth',.81,.42,4,1],
  clash:['clash',.68,.12,4,2], engage:['transform',.58,.3,3,1],
  hammer:['hammer',.91,.36,5,1], throw:['throw',.82,.32,5,1], jet:['jet',.57,.31,3,1],
  magma:['magma',.92,.35,5,1], equip:['latch',.57,.065,3,1],
  ui_select:['ui_select',.32,.045,3,1], ui_confirm:['ui_confirm',.45,.08,4,1],
  ui_error:['ui_error',.47,.24,4,1], deploy:['deploy',.66,.3,4,1], turn:['turn',.52,.28,4,1],
  warning:['warning',.49,3,4,1], victory:['victory',.77,0,7,1], defeat:['defeat',.77,0,7,1],
}
const loops={hangar_loop:.29,city_loop:.88,cockpit_loop:.19,tunnel_loop:.28,engine_loop:.35,drill:.86}

export function bindCues(manifest,files){
  const records=new Map(manifest.sounds.map(s=>[s.id,s]))
  const used=new Set(),cues=new Map()
  function bind(event,ids,gain,cool,priority,max,loop){
    const variants=Array.isArray(ids)?ids:[ids]
    for(const id of variants){
      const record=records.get(id)
      if(!record||record.loop!==loop||!files.has(id))throw Error('音效缺失或循环标记错误 '+event+' → '+id)
      used.add(id)
    }
    cues.set(event,{variants,gain,cool,priority,max,loop})
  }
  for(const [event,params] of Object.entries(shots))bind(event,...params,false)
  for(const [id,gain] of Object.entries(loops))bind(id,id,gain,0,0,1,true)
  if(used.size!==manifest.sounds.length||files.size!==used.size)throw Error('音效清单重复或存在未绑定的录音')
  return cues
}
