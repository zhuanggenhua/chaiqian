// Regenerate native UI atlases from this project's own stand-alone Three.js build.
const fs=require('node:fs'), path=require('node:path'), {pathToFileURL}=require('node:url')
const {chromium}=require('playwright')
const root=path.resolve(__dirname,'../../SourceArt/Finish/HUD')
const web=path.resolve(process.argv[2]||path.resolve(__dirname,'../../../three'))
const keys=['laser','rocket','gun','burst','barrage','laser','hammer','charge','wall','drill','throwBit','drone','help','mute','hangar','reset','end-turn','core','power','perspective','sonar','plot']
const hud=fs.readFileSync(path.join(web,'src/hud.js'),'utf8')
const paths=Object.fromEntries([...hud.matchAll(/^  '?([\w-]+)'?:\s*'(<.+>)',?$/gm)].map(m=>[m[1],m[2]]))
async function main(){
 const b=await chromium.launch({executablePath:process.env.CHROME_PATH,headless:true,args:['--mute-audio']})
 try{
 const page=await b.newPage({viewport:{width:1600,height:900}})
 await page.goto(pathToFileURL(path.join(web,'MechaMayhem.html')).href,{waitUntil:'domcontentloaded'})
 await page.locator('#loading[hidden]').waitFor({state:'attached',timeout:90000})
 await page.locator('[data-preset] canvas').first().waitFor()
 const cards=await page.locator('[data-preset] canvas').evaluateAll(els=>els.map(e=>e.toDataURL()))
 if(cards.length!==3)throw Error('preset render count')
 const names=['beam','salvo','drill','shield','siege','pod','rail','radar','scope','heavy','medium','light','braced','stride']
 for(const s of ['ArmR','ArmL','Cannon','Head','Core','Legs']){
   await page.locator('[data-slot="'+s+'"]').click()
   for(const [key,url] of await page.locator('[data-module] canvas').evaluateAll(els=>els.map(e=>[e.closest('[data-module]').dataset.module,e.toDataURL()]))){
     if(names.includes(key))cards[3+names.indexOf(key)]=url
   }
 }
 const icons=keys.map(key=>{
   if(!paths[key])throw Error(key)
   return 'data:image/svg+xml;base64,'+Buffer.from('<svg xmlns="http://www.w3.org/2000/svg" width="128" height="128" viewBox="-2 -2 44 44" color="white" fill="none" stroke="white" stroke-width="2.8" stroke-linejoin="round" stroke-linecap="round">'+paths[key].replace(/<path class="silent".+?\/>/,'')+'</svg>').toString('base64')
 })
 async function save(name,urls,size,n){
   const data=await page.evaluate(async({urls,size,n})=>{
     const sheet=document.createElement('canvas');sheet.width=n*size;sheet.height=4*size
     const c=sheet.getContext('2d')
     for(const [i,url] of urls.entries()){
       if(!url)throw Error('missing asset '+i)
       const im=new Image();im.src=url;await im.decode()
       c.drawImage(im,i%n*size,Math.floor(i/n)*size,size,size)
     }
     return sheet.toDataURL().split(',')[1]
   },{urls,size,n})
   fs.writeFileSync(path.join(root,name+'.png'),Buffer.from(data,'base64'))
   console.log(name,urls.length)
 }
 await save('T_Command',icons,128,8)
 if(cards.length!==17)throw Error('missing part thumbnail')
 await save('T_Assembly',cards,256,8)
 }finally{await b.close()}
}
main().catch(e=>{console.error(e);process.exitCode=1})
