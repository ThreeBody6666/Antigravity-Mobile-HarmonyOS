import { curves } from '@kit.ArkUI';

// 统一鸿蒙原生动效预设：克制的弹簧曲线、组件转场与触控回弹。
// 静态方法里禁止使用 this.CONST，统一通过 StudioMotion 类名访问。
export class StudioMotion {
  static readonly PRESS_PILL: ClickEffect = { level: ClickEffectLevel.LIGHT, scale: 0.96 };
  static readonly PRESS_ICON: ClickEffect = { level: ClickEffectLevel.LIGHT, scale: 0.88 };
  static readonly PRESS_ROW: ClickEffect = { level: ClickEffectLevel.LIGHT, scale: 0.985 };

  static spring(): ICurve {
    return curves.springMotion(0.32, 0.86);
  }

  static quickSpring(): ICurve {
    return curves.responsiveSpringMotion(0.22, 0.9);
  }

  static gentleSpring(): ICurve {
    return curves.springMotion(0.42, 0.92);
  }

  static enterUp(distance: number = 14): TransitionEffect {
    return TransitionEffect.OPACITY
      .combine(TransitionEffect.translate({ y: distance }))
      .animation({ curve: StudioMotion.gentleSpring() });
  }

  static enterDown(distance: number = 10): TransitionEffect {
    return TransitionEffect.OPACITY
      .combine(TransitionEffect.translate({ y: -distance }))
      .animation({ curve: StudioMotion.quickSpring() });
  }

  static fadeScale(scale: number = 0.94): TransitionEffect {
    return TransitionEffect.OPACITY
      .combine(TransitionEffect.scale({ x: scale, y: scale }))
      .animation({ curve: StudioMotion.quickSpring() });
  }
}
