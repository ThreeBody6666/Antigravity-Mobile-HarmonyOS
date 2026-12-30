export interface StudioStep { title: string; instruction: string; }
export interface StudioItem { id: string; kind: string; name: string; summary: string; enabled: boolean; steps: StudioStep[]; }
export interface StudioProvider { id: string; name: string; base: string; model: string; }
export interface StudioMessage { role: string; content: string; }
export interface StudioFile { format: string; kind: string; name: string; summary: string; steps: StudioStep[]; }
export interface StudioLayout { touch: number; compactTouch: number; gap: number; listMaxWidth: number; formMaxWidth: number; }

const MAX_FILE: number = 50000;
const MAX_HEADER: number = 5000;
const MAX_MATERIAL: number = 5200;
const MAX_RENDERED: number = 11000;
export const MAX_ITEMS: number = 24;
export const MAX_PROVIDERS: number = 8;
export const MAX_ACTIVE_SKILLS: number = 4;
export const MIN_STEPS: number = 2;
export const MAX_STEPS: number = 8;
export const OFFICIAL: string = 'official';
export const WORKFLOW_FORMAT: string = 'ag-studio/1';

// One source of truth for the extension surfaces: 44vp is the smallest comfortable touch target,
// and the column caps keep line length readable on a tablet or PC window without stretching a phone layout.
export const STUDIO_LAYOUT: StudioLayout = { touch: 48, compactTouch: 44, gap: 8, listMaxWidth: 690, formMaxWidth: 670 };

const FILE_KEYS: string[] = ['format', 'kind', 'name', 'summary', 'steps'];
const STEP_KEYS: string[] = ['title', 'instruction'];
const SKILL_KEYS: string[] = ['name', 'description', 'license', 'version', 'author', 'tags', 'keywords'];
const EXECUTABLE_KEYS: string[] = ['hooks', 'allowed-tools', 'allowed_tools'];
const CONTROL: RegExp = new RegExp('[\\u0000-\\u0008\\u000B\\u000C\\u000E-\\u001F\\u007F]');

function textField(x: Object | undefined, min: number, max: number, label: string): string {
  if (typeof x !== 'string') throw new Error(label + '长度或内容不合适');
  const t = (x as string).trim();
  if (t.length < min || t.length > max || CONTROL.test(t)) throw new Error(label + '长度或内容不合适');
  return t;
}
function oneLine(x: string, label: string): string {
  if (x.indexOf('\n') >= 0 || x.indexOf('\r') >= 0) throw new Error(label + '不能换行');
  return x;
}
function record(x: Object | undefined): Record<string, Object> {
  if (!x || typeof x !== 'object' || Array.isArray(x)) throw new Error('需要 JSON 对象');
  return x as Record<string, Object>;
}
export function baseAddress(raw: string): string {
  const s = raw.trim().replace(new RegExp('/+$'), '');
  const match = new RegExp('^https://([a-zA-Z0-9.-]+)(?::([0-9]{1,5}))?((?:/[a-zA-Z0-9._~-]+)*)$').exec(s);
  if (!match || s.length > 320) throw new Error('请输入 HTTPS Base URL，不含查询参数、账号或密码');
  const host = match[1].toLowerCase();
  if (host.split('.').some((part: string): boolean => !part || part.length > 63 || part.startsWith('-') || part.endsWith('-'))) throw new Error('服务地址的主机名不正确');
  const port = match[2] ? Number(match[2]) : 443;
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('端口不正确');
  let suffix = match[3] || '';
  if (suffix.split('/').some((part: string): boolean => part === '.' || part === '..')) throw new Error('服务路径不正确');
  suffix = suffix.replace(new RegExp('/(?:chat/completions|models)$'), '');
  return 'https://' + host + (port === 443 ? '' : ':' + port.toString()) + (suffix || '/v1');
}
export function checkProvider(p: StudioProvider): StudioProvider {
  const name = textField(p.name, 1, 40, '服务名称'); const model = textField(p.model, 1, 160, '模型 ID');
  if (new RegExp('[\\s\\x00-\\x1f]').test(model)) throw new Error('模型 ID 不能含空格或换行');
  if (!new RegExp('^provider-[a-z0-9-]{1,64}$').test(p.id)) throw new Error('无效的服务 ID');
  return { id:p.id, name, model, base:baseAddress(p.base) };
}
export function checkItem(x: StudioItem): StudioItem {
  if (!new RegExp('^[a-z0-9][a-z0-9-]{0,62}$').test(x.id)) throw new Error('无效的扩展 ID');
  if (x.kind !== 'skill' && x.kind !== 'workflow') throw new Error('扩展类型应为 Skill 或工作流');
  const min = x.kind === 'skill' ? 1 : MIN_STEPS;
  const max = x.kind === 'skill' ? 1 : MAX_STEPS;
  if (!Array.isArray(x.steps) || x.steps.length < min || x.steps.length > max) throw new Error('Skill 需要一条说明；工作流需要 2–8 个步骤');
  const name = oneLine(textField(x.name, 1, 60, '扩展名称'), '扩展名称');
  const steps: StudioStep[] = [];
  for (const step of x.steps) {
    if (!step || typeof step !== 'object') throw new Error('步骤格式不正确');
    steps.push({title:oneLine(textField(step.title,1,80,'步骤名'),'步骤名'),instruction:textField(step.instruction,1,3600,'步骤说明')});
  }
  // A Skill has exactly one instruction and no separate step title, so the title always follows the name.
  if (x.kind === 'skill') steps[0] = { title: name, instruction: steps[0].instruction };
  return { id:x.id, kind:x.kind, name, summary:textField(x.summary,1,320,'用途'), enabled:x.enabled === true, steps };
}
export function exportExtension(item: StudioItem): string {
  const x = checkItem(item);
  if (x.kind === 'skill') {
    return '---\nname: ' + x.id + '\ndescription: ' + JSON.stringify(x.summary) + '\n---\n\n# ' + x.name.replace(new RegExp('[\\r\\n]+','g'),' ') + '\n\n' + x.steps[0].instruction + '\n';
  }
  const data: StudioFile = {format:WORKFLOW_FORMAT,kind:x.kind,name:x.name,summary:x.summary,steps:x.steps};
  return JSON.stringify(data,null,2) + '\n';
}
function importWorkflowFile(id: string, input: string): StudioItem {
  let parsed: Object;
  try { parsed = JSON.parse(input) as Object; }
  catch (e) { throw new Error('工作流 JSON 无法解析：' + (e as Error).message); }
  if (Array.isArray(parsed)) throw new Error('仅识别 ' + WORKFLOW_FORMAT + ' 声明式工作流文件，不接受数组');
  const obj = record(parsed);
  if (Object.keys(obj).some((k: string): boolean => FILE_KEYS.indexOf(k) < 0) || obj['format'] !== WORKFLOW_FORMAT || obj['kind'] !== 'workflow') throw new Error('仅识别 ' + WORKFLOW_FORMAT + ' 声明式工作流文件');
  if (!Array.isArray(obj['steps'])) throw new Error('缺少步骤');
  const steps: StudioStep[] = [];
  for (const value of obj['steps'] as Object[]) {
    const step = record(value);
    if (Object.keys(step).some((k: string): boolean => STEP_KEYS.indexOf(k) < 0)) throw new Error('步骤只接受标题和提示词');
    steps.push({title:textField(step['title'],1,80,'步骤名'),instruction:textField(step['instruction'],1,3600,'步骤说明')});
  }
  return checkItem({id,kind:'workflow',name:textField(obj['name'],1,60,'名称'),summary:textField(obj['summary'],1,320,'用途'),enabled:false,steps});
}
function importSkillFile(id: string, input: string): StudioItem {
  if (!input.startsWith('---\n')) throw new Error('导入 SKILL.md 需要 name 与 description 文件头');
  const close = input.indexOf('\n---', 4);
  if (close < 0 || close > MAX_HEADER) throw new Error('SKILL.md 文件头不完整');
  const lines = input.slice(4, close).split('\n');
  let key = ''; let desc = '';
  for (let i = 0; i < lines.length; i++) {
    const raw = lines[i];
    if (!raw.trim() || raw.startsWith(' ') || raw.startsWith('\t')) continue;
    const match = new RegExp('^([A-Za-z][A-Za-z0-9_-]*)[ \\t]*:(.*)$').exec(raw);
    if (!match) throw new Error('SKILL.md 文件头格式不正确：' + raw.slice(0, 24));
    const field = match[1].toLowerCase();
    if (EXECUTABLE_KEYS.indexOf(field) >= 0) throw new Error('本工厂只导入说明型 Skill，不执行钩子或工具授权');
    if (SKILL_KEYS.indexOf(field) < 0) throw new Error('SKILL.md 文件头只接受描述性字段，不接受 ' + field + ' 这类可执行或远程字段');
    const value = match[2].trim();
    if (field === 'name') key = value.replace(new RegExp('^["\']|["\']$','g'),'');
    else if (field === 'description') {
      if (new RegExp('^[|>]').test(value)) {
        desc = '';
        while (i + 1 < lines.length && (lines[i + 1].startsWith(' ') || lines[i + 1].startsWith('\t'))) desc += ' ' + lines[++i].trim();
        desc = desc.trim();
      } else if (value.length > 1 && value.startsWith('"') && value.endsWith('"')) {
        try { desc = JSON.parse(value) as string; } catch (e) { throw new Error('SKILL.md 的 description 引号不完整'); }
      } else desc = value.replace(new RegExp("^'|'$",'g'),'');
    }
  }
  if (!key || !desc) throw new Error('SKILL.md 缺少 name 或 description');
  let rest = input.slice(close + 1);
  if (!rest.startsWith('---')) throw new Error('SKILL.md 文件头不完整');
  rest = rest.slice(3);
  if (rest.startsWith('\n')) rest = rest.slice(1); else if (rest.trim() !== '') throw new Error('SKILL.md 文件头不完整');
  const body = rest.trim();
  const split = body.indexOf('\n');
  const heading = body.startsWith('# ') && split > 0;
  const name = heading ? body.slice(2, split).trim() : key;
  return checkItem({id,kind:'skill',name,summary:desc,enabled:false,steps:[{title:name,instruction:heading ? body.slice(split + 1).trim() : body}]});
}
export function importExtension(id: string, raw: string): StudioItem {
  if (!raw || raw.length > MAX_FILE) throw new Error('扩展文件太大或为空');
  const input = raw.replace(new RegExp('^\\uFEFF'),'').replace(new RegExp('\\r\\n','g'),'\n').trim();
  if (input.startsWith('{') || input.startsWith('[')) return importWorkflowFile(id, input);
  return importSkillFile(id, input);
}
export function effectiveSkills(items: StudioItem[]): string {
  const enabled=items.filter((x: StudioItem): boolean => x.kind==='skill'&&x.enabled); if(enabled.length>MAX_ACTIVE_SKILLS)throw new Error('一次最多启用 ' + MAX_ACTIVE_SKILLS.toString() + ' 个 Skill');
  return enabled.map((x: StudioItem): string => '【'+x.name+'】\n'+x.steps[0].instruction).join('\n\n');
}
// Returns the text for exactly one step. Nothing here sends or advances anything; the caller owns that.
export function renderStep(item: StudioItem, pos: number, input: string): string {
  const doc=checkItem(item);if(doc.kind!=='workflow'||!Number.isInteger(pos)||pos<0||pos>=doc.steps.length)throw new Error('无效的工作流步骤');
  const step=doc.steps[pos];const data=input.trim();
  if(data.length>MAX_MATERIAL)throw new Error('任务材料超过 ' + MAX_MATERIAL.toString() + ' 字，请缩短后再运行');
  const body=step.instruction.includes('{{input}}') ? step.instruction.split('{{input}}').join(data) : step.instruction + (data?'\n\n任务材料：\n'+data:'');
  if(body.length>MAX_RENDERED)throw new Error('该步骤与材料合计过长，请缩短材料');
  return '工作流「'+doc.name+'」 · '+(pos+1).toString()+'/'+doc.steps.length.toString()+' · '+step.title+'\n\n'+body;
}
// Library mutations as pure functions so install-once, capacity and the active-Skill cap are testable without a device.
export function upsertItem(list: StudioItem[], item: StudioItem): StudioItem[] {
  const x=checkItem(item);const next=list.slice();const at=next.findIndex((v: StudioItem): boolean => v.id===x.id);
  if(at<0){if(next.length>=MAX_ITEMS)throw new Error('扩展库已满');next.push(x);}else{next[at]=x;}
  effectiveSkills(next);return next;
}
export function installTemplate(list: StudioItem[], template: StudioItem): StudioItem[] {
  const x=checkItem(template);
  if(list.some((v: StudioItem): boolean => v.id===x.id))throw new Error('模板已经安装');
  return upsertItem(list,x);
}
export function removeItem(list: StudioItem[], id: string): StudioItem[] {
  return list.filter((v: StudioItem): boolean => v.id!==id);
}
export function studioTemplates(): StudioItem[] {
  const list: StudioItem[] = [
    {id:'template-clear-writing',kind:'skill',name:'清晰表达',summary:'保留事实，把结论和下一步放在最前面。',enabled:false,steps:[{title:'表达原则',instruction:'回答先给结论，再列关键依据。区分已知事实、待验证推断与下一步；没有数据就明确说明。保留用户原有术语。'}]},
    {id:'template-ui-check',kind:'skill',name:'界面走查',summary:'按入口、状态、可访问性三条线审查界面描述。',enabled:false,steps:[{title:'走查原则',instruction:'对给出的界面描述核查入口、异常反馈、文字可读性与焦点顺序。每条建议都指出具体位置和复核方法；没有截图时不声称看过实屏。'}]},
    {id:'template-feature-plan',kind:'workflow',name:'需求到验收',summary:'把一个想法拆成需求、实现清单和验收用例。',enabled:false,steps:[{title:'厘清需求',instruction:'根据用户材料定义目标用户、场景和完成标准；标出尚需澄清之处。\n{{input}}'},{title:'拆分实现',instruction:'接着上一轮给出有依赖顺序的实现清单；把第一步写成可执行的小任务。'},{title:'写验收用例',instruction:'最后给出覆盖正常、空态和失败的验收用例，注明哪些尚未实际验证。'}]},
    {id:'template-release-notes',kind:'workflow',name:'变更说明工坊',summary:'从给出的改动生成面向用户的发布说明。',enabled:false,steps:[{title:'整理改动',instruction:'将下面的改动按用户影响分类。不补写材料里没有的功能。\n{{input}}'},{title:'撰写说明',instruction:'根据当前对话，把实际改动写成一句摘要加三条要点，并标出需要手动操作的部分。'}]}
  ];
  return list.map((x: StudioItem): StudioItem => checkItem(x));
}
