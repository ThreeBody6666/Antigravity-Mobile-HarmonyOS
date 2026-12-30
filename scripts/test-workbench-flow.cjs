'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {stripTypeScriptTypes} = require('node:module');
async function importPure(relative){let s=fs.readFileSync(path.resolve(__dirname,'../feature/hish_main/src/main/ets/'+relative),'utf8');s=s.replace(/^import .*;\r?\n/gm,'');return import('data:text/javascript;base64,'+Buffer.from(stripTypeScriptTypes(s,{mode:'strip'})).toString('base64'));}
const source = fs.readFileSync(path.resolve(__dirname,'../feature/hish_main/src/main/ets/model/WorkbenchFlow.ets'),'utf8');
const flow = import('data:text/javascript;base64,'+Buffer.from(stripTypeScriptTypes(source,{mode:'strip'})).toString('base64'));
const idle = {vm:'RUNNING',ready:false,busy:false,responding:false,cancelling:false,hasAuth:false,draft:''};

test('composer: runtime, auth, ready, busy and stop have distinct actions', async () => {
 const {composerButton} = await flow;
 const cases = [
   [{vm:''},'prepare','设置官方引擎',true], [{vm:'ABNORMAL',draft:'x'},'prepare','检查官方引擎',true],
   [{draft:' '},'connect','连接本机',true], [{draft:'一条草稿'},'connectSend','连接并发送',true],
   [{ready:true,draft:' '},'send','发送',false], [{ready:true,draft:'有文字'},'send','发送',true],
   [{hasAuth:true,draft:'x'},'login','选择登录方式',true], [{busy:true,hasAuth:true},'wait','处理中…',false],
   [{responding:true,busy:true},'stop','停止',true], [{responding:true,cancelling:true},'stop','正在停止',false]
 ];
 for(const [changes,action,label,enabled] of cases) assert.deepEqual(composerButton({...idle,...changes}),{action,label,enabled});
});

test('draft: explicitly authorized revision can be consumed exactly once', async()=>{
 const {DraftSendIntent} = await flow, intent=new DraftSendIntent();
 const k=intent.arm('我的草稿🙂'); assert.equal(intent.consume(k,'我的草稿🙂',true),true);
 assert.equal(intent.consume(k,'我的草稿🙂',true),false);
 assert.equal(intent.consume(0,'我的草稿🙂',true),false);
});

test('draft: edit, restored text, navigation, auth or disconnect cannot send later',async()=>{
 const {DraftSendIntent}=await flow;
 for(const reason of ['edit-and-restore','tab','history','background','disconnect']){
   const i=new DraftSendIntent(),key=i.arm('original');i.invalidate();assert.equal(i.consume(key,'original',true),false,reason);
 }
 const i=new DraftSendIntent(),key=i.arm('before');assert.equal(i.consume(key,'after',true),false);
 const auth=i.arm('after');assert.equal(i.consume(auth,'after',false),false);assert.equal(i.consume(auth,'after',true),false);
});

test('draft: delayed completion of a prior socket leaves the new send intent intact',async()=>{
 const {DraftSendIntent}=await flow, i=new DraftSendIntent();const old=i.arm('old'),now=i.arm('new');
 assert.equal(i.consume(old,'new',true),false);assert.equal(i.consume(now,'new',true),true);
});

test('navigation: phone tabs and wide rail use the same three indices',async()=>{
 const {workbenchIndex,workbenchScene}=await flow;
 ['home','chat','workspace','terminal'].forEach((scene,n)=>{assert.equal(workbenchScene(n),scene);assert.equal(workbenchIndex(scene),n);});
 assert.equal(workbenchScene(-1),'home');assert.equal(workbenchIndex('secondary'),0);
});

test('workflow: a step stays a draft until an explicit send on that exact text succeeds',async()=>{
 const {DraftSendIntent}=await flow;
 const c=await importPure('model/StudioCatalog.ets');
 const wf=c.studioTemplates().find(x=>x.kind==='workflow');
 const intent=new DraftSendIntent();
 let pos=0,sent=false;
 const draft=c.renderStep(wf,pos,'任务材料');
 assert.equal(sent,false,'loading a step never sends it');
 assert.equal(intent.consume(0,draft,true),false,'no click means no send');
 const stale=intent.arm(draft);
 assert.equal(intent.consume(stale,draft+' 已修改',true),false,'an edit after the click cancels it');
 const ticket=intent.arm(draft);
 assert.equal(intent.consume(ticket,draft,true),true,'the click on this exact draft authorizes one send');
 sent=true;pos+=1;
 assert.equal(pos,1,'the run advances only after that send succeeded');
 assert.match(c.renderStep(wf,pos,'任务材料'),/2\/3/);
 assert.equal(intent.consume(ticket,draft,true),false,'one click authorizes one send only');
 assert.equal(c.renderStep(wf,pos,'任务材料').startsWith('工作流「'),true,'the next step is still only draft text');
});
