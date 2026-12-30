'use strict';
// 隔离验证串口引导：不连接设备，不执行 apt，不读取或写入 Guest 磁盘。
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const ROOT = path.resolve(__dirname, '..');
const LIB = path.join(ROOT, 'feature/hish_main/src/main/ets/lib');
const raw = (s) => Uint8Array.from(Buffer.from(s, 'utf8')).buffer;
const text = (ab) => Buffer.from(ab).toString('utf8');
const escaped = (s) => Array.from(Buffer.from(s)).map((n) => n < 32 || n >= 127
  ? '\\x' + n.toString(16).padStart(2, '0') : [34, 39, 92].includes(n) ? '\\' + String.fromCharCode(n) : String.fromCharCode(n)).join('');

function clock() {
  let now = 0, next = 0;
  const timers = new Map();
  const DateMock = class extends Date { static now() { return now; } };
  return {
    Date: DateMock, timers,
    setTimeout(fn, delay) { const id = ++next; timers.set(id, { fn, at: now + delay }); return id; },
    clearTimeout(id) { timers.delete(id); },
    async settle(promise) {
      let done = false, result, failure;
      promise.then((v) => { done = true; result = v; }, (e) => { done = true; failure = e; });
      for (let i = 0; i < 10000 && !done; i++) {
        for (let j = 0; j < 16; j++) await Promise.resolve();
        if (done) break;
        const entry = Array.from(timers.entries()).sort((a, b) => a[1].at - b[1].at)[0];
        assert.ok(entry, '有界操作必须有下一次唤醒或已完成');
        now = entry[1].at; timers.delete(entry[0]); entry[1].fn();
      }
      assert.ok(done, '操作必须有界完成');
      if (failure) throw failure;
      return result;
    },
    now() { return now; }
  };
}

function load(filename, deps, returned) {
  let source = fs.readFileSync(path.join(LIB, filename), 'utf8').replace(/^import .*;\r?\n/gm, '').replace(/^export /gm, '');
  source = stripTypeScriptTypes(source, { mode: 'strip' });
  return new Function(...Object.keys(deps), source + '\nreturn {' + returned + '};')(...Object.values(deps));
}

function harness(options = {}) {
  const time = clock();
  const writes = [], stored = new Map();
  let dataCallback, shutdownCallback, onWrite = () => {}, dataRegistrations = 0, shutdownRegistrations = 0, uuid = 0;
  const native = {
    onData(fn) { dataCallback = fn; dataRegistrations++; if (options.prompt !== false) this.emit(options.prompt || '\x1b[?2004hroot@localhost:~# '); },
    onShutdown(fn) { shutdownCallback = fn; shutdownRegistrations++; },
    sendInput(ab) { const s = text(ab); writes.push(s); onWrite(s); },
    emit(s) { if (dataCallback) dataCallback(raw(escaped(s))); },
    shutdown() { shutdownCallback(); }
  };
  const util = { TextDecoder: { create: () => ({ decodeToString: (bytes) => new TextDecoder().decode(bytes) }) },
    generateRandomUUID: () => (++uuid).toString(16).padStart(32, '0') };
  const common = { util, AppStorage: { setOrCreate(k, v) { stored.set(k, v); } }, Date: time.Date,
    setTimeout: time.setTimeout, clearTimeout: time.clearTimeout };
  const bus = load('SerialConsole.ets', { ...common, napi: native }, 'SerialConsole, decodeSerialData, visibleSerialText');
  const bootstrap = load('GuestControlBootstrap.ets', { ...common, ...bus, stringToArrayBuffer: raw }, 'bootstrapGuestControl');
  return { ...bus, ...bootstrap, ...time, native, writes, stored,
    setWrite(fn) { onWrite = fn; }, registrations: () => [dataRegistrations, shutdownRegistrations] };
}

function replyToCommands(h, uid = '0', done = '0') {
  h.setWrite((command) => {
    h.native.emit(command.replace(/\n/g, '\r\n')); // 命令回显永远不能代替结果。
    const nonce = command.match(/AGYQGA:([a-f0-9]{32}):/)[1];
    if (command.startsWith('printf')) h.native.emit('\r\nAGYQGA:' + nonce + ':UID:' + uid + '\r\nroot@localhost:~# ');
    else if (done !== null) h.native.emit('\r\nAGYQGA:' + nonce + ':DONE:' + done + '\r\nroot@localhost:~# ');
  });
}

test('串口解析还原原生转义，终端订阅保持原字节，ANSI 分块不产生假提示符', async () => {
  const h = harness({ prompt: false }), observed = [];
  const stop = await h.SerialConsole.subscribe((ab) => observed.push(text(ab)), () => {}, true);
  h.native.emit('\x1b]0;title\x07\x1b[32mroot@localhost:~# ');
  assert.equal(h.SerialConsole.snapshot().idleRoot, true);
  h.native.emit('\x1b[');
  assert.equal(h.SerialConsole.snapshot().idleRoot, true);
  h.native.emit('0mwhoami');
  assert.equal(h.SerialConsole.snapshot().idleRoot, false);
  assert.equal(h.decodeSerialData(raw(escaped("'\\\"\r\n"))), "'\\\"\r\n");
  assert.ok(observed[0].startsWith('\\x1b]0;title\\x07'));
  stop();
});

test('总线只绑定一次，订阅错误隔离，回放缓存有界，页面移除不重绑', async () => {
  const h = harness(), received = [];
  const stop = await h.SerialConsole.subscribe(() => { throw new Error('gone'); }, () => {});
  await h.SerialConsole.subscribe((ab) => received.push(text(ab)), () => {});
  h.native.emit('ok');
  assert.equal(received.at(-1), 'ok');
  stop();
  h.native.emit('a'.repeat(200000));
  let replay = 0;
  await h.SerialConsole.subscribe((ab) => { replay += ab.byteLength; }, () => {}, true);
  assert.ok(replay <= 131072);
  assert.deepEqual(h.registrations(), [1, 1]);
});

test('缓存回放抛错会清除未交付的订阅，不在后续输出继续调用销毁页面', async () => {
  const h = harness(); await h.SerialConsole.connect();
  let invoked = 0;
  await assert.rejects(() => h.SerialConsole.subscribe(() => { invoked++; throw new Error('gone'); }, () => {}, true), /gone/);
  assert.equal(invoked, 1);
  h.native.emit('\r\nlater output\r\n');
  assert.equal(invoked, 1);
  assert.deepEqual(h.registrations(), [1, 1]);
});

test('用户输入使历史提示符失效，独占期间所有用户输入丢弃且不重放', async () => {
  const h = harness(); await h.SerialConsole.connect();
  assert.equal(h.SerialConsole.snapshot().idleRoot, true);
  h.SerialConsole.sendUserInput(raw('sleep 60\n'));
  assert.equal(h.SerialConsole.snapshot().idleRoot, false);
  h.native.emit('\x1b[0m');
  assert.equal(h.SerialConsole.snapshot().idleRoot, false);
  h.native.emit('\r\nroot@localhost:~# ');
  assert.equal(h.SerialConsole.snapshot().idleRoot, true);
  h.SerialConsole.claimInput('owner');
  for (const input of ['paste\n', '\x1b[8;20;80t', '\x03']) assert.equal(h.SerialConsole.sendUserInput(raw(input)), false);
  assert.throws(() => h.SerialConsole.sendControlInput('other', raw('bad')), /已结束/);
  h.SerialConsole.releaseInput('owner');
  assert.deepEqual(h.writes, ['sleep 60\n']);
  assert.equal(h.stored.get('agSerialBootstrapBusy'), false);
});

test('输入世代变化后拒绝跨 await 或定时器保留的旧输入，关机后也拒绝用户输入', async () => {
  const h = harness(); await h.SerialConsole.connect();
  const original = h.SerialConsole.inputEpoch();
  assert.equal(h.SerialConsole.acceptsInput(original), true);
  h.SerialConsole.claimInput('owner');
  const claimed = h.SerialConsole.inputEpoch();
  assert.notEqual(original, claimed);
  assert.equal(h.SerialConsole.acceptsInput(claimed), false);
  h.SerialConsole.releaseInput('owner');
  assert.equal(h.SerialConsole.acceptsInput(original), false);
  assert.equal(h.SerialConsole.sendUserInput(raw('stale paste\n'), original), false);
  assert.equal(h.SerialConsole.sendUserInput(raw('new input\n')), true);
  h.native.shutdown();
  assert.equal(h.SerialConsole.sendUserInput(raw('after shutdown\n')), false);
  assert.deepEqual(h.writes, ['new input\n']);
});

function componentMethod(relative, start, end, deps) {
  const source = fs.readFileSync(path.join(ROOT, relative), 'utf8');
  const begin = source.indexOf(start);
  assert.ok(begin >= 0, start);
  const method = source.substring(begin, source.indexOf(end, begin)).trim()
    .replace(/^(async )?([a-zA-Z]+)\(/, '$1function $2(');
  return new Function(...Object.keys(deps), stripTypeScriptTypes('const extracted = ' + method + ';') + '\nreturn extracted;')(...Object.values(deps));
}

function terminalHarness(h, clipboard = '中文🙂') {
  const relative = 'feature/hish_main/src/main/ets/components/WebTerminal.ets';
  const deps = { SerialConsole: h.SerialConsole, stringToArrayBuffer: raw, setTimeout: h.setTimeout,
    clearTimeout: h.clearTimeout, hilog: { info() {} }, DOMAIN: 0,
    applyVirtualKeyModifiers(data) { return { data, ctrlConverted: false, shouldResetCtrl: false }; } };
  const terminal = { serialLoadEpoch: 1, resizeTimeout: undefined, ctrlPressed: false, shiftPressed: false,
    toggleCtrl() { throw new Error('输入丢弃时不应改变修饰键'); } };
  terminal.sendInput = componentMethod(relative, '  sendInput(', '\n  async load(', deps);
  terminal.resize = componentMethod(relative, '  async resize(', '\n  // 性能优化', deps);
  let releaseClipboard;
  const board = { getData: () => new Promise((resolve) => { releaseClipboard = () => resolve({ getPrimaryText: () => clipboard }); }) };
  const source = fs.readFileSync(path.join(ROOT, relative), 'utf8');
  const begin = source.indexOf('.onClick(async', source.indexOf('PasteButton({')) + '.onClick('.length;
  const end = source.indexOf('\n        })', begin) + '\n        }'.length;
  const pasteDeps = { SerialConsole: h.SerialConsole, pasteboard: { getSystemPasteboard: () => board },
    PasteButtonOnClickResult: { SUCCESS: 'success' } };
  const paste = new Function(...Object.keys(pasteDeps), stripTypeScriptTypes('const extracted = ' + source.substring(begin, end) + ';') + '\nreturn extracted;')
    .call(terminal, ...Object.values(pasteDeps));
  return { terminal, paste: () => paste({}, 'success'), releaseClipboard: () => releaseClipboard() };
}

test('真实粘贴处理在 busy 入口或跨等待世代变化时丢弃，普通中文只编码一次', async () => {
  for (const mode of ['busy', 'generation', 'page', 'normal']) {
    const h = harness(); await h.SerialConsole.connect();
    const t = terminalHarness(h);
    if (mode === 'busy') h.SerialConsole.claimInput('owner');
    const pending = t.paste();
    if (mode === 'busy') { await pending; h.SerialConsole.releaseInput('owner'); }
    else {
      if (mode === 'generation') { h.SerialConsole.claimInput('owner'); h.SerialConsole.releaseInput('owner'); }
      if (mode === 'page') t.terminal.serialLoadEpoch++;
      t.releaseClipboard(); await pending;
    }
    assert.deepEqual(h.writes, mode === 'normal' ? ['中文🙂'] : []);
  }
});

test('真实尺寸延迟处理拒绝 busy 期间和解锁后的旧事件，正常事件仍发送', async () => {
  for (const mode of ['busy', 'generation', 'normal']) {
    const h = harness(); await h.SerialConsole.connect();
    const t = terminalHarness(h);
    if (mode === 'busy') h.SerialConsole.claimInput('owner');
    await t.terminal.resize(80, 24);
    if (mode === 'busy') { assert.equal(h.timers.size, 0); h.SerialConsole.releaseInput('owner'); }
    if (mode === 'generation') { h.SerialConsole.claimInput('owner'); h.SerialConsole.releaseInput('owner'); }
    await h.settle(new Promise((resolve) => h.setTimeout(resolve, 101)));
    assert.deepEqual(h.writes, mode === 'normal' ? ['\x1b[8;24;80t'] : []);
    assert.equal(h.timers.size, 0);
  }
});

test('高级关机使用相同总线：拒绝 busy/跨世代请求，正常和超时都清理订阅等待', async () => {
  for (const mode of ['busy', 'generation', 'normal', 'timeout']) {
    const h = harness(); await h.SerialConsole.connect();
    const messages = [], stores = [];
    const shutdown = componentMethod('feature/hish_main/src/main/ets/components/EmulatorListGrid.ets',
      '  async gracefulShutdownAndWait(', '\n  private askForDeleteEmulator(', {
        SerialConsole: h.SerialConsole, stringToArrayBuffer: raw, setTimeout: h.setTimeout, clearTimeout: h.clearTimeout,
        AppStorage: { set(k, v) { stores.push([k, v]); } }, appOption: { currentRunningEmulator: 'running' }
      });
    if (mode === 'normal') h.setWrite(() => h.native.shutdown());
    if (mode === 'busy') h.SerialConsole.claimInput('owner');
    const pending = shutdown.call({ getUIContext: () => ({ getPromptAction: () => ({ showToast: (v) => messages.push(v.message) }) }) });
    if (mode === 'generation') { h.SerialConsole.claimInput('owner'); h.SerialConsole.releaseInput('owner'); }
    await h.settle(pending);
    assert.deepEqual(h.writes, ['normal', 'timeout'].includes(mode) ? ['\x1apoweroff\n'] : []);
    assert.equal(h.timers.size, 0);
    assert.deepEqual(h.registrations(), [1, 1]);
    assert.equal(messages.length, mode === 'normal' ? 0 : 1);
    if (mode === 'normal') assert.deepEqual(stores, [['running', undefined]]);
    if (mode === 'timeout') assert.equal(h.now(), 30000);
  }
});

test('空闲 root 经新 nonce 精确 UID 校验后仅发送一次安装，立即回包也能收到', async () => {
  const h = harness(); replyToCommands(h);
  await h.settle(h.bootstrapGuestControl());
  assert.equal(h.writes.length, 2);
  assert.match(h.writes[0], /UID:%s/);
  assert.match(h.writes[1], /timeout -s KILL 450s/);
  assert.match(h.writes[1], /version=9p2000\.L,ro agybridge/);
  assert.match(h.writes[1], /studio-bootstrap\.sh/);
  assert.equal(h.SerialConsole.isInputBusy(), false);
  assert.equal(h.timers.size, 0);
});

test('并发引导去重，安装日志超过解析缓存也能收到最终结果', async () => {
  const h = harness();
  h.setWrite((command) => {
    const nonce = command.match(/AGYQGA:([a-f0-9]{32}):/)[1];
    if (command.startsWith('printf')) h.native.emit('\r\nAGYQGA:' + nonce + ':UID:0\r\n');
    else { for (let i = 0; i < 200; i++) h.native.emit('apt log '.repeat(100) + '\r\n'); h.native.emit('\r\nAGYQGA:' + nonce + ':DONE:0\r\n'); }
  });
  await h.settle(Promise.all([h.bootstrapGuestControl(), h.bootstrapGuestControl()]));
  assert.equal(h.writes.length, 2);
  assert.deepEqual(h.registrations(), [1, 1]);
});

test('无提示符、历史提示符和非 root 提示符均不会发送探测或安装', async () => {
  for (const prompt of [false, 'root@localhost:~# sleep 60', 'user@localhost:~$ ', 'boot root@localhost:~# ']) {
    const h = harness({ prompt });
    await assert.rejects(() => h.settle(h.bootstrapGuestControl()), /空闲 root/);
    assert.equal(h.writes.length, 0);
    assert.equal(h.SerialConsole.isInputBusy(), false);
    assert.equal(h.now(), 90000);
  }
});

test('非零 UID 或类似 00 的响应不能执行安装', async () => {
  for (const uid of ['1000', '00']) {
    const h = harness(); replyToCommands(h, uid);
    await assert.rejects(() => h.settle(h.bootstrapGuestControl()), /不是 root/);
    assert.equal(h.writes.length, 1);
    assert.equal(h.SerialConsole.isInputBusy(), false);
    assert.equal(h.timers.size, 0);
  }
});

test('仅有命令回显或旧 nonce 不算成功，探测超时后没有安装或晚到重放', async () => {
  const h = harness();
  h.setWrite((command) => { h.native.emit(command); h.native.emit('\r\nAGYQGA:' + 'f'.repeat(32) + ':UID:0\r\n'); });
  await assert.rejects(() => h.settle(h.bootstrapGuestControl()), /超时/);
  assert.equal(h.writes.length, 1);
  const nonce = h.writes[0].match(/AGYQGA:([a-f0-9]{32}):/)[1];
  h.native.emit('\r\nAGYQGA:' + nonce + ':UID:0\r\n');
  assert.equal(h.writes.length, 1);
  assert.equal(h.SerialConsole.isInputBusy(), false);
  assert.equal(h.timers.size, 0);
});

test('安装失败或超时只执行一次，输入锁在有界等待结束后释放', async () => {
  for (const done of ['1', '124', '137', null]) {
    const h = harness(); replyToCommands(h, '0', done);
    await assert.rejects(() => h.settle(h.bootstrapGuestControl()), /安装或启动失败|超时/);
    assert.equal(h.writes.length, 2);
    assert.equal(h.SerialConsole.isInputBusy(), false);
    assert.equal(h.timers.size, 0);
    if (done === null) assert.ok(h.now() >= 475000, '主机应等待到 Guest 的 450 秒上限并留出回显时间');
  }
});

test('shutdown 立即取消等待并解锁，同进程禁止猜测时序重新覆盖 native 回调', async () => {
  const h = harness();
  h.setWrite(() => h.native.shutdown());
  await assert.rejects(() => h.settle(h.bootstrapGuestControl()), /会话已结束/);
  assert.equal(h.SerialConsole.isInputBusy(), false);
  assert.equal(h.timers.size, 0);
  await assert.rejects(() => h.SerialConsole.connect(), /重新打开应用/);
  assert.deepEqual(h.registrations(), [1, 1]);
  assert.equal(h.SerialConsole.snapshot().idleRoot, false);
});

function officialHarness(agents, execFailure = '') {
  const time = clock(), calls = [], storage = new Map([['status', 'RUNNING']]);
  const agent = { async execAndGetOutput(p, args) {
    calls.push({ exec: args });
    if (execFailure === 'mount' || (execFailure === 'runtime' && args[0] !== '-c')) throw new Error('exec failed');
    if (args[0] === '-c') return 'READY';
    return JSON.stringify({ state: 'available', message: 'ok' });
  } };
  const deps = { appOption: { currentEmulatorStatus: 'status' }, AppStorage: { get: (k) => storage.get(k) },
    AgentPriority: { HIGH: 2 }, QemuAgentManager: {
      async acquire() { calls.push({ acquire: true }); return agents.length ? (agents.shift() ? agent : null) : null; },
      async release() { calls.push({ release: true }); }
    }, async bootstrapGuestControl() { calls.push({ bootstrap: true }); }, setTimeout: time.setTimeout };
  return { ...load('OfficialGuest.ets', deps, 'guestAction'), ...time, calls };
}

test('已有 QGA 的 prepare/bridge 不触碰串口，首次失败才引导并以新 QGA 同步继续', async () => {
  for (const action of ['prepare', 'bridge']) {
    let h = officialHarness([true]);
    assert.equal((await h.settle(h.guestAction(action))).state, 'available');
    assert.equal(h.calls.filter((c) => c.bootstrap).length, 0);
    h = officialHarness([false, true]);
    assert.equal((await h.settle(h.guestAction(action))).state, 'available');
    assert.equal(h.calls.filter((c) => c.bootstrap).length, 1);
    assert.deepEqual(h.calls.slice(0, 3), [{ acquire: true }, { bootstrap: true }, { acquire: true }]);
  }
});

test('runtime 与账号操作失败不会安装，三次恢复同步失败不会运行官方命令', async () => {
  for (const action of ['runtime', 'login', 'usage', 'logout', 'poll', 'cancel', 'code']) {
    const h = officialHarness([false]);
    const ticket = ['poll', 'cancel', 'code'].includes(action) ? 'a'.repeat(24) : '';
    await assert.rejects(() => h.settle(h.guestAction(action, ticket, action === 'code' ? 'abcd' : '')), /控制服务尚未响应/);
    assert.equal(h.calls.filter((c) => c.bootstrap || c.exec).length, 0);
  }
  const h = officialHarness([false, false, false, false]);
  await assert.rejects(() => h.settle(h.guestAction('prepare')), /控制服务尚未响应/);
  assert.equal(h.calls.filter((c) => c.bootstrap).length, 1);
  assert.equal(h.calls.filter((c) => c.exec).length, 0);
});

test('QGA 已取得后的挂载或脚本错误不能退回串口或自动重放命令', async () => {
  for (const mode of ['mount', 'runtime']) {
    const h = officialHarness([true], mode);
    await assert.rejects(() => h.settle(h.guestAction('prepare')), /exec failed/);
    assert.equal(h.calls.filter((c) => c.bootstrap).length, 0);
    assert.equal(h.calls.filter((c) => c.acquire).length, 1);
    assert.equal(h.calls.filter((c) => c.release).length, 1);
  }
});

test('随包脚本仅安装真实 Ubuntu QGA，权限/设备/网络锁等待及资源覆盖提取均有约束', () => {
  const script = fs.readFileSync(path.join(ROOT, 'feature/hish_main/src/main/resources/rawfile/agent/studio-bootstrap.sh'), 'utf8');
  assert.match(script, /\[ "\$\(id -u\)" = 0 \]/);
  assert.match(script, /\[ -c "\$port" \]/);
  assert.match(script, /install -y --no-install-recommends qemu-guest-agent/);
  assert.match(script, /flock -w 5 9/);
  assert.match(script, /Acquire::Retries=1 -o Acquire::http::Timeout=20/);
  assert.match(script, /Acquire::https::Timeout=20 -o DPkg::Lock::Timeout=30/);
  assert.doesNotMatch(script, /^\s*timeout /m);
  assert.match(script, /systemctl is-active --quiet qemu-guest-agent\.service/);
  assert.doesNotMatch(script, /systemctl enable|curl|wget|qemu-ga.*--daemonize/);
  const ability = fs.readFileSync(path.join(ROOT, 'feature/hish_main/src/main/ets/entryability/EntryAbility.ets'), 'utf8');
  assert.match(ability, /const assets: string\[\].*'studio-bootstrap\.sh'/);
  assert.match(ability, /fs\.OpenMode\.TRUNC/);
  assert.match(ability, /rootfs_aarch64\.qcow2', 'roots\/rootfs_aarch64\.qcow2', false/);
  assert.ok(ability.indexOf('await SerialConsole.connect();') <
    ability.indexOf('const started = this.startDefaultEmulator(emulatorToStart.id);'));
});
