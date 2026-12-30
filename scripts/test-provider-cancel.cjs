'use strict';
// 直接转译传输源码；授权与 HTTP 均使用内存替身，不产生外部网络请求。
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {stripTypeScriptTypes}=require('node:module');

const ETS=path.resolve(__dirname,'../feature/hish_main/src/main/ets');
const PROFILE={id:'provider-cancel',name:'测试服务',base:'https://api.example.com/v1',model:'model-test'};
let bootSequence=0;

function deferred(){
  let resolve,reject;
  const promise=new Promise((yes,no)=>{resolve=yes;reject=no;});
  return {promise,resolve,reject};
}

async function loadEts(rel){
  let source=fs.readFileSync(path.join(ETS,rel),'utf8');
  source=source.replace(/^import\s*\{([\s\S]*?)\}\s*from\s*'([^']+)';?[ \t]*\r?\n/gm,(_match,names,from)=>{
    const list=names.split(',').map(name=>name.trim()).filter(Boolean).map(name=>name.replace(/\s+as\s+/,': '));
    const target=from.startsWith('.')?'globalThis.__cancelMods['+JSON.stringify(path.basename(from,'.ets'))+']':'globalThis.__cancelKits['+JSON.stringify(from)+']';
    return 'const { '+list.join(', ')+' } = '+target+';\n';
  });
  const js=stripTypeScriptTypes(source,{mode:'strip'})+'\n//boot-'+(++bootSequence);
  return await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
}

function makeStore(hooks={}){
  const calls=[];
  return {
    calls,
    storedProfile:async(id)=>{
      calls.push({method:'storedProfile',id});
      if(hooks.profile)await hooks.profile();
      return {...PROFILE};
    },
    useSecret:async(id,action)=>{
      calls.push({method:'useSecret',id});
      if(hooks.secret)await hooks.secret();
      return await action('sk-memory-only');
    }
  };
}

function response(operation,value='正常回复'){
  return {responseCode:200,result:JSON.stringify(operation==='list'?{data:[{id:value}]}:{choices:[{message:{content:value}}]})};
}

async function boot(operation){
  const calls=[],handles=[];
  let responder=()=>response(operation);
  const http={
    RequestMethod:{GET:'GET',POST:'POST'},
    HttpDataType:{STRING:'STRING'},
    createHttp:()=>{
      const handle={destroyed:false,onDestroy:undefined};
      handles.push(handle);
      return {
        request:async(url,options)=>{
          assert.equal(handle.destroyed,false,'已销毁的请求不能出站');
          calls.push({url,options});
          return await responder(url,options,handle);
        },
        destroy:()=>{handle.destroyed=true;handle.onDestroy?.();}
      };
    }
  };
  globalThis.__cancelKits={'@kit.NetworkKit':{http}};
  globalThis.__cancelMods={StudioStore:{}};
  globalThis.__cancelMods.StudioCatalog=await loadEts('model/StudioCatalog.ets');
  const {ProviderChat}=await loadEts('lib/ProviderChat.ets');
  return {chat:new ProviderChat(),calls,handles,setResponder:(next)=>{responder=next;}};
}

function invoke(operation,chat,store,typedKey){
  if(operation==='list')return chat.list(PROFILE,store,typedKey);
  return chat.prompt(PROFILE,store,[{sourceId:PROFILE.id,role:'user',content:'测试消息'}],[]);
}

function assertValue(operation,value,expected){
  assert.deepEqual(value,operation==='list'?[expected]:expected);
}

for(const operation of ['list','prompt']){
  test(operation+': normal authorization starts exactly one bounded request',async()=>{
    const env=await boot(operation),store=makeStore();
    assertValue(operation,await invoke(operation,env.chat,store),'正常回复');
    assert.deepEqual(store.calls,[{method:'storedProfile',id:PROFILE.id},{method:'useSecret',id:PROFILE.id}]);
    assert.equal(env.calls.length,1);
    const call=env.calls[0];
    assert.equal(call.url,PROFILE.base+(operation==='list'?'/models':'/chat/completions'));
    assert.equal(call.options.method,operation==='list'?'GET':'POST');
    assert.equal(call.options.header.Authorization,'Bearer sk-memory-only');
    assert.equal(call.options.usingCache,false);
    assert.equal(call.options.maxRedirects,0);
    if(operation==='prompt')assert.equal(JSON.parse(call.options.extraData).stream,false);
    else assert.equal(call.options.extraData,undefined);
    assert.equal(env.handles[0].destroyed,true,'正常结束仍释放 HTTP 句柄');
  });

  test(operation+': cancellation while reading profile metadata prevents secret access and all HTTP',async()=>{
    const env=await boot(operation),entered=deferred(),release=deferred();
    const store=makeStore({profile:async()=>{entered.resolve();await release.promise;}});
    const pending=invoke(operation,env.chat,store);
    const rejected=assert.rejects(pending,/请求已停止/);
    await entered.promise;
    env.chat.cancel();
    release.resolve();
    await rejected;
    assert.equal(store.calls.filter(call=>call.method==='useSecret').length,0);
    assert.equal(env.handles.length,0,'取消后的授权不能创建 HTTP 句柄');
    assert.equal(env.calls.length,0,'取消后的授权不能产生出站请求');
  });

  test(operation+': a cancelled secret read cannot start HTTP or disturb the next request on the same instance',async()=>{
    const env=await boot(operation),entered=deferred(),release=deferred();
    let reads=0;
    const store=makeStore({secret:async()=>{if(++reads===1){entered.resolve();await release.promise;}}});
    const stale=invoke(operation,env.chat,store);
    const rejected=assert.rejects(stale,/请求已停止/);
    await entered.promise;
    env.chat.cancel();env.chat.cancel();
    assertValue(operation,await invoke(operation,env.chat,store),'正常回复');
    release.resolve();
    await rejected;
    assert.equal(env.calls.length,1,'旧密钥读取晚到不能补发第二次请求');
    assert.equal(env.handles.length,1);
  });

  test(operation+': a late response after in-flight cancellation cannot clear or destroy the next active request',async()=>{
    const env=await boot(operation),store=makeStore();
    const firstStarted=deferred(),nextStarted=deferred(),firstReply=deferred(),nextReply=deferred();
    let count=0;
    env.setResponder(async()=>{
      if(++count===1){firstStarted.resolve();return await firstReply.promise;}
      nextStarted.resolve();return await nextReply.promise;
    });
    const stale=invoke(operation,env.chat,store);
    const rejected=assert.rejects(stale,/请求已停止/);
    await firstStarted.promise;
    env.chat.cancel();
    assert.equal(env.handles[0].destroyed,true,'正在执行的旧请求必须被销毁');
    const next=invoke(operation,env.chat,store);
    await nextStarted.promise;
    firstReply.resolve(response(operation,'旧回复'));
    await rejected;
    assert.equal(env.handles[1].destroyed,false,'旧请求的 finally 不能销毁新请求');
    nextReply.resolve(response(operation,'后续回复'));
    assertValue(operation,await next,'后续回复');
    assert.equal(env.calls.length,2);
    assert.equal(env.handles[1].destroyed,true);
  });

  test(operation+': destroying an in-flight HTTP request reports cancellation and the instance remains reusable',async()=>{
    const env=await boot(operation),store=makeStore(),started=deferred(),reply=deferred();
    env.setResponder((_url,_options,handle)=>{
      handle.onDestroy=()=>reply.reject(new Error('HTTP request destroyed'));
      started.resolve();return reply.promise;
    });
    const pending=invoke(operation,env.chat,store);
    const rejected=assert.rejects(pending,/请求已停止/);
    await started.promise;
    env.chat.cancel();
    await rejected;
    env.setResponder(()=>response(operation,'恢复回复'));
    assertValue(operation,await invoke(operation,env.chat,store),'恢复回复');
    assert.equal(env.calls.length,2);
  });

  test(operation+': cancellation wins over a delayed credential error without exposing it',async()=>{
    const env=await boot(operation),entered=deferred(),release=deferred();
    const store=makeStore({secret:async()=>{entered.resolve();await release.promise;throw new Error('private credential error');}});
    const pending=invoke(operation,env.chat,store);
    const rejected=assert.rejects(pending,error=>{
      assert.equal(error.message,'请求已停止');
      return true;
    });
    await entered.promise;
    env.chat.cancel();release.resolve();
    await rejected;
    assert.equal(env.calls.length,0);
  });
}

test('list: a typed key bypasses stored credentials and keeps the normal HTTP path',async()=>{
  const env=await boot('list'),store=makeStore();
  env.chat.cancel();
  assert.deepEqual(await invoke('list',env.chat,store,'sk-typed-only'),['正常回复']);
  assert.equal(store.calls.length,0);
  assert.equal(env.calls.length,1);
  assert.equal(env.calls[0].options.header.Authorization,'Bearer sk-typed-only');
});
