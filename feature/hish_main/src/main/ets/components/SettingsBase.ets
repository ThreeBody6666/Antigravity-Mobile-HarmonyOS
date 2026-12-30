@Component
export struct BlockTitle {
  content?: string | Resource

  build() {
    Text(this.content)
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.ag_quiet'))
      .margin({ top: 14, bottom: 8, left: 16 })
      .width('100%')
  }
}

export class SettingBlockStyle implements AttributeModifier<ColumnAttribute> {
  applyNormalAttribute(instance: ColumnAttribute): void {
    instance.borderRadius(20)
      .backgroundColor($r('app.color.ag_sheet'))
      .border({ width: 1, color: $r('app.color.ag_line'), radius: 20 })
      .clip(true)
      .margin({ bottom: 16 })
  }
}

@Component
export struct ItemTitle {
  @Prop title: string | Resource
  @Prop subTitle: string | Resource

  build() {
    Column({ space: 2 }) {
      Text(this.title).fontSize($r('sys.float.Body_L')).fontColor($r('app.color.ag_ink'))
      Text(this.subTitle).fontSize($r('sys.float.Body_M')).fontColor($r('app.color.ag_muted'))
    }
    .layoutWeight(1)
    .margin({ right: 8 })
    .alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct SettingItem {
  @Prop title: string | Resource
  @Prop subTitle: string | Resource
  @Prop icon: Resource | undefined
  @BuilderParam content?: () => void

  build() {
    Row() {
      ItemTitle({
        title: this.title,
        subTitle: this.subTitle
      })

      if (this.content) {
        this.content()
      }
      if (this.icon) {
        SymbolGlyph(this.icon)
          .fontColor([$r('app.color.ag_muted')])
          .fontSize('22vp')
      }
    }
    .alignItems(VerticalAlign.Center)
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .clickEffect({ level: ClickEffectLevel.MIDDLE })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
  }
}

@Component
export struct LinkItem {
  @Prop icon?: Resource
  @Prop title: string | Resource
  @Prop subTitle: string | Resource
  click?: () => void

  build() {
    Row() {
      if (this.icon) {
        SymbolGlyph(this.icon)
          .fontSize('20vp')
          .margin({ right: 12 })
          .fontColor([$r('app.color.ag_accent')])
      }
      Column({ space: 2 }) {
        Text(this.title).fontSize($r('sys.float.Body_L')).fontColor($r('app.color.ag_ink'))
        if (this.subTitle) {
          Text(this.subTitle).fontSize($r('sys.float.Body_M')).fontColor($r('app.color.ag_muted'))
        }
      }
      .layoutWeight(1)
      .margin({ right: 8 })
      .alignItems(HorizontalAlign.Start)

      if (this.click) {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontColor([$r('app.color.ag_quiet')])
          .fontSize('18vp')
      }
    }
    .onClick(() => {
      if (this.click) {
        this.click();
      }
    })
    .clickEffect({ level: ClickEffectLevel.MIDDLE })
    .alignItems(VerticalAlign.Center)
    .width('100%')
    .constraintSize({ minHeight: 54 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
  }
}
