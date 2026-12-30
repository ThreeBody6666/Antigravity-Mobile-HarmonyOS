import util from '@ohos.util';
import { SerialConsole, SerialSnapshot, decodeSerialData, visibleSerialText } from './SerialConsole';
import stringToArrayBuffer from './stringToArrayBuffer';

const ROOT_READY_TIMEOUT: number = 90000;
const ROOT_PROBE_TIMEOUT: number = 8000;
const INSTALL_REPLY_TIMEOUT: number = 475000;
let activeBootstrap: Promise<void> | undefined = undefined;

async function waitForRoot(): Promise<void> {
  const deadline = Date.now() + ROOT_READY_TIMEOUT;
  const epoch = SerialConsole.snapshot().epoch;
  let candidate: SerialSnapshot | undefined = undefined;
  while (Date.now() < deadline) {
    const snapshot = SerialConsole.snapshot();
    if (snapshot.epoch !== epoch) throw new Error('Linux 串口会话已结束。');
    if (snapshot.idleRoot) {
      if (candidate && snapshot.epoch === candidate.epoch && snapshot.cursor === candidate.cursor) return;
      candidate = snapshot;
    } else candidate = undefined;
    await new Promise<void>((resolve) => setTimeout(resolve, 250));
  }
  throw new Error('未检测到空闲 root 终端。请在高级终端查看 Linux 启动状态后重试。');
}

async function sendAndWait(owner: string, command: string, prefix: string, timeout: number): Promise<string> {
  let resolveReply: ((value: string) => void) | undefined = undefined;
  let rejectReply: ((reason: Error) => void) | undefined = undefined;
  const reply = new Promise<string>((resolve, reject) => { resolveReply = resolve; rejectReply = reject; });
  let pending: string = '';
  let timer: number | undefined = undefined;
  let unsubscribe: (() => void) | undefined = undefined;
  try {
    // 先安装订阅再发送，不回放旧缓存；大段 apt 输出按行丢弃，内存和标记等待均有界。
    unsubscribe = await SerialConsole.subscribe((data: ArrayBuffer): void => {
      pending += decodeSerialData(data);
      let end = pending.indexOf('\n');
      while (end >= 0) {
        const line = visibleSerialText(pending.substring(0, end)).replace(/\n$/, '');
        pending = pending.substring(end + 1);
        if (line.startsWith(prefix) && /^\d+$/.test(line.substring(prefix.length)) && resolveReply) resolveReply(line);
        end = pending.indexOf('\n');
      }
      if (pending.length > 4096) pending = pending.substring(pending.length - 4096);
    }, (): void => { if (rejectReply) rejectReply(new Error('Linux 串口会话已结束。')); });
    timer = setTimeout((): void => {
      if (rejectReply) rejectReply(new Error('Linux 控制服务准备超时。请在高级终端查看安装结果；不会自动重复安装。'));
    }, timeout);
    SerialConsole.sendControlInput(owner, stringToArrayBuffer(command));
    return await reply;
  } finally {
    if (timer !== undefined) clearTimeout(timer);
    if (unsubscribe) unsubscribe();
  }
}

async function runBootstrap(): Promise<void> {
  const nonce = util.generateRandomUUID(true).toLowerCase().replace(/-/g, '');
  const owner = 'qga-bootstrap-' + nonce;
  SerialConsole.claimInput(owner);
  let stopped: boolean = false;
  let unsubscribe: (() => void) | undefined = undefined;
  try {
    unsubscribe = await SerialConsole.subscribe((_data: ArrayBuffer): void => {}, (): void => { stopped = true; });
    await waitForRoot();
    if (stopped) throw new Error('Linux 串口会话已结束。');
    const uidPrefix = 'AGYQGA:' + nonce + ':UID:';
    const uid = await sendAndWait(owner, "printf '\\nAGYQGA:" + nonce + ":UID:%s\\n' \"$(id -u)\"\n", uidPrefix, ROOT_PROBE_TIMEOUT);
    if (uid !== uidPrefix + '0') throw new Error('当前终端不是 root，无法准备 Linux 控制服务。');
    const donePrefix = 'AGYQGA:' + nonce + ':DONE:';
    // 统一限制普通同组安装进程；不嵌套 timeout，避免直接子进程先退出后遗留 apt 后代。
    const command = "timeout -s KILL 450s /bin/sh -c 'set -eu; umask 077; " +
      "mkdir -p /run/antigravity-bridge; " +
      "mountpoint -q /run/antigravity-bridge || mount -t 9p -o trans=virtio,version=9p2000.L,ro agybridge /run/antigravity-bridge; " +
      "test -r /run/antigravity-bridge/studio-bootstrap.sh; " +
      "/bin/sh /run/antigravity-bridge/studio-bootstrap.sh' </dev/null; " +
      "ag_qga_status=$?; printf '\\nAGYQGA:" + nonce + ":DONE:%s\\n' \"$ag_qga_status\"\n";
    const result = await sendAndWait(owner, command, donePrefix, INSTALL_REPLY_TIMEOUT);
    if (result !== donePrefix + '0') throw new Error('Linux 控制服务安装或启动失败。请在高级终端查看错误后重试。');
  } finally {
    if (unsubscribe) unsubscribe();
    SerialConsole.releaseInput(owner);
  }
}

// 只允许显式准备/桥接操作调用；状态探测不得安装或修改 Guest。
export async function bootstrapGuestControl(): Promise<void> {
  if (!activeBootstrap) activeBootstrap = runBootstrap().finally((): void => { activeBootstrap = undefined; });
  await activeBootstrap;
}
