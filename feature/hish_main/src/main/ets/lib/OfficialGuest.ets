import appOption from '../model/appOption';
import { QemuAgentManager, AgentPriority } from './QemuAgentManager';
import { bootstrapGuestControl } from './GuestControlBootstrap';

export interface GuestReply {
  state: string;
  message: string;
  verb?: string;
  ticket?: string;
  url?: string;
  quota?: string;
  source?: string;
  at?: number;
}

const RUNTIME = '/run/antigravity-bridge/studio-runtime.sh';
export const OFFICIAL_USAGE_SOURCE: string = 'agy /usage (PTY)';
const MOUNT_CMD = 'set -eu; umask 077; mkdir -p /run/antigravity-bridge /mnt/share; (mountpoint -q /run/antigravity-bridge || mount -t 9p -o trans=virtio,version=9p2000.L,ro agybridge /run/antigravity-bridge); (mountpoint -q /mnt/share || mount -t 9p -o trans=virtio,version=9p2000.L hostshare /mnt/share); test -r /run/antigravity-bridge/studio-runtime.sh && printf READY';
let bootCallback: (() => Promise<void>) | undefined = undefined;
let booting: Promise<void> | undefined = undefined;
let activeAction: string = '';
let active: Promise<GuestReply> | undefined = undefined;
let sequence: number = 0;

export function registerOfficialBoot(callback: () => Promise<void>): void { bootCallback = callback; }
export function clearOfficialBoot(): void { bootCallback = undefined; }
async function ensureVM(): Promise<void> {
  if (AppStorage.get<string>(appOption.currentEmulatorStatus) === 'RUNNING') return;
  if (!bootCallback) throw new Error('设备运行时未就绪。预览器不运行 Linux。');
  if (!booting) booting = bootCallback().finally((): void => { booting = undefined; });
  await booting;
}

export function officialLoginUrl(value: string): boolean {
  // Match the literal authority/path; normalization must not turn a rejected path into an OAuth endpoint.
  if (value.length > 4096 || /[^\x21-\x7e]|[\\#<>"']|%(?:0[0-9a-f]|1[0-9a-f]|7f|5c)|%(?![\da-f]{2})/i.test(value)) return false;
  if (!/^https:\/\/accounts\.google\.com(?::443)?\/o\/oauth2\/(?:v2\/)?auth\?/.test(value)) return false;
  const fields: string[] = value.substring(value.indexOf('?') + 1).split('&');
  const seen: Set<string> = new Set<string>();
  let client: boolean = false;
  let authorization: boolean = false;
  for (const field of fields) {
    const eq = field.indexOf('=');
    const key = field.substring(0, eq);
    if (eq < 1 || !/^[a-zA-Z0-9_]+$/.test(key) || seen.has(key) ||
      ['code', 'access_token', 'id_token', 'refresh_token', 'client_secret'].includes(key)) return false;
    seen.add(key);
    if (key === 'client_id') client = eq + 1 < field.length;
    if (key === 'response_type') authorization = field.substring(eq + 1) === 'code';
  }
  return client && authorization;
}

export function officialTicket(value: string): boolean {
  return value.length === 24 && !/[^a-f0-9]/.test(value);
}
export function officialCode(value: string): boolean {
  return value.length >= 4 && value.length <= 512 && !/[^A-Za-z0-9_./+~=\-]/.test(value);
}
// Only starting/browser/checking keep a ticket and its poll timer alive; everything else ends the operation.
export function officialTerminal(state: string): boolean {
  return ['expired', 'failed', 'cancelled', 'cached', 'signedOut', 'quota', 'unavailable'].includes(state);
}

export async function verifiedOfficialSession(reconnect: () => Promise<boolean>): Promise<GuestReply> {
  // The client owner must discard the previous connection and complete a fresh ACP session/new.
  if (await reconnect()) return { state: 'authenticated', message: '已登录：新的 ACP 会话已验证 Guest CLI 的授权。' };
  return { state: 'unverified', message: '新的 ACP 会话未确认授权。请核验已有登录，或重新登录。' };
}

function decodeReply(raw: string | null, action: string, ticket: string): GuestReply {
  if (!raw || raw.length > 20000) throw new Error('未收到本机运行时的有效响应。');
  let data: GuestReply;
  try { data = JSON.parse(raw) as GuestReply; } catch (_e) { throw new Error('运行时没有返回账号状态。'); }
  if (!data || typeof data.message !== 'string' || data.message.length > 180) throw new Error('运行时回复格式错误。');
  if (data.state === 'error') throw new Error(data.message);
  if (['prepare', 'runtime', 'bridge'].includes(action)) {
    if (!['available', 'missing'].includes(data.state)) throw new Error('引擎状态无效。');
    return data;
  }
  if (typeof data.ticket !== 'string' || !officialTicket(data.ticket) || (ticket !== '' && data.ticket !== ticket)) throw new Error('账号操作票据不匹配。');
  if (data.state === 'expired') return data;
  if (!data.verb || !['login', 'logout', 'usage'].includes(data.verb) || (!ticket && data.verb !== action)) throw new Error('账号操作不匹配。');
  if (!['starting', 'browser', 'checking', 'cached', 'signedOut', 'failed', 'quota', 'unavailable', 'cancelled'].includes(data.state)) throw new Error('未知账号状态。');
  if ((data.state === 'browser' || data.url !== undefined) && (data.state !== 'browser' || data.verb !== 'login' || typeof data.url !== 'string' || !officialLoginUrl(data.url))) throw new Error('CLI 没有提供有效的 Google 官方授权链接。');
  if (['checking', 'cached'].includes(data.state) && data.verb !== 'login' || data.state === 'signedOut' && data.verb !== 'logout') throw new Error('账号状态不匹配。');
  if (data.state === 'quota' || data.state === 'unavailable') {
    if (data.verb !== 'usage' || data.source !== OFFICIAL_USAGE_SOURCE || typeof data.at !== 'number' || !Number.isInteger(data.at) || data.at <= 0 || data.at > 253402300799) throw new Error('官方额度来源或读取时间不明。');
    if (data.state === 'quota' && (typeof data.quota !== 'string' || !data.quota.trim() || data.quota.length > 1700)) throw new Error('此次没有可核验的官方额度行。');
  }
  return data;
}

async function runGuest(action: string, ticket: string, code: string): Promise<GuestReply> {
  if (action === 'prepare' || action === 'bridge') await ensureVM();
  if (action === 'runtime' && AppStorage.get<string>(appOption.currentEmulatorStatus) !== 'RUNNING') {
    return { state: 'stopped', message: 'Guest 未运行，尚未检查 CLI。' };
  }
  const owner = 'studio-' + (++sequence).toString();
  const canBootstrap = action === 'prepare' || action === 'bridge';
  const attempts = canBootstrap ? 4 : 1;
  for (let i = 0; i < attempts; i++) {
    const g = await QemuAgentManager.acquire(owner, AgentPriority.HIGH, 2500);
    if (!g) {
      // 只有首次获取控制通道失败才引导；命令启动后的错误绝不重放。
      if (canBootstrap && i === 0) { await bootstrapGuestControl(); continue; }
      if (i + 1 < attempts) { await new Promise<void>((res) => setTimeout(res, 900)); continue; }
      throw new Error('Linux 控制服务尚未响应。请稍后重试。');
    }
    try {
      if (['prepare', 'bridge', 'runtime'].includes(action)) {
        const ok = await g.execAndGetOutput('/bin/sh', ['-c', MOUNT_CMD], 12000);
        if (ok?.trim() !== 'READY') throw new Error('官方运行时资源未挂载，请检查虚拟机。');
      }
      const args: string[] = [RUNTIME, action];
      if (ticket) args.push(ticket);
      // Only acquiring QGA may be retried, never a launched command or one-time input.
      const raw = await g.execAndGetOutput('/bin/sh', args, action === 'prepare' ? 730000 : 15000, action === 'code' ? code : undefined);
      return decodeReply(raw, action, ticket);
    } finally { await QemuAgentManager.release(owner); }
  }
  throw new Error('本机运行时未就绪。');
}

export async function guestAction(action: string, ticket: string = '', code: string = ''): Promise<GuestReply> {
  if (!['runtime', 'prepare', 'bridge', 'login', 'logout', 'usage', 'poll', 'code', 'cancel'].includes(action)) throw new Error('未知运行时操作。');
  if (['poll', 'code', 'cancel'].includes(action) ? !officialTicket(ticket) : ticket !== '') throw new Error('账号操作票据无效。');
  if (action === 'code' ? !officialCode(code) : code !== '') throw new Error('一次性授权码格式不正确。');
  if (active) {
    if (action === activeAction && ['bridge', 'runtime', 'prepare'].includes(action)) return active;
    throw new Error('本机控制服务正忙，请稍后查询状态。');
  }
  activeAction = action;
  active = runGuest(action, ticket, code);
  try { return await active; } finally { active = undefined; activeAction = ''; }
}
