"""Generate seamless ridged bark and a 4x4 atlas of individual botanical sprays.
These are original parametric game textures. No photographs or external art.
Rows are F. microcarpa, F. altissima, Bauhinia and flowering Bauhinia.
"""
from pathlib import Path
import math, random
import numpy as np
import cv2

dest=Path(__file__).resolve().parents[2]/'SourceArt/Pearl/StreetTrees'
dest.mkdir(parents=True,exist_ok=True)
rng=np.random.default_rng(22764)
cv2.setNumThreads(2)

def save(name,arr):
    p=dest/('T_GZTree_'+name+'.png')
    ok,png=cv2.imencode('.png',np.clip(arr,0,255).astype('uint8')[:,:,[2,1,0,3] if arr.shape[2]==4 else [2,1,0]])
    assert ok
    p.write_bytes(png.tobytes())

def bark(n=1024):
    y,x=np.mgrid[0:n,0:n].astype('float32')
    def noise(w,h,warp=0):
        return cv2.remap(rng.normal(size=(h,w)).astype('float32'),(x+warp)*(w/n),y*(h/n),
                         cv2.INTER_CUBIC,borderMode=cv2.BORDER_WRAP)
    warp=15*noise(9,4)+4*noise(36,15)+1.7*noise(76,60)
    streak=noise(47,7,warp)
    fissure=np.maximum(0,1-np.abs(noise(82,15,warp))*7)**2
    fine=noise(196,39,warp)
    cracks=np.maximum(0,-fine-.8)**1.4
    knot=noise(18,15,warp*.2)
    speck=noise(350,238)+.34*noise(743,630)
    bloom=np.clip((noise(32,32)+.22*speck+.28*fine-1.2)*1.9,0,1)
    moss=np.clip((noise(11,9)+.42*noise(56,40)+.17*speck-.97)*2.3,0,1)
    raised=2.2*streak+.64*fine-2.3*fissure-.73*cracks+.19*speck+.55*bloom
    tone=8.4*raised+8.5*knot+6*speck-13*cracks
    c=tone[:,:,None]+np.array([114,101,83])
    c+=bloom[:,:,None]*[45,54,52]+moss[:,:,None]*[-29,-8,-39]
    def grad(axis):return (np.roll(raised,1,axis)-np.roll(raised,-1,axis))*.285
    v=np.stack([grad(1),grad(0),np.ones_like(x)],2)
    save('Bark',c)
    save('Bark_N',127.5+127.5*v/np.linalg.norm(v,axis=2)[:,:,None])

def sprig(row,col,n=512):
    s=random.Random(51+row*16+col)
    r=s.uniform
    rgb=np.zeros((n,n,4),np.uint8)
    norm=np.zeros((n,n,3),np.uint8)
    norm[:]=[128,128,255]
    def v(angle):return np.array([math.sin(angle),-math.cos(angle)])
    def at(a):return tuple(np.rint(a*n).astype(int))
    def hue(a):
        return tuple(np.clip(a,1,255).astype(int).tolist())+(255,)
    def twig(a,b,width):
        cv2.line(rgb,at(a),at(b),(95,83,50,255),width,cv2.LINE_AA)
        cv2.line(norm,at(a),at(b),(128,128,255),width)
    def leaf(start,angle,length,bright,petal=False):
        end=start+v(angle)*length
        perp=v(angle+math.pi*.5)
        width=length*(.28 if petal else (.23,.29,.44,.44)[row])*r(.67,1.22)
        bend=r(-.35,.35)*width
        if petal:base=np.array(s.choice([(216,82,135),(250,151,179),(192,68,110)]))
        else:
            base=np.array(s.choice([(61,108,45),(69,118,47),(57,98,54),(97,137,51),(96,141,72)]))
            if row==1:base=base+[1,3,5]
            if bright and s.random()<.17:base=base+[42,22,1]
        base=base*r(.72,1.23)*(.86 if not bright else 1.)
        spine=[start,end]
        def edge(k,t):
            f=math.sin(t*math.pi)**.76
            if petal:f*=.15+1.45*t
            elif row<2:f*=.68+.56*t
            else:f=math.sin(t**1.35*math.pi)**.45*(.78+.33*t)
            tip=0 if row<2 or petal else .18*math.sin(t*math.pi/2)**14
            return start+v(angle)*length*(t-tip)+perp*(bend*math.sin(t*math.pi)+k*width*f)
        if row>=2 and not petal:spine[1]=edge(0,1)
        lean=r(-.26,.26)
        for k in (-1,1):
            pts=np.array([at(edge(k,t/9)) for t in range(10)],np.int32)
            cv2.fillPoly(rgb,[pts],hue(base*(1+.105*k)))
            local=perp*(k*.42+lean)+v(angle)*.16
            cv2.fillPoly(norm,[pts],(int(128+local[0]*127),int(128+local[1]*127),235))
        cv2.line(rgb,at(start),at(spine[1]),hue(base*1.22),1,cv2.LINE_AA)
        if width>.029:
            for t in (.24,.42,.6):
                for k in (-1,1):
                    cv2.line(rgb,at(start+v(angle)*length*t),at(edge(k*.8,t+.24)),hue(base*1.09),1,cv2.LINE_AA)
    leaves=[]
    flowers=[]
    root=np.array([.5,.97])
    spine=[root]
    drift=r(-.1,.1)
    for j in range(1,10):
        stem=np.array([.5+drift*j/9+.035*math.sin(j*.61),.97-j*.080])
        twig(spine[-1],stem,round(6-j*.44))
        spine.append(stem)
        sides=[-1,1] if j in (2,5,7) else [(-1)**j]
        for sign in sides:
            a=sign*r(.71,1.4)
            length=min(.38-.018*j, (.33-sign*(stem[0]-.5))/math.sin(abs(a)))
            tip=stem
            for m in range(4):
                other=tip+v(a)*(length*.25)
                if other[1]<.16:break
                twig(tip,other,3 if m<2 else 2)
                tip=other
                for k in [-1,1]:
                    direction=a+k*r(.43,1.42)
                    amount=r(.056,.105)*[1.,1.30,1.15,1.15][row]
                    leaves.append((tip,direction,amount,j>4))
                a+=r(-.22,.35)
            leaves.append((tip,a,r(.085,.13),True))
            if row==3 and (j+col)%3==0:flowers.append(tip)
    for i in range(6):
        leaves.append((spine[-1],r(-1.9,1.9),r(.07,.125),True))
    for a in leaves:leaf(*a)
    for tip in flowers:
        for _ in range(3):
            at_flower=tip+v(r(-3.14,3.14))*r(.01,.046)
            for k in range(5):
                leaf(at_flower,k*1.257+r(-.15,.15),r(.024,.046),True,True)
    # Leaves never sample the neighbouring species when mips shrink.
    rgb[:8,:,3]=rgb[-8:,:,3]=rgb[:,:8,3]=rgb[:,-8:,3]=0
    mask=rgb[:,:,3]>116
    # Nearest edge colour into transparent texels prevents dark mip fringes.
    _,ids=cv2.distanceTransformWithLabels((~mask).astype('uint8'),cv2.DIST_L2,5,labelType=cv2.DIST_LABEL_PIXEL)
    rgb[:,:,:3]=rgb[mask,:3][ids-1]
    norm[:]=norm[mask][ids-1]
    print(row,col,'coverage',round(float(mask.mean()),3))
    return rgb,norm

if __name__=='__main__':
    bark()
    tiles=[[sprig(row,col) for col in range(4)] for row in range(4)]
    for channel,name in enumerate(['Leaf','Leaf_N']):
        image=np.vstack([np.hstack([v[channel] for v in strip]) for strip in tiles])
        save(name,image)
