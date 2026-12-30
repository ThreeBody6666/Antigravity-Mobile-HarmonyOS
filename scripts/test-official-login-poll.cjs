'use strict';
// 仅使用合成数据和本地替身，不启动 CLI、不联网、不读取账号凭据。
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { stripTypeScriptTypes } = require('node:module');

const ROOT = path.resolve(__dirname, '..');
const ETS = path.join(ROOT, 'feature/hish_main/src/main/ets');
const ACCOUNT = path.join(ROOT, 'feature/hish_main/src/main/resources/rawfile/agent/studio-account.py');
const TICKET = 'a'.repeat(24);
const NEXT_TICKET = 'b'.repeat(24);
const URL_A = 'https://accounts.google.com/o/oauth2/v2/auth?client_id=poll-test-only&response_type=code&state=fixture-a';
const URL_B = URL_A.replace('fixture-a', 'fixture-b');
const browser = (url = URL_A, ticket = TICKET) => ({ state: 'browser', message: 'fixture browser', verb: 'login', ticket, url });

function actualGuard(source, name) {
  const declaration = new RegExp(`export (?:async )?function ${name}\\(`).exec(source);
  const start = declaration?.index ?? -1;
  const end = source.indexOf('\n}', start);
  assert.ok(start >= 0 && end > start, `未找到实际校验函数 ${name}`);
  return source.slice(start, end + 2).replace(/^export /, '');
}

function deferred() {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => { resolve = res; reject = rej; });
  return { promise, resolve, reject };
}

function sharedStorage(ticket = TICKET, verb = ticket ? 'login' : '') {
  const values = new Map([['agStudioAuthTicket', ticket], ['agStudioAuthVerb', verb], ['agStudioAuthPausedTicket', '']]);
  const panes = new Set();
  const writes = [];
  return {
    values, writes,
    get(name) { return values.get(name); },
    setOrCreate(name, value) {
      const previous = values.get(name);
      values.set(name, value);
      writes.push([name, value]);
      if (previous !== value && name === 'agStudioAuthTicket') {
        for (const pane of panes) pane.ticketChanged();
      }
      return true;
    },
    attach(pane) {
      panes.add(pane);
      for (const [field, key] of [['ticket', 'agStudioAuthTicket'], ['verb', 'agStudioAuthVerb'], ['pausedTicket', 'agStudioAuthPausedTicket'], ['prepared', 'agStudioOfficialPrepared']]) {
        // 模拟父组件 StorageLink 初始化：默认值不能覆盖已经存在的共享状态。
        if (!values.has(key)) this.setOrCreate(key, pane[field]);
        Object.defineProperty(pane, field, {
          configurable: true, get: () => values.get(key), set: (value) => this.setOrCreate(key, value)
        });
      }
    }
  };
}

function makePane(guestAction, options = {}) {
  const paneSource = fs.readFileSync(path.join(ETS, 'components/OfficialAccountPane.ets'), 'utf8');
  const panelSource = fs.readFileSync(path.join(ETS, 'components/LocalAgentPanel.ets'), 'utf8');
  const guestSource = fs.readFileSync(path.join(ETS, 'lib/OfficialGuest.ets'), 'utf8');
  assert.match(paneSource, /@StorageLink\('agStudioAuthTicket'\)\s+@Watch\('ticketChanged'\)/, '实际票据必须接入变化监听');
  assert.match(paneSource, /Button\('重试状态查询'[\s\S]*?this\.retryPoll\(\)/, '暂停后必须有明确的手动查询入口');
  assert.match(panelSource, /@StorageLink\('agStudioOfficialPrepared'\)\s+officialPrepared:\s*boolean\s*=\s*false/, '父面板重建后必须接续共享准备状态');
  assert.match(paneSource, /@Link\s+prepared:\s*boolean/, '子页面必须继续接收父面板的准备状态');
  const guards = ['officialLoginUrl', 'officialCode', 'officialTerminal', 'verifiedOfficialSession'].map((name) => actualGuard(guestSource, name)).join('\n');
  const start = paneSource.indexOf('  aboutToAppear():void {');
  const end = paneSource.indexOf('\n  private async openGoogle(', start);
  assert.ok(start >= 0 && end > start, '未找到实际页面生命周期方法');
  const methods = paneSource.slice(start, end);
  const compiled = stripTypeScriptTypes(`${guards}\nclass PaneHarness {\n${methods}\n}`, { mode: 'strip' });
  const storage = options.storage ?? sharedStorage();
  const timers = new Map();
  let sequence = 0;
  const Pane = new Function('guestAction', 'clearTimeout', 'setTimeout', 'AppStorage', '$r', `${compiled}\nreturn PaneHarness;`)(
    guestAction, (id) => timers.delete(id), (callback, delay) => {
      assert.equal(delay, 1300);
      const id = ++sequence;
      timers.set(id, callback);
      return id;
    }, storage, (resource) => resource);
  const pane = Object.assign(new Pane(), {
    prepared: options.prepared ?? true, signedIn: false, live: true, doing: false, epoch: 0,
    timer: -1, misses: 0,
    message: '', url: '', code: '', quota: '', source: '', updated: '',
    onSessionChange: async () => { throw new Error('测试不应调用真实会话'); },
    getUIContext: () => ({ getPromptAction: () => ({ showDialog: async () => ({ index: 1 }) }) })
  });
  storage.attach(pane);
  const schedule = pane.schedule.bind(pane);
  pane.scheduled = [];
  pane.schedule = (epoch) => { pane.scheduled.push(epoch); schedule(epoch); };
  pane.testTimers = timers;
  pane.testStorage = storage;
  pane.tick = () => {
    assert.equal(timers.size, 1, '应只保留一个轮询计时器');
    const [id, callback] = timers.entries().next().value;
    timers.delete(id);
    callback();
  };
  return pane;
}

function forbidRetiredCallbacks(pane) {
  const calls = { prepared: 0, consume: 0, session: 0 };
  const invalidLink = () => { calls.prepared++; throw new Error('不得访问离页组件的 prepared Link'); };
  Object.defineProperty(pane, 'prepared', { configurable: true, get: invalidLink, set: invalidLink });
  pane.consume = async () => { calls.consume++; throw new Error('不得更新离页组件'); };
  pane.onSessionChange = async () => { calls.session++; throw new Error('不得触发离页组件会话回调'); };
  return calls;
}

test('相同授权页的连续实际 poll 保留正在输入的授权码', async () => {
  const calls = [];
  const pane = makePane(async (...args) => { calls.push(args); return browser(); });
  await pane.consume(browser());
  pane.code = 'user-is-typing';
  for (let i = 0; i < 3; i++) {
    await pane.poll(pane.epoch);
    assert.equal(pane.code, 'user-is-typing');
    assert.equal(pane.url, URL_A);
    assert.equal(pane.doing, false);
  }
  assert.deepEqual(calls, Array.from({ length: 3 }, () => ['poll', TICKET]));
  assert.equal(pane.scheduled.length, 3);
});

test('授权链接换代清除旧码，后续相同链接的 poll 保留新输入', async () => {
  const pane = makePane(async () => browser(URL_B));
  await pane.consume(browser());
  pane.code = 'old-link-code';
  await pane.poll(pane.epoch);
  assert.equal(pane.url, URL_B);
  assert.equal(pane.code, '');
  pane.code = 'new-link-code';
  await pane.poll(pane.epoch);
  await pane.poll(pane.epoch);
  assert.equal(pane.code, 'new-link-code');
});

test('checking 清除已提交输入，重新进入相同 browser 页后只接受新输入', async () => {
  const pane = makePane(async () => browser());
  await pane.consume(browser());
  pane.code = 'consumed-code';
  await pane.consume({ state: 'checking', message: 'fixture checking', verb: 'login', ticket: TICKET });
  assert.equal(pane.code, '');
  assert.equal(pane.url, '');
  await pane.poll(pane.epoch);
  assert.equal(pane.code, '');
  assert.equal(pane.url, URL_A);
  pane.code = 'new-manual-code';
  await pane.poll(pane.epoch);
  assert.equal(pane.code, 'new-manual-code');
});

test('实际 run 新建登录票据时先清码，即使 CLI 返回相同授权链接', async () => {
  let pane;
  const calls = [];
  pane = makePane(async (...args) => {
    calls.push(args);
    assert.equal(pane.url, '', '启动新登录前必须清理旧链接');
    assert.equal(pane.code, '', '启动新登录前必须清理旧输入');
    return browser(URL_A, NEXT_TICKET);
  });
  Object.assign(pane, { ticket: '', verb: '', url: URL_A, code: 'previous-operation-code' });
  await pane.run('login');
  assert.deepEqual(calls, [['login', '', '']]);
  assert.equal(pane.ticket, NEXT_TICKET);
  assert.equal(pane.verb, 'login');
  assert.equal(pane.url, URL_A);
  assert.equal(pane.code, '');
  assert.equal(pane.doing, false);
});

test('实际 run 在发送前清码，提交期间的第二次点击不会重复调用 guestAction', async () => {
  let release;
  const gate = new Promise((resolve) => { release = resolve; });
  const calls = [];
  let pane;
  pane = makePane(async (...args) => {
    calls.push(args);
    assert.equal(pane.code, '', '输入应在异步调用前清除');
    await gate;
    return { state: 'checking', message: 'fixture checking', verb: 'login', ticket: TICKET };
  });
  await pane.consume(browser());
  pane.code = 'first-manual-code';
  const first = pane.run('code');
  await pane.run('code');
  assert.deepEqual(calls, [['code', TICKET, 'first-manual-code']]);
  release();
  await first;
  await pane.run('code');
  assert.equal(calls.length, 1, 'checking 状态不能重新发送已消费的码');
  assert.equal(pane.code, '');
  assert.equal(pane.url, '');
});

test('页面离开后迟到的启动响应按 CAS 保留票据，重进页面继续 poll', async () => {
  const gate = deferred();
  const calls = [];
  const storage = sharedStorage('', '');
  const pane = makePane(async (...args) => { calls.push(args); return gate.promise; }, { storage });
  const run = pane.run('login');
  pane.aboutToDisappear();
  gate.resolve(browser(URL_A, NEXT_TICKET));
  await run;
  assert.equal(storage.get('agStudioAuthTicket'), NEXT_TICKET);
  assert.equal(storage.get('agStudioAuthVerb'), 'login');

  const resumed = makePane(async (...args) => {
    calls.push(args);
    return browser(URL_A, NEXT_TICKET);
  }, { storage });
  resumed.aboutToAppear();
  resumed.tick();
  await new Promise((resolve) => setImmediate(resolve));
  assert.deepEqual(calls.map((entry) => entry.slice(0, 2)), [['login', ''], ['poll', NEXT_TICKET]]);
  assert.equal(resumed.ticket, NEXT_TICKET);
  assert.equal(resumed.url, URL_A);
});

test('旧启动响应不能覆盖已经发布的新票据', async () => {
  const gate = deferred();
  const storage = sharedStorage('', '');
  const pane = makePane(async () => gate.promise, { storage });
  const run = pane.run('login');
  storage.setOrCreate('agStudioAuthVerb', 'usage');
  storage.setOrCreate('agStudioAuthTicket', NEXT_TICKET);
  gate.resolve(browser(URL_A, TICKET));
  await run;
  assert.equal(storage.get('agStudioAuthTicket'), NEXT_TICKET);
  assert.equal(storage.get('agStudioAuthVerb'), 'usage');
});

test('迟到 terminal 不得清理新票据，取消失败仍保留可恢复票据', async () => {
  const gate = deferred();
  const storage = sharedStorage('', '');
  const pane = makePane(async () => gate.promise, { storage });
  const run = pane.run('login');
  storage.setOrCreate('agStudioAuthVerb', 'usage');
  storage.setOrCreate('agStudioAuthTicket', NEXT_TICKET);
  gate.resolve({ state: 'cached', message: 'fixture cached', verb: 'login', ticket: TICKET });
  await run;
  assert.equal(storage.get('agStudioAuthTicket'), NEXT_TICKET);
  assert.equal(storage.get('agStudioAuthVerb'), 'usage');

  const retained = makePane(async (action) => {
    if (action === 'cancel') throw new Error('fixture cancel busy');
    return browser(URL_A, TICKET);
  }, { storage: sharedStorage(TICKET, 'login') });
  retained.pausedTicket = TICKET;
  await retained.run('cancel');
  assert.equal(retained.ticket, TICKET);
  assert.equal(retained.pausedTicket, TICKET);
  assert.match(retained.message, /fixture cancel busy/);
});

test('poll 忙碌时重新安排计时器，三次失败保留票据并暂停自动重试', async () => {
  const pane = makePane(async () => { throw new Error('fixture channel failure'); });
  pane.doing = true;
  await pane.poll(pane.epoch);
  assert.ok(pane.scheduled.length >= 1, '忙碌 poll 必须留下接续计时器');
  pane.doing = false;
  pane.scheduled = [];
  await pane.poll(pane.epoch);
  await pane.poll(pane.epoch);
  await pane.poll(pane.epoch);
  assert.equal(pane.ticket, TICKET);
  assert.equal(pane.pausedTicket, TICKET);
  assert.match(pane.message, /状态查询已暂停/);
  assert.equal(pane.testTimers.size, 0, '暂停后不得自动安排下一次查询');
});

test('新页 probe 与迟到票据并发时，票据接续优先且 probe 不覆盖状态', async () => {
  const gate = deferred();
  const storage = sharedStorage('', '');
  const pane = makePane(async (action) => {
    if (action === 'runtime') return gate.promise;
    return browser(URL_A, TICKET);
  }, { storage });
  pane.aboutToAppear();
  await Promise.resolve();
  storage.setOrCreate('agStudioAuthVerb', 'login');
  storage.setOrCreate('agStudioAuthTicket', TICKET);
  gate.resolve({ state: 'missing', message: 'fixture runtime missing' });
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(pane.ticket, TICKET);
  assert.notEqual(pane.message, '尚未准备 Google 官方引擎。');
  assert.ok(pane.testTimers.size >= 1, 'probe 完成后应接续票据轮询');
});

test('prepare 离页后新页 probe 遇忙，迟到成功仍更新新旧父面板共享准备状态', async () => {
  const gate = deferred();
  const storage = sharedStorage('', '');
  const actions = [];
  const pane = makePane(async (...args) => { actions.push(args); return gate.promise; }, { storage, prepared: false });
  const pending = pane.run('prepare');
  await new Promise((resolve) => setImmediate(resolve));
  assert.deepEqual(actions, [['prepare', '', '']]);
  pane.aboutToDisappear();
  const retired = forbidRetiredCallbacks(pane);

  const resumed = makePane(async (action) => {
    assert.equal(action, 'runtime');
    throw new Error('fixture guest operation busy');
  }, { storage, prepared: false });
  resumed.aboutToAppear();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(resumed.doing, false, '忙碌探测必须释放新页操作锁');
  assert.equal(resumed.prepared, false);
  assert.match(resumed.message, /fixture guest operation busy/);

  gate.resolve({ state: 'available', message: 'fixture prepared' });
  await pending;
  assert.equal(storage.get('agStudioOfficialPrepared'), true);
  assert.equal(resumed.prepared, true, '新父的 StorageLink 必须收到旧请求的成功');
  assert.equal(resumed.doing, false);
  assert.deepEqual(retired, { prepared: 0, consume: 0, session: 0 });
  assert.equal(storage.get('agStudioAuthTicket'), '');
  assert.equal(storage.get('agStudioAuthVerb'), '');

  const rebuilt = makePane(async () => assert.fail('仅重建父面板不应启动 Guest'), { storage, prepared: false });
  assert.equal(rebuilt.prepared, true, '成功后再重建父面板，默认 false 不能覆盖共享 true');
});

for (const outcome of ['missing', 'reject']) {
  test(`prepare 离页后 ${outcome} 不误标准备完成，新页可手动重试`, async () => {
    const gate = deferred();
    const storage = sharedStorage('', '');
    const pane = makePane(async () => gate.promise, { storage, prepared: false });
    const pending = pane.run('prepare');
    await new Promise((resolve) => setImmediate(resolve));
    pane.aboutToDisappear();
    const retired = forbidRetiredCallbacks(pane);
    const actions = [];
    const resumed = makePane(async (action) => {
      actions.push(action);
      if (action === 'runtime') throw new Error('fixture guest operation busy');
      assert.equal(action, 'prepare');
      return { state: 'available', message: 'fixture manual retry prepared' };
    }, { storage, prepared: false });
    resumed.aboutToAppear();
    await new Promise((resolve) => setImmediate(resolve));
    if (outcome === 'reject') gate.reject(new Error('fixture prepare failed'));
    else gate.resolve({ state: 'missing', message: 'fixture prepare missing' });
    await pending;
    assert.equal(storage.get('agStudioOfficialPrepared'), false);
    assert.equal(resumed.prepared, false);
    assert.equal(resumed.doing, false);
    assert.equal(storage.get('agStudioAuthTicket'), '');
    assert.deepEqual(retired, { prepared: 0, consume: 0, session: 0 });
    await resumed.run('prepare');
    assert.deepEqual(actions, ['runtime', 'prepare']);
    assert.equal(resumed.prepared, true);
    assert.equal(resumed.doing, false);
  });
}

test('同一 pane 离页重现后旧 prepare 成功只更新共享状态，保留新探测的状态与操作锁', async () => {
  const preparation = deferred();
  const runtime = deferred();
  const storage = sharedStorage('', '');
  const actions = [];
  const pane = makePane(async (action) => {
    actions.push(action);
    return action === 'prepare' ? preparation.promise : runtime.promise;
  }, { storage, prepared: false });
  const pending = pane.run('prepare');
  await new Promise((resolve) => setImmediate(resolve));
  pane.aboutToDisappear();
  pane.aboutToAppear();
  pane.message = 'fixture new probe pending';
  assert.equal(pane.doing, true);

  preparation.resolve({ state: 'available', message: 'fixture old prepare finished' });
  await pending;
  assert.equal(pane.prepared, true);
  assert.equal(pane.message, 'fixture new probe pending', '旧 epoch 不得覆盖重现后的提示');
  assert.equal(pane.doing, true, '旧 epoch 不得解锁当前仍在等待的新探测');
  runtime.reject(new Error('fixture new runtime busy'));
  await new Promise((resolve) => setImmediate(resolve));
  assert.deepEqual(actions, ['prepare', 'runtime']);
  assert.equal(pane.prepared, true);
  assert.equal(pane.doing, false);
  assert.match(pane.message, /fixture new runtime busy/);
});

let selectedPython;
function python() {
  if (selectedPython) return selectedPython;
  const candidates = [];
  if (process.env.PYTHON && process.env.PYTHON.trim()) {
    candidates.push([process.env.PYTHON.trim(), []]);
  }
  candidates.push(['python3', []], ['python', []], ['py', ['-3']]);
  for (const [cmd, args] of candidates) {
    const probe = spawnSync(cmd, [...args, '-I', '-B', '-c', 'import sys;print(sys.version_info[0])'], {
      encoding: 'utf8', timeout: 5000, windowsHide: true
    });
    if (probe.status === 0 && probe.stdout.trim() === '3') return selectedPython = [cmd, args];
  }
  assert.fail('登录轮询行为测试需要 Python 3；已检查 PYTHON 环境变量及 python3/python/py，不能跳过。');
}

const PY_DRIVER = String.raw`
import importlib.util, io, json, sys, types

# Windows 无 POSIX 终端模块；本测试只调用真实解析、控制及交互循环。
for name in ('fcntl', 'termios', 'pty'):
    sys.modules.setdefault(name, types.ModuleType(name))
spec = importlib.util.spec_from_file_location('studio_account_poll_test', sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
fixture = json.load(sys.stdin)
ticket, url_a, url_b = fixture['ticket'], fixture['urlA'], fixture['urlB']
master = 71


class Clock:
    now = 100.0

    def monotonic(self):
        return self.now


class Connection:
    def __init__(self, run, event):
        self.run, self.event = run, event

    def __enter__(self):
        return self

    def __exit__(self, *_):
        pass

    def settimeout(self, timeout):
        assert timeout == 1

    def makefile(self, mode):
        assert mode == 'rb'
        return io.BytesIO(json.dumps(self.event['packet']).encode('ascii') + b'\n')

    def sendall(self, data):
        self.run.replies.append(dict(label=self.event['label'],
                                     reply=json.loads(data), writes=len(self.run.writes)))


class Server:
    def __init__(self, run):
        self.run = run

    def accept(self):
        return Connection(self.run, self.run.current), None


class Child:
    def __init__(self, run):
        self.run = run

    def poll(self):
        return self.run.exitcode


class Run:
    def __init__(self, events):
        self.events, self.current = iter(events), None
        self.clock, self.server = Clock(), Server(self)
        self.writes, self.replies, self.exitcode = [], [], None

    def select(self, readers, writers, errors, timeout):
        assert readers == [master, self.server] and not writers and not errors
        assert timeout == 0.2
        self.current = next(self.events)
        self.clock.now += self.current.get('advance', 0.1)
        kind = self.current['kind']
        if kind == 'read':
            return [master], [], []
        if kind == 'packet':
            return [self.server], [], []
        if kind == 'exit':
            self.exitcode = self.current['code']
        return [], [], []

    def read(self, fd, limit):
        assert fd == master and limit == 8192 and self.current['kind'] == 'read'
        return self.current['text'].encode('ascii')

    def write(self, fd, data):
        assert fd == master
        self.writes.append(data.decode('ascii'))
        return len(data)

    def execute(self):
        m.time = self.clock
        m.select = types.SimpleNamespace(select=self.select)
        m.os = types.SimpleNamespace(read=self.read, write=self.write)
        final = m.interact(m.Operation('login', ticket), self.server, master, Child(self))
        assert next(self.events, None) is None, '交互循环不应提前终止'
        return dict(final=final, writes=self.writes, replies=self.replies)


def packet(label, op='poll', value=None):
    body = dict(ticket=ticket, op=op)
    if value is not None:
        body['value'] = value
    return dict(kind='packet', label=label, packet=body)


def read(text, advance=0.1):
    return dict(kind='read', text=text, advance=advance)


def tick(advance=2.1):
    return dict(kind='tick', advance=advance)


initial = read('\n' + url_a + '\nEnter authorization code: ')
first = packet('first', 'code', 'first-manual-code')
cut = len(url_b) // 2

# 新 URL 和提示分三批到达，两次间隙分别插入 poll 与无效重复提交。
split = Run([
    initial, packet('initial'), first,
    read('\nAuthorization failed.\n' + url_b[:cut]), packet('partial_url'),
    read(url_b[cut:] + '\nEnter author'), packet('duplicate', 'code', 'first-manual-code'),
    read('ization code: ', advance=2.1), packet('retry_prompt'),
    tick(), packet('await_manual'),
    packet('manual_second', 'code', 'second-manual-code'),
    tick(), packet('after_second'), packet('second_duplicate', 'code', 'second-manual-code'),
    dict(kind='exit', code=0)
]).execute()

# 有效提交必须清除旧提示，不能两秒后把旧提示误认为 CLI 再次索码。
stale = Run([
    initial, first, tick(), packet('after_old_prompt'), packet('cancel', 'cancel')
]).execute()

# 无新输入的连续查询只能返回 checking，不能自动重放已提交的码。
repeated = Run([
    initial, first, packet('poll_one'), packet('duplicate', 'code', 'first-manual-code'),
    tick(), packet('poll_two'), packet('cancel', 'cancel')
]).execute()
print(json.dumps(dict(split=split, stale=stale, repeated=repeated)))
`;

let pythonResult;
function guestBehaviors() {
  if (pythonResult) return pythonResult;
  const [cmd, args] = python();
  const run = spawnSync(cmd, [...args, '-I', '-B', '-X', 'utf8', '-c', PY_DRIVER, ACCOUNT], {
    input: JSON.stringify({ ticket: TICKET, urlA: URL_A, urlB: URL_B }),
    encoding: 'utf8', timeout: 15000, windowsHide: true
  });
  assert.equal(run.status, 0, `Python 实际 interact 模拟失败：${run.stderr || run.error || ''}`);
  return pythonResult = JSON.parse(run.stdout);
}

function at(run, label) {
  const item = run.replies.find((entry) => entry.label === label);
  assert.ok(item, `缺少交互回复 ${label}`);
  return item;
}

test('真实 Python interact 在跨批 URL 和提示间夹 poll、重复提交时仍能识别新的授权页', () => {
  const run = guestBehaviors().split;
  assert.equal(at(run, 'initial').reply.state, 'browser');
  assert.equal(at(run, 'first').reply.state, 'checking');
  assert.equal(at(run, 'partial_url').reply.state, 'checking');
  assert.equal(at(run, 'duplicate').reply.state, 'error');
  assert.equal(at(run, 'retry_prompt').reply.state, 'browser');
  assert.equal(at(run, 'retry_prompt').reply.url, URL_B);
  assert.equal(run.final.state, 'cached', '退出 0 仍须由主机核验新的 ACP 会话');
});

test('CLI 拒绝后等待人工新码，已消费的旧码不会自动重放，新码也只提交一次', () => {
  const run = guestBehaviors().split;
  assert.equal(at(run, 'await_manual').reply.state, 'browser');
  assert.equal(at(run, 'await_manual').writes, 1);
  assert.equal(at(run, 'manual_second').reply.state, 'checking');
  assert.equal(at(run, 'manual_second').writes, 2);
  assert.equal(at(run, 'after_second').reply.state, 'checking');
  assert.equal(at(run, 'second_duplicate').reply.state, 'error');
  assert.deepEqual(run.writes, ['first-manual-code\r', 'second-manual-code\r']);
});

test('有效提交清除已消费的旧提示，两秒后不会误退回 browser', () => {
  const run = guestBehaviors().stale;
  assert.equal(at(run, 'after_old_prompt').reply.state, 'checking');
  assert.equal(run.final.state, 'cancelled');
  assert.deepEqual(run.writes, ['first-manual-code\r']);
});

test('连续查询和无效重复提交不产生额外 PTY 写入', () => {
  const run = guestBehaviors().repeated;
  assert.equal(at(run, 'poll_one').reply.state, 'checking');
  assert.equal(at(run, 'duplicate').reply.state, 'error');
  assert.equal(at(run, 'poll_two').reply.state, 'checking');
  assert.equal(run.final.state, 'cancelled');
  assert.deepEqual(run.writes, ['first-manual-code\r']);
});
