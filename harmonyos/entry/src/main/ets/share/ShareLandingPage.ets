/**
 * 系统分享落地页（ShareExtensionAbility 会话内呈现，产品形态）：
 * 接收侧解析出的载荷摘要经 LocalStorage 五键注入（kind/text/uriCount/
 * uriList/mode）——类型/字符数/文件数 + 主应用回链说明（A 稿 S15「分享面板
 * 选择→拉起应用发送流」面板内呈现）。mode 经本进程色彩模式注入驱动注记文字
 * 次级色双档（手动档同进程传导挂真机实测）。
 */
import { SharePayloadKind } from './SharePayload';
import { tokenColor, TokenColorMode } from '../ui/theme/Token';

let shareLandingStorage = new LocalStorage();

@Entry(shareLandingStorage)
@Component
struct ShareLandingPage {
  @LocalStorageProp('kind') kind: string = 'empty';
  @LocalStorageProp('text') text: string = '';
  @LocalStorageProp('uriCount') uriCount: number = 0;
  @LocalStorageProp('uriList') uriList: string = '';
  @LocalStorageProp('mode') mode: TokenColorMode = 'light';

  /** 载荷类型标签（i18n 键映射——存储键值为分类码）。 */
  private kindLabel(): Resource {
    if (this.kind === (SharePayloadKind.TEXT as string)) {
      return $r('app.string.share_landing_kind_text');
    }
    if (this.kind === (SharePayloadKind.SINGLE_URI as string)) {
      return $r('app.string.share_landing_kind_single_uri');
    }
    if (this.kind === (SharePayloadKind.MULTI_URI as string)) {
      return $r('app.string.share_landing_kind_multi_uri');
    }
    return $r('app.string.share_landing_kind_empty');
  }

  build() {
    Column({ space: 10 }) {
      Text($r('app.string.share_landing_title'))
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
      Text(this.kindLabel())
        .fontSize(13)
      Text($r('app.string.share_landing_summary', this.text.length, this.uriCount))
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
      if (this.kind === (SharePayloadKind.EMPTY as string)) {
        Text($r('app.string.share_landing_empty_note'))
          .fontSize(11)
          .fontColor(tokenColor('textSecondary', this.mode))
      } else {
        Text($r('app.string.share_landing_handoff_note'))
          .fontSize(11)
          .fontColor(tokenColor('textSecondary', this.mode))
      }
    }
    .width('100%')
    .height('100%')
    .padding(16)
    .alignItems(HorizontalAlign.Start)
  }
}