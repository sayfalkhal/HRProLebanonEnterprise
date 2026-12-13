import {spawn} from 'node:child_process';
import {setTimeout as delay} from 'node:timers/promises';
import {fileURLToPath} from 'node:url';

const origin = 'http://127.0.0.1:8787';
const root = fileURLToPath(new URL('../',import.meta.url));
async function available() {
  let response;
  try {
    response = await fetch(origin+'/project_status.json',{signal:AbortSignal.timeout(2500)});
  } catch (error) {
    if(error.cause?.code==='ECONNREFUSED') return false;
    throw error;
  }
  const state=await response.json();
  if (!response.ok || state.modules?.length!==30 || !Array.isArray(state.tasks) || !state.updatedAt) {
    throw Error('Another service is using the dashboard address.');
  }
  return true;
}
if (!await available()) {
  const server=spawn(process.execPath,['tools/tracking.mjs','serve','8787'],
    {cwd:root,detached:true,windowsHide:true,stdio:'ignore'});
  server.unref();
  let ready=false;
  for(let attempt=0;attempt<30&&!ready;attempt++) { await delay(200);ready=await available(); }
  if(!ready) throw Error('The local dashboard could not start.');
}
if(!process.argv.includes('--no-open')) {
  const browser=spawn('rundll32.exe',['url.dll,FileProtocolHandler',origin],
    {detached:true,stdio:'ignore',windowsHide:true});
  browser.unref();
}
console.log(origin);
