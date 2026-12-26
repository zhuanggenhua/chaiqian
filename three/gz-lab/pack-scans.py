from PIL import Image,ImageOps,ImageEnhance
from pathlib import Path
from sys import argv
base=Path(argv[1]) if len(argv)>1 else Path(__file__).parent
target=Path.cwd()/'src'/'surfaces'
target.mkdir(exist_ok=True)
def load(asset,l='Diffuse',s=1024):
 im=Image.open(base/(asset+'-'+l+'.jpg')).convert('RGB')
 return im.resize((s,s),Image.Resampling.LANCZOS)
def channel(asset,layer='Diffuse',s=1024):
 return ImageOps.autocontrast(load(asset,layer,s).convert('L'),cutoff=.8)
def save(im,name,q=86):
 dest=target/(name+'.webp')
 im.save(dest,quality=q,method=5)
 print(name,dest.stat().st_size)
save(Image.merge('RGB',(channel('grey_plaster_02'),channel('plastered_wall_03'),channel('worn_plaster_wall'))),'mineral',89)
save(Image.merge('RGB',(channel('asphalt_02'),channel('cracked_concrete_02'),channel('road_damaged_clean','Rough'))),'paving',86)
rock=ImageEnhance.Color(load('rock_face_03')).enhance(.39)
rock=ImageEnhance.Brightness(rock).enhance(1.21)
save(rock,'strata',89)
save(load('rock_face_03','nor_gl',768),'strata-normal',89)
