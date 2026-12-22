/**
 * S02 历史（tab=history）：强调型大标题头（标题+副题+清空钮）→方向分段条
 * （接收/发送）→搜索框（文件名/对端名实时过滤）→时间 chips（全部/今天/近 7 天）
 * →类型 chips（全部/图片/视频/文档/压缩包/剪贴板）→记录行列表→空态。
 * 记录行=38vp 类型图标底座+主名+方向化副行（来自/发往 X·时间·大小）+三态徽章；
 * 失败行附原因展开行，出站失败行附重试钮（仅 isRetryableFailure+retrySpecs 表
 * 可达使能——进程重启表空禁用如实呈现）。记录行点击无动作（打开/定位文件=揭示
 * 等价物归阶段 4，历史记录无源路径）。清空=方向化确认对话框→仅清当前方向。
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
  @Param mode: TokenColorMode = 'light';
  @Local vm: HistoryViewModel = new HistoryViewModel();

  aboutToAppear(): void {
    this.vm.direction = this.initialDirection;
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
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

  /** 重试钮使能=出站失败+失败码可重试+retrySpecs 表可达（进程重启表空禁用）。 */
  private retryEnabled(record: HistoryEntryRecord): boolean {
    return this.dispatch !== null && this.dispatch.retrySessionForHistory(record) !== null;
  }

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
      }
    }
    .width('100%')
    .padding({ top: SPACE_12, bottom: SPACE_12, left: SPACE_12, right: SPACE_12 })
    .borderRadius(RADIUS_CARD)
    .backgroundColor(tokenColor('cardBackground', this.mode))
  }

  build() {
    Stack() {
      Scroll() {
        Column({ space: SPACE_12 }) {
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
        .width('100%')
        .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SCREEN_MARGIN_TOP, bottom: SPACE_28 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Auto)
      .align(Alignment.TopStart)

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