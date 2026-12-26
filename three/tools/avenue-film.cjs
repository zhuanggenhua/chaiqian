// Fit actual compositor samples to a constant display rate, retaining
// real elapsed time. No animation interpolation or simulation time warp.
const fs=require('node:fs'),path=require('node:path')
const {spawn}=require('node:child_process'),{once}=require('node:events')
const dir=path.resolve(process.argv[2])
const take=JSON.parse(fs.readFileSync(path.join(dir,'Take.json'),'utf8'))
const {frames,hits,start,events}=take
if(!take.record||!take.ok||take.errors.length||frames.length<30)throw Error('Incomplete take')
const begin=events.find(e=>e.name==='deploy').utc-.28,end=events.at(-1).utc
if(frames[0][0]>begin+.1||frames.at(-1)[0]<end-.65)throw Error('Compositor timestamps outside combat')
const fps=30,duration=end-begin
const mp=spawn('ffmpeg',['-hide_banner','-loglevel','error','-nostdin','-n','-f','image2pipe','-framerate','30',
  '-c:v','mjpeg','-i','pipe:0','-ss',String(begin-start),'-i',path.join(dir,'Mix.webm'),
  '-map','0:v','-map','1:a','-vf','scale=in_range=full:out_range=tv:in_color_matrix=bt601:out_color_matrix=bt709,format=yuv420p',
  '-color_primaries','bt709','-colorspace','bt709','-color_trc','bt709','-c:v','libx264','-crf','16',
  '-preset','veryfast','-threads','4','-af','apad','-t',String(duration),'-c:a','aac','-b:a','192k','-movflags','+faststart',
  path.join(dir,'Avenue-Sound.mp4')],{stdio:['pipe','inherit','inherit']})
;(async()=>{
  const done=once(mp,'exit')
  let p=0,last=-1,img
  for(let n=0;n<duration*fps;n++){
    while(p+1<frames.length&&frames[p+1][0]<=begin+(n+.5)/fps)p++
    if(p!==last){last=p;img=fs.readFileSync(path.join(dir,frames[p][1]+'.jpg'))}
    if(!mp.stdin.write(img))await once(mp.stdin,'drain')
  }
  mp.stdin.end()
  const [code]=await done
  if(code)throw Error('ffmpeg '+code)
  const metadata={duration,contact:hits.map(h=>h.utc-begin),first:frames[0][0]-begin,last:frames.at(-1)[0]-begin}
  fs.writeFileSync(path.join(dir,'Film.json'),JSON.stringify(metadata,null,2))
  console.log(metadata)
})().catch(e=>{console.error(e);process.exitCode=1})
