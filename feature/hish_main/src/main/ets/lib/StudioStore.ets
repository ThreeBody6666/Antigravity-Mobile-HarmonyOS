import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { asset } from '@kit.AssetStoreKit';
import { StudioItem, StudioProvider, MAX_ITEMS, MAX_PROVIDERS, checkItem, checkProvider, exportExtension, importExtension } from '../model/StudioCatalog';

export interface StudioData { items: StudioItem[]; providers: StudioProvider[]; }
export function studioId(prefix: string): string { return prefix + '-' + util.generateRandomUUID(true).toLowerCase(); }
const KEY = 'studio-v1';
const MAX_SECRET = 4096;
const SECRET_CONTROL = new RegExp('[\\x00-\\x20\\x7f]');
const ALIAS_SHAPE = new RegExp('^provider-[a-z0-9-]{1,64}$');

export class StudioStore {
  private pref: preferences.Preferences | undefined = undefined;
  private ctx: common.Context | undefined = undefined;

  async load(ctx: common.Context): Promise<StudioData> {
    this.ctx = ctx; this.pref = await preferences.getPreferences(ctx, 'ag-studio-v1');
    return await this.data();
  }

  private async data(): Promise<StudioData> {
    if (!this.pref) throw new Error('本机存储还未就绪');
    const raw = await this.pref.get(KEY, '') as string;
    if (!raw) return { items: [], providers: [] };
    if (raw.length > 1000000) throw new Error('本地扩展库超过容量限制');
    const value = JSON.parse(raw) as StudioData;
    if (!Array.isArray(value.items) || !Array.isArray(value.providers) || value.items.length > MAX_ITEMS || value.providers.length > MAX_PROVIDERS) throw new Error('扩展库数据异常，未覆盖原有文件');
    return { items: value.items.map((x: StudioItem): StudioItem => checkItem(x)), providers: value.providers.map((x: StudioProvider): StudioProvider => checkProvider(x)) };
  }

  private async write(data: StudioData): Promise<void> {
    if (!this.pref) throw new Error('本机存储还未就绪');
    if (data.items.length > MAX_ITEMS || data.providers.length > MAX_PROVIDERS) throw new Error('本地库已满');
    const clean: StudioData = { items: data.items.map((x: StudioItem): StudioItem => checkItem(x)), providers: data.providers.map((x: StudioProvider): StudioProvider => checkProvider(x)) };
    await this.pref.put(KEY, JSON.stringify(clean)); await this.pref.flush();
  }

  // 目录保存：只写非密元数据，不接触任何密钥。
  async save(items: StudioItem[], providers: StudioProvider[]): Promise<void> {
    await this.write({ items: items, providers: providers });
  }

  async storedProfile(id: string): Promise<StudioProvider | undefined> {
    if (!ALIAS_SHAPE.test(id)) return undefined;
    const data = await this.data();
    return data.providers.find((x: StudioProvider): boolean => x.id === id);
  }

  // 新增或编辑模型服务；返回写入后的完整服务列表。密钥只进 AssetStore，偏好设置里只留非密元数据。
  async saveProvider(p: StudioProvider, key: string, old?: StudioProvider): Promise<StudioProvider[]> {
    if (!this.pref) throw new Error('本机存储还未就绪');
    const next = checkProvider(p);
    const typed = key.trim();
    if (typed.length > MAX_SECRET || SECRET_CONTROL.test(typed)) throw new Error('API Key 为空或格式不正确');
    const data = await this.data();
    const before: StudioProvider | undefined = old ? checkProvider(old) : undefined;
    if (before && !data.providers.some((x: StudioProvider): boolean => x.id === before.id)) throw new Error('该模型服务已被移除，请重新添加');
    const keep = before !== undefined && before.base === next.base;
    const id = keep ? before.id : studioId('provider');
    const rest = data.providers.filter((x: StudioProvider): boolean => before === undefined || x.id !== before.id);
    if (rest.length >= MAX_PROVIDERS) throw new Error('最多保存 8 个模型服务');
    if (!typed && !before) throw new Error('请为这个服务地址输入 API Key');
    if (!typed && !keep) throw new Error('更换服务地址后需要重新输入 API Key');
    if (!typed && !(await this.hasSecret(id))) throw new Error('需要在当前设备重新输入 API Key');
    const list: StudioProvider[] = rest.concat([{ id: id, name: next.name, base: next.base, model: next.model }]);
    const backup = typed ? await this.readSecret(id) : undefined;
    const orphan = before !== undefined && before.id !== id ? before.id : '';
    const orphanBackup = orphan ? await this.readSecret(orphan) : undefined;
    try {
      if (typed) await this.putSecretText(id, typed);
      if (orphan) await this.dropSecret(orphan);
      await this.write({ items: data.items, providers: list });
    } catch (e) {
      if (typed) await this.restoreSecret(id, backup);
      if (orphan) await this.restoreSecret(orphan, orphanBackup);
      throw new Error('保存未完成：' + (e as Error).message);
    }
    return list;
  }

  // 移除模型服务，同时清掉本设备密钥；返回写入后的完整服务列表。
  async deleteProvider(p: StudioProvider): Promise<StudioProvider[]> {
    if (!this.pref) throw new Error('本机存储还未就绪');
    const target = checkProvider(p);
    const data = await this.data();
    const list = data.providers.filter((x: StudioProvider): boolean => x.id !== target.id);
    if (list.length === data.providers.length) throw new Error('该模型服务已不存在');
    const backup = await this.readSecret(target.id);
    try {
      await this.dropSecret(target.id);
      await this.write({ items: data.items, providers: list });
    } catch (e) {
      await this.restoreSecret(target.id, backup);
      throw new Error('移除未完成：' + (e as Error).message);
    }
    return list;
  }

  // 密钥只在使用它的传输层闭包里出现，不作为返回值交给调用方。
  async useSecret<T>(id: string, action: (key: string) => Promise<T>): Promise<T> {
    const bytes = await this.readSecret(id);
    if (!bytes) throw new Error('需要在当前设备重新输入 API Key');
    try { return await action(util.TextDecoder.create('utf-8').decodeToString(bytes)); }
    finally { bytes.fill(0); }
  }

  private alias(id: string): asset.AssetMap {
    if (!ALIAS_SHAPE.test(id)) throw new Error('无效的密钥别名');
    const map: asset.AssetMap = new Map();
    map.set(asset.Tag.ALIAS, util.TextEncoder.create().encodeInto('ag-model:' + id));
    return map;
  }

  private async hasSecret(id: string): Promise<boolean> {
    const m = this.alias(id); m.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    return (await asset.query(m)).length > 0;
  }

  private async readSecret(id: string): Promise<Uint8Array | undefined> {
    const m = this.alias(id); m.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    const result = await asset.query(m);
    if (!result.length) return undefined;
    const value = result[0].get(asset.Tag.SECRET) as Uint8Array | undefined;
    return value ? value.slice() : undefined;
  }

  private secretMap(id: string, bytes: Uint8Array): asset.AssetMap {
    const m = this.alias(id);
    m.set(asset.Tag.SECRET, bytes);
    m.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
    m.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    m.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    return m;
  }

  private async putSecretText(id: string, value: string): Promise<void> {
    const bytes = util.TextEncoder.create().encodeInto(value);
    try { await asset.add(this.secretMap(id, bytes)); } finally { bytes.fill(0); }
  }

  private async putSecretBytes(id: string, source: Uint8Array): Promise<void> {
    const bytes = source.slice();
    try { await asset.add(this.secretMap(id, bytes)); } finally { bytes.fill(0); }
  }

  private async dropSecret(id: string): Promise<void> {
    if (await this.hasSecret(id)) await asset.remove(this.alias(id));
  }

  private async restoreSecret(id: string, backup: Uint8Array | undefined): Promise<void> {
    try { if (backup) await this.putSecretBytes(id, backup); else await this.dropSecret(id); }
    catch (_e) { /* 回滚失败不覆盖原始错误，也不记录任何密钥内容 */ }
  }

  async pickImport(): Promise<StudioItem | undefined> {
    if (!this.ctx) throw new Error('系统文件选择器未就绪');
    const pickerInstance = new picker.DocumentViewPicker(this.ctx);
    const uris = await pickerInstance.select({ maxSelectNumber: 1, fileSuffixFilters: ['.md', '.json'] });
    if (!uris.length) return undefined;
    const fd = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
    try {
      const n = fs.statSync(fd.fd).size;
      if (n < 1 || n > 128000) throw new Error('请选择小于 128 KB 的 SKILL.md 或工作流 JSON');
      const buf = new ArrayBuffer(n); const count = fs.readSync(fd.fd, buf);
      if (count !== n) throw new Error('文件读取不完整');
      const raw = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(new Uint8Array(buf));
      return importExtension(studioId('ext'), raw);
    } finally { fs.closeSync(fd); }
  }

  async pickExport(item: StudioItem): Promise<boolean> {
    if (!this.ctx) throw new Error('系统文件选择器未就绪');
    const dialog = new picker.DocumentViewPicker(this.ctx);
    const name = item.kind === 'skill' ? 'SKILL.md' : item.id + '.agworkflow.json';
    const result = await dialog.save({ newFileNames: [name] });
    if (!result.length) return false;
    const bytes = util.TextEncoder.create().encodeInto(exportExtension(item));
    const fd = fs.openSync(result[0], fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    try { if (fs.writeSync(fd.fd, bytes.slice().buffer) !== bytes.length) throw new Error('文件写入不完整'); }
    finally { fs.closeSync(fd); }
    return true;
  }
}
