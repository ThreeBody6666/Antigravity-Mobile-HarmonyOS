import EmulatorManagementContent from '../components/EmulatorManagementContent'

@Entry
@Component
export struct EmulatorManagementPage {
  build() {
    Column() {
      EmulatorManagementContent()
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.ag_canvas'))
  }
}