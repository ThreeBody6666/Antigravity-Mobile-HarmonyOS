'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');

const root = path.resolve(__dirname, '..');
const sourceRoot = path.join(root, 'feature/hish_main/src/main/ets');
const shellSource = fs.readFileSync(path.join(sourceRoot, 'components/WorkbenchShell.ets'), 'utf8');
const abilitySource = fs.readFileSync(path.join(sourceRoot, 'entryability/EntryAbility.ets'), 'utf8');
const optionSource = fs.readFileSync(path.join(sourceRoot, 'model/appOption.ets'), 'utf8');
const ConfigurationConstant = {
  ColorMode: { COLOR_MODE_NOT_SET: -1, COLOR_MODE_DARK: 0, COLOR_MODE_LIGHT: 1 }
};
const { COLOR_MODE_DARK: DARK, COLOR_MODE_LIGHT: LIGHT } = ConfigurationConstant.ColorMode;

function declaration(source, pattern, name) {
  const match = pattern.exec(source);
  assert.ok(match, name);
  const start = match.index;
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

function method(source, name) {
  return declaration(source, new RegExp('^  (?:private )?' + name + '\\(', 'm'), name);
}

const colorFunction = stripTypeScriptTypes(
  declaration(optionSource, /^function terminalColorIsLight\(/m, 'terminalColorIsLight'),
  { mode: 'strip' }
);
const terminalColorIsLight = new Function(colorFunction + '\nreturn terminalColorIsLight;')();
const inkConstant = (name) => {
  const match = new RegExp(`const ${name}: string = '(#[0-9A-Fa-f]{8})';`).exec(shellSource);
  assert.ok(match, name);
  return match[1];
};
const BAR_INK_DARK_ICONS = inkConstant('BAR_INK_DARK_ICONS');
const BAR_INK_LIGHT_ICONS = inkConstant('BAR_INK_LIGHT_ICONS');
const contentColorFunction = stripTypeScriptTypes(
  declaration(shellSource, /^function systemBarContentColor\(/m, 'systemBarContentColor'),
  { mode: 'strip' }
);
const systemBarContentColor = new Function(
  'BAR_INK_DARK_ICONS', 'BAR_INK_LIGHT_ICONS',
  contentColorFunction + '\nreturn systemBarContentColor;'
)(BAR_INK_DARK_ICONS, BAR_INK_LIGHT_ICONS);
const shellCode = stripTypeScriptTypes(
  'class ShellHarness {\n' + ['terminalVisible', 'syncSystemBars', 'aboutToDisappear']
    .map((name) => method(shellSource, name)).join('\n') + '\n}',
  { mode: 'strip' }
);

function shellHarness(write = () => Promise.resolve()) {
  const calls = [];
  const removedListeners = [];
  const warnings = [];
  const nativeWindow = {
    setWindowSystemBarProperties(properties) {
      calls.push({ ...properties });
      return write(properties, calls.length);
    },
    off(name, listener) { removedListeners.push({ name, listener }); }
  };
  const ShellHarness = new Function(
    'ConfigurationConstant', 'terminalColorIsLight', 'systemBarContentColor', 'hilog', shellCode + '\nreturn ShellHarness;'
  )(ConfigurationConstant, terminalColorIsLight, systemBarContentColor, { warn(...args) { warnings.push(args); } });
  const shell = Object.assign(new ShellHarness(), {
    scene: 'home', secondary: '', systemColorMode: LIGHT, terminalBgColor: '#000000',
    watchedWindow: nativeWindow, lifetime: 1, systemBarWrite: Promise.resolve(),
    keyboardEvent() {}, avoidAreaEvent() {}
  });
  return { shell, calls, removedListeners, warnings };
}

function deferred() {
  let resolve;
  const promise = new Promise((done) => { resolve = done; });
  return { promise, resolve };
}

function properties(statusLight, navigationLight) {
  return {
    statusBarColor: '#00000000', navigationBarColor: '#00000000',
    isStatusBarLightIcon: statusLight, statusBarContentColor: statusLight ? '#FFF0F2F6' : '#FF1F1E1C',
    isNavigationBarLightIcon: navigationLight,
    navigationBarContentColor: navigationLight ? '#FFF0F2F6' : '#FF1F1E1C'
  };
}

test('系统栏保持透明，图标根据系统主题、终端背景和二级页面切换', async () => {
  const scenarios = [
    { scene: 'home', mode: LIGHT, color: '#000000', status: false, navigation: false },
    { scene: 'home', mode: DARK, color: '#FFFFFF', status: true, navigation: true },
    { scene: 'terminal', mode: LIGHT, color: '#05070B', status: false, navigation: true },
    { scene: 'terminal', mode: DARK, color: '#F8F7F6', status: true, navigation: false },
    { scene: 'terminal', mode: DARK, color: '#FFF8F7F6', status: true, navigation: false },
    { scene: 'terminal', mode: LIGHT, color: '#05070B', secondary: 'settings', status: false, navigation: false },
    { scene: 'home', mode: LIGHT, color: '#000000', secondary: 'models', status: false, navigation: false },
    { scene: 'home', mode: DARK, color: '#000000', secondary: 'models', status: true, navigation: true },
    { scene: 'terminal', mode: DARK, color: '#F8F7F6', secondary: 'models', status: true, navigation: true }
  ];
  for (const scenario of scenarios) {
    const { shell, calls } = shellHarness();
    Object.assign(shell, {
      scene: scenario.scene, secondary: scenario.secondary || '',
      systemColorMode: scenario.mode, terminalBgColor: scenario.color
    });
    shell.syncSystemBars();
    await shell.systemBarWrite;
    assert.deepEqual(calls, [properties(scenario.status, scenario.navigation)], JSON.stringify(scenario));
  }
});

test('快速切换时系统栏写入串行执行，并在执行时读取最新页面和主题', async () => {
  const firstWrite = deferred();
  const firstStarted = deferred();
  const completed = [];
  let active = 0;
  let maxActive = 0;
  const { shell, calls } = shellHarness(async (value, index) => {
    active += 1;
    maxActive = Math.max(maxActive, active);
    if (index === 1) {
      firstStarted.resolve();
      await firstWrite.promise;
    }
    completed.push({ ...value });
    active -= 1;
  });
  shell.syncSystemBars();
  await firstStarted.promise;
  Object.assign(shell, { scene: 'terminal', systemColorMode: DARK, terminalBgColor: '#FFFFFF' });
  shell.syncSystemBars();
  Object.assign(shell, { systemColorMode: LIGHT, terminalBgColor: '#05070B' });
  shell.syncSystemBars();
  assert.equal(calls.length, 1);
  firstWrite.resolve();
  await shell.systemBarWrite;
  assert.equal(maxActive, 1);
  assert.equal(active, 0);
  assert.deepEqual(calls, [properties(false, false), properties(false, true), properties(false, true)]);
  assert.deepEqual(completed, calls);
});

test('页面销毁使排队请求失效，重新取得窗口后只执行新生命周期的请求', async () => {
  const firstWrite = deferred();
  const firstStarted = deferred();
  const { shell, calls, removedListeners } = shellHarness(() => {
    firstStarted.resolve();
    return firstWrite.promise;
  });
  shell.syncSystemBars();
  await firstStarted.promise;
  shell.syncSystemBars();
  shell.aboutToDisappear();
  assert.equal(shell.watchedWindow, undefined);
  assert.equal(shell.lifetime, 2);
  assert.deepEqual(removedListeners, [
    { name: 'keyboardHeightChange', listener: shell.keyboardEvent },
    { name: 'avoidAreaChange', listener: shell.avoidAreaEvent }
  ]);

  const newCalls = [];
  shell.watchedWindow = {
    setWindowSystemBarProperties(value) { newCalls.push({ ...value }); return Promise.resolve(); }
  };
  shell.systemColorMode = DARK;
  shell.syncSystemBars();
  firstWrite.resolve();
  await shell.systemBarWrite;
  assert.deepEqual(calls, [properties(false, false)]);
  assert.deepEqual(newCalls, [properties(true, true)]);
});

test('一次原生写入失败后记录原因，后续系统栏同步仍能完成', async () => {
  const { shell, calls, warnings } = shellHarness((_value, index) => {
    return index === 1 ? Promise.reject(new Error('window retired')) : Promise.resolve();
  });
  shell.syncSystemBars();
  await shell.systemBarWrite;
  shell.systemColorMode = DARK;
  shell.syncSystemBars();
  await shell.systemBarWrite;
  assert.deepEqual(calls, [properties(false, false), properties(true, true)]);
  assert.equal(warnings.length, 1);
  assert.equal(warnings[0][1], 'AGWorkbench');
  assert.equal(warnings[0].at(-1), 'window retired');
});

test('配置广播仅接受明确的深浅主题，其余配置更新不会覆盖当前主题', () => {
  const code = stripTypeScriptTypes(
    'class AbilityHarness {\n' + ['onConfigurationUpdate', 'publishSystemColorMode']
      .map((name) => method(abilitySource, name)).join('\n') + '\n}',
    { mode: 'strip' }
  );
  const values = new Map([['agSystemColorMode', LIGHT]]);
  const writes = [];
  const AbilityHarness = new Function('ConfigurationConstant', 'AppStorage', code + '\nreturn AbilityHarness;')(
    ConfigurationConstant,
    { setOrCreate(key, value) { writes.push([key, value]); values.set(key, value); } }
  );
  const ability = new AbilityHarness();
  ability.onConfigurationUpdate({ colorMode: DARK });
  assert.equal(values.get('agSystemColorMode'), DARK);
  for (const config of [
    { fontSizeScale: 1.2 }, { colorMode: undefined },
    { colorMode: ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET }, { colorMode: 99 }
  ]) {
    ability.onConfigurationUpdate(config);
    assert.equal(values.get('agSystemColorMode'), DARK);
  }
  ability.onConfigurationUpdate({ colorMode: LIGHT });
  assert.equal(values.get('agSystemColorMode'), LIGHT);
  assert.deepEqual(writes, [['agSystemColorMode', DARK], ['agSystemColorMode', LIGHT]]);
});
