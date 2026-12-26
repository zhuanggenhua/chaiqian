"""Export labelled comparison frames as-is, at chapter-relative times."""
import json
import subprocess as sp
from pathlib import Path

wd=Path(__file__).resolve().parent
shots=json.loads((wd/'cuts.json').read_text('utf8'))
out=wd/'Review'
indices={
 '驾驶舱':('Cockpit',.77),
 '跟随视角':('Chase',.44),
 '光束点射':('Pulse',.55),
 '蓄能横扫':('Sweep',1.62),
 '广州塔全景':('Skyline',1.05),
 '南侧服务楼':('Service',2.55),
 '广州塔主柱':('TowerImpact',2.47),
 '广州塔西柱':('TowerWest',2.50),
 '塔身失稳':('Collapse',8.70)
}
before=0
rows=[]
for title,web,wt,engine,ut,n in shots:
    if title in indices:
        name,s=indices[title]
        i=before+round(s*30)
        assert before<=i<before+n
        sp.run(['ffmpeg','-hide_banner','-loglevel','error','-ss',str(i/30),'-i',str(out/'Compare.mp4'),'-frames:v','1','-n',str(out/(name+'.png'))],check=True)
        rows.append(dict(title=title,filename=name+'.png',frame=i,time=i/30,web=web,web_time=wt+round(s*30)/30,ue=engine,ue_time=ut+round(s*30)/30))
    before+=n
# The seven-chapter site cut omits deployment, cockpit and beam combat.
expected=set(indices)
if {s[1] for s in shots}=={'pearl'}:expected-={'驾驶舱','跟随视角','光束点射','蓄能横扫'}
assert len(rows)==len(expected) and {r['title'] for r in rows}==expected, (rows,expected)
(out/'frames.json').write_text(json.dumps(rows,ensure_ascii=False,indent=2),encoding='utf8')
print('Frame index',[(r['title'],round(r['time'],2)) for r in rows])
