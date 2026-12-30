import util from '@ohos.util';
import napi from 'libhish_main.so';

interface SerialListener {
  receive: (data: ArrayBuffer) => void;
  shutdown: () => void;
}

export interface SerialSnapshot {
  epoch: number;
  cursor: number;
  idleRoot: boolean;
}

const SERIAL_CACHE_LIMIT: number = 131072;
const PARSE_CACHE_LIMIT: number = 65536;

// 原生层会把非 ASCII 字节、引号和反斜线转义；终端显示仍使用原字节。
export function decodeSerialData(data: ArrayBuffer): string {
  const encoded = util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(new Uint8Array(data));
  return encoded.replace(/\\(x[0-9a-fA-F]{2}|['"\\])/g, (_match: string, escaped: string): string => {
    return escaped.startsWith('x') ? String.fromCharCode(parseInt(escaped.substring(1), 16)) : escaped;
  });
}

export function visibleSerialText(value: string): string {
  return value.replace(/\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g, '')
    .replace(/\x1b\[[0-?]*[ -/]*[@-~]/g, '')
    .replace(/\x1b[^\[\]][ -~]/g, '')
    .replace(/\x1b(?:\][^\x07]*|\[[0-?]*[ -/]*)?$/g, '')
    .replace(/\r\n/g, '\n').replace(/\r/g, '\n');
}

class SerialConsoleBus {
  private listeners: Map<number, SerialListener> = new Map<number, SerialListener>();
  private nextListener: number = 0;
  private installed: boolean = false;
  private ended: boolean = false;
  private shutdownInstalled: boolean = false;
  private epoch: number = 0;
  private chunks: Uint8Array[] = [];
  private cachedBytes: number = 0;
  private parsed: string = '';
  private parsedOffset: number = 0;
  private inputBarrier: number = 0;
  private inputOwner: string = '';
  private inputGeneration: number = 0;

  // 每个有效串口会话只注册一次接收器，Web 重载不会覆盖原生回调。
  async connect(): Promise<void> {
    if (this.ended) throw new Error('Linux 串口会话已结束，请重新打开应用。');
    if (this.installed) return;
    if (!this.shutdownInstalled) {
      napi.onShutdown((): void => this.onShutdown());
      this.shutdownInstalled = true;
    }
    const epoch = this.epoch;
    this.installed = true;
    napi.onData((data: ArrayBuffer): void => {
      if (this.installed && epoch === this.epoch) this.onData(data);
    });
  }

  async subscribe(receive: (data: ArrayBuffer) => void, shutdown: () => void,
    replay: boolean = false): Promise<() => void> {
    await this.connect();
    const listener = ++this.nextListener;
    this.listeners.set(listener, { receive, shutdown });
    if (replay) {
      try {
        for (const chunk of this.chunks) receive(chunk.slice().buffer as ArrayBuffer);
      } catch (error) {
        this.listeners.delete(listener);
        throw error as Error;
      }
    }
    return (): void => { this.listeners.delete(listener); };
  }

  snapshot(): SerialSnapshot {
    const visible = visibleSerialText(this.parsed);
    const lineStart = visible.lastIndexOf('\n') + 1;
    const lastLine = visible.substring(lineStart);
    // 用户输入后必须等到新的完整提示符，历史 root 提示符不能作为空闲依据。
    const rawLineStart = Math.max(this.parsed.lastIndexOf('\n'), this.parsed.lastIndexOf('\r')) + 1;
    const fresh = this.parsedOffset + rawLineStart >= this.inputBarrier;
    return { epoch: this.epoch, cursor: this.parsedOffset + this.parsed.length,
      idleRoot: this.installed && fresh && /^root@[A-Za-z0-9._-]+:[^\r\n]*# $/.test(lastLine) };
  }

  readSince(snapshot: SerialSnapshot): string {
    if (snapshot.epoch !== this.epoch) throw new Error('Linux 串口会话已结束。');
    if (snapshot.cursor < this.parsedOffset) throw new Error('Linux 控制输出过多，请在终端查看结果。');
    return visibleSerialText(this.parsed.substring(snapshot.cursor - this.parsedOffset));
  }

  isInputBusy(): boolean { return this.inputOwner !== ''; }

  inputEpoch(): number { return this.inputGeneration; }

  acceptsInput(epoch: number): boolean {
    return this.installed && !this.ended && !this.isInputBusy() && epoch === this.inputGeneration;
  }

  claimInput(owner: string): void {
    if (this.inputOwner && this.inputOwner !== owner) throw new Error('Linux 终端正由其他操作占用。');
    if (this.inputOwner === owner) return;
    this.inputGeneration++;
    this.inputOwner = owner;
    AppStorage.setOrCreate('agSerialBootstrapBusy', true);
  }

  releaseInput(owner: string): void {
    if (this.inputOwner !== owner) return;
    this.inputGeneration++;
    this.inputOwner = '';
    AppStorage.setOrCreate('agSerialBootstrapBusy', false);
  }

  sendUserInput(data: ArrayBuffer, epoch: number = this.inputGeneration): boolean {
    if (!this.acceptsInput(epoch)) return false;
    this.inputBarrier = this.parsedOffset + this.parsed.length + 1;
    napi.sendInput(data);
    return true;
  }

  sendControlInput(owner: string, data: ArrayBuffer): void {
    if (this.inputOwner !== owner || !this.installed) throw new Error('Linux 控制操作已结束。');
    this.inputBarrier = this.parsedOffset + this.parsed.length + 1;
    napi.sendInput(data);
  }

  private onData(data: ArrayBuffer): void {
    const source = new Uint8Array(data);
    const chunk = source.slice(Math.max(0, source.length - SERIAL_CACHE_LIMIT));
    this.chunks.push(chunk);
    this.cachedBytes += chunk.length;
    while (this.cachedBytes > SERIAL_CACHE_LIMIT && this.chunks.length > 1) {
      this.cachedBytes -= this.chunks.shift()!!.length;
    }
    this.parsed += decodeSerialData(data);
    if (this.parsed.length > PARSE_CACHE_LIMIT) {
      const removed = this.parsed.length - PARSE_CACHE_LIMIT;
      this.parsed = this.parsed.substring(removed);
      this.parsedOffset += removed;
    }
    for (const listener of this.listeners.values()) {
      try { listener.receive(data); } catch (_error) { /* 隔离已销毁页面的订阅错误。 */ }
    }
  }

  private onShutdown(): void {
    this.installed = false;
    this.ended = true;
    this.epoch++;
    this.inputGeneration++;
    this.chunks = [];
    this.cachedBytes = 0;
    this.parsed = '';
    this.parsedOffset = 0;
    this.inputBarrier = 0;
    // 原生 shutdown 与 worker 释放回调没有屏障；重新打开应用后再绑定，避免竞态和 TSFN 泄漏。
    this.inputOwner = '';
    AppStorage.setOrCreate('agSerialBootstrapBusy', false);
    for (const listener of this.listeners.values()) {
      try { listener.shutdown(); } catch (_error) { /* 一个订阅者失败不影响清理。 */ }
    }
    this.listeners.clear();
  }
}

export const SerialConsole: SerialConsoleBus = new SerialConsoleBus();
