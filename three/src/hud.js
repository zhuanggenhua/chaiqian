import './hud.css'
import './debrief.css'
import './cockpit.css'
import {symbol} from './station-icons.js'

// All silhouettes share a 40-unit grid. Small weapon details are open cuts,
// so the same glyph stays legible on both light and dark selection states.
const paths = {
  hammer:'<path fill="currentColor" d="M5 12 14 3l22 13-10 11-8-6L7 37l-5-4 11-15z"/><path stroke="#15373a" d="m10 14 7-8m6 17 8-9"/>',
  burst:'<path d="M4 10h18v10H4zM9 20v10h6l3-10m4-7h15m-15 5h11M27 6h9M5 34l3-9"/>',
  charge:'<path d="m18 4 15 5v13l-15 14-9-8M7 12l9 8-9 8m-5-8h20m-5-5 5 5-5 5"/>',
  wall:'<path d="M2 12 12 7h16l10 5v20l-10-4H12L2 32zM12 7v21m16-21v21m-8-15v10m-5-5h10"/>',
  throwBit:'<path d="M5 24 22 7l13-2-3 13-17 16zM10 19l5 14m2-21 5 14m2-18 4 12M2 37l6-6"/>',
  laser: '<path fill="currentColor" stroke="none" d="m2 28 9-9 3 1 3-3 6 6-3 3 1 3-9 9-3-3 7-7-4-4-7 7z M20 17 34 6 23 20z M24 6l7-1 4-5 1 5 4 3-6 1-3 7-1-7z"/><path d="m23 26 13-5M14 16 19 4"/>',
  rocket: '<g transform="rotate(43 20 20)"><path fill="currentColor" stroke="none" fill-rule="evenodd" d="M20 0Q14 6 14 15v6l-5 6v6l7-4h8l7 4v-6l-5-6v-6Q26 6 20 0ZM16 13h8v3h-8zM16 25h8v2h-8z"/><path d="M17 33v3m3-3v6m3-6v3"/></g>',
  drill: '<path fill="currentColor" stroke="none" d="M13 2h14v4H13z M7 8h26l-2 5-22 4z M10 20l20-4-2 6-15 3z M14 28l13-3-3 6-7 2z M18 35l5-1-3 5z"/><path d="m2 21 4 4m-3 5 5 2m30-11-4 4m3 5-5 2"/>',
  drone: '<path d="M2 8h12m12 0h12M8 8v6m24-6v6M5 29l5-6m25 6-5-6"/><path fill="currentColor" stroke="none" fill-rule="evenodd" d="M3 13h10l3 3h8l3-3h10v6l-9 2-3 6H15l-3-6-9-2zM15 19l2 4h6l2-4z"/><circle cx="20" cy="31" r="2.5"/>',
  gun: '<path fill="currentColor" stroke="none" d="M1 22h5l4-5h9l3 4v6H1zM6 29h17l5 6H2z M17 16l16-11 5 5-16 10z M30 6l4-3 6 7-4 3z"/><path d="M9 14h7M1 37h29"/>',
  barrage: '<path d="M2 20Q9 0 23 12M3 26Q14 7 29 18M7 32q13-15 26-7"/><path fill="currentColor" stroke="none" d="m20 8 9 2 5 8-9-3z M25 15l9 2 5 8-9-3z M29 22l8 3 3 9-8-4z M3 36h24v2H3z"/>',
  help: '<path d="M5 12V5h7m16 0h7v7m0 16v7h-7m-16 0H5v-7M13 15c0-10 15-10 14-1 0 5-7 4-7 10"/><circle fill="currentColor" cx="20" cy="30" r="1.5"/>',
  mute: '<path fill="currentColor" stroke="none" d="M2 14h7l10-9v30L9 26H2z"/><path class="waves" d="M24 13q7 7 0 14m5-20q13 13 0 26"/><path class="silent" d="m25 14 12 12m0-12L25 26"/>',
  hangar: '<path d="M4 34V13l16-8 16 8v21h-7V17H11v17zm8-12h16m-16 5h16"/>',
  reset: '<path d="M8 17a13 13 0 1 1 2 12M7 6v12h12"/>',
  'end-turn': '<path fill="currentColor" stroke="none" d="M3 7 19 20 3 33z M18 7l16 13-16 13zM34 7h4v26h-4z"/>',
  undo: '<path d="M17 5 5 16l12 11M6 16h15q13 0 13 16"/>',
  cancel: '<path d="m8 8 24 24M8 32 32 8"/>',
  execute: '<path fill="currentColor" stroke="none" d="M8 4v32l27-16z"/>',
  core: '<path d="m20 2 15 9v18l-15 9-15-9V11z"/><path fill="currentColor" d="m20 12 7 4v8l-7 4-7-4v-8z"/>',
  power: '<path fill="currentColor" stroke="none" d="M24 0 6 24h12l-3 16 19-25H22z"/>',
  perspective: '<path d="M4 12h7l4-5h10l4 5h7v20H4Z"/><circle cx="20" cy="22" r="7"/>',
  sonar: '<circle cx="20" cy="20" r="17"/><path d="M20 20 34 8M20 10a10 10 0 1 0 10 11"/><circle fill="currentColor" cx="20" cy="20" r="2"/>',
  plot: '<path d="M13 5H5v8m0 14v8h8m14 0h8v-8m0-14V5h-8M2 20h10m16 0h10M20 2v10m0 16v10"/><circle cx="20" cy="20" r="9"/>'
}

const commands = {
  laser: ['1', '光束炮', '单击点射不耗能，拖动横扫消耗 2 格能量', 1],
  burst: ['7','重机枪','左键三连射',1],
  hammer: ['F','战锤','贴近后瞄准挥击，无需弹药',1],
  charge: ['C','盾冲','左键向准星推进，击退并撞倒目标，消耗 1 格能量',2],
  wall: ['X','展开掩体','左键将盾插在身前，本局消耗臂盾',1],
  throwBit: ['G','发射钻头','左键射出，本局失去掘进能力',1],
  rocket: ['2', '直射火箭', '左键瞄准发射', 1],
  drill: ['3', '掘进突袭', '左键选点下钻，地下可开火，空格破土', 2],
  drone: ['4', '侦察机', '切换空中侦察'],
  gun: ['5', '重炮', '左键瞄准发射', 2],
  barrage: ['6', '弹群轰击', '在地图标定目标', 2],
  perspective: ['V','切换第一、第三人称'],
  help: ['H', '驾驶手册'],
  mute: ['M', '静音'],
  hangar: ['B', '返回机库'],
  reset: ['R', '重置战斗'],
  'end-turn': ['↵', '结束回合', '', 0, 'Enter'],
  undo: ['⌫', '撤销上个目标', '也可用鼠标右键', 0, 'Backspace'],
  cancel: ['Esc', '取消标定', '', 0, 'Escape'],
  execute: ['空格', '执行轰击', '', 0, 'Space']
}

function icon(name) {
  return '<svg class="hud-mark mark-' + name + '" aria-hidden="true" viewBox="0 0 40 40" fill="none" stroke="currentColor" stroke-width="2.8" stroke-linejoin="round" stroke-linecap="round">' + paths[name] + '</svg>'
}

function decorate(button) {
  const action = button.dataset.action
  const [key, name, hint, cost, shortcut] = commands[action]
  const label = [name, cost && cost + ' 点行动力', hint].filter(Boolean).join('　')
  button.classList.add('hud-control')
  button.setAttribute('aria-keyshortcuts', shortcut || key)
  button.setAttribute('aria-label', label)
  button.dataset.hint = label
  button.dataset.cost = cost || 0
  const dots = cost ? '<span class="hud-cost" aria-hidden="true">' + '<i></i>'.repeat(cost) + '</span>' : ''
  button.innerHTML = icon(action) + '<kbd aria-hidden="true">' + key + '</kbd>' + dots
  if(button.closest('#weapons')){
    button.insertAdjacentHTML('beforeend','<small class="reserve"></small><span class="gunCycle"><i></i></span>')
  }
}

export function mountHud() {
  const hud = document.getElementById('hud')
  if (hud.classList.contains('hud-mounted')) return
  hud.classList.add('hud-mounted')
  for(const pane of hud.querySelectorAll('#zone,#lock,#unit,#weapons')){
    const base=document.createElement('span')
    base.className='deck-housing'
    base.setAttribute('aria-hidden','true')
    pane.append(base)
  }
  hud.querySelectorAll('#ops button[data-action], footer button[data-action]').forEach(decorate)
  hud.querySelector('.vitals small').innerHTML = icon('core') + '<span class="hud-sr">核心</span>'
  hud.querySelector('#mobility').insertAdjacentHTML('afterbegin', '<span class="travel">'+symbol('move')+icon('drill')+'</span>')
  hud.querySelector('#ap').insertAdjacentHTML('beforebegin', icon('power'))
  hud.querySelector('#planCard').insertAdjacentHTML('afterbegin', icon('sonar') + icon('plot'))

  const maneuvers=[
    ['laser','点射 / 扫射','单击 / 拖动'],['burst','机枪'],['hammer','战锤'],['charge','盾冲'],['wall','消耗臂盾'],['throwBit','消耗钻头'],['rocket','直射','左键'],
    ['drill','掘进','左键选点 / 开火','回车留在地下','空格破土'],['drone','侦察'],['perspective','驾驶舱 / 跟随'],
    ['gun','重炮','左键'],
    ['barrage','标定','左键 × 1–4','右键撤销','空格'],
    ['end-turn','结束回合'],
    ['hangar','机库'],['reset','再战']
  ]
  hud.querySelector('#legend').innerHTML=
    '<div>'+symbol('move')+'<kbd>WASD</kbd>移动</div><div>'+symbol('rotate')+'<kbd>Q E</kbd>转向<kbd>右键拖动</kbd></div><div>'+icon('plot')+'<kbd>Z</kbd>或右键单击　放大</div>'+
    '<div>'+icon('plot')+'<kbd>P</kbd>全景 <kbd>O</kbd>火箭落点 <kbd>Esc</kbd>返回</div>'+
    maneuvers.map(([id,label,...keys])=>'<div>'+icon(id)+'<kbd>'+commands[id][0]+'</kbd>'+label+keys.map(k=>'<kbd>'+k+'</kbd>').join('')+'</div>').join('')
  for(const id of ['reset','hangar'])hud.querySelector('#end [data-action="'+id+'"]').insertAdjacentHTML('afterbegin',icon(id))
  for(const [id,mark] of [['myCore','core'],['foeCore','core'],['roundCount','end-turn']]){
    hud.querySelector('#'+id).insertAdjacentHTML('beforebegin',icon(mark))
  }
  // The game owns the action handlers. Let Enter and Space activate the
  // focused button natively before the window's global game hotkeys run.
  hud.addEventListener('keydown', event => {
    if (event.target.closest('button') && (event.key === 'Enter' || event.key === ' ')) {
      event.stopPropagation()
      if (event.repeat) event.preventDefault()
    }
  })

  hud.querySelector('[data-action="mute"]').setAttribute('aria-pressed', 'false')
}
