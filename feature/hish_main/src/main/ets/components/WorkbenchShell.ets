import { display, SymbolGlyphModifier, window } from '@kit.ArkUI';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import lazy { HdsNavigation, HdsNavigationTitleMode, HdsNavigationTitleBarOptions, HdsNavigationMenuItemOptions,
  HdsNavDestination, HdsNavDestinationTitleMode, HdsTabs, HdsTabsFloatingStyle,
  hdsMaterial, BlurStrategy, ScrollEffectType } from '@kit.UIDesignKit';
import { WorkbenchPatterns, loadWorkbenchPatterns } from './WorkbenchPatterns';
import { workbenchIndex, workbenchScene } from '../model/WorkbenchFlow';
import { StudioBreakpoints } from '../model/StudioBreakpoints';
import { studioMaterial } from '../model/StudioMaterial';
import { StudioMotion } from '../model/StudioMotion';
import appOption, { terminalColorIsLight } from '../model/appOption';

export interface ShellSession { key: string; title: string; }
interface RailItem {
  title: string;
  icon: Resource;
  active: boolean;
  action: () => void;
  imageIcon: boolean;
}

// 与资源 ag_ink 的浅/深色取值一致；显式写内容色，避免 Navigation 页面切换清空后回落到 40% 黑。
const BAR_INK_DARK_ICONS: string = '#FF1F1E1C';
const BAR_INK_LIGHT_ICONS: string = '#FFF0F2F6';

function systemBarContentColor(lightIcons: boolean): string {
  return lightIcons ? BAR_INK_LIGHT_ICONS : BAR_INK_DARK_ICONS;
}

@Component
export struct WorkbenchShell {
  @Prop @Watch('syncSystemBars') scene: string = 'chat';
  @Link wide: boolean;
  @Prop busy: boolean = false;
  @Prop canDisconnect: boolean = false;
  @Prop chatTitle: string = '新对话';
  @State private imeVisible: boolean = false;
  @State @Watch('syncSystemBars') private secondary: string = '';
  @StorageProp('agSystemColorMode') @Watch('syncSystemBars') systemColorMode: number = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  @StorageProp(appOption.terminalBackgroundColor) @Watch('syncSystemBars') terminalBgColor: string = '#000000';
  paths: NavPathStack = new NavPathStack();
  chatScroll: Scroller = new Scroller();
  workspaceScroll: Scroller = new Scroller();
  onSelect: (scene: string) => void = (_scene: string): void => {};
  onHistory: () => void = (): void => {};
  onModels: () => void = (): void => {};
  onNew: () => void = (): void => {};
  onDisconnect: () => void = (): void => {};
  onSession: (key: string) => void = (_key: string): void => {};
  onStore: () => void = (): void => {};
  onSettings: () => void = (): void => {};
  @Prop sessions: ShellSession[] = [];
  @Prop accountLabel: string = '';
  @Prop signedIn: boolean = false;
  @BuilderParam homePane: () => void;
  @BuilderParam chatPane: () => void;
  @BuilderParam workspacePane: () => void;
  @BuilderParam terminalPane: () => void;
  @BuilderParam historyPane: () => void;
  @BuilderParam recordPane: () => void;
  @BuilderParam toolPane: (route: string) => void;
  interceptToolBack: (route: string) => boolean = (_route: string): boolean => false;
  @BuilderParam attention: () => void;
  private readonly core: boolean = canIUse('SystemCapability.UIDesign.HDSComponent.Core');
  @State private patternReady: boolean = false;
  @State private historyOpen: boolean = false;
  @StorageProp('agStudioTabMask') tabMask: string = '#D9090C11';
  @State private safeTop: number = 0;
  @State private safeBottom: number = 0;
  private systemBottom: number = 0;
  private indicatorBottom: number = 0;
  private readonly mat = studioMaterial();
  private vendor?: WorkbenchPatterns;
  private watchedWindow: window.Window | undefined = undefined;
  private lifetime: number = 0;
  private areaWidth: number = 0;
  private areaHeight: number = 0;
  private expanded?: boolean;
  private foldListener?: (status: display.FoldStatus) => void;
  private systemBarWrite: Promise<void> = Promise.resolve();
  private keyboardEvent: (height: number) => void = (height: number): void => { this.imeVisible = height > 0; };
  private avoidAreaEvent: (data: window.AvoidAreaOptions) => void = (data: window.AvoidAreaOptions): void => {
    this.syncAvoidAreas(data.type, data.area);
  };

  private syncAvoidAreas(type: window.AvoidAreaType, area: window.AvoidArea): void {
    if (type === window.AvoidAreaType.TYPE_SYSTEM) {
      const top: number = this.getUIContext().px2vp(area.topRect.height);
      const bottom: number = this.getUIContext().px2vp(area.bottomRect.height);
      if (top !== this.safeTop) {
        this.safeTop = top;
        AppStorage.setOrCreate('agSafeTop', top);
      }
      this.systemBottom = bottom;
    } else if (type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
      this.indicatorBottom = this.getUIContext().px2vp(area.bottomRect.height);
    } else {
      return;
    }
    const nextBottom: number = Math.max(this.systemBottom, this.indicatorBottom);
    if (nextBottom !== this.safeBottom) {
      this.safeBottom = nextBottom;
      AppStorage.setOrCreate('agSafeBottom', nextBottom);
    }
  }

  private tabBottomMargin(): number {
    return this.safeBottom > 0 ? Math.max(10, this.safeBottom - 6) : 16;
  }

  private updateNavigationLayout(): void {
    if (this.areaWidth <= 0 || this.areaHeight <= 0) return;
    const nextWide = StudioBreakpoints.useSideBar(this.areaWidth, this.areaHeight, this.expanded);
    if (this.wide !== nextWide) this.wide = nextWide;
  }

  private watchFold(id: number): void {
    this.expanded = undefined;
    try {
      if (!display.isFoldable()) return;
      const listener = (status: display.FoldStatus): void => {
        if (id !== this.lifetime) return;
        // 姿态和窗口尺寸的回调顺序不固定，两边都用最新值更新同一个导航容器。
        this.expanded = status === display.FoldStatus.FOLD_STATUS_UNKNOWN ? undefined :
          status === display.FoldStatus.FOLD_STATUS_EXPANDED ||
          status === display.FoldStatus.FOLD_STATUS_EXPANDED_WITH_SECOND_EXPANDED ||
          status === display.FoldStatus.FOLD_STATUS_FOLDED_WITH_SECOND_EXPANDED;
        this.updateNavigationLayout();
      };
      display.on('foldStatusChange', listener);
      this.foldListener = listener;
      listener(display.getFoldStatus());
    } catch (error) {
      hilog.warn(0x0, 'AGWorkbench', 'Fold status unavailable: %{public}s', (error as Error).message);
    }
  }

  private terminalVisible(): boolean { return this.scene === 'terminal' && this.secondary.length === 0; }

  private syncSystemBars(): void {
    if (!this.watchedWindow) return;
    const id = this.lifetime;
    // 串行提交并在执行时读取当前状态，防止主题与页面快速切换时旧请求覆盖新颜色。
    this.systemBarWrite = this.systemBarWrite.then(async (): Promise<void> => {
      const win = this.watchedWindow;
      if (!win || id !== this.lifetime) return;
      const dark = this.systemColorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      const statusLight = dark;
      const navigationLight = this.terminalVisible() ? !terminalColorIsLight(this.terminalBgColor) : dark;
      await win.setWindowSystemBarProperties({
        statusBarColor: '#00000000', navigationBarColor: '#00000000',
        isStatusBarLightIcon: statusLight, statusBarContentColor: systemBarContentColor(statusLight),
        isNavigationBarLightIcon: navigationLight, navigationBarContentColor: systemBarContentColor(navigationLight)
      });
    }).catch((error: Error): void => {
      hilog.warn(0x0, 'AGWorkbench', 'System bar sync failed: %{public}s', error.message);
    });
  }

  aboutToAppear(): void {
    const id = ++this.lifetime;
    this.watchFold(id);
    hilog.info(0x0, 'AGWorkbench', 'immersive=%{public}s', String(this.mat.immersive));
    loadWorkbenchPatterns().then((p?: WorkbenchPatterns): void => {
      if (id !== this.lifetime) return;
      this.vendor = p; this.patternReady = !!p;
      hilog.info(0x0, 'AGWorkbench', 'HDS core=%{public}s pattern=%{public}s', String(this.core), String(this.patternReady));
    });
    const ctx = this.getUIContext().getHostContext();
    if (ctx) {
      window.getLastWindow(ctx).then((win: window.Window): void => {
        if (id !== this.lifetime) return;
        this.watchedWindow = win;
        win.on('keyboardHeightChange', this.keyboardEvent);
        win.on('avoidAreaChange', this.avoidAreaEvent);
        this.keyboardEvent(win.getWindowAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD).bottomRect.height);
        this.syncAvoidAreas(window.AvoidAreaType.TYPE_SYSTEM, win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM));
        this.syncAvoidAreas(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR, win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR));
        this.syncSystemBars();
      }).catch((_error: Error): void => {});
    }
  }

  aboutToDisappear(): void {
    this.lifetime++;
    if (this.foldListener) {
      try { display.off('foldStatusChange', this.foldListener); } catch (_error) {}
      this.foldListener = undefined;
    }
    try { this.watchedWindow?.off('keyboardHeightChange', this.keyboardEvent); } catch (_error) {}
    try { this.watchedWindow?.off('avoidAreaChange', this.avoidAreaEvent); } catch (_error) {}
    this.watchedWindow = undefined;
  }

  private detailTitle(route: string): string {
    if (route === 'models') return '账号与模型';
    if (route === 'official') return 'Google 官方账号';
    if (route === 'provider-edit') return '模型服务';
    if (route === 'factory') return '插件工厂';
    if (route === 'workflow-run') return '运行工作流';
    if (route === 'extensions') return '扩展中心';
    if (route === 'diagnostics') return '终端与诊断';
    if (route === 'history') return '历史对话';
    if (route === 'record') return '对话记录';
    if (route === 'shared-files') return '沙箱文件';
    if (route === 'settings') return '应用设置';
    return '运行时管理';
  }

  private sideIndex(): number {
    if (this.secondary === 'extensions' || this.secondary === 'settings') return -1;
    return this.historyOpen ? 4 : workbenchIndex(this.scene);
  }

  private title(): string {
    if (this.scene === 'home') return 'Antigravity';
    if (this.scene === 'chat') return this.wide ? this.chatTitle : '智能体';
    if (this.scene === 'workspace') return '工作区';
    return '终端';
  }

  private scrollers(): Scroller[] {
    if (this.scene === 'chat') return [this.chatScroll];
    if (this.scene === 'workspace') return [this.workspaceScroll];
    return [];
  }

  private titleOptions(title: string, primary: boolean): HdsNavigationTitleBarOptions {
    const actions: HdsNavigationMenuItemOptions[] = [];
    if (primary) {
      if (this.scene === 'chat') {
        if (!this.wide) actions.push({ content: { icon: new SymbolGlyphModifier($r('sys.symbol.clock')).fontColor([$r('app.color.ag_ink')]), label: '历史对话', action: (): void => this.openHistory() } });
        actions.push({ content: { icon: new SymbolGlyphModifier($r('sys.symbol.square_and_pencil')).fontColor([$r('app.color.ag_ink')]), label: '新建对话', isEnabled: !this.busy, action: this.onNew } });
        if (this.canDisconnect) actions.push({ content: { icon: new SymbolGlyphModifier($r('sys.symbol.xmark')).fontColor([$r('app.color.ag_ink')]), label: '断开连接', isEnabled: !this.busy, action: this.onDisconnect } });
      } else {
        actions.push({ content: { icon: new SymbolGlyphModifier($r('sys.symbol.person')).fontColor([$r('app.color.ag_ink')]), label: '账号与模型', action: this.onModels } });
        if (!this.wide) actions.push({ content: { icon: new SymbolGlyphModifier($r('sys.symbol.clock')).fontColor([$r('app.color.ag_ink')]), label: '历史对话', action: (): void => this.openHistory() } });
      }
    }
    return { content: { title: { mainTitle: title }, menu: { value: actions, maxCount: 2 } }, enableComponentSafeArea: true,
      style: { blurStrategy: BlurStrategy.ADAPTIVE, scrollEffectOpts: { enableScrollEffect: true, scrollEffectType: ScrollEffectType.GRADUAL_BLUR },
        originalStyle: { contentStyle: { titleStyle: { mainTitleColor: $r('app.color.ag_ink') },
          backIconStyle: { iconColor: $r('app.color.ag_ink') }, menuStyle: { iconColor: $r('app.color.ag_ink') } } },
        scrollEffectStyle: { contentStyle: { titleStyle: { mainTitleColor: $r('app.color.ag_ink') },
          backIconStyle: { iconColor: $r('app.color.ag_ink') }, menuStyle: { iconColor: $r('app.color.ag_ink') } } },
        systemMaterialEffect: { materialType: this.hdsType(), materialLevel: this.hdsLevel() } } };
  }

  private showTabBar(): boolean { return !this.wide && !this.imeVisible; }

  // 官方建议：先查设备支持的材质类型；支持沉浸式才用精美/轻柔，否则用流畅。等级默认交给系统自适应。
  private hdsType(): hdsMaterial.MaterialType {
    try {
      const types: hdsMaterial.MaterialType[] = hdsMaterial.getSystemMaterialTypes();
      return types.includes(hdsMaterial.MaterialType.IMMERSIVE) ? hdsMaterial.MaterialType.IMMERSIVE : hdsMaterial.MaterialType.ADAPTIVE;
    } catch (_error) {
      return hdsMaterial.MaterialType.ADAPTIVE;
    }
  }

  private hdsLevel(): hdsMaterial.MaterialLevel {
    return this.mat.immersive ? hdsMaterial.MaterialLevel.ADAPTIVE : hdsMaterial.MaterialLevel.SMOOTH;
  }

  private floatOptions(): HdsTabsFloatingStyle {
    // 全屏沉浸布局下悬浮栏位于导航指示条上方自然间距处，避免双重叠加 safeBottom。
    const style: HdsTabsFloatingStyle = {
      barBottomMargin: this.tabBottomMargin(), adaptToHandedness: true,
      systemMaterialEffect: { materialType: this.hdsType(), materialLevel: this.hdsLevel() }
    };
    return style;
  }

  // ArkUI 26 悬浮页签：systemMaterial 直接接 ImmersiveMaterial，就是系统沉浸光感。
  private arkFloat(): FloatingTabBarStyle {
    const style: FloatingTabBarStyle = { barBottomMargin: this.tabBottomMargin(), adaptToHandedness: true };
    if (this.mat.material) {
      style.systemMaterial = this.mat.material;
    }
    return style;
  }

  private fallbackTitle(): NavigationTitleOptions {
    const options: NavigationTitleOptions = { backgroundColor: $r('app.color.ag_sheet') };
    if (this.mat.material) {
      options.systemMaterial = this.mat.material;
    } else {
      options.backgroundBlurStyle = BlurStyle.COMPONENT_THIN;
    }
    return options;
  }

  private mark(normal: Resource, selected: Resource, label: string): BottomTabBarStyle {
    const symbol: TabBarSymbol = { normal: new SymbolGlyphModifier(normal), selected: new SymbolGlyphModifier(selected) };
    return BottomTabBarStyle.of(symbol, label);
  }

  private openHistory(): void { this.historyOpen = true; this.onHistory(); }

  private returnHome(): void {
    this.historyOpen = false;
    this.onSelect('home');
    if (this.paths.size() > 0) this.paths.clear();
    this.secondary = '';
  }

  private railSelect(index: number): void {
    if (index === 4) { this.openHistory(); return; }
    if (index >= 0 && index < 4) { this.historyOpen = false; this.onSelect(workbenchScene(index)); }
  }

  private showSecondary(name: string): void {
    this.secondary = name;
    this.historyOpen = name === 'history' || name === 'record';
  }

  private hideSecondary(name: string): void {
    if (this.secondary !== name) return;
    this.secondary = '';
    if (name === 'history' || name === 'record') this.historyOpen = false;
  }

  @Builder
  private fallbackIcon(icon: Resource, label: string, enabled: boolean, callback: () => void) {
    Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      SymbolGlyph(icon).fontSize(19).fontColor([$r('app.color.ag_ink')])
    }.width(48).height(48).accessibilityText(label).enabled(enabled).onClick(callback)
  }

  @Builder
  private fallbackMenus() {
    Row() {
      if (this.scene === 'chat') {
        if (!this.wide) { this.fallbackIcon($r('sys.symbol.clock'), '历史对话', true, (): void => this.openHistory()) }
        this.fallbackIcon($r('sys.symbol.square_and_pencil'), '新建对话', !this.busy, this.onNew)
        if (this.canDisconnect) { this.fallbackIcon($r('sys.symbol.xmark'), '断开连接', !this.busy, this.onDisconnect) }
      } else {
        this.fallbackIcon($r('sys.symbol.person'), '账号与模型', true, this.onModels)
        if (!this.wide) { this.fallbackIcon($r('sys.symbol.clock'), '历史对话', true, (): void => this.openHistory()) }
      }
    }
  }

  private navRow(title: string, icon: Resource, active: boolean, action: () => void, imageIcon: boolean = false): RailItem {
    return { title, icon, active, action, imageIcon };
  }

  private mainLinks(): RailItem[] {
    return [
      this.navRow('首页', $r('sys.symbol.house'), this.sideIndex() === 0, (): void => this.railSelect(0)),
      this.navRow('智能体', $r('sys.symbol.text_bubble_left_2'), this.sideIndex() === 1, (): void => this.railSelect(1)),
      this.navRow('搜索历史', $r('sys.symbol.magnifyingglass'), this.sideIndex() === 4, (): void => this.railSelect(4)),
      this.navRow('插件与 Skill', $r('sys.symbol.square_grid_2x2'), this.secondary === 'extensions', this.onStore),
      this.navRow('应用设置', $r('sys.symbol.gearshape'), this.secondary === 'settings', this.onSettings)
    ];
  }

  private workspaceLinks(): RailItem[] {
    return [
      this.navRow('项目目录', $r('sys.symbol.folder'), this.sideIndex() === 2, (): void => this.railSelect(2)),
      this.navRow('终端', $r('app.media.ag_prompt_outline'), this.sideIndex() === 3, (): void => this.railSelect(3), true)
    ];
  }

  @Builder
  private railButton(item: RailItem) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Row({ space: 11 }) {
        if (item.imageIcon) {
          Image(item.icon).width(17).height(17).objectFit(ImageFit.Contain).accessibilityLevel('no')
            .fillColor(item.active ? $r('app.color.ag_accent') : $r('app.color.ag_muted'))
        } else {
          SymbolGlyph(item.icon).fontSize(17).fontColor([item.active ? $r('app.color.ag_accent') : $r('app.color.ag_muted')])
        }
        Text(item.title).fontSize(14).fontColor(item.active ? $r('app.color.ag_accent') : $r('app.color.ag_ink'))
          .fontWeight(item.active ? FontWeight.Medium : FontWeight.Regular).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      }.width('100%')
    }.height(42).width('100%').padding({ left: 12, right: 10 }).borderRadius(12)
      .backgroundColor(item.active ? $r('app.color.ag_select') : Color.Transparent)
      .animation({ curve: StudioMotion.quickSpring() })
      .hoverEffect(HoverEffect.Highlight)
      .clickEffect(StudioMotion.PRESS_ROW)
      .accessibilityText(item.title).accessibilitySelected(item.active).onClick(item.action)
  }

  @Builder
  private railLinks() {
    Column({ space: 2 }) {
      // 普通 Builder 参数是首次渲染时的值，选中态变化时只重绘受影响的菜单行。
      ForEach(this.mainLinks(), (item: RailItem) => { this.railButton(item) }, (item: RailItem): string => item.title + item.active)
      Text('工作区').fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_quiet')).width('100%').padding({ left: 12, top: 16, bottom: 4 })
      ForEach(this.workspaceLinks(), (item: RailItem) => { this.railButton(item) }, (item: RailItem): string => item.title + item.active)
      if (this.sessions.length > 0) {
        Text('最近对话').fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_quiet')).width('100%').padding({ left: 12, top: 16, bottom: 4 })
        ForEach(this.sessions, (item: ShellSession) => {
          Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
            Text(item.title).fontSize(13).fontColor($r('app.color.ag_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }.height(38).width('100%').padding({ left: 12, right: 10 }).borderRadius(10)
            .clickEffect(StudioMotion.PRESS_ROW)
            .accessibilityText('打开对话 ' + item.title).onClick((): void => this.onSession(item.key))
        }, (item: ShellSession): string => item.key)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private rail() {
    Column() {
      Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
        Row({ space: 10 }) {
          Image($r('app.media.ag_official_mark')).width(24).height(22).objectFit(ImageFit.Contain).accessibilityLevel('no')
          Text('Antigravity').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        }.width('100%')
      }.width('100%').height(58).padding({ left: 12, right: 8 }).borderRadius(12)
        .backgroundColor(Color.Transparent).clickEffect(StudioMotion.PRESS_ROW).accessibilityText('返回首页').onClick((): void => this.returnHome())
      Scroll() {
        this.railLinks()
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
      Divider().color($r('app.color.ag_line')).margin({ left: 8, right: 8, top: 8, bottom: 8 })
      Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
        Row({ space: 10 }) {
          Column() {
            SymbolGlyph(this.signedIn ? $r('sys.symbol.person_badge_checkmark') : $r('sys.symbol.person')).fontSize(15).fontColor([$r('app.color.ag_muted')])
          }.width(28).height(28).borderRadius(14).backgroundColor($r('app.color.ag_bubble')).justifyContent(FlexAlign.Center)
          Text(this.accountLabel).fontSize(13).fontColor($r('app.color.ag_muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        }.width('100%')
      }.width('100%').height(46).padding({ left: 10, right: 10 }).borderRadius(12)
        .clickEffect(StudioMotion.PRESS_ROW)
        .accessibilityText('账号与模型').onClick(this.onModels)
    }.width('100%').height('100%').padding({ left: 10, right: 10, top: this.safeTop + 4, bottom: this.safeBottom + 10 })
      .alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.ag_rail'))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  private panes() {
    TabContent() {
      Column() { this.homePane() }.width('100%').height('100%')
    }.tabBar(this.mark($r('sys.symbol.house'), $r('sys.symbol.house_fill'), '首页'))
    TabContent() {
      Column() { this.chatPane() }.width('100%').height('100%')
        .padding({ bottom: this.showTabBar() ? (56 + this.tabBottomMargin() + 10) : (this.imeVisible ? 0 : this.safeBottom) })
    }.tabBar(this.mark($r('sys.symbol.text_bubble_left_2'), $r('sys.symbol.text_bubble_left_2'), '智能体'))
    TabContent() {
      Column() { this.workspacePane() }.width('100%').height('100%')
    }.tabBar(this.mark($r('sys.symbol.folder'), $r('sys.symbol.folder_fill'), '工作区'))
    TabContent() {
      // 悬浮栏默认高 56vp，避让悬浮栏与指示条，避免覆盖不可滚动的终端虚拟键。
      Column() { this.terminalPane() }.width('100%').height('100%')
        .padding({ bottom: this.showTabBar() ? (56 + this.tabBottomMargin() + 8) : (this.imeVisible ? 0 : this.safeBottom) })
    }.tabBar(BottomTabBarStyle.of($r('app.media.ag_prompt_outline'), '终端'))
  }

  @Builder
  private tabs() {
    Column() {
      this.attention()
      if (this.core) {
        // IME和宽屏只切换属性，保持页签与终端节点；负值恢复官方默认高宽和悬浮宽度分档。
        HdsTabs({ index: workbenchIndex(this.scene), barPosition: BarPosition.End }) { this.panes() }
          .vertical(false).barMode(BarMode.Fixed).scrollable(false).cachedMaxCount(2, TabsCacheMode.CACHE_BOTH_SIDE)
          .animationDuration(240)
          .barOverlap(this.showTabBar()).barBackgroundColor(Color.Transparent)
          .barFloatingStyle(this.showTabBar() ? this.floatOptions() : undefined)
          .barHeight(this.showTabBar() ? -1 : 0).barWidth(this.showTabBar() ? -1 : 0)
          .onChange((i: number): void => { if (this.paths.size() === 0 && workbenchIndex(this.scene) !== i) { this.historyOpen = false; this.onSelect(workbenchScene(i)); } })
          .layoutWeight(1).width('100%')
      } else {
        Tabs({ index: workbenchIndex(this.scene), barPosition: BarPosition.End }) { this.panes() }
          .vertical(false).barMode(BarMode.Fixed).scrollable(false).cachedMaxCount(2, TabsCacheMode.CACHE_BOTH_SIDE)
          .animationDuration(240)
          .barOverlap(this.showTabBar()).barBackgroundColor(Color.Transparent)
          .barFloatingStyle(this.showTabBar() ? this.arkFloat() : undefined)
          .barHeight(this.showTabBar() ? -1 : 0).barWidth(this.showTabBar() ? -1 : 0)
          .onChange((i: number): void => { if (this.paths.size() === 0 && workbenchIndex(this.scene) !== i) { this.historyOpen = false; this.onSelect(workbenchScene(i)); } })
          .layoutWeight(1).width('100%')
      }
    }.width('100%').height('100%')
  }

  @Builder
  private secondaryBody(name: string) {
    Column() {
      this.attention()
      if (name === 'history') { this.historyPane() } else if (name === 'record') { this.recordPane() } else { this.toolPane(name) }
    }.width('100%').height('100%').backgroundColor($r('app.color.ag_canvas'))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  private target(name: string, _param: Object) {
    if (this.core) {
      HdsNavDestination() { this.secondaryBody(name) }
        .titleBar(this.titleOptions(this.detailTitle(name), false))
        .titleMode(HdsNavDestinationTitleMode.MINI)
        .onBackPressed((): boolean => this.interceptToolBack(name))
        .onShown((): void => this.showSecondary(name))
        .onHidden((): void => this.hideSecondary(name))
    } else {
      NavDestination() { this.secondaryBody(name) }
        .title(this.detailTitle(name))
        .onBackPressed((): boolean => this.interceptToolBack(name))
        .onShown((): void => this.showSecondary(name))
        .onHidden((): void => this.hideSecondary(name))
    }
  }

  @Builder
  private canvasBackdrop() {
    Column().width('100%').height('100%').backgroundColor($r('app.color.ag_canvas'))
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
  }

  @Builder
  private navigationBackdrop() {
    if (!(this.scene === 'home' && this.secondary.length === 0)) {
      this.canvasBackdrop()
    }
    if (this.terminalVisible()) {
      // 只延续终端底边配色，标题与状态栏后方仍保留主题画布。
      Stack({ alignContent: Alignment.Bottom }) {
        Column().width('100%').height(this.safeBottom).backgroundColor(this.terminalBgColor)
      }.width('100%').height('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
    }
  }

  @Builder
  private ambientBackdrop() {
    // 首页柔光常驻并用透明度过渡，场景切换时柔和淡入淡出。
    Column().width('100%').height('100%')
      .radialGradient({ center: ['12%', 0], radius: 380,
        colors: [[$r('app.color.ag_ambient_blue'), 0], [Color.Transparent, 1]] })
      .opacity(this.scene === 'home' && this.secondary.length === 0 ? 1 : 0)
      .animation({ duration: 280, curve: Curve.EaseInOut })
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
    Column().width('100%').height('100%')
      .radialGradient({ center: ['92%', 0], radius: 300,
        colors: [[$r('app.color.ag_ambient_violet'), 0], [Color.Transparent, 1]] })
      .opacity(this.scene === 'home' && this.secondary.length === 0 ? 1 : 0)
      .animation({ duration: 280, curve: Curve.EaseInOut })
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
  }

  @Builder
  private navigation() {
    Stack() {
      this.navigationBackdrop()
      if (this.core) {
        HdsNavigation(this.paths) { this.tabs() }
          .backgroundColor(Color.Transparent)
          .mode(NavigationMode.Stack).titleBar(this.titleOptions(this.title(), true)).titleMode(HdsNavigationTitleMode.MINI).hideTitleBar(this.scene === 'home')
          .hideBackButton(true).navDestination(this.target).bindToScrollable(this.scrollers())
          .padding({ top: (this.scene === 'home' && this.secondary.length === 0) ? 0 : this.safeTop })
      } else {
        Navigation(this.paths) { this.tabs() }
          .backgroundColor(Color.Transparent)
          .mode(NavigationMode.Stack).title(this.title(), this.fallbackTitle())
          .titleMode(NavigationTitleMode.Mini).hideTitleBar(this.scene === 'home').hideBackButton(true).navDestination(this.target).menus(this.fallbackMenus)
          .padding({ top: (this.scene === 'home' && this.secondary.length === 0) ? 0 : this.safeTop })
      }
    }.width('100%').height('100%')
  }

  build() {
    Stack() {
      this.canvasBackdrop()
      this.ambientBackdrop()
      if (this.patternReady && this.vendor) {
        this.vendor.rail.builder({ wide: this.wide, panel: (): void => { this.rail(); }, body: (): void => { this.navigation(); } })
      } else {
        SideBarContainer(SideBarContainerType.Embed) { this.rail(); this.navigation() }
          .showSideBar(this.wide).showControlButton(false).autoHide(false).sideBarWidth(228)
          .minSideBarWidth(216).maxSideBarWidth(252).minContentWidth(this.wide ? 370 : 0)
          .divider({ strokeWidth: 1, color: $r('app.color.ag_line') }).width('100%').height('100%')
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.ag_canvas'))
    .onAreaChange((_old: Area, next: Area): void => {
      const w = Number(next.width); const h = Number(next.height);
      if (!Number.isFinite(w) || !Number.isFinite(h) || w <= 0 || h <= 0) return;
      this.areaWidth = w;
      this.areaHeight = h;
      this.updateNavigationLayout();
    })
  }
}
