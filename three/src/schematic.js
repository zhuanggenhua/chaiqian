import { Matrix4, Vector3 } from 'three';


const NS = 'http://www.w3.org/2000/svg';
const W = 230, H = 270;


function svg(name, attrs) {
  const node = document.createElementNS(NS, name);
  for (const [key,value] of Object.entries(attrs)) node.setAttribute(key, value);
  return node;
}

// Rasterize the equipped meshes before combat damage.
function projection(titan,rear) {
  const ids=Object.keys(titan.targets)
  const transforms=new Map(),origin=new Matrix4(),local=new Matrix4()
  titan.root.updateWorldMatrix(true,true)
  origin.copy(titan.root.matrixWorld).invert()
  titan.root.traverse(node=>{
    if(!node.isMesh)transforms.set(node,new Matrix4().multiplyMatrices(origin,node.matrixWorld))
  })
  const layers=ids.map(()=>new Int32Array(W*H))
  const front=new Int32Array(W*H)
  const a=new Vector3(),b=new Vector3(),c=new Vector3()
  let layer
  function triangle(id, tone) {
    const ux = b.x - a.x, uy = b.y - a.y, vx = c.x - a.x, vy = c.y - a.y;
    const area = ux * vy - uy * vx;
    if (Math.abs(area) < .01) return;
    const x0 = Math.max(1, Math.ceil(Math.min(a.x,b.x,c.x)));
    const x1 = Math.min(W-2, Math.floor(Math.max(a.x,b.x,c.x)));
    const y0 = Math.max(1, Math.ceil(Math.min(a.y,b.y,c.y)));
    const y1 = Math.min(H-2, Math.floor(Math.max(a.y,b.y,c.y)));
    for (let y = y0; y <= y1; y++) {
      for (let x = x0; x <= x1; x++) {
        const u = ((x-a.x)*vy - (y-a.y)*vx) / area;
        const v = ((y-a.y)*ux - (x-a.x)*uy) / area;
        if (u < 0 || v < 0 || u + v > 1) continue;
        const z = a.z + u*(b.z-a.z) + v*(c.z-a.z);
        const i = y*W + x;
        // Frontmost depth in millimetres, part ids and four shades.
        const sample=(Math.round((z+32)*1000)<<8)|(id<<3)|tone
        if(sample>layer[i])layer[i]=sample
      }
    }
  }

  function scan(key,index){
    layer=layers[index]
    layer.fill(0)
    const part=titan.targets[key]
    const scanMesh=mesh=>{
      for(let n=mesh;n&&n!==part;n=n.parent)if(!n.visible||key==='Core'&&n.name==='Hip'||key.startsWith('Leg')&&n.name==='Ankle')return
      if (!mesh.isMesh) return;
      local.multiplyMatrices(transforms.get(mesh.parent),mesh.matrix);
      const { position, color } = mesh.geometry.attributes;
      const indices=mesh.geometry.index?.array
      const project = (p,i) => {
        p.fromBufferAttribute(position, indices?indices[i]:i).applyMatrix4(local);
        // Forward is -Z. From the front the right shoulder is on screen left.
        p.set(W/2 + (rear?1:-1)*p.x*26, H - 20 - p.y*27, rear?p.z:-p.z);
      };
      for (let i = 0; i < (indices?.length??position.count); i += 3) {
        project(a,i); project(b,i+1); project(c,i+2);
        const v=indices?indices[i]:i
        const value = color?color.getX(v)+color.getY(v)+color.getZ(v):mesh.material.color.r*3;
        triangle(index+1, mesh.material.isMeshBasicMaterial ? 4 : value > .8 ? 3 : value > .24 ? 2 : 1);
      }
    }
    part.traverse(scanMesh)
    if(key==='Core')titan.parts.Legs.traverse(scanMesh)
  }
  ids.forEach(scan)
  function assemble(){
    front.fill(0)
    for(const data of layers)for(let i=0;i<front.length;i++)if(data[i]>front[i])front[i]=data[i]
    const paths=ids.map(()=>['','','','',''])
    for(let y=1;y<H-1;y++){
      let start=1,last=0,band=0
      for(let x=1;x<W;x++){
        const i=y*W+x,p=front[i],id=(p>>3)&31
        let tone=Math.min(3,p&7)
        if(id){
          const bits=p&248
          // Leave a dark seam between different armour plates at HUD scale.
          for(const offset of [1,-1,W,-W]){
            const other=front[i+offset]&248
            if(other&&other!==bits){tone=0;break}
            if(!other||(front[i+2*offset]&248)!==bits)tone=4
          }
        }
        if(tone===band&&id===last)continue
        if(last&&band)paths[last-1][band]+='M'+start+' '+y+'h'+(x-start)
        start=x;last=id;band=tone
      }
    }
    return ids.map((id,i)=>[id,paths[i]])
  }
  return assemble()
}

export function makeSchematic(host,titan,rearHost) {
  const front=buildView(host,projection(titan,false),false)
  const rear=rearHost&&buildView(rearHost,projection(titan,true),true)
  return (hp,max)=>{front(hp,max);rear?.(hp,max)}
}

function buildView(host,template,rear) {
  const diagram = svg('svg', {
    viewBox:'0 0 230 270', width:115, height:135, role:'img', 'aria-label':'机体受损情况',
    fill:'none', stroke:'currentColor', 'stroke-width':1.1,
  });
  diagram.style.cssText = 'display:block;max-width:100%;max-height:100%;overflow:visible;pointer-events:none';
  const regions = template.map(([id,paths]) => {
    const group = svg('g', {'data-part':id});
    for (let i = 1; i < paths.length; i++) {
      group.append(svg('path', {d:paths[i], opacity:[0,.083,.17,.34,1][i]}));
    }
    diagram.append(group);
    return {id,group,previous:undefined,flash:null};
  });
  host.replaceChildren(diagram);
  const animate = !window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const names = { Core:'核心', Head:'头部', ArmL:'左臂', ArmR:'右臂', LegL:'左腿',LegR:'右腿',FootL:'左足',FootR:'右足', Cannon:'肩炮' };
  function update(hp, maxHp){
    const descriptions = [];
    for (const region of regions) {
      const { id, group, previous } = region;
      const full = typeof maxHp === 'number' ? maxHp : maxHp[id];
      const ratio = Math.max(0, Math.min(1, hp[id]/full));
      descriptions.push(names[id] + Math.round(ratio*100) + '%');
      if (previous === ratio) continue;
      region.previous = ratio;
      const color = ratio === 0 ? '#ff5143' : ratio <= .33 ? '#ff683e' :
        ratio <= .66 ? '#ffaf35' : ratio < 1 ? '#ffdf83' : '#85eeea';
      group.style.color = color;
      group.style.opacity = ratio === 0 ? '.88' : '1';
      group.style.strokeWidth=ratio<=.66?'1.95':'1.35'
      region.flash?.cancel();
      if(!ratio)group.classList.add('failed')
      else group.classList.remove('failed')
      if (animate && previous > ratio) {
        region.flash = group.animate([
          {color:'#fff4d2',opacity:1},
          {color,opacity:.55},
        ], {duration:220,iterations:3,direction:'alternate'});
      }
    }
    diagram.setAttribute('aria-label', (rear?'背面 ':'正面 ')+descriptions.join('，'));
  }
  return update
}
