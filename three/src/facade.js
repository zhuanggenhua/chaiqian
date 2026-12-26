import * as T from 'three';
import {studioSkin,studioRoof} from './courtyard.js'
import {discardPatch} from './perforation.js'
import {serviceMaterials,panelColor,bindServicePanels} from './service-finish.js'

export const H = 3.6;
const V = T.Vector3, M = T.Matrix4;
const hidden = new M().makeScale(0,0,0);
const scratch = new M();

function texture(w,h,paint) {
  const canvas = document.createElement('canvas');
  canvas.width=w; canvas.height=h;
  paint(canvas.getContext('2d'),w,h);
  const map=new T.CanvasTexture(canvas);
  map.colorSpace=T.SRGBColorSpace; map.anisotropy=4;
  return map;
}
const seed = n => T.MathUtils.euclideanModulo(Math.sin(n*385.31+3.14)*5345.332,1);

function stone(ctx,w,h){
  ctx.fillStyle='#efede6'; ctx.fillRect(0,0,w,h);
  for(let i=0;i<7500;i++){
    ctx.fillStyle='rgba(32,27,19,'+seed(i)*.23+')';
    ctx.fillRect(seed(i+55)*w,seed(i+739)*h,seed(i+100)*3,seed(i+19)*3);
  }
  for(let i=0;i<80;i++){
    ctx.fillStyle='rgba(32,20,12,.034)';
    ctx.fillRect(seed(i+77)*w,0,seed(i+7)*6,seed(i+33)*h*.65);
  }
  const shade=ctx.createLinearGradient(0,0,0,h);
  shade.addColorStop(0,'#281e1366');shade.addColorStop(.1,'#281e1314');
  shade.addColorStop(.5,'#271e1800');shade.addColorStop(.97,'#39352c14');shade.addColorStop(1,'#fffcdf45');
  ctx.fillStyle=shade;ctx.fillRect(0,0,w,h);
  ctx.strokeStyle='#433a2d33';ctx.lineWidth=2;ctx.strokeRect(0,0,w,h);
}

// Recessed sash, blind slats, reflected skyline and warm lit work floors.
function windowMap(style){
  return texture(256,384,(c,w,h)=>{
    const g=c.createLinearGradient(0,0,w*.45,h);
    const tones=[['#07192b','#45738d','#112a3c'],['#152d46','#1c3950','#060d19'],['#f6ab5d','#feda9f','#633a24'],['#1f4263','#83dafe','#152d4b']][style];
    tones.forEach((v,i)=>g.addColorStop(i/2,v));
    c.fillStyle=g;c.fillRect(0,0,w,h);
    for(let i=0;i<10;i++){
      const top=135+seed(i+style)*200;
      c.fillStyle='#00142642';c.fillRect(i*27,top,25,h-top);
      for(let j=top;j<h;j+=10){c.fillStyle='#ffefc122';c.fillRect(i*27+3,j,16,2)}
    }
    if(style>=2) {
      // Partitions, mullions and overhead luminaires behind the glazing.
      c.fillStyle='#17213399';
      for(let i=0;i<8;i++) c.fillRect(i*35,289+seed(i)*27,30,69);
      c.fillStyle='#130e14cd';c.fillRect(0,326,w,6);
      c.fillStyle=style===2?'#fff8d4':'#e2ffff';
      c.fillRect(18,39,87,7);c.fillRect(155,39,77,7);
      c.fillStyle='#171823ba';
      c.fillRect(28,224,53,41);c.fillRect(52,265,4,27);
      c.fillRect(11,287,215,7);c.fillRect(182,237,35,53);
    }
    if(style!==3) for(let j=4;j<[78,160,52][style];j+=6){
      c.fillStyle='#d3d7d64a';c.fillRect(0,j,w,3);
      c.fillStyle='#0e171f45';c.fillRect(0,j+3,w,1);
    }
    c.fillStyle='#141f28';c.fillRect(0,85,w,6);c.fillRect(123,0,7,h);
    c.fillStyle='#cfdee588';c.fillRect(0,91,w,2);c.fillRect(130,0,2,h);
    c.fillStyle='#15212455';c.fillRect(0,0,18,h);c.fillRect(0,0,w,26);
    c.strokeStyle='#17212b';c.lineWidth=19;c.strokeRect(0,0,w,h);
    c.strokeStyle='#a6b0ad';c.lineWidth=3;c.strokeRect(0,0,w,h);
  });
}
function shop(name,color){
  return texture(1024,168,(c,w,h)=>{
    c.fillStyle=color;c.fillRect(0,0,w,h);
    c.strokeStyle='#d7bd88';c.lineWidth=4;c.strokeRect(8,8,w-16,h-16);
    c.fillStyle='#fff3c4';c.textAlign='center';c.textBaseline='middle';c.font='bold 83px "Microsoft YaHei", sans-serif';
    c.fillText(name,w/2,h*.48,950);
  });
}
const labels=['制片厂行政楼','职工宿舍','摄影棚','星光影城','住宅楼','商务楼']
function brick(ctx,w,h){
  ctx.fillStyle='#8b6855';ctx.fillRect(0,0,w,h)
  for(let row=0;row<25;row++)for(let i=-1;i<10;i++){
    ctx.fillStyle='hsl('+(11+seed(row+i)*8)+' 41% '+(30+seed(i+row*11)*17)+'%)'
    ctx.fillRect((i+row%2*.5)*w/10,row*h/25,w/10-1.5,h/25-1.3)
  }
}
export function makeMaterials(){
  const solid=new T.MeshStandardMaterial({map:texture(256,256,stone),roughness:.59});
  const steel=new T.MeshStandardMaterial({roughness:.29,metalness:.42});
  const mats=[solid,steel];
  for(let i=0;i<4;i++){
    const map=windowMap(i);
    mats.push(new T.MeshStandardMaterial({map,emissiveMap:map,emissive:0xffffff,emissiveIntensity:[.14,.07,.89,.61][i],roughness:.23,metalness:.33}));
  }
  mats.push(new T.MeshStandardMaterial({map:texture(512,384,brick),roughness:.86}))
  for(const [word,color] of [['茶 餐 厅','#176259'],['影   城','#832018'],['便 利 店','#125188'],['珠 影 大 棚','#414544']]){
    const map=shop(word,color)
    mats.push(new T.MeshStandardMaterial({map,emissiveMap:map,emissive:0xffffff,emissiveIntensity:.81}))
  }
  mats.push(...serviceMaterials())
  return mats;
}
const unit=new T.BoxGeometry();
const styles=[
  [0xe3d7c1,0x245452,0xf5edd4],[0xc2b9a8,0x486760,0xf5d9b4],
  [0xaa553b,0x394957,0xe0e1df],[0xb77150,0x556a70,0xb3bab6],
  [0xc8ad8b,0x4a4644,0xf5e8cb],[0x8eabb8,0x304452,0xc0ced0]
];

// Each instance belongs to exactly one physical member. Draw calls stay per material.
export function dress(b,mats){
  const buckets=mats.map(()=>[]);
  const [stone,trim,ivory]=styles[b.style];
  const stoneColor=b.style===1?(b.x<0?0xc1b5a2:0xa4afa8):
    b.style===4?(b.z<0?0xc8ad8b:b.x<0?0xc2c5bf:0xaf9280):stone
  const cornerTower=b.style===3&&b.z===0
  const metal=0x39404a;
  const modern=b.style===5
  const floorCount=(i,j)=>{
    if(i<0||i>3||j<0||j>3)return 0
    if(b.style===4&&(i===0||i===3)&&j===3)return b.levels-2
    if(b.style===5&&(j===0||i===0)&&b.levels>4)return b.levels-3
    if(b.style===1&&i===3&&j<2)return b.levels-1
    return b.levels
  }
  for(const cell of b.cells){
    const {x,y,z,i,j,k,dx,dz}=cell;
    function member(kind,hp){
      const p={cell,kind,hp,max:hp,parts:[],bounds:new T.Box3(),alive:true};
      cell.members.push(p);
      return p;
    }
    function piece(p,a,h,c,w,d,l,col,mat=0,rise=0){
      const pos=new V(a,h,c), size=new V(w,d,l);
      const m=new M().makeScale(w,d,l).setPosition(pos);
      if(rise){m.elements[1]=rise;size.y+=Math.abs(rise)}
      const part={m,col,index:buckets[mat].length,mat};
      if(b.service){
        const kind=({0:0,2:1,5:2,1:3})[mat]
        const room=(cell.id*37+kind*13+(c<b.z?29:17)+(a<b.x?59:7))%97/97
        part.panel={kind,room,span:Math.max(w,l),header:kind===3&&d===.26}
      }
      buckets[mat].push(part);p.parts.push(part);
      p.bounds.union(new T.Box3().setFromCenterAndSize(pos,size));
    }
    if(b.parcel){
      const {lot,index,types}=b.parcel
      const preset=lot.cells[cell.id]
      if(!preset){
        // Keep the 4x4 vertical addresses stable across setback roofs.
        cell.vacant=true
        cell.slab=cell.pillar={hp:0,max:1,alive:false}
        continue
      }
      for(let n=0;n<preset.length;n++){
        const [slot,detail,hp,rx,ry,rz,w,h,d]=types[preset[n]]
        const kind=n===0?'pillar':n===1?'slab':slot===1||slot===2?'glass':'wall'
        const p=member(kind,hp)
        if(n===0)cell.pillar=p
        if(n===1)cell.slab=p
        // One owner per part. The mesh, collision and fracture use the
        // same local dimensions and original material slot.
        piece(p,x+rx*.01,y+ry*.01,z+rz*.01,w*.01,h*.01,d*.01,
          [0xb2b3ad,0x9bc0d1,0x8b9fa7,0x566877][slot],[0,2,5,1][slot])
        const panel=p.parts[0].panel
        const roomKey=Math.trunc(Math.abs(lot.x/100))*43+cell.id*37+slot*13
        panel.room=(roomKey+(z+rz*.01<b.z?29:17)+(x+rx*.01<b.x?59:7))%97/97
        panel.parcel=index+1;panel.palette=lot.palette
        panel.height=h*.01;panel.detail=detail
        p.mass=n===0?2:n===1?7:Math.min(.18,w*h*d*.00000036)
      }
      continue
    }
    if(b.service){
      // FCantonServiceBuilding in UE builds these same independent solids.
      // Keep a single collision/health owner per strip, pane and mullion.
      const concrete=0xb2b3ad,steel=0x566877
      cell.pillar=member('pillar',142)
      piece(cell.pillar,x,y+1.63,z,.69,3.26,.69,concrete)
      cell.slab=member('slab',105)
      piece(cell.slab,x,y+3.43,z,dx-.02,.34,dz-.02,concrete)
      if((i===1||i===2)&&j===1)
        piece(member('wall',46),x,y+1.63,z-dz*.43,dx,3.26,.12,concrete)
      for(const axis of [0,1]){
        const edge=axis?j:i
        if(edge!==0&&edge!==3)continue
        const width=axis?dx:dz,out=(edge?1:-1)*((axis?dz:dx)*.5-.11)
        const strip=(u,h,w,depth,height,tint,mat,hp)=>piece(
          member(mat>=2?'glass':'wall',hp),x+(axis?u:out),y+h,z+(axis?out:u),
          axis?w:depth,height,axis?depth:w,tint,mat)
        strip(0,.43,width,.20,.86,concrete,0,75)
        strip(0,2.06,width-.06,.08,2.40,0xffffff,b.levels===1?2:5,22)
        for(let l=-1;l<=1;l++)strip(l*(width*.5-.05),2.06,.09,.22,2.40,steel,1,44)
        strip(0,3.06,width,.22,.26,steel,1,44)
      }
      if(b.levels===1){
        piece(member('roof',52),x,y+4.56,z,dx,.14,dz-.02,steel,1,1.65)
        piece(member('glass',44),x+dx*.5-.06,y+4.51,z,.12,1.82,dz-.02,0xffffff,2)
        piece(member('roof',35),x+dx*.5,y+5.43,z,.24,.12,dz-.02,concrete)
      }
      continue
    }
    if(k>=floorCount(i,j)){
      cell.slab=cell.pillar={alive:false,hp:0,max:1}
      continue
    }
    const cap=k+1===floorCount(i,j)
    const slab=cell.slab=member('slab',105);
    piece(slab,x,y+H-.17,z,dx,.34,dz,0x98958b);
    piece(slab,x,y+H-.42,z,.32,.22,dz,0x8f8e87);
    piece(slab,x,y+H-.41,z,dx,.22,.33,0x8f8e87);
    const pillar=cell.pillar=member('pillar',142);
    piece(pillar,x,y+1.63,z,.69,3.26,.69,0xb5b2a4);
    piece(pillar,x,y+3.01,z,.95,.48,.95,0xa8a290);
    // Non-load-bearing interior partitions leave visible rooms behind broken glazing.
    if((i===1||i===2)&&j===1){
      const interior=member('wall',46);
      piece(interior,x,y+1.63,z-dz*.43,dx,3.26,.12,0xb5ab97);
      piece(interior,x,y+.44,z-.83,dx*.72,.88,.55,0x614f44,1);
    }
    if(cap&&b.section)studioRoof(b,cell,slab,piece)
    if(cap&&b.style===2){
      // Each bay carries its own pitched sheet, ridge light and end flashing.
      const roof=member('roof',52),top=y+H,rise=1.65
      piece(roof,x,top+.96,z,dx,.14,dz,0x70838b,1,rise)
      piece(roof,x+dx/2-.06,top+.91,z,.12,1.82,dz,0x374650,1)
      piece(roof,x+dx/2+.014,top+1.21,z,.048,.83,dz-.23,0xffffff,2)
      piece(roof,x+dx/2,top+1.83,z,.24,.12,dz,0xc0c8c9,1)
      for(let t=0;t<4;t++)piece(roof,x,top+1.05,z+dz*(t/4-.375),dx,.054,.07,0x48545c,1,rise)
      if(j===0||j===3){
        const edge=z+(j===0?-1:1)*dz/2
        for(let n=0;n<16;n++){
          const h=.14+rise*(n+.5)/16
          piece(roof,x+dx*((n+.5)/16-.5),top+h/2,edge,dx/16,h,.19,stoneColor)
        }
        piece(roof,x,top+.95,edge,dx,.21,.41,ivory,1,rise)
      }
    }
    if(cap&&[1,4,5].includes(b.style)){
      // Roof equipment stays on its own slab when the support breaks.
      const top=y+H,layout=(Math.abs(Math.round(b.x/32)+3*Math.round(b.z/32))+b.style)%4
      const plant=(i===1||i===2)&&(layout===0?j===1||j===2:layout===1?j===0:layout===2?j===2:j===3)
      if(plant){
        piece(slab,x,top+.67,z,dx*.92,1.34,dz*.85,0x747a79)
        piece(slab,x,top+1.39,z,dx*.95,.16,dz*.89,0x353e45,1)
        for(let q=-2;q<=2;q++)piece(slab,x+q*.56,top+1.5,z,.31,.12,dz*.64,0x758188,1)
      }else if(layout===1&&j===2&&i!==3){
        for(let n=-1;n<=1;n+=2){
          piece(slab,x+n*dx*.225,top+.3,z,dx*.43,.32,dz*.83,0x214563,1)
          for(let q=-1;q<=1;q++)piece(slab,x+n*dx*.225,top+.475,z+q*dz*.22,dx*.44,.045,.045,0xadc8d3,1)
        }
      }else if(layout>=2&&i===0&&(j===1||j===2)){
        piece(slab,x,top+1.35,z,dx*.86,2.7,dz*.96,stoneColor)
        piece(slab,x,top+2.77,z,dx*.93,.16,dz,ivory)
        piece(slab,x+dx*.433,top+1.15,z,1/12,2.25,1.18,trim,1)
      }else if(layout===3&&i===2&&j===1){
        for(const s of [-1,1])for(const t of [-1,1])
          piece(slab,x+s*.97,top+.58,z+t*.97,.16,1.16,.16,metal,1)
        piece(slab,x,top+2.1,z,2.85,2.1,2.85,0x829798,1)
        for(const dh of [1.12,2.05,3.1])piece(slab,x,top+dh,z,2.96,.12,2.96,metal,1)
      }else if(layout===2&&i===3&&j===0){
        piece(slab,x,top+.78,z,1.06,1.56,1.06,trim)
        piece(slab,x,top+3,z,.13,4,.13,metal,1)
        for(const dh of [3.2,4.1,4.7])piece(slab,x,top+dh,z,1.24,.09,.12,0xb4c2c9,1)
      }
    }
    for(const [side,sign,along] of [[true,1,k>=floorCount(i,j+1)],[true,-1,k>=floorCount(i,j-1)],[false,1,k>=floorCount(i+1,j)],[false,-1,k>=floorCount(i-1,j)]]){
      if(!along)continue;
      const w=side?dx:dz,depth=side?dz:dx;
      const face=(p,u,v,r,a,h,t,color,mat=0,rise=0)=>{
        const offset=sign*(depth/2+r);
        piece(p,x+(side?u:offset),y+v,z+(side?offset:u),side?a:t,h,side?t:a,color,mat,rise);
      };
      const entry=k===0;
      const bay=side?i:j, front=side&&sign===1, central=bay===1||bay===2
      const variation=seed(cell.id*13+b.x*.071+b.z*.013+sign*7+(side?0:188))
      if(b.section){
        studioSkin(b,cell,member,face,side,sign,cap,variation)
        continue
      }
      const belt=member('wall',66);
      const aircon=(offset,h)=>{
        face(belt,offset,h,.47,.86,.52,.47,0xd2d4c8)
        face(belt,offset-.11,h,.72,.47,.41,.05,0x595f63,1)
        for(let v=-2;v<=2;v++)face(belt,offset-.11,h+v*.078,.758,.48,.026,.03,0x989d9a,1)
        face(belt,offset+.28,h-.07,.723,.08,.13,.035,0x244963,1)
      }
      const pane=(width,h,v,u=0,r=0,tone=variation<.16?4:variation<.28?5:variation<.68?2:3)=>{
        const glass=member('glass',24)
        face(glass,u,v,r,width,h,.11,0xffffff,tone)
        for(const t of [-1,1])face(glass,u+t*(width/2-.039),v,r+.06,.078,h,.15,metal,1)
        face(glass,u,v,r+.06,.054,h,.15,metal,1)
        face(glass,u,v+h*.29,r+.07,width,.064,.13,metal,1)
      }
      if(b.style===2){
        // The two-storey folding gate reads across both bays. Recessed,
        // corrugated leaves remain individual, destructible wall sections.
        if(front&&central&&k<2){
          const t=bay===1?-1:1
          face(belt,0,1.8,.06,w,3.6,.24,0x392e2b,1)
          for(let n=0;n<6;n++)face(belt,w*(n/6-.41),1.8,.21,.082,3.58,.17,0x675e53,1)
          face(belt,t*(w*.5-.21),1.8,.38,.46,3.6,.84,0xc3b8a1)
          if(k===1){
            face(belt,0,2.94,.42,w,1.32,.87,stoneColor)
            face(belt,0,2.32,1.17,w,.16,2.62,metal,1)
            face(belt,0,3,1.05,w-.25,.77,.22,0xffffff,10)
            for(let r=0;r<4;r++)face(belt,0,1.99,.61+r*.57,w,.09,.086,0xbcb4a0,1)
          }
        }else{
          face(belt,0,1.8,-.09,w,3.6,.29,entry?0xffffff:stoneColor,entry?6:0)
          if(cap){
            pane(w*.79,1.14,2.15,0,.12)
            face(belt,0,1.48,.19,w*.86,.14,.45,ivory)
          }
          face(belt,w*.5-.17,1.8,.12,.34,3.6,.42,0x824933)
        }
        if(cap){
          face(belt,0,3.59,.15,w,.25,.96,metal,1)
        }
        continue
      }
      if(b.style===3){
        face(belt,0,3.23,0,w,.74,.36,0xffffff,6)
        face(belt,0,.31,0,w,.62,.36,0xffffff,6)
        if(central||entry){
          pane(w-.45,2.29,1.74,0,-.09)
        }else{
          face(belt,0,1.75,-.05,w,2.36,.31,0xffffff,6)
          pane(w*.45,2.02,1.81,0,.16)
        }
        face(belt,-w/2+.16,1.8,.24,.32,3.6,.57,ivory)
        if(entry){
          face(belt,0,2.81,.83,w,.21,2.02,trim,1)
          if(central)face(belt,0,3.29,.44,w-.15,.74,.17,0xffffff,8)
        }
        if(cap)face(belt,0,3.69,.14,w,.32,.87,ivory)
        if(!cornerTower&&b.z>0){
          for(let n=0;n<5;n++)face(belt,w*(n/5-.43),1.8,.38,.105,3.6,.43,0x99512e,1)
          if(cap&&central)face(belt,0,4.15,.08,w,.88,.39,0xffffff,6)
        }
        if(cornerTower&&i===0&&j===3){
          for(let n=0;n<7;n++){
            const u=n/6, height=3.6+(cap?1.2+1.35*Math.sin(u*2.1):0)
            const r=.82-2.48*(1-Math.sqrt(1-u*u))
            face(belt,-(side?1:-1)*(w*.5-.18-2.54*u),height/2,r,.16,height,.27,0xb5ab95,1)
          }
        }
        continue
      }
      if(modern){
        for(let n=0;n<3;n++)pane(w/3-.035,3.53,1.8,w*(n-1)/3,.06,seed(cell.id+n*17)<.12?5:2)
        face(belt,0,3.28,.19,w,.55,.17,0x263749,1)
        face(belt,-w/2+.09,1.8,.28,.18,3.6,.46,ivory,1)
        if(cap)face(belt,0,4,.04,w,.86,.32,trim,1)
        continue
      }
      const balcony=b.style===4?central:!central&&side
      const store=entry&&front&&b.style===1
      const sill=store?.08:balcony?.33:1.02
      face(belt,0,sill/2,0,w,sill,.31,stoneColor)
      face(belt,0,3.25,0,w,.7,.32,stoneColor)
      const gap=balcony?.29:store?.22:w*.21
      for(const t of [-1,1])face(belt,t*(w-gap)*.5,1.45,0,gap,2.9,.32,stoneColor)
      pane(w-2*gap,2.9-sill,(2.9+sill)/2,0,-.079)
      face(belt,0,sill,.17,w-2*gap+.2,.1,.42,ivory)
      if(store){
        face(belt,0,3.12,.43,w-.1,.8,.16,0xffffff,bay%2?7:9)
        face(belt,0,2.61,.62,w,.14,1.55,trim,1)
      }else if(balcony){
        face(belt,0,.15,.62,w,.25,1.37,ivory)
        face(belt,0,.65,1.19,w,.81,.16,b.style===4?0x73908a:ivory)
        face(belt,0,1.17,1.22,w,.085,.18,metal,1)
        face(belt,-w*.5+.1,1.8,.58,.19,3.6,1.37,ivory)
        if(b.style===4&&side){
          const left=bay===1?-1:1
          // Rail, drain and compressor stay attached to this balcony on impact.
          for(let q=0;q<=5;q++)face(belt,w*(q/5-.5),1.097,1.22,.038,.179,.043,metal,1)
          face(belt,left*(w*.5-.172),1.8,1.033,.082,3.6,.089,0x8e9183,1)
          if(variation<.48){
            aircon(left*(w*.5-.734),2.443)
            face(belt,left*(w*.5-.734),2.14,.458,1.025,.065,.688,0x778078,1)
          }else if(variation>.79){
            face(belt,0,2.718,.871,w,.055,.057,0x858b88,1)
            for(let q=-1;q<=1;q++)face(belt,q*.618,2.344,.871,.531,.75,.057,[0xa7a39a,0x4b6678,0x967264][q+1])
          }
        }
        if(b.style===1&&variation<.68){
          for(let q=0;q<=9;q++)face(belt,w*(q/9-.5),1.96,1.24,.041,1.98,.048,0xb1b2a6,1)
          face(belt,0,2.86,1.24,w,.07,.1,0xb1b2a6,1)
        }
      }else if(variation<.62)aircon(w*.29,.77)
      if(b.style===1)face(belt,-w*.46,1.8,.27,.104,3.6,.13,0x928c77,1)
      if(cap)face(belt,0,3.94,.02,w,.68,.29,ivory)
    }
  }
  buckets.forEach((parts,i)=>{
    if(!parts.length)return;
    const index=b.service?mats.length-4+parts[0].panel.kind:i
    const mesh=new T.InstancedMesh(unit,mats[index],parts.length);
    if(b.parcel)bindServicePanels(mesh,parts)
    b.group.add(mesh);
    mesh.castShadow=true;mesh.receiveShadow=true;
    mesh.instanceMatrix.setUsage(T.DynamicDrawUsage);
    parts.forEach((p,j)=>{p.mesh=mesh;mesh.setMatrixAt(j,p.m);mesh.setColorAt(j,p.panel?panelColor(p):new T.Color(p.col))});
    mesh.computeBoundingSphere();
  });
  b.name=b.parcel?'南街 · '+['住宅','办公','骑楼','影棚'][b.parcel.lot.use]+' '+(b.parcel.index+1):labels[b.style].replaceAll(' ','');
}
export function syncMember(member,transform=null){
  for(const part of member.parts){
    const mesh=part.mesh;
    if(!member.alive||part.removed)discardPatch(part)
    if(part.patch){
      if(transform)part.patch.matrix.copy(transform)
      else part.patch.matrix.identity()
      part.patch.matrixWorldNeedsUpdate=true
    }
    mesh.setMatrixAt(part.index,!member.alive||part.patch||part.removed?hidden:transform?scratch.multiplyMatrices(transform,part.m):part.m);
    mesh.instanceMatrix.needsUpdate=true;
    if(transform)mesh.frustumCulled=false;
  }
}
export function scorch(p){
  for(const part of p.parts){
    const unpowered=!!p.cell.dynamic&&part.mesh.material.emissiveMap
    const coat=p.hp===p.max?1:.14+.56*p.hp/p.max
    const tone=part.panel?panelColor(part,coat,!p.cell.dynamic):new T.Color(part.col).multiplyScalar(unpowered?.087:coat*(p.cell.dynamic?.73:1))
    if(part.finish){
      part.finish.color.copy(tone)
      if(unpowered)part.finish.emissiveIntensity=0
    }
    part.mesh.setColorAt(part.index,tone);
    part.mesh.instanceColor.needsUpdate=true;
  }
}
