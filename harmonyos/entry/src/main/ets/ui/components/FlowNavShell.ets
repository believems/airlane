/**
 * 全屏流 NavDestination 薄壳（S04/S05/S06/S07 共用包装）：md/lg 内容列
 * ≤FLOW_MAX_WIDTH 居中+外圈页面底色（操作流单列卡片不并排）；sm 透明全宽
 * 直承（基线零变化）。底色经 @Param model 投影生效色彩模式——全局 @Builder
 * productPageMap 无状态刷新，响应式经本组件承载（SbCapsule({model}) 同构）。
 * 内容槽 @BuilderParam 由构造点尾随闭包注入页面组件。
 */
import { AppViewModel } from '../AppModels';
import { tokenColor, FLOW_MAX_WIDTH } from '../theme/Token';

@ComponentV2
export struct FlowNavShell {
  @Require @Param model: AppViewModel;
  /** sm 全宽透传（true=不限宽+透明底；md/lg 限宽+外圈底色）。 */
  @Param fullBleed: boolean = false;
  /** 内容槽默认空实现：构造点漏传尾随闭包时防御性兜底（既有构造点均显式注入）。 */
  @Builder emptyContent() {}
  @BuilderParam content: () => void = this.emptyContent;

  build() {
    Stack() {
      Column() {
        this.content()
      }
      .width('100%')
      .height('100%')
      .constraintSize({ maxWidth: this.fullBleed ? '100%' : FLOW_MAX_WIDTH })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.fullBleed ? Color.Transparent :
      tokenColor('pageBackground', this.model.effectiveColorMode()))
  }
}
