/**
 * 半模态顶部拖拽条（grab 柄）：36×4vp 圆角条，groupBackground 令牌色。
 * 自带 alignSelf(ItemAlign.Center)——各 sheet 外层 Column 为左对齐标题/正文
 * 设 alignItems(HorizontalAlign.Start)，交叉轴左对齐会连带把窄条推左；
 * alignSelf 优先于父容器 alignItems，拖拽条恒水平居中，五 sheet 统一复用。
 */
import { TokenColorMode, tokenColor } from '../theme/Token';

@ComponentV2
export struct SheetHandle {
  @Param mode: TokenColorMode = 'light';

  build() {
    Row()
      .width(36)
      .height(4)
      .borderRadius(2)
      .backgroundColor(tokenColor('groupBackground', this.mode))
      .alignSelf(ItemAlign.Center)
  }
}
