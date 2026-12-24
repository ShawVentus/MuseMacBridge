import {createGateway} from './adapter.mjs'
import {mkdtempSync,rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {createHash} from 'node:crypto'
import assert from 'node:assert/strict'
const binary=process.argv[2]
const root=mkdtempSync(join(tmpdir(),'gateway-test-'))
const route=join(root,'route')
const rows=[
 {p:'0.1',r:'AXButton',AXTitle:'Main chat'},
 {p:'0.2',r:'AXGroup',AXTitle:'Chat thread'},
 {p:'0.2.0.0.0',r:'AXStaticText',AXValue:'You:'},
 {p:'0.2.0.0.1',r:'AXStaticText',AXValue:'旧问题'},
 {p:'0.2.0.1.0',r:'AXStaticText',AXValue:'旧回复'},
 {p:'0.2.0.1.1.0',r:'AXPopUpButton',AXTitle:'React'},
 {p:'0.3',r:'AXTextArea',AXTitle:'Message',enabled:true,AXPlaceholderValue:'Message'},
 {p:'0.4',r:'AXButton',AXTitle:'Send',enabled:true}]
const settings=new Map([['mainCursor',JSON.stringify(['user:旧问题','assistant:旧回复'].map(s=>createHash('sha256').update(s).digest('hex')))]])
let presses=0,typed='',switched=false
const messages=[]
const ax=(op,params)=>{
 if(!op)return {rows}
 if(op==='type'){typed=params.value;rows[6].AXValue=typed;return {type:0}}
 assert.equal(op,'press');assert.equal(params.path,'0.4')
 presses++;rows[6].AXValue='';return {press:0}
}
const config={binary,ax,get:k=>settings.get(k),put:(k,v)=>settings.set(k,v),route,focus:async()=>{}}
const relay=createGateway(config)
const handle=(text,id='m1')=>relay.handle([{text}],id,async t=>messages.push(t))
try{
 assert(!relay.current())
 assert.equal(await handle('未启用'),false)
 assert.deepEqual(relay.probe().replies,[])
 await handle('/新版')
 assert(relay.current())
 await handle('请回复一')
 assert.equal(typed,'请回复一');assert.equal(presses,1)
 await handle('请回复一');assert.equal(presses,1)
 rows.push({p:'0.2.0.2.0',r:'AXStaticText',AXValue:'新回复'},{p:'0.2.0.2.1.0',r:'AXPopUpButton',AXTitle:'React'})
 const out=relay.scan(rows)
 assert.deepEqual(out.replies,[['【Muse】新回复']])
 settings.set('mainCursor',JSON.stringify(out.cursor))
 assert.deepEqual(relay.scan(rows).replies,[])
 rows[6].AXValue='草稿'
 await handle('不要覆盖','m2')
 assert.equal(presses,1);assert.equal(rows[6].AXValue,'草稿')
 await handle('/旧版');assert(!relay.current())
 assert.equal(relay.scan(rows),null)
 assert.equal(await handle('走原服务'),false)
 relay.select(true)
 const broken=createGateway({...config,binary:join(root,'absent')})
 assert.equal(broken.scan(rows),null)
 assert(!relay.current())
 console.log('PASS: disabled / switch / input / one press / replay / reply / draft / rollback / missing worker')
}finally{rmSync(root,{recursive:true,force:true})}
