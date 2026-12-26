import {createRequire} from 'node:module'
import {readFileSync,mkdirSync} from 'node:fs'
import {fileURLToPath,pathToFileURL} from 'node:url'
import {resolve} from 'node:path'
import assert from 'node:assert/strict'

const {chromium}=createRequire(import.meta.url)('playwright')
const source=fileURLToPath(new URL('../../../three/',import.meta.url))
const output=resolve(process.argv[2]||fileURLToPath(new URL('../../Saved/ServiceReview/',import.meta.url)))
mkdirSync(output,{recursive:true})
const entry=resolve(process.argv[3]||source,'MechaMayhem.html')
const html=readFileSync(entry,'utf8')
assert.ok(html.includes('serviceKind')&&html.includes('canopyGrain')&&html.includes('float occupancy='),'Rebuild offline entry after updating facade shaders')
const browser=await chromium.launch({headless:true,executablePath:process.env.CHROME_PATH,args:['--mute-audio']})
try{
  const page=await browser.newPage({viewport:{width:1280,height:720}})
  const errors=[]
  page.on('pageerror',e=>errors.push(e.stack))
  page.on('requestfailed',r=>errors.push(r.url().slice(0,120)))
  page.on('console',m=>{if(m.type()==='error'||/GL_INVALID|GL ERROR|feedback loop/i.test(m.text()))errors.push(m.text())})
  const capture=async name=>{
    await page.evaluate(async()=>{for(let i=0;i<10;i++)await new Promise(requestAnimationFrame)})
    assert.deepEqual(errors,[])
    const img=await page.screenshot({path:resolve(output,name+'.jpg'),quality:92})
    assert.ok(img.length>25000,'Sparse or empty image '+name)
    console.log(name,img.length,await page.locator('#view').textContent())
  }
  await page.goto(pathToFileURL(entry).href,{waitUntil:'domcontentloaded'})
  await page.locator('#loading[hidden]').waitFor({state:'attached',timeout:60000})
  assert.equal(await page.evaluate(()=>!!window.__mechaDebug),false)
  await capture('OfflineBay')
  await page.locator('.hg-launch').click()
  await capture('OfflinePilot')
  await page.keyboard.press('v')
  await capture('OfflineThird')
  await page.keyboard.press('p')
  await capture('OfflinePlaza')
  console.log('SERVICE OFFLINE OK')
}finally{
  await browser.close()
}
