import { http } from '@kit.NetworkKit';
import { StudioItem, StudioProvider, StudioMessage, checkItem, checkProvider } from '../model/StudioCatalog';
import { StudioStore } from './StudioStore';

// 上下文条目在产生时即打上来源标签；只有与所选服务同源的条目才会发给该服务。
export interface StudioContextEntry { sourceId: string; role: string; content: string; }
interface ModelRequest { model: string; messages: StudioMessage[]; stream: boolean; }
interface ModelContent { type?: string; text?: string; }
interface AssistantMessage { role?: string; content?: string | ModelContent[]; }
interface ModelChoice { message?: AssistantMessage; finish_reason?: string; }
interface ChatResult { choices?: ModelChoice[]; }
interface ModelId { id?: string; }
interface ModelsResponse { data?: ModelId[]; }

const MAX_CONTEXT_MESSAGES: number = 20;
const MAX_CONTEXT_CHARS: number = 48000;
const MAX_SKILLS: number = 4;
const MAX_SKILL_CHARS: number = 2000;
const MAX_KEY: number = 4096;
const MAX_RESPONSE: number = 2097152;
const MAX_ANSWER: number = 64000;
const KEY_CONTROL = new RegExp('[\\x00-\\x20\\x7f]');

export class ProviderChat {
  private pending?: http.HttpRequest;
  private requestId: number = 0;
  private cancelEpoch: number = 0;

  cancel(): void { this.cancelEpoch++; this.requestId++; const r = this.pending; this.pending = undefined; r?.destroy(); }

  private async request(profile: StudioProvider, key: string, body?: ModelRequest): Promise<string> {
    if (!key || key.length > MAX_KEY || KEY_CONTROL.test(key)) throw new Error('请检查当前服务的 API Key');
    if (this.pending) throw new Error('另一个模型请求仍在处理');
    const id = ++this.requestId; const req = http.createHttp(); this.pending = req;
    const headers: Record<string, string> = { 'Authorization': 'Bearer ' + key, 'Content-Type': 'application/json', 'Accept': 'application/json' };
    const options: http.HttpRequestOptions = { method: body ? http.RequestMethod.POST : http.RequestMethod.GET, header: headers, usingCache: false, maxRedirects: 0, maxLimit: MAX_RESPONSE, connectTimeout: 12000, readTimeout: 90000, expectDataType: http.HttpDataType.STRING };
    if (body) options.extraData = JSON.stringify(body);
    try {
      let response: http.HttpResponse;
      try { response = await req.request(profile.base + (body ? '/chat/completions' : '/models'), options); }
      catch (_error) { if (id !== this.requestId) throw new Error('请求已停止'); throw new Error('服务未连接，请检查 HTTPS 地址、证书或网络'); }
      if (this.requestId !== id) throw new Error('请求已停止');
      const code = response.responseCode;
      if (code < 200 || code >= 300) {
        if (code === 401 || code === 403) throw new Error('该服务未接受此 Key 或模型权限（HTTP ' + code + '）');
        if (code === 429) throw new Error('该服务额度或频率受限（HTTP 429），未自动重试');
        if (code >= 300 && code < 400) throw new Error('服务返回了重定向；为保护 Key，本次请求已停止');
        throw new Error('模型服务返回 HTTP ' + code + '。');
      }
      if (typeof response.result !== 'string' || response.result.length > MAX_RESPONSE) throw new Error('模型响应过大或格式错误');
      return response.result;
    } finally { if (this.pending === req) { this.pending = undefined; req.destroy(); } }
  }

  // 密钥只在本次请求的闭包内取用：要么是用户当场输入的，要么是本机为该服务 ID 存的那一条。
  private async authorize<T>(profile: StudioProvider, studio: StudioStore, typedKey: string, run: (key: string) => Promise<T>): Promise<T> {
    const epoch = this.cancelEpoch;
    // 读取配置和密钥也属于本次操作，取消后不得从晚到的授权结果启动请求。
    const guardedRun = async (key: string): Promise<T> => {
      if (epoch !== this.cancelEpoch) throw new Error('请求已停止');
      return await run(key);
    };
    try {
      let result: T;
      if (typedKey) {
        if (typedKey.length > MAX_KEY || KEY_CONTROL.test(typedKey)) throw new Error('请检查当前服务的 API Key');
        result = await guardedRun(typedKey);
      } else {
        const stored = await studio.storedProfile(profile.id);
        if (epoch !== this.cancelEpoch) throw new Error('请求已停止');
        if (!stored || stored.base !== profile.base) throw new Error('该服务地址尚未在本机保存对应密钥，请重新保存并输入 API Key');
        result = await studio.useSecret(profile.id, guardedRun);
      }
      if (epoch !== this.cancelEpoch) throw new Error('请求已停止');
      return result;
    } catch (error) {
      if (epoch !== this.cancelEpoch) throw new Error('请求已停止');
      throw new Error((error as Error).message);
    }
  }

  // 只在用户点「获取模型列表」时调用；只读 /models，不发送任何对话内容。
  async list(p: StudioProvider, studio: StudioStore, typedKey?: string): Promise<string[]> {
    const profile = checkProvider(p);
    const raw = await this.authorize<string>(profile, studio, typedKey ? typedKey.trim() : '', async (key: string): Promise<string> => await this.request(profile, key));
    let data: ModelsResponse;
    try { data = JSON.parse(raw) as ModelsResponse; } catch (_error) { throw new Error('服务未返回兼容的模型列表，可手动填写模型 ID'); }
    if (!Array.isArray(data.data)) throw new Error('服务不支持 /models，可手动填写模型 ID');
    const ids: string[] = [];
    for (const item of data.data.slice(0, 250)) { if (item && typeof item.id === 'string' && item.id.length > 0 && item.id.length <= 160 && !ids.includes(item.id)) ids.push(item.id); }
    if (!ids.length) throw new Error('服务未返回模型，可手动填写模型 ID');
    return ids;
  }

  // 只提取已启用 Skill 的摘要；不转发步骤正文、工具权限或任何本机内容。
  private skillBrief(items: StudioItem[]): string {
    if (!Array.isArray(items)) return '';
    const enabled: StudioItem[] = [];
    for (const x of items) { const item = checkItem(x); if (item.kind === 'skill' && item.enabled) enabled.push(item); }
    if (enabled.length > MAX_SKILLS) throw new Error('一次最多启用 4 个 Skill');
    let out = ''; let budget = MAX_SKILL_CHARS;
    for (const x of enabled) {
      const line = '【' + x.name + '】' + x.summary;
      if (line.length > budget) break;
      out += (out ? '\n' : '') + line; budget -= line.length;
    }
    return out;
  }

  async prompt(p: StudioProvider, studio: StudioStore, context: StudioContextEntry[], selectedSkills: StudioItem[]): Promise<string> {
    const profile = checkProvider(p);
    const messages: StudioMessage[] = [];
    const brief = this.skillBrief(selectedSkills);
    if (brief) messages.push({ role: 'system', content: '用户为本次对话启用了以下 Skill 摘要：\n' + brief });
    const tail: StudioMessage[] = [];
    let budget = MAX_CONTEXT_CHARS;
    for (let i = context.length - 1; i >= 0 && tail.length < MAX_CONTEXT_MESSAGES; i--) {
      const x = context[i];
      if (!x || x.sourceId !== profile.id) continue;
      if (x.role !== 'user' && x.role !== 'assistant') continue;
      if (typeof x.content !== 'string' || !x.content.trim()) continue;
      if (x.content.length > budget) break;
      tail.unshift({ role: x.role, content: x.content }); budget -= x.content.length;
    }
    while (tail.length && tail[0].role !== 'user') tail.shift();
    if (!tail.length || tail[tail.length - 1].role !== 'user') throw new Error('缺少本次消息');
    messages.push(...tail);
    // 流式尚未实测，保持关闭；本次请求不重试、不跟随重定向。
    const body: ModelRequest = { model: profile.model, messages: messages, stream: false };
    const raw = await this.authorize<string>(profile, studio, '', async (key: string): Promise<string> => await this.request(profile, key, body));
    let r: ChatResult;
    try { r = JSON.parse(raw) as ChatResult; } catch (_err) { throw new Error('服务没有返回兼容的对话 JSON'); }
    const value = r.choices?.[0]?.message?.content;
    let answer = '';
    if (typeof value === 'string') answer = value;
    else if (Array.isArray(value)) answer = value.filter((piece: ModelContent): boolean => piece?.type === 'text' && typeof piece.text === 'string').map((piece: ModelContent): string => piece.text ?? '').join('');
    if (!answer.trim()) throw new Error('服务未返回文本回复（本次未向模型开放本机工具）');
    return answer.slice(0, MAX_ANSWER);
  }
}
