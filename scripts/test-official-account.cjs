'use strict';
// Mock-only verification for the Google official account path.
// No real Google login, no credentials, no guest rootfs writes, no network.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { spawnSync } = require('node:child_process');
const { stripTypeScriptTypes } = require('node:module');

const ROOT = path.resolve(__dirname, '..');
const ETS = path.join(ROOT, 'feature/hish_main/src/main/ets');
const AGENT_DIR = path.join(ROOT, 'feature/hish_main/src/main/resources/rawfile/agent');
const RUNTIME = '/run/antigravity-bridge/studio-runtime.sh';
const SOURCE = 'agy /usage (PTY)';
const TICKET = 'a1b2c3d4e5f60718293a4b5c';
const NOW = 1790000000;

let calls = [];
let replies = [];
let status = 'RUNNING';

const agent = {
  execAndGetOutput: async (p, args, timeout, input) => {
    calls.push({ p, args, timeout, input });
    if (!replies.length) throw new Error('unexpected guest exec');
    return replies.shift();
  }
};

globalThis.AppStorage = {
  data: {},
  get(k) { return this.data[k]; },
  set(k, v) { this.data[k] = v; }
};
globalThis.__officialQga = {
  AgentPriority: { HIGH: 1 },
  QemuAgentManager: {
    acquire: async (owner) => { calls.push({ acquire: owner }); return agent; },
    release: async (owner) => { calls.push({ release: owner }); }
  }
};

async function loadGuest() {
  let src = fs.readFileSync(path.join(ETS, 'lib/OfficialGuest.ets'), 'utf8');
  src = src.replace(/^import .*;\r?\n/gm, '');
  src = 'const appOption = { currentEmulatorStatus: "agEmulatorStatus" };\n'
    + 'const { QemuAgentManager, AgentPriority } = globalThis.__officialQga;\n' + src;
  const url = 'data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(src, { mode: 'strip' })).toString('base64');
  return import(url);
}

function reply(obj) { return JSON.stringify(obj); }
function reset(...items) { calls = []; replies = items.slice(); globalThis.AppStorage.data.agEmulatorStatus = status; }

const OK_URL = 'https://accounts.google.com/o/oauth2/v2/auth?client_id=1234.apps.googleusercontent.com&redirect_uri=http%3A%2F%2F127.0.0.1%3A1%2Fcallback&response_type=code&scope=openid&state=xyz';
const BAD_URLS = [
  'http://accounts.google.com/o/oauth2/v2/auth?client_id=a&response_type=code',
  'https://accounts.google.com.evil.com/o/oauth2/v2/auth?client_id=a&response_type=code',
  'https://accounts.google.com@evil.com/o/oauth2/v2/auth?client_id=a&response_type=code',
  'https://evil.com/o/oauth2/v2/auth?client_id=a&response_type=code',
  'https://accounts.google.com/o/oauth2/v2/auth/../x?client_id=a&response_type=code',
  'https://accounts.google.com/o/oauth2/v2/auth%2f..%2fx?client_id=a&response_type=code',
  'https://accounts.google.com/o/oauth2/v2/auth?client_id=a&response_type=token',
  'https://accounts.google.com/o/oauth2/v2/auth?client_id=a&response_type=code&code=abc',
  'https://accounts.google.com/o/oauth2/v2/auth?client_id=a&response_type=code&access_token=abc',
  'https://accounts.google.com/o/oauth2/v2/auth?client_id=a&response_type=code&client_secret=s',
  'https://accounts.google.com/o/oauth2/v2/auth?response_type=code',
  'https://accounts.google.com/o/oauth2/v2/auth?client_id=&response_type=code',
  'https://accounts.google.com/o/oauth2/v2/auth?client_id=a&client_id=b&response_type=code',
  'https://accounts.google.com/o/oauth2/v2/auth?client_id=a&response_type=code#frag',
  'https://accounts.google.com/o/oauth2/v2/auth?client_id=a&response_type=code&bad key=1',
  'https://accounts.google.com/o/oauth2/v2/auth?client_id=a&response_type=code&x=%zz',
  'https://accounts.google.com/o/oauth2/v2/auth?client_id=a&response_type=code&x=%5c',
  'https://accounts.google.com/o/oauth2/v2/auth?client_id=a&response_type=code&x="q"',
  'https://accounts.google.com/o/oauth2/v2/auth?client_id=a&response_type=code&x=1\n',
  'HTTPS://ACCOUNTS.GOOGLE.COM/o/oauth2/v2/auth?client_id=a&response_type=code',
  'https://accounts.google.com:8443/o/oauth2/v2/auth?client_id=a&response_type=code',
  'https://accounts.google.com/o/oauth2/v2/auth',
  'https://accounts.google.com/o/oauth2/v2/auth?' + 'a=1&'.repeat(1200) + 'client_id=a&response_type=code'
];

test('official OAuth URL gate accepts the canonical endpoint and rejects every lookalike', async () => {
  const g = await loadGuest();
  assert.equal(g.officialLoginUrl(OK_URL), true);
  assert.equal(g.officialLoginUrl('https://accounts.google.com/o/oauth2/auth?client_id=a&response_type=code'), true);
  assert.equal(g.officialLoginUrl('https://accounts.google.com:443/o/oauth2/v2/auth?client_id=a&response_type=code'), true);
  for (const bad of BAD_URLS) assert.equal(g.officialLoginUrl(bad), false, bad.slice(0, 90));
});

test('ticket, one-time code and terminal-state gates are strict', async () => {
  const g = await loadGuest();
  assert.equal(g.officialTicket(TICKET), true);
  for (const bad of ['', TICKET.toUpperCase(), TICKET.slice(1), TICKET + 'a', 'z'.repeat(24), TICKET.slice(0, 23) + 'G'])
    assert.equal(g.officialTicket(bad), false, bad);
  assert.equal(g.officialCode('4/0Ab_c-d.e+f~g=h'), true);
  for (const bad of ['', 'abc', 'a'.repeat(513), 'has space', 'new\nline', 'semi;colon', '$(id)', 'back' + String.fromCharCode(96) + 'id', 'tab\there'])
    assert.equal(g.officialCode(bad), false, JSON.stringify(bad));
  for (const s of ['expired', 'failed', 'cancelled', 'cached', 'signedOut', 'quota', 'unavailable'])
    assert.equal(g.officialTerminal(s), true, s);
  for (const s of ['starting', 'browser', 'checking'])
    assert.equal(g.officialTerminal(s), false, s);
});

test('guestAction rejects unknown actions and never forwards a ticket or code it did not validate', async () => {
  const g = await loadGuest();
  reset();
  await assert.rejects(() => g.guestAction('install'), /未知运行时操作/);
  await assert.rejects(() => g.guestAction('login', TICKET), /票据无效/);
  await assert.rejects(() => g.guestAction('poll', 'short'), /票据无效/);
  await assert.rejects(() => g.guestAction('code', TICKET, ''), /授权码格式/);
  await assert.rejects(() => g.guestAction('login', '', 'abcd'), /授权码格式/);
  await assert.rejects(() => g.guestAction('usage', '', 'abcd'), /授权码格式/);
  assert.equal(calls.length, 0, 'no guest exec may run for a rejected request');
});

test('login hands back a ticket and the one-time code travels only as validated QGA stdin', async () => {
  const g = await loadGuest();
  reset(reply({ state: 'starting', message: 'ok', ticket: TICKET, verb: 'login' }));
  const started = await g.guestAction('login');
  assert.equal(started.state, 'starting');
  assert.equal(started.ticket, TICKET);
  const launch = calls.find((c) => c.args);
  assert.deepEqual(launch.args, [RUNTIME, 'login']);
  assert.equal(launch.input, undefined, 'no stdin for a login start');

  reset(reply({ state: 'browser', message: 'open', ticket: TICKET, verb: 'login', url: OK_URL }));
  assert.equal((await g.guestAction('poll', TICKET)).url, OK_URL);

  reset(reply({ state: 'checking', message: 'sent', ticket: TICKET, verb: 'login' }));
  const sent = await g.guestAction('code', TICKET, '4/0Ab_c-d.e+f~g=h');
  assert.equal(sent.state, 'checking');
  const submit = calls.find((c) => c.args);
  assert.deepEqual(submit.args, [RUNTIME, 'code', TICKET]);
  assert.equal(submit.input, '4/0Ab_c-d.e+f~g=h', 'the code is stdin only, never argv');
  assert.equal(JSON.stringify(submit.args).includes('4/0Ab'), false);
});

test('a browser reply without a valid official URL is refused', async () => {
  const g = await loadGuest();
  for (const url of BAD_URLS.slice(0, 6)) {
    reset(reply({ state: 'browser', message: 'open', ticket: TICKET, verb: 'login', url }));
    await assert.rejects(() => g.guestAction('poll', TICKET), /官方授权链接|未知账号状态|不匹配/);
  }
  reset(reply({ state: 'browser', message: 'open', ticket: TICKET, verb: 'login' }));
  await assert.rejects(() => g.guestAction('poll', TICKET), /官方授权链接/);
});

test('a mismatched or malformed ticket can never drive an operation', async () => {
  const g = await loadGuest();
  reset(reply({ state: 'checking', message: 'x', ticket: 'b'.repeat(24), verb: 'login' }));
  await assert.rejects(() => g.guestAction('poll', TICKET), /票据不匹配/);
  reset(reply({ state: 'checking', message: 'x', verb: 'login' }));
  await assert.rejects(() => g.guestAction('poll', TICKET), /票据不匹配/);
  reset(reply({ state: 'checking', message: 'x', ticket: 'nothex', verb: 'login' }));
  await assert.rejects(() => g.guestAction('poll', TICKET), /票据不匹配/);
});

test('terminal states end the operation and an exit-0 login stays unverified until ACP reconnects', async () => {
  const g = await loadGuest();
  for (const state of ['expired', 'failed', 'cancelled', 'cached', 'signedOut']) {
    reset(reply({ state, message: 'm', ticket: TICKET, verb: state === 'signedOut' ? 'logout' : 'login' }));
    const r = await g.guestAction('poll', TICKET);
    assert.equal(r.state, state);
    assert.equal(g.officialTerminal(r.state), true);
  }
  assert.equal(g.officialTerminal('authenticated'), false);
  assert.equal((await g.verifiedOfficialSession(async () => true)).state, 'authenticated');
  assert.equal((await g.verifiedOfficialSession(async () => false)).state, 'unverified');
  await assert.rejects(() => g.verifiedOfficialSession(async () => { throw new Error('boom'); }), /boom/);
});

test('quota is only ever the official /usage source with a real read time', async () => {
  const g = await loadGuest();
  reset(reply({ state: 'quota', message: 'rows', ticket: TICKET, verb: 'usage', source: SOURCE, at: NOW, quota: 'Gemini models 92%' }));
  const q = await g.guestAction('poll', TICKET);
  assert.equal(q.source, SOURCE);
  assert.equal(q.at, NOW);

  reset(reply({ state: 'unavailable', message: 'none', ticket: TICKET, verb: 'usage', source: SOURCE, at: NOW }));
  assert.equal((await g.guestAction('poll', TICKET)).state, 'unavailable');

  const rejected = [
    { state: 'quota', message: 'm', ticket: TICKET, verb: 'usage', source: 'local message count', at: NOW, quota: 'x' },
    { state: 'quota', message: 'm', ticket: TICKET, verb: 'usage', at: NOW, quota: 'x' },
    { state: 'quota', message: 'm', ticket: TICKET, verb: 'usage', source: SOURCE, at: 0, quota: 'x' },
    { state: 'quota', message: 'm', ticket: TICKET, verb: 'usage', source: SOURCE, at: 1.5, quota: 'x' },
    { state: 'quota', message: 'm', ticket: TICKET, verb: 'usage', source: SOURCE, at: NOW, quota: '   ' },
    { state: 'quota', message: 'm', ticket: TICKET, verb: 'usage', source: SOURCE, at: NOW, quota: 'x'.repeat(1701) },
    { state: 'quota', message: 'm', ticket: TICKET, verb: 'usage', source: SOURCE, at: NOW },
    { state: 'unavailable', message: 'm', ticket: TICKET, verb: 'login', source: SOURCE, at: NOW }
  ];
  for (const body of rejected) {
    reset(reply(body));
    await assert.rejects(() => g.guestAction('poll', TICKET), /额度|状态|来源|未知/);
  }
});

test('prepare mounts first, runtime reports honestly and a stopped guest never execs', async () => {
  const g = await loadGuest();
  reset('READY', reply({ state: 'available', message: 'ready' }));
  assert.equal((await g.guestAction('prepare')).state, 'available');
  const mounted = calls.find((c) => c.args && c.args[0] === '-c');
  const prepared = calls.find((c) => c.args && c.args[0] === RUNTIME);
  assert.ok(mounted, 'prepare must mount the read-only bridge first');
  assert.deepEqual(prepared.args, [RUNTIME, 'prepare']);
  assert.equal(prepared.input, undefined);

  reset('READY', reply({ state: 'missing', message: 'no cli' }));
  assert.equal((await g.guestAction('bridge')).state, 'missing');

  status = 'STOPPED';
  reset();
  assert.equal((await g.guestAction('runtime')).state, 'stopped');
  assert.equal(calls.length, 0, 'a stopped guest must not be asked to run anything');
  status = 'RUNNING';

  reset('NOT_READY');
  await assert.rejects(() => g.guestAction('bridge'), /未挂载/);
});

test('a concurrent action is refused and a duplicate prepare shares one run', async () => {
  const g = await loadGuest();
  let release;
  const gate = new Promise((r) => { release = r; });
  const slow = { execAndGetOutput: async (p, args, timeout, input) => { calls.push({ p, args, timeout, input }); await gate; return replies.shift(); } };
  globalThis.__officialQga.QemuAgentManager.acquire = async (owner) => { calls.push({ acquire: owner }); return slow; };
  reset('READY', reply({ state: 'available', message: 'ready' }));
  const first = g.guestAction('prepare');
  await assert.rejects(() => g.guestAction('usage'), /正忙/);
  const duplicate = g.guestAction('prepare');
  release();
  assert.equal((await first).state, 'available');
  assert.equal((await duplicate).state, 'available');
  assert.equal(calls.filter((c) => c.args && c.args[1] === 'prepare').length, 1, 'prepare must run once');
  globalThis.__officialQga.QemuAgentManager.acquire = async (owner) => { calls.push({ acquire: owner }); return agent; };
});

test('QemuAgent keeps the one-time code behind the studio-runtime code invocation', () => {
  const src = fs.readFileSync(path.join(ETS, 'lib/QemuAgent.ets'), 'utf8');
  assert.match(src, /'input-data'\?: string/);
  assert.match(src, /args\[0\] !== '\/run\/antigravity-bridge\/studio-runtime\.sh' \|\| args\[1\] !== 'code'/);
  assert.match(src, /bytes\.fill\(0\)/);
  assert.match(src, /exitcode\?: number/);
  assert.doesNotMatch(src, /status\['exit-code'\] !== 0/);
  assert.doesNotMatch(src, /JSON\.stringify\(err\)/);
  assert.doesNotMatch(src, /解码输出失败: %\{public\}s/);
});

test('the runtime script installs only on prepare and serialises bridge startup', () => {
  const src = fs.readFileSync(path.join(AGENT_DIR, 'studio-runtime.sh'), 'utf8');
  assert.match(src, /install\.lock/);
  assert.match(src, /bridge\.lock/);
  assert.match(src, /flock -n 7/);
  assert.match(src, /antigravity\.google\/cli\/install\.sh/);
  const prepare = src.slice(src.indexOf('  prepare)'), src.indexOf('  esac'));
  assert.match(prepare, /install\.lock/);
  const runtime = src.slice(src.indexOf('  runtime)'), src.indexOf('  prepare)'));
  assert.doesNotMatch(runtime, /curl|apt-get|install\.sh/);
});

function python() {
  for (const [cmd, args] of [['python3', []], ['python', []], ['py', ['-3']]]) {
    const probe = spawnSync(cmd, [...args, '-c', 'import sys;print(sys.version_info[0])'], { encoding: 'utf8' });
    if (probe.status === 0 && String(probe.stdout).trim() === '3') return [cmd, args];
  }
  return null;
}

const PY_DRIVER = String.raw`
import sys, types, os, json, importlib.util
for name in ('fcntl', 'termios', 'pty'):
    sys.modules.setdefault(name, types.ModuleType(name))
spec = importlib.util.spec_from_file_location('studio_account', sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
vectors = json.load(open(sys.argv[2], encoding='utf-8'))
out = {'ok_url': m.official_url(vectors['ok']), 'bad': [m.official_url(u) for u in vectors['bad']]}
out['public_complete'] = m.public_url('see ' + vectors['ok'] + ' now')
out['public_truncated'] = m.public_url('see ' + vectors['ok'][:-4])
out['ansi'] = m.terminal_text(b'a\x1b[2Jb\x1b]0;title\x07c\x1b[1;1Hd\x1b[31me\r\nf')
panel = '\n'.join([
    '\u2502 Models & Quotas \u2502',
    '\u2502 Model group      Weekly   5-hour \u2502',
    '\u2502 Gemini models    92%      100%    \u2502',
    '\u2502 Claude and GPT   40%      85%     \u2502',
])
out['rows'] = m.quota_lines(panel)
out['no_header'] = m.quota_lines('Gemini models 92%')
out['unknown_row'] = m.quota_lines('\u2502 Models & Quotas \u2502\n\u2502 Something else entirely \u2502')
fd = os.open(os.devnull, os.O_WRONLY)
op = m.Operation('login', 'a' * 24)
op.status = m.result('browser', 'x', url='https://accounts.google.com/o/oauth2/v2/auth?client_id=a&response_type=code')
out['first_code'] = op.control({'ticket': 'a' * 24, 'op': 'code', 'value': 'abc123'}, fd)['state']
out['replay'] = op.control({'ticket': 'a' * 24, 'op': 'code', 'value': 'abc123'}, fd)['state']
out['wrong_ticket'] = op.control({'ticket': 'b' * 24, 'op': 'code', 'value': 'abc123'}, fd)['state']
out['bad_code'] = m.Operation('login', 'c' * 24).control({'ticket': 'c' * 24, 'op': 'code', 'value': 'a b'}, fd)['state']
out['code_on_usage'] = m.Operation('usage', 'd' * 24).control({'ticket': 'd' * 24, 'op': 'code', 'value': 'abc123'}, fd)['state']
out['code_before_url'] = m.Operation('login', 'e' * 24).control({'ticket': 'e' * 24, 'op': 'code', 'value': 'abc123'}, fd)['state']
cancelled = m.Operation('login', 'f' * 24)
out['cancel'] = cancelled.control({'ticket': 'f' * 24, 'op': 'cancel'}, fd)['state']
out['code_after_cancel'] = cancelled.control({'ticket': 'f' * 24, 'op': 'code', 'value': 'abc123'}, fd)['state']
out['poll'] = m.Operation('login', 'g' * 24).control({'ticket': 'g' * 24, 'op': 'poll'}, fd)['state']
out['unknown_op'] = m.Operation('login', 'h' * 24).control({'ticket': 'h' * 24, 'op': 'rm'}, fd)['state']
out['usage_result'] = m.usage_result()
print(json.dumps(out))
`;

test('studio-account.py parses, gates URLs identically and never replays a one-time code', (t) => {
  const py = python();
  if (!py) { t.skip('no python3 on this host'); return; }
  const script = path.join(AGENT_DIR, 'studio-account.py');
  const compiled = spawnSync(py[0], [...py[1], '-m', 'py_compile', script], { encoding: 'utf8' });
  assert.equal(compiled.status, 0, 'py_compile: ' + (compiled.stderr || ''));

  const vectorFile = path.join(os.tmpdir(), 'ag-official-url-vectors.json');
  fs.writeFileSync(vectorFile, JSON.stringify({ ok: OK_URL, bad: BAD_URLS }));
  const run = spawnSync(py[0], [...py[1], '-c', PY_DRIVER, script, vectorFile], { encoding: 'utf8' });
  assert.equal(run.status, 0, 'driver: ' + (run.stderr || ''));
  const out = JSON.parse(run.stdout);

  assert.equal(out.ok_url, true);
  for (let i = 0; i < BAD_URLS.length; i++) assert.equal(out.bad[i], false, 'python gate diverged on ' + BAD_URLS[i].slice(0, 80));
  assert.equal(out.public_complete, OK_URL);
  assert.equal(out.public_truncated, '', 'a truncated PTY read must not yield a URL');
  assert.equal(out.ansi.includes('\x1b'), false);
  // Everything before a clear-screen is discarded; cursor moves become newlines; SGR/OSC are stripped.
  assert.equal(out.ansi, 'bc\nde\nf');

  assert.match(out.rows, /Gemini models/);
  assert.match(out.rows, /Claude and GPT/);
  assert.equal(out.no_header, '', 'no quota without the official panel header');
  assert.equal(out.unknown_row, '', 'unknown rows must report unavailable, not guess');

  assert.equal(out.first_code, 'checking');
  assert.equal(out.replay, 'error', 'a consumed code must never be accepted twice');
  assert.equal(out.wrong_ticket, 'expired');
  assert.equal(out.bad_code, 'error');
  assert.equal(out.code_on_usage, 'error');
  assert.equal(out.code_before_url, 'error');
  assert.equal(out.cancel, 'cancelled');
  assert.equal(out.code_after_cancel, 'error', 'a cancelled operation must reject a late code');
  assert.equal(out.poll, 'starting');
  assert.equal(out.unknown_op, 'error');
  assert.equal(out.usage_result.state, 'unavailable');
  assert.equal(out.usage_result.source, SOURCE);
});

test('studio-runtime.sh passes a POSIX shell syntax check', (t) => {
  const probe = spawnSync('sh', ['-c', 'exit 0'], { encoding: 'utf8' });
  if (probe.status !== 0) { t.skip('no sh on this host'); return; }
  const run = spawnSync('sh', ['-n', path.join(AGENT_DIR, 'studio-runtime.sh')], { encoding: 'utf8' });
  assert.equal(run.status, 0, 'sh -n: ' + (run.stderr || ''));
});
