/**
 * 系统分享落地页（ShareExtensionAbility 会话内呈现）：
 * 接收侧解析出的载荷摘要经 LocalStorage 四键注入（kind/text/uriCount/uriList）。
 * 「发送选择流」PoC 占位——仅展示形态与待发送内容，选设备发送实装后置。
 * 面板内实际呈现形态真机实测后置。
 */
let shareLandingStorage = new LocalStorage();

@Entry(shareLandingStorage)
@Component
struct PocShareLanding {
  @LocalStorageProp('kind') kind: string = 'empty';
  @LocalStorageProp('text') text: string = '';
  @LocalStorageProp('uriCount') uriCount: number = 0;
  @LocalStorageProp('uriList') uriList: string = '';

  build() {
    Column({ space: 10 }) {
      Text('AirLane 收到分享')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
      Text(`载荷形态 ${this.kind} · 文件 ${this.uriCount} 条`)
        .fontSize(13)
      if (this.text.length > 0) {
        Text(this.text)
          .fontSize(12)
          .fontFamily('monospace')
          .maxLines(6)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.uriList.length > 0) {
        Text(this.uriList)
          .fontSize(10)
          .fontFamily('monospace')
          .maxLines(8)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Text('发送选择流 PoC 占位：选设备发送实装后置')
        .fontSize(11)
        .fontColor(Color.Gray)
    }
    .width('100%')
    .height('100%')
    .padding(16)
    .alignItems(HorizontalAlign.Start)
  }
}
