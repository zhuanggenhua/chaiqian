"""Align independent real-time takes on observable controls, without clock scaling."""
from pathlib import Path
import cv2, json, datetime, re, sys, os, subprocess as sp
import numpy as np
wd=Path(__file__).resolve().parent
out=wd/'Review'
take=sys.argv[1]
def deployment(path):
    v=cv2.VideoCapture(str(path))
    assert v.isOpened(),path
    fps=v.get(cv2.CAP_PROP_FPS)
    assert int(v.get(3))==1600 and int(v.get(4))==900
    count=0
    for i in range(round(fps*28)):
        ok,img=v.read()
        assert ok,path
        # Confirm the sustained amber action button and its disappearance.
        b,g,r=cv2.split(img[793:841,1265:1518])
        if ((r>191)&(g>114)&(b<157)).mean()>.45:
            count+=1
        elif count>5:
            v.release()
            return i/fps
    raise ValueError(f'{path} deployment transition missing')


# Supplemental UE trial material is separate from the paired normal-combat reel.
def event(route,needle):
    src=wd/'UE'/take
    video=src/(route+'.mkv')
    data=(src/('Refit'+route+'.log')).read_text(encoding='utf8',errors='replace')
    assert 'LogExit: Exiting.' in data and 'pass=0' not in data and 'Canton trial input isolated=1' in data
    cap=cv2.VideoCapture(str(video))
    length=cap.get(7)/cap.get(5)
    cap.release()
    def ticks(tag):
        line=next(l for l in data.splitlines() if tag in l)
        return datetime.datetime.strptime(line.split(']')[0][1:],'%Y.%m.%d-%H.%M.%S:%f').timestamp()
    print(route,length,needle,round(ticks(needle)-ticks('Engine exit requested')+length,2))
    if route in ('Armory','Salvo'):
        return deployment(video)
    return ticks(needle)-ticks('Engine exit requested')+length
starts=[
    ('Armory',event('Armory','Deploy 000000')+.14,'侦察 · 放大瞄准 · 转管炮 · 直射火箭',5.62),
    ('Armory',event('Armory','Deploy 000000')+6.90,'蓄能横扫 · 投掷钻头',3.60),
    ('Salvo',event('Salvo','Deploy 011011')+2.05,'四点标定 · 弹群齐射 · 展开护墙',14.61),
    ('CaveIn',event('CaveIn','CaveIn hit loss=')-5.74,'地下测试 · 支撑破坏与塌方',5.24),
    ('Rim',event('Rim','Heat probe one-foot pass=1')-.40,'地下测试 · 单脚浸入、撤离与再次接触',5.68),
    ('Magma',event('Magma','Heat probe above pass=1')-1.22,'地下测试 · 深井下坠与持续热损伤',4.28)]
exec((wd/'render_compare.py').read_text('utf8'))
sources=[]
graph=[]
total=0
for i,(key,at,title,duration) in enumerate(starts):
    n=round(duration*30)
    sources+=['-ss',str(round(at,3)),'-t',str((n+4)/30),'-threads','2','-i',str(wd/'UE'/take/(key+'.mkv'))]
    graph.append(f'[{i}:v]setpts=PTS-STARTPTS,fps=30,trim=end_frame={n},scale=1600:900:in_color_matrix=bt601:out_color_matrix=bt709,format=yuv420p,setsar=1,pad=1600:974:0:74:0x0A121A,'+
        label(f'{i+1:02}    /    '+title,36,19,32,'0xE3F5FF')+','+label('UE 5.9','w-tw-36',19,32,'0xF8B452')+f',setpts=N/(30*TB)[s{i}]')
    total+=n
graph.append(''.join(f'[s{i}]' for i in range(len(starts)))+f'concat=n={len(starts)}:v=1:a=0[v]')
encode('Systems',sources,';'.join(graph),total)
