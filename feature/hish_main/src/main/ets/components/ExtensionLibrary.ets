import { StudioItem, StudioStep, MAX_ACTIVE_SKILLS, STUDIO_LAYOUT, studioTemplates } from '../model/StudioCatalog';
import { StudioMotion } from '../model/StudioMotion';

@Component
export struct ExtensionLibrary {
  @Prop items:StudioItem[]=[];
  onCreate:(kind:string)=>void=(_kind:string):void=>{};
  onImport:()=>Promise<void>=async():Promise<void>=>{};
  onEdit:(x:StudioItem)=>void=(_x:StudioItem):void=>{};
  onInstall:(x:StudioItem)=>Promise<void>=async(_x:StudioItem):Promise<void>=>{};
  onToggle:(x:StudioItem)=>Promise<void>=async(_x:StudioItem):Promise<void>=>{};
  onRun:(x:StudioItem)=>void=(_x:StudioItem):void=>{};
  @State private tab: number = 0;
  @State private query: string = '';
  @State private kindFilter: string = '';
  @State private msg: string = '';
  @State private failed: boolean = false;
  @State private busy: boolean = false;
  @StorageProp('agSafeBottom') safeBottom: number = 0;
  private source: StudioItem[] = studioTemplates();

  private installed(x: StudioItem): boolean {
    return this.items.some((s: StudioItem): boolean => s.id === x.id);
  }

  private activeSkills(): number {
    return this.items.filter((x: StudioItem): boolean => x.kind === 'skill' && x.enabled).length;
  }

  private filtered(): StudioItem[] {
    const items = this.tab === 0 ? this.items : this.source;
    const term = this.query.trim().toLowerCase();
    return items.filter((item: StudioItem): boolean => {
      if (this.kindFilter && item.kind !== this.kindFilter) return false;
      return (item.name + ' ' + item.summary).toLowerCase().includes(term);
    });
  }

  private clearFilters(): void {
    this.query = '';
    this.kindFilter = '';
  }

  private selectTab(tab: number): void {
    if (this.tab === tab) return;
    this.tab = tab;
    this.clearFilters();
    this.msg = '';
  }

  private async act(kind: string, item?: StudioItem): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.msg = '';
    this.failed = false;
    try {
      if (kind === 'import') {
        await this.onImport();
      } else if (item && kind === 'install') {
        await this.onInstall(item);
        this.msg = '已安装到我的扩展，启用后即可使用。';
      } else if (item) {
        await this.onToggle(item);
        this.msg = item.enabled ? '已停用。' : '已启用。';
      }
    } catch (e) {
      this.failed = true;
      this.msg = (e as Error).message;
    } finally {
      this.busy = false;
    }
  }

  @Builder
  private tabButton(index: number) {
    Button(index === 0 ? '我的扩展 · ' + this.items.length : '模板库', { type: ButtonType.Capsule })
      .height(STUDIO_LAYOUT.compactTouch).layoutWeight(1).fontSize(15).fontWeight(FontWeight.Medium)
      .backgroundColor(this.tab === index ? $r('app.color.ag_solid') : Color.Transparent)
      .fontColor(this.tab === index ? $r('app.color.ag_accent') : $r('app.color.ag_muted'))
      .animation({ curve: StudioMotion.quickSpring() })
      .clickEffect(StudioMotion.PRESS_PILL)
      .accessibilitySelected(this.tab === index).onClick((): void => this.selectTab(index))
  }

  @Builder
  private kindButton(label: string, kind: string) {
    Button(label, { type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.TEXTUAL })
      .height(STUDIO_LAYOUT.compactTouch).fontSize(14)
      .fontColor(this.kindFilter === kind ? $r('app.color.ag_accent') : $r('app.color.ag_muted'))
      .backgroundColor(this.kindFilter === kind ? $r('app.color.ag_select') : Color.Transparent)
      .animation({ curve: StudioMotion.quickSpring() })
      .clickEffect(StudioMotion.PRESS_PILL)
      .accessibilitySelected(this.kindFilter === kind).onClick((): void => { this.kindFilter = kind; })
  }

  @Builder
  private createButton(label: string, click: () => void) {
    Button(label, { type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL })
      .height(STUDIO_LAYOUT.touch).layoutWeight(1).fontSize(14).padding({ left: 4, right: 4 })
      .backgroundColor($r('app.color.ag_sheet')).fontColor($r('app.color.ag_accent'))
      .clickEffect(StudioMotion.PRESS_PILL)
      .enabled(!this.busy).onClick(click)
  }

  @Builder
  private action(label: string, available: boolean, click: () => void) {
    Button(label, { buttonStyle: ButtonStyleMode.TEXTUAL }).height(STUDIO_LAYOUT.touch)
      .enabled(available && !this.busy).onClick(click)
  }

  @Builder
  private libraryHeader() {
    Row() {
      this.tabButton(0)
      this.tabButton(1)
    }.width('100%').padding(4).borderRadius(26).backgroundColor($r('app.color.ag_bubble'))
    if (this.tab === 0) {
      Row({ space: 8 }) {
        this.createButton('创建工作流', (): void => this.onCreate('workflow'))
        this.createButton('创建 Skill', (): void => this.onCreate('skill'))
        this.createButton('导入文件', (): void => { void this.act('import'); })
      }.width('100%').margin({ top: 8, bottom: 8 })
      if (this.items.some((x: StudioItem): boolean => x.kind === 'skill')) {
        Text('已启用 Skill ' + this.activeSkills() + '/' + MAX_ACTIVE_SKILLS + ' · 只在你主动发送的对话里生效')
          .fontSize(13).fontColor($r('app.color.ag_muted'))
      }
    }
    if (this.tab === 1 || this.items.length > 0) {
      Search({ value: this.query, placeholder: '按名称或用途搜索' }).height(STUDIO_LAYOUT.compactTouch)
        .onChange((v: string): void => { this.query = v; })
      Row({ space: 6 }) {
        this.kindButton('全部', '')
        this.kindButton('Skill', 'skill')
        this.kindButton('工作流', 'workflow')
      }.width('100%')
    }
    if (this.msg) {
      Text(this.msg).fontSize(13).lineHeight(20).fontColor(this.failed ? $r('app.color.ag_danger') : $r('app.color.ag_muted'))
    }
  }

  @Builder
  private emptyState() {
    Column({ space: 6 }) {
      if (this.tab === 0 && this.items.length === 0) {
        Text('尚未安装扩展').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink'))
        Text('可从模板开始，或导入 SKILL.md / 工作流 JSON。').fontSize(14).lineHeight(21).fontColor($r('app.color.ag_muted'))
        this.action('浏览内置模板', true, (): void => this.selectTab(1))
      } else {
        Text('没有匹配的扩展').fontSize(16).fontColor($r('app.color.ag_muted'))
        this.action('清除筛选', true, (): void => this.clearFilters())
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 18, bottom: 12 }).transition(StudioMotion.enterUp(10))
  }

  build(){Scroll(){Column(){Column({space:STUDIO_LAYOUT.gap}){
    this.libraryHeader()
    if (this.filtered().length === 0) { this.emptyState() }
    ForEach(this.filtered(),(x:StudioItem)=>{
      Column({space:5}){
        Row({space:7}){Text(x.kind==='skill'?'SKILL':'工作流 · '+x.steps.length+' 步').fontSize(12).fontColor($r('app.color.ag_accent'));if(this.tab===0){Text(x.enabled?'已启用':'未启用').fontSize(12).fontColor($r('app.color.ag_quiet'))}}
        Text(x.name).fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink'));Text(x.summary).fontSize(14).lineHeight(21).fontColor($r('app.color.ag_muted'))
        if(x.kind==='workflow'){Text(x.steps.map((s:StudioStep):string=>s.title).join(' → ')).fontSize(12).lineHeight(18).fontColor($r('app.color.ag_quiet'))}
        if(this.tab===1){this.action(this.installed(x)?'已安装':'安装模板',!this.installed(x),():void=>{void this.act('install',x);})}
        else{Flex({wrap:FlexWrap.Wrap}){
          this.action(x.enabled?'停用':'启用',true,():void=>{void this.act('toggle',x);});
          if(x.kind==='workflow'){this.action('运行工作流',x.enabled,():void=>this.onRun(x))}
          this.action('查看与编辑',true,():void=>this.onEdit(x))
        }}
        Divider().color($r('app.color.ag_line'))
      }.width('100%').alignItems(HorizontalAlign.Start).padding({top:8}).transition(StudioMotion.enterUp(10))
    },(x:StudioItem):string=>x.id+'|'+this.tab.toString()+'|'+x.enabled.toString()+'|'+this.installed(x).toString()+'|'+x.name+'|'+x.summary+'|'+x.steps.map((s:StudioStep):string=>s.title).join('/'))
  }.width('100%').constraintSize({maxWidth:STUDIO_LAYOUT.listMaxWidth}).alignItems(HorizontalAlign.Start).padding({left:20,right:20,top:16,bottom:this.safeBottom+28})}.width('100%').alignItems(HorizontalAlign.Center)}.width('100%').height('100%').align(Alignment.Top)}
}
