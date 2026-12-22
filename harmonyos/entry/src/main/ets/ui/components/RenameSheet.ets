/**
 * 改名半模态（A 稿 5.4）：双场景复用——本机设备名（「对端将看到这个名字
 * （announce 别名）」）/对端备注名（「仅本地显示 · 优先于对端别名」）。
 * 输入 30 字上限（maxLength 截断）+字数计数；保存/取消。
 * 本机名为空回退「我的鸿蒙设备」（资源键取串）；对端备注名为空=清除恢复对端别名。
 * ULTRA_THICK 材质+32vp 顶部圆角；遮罩点击=取消。
 */
import { common } from '@kit.AbilityKit';
import { TokenColorMode, tokenColor,
  RADIUS_SHEET, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT, FONT_BODY, FONT_SUBTITLE,
  RENAME_MAX_LENGTH, MATERIAL_SHEET, SCRIM_COLOR } from '../theme/Token';
import { localeString, localeStringFormat } from '../theme/LocaleText';

@ComponentV2
export struct RenameSheet {
  @Require @Param scenario: 'self' | 'peer';
  @Param currentName: string = '';
  @Param mode: TokenColorMode = 'light';
  @Event onSave: (newName: string) => void = () => {};
  @Event onCancel: () => void = () => {};
  @Local nameText: string = '';

  aboutToAppear(): void {
    this.nameText = this.currentName;
  }

  private title(): Resource {
    return this.scenario === 'self' ? $r('app.string.rename_self_title') : $r('app.string.rename_peer_title');
  }

  private hint(): Resource {
    return this.scenario === 'self' ? $r('app.string.rename_self_hint') : $r('app.string.rename_peer_hint');
  }

  private save(): void {
    const trimmed: string = this.nameText.trim();
    if (this.scenario === 'self' && trimmed === '') {
      const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const fallback: string = localeStringFormat(context, $r('app.string.rename_self_fallback'));
      this.onSave(fallback);
      return;
    }
    this.onSave(trimmed);
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(SCRIM_COLOR)
        .onClick(() => {
          this.onCancel();
        })

      Column({ space: SPACE_12 }) {
        Row()
          .width(36)
          .height(4)
          .borderRadius(2)
          .backgroundColor(tokenColor('groupBackground', this.mode))

        Column({ space: SPACE_4 }) {
          Text(this.title())
            .fontSize(FONT_TITLE_SECONDARY)
            .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
            .fontColor(tokenColor('textPrimary', this.mode))
          Text(this.hint())
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textSecondary', this.mode))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        TextInput({ text: this.nameText })
          .maxLength(RENAME_MAX_LENGTH)
          .height(48)
          .borderRadius(RADIUS_BUTTON)
          .backgroundColor(tokenColor('pageBackground', this.mode))
          .fontColor(tokenColor('textPrimary', this.mode))
          .onChange((value: string) => {
            this.nameText = value;
          })
          .onSubmit(() => {
            this.save();
          })

        Text(`${this.nameText.length}/${RENAME_MAX_LENGTH}`)
          .fontSize(FONT_SUBTITLE - 1)
          .fontColor(tokenColor('textTertiary', this.mode))

        Row({ space: SPACE_12 }) {
          Button($r('app.string.rename_cancel'))
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('groupBackground', this.mode))
            .fontColor(tokenColor('textPrimary', this.mode))
            .fontSize(FONT_BODY)
            .onClick(() => {
              this.onCancel();
            })
          Button($r('app.string.rename_save'))
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('brand', this.mode))
            .fontColor(Color.White)
            .fontSize(FONT_BODY)
            .onClick(() => {
              this.save();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: SPACE_16, right: SPACE_16, top: SPACE_8, bottom: SPACE_16 + SPACE_8 })
      .borderRadius({ topLeft: RADIUS_SHEET, topRight: RADIUS_SHEET })
      .backgroundColor(tokenColor('cardBackground', this.mode))
      .backgroundBlurStyle(MATERIAL_SHEET)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }
}
