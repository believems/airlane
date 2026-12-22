/**
 * 接收确认半模态（A 稿 5.1）：grab 柄+标题+副题+对端卡（图标+别名+机型·地址
 * +信任徽章）+文件列表（类型图标+文件名+大小，文本载荷附预览块）+拒绝（红软底）
 * /接受（主按钮）双钮。ULTRA_THICK 材质+32vp 顶部圆角。
 * 遮罩点击不关闭（防误触丢请求）；返回=拒绝由宿主 onBackPress 桥接 onReject；
 * 60s 无操作自动拒由协议层超时单源驱动（宿主收尾）。
 * 裁决 D1：确认卡零 PIN 输入块——PIN 校验为协议层前置步骤（401 先于确认流）。
 */
import { IncomingRequest } from '../../policy/IncomingTransferHandler';
import { FileMetadata } from '../../core/transfer/ProtocolMessages';
import { TokenColorMode, tokenColor, deviceTypeTint, fileTypeTint,
  RADIUS_SHEET, RADIUS_CARD, RADIUS_ICON, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT, FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT,
  FONT_BODY, FONT_SUBTITLE, MATERIAL_SHEET, SCRIM_COLOR } from '../theme/Token';

@ComponentV2
export struct ReceiveConfirmSheet {
  @Require @Param request: IncomingRequest;
  /** 对端信任态（信任查询由装配侧注入——请求载荷无信任字段）。 */
  @Param senderTrusted: boolean = false;
  @Param mode: TokenColorMode = 'light';
  @Event onAccept: () => void = () => {};
  @Event onReject: () => void = () => {};

  private formatSize(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    if (bytes < 1024 * 1024) {
      return `${(bytes / 1024).toFixed(1)} KB`;
    }
    if (bytes < 1024 * 1024 * 1024) {
      return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
    }
    return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
  }

  private senderIcon(): Resource {
    const deviceType: string = this.request.sender.deviceType;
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

  private fileIcon(file: FileMetadata): Resource {
    if (file.fileType.startsWith('image/')) {
      return $r('sys.symbol.picture_fill');
    }
    if (file.fileType.startsWith('video/')) {
      return $r('sys.symbol.video');
    }
    if (file.fileType.startsWith('text/')) {
      return $r('sys.symbol.doc_plaintext');
    }
    if (file.fileType === 'application/zip' || file.fileType === 'application/x-rar-compressed' ||
      file.fileType === 'application/x-7z-compressed' || file.fileType === 'application/x-tar' ||
      file.fileType === 'application/gzip') {
      return $r('sys.symbol.archivebox');
    }
    return $r('sys.symbol.doc_text');
  }

  @Builder
  fileRow(file: FileMetadata) {
    Column({ space: SPACE_4 }) {
      Row({ space: SPACE_8 }) {
        Column() {
          SymbolGlyph(this.fileIcon(file))
            .fontSize(16)
            .fontColor([fileTypeTint(file.fileType, this.mode).fg])
        }
        .width(28)
        .height(28)
        .borderRadius(RADIUS_ICON)
        .backgroundColor(fileTypeTint(file.fileType, this.mode).soft)
        .justifyContent(FlexAlign.Center)

        Column({ space: 2 }) {
          Text(file.fileName)
            .fontSize(FONT_SUBTITLE + 1)
            .fontColor(tokenColor('textPrimary', this.mode))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.formatSize(file.size))
            .fontSize(FONT_SUBTITLE - 1)
            .fontColor(tokenColor('textSecondary', this.mode))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      if (file.preview !== null && file.preview !== '' && file.fileType.startsWith('text/')) {
        Text(file.preview)
          .fontSize(FONT_SUBTITLE - 1)
          .fontColor(tokenColor('textSecondary', this.mode))
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .padding(SPACE_8)
          .borderRadius(RADIUS_ICON)
          .backgroundColor(tokenColor('purpleSoft', this.mode))
      }
    }
    .width('100%')
    .padding({ top: SPACE_8, bottom: SPACE_8 })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(SCRIM_COLOR)
        .onClick(() => {
          // 遮罩点击不关闭（A 稿 5.1 防误触丢请求）——空实现吞掉点击
        })

      Column({ space: SPACE_12 }) {
        Row()
          .width(36)
          .height(4)
          .borderRadius(2)
          .backgroundColor(tokenColor('groupBackground', this.mode))

        Column({ space: SPACE_4 }) {
          Text($r('app.string.receive_confirm_title'))
            .fontSize(FONT_TITLE_SECONDARY)
            .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
            .fontColor(tokenColor('textPrimary', this.mode))
          Text($r('app.string.receive_confirm_subtitle', this.request.sender.alias))
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textSecondary', this.mode))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Row({ space: SPACE_8 }) {
          Column() {
            SymbolGlyph(this.senderIcon())
              .fontSize(22)
              .fontColor([deviceTypeTint(this.request.sender.deviceType, this.mode).fg])
          }
          .width(42)
          .height(42)
          .borderRadius(RADIUS_ICON)
          .backgroundColor(deviceTypeTint(this.request.sender.deviceType, this.mode).soft)
          .justifyContent(FlexAlign.Center)

          Column({ space: SPACE_4 }) {
            Row({ space: SPACE_4 }) {
              Text(this.request.sender.alias)
                .fontSize(FONT_CARD_TITLE)
                .fontWeight(FONT_CARD_TITLE_WEIGHT)
                .fontColor(tokenColor('textPrimary', this.mode))
              if (this.senderTrusted) {
                SymbolGlyph($r('sys.symbol.checkmark_shield_fill'))
                  .fontSize(12)
                  .fontColor([tokenColor('success', this.mode)])
              }
            }
            Text(`${this.request.sender.deviceModel} · ${this.request.remoteAddress}`)
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('textSecondary', this.mode))
              .fontFamily('monospace')
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding(SPACE_12)
        .borderRadius(RADIUS_CARD)
        .backgroundColor(tokenColor('pageBackground', this.mode))

        List() {
          ForEach(this.request.files, (file: FileMetadata) => {
            ListItem() {
              this.fileRow(file)
            }
          }, (file: FileMetadata) => file.id)
        }
        .width('100%')
        .constraintSize({ maxHeight: 300 })
        .scrollBar(BarState.Auto)
        .divider({ strokeWidth: 0.5, color: tokenColor('groupBackground', this.mode) })

        Row({ space: SPACE_12 }) {
          Button($r('app.string.receive_confirm_reject'))
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('dangerSoft', this.mode))
            .fontColor(tokenColor('danger', this.mode))
            .fontSize(FONT_BODY)
            .onClick(() => {
              this.onReject();
            })
          Button($r('app.string.receive_confirm_accept'))
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('brand', this.mode))
            .fontColor(Color.White)
            .fontSize(FONT_BODY)
            .onClick(() => {
              this.onAccept();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: SPACE_16, right: SPACE_16, top: SPACE_8, bottom: SPACE_16 + SPACE_8 })
      .borderRadius({ topLeft: RADIUS_SHEET, topRight: RADIUS_SHEET })
      .backgroundColor(tokenColor('cardBackground', this.mode))
      .backgroundBlurStyle(MATERIAL_SHEET)
    }
    .width('100%')
    .height('100%')
  }
}
