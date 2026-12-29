/**
 * S02 历史（tab=history）：强调型大标题头（标题+副题+清空钮）→方向分段条
 * （接收/发送）→搜索框（文件名/对端名实时过滤）→时间 chips（全部/今天/近 7 天）
 * →类型 chips（全部/图片/视频/文档/压缩包/剪贴板）→记录行列表→空态。
 * 记录行=38vp 类型图标底座+主名+方向化副行（来自/发往 X·时间·大小）+三态徽章；
 * 成功态行点击揭示（收向相册/文件定位·发向打开源文件，RevealOutcome Toast 回显，
 * 跳转形态挂真机）；失败/取消态点击无动作。失败行附原因展开行，出站失败行附
 * 重试钮——使能=retrySessionForHistory 只读资格判定（渲染期高频零副作用 C1），
 * 点击=HistoryViewModel.retry 单函数调 retryFromHistory 恰一入队（内存命中/
 * 设备表重建两路透明）；不可达禁用+提示。截图排除活动记录（cancelled+
 * screenshot_excluded）灰徽章+副行明示，重试钮经 terminalState!=='failed' 门槛
 * 自然排除。清空=方向化确认对话框→仅清当前方向。
 * 过滤判定单源=HistoryFilter 纯函数；快照/动作面经宿主注入。
 */
import { common } from '@kit.AbilityKit';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { HistoryViewModel, filterHistoryRecords, directionRecordCount,
  historyTimeLabel, formatHistoryBytes } from '../ui/viewmodel/HistoryViewModel';
import { mimeFromFileName } from '../ui/viewmodel/ComposeViewModel';
import { BatchNavParam, BatchSessionSeed } from '../ui/viewmodel/NavParams';
import { HistoryEntryRecord } from '../core/history/HistoryPrune';
import { RevealOutcome } from '../netstack/RevealGateway';
import { photoTypeOfMime, GallerySaveOutcome } from '../runtime/GallerySavePlan';
import { ConfirmDialog } from '../ui/components/ConfirmDialog';
import { TransferBadge } from '../ui/components/TransferBadge';
import { localeString } from '../ui/theme/LocaleText';
import { TokenColorMode, tokenColor, fileTypeTint,
  RADIUS_CARD, RADIUS_ICON, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  SCREEN_MARGIN_H, SCREEN_MARGIN_TOP, SPACE_28,
  FONT_TITLE_LARGE, FONT_TITLE_LARGE_WEIGHT, FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT,
  FONT_BODY, FONT_SUBTITLE, FONT_MONOSPACE } from '../ui/theme/Token';

@ComponentV2
export struct HistoryPage {
  @Param model: AppViewModel = new AppViewModel();
  @Param dispatch: AppDispatch | null = null;
  @Param navStack: NavPathStack | null = null;
  @Param initialDirection: 'incoming' | 'outgoing' = 'incoming';
  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }
  /** md/lg 分栏态：左记录列表+右筛选常驻栏（chips 列右栏化，A 稿 §9）。 */
  @Param splitFilters: boolean = false;
  /** 悬浮胶囊底避让量（Index 按断点/紧凑态换算注入；lg=0）。 */
  @Param floatBarInset: number = 0;
  @Local vm: HistoryViewModel = new HistoryViewModel();

  aboutToAppear(): void {
    this.vm.direction = this.initialDirection;
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
    this.syncOverlaySlot();
  }

  aboutToDisappear(): void {
    // 页销毁清自身分页槽（OR 语义：只清自身贡献不动他页）
    this.model.historyOverlayActive = false;
  }

  /** 页级覆盖层活跃复合值入 model 分页槽（OR 旗标：清空确认对话框）。 */
  @Monitor('vm.clearConfirmVisible')
  onOverlayStateChange(): void {
    this.syncOverlaySlot();
  }

  private syncOverlaySlot(): void {
    this.model.historyOverlayActive = this.vm.clearConfirmVisible;
  }

  private history(): HistoryEntryRecord[] {
    const snapshot = this.model.snapshot;
    return snapshot !== null ? snapshot.history : [];
  }

  private records(): HistoryEntryRecord[] {
    return filterHistoryRecords(this.history(), this.vm.filter(), Date.now());
  }

  private stringOf(res: Resource): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return localeString(context, res);
  }

  private toast(res: Resource): void {
    this.model.enqueueToast(this.stringOf(res));
  }

  private subline(record: HistoryEntryRecord): string {
    const prefix: string = this.stringOf(record.direction === 'incoming' ?
      $r('app.string.history_from_prefix') : $r('app.string.history_to_prefix'));
    return `${prefix} ${record.peerAlias} · ${historyTimeLabel(record.finishedAtMs, Date.now())} · ` +
      formatHistoryBytes(record.size);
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

  /**
   * 重试钮使能（C1 使能面——只读零副作用）：调 dispatch.retrySessionForHistory
   * 只读资格判定（出站失败+失败码可重试+内存 retrySpecs 命中或重建资格全过；
   * '' 占位=重建可达，null=不可达）。渲染期每行/每次刷新高频调用安全——函数体
   * 零入队零建会话零事件零落库，调 N 次与调 0 次引擎状态全同。执行面职责在
   * HistoryViewModel.retry（retryFromHistory 单函数），两函数永不合并。
   */
  private retryEnabled(record: HistoryEntryRecord): boolean {
    return this.dispatch !== null && this.dispatch.retrySessionForHistory(record) !== null;
  }

  /**
   * 重试点击执行面（C1 执行面——单函数恰一入队）：vm.retry 调 retryFromHistory
   * 一跳完成（内存命中/重建两路透明返新 sessionId）→Toast+批次页路由；null=
   * 不可达 Toast 拦截。禁两段式二跳（重建会话不在 retrySpecs 投影会 null 失灵）。
   */
  private doRetry(record: HistoryEntryRecord): void {
    const newId: string | null = this.vm.retry(this.dispatch, record);
    if (newId === null) {
      this.toast($r('app.string.history_retry_unavailable'));
      return;
    }
    this.toast($r('app.string.history_retry_started'));
    if (this.navStack !== null) {
      const seed: BatchSessionSeed = {
        sessionId: newId,
        fingerprint: record.peerFingerprint,
        alias: record.peerAlias
      };
      const param: BatchNavParam = { sessions: [seed], totalBytes: record.size, startedAtMs: Date.now() };
      this.navStack.pushPath({ name: 'BatchPage', param: param });
    }
  }

  /**
   * 成功态记录行点击揭示（收向相册/文件定位·发向打开源文件——同 dispatch 动作面，
   * sourcePath ?? '' 兜底由引擎承载）：RevealOutcome 三态 Toast 回显（opened 打开/
   * fellBackToManager 文件管理器定位/unavailable 不可用）。失败/取消态点击无动作。
   * 跳转形态本身挂真机实证（D6 预案三通道）。
   */
  /** 媒体行手动存图库资格（收向完成 ∧ 媒体 ∧ 未存 ∧ 图库开关开）。 */
  private galleryManualEligible(record: HistoryEntryRecord): boolean {
    if (record.direction !== 'incoming' || record.terminalState !== 'completed' ||
      (record.galleryUri ?? '') !== '') {
      return false;
    }
    const fileType: string = (record.fileType ?? '') !== '' ? (record.fileType ?? '') :
      mimeFromFileName(record.fileName);
    if (photoTypeOfMime(fileType) === null) {
      return false;
    }
    const snapshot = this.model.snapshot;
    return snapshot !== null ? (snapshot.settings.galleryAutoSave ?? true) : true;
  }

  /** 手动存图库（只增不删）：成功 Toast 注「下载副本仍保留」。 */
  private manualSaveRecord(record: HistoryEntryRecord): void {
    const dispatch: AppDispatch | null = this.dispatch;
    if (dispatch === null) {
      return;
    }
    dispatch.saveHistoryEntryToGallery(record).then((outcome: GallerySaveOutcome): void => {
      if (outcome.ok) {
        this.toast($r('app.string.gallery_manual_saved_keep_copy'));
      } else {
        this.toast($r('app.string.gallery_save_failed'));
      }
    }).catch((): void => {
      this.toast($r('app.string.gallery_save_failed'));
    });
  }

  private revealRecord(record: HistoryEntryRecord): void {
    if (record.terminalState !== 'completed' || this.dispatch === null) {
      return;
    }
    this.dispatch.revealHistoryEntry(record).then((outcome: RevealOutcome): void => {
      if (outcome === 'opened') {
        this.toast($r('app.string.history_reveal_open'));
      } else if (outcome === 'fellBackToManager') {
        this.toast($r('app.string.history_reveal_locate'));
      } else {
        this.toast($r('app.string.history_reveal_unavailable'));
      }
    });
  }

  /** 截图排除活动记录判定（cancelled+screenshot_excluded——灰徽章+副行明示）。 */
  private screenshotExcluded(record: HistoryEntryRecord): boolean {
    return record.terminalState === 'cancelled' && record.reason === 'screenshot_excluded';
  }

  @Builder
  segmentButton(label: Resource, direction: 'incoming' | 'outgoing') {
    Text(label)
      .fontSize(FONT_BODY)
      .fontWeight(this.vm.direction === direction ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.vm.direction === direction ? tokenColor('textPrimary', this.mode) :
        tokenColor('textSecondary', this.mode))
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .height(36)
      .borderRadius(RADIUS_BUTTON)
      .backgroundColor(this.vm.direction === direction ? tokenColor('cardBackground', this.mode) : Color.Transparent)
      .onClick(() => {
        this.vm.direction = direction;
      })
  }

  @Builder
  chip(label: Resource, selectedFn: () => boolean, onTap: () => void) {
    Text(label)
      .fontSize(FONT_SUBTITLE)
      .fontWeight(selectedFn() ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(selectedFn() ? tokenColor('brand', this.mode) : tokenColor('textSecondary', this.mode))
      .padding({ left: SPACE_12, right: SPACE_12, top: SPACE_4 + 2, bottom: SPACE_4 + 2 })
      .borderRadius(RADIUS_BUTTON)
      .backgroundColor(selectedFn() ? tokenColor('selected', this.mode) : tokenColor('cardBackground', this.mode))
      .onClick(() => {
        onTap();
      })
  }

  @Builder
  emptyCard(title: Resource, hint: Resource) {
    Column({ space: SPACE_8 }) {
      SymbolGlyph($r('sys.symbol.clock'))
        .fontSize(40)
        .fontColor([tokenColor('textTertiary', this.mode)])
      Text(title)
        .fontSize(FONT_CARD_TITLE)
        .fontWeight(FontWeight.Medium)
        .fontColor(tokenColor('textPrimary', this.mode))
      Text(hint)
        .fontSize(FONT_SUBTITLE)
        .fontColor(tokenColor('textSecondary', this.mode))
    }
    .width('100%')
    .padding({ top: SPACE_28, bottom: SPACE_28, left: SPACE_16, right: SPACE_16 })
    .borderRadius(RADIUS_CARD)
    .backgroundColor(tokenColor('cardBackground', this.mode))
  }

  @Builder
  recordRow(record: HistoryEntryRecord) {
    Column({ space: SPACE_4 }) {
      Row({ space: SPACE_8 }) {
        Column() {
          SymbolGlyph(this.fileIcon(record.fileName))
            .fontSize(18)
            .fontColor([fileTypeTint(mimeFromFileName(record.fileName), this.mode).fg])
        }
        .width(38)
        .height(38)
        .borderRadius(RADIUS_ICON)
        .backgroundColor(fileTypeTint(mimeFromFileName(record.fileName), this.mode).soft)
        .justifyContent(FlexAlign.Center)

        Column({ space: 2 }) {
          Text(record.fileName)
            .fontSize(FONT_SUBTITLE + 1.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(tokenColor('textPrimary', this.mode))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.subline(record))
            .fontSize(FONT_SUBTITLE - 0.5)
            .fontColor(tokenColor('textSecondary', this.mode))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        TransferBadge({ state: record.terminalState, mode: this.mode })
      }
      .width('100%')

      if (this.screenshotExcluded(record)) {
        Text($r('app.string.history_screenshot_excluded'))
          .fontSize(FONT_SUBTITLE - 0.5)
          .fontColor(tokenColor('textTertiary', this.mode))
          .width('100%')
      }

      // D1④ 媒体行手动存图库兜底（行内显式 SaveButton，M4-②；存量媒体可手动存，D6）
      if (this.galleryManualEligible(record)) {
        Row({ space: SPACE_8 }) {
          Text($r('app.string.gallery_save_manual'))
            .fontSize(FONT_SUBTITLE - 0.5)
            .fontColor(tokenColor('textSecondary', this.mode))
            .layoutWeight(1)
          SaveButton({ text: SaveDescription.SAVE_TO_GALLERY, buttonType: ButtonType.Capsule })
            .userCancelEvent(true)
            .onClick((event: ClickEvent, result: SaveButtonOnClickResult): void => {
              if (result === SaveButtonOnClickResult.SUCCESS) {
                this.manualSaveRecord(record);
              } else if (result !== SaveButtonOnClickResult.CANCELED_BY_USER) {
                this.toast($r('app.string.gallery_save_failed'));
              }
            })
        }
        .width('100%')
      }

      // I3 修正钉面：重试钮仅在 terminalState==='failed' 展开行呈现——截图排除
      // 活动记录 terminalState=cancelled 经此门槛自然排除（isRetryableFailure 对
      // screenshot_excluded 返 true，矩阵零改动；挡钮唯一事实门槛是终态判定，
      // 勿误改矩阵）。
      if (record.terminalState === 'failed' && record.reason !== '') {
        Row({ space: SPACE_8 }) {
          Text(record.reason)
            .fontSize(FONT_SUBTITLE - 0.5)
            .fontColor(tokenColor('danger', this.mode))
            .fontFamily(FONT_MONOSPACE)
            .layoutWeight(1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (record.direction === 'outgoing') {
            Button($r('app.string.history_retry'))
              .height(28)
              .borderRadius(RADIUS_BUTTON)
              .backgroundColor(tokenColor('selected', this.mode))
              .fontColor(tokenColor('brand', this.mode))
              .fontSize(FONT_SUBTITLE)
              .enabled(this.retryEnabled(record))
              .onClick(() => {
                this.doRetry(record);
              })
          }
        }
        .width('100%')

        if (record.direction === 'outgoing' && !this.retryEnabled(record)) {
          Text($r('app.string.history_retry_unavailable_peer'))
            .fontSize(FONT_SUBTITLE - 0.5)
            .fontColor(tokenColor('textTertiary', this.mode))
            .width('100%')
        }
      }
    }
    .width('100%')
    .padding({ top: SPACE_12, bottom: SPACE_12, left: SPACE_12, right: SPACE_12 })
    .borderRadius(RADIUS_CARD)
    .backgroundColor(tokenColor('cardBackground', this.mode))
    .onClick(() => {
      this.revealRecord(record);
    })
  }

  /** 标题头（大标题+副题+清空钮——sm/md 共用）。 */
  @Builder
  titleRow() {
    Row() {
      Column({ space: SPACE_4 }) {
        Text($r('app.string.tab_history'))
          .fontSize(FONT_TITLE_LARGE)
          .fontWeight(FONT_TITLE_LARGE_WEIGHT)
          .fontColor(tokenColor('textPrimary', this.mode))
        Text($r('app.string.history_subtitle'))
          .fontSize(FONT_SUBTITLE)
          .fontColor(tokenColor('textSecondary', this.mode))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Row({ space: SPACE_4 }) {
        SymbolGlyph($r('sys.symbol.trash'))
          .fontSize(14)
          .fontColor([tokenColor('danger', this.mode)])
        Text($r('app.string.history_clear'))
          .fontSize(FONT_SUBTITLE)
          .fontColor(tokenColor('danger', this.mode))
      }
      .padding({ left: SPACE_12, right: SPACE_12, top: SPACE_8, bottom: SPACE_8 })
      .borderRadius(RADIUS_BUTTON)
      .backgroundColor(tokenColor('dangerSoft', this.mode))
      .onClick(() => {
        this.vm.clearConfirmVisible = true;
      })
    }
    .width('100%')
  }

  /** 记录集（空态分档+记录行列表——sm/md 共用）。 */
  @Builder
  recordList() {
    if (directionRecordCount(this.history(), this.vm.direction) === 0) {
      this.emptyCard($r('app.string.history_empty_title'), $r('app.string.history_empty_hint'))
    } else if (this.records().length === 0) {
      this.emptyCard($r('app.string.history_filter_empty_title'), $r('app.string.history_filter_empty_hint'))
    } else {
      Column({ space: SPACE_8 }) {
        ForEach(this.records(), (record: HistoryEntryRecord) => {
          this.recordRow(record)
        }, (record: HistoryEntryRecord, index: number) =>
          `${index}:${record.direction}:${record.peerFingerprint}:${record.fileName}:${record.finishedAtMs}:${record.terminalState}`)
      }
      .width('100%')
    }
  }

  /** md/lg 右筛选常驻栏（方向/搜索/时间/类型 chips 竖列右栏化）。 */
  @Builder
  filterColumn() {
    Column({ space: SPACE_12 }) {
      Column({ space: SPACE_4 }) {
        this.segmentButton($r('app.string.history_dir_incoming'), 'incoming')
        this.segmentButton($r('app.string.history_dir_outgoing'), 'outgoing')
      }
      .width('100%')
      .padding(SPACE_4)
      .borderRadius(RADIUS_BUTTON)
      .backgroundColor(tokenColor('groupBackground', this.mode))

      Search({ value: this.vm.query, placeholder: $r('app.string.history_search_placeholder') })
        .height(40)
        .borderRadius(RADIUS_BUTTON)
        .backgroundColor(tokenColor('cardBackground', this.mode))
        .onChange((value: string) => {
          this.vm.query = value;
        })

      Column({ space: SPACE_8 }) {
        this.chip($r('app.string.history_time_all'), (): boolean => this.vm.timeWindow === 'all', (): void => {
          this.vm.timeWindow = 'all';
        })
        this.chip($r('app.string.history_time_today'), (): boolean => this.vm.timeWindow === 'today', (): void => {
          this.vm.timeWindow = 'today';
        })
        this.chip($r('app.string.history_time_week'), (): boolean => this.vm.timeWindow === 'week', (): void => {
          this.vm.timeWindow = 'week';
        })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      Column({ space: SPACE_8 }) {
        this.chip($r('app.string.history_type_all'), (): boolean => this.vm.fileType === 'all', (): void => {
          this.vm.fileType = 'all';
        })
        this.chip($r('app.string.history_type_image'), (): boolean => this.vm.fileType === 'image', (): void => {
          this.vm.fileType = 'image';
        })
        this.chip($r('app.string.history_type_video'), (): boolean => this.vm.fileType === 'video', (): void => {
          this.vm.fileType = 'video';
        })
        this.chip($r('app.string.history_type_document'), (): boolean => this.vm.fileType === 'document', (): void => {
          this.vm.fileType = 'document';
        })
        this.chip($r('app.string.history_type_archive'), (): boolean => this.vm.fileType === 'archive', (): void => {
          this.vm.fileType = 'archive';
        })
        this.chip($r('app.string.history_type_clipboard'), (): boolean => this.vm.fileType === 'clipboard', (): void => {
          this.vm.fileType = 'clipboard';
        })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Stack() {
      if (this.splitFilters) {
        Column({ space: SPACE_12 }) {
          this.titleRow()
          Row({ space: SPACE_12 }) {
            Scroll() {
              Column({ space: SPACE_8 }) {
                this.recordList()
              }
              .width('100%')
            }
            .layoutWeight(1)
            .height('100%')
            .scrollBar(BarState.Auto)
            .align(Alignment.TopStart)

            Scroll() {
              this.filterColumn()
            }
            .width(150)
            .height('100%')
            .scrollBar(BarState.Off)
            .align(Alignment.TopStart)
          }
          .layoutWeight(1)
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }
        .width('100%')
        .height('100%')
        .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SCREEN_MARGIN_TOP,
          bottom: SPACE_28 + this.floatBarInset })
        .alignItems(HorizontalAlign.Start)
      } else {
        Scroll() {
          Column({ space: SPACE_12 }) {
            this.titleRow()

            Row() {
              this.segmentButton($r('app.string.history_dir_incoming'), 'incoming')
              this.segmentButton($r('app.string.history_dir_outgoing'), 'outgoing')
            }
            .width('100%')
            .padding(SPACE_4)
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('groupBackground', this.mode))

            Search({ value: this.vm.query, placeholder: $r('app.string.history_search_placeholder') })
              .height(40)
              .borderRadius(RADIUS_BUTTON)
              .backgroundColor(tokenColor('cardBackground', this.mode))
              .onChange((value: string) => {
                this.vm.query = value;
              })

            Row({ space: SPACE_8 }) {
              this.chip($r('app.string.history_time_all'), (): boolean => this.vm.timeWindow === 'all', (): void => {
                this.vm.timeWindow = 'all';
              })
              this.chip($r('app.string.history_time_today'), (): boolean => this.vm.timeWindow === 'today', (): void => {
                this.vm.timeWindow = 'today';
              })
              this.chip($r('app.string.history_time_week'), (): boolean => this.vm.timeWindow === 'week', (): void => {
                this.vm.timeWindow = 'week';
              })
            }
            .width('100%')

            Scroll() {
              Row({ space: SPACE_8 }) {
                this.chip($r('app.string.history_type_all'), (): boolean => this.vm.fileType === 'all', (): void => {
                  this.vm.fileType = 'all';
                })
                this.chip($r('app.string.history_type_image'), (): boolean => this.vm.fileType === 'image', (): void => {
                  this.vm.fileType = 'image';
                })
                this.chip($r('app.string.history_type_video'), (): boolean => this.vm.fileType === 'video', (): void => {
                  this.vm.fileType = 'video';
                })
                this.chip($r('app.string.history_type_document'), (): boolean => this.vm.fileType === 'document', (): void => {
                  this.vm.fileType = 'document';
                })
                this.chip($r('app.string.history_type_archive'), (): boolean => this.vm.fileType === 'archive', (): void => {
                  this.vm.fileType = 'archive';
                })
                this.chip($r('app.string.history_type_clipboard'), (): boolean => this.vm.fileType === 'clipboard', (): void => {
                  this.vm.fileType = 'clipboard';
                })
              }
            }
            .width('100%')
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .align(Alignment.Start)

            this.recordList()
          }
          .width('100%')
          .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SCREEN_MARGIN_TOP,
            bottom: SPACE_28 + this.floatBarInset })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Auto)
        .align(Alignment.TopStart)
      }

      if (this.vm.clearConfirmVisible) {
        ConfirmDialog({
          title: this.vm.direction === 'incoming' ? $r('app.string.history_clear_incoming_title') :
            $r('app.string.history_clear_outgoing_title'),
          message: this.vm.direction === 'incoming' ? $r('app.string.history_clear_incoming_message') :
            $r('app.string.history_clear_outgoing_message'),
          danger: true,
          mode: this.mode,
          onConfirm: (): void => {
            this.vm.clearCurrent(this.dispatch);
            this.toast($r('app.string.history_cleared'));
          },
          onCancel: (): void => {
            this.vm.clearConfirmVisible = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(tokenColor('pageBackground', this.mode))
  }
}