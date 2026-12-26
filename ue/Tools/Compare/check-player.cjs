const {chromium}=require('playwright'),assert=require('node:assert/strict'),path=require('node:path'),{pathToFileURL}=require('url');
(async()=>{
const expectedChapters=process.argv.includes('--street')?16:process.argv.includes('--pearl-only')?7:19;
const b=await chromium.launch({executablePath:process.env.CHROME_PATH,headless:true,args:['--mute-audio','--no-first-run']});
try{
 const page=await b.newPage({viewport:{width:1440,height:900}}),issues=[];
 page.on('pageerror',e=>issues.push(e.message));
 await page.goto(pathToFileURL(path.resolve(__dirname,'Review/index.html')).href);
 await page.waitForFunction(()=>[...document.querySelectorAll('video')].every(v=>v.readyState>=1));
 console.log(await page.locator('video').evaluateAll(list=>list.map(v=>[v.getAttribute('src'),v.duration,v.videoWidth,v.videoHeight])));
 assert.equal(await page.locator( '#chapters button').count(),expectedChapters);
 await page.locator('#chapters button').nth(4).click();
 await page.waitForFunction(()=>{const v=document.querySelector('video');return v.readyState>=2&&!v.seeking&&Math.abs(v.currentTime-window.chapters[4].at)<.04});
 await page.screenshot({path:path.resolve(__dirname,'Player.png')});
 for(const [width,height] of [[1920,1080],[1440,900],[1280,720],[1024,768],[800,600],[390,844]]){
  await page.setViewportSize({width,height});
  const sizes=await page.evaluate(()=>{
   const bar=document.querySelector('#chapters'),v=document.querySelector('video');
   return [document.body.scrollWidth,bar.scrollWidth-bar.clientWidth,Math.max(...[...bar.children].map(b=>b.scrollWidth-b.clientWidth)),v.getBoundingClientRect().height];
  });
  assert(sizes[0]<=width+1&&sizes[1]<=1&&sizes[2]<=1&&sizes[3]>90,[width,...sizes].join(' '));
 }
 await page.setViewportSize({width:1440,height:900});
 for(const i of [2,3,4,1]){
  await page.keyboard.press(String(i));
  await page.waitForFunction(i=>{
   const v=document.querySelectorAll('video')[i-1];
   return !v.hidden&&!v.seeking&&v.readyState>=2&&!v.error&&Math.abs(v.currentTime-(i===4?0:window.chapters[4].at))<.05
  },i);
 }
 await page.keyboard.press('s');await page.keyboard.press('k');
 await page.waitForFunction(()=>{const v=document.querySelector('video');return !v.paused&&v.playbackRate===.5&&v.currentTime-window.chapters[4].at>.1});
 await page.keyboard.press('k');await page.keyboard.press(']');
 await page.waitForFunction(()=>document.querySelector('#chapters button:nth-child(6)').getAttribute('aria-current')==='true');
 assert.deepStrictEqual(issues,[]);
 console.log('PASS 4 streams, '+expectedChapters+' chapters, time sync, half speed, playback, next');
}finally{await b.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
