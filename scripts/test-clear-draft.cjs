'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');

const source = fs.readFileSync(path.resolve(__dirname, '../feature/hish_main/src/main/ets/components/LocalAgentPanel.ets'), 'utf8');

function section(first, next) {
  const start = source.indexOf(first);
  const end = next ? source.indexOf(next, start + first.length) : source.length;
  assert.ok(start >= 0 && end > start, '找不到面板方法边界：' + first);
  return source.slice(start, end);
}

const methods = [
  section('  private setComposerText(', '  private editDraft('),
  section('  private editDraft(', '  private async clearDraft('),
  section('  private restoreClearedDraft(', '  private async applySuggestion(')
].join('\n');
const executable = stripTypeScriptTypes('class Panel {\n' + methods + '\n}', { mode: 'strip' });
const Panel = new Function(executable + '\nreturn Panel;')();

function makePanel() {
  const panel = new Panel();
  const focus = [];
  Object.assign(panel, {
    composerText: '',
    clearedDraft: '',
    isBusy: false,
    isResponding: false,
    statusText: '',
    draftIntent: { invalidate: () => {} },
    getUIContext: () => ({ getFocusController: () => ({ requestFocus: id => focus.push(id) }) })
  });
  panel.focus = focus;
  return panel;
}

test('清空后可以恢复原草稿并重新聚焦输入框', () => {
  const panel = makePanel();
  panel.clearedDraft = '整理这份构建日志';

  panel.restoreClearedDraft();

  assert.equal(panel.composerText, '整理这份构建日志');
  assert.equal(panel.clearedDraft, '');
  assert.equal(panel.statusText, '已恢复草稿。');
  assert.deepEqual(panel.focus, ['ag-draft']);
});

test('重新编辑会清除撤销缓存，清空动作可以保留缓存', () => {
  const panel = makePanel();
  panel.clearedDraft = '旧草稿';
  panel.editDraft('新草稿');
  assert.equal(panel.clearedDraft, '');

  panel.clearedDraft = '待恢复草稿';
  panel.setComposerText('', true);
  assert.equal(panel.clearedDraft, '待恢复草稿');
});

test('恢复按钮只在面板源码中绑定到撤销清空状态', () => {
  const clearMethod = section('  private async clearDraft(', '  private async applySuggestion(');
  assert.match(clearMethod, /this\.clearedDraft = original/);
  assert.match(clearMethod, /this\.setComposerText\('', true\)/);
  assert.ok(source.includes('if (this.clearedDraft && !this.composerText.trim()'));
  assert.ok(source.includes("Button('撤销清空'"));
});

test('输入框回调不会吞掉清空后的撤销缓存', () => {
  assert.match(source, /\.onChange\(\(text: string\): void => \{[\s\S]*?this\.setComposerText\(text, !!this\.clearedDraft && !text\.trim\(\)\);/);
});
