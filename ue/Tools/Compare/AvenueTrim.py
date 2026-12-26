"""Run from the review folder containing UE/<take>/{Avenue,Undercut}.mkv."""
from pathlib import Path
import cv2,sys,re,datetime,subprocess as sp,json
def point(s):
    return datetime.datetime.strptime(s[1:].split(']')[0],'%Y.%m.%d-%H.%M.%S:%f')
def deployment(path):
    v=cv2.VideoCapture(str(path))
    fps=v.get(cv2.CAP_PROP_FPS)
    assert fps==30 and int(v.get(3))==1600 and int(v.get(4))==900
    count=0
    for i in range(round(fps*26)):
        ok,img=v.read()
        assert ok
        b,g,r=cv2.split(img[793:841,1265:1518])
        if ((r>191)&(g>114)&(b<157)).mean()>.45:
            count+=1
        elif count>5:
            v.release()
            return i/fps
    raise ValueError(f'{path} deployment transition missing')
root=Path.cwd()
take=root/'UE'/sys.argv[1]
out=root/sys.argv[1]
out.mkdir(exist_ok=True)
for route in sys.argv[2:]:
    if route=="--info":continue
    path=take/(route+'.mkv')
    s=deployment(path)
    lines=(take/('Refit'+route+'.log')).read_text('utf8',errors='replace').splitlines()
    start=point(next(l for l in lines if 'Deploy 000000' in l))
    times={key:[round(s+(point(l)-start).total_seconds(),3) for l in lines if key in l] for key in ['Direct contact','CaveIn release','Street break id=','Avenue result']}
    print(route,round(s,2),times,flush=True)
    events={'deploy':s,'times':times}
    begin=s-0.28
    end=next(point(l) for l in lines if ('Engine exit requested' in l))
    duration=(end-start).total_seconds()+.14
    if '--info' not in sys.argv:
        sp.run(['ffmpeg','-nostdin','-loglevel','error','-n','-ss',str(begin),'-i',str(path),'-t',str(duration),'-vf','scale=1600:900:in_color_matrix=bt601:out_color_matrix=bt709','-an','-c:v','libx264','-crf','16','-preset','veryfast','-threads','4','-pix_fmt','yuv420p','-colorspace','bt709','-movflags','+faststart',str(out/(route+'.mp4'))],check=True)
    events.update(begin=begin,duration=duration)
    (out/(route+'.json')).write_text(json.dumps(events,indent=2),encoding='utf-8')

