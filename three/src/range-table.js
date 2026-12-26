import './range-table.css'

// North is -Z everywhere, including the physical sights and tactical plan.
const px=3, center=300, radians=Math.PI/180
const clamp=x=>Math.min(88,Math.max(-88,x))
const at=v=>[center+px*v.x,center+px*v.z]
export function makeRangeTable(host,markPoint){
  const toggle=document.createElement('button')
  toggle.className='gc-exit gc-chart'
  toggle.setAttribute('aria-label','展开测距图，拖动直尺标定目标')
  toggle.setAttribute('aria-keyshortcuts','G')
  toggle.dataset.hint='测距图 · 拖动标尺  G'
  toggle.innerHTML='<svg width="26" height="22" viewBox="0 0 26 22" fill="none" stroke="currentColor" stroke-width="1.6"><path d="M2 5l8-3 7 3 7-3v15l-7 3-7-3-8 3zM10 2v15m7-12v15M3 15l7-6 7 4 6-7"/></svg> G'
  const sheet=document.createElement('div')
  sheet.className='gc-board'
  sheet.innerHTML='<canvas width="900" height="900" aria-label="测距图，金色刻尺标记方向和距离，蓝色虚线为炮口朝向，蓝叉为预计落点"></canvas>'
  const canvas=sheet.firstChild,c=canvas.getContext('2d')
  c.scale(1.5,1.5)
  host.append(toggle,sheet)
  let latest,previous
  const legend=canvas.getAttribute('aria-label')
  function record(impact,goal,settings){
    const dx=impact.x-goal.x,dz=impact.z-goal.z
    previous={point:at(impact),target:at(goal),miss:Math.hypot(dx,dz),...settings}
    canvas.setAttribute('aria-label',legend+'。黑色弹孔为上一发，偏离原标定点 '+previous.miss.toFixed(1)+' 米')
  }
  function clear(){
    previous=latest=null
    canvas.setAttribute('aria-label',legend)
  }
  function show(on){
    sheet.hidden=!on
    toggle.setAttribute('aria-expanded',String(on))
    if(on&&latest)draw(...latest)
  }
  show(false)
  const switchChart=()=>show(sheet.hidden)
  toggle.addEventListener('click',()=>{switchChart();toggle.blur()})
  function place(e){
    if(!latest||latest.at(-1))return
    const bounds=canvas.getBoundingClientRect()
    const x=clamp(((e.clientX-bounds.left)/bounds.width*600-center)/px)
    const z=clamp(((e.clientY-bounds.top)/bounds.height*600-center)/px)
    markPoint(x,z)
  }
  canvas.onpointerdown=e=>{
    if(e.button!==0)return
    canvas.setPointerCapture(e.pointerId)
    place(e)
  }
  canvas.onpointermove=e=>{if(canvas.hasPointerCapture(e.pointerId))place(e)}
  function draw(player,foe,mark,azimuth,impact,buildings){
    const [x,y]=at(player),[tx,ty]=at(mark||foe),[ix,iy]=at(impact)
    const [rx,ry]=at(foe)
    const len=Math.hypot(tx-x,ty-y)
    const degree=(Math.atan2(tx-x,y-ty)/radians+360)%360
    const ink='#45382d',blue='#16586a',red='#aa3219'
    const line=(x1,y1,x2,y2,color,width=1)=>{
      c.lineWidth=width;c.strokeStyle=color
      c.beginPath();c.moveTo(x1,y1);c.lineTo(x2,y2);c.stroke()
    }
    const ring=(x,y,r,color,width=1)=>{
      c.beginPath();c.arc(x,y,r,0,Math.PI*2);c.strokeStyle=color;c.lineWidth=width;c.stroke()
    }
    const paper=c.createRadialGradient(262,234,26,280,290,421)
    paper.addColorStop(0,'#e4d8b5');paper.addColorStop(.84,'#c1ad85');paper.addColorStop(1,'#93784e')
    c.fillStyle=paper;c.fillRect(0,0,600,600)
    c.fillStyle=ink;c.font='bold 15px Consolas,monospace';c.textAlign='center'
    for(let i=0;i<=18;i++){
      const offset=30+30*i
      line(offset,30,offset,570,'#50463166',i%3?1:2)
      line(30,offset,570,offset,'#50463166',i%3?1:2)
      if(i<18){
        c.fillText(String.fromCharCode(65+i),offset+15,22)
        c.fillText(String(i+1),15,offset+20)
      }
    }
    c.save();c.beginPath();c.rect(30,30,540,540);c.clip()
    for(const b of buildings){
      const [bx,by]=at(b)
      const alive=b.cells.some(cell=>!cell.dynamic&&cell.pillar.alive)
      const w=b.cells[0].dx*4*px,h=b.cells[0].dz*4*px
      c.save()
      c.translate(bx,by);c.scale(w/54,h/54);c.translate(-bx,-by)
      c.fillStyle=alive?'#66574370':'#77412b28';c.fillRect(bx-27,by-27,54,54)
      c.strokeStyle=alive?ink:'#905b3f';c.lineWidth=1.3;c.strokeRect(bx-27,by-27,54,54)
      if(!alive){
        line(bx-22,by-22,bx+22,by+22,'#8a4435',2)
        line(bx+22,by-22,bx-22,by+22,'#8a4435',2)
      }else for(let j=0;j<50;j+=8){
        line(bx-27+j,by-27,bx-27,by-27+j,'#534b3877')
        line(bx+27-j,by+27,bx+27,by+27-j,'#534b3877')
      }
      c.restore()
    }
    ring(x,y,90,'#4a3b2a80',2);ring(x,y,180,'#4a3b2a80',2)
    c.save();c.translate(x,y)
    for(let i=0;i<72;i++){
      line(0,-90,0,i%3?-85:-79,ink,i%3?1:2)
      if(i%6===0){
        c.save();c.translate(0,-103);c.rotate(-i*5*radians)
        c.fillStyle=ink;c.fillText(i?String(i*5):'N',0,5);c.restore()
      }
      c.rotate(5*radians)
    }
    c.rotate(azimuth*radians);c.setLineDash([10,6]);line(0,0,0,-850,blue,3);c.restore()
    ring(ix,iy,15*px,blue,2)
    line(ix-10,iy-10,ix+10,iy+10,blue,4);line(ix-10,iy+10,ix+10,iy-10,blue,4)
    c.save();c.translate(x,y);c.rotate(degree*radians)
    c.shadowColor='#120a0255';c.shadowBlur=7;c.shadowOffsetX=3;c.shadowOffsetY=4
    c.fillStyle='#e9a7339c';c.fillRect(-20,-len,20,len)
    c.shadowColor='transparent';line(0,0,0,-len,'#794415',3)
    for(let i=0;i<len;i+=6)line(-20,-i,i%30===0?-5:-14,-i,ink,1.5)
    c.restore()
    c.fillStyle=red;c.beginPath();c.moveTo(rx,ry-12);c.lineTo(rx+11,ry);c.lineTo(rx,ry+12);c.lineTo(rx-11,ry);c.closePath();c.fill()
    ring(tx,ty,15,red,3)
    line(tx-22,ty,tx+22,ty,red,1.8);line(tx,ty-22,tx,ty+22,red,1.8)
    c.fillStyle=blue;c.fillRect(x-10,y-10,20,20);ring(x,y,5,'#f8e3a1',3)
    if(previous){
      const [ax,ay]=previous.point,[gx,gy]=previous.target
      c.save();c.setLineDash([3,3]);line(ax,ay,gx,gy,ink,2);c.restore()
      ring(ax,ay,9,'#e2c998',3)
      ring(ax,ay,7,'#251b18',2)
      c.fillStyle='#271e1a';c.beginPath();c.arc(ax,ay,4,0,Math.PI*2);c.fill()
    }
    c.restore()
    c.fillStyle=ink;c.textAlign='left';c.fillText('10 m',33,591);line(83,585,113,585,ink,3)
    if(previous){
      const p=previous
      c.font='bold 16px Consolas,monospace'
      c.fillText('● '+p.azimuth.toFixed(1)+'°  '+p.elevation.toFixed(1)+'°  ×'+p.charge+'  Δ'+p.miss.toFixed(1)+' m',127,591,256)
    }
    c.font='bold 21px Consolas,monospace';c.textAlign='right'
    c.fillText(degree.toFixed(1)+'°   '+(len/px).toFixed(1)+' m',568,593)
  }
  return {record,clear,visible:()=>!sheet.hidden,toggle:switchChart,close:()=>show(false),update(...data){
    latest=data;toggle.disabled=data.at(-1)
    if(!sheet.hidden)draw(...data)
  }}
}
