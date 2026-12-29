/**
 * S10 截图排除规则（A 稿 S10）：nav-head 返回→规则列表卡（rule-row 等宽模式码+
 * 删除钮）→添加卡（输入框+「添加」钮+示例 chips 六枚）→说明 note。输入 glob
 * 回车/添加（重复拒绝 Toast——addExcludeRule 纯函数单源）；示例 chip 点击即加；
 * 删除即移。零规则空态=全部截图发送（向后兼容默认）；表含单条 '*'=事实关停
 * （matchesExcludeRules 任一命中语义，note 明示）。规则变更经 dispatch.saveSettings
 * 持久（screenshotRules 增删），watcher 设置闭包读现势即时生效。
 */
import { common } from '@kit.AbilityKit';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { SettingsSnapshot } from '../runtime/Snapshot';
import { defaultSettings } from '../store/SettingsStore';
import { addExcludeRule, removeExcludeRule } from '../runtime/ScreenshotRules';
import { localeString } from '../ui/theme/LocaleText';
import { TokenColorMode, tokenColor,
  RADIUS_CARD, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  SCREEN_MARGIN_H, SCREEN_MARGIN_TOP, SPACE_28,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT,
  FONT_BODY, FONT_SUBTITLE, FONT_MONOSPACE } from '../ui/theme/Token';

@ComponentV2
export struct RulesPage {
  @Param model: AppViewModel = new AppViewModel();
  @Param dispatch: AppDispatch | null = null;
  @Param navStack: NavPathStack | null = null;
  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }
  @Local input: string = '';

  aboutToAppear(): void {
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
  }

  /** 规则表现势（快照 settings 面回读——saveSettings 事件驱动刷新）。 */
  private rules(): string[] {
    const snapshot = this.model.snapshot;
    return snapshot !== null ? (snapshot.settings.screenshotRules ?? []) : [];
  }

  private stringOf(res: Resource): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeString(context, res);
  }

  private toast(res: Resource): void {
    this.model.enqueueToast(this.stringOf(res));
  }

  /**
   * 规则表持久（全量设置写——其余域字段原样透传，消费侧 ?? 默认档兜底）：
   * saveSettings→config 事件→快照刷新回读；watcher 闭包读引擎设置现势即时生效。
   */
  private persistRules(next: string[]): void {
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null) {
      return;
    }
    const snapshot = this.model.snapshot;
    const base: SettingsSnapshot = snapshot !== null ? snapshot.settings : defaultSettings();
    const nextSettings: SettingsSnapshot = {
      gate: base.gate,
      notifyRequest: base.notifyRequest,
      notifyComplete: base.notifyComplete,
      notifyFail: base.notifyFail,
      alias: base.alias,
      language: base.language,
      clipboardTextSync: base.clipboardTextSync ?? true,
      clipboardImageSync: base.clipboardImageSync ?? true,
      clipboardTarget: base.clipboardTarget ?? '',
      screenshotWatch: base.screenshotWatch ?? false,
      screenshotTarget: base.screenshotTarget ?? '',
      screenshotRules: next,
      webShare: base.webShare ?? false,
      webShareToken: base.webShareToken ?? '',
      publicDownloadUri: base.publicDownloadUri ?? ''
    };
    dispatch.saveSettings(nextSettings);
  }

  /** 添加（回车/添加钮/示例 chip 共用）：空串忽略；重复拒绝 Toast。 */
  private addPattern(pattern: string): void {
    const trimmed: string = pattern.trim();
    if (trimmed === '') {
      return;
    }
    const current: string[] = this.rules();
    const next: string[] = addExcludeRule(current, trimmed);
    if (next.length === current.length) {
      this.toast($r('app.string.rules_duplicate'));
      return;
    }
    this.persistRules(next);
    this.input = '';
    this.toast($r('app.string.rules_added'));
  }

  private removePattern(pattern: string): void {
    this.persistRules(removeExcludeRule(this.rules(), pattern));
  }

  /** 示例 chips 六枚（glob 模式为数据非文案——三语同值，键引用零硬编码）。 */
  private samplePatterns(): Resource[] {
    return [
      $r('app.string.rules_sample_screenshot'),
      $r('app.string.rules_sample_screen_snapshot'),
      $r('app.string.rules_sample_cleanshot'),
      $r('app.string.rules_sample_snipaste'),
      $r('app.string.rules_sample_scr_wildcard'),
      $r('app.string.rules_sample_private')
    ];
  }

  @Builder
  ruleRow(pattern: string) {
    Row({ space: SPACE_12 }) {
      Text(pattern)
        .fontSize(FONT_BODY)
        .fontColor(tokenColor('textPrimary', this.mode))
        .fontFamily(FONT_MONOSPACE)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Button($r('app.string.rules_delete'))
        .height(32)
        .borderRadius(RADIUS_BUTTON)
        .backgroundColor(tokenColor('dangerSoft', this.mode))
        .fontColor(tokenColor('danger', this.mode))
        .fontSize(FONT_SUBTITLE)
        .onClick(() => {
          this.removePattern(pattern);
        })
    }
    .width('100%')
    .padding({ top: SPACE_8 + 2, bottom: SPACE_8 + 2, left: SPACE_12, right: SPACE_12 })
  }

  build() {
    Column() {
      Row({ space: SPACE_8 }) {
        Column() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(22)
            .fontColor([tokenColor('textPrimary', this.mode)])
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .onClick(() => {
          if (this.navStack !== null) {
            this.navStack.pop();
          }
        })
        Text($r('app.string.rules_title'))
          .fontSize(FONT_TITLE_SECONDARY)
          .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
          .fontColor(tokenColor('textPrimary', this.mode))
          .layoutWeight(1)
      }
      .width('100%')

      Scroll() {
        Column({ space: SPACE_12 }) {
          // 规则列表卡（零规则空态说明）
          Column() {
            if (this.rules().length === 0) {
              Text($r('app.string.rules_empty'))
                .fontSize(FONT_SUBTITLE)
                .fontColor(tokenColor('textTertiary', this.mode))
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: SPACE_16, bottom: SPACE_16 })
            } else {
              ForEach(this.rules(), (pattern: string) => {
                this.ruleRow(pattern)
              }, (pattern: string) => pattern)
            }
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))

          // 添加卡（输入框+添加钮+示例 chips）
          Column({ space: SPACE_8 }) {
            Row({ space: SPACE_8 }) {
              TextInput({ text: this.input, placeholder: $r('app.string.rules_add_hint') })
                .layoutWeight(1)
                .height(44)
                .borderRadius(RADIUS_BUTTON)
                .backgroundColor(tokenColor('pageBackground', this.mode))
                .fontColor(tokenColor('textPrimary', this.mode))
                .fontFamily(FONT_MONOSPACE)
                .fontSize(FONT_SUBTITLE + 1)
                .enterKeyType(EnterKeyType.Done)
                .onChange((value: string) => {
                  this.input = value;
                })
                .onSubmit((): void => {
                  this.addPattern(this.input);
                })
              Button($r('app.string.rules_add'))
                .height(44)
                .borderRadius(RADIUS_BUTTON)
                .backgroundColor(tokenColor('brand', this.mode))
                .fontColor(Color.White)
                .fontSize(FONT_BODY)
                .onClick(() => {
                  this.addPattern(this.input);
                })
            }
            .width('100%')

            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.samplePatterns(), (pattern: Resource, index: number) => {
                Text(pattern)
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('brand', this.mode))
                  .fontFamily(FONT_MONOSPACE)
                  .padding({ left: SPACE_8 + 2, right: SPACE_8 + 2, top: SPACE_4 + 2, bottom: SPACE_4 + 2 })
                  .borderRadius(RADIUS_BUTTON)
                  .backgroundColor(tokenColor('selected', this.mode))
                  .margin({ right: SPACE_8, bottom: SPACE_8 })
                  .onClick(() => {
                    this.addPattern(this.stringOf(pattern));
                  })
              }, (pattern: Resource, index: number) => index.toString())
            }
            .width('100%')
          }
          .width('100%')
          .padding(SPACE_12)
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))
          .alignItems(HorizontalAlign.Start)

          // 说明 note（单条 '*' 事实关停明示——matchesExcludeRules 任一命中单源语义）
          Text($r('app.string.rules_note'))
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textSecondary', this.mode))
            .width('100%')
          if (this.rules().indexOf('*') >= 0) {
            Text($r('app.string.rules_note_star_rules_all'))
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('warning', this.mode))
              .width('100%')
          }
        }
        .width('100%')
        .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SPACE_12, bottom: SPACE_28 })
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .align(Alignment.TopStart)
    }
    .width('100%')
    .height('100%')
    .padding({ top: SCREEN_MARGIN_TOP })
    .backgroundColor(tokenColor('pageBackground', this.mode))
  }
}