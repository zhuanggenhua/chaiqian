// GZ_07_002, Guangzhou protection drawing, pp.16–17. Local x runs east
// along the front wall. Ground is zero. Dims are in metres, rounded to
// the bearing grid. Each rectangular wing has its own failure graph.
export const studioPlan=[
  [0,0,3,24.20,15.55,0,'hall'],
  [-22.28,-.133,2,20.36,12.94,0,'west'],
  [22.28,-.133,2,20.36,12.94,0,'east'],
  [-38.63,5.83,2,12.34,10.46,0,'west-end'],
  [38.63,5.83,2,12.34,10.46,0,'east-end'],
  [-34.95,-3,2,4.98,7.2,0,'west-return'],
  [34.95,-3,2,4.98,7.2,0,'east-return']
]
const putty=0xd8d6ca, stone=0xc7c5bb, sill=0xa8ab9f, dark=0x243531
const green=0x284946, rust=0x835840
export function studioSkin(b,cell,member,face,side,sign,cap,variation){
  const {i,j,k,dx,dz}=cell
  const hall=b.section==='hall', west=b.x<0, end=b.section.endsWith('-end'),back=b.section.endsWith('-return')
  const bay=side?i:j,front=side&&sign===1
  const w=side?dx:dz
  const inset=side?0:-.04
  // Skip common walls. Return stairs fill the step between the two wings.
  if(!side){
    if(hall&&k<2&&j>0&&j<3)return
    if(!hall&&!end&&!back)return
    if((end||back)&&sign===(west?1:-1)&&(!end||j===0))return
  }
  if(side&&end&&sign<0&&((west&&i===3)||(!west&&!i)))return
  if(front&&back)return
  const belt=member('wall',65)
  const low=k===0
  const portrait=front&&hall&&(i===1||i===2)
  const centralDoor=low&&portrait
  const base=low?.265:k===2?.907:.601
  const head=low?3.16:k===2?2.904:3.057
  const pillars=hall?0xeeeae0:0xd8dad0
  face(belt,0,base/2,inset,w,base,.416,low?sill:putty)
  face(belt,0,(3.6+head)/2,inset,w,3.6-head,.409,putty)
  if(low)face(belt,0,.185,.146,w,.256,.185,0x817f74)
  const count=hall&&side?2:!end&&!back&&side?2:1
  const spacing=w/count
  for(let n=0;n<count;n++){
    const center=(n+.5)*spacing-w*.5
    const door=centralDoor&&((bay===1&&n===1)||(bay===2&&n===0))
    const gap=(end&&side&&(i===0||i===3))?spacing*.364:spacing*(hall?.131:.145)
    const width=spacing-gap*2, height=head-base
    const glass=member('glass',24)
    const c=(head+base)/2
    for(const a of [-1,1]){
      face(belt,center+a*(spacing-gap)/2,c,inset,gap,height,.41,pillars)
      face(glass,center+a*(width/2-.027),c,-.014,.054,height,.153,dark,1)
      face(belt,center+a*(width/2+.031),c,.134,.047,height,.038,0xe4e1d7)
    }
    face(glass,center,c,-.096,width,height,.071,0xffffff,door?3:variation+.206*n<.239?4:variation>.825&&low?5:2)
    face(glass,center,head-.033,-.02,width,.064,.154,green,1)
    face(glass,center,base+.056,-.027,width,.113,.155,green,1)
    face(glass,center,head-(door?.56:.54),-.01,width,.062,.135,dark,1)
    const panes=width<1.14?2:door?2:3
    for(let q=1;q<panes;q++)face(glass,center+width*(q/panes-.5),c,.001,.052,height,.117,green,1)
    if(door){
      for(const q of [-1,1])face(glass,center+q*.094,1.36,.094,.031,.59,.057,0xa49069,1)
      face(glass,center,base+.279,.018,width,.552,.048,0x203c3c,1)
    }else {
      if(k===0)face(glass,center,1.047,.018,width,.058,.136,dark,1)
      face(belt,center,base-.033,.228,width+.14,.092,.263,sill)
      face(belt,center,head+.027,.215,width+.07,.058,.149,stone)
    }
    if(!hall&&!end&&side)face(belt,center-spacing*.5+.102,1.8,.256,.204,3.6,.361,pillars)
  }
  if(cap){
    face(belt,0,3.738,.013,w,.365,.43,stone)
    face(belt,0,3.368,.24,w,.19,.601,0xc9c7bb)
    face(belt,0,3.288,.331,w,.046,.473,0x736d65)
    face(belt,0,3.937,.097,w,.088,.633,0x717b7c,1)
    if(hall)face(belt,0,3.991,.05,w,.052,.512,0xb1b9b3,1)
  }
  if(hall&&side&&k&&variation<.57){
    const u=(variation-.35)*w*.94
    face(belt,u,base-.24,.401,.885,.523,.474,0xc5c6bf)
    face(belt,u-.119,base-.24,.649,.447,.435,.034,0x4e595c,1)
    for(let v=-3;v<=3;v++)face(belt,u-.119,base-.24+v*.061,.675,.482,.026,.031,0xbac3bd,1)
    for(const h of [-1,1])face(belt,u+h*.303,base-.553,.407,.068,.072,.57,0x67746f,1)
    face(belt,u+.514,base-.019,.284,.043,.514,.054,rust,1)
    face(belt,u+.543,base+.238,.273,.189,.059,.073,0x8d8579,1)
  }
  if((front||!side)&&(bay===0||bay===3)&&!back){
    const x=(bay===0?-1:1)*(w/2-.168)
    face(belt,x,1.8,.297,.091,3.6,.093,0x898e87,1)
    for(const h of [.62,2.9])face(belt,x,h,.277,.146,.063,.162,0x505e58,1)
  }
  if(centralDoor)porch(belt,face,bay,w)
  if(low&&hall&&front&&!portrait){
    const t=i===0?-1:1
    face(belt,.766*t,1.915,.3,.053,3.278,.059,0x5d5951,1)
    face(belt,.73*t,2.012,.334,.371,.48,.214,0x878778,1)
    face(belt,.73*t,2.086,.445,.229,.106,.017,0x353936,1)
    face(belt,.73*t,2.201,.384,.439,.068,.333,0x999176,1)
    face(belt,-.315*t,3.059,.284,2.174,.061,.059,0x484239,1)
  }
  if(hall&&k===2&&front&&(i===1||i===2)){
    const t=i===1?-1:1
    face(belt,t*(1.472-w/2),.531,.542,.879,.564,.536,0xaaaca2,0)
    for(let n=-3;n<=3;n++)face(belt,t*(1.47-w/2),.539+.069*n,.823,.666,.034,.04,0x575c5b,1)
    face(belt,t*(1.012-w/2),.47,.281,.055,.654,.055,0x68533b,1)
  }
}
function porch(belt,f,bay,w){
  const t=bay===1?-1:1
  const u=t*(4.966-w/2)
  const mid=t*(2.522-w/2)
  // Deep portico, square piers, timber soffit, three stone steps.
  f(belt,mid,3.761,2.646,5.044,.349,5.34,stone)
  f(belt,mid,5.307,5.184,5.04,3.165,.369,putty)
  f(belt,u-.028*t,5.28,2.675,.247,3.044,5.03,putty)
  f(belt,mid,6.879,5.19,5.068,.098,.443,sill)
  for(const v of [3.71,3.892])f(belt,mid,v,5.338,5.048,.064,.102,sill,1)
  for(let n=0;n<8;n++)f(belt,mid,3.535,.52+n*.526,5,.11,.123,0x504236,1)
  f(belt,t*(3.462-w/2),3.034,4.712,.357,6.02,.444,0xe3ded0)
  f(belt,t*(3.462-w/2),5.636,5.418,.306,1.708,.176,0xe3ded0)
  f(belt,t*(4.814-w/2),1.878,1.477,.437,3.76,2.87,putty)
  f(belt,t*(4.922-w/2),.416,5.208,2.394,.849,1.673,putty)
  f(belt,t*(4.922-w/2),.879,5.208,2.431,.085,1.695,sill)
  f(belt,t*(4.922-w/2),.945,5.208,2.272,.098,1.501,0x354527)
  // Slender, sloping blades grow from the same member as the planter.
  for(let i=0;i<31;i++){
    const dx=(i%8-3.5)*.262+.079*Math.sin(7*i+t)
    const dz=(Math.floor(i/8)-1.5)*.343+.08*Math.cos(i*3.017)
    const root=t*(4.922-w/2)+dx
    const size=.195+.124*(1+Math.sin(i*1.654+t))
    for(let n=0;n<9;n++){
      const phi=n*2.4+i*1.16, spread=.055+.135*(n/9)
      const vx=spread*Math.cos(phi),vz=spread*Math.sin(phi)
      const len=size*(1.35-.085*n)
      f(belt,root+vx*.5,.97+len*.5,5.21+dz+vz*.5,.039+Math.abs(vx),.048,.051+Math.abs(vz),
        [0x6d8435,0x4c692f,0x849841,0x536c34,0x354d25][(i+n)%5],0,Math.sign(vx)*len)
    }
  }
  for(const y of [3.584,3.457,.489]){
    f(belt,t*(3.462-w/2),y,4.712,.492,.086,.565,y<1?0x84827a:stone)
  }
  for(const y of [1.136,2.542,3.456])f(belt,t*(4.814-w/2),y,2.911,.436,.019,.016,0x968e80)
  f(belt,mid,3.563,5.214,5.042,.058,.121,0x595447,1)
  for(let n=0;n<3;n++){
    f(belt,t*(1.833-w/2),.126+n*.0575,5.633-n*.328,3.666,.257+n*.115,.391,0x878886)
    f(belt,t*(.612-w/2),.263+n*.115,5.635-n*.328,1.224,.024,.331,0xcda056)
  }
  f(belt,t*(1.855-w/2),.214,2.432,3.71,.434,4.807,0x807f74)
  for(let j=0;j<2;j++)f(belt,t*(.532+j*1.827-w/2),3.385,4.116,.33,.083,.328,0xffffff,5)
  if(t<0)f(belt,2.093,1.761,.242,.629,.354,.063,0xc4a059,1)
}
export function studioRoof(b,c,slab,piece){
  const {x,z,dx,dz,i,j,k}=c,top=(k+1)*3.6
  const line=(ox,oy,oz,w,h,d,col,m=1)=>piece(slab,x+ox,top+oy,z+oz,w,h,d,col,m)
  line(0,.022,0,dx,.044,dz,0x767874,0)
  line(-dx*.5+.058,.044,0,.067,.037,dz,0x535b5e)
  line(0,.046,dz*.5-.036,dx,.031,.054,0x616969)
  if(b.section==='west-end'&&i===2&&j===2){
    line(0,.347,0,1.17,.68,1.09,0x643827,6)
    line(0,.693,0,1.267,.112,1.186,0x9e8a71)
    line(0,.818,0,1.07,.17,1.064,0x283134)
    for(const t of [-1,1])for(const u of [-1,1])line(t*.475,.901,u*.466,.068,.372,.066,0x84664a)
    line(0,1.089,0,1.31,.137,1.26,0x5f392a)
  }
  if(b.section==='hall'){
    if(i===0||i===3){
      line(.126,.164,0,.162,.147,dz,0x9a9e99)
      for(const s of [-1,1])line(.126,.091,s*1.179,.522,.138,.147,0x69685d)
    }
    if((j===2||j===1)&&(i===0||i===3)){
      const offset=i===0?1.89:-1.89
      line(offset,.118,0,.18,.148,dz,0x808680)
      for(let k=0;k<3;k++)line(offset,.184,k*1.18-1.05,.21,.105,.131,0xacb4b5)
    }
    if(j===1&&i===1){
      line(.41,.294,-.259,2.337,.542,1.619,0xc1c4b9,0)
      line(.41,.568,-.259,2.48,.091,1.712,0x5e6868)
      line(.41,.631,-.259,2.187,.079,1.448,0x484d4e)
      for(let q=-2;q<=2;q++)line(.41+.418*q,.713,-.259,.064,.107,1.529,0x959996)
    }
  }
}
