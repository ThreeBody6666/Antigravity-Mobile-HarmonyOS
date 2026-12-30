const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');

const componentDir = path.resolve(__dirname, '../feature/hish_main/src/main/ets/components');
const homeSource = fs.readFileSync(path.join(componentDir, 'HomePane.ets'), 'utf8');
const panelSource = fs.readFileSync(path.join(componentDir, 'LocalAgentPanel.ets'), 'utf8');

function sourceSection(source, first, next) {
  const start = source.indexOf(first);
  const end = source.indexOf(next, start + first.length);
  assert.notEqual(start, -1, 'method section starts');
  assert.notEqual(end, -1, 'method section ends');
  return source.slice(start, end);
}

const templateMethod = sourceSection(panelSource, '  private async startWithTemplate(', '  private editDraft(');
const executable = stripTypeScriptTypes('class Panel {\n' + templateMethod + '\n}', { mode: 'strip' });
const Panel = new Function(executable + '\nreturn Panel;')();

test('home quick-start actions provide task-specific editable prompts', () => {
  for (const label of ['解释代码', '排查错误', '整理方案']) assert.ok(homeSource.includes(`label: '${label}'`));
  assert.match(homeSource, /!this\.returning\(\) && !this\.busy/);
  assert.match(homeSource, /不会立即发送/);
  assert.match(panelSource, /onPrompt: \(prompt: string\): void => \{ void this\.startWithTemplate\(prompt\); \}/);
});

test('a quick-start prompt opens a new conversation and fills a draft without sending', async () => {
  const events = [];
  const panel = new Panel();
  panel.newConversation = async () => { events.push('new'); return true; };
  panel.editDraft = (prompt) => { events.push(['draft', prompt]); };

  await panel.startWithTemplate('解释这段代码');

  assert.deepEqual(events, ['new', ['draft', '解释这段代码']]);
  assert.equal(panel.statusText, '模板已放入草稿，请检查后发送。');
});

test('canceling new conversation leaves the existing draft untouched', async () => {
  const events = [];
  const panel = new Panel();
  panel.newConversation = async () => { events.push('new'); return false; };
  panel.editDraft = (prompt) => { events.push(['draft', prompt]); };

  await panel.startWithTemplate('不可覆盖的草稿');

  assert.deepEqual(events, ['new']);
  assert.equal(panel.statusText, undefined);
});
