/**
 * 设备选择器半模态（A 稿 5.5）：双模式——multi（「选择目标设备 · 可多选群发 ·
 * 并行上限 3 台」，仅在线设备，多选）/single（「选择受信任设备 · 自动化仅发往
 * 受信任设备」，仅受信任设备，单选）。列表=device-card 复用（含 PIN 记忆徽标
 * 标注）；行点击=勾选/取消；无可选设备空态引导。ULTRA_THICK 材质+32vp 顶部圆角。
 * 遮罩点击=取消。调用方已设目标（currentTarget 非空）时列表下提供清除入口，
 * 点击经 onClear 交调用方置空——目标语义归调用方（设置页两目标行共用本面板），
 * 面板只承担显示条件与转发；「确定」仍要求有选中项，清除是独立动作。
 */
import { PeerView } from '../../runtime/Snapshot';
import { pickerClearOffered } from '../viewmodel/SettingsViewModel';
import { DeviceCard } from './DeviceCard';
import { SheetHandle } from './SheetHandle';
import { TokenColorMode, tokenColor,
  RADIUS_SHEET, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT, FONT_BODY, FONT_SUBTITLE,
  MATERIAL_SHEET, SCRIM_COLOR } from '../theme/Token';

@ComponentV2
export struct DevicePickerSheet {
  @Require @Param pickerMode: 'multi' | 'single';
  @Require @Param peers: PeerView[];
  /** PIN 记忆指纹集（「开启 PIN」标注数据源——值永不显示）。 */
  @Param pinnedFingerprints: string[] = [];
  /** 调用方当前已设目标设备指纹（''=未选择；非空时面板提供清除入口）。 */
  @Param currentTarget: string = '';
  @Param mode: TokenColorMode = 'light';
  @Event onConfirm: (fingerprints: string[]) => void = () => {};
  @Event onCancel: () => void = () => {};
  /** 清除入口点击（已设目标→未选择；置空与持久归调用方）。 */
  @Event onClear: () => void = () => {};
  @Local selected: string[] = [];

  private eligiblePeers(): PeerView[] {
    const out: PeerView[] = [];
    for (const peer of this.peers) {
      if (this.pickerMode === 'multi' ? peer.online : peer.trusted) {
        out.push(peer);
      }
    }
    return out;
  }

  private isSelected(fingerprint: string): boolean {
    return this.selected.indexOf(fingerprint) >= 0;
  }

  private toggle(fingerprint: string): void {
    if (this.pickerMode === 'single') {
      this.selected = [fingerprint];
      return;
    }
    const next: string[] = [];
    let removed: boolean = false;
    for (const fp of this.selected) {
      if (fp === fingerprint) {
        removed = true;
      } else {
        next.push(fp);
      }
    }
    if (!removed) {
      next.push(fingerprint);
    }
    this.selected = next;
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
        SheetHandle({ mode: this.mode })

        Column({ space: SPACE_4 }) {
          Text(this.pickerMode === 'multi' ? $r('app.string.picker_title_multi') : $r('app.string.picker_title_single'))
            .fontSize(FONT_TITLE_SECONDARY)
            .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
            .fontColor(tokenColor('textPrimary', this.mode))
          Text(this.pickerMode === 'multi' ? $r('app.string.picker_subtitle_multi') : $r('app.string.picker_subtitle_single'))
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textSecondary', this.mode))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        if (this.eligiblePeers().length === 0) {
          Column({ space: SPACE_8 }) {
            SymbolGlyph($r('sys.symbol.magnifyingglass'))
              .fontSize(32)
              .fontColor([tokenColor('textTertiary', this.mode)])
            Text(this.pickerMode === 'multi' ? $r('app.string.picker_empty_multi') : $r('app.string.picker_empty_single'))
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('textSecondary', this.mode))
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .padding({ top: SPACE_16, bottom: SPACE_16 })
        } else {
          List({ space: SPACE_8 }) {
            ForEach(this.eligiblePeers(), (peer: PeerView) => {
              ListItem() {
                Row({ space: SPACE_8 }) {
                  if (this.pickerMode === 'multi') {
                    Checkbox()
                      .select(this.isSelected(peer.fingerprint))
                      .selectedColor(tokenColor('brand', this.mode))
                      .width(20)
                      .height(20)
                      .onChange((checked: boolean) => {
                        if (checked !== this.isSelected(peer.fingerprint)) {
                          this.toggle(peer.fingerprint);
                        }
                      })
                  } else {
                    Radio({ value: peer.fingerprint, group: 'pickerSingle' })
                      .checked(this.isSelected(peer.fingerprint))
                      .radioStyle({ checkedBackgroundColor: tokenColor('brand', this.mode) })
                      .width(20)
                      .height(20)
                      .onChange((checked: boolean) => {
                        if (checked) {
                          this.toggle(peer.fingerprint);
                        }
                      })
                  }
                  Column() {
                    DeviceCard({
                      peer: peer,
                      pinRemembered: this.pinnedFingerprints.indexOf(peer.fingerprint) >= 0,
                      mode: this.mode,
                      onTap: (): void => {
                        this.toggle(peer.fingerprint);
                      },
                      onInfo: (): void => {
                        this.toggle(peer.fingerprint);
                      }
                    })
                  }
                  .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              }
            }, (peer: PeerView) => peer.fingerprint)
          }
          .width('100%')
          .constraintSize({ maxHeight: 360 })
          .scrollBar(BarState.Auto)
        }

        if (pickerClearOffered(this.currentTarget)) {
          Row({ space: SPACE_8 }) {
            SymbolGlyph($r('sys.symbol.xmark_circle'))
              .fontSize(18)
              .fontColor([tokenColor('danger', this.mode)])
            Text($r('app.string.picker_clear'))
              .fontSize(FONT_BODY)
              .fontColor(tokenColor('danger', this.mode))
          }
          .width('100%')
          .height(44)
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.selected = [];
            this.onClear();
          })
        }

        Row({ space: SPACE_12 }) {
          Button($r('app.string.picker_cancel'))
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('groupBackground', this.mode))
            .fontColor(tokenColor('textPrimary', this.mode))
            .fontSize(FONT_BODY)
            .onClick(() => {
              this.onCancel();
            })
          Button($r('app.string.picker_confirm'))
            .layoutWeight(1)
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('brand', this.mode))
            .fontColor(Color.White)
            .fontSize(FONT_BODY)
            .enabled(this.selected.length > 0)
            .onClick(() => {
              this.onConfirm(this.selected);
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
