'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const {stripTypeScriptTypes}=require('node:module');
async function importPure(relative){let s=fs.readFileSync(path.resolve(__dirname,'../feature/hish_main/src/main/ets/'+relative),'utf8');s=s.replace(/^import .*;\r?\n/gm,'');return import('data:text/javascript;base64,'+Buffer.from(stripTypeScriptTypes(s,{mode:'strip'})).toString('base64'));}

test('factory templates export and import portable Skills and workflows',async()=>{
 const c=await importPure('model/StudioCatalog.ets');const all=c.studioTemplates();assert.equal(all.length,4);
 for(const item of all){const saved=c.exportExtension(item);const copy=c.importExtension('copy-'+item.id,saved);assert.equal(copy.kind,item.kind);assert.equal(copy.steps.length,item.steps.length);}
 const skill=c.studioTemplates().find(x=>x.kind==='skill');assert.match(c.exportExtension(skill),/^---/);
 const raw='---\nname: focused-skill\ndescription: \"Terse review instructions\"\n---\n\n# Focused\n\nUse only stated evidence.';
 assert.equal(c.importExtension('local-skill',raw).name,'Focused');
});

test('factory rejects hooks, unknown JSON, giant files, unsafe skill activations and empty steps',async()=>{
 const c=await importPure('model/StudioCatalog.ets');
 assert.throws(()=>c.importExtension('x','---\nname: x\ndescription: ok\nhooks: {}\n---\n# X\ntext'),/钩子/);
 assert.throws(()=>c.importExtension('x',JSON.stringify({format:'ag-studio/1',kind:'workflow',name:'x',summary:'x',unexpected:'x',steps:[{},{}]})),/工作流/);
 assert.throws(()=>c.importExtension('x','x'.repeat(50001)),/太大/);
 assert.throws(()=>c.checkItem({id:'x',kind:'skill',name:'x',summary:'x',enabled:true,steps:[]}));
 const five=Array.from({length:5},(_,n)=>({id:'s'+n,kind:'skill',name:'n',summary:'x',enabled:true,steps:[{title:'n',instruction:'n'}]}));assert.throws(()=>c.effectiveSkills(five),/最多启用/);
});

test('workflow supplies one isolated step and validates the chosen index',async()=>{
 const c=await importPure('model/StudioCatalog.ets'),flow=c.studioTemplates().find(x=>x.kind==='workflow');
 assert.match(c.renderStep(flow,0,'Material for this task'),/1\/3/);assert.match(c.renderStep(flow,0,'Material for this task'),/Material for this task/);assert.throws(()=>c.renderStep(flow,3,''),/无效/);
});

test('model endpoint validation rejects cleartext and embedded credentials',async()=>{
 const c=await importPure('model/StudioCatalog.ets');assert.equal(c.baseAddress('https://API.Example.com/v1/chat/completions'),'https://api.example.com/v1');
 assert.throws(()=>c.baseAddress('http://api.example.com'));assert.throws(()=>c.baseAddress('https://secret@api.example.com'));
 assert.throws(()=>c.baseAddress('https://api.example.com/v1?credential=value'));assert.throws(()=>c.baseAddress('https://api.example.com/../private'));
});

test('starter templates install once and stay usable',async()=>{
 const c=await importPure('model/StudioCatalog.ets');
 let list=[];
 for(const t of c.studioTemplates()){list=c.installTemplate(list,t);assert.throws(()=>c.installTemplate(list,t),/已经安装/);}
 assert.equal(list.length,4);
 for(const t of c.studioTemplates()){assert.equal(list.find(x=>x.id===t.id).enabled,false);assert.equal(list.find(x=>x.id===t.id).kind,t.kind);}
 const flow=list.find(x=>x.kind==='workflow');
 assert.match(c.renderStep(flow,0,'原始素材'),/1\/3/);
 const on=c.upsertItem(list,Object.assign({},flow,{enabled:true}));
 assert.equal(on.find(x=>x.id===flow.id).enabled,true);
 assert.equal(c.removeItem(on,flow.id).some(x=>x.id===flow.id),false);
 assert.equal(on.length,4);
});

test('user extensions obey the library and active-skill caps',async()=>{
 const c=await importPure('model/StudioCatalog.ets');
 const skill=n=>({id:'s'+n,kind:'skill',name:'n'+n,summary:'x',enabled:true,steps:[{title:'t',instruction:'i'}]});
 let list=[];for(let n=0;n<c.MAX_ACTIVE_SKILLS;n++)list=c.upsertItem(list,skill(n));
 assert.equal(c.effectiveSkills(list).split('【').length-1,c.MAX_ACTIVE_SKILLS);
 assert.throws(()=>c.upsertItem(list,skill(9)),/最多启用/);
 const full=Array.from({length:c.MAX_ITEMS},(_,n)=>({id:'w'+n,kind:'workflow',name:'n',summary:'x',enabled:false,steps:[{title:'a',instruction:'a'},{title:'b',instruction:'b'}]}));
 assert.throws(()=>c.upsertItem(full,{id:'extra',kind:'workflow',name:'n',summary:'x',enabled:false,steps:[{title:'a',instruction:'a'},{title:'b',instruction:'b'}]}),/已满/);
 assert.throws(()=>c.upsertItem(list,{id:'bad id',kind:'skill',name:'n',summary:'x',enabled:false,steps:[{title:'t',instruction:'i'}]}),/无效的扩展 ID/);
});

test('describe-only SKILL.md import rejects hooks, tools and every other executable field',async()=>{
 const c=await importPure('model/StudioCatalog.ets');
 const head=extra=>'---\nname: demo\ndescription: plain text\n'+extra+'---\n\n# Demo\n\nBody.';
 assert.throws(()=>c.importExtension('d',head('hooks: {}\n')),/钩子/);
 assert.throws(()=>c.importExtension('d',head('allowed-tools: Bash\n')),/钩子/);
 for(const key of ['command','run','script','shell','bash','exec','executable','entrypoint','mcp','plugins','permissions','url','import','tools','pre-prompt','post-prompt'])
   assert.throws(()=>c.importExtension('d',head(key+': rm -rf /\n')),/只接受描述性字段/,key);
 assert.throws(()=>c.importExtension('d','---\nname: demo\n---\n\n# Demo\n\nBody.'),/缺少/);
 assert.throws(()=>c.importExtension('d','---\nname: demo\ndescription: ok\n'),/不完整/);
 assert.throws(()=>c.importExtension('d','---\nname: demo\ndescription: ok\nnot a field line\n---\n# D\nx'),/格式不正确/);
 assert.throws(()=>c.importExtension('d','# no front matter'),/文件头/);
 assert.equal(c.importExtension('d','---\nname: demo\ndescription: ok\n---\nBody.').name,'demo');
 const folded=c.importExtension('d','---\nname: demo\ndescription: >-\n  first line\n  second line\n---\n\n# Demo\n\nBody.');
 assert.equal(folded.summary,'first line second line');assert.equal(folded.name,'Demo');assert.equal(folded.steps[0].instruction,'Body.');
});

test('only the versioned ag-studio/1 declarative workflow JSON is accepted',async()=>{
 const c=await importPure('model/StudioCatalog.ets');
 const good={format:'ag-studio/1',kind:'workflow',name:'w',summary:'s',steps:[{title:'a',instruction:'a'},{title:'b',instruction:'b'}]};
 assert.equal(c.importExtension('w',JSON.stringify(good)).steps.length,2);
 assert.throws(()=>c.importExtension('w','{ not json'),/无法解析/);
 assert.throws(()=>c.importExtension('w','[{"format":"ag-studio/1"}]'),/不接受数组/);
 for(const bad of [Object.assign({},good,{format:'ag-studio/2'}),Object.assign({},good,{kind:'skill'}),Object.assign({},good,{unexpected:1}),Object.assign({},good,{run:'sh -c id'}),Object.assign({},good,{hooks:{}})])
   assert.throws(()=>c.importExtension('w',JSON.stringify(bad)),/工作流/);
 assert.throws(()=>c.importExtension('w',JSON.stringify(Object.assign({},good,{steps:[{title:'a',instruction:'a',run:'id'},{title:'b',instruction:'b'}]}))),/步骤只接受/);
 assert.throws(()=>c.importExtension('w',JSON.stringify(Object.assign({},good,{steps:[{title:'a',instruction:'a'}]}))),/工作流需要/);
 assert.throws(()=>c.importExtension('w',JSON.stringify(Object.assign({},good,{steps:Array.from({length:c.MAX_STEPS+1},(_,n)=>({title:'t'+n,instruction:'i'}))}))),/工作流需要/);
 assert.throws(()=>c.importExtension('w',JSON.stringify(good).repeat(6000)),/太大/);
});

test('a rejected file never changes the installed library',async()=>{
 const c=await importPure('model/StudioCatalog.ets');
 let list=c.installTemplate([],c.studioTemplates()[0]);
 const before=JSON.stringify(list);
 for(const bad of ['---\nname: x\ndescription: y\nhooks: {}\n---\n# X\nx','{"format":"ag-studio/9"}','x'.repeat(60000),'---\nname: x\ndescription: y\ncommand: id\n---\n# X\nx']){
   assert.throws(()=>c.importExtension('new-id',bad));
   assert.equal(JSON.stringify(list),before);
 }
});

test('export and import round-trip every field the library keeps',async()=>{
 const c=await importPure('model/StudioCatalog.ets');
 for(const item of c.studioTemplates()){
   const back=c.importExtension(item.id,c.exportExtension(item));
   assert.equal(back.kind,item.kind);
   assert.equal(back.name,item.name);
   assert.equal(back.summary,item.summary);
   assert.equal(back.enabled,false);
   assert.deepEqual(back.steps,item.steps);
 }
 const odd=c.checkItem({id:'odd',kind:'skill',name:'引号"与反斜杠\\',summary:'含 "引号" 与\n换行',enabled:false,steps:[{title:'t',instruction:'第一行\n第二行'}]});
 const back=c.importExtension('odd',c.exportExtension(odd));
 assert.equal(back.name,odd.name);assert.equal(back.summary,odd.summary);assert.deepEqual(back.steps,odd.steps);
 assert.throws(()=>c.checkItem({id:'nl',kind:'skill',name:'两行\n名称',summary:'x',enabled:false,steps:[{title:'t',instruction:'i'}]}),/不能换行/);
 assert.throws(()=>c.checkItem({id:'nl',kind:'workflow',name:'w',summary:'x',enabled:false,steps:[{title:'两行\n步骤',instruction:'i'},{title:'b',instruction:'i'}]}),/不能换行/);
});

test('a step is bounded and oversized material fails instead of being silently truncated',async()=>{
 const c=await importPure('model/StudioCatalog.ets');
 const flow=c.studioTemplates().find(x=>x.kind==='workflow');
 assert.throws(()=>c.renderStep(flow,0,'x'.repeat(5201)),/超过/);
 assert.match(c.renderStep(flow,0,'x'.repeat(5200)),/x{100}/);
 assert.throws(()=>c.renderStep(flow,-1,''),/无效/);
 assert.throws(()=>c.renderStep(flow,1.5,''),/无效/);
 assert.throws(()=>c.renderStep(c.studioTemplates().find(x=>x.kind==='skill'),0,''),/无效/);
});

test('layout contract keeps touch targets and readable width on narrow and wide windows',async()=>{
 const c=await importPure('model/StudioCatalog.ets');
 const l=c.STUDIO_LAYOUT;
 assert.ok(l.touch>=44&&l.compactTouch>=44,'every action target is at least 44vp');
 assert.ok(l.gap>=8,'controls keep at least 8vp between them');
 assert.ok(l.listMaxWidth>=320&&l.listMaxWidth<=720,'list column stays inside a phone and stops stretching on a tablet');
 assert.ok(l.formMaxWidth>=320&&l.formMaxWidth<=720,'form column stays inside a phone and stops stretching on a tablet');
});
