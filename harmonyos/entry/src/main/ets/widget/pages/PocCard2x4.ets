/**
 * AirLane 服务卡片 2x4（动态 ArkTS 卡片）：设备速发三钮 + 最近两条传输摘要。
 * 数据经 formBindingData 键表由 LocalStorageProp 注入；按钮/整卡点击 router 回
 * EntryAbility（params.device 携带目标设备名，供应用侧后续路由）。
 * 卡片编译域受限：不 import 任何模块；postCardAction 动作对象走内联字面量
 * （库函数调用位豁免形态），顶层命名带 2x4 后缀避免与 2x2 卡片同域冲突。
 */
let storage2x4 = new LocalStorage();

@Entry(storage2x4)
@Component
struct PocCard2x4 {
  @LocalStorageProp('device1') device1: string = '设备 1';
  @LocalStorageProp('device2') device2: string = '设备 2';
  @LocalStorageProp('device3') device3: string = '设备 3';
  @LocalStorageProp('recent1') recent1: string = '暂无传输';
  @LocalStorageProp('recent2') recent2: string = '';

  private routerToDevice(device: string): void {
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: {
        target: 'poc',
        device: device
      }
    });
  }

  build() {
    Column({ space: 6 }) {
      Text('AirLane 速发')
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('sys.color.font'))
      Row({ space: 6 }) {
        Button(this.device1)
          .fontSize(11)
          .layoutWeight(1)
          .onClick(() => {
            this.routerToDevice(this.device1);
          })
        Button(this.device2)
          .fontSize(11)
          .layoutWeight(1)
          .onClick(() => {
            this.routerToDevice(this.device2);
          })
        Button(this.device3)
          .fontSize(11)
          .layoutWeight(1)
          .onClick(() => {
            this.routerToDevice(this.device3);
          })
      }
      .width('100%')
      Text(this.recent1)
        .fontSize(11)
        .fontColor($r('sys.color.font_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.recent2)
        .fontSize(11)
        .fontColor($r('sys.color.font_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height('100%')
    .padding(12)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor($r('sys.color.comp_background_primary'))
    .onClick(() => {
      this.routerToDevice('');
    })
  }
}
