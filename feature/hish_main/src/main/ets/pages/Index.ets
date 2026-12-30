import { LocalAgentPanel } from '../components/LocalAgentPanel';
import WebTerminal from '../components/WebTerminal';

@Component
export struct Index {
  @Builder
  private guestTerminal() {
    WebTerminal({ virtKeyEnabled: true }).layoutWeight(1)
  }

  build() {
    Column() {
      LocalAgentPanel({ terminalBody: (): void => { this.guestTerminal(); } })
    }.width('100%').height('100%')
  }
}
