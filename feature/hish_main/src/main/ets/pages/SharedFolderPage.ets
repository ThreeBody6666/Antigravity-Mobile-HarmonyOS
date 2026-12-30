import { SharedFolderController, SharedFolderContent } from '../components/SharedFolderContent';
import appOption from '../model/appOption';

@Entry
@Component
export struct SharedFolderPage {
  @StorageProp(appOption.sharedHost) sharedHost?: string = undefined
  @StorageProp(appOption.sharedGuest) sharedGuest?: string = undefined
  controller: SharedFolderController = new SharedFolderController()

  build() {
    Column() {
      if (this.sharedHost) {
        SharedFolderContent({
          host: this.sharedHost,
          guest: this.sharedGuest,
          controller: this.controller
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.ag_canvas'))
  }

  onBackPress(): boolean | void {
    return this.controller.backToParent()
  }
}