"""Measure the survey and four chart bounds in a directly captured 1600x900 gameplay frame."""
import argparse, json
from pathlib import Path

import cv2
import numpy as np

root=Path(__file__).resolve().parents[2]
reference=cv2.imread(str(root/'SourceArt/Finish/HUD/T_Terrain.png'))
assert reference.shape==(1024,1024,3)

def check(path,view):
    image=cv2.imread(str(path))
    assert image is not None and image.shape==(900,1600,3),path
    # Locate each edge independently. Old circular sweeps and non-square
    # stretched HUDs cannot pass a check for the full four straight edges.
    size={'cab':179,'chase':161,'tunnel':197,'tunnel_cab':197}[view]
    x,y=800,900-(18 if view in ('chase','tunnel') else 5)-(size+10)/2.
    half=size*256/544
    b,g,r=cv2.split(image.astype('float32'))
    # Cyan #82c9cd is translucent. Compare both colour and line strength,
    # allowing capture filtering over the north bank and the pavement.
    rim=(g>92)&(b>94)&(g-r>18)&(b-r>19)&(np.abs(g-b)<25)
    copper=(r>116)&(r>g*1.21)&(g>b*1.16)
    def line(mask,expected,center):
        start=round(expected)-3
        band=mask[start:start+7,round(center-half+6):round(center+half-6)]
        cov=band.mean(axis=1)
        assert cov.max()>.49,(path,'boundary',round(expected),cov.max())
        return int(start+np.argmax(cov))
    x0,x1=[line(rim.T,x+i*half,y) for i in (-1,1)]
    y0,y1=[line(rim,y+i*half,x) for i in (-1,1)]
    assert abs((x1-x0)-(y1-y0))<=3 and abs(x0+x1-2*x)<6 and abs(y0+y1-2*y)<7,(path,x0,y0,x1,y1)
    assert abs(x1-x0-2*half)<4 and abs(y1-y0-2*half)<4,(path,'scale',x0,y0,x1,y1)
    # Old hazard hatching lay in the four narrow strips outside the survey.
    # Do not count orange structure, ammunition or crater marks inside it.
    strips=[copper[y0+6:y1-6,x0-4:x0],copper[y0+6:y1-6,x1+1:x1+5],
            copper[y0-4:y0,x0+6:x1-6],copper[y1+1:y1+5,x0+6:x1-6]]
    danger=max(float(s.mean()) for s in strips)
    assert danger<.09,(path,'edge hazard stripes',danger)
    # Check the north-up surface against the actual paving. Omit centre
    # (pilot, tower, FOV, dug tunnel and windows), border and legend.
    def luma(pic):
        return cv2.GaussianBlur(cv2.resize(cv2.cvtColor(pic,cv2.COLOR_BGR2GRAY),(128,128),interpolation=cv2.INTER_AREA),(5,5),1.3)
    observed=luma(image[y0:y1+1,x0:x1+1])
    truth=luma(reference)
    v,u=np.mgrid[:128,:128]
    mask=(v>13)&(v<108)&(u>5)&(u<123)&((u<46)|(u>84))
    corr=lambda expected: float(np.corrcoef(observed[mask],expected[mask])[0,1])
    score=corr(truth)
    upside_down=corr(truth[::-1])
    assert score>.35 and score>upside_down+.09,(path,'survey correlation',score,upside_down)
    return {'frame':str(path),'view':view,'bounds':[x0,y0,x1,y1],'survey':round(score,3),
            'reversed':round(upside_down,3),'hazard_fraction':round(danger,4)}

if __name__=='__main__':
    cli=argparse.ArgumentParser(description=__doc__)
    for tag in ('cab','chase','tunnel','tunnel_cab'):cli.add_argument('--'+tag,type=Path)
    args=cli.parse_args()
    snapshots=[check(p,k) for k,p in vars(args).items() if p]
    assert snapshots
    print(json.dumps(snapshots,ensure_ascii=False,indent=2))
