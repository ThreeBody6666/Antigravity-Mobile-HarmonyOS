'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { stripTypeScriptTypes } = require('node:module');

async function loadOptions() {
  let source = fs.readFileSync(path.resolve(__dirname, '../feature/hish_main/src/main/ets/model/appOption.ets'), 'utf8');
  source = source.replace(/^import .*;\r?\n/gm, '').replace(/^export default appOption\r?\n/gm, '');
  source = source.replace(/^export \{.*\}\r?\n/gm, '');
  source = stripTypeScriptTypes(source, { mode: 'strip' });
  return new Function(source + '\nreturn { normalizeTerminalColor, terminalColorIsLight };')();
}

test('终端颜色统一处理 ArkUI 八位颜色与 CSS 顺序，并保持亮度判断一致', async () => {
  const { normalizeTerminalColor, terminalColorIsLight } = await loadOptions();
  assert.equal(normalizeTerminalColor('#FF112233'), '#112233FF');
  assert.equal(normalizeTerminalColor('#112233'), '#112233');
  assert.equal(normalizeTerminalColor('#80FFFFFF'), '#FFFFFF80');
  assert.equal(normalizeTerminalColor('bad'), '#000000');
  assert.equal(terminalColorIsLight('#FFFFFFFF'), true);
  assert.equal(terminalColorIsLight('#80FFFFFF'), true);
  assert.equal(terminalColorIsLight('#FF000000'), false);
  assert.equal(terminalColorIsLight('#zzzzzzzz'), false);
});

test('首次布局前同步原生背景，主题切换同步正文、光标、选区与输入法', () => {
  const js = fs.readFileSync(path.resolve(__dirname, '../feature/hish_main/src/main/resources/rawfile/term/term.js'), 'utf8');
  const variables = new Map();
  const pending = [];
  const context = {
    exports: {}, term: null, console,
    native: { getBackgroundColor: () => '#F5F4EF' },
    document: {
      body: { style: { setProperty: (key, value) => variables.set(key, value) } },
      documentElement: { style: {} }
    },
    setTimeout: (callback, ms) => pending.push({ callback, ms })
  };
  context.window = context;
  vm.createContext(context);
  vm.runInContext(js.slice(js.indexOf('exports.setBackgroundColor ='), js.indexOf('exports.setBackgroundImage =')), context);
  vm.runInContext(js.slice(js.indexOf('window.onload ='), js.indexOf('function syncPrefs()')), context);
  context.onload();
  assert.equal(context.document.body.style.backgroundColor, '#F5F4EF');
  assert.equal(context.document.documentElement.style.backgroundColor, '#F5F4EF');
  assert.equal(pending.length, 1);
  assert.equal(pending[0].ms, 300);
  assert.equal(variables.get('--terminal-composition-background'), '#F5F4EF');

  context.term = { options: { theme: { red: '#CC0000' } } };
  context.exports.setBackgroundColor('#F5F4EF');
  const light = context.term.options.theme;
  assert.equal(light.foreground, '#17212B');
  assert.equal(light.cursor, '#17212B');
  assert.equal(light.selectionBackground, 'rgba(23, 33, 43, 0.22)');
  assert.equal(light.selectionInactiveBackground, light.selectionBackground);
  assert.equal(light.red, '#CC0000');
  context.exports.setBackgroundColor('#101B2D');
  assert.equal(context.term.options.theme.foreground, '#FFFFFF');
  assert.equal(context.term.options.theme.cursor, '#FFFFFF');
  assert.equal(variables.get('--terminal-composition-background'), '#101B2D');
  context.exports.setBackgroundColor('invalid');
  assert.equal(context.document.body.style.backgroundColor, '#000000');

  const css = fs.readFileSync(path.resolve(__dirname, '../feature/hish_main/src/main/resources/rawfile/term/term.css'), 'utf8');
  assert.match(css, /\.composition-view\s*\{[^}]*--terminal-composition-background[^}]*--terminal-foreground/);
  assert.match(css, /body\s*\{[^}]*background:\s*transparent/);
  assert.match(css, /box-sizing:\s*border-box/);
  const html = fs.readFileSync(path.resolve(__dirname, '../feature/hish_main/src/main/resources/rawfile/term/term.html'), 'utf8');
  assert.match(html, /background-color:\s*transparent/);
});
