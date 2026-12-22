/**
 * QR Canvas 矩阵渲染卡（168vp，A 稿 S11）：qrMatrixOf 真实链接矩阵白底黑块
 * 渲染（静区 2 模块）；矩阵纯函数归 ui/viewmodel/QrMatrix，本组件仅承载绘制。
 * 真实链接矩阵可扫性挂真机（emulator 渲染验不含扫码结论）。
 */
import { qrMatrixOf, QrMatrix } from '../viewmodel/QrMatrix';
import { RADIUS_ICON, SPACE_8 } from '../theme/Token';

/** QR 画幅边长（A 稿 S11 钉值 168vp）。 */
const QR_SIDE_VP: number = 168;
/** 静区模块数（白边，扫码定位容差）。 */
const QR_QUIET_MODULES: number = 2;

@ComponentV2
export struct QrCodeCard {
  @Require @Param text: string;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;

  @Monitor('text')
  onTextChange(): void {
    this.draw();
  }

  /** 白底黑块重绘：暗块按模块比例放大填黑（含静区偏移）。 */
  private draw(): void {
    if (!this.ready || this.text === '') {
      return;
    }
    const matrix: QrMatrix = qrMatrixOf(this.text);
    const scale: number = QR_SIDE_VP / (matrix.size + QR_QUIET_MODULES * 2);
    const block: number = Math.ceil(scale);
    this.context.fillStyle = '#ffffff';
    this.context.fillRect(0, 0, QR_SIDE_VP, QR_SIDE_VP);
    this.context.fillStyle = '#000000';
    for (let my = 0; my < matrix.size; my++) {
      for (let mx = 0; mx < matrix.size; mx++) {
        if (!matrix.modules[my][mx]) {
          continue;
        }
        this.context.fillRect((mx + QR_QUIET_MODULES) * scale, (my + QR_QUIET_MODULES) * scale, block, block);
      }
    }
  }

  build() {
    Column() {
      Canvas(this.context)
        .width(QR_SIDE_VP)
        .height(QR_SIDE_VP)
        .onReady((): void => {
          this.ready = true;
          this.draw();
        })
    }
    .padding(SPACE_8)
    .borderRadius(RADIUS_ICON)
    .backgroundColor(Color.White)
  }
}