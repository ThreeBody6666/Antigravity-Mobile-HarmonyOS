'use strict';
// 在隔离的 UIAbility 模拟环境中验证显式启动和懒启动，不连接设备或启动真实虚拟机。
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');

const ROOT = path.resolve(__dirname, '..');
const abilityPath = path.join(ROOT, 'feature/hish_main/src/main/ets/entryability/EntryAbility.ets');
const source = fs.readFileSync(abilityPath, 'utf8');

function loadAbility(runtime, appOption) {
  class UIAbility {}
  const deps = {
    UIAbility,
    AbilityConstant: { LaunchParam: {} },
    ConfigurationConstant: { ColorMode: { COLOR_MODE_NOT_SET: -1, COLOR_MODE_DARK: 0, COLOR_MODE_LIGHT: 1 } },
    bundleManager: { BundleFlag: { GET_BUNDLE_INFO_WITH_APPLICATION: 1 }, async getBundleInfoForSelf() { return {}; } },
    hilog: { info() {}, warn() {}, error() {} },
    window: {}, KeyboardAvoidMode: { RESIZE: 1 },
    appOption,
    deviceInfo: { deviceType: 'tablet' },
    AppStorage: runtime.store,
    SerialConsole: { async connect() { runtime.calls.connects++; } },
    registerOfficialBoot(callback) { runtime.calls.officialBoot = callback; }, clearOfficialBoot() {},
    defaultEmulator: { id: 'default', rootFilesystem: 'rootfs' }, defaultRootfs: { path: 'rootfs' },
    startVm() { return false; },
    bundleManagerUnused: undefined,
    util: { format(value) { return value; } },
    common: {}, preference: {}, fs: {}, napi: {}, fileUri: {}, picker: {},
    CursorShape: {}, UserFont: {}, LOCAL_ACP_ASSET: '', LOCAL_ACP_DIRECTORY: '',
    canIUse() { return false; },
  };
  // EntryAbility 的部分 import 没有以分号结尾，按整行移除，避免测试装载器把模块语句送入 Function。
  const withoutImports = source.replace(/^\uFEFF/, '').replace(/^import[^\r\n]*\r?\n/gm, '').replace(/^export default /m, '');
  const executable = stripTypeScriptTypes(withoutImports, { mode: 'strip' });
  return new Function(...Object.keys(deps), executable + '\nreturn EntryAbility;')(...Object.values(deps));
}

function harness(temporaryId, vmStarts = true) {
  const values = new Map([
    ['emulators', [
      { id: 'default', name: '默认虚拟机', rootVda: '/dev/sda' },
      { id: 'selected', name: '用户选择的虚拟机', rootVda: '/dev/vda' },
    ]],
    ['defaultStartEmulator', 'default'],
  ]);
  const calls = { extracts: 0, connects: 0, starts: [], toasts: [], officialBoot: undefined };
  const appOption = {
    appTempDir: 'appTempDir', appFilesDir: 'appFilesDir', kernel: 'kernel',
    currentEmulatorStatus: 'currentEmulatorStatus', currentRunningEmulator: 'currentRunningEmulator',
    temporaryStartEmulator: 'temporaryStartEmulator', defaultStartEmulator: 'defaultStartEmulator',
    emulators: 'emulators', sharedHost: 'sharedHost', sharedGuest: 'sharedGuest', keepScreenOn: 'keepScreenOn',
  };
  const store = {
    get(key) { return values.get(key); },
    set(key, value) { values.set(key, value); },
    setOrCreate(key, value) { values.set(key, value); },
  };
  const EntryAbility = loadAbility({ calls, store }, appOption);
  const uiContext = {
    setKeyboardAvoidMode() {},
    getPromptAction() { return { showToast(options) { calls.toasts.push(options); } }; },
  };
  const mainWindow = {
    getUIContext() { return uiContext; }, setWindowKeepScreenOn() {},
  };
  let onContentLoaded;
  const windowStage = {
    loadContent(_page, callback) { onContentLoaded = callback; },
    getMainWindowSync() { return mainWindow; },
  };
  const appContext = { filesDir: '/app/files', tempDir: '/app/temp' };
  const ability = new EntryAbility();
  ability.context = { config: { colorMode: 1 }, getApplicationContext() { return appContext; } };
  ability.loadPreferences = async () => temporaryId;
  ability.prepareForSharedFolder = async () => {};
  ability.extractKernelAndRootFilesystem = async () => { calls.extracts++; };
  ability.startDefaultEmulator = (id) => {
    calls.starts.push(id);
    if (vmStarts) store.setOrCreate(appOption.currentEmulatorStatus, 'RUNNING');
    else {
      store.set(appOption.currentRunningEmulator, undefined);
      store.setOrCreate(appOption.currentEmulatorStatus, 'ABNORMAL');
    }
    return { portsSkipped: [], vmStarted: vmStarts };
  };
  ability.promptPortUsedMessage = () => {};
  ability.promptRootVdaMessage = () => {};

  return {
    ability, appContext, appOption, calls, store, uiContext, windowStage,
    async create() {
      await ability.onWindowStageCreate(windowStage);
      await onContentLoaded({ code: 0 });
      await new Promise((resolve) => setImmediate(resolve));
    },
    get onContentLoaded() { return onContentLoaded; },
    captureOfficialBoot(callback) { calls.officialBoot = callback; },
  };
}

test('仅消费到的显式请求启动，并把选择的配置 ID 传给启动器', async () => {
  const h = harness('selected');
  await h.create();
  assert.deepEqual(h.calls.starts, ['selected']);
  assert.equal(h.calls.extracts, 1);
  assert.equal(h.store.get(h.appOption.currentEmulatorStatus), 'RUNNING');
  assert.equal(h.store.get(h.appOption.temporaryStartEmulator), undefined);
  assert.deepEqual(h.calls.toasts, []);
});

test('普通冷启动不自动运行虚拟机，官方懒启动仍使用默认配置', async () => {
  const h = harness(undefined);
  await h.create();
  assert.deepEqual(h.calls.starts, []);
  assert.equal(h.calls.extracts, 0);
  assert.equal(typeof h.calls.officialBoot, 'function');
  await h.calls.officialBoot();
  assert.deepEqual(h.calls.starts, ['default']);
  assert.equal(h.calls.extracts, 1);
});

test('显式虚拟机启动失败会保留异常状态并提示用户', async () => {
  const h = harness('selected', false);
  await h.create();
  assert.deepEqual(h.calls.starts, ['selected']);
  assert.equal(h.store.get(h.appOption.currentEmulatorStatus), 'ABNORMAL');
  assert.equal(h.store.get(h.appOption.currentRunningEmulator), undefined);
  assert.equal(h.calls.toasts.length, 1);
  assert.match(h.calls.toasts[0].message, /本机 Linux 启动失败/);
});

test('启动请求只在页面加载成功后执行，且配置缺失时不会回退启动默认虚拟机', async () => {
  const h = harness('missing');
  await h.ability.onWindowStageCreate(h.windowStage);
  await h.onContentLoaded({ code: 1 });
  await new Promise((resolve) => setImmediate(resolve));
  assert.deepEqual(h.calls.starts, []);
  assert.equal(h.calls.extracts, 0);
});

test('临时请求由偏好读取返回值传递，普通懒启动无条件注册但不预先执行', () => {
  assert.match(source, /const temporaryStartEmulator = await this\.loadPreferences\(appContext\)/);
  assert.match(source, /registerOfficialBoot\(async \(\): Promise<void> => \{\s*await this\.startEmulator\(appContext\)/);
  assert.match(source, /if \(temporaryStartEmulator\)\s*\{\s*void this\.startTemporaryEmulator\(appContext, uiContext, temporaryStartEmulator\)/);
  assert.match(source, /return temporaryStart;\s*\}/);
});

test('清除一次性启动偏好后会等待 flush 完成再返回请求 ID', async () => {
  const appOption = { temporaryStartEmulator: 'temporaryStartEmulator' };
  const EntryAbility = loadAbility({ calls: {}, store: {} }, appOption);
  const ability = new EntryAbility();
  const calls = [];
  let finishFlush;
  let resolved = false;
  const appPref = {
    async get(key, fallback) {
      calls.push(['get', key, fallback]);
      return 'selected';
    },
    deleteSync(key) { calls.push(['delete', key]); },
    flush() {
      calls.push(['flush']);
      return new Promise((resolve) => { finishFlush = resolve; });
    },
  };

  const pending = ability.getAndClearTemporaryStartEmulator(appPref).then((id) => {
    resolved = true;
    return id;
  });
  await Promise.resolve();
  assert.deepEqual(calls, [
    ['get', 'temporaryStartEmulator', undefined],
    ['delete', 'temporaryStartEmulator'],
    ['flush'],
  ]);
  assert.equal(resolved, false);

  finishFlush();
  assert.equal(await pending, 'selected');
  assert.equal(resolved, true);
});
