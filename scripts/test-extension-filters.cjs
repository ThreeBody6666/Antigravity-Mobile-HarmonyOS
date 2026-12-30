const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { stripTypeScriptTypes } = require('node:module');
const { test } = require('node:test');

const file = path.resolve(__dirname, '../feature/hish_main/src/main/ets/components/ExtensionLibrary.ets');
const source = fs.readFileSync(file, 'utf8');
const methods = source.slice(source.indexOf('  private activeSkills('), source.indexOf('  private async act('));
const code = stripTypeScriptTypes('class Library {\n' + methods + '\n}', { mode: 'strip' });
const Library = new Function(code + '\nreturn Library;')();

function library() {
  return Object.assign(new Library(), {
    tab: 0, kindFilter: '', query: '', msg: '',
    items: [
      { kind: 'skill', name: '界面走查', summary: '复核 UI', enabled: true },
      { kind: 'workflow', name: '界面验收', summary: '审核结果', enabled: true },
      { kind: 'skill', name: '清晰表达', summary: '整理材料', enabled: false }
    ],
    source: [{ kind: 'workflow', name: '需求到验收', summary: '拆解界面需求' }]
  });
}

test('扩展按类型与搜索词取交集，已启用数始终按整个安装列表计算', () => {
  const lib = library();
  lib.query = ' 界面 ';
  assert.equal(lib.filtered().length, 2);
  lib.kindFilter = 'workflow';
  assert.deepEqual(lib.filtered(), [lib.items[1]]);
  assert.equal(lib.activeSkills(), 1);
  lib.query = 'ui';
  assert.deepEqual(lib.filtered(), []);
  lib.kindFilter = 'skill';
  assert.deepEqual(lib.filtered(), [lib.items[0]]);
  lib.clearFilters();
  assert.deepEqual(lib.filtered(), lib.items);
});

test('切换模板库重置条件和旧提示，安装后再返回能看到最新条目', () => {
  const lib = library();
  lib.kindFilter = 'skill';
  lib.query = '表达';
  lib.msg = '已停用。';
  lib.selectTab(1);
  assert.equal(lib.msg, '');
  assert.deepEqual(lib.filtered(), lib.source);
  lib.kindFilter = 'workflow';
  lib.query = '界面';
  assert.deepEqual(lib.filtered(), lib.source);
  lib.items.push(lib.source[0]);
  lib.selectTab(0);
  assert.equal(lib.filtered().length, 4);
  assert.equal(lib.query, '');
  assert.equal(lib.kindFilter, '');
});
