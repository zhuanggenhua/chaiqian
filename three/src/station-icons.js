// Shared silhouettes for loadout slots and the gun station.
const paths = {
  hangar:'M2 21V8L12 3l10 5v13h-4V10H6v11H2z M8 14h8 M8 18h8',
  structure:'M2 21h20 M5 21V4h9v5h5v12 M8 8h2 M8 12h2 M8 16h2 M14 13h2 M14 17h2',
  break:'M3 21h18 M4 18V4h9l-4 8h4l-3 6 M20 18V9l-4-3-2 5h3l-3 7',
  rise:'M2 19l5-2 5 3 5-3 5 2 M12 15V3 M6 9l6-6 6 6 M4 13l-2-3 M20 13l2-3',
  Head:'M4 15V9l4-5h8l4 5v6l-4 5H8z M4 10l8 2 8-2 M9 15h6 M2 6v7 M22 6v7',
  Core:'M2 5l6 1 4 3 4-3 6-1-1 8-4 2-2 6H9l-2-6-4-2z M8 12l4-2 4 2-1 4-3 2-3-2z',
  Cannon:'M4 18l-1-4 5-5 3 1 7-7 3 3-7 7 1 3-4 4H4z M12 9l3 3 M9 10l5 5 M2 21h14',
  ArmL:'M7 3h10l2 4-4 3H8L4 7z M9 10l-2 6 4 5h5l3-3-4-4-3 1-2 2 M12 10l1 3',
  LegL:'M6 3h12l-1 4H7z M7 7l-2 5 2 2-1 4-3 1v2h7l1-8-1-6 M6 13h4',
  LegR:'M6 3h12l-1 4H7z M17 7l2 5-2 2 1 4 3 1v2h-7l-1-8 1-6 M14 13h4',
  FootL:'M8 4h8l1 7-2 3-1 6H3v-5l5-3z M3 17h11 M9 9h7',
  FootR:'M16 4H8l-1 7 2 3 1 6h11v-5l-5-3z M21 17H10 M15 9H8',
  Legs:'M6 3h12l-1 4H7z M7 7l-2 5 2 2-1 4-3 1v2h7l1-8-1-6 M17 7l2 5-2 2 1 4 3 1v2h-7l-1-8 1-6 M6 13h4 M14 13h4',
  heavy:'M3 4l9 5 9-5v4l-9 5-9-5z M3 13l9 5 9-5 M3 17l9 5 9-5',
  medium:'M2 5l10-3 10 3-2 10-8 7-8-7z M12 6v11 M7 9l5 4 5-4',
  light:'M3 9l18-6-4 12-4-4-8 8 M13 11l8-8 M4 14l4-4 M10 20l4-4',
  hp:'M3 6h5V3h8v3h5v13H3z M12 9v7 M8.5 12.5h7',
  armor:'M12 2l9 4-1 9-8 7-8-7-1-9z M8 12l3 3 5-6',
  move:'M3 19l6-7-6-7 M10 19l6-7-6-7 M17 19l5-7-5-7',
  mass:'M4 8h16l2 13H2z M9 8V5a3 3 0 0 1 6 0v3 M7 13h10 M12 10v6',
  power:'M14 2L4 14h7l-1 8 10-12h-7z',
  gun:'M3 20h18 M6 19v-5l4-3 5 3v5 M10 11L20 3l2 3-9 8 M8 16h4',
  rocket:'M8 13C10 7 14 3 21 3c0 6-4 11-10 13z M7 12l-4-1 4-4 5 1 M12 16l1 5 4-4-1-5 M4 20l4-4 M15 8l1 1',
  laser:'M3 14l7-7 7 7-7 7z M10 14L21 3 M15 2v3 M20 9h3 M7 14l3 3',
  drill:'M3 3l19 9-19 9z M6 5l-2 15 M11 7L9 18 M15 9l-1 7',
  drone:'M2 5h7 M15 5h7 M5 5v5l7 4 7-4V5 M2 11h6l4 3 4-3h6 M9 15v4h6v-4 M12 16v1',
  barrage:'M3 11l3-7 3 7v7H3z M11 8l3-6 3 6v6h-6z M18 12l2-4 2 4v6h-4z M6 20v2 M14 16v4 M20 20v2',
  rotate:'M5 8c5-4 17-2 17 4 0 5-8 7-15 5l-5-3-1 5 M7 9L2 9V4 M9 12h6',
  launch:'M5 4l7 8-7 8 M13 4l7 8-7 8',
  check:'M4 12l5 5L20 6',
  close:'M10 4H4v16h6 M8 12h14 M16 6l6 6-6 6',
  azimuth:'M2 12c0-7 20-7 20 0s-20 7-20 0 M12 3v18 M3 9l-1 4 4-1 M21 15l1-4-4 1',
  elevation:'M3 20h19 M4 20L19 4 M13 4h6v6 M15 20a11 11 0 0 0-3-8',
  bearing:'M12 2l8 19-8-4-8 4z M12 7v10',
  range:'M2 6v12 M22 6v12 M4 12h16 M8 8l-4 4 4 4 M16 8l4 4-4 4',
  impactRange:'M2 15Q10-6 19 15 M14 14l6 2 1-6 M15 20h7 M2 20h5',
  flight:'M9 3h6 M12 3v3 M18 8l2-2 M12 6a8 8 0 1 1-.01 0 M12 10v4l3 2',
  error:'M2 12h5l3-7 4 14 3-7h5',
  load:'M4 16h16v5H4z M9 13V7l3-5 3 5v6z M3 6v7l-2-2 M3 13l2-2 M21 6v7l-2-2 M21 13l2-2',
  locked:'M5 10h14v11H5z M8 10V7a4 4 0 0 1 8 0v3 M12 14v3',
  unlocked:'M5 10h14v11H5z M8 10V7a4 4 0 0 1 8 0 M12 14v3',
  fire:'M12 2v5 M12 17v5 M2 12h5 M17 12h5 M12 4a8 8 0 1 1-.01 0 M10 12l2-2 2 2-2 2z',
  charge:'M4 20V7l3-5 3 5v13z M14 20V7l3-5 3 5v13z M4 16h6 M14 16h6',
  ap:'M2 12l5-7h5l-5 7 5 7H7z M12 12l5-7h5l-5 7 5 7h-5z',
  aim:'M2 8V3h5 M17 3h5v5 M2 16v5h5 M17 21h5v-5 M7 12h10 M12 7v10',
}
export function symbol(id) {
  const flip=id==='ArmR'
  return '<svg class="rig-symbol" viewBox="0 0 24 24" width="24" height="24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" focusable="false"><path '+(flip?'transform="translate(24 0) scale(-1 1)" ':'')+'d="'+paths[flip?'ArmL':id]+'"/></svg>'
}

// One anchored hint is shared by keyboard and pointer navigation. Position it
// against the viewport so first and last slots do not clip long descriptions.
export function hints(host) {
  const tip=document.createElement('div')
  tip.className='rig-hint'
  tip.id=host.id+'-hint'
  tip.setAttribute('role','tooltip')
  tip.hidden=true
  host.append(tip)
  let owner
  function hide() {
    owner?.removeAttribute('aria-describedby')
    owner=null
    tip.hidden=true
  }
  function show(event) {
    const item=event.target.closest('[data-hint]')
    if(!item||item===owner)return
    hide()
    owner=item
    tip.hidden=false
    tip.textContent=item.dataset.hint
    item.setAttribute('aria-describedby',tip.id)
    const r=item.getBoundingClientRect()
    const rack=item.closest('.hg-left')
    if(rack){
      const edge=host.querySelector('.hg-metrics').getBoundingClientRect()
      const base=host.querySelector('.hg-bottom').getBoundingClientRect()
      tip.style.maxWidth=Math.floor(innerWidth-edge.left-24)+'px'
      tip.style.left=Math.round(edge.left)+'px'
      tip.style.top=Math.round(base.top-tip.offsetHeight-3)+'px'
      return
    }
    tip.style.maxWidth=''
    const x=Math.max(8,Math.min(innerWidth-tip.offsetWidth-8,r.left+(r.width-tip.offsetWidth)/2))
    const y=r.top>tip.offsetHeight+20 ? r.top-tip.offsetHeight-10 : r.bottom+10
    tip.style.left=x+'px'
    tip.style.top=y+'px'
  }
  function leave(event) {
    if(owner && !owner.contains(event.relatedTarget))hide()
  }
  host.addEventListener('pointerover',show)
  host.addEventListener('focusin',show)
  host.addEventListener('pointerout',leave)
  host.addEventListener('focusout',leave)
  host.addEventListener('pointerdown',hide)
  return hide
}
