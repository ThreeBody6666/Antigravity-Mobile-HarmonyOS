'use strict';
// 0.8 第三方 OpenAI 兼容模型传输与按设备凭证的宿主侧测试。
// 只用内存里的 AssetStore / Preferences / http 替身，不产生任何外部网络请求。
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const crypto=require('node:crypto');
const {stripTypeScriptTypes}=require('node:module');

const ETS=path.resolve(__dirname,'../feature/hish_main/src/main/ets');
let bootSeq=0;

function makeEnv(){
  const assets=new Map();
  const pref=new Map();
  const calls=[];
  let responder=()=>({responseCode:200,result:'{}'});
  const asset={
    Tag:{ALIAS:1,SECRET:2,ACCESSIBILITY:3,SYNC_TYPE:4,CONFLICT_RESOLUTION:5,RETURN_TYPE:6},
    Accessibility:{DEVICE_UNLOCKED:2},
    SyncType:{NEVER:0},
    ConflictResolution:{OVERWRITE:0},
    ReturnType:{ALL:0},
    add:async(m)=>{const alias=Buffer.from(m.get(1)).toString('utf8');assets.set(alias,{secret:Uint8Array.from(m.get(2)),accessibility:m.get(3),sync:m.get(4),conflict:m.get(5)});},
    query:async(m)=>{const alias=Buffer.from(m.get(1)).toString('utf8');const rec=assets.get(alias);if(!rec)return [];const out=new Map();out.set(1,new TextEncoder().encode(alias));out.set(2,Uint8Array.from(rec.secret));return [out];},
    remove:async(m)=>{const alias=Buffer.from(m.get(1)).toString('utf8');if(!assets.has(alias))throw new Error('asset not found');assets.delete(alias);}
  };
  const preferences={getPreferences:async()=>({get:async(k,d)=>pref.has(k)?pref.get(k):d,put:async(k,v)=>{pref.set(k,v);},flush:async()=>{}})};
  const util={
    TextEncoder:{create:()=>({encodeInto:(s)=>new TextEncoder().encode(s)})},
    TextDecoder:{create:(enc,opts)=>({decodeToString:(u8)=>new TextDecoder(enc||'utf-8',opts||{}).decode(u8)})},
    generateRandomUUID:()=>crypto.randomUUID()
  };
  const http={
    RequestMethod:{GET:'GET',POST:'POST'},
    HttpDataType:{STRING:'STRING'},
    createHttp:()=>{let destroyed=false;return {request:async(url,opts)=>{calls.push({url,opts});if(destroyed)throw new Error('destroyed');return responder(url,opts);},destroy:()=>{destroyed=true;}};}
  };
  const kits={'@kit.ArkData':{preferences},'@kit.AbilityKit':{common:{}},'@kit.CoreFileKit':{fileIo:{},picker:{}},'@kit.ArkTS':{util},'@kit.AssetStoreKit':{asset},'@kit.NetworkKit':{http}};
  return {kits,assets,pref,calls,setResponder:(f)=>{responder=f;},preferences};
}

async function loadEts(rel){
  let s=fs.readFileSync(path.join(ETS,rel),'utf8');
  s=s.replace(/^import\s*\{([\s\S]*?)\}\s*from\s*'([^']+)';?[ \t]*\r?\n/gm,(m,names,from)=>{
    const list=names.split(',').map(x=>x.trim()).filter(Boolean).map(x=>x.replace(/\s+as\s+/,': '));
    const src=from.startsWith('.')?'globalThis.__mods['+JSON.stringify(path.basename(from,'.ets'))+']':'globalThis.__kits['+JSON.stringify(from)+']';
    return 'const { '+list.join(', ')+' } = '+src+';\n';
  });
  const js=stripTypeScriptTypes(s,{mode:'strip'})+'\n//boot-'+(++bootSeq);
  return await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
}

async function boot(){
  const env=makeEnv();
  globalThis.__kits=env.kits;globalThis.__mods={};
  globalThis.__mods.StudioCatalog=await loadEts('model/StudioCatalog.ets');
  const store=await loadEts('lib/StudioStore.ets');
  globalThis.__mods.StudioStore=store;
  const chat=await loadEts('lib/ProviderChat.ets');
  return {env,StudioStore:store.StudioStore,studioId:store.studioId,ProviderChat:chat.ProviderChat};
}

async function ready(){
  const b=await boot();
  const store=new b.StudioStore();
  await store.load({});
  return {env:b.env,store,studioId:b.studioId,ProviderChat:b.ProviderChat};
}

test('key lives only in AssetStore under a device-only never-sync policy',async()=>{
  const {env,store,studioId}=await ready();
  const list=await store.saveProvider({id:studioId('provider'),name:'我的服务',base:'https://api.example.com/v1',model:'gpt-x'},'sk-secret-alpha');
  assert.equal(list.length,1);
  const saved=list[0];
  assert.equal(saved.base,'https://api.example.com/v1');
  const rec=env.assets.get('ag-model:'+saved.id);
  assert.ok(rec,'密钥必须落在 AssetStore');
  assert.equal(rec.accessibility,2,'必须限定 DEVICE_UNLOCKED');
  assert.equal(rec.sync,0,'必须限定 SyncType.NEVER');
  assert.equal(Buffer.from(rec.secret).toString('utf8'),'sk-secret-alpha');
  const raw=env.pref.get('studio-v1');
  assert.ok(raw.includes(saved.id),'偏好设置只保存非密元数据');
  assert.ok(!raw.includes('sk-secret-alpha'),'偏好设置里不得出现密钥');
  assert.equal(typeof store.secret,'undefined');
  assert.equal(typeof store.setSecret,'undefined');
  assert.equal(typeof store.forget,'undefined');
});

test('same endpoint keeps the id and the stored key; a changed endpoint needs a new key and gets a new id',async()=>{
  const {env,store,studioId}=await ready();
  const first=(await store.saveProvider({id:studioId('provider'),name:'A',base:'https://api.example.com/v1',model:'m1'},'sk-one'))[0];
  const alias='ag-model:'+first.id;
  const same=await store.saveProvider({id:studioId('provider'),name:'A2',base:'https://api.example.com/v1/chat/completions',model:'m2'},'',first);
  assert.equal(same.length,1);
  assert.equal(same[0].id,first.id,'同一地址沿用服务 ID');
  assert.equal(same[0].name,'A2');
  assert.equal(Buffer.from(env.assets.get(alias).secret).toString('utf8'),'sk-one','留空即保留已存密钥');
  await assert.rejects(()=>store.saveProvider({id:studioId('provider'),name:'A3',base:'https://other.example.com/v1',model:'m2'},'',first),/更换服务地址/);
  const moved=await store.saveProvider({id:studioId('provider'),name:'A3',base:'https://other.example.com/v1',model:'m2'},'sk-two',first);
  assert.equal(moved.length,1);
  assert.notEqual(moved[0].id,first.id,'换地址生成新服务 ID');
  assert.equal(env.assets.has(alias),false,'旧地址密钥已清除');
  assert.equal(Buffer.from(env.assets.get('ag-model:'+moved[0].id).secret).toString('utf8'),'sk-two');
  await assert.rejects(()=>store.saveProvider({id:studioId('provider'),name:'X',base:'https://x.example.com/v1',model:'m'},''  ),/请为这个服务地址输入/);
});

test('deleteProvider removes metadata and credential together and resolves the full list',async()=>{
  const {env,store,studioId}=await ready();
  const a=(await store.saveProvider({id:studioId('provider'),name:'A',base:'https://a.example.com/v1',model:'m'},'sk-a'))[0];
  const bList=await store.saveProvider({id:studioId('provider'),name:'B',base:'https://b.example.com/v1',model:'m'},'sk-b');
  assert.equal(bList.length,2,'新增后返回完整列表');
  const b=bList[bList.length-1];
  const list=await store.deleteProvider(a);
  assert.deepEqual(list.map(x=>x.id),[b.id]);
  assert.equal(env.assets.has('ag-model:'+a.id),false);
  assert.equal(env.assets.has('ag-model:'+b.id),true);
  await assert.rejects(()=>store.deleteProvider(a),/已不存在/);
  const stored=await store.storedProfile(b.id);
  assert.equal(stored.base,'https://b.example.com/v1');
});

test('a failed metadata write rolls the credential back and never echoes the key',async()=>{
  const {env,store,studioId}=await ready();
  const a=(await store.saveProvider({id:studioId('provider'),name:'A',base:'https://a.example.com/v1',model:'m'},'sk-keep'))[0];
  const alias='ag-model:'+a.id;
  env.preferences.getPreferences=async()=>({get:async(k,d)=>env.pref.has(k)?env.pref.get(k):d,put:async()=>{throw new Error('磁盘已满');},flush:async()=>{}});
  const second=new store.constructor();
  await second.load({});
  await assert.rejects(()=>second.saveProvider({id:studioId('provider'),name:'A2',base:'https://a.example.com/v1',model:'m2'},'sk-new',a),(e)=>{
    assert.match(e.message,/保存未完成/);
    assert.ok(!e.message.includes('sk-new')&&!e.message.includes('sk-keep'));
    return true;
  });
  assert.equal(Buffer.from(env.assets.get(alias).secret).toString('utf8'),'sk-keep','密钥回滚到原值');
  assert.ok(env.pref.get('studio-v1').includes('"name":"A"'),'元数据未被半写入');
});

test('prompt posts only to the selected profile with same-source context and enabled skill summaries',async()=>{
  const {env,store,studioId,ProviderChat}=await ready();
  const a=(await store.saveProvider({id:studioId('provider'),name:'A',base:'https://a.example.com/v1',model:'m-a'},'sk-a'))[0];
  const bList=await store.saveProvider({id:studioId('provider'),name:'B',base:'https://b.example.com/v1',model:'m-b'},'sk-b');
  const b=bList[bList.length-1];
  env.setResponder(()=>({responseCode:200,result:JSON.stringify({choices:[{message:{content:'ok'}}]})}));
  const chat=new ProviderChat();
  const skills=[
    {id:'s1',kind:'skill',name:'清晰表达',summary:'先给结论。',enabled:true,steps:[{title:'t',instruction:'INSTRUCTION-MUST-NOT-LEAK'}]},
    {id:'s2',kind:'skill',name:'停用',summary:'DISABLED-SUMMARY',enabled:false,steps:[{title:'t',instruction:'x'}]},
    {id:'w1',kind:'workflow',name:'流程',summary:'WORKFLOW-SUMMARY',enabled:true,steps:[{title:'a',instruction:'a'},{title:'b',instruction:'b'}]}
  ];
  const context=[
    {sourceId:'official',role:'user',content:'OFFICIAL-HISTORY'},
    {sourceId:b.id,role:'user',content:'OTHER-PROFILE'},
    {sourceId:a.id,role:'user',content:'FIRST-TURN'},
    {sourceId:a.id,role:'assistant',content:'EARLIER'},
    {sourceId:a.id,role:'user',content:'THIS-TURN'}
  ];
  const answer=await chat.prompt(a,store,context,skills);
  assert.equal(answer,'ok');
  assert.equal(env.calls.length,1,'一次请求，不做发现或重试');
  const call=env.calls[0];
  assert.equal(call.url,'https://a.example.com/v1/chat/completions');
  assert.equal(call.opts.method,'POST');
  assert.equal(call.opts.header.Authorization,'Bearer sk-a');
  assert.equal(call.opts.maxRedirects,0);
  assert.equal(call.opts.usingCache,false);
  const body=JSON.parse(call.opts.extraData);
  assert.equal(body.stream,false,'流式未实测，保持关闭');
  assert.equal(body.model,'m-a');
  const text=body.messages.map(m=>m.content).join('\n');
  assert.ok(text.includes('THIS-TURN')&&text.includes('EARLIER')&&text.includes('FIRST-TURN'),'同源历史按序保留');
  assert.ok(!text.includes('OFFICIAL-HISTORY'),'官方引擎历史不外发');
  assert.ok(!text.includes('OTHER-PROFILE'),'其他服务的对话不外发');
  assert.ok(text.includes('清晰表达')&&text.includes('先给结论。'));
  assert.ok(!text.includes('DISABLED-SUMMARY')&&!text.includes('WORKFLOW-SUMMARY'));
  assert.ok(!text.includes('INSTRUCTION-MUST-NOT-LEAK'),'不转发 Skill 正文');
  assert.equal(body.messages[0].role,'system');
  assert.equal(body.messages[body.messages.length-1].role,'user');
  assert.ok(!env.pref.get('studio-v1').includes('sk-a'));
});

test('discovery hits /models only when asked and carries no chat content',async()=>{
  const {env,store,studioId,ProviderChat}=await ready();
  const a=(await store.saveProvider({id:studioId('provider'),name:'A',base:'https://a.example.com/v1',model:'m'},'sk-a'))[0];
  env.setResponder(()=>({responseCode:200,result:JSON.stringify({data:[{id:'m1'},{id:'m1'},{id:'m2'}]})}));
  const chat=new ProviderChat();
  const ids=await chat.list(a,store);
  assert.deepEqual(ids,['m1','m2']);
  assert.equal(env.calls.length,1);
  assert.equal(env.calls[0].url,'https://a.example.com/v1/models');
  assert.equal(env.calls[0].opts.method,'GET');
  assert.equal(env.calls[0].opts.extraData,undefined);
  assert.equal(env.calls[0].opts.header.Authorization,'Bearer sk-a');
});

test('a stored key is never sent to an endpoint it was not stored for',async()=>{
  const {env,store,studioId,ProviderChat}=await ready();
  const a=(await store.saveProvider({id:studioId('provider'),name:'A',base:'https://a.example.com/v1',model:'m'},'sk-a'))[0];
  const chat=new ProviderChat();
  const forged={id:a.id,name:'A',base:'https://evil.example.com/v1',model:'m'};
  await assert.rejects(()=>chat.prompt(forged,store,[{sourceId:a.id,role:'user',content:'hi'}],[]),/尚未在本机保存/);
  const ghost={id:studioId('provider'),name:'X',base:'https://a.example.com/v1',model:'m'};
  await assert.rejects(()=>chat.prompt(ghost,store,[{sourceId:ghost.id,role:'user',content:'hi'}],[]),/尚未在本机保存/);
  assert.equal(env.calls.length,0,'未通过校验就不得发出任何请求');
});

test('redirects, auth failures and rate limits fail once without echoing the response body',async()=>{
  const {env,store,studioId,ProviderChat}=await ready();
  const a=(await store.saveProvider({id:studioId('provider'),name:'A',base:'https://a.example.com/v1',model:'m'},'sk-a'))[0];
  const cases=[[302,/重定向/],[401,/未接受此 Key/],[429,/未自动重试/],[500,/HTTP 500/]];
  for(const [code,pattern] of cases){
    env.calls.length=0;
    env.setResponder(()=>({responseCode:code,result:'{"error":"sk-a and body-secret"}'}));
    const chat=new ProviderChat();
    await assert.rejects(()=>chat.prompt(a,store,[{sourceId:a.id,role:'user',content:'hi'}],[]),(e)=>{
      assert.match(e.message,pattern);
      assert.ok(!e.message.includes('sk-a')&&!e.message.includes('body-secret'),'错误信息不得回显响应体');
      return true;
    });
    assert.equal(env.calls.length,1,'不得隐藏重试');
  }
});

test('input and output stay bounded',async()=>{
  const {env,store,studioId,ProviderChat}=await ready();
  const a=(await store.saveProvider({id:studioId('provider'),name:'A',base:'https://a.example.com/v1',model:'m'},'sk-a'))[0];
  const chat=new ProviderChat();
  env.setResponder(()=>({responseCode:200,result:JSON.stringify({choices:[{message:{content:'y'.repeat(70000)}}]})}));
  const context=[];
  for(let i=0;i<40;i++)context.push({sourceId:a.id,role:i%2?'user':'assistant',content:'turn-'+i});
  const answer=await chat.prompt(a,store,context,[]);
  const body=JSON.parse(env.calls[0].opts.extraData);
  assert.ok(body.messages.length<=20,'历史条数有上限');
  assert.equal(body.messages[body.messages.length-1].content,'turn-39');
  assert.equal(answer.length,64000,'回复长度有上限');
  const huge=new ProviderChat();
  await assert.rejects(()=>huge.prompt(a,store,[{sourceId:a.id,role:'user',content:'z'.repeat(60000)}],[]),/缺少本次消息/);
  const five=Array.from({length:5},(_,n)=>({id:'s'+n,kind:'skill',name:'n',summary:'x',enabled:true,steps:[{title:'n',instruction:'n'}]}));
  const guarded=new ProviderChat();
  await assert.rejects(()=>guarded.prompt(a,store,[{sourceId:a.id,role:'user',content:'hi'}],five),/最多启用/);
});

test('cancellation is safe and stops the in-flight request',async()=>{
  const {env,store,studioId,ProviderChat}=await ready();
  const a=(await store.saveProvider({id:studioId('provider'),name:'A',base:'https://a.example.com/v1',model:'m'},'sk-a'))[0];
  const chat=new ProviderChat();
  chat.cancel();chat.cancel();
  let release;const gate=new Promise(r=>{release=r;});
  env.setResponder(()=>gate.then(()=>({responseCode:200,result:JSON.stringify({choices:[{message:{content:'late'}}]})})));
  const pending=chat.prompt(a,store,[{sourceId:a.id,role:'user',content:'hi'}],[]);
  await new Promise(r=>setImmediate(r));
  chat.cancel();
  release();
  await assert.rejects(()=>pending,/请求已停止/);
  assert.equal(env.calls.length,1);
  const reuse=new ProviderChat();
  env.setResponder(()=>({responseCode:200,result:JSON.stringify({choices:[{message:{content:'after'}}]})}));
  assert.equal(await reuse.prompt(a,store,[{sourceId:a.id,role:'user',content:'again'}],[]),'after','取消后新实例仍可正常对话');
});
