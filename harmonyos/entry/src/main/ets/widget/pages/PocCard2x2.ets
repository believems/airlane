/**
 * AirLane 服务卡片 2x2（动态 ArkTS 卡片）：在线设备数 + 最近一条传输摘要。
 * 数据经 formBindingData 键表由 LocalStorageProp 注入；整卡点击 router 回 EntryAbility。
 * 卡片编译域受限：不 import 任何模块；postCardAction 动作对象走内联字面量
 * （库函数调用位豁免形态），顶层命名带 2x2 后缀避免与 2x4 卡片同域冲突。
 */
let storage2x2 = new LocalStorage();

@Entry(storage2x2)
@Component
struct PocCard2x2 {
  @LocalStorageProp('onlineCount') onlineCount: number = 0;
  @LocalStorageProp('recent1') recent1: string = '暂无传输';

  build() {
    Column({ space: 6 }) {
      Text('AirLane')
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('sys.color.font'))
      Text(`在线设备 ${this.onlineCount} 台`)
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font'))
      Text(this.recent1)
        .fontSize(11)
        .fontColor($r('sys.color.font_secondary'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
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
          target: 'poc'
        }
      });
    })
  }
}
