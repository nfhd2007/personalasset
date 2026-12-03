@Entry
@Component
struct WidgetCard {
  build() {
    Column({ space: 6 }) {
      Text('自动记账')
        .fontSize(13)
        .fontColor('#FFFFFF')
        .opacity(0.85)
      Text('记一笔')
        .fontSize(30)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
      Text('点一下，认剪贴板或挑截图')
        .fontSize(11)
        .fontColor('#FFFFFF')
        .opacity(0.75)
        .margin({ top: 2 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor('#2563EB')
    .borderRadius(16)
    .onClick(() => {
      postCardAction(this, {
        action: 'router',
        abilityName: 'EntryAbility',
        params: { target: 'autobook' }
      });
    })
  }
}
