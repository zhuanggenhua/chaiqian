"""Record only the client area of a MechaMayhem trial launched by this script."""
from pathlib import Path
import os, time, subprocess as sp, ctypes, json, sys, datetime
import win32gui as g,win32con as c,win32process as wp
# Measure client pixels on the actual monitor, including mixed-DPI desktops.
if not ctypes.windll.user32.SetThreadDpiAwarenessContext(ctypes.c_void_p(-4)):
    raise ctypes.WinError()
root=Path(os.environ["CANTON_PROJECT"])
game=Path(os.environ.get('CANTON_WINDOWS',root/'Builds/Canton/Windows'))/'MechaMayhem/Binaries/Win64/MechaMayhem.exe'
dst=Path(os.environ.get('CANTON_CAPTURE_DIR',Path(__file__).resolve().parent))
def stamp():
 return datetime.datetime.now(datetime.timezone.utc).isoformat()
def audio_args(enabled):
 # The capture window never takes foreground focus. UE otherwise zeros the
 # master mix before the trial recorder sees it. Only override this process.
 return ['-TrialAudio','-ResonanceTrace','-ini:Engine:[Audio]:UnfocusedVolumeMultiplier=1.0'] if enabled else ['-NoSound']
def validate_audio(log,route):
 marker=f'TrialAudio pass=1 route={route}Trial '.encode()
 if marker not in log or b'TrialAudio pass=0' in log:
    raise RuntimeError(f'{route}: UE mixer did not produce a verified, non-silent WAV')
def concurrent_trials():
 # Recording two independent UE trials on this adapter can oversubscribe
 # VRAM and stall even the driver. Inspect only the two executable names.
 import psutil
 found=[]
 for app in psutil.process_iter(['name']):
    if (app.info['name'] or '').lower() not in ('mechamayhem.exe','unrealeditor-cmd.exe'):continue
    try:
        if any(a.lower().endswith('trial') for a in app.cmdline() if a.startswith('-')):found.append(app.pid)
    except (psutil.NoSuchProcess,psutil.AccessDenied):continue
 return found

def await_adapter(timeout=600):
 until=time.monotonic()+timeout
 other=concurrent_trials()
 if other:print('Waiting for running UE trials',other,flush=True)
 while other:
    if time.monotonic()>until:raise RuntimeError(f'Other UE trial still running {other}')
    time.sleep(3)
    other=concurrent_trials()

def windows(pid):
 hits=[]
 def check(h,_):
    if wp.GetWindowThreadProcessId(h)[1]!=pid: return
    if g.GetClassName(h) not in ('UnrealWindow','UnrealWindowClass'): return
    _,_,w,hgt=g.GetClientRect(h)
    if w>900 and hgt>500: hits.append((h,g.GetWindowText(h),g.GetClassName(h),w,hgt))
 g.EnumWindows(check,0)
 return hits
def record(route,take,gameplay,timing_only=False):
 out=dst/take
 out.mkdir(exist_ok=True)
 if gameplay:
    assert route in ('Tunnel','Magma','Rim','Buried','CaveIn','Emerge','Armory','Salvo')
 else:
    assert route in ('Controls','Tunnel','Tower','Canton','Salvo','Fracture','Pearl','Street','Avenue','Undercut')
 path=out/('Refit'+route+'.log')
 video=out/(route+'.mkv')
 if video.exists() or path.exists():raise FileExistsError(f'Already recorded {path}')
 si=sp.STARTUPINFO()
 si.dwFlags|=sp.STARTF_USESHOWWINDOW
 si.wShowWindow=c.SW_HIDE
 audio=os.environ.get('CANTON_TAKE_AUDIO')=='1'
 watch=route=='Avenue' and os.environ.get('CANTON_WATCH_COLLAPSE')=='1'
 rehit=route=='Avenue' and os.environ.get('CANTON_ROAD_SALVO')=='1'
 if rehit and watch:raise ValueError('Choose one Avenue route')
 benchmark=route in ('Avenue','Undercut') and not gameplay
 if timing_only and not benchmark:raise ValueError('Timing requires a street comparison trial')
 if benchmark:await_adapter()
 info={'timing_only':timing_only,'road_salvo':rehit,'start':stamp(),'trial':route,'gameplay':gameplay,'trial_audio':audio,'watch_collapse':watch}
 proc=sp.Popen([game,'-'+route+'Trial',*([] if gameplay else ['-CompareTake']),'-windowed','-ResX=1600','-ResY=900','-ForceRes','-unattended','-NoSplash',*audio_args(audio),*(['-WatchCollapse'] if watch else []),*(['-RoadSalvo'] if rehit else []),'-ini:Engine:[/Script/Engine.UserInterfaceSettings]:bAllowHighDPIInGameMode=True','-WinX=-1780','-WinY=10','-abslog='+str(path)],cwd=root,startupinfo=si)
 # An unrelated test can start *during* the take. Preserve the raw
 # files for diagnosis, but don't silently publish their timings.
 if benchmark:
    info['concurrent_trials']={}
    next_sample=0.
 end=time.monotonic()+210
 cap=None
 last=None
 while proc.poll() is None and time.monotonic()<end:
    if benchmark and time.monotonic()>=next_sample:
        for pid in concurrent_trials():
            if pid!=proc.pid:info['concurrent_trials'].setdefault(str(pid),stamp())
        next_sample=time.monotonic()+1.5
    # End the graphics capture while UE still owns its swap chain. Closing
    # the HWND first can leave the encoder with an unfinalized container.
    if cap and cap.poll() is None and not info.get('stop_requested') and path.is_file():
        with path.open('rb') as events:
            events.seek(max(0,os.fstat(events.fileno()).st_size-8192))
            if b'Engine exit requested' in events.read():
                try:
                    cap.stdin.write(b'q\n')
                    cap.stdin.flush()
                except OSError:
                    # gfxcapture can close cleanly with the HWND between
                    # poll() and flush(). Accept only a verified clean exit,
                    # and still require a readable finalized video below.
                    if cap.wait(timeout=5)!=0:raise
                    info['encoder_closed_with_hwnd']=stamp()
                info['stop_requested']=stamp()
    found=windows(proc.pid)
    if found:
        hwnd,title,cls,w,h=found[0]
        if hwnd!=last:
            print(route,stamp(),found,flush=True)
            last=hwnd
        # UE can reapply Windows scale after the first SetWindowPos.
        # Accept only the native one-pixel rounding seen at 175% DPI.
        fits=abs(w-1600)<=1 and abs(h-900)<=1
        if not fits:
            # UE may reapply its saved window settings after swap-chain
            # startup. Correct setup changes while the bay is loading.
            # Any resize after live deployment invalidates this measurement.
            if 'client' in info:
                live=path.is_file() and b'Avenue frame t=' in path.read_bytes()
                info.setdefault('resizes',[]).append([stamp(),w,h,live])
                if live:info['invalid_client']=[w,h]
            info['resize_attempts']=info.get('resize_attempts',0)+1
            if info['resize_attempts']>12:
                info['invalid_client']=[w,h]
                time.sleep(.25)
                continue
            left,top,right,bottom=g.GetWindowRect(hwnd)
            if g.GetWindowPlacement(hwnd)[1]==c.SW_SHOWMAXIMIZED: g.ShowWindow(hwnd,c.SW_SHOWNOACTIVATE)
            g.SetWindowPos(hwnd,c.HWND_BOTTOM,-1780,10,1600+right-left-w,900+bottom-top-h,c.SWP_NOACTIVATE)
            time.sleep(.08)
            continue
        if 'client' not in info and not g.IsWindowVisible(hwnd):
            g.SetWindowPos(hwnd,c.HWND_BOTTOM,-1780,10,0,0,c.SWP_NOACTIVATE|c.SWP_NOSIZE|c.SWP_SHOWWINDOW)
            time.sleep(.05)
            continue
        if 'client' not in info and g.IsWindowVisible(hwnd):
            # A newly created HWND may change its client size while moving
            # between monitors. Confirm a stable rectangle before recording.
            time.sleep(.28)
            if g.GetClientRect(hwnd)[2:]!=(w,h):continue
            print('measured',g.GetClientRect(hwnd),g.GetWindowRect(hwnd),g.GetWindowPlacement(hwnd),g.IsWindowVisible(hwnd),flush=True)
            info.update(hwnd=hwnd,client=[w,h],capture=stamp(),pid=proc.pid)
            if timing_only:
                print('timing, no encoder',info,flush=True)
                continue
            print('start capture',info,flush=True)
            filt='gfxcapture=hwnd='+str(hwnd)+':capture_cursor=0:capture_border=0:max_framerate=60:resize_mode=scale:width=1600:height=900:output_fmt=bgra,setpts=PTS-STARTPTS,fps=30,setsar=1,hwdownload,format=bgra,format=yuv420p[v]'
            with open(out/(route+'-encoder.log'),'wb') as log:
                cap=sp.Popen(['ffmpeg','-hide_banner','-loglevel','info','-filter_complex_threads','2','-filter_complex',filt,'-map','[v]','-an','-c:v','libx264','-threads','4','-crf','15','-preset','ultrafast','-t','90',str(video)],stdin=sp.PIPE,stdout=sp.DEVNULL,stderr=log,creationflags=sp.CREATE_NO_WINDOW)
        if g.IsWindow(hwnd) and g.GetWindowRect(hwnd)[0]>-1550:
            g.SetWindowPos(hwnd,c.HWND_BOTTOM,-1780,10,0,0,c.SWP_NOACTIVATE|c.SWP_NOSIZE)
    time.sleep(.055 if 'client' not in info else .15)
 info.update(game_exit=proc.poll(),end=stamp())
 if cap:
    if cap.poll() is None:
        try: cap.communicate(input=None if info.get('stop_requested') else b'q\n',timeout=5)
        except sp.TimeoutExpired:
            cap.terminate()
            cap.wait()
    info.update(encoder_exit=cap.poll(),size=video.stat().st_size if video.exists() else 0)
 print(info,flush=True)
 (out/(route+'.json')).write_text(json.dumps(info,indent=2),encoding='utf8')
 assert 'invalid_client' not in info and all(abs(x-y)<=1 for x,y in zip(info['client'],[1600,900])),info
 if timing_only:
    data=path.read_bytes()
    if info['game_exit']!=0 or b'pass=0' in data or b'LogExit: Exiting.' not in data or info.get('concurrent_trials'):
        raise RuntimeError(f'Incomplete or overlapping run. Inspect {path}')
    if audio:validate_audio(data,route)
    return
 assert info.get('size',0)>100000 and info['game_exit']==0 and info['encoder_exit']==0
 probe=sp.check_output(['ffprobe','-v','error','-select_streams','v:0',
   '-show_entries','stream=width,height:format=duration','-of','json',str(video)],creationflags=sp.CREATE_NO_WINDOW)
 data=json.loads(probe)
 if data['streams']!=[{'width':1600,'height':900}] or float(data['format']['duration'])<=0:
    raise RuntimeError(f'{route}: missing or incomplete encoded gameplay')
 if audio:
    validate_audio(path.read_bytes(),route)
 if gameplay:
    data=path.read_bytes()
    if b'pass=0' in data or b'LogExit: Exiting.' not in data:
        raise RuntimeError(f'Incomplete or failed trial. Inspect {path}')
if __name__=='__main__':
 import argparse
 parser=argparse.ArgumentParser(description=__doc__)
 parser.add_argument('--gameplay',action='store_true',help='Keep the normal combat input sequence and HUD')
 parser.add_argument('--timing-only',action='store_true',help='Measure same game, mix and viewport without video readback')
 parser.add_argument('take')
 parser.add_argument('routes',nargs='+')
 args=parser.parse_args()
 for route in args.routes:record(route,args.take,args.gameplay,args.timing_only)

