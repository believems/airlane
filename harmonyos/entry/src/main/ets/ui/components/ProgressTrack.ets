/**
 * 线性进度轨道（A 稿 S05/S06+§6 官方进度条规范）：品牌渐变蓝填充
 * （tone 三档：进行蓝/成功绿/失败红——S05 行内进度三色）、400ms 最短动画
 * （animateTo 驱动宽度过渡）、不定态 LoadingProgress 形态（无进度值时）。
 */
import { TokenColorMode, tokenColor, brandGradientColors,
  PROGRESS_MIN_ANIMATION_MS } from '../theme/Token';

@ComponentV2
export struct ProgressTrack {
  /** 进度百分比 0-100（越界钳制）。 */
  @Param progress: number = 0;
  /** 不定态：无进度值时以 LoadingProgress 呈现。 */
  @Param indeterminate: boolean = false;
  /** 色调三档：brand 渐变蓝（进行）/success 绿（成功）/danger 红（失败）。 */
  @Param tone: string = 'brand';
  @Param trackHeight: number = 6;
  @Param mode: TokenColorMode = 'light';
  @Local displayProgress: number = 0;

  aboutToAppear(): void {
    this.displayProgress = this.clamp(this.progress);
  }

  @Monitor('progress')
  onProgressChange(): void {
    const target: number = this.clamp(this.progress);
    this.getUIContext().animateTo({ duration: PROGRESS_MIN_ANIMATION_MS, curve: Curve.EaseOut }, () => {
      this.displayProgress = target;
    });
  }

  private clamp(value: number): number {
    return Math.max(0, Math.min(100, value));
  }

  private toneColor(): string {
    if (this.tone === 'success') {
      return tokenColor('success', this.mode);
    }
    if (this.tone === 'danger') {
      return tokenColor('danger', this.mode);
    }
    return tokenColor('brand', this.mode);
  }

  @Builder
  fillBar() {
    Column()
      .width(`${this.displayProgress}%`)
      .height(this.trackHeight)
      .borderRadius(this.trackHeight / 2)
      .backgroundColor(this.toneColor())
      .linearGradient(this.tone === 'brand' ? {
        angle: 90,
        colors: [[brandGradientColors(this.mode)[0], 0.0], [brandGradientColors(this.mode)[1], 1.0]]
      } : { angle: 90, colors: [[this.toneColor(), 0.0], [this.toneColor(), 1.0]] })
  }

  build() {
    if (this.indeterminate) {
      LoadingProgress()
        .width(20)
        .height(20)
        .color(this.toneColor())
    } else {
      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height(this.trackHeight)
          .borderRadius(this.trackHeight / 2)
          .backgroundColor(tokenColor('groupBackground', this.mode))
        this.fillBar()
      }
      .width('100%')
      .height(this.trackHeight)
    }
  }
}
