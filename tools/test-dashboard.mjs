import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdir,mkdtemp,readFile,rm} from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {setTimeout as delay} from 'node:timers/promises';

const root = fileURLToPath(new URL('../',import.meta.url));
const scratch = path.join(root,'.development','dashboard-tests');
await mkdir(scratch,{recursive:true});
// The dashboard service is the target of this integration test.
const profile = await mkdtemp(path.join(scratch,'edge-'));
const executable=process.env.HRPRO_TEST_BROWSER ?? path.join(process.env['ProgramFiles(x86)'],'Microsoft','Edge','Application','msedge.exe');
const browser=spawn(executable,['--headless=new','--edge-skip-compat-layer-relaunch','--disable-gpu','--no-first-run','--disable-extensions',
  '--disable-background-networking','--disable-sync','--remote-debugging-port=0','--user-data-dir='+profile,'http://127.0.0.1:8787/'],
  {stdio:'ignore',windowsHide:true});
const stopped=once(browser,'exit');
let socket,control;
async function until(check,description){
  const end=Date.now()+20000;
  while(Date.now()<end){
    const value=await check();
    if(value)return value;
    await delay(150);
  }
  throw Error('Timed out waiting for '+description);
}
try{
  const port=await until(async()=>{try{return (await readFile(path.join(profile,'DevToolsActivePort'),'utf8')).split(/\r?\n/)[0];}
    catch(error){if(!['ENOENT','EBUSY','EPERM'].includes(error.code))throw error;}},'the test browser');
  const endpoint=await (await fetch('http://127.0.0.1:'+port+'/json/version')).json();
  control=new WebSocket(endpoint.webSocketDebuggerUrl);
  await new Promise((resolve,reject)=>{control.addEventListener('open',resolve,{once:true});control.addEventListener('error',reject,{once:true});});
  const target=await until(async()=> (await (await fetch('http://127.0.0.1:'+port+'/json/list')).json())
    .find(t=>t.type==='page'&&t.url==='http://127.0.0.1:8787/'),'the dashboard tab');
  socket=new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve,reject)=>{socket.addEventListener('open',resolve,{once:true});socket.addEventListener('error',reject,{once:true});});
  let serial=0;
  const evaluate=async expression=>{
    const id=++serial;
    const result=new Promise((resolve,reject)=>{
      const timer=setTimeout(()=>{socket.removeEventListener('message',handler);reject(Error('Browser evaluation timed out'));},5000);
      function handler(e){
        const response=JSON.parse(e.data);
        if(response.id!==id)return;
        clearTimeout(timer);socket.removeEventListener('message',handler);
        if(response.error||response.result?.exceptionDetails)reject(Error('Browser evaluation failed'));
        else resolve(response.result.result.value);
      }
      socket.addEventListener('message',handler);
    });
    socket.send(JSON.stringify({id,method:'Runtime.evaluate',params:{expression,returnByValue:true}}));
    return result;
  };
  await until(()=>evaluate("document.querySelectorAll('#modules details').length===30"),'the thirty module cards');
  const source=await (await fetch('http://127.0.0.1:8787/project_status.json')).json();
  assert.equal(await evaluate("document.getElementById('percent').textContent"),source.percent+'%');
  await evaluate("document.querySelectorAll('#modules summary')[1].click()");
  const requirements=await (await fetch('http://127.0.0.1:8787/modules/02.json')).json();
  await until(()=>evaluate("document.querySelector('#modules details[open] ol').children.length==="+requirements.length),'company requirements');
  assert.ok(await evaluate("document.querySelector('#modules details[open]').textContent.includes('الرقم المالي')"));
  const refreshed=await evaluate("performance.getEntriesByName(location.origin+'/project_status.json').length");
  await until(()=>evaluate("performance.getEntriesByName(location.origin+'/project_status.json').length>"+refreshed),'an automatic refresh');
  assert.equal(await evaluate("document.querySelectorAll('#modules details[open] ol li').length"),requirements.length);
  console.log('Browser verified all 30 cards, progress, company drill-down and an automatic refresh preserving the open card.');
}finally{
  if(control?.readyState===WebSocket.OPEN) {
    const closed=new Promise(resolve=>control.addEventListener('close',resolve,{once:true}));
    control.send(JSON.stringify({id:1000000,method:'Browser.close'}));
    await Promise.race([closed,delay(2500)]);
  }
  socket?.close();control?.close();
  if(browser.exitCode===null && browser.signalCode===null) browser.kill();
  await stopped;
  // Only this invocation's freshly created browser profile is removed.
  if(path.dirname(profile)===scratch) await rm(profile,{recursive:true,force:true,maxRetries:8,retryDelay:250});
}
