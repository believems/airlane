/**
 * 通用确认对话框（A 稿 5.3）：居中 THICK 材质——标题+正文+取消/确定双钮
 * （危险动作红钮）；单钮模式承载开源声明类告知（「知道了」）。
 * 复用场景：清空历史（方向化文案）/取消信任/关闭 PIN/关闭 Web 口令/开源声明。
 * 遮罩点击=取消（安全默认）。
 */
import { TokenColorMode, tokenColor,
  RADIUS_SHEET, RADIUS_BUTTON, SPACE_4, SPACE_12, SPACE_16,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT, FONT_BODY,
  MATERIAL_DIALOG, SCRIM_COLOR } from '../theme/Token';

@ComponentV2
export struct ConfirmDialog {
  @Require @Param title: Resource;
  @Require @Param message: Resource;
  @Param danger: boolean = false;
  @Param singleButton: boolean = false;
  @Param mode: TokenColorMode = 'light';
  @Event onConfirm: () => void = () => {};
  @Event onCancel: () => void = () => {};

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(SCRIM_COLOR)
        .onClick(() => {
          this.onCancel();
        })

      Column({ space: SPACE_12 }) {
        Text(this.title)
          .fontSize(FONT_TITLE_SECONDARY)
          .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
          .fontColor(tokenColor('textPrimary', this.mode))
        Text(this.message)
          .fontSize(FONT_BODY)
          .fontColor(tokenColor('textSecondary', this.mode))

        if (this.singleButton) {
          Button($r('app.string.confirm_ok'))
            .width('100%')
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('brand', this.mode))
            .fontColor(Color.White)
            .fontSize(FONT_BODY)
            .onClick(() => {
              this.onConfirm();
            })
        } else {
          Row({ space: SPACE_12 }) {
            Button($r('app.string.confirm_cancel'))
              .layoutWeight(1)
              .height(44)
              .borderRadius(RADIUS_BUTTON)
              .backgroundColor(tokenColor('groupBackground', this.mode))
              .fontColor(tokenColor('textPrimary', this.mode))
              .fontSize(FONT_BODY)
              .onClick(() => {
                this.onCancel();
              })
            Button($r('app.string.confirm_ok'))
              .layoutWeight(1)
              .height(44)
              .borderRadius(RADIUS_BUTTON)
              .backgroundColor(this.danger ? tokenColor('danger', this.mode) : tokenColor('brand', this.mode))
              .fontColor(Color.White)
              .fontSize(FONT_BODY)
              .onClick(() => {
                this.onConfirm();
              })
          }
          .width('100%')
        }
      }
      .width('86%')
      .padding(SPACE_16 + SPACE_4)
      .borderRadius(RADIUS_SHEET)
      .backgroundColor(tokenColor('cardBackground', this.mode))
      .backgroundBlurStyle(MATERIAL_DIALOG)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }
}
