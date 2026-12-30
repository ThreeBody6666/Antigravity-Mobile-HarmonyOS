import { LengthMetrics, SymbolGlyphModifier } from '@kit.ArkUI';
import { HdsSideBar, HdsSideMenu, HdsSideMenuMainItem, HdsActionBar, ActionBarButton, HdsSnackBar, SnackBarOperationType } from '@kit.UIDesignKit';
import type { RailSpec, MenuSpec, BarSpec, WorkbenchPatterns } from './WorkbenchPatterns';

@Builder
function rail(p: RailSpec) {
  HdsSideBar({ isShowSideBar: p.wide, autoHide: false, isSideBarBlur: true, swipeEnabled: false,
    sideBarContainerType: SideBarContainerType.Embed, sideBarWidth: 228, minSideBarWidth: 216, maxSideBarWidth: 252,
    minContentWidth: p.wide ? 370 : 0, contentColor: Color.Transparent, sideBarColor: $r('app.color.ag_rail'),
    sideBarPanelBuilder: p.panel, contentPanelBuilder: p.body }).width('100%').height('100%')
}

function entries(): HdsSideMenuMainItem[] {
  return [
    new HdsSideMenuMainItem({ itemId: 'home', label: '首页', symbol: new SymbolGlyphModifier($r('sys.symbol.house')) }),
    new HdsSideMenuMainItem({ itemId: 'chat', label: '智能体', symbol: new SymbolGlyphModifier($r('sys.symbol.text_bubble_left_2')) }),
    new HdsSideMenuMainItem({ itemId: 'workspace', label: '工作区', symbol: new SymbolGlyphModifier($r('sys.symbol.folder')) }),
    new HdsSideMenuMainItem({ itemId: 'terminal', label: '终端', icon: $r('app.media.ag_prompt_outline') }),
    new HdsSideMenuMainItem({ itemId: 'history', label: '历史对话', symbol: new SymbolGlyphModifier($r('sys.symbol.clock')) }) ];
}

@Builder
function menu(p: MenuSpec) {
  HdsSideMenu({ items: entries(), selectedIndex: p.index, $selectedIndex: p.pick, maxItemTextLines: 2 })
}

@Builder
function bar(p: BarSpec) {
  HdsActionBar({ isExpand: true, primaryButtonBuilder: p.primary, primaryButtonBuilderWidth: LengthMetrics.vp(114),
    startButtons: [new ActionBarButton({ baseIcon: $r('sys.symbol.person'), accessibilityText: '账号与模型', hoverTips: '切换模型来源', onClick: p.workspace })] }).width('100%')
}

function notice(context: UIContext, title: string, label: string, action: () => void): () => void {
  const snack = new HdsSnackBar(context);
  snack.show({}, { title }, { operationType: SnackBarOperationType.TEXT_WITH_CLOSE, content: label,
    onContentClick: (): void => { snack.dismiss(); action(); } }, { duration: 3500 });
  return (): void => snack.dismiss();
}

export const patterns: WorkbenchPatterns = { rail: wrapBuilder(rail), menu: wrapBuilder(menu), bar: wrapBuilder(bar), notice };
