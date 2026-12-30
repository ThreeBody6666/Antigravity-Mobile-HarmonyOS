import { StudioItem, StudioStep, STUDIO_LAYOUT, checkItem } from '../model/StudioCatalog';
import { studioId } from '../lib/StudioStore';
import { StudioMotion } from '../model/StudioMotion';
@Component
export struct ExtensionFactory {
  seed?:StudioItem;
  existing:boolean=false;
  kind:string='workflow';
  onSave:(item:StudioItem)=>Promise<void>=async(_x:StudioItem):Promise<void>=>{};
  onExport:(item:StudioItem)=>Promise<boolean>=async(_x:StudioItem):Promise<boolean>=>false;
  onDelete:(item:StudioItem)=>Promise<void>=async(_x:StudioItem):Promise<void>=>{};
  onDone:()=>void=():void=>{};
  @State private titleValue:string='';@State private summary:string='';@State private steps:StudioStep[]=[];
  @State private busy:boolean=false;@State private note:string='';@State private failed:boolean=false;@State private rev:number=0;
  @StorageProp('agSafeBottom') safeBottom: number = 0;
  private extId:string='';
  private isSkill():boolean{return (this.seed?.kind??this.kind)==='skill';}
  aboutToAppear():void{const x=this.seed;this.extId=x?.id??studioId('ext');this.titleValue=x?.name??'';this.summary=x?.summary??'';this.steps=x?x.steps.map((s:StudioStep):StudioStep=>({title:s.title,instruction:s.instruction})):this.kind==='workflow'?[{title:'梳理需求',instruction:''},{title:'形成结果',instruction:''}]:[{title:'使用说明',instruction:''}];}
  private value():StudioItem{return checkItem({id:this.extId,kind:this.seed?.kind??this.kind,name:this.titleValue,summary:this.summary,enabled:this.seed?.enabled??false,steps:this.steps});}
  private update(i:number,field:string,value:string):void{const next=this.steps.slice();const old=next[i];if(!old)return;next[i]={title:field==='title'?value:old.title,instruction:field==='instruction'?value:old.instruction};this.steps=next;}
  private move(i:number):void{if(i<1)return;const items=this.steps.slice();const tmp=items[i-1];items[i-1]=items[i];items[i]=tmp;this.steps=items;this.rev++;}
  private drop(i:number):void{this.steps=this.steps.filter((_s:StudioStep,j:number):boolean=>j!==i);this.rev++;}
  private add():void{const s:StudioStep={title:'步骤 '+(this.steps.length+1),instruction:''};this.steps=this.steps.concat([s]);this.rev++;}
  private async act(action:string):Promise<void>{
    if(this.busy)return;this.busy=true;this.note='';this.failed=false;
    try{
      if(action==='save'){await this.onSave(this.value());this.onDone();}
      else if(action==='export'){this.note=await this.onExport(this.value())?'已导出，可在其他设备继续使用。':'已取消导出。';}
      else if(action==='delete'&&this.seed){
        let confirmed=false;
        try{const d=await this.getUIContext().getPromptAction().showDialog({title:'删除这个扩展？',message:'仅移除本机安装记录，已导出的文件保留。',buttons:[{text:'保留',color:$r('app.color.ag_muted')},{text:'删除',color:$r('app.color.ag_danger')}]});confirmed=d.index===1;}catch(_cancelled){confirmed=false;}
        if(confirmed){await this.onDelete(this.seed);this.onDone();}
      }
    }catch(e){this.failed=true;this.note=(e as Error).message;}
    finally{this.busy=false;}
  }
  @Builder private label(x:string){Text(x).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_muted')).margin({top:4})}
  build(){Scroll(){Column(){Column({space:12}){
    Column({space:6}){
      Text(this.isSkill()?'Skill 说明书':'工作流插件').fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.ag_ink'))
      Text(this.isSkill()?'启用后随你主动发送的对话一起使用。':'每一步先进入草稿，由你检查后发送；不会在后台自行运行。').fontSize(14).lineHeight(21).fontColor($r('app.color.ag_muted'))
    }.width('100%').alignItems(HorizontalAlign.Start).padding({left:4,bottom:2})
    Column({space:8}){
      this.label('名称')
      TextInput({text:this.titleValue,placeholder:'例：发布说明审校'}).height(STUDIO_LAYOUT.touch).maxLength(60).accessibilityText('扩展名称')
        .fontColor($r('app.color.ag_ink')).placeholderColor($r('app.color.ag_quiet')).backgroundColor($r('app.color.ag_canvas'))
        .border({width:1,color:$r('app.color.ag_line'),radius:12}).onChange((s:string):void=>{this.titleValue=s;})
      this.label('适用场景')
      TextInput({text:this.summary,placeholder:'什么时候使用这个扩展？'}).height(STUDIO_LAYOUT.touch).maxLength(320).accessibilityText('适用场景')
        .fontColor($r('app.color.ag_ink')).placeholderColor($r('app.color.ag_quiet')).backgroundColor($r('app.color.ag_canvas'))
        .border({width:1,color:$r('app.color.ag_line'),radius:12}).onChange((s:string):void=>{this.summary=s;})
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(18)
      .backgroundColor($r('app.color.ag_sheet')).border({width:1,color:$r('app.color.ag_line')})
    if(!this.isSkill()){Text('共 '+this.steps.length.toString()+' 步（2–8 步）· 步骤文本里的 {{input}} 会替换成你提供的任务材料').fontSize(13).lineHeight(20).fontColor($r('app.color.ag_quiet')).padding({left:4})}
    ForEach(this.steps, (step:StudioStep,i:number)=>{
      Column({space:8}){
        Row(){
          Text(this.isSkill()?'详细说明':'步骤 '+(i+1)).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.ag_ink'))
          Blank()
          if(this.steps.length>1&&i>0){Button('上移',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(STUDIO_LAYOUT.compactTouch).clickEffect(StudioMotion.PRESS_PILL).accessibilityText('把第 '+(i+1)+' 步上移').onClick(():void=>this.move(i)) }
          if(this.steps.length>2){Button('移除',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(STUDIO_LAYOUT.compactTouch).fontColor($r('app.color.ag_danger')).clickEffect(StudioMotion.PRESS_PILL).accessibilityText('移除第 '+(i+1)+' 步').onClick(():void=>{this.drop(i);})}
        }.width('100%')
        if(!this.isSkill()){
          TextInput({text:step.title,placeholder:'步骤名称'}).height(STUDIO_LAYOUT.touch).maxLength(80).accessibilityText('第 '+(i+1)+' 步名称')
            .fontColor($r('app.color.ag_ink')).placeholderColor($r('app.color.ag_quiet')).backgroundColor($r('app.color.ag_canvas'))
            .border({width:1,color:$r('app.color.ag_line'),radius:12}).onChange((v:string):void=>this.update(i,'title',v))
        }
        TextArea({text:step.instruction,placeholder:'写下要求；工作流可用 {{input}} 引用任务材料。'}).height(104).maxLength(3600).accessibilityText(this.isSkill()?'Skill 详细说明':'第 '+(i+1)+' 步说明')
          .fontColor($r('app.color.ag_ink')).placeholderColor($r('app.color.ag_quiet')).backgroundColor($r('app.color.ag_canvas'))
          .border({width:1,color:$r('app.color.ag_line'),radius:12}).onChange((v:string):void=>this.update(i,'instruction',v))
      }.width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(18)
        .backgroundColor($r('app.color.ag_sheet')).border({width:1,color:$r('app.color.ag_line')})
    },(_step:StudioStep,i:number):string=>this.extId+'-'+this.rev.toString()+'-'+i.toString())
    if(!this.isSkill()&&this.steps.length<8){Button('添加步骤',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(STUDIO_LAYOUT.touch).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{this.add();})}
    if(this.note){Text(this.note).fontSize(13).lineHeight(20).fontColor(this.failed?$r('app.color.ag_danger'):$r('app.color.ag_muted'))}
    Flex({wrap:FlexWrap.Wrap}){
      Button('保存到我的扩展',{buttonStyle:ButtonStyleMode.EMPHASIZED}).height(STUDIO_LAYOUT.touch).enabled(!this.busy).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.act('save');})
      Button('导出文件',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(STUDIO_LAYOUT.touch).enabled(!this.busy).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.act('export');})
      if(this.existing){Button('删除',{buttonStyle:ButtonStyleMode.TEXTUAL}).height(STUDIO_LAYOUT.touch).fontColor($r('app.color.ag_danger')).enabled(!this.busy).clickEffect(StudioMotion.PRESS_PILL).onClick(():void=>{void this.act('delete');})}
    }
  }.width('100%').constraintSize({maxWidth:STUDIO_LAYOUT.formMaxWidth}).alignItems(HorizontalAlign.Start).padding({left:20,right:20,top:16,bottom:this.safeBottom+28})}.width('100%').alignItems(HorizontalAlign.Center)}.width('100%').height('100%').align(Alignment.Top)}
}
