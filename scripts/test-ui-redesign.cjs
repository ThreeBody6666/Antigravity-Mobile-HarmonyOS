'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const ets = path.join(root, 'feature/hish_main/src/main/ets/components');
const res = path.join(root, 'feature/hish_main/src/main/resources');

const homeSource = fs.readFileSync(path.join(ets, 'HomePane.ets'), 'utf8');
const panelSource = fs.readFileSync(path.join(ets, 'LocalAgentPanel.ets'), 'utf8');
const shellSource = fs.readFileSync(path.join(ets, 'WorkbenchShell.ets'), 'utf8');
const abilitySource = fs.readFileSync(path.join(root, 'feature/hish_main/src/main/ets/entryability/EntryAbility.ets'), 'utf8');
const settingsBaseSource = fs.readFileSync(path.join(ets, 'SettingsBase.ets'), 'utf8');
const lightColors = JSON.parse(fs.readFileSync(path.join(res, 'base/element/ag_workbench_colors.json'), 'utf8')).color;
const darkColors = JSON.parse(fs.readFileSync(path.join(res, 'dark/element/ag_workbench_colors.json'), 'utf8')).color;
const hishBaseColor = JSON.parse(fs.readFileSync(path.join(res, 'base/element/color.json'), 'utf8')).color;
const hishDarkColor = JSON.parse(fs.readFileSync(path.join(res, 'dark/element/color.json'), 'utf8')).color;
const phoneBaseColor = JSON.parse(fs.readFileSync(path.join(root, 'product/phone/src/main/resources/base/element/color.json'), 'utf8')).color;
const phoneDarkColor = JSON.parse(fs.readFileSync(path.join(root, 'product/phone/src/main/resources/dark/element/color.json'), 'utf8')).color;

const colorMap = (list) => Object.fromEntries(list.map((c) => [c.name, c.value]));

test('首页取消过大的新建对话按钮，提供居中问候语、大圆角悬浮输入框与克制快捷模板', () => {
  assert.ok(!homeSource.includes("'新建对话'"), '首页不应保留旧版大号新建对话主按钮');
  assert.match(homeSource, /id\('ag-home-draft'\)/);
  assert.match(homeSource, /alignItems\(HorizontalAlign\.Center\)/);
  assert.match(homeSource, /border\(\{\s*width:\s*1,\s*color:\s*\$r\('app\.color\.ag_line'\),\s*radius:\s*26\s*\}\)/);
  assert.match(homeSource, /systemMaterial\(this\.mat\.material\)/);
  assert.match(panelSource, /draftText:\s*this\.composerText/);
  assert.match(panelSource, /onDraftChange:\s*\(value:\s*string\)/);
});

test('对话页将模型选择、附件入口与发送整合进悬浮输入框，并居中对话区', () => {
  assert.match(panelSource, /sys\.symbol\.paperclip/);
  assert.match(panelSource, /切换账号与模型，当前/);
  assert.match(panelSource, /systemMaterial\(this\.studioMat\.material\)/);
  assert.ok(!panelSource.includes('this.vendor.bar.builder('), '对话输入区不应再叠加重复的独立动作栏');
  assert.match(panelSource, /constraintSize\(\{\s*maxWidth:\s*720/);
});

test('浅色采用瓷白画布，深色采用墨黑画布，且系统栏文字对比色一致', () => {
  const light = colorMap(lightColors);
  const dark = colorMap(darkColors);
  assert.equal(light.ag_canvas, '#F7F8FA');
  assert.equal(light.ag_rail, '#F1F3F6');
  assert.equal(dark.ag_canvas, '#0A0B0E');
  assert.equal(dark.ag_rail, '#111318');
  assert.equal(light.ag_ink, '#1F1E1C');
  assert.equal(dark.ag_ink, '#F0F2F6');
  assert.match(shellSource, /BAR_INK_DARK_ICONS:\s*string\s*=\s*'#FF1F1E1C'/);
  assert.match(shellSource, /BAR_INK_LIGHT_ICONS:\s*string\s*=\s*'#FFF0F2F6'/);
});

test('窗口启用端到端全屏沉浸式布局并同步顶部与底部避让区', () => {
  assert.match(abilitySource, /setWindowLayoutFullScreen\(true\)/);
  assert.match(shellSource, /TYPE_SYSTEM/);
  assert.match(shellSource, /TYPE_NAVIGATION_INDICATOR/);
  assert.match(shellSource, /AppStorage\.setOrCreate\('agSafeTop'/);
  assert.match(shellSource, /AppStorage\.setOrCreate\('agSafeBottom'/);
  assert.match(shellSource, /expandSafeArea\(\[SafeAreaType\.SYSTEM\],\s*\[SafeAreaEdge\.TOP,\s*SafeAreaEdge\.BOTTOM\]\)/);
  assert.match(homeSource, /@StorageProp\('agSafeTop'\)/);
  assert.match(homeSource, /@StorageProp\('agSafeBottom'\)/);
});

test('设置页卡片与启动窗背景对齐瓷白浅色与墨黑深色主题', () => {
  assert.match(settingsBaseSource, /\$r\('app\.color\.ag_sheet'\)/);
  assert.match(settingsBaseSource, /\$r\('app\.color\.ag_line'\)/);
  assert.equal(colorMap(hishBaseColor).start_window_background, '#F7F8FA');
  assert.equal(colorMap(hishDarkColor).start_window_background, '#0A0B0E');
  assert.equal(colorMap(phoneBaseColor).start_window_background, '#F7F8FA');
  assert.equal(colorMap(phoneDarkColor).start_window_background, '#0A0B0E');
});

test('统一动效模块与核心页面接入弹簧曲线、组件转场、焦点光晕与触控回弹', () => {
  const motionSource = fs.readFileSync(path.join(root, 'feature/hish_main/src/main/ets/model/StudioMotion.ets'), 'utf8');
  const extSource = fs.readFileSync(path.join(ets, 'ExtensionLibrary.ets'), 'utf8');

  assert.match(motionSource, /static\s+spring\(/);
  assert.match(motionSource, /static\s+quickSpring\(/);
  assert.match(motionSource, /static\s+gentleSpring\(/);
  assert.match(motionSource, /TransitionEffect\.OPACITY/);
  const motionCode = motionSource.replace(/\/\/.*$/gm, '');
  assert.ok(!motionCode.includes('this.'), 'StudioMotion 静态方法不应使用 this.');

  assert.match(homeSource, /StudioMotion/);
  assert.match(homeSource, /composerFocused/);
  assert.match(homeSource, /clickEffect\(StudioMotion\./);
  assert.match(homeSource, /transition\(StudioMotion\.enterUp/);

  assert.match(panelSource, /StudioMotion/);
  assert.match(panelSource, /draftFocused/);
  assert.match(panelSource, /pulseActive/);
  assert.match(panelSource, /iterations:\s*-1/);
  assert.match(panelSource, /PlayMode\.Alternate/);
  assert.match(panelSource, /transition\(StudioMotion\.enterUp/);
  assert.match(panelSource, /scrollEdge\(Edge\.Bottom\)/);

  assert.match(shellSource, /StudioMotion/);
  assert.match(shellSource, /animationDuration\(240\)/);
  assert.match(shellSource, /clickEffect\(StudioMotion\.PRESS_ROW\)/);
  assert.match(shellSource, /opacity\(this\.scene === 'home' && this\.secondary\.length === 0 \? 1 : 0\)/);

  assert.match(extSource, /StudioMotion/);
  assert.match(extSource, /clickEffect\(StudioMotion\.PRESS_PILL\)/);
  assert.match(extSource, /transition\(StudioMotion\.enterUp/);
});

test('桌面应用名统一为 Antigravity，且模型中心使用瓷白/墨黑玻璃卡片样式', () => {
  const stringMap = (relPath) => Object.fromEntries(
    JSON.parse(fs.readFileSync(path.join(root, relPath), 'utf8')).string.map((s) => [s.name, s.value])
  );
  assert.equal(stringMap('AppScope/resources/base/element/string.json').app_name, 'Antigravity');
  assert.equal(stringMap('product/phone/src/main/resources/base/element/string.json').EntryAbility_label, 'Antigravity');
  assert.equal(stringMap('feature/hish_main/src/main/resources/base/element/string.json').EntryAbility_label, 'Antigravity');
  assert.equal(stringMap('feature/hish_main/src/main/resources/zh_CN/element/string.json').EntryAbility_label, 'Antigravity');

  assert.match(panelSource, /private modelCenter\(\)[\s\S]*?borderRadius\(18\)[\s\S]*?ag_sheet/);
});

test('设置页二级弹窗、开源许可及次级表单页统一瓷白/墨黑深浅色与卡片动效', () => {
  const settingsSource = fs.readFileSync(path.join(root, 'feature/hish_main/src/main/ets/components/SettingsContent.ets'), 'utf8');
  const openSource = fs.readFileSync(path.join(root, 'feature/hish_main/src/main/ets/components/OpenSourceContent.ets'), 'utf8');
  const licenseHtml = fs.readFileSync(path.join(root, 'feature/hish_main/src/main/resources/rawfile/pages/license.html'), 'utf8');
  const accountSource = fs.readFileSync(path.join(root, 'feature/hish_main/src/main/ets/components/OfficialAccountPane.ets'), 'utf8');
  const providerSource = fs.readFileSync(path.join(root, 'feature/hish_main/src/main/ets/components/ProviderEditor.ets'), 'utf8');
  const factorySource = fs.readFileSync(path.join(root, 'feature/hish_main/src/main/ets/components/ExtensionFactory.ets'), 'utf8');

  assert.match(settingsSource, /backgroundColor:\s*\$r\('app\.color\.ag_sheet'\)/);
  assert.match(settingsSource, /buildAboutMe\(\)[\s\S]*?fontColor\(\$r\('app\.color\.ag_ink'\)\)/);
  assert.match(settingsSource, /buildColorPicker\(\)[\s\S]*?ag_accent[\s\S]*?ag_canvas/);

  assert.match(openSource, /WebDarkMode\.Auto/);
  assert.match(openSource, /ag_sheet/);
  assert.doesNotMatch(openSource, /#000000/);

  assert.match(licenseHtml, /prefers-color-scheme:\s*dark/);
  assert.doesNotMatch(licenseHtml, /width:\s*600px/);

  for (const src of [accountSource, providerSource, factorySource]) {
    assert.match(src, /ag_sheet/);
    assert.match(src, /StudioMotion\.PRESS_PILL/);
  }
});

test('次级页面容器统一 ag_canvas、终端横幅与用户态文案归属 Antigravity，且全部 ag_* 令牌有定义', () => {
  const pageFiles = [
    'feature/hish_main/src/main/ets/pages/GuideWebPage.ets',
    'feature/hish_main/src/main/ets/pages/UserGuidePage.ets',
    'feature/hish_main/src/main/ets/pages/SettingsPage.ets',
    'feature/hish_main/src/main/ets/pages/SharedFolderPage.ets',
    'feature/hish_main/src/main/ets/pages/EmulatorManagementPage.ets',
    'feature/hish_main/src/main/ets/pages/RootfsManagement.ets',
    'feature/hish_main/src/main/ets/pages/EditEmulator.ets'
  ];
  for (const rel of pageFiles) {
    const src = fs.readFileSync(path.join(root, rel), 'utf8');
    assert.match(src, /ag_canvas/, `${rel} should use ag_canvas background`);
  }
  const guideWeb = fs.readFileSync(path.join(root, pageFiles[0]), 'utf8');
  assert.match(guideWeb, /WebDarkMode\.Auto/);
  assert.doesNotMatch(guideWeb, /sys\.color\.black/);

  const termJs = fs.readFileSync(path.join(root, 'feature/hish_main/src/main/resources/rawfile/term/term.js'), 'utf8');
  assert.match(termJs, /Antigravity Linux Shell is starting/);
  assert.doesNotMatch(termJs, /HiSH is starting/);

  for (const rel of [
    'feature/hish_main/src/main/resources/base/element/string.json',
    'feature/hish_main/src/main/resources/zh_CN/element/string.json'
  ]) {
    const entries = JSON.parse(fs.readFileSync(path.join(root, rel), 'utf8')).string;
    for (const item of entries) {
      if (item.name === 'based_on_hish') continue;
      assert.doesNotMatch(item.value, /HiSH/i, `${rel} key ${item.name} still mentions HiSH`);
    }
  }

  const definedColors = new Set(
    JSON.parse(
      fs.readFileSync(path.join(root, 'feature/hish_main/src/main/resources/base/element/ag_workbench_colors.json'), 'utf8')
    ).color.map((c) => c.name)
  );
  const etsDir = path.join(root, 'feature/hish_main/src/main/ets');
  const walk = (dir) => fs.readdirSync(dir, { withFileTypes: true }).flatMap((d) =>
    d.isDirectory() ? walk(path.join(dir, d.name)) : d.name.endsWith('.ets') ? [path.join(dir, d.name)] : []
  );
  for (const file of walk(etsDir)) {
    const src = fs.readFileSync(file, 'utf8');
    for (const m of src.matchAll(/app\.color\.(ag_[a-z0-9_]+)/g)) {
      assert.ok(definedColors.has(m[1]), `Undefined color token ${m[1]} in ${path.relative(root, file)}`);
    }
  }
});
