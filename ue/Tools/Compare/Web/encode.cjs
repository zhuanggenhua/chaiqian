const fs=require('fs')
const {spawn}=require('child_process'),{once}=require('events')
const [name,out]=process.argv.slice(2)
const {events,frames}=require('./'+name+'.json')
const fps=60
const proc=spawn('ffmpeg',['-hide_banner','-loglevel','error','-f','image2pipe','-framerate',String(fps),'-c:v','mjpeg','-i','pipe:0','-an','-vf','scale=in_range=full:out_range=tv:in_color_matrix=bt601:out_color_matrix=bt709,format=yuv420p','-colorspace','bt709','-color_trc','bt709','-color_primaries','bt709','-c:v','libx264','-threads','6','-preset','veryfast','-crf','16','-movflags','+faststart','-n',out+'.mp4'],{stdio:['pipe','inherit','inherit']})
;(async()=>{
 let index=0,img,prev
 for(let i=0;i<=Math.round(frames.at(-1)[0]*fps);i++){
  while(index+1<frames.length&&frames[index+1][0]<=(i+.5)/fps)index++
  if(index!==prev){img=fs.readFileSync(name+'/'+frames[index][1]+'.jpg');prev=index}
  if(!proc.stdin.write(img))await once(proc.stdin,'drain')
 }
 proc.stdin.end();const [rc]=await once(proc,'exit')
 if(rc)throw Error('ffmpeg '+rc)
 console.log(name,'frames',frames.length,'seconds',frames.at(-1)[0])
})()
