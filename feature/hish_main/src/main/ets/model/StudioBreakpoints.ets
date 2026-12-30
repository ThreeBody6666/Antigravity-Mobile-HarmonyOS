// 窗口尺寸分级（参考 HarmonyOS 断点：320 / 600 / 840 / 1200 vp）。
// 字号、列数、留白、内容宽度全部由这一处决定，不在各组件里写死。
export class StudioBreakpoints {
  static readonly COMPACT_MAX: number = 600;
  static readonly MEDIUM_MAX: number = 840;
  static readonly EXPANDED_MAX: number = 1200;

  static useSideBar(width: number, height: number, expanded?: boolean): boolean {
    if (!Number.isFinite(width) || !Number.isFinite(height) || height <= 0) return false;
    // 内屏可竖向展开。按应用窗口宽度判断，分屏时给正文至少留出 370vp。
    if (expanded !== undefined) return expanded && width >= StudioBreakpoints.COMPACT_MAX;
    return width > height && width >= 720 && height >= 480;
  }

  static tier(width: number): string {
    const w: number = Number.isFinite(width) && width > 0 ? width : 360;
    if (w < StudioBreakpoints.COMPACT_MAX) {
      return 'compact';
    }
    if (w < StudioBreakpoints.MEDIUM_MAX) {
      return 'medium';
    }
    if (w < StudioBreakpoints.EXPANDED_MAX) {
      return 'expanded';
    }
    return 'wide';
  }

  static heroSize(tier: string): number {
    if (tier === 'medium') return 38;
    if (tier === 'expanded') return 42;
    if (tier === 'wide') return 46;
    return 34;
  }

  static titleSize(tier: string): number {
    return tier === 'compact' ? 19 : 22;
  }

  static bodySize(tier: string): number {
    return tier === 'compact' ? 16 : 17;
  }

  static columns(tier: string): number {
    if (tier === 'medium') return 2;
    if (tier === 'expanded') return 3;
    if (tier === 'wide') return 4;
    return 2;
  }

  static contentMax(tier: string): number {
    if (tier === 'medium') return 760;
    if (tier === 'expanded') return 960;
    if (tier === 'wide') return 1120;
    return 720;
  }

  static padH(tier: string): number {
    if (tier === 'medium') return 24;
    if (tier === 'expanded') return 32;
    if (tier === 'wide') return 40;
    return 16;
  }

  static gap(tier: string): number {
    return tier === 'compact' ? 12 : 20;
  }
}
