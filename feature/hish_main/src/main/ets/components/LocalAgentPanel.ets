import { common } from '@kit.AbilityKit';
import { systemDateTime } from '@kit.BasicServicesKit';
import { StudioItem, StudioStep, StudioProvider, OFFICIAL, MAX_ITEMS, checkItem, effectiveSkills, renderStep } from '../model/StudioCatalog';
import { StudioStore } from '../lib/StudioStore';
import { ProviderChat, StudioContextEntry } from '../lib/ProviderChat';
import { guestAction } from '../lib/OfficialGuest';
import { OfficialAccountPane } from './OfficialAccountPane';
import { ProviderEditor } from './ProviderEditor';
import { ExtensionLibrary } from './ExtensionLibrary';
import { ExtensionFactory } from './ExtensionFactory';
import lazy { HdsListItemCard } from '@kit.UIDesignKit';
import { WorkbenchPatterns, loadWorkbenchPatterns } from './WorkbenchPatterns';
import { WorkbenchShell, ShellSession } from './WorkbenchShell';
import { HomePane, HomeRecord } from './HomePane';
import { studioMaterial } from '../model/StudioMaterial';
import { StudioMotion } from '../model/StudioMotion';
import SettingsContent from './SettingsContent';
import EmulatorManagementContent from './EmulatorManagementContent';
import { SharedFolderContent, SharedFolderController } from './SharedFolderContent';
import { ComposerButton, ComposerState, DraftSendIntent, composerButton } from '../model/WorkbenchFlow';
import { bundleManager } from '@kit.AbilityKit';
import appOption, { terminalColorIsLight } from '../model/appOption';
import { LOCAL_ACP_SOCKET } from '../lib/LocalAcpPaths';
import {
  LocalAcpAuthMethod,
  LocalAcpClient,
  LocalAcpPermissionOption,
  LocalAcpPermissionRequest
} from '../lib/LocalAcpClient';
import copyToClipboard from '../lib/copyToClipboard';

interface LocalAgentReplyStatus {
  state: string;
  elapsedMs: number;
}

interface LocalAgentChatMessage {
  id: string;
  role: string;
  text: string;
  reply?: LocalAgentReplyStatus;
}

interface AgSavedThread {
  source:string;
  key: string;
  title: string;
  messages: LocalAgentChatMessage[];
}

@Component
export struct LocalAgentPanel {
  @State statusText: string = '';
  @State isBusy: boolean = false;
  @State isReady: boolean = false;
  @State isResponding: boolean = false;
  @State isCancelling: boolean = false;
  @State isAnswering: boolean = false;
  @State activeReply: string = '';
  @State composerText: string = '';
  @State messages: LocalAgentChatMessage[] = [];
  @State authMethods: LocalAcpAuthMethod[] = [];
  @State showPermission: boolean = false;
  @State permissionData: LocalAcpPermissionRequest = { requestId: 0, title: '', description: '', options: [] };
  private client: LocalAcpClient | undefined = undefined;
  private messageSequence: number = 0;
  private promptSequence: number = 0;

  @BuilderParam terminalBody: () => void = this.previewTerminal;
  @State scene: string = 'home';
  @State wide: boolean = false;
  @State sheetOpen: boolean = false;
  @State sheetKind: string = '';
  @State connectionIssue: boolean = false;
  @State private sourceId:string=OFFICIAL;
  @State private profiles:StudioProvider[]=[];
  @State private catalog:StudioItem[]=[];
  @State private storeIssue:string='';
  @StorageLink('agStudioOfficialPrepared') officialPrepared: boolean = false;
  @State officialSigned: boolean = false;
  @State private editingProvider:StudioProvider|undefined=undefined;
  @State private editExt:StudioItem|undefined=undefined;
  @State private editKind:string='workflow';
  @State private chosenFlow:StudioItem|undefined=undefined;
  @State private taskInput:string='';
  @State private activeFlow:StudioItem|undefined=undefined;
  @State private stepPos:number=0;
  @State private stepDone:boolean=false;
  @State private runMaterial:string='';
  private drafts:Map<string,string>=new Map();
  private studio:StudioStore=new StudioStore();
  private readonly studioMat = studioMaterial();
  private remoteChat:ProviderChat=new ProviderChat();
  private storageBusy:boolean=false;
  private selectedProfile():StudioProvider|undefined{return this.profiles.find((p:StudioProvider):boolean=>p.id===this.sourceId);}
  private sourceLabel():string{return this.sourceId===OFFICIAL?'Google 官方 CLI':this.selectedProfile()?.name??'未配置模型';}
  @StorageProp('agWorkbenchVisible') @Watch('visibilityChange') visiblePage: boolean = true;
  @State retryDraft: string = '';
  @State clearedDraft: string = '';
  private draftIntent: DraftSendIntent = new DraftSendIntent();
  private dismissNotice: (() => void) | undefined = undefined;
  private vendor?: WorkbenchPatterns;
  private attached: boolean = true;
  private askingNew: boolean = false;
  @State private patternReady: boolean = false;
  @State private draftFocused: boolean = false;
  @State private pulseActive: boolean = false;
  private readonly full: boolean = canIUse('SystemCapability.UIDesign.HDSComponent.Full');
  @State searchText: string = '';
  @State threads: AgSavedThread[] = [];
  @State viewingArchive: string = '';
  @StorageProp('agSafeBottom') safeBottom: number = 0;
  @StorageProp(appOption.currentEmulatorStatus) vmState: string = '';
  @StorageProp(appOption.terminalBackgroundColor) terminalBgColor: string = '#000000';
  @StorageProp(appOption.sharedHost) sharedRoot: string = '';
  @StorageProp(appOption.sharedGuest) sharedGuest: string = '/mnt/share';
  private folderController: SharedFolderController = new SharedFolderController();
  private chatScroll: Scroller = new Scroller();
  private workspaceScroll: Scroller = new Scroller();
  private historyScroll: Scroller = new Scroller();
  private navStack: NavPathStack = new NavPathStack();
  private threadSerial: number = 0;

  private terminalBackgroundIsLight(): boolean {
    return terminalColorIsLight(this.terminalBgColor);
  }

  private terminalChromeMainColor(): string {
    return this.terminalBackgroundIsLight() ? '#17212B' : '#D6DEE9';
  }

  private terminalChromeMutedColor(): string {
    return this.terminalBackgroundIsLight() ? '#41515F' : '#BED1E9';
  }

  private storedMessages(): LocalAgentChatMessage[] {
    return this.threads.find((thread: AgSavedThread): boolean => thread.key === this.viewingArchive)?.messages ?? [];
  }

  private threadTitle(rows: LocalAgentChatMessage[]): string {
    const title = rows.find((m: LocalAgentChatMessage): boolean => m.role === 'user')?.text ?? '无标题对话';
    return title.replace(new RegExp('\\s+', 'g'), ' ').trim().slice(0, 44);
  }

  private visibilityChange(): void {
    if (!this.visiblePage) this.draftIntent.invalidate();
  }

  private officialSettings():void { this.openTool('official'); }

  private switchScene(to: string): void {
    if (to !== 'home' && to !== 'chat' && to !== 'workspace' && to !== 'terminal') return;
    if (to !== this.scene || this.navStack.size() > 0) this.draftIntent.invalidate();
    if (this.navStack.size() > 0) this.navStack.clear();
    this.scene = to;
  }

  private openTool(route: string): void {
    this.draftIntent.invalidate();
    if (route === 'shared-files' && !this.sharedRoot) return;
    const routes = this.navStack.getAllPathName();
    if (!routes.includes(route)) {
      this.navStack.pushPathByName(route, undefined);
    } else if (routes[routes.length - 1] !== route) {
      this.navStack.popToName(route);
    }
  }

  private showHistory(): void {
    this.draftIntent.invalidate();
    if (this.navStack.getAllPathName().includes('history')) { this.navStack.popToName('history'); return; }
    this.searchText = '';
    this.navStack.pushPathByName('history', undefined);
  }

  private openHistory(key: string): void {
    if (!key) { this.switchScene('chat'); return; }
    if (!this.threads.some((t: AgSavedThread): boolean => t.key === key)) return;
    this.viewingArchive = key;
    this.draftIntent.invalidate();
    this.navStack.pushPathByName('record', key);
  }

  private async confirmReplace(title: string, message: string, ok: string): Promise<boolean> {
    try {
      const result = await this.getUIContext().getPromptAction().showDialog({ title, message, buttons: [
        { text: '保留草稿', color: $r('sys.color.ohos_id_color_emphasize'), primary: true },
        { text: ok, color: $r('app.color.ag_ink') } ] });
      return result.index === 1 && this.attached;
    } catch (_error) { return false; }
  }

  private async newConversation(): Promise<boolean> {
    if (this.isBusy || this.askingNew || this.isResponding) return false;
    const original = this.composerText;
    this.askingNew = true;
    try {
      if (original.trim() && !await this.confirmReplace('新建对话？', '未发送的草稿将被清空，已发送的对话仍在本次历史中。', '清空并新建')) return false;
      if (!this.attached || this.isBusy || this.composerText !== original) return false;
      this.draftIntent.invalidate();
      const hasTurn = this.messages.some((row: LocalAgentChatMessage): boolean => row.role === 'user');
      if (this.sourceId === OFFICIAL && hasTurn && this.isReady && this.client) {
        this.isBusy = true;
        try { await this.client.startNewSession(); }
        catch (error) { if (this.attached) this.statusText = '新建失败，原对话已保留：' + (error as Error).message; return false; }
        finally { if (this.attached) this.isBusy = false; }
      }
      if (!this.attached) return false;
      if (hasTurn) {
        this.threadSerial++;
        const saved: AgSavedThread = { source:this.sourceLabel(), key: 'thread-' + this.threadSerial.toString(), title: this.threadTitle(this.messages), messages: this.messages.slice() };
        this.threads = [saved].concat(this.threads).slice(0, 12);
      }
      if (this.composerText === original) this.setComposerText('');
      this.messages = []; this.activeReply = ''; this.retryDraft = ''; this.clearedDraft = ''; this.activeFlow = undefined; this.stepDone = false;
      this.connectionIssue = false; this.statusText = ''; this.sheetOpen = false;
      this.switchScene('chat');
      return true;
    } finally { this.askingNew = false; }
  }

  private async startWithTemplate(prompt: string): Promise<void> {
    if (!await this.newConversation()) return;
    this.editDraft(prompt);
    this.statusText = '模板已放入草稿，请检查后发送。';
  }

  private setComposerText(value: string, keepClearedDraft: boolean = false): void {
    if (this.composerText !== value) { this.draftIntent.invalidate(); this.composerText = value; }
    if (!keepClearedDraft) this.clearedDraft = '';
  }

  private editDraft(value: string): void {
    this.setComposerText(value);
  }

  private async clearDraft(): Promise<void> {
    const original = this.composerText;
    if (!original.trim() || this.isBusy || this.isResponding) return;
    if (!await this.confirmReplace('清空当前草稿？', '输入内容将被移除，已发送的消息不会受影响。', '清空草稿')) return;
    if (!this.attached || this.composerText !== original || this.isBusy || this.isResponding) return;
    this.clearedDraft = original;
    this.setComposerText('', true);
    this.retryDraft = '';
    this.statusText = '草稿已清空。';
  }

  private restoreClearedDraft(): void {
    const draft = this.clearedDraft;
    if (!draft || this.composerText.trim() || this.isBusy || this.isResponding) return;
    this.clearedDraft = '';
    this.editDraft(draft);
    this.statusText = '已恢复草稿。';
    this.getUIContext().getFocusController().requestFocus('ag-draft');
  }

  private async applySuggestion(text: string): Promise<void> {
    const current = this.composerText;
    if (current.trim() && current !== text && !await this.confirmReplace('替换当前草稿？', '这条建议只会填入输入框，不会立即发送。', '使用建议')) return;
    if (!this.attached || current !== this.composerText) return;
    this.editDraft(text);
    this.getUIContext().getFocusController().requestFocus('ag-draft');
  }

  private command(): ComposerButton {
    const own=this.sourceId===OFFICIAL;
    const state: ComposerState = {vm:own&&!this.officialPrepared?'':this.vmState,ready:own?this.isReady:!!this.selectedProfile(),busy:this.isBusy,
      responding:this.isResponding,cancelling:this.isCancelling,hasAuth:own&&this.authMethods.length>0&&!this.officialSigned,draft:this.composerText};
    return composerButton(state);
  }

  private async performCommand(): Promise<void> {
    const button = this.command();
    if (!button.enabled) return;
    if (button.action === 'prepare') { this.officialSettings(); return; }
    if (button.action === 'login') { this.officialSettings(); return; }
    if (button.action === 'stop') { await this.stopPrompt(); return; }
    if (button.action === 'send') { await this.sendPrompt(); return; }
    if (button.action === 'connect' || button.action === 'connectSend') {
      const ticket = button.action === 'connectSend' ? this.draftIntent.arm(this.composerText) : 0;
      await this.connectLocalAgent();
      const ready = this.attached && this.visiblePage && AppStorage.get<boolean>('agWorkbenchVisible') !== false && this.scene === 'chat' && this.isReady && this.navStack.size() === 0;
      if (this.draftIntent.consume(ticket, this.composerText, ready)) await this.sendPrompt();
    }
  }

  private openSheet(kind: string): void {
    if (kind === 'permission' && !this.showPermission || kind === 'auth' && !this.authMethods.length) return;
    this.sheetKind = kind; this.sheetOpen = true;
  }

  private notifyAction(title: string, label: string, action: () => void): void {
    if (!this.attached || !this.vendor) return;
    try {
      this.dismissNotice?.();
      this.dismissNotice = this.vendor.notice(this.getUIContext(), title, label, (): void => { if (this.attached) action(); });
    } catch (_error) { /* The inline action stays available. */ }
  }

  build() {
    Column() {
      WorkbenchShell({ scene: this.scene, wide: $wide, busy: this.isBusy, canDisconnect: this.isReady || this.authMethods.length > 0,
        chatTitle: this.messages.some((m: LocalAgentChatMessage): boolean => m.role === 'user') ? this.threadTitle(this.messages) : '新对话',
        paths: this.navStack, chatScroll: this.chatScroll, workspaceScroll: this.workspaceScroll,
        onSelect: (to: string): void => this.switchScene(to), onModels: ():void => this.openTool('models'), onHistory: (): void => this.showHistory(),
        onNew: (): void => { void this.newConversation(); }, onDisconnect: (): void => { void this.disconnectLocalAgent(); },
        onSession: (key: string): void => this.openHistory(key), onStore: (): void => this.openTool('extensions'), onSettings: (): void => this.openTool('settings'),
        sessions: this.threads.slice(0, 6).map((t: AgSavedThread): ShellSession => ({ key: t.key, title: t.title })),
        accountLabel: this.officialSigned ? 'Google 已登录' : '未登录', signedIn: this.officialSigned,
        chatPane: (): void => { this.chatSurface(); }, workspacePane: (): void => { this.workspaceSurface(); },
        homePane: (): void => { this.homeSurface(); },
        terminalPane: (): void => { this.terminalSurface(); },
        historyPane: (): void => { this.historySurface(); }, recordPane: (): void => { this.recordSurface(); },
        toolPane: (which: string): void => { this.toolSurface(which); },
        interceptToolBack: (which: string): boolean => which === 'shared-files' && this.folderController.backToParent(),
        attention: (): void => { this.permissionNotice(); } })
    }.width('100%').height('100%').backgroundColor($r('app.color.ag_canvas'))
     .bindSheet($$this.sheetOpen, this.actionSheet(), { height: SheetSize.FIT_CONTENT, detents: [SheetSize.FIT_CONTENT, SheetSize.LARGE],
       dragBar: true, showClose: true, blurStyle: BlurStyle.COMPONENT_THIN, backgroundColor: $r('app.color.ag_sheet'), systemMaterial: this.studioMat.material,
       onDisappear: (): void => { this.sheetOpen = false; } })
  }

  private async commit(items:StudioItem[],profiles:StudioProvider[]):Promise<void>{
    if(this.storageBusy)throw new Error('另一个保存操作正在处理');this.storageBusy=true;
    try{await this.studio.save(items,profiles);this.catalog=items.slice();this.profiles=profiles.slice();this.storeIssue='';}finally{this.storageBusy=false;}
  }
  private snapshotSource(archiveSource?:string):void {
    this.drafts.set(this.sourceId,this.composerText);
    if(this.messages.some((m:LocalAgentChatMessage):boolean=>m.role==='user')){
      const snap:AgSavedThread={source:archiveSource??this.sourceLabel(),key:'thread-'+(++this.threadSerial).toString(),title:this.threadTitle(this.messages),messages:this.messages.slice()};
      this.threads=[snap].concat(this.threads).slice(0,12);
    }
    this.draftIntent.invalidate();this.messages=[];this.activeReply='';this.activeFlow=undefined;this.stepDone=false;this.retryDraft='';this.connectionIssue=false;
  }
  private async useSource(id:string):Promise<void>{
    if(this.isBusy||this.isResponding){this.statusText='请先停止或等待当前回复，再切换模型。';return;}
    if(id!==OFFICIAL&&!this.profiles.some((p:StudioProvider):boolean=>p.id===id))return;
    if(id!==this.sourceId){this.snapshotSource();if(this.client)await this.disconnectLocalAgent();this.sourceId=id;this.setComposerText(this.drafts.get(id)??'');this.statusText='已切换到 '+this.sourceLabel()+'。没有转发旧对话。';}
    this.switchScene('chat');
  }
  // 编辑器在安全存储写入成功后才回调；面板只接收非敏感配置列表，不再接触密钥。
  private applyProfiles(next:StudioProvider[],archiveSource?:string):void{
    const ids=next.map((p:StudioProvider):string=>p.id);
    if(this.sourceId!==OFFICIAL&&!ids.includes(this.sourceId)){
      if(this.isResponding){
        // 先等实际请求结束并保存终态，再切换来源，避免晚到配置回调卡住忙态或丢失部分回答。
        this.profiles=next.slice();this.storeIssue='';this.isCancelling=true;
        this.statusText='当前模型已移除，正在停止本轮回复…';this.remoteChat.cancel();return;
      }
      this.snapshotSource(archiveSource);this.sourceId=OFFICIAL;this.composerText=this.drafts.get(OFFICIAL)??'';this.clearedDraft='';
    }
    const keys:string[]=[];this.drafts.forEach((_v:string,k:string):void=>{keys.push(k);});
    for(const k of keys){if(k!==OFFICIAL&&!ids.includes(k))this.drafts.delete(k);}
    this.profiles=next.slice();this.storeIssue='';
  }
  private editProvider(p?:StudioProvider):void {if(this.isBusy)return;this.editingProvider=p;this.openTool('provider-edit');}
  private factory(kind:string,seed?:StudioItem):void{this.editKind=kind;this.editExt=seed;this.openTool('factory');}
  private async saveItem(item:StudioItem):Promise<void>{
    const x=checkItem(item);const found=this.catalog.findIndex((v:StudioItem):boolean=>v.id===x.id);const list=this.catalog.slice();
    if(found<0){if(list.length>=MAX_ITEMS)throw new Error('扩展库已满');list.push(x);}else{list[found]=x;}
    effectiveSkills(list);await this.commit(list,this.profiles);
  }
  private async installTemplate(x:StudioItem):Promise<void>{if(this.catalog.some((v:StudioItem):boolean=>v.id===x.id))throw new Error('模板已经安装');await this.saveItem(x);}
  private async toggleItem(x:StudioItem):Promise<void>{if(this.activeFlow?.id===x.id&&x.enabled)throw new Error('请先退出当前工作流');const edit=checkItem(x);edit.enabled=!edit.enabled;await this.saveItem(edit);}
  private async removeItem(x:StudioItem):Promise<void>{if(this.activeFlow?.id===x.id)throw new Error('请先退出当前工作流');await this.commit(this.catalog.filter((v:StudioItem):boolean=>v.id!==x.id),this.profiles);}
  private async importItem():Promise<void>{const x=await this.studio.pickImport();if(x)this.factory(x.kind,x);}
  private chooseFlow(x:StudioItem):void{if(this.isBusy)return;this.chosenFlow=checkItem(x);this.taskInput='';this.openTool('workflow-run');}
  private async beginFlow():Promise<void>{const item=this.chosenFlow;if(!item||this.isBusy||!this.catalog.some((v:StudioItem):boolean=>v.id===item.id&&v.enabled))return;
    try{const text=renderStep(item,0,this.taskInput);if(!await this.newConversation())return;this.activeFlow=item;this.runMaterial=this.taskInput;this.stepPos=0;this.stepDone=false;this.editDraft(text);this.statusText='第 1 步已放入草稿，请检查后发送。';}
    catch(e){this.statusText=(e as Error).message;}
  }
  private async nextStep():Promise<void>{const x=this.activeFlow;if(!x||!this.stepDone||this.isBusy)return;if(this.stepPos+1>=x.steps.length){this.activeFlow=undefined;this.stepDone=false;this.statusText='工作流已完成，所有结果保留在本次对话。';return;}
    if(this.composerText.trim()&&!await this.confirmReplace('载入下一步？','将替换尚未发送的草稿，不会立即发送。','载入下一步'))return;
    try{const text=renderStep(x,this.stepPos+1,this.runMaterial);this.stepPos++;this.stepDone=false;this.editDraft(text);}catch(e){this.statusText=(e as Error).message;}
  }

  @Builder
  private actionSheet() {
    Scroll() {
      Column() {
        if (this.sheetKind === 'permission' && this.showPermission) { this.permissionChoices() }
        
      }.width('100%').constraintSize({ maxWidth: 620 }).padding({ left: 14, right: 42, top: 18, bottom: 20 })
    }.width('100%').constraintSize({ maxHeight: 420 }).align(Alignment.Top)
  }

  @Builder
  private permissionNotice() {
    if (this.showPermission && !this.isCancelling) {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.lock')).fontSize(18).fontColor([$r('app.color.ag_accent')])
        Text('本机工具正在等待确认').layoutWeight(1).fontSize(14).fontColor($r('app.color.ag_ink'))
        Button('查看请求', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(48).clickEffect(StudioMotion.PRESS_PILL).onClick((): void => this.openSheet('permission'))
      }.width('100%').backgroundColor($r('app.color.ag_select')).padding({ left: 15, right: 5 }).transition(StudioMotion.enterDown(10))
    }
  }

  @Builder
  private toolSurface(route: string) {
    Column() {
      if(route==='extensions') { this.extensionsSurface() }
      else if(route==='models') { this.modelCenter() }
      else if(route==='official') {
        OfficialAccountPane({ prepared: this.officialPrepared, signedIn: this.officialSigned, onUse:():void=>{void this.useOfficialFromAccount();}, onSessionChange:(reconnect:boolean):Promise<boolean>=>this.changeOfficialSession(reconnect) })
      } else if(route==='provider-edit') {
        ProviderEditor({existing:this.editingProvider,store:this.studio,onSaved:(list:StudioProvider[]):void=>this.applyProfiles(list),onDeleted:(list:StudioProvider[]):void=>this.applyProfiles(list),onDone:():void=>{this.navStack.pop();}})
      } else if(route==='factory') {
        ExtensionFactory({seed:this.editExt,kind:this.editKind,existing:this.catalog.some((x:StudioItem):boolean=>x.id===this.editExt?.id),onSave:(x:StudioItem):Promise<void>=>this.saveItem(x),onExport:(x:StudioItem):Promise<boolean>=>this.studio.pickExport(x),onDelete:(x:StudioItem):Promise<void>=>this.removeItem(x),onDone:():void=>{this.navStack.pop();}})
      } else if(route==='workflow-run') { this.flowSetup() }
      else if(route==='diagnostics') { this.terminalSurface() }
      else if (route === 'shared-files' && this.sharedRoot) {
        SharedFolderContent({ host: this.sharedRoot, guest: this.sharedGuest, controller: this.folderController, withinNavigation: true })
      } else if (route === 'settings') {
        SettingsContent()
      } else if (route === 'runtime') {
        EmulatorManagementContent({ withinNavigation: true })
      }
    }.width('100%').layoutWeight(1)
  }

  // 官方账号面板只通过这个回调改变本机会话；忙碌时一律拒绝，退出码 0 本身不算登录成功。
  private async changeOfficialSession(reconnect:boolean):Promise<boolean>{
    if(this.isBusy||this.isResponding)return false;
    if(this.client)await this.disconnectLocalAgent();
    this.authMethods=[];
    if(!reconnect){this.officialSigned=false;this.statusText='官方 CLI 已退出登录，本机会话已断开。';return true;}
    await this.connectLocalAgent();
    const attached=this.attached&&this.isReady&&this.authMethods.length===0;
    this.officialSigned=attached;
    if(!attached)this.statusText='官方 CLI 已登录，但本机会话尚未建立；请重试连接。';
    return attached;
  }

  private async useOfficialFromAccount():Promise<void>{
    if(this.isBusy)return;await this.useSource(OFFICIAL);if(this.sourceId!==OFFICIAL)return;
    if(this.officialSigned)this.authMethods=[];
    if(!this.isReady&&this.officialPrepared)await this.connectLocalAgent();
  }
  private openAttachmentWorkspace(): void {
    if (this.sharedRoot) {
      this.openTool('shared-files');
    } else {
      this.switchScene('workspace');
    }
  }

  private openChatFromHome(): void {
    this.switchScene('chat');
    if (this.composerText.trim().length > 0 && this.command().enabled) {
      void this.performCommand();
    } else {
      this.getUIContext().getFocusController().requestFocus('ag-draft');
    }
  }

  @Builder
  private homeSurface(){
    HomePane({
      hasRail: this.wide,
      sourceName: this.sourceLabel(),
      activeTitle: this.messages.some((m: LocalAgentChatMessage): boolean => m.role === 'user') ? this.threadTitle(this.messages) : '',
      draftText: this.composerText,
      hasDraft: this.composerText.trim().length > 0, draftPreview: this.composerText.trim().slice(0, 80),
      busy: this.isBusy || this.isResponding || this.askingNew,
      recent: this.threads.slice(0, 5).map((t: AgSavedThread): HomeRecord => ({ key: t.key, title: t.title, source: t.source })),
      threadCount: this.threads.length + (this.messages.some((m: LocalAgentChatMessage): boolean => m.role === 'user') ? 1 : 0),
      messageCount: this.threads.reduce((n: number, t: AgSavedThread): number => n + t.messages.length, 0) + this.messages.length,
      skills: this.catalog.filter((x: StudioItem): boolean => x.kind === 'skill' && x.enabled).length,
      runtimeState: this.vmState, signedIn: this.officialSigned,
      onDraftChange: (value: string): void => {
        this.setComposerText(value, !!this.clearedDraft && !value.trim());
      },
      onSubmitDraft: (): void => { this.openChatFromHome(); },
      onContinue: (): void => this.switchScene('chat'), onNew: (): void => { void this.newConversation(); },
      onPrompt: (prompt: string): void => { void this.startWithTemplate(prompt); },
      onWorkspace: (): void => this.openAttachmentWorkspace(),
      onRecord: (key: string): void => this.openHistory(key), onHistory: (): void => this.showHistory(),
      onModels: (): void => this.openTool('models'),
      onExtensions: (): void => this.openTool('extensions'),
      onRuntime: (): void => this.openTool('runtime'),
      onSettings: (): void => this.openTool('settings')
    })
  }

  @Builder
  private extensionsSurface(){
    Column(){
      if(this.storeIssue){Text(this.storeIssue).fontSize(13).fontColor($r('app.color.ag_danger')).padding(10)}
      ExtensionLibrary({items:this.catalog,onCreate:(kind:string):void=>this.factory(kind),onImport:():Promise<void>=>this.importItem(),onEdit:(x:StudioItem):void=>this.factory(x.kind,x),
        onInstall:(x:StudioItem):Promise<void>=>this.installTemplate(x),onToggle:(x:StudioItem):Promise<void>=>this.toggleItem(x),onRun:(x:StudioItem):void=>this.chooseFlow(x)})
    }.width('100%').height('100%')
  }
  @Builder
  private modelCenter(){
    Scroll(){
      Column() {
        Column({space:12}){
          Column({space:4}){
            Text('选择对话来源').fontSize(25).fontWeight(FontWeight.Bold).fontColor($r('app.color.ag_ink'))
            Text('不同来源分开计费。切换后开始新会话，旧对话可在历史中查看，不会发给新服务。').fontSize(14).lineHeight(21).fontColor($r('app.color.ag_muted'))
          }.width('100%').alignItems(HorizontalAlign.Start).margin({bottom:4})

          Text('官方服务').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_quiet')).padding({left:4})
          Column({space:4}){
            this.toolRow('Google 官方账号',this.officialSigned?'CLI 会话已核验 · 账号与额度':'系统浏览器登录 · 使用 Google 账号额度',$r('sys.symbol.person'),():void=>this.officialSettings(),true)
            Divider().color($r('app.color.ag_line'))
            Row({space:8}){
              Text(this.sourceId===OFFICIAL?'当前来源：Google 官方 CLI':'Google 官方 CLI').fontSize(14).fontColor(this.sourceId===OFFICIAL?$r('app.color.ag_accent'):$r('app.color.ag_muted')).fontWeight(this.sourceId===OFFICIAL?FontWeight.Medium:FontWeight.Regular)
              Blank()
              Button(this.sourceId===OFFICIAL?'返回对话':'使用官方 CLI',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(44).enabled(!this.isBusy).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.useSource(OFFICIAL);})
            }.width('100%').padding({top:2})
          }.width('100%').padding({left:16,right:14,top:6,bottom:6}).borderRadius(18)
            .backgroundColor($r('app.color.ag_sheet')).border({width:1,color:$r('app.color.ag_line')})

          Row(){
            Text('自定义模型').fontSize(19).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink'))
            Blank()
            Button('添加服务',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(44).enabled(!this.isBusy).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>this.editProvider())
          }.width('100%').padding({left:4,top:6})
          if(!this.profiles.length){
            Column(){
              Text('添加 OpenAI 兼容地址、模型 ID 和你自己的 Key，无需启动 Linux。').fontSize(14).lineHeight(21).fontColor($r('app.color.ag_muted'))
            }.width('100%').padding(16).borderRadius(18)
              .backgroundColor($r('app.color.ag_sheet')).border({width:1,color:$r('app.color.ag_line')})
          }
          ForEach(this.profiles,(p:StudioProvider)=>{Column({space:4}){
            Row({space:8}){
              Text(p.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink')).layoutWeight(1).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis})
              if(p.id===this.sourceId){
                Text('当前').fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_accent'))
                  .padding({left:8,right:8,top:3,bottom:3}).borderRadius(10).backgroundColor($r('app.color.ag_select'))
              }
            }.width('100%')
            Text(p.model+' · '+p.base).fontSize(13).fontColor($r('app.color.ag_muted')).maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis})
            Row({space:4}){
              Button('使用此模型',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(44).enabled(!this.isBusy).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.useSource(p.id);})
              Button('编辑',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(44).enabled(!this.isBusy).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>this.editProvider(p))
            }.margin({top:2})
          }.width('100%').alignItems(HorizontalAlign.Start).padding({left:16,right:14,top:14,bottom:8}).borderRadius(18)
            .backgroundColor($r('app.color.ag_sheet')).border({width:1,color:p.id===this.sourceId?$r('app.color.ag_accent'):$r('app.color.ag_line')})
            .transition(StudioMotion.enterUp(10))},(p:StudioProvider):string=>p.id+'-'+this.sourceId)
          if(this.storeIssue){Text(this.storeIssue).fontColor($r('app.color.ag_danger')).fontSize(13)}
        }.constraintSize({maxWidth:680}).width('100%').alignItems(HorizontalAlign.Start).padding({left:20,right:20,top:16,bottom:this.safeBottom+28})
      }.width('100%').alignItems(HorizontalAlign.Center)
    }.width('100%').height('100%').align(Alignment.Top)
  }
  @Builder
  private flowSetup(){
    Scroll(){
      Column() {
        Column({space:8}){
          if(this.chosenFlow){
            Text(this.chosenFlow.name).fontSize(25).fontWeight(FontWeight.Bold).fontColor($r('app.color.ag_ink'));Text(this.chosenFlow.summary).fontSize(14).fontColor($r('app.color.ag_muted'))
            Text('使用：'+this.sourceLabel()).fontSize(13).fontColor($r('app.color.ag_accent'))
            Text('任务材料').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink')).margin({top:9})
            TextArea({text:this.taskInput,placeholder:'粘贴需求或变更说明，也可以先留空。'}).height(112).maxLength(5200).onChange((v:string):void=>{this.taskInput=v;})
            ForEach(this.chosenFlow.steps,(step:StudioStep,n:number)=>{Column({space:3}){Text((n+1)+'. '+step.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink'));Text(step.instruction).fontSize(14).lineHeight(21).fontColor($r('app.color.ag_muted'))}.width('100%').alignItems(HorizontalAlign.Start).padding({top:6,bottom:8})},(_s:StudioStep,i:number):string=>i.toString())
            Button('开始 · 填入第一步',{buttonStyle:ButtonStyleMode.EMPHASIZED}).height(48).enabled(!this.isBusy).onClick(():void=>{void this.beginFlow();})
            Text('每一步先预览草稿。只有你点发送后才会调用当前模型。').fontSize(13).fontColor($r('app.color.ag_quiet'))
          }
        }.constraintSize({maxWidth:670}).width('100%').alignItems(HorizontalAlign.Start).padding({left:20,right:20,top:16,bottom:this.safeBottom+28})
      }.width('100%').alignItems(HorizontalAlign.Center)
    }.height('100%').width('100%').align(Alignment.Top)
  }
  @Builder
  private flowIndicator(){
    if(this.activeFlow){
      Column(){Row({space:5}){Text(this.activeFlow.name+' · '+(this.stepPos+1)+'/'+this.activeFlow.steps.length).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink')).layoutWeight(1);Button('退出工作流',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(44).fontSize(12).enabled(!this.isBusy).onClick(():void=>{this.activeFlow=undefined;this.stepDone=false;})}.width('100%')
        if(this.stepDone){Button(this.stepPos+1===this.activeFlow.steps.length?'完成工作流':'载入下一步',{buttonStyle:ButtonStyleMode.NORMAL}).height(44).enabled(!this.isBusy).onClick(():void=>{void this.nextStep();})}
      }.width('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.ag_select')).padding({left:14,right:8,bottom:4}).transition(StudioMotion.enterDown(10))
    }
  }

  @Builder
  private recordSurface() {
    Scroll() {
      Column() {
        Column() {
          Text('只读记录 · 本次使用').fontSize(12).fontColor($r('app.color.ag_quiet')).margin({ bottom: 10 })
          ForEach(this.storedMessages(), (m: LocalAgentChatMessage) => { this.messageRow(m) }, (m: LocalAgentChatMessage): string => m.id)
        }.width('100%').constraintSize({ maxWidth: 686 }).alignItems(HorizontalAlign.Start)
          .padding({ left: 20, right: 20, top: 16, bottom: this.safeBottom + 28 })
      }.width('100%').alignItems(HorizontalAlign.Center)
    }.width('100%').height('100%').align(Alignment.Top)
  }

  @Builder
  private threadLink(title: string, caption: string, action: () => void) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(title).fontSize(14).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor($r('app.color.ag_ink'))
          if (caption.length) { Text(caption).fontSize(11).fontColor($r('app.color.ag_quiet')) }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(13).fontColor([$r('app.color.ag_quiet')])
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 16, right: 12 }).clickEffect(StudioMotion.PRESS_ROW).onClick(action)
  }

  @Builder
  private chatSurface() {
    Column() {
      this.flowIndicator()
      Scroll(this.chatScroll) {
        Column() {
          Column() {
            if (this.messages.length === 0) { this.welcome() }
            ForEach(this.messages, (m: LocalAgentChatMessage) => {
              this.messageRow(m)
            }, (m: LocalAgentChatMessage): string => m.id)
            if (this.isResponding) {
              Row({ space: 8 }) {
                Image($r('app.media.ag_sparkle_gradient')).width(16).height(16).accessibilityLevel('no')
                  .scale({ x: this.pulseActive ? 1.16 : 0.88, y: this.pulseActive ? 1.16 : 0.88 })
                  .opacity(this.pulseActive ? 1 : 0.55)
                  .animation({ duration: 900, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate })
                  .onAppear((): void => { this.pulseActive = true; })
                  .onDisAppear((): void => { this.pulseActive = false; })
                Text(this.activeReply || '正在回复…').fontSize(16).lineHeight(26).fontColor($r('app.color.ag_ink')).layoutWeight(1).copyOption(CopyOptions.InApp)
              }.width('100%').alignItems(VerticalAlign.Top).margin({ top: 12 }).transition(StudioMotion.enterUp(10))
            }
          }.width('100%').constraintSize({ maxWidth: 720, minHeight: this.messages.length === 0 ? '100%' : 0 })
            .justifyContent(this.messages.length === 0 && !this.isResponding ? FlexAlign.Center : FlexAlign.Start)
            .padding({ left: this.wide ? 32 : 20, right: this.wide ? 32 : 20, top: 12, bottom: 16 })
            .alignItems(this.messages.length === 0 && !this.isResponding ? HorizontalAlign.Center : HorizontalAlign.Start)
        }.width('100%').constraintSize({ minHeight: this.messages.length === 0 ? '100%' : 0 }).alignItems(HorizontalAlign.Center)
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).align(Alignment.Top)
      this.composer()
    }.width('100%').height('100%').alignItems(HorizontalAlign.Center)
  }

  @Builder
  private welcome() {
    Column({ space: 10 }) {
      Image($r('app.media.ag_official_mark')).width(36).height(33).objectFit(ImageFit.Contain).accessibilityLevel('no').margin({ bottom: 4 })
      Text('想从哪里开始？').fontSize(this.wide ? 30 : 25).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink'))
      Text(this.sourceId===OFFICIAL ? 'Google 官方账号' : this.sourceLabel()).fontSize(13).fontColor($r('app.color.ag_muted')).margin({ bottom: 10 })
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
        this.chip(this.sourceId===OFFICIAL?'梳理工作区':'整理材料', this.sourceId===OFFICIAL?'检查当前工作区目录结构并总结技术栈':'请根据我将提供的材料整理概要，不假设能读取本机文件。')
        this.chip('规划下一步', '梳理需求并给出分步修改方案')
        this.chip(this.sourceId===OFFICIAL?'定位构建失败':'分析错误日志', this.sourceId===OFFICIAL?'运行构建与单元测试，定位失败原因':'请分析我提供的错误日志，按证据列出最可能的原因。')
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Center)
      .padding({ top: 12, bottom: 12 }).transition(StudioMotion.fadeScale(0.96))
  }

  @Builder
  private chip(label: string, draft: string) {
    Button(label, { type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL })
      .height(36).fontSize(13).fontColor($r('app.color.ag_ink')).backgroundColor($r('app.color.ag_sheet'))
      .border({ width: 1, color: $r('app.color.ag_line'), radius: 18 })
      .margin({ left: 4, right: 4, bottom: 8 }).padding({ left: 14, right: 14 })
      .clickEffect(StudioMotion.PRESS_PILL)
      .onClick((): void => { void this.applySuggestion(draft); })
  }

  @Builder
  private suggestion(label: string, draft: string, symbol: Resource) {
    Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
      Row({ space: 12 }) {
        SymbolGlyph(symbol).fontSize(18).fontColor([$r('app.color.ag_accent')])
        Text(label).fontSize(15).fontColor($r('app.color.ag_ink'))
        Blank()
        SymbolGlyph($r('sys.symbol.arrow_up_right')).fontSize(15).fontColor([$r('app.color.ag_quiet')])
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 3, right: 3 }).onClick((): void => { void this.applySuggestion(draft); })
  }

  @Builder
  // 用户的问题靠右、带气泡；回答像文档一样直接排在页面上，不套卡片。
  private messageRow(message: LocalAgentChatMessage) {
    if (message.role === 'user') {
      Row() {
        Text(message.text).fontSize(16).lineHeight(25).fontColor($r('app.color.ag_ink')).copyOption(CopyOptions.InApp)
          .constraintSize({ maxWidth: '82%' }).padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .borderRadius(18).backgroundColor($r('app.color.ag_bubble'))
      }.width('100%').justifyContent(FlexAlign.End).padding({ top: 14, bottom: 10 }).transition(StudioMotion.enterUp(14))
    } else {
      Column({ space: 6 }) {
        if (message.role === 'assistant') {
          Row({ space: 8 }) {
            if (message.reply) {
              Text(this.replyStatusText(message)).fontSize(12).lineHeight(20).fontColor($r('app.color.ag_muted'))
                .accessibilityText(this.replyStatusText(message))
            }
            Blank().layoutWeight(1)
            if (message.text.trim()) {
              Button('复制回答', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(40).fontSize(12)
                .fontColor($r('app.color.ag_muted')).clickEffect(StudioMotion.PRESS_PILL).accessibilityText('复制助手回答到剪贴板')
                .onClick((): void => { void this.copyReply(message); })
            }
          }.width('100%')
        }
        if (message.role === 'system') { Text('本机提示').fontSize(12).fontColor($r('app.color.ag_quiet')) }
        if (message.text.trim()) {
          Text(message.text).fontSize(16).lineHeight(26).fontColor(message.role === 'system' ? $r('app.color.ag_danger') : $r('app.color.ag_ink')).copyOption(CopyOptions.InApp)
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 8, bottom: 16 }).transition(StudioMotion.enterUp(14))
    }
  }

  private async copyReply(message: LocalAgentChatMessage): Promise<void> {
    if (message.role !== 'assistant' || !message.text.trim()) return;
    await copyToClipboard(message.text, this.getUIContext());
  }

  private replyStatusText(message: LocalAgentChatMessage): string {
    const reply = message.reply;
    if (!reply) return '';
    const label = reply.state === 'completed' ? '已完成' : reply.state === 'interrupted' ? '已中断' : '回复失败';
    return label + '，用时 ' + (reply.elapsedMs / 1000).toFixed(1) + ' 秒';
  }

  private isCurrentPrompt(sequence: number, engine: string): boolean {
    return this.attached && sequence === this.promptSequence && engine === this.sourceId;
  }

  @Builder
  private primaryButton() {
    Button(this.command().label, { type: ButtonType.Capsule, buttonStyle: (this.command().action === 'send' || this.command().action === 'connectSend') ? ButtonStyleMode.EMPHASIZED : ButtonStyleMode.NORMAL })
      .height(36).fontSize(13).padding({ left: 14, right: 14 }).enabled(this.command().enabled).accessibilityText(this.command().label)
      .clickEffect(StudioMotion.PRESS_PILL)
      .transition(StudioMotion.fadeScale(0.88))
      .onClick((): void => { void this.performCommand(); })
  }

  @Builder
  private composer() {
    Column({ space: 6 }) {
      if (this.statusText || this.catalog.some((x: StudioItem): boolean => x.kind === 'skill' && x.enabled) || (this.composerText.trim() && !this.isBusy && !this.isResponding)) {
        Row({ space: 6 }) {
          if (this.statusText) {
            Text(this.statusText).fontSize(12).fontColor($r('app.color.ag_muted')).layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          } else {
            Blank().layoutWeight(1)
          }
          if (this.catalog.some((x: StudioItem): boolean => x.kind === 'skill' && x.enabled)) {
            Button('Skill · ' + this.catalog.filter((x: StudioItem): boolean => x.kind === 'skill' && x.enabled).length, { buttonStyle: ButtonStyleMode.TEXTUAL })
              .height(32).fontSize(12).fontColor($r('app.color.ag_accent')).clickEffect(StudioMotion.PRESS_PILL).onClick((): void => this.openTool('extensions'))
          }
          if (this.composerText.trim() && !this.isBusy && !this.isResponding) {
            Button('清空', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(32).fontSize(12)
              .fontColor($r('app.color.ag_muted')).clickEffect(StudioMotion.PRESS_PILL).accessibilityText('清空当前草稿')
              .onClick((): void => { void this.clearDraft(); })
          }
          if (this.connectionIssue) { Button('账号与引擎', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(36).fontSize(12).clickEffect(StudioMotion.PRESS_PILL).onClick((): void => this.officialSettings()) }
          if (this.retryDraft && !this.composerText.trim()) {
            Button('恢复草稿', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(36).fontSize(12).clickEffect(StudioMotion.PRESS_PILL).onClick((): void => { this.editDraft(this.retryDraft); this.retryDraft = ''; })
          }
          if (this.clearedDraft && !this.composerText.trim() && !this.isBusy && !this.isResponding) {
            Button('撤销清空', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(36).fontSize(12)
              .clickEffect(StudioMotion.PRESS_PILL)
              .accessibilityText('撤销清空并恢复草稿').onClick((): void => this.restoreClearedDraft())
          }
        }.width('100%').padding({ left: 8, right: 6 }).transition(StudioMotion.enterUp(8))
      }
      Stack({ alignContent: Alignment.Bottom }) {
        Column().width('84%').height(28)
          .radialGradient({ center: [0.5, 0.5], radius: '50%', colors: [[$r('app.color.ag_glow'), 0.0], ['#004B6BFF', 1.0]] })
          .opacity(this.draftFocused || this.composerText.trim().length > 0 ? 0.28 : 0.14)
          .scale({ x: this.draftFocused ? 1.04 : 0.96, y: 1 })
          .animation({ curve: StudioMotion.quickSpring() })
          .blur(24).hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
        Column({ space: 4 }) {
          TextArea({ text: this.composerText, placeholder: '输入问题，或粘贴材料…' })
            .id('ag-draft').accessibilityText('消息草稿').fontSize(16).fontColor($r('app.color.ag_ink')).placeholderColor($r('app.color.ag_quiet'))
            .backgroundColor(Color.Transparent).padding({ left: 16, right: 16, top: 12, bottom: 4 }).width('100%')
            .constraintSize({ minHeight: 50, maxHeight: 132 }).maxLength(12000)
            .onFocus((): void => { this.draftFocused = true; })
            .onBlur((): void => { this.draftFocused = false; })
            .onChange((text: string): void => {
              // 清空草稿后，TextArea 的异步回调仍可能回传空文本，此时保留撤销缓存。
              this.setComposerText(text, !!this.clearedDraft && !text.trim());
            })
          Row({ space: 6 }) {
            Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.TEXTUAL }) {
              SymbolGlyph($r('sys.symbol.paperclip')).fontSize(18).fontColor([$r('app.color.ag_muted')])
            }.width(38).height(38).clickEffect(StudioMotion.PRESS_ICON).accessibilityText('打开项目目录与文件').onClick((): void => this.openAttachmentWorkspace())
            Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
              Row({ space: 4 }) {
                Text(this.sourceLabel()).fontSize(12).fontColor($r('app.color.ag_muted')).maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: this.wide ? 220 : 132 })
                SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(11).fontColor([$r('app.color.ag_quiet')])
              }
            }.height(34).padding({ left: 11, right: 9 }).backgroundColor($r('app.color.ag_bubble'))
              .clickEffect(StudioMotion.PRESS_PILL)
              .accessibilityText('切换账号与模型，当前' + this.sourceLabel()).onClick((): void => this.openTool('models'))
            Blank().layoutWeight(1)
            if (this.command().action === 'send' || this.command().action === 'connectSend') {
              Button({ type: ButtonType.Circle }) {
                SymbolGlyph($r('sys.symbol.arrow_up')).fontSize(17).fontColor([Color.White])
              }
              .width(38).height(38).enabled(this.command().enabled).accessibilityText(this.command().label)
              .linearGradient({ angle: 135, colors: [[$r('app.color.ag_glow'), 0.0], [$r('app.color.ag_accent2'), 1.0]] })
              .opacity(this.command().enabled ? 1 : 0.45)
              .transition(StudioMotion.fadeScale(0.88))
              .clickEffect(StudioMotion.PRESS_ICON)
              .onClick((): void => { void this.performCommand(); })
            } else if (this.command().action === 'stop') {
              Button({ type: ButtonType.Circle }) {
                Rect({ width: 12, height: 12 }).radius(3).fill(Color.White)
              }
              .width(38).height(38).enabled(this.command().enabled).accessibilityText(this.command().label)
              .backgroundColor($r('app.color.ag_danger'))
              .transition(StudioMotion.fadeScale(0.88))
              .clickEffect(StudioMotion.PRESS_ICON)
              .onClick((): void => { void this.performCommand(); })
            } else {
              this.primaryButton()
            }
          }.width('100%').padding({ left: 10, right: 10, bottom: 9 })
        }
        .width('100%')
        .backgroundColor($r('app.color.ag_sheet'))
        .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
        .systemMaterial(this.studioMat.material)
        .border({ width: 1, color: $r('app.color.ag_line'), radius: 26 })
        .shadow({
          radius: this.draftFocused ? 22 : 10,
          color: this.draftFocused ? $r('app.color.ag_ambient_blue') : '#10000000',
          offsetY: this.draftFocused ? 6 : 3
        })
        .animation({ curve: StudioMotion.quickSpring() })
        .clip(true)
      }.width('100%')
    }.width('100%').constraintSize({ maxWidth: 720 }).padding({ left: this.wide ? 32 : 14, right: this.wide ? 32 : 14, top: 4, bottom: 10 })
  }

  @Builder
  private permissionChoices() {
    Column({ space: 5 }) {
      Text('工具权限请求').fontSize(12).fontColor($r('app.color.ag_accent'))
      Text(this.permissionData.title).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink'))
      if (this.permissionData.description) { Text(this.permissionData.description).fontSize(14).fontColor($r('app.color.ag_muted')) }
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.permissionData.options, (o: LocalAcpPermissionOption) => {
          Button(o.name, { buttonStyle: ButtonStyleMode.TEXTUAL }).height(48).enabled(!this.isAnswering && !this.isCancelling).onClick((): void => { void this.answerPermission(o.id); })
        }, (o: LocalAcpPermissionOption): string => o.id)
        Button('取消本次请求', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(48).enabled(!this.isAnswering && !this.isCancelling).onClick((): void => { void this.answerPermission(undefined); })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.ag_bubble')).borderRadius(14).padding(13)
  }

  @Builder
  private workspaceSurface() {
    Scroll(this.workspaceScroll) {
      Column() {
        Column() {
          SymbolGlyph($r('sys.symbol.folder')).fontSize(33).fontColor([$r('app.color.ag_accent')]).margin({ bottom: 16 })
          Text('项目目录').fontSize(27).fontWeight(FontWeight.Bold).fontColor($r('app.color.ag_ink'))
          Text('/mnt/share').fontFamily('monospace').fontSize(15).copyOption(CopyOptions.InApp).fontColor($r('app.color.ag_muted')).margin({ top: 6, bottom: 24 })
          Text('文件与运行环境').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_quiet')).padding({ bottom: 5 })
          this.toolRow('沙箱文件', this.sharedRoot ? '浏览已关联的共享目录' : '等待本机共享目录就绪', $r('sys.symbol.doc_text'), (): void => {
            if (this.sharedRoot) this.openTool('shared-files');
          }, !!this.sharedRoot)
          this.toolRow('账号与模型', this.sourceLabel()+' · 官方额度与自定义服务', $r('sys.symbol.person'), ():void=>this.openTool('models'), true)
          this.toolRow('插件与 Skill', '模板、工厂和已安装的扩展', $r('sys.symbol.square_grid_2x2'), ():void=>this.openTool('extensions'), true)
          this.toolRow('应用设置', '外观与运行时偏好', $r('sys.symbol.gearshape'), (): void => { this.openTool('settings'); }, true)
          this.toolRow('终端与诊断', '仅在排查本机 Linux / CLI 时使用', $r('sys.symbol.gearshape'), ():void=>this.openTool('diagnostics'), true)
        }.width('100%').constraintSize({ maxWidth: 680 }).alignItems(HorizontalAlign.Start)
          .padding({ left: this.wide ? 32 : 20, right: this.wide ? 32 : 20, top: 24, bottom: this.wide ? this.safeBottom + 28 : this.safeBottom + 92 })
      }.width('100%').alignItems(HorizontalAlign.Center)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto).clipContent(ContentClipMode.SAFE_AREA)
  }

  @Builder
  private toolRow(title: string, meta: string, symbol: Resource, action: () => void, active: boolean) {
    Divider().color($r('app.color.ag_line'))
    if (active && this.full) {
      HdsListItemCard({ textItem: { primaryText: { text: title }, secondaryText: { text: meta } },
        cardBackgroundColor: Color.Transparent, onClick: action, accessibilityOptions: { accessibilityText: title + '，' + meta } })
    } else if (active) {
      Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL }) {
        this.toolRowBody(title, meta, symbol, true)
      }.width('100%').constraintSize({ minHeight: 68 }).padding({ left: 1, right: 2, top: 8, bottom: 8 }).clickEffect(StudioMotion.PRESS_ROW).onClick(action)
    } else {
      Column() { this.toolRowBody(title, meta, symbol, false) }
        .width('100%').constraintSize({ minHeight: 68 }).justifyContent(FlexAlign.Center)
        .padding({ left: 1, right: 2, top: 8, bottom: 8 }).accessibilityGroup(true).accessibilityText(title + '，' + meta)
    }
  }

  @Builder
  private toolRowBody(title: string, meta: string, symbol: Resource, active: boolean) {
    Row({ space: 13 }) {
      if (title === '本机终端') {
        Image($r('app.media.ag_prompt_outline')).width(20).height(20).objectFit(ImageFit.Contain).fillColor($r('app.color.ag_muted')).accessibilityLevel('no')
      } else {
        SymbolGlyph(symbol).fontSize(20).fontColor([$r('app.color.ag_muted')])
      }
      Column({ space: 4 }) {
        Text(title).fontSize(16).fontColor(active ? $r('app.color.ag_ink') : $r('app.color.ag_muted'))
        Text(meta).fontSize(13).fontColor($r('app.color.ag_muted'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (active) { SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([$r('app.color.ag_quiet')]) }
    }.width('100%')
  }

  @Builder
  private historySurface() {
    Column() {
      Column() {
        Search({ value: this.searchText, placeholder: '搜索历史对话…' }).height(48).onChange((value: string): void => { this.searchText = value; })
        Scroll(this.historyScroll) {
          Column() {
            Text('本次使用').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_quiet')).width('100%').margin({ top: 20, bottom: 8 })
            if (this.messages.some((m: LocalAgentChatMessage): boolean => m.role === 'user') && this.threadTitle(this.messages).toLowerCase().includes(this.searchText.toLowerCase())) {
              this.threadLink(this.threadTitle(this.messages), '当前对话', (): void => this.openHistory(''))
            }
            ForEach(this.threads.filter((t: AgSavedThread): boolean => t.title.toLowerCase().includes(this.searchText.toLowerCase())), (t: AgSavedThread) => {
              this.threadLink(t.title, t.source+' · 只读', (): void => this.openHistory(t.key))
            }, (t: AgSavedThread): string => t.key)
            if (this.threads.length === 0 && !this.messages.some((m: LocalAgentChatMessage): boolean => m.role === 'user')) {
              Text('还没有历史对话').fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink')).margin({ top: 25 })
              Text('发送第一条消息后，对话会出现在这里。退出应用后不保留。').fontSize(14).lineHeight(22).fontColor($r('app.color.ag_muted')).margin({ top: 7 })
            } else if (this.searchText && !this.threads.some((t: AgSavedThread): boolean => t.title.toLowerCase().includes(this.searchText.toLowerCase())) &&
              !(this.messages.some((m: LocalAgentChatMessage): boolean => m.role === 'user') && this.threadTitle(this.messages).toLowerCase().includes(this.searchText.toLowerCase()))) {
              Text('没有匹配的对话').fontSize(15).fontColor($r('app.color.ag_muted')).margin({ top: 16 })
            }
          }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: this.safeBottom + 28 })
        }.layoutWeight(1).width('100%').align(Alignment.Top)
      }.width('100%').constraintSize({ maxWidth: 680 }).height('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: this.wide ? 32 : 20, right: this.wide ? 32 : 20, top: 16 })
    }.width('100%').height('100%').alignItems(HorizontalAlign.Center)
  }

  @Builder
  private terminalSurface() {
    Column() {
      if (this.vmState === 'RUNNING') {
        Row({ space: 9 }) {
          Image($r('app.media.ag_prompt_outline')).width(19).height(19).objectFit(ImageFit.Contain).fillColor(this.terminalChromeMutedColor()).accessibilityLevel('no')
          Text('Ubuntu 24.04').fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.terminalChromeMainColor())
          Blank()
          Text('QEMU 已启动').fontSize(12).fontColor(this.terminalChromeMutedColor())
        }.width('100%').padding({ left: 17, right: 17, top: 5, bottom: 5 }).backgroundColor(this.terminalBgColor)
        this.terminalBody()
      } else {
        Scroll() {
          Column() {
            Column() {
              Image($r('app.media.ag_prompt_outline')).width(34).height(34).objectFit(ImageFit.Contain).fillColor($r('app.color.ag_accent')).accessibilityLevel('no').margin({ bottom: 15 })
              Text('Ubuntu 24.04').fontSize(27).fontWeight(FontWeight.Bold).fontColor($r('app.color.ag_ink'))
              Text('本机 Linux 终端').fontSize(15).fontColor($r('app.color.ag_muted')).margin({ top: 6, bottom: 28 })
              Divider().color($r('app.color.ag_line'))
              Text(this.vmState === 'ABNORMAL' ? '运行时未能启动' : '等待运行环境').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink')).margin({ top: 17, bottom: 6 })
              Text('虚拟机启动后，终端输出和 CLI 工具会在这里显示。').fontSize(14).lineHeight(22).fontColor($r('app.color.ag_muted'))
              Button('打开运行时管理', { buttonStyle: ButtonStyleMode.TEXTUAL }).fontSize(14).height(48).fontColor($r('app.color.ag_accent')).padding({ left: 0, right: 12 })
                .onClick((): void => { this.openTool('runtime'); })
            }.width('100%').constraintSize({ maxWidth: 680 }).alignItems(HorizontalAlign.Start)
              .padding({ left: this.wide ? 32 : 20, right: this.wide ? 32 : 20, top: 28, bottom: this.safeBottom + 28 })
          }.width('100%').alignItems(HorizontalAlign.Center)
        }.width('100%').height('100%').align(Alignment.Top)
      }
    }.width('100%').height('100%')
  }

  @Builder
  private previewTerminal() {
    Column() {
      Text('尚无终端输出').fontSize(14).fontFamily('monospace').fontColor(this.terminalChromeMutedColor())
    }.width('100%').layoutWeight(1).alignItems(HorizontalAlign.Start).padding(18).backgroundColor(this.terminalBgColor)
  }

  aboutToAppear(): void {
    this.attached = true;
    const ctx=this.getUIContext().getHostContext() as common.Context;
    if(ctx) this.studio.load(ctx).then((data):void=>{if(this.attached){this.catalog=data.items;this.profiles=data.providers;this.storeIssue='';}}).catch((_e:Error):void=>{if(this.attached)this.storeIssue='本机存储暂不可用；未覆盖已有配置。';});
    loadWorkbenchPatterns().then((p?: WorkbenchPatterns): void => {
      if (this.attached) { this.vendor = p; this.patternReady = !!p; }
    });
  }

  aboutToDisappear(): void {
    this.attached = false;
    this.promptSequence++;
    this.activeReply = ''; this.isBusy = false; this.isResponding = false; this.isCancelling = false;
    this.remoteChat.cancel(); this.draftIntent.invalidate();
    this.dismissNotice?.(); this.dismissNotice = undefined;
    const active = this.client;
    this.client = undefined;
    if (active) void active.disconnect();
  }

  private async connectLocalAgent(): Promise<void> {
    if (this.isBusy) return;
    this.isBusy = true; this.connectionIssue = false;
    this.statusText = '正在连接本机虚拟机…';
    const client = new LocalAcpClient();
    this.client = client;
    client.onStatus = (status: string): void => {
      if (this.attached && this.client === client && !this.isCancelling) this.statusText = status;
    };
    client.onPermission = (request?: LocalAcpPermissionRequest): void => {
      if (this.client !== client) return;
      if (request) this.permissionData = request;
      this.showPermission = request !== undefined;
      if (!request && this.sheetKind === 'permission') this.sheetOpen = false;
      if (request && (this.scene !== 'chat' || this.navStack.size() > 0)) {
        this.notifyAction('本机工具需要确认', '查看请求', (): void => this.openSheet('permission'));
      }
    };
    client.onDisconnected = (reason: string): void => {
      if (this.client !== client) return;
      this.isReady = false;
      this.authMethods = [];
      this.showPermission = false;
      this.sheetOpen = false; this.connectionIssue = true; this.draftIntent.invalidate();
      this.statusText = reason;
    };
    try {
      const tempDir = AppStorage.get<string>(appOption.appTempDir) ?? '';
      const info = AppStorage.get<bundleManager.BundleInfo>(appOption.bundleInfo);
      const socket = tempDir ? tempDir + LOCAL_ACP_SOCKET : '';
      await guestAction('bridge');
      const methods = await client.connect(socket, info?.versionName ?? '0.0.0');
      if (this.client !== client) return;
      this.authMethods = methods;
      this.isReady = methods.length === 0; this.officialSigned = this.isReady;
      this.statusText = this.isReady ? '本机会话已连接' : '需要登录，草稿已保留。';
      if (methods.length) { this.client=undefined; await client.disconnect(); if(this.scene==='chat'&&this.navStack.size()===0)this.officialSettings(); }
    } catch (error) {
      if (this.client !== client) return;
      this.client = undefined;
      const message = (error as Error).message || '请在账号与模型中检查官方引擎后重试。';
      this.connectionIssue = true;
      this.statusText = (this.composerText.trim() ? '连接失败，草稿已保留。' : '连接失败。') + message;
    } finally {
      this.isBusy = false;
    }
  }

  private async disconnectLocalAgent(): Promise<void> {
    const client = this.client;
    this.client = undefined;
    this.isReady = false;
    this.authMethods = [];
    this.showPermission = false;
    this.sheetOpen = false; this.connectionIssue = false; this.draftIntent.invalidate();
    this.statusText = '已断开，草稿和当前对话仍在。';
    if (client) await client.disconnect();
  }

  private async sendPrompt(): Promise<void> {
    const official=this.sourceId===OFFICIAL;const client=this.client;const profile=this.selectedProfile();const draft=this.composerText.trim();
    if(!draft || this.isBusy || (official?(!client||!this.isReady):!profile))return;
    const engine=this.sourceId;const flowId=this.activeFlow?.id;const n=this.stepPos;
    let nativePrompt=draft;
    if(official){
      let skills='';try{skills=effectiveSkills(this.catalog);}catch(e){this.statusText=(e as Error).message;return;}
      nativePrompt=(skills?'用户已启用的 Skill 说明：\n'+skills+'\n\n本轮任务：\n':'')+draft;
      if(nativePrompt.length>12000){this.statusText='草稿和已启用的 Skill 超出本机单条消息限制，请缩短或停用部分 Skill。';return;}
    }
    const context:StudioContextEntry[]=this.messages.filter((m:LocalAgentChatMessage):boolean=>(m.role==='user'||m.role==='assistant')&&m.text.trim().length>0).map((m:LocalAgentChatMessage):StudioContextEntry=>({sourceId:engine,role:m.role,content:m.text}));
    context.push({sourceId:engine,role:'user',content:draft});
    const sequence = ++this.promptSequence;
    const startedAt = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
    this.editDraft('');this.retryDraft='';this.appendMessage('user',draft);this.activeReply='';this.isBusy=true;this.isResponding=true;
    this.statusText=official?'官方 CLI 正在处理…':this.sourceLabel()+' 正在回复…';let errorText='';
    let replyState = 'failed';
    try {
      let reason='end_turn';
      if (official && client) {
        client.onText = (text: string): void => {
          if (this.isCurrentPrompt(sequence, engine) && this.client === client && this.isResponding && this.activeReply.length < 64000) {
            this.activeReply = (this.activeReply + text).slice(0, 64000);
          }
        };
        reason = await client.sendPrompt(nativePrompt);
      } else if (profile) {
        const answer = await this.remoteChat.prompt(profile, this.studio, context, this.catalog);
        if (this.isCurrentPrompt(sequence, engine)) this.activeReply = answer;
      }
      if (!this.isCurrentPrompt(sequence, engine)) return;
      if (reason === 'cancelled') {
        replyState = 'interrupted';
        this.statusText = '已停止本轮回复';
      } else if (reason !== 'end_turn') {
        replyState = 'interrupted';
        this.retryDraft = draft;
        this.statusText = '本轮回复已中断；可恢复草稿。';
      } else {
        if (!this.activeReply.trim()) throw new Error('本轮未收到文本回复');
        replyState = 'completed';
        this.statusText = '本轮完成 · ' + this.sourceLabel();
        if (flowId && this.activeFlow?.id === flowId && this.stepPos === n) this.stepDone = true;
      }
    } catch (e) {
      if (!this.isCurrentPrompt(sequence, engine)) return;
      errorText = (e as Error).message || '本轮未收到完整回复';
      const interrupted = !official && this.isCancelling && errorText === '请求已停止';
      replyState = interrupted ? 'interrupted' : 'failed';
      this.retryDraft = draft;
      this.statusText = interrupted ? '已停止；不会自动重发。' : '请求未完成；可恢复草稿。';
    } finally {
      if (this.isCurrentPrompt(sequence, engine)) {
        // 只在真实请求结束后冻结耗时；停止按钮本身不代表后端已经终止。
        const elapsedMs = Math.max(0, systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) - startedAt);
        const text = this.activeReply.trim() ? this.activeReply + (this.activeReply.length >= 64000 ? '\n[显示内容已截断]' : '') : '';
        this.appendMessage('assistant', text, { state: replyState, elapsedMs });
        if (errorText && replyState === 'failed') this.appendMessage('system', errorText);
        this.activeReply = ''; this.isBusy = false; this.isResponding = false; this.isCancelling = false;
        if (!official && !this.selectedProfile()) this.applyProfiles(this.profiles, profile?.name);
      }
    }
  }

  private async stopPrompt():Promise<void>{
    if(!this.isResponding||this.isCancelling)return;this.isCancelling=true;this.statusText='正在停止…';
    if(this.sourceId!==OFFICIAL){this.remoteChat.cancel();return;}
    const sequence = this.promptSequence; const engine = this.sourceId;
    try{await this.client?.cancelTurn();}catch(_e){if(this.isCurrentPrompt(sequence,engine)&&this.isResponding)this.isCancelling=false;}
  }

  private async answerPermission(optionId?: string): Promise<void> {
    const client = this.client;
    if (!client || this.isAnswering || this.isCancelling) return;
    this.isAnswering = true;
    try {
      await client.respondToPermission(this.permissionData.requestId, optionId);
      this.statusText = '工具权限已响应';
    } catch (error) {
      if (this.client === client) this.statusText = (error as Error).message;
    } finally {
      this.isAnswering = false;
    }
  }

  private appendMessage(role: string, text: string, reply?: LocalAgentReplyStatus): void {
    const next = this.messages.slice(-47);
    this.messageSequence += 1;
    next.push({ id: role + '-' + this.messageSequence.toString(), role, text, reply });
    this.messages = next;
    try { this.chatScroll.scrollEdge(Edge.Bottom); } catch (_error) {}
  }
}
