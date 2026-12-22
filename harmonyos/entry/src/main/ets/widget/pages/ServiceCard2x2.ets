/**
 * AirLane 服务卡片 2×2（动态 ArkTS 卡片，上架必含裁剪子集）：在线设备数 +
 * 最近一条传输摘要（零数据空态「暂无传输」）；整卡点击 router 回 EntryAbility
 * want route 'home' 直达 S01 页签根。数据经 formBindingData 键表由
 * LocalStorageProp 同名注入（FormCardStore 引擎快照持久面，零演示种子）。
 * 卡片编译域受限：不 import 任何模块；postCardAction 动作对象走内联字面量；
 * 静态文案走 $r 键（widget 域），动态摘要为数据串。struct 导出供自检台卡片预览
 * 渲染（卡片运行时经 formBindingData 同名注入 LocalStorage，本导出零运行时影响）。
 */
let storage2x2 = new LocalStorage();

@Entry(storage2x2)
@Component
export struct ServiceCard2x2 {
  @LocalStorageProp('onlineCount') onlineCount: number = 0;
  @LocalStorageProp('recent1') recent1: string = '';

  build() {
    Column({ space: 6 }) {
      Text($r('app.string.widget_online_count', this.onlineCount))
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font'))
      Text($r('app.string.widget_recent'))
        .fontSize(11)
        .fontColor($r('sys.color.font_secondary'))
      if (this.recent1 === '') {
        Text($r('app.string.widget_no_recent'))
          .fontSize(11)
          .fontColor($r('sys.color.font_secondary'))
      } else {
        Text(this.recent1)
          .fontSize(11)
          .fontColor($r('sys.color.font_secondary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .height('100%')
    .padding(12)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor($r('sys.color.comp_background_primary'))
    .onClick(() => {
      postCardAction(this, {
        action: 'router',
        abilityName: 'EntryAbility',
        params: {
          airlaneRoute: 'home'
        }
      });
    })
  }
}
