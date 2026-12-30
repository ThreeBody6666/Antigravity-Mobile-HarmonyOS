export type ComposerAction = 'prepare' | 'connect' | 'connectSend' | 'send' | 'login' | 'stop' | 'wait';

export interface ComposerState {
  vm: string;
  ready: boolean;
  busy: boolean;
  responding: boolean;
  cancelling: boolean;
  hasAuth: boolean;
  draft: string;
}

export interface ComposerButton {
  action: ComposerAction;
  label: string;
  enabled: boolean;
}

export function composerButton(s: ComposerState): ComposerButton {
  if (s.responding) return { action: 'stop', label: s.cancelling ? '正在停止' : '停止', enabled: !s.cancelling };
  if (s.busy) return { action: 'wait', label: '处理中…', enabled: false };
  if (s.hasAuth) return { action: 'login', label: '选择登录方式', enabled: true };
  const written: boolean = s.draft.trim().length > 0;
  if (s.ready) return { action: 'send', label: '发送', enabled: written };
  if (s.vm !== 'RUNNING') return { action: 'prepare', label: s.vm === 'ABNORMAL' ? '检查官方引擎' : '设置官方引擎', enabled: true };
  return written ? { action: 'connectSend', label: '连接并发送', enabled: true } :
    { action: 'connect', label: '连接本机', enabled: true };
}

// A send click authorizes only this revision. Editing, leaving the page or signing in requires a fresh click.
export class DraftSendIntent {
  private revision: number = 0;
  private saved: string = '';

  arm(text: string): number {
    this.revision++;
    this.saved = text;
    return this.revision;
  }

  invalidate(): void {
    this.revision++;
    this.saved = '';
  }

  consume(token: number, currentDraft: string, readyOnChat: boolean): boolean {
    if (!token || token !== this.revision) return false;
    const send = readyOnChat && this.saved.trim().length > 0 && this.saved === currentDraft;
    this.invalidate();
    return send;
  }
}

export function workbenchScene(index: number): string {
  return index === 1 ? 'chat' : index === 2 ? 'workspace' : index === 3 ? 'terminal' : 'home';
}

export function workbenchIndex(scene: string): number {
  return scene === 'chat' ? 1 : scene === 'workspace' ? 2 : scene === 'terminal' ? 3 : 0;
}
