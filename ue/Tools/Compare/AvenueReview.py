"""Build a three-impact comparison from two real, trimmed Street/Avenue takes.

Inputs are Render.py outputs and their adjacent metadata. Only the alignment
changes at a cut. Playback rate stays 1 and frames are never interpolated.
"""
from pathlib import Path
from datetime import datetime
import json,subprocess as sp, argparse, wave, math
from array import array
import cv2,numpy as np,soundfile as sf

def flash_frames(folder):
    """First sustained central ignition, within a bounded window around the physical contact."""
    data=json.loads((folder/'Avenue.json').read_text('utf8'))
    video=cv2.VideoCapture(str(folder/'Avenue.mp4'))
    if not video.isOpened() or video.get(cv2.CAP_PROP_FPS)!=30:raise ValueError('Expected a real 30 fps Avenue take')
    frames=[]
    try:
        for t in data['times']['Direct contact']:
            center=round((t-data['begin'])*30)
            lo=max(0,center-26)
            video.set(cv2.CAP_PROP_POS_FRAMES,lo)
            area=[]
            for n in range(lo,center+41):
                ok,img=video.read()
                if not ok:break
                b,g,r=img[240:660:5,510:1090:5].astype('int32').transpose(2,0,1)
                area.append(int(np.sum((r>225)&(g>81)&(b<161)&(r>g+30))))
            threshold=max(65,.09*max(area))
            hits=[i for i in range(1,len(area)-1) if area[i-1]<threshold<=min(area[i],area[i+1])]
            if not hits:raise ValueError(f'Cannot locate ignition near frame {center}: inspect actual capture')
            frames.append(lo+max(hits,key=lambda i:sum(area[i:i+15])))
    finally:video.release()
    return frames

def match_cues(master,rate,cue,frames,start,before,after):
    peaks=[]
    power=float(np.dot(cue,cue))
    if not math.isfinite(power) or power<=0:raise ValueError('Invalid explosion reference')
    for fr in frames:
        t=fr/30+start
        lo=max(0,round((t-before)*rate))
        x=master[lo:round((t+after)*rate)]
        if len(x)<len(cue):raise ValueError(f'Incomplete mixer recording at frame {fr}')
        n=1<<(len(x)+len(cue)-2).bit_length()
        c=np.fft.irfft(np.fft.rfft(cue[::-1],n=n)*np.fft.rfft(x,n=n),n=n)[len(cue)-1:len(x)]
        energy=np.cumsum(np.r_[0.,x*x])
        coeff=c/np.sqrt((energy[len(cue):]-energy[:-len(cue)]+1.e-9)*power)
        i=int(np.argmax(coeff))
        if not np.isfinite(coeff[i]) or coeff[i]<.65:raise ValueError(f'No reliable mixer cue at frame {fr}')
        peaks.append(dict(frame=fr,seconds=(lo+i)/rate,correlation=float(coeff[i])))
    return peaks

def fit_clock(peaks,seconds,wall):
    if not peaks:raise ValueError('No mixer reference points')
    video=np.asarray([p['frame']/30 for p in peaks])
    mixer=np.asarray([p['seconds'] for p in peaks])
    offsets=mixer-video
    head=float((min(offsets)+max(offsets))/2.)
    tempo=1.
    fit=dict(anchors=peaks,wall=wall,master=seconds,
             original_residual_ms=((offsets-head)*1000).tolist())
    if np.ptp(offsets)>.25 or abs(seconds-wall)>.48:
        # Independent clocks under high load. Only a single, measurable slope
        # is allowed. Never warp individual impacts, synthesize or move a cue.
        if len(peaks)<3 or np.any(np.diff(video)<=0) or np.ptp(video)<8:
            raise ValueError('Need three separated flashes to measure clock drift')
        tempo,head=map(float,np.polyfit(video,mixer,1))
        residual=mixer-(head+tempo*video)
        variance=float(np.sum((offsets-offsets.mean())**2))
        fit['drift_r2']=1.-float(np.sum(residual**2))/max(1.e-12,variance)
        if not .96<=tempo<=1.04 or fit['drift_r2']<.90 or max(abs(residual/tempo))>2/30:
            raise ValueError(f'Unsupported or nonlinear mixer drift: {fit}')
    if head<0 or abs(seconds/tempo-wall)>.48:
        raise ValueError('Mismatch between gameplay and mixer duration')
    fit.update(trim=head,tempo=tempo,residual_ms=(((mixer-head)/tempo-video)*1000).tolist())
    return fit

def audio_offset(folder,wav,start,wall):
    # The game's explosion is only a timing reference. It is never mixed in.
    master,rate=sf.read(wav,always_2d=True)
    cue,hz=sf.read(Path(__file__).resolve().parents[2]/'SourceArt/Finish/Resonance/explode.wav',always_2d=True)
    if rate!=hz:raise ValueError('Recheck reference sample rate')
    cue=cue[:int(.48*rate)].mean(axis=1)
    peaks=match_cues(master.mean(axis=1),rate,cue,flash_frames(folder),start,2.5,2.)
    fit=fit_clock(peaks,len(master)/rate,wall)
    print('ignition sync, mixer trim',round(fit['trim'],3),'s, tempo',round(fit['tempo'],6),
          'residual ms',[round(v) for v in fit['residual_ms']],flush=True)
    return fit,cue,rate

def check_mux(path,fit,cue,rate):
    # Decode the delivered AAC including its priming metadata. WSOLA changes
    # the tail, so measure the original transient independently of the fit.
    pcm=sp.check_output(['ffmpeg','-nostdin','-v','error','-i',str(path),'-map','0:a:0',
                         '-ac','1','-ar',str(rate),'-f','f32le','-'])
    audio=np.frombuffer(pcm,dtype='<f4').astype('float64')
    frames=[p['frame'] for p in fit['anchors']]
    final=match_cues(audio,rate,cue[:round(.1*rate)],frames,0,.4,.6)
    fit['encoded_anchors']=final
    fit['encoded_residual_ms']=[1000*(p['seconds']-p['frame']/30) for p in final]
    print('encoded residual ms',[round(v) for v in fit['encoded_residual_ms']],flush=True)
    if max(map(abs,fit['encoded_residual_ms']))>100:
        raise ValueError('Encoded audio exceeds three frames of sync error')

def timestamps(folder):
    hits=flash_frames(folder)
    print('actual flash frames',folder.name,hits,flush=True)
    assert len(hits)==3 and hits[0]>80
    return hits
def run(*args):
    sp.run(['ffmpeg','-nostdin','-loglevel','error','-n',*map(str,args)],check=True)
def frame(movie,t,path):
    run('-ss',max(0,t),'-i',movie,'-frames:v',1,'-update','1',path)
def sound(folder,route):
    raw=folder.parent/'UE'/folder.name/('Refit'+route+'.log')
    lines=raw.read_text('utf8',errors='replace').splitlines()
    def stamp(k):
        return datetime.strptime(next(v for v in lines if k in v).split(']')[0][1:],'%Y.%m.%d-%H.%M.%S:%f')
    audio=Path(next(v for v in lines if 'TrialAudio pass=1' in v).split(' path=')[-1].strip())
    start=(stamp('Deploy 000000')-stamp('TrialAudio start')).total_seconds()-.28
    duration=(stamp('Engine exit requested')-stamp('TrialAudio start')).total_seconds()
    tempo=1.
    if route=='Avenue':
        fit,cue,hz=audio_offset(folder,audio,start,duration)
        start,tempo=fit['trim'],fit['tempo']
    # Measure energy from the recorded master submix, including the span
    # after every hit. A non-empty WAV may still contain only the hangar.
    data=json.loads((folder/(route+'.json')).read_text('utf8'))
    marks=([data['begin']+p['frame']/30 for p in fit['anchors']] if route=='Avenue'
           else data['times']['CaveIn release'])
    readings=[]
    with wave.open(str(audio),'rb') as f:
        rate=f.getframerate()
        sec=f.getnframes()/rate
        if f.getsampwidth()!=2:raise ValueError('Expected 16-bit UE WAV')
        for mark in marks:
            at=start+tempo*(mark-data['begin'])
            f.setpos(round(at*rate))
            v=array('h',f.readframes(rate))
            if not v or not any(v):raise ValueError(f'Silent game audio near {mark}')
            readings.append(round(10*math.log10(sum(t*t for t in v)/len(v)/32768**2),1))
    print('mixer',sec,'wall',duration,'head',start,'post-event dBFS',readings,flush=True)
    if abs(duration-sec/tempo)>.48: raise ValueError('Game mixer drift exceeds .48s')
    target=folder/(route+'-Sound.mp4')
    if target.exists():raise FileExistsError(target)
    output=target if tempo==1. else target.with_suffix('.pending.mp4')
    filters='apad' if tempo==1. else f'atempo={tempo:.10f},apad'
    run('-i',folder/(route+'.mp4'),'-ss',start,'-i',audio,'-map','0:v:0','-map','1:a:0','-c:v','copy',
        '-af',filters,'-c:a','aac','-b:a','192k','-movflags','+faststart','-shortest',output)
    if output!=target:
        check_mux(output,fit,cue,hz)
        output.rename(target)
    if route=='Avenue':
        fit.update(wav=str(audio),video='copy',filters=filters,post_event_dBFS=readings)
        (folder/'Avenue-Sync.json').write_text(json.dumps(fit,indent=2),encoding='utf8')
def compare(old,new):
    before,after=[timestamps(p) for p in [old,new]]
    graph=[];video=new/'Avenue.mp4'
    for n in range(3):
        lead,tail=((100,100),(79,96),(82,120))[n]
        for i,arr in enumerate([before,after]):
            f=arr[n]
            graph.append(f'[{i}:v]trim=start_frame={f-lead}:end_frame={f+tail},setpts=PTS-STARTPTS,scale=960:540,setsar=1[v{n}{i}]')
        graph.append(f'[v{n}0][v{n}1]hstack=inputs=2:shortest=1[c{n}]')
    graph.append('[c0][c1][c2]concat=n=3:v=1:a=0[out]')
    run('-i',old/'Avenue.mp4','-i',video,'-filter_complex',';'.join(graph),'-map','[out]','-an','-c:v','libx264',
        '-preset','veryfast','-crf','16','-threads','4','-pix_fmt','yuv420p','-movflags','+faststart',new/'Compare.mp4')
    for index,offset,label in [(0,-2.2,'Pilot'),(0,-.28,'Street'),(0,.13,'Hit'),(0,1.32,'Arcade'),(1,.32,'Office'),(1,2.50,'Ruins'),(2,3.05,'Road')]:
        frame(video,after[index]/30+offset,new/(label+'.png'))

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('old',type=Path)
    parser.add_argument('new',type=Path)
    parser.add_argument('--sound',action='store_true')
    args=parser.parse_args()
    compare(args.old,args.new)
    if args.sound:
        for clip in ['Avenue','Undercut']:sound(args.new,clip)
