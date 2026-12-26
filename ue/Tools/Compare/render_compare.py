def encode(name,inputs,graph,frames):
 cmd=['ffmpeg','-loglevel','error','-hide_banner','-n','-filter_complex_threads','3',*inputs,'-filter_complex',graph,'-map','[v]','-an','-frames:v',str(frames),'-c:v','libx264','-threads','6','-preset','veryfast','-crf','16','-pix_fmt','yuv420p','-g','30','-color_range','tv','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709','-movflags','+faststart',str(out/(name+'.mp4'))]
 print(name,frames,flush=True)
 sp.run(cmd,check=True,cwd=wd)
 n=int(sp.check_output(['ffprobe','-v','error','-select_streams','v:0','-show_entries','stream=nb_frames','-of','csv=p=0',str(out/(name+'.mp4'))]))
 assert n==frames,(n,frames)
def scene(web):
 sources=[];filters=[]
 for i,(_,w,a,u,b,n) in enumerate(shots):
  src='Web/'+w+'.mp4' if web else 'UE/'+take+'/'+u+'.mkv'
  sources.extend(['-ss',str(a if web else b),'-t',str((n+5)/30),'-threads','2','-i',src])
  mat='bt709' if web else 'bt601'
  filters.append(f'[{i}:v]setpts=PTS-STARTPTS,fps=30,trim=end_frame={n},scale=1600:900:flags=lanczos:in_color_matrix={mat}:out_color_matrix=bt709,setsar=1,format=yuv420p,setpts=N/(30*TB)[c{i}]')
 filters.append(''.join(f'[c{i}]' for i in range(len(shots)))+f'concat=n={len(shots)}:v=1:a=0[v]')
 encode('Three' if web else 'UE',sources,';'.join(filters),total)
font=r"C\:/Windows/Fonts/msyhbd.ttc"
def label(t,x,y,size,colour,start=None,stop=None):
 at=f":enable='between(n,{start},{stop-1})'" if start is not None else ''
 return f"drawtext=fontfile='{font}':text='{t}':x={x}:y={y}:fontsize={size}:fontcolor={colour}{at}"
def line(x,y,w,h,color):
 return f'drawbox=x={x}:y={y}:w={w}:h={h}:color={color}:t=fill'
def side():
 g=['[0:v]scale=1280:720:flags=lanczos[l];[1:v]scale=1280:720:flags=lanczos[r];[l][r]hstack=inputs=2,pad=2560:816:0:96:0x0A121A',
 line(0,90,1280,6,'0x6BD8D5'),line(1280,90,1280,6,'0xF3AD62'),
 line(36,26,6,37,'0x6BD8D5'),line(2518,26,6,37,'0xF3AD62'),
 label('Three.js',66,18,42,'0xA4F2ED'),label('Unreal Engine 5.9','w-tw-66',18,42,'0xFFCA8F')]
 for j,(at,text) in enumerate(stages):
  stop=stages[j+1][0] if j+1<len(stages) else total
  g.append(label(f'{j+1:02d}    /    '+text,'(w-tw)/2',22,36,'0xF5F7FA',at,stop))
 encode('Compare',['-threads','3','-i','Review/Three.mp4','-threads','3','-i','Review/UE.mp4'],','.join(g)+'[v]',total)
