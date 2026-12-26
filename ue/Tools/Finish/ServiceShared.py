"""Export the service shader's common arithmetic to Three.js and check existing CC0 encodings."""
import argparse
import hashlib
from pathlib import Path
import re
from PIL import Image

root=Path(__file__).resolve().parents[2]
cli=argparse.ArgumentParser(description=__doc__)
cli.add_argument('--web',type=Path,default=root.parent/'three/src')
cli.add_argument('--verify',action='store_true')
args=cli.parse_args()
src=root/'SourceArt/Finish'
program=(src/'Shaders/Service.ush').read_text('utf8')
assert program.count('return RESULT;')==1
gl=program.replace('return RESULT;','').rstrip()
for old,new in [('float2','vec2'),('float3','vec3'),('frac(','fract('),('lerp(','mix('),
                ('vec3 lit=0;','vec3 lit=vec3(0.);'),
                ('max(.0001,abs(ray))','max(vec2(.0001),abs(ray))'),
                ('Texture2DSample(Scan,ScanSampler,','texture2D(Scan,'),
                ('Texture2DSample(Alloy,AlloySampler,','texture2D(Alloy,')]:
    gl=gl.replace(old,new)
assert not re.search(r'\b(float[234]|Texture2DSample|lerp|frac|RESULT)\b',gl)
target=args.web/'service-surface.glsl'
text='// Generated from UE SourceArt/Finish/Shaders/Service.ush by Tools/Finish/ServiceShared.py\n'+gl+'\n'
if args.verify:
    assert target.read_text('utf8')==text,'Re-export service-surface.glsl'
else:
    target.write_text(text,'utf8',newline='\n')
# WebP and PNG are different encodings of the same channel packs. Check
# spatial registration per channel without modifying the source images.
for key in ('mineral','paving','steel_wear','strata','strata_normal'):
    png=src/'Textures'/('T_'+key+'.png')
    web=args.web/('steel-wear.webp' if key=='steel_wear' else 'surfaces/'+key.replace('_','-')+'.webp')
    with Image.open(png) as a, Image.open(web) as b:
        assert a.size==b.size and a.mode==b.mode=='RGB',(a,b)
        points=[(x,y) for x in range(5,a.width,11) for y in range(3,a.height,11)]
        residual=[sum(abs(a.getpixel(p)[i]-b.getpixel(p)[i]) for p in points)/len(points) for i in range(3)]
        assert max(residual)<16,(key,residual)
        print(key,a.size,'WebP/PNG mean channel delta',*[round(x,2) for x in residual])
print('SERVICE SOURCE',hashlib.sha256(program.encode()).hexdigest())
