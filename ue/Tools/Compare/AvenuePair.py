"""Create local side-by-side daylight review reels at native wall time."""
import argparse
import json
from pathlib import Path
import subprocess as sp
import cv2
import numpy as np


def read(path):
    return json.loads(path.read_text('utf8'))


def run(*args):
    sp.run(['ffmpeg','-hide_banner','-loglevel','error','-n','-nostdin',*map(str,args)],check=True)


def movie(folder):
    return folder/'Avenue-Sound.mp4'


def frames(folder):
    video=cv2.VideoCapture(str(movie(folder)))
    try:
        if not video.isOpened() or video.get(cv2.CAP_PROP_FPS)!=30:
            raise ValueError(f'Need a 30 fps capture in {folder}')
        return round(video.get(cv2.CAP_PROP_FRAME_COUNT))
    finally:
        video.release()


def web_flashes(folder):
    take=read(folder/'Take.json')
    if not take['ok'] or not take['record'] or take['errors']:
        raise ValueError(f'Unverified recording {folder}')
    video=cv2.VideoCapture(str(movie(folder)))
    result=[]
    try:
        for t in read(folder/'Film.json')['contact']:
            lo=round(t*30)-6
            video.set(cv2.CAP_PROP_POS_FRAMES,lo)
            levels=[]
            for _ in range(30):
                ok,frame=video.read()
                if not ok:break
                b,g,r=frame[220:680:4,465:1135:4].astype(np.int32).transpose(2,0,1)
                levels.append(int(np.sum((r>205)&(r-g>22)&(g>75)&(b<184))))
            threshold=max(300,.14*max(levels))
            candidates=[i for i in range(1,len(levels)-1)
                        if levels[i-1]<threshold<=min(levels[i],levels[i+1])]
            if not candidates:raise ValueError(f'No flash in {folder} near {t:.2f}s')
            result.append(lo+candidates[0])
    finally:
        video.release()
    return result


def compare(dest,name,ue,web,lengths):
    refs=[[e['frame'] for e in read(ue/'Avenue-Sync.json')['anchors']],web_flashes(web)]
    lasts=[frames(ue),frames(web)]
    if any(len(m)!=len(lengths) for m in refs):raise ValueError('Impact count mismatch')
    cuts=[]
    graph=[]
    at=0
    for i,(lead,tail) in enumerate(lengths):
        tail=min(tail,*(lasts[k]-m[i]-1 for k,m in enumerate(refs)))
        if tail<30:raise ValueError('Missing aftermath')
        cuts.append(dict(start=at,impact=at+lead,ue=refs[0][i],web=refs[1][i],duration=lead+tail))
        at+=lead+tail
        for side,m in enumerate(refs):
            start=m[i]-lead
            if start<0:raise ValueError('Missing approach')
            graph.append(f'[{side}:v]trim=start_frame={start}:end_frame={m[i]+tail},'
                         f'setpts=PTS-STARTPTS,scale=960:540,setsar=1[v{i}{side}]')
        graph.append(f'[v{i}0][v{i}1]hstack=shortest=1[p{i}]')
    labels=''.join(f'[p{i}]' for i in range(len(cuts)))
    graph.append(labels+f'concat=n={len(cuts)}:v=1:a=0,'
                 "drawtext=text='UE 5.9':fontfile='C\\:/Windows/Fonts/arialbd.ttf':x=18:y=16:fontsize=20:fontcolor=white:box=1:boxcolor=black@0.65:boxborderw=6,"
                 "drawtext=text='Three.js':fontfile='C\\:/Windows/Fonts/arialbd.ttf':x=978:y=16:fontsize=20:fontcolor=white:box=1:boxcolor=black@0.65:boxborderw=6[out]")
    target=dest/(name+'.mp4')
    run('-i',movie(ue),'-i',movie(web),'-filter_complex_threads',3,'-filter_complex',';'.join(graph),
        '-map','[out]','-an','-c:v','libx264','-threads',4,'-preset','veryfast','-crf',16,
        '-pix_fmt','yuv420p','-movflags','+faststart',target)
    for suffix,offset in [('Street',-38),('Burst',12),('Fall',85)]:
        run('-ss',(cuts[0]['impact']+offset)/30,'-i',target,'-vf','scale=1440:-2',
            '-frames:v',1,'-q:v',2,'-update',1,dest/(name+suffix+'.jpg'))
    return dict(ue=ue.name,web=web.name,frames=at,cuts=cuts)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('dest',type=Path)
    parser.add_argument('ue',nargs=3,metavar='UE')
    parser.add_argument('web',nargs=3,metavar='Web')
    args=parser.parse_args()
    out=args.dest.resolve()
    out.mkdir(exist_ok=False)
    paths=[(out.parent/u,out.parent/w) for u,w in zip(args.ue,args.web)]
    data={}
    for (name,lengths),(ue,web) in zip([
            ('Avenue',[(147,205),(83,161),(78,130)]),
            ('Paving',[(100,46),(24,139),(74,128)]),
            ('TowerBlock',[(90,510)])],paths):
        data[name]=compare(out,name,ue,web,lengths)
    data['ueTiming']=read(paths[0][0]/'Cost.json')['windows']
    data['webTiming']=read(paths[0][1]/'Take.json')['perf']
    pacing_file=paths[0][0]/'Pacing.json'
    if pacing_file.exists():
        pacing=read(pacing_file)
        if not pacing['web_recording'] or any(Path(pacing[tag]).parent.name!=folder.name
            for tag,folder in zip(('ue','web'),paths[0])):
            raise ValueError('Frame pacing report does not match the paired recordings')
        for i,key in enumerate(('arcade','east','road')):
            for engine,reference in [('ue',data['ueTiming'][key]),('web',data['webTiming'][f'shot{i}'])]:
                if pacing[key][engine]['frames']!=reference['frames']:
                    raise ValueError(f'Stale pacing for {engine} {key}')
        data['pacing']={k:pacing[k] for k in ('arcade','east','road')}
    payload=json.dumps(data,indent=2)
    (out/'Timing.json').write_text(payload,encoding='utf8')
    html=Path(__file__).with_name('AvenuePair.html').read_text('utf8')
    (out/'Review.html').write_text(html.replace('/* comparison data */',payload),encoding='utf8')


if __name__=='__main__':
    main()
