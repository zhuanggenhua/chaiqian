"""Build the street extension from five original Sound reels. Run in ordinary Python."""
import argparse
from io import BytesIO
import json
from pathlib import Path
import hashlib
import numpy as np
from scipy import signal
import soundfile as sf

ROOT = Path(__file__).resolve().parents[2] / 'SourceArt/Finish/Resonance'
SR = 48000
# id, name, source reel, edit window, playback ratio, RMS target, additional layer
EDITS = [
 ('stress', '承重梁低鸣', 'stress', .17, 2.17, .90, -22, ('pavement', 5.68, 6.76, .70, .13, .30)),
 ('stressB', '钢筋受拉', 'stress', 2.90, 4.98, .94, -22, ('pavement', 8.5, 9.8, .76, .19, .35)),
 ('shear', '柱头剪断', 'stress', 5.62, 7.36, .76, -21, ('slab', .215, 1.56, .84, .68, .17)),
 ('shearB', '钢筋扯裂', 'stress', 8.51, 9.24, .77, -21, ('pavement', 2.91, 4.42, .84, .84, .07)),
 ('slab', '楼板撞地', 'slab', .21, 2.08, .86, -21, ('pavement', 5.68, 6.97, .87, .18, .24)),
 ('slabB', '砖墙散架', 'slab', 2.86, 4.71, .89, -21, None),
 ('slabC', '墙体翻落', 'slab', 5.73, 7.98, .92, -21, None),
 ('slabD', '楼层叠压', 'slab', 8.43, 10.21, .85, -21, None),
 ('paving', '路板掀裂', 'pavement', .25, 2.35, .84, -21, ('pavement', 5.67, 7.12, .81, .38, .30)),
 ('pavingB', '路基崩穿', 'pavement', 2.90, 4.86, .80, -21, ('pavement', 8.52, 9.64, .86, .34, .35)),
 ('gravel', '石屑滚落', 'pavement', 5.67, 7.2, .92, -24, None),
 ('gravelB', '碎砖散落', 'pavement', 8.51, 9.84, .93, -24, None),
 ('scrap', '轻质窗框撞地', 'chips', .16, 1.45, .89, -23, None),
 ('scrapB', '钢件翻滚', 'chips', 2.82, 3.92, .82, -23, None),
 ('pane', '玻璃破散', 'chips', 5.61, 7.52, .98, -25, None),
 ('paneB', '玻璃雨落', 'chips', 8.40, 10.38, .97, -25, None),
 ('day_loop', '晴日街区风声与远车', 'day', 0., 10., 1., -34, None),
]

def rms(a):
    return np.mean(a*a)**.5

def edit(bank, name, begin, end, ratio):
    a = bank[name][round(begin*SR):round(end*SR)].copy()
    a = signal.sosfilt(signal.butter(2, 32 if name!='day' else 62,'highpass',fs=SR,output='sos'),a)
    if name!='day':
        indices = np.flatnonzero(np.abs(a)>np.max(np.abs(a))*.028)
        a = a[max(0,indices[0]-280):min(len(a),indices[-1]+6500)]
        a = signal.resample_poly(a,100,round(100*ratio))
        a[:115] *= np.linspace(0,1,115)
        a[-3360:] *= np.linspace(1,0,3360)**2
    else:
        n=int(SR*1.5)
        angle=np.linspace(0,np.pi/2,n)
        a=np.r_[a[n:-n],a[-n:]*np.cos(angle)+a[:n]*np.sin(angle)]
    return a/np.max(np.abs(a))

def render(folder,verify=False):
    # Keep the existing cooked-bank inputs untouched on a failed reel or edit.
    bank={}
    catalog = json.loads((folder/'reels.json').read_text(encoding='utf-8-sig'))['takes']
    originals = {r['id']:r['sourceSHA256'] for r in catalog}
    for name in ('stress','slab','pavement','chips','day'):
        path=folder/(name+'.wav')
        if hashlib.sha256(path.read_bytes()).hexdigest()!=originals[name]:
            raise ValueError(f'Master reel mismatch: {name}')
        a,hz=sf.read(path,always_2d=True)
        if hz!=SR or not np.isfinite(a).all(): raise ValueError(name)
        bank[name]=a.mean(axis=1)
    manifest_path=ROOT/'manifest.json'
    manifest=json.loads(manifest_path.read_text(encoding='utf-8-sig'))
    existing={s['id']:s for s in manifest['sounds']}
    reports=[]
    preview=[]
    output={}
    for key,title,reel,begin,end,ratio,target,layer in EDITS:
        a=edit(bank,reel,begin,end,ratio)
        if layer:
            b=edit(bank,*layer[:4])*layer[4]
            delay=round(SR*layer[5])
            a=np.pad(a,(0,max(0,len(b)+delay-len(a))))
            a[delay:delay+len(b)]+=b
        # Round only exceptional transients so quieter aggregate is audible in the mix.
        if np.max(np.abs(a))/rms(a)>12:
            a=np.tanh(a/(9*rms(a)))
        a*=min(10**(target/20)/rms(a),10**(-3.5/20)/np.max(np.abs(a)))
        path=ROOT/(key+'.wav')
        buf=BytesIO()
        sf.write(buf,a,SR,format='WAV',subtype='PCM_16')
        output[path]=buf.getvalue()
        buf.seek(0)
        x,hz=sf.read(buf)
        peak=20*np.log10(np.max(np.abs(signal.resample_poly(x,4,1))))
        level=20*np.log10(rms(x))
        loop=key.endswith('_loop')
        if peak>-1.1 or level<target-8 or (not loop and max(abs(x[0]),abs(x[-1]))>.0001):
            raise ValueError((key,peak,level))
        if loop and abs(x[0]-x[-1])>np.max(np.abs(np.diff(x))): raise ValueError('loop seam')
        existing[key]=dict(id=key,name=title,loop=loop,duration=round(len(x)/SR,5))
        reports.append(dict(key=key,seconds=round(len(x)/SR,3),peak=round(peak,2),rms=round(level,2),sha256=hashlib.sha256(output[path]).hexdigest()))
        preview.extend([x,np.zeros(14400)])
    if len(set(i['sha256'] for i in reports))!=len(reports): raise ValueError('duplicate')
    if verify:
        mismatch=[p.name for p,b in output.items() if not p.is_file() or p.read_bytes()!=b]
        if mismatch or manifest['sounds']!=list(existing.values()):
            raise ValueError(f'Master edits changed, check manifest and clips: {mismatch}')
        print(f'Verified {len(output)} master edits')
        return
    for path, data in output.items():
        path.write_bytes(data)
    manifest['sounds']=list(existing.values())
    manifest_path.write_text(json.dumps(manifest,indent=2,ensure_ascii=False)+'\n',encoding='utf8')
    (folder/'quality.json').write_text(json.dumps(reports,indent=2),encoding='utf8')
    sf.write(folder/'Audition.wav',np.concatenate(preview),SR,subtype='PCM_16')
    for row in reports:print(row['key'],row['seconds'],row['peak'],row['rms'])
if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder',type=Path)
    parser.add_argument('--verify',action='store_true',help='Rebuild in memory and compare with checked masters')
    args=parser.parse_args()
    render(args.folder,args.verify)

