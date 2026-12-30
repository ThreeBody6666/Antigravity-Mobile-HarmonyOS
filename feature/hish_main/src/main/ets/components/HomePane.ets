import { curves } from '@kit.ArkUI';
import { StudioBreakpoints as BP } from '../model/StudioBreakpoints';
import { studioMaterial } from '../model/StudioMaterial';
import { StudioMotion } from '../model/StudioMotion';

// 配色全部走资源：瓷白浅色、墨黑深色，跟随系统；强调色供用户轻量切换。
const ACCENTS: string[] = ['#4B6BFF', '#D97757', '#3FB8A5'];
const ACCENT_NAMES: string[] = ['星蓝', '珊瑚', '青瓷'];

interface HomePrompt {
  label: string;
  icon: Resource;
  prompt: string;
}

const QUICK_PROMPTS: HomePrompt[] = [
  { label: '解释代码', icon: $r('sys.symbol.code_slash'), prompt: '请解释下面这段代码，说明核心流程并指出潜在问题：\n\n' },
  { label: '排查错误', icon: $r('sys.symbol.doc_text_badge_magnifyingglass'), prompt: '请帮我分析这个错误，说明可能原因并给出可验证的排查步骤：\n\n' },
  { label: '整理方案', icon: $r('sys.symbol.list_bullet'), prompt: '请把这个想法整理成可执行的实现方案，包含步骤、影响范围和验收方法：\n\n' }
];

export interface HomeRecord { key: string; title: string; source: string; }

@Component
export struct HomePane {
  @State private selfW: number = 360;
  @State private entered: boolean = false;
  @State private composerFocused: boolean = false;
  @StorageProp('agSafeTop') safeTop: number = 0;
  @StorageProp('agSafeBottom') safeBottom: number = 0;
  @StorageProp('agStudioAccent') @Watch('syncAccent') accentIndex: number = 0;
  @State private accent: string = ACCENTS[0];
  private readonly mat = studioMaterial();
  @Prop hasRail: boolean = false;
  @Prop sourceName: string = '';
  @Prop activeTitle: string = '';
  @Prop draftText: string = '';
  @Prop hasDraft: boolean = false;
  @Prop draftPreview: string = '';
  @Prop busy: boolean = false;
  @Prop recent: HomeRecord[] = [];
  @Prop threadCount: number = 0;
  @Prop messageCount: number = 0;
  @Prop skills: number = 0;
  @Prop runtimeState: string = '';
  @Prop signedIn: boolean = false;
  onDraftChange: (value: string) => void = (_value: string): void => {};
  onSubmitDraft: () => void = (): void => {};
  onContinue: () => void = (): void => {};
  onNew: () => void = (): void => {};
  onPrompt: (prompt: string) => void = (_prompt: string): void => {};
  onWorkspace: () => void = (): void => {};
  onRecord: (key: string) => void = (_key: string): void => {};
  onHistory: () => void = (): void => {};
  onModels: () => void = (): void => {};
  onExtensions: () => void = (): void => {};
  onRuntime: () => void = (): void => {};
  onSettings: () => void = (): void => {};

  aboutToAppear(): void { this.syncAccent(); }
  syncAccent(): void { this.accent = ACCENTS[this.accentIndex % ACCENTS.length]; }
  private cycleTheme(): void {
    animateTo({ curve: curves.springMotion(0.35, 0.85) }, () => {
      AppStorage.setOrCreate('agStudioAccent', (this.accentIndex + 1) % ACCENTS.length);
    });
  }
  private returning(): boolean { return this.hasDraft || this.activeTitle.length > 0; }
  private tier(): string { return BP.tier(this.selfW); }
  private isWideLayout(): boolean { return this.tier() === 'expanded' || this.tier() === 'wide'; }
  private runtimeLabel(): string {
    if (this.runtimeState === 'RUNNING') return '运行中';
    if (this.runtimeState === 'REBOOTING') return '重启中';
    if (this.runtimeState === 'PAUSED') return '已暂停';
    if (this.runtimeState === 'ABNORMAL') return '启动异常';
    return '未运行';
  }

  private conversationSummary(): string {
    if (this.threadCount === 0) return '暂无记录';
    return this.threadCount + ' 个对话 · ' + this.messageCount + ' 条消息';
  }

  private greetingSubtitle(): string {
    const auth = this.signedIn ? 'Google 已登录' : 'Google 未登录';
    return (this.sourceName || 'Google 官方 CLI') + ' · ' + auth;
  }

  @Builder
  private header() {
    Row({ space: 8 }) {
      if (this.hasRail) {
        Blank().layoutWeight(1)
      } else {
        Image($r('app.media.ag_official_mark')).width(22).height(20).objectFit(ImageFit.Contain).accessibilityLevel('no')
        Text('Antigravity').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink')).maxLines(1).layoutWeight(1)
      }
      Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.TEXTUAL }) {
        Row({ space: 6 }) {
          Circle().width(7).height(7).fill(this.accent)
          Text(ACCENT_NAMES[this.accentIndex % ACCENT_NAMES.length]).fontSize(12).fontColor($r('app.color.ag_muted'))
        }
      }.height(36).padding({ left: 10, right: 10 })
        .clickEffect(StudioMotion.PRESS_PILL)
        .accessibilityText('切换强调色，当前' + ACCENT_NAMES[this.accentIndex % ACCENT_NAMES.length])
        .onClick((): void => this.cycleTheme())
      Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.TEXTUAL }) {
        SymbolGlyph($r('sys.symbol.gearshape')).fontSize(19).fontColor([$r('app.color.ag_muted')])
      }.width(40).height(40).clickEffect(StudioMotion.PRESS_ICON).accessibilityText('应用设置').onClick(this.onSettings)
    }.width('100%').padding({ top: 4 })
  }

  @Builder
  private greetingHero() {
    Column({ space: 8 }) {
      Image($r('app.media.ag_official_mark'))
        .width(this.isWideLayout() ? 38 : 32)
        .height(this.isWideLayout() ? 35 : 29)
        .objectFit(ImageFit.Contain)
        .accessibilityLevel('no')
      Text('接下来做什么？')
        .fontSize(this.isWideLayout() ? 34 : 27)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ag_ink'))
        .textAlign(TextAlign.Center)
        .maxLines(1)
        .minFontSize(22)
        .maxFontSize(36)
      Text(this.greetingSubtitle())
        .fontSize(13)
        .fontColor($r('app.color.ag_muted'))
        .textAlign(TextAlign.Center)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').alignItems(HorizontalAlign.Center).padding({ top: this.isWideLayout() ? 36 : 8, bottom: 2 })
  }

  @Builder
  private floatingComposer() {
    Column({ space: 10 }) {
      Stack({ alignContent: Alignment.Bottom }) {
        // 克制的品牌渐变底光，聚焦或输入时柔和浮起增亮。
        Column().width('82%').height(28)
          .radialGradient({ center: [0.5, 0.5], radius: '50%', colors: [[$r('app.color.ag_glow'), 0.0], ['#004B6BFF', 1.0]] })
          .opacity(this.composerFocused || this.draftText.trim().length > 0 ? 0.28 : 0.14)
          .scale({ x: this.composerFocused ? 1.04 : 0.96, y: 1 })
          .animation({ curve: StudioMotion.quickSpring() })
          .blur(24).hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
        Column({ space: 6 }) {
          TextArea({
            text: this.draftText,
            placeholder: this.activeTitle ? '继续当前对话，或输入新问题…' : '输入问题，或描述要完成的任务…'
          })
            .id('ag-home-draft')
            .accessibilityText('首页消息草稿')
            .fontSize(16)
            .fontColor($r('app.color.ag_ink'))
            .placeholderColor($r('app.color.ag_quiet'))
            .backgroundColor(Color.Transparent)
            .padding({ left: 16, right: 16, top: 14, bottom: 4 })
            .width('100%')
            .constraintSize({ minHeight: 54, maxHeight: 120 })
            .maxLength(12000)
            .onFocus((): void => { this.composerFocused = true; })
            .onBlur((): void => { this.composerFocused = false; })
            .onChange((value: string): void => this.onDraftChange(value))
          Row({ space: 8 }) {
            Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.TEXTUAL }) {
              SymbolGlyph($r('sys.symbol.paperclip')).fontSize(18).fontColor([$r('app.color.ag_muted')])
            }.width(38).height(38).clickEffect(StudioMotion.PRESS_ICON).accessibilityText('打开项目目录与文件').onClick(this.onWorkspace)
            Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
              Row({ space: 4 }) {
                Text(this.sourceName || 'Google 官方 CLI')
                  .fontSize(12).fontColor($r('app.color.ag_muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: this.isWideLayout() ? 220 : 148 })
                SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(11).fontColor([$r('app.color.ag_quiet')])
              }
            }.height(34).padding({ left: 11, right: 9 }).backgroundColor($r('app.color.ag_bubble'))
              .clickEffect(StudioMotion.PRESS_PILL)
              .accessibilityText('切换账号与模型，当前' + (this.sourceName || 'Google 官方 CLI'))
              .onClick(this.onModels)
            Blank().layoutWeight(1)
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.arrow_up')).fontSize(17).fontColor([Color.White])
            }
            .width(38).height(38)
            .enabled(!this.busy)
            .accessibilityText(this.draftText.trim().length > 0 ? '进入对话并发送草稿' : '进入对话')
            .linearGradient({
              angle: 135,
              colors: this.draftText.trim().length > 0
                ? [[$r('app.color.ag_glow'), 0.0], [$r('app.color.ag_accent2'), 1.0]]
                : [[this.accent, 0.0], [$r('app.color.ag_accent'), 1.0]]
            })
            .opacity(this.draftText.trim().length > 0 ? 1 : 0.85)
            .scale({ x: this.draftText.trim().length > 0 ? 1 : 0.94, y: this.draftText.trim().length > 0 ? 1 : 0.94 })
            .animation({ curve: StudioMotion.quickSpring() })
            .clickEffect(StudioMotion.PRESS_ICON)
            .onClick((): void => this.onSubmitDraft())
          }.width('100%').padding({ left: 10, right: 10, bottom: 10 })
        }
        .width('100%')
        .backgroundColor($r('app.color.ag_sheet'))
        .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
        .systemMaterial(this.mat.material)
        .border({ width: 1, color: $r('app.color.ag_line'), radius: 26 })
        .shadow({
          radius: this.composerFocused ? 22 : 10,
          color: this.composerFocused ? $r('app.color.ag_ambient_blue') : '#10000000',
          offsetY: this.composerFocused ? 6 : 3
        })
        .animation({ curve: StudioMotion.quickSpring() })
        .clip(true)
      }.width('100%')

      if (this.returning()) {
        Row({ space: 8 }) {
          Text(this.hasDraft ? '草稿已保留' : '当前对话：' + this.activeTitle)
            .fontSize(12).fontColor($r('app.color.ag_muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          Button(this.hasDraft ? '继续编辑' : '继续对话', { buttonStyle: ButtonStyleMode.TEXTUAL })
            .height(32).fontSize(12).fontColor($r('app.color.ag_accent')).clickEffect(StudioMotion.PRESS_PILL).enabled(!this.busy).onClick(this.onContinue)
          Button('新对话', { buttonStyle: ButtonStyleMode.TEXTUAL })
            .height(32).fontSize(12).fontColor($r('app.color.ag_muted')).clickEffect(StudioMotion.PRESS_PILL).enabled(!this.busy).onClick(this.onNew)
        }.width('100%').padding({ left: 6, right: 4 }).transition(StudioMotion.enterUp(10))
      }
    }.width('100%')
  }

  @Builder
  private quickPrompt(item: HomePrompt) {
    Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
      Row({ space: 5 }) {
        SymbolGlyph(item.icon).fontSize(14).fontColor([$r('app.color.ag_accent')])
        Text(item.label).fontSize(13).fontColor($r('app.color.ag_ink')).maxLines(1)
      }
    }
    .height(34)
    .padding({ left: 11, right: 11 })
    .margin({ left: 3, right: 3, bottom: 6 })
    .backgroundColor($r('app.color.ag_sheet'))
    .border({ width: 1, color: $r('app.color.ag_line'), radius: 17 })
    .clickEffect(StudioMotion.PRESS_PILL)
    .accessibilityText(item.label + '，填入草稿，不会立即发送')
    .onClick((): void => this.onPrompt(item.prompt))
  }

  @Builder
  private quickPrompts() {
    if (!this.returning() && !this.busy) {
      Column({ space: 6 }) {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
          ForEach(QUICK_PROMPTS, (item: HomePrompt) => { this.quickPrompt(item) }, (item: HomePrompt): string => item.label)
        }.width('100%')
        Text('点选模板仅填入草稿，不会立即发送')
          .fontSize(11).fontColor($r('app.color.ag_quiet')).textAlign(TextAlign.Center)
      }.width('100%').alignItems(HorizontalAlign.Center).transition(StudioMotion.enterUp(10))
    }
  }

  @Builder
  private toolEntry(icon: Resource, label: string, value: () => string, action: () => void, detail?: () => string) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Row({ space: 12 }) {
        SymbolGlyph(icon).fontSize(18).fontColor([$r('app.color.ag_accent')])
        Column({ space: 2 }) {
          Text(label).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink')).maxLines(1)
          if (detail) {
            Text(detail()).fontSize(12).fontColor($r('app.color.ag_muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Text(value()).fontSize(12).fontColor($r('app.color.ag_muted')).maxLines(1)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(12).fontColor([$r('app.color.ag_quiet')])
      }.width('100%')
    }.width('100%').height(detail ? 56 : 48).padding({ left: 16, right: 14 }).borderRadius(0)
      .clickEffect(StudioMotion.PRESS_ROW)
      .accessibilityText(label + '，' + (detail ? detail() + '，' : '') + value()).onClick(action)
  }

  @Builder
  private tools() {
    Column() {
      this.toolEntry($r('sys.symbol.person'), '账号与模型', (): string => this.signedIn ? 'Google 已登录' : 'Google 未登录',
        this.onModels, (): string => this.sourceName)
      Divider().color($r('app.color.ag_line')).margin({ left: 46, right: 16 })
      this.toolEntry($r('sys.symbol.square_grid_2x2'), '插件与 Skill', (): string => '已启用 ' + this.skills + ' 个 Skill', this.onExtensions)
      Divider().color($r('app.color.ag_line')).margin({ left: 46, right: 16 })
      this.toolEntry($r('sys.symbol.desktop'), '本机环境', (): string => this.runtimeLabel(), this.onRuntime)
    }
    .width('100%')
    .borderRadius(20)
    .backgroundColor($r('app.color.ag_sheet'))
    .border({ width: 1, color: $r('app.color.ag_line'), radius: 20 })
    .clip(true)
  }

  @Builder
  private recentRow(r: HomeRecord) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Row({ space: 10 }) {
        Text(r.title).fontSize(14).fontColor($r('app.color.ag_ink')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1).textAlign(TextAlign.Start)
        Text('只读').fontSize(11).fontColor($r('app.color.ag_quiet'))
      }.width('100%')
    }.width('100%').height(44).padding({ left: 16, right: 14 }).borderRadius(0)
      .clickEffect(StudioMotion.PRESS_ROW)
      .accessibilityText('打开对话 ' + r.title).onClick((): void => this.onRecord(r.key))
  }

  @Builder
  private recentSection() {
    Column() {
      Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.clock')).fontSize(17).fontColor([$r('app.color.ag_muted')])
          Text('最近对话').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink')).layoutWeight(1)
          Text(this.conversationSummary()).fontSize(12).fontColor($r('app.color.ag_muted'))
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(12).fontColor([$r('app.color.ag_quiet')])
        }.width('100%')
      }.width('100%').height(46).padding({ left: 16, right: 14 }).borderRadius(0)
        .clickEffect(StudioMotion.PRESS_ROW)
        .accessibilityText('全部历史对话，' + this.conversationSummary()).onClick(this.onHistory)
      ForEach(this.recent, (r: HomeRecord) => {
        Divider().color($r('app.color.ag_line')).margin({ left: 16, right: 16 })
        this.recentRow(r)
      }, (r: HomeRecord): string => r.key)
    }
    .width('100%')
    .borderRadius(20)
    .backgroundColor($r('app.color.ag_sheet'))
    .border({ width: 1, color: $r('app.color.ag_line'), radius: 20 })
    .clip(true)
  }

  build() {
    Scroll() {
      Column() {
        Column({ space: this.isWideLayout() ? 22 : 14 }) {
          this.header()
          Column({ space: this.isWideLayout() ? 18 : 14 }) {
            this.greetingHero()
            this.floatingComposer()
            this.quickPrompts()
          }.width('100%').constraintSize({ maxWidth: 680 }).alignItems(HorizontalAlign.Center)
            .translate({ y: this.entered ? 0 : 10 })
            .opacity(this.entered ? 1 : 0.86)

          if (this.isWideLayout()) {
            Row({ space: 18 }) {
              Column() { this.recentSection() }.layoutWeight(1)
              Column() { this.tools() }.layoutWeight(1)
            }.width('100%').constraintSize({ maxWidth: 780 }).alignItems(VerticalAlign.Top).margin({ top: 12 })
              .translate({ y: this.entered ? 0 : 10 })
              .opacity(this.entered ? 1 : 0.86)
          } else {
            Column({ space: 12 }) {
              this.recentSection()
              this.tools()
            }.width('100%').constraintSize({ maxWidth: 680 }).margin({ top: 2 })
              .translate({ y: this.entered ? 0 : 10 })
              .opacity(this.entered ? 1 : 0.86)
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: BP.contentMax(this.tier()) })
        .alignItems(HorizontalAlign.Center)
        .padding({ left: BP.padH(this.tier()), right: BP.padH(this.tier()), top: this.safeTop + 6,
          bottom: this.hasRail ? this.safeBottom + 28 : this.safeBottom + 92 })
      }.width('100%').alignItems(HorizontalAlign.Center)
    }.width('100%').height('100%').backgroundColor(Color.Transparent).align(Alignment.Top).scrollBar(BarState.Auto)
    .clipContent(ContentClipMode.SAFE_AREA)
    .onAppear((): void => {
      this.getUIContext().animateTo({ curve: StudioMotion.gentleSpring() }, (): void => {
        this.entered = true;
      });
    })
    .onAreaChange((_old: Area, next: Area): void => {
      const w: number = Number(next.width);
      if (Number.isFinite(w) && w > 0 && w !== this.selfW) this.selfW = w;
    })
  }
}
