import { StudioProvider, checkProvider } from '../model/StudioCatalog';
import { ProviderChat } from '../lib/ProviderChat';
import { StudioStore, studioId } from '../lib/StudioStore';
import { StudioMotion } from '../model/StudioMotion';

@Component
export struct ProviderEditor {
  existing?:StudioProvider;
  store:StudioStore=new StudioStore();
  onSaved:(profiles:StudioProvider[])=>void=(_l:StudioProvider[]):void=>{};
  onDeleted:(profiles:StudioProvider[])=>void=(_l:StudioProvider[]):void=>{};
  onDone:()=>void=():void=>{};
  @State private name:string='';@State private base:string='';@State private model:string='';@State private secretText:string='';
  @State private ids:string[]=[];@State private status:string='';@State private busy:boolean=false;
  @StorageProp('agSafeBottom') safeBottom: number = 0;
  private transport:ProviderChat=new ProviderChat();private active:boolean=true;
  aboutToAppear():void{this.active=true;if(this.existing){this.name=this.existing.name;this.base=this.existing.base;this.model=this.existing.model;}}
  aboutToDisappear():void{this.active=false;this.secretText='';this.transport.cancel();}
  // 真正的服务 ID 由 StudioStore 决定：地址不变沿用旧 ID，地址改变则生成新 ID。
  private value(test:boolean):StudioProvider {return checkProvider({id:studioId('provider'),name:this.name.trim()||(test?'模型服务':''),base:this.base,model:this.model.trim()||(test?'manual':'')});}
  private async probe():Promise<void>{if(this.busy)return;this.busy=true;this.status='正在向所填服务读取 /models；不发送聊天内容。';this.ids=[];
    try{const p=this.value(true);const list=await this.transport.list(p,this.store,this.secretText);if(this.active){this.ids=list.slice(0,20);this.status='成功读取 '+list.length+' 个模型。可点选或手动填写。';}}
    catch(e){if(this.active)this.status=(e as Error).message;}finally{if(this.active)this.busy=false;}}
  private async save():Promise<void>{if(this.busy)return;this.busy=true;try{const list=await this.store.saveProvider(this.value(false),this.secretText,this.existing);this.secretText='';this.onSaved(list);if(this.active)this.onDone();}catch(e){if(this.active)this.status='保存失败：'+(e as Error).message;}finally{if(this.active)this.busy=false;}}
  private async remove():Promise<void>{if(this.busy||!this.existing)return;try{const r=await this.getUIContext().getPromptAction().showDialog({title:'移除模型服务？',message:'同时移除本设备保存的该服务密钥。',buttons:[{text:'保留',color:$r('app.color.ag_muted')},{text:'移除',color:$r('app.color.ag_danger')}]});if(r.index!==1||!this.active)return;this.busy=true;this.secretText='';const list=await this.store.deleteProvider(this.existing);this.onDeleted(list);if(this.active)this.onDone();}catch(e){this.status=(e as Error).message;}finally{this.busy=false;}}
  @Builder private label(s:string){Text(s).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_muted')).margin({top:6})}
  build(){Scroll(){Column(){Column({space:12}){
    Column({space:6}){
      Text('OpenAI 兼容服务').fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.ag_ink'))
      Text('由所填服务独立计费。仅在你发送后提交本服务的对话，不读取 Google 凭据或工作区文件。').fontSize(14).lineHeight(22).fontColor($r('app.color.ag_muted'))
    }.width('100%').alignItems(HorizontalAlign.Start).padding({left:4,bottom:2})
    Column({space:8}){
      this.label('名称')
      TextInput({text:this.name,placeholder:'例如：我的模型服务'}).height(44).maxLength(40).enabled(!this.busy)
        .fontColor($r('app.color.ag_ink')).placeholderColor($r('app.color.ag_quiet')).backgroundColor($r('app.color.ag_canvas'))
        .border({width:1,color:$r('app.color.ag_line'),radius:12}).onChange((v:string):void=>{this.name=v;})
      this.label('Base URL · HTTPS')
      TextInput({text:this.base,placeholder:'https://服务地址/v1'}).height(44).maxLength(320).enabled(!this.busy)
        .fontColor($r('app.color.ag_ink')).placeholderColor($r('app.color.ag_quiet')).backgroundColor($r('app.color.ag_canvas'))
        .border({width:1,color:$r('app.color.ag_line'),radius:12}).onChange((v:string):void=>{this.base=v;this.ids=[];})
      this.label('API Key · 仅当前设备')
      TextInput({text:this.secretText,placeholder:this.existing?'同一地址留空使用已存密钥':'输入服务 API Key'}).height(44).type(InputType.Password).enableAutoFill(false).maxLength(4096).enabled(!this.busy)
        .fontColor($r('app.color.ag_ink')).placeholderColor($r('app.color.ag_quiet')).backgroundColor($r('app.color.ag_canvas'))
        .border({width:1,color:$r('app.color.ag_line'),radius:12}).onChange((v:string):void=>{this.secretText=v;})
      this.label('模型 ID')
      TextInput({text:this.model,placeholder:'填服务端实际提供的模型 ID'}).height(44).maxLength(160).enabled(!this.busy)
        .fontColor($r('app.color.ag_ink')).placeholderColor($r('app.color.ag_quiet')).backgroundColor($r('app.color.ag_canvas'))
        .border({width:1,color:$r('app.color.ag_line'),radius:12}).onChange((v:string):void=>{this.model=v;})
      Button('获取模型列表',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(44).enabled(!this.busy&&!!this.base.trim()).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.probe();})
      if(this.ids.length){
        Flex({wrap:FlexWrap.Wrap}){
          ForEach(this.ids,(id:string)=>{
            Button(id,{type:ButtonType.Capsule,buttonStyle:ButtonStyleMode.NORMAL}).height(34).fontSize(12)
              .fontColor($r('app.color.ag_ink')).backgroundColor($r('app.color.ag_canvas')).border({width:1,color:$r('app.color.ag_line'),radius:17})
              .margin({right:6,bottom:6}).padding({left:12,right:12}).enabled(!this.busy).clickEffect(StudioMotion.PRESS_PILL)
              .onClick(():void=>{this.model=id;})
          },(id:string):string=>id)
        }.width('100%')
      }
      if(this.status){Text(this.status).fontSize(13).lineHeight(20).fontColor($r('app.color.ag_muted'))}
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(18)
      .backgroundColor($r('app.color.ag_sheet')).border({width:1,color:$r('app.color.ag_line')})
    Row({space:10}){
      Button('保存模型服务',{buttonStyle:ButtonStyleMode.EMPHASIZED}).height(46).enabled(!this.busy&&!!this.name.trim()&&!!this.model.trim()&&!!this.base.trim()).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.save();})
      if(this.existing){Button('移除',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(46).fontColor($r('app.color.ag_danger')).enabled(!this.busy).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.remove();})}
    }
  }.width('100%').constraintSize({maxWidth:650}).alignItems(HorizontalAlign.Start).padding({left:20,right:20,top:16,bottom:this.safeBottom+28})}.width('100%').alignItems(HorizontalAlign.Center)}.height('100%').width('100%').align(Alignment.Top)}
}
