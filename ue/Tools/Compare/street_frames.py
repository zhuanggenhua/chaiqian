"""Extract lossless evidence from the three final street reels at matched frames."""
import json,cv2
from pathlib import Path
root=Path(__file__).resolve().parent
review=root/'Review'
cuts=json.loads((root/'cuts.json').read_text('utf8'))
assert len(cuts)==16 and not any('塔' in item[0] for item in cuts)
samples={
    '驾驶舱': [('Helm',.92)], '光束点射':[('Pulse',.53)],'蓄能横扫':[('Beam',1.88)],
    '战锤近击':[('Hammer',1.12)],'肩炮命中':[('Gun',1.25)],
    '地下掘进':[('Bore',1.65)],'破土顶击':[('Exit',1.85)],
    '街道横移':[('Drive',1.38)],
    '南侧双层服务楼':[('SouthBefore',1.78),('SouthBlast',2.24),('SouthAfter',4.72)],
    '西侧单层服务楼':[('WestBefore',1.84),('WestBlast',2.24),('WestAfter',4.70)],
    '西车道斑马线':[('RoadBlast',2.25),('Crater',5.24)]}
for stream in ('Compare','UE','Three'):
    source=cv2.VideoCapture(str(review/(stream+'.mp4')))
    assert source.isOpened()
    offset=0
    for title,*_,length in cuts:
        for key,seconds in samples.get(title,[]):
            index=round(seconds*30)
            assert index<length
            source.set(cv2.CAP_PROP_POS_FRAMES,offset+index)
            ok,frame=source.read()
            assert ok and frame.std()>10
            assert cv2.imwrite(str(review/(stream+key+'.png')),frame)
        offset+=length
    assert offset==int(source.get(cv2.CAP_PROP_FRAME_COUNT))
    source.release()
    print(stream,offset,'frames')
