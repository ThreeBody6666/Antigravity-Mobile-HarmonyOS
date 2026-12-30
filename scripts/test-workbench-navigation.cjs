'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');

const root = path.resolve(__dirname, '..');
const shellPath = path.join(root, 'feature/hish_main/src/main/ets/components/WorkbenchShell.ets');
const flowPath = path.join(root, 'feature/hish_main/src/main/ets/model/WorkbenchFlow.ets');

async function loadFlow() {
  const source = fs.readFileSync(flowPath, 'utf8');
  return import('data:text/javascript;base64,' + Buffer.from(stripTypeScriptTypes(source, { mode: 'strip' })).toString('base64'));
}

function method(source, name) {
  const start = source.indexOf('  private ' + name + '(');
  assert.notEqual(start, -1, name);
  const body = source.indexOf('{', start);
  let end = body + 1;
  let depth = 1;
  for (; end < source.length && depth > 0; end += 1) {
    if (source[end] === '{') depth += 1;
    else if (source[end] === '}') depth -= 1;
  }
  assert.equal(depth, 0, name);
  return source.slice(start, end);
}

async function shellNavigation(scene = 'home') {
  const source = fs.readFileSync(shellPath, 'utf8');
  const methods = ['sideIndex', 'openHistory', 'railSelect', 'showSecondary', 'hideSecondary']
    .map((name) => method(source, name));
  const bindings = source.split('\n')
    .filter((line) => /^\s*this\.navRow\('(首页|智能体|搜索历史|项目目录|终端)'/.test(line))
    .join('\n');
  const code = stripTypeScriptTypes(
    'class ShellNavigation {\n' + methods.join('\n') + '\nrailRows(){\n' + bindings + '\n}\n}',
    { mode: 'strip' }
  );
  const { workbenchIndex, workbenchScene } = await loadFlow();
  const ShellNavigation = new Function('workbenchIndex', 'workbenchScene', '$r', code + '\nreturn ShellNavigation;')(
    workbenchIndex,
    workbenchScene,
    (value) => value
  );
  const selected = [];
  const opened = [];
  const created = [];
  const rows = [];
  const nav = Object.assign(new ShellNavigation(), {
    scene,
    historyOpen: false,
    secondary: '',
    onSelect(next) { selected.push(next); this.scene = next; },
    onHistory() { opened.push('history'); },
    onNew() { created.push('new'); },
    navRow(title, icon, active, action) { rows.push({ title, active, action }); }
  });
  const readRows = () => { rows.length = 0; nav.railRows(); return rows.slice(); };
  return { nav, selected, opened, created, readRows };
}

test('navigation: wide rail has one selected row for every primary scene', async () => {
  const titles = ['首页', '智能体', '搜索历史', '项目目录', '终端'];
  for (const [scene, title] of [['home', '首页'], ['chat', '智能体'], ['workspace', '项目目录'], ['terminal', '终端']]) {
    const { nav, readRows } = await shellNavigation(scene);
    assert.deepEqual(readRows().map((row) => row.title), titles);
    assert.deepEqual(readRows().filter((row) => row.active).map((row) => row.title), [title]);
    for (const route of ['history', 'record']) {
      nav.showSecondary(route);
      assert.deepEqual(readRows().filter((row) => row.active).map((row) => row.title), ['搜索历史'], scene + ' ' + route);
      nav.hideSecondary(route);
      assert.deepEqual(readRows().filter((row) => row.active).map((row) => row.title), [title]);
    }
  }
});

test('navigation: agent entry selects chat without creating a conversation', async () => {
  for (const scene of ['home', 'chat', 'workspace', 'terminal']) {
    const { nav, selected, created, readRows } = await shellNavigation(scene);
    nav.showSecondary('history');
    readRows().find((row) => row.title === '智能体').action();
    assert.deepEqual(selected, ['chat'], scene);
    assert.deepEqual(created, [], scene);
    assert.equal(nav.historyOpen, false);
    assert.deepEqual(readRows().filter((row) => row.active).map((row) => row.title), ['智能体']);
  }
});

test('navigation: delayed destination callbacks cannot clear current history state', async () => {
  for (const [previous, current] of [['history', 'record'], ['record', 'history']]) {
    const { nav } = await shellNavigation('workspace');
    nav.showSecondary(previous);
    nav.showSecondary(current);
    nav.hideSecondary(previous);
    assert.equal(nav.secondary, current);
    assert.equal(nav.sideIndex(), 4);
    nav.hideSecondary(current);
    assert.equal(nav.sideIndex(), 2);
    nav.showSecondary('settings');
    nav.hideSecondary(current);
    assert.equal(nav.secondary, 'settings');
    assert.equal(nav.historyOpen, false);
  }
});
