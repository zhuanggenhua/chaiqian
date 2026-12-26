import json
from pathlib import Path
import cv2
import numpy as np
from PIL import Image,ImageDraw,ImageFont
out=Path('SourceArt/Finish/HUD')
parts=json.loads(Path('Saved/Workshop.json').read_text('utf8'))
mask=np.zeros((1024,1024),np.uint8)
shade=np.zeros_like(mask)
faces=[]
for i,(key,vs,tris) in enumerate(parts):
    xyz=np.array(vs)
    xy=np.round(np.stack((512-xyz[:,0]*39,986-xyz[:,2]*39),1)).astype('int32')
    ts=np.asarray(tris)
    v=xyz[ts]
    ns=np.cross(v[:,1]-v[:,0],v[:,2]-v[:,0])
    ns/=np.maximum(1e-6,np.linalg.norm(ns,axis=1)[:,None])
    values=np.clip(np.abs(ns@np.array([-.22,-.65,.72]))*126+110,0,255).astype('int32')
    faces.extend((float(y),i+1,xy[tri],int(val)) for tri,y,val in zip(ts,v[:,:,1].mean(axis=1),values))
for y,idx,tri,val in sorted(faces,key=lambda t:t[0],reverse=True):
    cv2.fillConvexPoly(mask,tri,idx)
    cv2.fillConvexPoly(shade,tri,val)
for i,(joint,_,_) in enumerate(parts):
    cut=np.uint8(mask==i+1)*255
    edge=cv2.morphologyEx(cut,cv2.MORPH_GRADIENT,np.ones((6,6),np.uint8))
    tex=np.dstack([np.maximum(shade,edge)]*3+[np.maximum(cut,edge//2)])
    Image.fromarray(tex).resize((320,320),Image.Resampling.LANCZOS).save(out/('T_Part_'+joint+'.png'))
sheet=Image.new('RGBA',(1024,512))
p=ImageDraw.Draw(sheet)
font=ImageFont.truetype('C:/Windows/Fonts/bahnschrift.ttf',76)
for i,c in enumerate('0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-/.%+<>:[]'):
    p.text((i%16*64+32,i//16*96+46),c,fill='white',font=font,anchor='mm',stroke_width=1)
sheet.save(out/'T_Instrument.png')
print('HUD',len(parts))
