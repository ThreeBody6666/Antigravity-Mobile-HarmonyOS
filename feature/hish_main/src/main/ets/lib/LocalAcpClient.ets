import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';

export interface LocalAcpAuthMethod {
  id: string;
  name: string;
  description: string;
}

export interface LocalAcpPermissionOption {
  id: string;
  name: string;
  kind: string;
}

export interface LocalAcpPermissionRequest {
  requestId: number | string;
  title: string;
  description: string;
  options: LocalAcpPermissionOption[];
}

interface LocalAcpErrorBody {
  code: number;
  message: string;
}

interface LocalAcpPacket {
  jsonrpc: string;
  id?: number | string;
  method?: string;
  params?: Object;
  result?: Object;
  error?: LocalAcpErrorBody;
}

interface LocalAcpPending {
  id: number;
  method: string;
  resolve: (packet: LocalAcpPacket) => void;
  reject: (error: Error) => void;
  timer: number;
}

interface LocalAcpClientInfo {
  name: string;
  title: string;
  version: string;
}

interface LocalAcpInitializeParams {
  protocolVersion: number;
  clientInfo: LocalAcpClientInfo;
}

interface LocalAcpSessionParams {
  cwd: string;
  mcpServers: Object[];
}

interface LocalAcpPromptBlock {
  type: string;
  text: string;
}

interface LocalAcpPromptParams {
  sessionId: string;
  prompt: LocalAcpPromptBlock[];
}

interface LocalAcpCancelParams {
  sessionId: string;
}

interface LocalAcpAuthenticateParams {
  methodId: string;
}

interface LocalAcpPermissionOutcome {
  outcome: string;
  optionId?: string;
}

interface LocalAcpPermissionResult {
  outcome: LocalAcpPermissionOutcome;
}

const FRAME_LIMIT: number = 1024 * 1024;
const AUTH_REQUIRED: number = -32000;
const PERMISSION_LIMIT: number = 8;

type LocalAcpJsonObject = Record<string, Object>;

function asJsonObject(input: Object | undefined): LocalAcpJsonObject | undefined {
  if (input === null || input === undefined || typeof input !== 'object' || Array.isArray(input)) {
    return undefined;
  }
  return input as LocalAcpJsonObject;
}

function safeText(input: Object | undefined, fallback: string, limit: number): string {
  return typeof input === 'string' ? input.slice(0, limit) : fallback;
}

export class LocalAcpClient {
  private channel: socket.LocalSocket | undefined = undefined;
  private requestSequence: number = 0;
  private pending: LocalAcpPending | undefined = undefined;
  private sessionId: string = '';
  private authRequired: boolean = false;
  private authOptions: LocalAcpAuthMethod[] = [];
  private permissions: LocalAcpPermissionRequest[] = [];
  private cancelling: boolean = false;
  private frame: Uint8Array = new Uint8Array(FRAME_LIMIT);
  private frameLength: number = 0;
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: true });
  onText: (text: string) => void = (_text: string): void => {};
  onStatus: (status: string) => void = (_status: string): void => {};
  onPermission: (request?: LocalAcpPermissionRequest) => void = (_request?: LocalAcpPermissionRequest): void => {};
  onDisconnected: (reason: string) => void = (_reason: string): void => {};

  async connect(socketPath: string, appVersion: string): Promise<LocalAcpAuthMethod[]> {
    await this.disconnect();
    if (!socketPath.startsWith('/')) {
      throw new Error('请先启动本机 Linux 虚拟机。');
    }
    const current = socket.constructLocalSocketInstance();
    this.channel = current;
    current.on('message', (info: socket.LocalSocketMessageInfo): void => {
      if (this.channel === current) this.receiveBytes(info.message);
    });
    current.on('error', (_error: Error): void => {
      if (this.channel === current) void this.closeConnection('本机桥接 I/O 错误。', true);
    });
    current.on('close', (): void => {
      if (this.channel === current) void this.closeConnection('本机桥接已断开。', true);
    });
    try {
      const address: socket.LocalAddress = { address: socketPath };
      const options: socket.LocalConnectOptions = { address, timeout: 5000 };
      await current.connect(options);
      if (this.channel !== current) throw new Error('本机桥接已断开。');
      this.onStatus('正在连接 Guest 中的 agy…');
      const info: LocalAcpInitializeParams = {
        protocolVersion: 1,
        clientInfo: { name: 'antigravity-mobile-harmony', title: 'Antigravity Mobile', version: appVersion }
      };
      const packet = await this.request('initialize', info, 12000);
      const result = asJsonObject(packet.result);
      if (result?.['protocolVersion'] !== 1) {
        throw new Error('本机 CLI 未协商到 ACP v1。');
      }
      const values = result?.['authMethods'] as Object[] | undefined;
      if (Array.isArray(values)) {
        for (const raw of values.slice(0, 8)) {
          const item = asJsonObject(raw);
          const id = item?.['id'];
          if (typeof id === 'string' && id.length > 0 && id.length <= 128) {
            const method: LocalAcpAuthMethod = {
              id,
              name: safeText(item?.['name'], id, 80),
              description: safeText(item?.['description'], '', 180)
            };
            this.authOptions.push(method);
          }
        }
      }
      try {
        await this.openSession();
      } catch (error) {
        if (!this.authRequired || this.authOptions.length === 0) throw new Error((error as Error).message);
        return this.authOptions.slice();
      }
      return [];
    } catch (error) {
      if (this.channel === current) await this.disconnect();
      throw new Error((error as Error).message);
    }
  }

  async authenticate(methodId: string): Promise<void> {
    if (this.sessionId || !this.authOptions.some((method: LocalAcpAuthMethod): boolean => method.id === methodId)) {
      throw new Error('该登录方式当前不可用。');
    }
    const params: LocalAcpAuthenticateParams = { methodId };
    await this.request('authenticate', params, 180000);
    await this.openSession();
  }

  async startNewSession(): Promise<void> {
    if (!this.channel || !this.sessionId || this.pending) throw new Error('会话尚未就绪或仍在处理上一轮。');
    await this.openSession();
  }

  async sendPrompt(text: string): Promise<string> {
    if (!this.sessionId || !text.trim() || text.length > 12000) {
      throw new Error('请先建立会话，再发送 1–12000 个字符。');
    }
    this.cancelling = false;
    const prompt: LocalAcpPromptBlock[] = [{ type: 'text', text }];
    const params: LocalAcpPromptParams = { sessionId: this.sessionId, prompt };
    try {
      const reply = await this.request('session/prompt', params, 30 * 60 * 1000);
      return safeText(asJsonObject(reply.result)?.['stopReason'], 'end_turn', 80);
    } finally {
      this.cancelling = false;
      if (this.permissions.length > 0) {
        const requests = this.permissions.slice();
        this.permissions = [];
        this.onPermission();
        for (const request of requests) {
          void this.replyPermission(request.requestId).catch((_error: Error): void => {});
        }
      }
    }
  }

  async cancelTurn(): Promise<void> {
    if (!this.sessionId || this.pending?.method !== 'session/prompt' || this.cancelling) return;
    this.cancelling = true;
    const params: LocalAcpCancelParams = { sessionId: this.sessionId };
    const packet: LocalAcpPacket = { jsonrpc: '2.0', method: 'session/cancel', params };
    const requests = this.permissions.slice();
    this.permissions = [];
    this.onPermission();
    try {
      await this.sendRaw(packet);
      for (const request of requests) await this.replyPermission(request.requestId);
    } catch (error) {
      await this.closeConnection('取消请求时连接中断。', true);
      throw new Error((error as Error).message);
    }
  }

  async respondToPermission(requestId: number | string, optionId?: string): Promise<void> {
    const next = this.permissions[0];
    if (!next || next.requestId !== requestId || this.cancelling || this.pending?.method !== 'session/prompt') {
      throw new Error('这条权限请求已失效。');
    }
    if (optionId !== undefined && !next.options.some((option: LocalAcpPermissionOption): boolean => option.id === optionId)) {
      throw new Error('请选择当前请求提供的一次性选项。');
    }
    this.permissions.shift();
    try {
      await this.replyPermission(requestId, optionId);
    } catch (error) {
      await this.closeConnection('权限结果发送失败，已断开桥接。', true);
      throw new Error((error as Error).message);
    } finally {
      this.onPermission(this.permissions[0]);
    }
  }

  async disconnect(): Promise<void> {
    await this.closeConnection('本机 ACP 连接已关闭。', false);
  }

  private async closeConnection(reason: string, report: boolean): Promise<void> {
    const channel = this.channel;
    this.channel = undefined;
    this.sessionId = '';
    this.authOptions = [];
    this.permissions = [];
    this.cancelling = false;
    this.frameLength = 0;
    const pending = this.pending;
    this.pending = undefined;
    if (pending) {
      clearTimeout(pending.timer);
      pending.reject(new Error(reason));
    }
    if (channel) {
      try {
        channel.off('message');
        channel.off('error');
        channel.off('close');
      } catch (_error) {}
      if (report) this.onDisconnected(reason);
      try { await channel.close(); } catch (_error) {}
    }
  }

  private async openSession(): Promise<void> {
    this.authRequired = false;
    const params: LocalAcpSessionParams = { cwd: '/mnt/share', mcpServers: [] };
    const packet = await this.request('session/new', params, 60000);
    const id = safeText(asJsonObject(packet.result)?.['sessionId'], '', 256);
    if (!id) throw new Error('CLI 未返回 ACP sessionId。');
    this.sessionId = id;
    this.authOptions = [];
  }

  private request(method: string, params: Object, timeoutMs: number): Promise<LocalAcpPacket> {
    if (!this.channel) return Promise.reject(new Error('本机桥接未连接。'));
    if (this.pending) return Promise.reject(new Error('当前还有 ACP 请求正在处理。'));
    this.requestSequence += 1;
    const id = this.requestSequence;
    const request: LocalAcpPacket = { jsonrpc: '2.0', id, method, params };
    return new Promise<LocalAcpPacket>((resolve, reject): void => {
      const timer = setTimeout((): void => {
        if (this.pending?.id === id) void this.closeConnection('ACP 请求超时：' + method, true);
      }, timeoutMs);
      this.pending = { id, method, timer, resolve, reject };
      this.sendRaw(request).catch((_error: Error): void => {
        if (this.pending?.id === id) void this.closeConnection('本机桥接发送失败。', true);
      });
    });
  }

  private async sendRaw(packet: LocalAcpPacket): Promise<void> {
    const channel = this.channel;
    if (!channel) throw new Error('本机桥接未连接。');
    const options: socket.LocalSendOptions = { data: JSON.stringify(packet) + '\n', encoding: 'utf-8' };
    await channel.send(options);
  }

  private async replyPermission(id: number | string, optionId?: string): Promise<void> {
    const outcome: LocalAcpPermissionOutcome = optionId === undefined ? { outcome: 'cancelled' } :
      { outcome: 'selected', optionId };
    const result: LocalAcpPermissionResult = { outcome };
    const packet: LocalAcpPacket = { jsonrpc: '2.0', id, result };
    await this.sendRaw(packet);
  }

  private receiveBytes(data: ArrayBuffer): void {
    try {
      const bytes = new Uint8Array(data);
      for (let index = 0; index < bytes.length && this.channel; index++) {
        if (bytes[index] !== 10) {
          if (this.frameLength === this.frame.length) throw new Error('ACP 单条消息超过 1 MiB。');
          this.frame[this.frameLength++] = bytes[index];
          continue;
        }
        const line = this.decoder.decodeToString(this.frame.subarray(0, this.frameLength)).trim();
        this.frameLength = 0;
        if (line) this.receiveLine(line);
      }
    } catch (_error) {
      void this.closeConnection('收到无效或过大的 ACP 消息，已结束连接。', true);
    }
  }

  private receiveLine(line: string): void {
    const raw = asJsonObject(JSON.parse(line) as Object);
    if (!raw || raw['jsonrpc'] !== '2.0') throw new Error('Invalid JSON-RPC version');
    const packet = raw as Object as LocalAcpPacket;
    const params = asJsonObject(packet.params);
    const id = packet.id;
    if (packet.method === 'bridge/error' && id === undefined) {
      void this.closeConnection(safeText(params?.['message'], 'Guest ACP 桥接退出。', 240), true);
    } else if (packet.method === 'session/update' && id === undefined) {
      if (this.pending?.method === 'session/prompt' && params?.['sessionId'] === this.sessionId) {
        this.receiveUpdate(params);
      }
    } else if (typeof packet.method === 'string' && (typeof id === 'number' || typeof id === 'string')) {
      if (packet.method === 'session/request_permission') this.receivePermission(id, params);
      else {
        const error: LocalAcpErrorBody = { code: -32601, message: 'Method not supported by this client' };
        const reply: LocalAcpPacket = { jsonrpc: '2.0', id, error };
        void this.sendRaw(reply).catch((_error: Error): void => {});
      }
    } else if (packet.method === undefined) {
      const pending = this.pending;
      if (!pending || id !== pending.id) return;
      this.pending = undefined;
      clearTimeout(pending.timer);
      const error = packet.error;
      if (error && typeof error.code === 'number' && typeof error.message === 'string') {
        this.authRequired = pending.method === 'session/new' && error.code === AUTH_REQUIRED;
        pending.reject(new Error(error.message.slice(0, 280)));
      } else if (asJsonObject(packet.result)) {
        pending.resolve(packet);
      } else {
        pending.reject(new Error('CLI 返回了无效的 ACP 响应。'));
      }
    }
  }

  private receiveUpdate(params: LocalAcpJsonObject | undefined): void {
    const update = asJsonObject(params?.['update']);
    if (update?.['sessionUpdate'] === 'agent_message_chunk') {
      const content = asJsonObject(update['content']);
      const text = content?.['text'];
      if (content?.['type'] === 'text' && typeof text === 'string' && text.length > 0) this.onText(text);
    } else if (update?.['sessionUpdate'] === 'tool_call') {
      const title = safeText(update['title'], '工具请求', 140);
      this.onStatus('本机 Agent · ' + title);
    }
  }

  private receivePermission(id: number | string, params?: LocalAcpJsonObject): void {
    if (this.permissions.some((request: LocalAcpPermissionRequest): boolean => request.requestId === id)) return;
    if (this.pending?.method !== 'session/prompt' || params?.['sessionId'] !== this.sessionId ||
      this.cancelling || this.permissions.length >= PERMISSION_LIMIT) {
      void this.replyPermission(id).catch((_error: Error): void => {});
      return;
    }
    const options: LocalAcpPermissionOption[] = [];
    const rawOptions = params?.['options'] as Object[] | undefined;
    if (Array.isArray(rawOptions)) {
      for (const raw of rawOptions.slice(0, 16)) {
        const item = asJsonObject(raw);
        const optionId = item?.['optionId'];
        const kind = safeText(item?.['kind'], '', 32);
        if (typeof optionId === 'string' && optionId.length > 0 && optionId.length <= 128 &&
          (kind === 'allow_once' || kind === 'reject_once') &&
          !options.some((existing: LocalAcpPermissionOption): boolean => existing.id === optionId)) {
          const option: LocalAcpPermissionOption = {
            id: optionId,
            name: kind === 'allow_once' ? '允许一次' : '本次不允许',
            kind
          };
          options.push(option);
        }
      }
    }
    if (!options.length) {
      void this.replyPermission(id).catch((_error: Error): void => {});
      return;
    }
    const tool = asJsonObject(params?.['toolCall']);
    const request: LocalAcpPermissionRequest = {
      requestId: id,
      title: safeText(tool?.['title'], '本机 Agent 请求工具权限', 180),
      description: safeText(tool?.['description'], '', 700),
      options
    };
    this.permissions.push(request);
    if (this.permissions.length === 1) this.onPermission(request);
  }
}
