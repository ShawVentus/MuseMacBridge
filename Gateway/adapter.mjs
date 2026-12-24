// Connect one existing, owner-only gateway to the installed app.
// No login, polling, persistent chat files, or listening sockets here.
import {spawnSync,execFileSync} from 'node:child_process'
import {readFileSync,writeFileSync,renameSync} from 'node:fs'
import {homedir} from 'node:os'
import {join} from 'node:path'
import {setTimeout as wait} from 'node:timers/promises'

export const routeFile = join(homedir(),'Library/Application Support/MuseMacBridgeGateway/route')
async function activateMuse(){
  execFileSync('/usr/bin/open',['-a','Muse'],{timeout:4000,stdio:'ignore'})
  await wait(600)
}
export function createGateway({binary, ax, get, put, log=()=>{}, route=routeFile,focus=activateMuse}) {
  const current=()=>{try{return readFileSync(route,'utf8').trim()==='relay'}catch{return false}}
  function select(useRelay){
    const tmp=route+'.'+process.pid
    writeFileSync(tmp,useRelay?'relay':'legacy',{mode:0o600})
    renameSync(tmp,route)
    log('gateway selected',useRelay?'0.1.2':'legacy')
  }
  function invoke(op,rows,text){
    const cursor=op==='ping'?undefined:JSON.parse(get('mainCursor')||'[]')
    const input=JSON.stringify({op,rows,cursor,text})
    if(Buffer.byteLength(input)>4194304)throw Error('oversize')
    const result=spawnSync(binary,['--gateway'],{
      input,encoding:'utf8',maxBuffer:4194304,timeout:6000,
      stdio:['pipe','pipe','ignore'],env:{PATH:'/usr/bin:/bin',LANG:'en_US.UTF-8'}
    })
    if(result.error||result.status!==0)throw Error('worker')
    let out
    try{out=JSON.parse(result.stdout)}catch{throw Error('worker')}
    if(!out.ok)throw Error(out.error||'worker')
    return out
  }
  function view(rows){
    // Exclude sidebar, account information and unrelated windows from IPC.
    const threads=rows.filter(r=>r.r==='AXGroup'&&r.AXTitle==='Chat thread')
    const inputs=rows.filter(r=>r.r==='AXTextArea'&&r.AXTitle==='Message')
    if(threads.length!==1||inputs.length!==1||rows.length>=1600)throw Error('window')
    return rows.filter(r=>r.p===threads[0].p||r.p.startsWith(threads[0].p+'.')||
      r.p===inputs[0].p||r.p.startsWith(inputs[0].p+'.')||
      (r.r==='AXButton'&&['Main chat','Send','Stop','Stop generating','Stop responding'].includes(r.AXTitle)))
      .map(({p,r,AXValue,AXTitle,AXPlaceholderValue,enabled})=>({p,r,AXValue,AXTitle,AXPlaceholderValue,enabled}))
  }
  function probe(){
    if(invoke('ping').version!=='0.1.2')throw Error('worker')
    const rows=view(ax().rows)
    invoke('check',rows)
    return invoke('scan',rows)
  }
  function scan(rows){
    if(!current())return null
    if(rows.some(r=>r.r==='AXButton'&&['Stop','Stop generating','Stop responding'].includes(r.AXTitle)))throw Error('busy')
    try{return invoke('scan',view(rows))}
    catch(e){
      if(e.message==='worker'){select(false);return null}
      throw e
    }
  }
  async function submit(text,id){
    if(get('relayClaim')===id||get('relayClaims')&&JSON.parse(get('relayClaims')).includes(id))throw Error('uncertain')
    await focus()
    const check=invoke('prepare',view(ax().rows),text)
    if(check.text!==text||!current())throw Error('verify')
    const claims=JSON.parse(get('relayClaims')||'[]')
    if(claims.includes(id))throw Error('uncertain')
    put('relayClaims',JSON.stringify([...claims.slice(-63),id]))
    const type=ax('type',{role:'AXTextArea',id:'',path:check.path,expected:'',value:check.text})
    if(type.type!==0)throw Error('type')
    await wait(400)
    const verified=invoke('confirm',view(ax().rows),text)
    if(!current())throw Error('changed')
    const press=ax('press',{path:verified.path,role:'AXButton',id:'',label:'Send'})
    if(press.press!==0)throw Error('uncertain')
    log('gateway submitted','0.1.2')
  }
  async function handle(parts,id,send){
    const single=parts.length===1&&typeof parts[0].text==='string'
    const command=single?parts[0].text.trim():''
    if(command==='/旧版'){
      select(false);put('desktopMode','muse')
      await send('已切回旧版 Muse。微信绑定不变。');return true
    }
    if(command==='/版本'){
      await send(current()?'正在使用新版 MuseMacBridge 0.1.2，可发 /旧版 切回。':
        (get('desktopMode')==='muse'?'正在使用旧版 Muse。':'正在使用 Codex。')+' 发送 /新版 切换。')
      return true
    }
    if(command==='/codex'||command==='/muse'||command.startsWith('/muse ')){
      if(current())select(false)
      return false
    }
    const enter=/^\/新版(?:\s|$)/.test(command)
    if(enter){
      try{probe();put('desktopMode','muse');select(true)}
      catch{await send('新版尚未就绪。请检查 Muse 主聊天和草稿，发 /版本 查看状态。');return true}
      if(command==='/新版'){await send('已切到新版 0.1.2。直接发文字即可，发 /旧版 随时切回。');return true}
    }
    if(!current())return false
    if(!single){await send('新版只支持单行文字，这条消息未转发。');return true}
    const text=enter?command.slice(3).trim():parts[0].text
    try{await submit(text,id)}
    catch(e){
      if(e.message==='worker')select(false)
      log('gateway submit stopped',e.message==='worker'?'worker unavailable':'check Muse')
      const reason=({draft:'Muse 有草稿，已保留。',busy:'Muse 正忙，请稍后再发。',thread:'请切回 Main Chat。',tooLong:'请缩短文字。',worker:'新版不可用，已切回旧版。'})[e.message]
      await send((reason||'未能确认提交结果，请查看 Muse。')+' 本条不会自动重发。发送 /旧版 可切回。')
    }
    return true
  }
  return {handle,probe,scan,current,select}
}
