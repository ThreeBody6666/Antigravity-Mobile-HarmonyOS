'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');

const ets = path.resolve(__dirname, '../feature/hish_main/src/main/ets');
const source = fs.readFileSync(path.join(ets, 'components/WorkbenchShell.ets'), 'utf8');
const breakpoints = fs.readFileSync(path.join(ets, 'model/StudioBreakpoints.ets'), 'utf8');
const code = stripTypeScriptTypes(breakpoints.replace('export class', 'class'), { mode: 'strip' });
const StudioBreakpoints = new Function(code + '\nreturn StudioBreakpoints;')();
const { useSideBar } = StudioBreakpoints;

const FoldStatus = {
  FOLD_STATUS_UNKNOWN: 0,
  FOLD_STATUS_EXPANDED: 1,
  FOLD_STATUS_FOLDED: 2,
  FOLD_STATUS_HALF_FOLDED: 3,
  FOLD_STATUS_EXPANDED_WITH_SECOND_EXPANDED: 11,
  FOLD_STATUS_FOLDED_WITH_SECOND_EXPANDED: 12
};

function shellWithDisplay(initialStatus) {
  const methods = source.match(/^  (?:private )?(?:watchFold|updateNavigationLayout|aboutToDisappear)\(.*?^  \}/gms);
  assert.equal(methods.length, 3);
  const harness = stripTypeScriptTypes('class Shell {\n' + methods.join('\n') + '\n}', { mode: 'strip' });
  const display = {
    FoldStatus,
    isFoldable: () => initialStatus !== undefined,
    getFoldStatus: () => initialStatus,
    on(name, listener) {
      assert.equal(name, 'foldStatusChange');
      this.listener = listener;
    },
    off(name, listener) {
      assert.equal(name, 'foldStatusChange');
      assert.equal(listener, this.listener);
      this.listener = undefined;
    }
  };
  const Shell = new Function('display', 'StudioBreakpoints', harness + '\nreturn Shell;')(display, StudioBreakpoints);
  const shell = Object.assign(new Shell(), { areaWidth: 0, areaHeight: 0, lifetime: 1, wide: false });
  shell.watchFold(shell.lifetime);
  function resize(width, height) {
    shell.areaWidth = width;
    shell.areaHeight = height;
    shell.updateNavigationLayout();
  }
  return { shell, display, resize };
}

test('竖向内屏展开使用侧栏，分屏宽度不足则保留页签', () => {
  assert.equal(useSideBar(2210 / 3.125, 2416 / 3.125, true), true);
  assert.equal(useSideBar(600, 770, true), true);
  assert.equal(useSideBar(599, 770, true), false);
  assert.equal(useSideBar(1080 / 3.125, 2444 / 3.125, false), false);
  assert.equal(useSideBar(Infinity, 700, true), false);
  assert.equal(useSideBar(840, 0, true), false);
});

test('普通设备沿用横屏断点，窄横屏手机和竖屏平板保留页签', () => {
  const { shell, display, resize } = shellWithDisplay();
  assert.equal(display.listener, undefined);
  resize(780, 360);
  assert.equal(shell.wide, false);
  resize(800, 1280);
  assert.equal(shell.wide, false);
  resize(720, 480);
  assert.equal(shell.wide, true);
  resize(2560 / 2.25, 1600 / 2.25);
  assert.equal(shell.wide, true);
});

test('窗口先变或姿态先变均能切换；合盖与半开时不保留侧栏', () => {
  const { shell, display, resize } = shellWithDisplay(FoldStatus.FOLD_STATUS_FOLDED);
  resize(707, 773);
  assert.equal(shell.wide, false);
  display.listener(FoldStatus.FOLD_STATUS_EXPANDED);
  assert.equal(shell.wide, true);
  display.listener(FoldStatus.FOLD_STATUS_HALF_FOLDED);
  resize(850, 620);
  assert.equal(shell.wide, false);
  display.listener(FoldStatus.FOLD_STATUS_FOLDED);
  resize(346, 782);
  display.listener(FoldStatus.FOLD_STATUS_EXPANDED);
  assert.equal(shell.wide, false);
  resize(707, 773);
  assert.equal(shell.wide, true);
  resize(400, 773);
  assert.equal(shell.wide, false);
});

test('初始展开能直接进入侧栏，未知姿态回退，离页后不再接受旧回调', () => {
  const { shell, display, resize } = shellWithDisplay(FoldStatus.FOLD_STATUS_EXPANDED);
  resize(707, 773);
  assert.equal(shell.wide, true);
  display.listener(FoldStatus.FOLD_STATUS_UNKNOWN);
  assert.equal(shell.wide, false);
  const lateCallback = display.listener;
  shell.aboutToDisappear();
  assert.equal(display.listener, undefined);
  lateCallback(FoldStatus.FOLD_STATUS_EXPANDED);
  assert.equal(shell.wide, false);
});
