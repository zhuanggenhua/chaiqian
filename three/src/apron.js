// The drawing locates the wings. The court's worn concrete, cars and yellow
// paint are visible in the front survey, but are not surveyed coordinates.
// Emit the same planes for the editable study and the drillable ground mesh.
export function forecourt(emit){
  const concrete=0x989991
  const joint=0x56534c
  const drain=0x393f3d
  const mark=0xc9ae69
  emit('yard',0,.125,.08,92.52,24.071,concrete)
  emit('yard',0,.125,15.956,36.52,7.68,0x85847f)
  emit('yard',0,.082,19.976,36.52,.36,0x9b9c93)
  for(const s of [-1,1]){
    emit('trim',12.35*s,.134,19.46,11.78,.181,0xc5c1b1)
    for(let i=0;i<8;i++){
      emit('trim',(6.87+1.48*i)*s,.138,19.46,.66,.19,0x4f534f)
    }
    emit('trim',s*4.976,.132,15.707,1.936,.24,drain)
    for(let j=0;j<26;j++){
      emit('trim',s*(4.078+.072*j),.138,15.707,.033,.238,0x777976)
    }
    for(let k=0;k<5;k++){
      emit('trim',s*(2.46+k*3.86),.133,15.958,.018,7.668,joint)
    }
    for(let i=0;i<2;i++){
      emit('trim',s*11.02,.131,12.556+i*4.218,14.45,.016,joint)
    }
  }
  for(let i=0;i<5;i++){
    const x=-7.32-i*2.336
    for(let j=0;j<9;j++){
      if((7*i+3*j)%17===6)continue
      emit('trim',x,.141,8.347+j*.555,.071,.511+.041*Math.sin(j*5.73),j%4===2?0xa59261:mark)
    }
    if(i<4)emit('trim',x-1.17,.142,13.022,2.397,.068,mark)
  }
}
