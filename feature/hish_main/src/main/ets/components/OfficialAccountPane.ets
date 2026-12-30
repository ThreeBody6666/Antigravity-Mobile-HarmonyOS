import { common } from '@kit.AbilityKit';
import { guestAction, GuestReply, officialCode, officialLoginUrl, officialTerminal, verifiedOfficialSession } from '../lib/OfficialGuest';
import { StudioMotion } from '../model/StudioMotion';

@Component
export struct OfficialAccountPane {
  @Link prepared:boolean;
  @Link signedIn:boolean;
  onUse:()=>void=():void=>{};
  // Contract with the panel owner. false: disconnect the persistent ACP client and clear the signed flag,
  // or reject while a turn is busy. true: tear down any existing client, attach a new LocalAcpClient and
  // session/new on the existing bridge, and resolve true only when actually attached and authenticated.
  // The default resolves false, so an unwired panel can never fake a signed-in state.
  onSessionChange:(reconnect:boolean)=>Promise<boolean>=async(reconnect:boolean):Promise<boolean>=>false;
  @StorageLink('agStudioAuthTicket') @Watch('ticketChanged') ticket:string='';
  @StorageLink('agStudioAuthVerb') verb:string='';
  @StorageLink('agStudioAuthPausedTicket') pausedTicket:string='';
  @StorageProp('agSafeBottom') safeBottom: number = 0;
  @State private doing:boolean=false;
  @State private message:string='';
  @State private url:string='';
  @State private code:string='';
  @State private quota:string='';
  @State private source:string='';
  @State private updated:string='';
  private live:boolean=false;
  private epoch:number=0;
  private timer:number=-1;
  private misses:number=0;

  aboutToAppear():void {
    this.live=true;this.doing=false;
    if(this.ticket)this.ticketChanged();else void this.probe();
  }
  aboutToDisappear():void {
    this.live=false;this.epoch++;clearTimeout(this.timer);this.code='';this.url='';
  }

  private schedule(epoch:number):void {
    clearTimeout(this.timer);
    if(this.live&&this.ticket&&this.pausedTicket!==this.ticket&&epoch===this.epoch)this.timer=setTimeout(():void=>{void this.poll(epoch);},1300);
  }
  private ticketChanged():void {
    clearTimeout(this.timer);this.misses=0;this.url='';this.code='';
    if(this.pausedTicket!==this.ticket)this.pausedTicket='';
    if(!this.live||!this.ticket)return;
    if(this.pausedTicket===this.ticket)this.message='状态查询已暂停；可重试状态查询或取消本次操作。';
    else this.schedule(this.epoch);
  }
  private retainTicket(ticket:string,verb:string,expected:string):boolean {
    // 旧页面可能已销毁，直接比较共享值；不能让迟到响应覆盖另一张票据。
    const current=AppStorage.get<string>('agStudioAuthTicket')??'';
    if(current!==expected&&current!==ticket)return false;
    AppStorage.setOrCreate('agStudioAuthVerb',verb);
    if(current!==ticket){
      AppStorage.setOrCreate('agStudioAuthPausedTicket','');
      // 先发布动作，再发布票据，让新页面的监听能接续查询。
      AppStorage.setOrCreate('agStudioAuthTicket',ticket);
    }
    return true;
  }
  private async retryPoll():Promise<void> {
    if(!this.live||this.doing||!this.ticket)return;
    this.pausedTicket='';this.misses=0;clearTimeout(this.timer);
    this.message='正在重新查询本次操作…';
    await this.poll(this.epoch);
  }

  // Detection only. Nothing is installed unless the user presses the explicit prepare action.
  private async probe():Promise<void> {
    if(this.doing||!this.live)return;
    const epoch=this.epoch;this.doing=true;
    try{
      const r=await guestAction('runtime');
      if(!this.live||epoch!==this.epoch||this.ticket)return;
      if(r.state==='available'){this.prepared=true;this.message='已检测到本机官方 CLI。';}
      else if(r.state==='missing'){this.message='尚未准备 Google 官方引擎。';}
      else{this.message='Guest 未运行；点击“准备官方引擎”将启动它并安装官方 CLI。';}
    }catch(e){if(this.live&&epoch===this.epoch&&!this.ticket)this.message=(e as Error).message;}
    finally{if(this.live&&epoch===this.epoch){this.doing=false;this.schedule(epoch);}}
  }

  private async finishLogin():Promise<void> {
    const epoch=this.epoch;
    this.message='终端登录已结束，正在核验新的 ACP 会话…';
    let verdict:GuestReply;
    try{verdict=await verifiedOfficialSession(async():Promise<boolean>=>this.onSessionChange(true));}
    catch(e){if(this.live&&epoch===this.epoch)this.message=(e as Error).message;return;}
    if(!this.live||epoch!==this.epoch)return;
    this.message=verdict.message;
    // A guest exit code of 0 alone never marks the user signed in; only the fresh ACP session can.
    if(verdict.state==='authenticated'){this.signedIn=true;this.prepared=true;this.quota='';this.source='';this.updated='';}
  }
  private async finishLogout():Promise<void> {
    const epoch=this.epoch;
    let done:boolean=false;
    try{done=await this.onSessionChange(false);}
    catch(e){if(this.live&&epoch===this.epoch)this.message=(e as Error).message;return;}
    if(!this.live||epoch!==this.epoch)return;
    if(done){this.signedIn=false;this.quota='';this.source='';this.updated='';this.message='已退出：本机 ACP 客户端已断开。';}
    else{this.message='官方 CLI 已退出登录，但本机会话正忙，ACP 客户端尚未断开；请稍后重试。';}
  }

  private async consume(r:GuestReply):Promise<void> {
    const terminal=officialTerminal(r.state);
    // 终态只能认领一次自己的共享票据，不能清理后来的操作或重复核验会话。
    if(terminal&&(!r.ticket||AppStorage.get<string>('agStudioAuthTicket')!==r.ticket))return;
    this.message=r.message;
    if(r.state==='browser'&&r.url&&officialLoginUrl(r.url)){
      // 同一授权页的轮询保留输入；链接换代或重新显示授权页时清除旧码。
      if(this.url!==r.url)this.code='';
      this.url=r.url;
    }
    if(r.state==='checking'){this.code='';this.url='';}
    if(r.state==='quota'||r.state==='unavailable'){
      this.source=r.source??'';
      this.updated=new Date((r.at??0)*1000).toLocaleString();
      this.quota=r.state==='quota'?(r.quota??''):'';
    }
    if(!terminal)return;
    this.verb='';this.pausedTicket='';this.ticket='';this.url='';this.code='';clearTimeout(this.timer);
    if(r.state==='cached')await this.finishLogin();
    if(r.state==='signedOut')await this.finishLogout();
  }

  private async poll(epoch:number):Promise<void> {
    if(!this.ticket||epoch!==this.epoch||!this.live||this.pausedTicket===this.ticket)return;
    // 监听可能在 probe 或 run 等待时触发；忙碌只推迟查询，不能丢掉接续点。
    if(this.doing){this.schedule(epoch);return;}
    this.doing=true;
    const id=this.ticket;
    try{
      const r=await guestAction('poll',id);
      if(!this.live||epoch!==this.epoch||id!==this.ticket)return;
      this.misses=0;
      await this.consume(r);
    }catch(e){
      if(!this.live||epoch!==this.epoch||id!==this.ticket)return;
      this.misses++;
      // 通道失败不能证明 Guest 操作已结束；保留票据供手动查询或取消。
      if(this.misses>=3){this.pausedTicket=id;this.message='状态查询已暂停；本次操作仍可重试查询或取消。'+(e as Error).message;}
    }finally{
      if(this.live&&epoch===this.epoch){this.doing=false;this.schedule(epoch);}
    }
  }

  private async run(action:string):Promise<void> {
    if(this.doing||!this.live)return;
    if(action==='prepare'){
      try{
        const c=await this.getUIContext().getPromptAction().showDialog({title:'准备 Google 官方引擎？',message:'将启动此设备内的 Ubuntu；缺少时从系统软件源安装依赖，并从 antigravity.google 下载官方 CLI。第三方模型不需要这一步。',buttons:[{text:'取消',color:$r('app.color.ag_muted')},{text:'准备引擎',primary:true,color:$r('app.color.ag_accent')}]});
        if(c.index!==1)return;
      }catch(_e){return;}
    }
    if(!this.live||this.doing)return;
    const starting=['login','usage','logout'].includes(action);
    const expected=AppStorage.get<string>('agStudioAuthTicket')??'';
    if(starting&&expected){this.message='本次账号操作仍在进行，请先继续查询或取消。';return;}
    if(starting&&!this.prepared){this.message='请先准备本机官方引擎。';return;}
    let input='';
    if(action==='code'){
      if(this.verb!=='login'||!this.ticket){this.message='本次登录已结束，请重新发起登录。';return;}
      if(!officialLoginUrl(this.url)){this.message='没有可用的官方授权链接，请重新发起登录。';return;}
      input=this.code.trim();
      if(!officialCode(input)){this.message='一次性授权码格式不正确。';return;}
    }
    const id=(action==='code'||action==='cancel')?this.ticket:'';
    const epoch=++this.epoch;clearTimeout(this.timer);this.doing=true;
    this.misses=0;
    if(action==='code'&&this.pausedTicket===id)this.pausedTicket='';
    // 新登录操作独立于上一次授权，即使官方再次返回相同链接也不能沿用旧码。
    if(action==='login'){this.url='';this.code='';}
    this.message=action==='prepare'?'正在准备本机环境，首次下载可能需要数分钟…':action==='login'?'正在请求 Google 官方授权链接…':action==='usage'?'正在请求官方额度面板…':action==='logout'?'正在请求官方 CLI 退出登录…':action==='code'?'已向官方 CLI 提交一次，等待结果…':'正在处理…';
    // Clear the field before the call: a submission that fails must never be replayed.
    if(action==='code')this.code='';
    try{
      const r=await guestAction(action,id,input);
      // 完成状态直接写共享存储，离页后不再依赖旧组件的 Link。
      if(action==='prepare'&&r.state==='available')AppStorage.setOrCreate('agStudioOfficialPrepared',true);
      // 请求返回前离页也要留下票据；终态由当前页面查询后完成会话核验。
      if(starting&&r.ticket&&!this.retainTicket(r.ticket,action,expected))return;
      if(!this.live||epoch!==this.epoch||(id&&id!==this.ticket))return;
      await this.consume(r);
    }catch(e){
      const replaced=starting&&((AppStorage.get<string>('agStudioAuthTicket')??'')!==expected);
      if(this.live&&epoch===this.epoch&&!replaced)this.message=(e as Error).message;
    }
    finally{if(this.live&&epoch===this.epoch){this.doing=false;this.schedule(epoch);}}
  }

  private async openGoogle():Promise<void> {
    const link=this.url;if(!officialLoginUrl(link))return;
    try{const ctx=this.getUIContext().getHostContext() as common.UIAbilityContext;await ctx.startAbility({action:'ohos.want.action.viewData',uri:link,entities:['entity.system.browsable']});}
    catch(_e){this.message='系统浏览器未打开。请检查浏览器设置，或取消后重新发起授权。';}
  }

  @Builder private cardHeader(title:string,desc:string,badge?:string){
    Column({space:5}) {
      Row({space:8}) {
        Text(title).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink')).layoutWeight(1)
        if(badge){
          Text(badge).fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_accent'))
            .padding({left:8,right:8,top:3,bottom:3}).borderRadius(10).backgroundColor($r('app.color.ag_select'))
        }
      }.width('100%')
      Text(desc).fontSize(14).lineHeight(21).fontColor($r('app.color.ag_muted'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  build(){
    Scroll(){
      Column() {
        Column({space:12}) {
          Column({space:6}) {
            Text('Google 官方账号').fontSize(26).fontWeight(FontWeight.Bold).fontColor($r('app.color.ag_ink'))
            Text('模型调用由本机 Antigravity CLI 发起，使用该 Google 账号自身的权限与额度。').fontSize(14).lineHeight(22).fontColor($r('app.color.ag_muted'))
          }.width('100%').alignItems(HorizontalAlign.Start).padding({left:4,bottom:4})
          Column({space:10}) {
            this.cardHeader('1 · 本机引擎',this.prepared?'已准备本机 CLI；无需打开终端。':'点击准备即可，不需要输入任何终端命令。',this.prepared?'已就绪':undefined)
            Button(this.prepared?'检查并修复引擎':'准备官方引擎',{buttonStyle:ButtonStyleMode.NORMAL}).height(46).enabled(!this.doing&&!this.ticket).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.run('prepare');})
          }.width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(18)
            .backgroundColor($r('app.color.ag_sheet')).border({width:1,color:$r('app.color.ag_line')})
          Column({space:10}) {
            this.cardHeader('2 · Google 登录',this.signedIn?'本次已由官方 CLI 确认授权或会话就绪。':'在系统浏览器的 Google 官方页面完成登录；应用不询问 Google 密码。已有授权可直接尝试对话。',this.signedIn?'已授权':undefined)
            if(!this.ticket){Button('使用 Google 登录',{buttonStyle:ButtonStyleMode.EMPHASIZED}).height(46).enabled(this.prepared&&!this.doing).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.run('login');})}
            if(this.ticket&&this.verb==='login'&&this.url){
              Button('打开 Google 官方授权页',{buttonStyle:ButtonStyleMode.EMPHASIZED}).height(46).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.openGoogle();})
              TextInput({text:this.code,placeholder:'粘贴浏览器返回的一次性授权码'}).type(InputType.Password).enableAutoFill(false).maxLength(512).height(46)
                .fontColor($r('app.color.ag_ink')).placeholderColor($r('app.color.ag_quiet')).backgroundColor($r('app.color.ag_canvas'))
                .border({width:1,color:$r('app.color.ag_line'),radius:12}).onChange((x:string):void=>{this.code=x;})
              Button('完成授权',{buttonStyle:ButtonStyleMode.NORMAL}).height(46).enabled(!this.doing&&this.code.trim().length>=4).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.run('code');})
            }
            if(this.ticket&&this.pausedTicket===this.ticket){Button('重试状态查询',{buttonStyle:ButtonStyleMode.NORMAL}).height(46).enabled(!this.doing).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.retryPoll();})}
            if(this.ticket){Button('取消本次操作',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(44).enabled(!this.doing).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.run('cancel');})}
            if(this.message){Text(this.message).fontSize(13).lineHeight(20).fontColor($r('app.color.ag_muted')).width('100%')}
          }.width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(18)
            .backgroundColor($r('app.color.ag_sheet')).border({width:1,color:$r('app.color.ag_line')})
          Column({space:10}) {
            this.cardHeader('3 · 官方模型额度',this.updated?'来源 '+this.source+' · 读取时间 '+this.updated:'来源为官方 CLI 的 /usage，不把本地消息数或第三方账单当余额。')
            if(this.quota){
              Text(this.quota).fontSize(13).fontFamily('monospace').copyOption(CopyOptions.InApp).fontColor($r('app.color.ag_ink'))
                .width('100%').padding(12).borderRadius(12).backgroundColor($r('app.color.ag_canvas')).border({width:1,color:$r('app.color.ag_line')})
            }
            Row({space:8}) {
              Button('刷新官方额度',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(44).enabled(this.prepared&&this.signedIn&&!this.ticket&&!this.doing).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.run('usage');})
              Button('退出 Google 账号',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(44).enabled(this.prepared&&this.signedIn&&!this.ticket&&!this.doing).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.run('logout');})
            }
            Button('用官方 CLI 开始对话',{buttonStyle:ButtonStyleMode.EMPHASIZED}).height(46).enabled(this.prepared&&!this.doing&&!this.ticket).clickEffect(StudioMotion.PRESS_PILL).onClick(this.onUse)
          }.width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(18)
            .backgroundColor($r('app.color.ag_sheet')).border({width:1,color:$r('app.color.ag_line')})
        }.constraintSize({maxWidth:680}).width('100%').alignItems(HorizontalAlign.Start).padding({left:20,right:20,top:16,bottom:this.safeBottom+28})
      }.width('100%').alignItems(HorizontalAlign.Center)
    }.width('100%').height('100%').align(Alignment.Top)
  }
}
