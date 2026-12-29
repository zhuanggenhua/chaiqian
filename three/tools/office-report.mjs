// Assemble the original resolution captures and raw measurements by relative
// path. Keep the output directory together when copying the index elsewhere.
import {readFileSync,writeFileSync,accessSync} from 'node:fs'
import {join,resolve} from 'node:path'
import {createHash} from 'node:crypto'
import assert from 'node:assert/strict'
import {fileURLToPath} from 'node:url'
assert(process.argv[2],'node tools/office-report.mjs OUTPUT_ROOT')
const root=resolve(process.argv[2])
const json=name=>JSON.parse(readFileSync(join(root,name+'.json'),'utf8'))
const sha=file=>createHash('sha256').update(readFileSync(join(root,file))).digest('hex')
const data=json('results/metrics'),godot=json('godot-final/render'),three=json('three-render/render')
const jolt=json('godot-final/jolt'),ammo=json('ammo')
assert.equal(data.html_sha256,sha('Office.html'))
const poseHash=sha('trace/poses.bin'),traceHash=sha('trace/trace.json')
assert.equal(jolt.trace_sha256,traceHash)
for(const r of [godot,three]){
  assert.equal(r.poses_sha256,poseHash)
  assert.equal(r.trace_sha256,traceHash)
  assert.deepEqual(r.size,data.size)
  assert.equal(r.summary.count,540)
}
for(const mode of data.settings.modes)for(const view of ['close','angle','full'])
  accessSync(join(root,'results',mode+'-'+view+'.png'))
for(const folder of ['godot-final','three-render'])for(const frame of ['000','045','090','150'])
  accessSync(join(root,folder,'frame-'+frame+'.png'))
const meta={tests:data.summary,gpu:data.gpu,chrome:data.chrome,three:three.summary,godot:godot.summary,
  jolt:jolt.summary,ammo:ammo.pooled,godotVersion:godot.engine,threeVersion:three.engine}
const template=readFileSync(fileURLToPath(new URL('../lab/report.html',import.meta.url)),'utf8')
const html=template.replace('/*RESULTS*/',()=>JSON.stringify(meta).replaceAll('<','\\u003c'))
writeFileSync(join(root,'index.html'),html,{flag:'wx'})
console.log('Report:',join(root,'index.html'))
