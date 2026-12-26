"""Read every real-time frame for gross magenta cut artifacts, never alter the take."""
import sys
from pathlib import Path
import cv2
import numpy as np

def scan(path,threshold=.18):
    v=cv2.VideoCapture(str(path))
    assert v.isOpened(),path
    fps=v.get(cv2.CAP_PROP_FPS)
    n=0
    bad=[]
    while True:
        ok,im=v.read()
        if not ok:break
        b,g,r=cv2.split(im[::5,::5])
        # A full screen sky fault is different from narrow coloured steel
        # lights. Sample the entire frame including the horizon.
        ratio=((r>56)&(b>110)&(b>g.astype('float32')*2.35)&(r>g.astype('float32')*1.7)).mean()
        if ratio>threshold:bad.append((n,round(n/fps,3),round(float(ratio),3)))
        n+=1
    v.release()
    assert n>fps*10,(path,n)
    print(path,n,'frames',len(bad),'suspect',bad[:12],flush=True)
    return not bad

if __name__=='__main__':
    assert len(sys.argv)>1
    if not all(scan(Path(file)) for file in sys.argv[1:]):
        raise SystemExit('Review flagged frames in the original capture')
