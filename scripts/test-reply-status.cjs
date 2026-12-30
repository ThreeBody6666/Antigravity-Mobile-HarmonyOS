'use strict';
// 执行面板的实际请求方法；时钟和传输使用内存替身，不发送外部请求。
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');

const source = fs.readFileSync(path.resolve(__dirname, '../feature/hish_main/src/main/ets/components/LocalAgentPanel.ets'), 'utf8');
function section(first, next) {
  const start = source.indexOf(first);
  const end = source.indexOf(next, start + first.length);
  assert.ok(start >= 0 && end > start, '找不到面板方法边界：' + first);
  return source.slice(start, end);
}
const methods = [
  section('  private snapshotSource(', '  private async useSource('),
  section('  private applyProfiles(', '  private editProvider('),
  section('  private replyStatusText(', '  @Builder\n  private primaryButton()'),
  section('  private async sendPrompt()', '  private async answerPermission('),
  source.slice(source.indexOf('  private appendMessage('), source.lastIndexOf('\n}'))
].join('\n');
const js = stripTypeScriptTypes('class Panel {\n' + methods + '\n}', { mode: 'strip' });
const makePanel = new Function('systemDateTime', 'effectiveSkills', 'OFFICIAL', js + '\nreturn new Panel();');
const copyMethod = section('  private async copyReply(', '  private replyStatusText(');
const copyJs = stripTypeScriptTypes('class CopyPanel {\n' + copyMethod + '\n}', { mode: 'strip' });
const makeCopyPanel = new Function('copyToClipboard', copyJs + '\nreturn new CopyPanel();');

function deferred() {
  let resolve, reject;
  const promise = new Promise((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
}
function setup(official = true) {
  let now = 1000;
  const turn = deferred();
  const events = [];
  const client = {
    sendPrompt: async text => { events.push(['send', text]); return turn.promise; },
    cancelTurn: async () => { events.push(['cancel']); }
  };
  const panel = makePanel({ TimeType: { STARTUP: 0 }, getUptime: () => now }, () => '', 'official');
  Object.assign(panel, {
    attached: true, sourceId: official ? 'official' : 'provider', client, isReady: true,
    isBusy: false, isResponding: false, isCancelling: false, activeReply: '',
    composerText: '请检查这个任务', retryDraft: '', messages: [], messageSequence: 0,
    promptSequence: 0, catalog: [], stepPos: 0, stepDone: false, studio: {},
    profiles: [{ id: 'provider', name: '测试服务' }], drafts: new Map(), threads: [], threadSerial: 0,
    draftIntent: { invalidate: () => {} }, threadTitle: rows => rows[0].text,
    selectedProfile: () => panel.profiles.find(profile => profile.id === panel.sourceId),
    sourceLabel: () => panel.sourceId === 'official' ? 'Google 官方 CLI' : panel.selectedProfile()?.name ?? '未配置模型',
    editDraft: text => { panel.composerText = text; },
    remoteChat: {
      prompt: async (_profile, _studio, context) => { events.push(['context', context]); return turn.promise; },
      cancel: () => { events.push(['cancel']); }
    }
  });
  return { panel, client, turn, events, clock: value => { now = value; } };
}
function answer(panel) { return panel.messages.findLast(row => row.role === 'assistant'); }

test('official completion freezes monotonic elapsed time and keeps the reply metadata', async () => {
  const { panel, client, turn, clock } = setup();
  panel.activeFlow = { id: 'flow' };
  const running = panel.sendPrompt();
  client.onText('实际回答');
  clock(2840); turn.resolve('end_turn'); await running;
  assert.deepEqual(answer(panel).reply, { state: 'completed', elapsedMs: 1840 });
  assert.equal(answer(panel).text, '实际回答');
  assert.equal(panel.replyStatusText(answer(panel)), '已完成，用时 1.8 秒');
  assert.equal(panel.stepDone, true);
  const history = panel.messages.slice();
  clock(20000);
  assert.equal(history.at(-1).reply.elapsedMs, 1840, '终态和历史副本中的耗时不继续走动');
  assert.equal(panel.isBusy, false);
});

test('stop waits for the actual ACP terminal result before freezing elapsed time', async () => {
  const { panel, client, turn, events, clock } = setup();
  const running = panel.sendPrompt();
  client.onText('部分回答');
  clock(1500); await panel.stopPrompt();
  assert.equal(panel.isResponding, true);
  assert.equal(panel.isCancelling, true);
  assert.equal(answer(panel), undefined, '点击停止尚未产生终态');
  assert.deepEqual(events.at(-1), ['cancel']);
  clock(3350); turn.resolve('cancelled'); await running;
  assert.deepEqual(answer(panel).reply, { state: 'interrupted', elapsedMs: 2350 });
  assert.equal(answer(panel).text, '部分回答');
  assert.equal(panel.isCancelling, false);
});

test('a non end_turn stop reason interrupts and restores the draft', async () => {
  const { panel, client, turn } = setup();
  const running = panel.sendPrompt(); client.onText('达到限制前的回答');
  turn.resolve('max_tokens'); await running;
  assert.equal(answer(panel).reply.state, 'interrupted');
  assert.equal(panel.retryDraft, '请检查这个任务');
  assert.equal(panel.stepDone, false);
});

test('failure preserves partial text and real elapsed time', async () => {
  const { panel, client, turn, clock } = setup();
  const running = panel.sendPrompt(); client.onText('断线前的内容');
  clock(4321); turn.reject(new Error('socket disconnected')); await running;
  assert.equal(answer(panel).text, '断线前的内容');
  assert.deepEqual(answer(panel).reply, { state: 'failed', elapsedMs: 3321 });
  assert.equal(panel.messages.at(-1).text, 'socket disconnected');
  assert.equal(panel.retryDraft, '请检查这个任务');
});

test('empty end_turn leaves a failed status block instead of a false success', async () => {
  const { panel, turn } = setup();
  const running = panel.sendPrompt(); turn.resolve('end_turn'); await running;
  assert.equal(answer(panel).text, '');
  assert.equal(answer(panel).reply.state, 'failed');
  assert.equal(panel.messages.at(-1).text, '本轮未收到文本回复');
});

test('provider confirmed cancellation interrupts while unrelated errors remain failures', async () => {
  for (const message of ['请求已停止', 'network failed']) {
    const { panel, turn, clock } = setup(false);
    const running = panel.sendPrompt();
    await panel.stopPrompt();
    assert.equal(answer(panel), undefined);
    clock(2400); turn.reject(new Error(message)); await running;
    assert.equal(answer(panel).reply.state, message === '请求已停止' ? 'interrupted' : 'failed');
    assert.equal(answer(panel).reply.elapsedMs, 1400);
  }
});

test('provider context excludes empty status-only blocks and keeps real prior text', async () => {
  const { panel, turn, events } = setup(false);
  panel.messages = [
    { role: 'user', text: '上一个问题' },
    { role: 'assistant', text: '', reply: { state: 'failed', elapsedMs: 50 } },
    { role: 'assistant', text: '之前保留的回答' }
  ];
  const running = panel.sendPrompt();
  assert.deepEqual(events[0][1].map(row => row.content), ['上一个问题', '之前保留的回答', '请检查这个任务']);
  turn.resolve('新的实际回答'); await running;
  assert.equal(answer(panel).reply.state, 'completed');
});

test('a late stream/result cannot overwrite a newer turn or a detached component', async () => {
  for (const invalidate of [panel => { panel.promptSequence++; }, panel => { panel.attached = false; panel.promptSequence++; }]) {
    const { panel, client, turn } = setup();
    const running = panel.sendPrompt();
    invalidate(panel); panel.activeReply = '当前界面内容';
    client.onText('旧请求追加'); turn.resolve('end_turn'); await running;
    assert.equal(panel.activeReply, '当前界面内容');
    assert.equal(answer(panel), undefined);
  }
});

test('legacy messages do not invent elapsed metadata', () => {
  const { panel } = setup();
  assert.equal(panel.replyStatusText({ role: 'assistant', text: '历史回答' }), '');
});

test('assistant messages expose an accessible copy action', () => {
  assert.ok(source.includes("Button('复制回答'"));
  assert.ok(source.includes("accessibilityText('复制助手回答到剪贴板')"));
  assert.ok(source.includes('void this.copyReply(message)'));
});

test('copy action writes the complete assistant reply and ignores empty or non-assistant messages', async () => {
  const calls = [];
  const context = { id: 'test-ui-context' };
  const panel = makeCopyPanel(async (text, uiContext) => { calls.push({ text, uiContext }); });
  panel.getUIContext = () => context;

  await panel.copyReply({ role: 'assistant', text: '  完整回答\n保留格式  ' });
  await panel.copyReply({ role: 'system', text: '本机提示' });
  await panel.copyReply({ role: 'assistant', text: '  \n ' });

  assert.deepEqual(calls, [{ text: '  完整回答\n保留格式  ', uiContext: context }]);
});

test('late removal of the active provider waits for its terminal state before switching source', async () => {
  const { panel, turn, events, clock } = setup(false);
  panel.drafts.set('official', '官方来源的草稿');
  const running = panel.sendPrompt();
  clock(1200); panel.applyProfiles([]);
  assert.equal(panel.sourceId, 'provider', '真实请求结束前仍保留原来源');
  assert.equal(panel.isResponding, true);
  assert.equal(panel.isCancelling, true);
  assert.deepEqual(events.at(-1), ['cancel']);
  clock(2600); turn.reject(new Error('请求已停止')); await running;
  assert.equal(panel.sourceId, 'official');
  assert.equal(panel.isBusy, false);
  assert.equal(panel.isResponding, false);
  assert.equal(panel.isCancelling, false);
  assert.equal(panel.composerText, '官方来源的草稿');
  assert.equal(panel.messages.length, 0);
  assert.equal(panel.threads[0].source, '测试服务', '晚到配置移除后仍保留本轮原服务名称');
  const savedAnswer = panel.threads[0].messages.find(row => row.role === 'assistant');
  assert.deepEqual(savedAnswer.reply, { state: 'interrupted', elapsedMs: 1600 });
});
