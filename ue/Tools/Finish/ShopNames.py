"""Build the 16 signs from an installed OFL Noto Sans SC. No font is shipped."""
from pathlib import Path
import os
import hashlib
from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw, ImageFont

names = ('岭南茶居', '海珠书屋', '榕荫花店', '江南冰室',
         '珠江药房', '云山咖啡', '赤岗眼镜', '东晓面家',
         '岭南鲜果', '江畔便利', '海风饼家', '文记烧腊',
         '新港照相', '绿榕超市', '南粤酒楼', '百味糖水')
atlas = Image.new('RGB', (1024, 1024))
draw = ImageDraw.Draw(atlas)
font = Path(os.environ.get('CANTON_SIGN_FONT','C:/Windows/Fonts/NotoSansSC-VF.ttf'))
with TTFont(font) as source:
    assert source['name'].getDebugName(1)=='Noto Sans SC', font
    assert 'SIL Open Font License' in source['name'].getDebugName(13), font
    assert [a.axisTag for a in source['fvar'].axes]==['wght']
    missing={c for c in ''.join(names) if ord(c) not in source.getBestCmap()}
    assert not missing,missing
assert len(names)==16 and all(len(name)==4 for name in names)
face = ImageFont.truetype(str(font), 99)
face.set_variation_by_axes([720])
for i, name in enumerate(names):
    for j, letter in enumerate(name):
        # Both horizontal shopfronts and vertical blade boards sample 128 px cells.
        x,y=512*(i%2)+128*j,128*(i//2)
        left,top,right,bottom=draw.textbbox((0,0),letter,font=face)
        assert right-left<=116 and bottom-top<=116
        draw.text((x+64-(right+left)//2,y+64-(bottom+top)//2),letter,font=face,fill='white')
atlas.save(Path(__file__).resolve().parents[2]/'SourceArt/Finish/Textures/T_shop_names.png')
print('Signage font',hashlib.sha256(font.read_bytes()).hexdigest())
