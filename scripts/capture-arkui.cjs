'use strict';
const path = require('node:path');
const fs = require('node:fs');
const net = require('node:net');
const {spawn} = require('node:child_process');
const {once} = require('node:events');
const {setTimeout: delay} = require('node:timers/promises');
const [device='phone', scene='Index', moduleArg='product/phone', outDir='artifacts/qa/ui', colour='light'] = process.argv.slice(2);
if(!/^(phone|tablet)$/.test(device) || !/^[A-Za-z][A-Za-z0-9]*$/.test(scene) || !/^(light|dark)$/.test(colour)) throw Error('Unexpected preview options');
const root=process.cwd(), out=path.resolve(root,outDir), mod=path.resolve(root,moduleArg), artifacts=path.join(mod,'build/default/intermediates');
const sdk=process.env.AG_PREVIEW_SDK || 'D:/AI/ohos-toolchain/deveco/studio/sdk/default';
const bin=path.resolve(sdk,'openharmony/previewer/common/bin');
const tag='antig_'+process.pid+'_'+Date.now().toString(36), pipe='\\\\.\\pipe\\';
const servers=[],clients=new Set(); let cmdSocket;let child,web,closing=false,exited=false,packets=0,lastFrame,stableSince=0,log='',netDetail='';
const defaultSize=device==='phone'?[1080,2340]:[2560,1600];
const [w,h]=process.env.AG_PREVIEW_SIZE ? process.env.AG_PREVIEW_SIZE.split('x').map(Number) : defaultSize;
const density=Number(process.env.AG_PREVIEW_DPI || (device==='tablet'?360:480));
if (![w,h].every(n=>Number.isSafeInteger(n)&&n>=320&&n<=4096) || !Number.isInteger(density) || density<120 || density>640) throw Error('Invalid viewport or density');
const route=process.argv[7] || 'chat';
if (!['home','desk-new','desk-settings','chat','workspace','terminal','extensions','history','models','official','theme1','theme2','history-back','draft-return','new-draft','keep-draft','prepare','settings','settings-back'].includes(route)) throw Error('Unknown workbench surface');
const file=path.join(out,device+'-'+route+'-'+colour), platform=process.env.AG_PREVIEW_PLATFORM || device;
fs.mkdirSync(out,{recursive:true});
function wsConnect(addr){const c=new WebSocket(addr);c.binaryType='arraybuffer';c.addEventListener('message',(ev)=>{if(typeof ev.data==='string'){netDetail=ev.data.slice(0,180);return;}const v=Buffer.from(ev.data);packets++;const jpg=v.indexOf(Buffer.from([255,216,255]));const png=v.indexOf(Buffer.from([137,80,78,71,13,10,26,10]));let body,ext;
  if(jpg>=0&&jpg<128){const end=v.lastIndexOf(Buffer.from([255,217]));if(end<=jpg)return;body=v.subarray(jpg,end+2);ext='jpg';}else if(png>=0&&png<128){body=v.subarray(png);ext='png';}else return;
  if(body.length>3500){lastFrame={body:Buffer.from(body),ext};if(!stableSince)stableSince=Date.now();}
});return new Promise(resolve=>{let complete=false;const finish=(v)=>{if(complete)return;complete=true;clearTimeout(tm);if(!v)try{c.close();}catch{}resolve(v);};const tm=setTimeout(()=>finish(null),1000);c.addEventListener('open',()=>finish(c),{once:true});c.addEventListener('error',()=>finish(null),{once:true});c.addEventListener('close',()=>finish(null),{once:true});});}
async function main(){
 const temp=net.createServer();temp.listen(0,'127.0.0.1');await once(temp,'listening');const port=temp.address().port;await new Promise(resolve=>temp.close(resolve));
 for(const n of [tag+'_commandPipe',tag+'_trace',tag+'_trace_tracePipe']){const s=net.createServer(c=>{clients.add(c);if(n===tag+'_commandPipe')cmdSocket=c;c.on('data',()=>{});c.on('error',()=>{});c.on('close',()=>clients.delete(c));});s.listen(pipe+n);await once(s,'listening');servers.push(s);}
 const args=['-j',path.join(artifacts,'loader_out/default/ets'),'-url','pages/'+scene,'-pages','main_pages','-arp',path.join(artifacts,'res/default'),'-ljPath',path.join(artifacts,'loader/default/loader.json'),'-n',process.env.AG_PREVIEW_MODULE || 'phone','-av','ACE_2_0','-pm','Stage','-refresh','full','-projectID','8821301','-ts',tag+'_trace','-s',tag,'-device',platform,'-shape','rect','-sd',String(density),'-or',String(w),String(h),'-cr',String(w),String(h),'-l','zh_CN','-cm',colour,'-o',w>h?'landscape':'portrait','-lws',String(port),'-cpm','false','-hsp',path.resolve(sdk,'hms/previewer')];
 child=spawn(path.join(bin,'Previewer.exe'),args,{cwd:bin,windowsHide:true,stdio:['ignore','pipe','pipe']});child.on('error',e=>{exited=true;log+=e.message;});child.on('exit',(code)=>{exited=true;log+='\nPREVIEW_EXIT='+code+'\n';});for(const stream of [child.stdout,child.stderr])stream.on('data',b=>{if(log.length<900000)log+=b.toString('utf8');});
 const until=Date.now()+21000;
 while(Date.now()<until&&!exited&&!web){await delay(120);web=await wsConnect('ws://127.0.0.1:'+port+'/');}
 while(Date.now()<until&&!exited&&(!lastFrame||Date.now()-stableSince<1700))await delay(120);
 if(!lastFrame)throw Error('No native preview frame; websocket='+!!web+' packets='+packets+' event='+netDetail);
 async function tap(x,y) {
   if (!cmdSocket || cmdSocket.destroyed) throw Error('No Previewer interaction pipe');
   const baseline = packets;
   for (const command of ['MousePress','MouseRelease']) {
     const frame=JSON.stringify({version:'1.0.1',command,type:'action',args:{x,y}});
     await new Promise((resolve,reject)=>cmdSocket.write(frame,e=>e?reject(e):resolve()));
     await delay(120);
   }
   const deadline=Date.now()+3000;
   while(packets===baseline && !exited && Date.now()<deadline) await delay(100);
   if(packets===baseline) throw Error('No frame change on input at '+x+','+y);
   await delay(800);
 }
 if (/Ace: Error message: the requested module|\[LoadJSPandaFile\] load hsp failed/i.test(log)) throw Error('Page module did not load; rejecting error frame');
 const scale=density/160;
 const vpx=n=>Math.round(n*scale);
 const wide=w/scale>=720;
 let current='chat';
 async function go(key){
   const i=['home','chat','workspace','terminal'].indexOf(key);
   if(wide){
     const ys={home:70,chat:118,workspace:166,terminal:214,history:290};
     await tap(vpx(70),vpx(ys[key]));
   } else if(i!==-1) await tap(Math.round(w*(i+0.5)/4),h-vpx(56));
   else if(key==='history') await tap(w-vpx(current==='chat'?278:24),vpx(24));
   if(i!==-1)current=key;
 }
 if(route==='desk-new') await tap(vpx(65),vpx(312));
 if(route==='desk-settings') await tap(w-vpx(40),vpx(32));
 if(['chat','workspace','terminal','history'].includes(route)) await go(route);
  if(route==='theme1'||route==='theme2'){
    if(wide) throw Error('Theme switching is calibrated on the narrow phone profile');
    const taps=route==='theme1'?1:2;
    for(let i=0;i<taps;i++) await tap(w-vpx(76),vpx(32));
  }
 if(route==='models'||route==='official'){
   if(wide) throw Error('Account and model flows use the narrow phone profile for calibration');
   await tap(vpx(240),vpx(24));
   if(route==='official') await tap(vpx(180),vpx(231));
 }
 if(route==='settings'||route==='settings-back'){
   await go('workspace');
   await tap(wide?Math.round(w*0.64):vpx(135),vpx(418));
   if(route==='settings-back') await tap(wide?vpx(252):vpx(26),vpx(24));
 }
 if(route==='history-back'){
   await go('workspace');await go('history');await tap(wide?vpx(252):vpx(26),vpx(24));
 }
 if(route==='draft-return'||route==='new-draft'||route==='keep-draft'||route==='prepare'){
   if(wide)throw Error('Use the narrow phone profile for the draft flow');
   // Fill, do not generate or send a model message. Tap positions are logical vp.
   await tap(vpx(112),vpx(272));
   if(route==='draft-return') fs.writeFileSync(path.join(out,device+'-draft-before-'+colour+'.'+lastFrame.ext),lastFrame.body);
   if(route==='new-draft'||route==='keep-draft') {
     await tap(w-vpx(24),vpx(24));
     if(route==='keep-draft') await tap(Math.round(w*0.32),Math.round(h*0.555));
   }
   else {
     await tap(w-vpx(55),h-vpx(96));
     if(route==='draft-return') {
       fs.writeFileSync(path.join(out,device+'-prepare-'+colour+'.'+lastFrame.ext),lastFrame.body);
       await tap(w-vpx(48),vpx(80));
     }
   }
 }
 if (/Ace: Error message:|\[LoadJSPandaFile\] load hsp failed/i.test(log)) throw Error('Native UI reported a page error');
 fs.writeFileSync(file+'.'+lastFrame.ext,lastFrame.body);console.log(JSON.stringify({device,scene,colour,size:[w,h],bytes:lastFrame.body.length,packets,file:file+'.'+lastFrame.ext}));
}
main().catch(e=>{process.exitCode=1;console.error(e.message);}).finally(async()=>{
 closing=true;if(web)try{web.close();}catch{}for(const c of clients)c.destroy();for(const s of servers)s.close();if(child&&!exited)child.kill();
 await delay(180);fs.writeFileSync(file+'.log',log);if(process.exitCode){console.error(log.split(/\r?\n/).filter(l=>/FATAL|not find|not exist|[Ee]rror:|[Ee]xception|Crash Info|PREVIEW_EXIT|LoadPage|Failed to load/.test(l)&&!l.includes('socket is null')).slice(-15).join('\n').slice(-2600));}
});
