import { router } from '@kit.ArkUI';

@Entry
@Component
struct Index {
  build() {
    Column() {
      Text($r('app.string.app_name'))
        .fontSize($r('app.float.page_text_font_size'))
        .fontWeight(FontWeight.Bold)
      Button('PoC 自检台')
        .margin({ top: 24 })
        .onClick(() => {
          router.pushUrl({ url: 'pages/PocDiscovery' });
        })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }
}
