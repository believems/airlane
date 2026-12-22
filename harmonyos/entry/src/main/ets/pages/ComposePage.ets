/**
 * S04 发送·内容选择：nav-head（返回+标题+添加设备 chip）→目标 chips 区（可移除）
 * →内容类型分段条（文件/文本/剪贴板三分支互斥）→类型面板→底部 compose-bar
 * （摘要+发送）。文件面板=勾选 file-row+DocumentViewPicker 多选；文本面板=
 * textarea（clipboard.txt 包装）；剪贴板面板=两「粘贴导入」大按钮（文本/图片+
 * 授权提示副行）+导入预览卡（D1 甲用户可见交互，64MB 预检超限拒导 Toast）。
 * 发送使能=目标非空+内容非空（剪贴板=已导入）；发送→dispatch→S05。PIN 不预判
 * （D8：统一 401 流触发）。目标身份/快照经宿主注入；Toast 宿主挂装配层。
 * clipboardSeed 为开发验证面预览注入参（种子仅存自检台域，产品路径恒 null）。
 */
import { common } from '@kit.AbilityKit';
import { picker as filePicker, fileUri } from '@kit.CoreFileKit';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { ComposeViewModel, ComposeFileItem, ComposeClipboardSeed, mimeFromFileName, composeCanSend } from '../ui/viewmodel/ComposeViewModel';
import { BatchNavParam, ShareHandoff } from '../ui/viewmodel/NavParams';
import { PeerView } from '../runtime/Snapshot';
import { DevicePickerSheet } from '../ui/components/DevicePickerSheet';
import { TokenColorMode, tokenColor, fileTypeTint,
  RADIUS_BADGE, RADIUS_CARD, RADIUS_ICON, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  SCREEN_MARGIN_H, SCREEN_MARGIN_TOP, SPACE_28,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT, FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT,
  FONT_BODY, FONT_SUBTITLE, FONT_MONOSPACE, MATERIAL_TAB_BAR } from '../ui/theme/Token';
import { localeString, localeStringFormat } from '../ui/theme/LocaleText';

@ComponentV2
export struct ComposePage {
  @Param model: AppViewModel = new AppViewModel();
  @Param dispatch: AppDispatch | null = null;
  @Param navStack: NavPathStack | null = null;
  @Param initialTargets: string[] = [];
  /** 分享回链预置载荷（系统分享面板投递——文件分支预选 URIs/文本分支预填，目标待选）。 */
  @Param initialShare: ShareHandoff | null = null;
  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }
  /** 剪贴板导入态预览注入（开发验证面——种子仅存自检台域，产品路径恒 null）。 */
  @Param clipboardSeed: ComposeClipboardSeed | null = null;
  @Local vm: ComposeViewModel = new ComposeViewModel();
  @Local pickerVisible: boolean = false;

  aboutToAppear(): void {
    this.vm.setTargets(this.initialTargets);
    if (this.initialShare !== null) {
      if (this.initialShare.uris.length > 0) {
        // 文件分支：分享 URIs 经 fs.stat 取 size+文件名预选（默认勾选，发送构造 FileMetadata）
        this.vm.addFilesFromUris(this.initialShare.uris);
        this.vm.panel = 'file';
      } else if (this.initialShare.text !== '') {
        // 文本分支：分享文本预填文本面板（clipboard.txt 包装发送）
        this.vm.text = this.initialShare.text;
        this.vm.panel = 'text';
      }
    }
    if (this.clipboardSeed !== null) {
      this.vm.importedText = this.clipboardSeed.text;
      this.vm.importedImage = this.clipboardSeed.image;
      this.vm.panel = 'clipboard';
    }
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
  }

  private peers(): PeerView[] {
    const snapshot = this.model.snapshot;
    return snapshot !== null ? snapshot.peers : [];
  }

  private targetAlias(fingerprint: string): string {
    for (const peer of this.peers()) {
      if (peer.fingerprint === fingerprint) {
        return peer.noteAlias !== null && peer.noteAlias !== '' ? peer.noteAlias : peer.alias;
      }
    }
    return fingerprint;
  }

  private stringOf(res: Resource): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeString(context, res);
  }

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

  /** compose-bar 摘要第三形态：剪贴板 · 类型 · 大小（未导入呈现占位）。 */
  private clipboardSummary(): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (this.vm.importedText !== null) {
      return localeStringFormat(context, $r('app.string.compose_summary_clipboard'),
        this.stringOf($r('app.string.clipboard_kind_text')), this.formatSize(this.vm.importedText.byteLength));
    }
    if (this.vm.importedImage !== null) {
      return localeStringFormat(context, $r('app.string.compose_summary_clipboard'),
        this.stringOf($r('app.string.clipboard_kind_image')), this.formatSize(this.vm.importedImage.size));
    }
    return this.stringOf($r('app.string.compose_summary_clipboard_empty'));
  }

  private summary(): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    let base: string;
    if (this.vm.panel === 'file') {
      base = localeStringFormat(context, $r('app.string.compose_summary_files'),
        this.vm.checkedCount(), this.formatSize(this.vm.checkedBytes()));
    } else if (this.vm.panel === 'text') {
      base = localeStringFormat(context, $r('app.string.compose_summary_text'), this.vm.text.length);
    } else {
      base = this.clipboardSummary();
    }
    if (this.vm.targets.length > 1) {
      base += ` · ${localeStringFormat(context, $r('app.string.compose_summary_batch'), this.vm.targets.length)}`;
    }
    return base;
  }

  private canSend(): boolean {
    return this.dispatch !== null &&
      composeCanSend(this.vm.targets.length, this.vm.panel, this.vm.checkedCount(), this.vm.text.length,
        this.vm.clipboardImported());
  }

  /** 导入失败原因→文案键映射（64MB 超限/空/类型不符/不可用/异常透传）。 */
  private importRejectToast(reason: string): void {
    if (reason === 'oversize' || reason === 'pixel_oversize') {
      this.model.enqueueToast(this.stringOf($r('app.string.clipboard_too_large')));
      return;
    }
    if (reason === 'clipboard_empty') {
      this.model.enqueueToast(this.stringOf($r('app.string.clipboard_empty')));
      return;
    }
    if (reason === 'mime_mismatch') {
      this.model.enqueueToast(this.stringOf($r('app.string.clipboard_mime_mismatch')));
      return;
    }
    if (reason === 'clipboard_unavailable') {
      this.model.enqueueToast(this.stringOf($r('app.string.clipboard_unavailable')));
      return;
    }
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.model.enqueueToast(localeStringFormat(context, $r('app.string.clipboard_import_failed'), reason));
  }

  /** 粘贴导入（用户可见交互触发——D1 甲；失败态 Toast 如实呈现）。 */
  private importClipboard(kind: 'text' | 'image'): void {
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null) {
      return;
    }
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.vm.importClipboard(kind, dispatch, context.cacheDir).then((reason: string): void => {
      if (reason !== '') {
        this.importRejectToast(reason);
      }
    });
  }

  private pickFiles(): void {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const picker: filePicker.DocumentViewPicker = new filePicker.DocumentViewPicker(context);
    const options: filePicker.DocumentSelectOptions = {
      maxSelectNumber: 9,
      selectMode: filePicker.DocumentSelectMode.FILE
    };
    picker.select(options).then((uris: string[]): void => {
      this.vm.addFilesFromUris(uris);
    }).catch((): void => {
      // 用户取消选择或选择器异常——静默（无文件追加）
    });
  }

  private doSend(): void {
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null) {
      return;
    }
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const param: BatchNavParam | null = this.vm.send(dispatch, this.peers(), context.filesDir, context.cacheDir);
    if (param !== null && this.navStack !== null) {
      this.navStack.pushPath({ name: 'BatchPage', param: param });
    }
  }

  private fileIcon(fileName: string): Resource {
    const mime: string = mimeFromFileName(fileName);
    if (mime.startsWith('image/')) {
      return $r('sys.symbol.picture_fill');
    }
    if (mime.startsWith('video/')) {
      return $r('sys.symbol.video');
    }
    if (mime.startsWith('text/')) {
      return $r('sys.symbol.doc_plaintext');
    }
    if (mime.startsWith('audio/')) {
      return $r('sys.symbol.music');
    }
    if (mime === 'application/zip' || mime === 'application/x-rar-compressed' ||
      mime === 'application/x-7z-compressed' || mime === 'application/x-tar' || mime === 'application/gzip') {
      return $r('sys.symbol.archivebox');
    }
    return $r('sys.symbol.doc_text');
  }

  /** 粘贴导入大按钮（文本/图片——紫域图标底座+主文案）。 */
  @Builder
  pasteImportButton(icon: Resource, label: Resource, kind: 'text' | 'image') {
    Row({ space: SPACE_8 }) {
      Column() {
        SymbolGlyph(icon)
          .fontSize(20)
          .fontColor([tokenColor('purple', this.mode)])
      }
      .width(36)
      .height(36)
      .borderRadius(RADIUS_ICON)
      .backgroundColor(tokenColor('purpleSoft', this.mode))
      .justifyContent(FlexAlign.Center)
      Text(label)
        .fontSize(FONT_BODY)
        .fontWeight(FontWeight.Medium)
        .fontColor(tokenColor('textPrimary', this.mode))
    }
    .width('100%')
    .height(56)
    .padding({ left: SPACE_12, right: SPACE_12 })
    .borderRadius(RADIUS_CARD)
    .backgroundColor(tokenColor('cardBackground', this.mode))
    .onClick(() => {
      this.importClipboard(kind);
    })
  }

  /** 导入预览卡：文本截断呈现/图片缩略（沙箱路径转 file:// URI）+clipboard.txt/png 标签+大小。 */
  @Builder
  clipboardPreviewCard() {
    Column({ space: SPACE_8 }) {
      Row({ space: SPACE_8 }) {
        Text(this.vm.importedText !== null ? $r('app.string.clipboard_preview_label_txt') :
          $r('app.string.clipboard_preview_label_png'))
          .fontSize(FONT_SUBTITLE)
          .fontColor(tokenColor('purple', this.mode))
          .fontFamily(FONT_MONOSPACE)
          .padding({ left: SPACE_8, right: SPACE_8, top: 2, bottom: 2 })
          .borderRadius(RADIUS_BADGE)
          .backgroundColor(tokenColor('purpleSoft', this.mode))
        Text(this.formatSize(this.vm.importedText !== null ? this.vm.importedText.byteLength :
          (this.vm.importedImage !== null ? this.vm.importedImage.size : 0)))
          .fontSize(FONT_SUBTITLE)
          .fontColor(tokenColor('textSecondary', this.mode))
      }
      .width('100%')
      if (this.vm.importedText !== null) {
        Text(this.vm.importedText.text)
          .fontSize(FONT_SUBTITLE + 1)
          .fontColor(tokenColor('textPrimary', this.mode))
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      if (this.vm.importedImage !== null) {
        // 沙箱路径转 file:// URI 供 Image 加载（RevealGateway 同先例）
        Image(fileUri.getUriFromPath(this.vm.importedImage.path))
          .objectFit(ImageFit.Contain)
          .height(140)
          .width('100%')
          .borderRadius(RADIUS_ICON)
          .backgroundColor(tokenColor('pageBackground', this.mode))
      }
    }
    .width('100%')
    .padding(SPACE_12)
    .borderRadius(RADIUS_CARD)
    .backgroundColor(tokenColor('cardBackground', this.mode))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  clipboardPanel() {
    Column({ space: SPACE_8 }) {
      this.pasteImportButton($r('sys.symbol.doc_plaintext'), $r('app.string.clipboard_paste_import_text'), 'text')
      this.pasteImportButton($r('sys.symbol.picture_fill'), $r('app.string.clipboard_paste_import_image'), 'image')
      Text($r('app.string.clipboard_auth_hint'))
        .fontSize(FONT_SUBTITLE)
        .fontColor(tokenColor('textSecondary', this.mode))
        .width('100%')
      if (this.vm.clipboardImported()) {
        this.clipboardPreviewCard()
      }
    }
    .width('100%')
  }

  @Builder
  segmentButton(label: Resource, panel: string) {
    Text(label)
      .fontSize(FONT_BODY)
      .fontWeight(this.vm.panel === panel ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.vm.panel === panel ? tokenColor('textPrimary', this.mode) : tokenColor('textSecondary', this.mode))
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .height(36)
      .borderRadius(RADIUS_BUTTON)
      .backgroundColor(this.vm.panel === panel ? tokenColor('cardBackground', this.mode) : Color.Transparent)
      .onClick(() => {
        this.vm.panel = panel;
      })
  }

  @Builder
  fileRow(item: ComposeFileItem) {
    Row({ space: SPACE_8 }) {
      Checkbox()
        .select(item.checked)
        .selectedColor(tokenColor('brand', this.mode))
        .width(23)
        .height(23)
        .onChange((checked: boolean) => {
          if (checked !== item.checked) {
            this.vm.toggleItem(item.fileId);
          }
        })
      Column() {
        SymbolGlyph(this.fileIcon(item.fileName))
          .fontSize(16)
          .fontColor([fileTypeTint(mimeFromFileName(item.fileName), this.mode).fg])
      }
      .width(28)
      .height(28)
      .borderRadius(RADIUS_ICON)
      .backgroundColor(fileTypeTint(mimeFromFileName(item.fileName), this.mode).soft)
      .justifyContent(FlexAlign.Center)

      Column({ space: 2 }) {
        Text(item.fileName)
          .fontSize(FONT_SUBTITLE + 1)
          .fontColor(tokenColor('textPrimary', this.mode))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.formatSize(item.size))
          .fontSize(FONT_SUBTITLE - 1)
          .fontColor(tokenColor('textSecondary', this.mode))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ top: SPACE_8, bottom: SPACE_8, left: SPACE_12, right: SPACE_12 })
    .borderRadius(RADIUS_CARD)
    .backgroundColor(tokenColor('cardBackground', this.mode))
    .onClick(() => {
      this.vm.toggleItem(item.fileId);
    })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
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
          Text($r('app.string.compose_title'))
            .fontSize(FONT_TITLE_SECONDARY)
            .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
            .fontColor(tokenColor('textPrimary', this.mode))
            .layoutWeight(1)
          Row({ space: SPACE_4 }) {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(12)
              .fontColor([tokenColor('brand', this.mode)])
            Text($r('app.string.compose_add_device'))
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('brand', this.mode))
          }
          .padding({ left: SPACE_8 + 2, right: SPACE_8 + 2, top: SPACE_4 + 2, bottom: SPACE_4 + 2 })
          .borderRadius(RADIUS_BUTTON)
          .backgroundColor(tokenColor('selected', this.mode))
          .onClick(() => {
            this.pickerVisible = true;
          })
        }
        .width('100%')

        Scroll() {
          Column({ space: SPACE_12 }) {
            if (this.vm.targets.length === 0) {
              Text($r('app.string.compose_no_target'))
                .fontSize(FONT_SUBTITLE)
                .fontColor(tokenColor('textTertiary', this.mode))
                .width('100%')
            } else {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.vm.targets, (fp: string) => {
                  Row({ space: SPACE_4 }) {
                    Text(this.targetAlias(fp))
                      .fontSize(FONT_SUBTITLE)
                      .fontColor(tokenColor('textPrimary', this.mode))
                    SymbolGlyph($r('sys.symbol.xmark'))
                      .fontSize(12)
                      .fontColor([tokenColor('textSecondary', this.mode)])
                      .onClick(() => {
                        this.vm.removeTarget(fp);
                      })
                  }
                  .padding({ left: SPACE_8 + 2, right: SPACE_8 + 2, top: SPACE_4 + 2, bottom: SPACE_4 + 2 })
                  .borderRadius(RADIUS_BUTTON)
                  .backgroundColor(tokenColor('cardBackground', this.mode))
                  .margin({ right: SPACE_8, bottom: SPACE_8 })
                }, (fp: string) => fp)
              }
              .width('100%')
            }

            Row() {
              this.segmentButton($r('app.string.compose_tab_file'), 'file')
              this.segmentButton($r('app.string.compose_tab_text'), 'text')
              this.segmentButton($r('app.string.compose_tab_clipboard'), 'clipboard')
            }
            .width('100%')
            .padding(SPACE_4)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('groupBackground', this.mode))

            if (this.vm.panel === 'file') {
              Column({ space: SPACE_8 }) {
                if (this.vm.items.length === 0) {
                  Text($r('app.string.compose_file_empty'))
                    .fontSize(FONT_SUBTITLE)
                    .fontColor(tokenColor('textTertiary', this.mode))
                    .width('100%')
                    .textAlign(TextAlign.Center)
                    .padding({ top: SPACE_16, bottom: SPACE_16 })
                } else {
                  ForEach(this.vm.items, (item: ComposeFileItem) => {
                    this.fileRow(item)
                  }, (item: ComposeFileItem) => `${item.fileId}:${item.checked}`)
                }
                Row({ space: SPACE_4 }) {
                  SymbolGlyph($r('sys.symbol.plus'))
                    .fontSize(14)
                    .fontColor([tokenColor('brand', this.mode)])
                  Text($r('app.string.compose_pick_files'))
                    .fontSize(FONT_BODY)
                    .fontColor(tokenColor('brand', this.mode))
                }
                .width('100%')
                .height(44)
                .justifyContent(FlexAlign.Center)
                .borderRadius(RADIUS_BUTTON)
                .backgroundColor(tokenColor('selected', this.mode))
                .onClick(() => {
                  this.pickFiles();
                })
              }
              .width('100%')
            } else if (this.vm.panel === 'text') {
              Column({ space: SPACE_8 }) {
                TextArea({ text: this.vm.text, placeholder: $r('app.string.compose_text_placeholder') })
                  .height(160)
                  .borderRadius(RADIUS_CARD)
                  .backgroundColor(tokenColor('cardBackground', this.mode))
                  .fontColor(tokenColor('textPrimary', this.mode))
                  .onChange((value: string) => {
                    this.vm.text = value;
                  })
                Text($r('app.string.compose_text_hint'))
                  .fontSize(FONT_SUBTITLE)
                  .fontColor(tokenColor('textSecondary', this.mode))
                  .width('100%')
              }
              .width('100%')
            } else {
              this.clipboardPanel()
            }
          }
          .width('100%')
          .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SPACE_12, bottom: 120 })
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .align(Alignment.TopStart)

        Row({ space: SPACE_12 }) {
          Text(this.summary())
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textSecondary', this.mode))
            .layoutWeight(1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Button($r('app.string.compose_send'))
            .height(44)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('brand', this.mode))
            .fontColor(Color.White)
            .fontSize(FONT_BODY)
            .enabled(this.canSend())
            .onClick(() => {
              this.doSend();
            })
        }
        .width('100%')
        .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SPACE_8, bottom: SPACE_8 })
        .backgroundBlurStyle(MATERIAL_TAB_BAR)
        .backgroundColor(tokenColor('cardBackground', this.mode))
      }
      .width('100%')
      .height('100%')
      .padding({ top: SCREEN_MARGIN_TOP })
      .backgroundColor(tokenColor('pageBackground', this.mode))

      if (this.pickerVisible) {
        DevicePickerSheet({
          pickerMode: 'multi',
          peers: this.peers(),
          mode: this.mode,
          onConfirm: (fingerprints: string[]): void => {
            this.vm.addTargets(fingerprints);
            this.pickerVisible = false;
          },
          onCancel: (): void => {
            this.pickerVisible = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}