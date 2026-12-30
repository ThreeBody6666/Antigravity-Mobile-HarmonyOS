import RootfsManagementContent from '../components/RootfsManagementContent'

@Entry
@Component
export struct RootfsManagement {
  build() {
    Column() {
      RootfsManagementContent({ toolBar: true })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.ag_canvas'))
  }
}