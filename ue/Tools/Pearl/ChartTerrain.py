"""Bake the survey once for both HUDs. No movable buildings, reticle or tunnel in the base."""
import argparse, json, hashlib, shutil
from pathlib import Path
import numpy as np
from PIL import Image,ImageFilter

root=Path(__file__).resolve().parents[2]
parser=argparse.ArgumentParser()
parser.add_argument('--web',type=Path,default=root.parent/"three")
parser.add_argument('--verify',action='store_true')
args=parser.parse_args()
lab=args.web/'gz-lab'
bounds=json.loads((args.web/'src/canton-arena.json').read_text('utf8'))
assert bounds==json.loads((root/'SourceArt/Pearl/canton-arena.json').read_text('utf8'))
assert (bounds['east']-bounds['west'],bounds['south']-bounds['north'])==(512,512)
src=root/'SourceArt/Canton/T_Apron.png'
assert src.read_bytes()==(lab/'apron-map.png').read_bytes(), 'The two plaza UV sources disagree'
rgba=np.asarray(Image.open(src).convert('RGBA').resize((1024,1024),Image.Resampling.BOX),dtype=np.float32)
r,g,b,alpha=rgba.transpose(2,0,1)
light=(r+g+b)/3
rgb=np.empty_like(rgba[:,:,:3])
def paint(mask,base,mid):
    rgb[mask]=np.array(list(bytes.fromhex(base))) + (light[mask,None]-mid)*.56
paint(light>=0,'384c4e',114)
paint((light>125)&(g>=b),'526a75',173)
paint((g>r+7)&(g>b+10),'265448',70)
paint((b>g+2)&(b>r),'192f3d',74)
paint((b>g+8)&(g>r+16),'155d78',79)
paint(alpha<120,'091c29',0)
# Match the original uncut grade in ACantonPlaza::Grade. Dynamic excavations
# are dealt with in the renderer at the current slice altitude.
y,x=np.mgrid[:1024,:1024].astype(np.float32)/2+.25
x+=bounds['west']; y+=bounds['north']
def sat(t):return np.clip(t,0,1)
z=-2.416*sat((-74-x)/18)-2.462*sat((x-94)/14)
west=-96+4*sat((y-192)/28)
skirt=sat(np.maximum.reduce([(west-x)/(west+112),(x-108)/15,(-y-104)/15]))
grade=(z+(-3.14-z)*sat((-y-80)/24))*(1-skirt)-5.10*skirt
dy,dx=np.gradient(grade)
rgb+=(95*(dx+dy)+grade*1.1)[:,:,None]
for level in (-1,-2,-3,-4,-5):
    rgb+=(9*sat(1-np.abs(grade-level)/.15))[:,:,None]
out=Image.fromarray(np.clip(rgb,4,225).astype('uint8')).filter(ImageFilter.GaussianBlur(.55))
a=root/'SourceArt/Finish/HUD/T_Terrain.png'
b=lab/'tactical-terrain.png'
if args.verify:
    assert a.read_bytes()==b.read_bytes() and Image.open(a).convert('RGB').tobytes()==out.tobytes(), 'Stale chart: run Tools/Pearl/ChartTerrain.py'
else:
    out.save(a)
    shutil.copyfile(a,b)
print('Survey terrain 512 m',hashlib.sha256(a.read_bytes()).hexdigest())

# UE draws the same static vectors into one texture at export time. Only
# contact, structural damage, pings and the current tunnel slice are live.
from PIL import ImageDraw
survey=out.copy()
ink=ImageDraw.Draw(survey,'RGBA')
def uv(x,y):
    return round(2*(x-bounds['west'])), round(2*(y-bounds['north']))
site=json.loads((lab/'waterfront.json').read_text('utf8'))
trees=0
for x,y,r,*_ in site['trees']:
    if bounds['west']<=x<=bounds['east'] and bounds['north']<=y<=bounds['south']:
        i,j=uv(x,y)
        radius=max(1,round(r*3.4))
        ink.ellipse((i-radius-1,j-radius-1,i+radius+1,j+radius+1),fill='#163835',outline='#5cb0968c',width=3)
        trees+=1
shapes=json.loads((lab/'pearl-map.json').read_text('utf-8-sig'))
for shape in shapes:
    ink.polygon([uv(x+16,z+57) for x,z in shape['points']],fill=shape['color'])
assert trees and shapes and survey.tobytes()!=out.tobytes()
panel=a.with_name('T_Survey.png')
if args.verify:
    assert Image.open(panel).convert('RGB').tobytes()==survey.tobytes(), 'Re-bake UE static layers'
else:
    survey.save(panel)
print('Static UE overlays',trees,'trees',len(shapes),'polygons')
