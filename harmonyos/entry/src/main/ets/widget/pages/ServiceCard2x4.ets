/**
 * AirLane 服务卡片 2×4（动态 ArkTS 卡片，主形态）：设备速发三钮（在线收藏置顶
 * 前 3，点击 router 回 EntryAbility want route 'compose'+airlaneCardTarget 直达
 * S04 单目标发送流）+ 最近两条传输摘要（点击 route 'history' 跳 S02；零数据
 * 最近区省略，无在线设备速发区空态引导）。数据经 formBindingData 键表由
 * LocalStorageProp 同名注入（FormCardStore 引擎快照持久面，零演示种子）。
 * 卡片编译域受限：不 import 任何模块；postCardAction 动作对象走内联字面量；
 * 顶层命名带 2x4 后缀避免与 2x2 卡片同域冲突；静态文案走 $r 键（widget 域）。
 * struct 导出供自检台卡片预览渲染（卡片运行时经 formBindingData 同名注入
 * LocalStorage，本导出零运行时影响）。
 */
let storage2x4 = new LocalStorage();

interface QuickDevice2x4 {
  alias: string;
  fingerprint: string;
}

@Entry(storage2x4)
@Component
export struct ServiceCard2x4 {
  @LocalStorageProp('device1') device1: QuickDevice2x4 = { alias: '', fingerprint: '' };
  @LocalStorageProp('device2') device2: QuickDevice2x4 = { alias: '', fingerprint: '' };
  @LocalStorageProp('device3') device3: QuickDevice2x4 = { alias: '', fingerprint: '' };
  @LocalStorageProp('recent1') recent1: string = '';
  @LocalStorageProp('recent2') recent2: string = '';

  private routerToCompose(fingerprint: string): void {
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: {
        airlaneRoute: 'compose',
        airlaneCardTarget: fingerprint
      }
    });
  }

  private routerToHistory(): void {
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: {
        airlaneRoute: 'history'
      }
    });
  }

  @Builder
  deviceButton(device: QuickDevice2x4) {
    Button(device.alias)
      .fontSize(11)
      .height(40)
      .layoutWeight(1)
      .onClick(() => {
        this.routerToCompose(device.fingerprint);
      })
  }

  build() {
    Column({ space: 6 }) {
      Text($r('app.string.widget_quick_send'))
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('sys.color.font'))
      if (this.device1.alias === '' && this.device2.alias === '' && this.device3.alias === '') {
        Text($r('app.string.widget_no_device'))
          .fontSize(11)
          .fontColor($r('sys.color.font_secondary'))
      } else {
        Row({ space: 6 }) {
          if (this.device1.alias !== '') {
            this.deviceButton(this.device1)
          }
          if (this.device2.alias !== '') {
            this.deviceButton(this.device2)
          }
          if (this.device3.alias !== '') {
            this.deviceButton(this.device3)
          }
        }
        .width('100%')
      }
      if (this.recent1 !== '') {
        Text($r('app.string.widget_recent'))
          .fontSize(11)
          .fontColor($r('sys.color.font_secondary'))
        Text(this.recent1)
          .fontSize(11)
          .fontColor($r('sys.color.font_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .onClick(() => {
            this.routerToHistory();
          })
        if (this.recent2 !== '') {
          Text(this.recent2)
            .fontSize(11)
            .fontColor($r('sys.color.font_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .onClick(() => {
              this.routerToHistory();
            })
        }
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
