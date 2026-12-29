// All dimensions are metres in the office's rest pose. Values are 1-based
// member indices, not materials: adjacent window panes keep their own UVs.
import {trimDust} from './rim.mjs'
export const strikes = [[3.52,14.35,-10.65,1.64],[1.94,14.64,-10.56,1.41],[4.61,13.48,-10.21,1.16]]
const axes=[0,1,2], N=24
const key=(i,j,k)=>i+512*j+262144*k
const min=(b,i)=>b[i]-b[i+3]/2, max=(b,i)=>b[i]+b[i+3]/2
const noise=(x,y,z)=>.082*Math.sin(9*x+5*y-4*z)*Math.cos(8*y+5*z)
  +.063*Math.sin(21*y+13*z-6*x)+.046*Math.sin(32*x+16*y+17*z)+.026*Math.cos(52*y-40*z-20*x)
function block(sz,at,step){
  return {sz,at,step,cells:new Uint16Array(sz[0]*sz[1]*sz[2]),stride:[1,sz[0],sz[0]*sz[1]],near:[],faces:[]}
}
function touches(b,[x,y,z,r]){
  const d=(i,t)=>Math.max(0,Math.abs(b[i]-t)-b[i+3]/2)
  return d(0,x)**2+d(1,y)**2+d(2,z)**2 <= (r+.23)**2
}
function carve(b,[x,y,z,r]){
  const {sz,step,at,cells}=b
  const lo=axes.map(i=>Math.max(0,Math.floor((([x,y,z][i]-r-.23)-at[i])/step[i])))
  const hi=axes.map(i=>Math.min(sz[i],Math.ceil((([x,y,z][i]+r+.23)-at[i])/step[i])))
  let count=0
  for(let k=lo[2];k<hi[2];k++)for(let j=lo[1];j<hi[1];j++){
    const dz=at[2]+(k+.5)*step[2]-z, dy=at[1]+(j+.5)*step[1]-y
    for(let i=lo[0],p=(k*sz[1]+j)*sz[0]+lo[0];i<hi[0];i++,p++){
      if(!cells[p])continue
      const dx=at[0]+(i+.5)*step[0]-x
      const d=dx*dx+dy*dy+dz*dz
      if(d<Math.max(r-.23,0)**2||d<(r+.23)**2&&d<Math.max(0,r+noise(dx,dy,dz))**2){cells[p]=0;count++}
    }
  }
  return count
}
// Sweep exposed boundaries. Merge equal rectangles, never merge across
// different owners. For a sparse grid the six neighbouring pages supply
// the halo; invalidating both sides avoids stale faces on a page seam.
export function meshBlock(b){
  const {sz,at,step,cells,stride,near}=b
  const faces=b.faces=[]
  for(let d=0;d<3;d++){
    const u=(d+1)%3,v=(d+2)%3, w=sz[u],h=sz[v],s=stride[d]
    const mask=new Int32Array(w*h)
    const prev=near[2*d]?.cells,next=near[2*d+1]?.cells
    for(let q=0;q<=sz[d];q++){
      let any=false
      for(let j=0,m=0;j<h;j++)for(let i=0,p=q*s+j*stride[v];i<w;i++,p+=stride[u],m++){
        const a=q?cells[p-s]:prev?.[p+(sz[d]-1)*s]
        const c=q===sz[d]?next?.[p-sz[d]*s]:cells[p]
        const tag=a&&!c&&q?a:c&&!a&&q<sz[d]?-c:0
        // In the detailed variant keep the cut and one ring of its
        // exterior unmerged. Otherwise a displaced vertex could land
        // halfway down the straight edge of a neighbouring rectangle.
        let split=false
        if(tag&&b.relax){
          split=q!==0&&q!==sz[d]
          const t=tag>0?p-s:p
          for(let y=j?-1:0;y<=(j+1<h?1:0)&&!split;y++)
            for(let x=i?-1:0;x<=(i+1<w?1:0);x++)
              if(!cells[t+x*stride[u]+y*stride[v]]){split=true;break}
        }
        mask[m]=split?tag*65536:tag
        if(tag)any=true
      }
      if(!any)continue
      for(let j=0;j<h;j++)for(let i=0;i<w;){
        const p=j*w+i,tag=mask[p]
        if(!tag){i++;continue}
        let W=1,H=1
        const merge=Math.abs(tag)<65536
        while(merge&&i+W<w&&mask[p+W]===tag)W++
        rows:while(merge&&j+H<h){
          const t=p+H*w
          for(let a=0;a<W;a++)if(mask[t+a]!==tag)break rows
          H++
        }
        for(let a=0;a<H;a++)mask.fill(0,p+a*w,p+a*w+W)
        faces.push(merge?tag:tag/65536,d,at[d]+q*step[d],at[u]+i*step[u],at[v]+j*step[v],W*step[u],H*step[v])
        i+=W
      }
    }
  }
  return faces
}
export class Volume {
  constructor(boxes, mode, pitch){
    this.boxes=boxes;this.mode=mode;this.pitch=pitch
    this.blocks=new Map()
    this.removed=new Set()
    this.bytes=0;this.deleted=0
    if(mode==='grid')this.raster()
  }
  raster(){
    const h=this.pitch, blocks=this.blocks
    this.boxes.forEach((b,id)=>{
      const low=axes.map(i=>Math.round(min(b,i)/h))
      const top=axes.map(i=>Math.max(low[i]+1,Math.round(max(b,i)/h)))
      for(let z=low[2];z<top[2];z++)for(let y=low[1];y<top[1];y++){
        const j=Math.floor(y/N),k=Math.floor(z/N),row=((z-k*N)*N+(y-j*N))*N
        for(let x=low[0];x<top[0];){
          const i=Math.floor(x/N),idx=key(i,j,k)
          let m=blocks.get(idx)
          if(!m){
            m=block([N,N,N],[i*N*h,j*N*h,k*N*h],[h,h,h])
            m.idx=idx
            blocks.set(idx,m);this.bytes+=m.cells.byteLength
          }
          const end=Math.min(top[0],(i+1)*N)
          m.cells.fill(id+1,row+x-i*N,row+end-i*N)
          x=end
        }
      }
    })
    for(const m of blocks.values()){
      m.near=[-1,1,-512,512,-262144,262144].map(offset=>blocks.get(m.idx+offset))
      meshBlock(m)
    }
  }
  edit(hit){
    const dirty=new Set()
    if(!hit.every(Number.isFinite)||hit.length!==4||!(hit[3]>0))return {dirty,changed:0}
    let changed=0
    if(this.mode==='grid'){
      const [x,y,z,r]=hit,h=this.pitch*N
      for(let k=Math.floor((z-r-.23)/h);k<=Math.floor((z+r+.23)/h);k++)
      for(let j=Math.floor((y-r-.23)/h);j<=Math.floor((y+r+.23)/h);j++)
      for(let i=Math.floor((x-r-.23)/h);i<=Math.floor((x+r+.23)/h);i++){
        const b=this.blocks.get(key(i,j,k))
        if(!b)continue
        const n=carve(b,hit)
        if(n){dirty.add(b);changed+=n;for(const other of b.near)if(other)dirty.add(other)}
      }
    }else{
      this.boxes.forEach((box,id)=>{
        if(!touches(box,hit))return
        let b=this.blocks.get(id)
        if(!b){
          const sz=axes.map(i=>Math.max(1,Math.ceil(box[i+3]/this.pitch-1e-6)))
          b=block(sz,axes.map(i=>min(box,i)),axes.map(i=>box[i+3]/sz[i]))
          b.owner=id
          b.cells.fill(id+1)
        }
        const n=carve(b,hit)
        if(!n)return
        if(!this.blocks.has(id)){
          this.blocks.set(id,b);this.bytes+=b.cells.byteLength
          this.removed.add(id)
        }
        if(this.mode==='detail'||this.mode==='coarse'){
          b.relax=true
          changed+=trimDust(b,this.pitch===.05?40:5)
        }
        dirty.add(b);changed+=n
      })
    }
    for(const b of dirty)meshBlock(b)
    this.deleted+=changed
    return {changed,dirty}
  }
}
