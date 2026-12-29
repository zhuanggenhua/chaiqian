// Produce a self-contained viewer without touching SouthStreet or dist.
import {build} from 'vite'
import {readFileSync, writeFileSync} from 'node:fs'
import {gzipSync} from 'node:zlib'
import {fileURLToPath} from 'node:url'
import {resolve,join} from 'node:path'
import assert from 'node:assert/strict'
const [trace,dest]=process.argv.slice(2)
assert(trace&&dest,'node tools/build-office.mjs TRACE_DIR OUTPUT.html')
const root=fileURLToPath(new URL('../',import.meta.url))
const meta=JSON.parse(readFileSync(join(trace,'trace.json'),'utf8'))
const poses=readFileSync(join(trace,'poses.bin'))
assert.equal(poses.length,meta.frames*meta.boxes.length*48)
const packed=gzipSync(poses).toString('base64')
const result=await build({root,configFile:false,logLevel:'error',build:{
  lib:{entry:join(root,'lab/view.js'),formats:['es'],fileName:'viewer'},write:false,
  minify:'esbuild',assetsInlineLimit:8000000,rollupOptions:{output:{inlineDynamicImports:true}}}})
const chunk=result[0].output.find(x=>x.type==='chunk')
assert(!chunk.imports.length&&!chunk.dynamicImports.length)
const script='window.OFFICE='+JSON.stringify(meta)+';window.OFFICE_PACK="'+packed+'";\n'+chunk.code
const html=readFileSync(join(root,'lab/shell.html'),'utf8').replace('<!--OFFICE-->',()=>'<script type="module">'+script.replace(/<\/script/gi,'<\\/script')+'</script>')
writeFileSync(resolve(dest),html,{flag:'wx'})
console.log('Office lab',dest,Buffer.byteLength(html),'bytes')
