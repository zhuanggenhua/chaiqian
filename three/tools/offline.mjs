// Bundle the production game and its local assets for a file:// launch.
import { readFileSync, readdirSync, writeFileSync } from 'node:fs'
import { bindCues } from '../src/audio-cues.mjs'
const dist = new URL('../dist/', import.meta.url)
const read = name => readFileSync(new URL(name.replace(/^\//,''),dist))
let html = read('index.html').toString()
const moduleTag = html.match(/<script type="module"[^>]+src="([^"]+)"[^>]*><\/script>/)
const styleTag = html.match(/<link rel="stylesheet"[^>]+href="([^"]+)"[^>]*>/)
let code = read(moduleTag[1]).toString()
const soundDir=new URL('../src/resonance/',import.meta.url)
const manifest=JSON.parse(readFileSync(new URL('manifest.json',soundDir),'utf8'))
const files=new Set(readdirSync(soundDir).filter(f=>f.endsWith('.ogg')).map(f=>f.slice(0,-4)))
const cues=bindCues(manifest,files)
for(const id of files){
  const data=readFileSync(new URL(id+'.ogg',soundDir))
  if(data.toString('ascii',0,4)!=='OggS'||!code.includes(data.toString('base64')))throw Error('音效未正确内联 '+id)
}
console.log('音效内联',files.size,'个录音',cues.size,'个事件')
let prefix = ''
const assets = [...new Set(code.match(/\/assets\/(?:ammo\.wasm-[\w-]+\.(?:wasm|js)|canton\/canton_tower_scene\.glb)/g))]
if(!['.wasm','.js'].every(ext=>assets.some(f=>f.includes('ammo.wasm')&&f.endsWith(ext))))throw Error('缺少物理模块，请检查构建产物')
for(const [idx,file] of assets.entries()){
  const type=file.endsWith('.js')?'text/javascript':file.endsWith('.wasm')?'application/wasm':'model/gltf-binary'
  prefix+='const asset'+idx+'=URL.createObjectURL(new Blob([Uint8Array.from(atob("'+read(file).toString('base64')+'"),c=>c.charCodeAt(0))],{type:"'+type+'"}));\n'
  const ref=JSON.stringify(file)
  if(!code.includes(ref))throw Error('无法内联 '+file)
  code=code.replaceAll(ref,'asset'+idx)
}
html=html.replace(styleTag[0],()=>'<style>'+read(styleTag[1]).toString()+'</style>')
html=html.replace(moduleTag[0],()=>'<script type="module">'+prefix+code.replace(/<\/script/gi,'<\\/script')+'</script>')
// Keep the existing plaza executable available independently.
const street=process.argv.includes('--avenue')
if(street){
  if(!/<html\b/.test(html))throw Error('缺少离线页面根元素')
  html=html.replace(/<html\b/,'<html data-arena="avenue"')
}
const target=street?'SouthStreet.html':'MechaMayhem.html'
writeFileSync(new URL('../'+target,import.meta.url),html)
console.log(target,Math.round(html.length/1024),'KiB')
