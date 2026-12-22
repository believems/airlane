/**
 * 设备卡（A 稿 S01 dev-card）：42vp 类型图标底座（mobile 蓝/desktop 紫/
 * tablet 绿）+别名（备注名优先）+徽标组（收藏星/信任盾/PIN 锁）+机型·在线态
 * 副题+在线圆点+行尾信息钮。整卡可点（发送流入口由消费页接线），信息钮
 * 独立热区进设备详情。离线沉底透明度由列表层承载（S01 排序规格）。
 */
import { PeerView, resolvedAlias } from '../../runtime/Snapshot';
import { TokenColorMode, TokenTint, tokenColor, deviceTypeTint,
  RADIUS_CARD, RADIUS_ICON, ROW_PADDING_V, ROW_PADDING_H, SPACE_4, SPACE_8,
  FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT, FONT_SUBTITLE } from '../theme/Token';

@ComponentV2
export struct DeviceCard {
  @Require @Param peer: PeerView;
  /** PIN 记忆态（值永不显示——徽标仅呈现「已记住」事实，安全口径）。 */
  @Param pinRemembered: boolean = false;
  @Param mode: TokenColorMode = 'light';
  @Event onTap: () => void = () => {};
  @Event onInfo: () => void = () => {};

  private typeIcon(): Resource {
    const deviceType: string = this.peer.deviceType;
    if (deviceType === 'mobile') {
      return $r('sys.symbol.phone');
    }
    if (deviceType === 'desktop') {
      return $r('sys.symbol.desktop');
    }
    if (deviceType === 'tablet') {
      return $r('sys.symbol.rectangle');
    }
    return $r('sys.symbol.externaldrive');
  }

  build() {
    Row({ space: SPACE_8 }) {
      Column() {
        SymbolGlyph(this.typeIcon())
          .fontSize(22)
          .fontColor([deviceTypeTint(this.peer.deviceType, this.mode).fg])
      }
      .width(42)
      .height(42)
      .borderRadius(RADIUS_ICON)
      .backgroundColor(deviceTypeTint(this.peer.deviceType, this.mode).soft)
      .justifyContent(FlexAlign.Center)

      Column({ space: SPACE_4 }) {
        Row({ space: SPACE_4 }) {
          Text(resolvedAlias(this.peer))
            .fontSize(FONT_CARD_TITLE)
            .fontWeight(FONT_CARD_TITLE_WEIGHT)
            .fontColor(tokenColor('textPrimary', this.mode))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '60%' })
          if (this.peer.favorite) {
            SymbolGlyph($r('sys.symbol.star_fill'))
              .fontSize(12)
              .fontColor([tokenColor('warning', this.mode)])
          }
          if (this.peer.trusted) {
            SymbolGlyph($r('sys.symbol.checkmark_shield_fill'))
              .fontSize(12)
              .fontColor([tokenColor('success', this.mode)])
          }
          if (this.pinRemembered) {
            SymbolGlyph($r('sys.symbol.lock_fill'))
              .fontSize(12)
              .fontColor([tokenColor('brand', this.mode)])
          }
        }
        .alignItems(VerticalAlign.Center)

        Row({ space: SPACE_4 }) {
          Text(this.peer.deviceModel)
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textSecondary', this.mode))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('·')
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textSecondary', this.mode))
          Text(this.peer.online ? $r('app.string.device_online') : $r('app.string.device_offline'))
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textSecondary', this.mode))
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Circle()
        .width(8)
        .height(8)
        .fill(this.peer.online ? tokenColor('success', this.mode) : tokenColor('textTertiary', this.mode))

      Column() {
        SymbolGlyph($r('sys.symbol.info_circle'))
          .fontSize(20)
          .fontColor([tokenColor('textSecondary', this.mode)])
      }
      .width(40)
      .height(40)
      .justifyContent(FlexAlign.Center)
      .onClick(() => {
        this.onInfo();
      })
    }
    .width('100%')
    .padding({ top: ROW_PADDING_V, bottom: ROW_PADDING_V, left: ROW_PADDING_H, right: ROW_PADDING_H })
    .borderRadius(RADIUS_CARD)
    .backgroundColor(tokenColor('cardBackground', this.mode))
    .onClick(() => {
      this.onTap();
    })
  }
}
