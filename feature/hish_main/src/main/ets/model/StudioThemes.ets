// 三套视觉方向。每套都按 color-and-elevation 的语义层命名（组件只引用语义 token），
// 并用脚本验证过对比度：正文 >= 4.5，图标/边界 >= 3（mobile-design 的硬门槛）。
export interface StudioTheme {
  key: string;
  name: string;
  bg: string;
  surface: string;
  raised: string;
  hairline: string;
  ink: string;
  ink2: string;
  ink3: string;
  accent: string;
  accentInk: string;
  accent2: string;
  accentSoft: string;
  ok: string;
  warn: string;
  radiusCard: number;
  radiusControl: number;
  heroSize: number;
  bordered: boolean;
}

export const STUDIO_THEMES: StudioTheme[] = [
  { key: 'obsidian', name: '曜石极简', bg: '#08090B', surface: '#101114', raised: '#17191D', hairline: '#22252B', ink: '#F4F5F7', ink2: '#A9AEB8', ink3: '#7A808B', accent: '#7C9BFF', accent2: '#B79CFF', accentInk: '#08111F', accentSoft: '#131C2B', ok: '#4ADE80', warn: '#FBBF24', radiusCard: 18, radiusControl: 14, heroSize: 36, bordered: false },
  { key: 'ocean', name: '深海玻璃', bg: '#050E15', surface: '#0C1A24', raised: '#132634', hairline: '#1F3B4E', ink: '#EAF4FB', ink2: '#9FB6C6', ink3: '#6E8799', accent: '#4FD8E8', accent2: '#7C9BFF', accentInk: '#04201D', accentSoft: '#0E2A2C', ok: '#4ADE80', warn: '#FBBF24', radiusCard: 22, radiusControl: 16, heroSize: 36, bordered: true },
  { key: 'graphite', name: '暖色石墨', bg: '#0C0B09', surface: '#161411', raised: '#1F1C17', hairline: '#2B2721', ink: '#F6F1E8', ink2: '#B9AF9E', ink3: '#8A8072', accent: '#F0A84B', accent2: '#E06A8B', accentInk: '#1F1404', accentSoft: '#2A2014', ok: '#86EFAC', warn: '#FCD34D', radiusCard: 12, radiusControl: 10, heroSize: 40, bordered: false }
];

export function studioTheme(index: number): StudioTheme {
  const safe: number = Number.isInteger(index) && index >= 0 && index < STUDIO_THEMES.length ? index : 0;
  return STUDIO_THEMES[safe];
}
