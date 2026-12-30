// 统一设计 token：4 为基数的间距、固定字阶、单强调色。
// 依据：impeccable layout（有意疏密节奏 + 成文间距尺度）、typeset（固定角色字阶）、design-taste（一屏一个主动作）、harmonyos-design（系统组件优先）。
export class StudioTokens {
  static readonly SPACE_XS: number = 4;
  static readonly SPACE_S: number = 8;
  static readonly SPACE_M: number = 12;
  static readonly SPACE_L: number = 16;
  static readonly SPACE_XL: number = 20;
  static readonly SPACE_XXL: number = 28;
  static readonly RADIUS_M: number = 14;
  static readonly RADIUS_L: number = 20;
  static readonly RADIUS_XL: number = 26;
  static readonly TOUCH: number = 48;
  static readonly DISPLAY: number = 34;
  static readonly TITLE: number = 24;
  static readonly HEADLINE: number = 20;
  static readonly BODY: number = 16;
  static readonly LABEL: number = 14;
  static readonly CAPTION: number = 12;
  static readonly BG: string = '#0A0B0E';
  static readonly SURFACE: string = '#111318';
  static readonly SURFACE_RAISED: string = '#161920';
  static readonly HAIRLINE: string = '#242934';
  static readonly INK: string = '#F0F2F6';
  static readonly INK_2: string = '#A8B1C2';
  static readonly INK_3: string = '#7D8799';
  static readonly ACCENT: string = '#4B6BFF';
  static readonly ACCENT_SOFT: string = '#202736';
  static readonly OK: string = '#35D07F';
  static readonly WARN: string = '#E0A63A';
}
