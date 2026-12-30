import { Index as MainPage } from 'hish_main';

@Entry
@Component
struct Index {
  onPageShow(): void { AppStorage.setOrCreate('agWorkbenchVisible', true); }
  onPageHide(): void { AppStorage.setOrCreate('agWorkbenchVisible', false); }

  build() {
    Column() {
      MainPage()
    }.width('100%').height('100%')
  }
}
