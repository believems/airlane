/**
 * S06 接收进度：nav-head（返回+「接收中」+「实况窗同步中」徽章）→接收卡（对端行
 * +逐文件行类型图标/文件名/行内进度/百分比+26vp 大百分比+实时速度+总进度渐变蓝）
 * →lock-hint 提示卡（点击收起）。返回不中断接收；接收中无取消钮（入站取消走
 * 对端发起）。完成/失败经历史镜像终态判定→S07（replacePath）。实况窗本体挂
 * 装配层/真机，徽章为 UI 态呈现。
 */
import { common } from '@kit.AbilityKit';
import { AppViewModel } from '../ui/AppModels';
import { AppDispatch } from '../ui/viewmodel/AppDispatch';
import { AppHost } from '../ui/AppHost';
import { ReceiveViewModel, ReceiveSavedRef } from '../ui/viewmodel/ReceiveViewModel';
import { mimeFromFileName } from '../ui/viewmodel/ComposeViewModel';
import { DoneNavParam, DoneClipboardInfo } from '../ui/viewmodel/NavParams';
import { IncomingRequest } from '../policy/IncomingTransferHandler';
import { FileLineView } from '../runtime/Snapshot';
import { ProgressTrack } from '../ui/components/ProgressTrack';
import { TokenColorMode, tokenColor, deviceTypeTint, fileTypeTint,
  RADIUS_CARD, RADIUS_ICON, RADIUS_BUTTON, SPACE_4, SPACE_8, SPACE_12, SPACE_16,
  SCREEN_MARGIN_H, SCREEN_MARGIN_TOP,
  FONT_TITLE_SECONDARY, FONT_TITLE_SECONDARY_WEIGHT, FONT_CARD_TITLE, FONT_CARD_TITLE_WEIGHT,
  FONT_BODY, FONT_SUBTITLE, FONT_PROGRESS_LARGE, FONT_PROGRESS_LARGE_WEIGHT } from '../ui/theme/Token';
import { localeString, localeStringFormat } from '../ui/theme/LocaleText';

@ComponentV2
export struct ReceiveProgressPage {
  @Param model: AppViewModel = new AppViewModel();
  @Param dispatch: AppDispatch | null = null;
  @Param navStack: NavPathStack | null = null;
  @Param sessionId: string = '';
  @Param request: IncomingRequest | null = null;
  @Param savedRef: ReceiveSavedRef = { items: [] };
  /** 色彩模式源＝模型投影（快照 appearance+系统深浅 @Trace 求值期建立依赖）。 */
  private get mode(): TokenColorMode {
    return this.model.effectiveColorMode();
  }
  @Local vm: ReceiveViewModel = new ReceiveViewModel();
  @Local hintCollapsed: boolean = false;

  aboutToAppear(): void {
    this.vm.init(this.sessionId, this.request);
    if (this.model.snapshot === null && this.dispatch !== null) {
      this.model.applySnapshot(this.dispatch.getSnapshot());
    }
    if (this.model.snapshot !== null) {
      this.vm.refresh(this.model.snapshot);
    }
  }

  aboutToDisappear(): void {
    this.vm.dispose();
  }

  @Monitor('model.snapshot')
  onSnapshotChange(): void {
    if (this.model.snapshot !== null) {
      this.vm.refresh(this.model.snapshot);
    }
    this.routeIfTerminal();
  }

  @Monitor('vm.expired')
  onWaitExpired(): void {
    this.routeIfTerminal();
  }

  private routeIfTerminal(): void {
    if (this.navStack === null) {
      return;
    }
    const terminal = this.vm.terminal;
    if (terminal === null && !this.vm.expired) {
      return;
    }
    let peerAlias: string = '';
    let fileCount: number = 0;
    if (this.request !== null) {
      peerAlias = this.request.sender.alias;
      fileCount = this.request.files.length;
    } else if (this.vm.view !== null) {
      peerAlias = this.vm.view.peerAlias;
      fileCount = this.vm.view.fileCount;
    }
    // 终态经历史镜像路由；接受-超时竞态死页兜底过期→失败态「已超时自动拒绝」
    const completed: boolean = terminal !== null && terminal.terminalState === 'completed';
    const reason: string = terminal !== null ? terminal.reason :
      this.stringOf($r('app.string.notify_timeout'));
    // 剪贴板完成态透传（收向写回簿记按落盘终路径查询；写回异步晚于终态时
    // DonePage 经快照重读补呈——此处先取构造时现势，缺省 null）
    const host: AppHost | null = AppHost.current();
    const firstPath: string = this.savedRef.items.length > 0 ? this.savedRef.items[0].finalPath : '';
    const clipboard: DoneClipboardInfo | null =
      host !== null ? host.clipboardWritebackOfPath(firstPath) : null;
    const param: DoneNavParam = {
      direction: 'incoming',
      outcome: completed ? 'completed' : 'failed',
      peerAlias: peerAlias,
      failureReason: reason,
      fileCount: fileCount,
      saved: this.savedRef.items,
      retry: null,
      clipboard: clipboard
    };
    this.navStack.replacePath({ name: 'DonePage', param: param });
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

  private formatSpeed(bps: number): string {
    if (bps < 1024) {
      return `${bps.toFixed(0)} B/s`;
    }
    if (bps < 1024 * 1024) {
      return `${(bps / 1024).toFixed(1)} KB/s`;
    }
    return `${(bps / (1024 * 1024)).toFixed(1)} MB/s`;
  }

  private totalBytes(): number {
    if (this.request === null) {
      return 0;
    }
    let total: number = 0;
    for (const file of this.request.files) {
      total += file.size;
    }
    return total;
  }

  private peerMeta(): string {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const model: string = this.request !== null ? this.request.sender.deviceModel : '';
    const count: number = this.vm.view !== null ? this.vm.view.fileCount :
      (this.request !== null ? this.request.files.length : 0);
    return localeStringFormat(context, $r('app.string.receive_peer_meta'),
      model, count, this.formatSize(this.totalBytes()));
  }

  private fileTypeOf(line: FileLineView): string {
    if (this.request !== null) {
      for (const file of this.request.files) {
        if (file.id === line.fileId) {
          return file.fileType;
        }
      }
    }
    return mimeFromFileName(line.fileName);
  }

  private fileIcon(fileType: string): Resource {
    if (fileType.startsWith('image/')) {
      return $r('sys.symbol.picture_fill');
    }
    if (fileType.startsWith('video/')) {
      return $r('sys.symbol.video');
    }
    if (fileType.startsWith('text/')) {
      return $r('sys.symbol.doc_plaintext');
    }
    if (fileType.startsWith('audio/')) {
      return $r('sys.symbol.music');
    }
    return $r('sys.symbol.doc_text');
  }

  private senderIcon(): Resource {
    const deviceType: string = this.request !== null ? this.request.sender.deviceType : 'mobile';
    if (deviceType === 'desktop') {
      return $r('sys.symbol.desktop');
    }
    if (deviceType === 'tablet') {
      return $r('sys.symbol.rectangle');
    }
    return $r('sys.symbol.phone');
  }

  @Builder
  fileLine(line: FileLineView) {
    Row({ space: SPACE_8 }) {
      Column() {
        SymbolGlyph(this.fileIcon(this.fileTypeOf(line)))
          .fontSize(16)
          .fontColor([fileTypeTint(this.fileTypeOf(line), this.mode).fg])
      }
      .width(28)
      .height(28)
      .borderRadius(RADIUS_ICON)
      .backgroundColor(fileTypeTint(this.fileTypeOf(line), this.mode).soft)
      .justifyContent(FlexAlign.Center)

      Column({ space: SPACE_4 }) {
        Row() {
          Text(line.fileName)
            .fontSize(FONT_SUBTITLE + 1)
            .fontColor(tokenColor('textPrimary', this.mode))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(`${line.progress}%`)
            .fontSize(FONT_SUBTITLE)
            .fontColor(tokenColor('textSecondary', this.mode))
        }
        .width('100%')
        ProgressTrack({ progress: line.progress, tone: 'brand', trackHeight: 4, mode: this.mode })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ top: SPACE_8, bottom: SPACE_8 })
  }

  build() {
    Scroll() {
      Column({ space: SPACE_12 }) {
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
          Text($r('app.string.receive_title'))
            .fontSize(FONT_TITLE_SECONDARY)
            .fontWeight(FONT_TITLE_SECONDARY_WEIGHT)
            .fontColor(tokenColor('textPrimary', this.mode))
            .layoutWeight(1)
          Text($r('app.string.receive_live_badge'))
            .fontSize(FONT_SUBTITLE - 1)
            .fontColor(tokenColor('brand', this.mode))
            .padding({ left: SPACE_8, right: SPACE_8, top: SPACE_4, bottom: SPACE_4 })
            .borderRadius(RADIUS_BUTTON)
            .backgroundColor(tokenColor('selected', this.mode))
        }
        .width('100%')

        Column({ space: SPACE_12 }) {
          Row({ space: SPACE_8 }) {
            Column() {
              SymbolGlyph(this.senderIcon())
                .fontSize(20)
                .fontColor([deviceTypeTint(this.request !== null ? this.request.sender.deviceType : 'mobile', this.mode).fg])
            }
            .width(42)
            .height(42)
            .borderRadius(RADIUS_ICON)
            .backgroundColor(deviceTypeTint(this.request !== null ? this.request.sender.deviceType : 'mobile', this.mode).soft)
            .justifyContent(FlexAlign.Center)

            Column({ space: SPACE_4 }) {
              Text($r('app.string.receive_from', this.request !== null ? this.request.sender.alias : ''))
                .fontSize(FONT_CARD_TITLE)
                .fontWeight(FONT_CARD_TITLE_WEIGHT)
                .fontColor(tokenColor('textPrimary', this.mode))
              Text(this.peerMeta())
                .fontSize(FONT_SUBTITLE)
                .fontColor(tokenColor('textSecondary', this.mode))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')

          if (this.vm.view !== null) {
            ForEach(this.vm.view.files, (line: FileLineView) => {
              this.fileLine(line)
            }, (line: FileLineView) => `${line.fileId}:${line.progress}`)
          }

          Row() {
            Text(`${this.vm.view !== null ? this.vm.view.sessionProgress : 0}%`)
              .fontSize(FONT_PROGRESS_LARGE)
              .fontWeight(FONT_PROGRESS_LARGE_WEIGHT)
              .fontColor(tokenColor('textPrimary', this.mode))
            Text(this.formatSpeed(this.vm.speedBps))
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('textSecondary', this.mode))
              .layoutWeight(1)
              .textAlign(TextAlign.End)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          ProgressTrack({ progress: this.vm.view !== null ? this.vm.view.sessionProgress : 0, tone: 'brand', trackHeight: 8, mode: this.mode })
        }
        .width('100%')
        .padding(SPACE_16)
        .borderRadius(RADIUS_CARD)
        .backgroundColor(tokenColor('cardBackground', this.mode))

        if (!this.hintCollapsed) {
          Row({ space: SPACE_8 }) {
            SymbolGlyph($r('sys.symbol.livephoto'))
              .fontSize(20)
              .fontColor([tokenColor('brand', this.mode)])
            Text($r('app.string.receive_lock_hint'))
              .fontSize(FONT_SUBTITLE)
              .fontColor(tokenColor('textSecondary', this.mode))
              .layoutWeight(1)
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(16)
              .fontColor([tokenColor('textTertiary', this.mode)])
          }
          .width('100%')
          .padding(SPACE_12)
          .borderRadius(RADIUS_CARD)
          .backgroundColor(tokenColor('cardBackground', this.mode))
          .onClick(() => {
            this.hintCollapsed = true;
          })
        }

        Text($r('app.string.receive_note'))
          .fontSize(FONT_SUBTITLE)
          .fontColor(tokenColor('textTertiary', this.mode))
          .width('100%')
      }
      .width('100%')
      .padding({ left: SCREEN_MARGIN_H, right: SCREEN_MARGIN_H, top: SCREEN_MARGIN_TOP, bottom: SPACE_16 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Auto)
    .align(Alignment.TopStart)
    .backgroundColor(tokenColor('pageBackground', this.mode))
  }
}
