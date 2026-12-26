from pathlib import Path
from PIL import Image, ImageOps
base=Path(__file__).parent
def read(asset):
 return Image.open(base/(asset+'.jpg')).convert('L')
# Pack two CC0 scans as independent scalar masks. The original RGB values
# are never used as the paint colour.
steel=ImageOps.autocontrast(read('blue_metal_plate-Diffuse'),cutoff=(1,.5))
scuff=ImageOps.autocontrast(read('blue_metal_plate-Rough'),cutoff=(1,.75))
oxide=ImageOps.autocontrast(read('rusty_metal_sheet-Rough'),cutoff=(1,.25))
for c in (steel,scuff,oxide):
 h=c.histogram()
 print([next(i for i in range(256) if sum(h[:i+1])>=c.width*c.height*t) for t in [.05,.15,.35,.5,.65,.85,.95]])
out=Path.cwd()/'src'/'steel-wear.webp'
Image.merge('RGB',(steel,scuff,oxide)).save(out,quality=93,method=6)
print(out,out.stat().st_size)
