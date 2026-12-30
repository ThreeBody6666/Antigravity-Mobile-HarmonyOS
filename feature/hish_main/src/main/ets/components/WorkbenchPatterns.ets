export interface RailSpec {
  wide: boolean;
  panel: CustomBuilder;
  body: CustomBuilder;
}
export interface MenuSpec {
  index: number;
  pick: (index: number) => void;
}
export interface BarSpec {
  primary: CustomBuilder;
  workspace: () => void;
}
export interface WorkbenchPatterns {
  rail: WrappedBuilder<[RailSpec]>;
  menu: WrappedBuilder<[MenuSpec]>;
  bar: WrappedBuilder<[BarSpec]>;
  notice: (context: UIContext, title: string, label: string, action: () => void) => () => void;
}
let pending: Promise<WorkbenchPatterns | undefined> | undefined = undefined;

/** Pattern widgets live in a separate system HSP. A runtime without that package must still load the main page. */
export function loadWorkbenchPatterns(): Promise<WorkbenchPatterns | undefined> {
  if (!canIUse('SystemCapability.UIDesign.HDSPattern.Standard')) return Promise.resolve(undefined);
  if (!pending) {
    pending = import('./WorkbenchPatternImpl').then((module): WorkbenchPatterns => module.patterns)
      .catch((_error: Error): undefined => undefined);
  }
  return pending;
}
