/**
 * 终态徽章（A 稿 S02）：成功绿/失败红/取消灰/拒绝灰四态——软底+图标+文案，
 * 4vp 标签档圆角。入参为终态字符串（completed/failed/cancelled/declined，历史
 * 记录 terminalState 与状态机终态同文法）；非终态不呈现。拒绝与取消同灰档但
 * 文案分立（declined「已拒绝」语义独立，不落 cancelled 文案）。
 */
import { TokenColorMode, tokenColor, RADIUS_BADGE, SPACE_4 } from '../theme/Token';

@ComponentV2
export struct TransferBadge {
  @Require @Param state: string;
  @Param mode: TokenColorMode = 'light';

  private isTerminal(): boolean {
    return this.state === 'completed' || this.state === 'failed' ||
      this.state === 'cancelled' || this.state === 'declined';
  }

  private toneName(): string {
    if (this.state === 'completed') {
      return 'success';
    }
    if (this.state === 'failed') {
      return 'danger';
    }
    return 'textSecondary';
  }

  private softName(): string {
    if (this.state === 'completed') {
      return 'successSoft';
    }
    if (this.state === 'failed') {
      return 'dangerSoft';
    }
    return 'groupBackground';
  }

  private icon(): Resource {
    if (this.state === 'completed') {
      return $r('sys.symbol.checkmark_circle_fill');
    }
    if (this.state === 'failed') {
      return $r('sys.symbol.xmark_circle_fill');
    }
    return $r('sys.symbol.minus_circle_fill');
  }

  private label(): Resource {
    if (this.state === 'completed') {
      return $r('app.string.badge_completed');
    }
    if (this.state === 'failed') {
      return $r('app.string.badge_failed');
    }
    if (this.state === 'declined') {
      return $r('app.string.badge_declined');
    }
    return $r('app.string.badge_cancelled');
  }

  build() {
    if (this.isTerminal()) {
      Row({ space: SPACE_4 }) {
        SymbolGlyph(this.icon())
          .fontSize(12)
          .fontColor([tokenColor(this.toneName(), this.mode)])
        Text(this.label())
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(tokenColor(this.toneName(), this.mode))
      }
      .padding({ left: SPACE_4 + 2, right: SPACE_4 + 2, top: 2, bottom: 2 })
      .borderRadius(RADIUS_BADGE)
      .backgroundColor(tokenColor(this.softName(), this.mode))
    }
  }
}
