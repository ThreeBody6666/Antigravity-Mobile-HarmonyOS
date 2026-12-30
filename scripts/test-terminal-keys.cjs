'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');

function loadMetrics() {
  const sourcePath = path.resolve(__dirname, '../feature/hish_main/src/main/ets/lib/terminalVirtualKeys.ets');
  let source = fs.readFileSync(sourcePath, 'utf8');
  source = source.replace(/^export /gm, '');
  source = stripTypeScriptTypes(source, { mode: 'strip' });
  return new Function(source + '\nreturn { getVirtualKeyMetrics };')().getVirtualKeyMetrics;
}

function rowWidth(metrics, standardKeyCount) {
  const controlCount = standardKeyCount + 1;
  return standardKeyCount * metrics.width + metrics.actionWidth +
    controlCount * metrics.margin * 2 + metrics.rowMargin * 2;
}

test('终端虚拟键按组件可用宽度适配普通键、FN键及操作按钮', () => {
  const getMetrics = loadMetrics();

  for (const availableWidth of [0.5, 120, 240, 280, 320, 360, 390, 490, 720, 960]) {
    const metrics = getMetrics(availableWidth);
    assert.ok(rowWidth(metrics, 7) <= availableWidth, `普通/FN 首排溢出：${availableWidth}vp`);
    assert.ok(rowWidth(metrics, 6) <= availableWidth, `FN 次排溢出：${availableWidth}vp`);
    assert.ok(metrics.actionWidth > 0, `设置/收起键不可用：${availableWidth}vp`);
    assert.ok(metrics.expandWidth > 0 && metrics.expandWidth <= availableWidth,
      `展开按钮宽度无效：${availableWidth}vp`);
    for (const value of Object.values(metrics)) {
      assert.ok(Number.isFinite(value) && value >= 0, `宽度 ${availableWidth}vp 产生无效尺寸`);
    }
  }

  const phone = getMetrics(360);
  const narrow = getMetrics(320);
  const tablet = getMetrics(960);
  assert.ok(narrow.width < phone.width, '窄分屏应比360vp键宽更紧凑');
  assert.equal(tablet.width, 60, '宽窗口应保留原有平板大键尺寸');
  assert.ok(tablet.width > phone.width, '宽窗口的普通键应明显大于360vp布局');
});

test('窗口缩放时 helper 每次依据新宽度计算，无设备类型缓存', () => {
  const getMetrics = loadMetrics();
  const widths = [360, 960, 320, 360];
  const results = widths.map(width => getMetrics(width));

  assert.equal(results[0].width, results[3].width, '回到原宽度时应恢复相同键宽');
  assert.notEqual(results[0].width, results[1].width, '拉宽窗口后应扩大键宽');
  assert.notEqual(results[1].width, results[2].width, '缩窄窗口后应缩小键宽');
  assert.equal(getMetrics(Number.NaN).width, getMetrics(360).width, '无效初始宽度应使用安全默认布局');
  assert.equal(getMetrics(Number.POSITIVE_INFINITY).width, getMetrics(360).width, '无限宽度应使用安全默认布局');
  assert.equal(getMetrics(0).width, getMetrics(360).width, '零宽度应使用安全默认布局');
  assert.equal(getMetrics(-1).width, getMetrics(360).width, '负宽度应使用安全默认布局');

  const component = fs.readFileSync(
    path.resolve(__dirname, '../feature/hish_main/src/main/ets/components/WebTerminal.ets'), 'utf8');
  assert.match(component, /\.onAreaChange\(\(_old: Area, next: Area\): void => \{/);
  assert.match(component, /this\.keyMetrics = getVirtualKeyMetrics\(width\)/,
    '真实组件宽度变化应更新按键布局状态');
  assert.match(component, /\.width\(this\.keyMetrics\.actionWidth\)/,
    '设置与收起按钮应使用响应式宽度');
});
