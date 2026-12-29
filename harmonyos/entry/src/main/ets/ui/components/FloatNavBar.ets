/**
 * 悬浮胶囊玻璃导航栏（廊桥）：sm/md 底部悬浮胶囊承载三页签切换（md 全宽，
 * lg 不呈现——侧边页签不悬浮）。规格 Token 单源：左右边距 16/底边距 12/
 * 高 64（横屏矮视口紧凑 48）/圆角高度之半全圆角；材质 COMPONENT_THICK
 * 模糊+玻璃底色双值对，BackgroundBlurStyleOptions.colorMode 随生效色彩
 * 模式（app 深浅与系统不一致时色温正确）。选中态 brand/textSecondary
 * 承袭平铺页签口径。
 * 可见性归宿主 Index 状态机（栈深>0/页级覆盖层活跃/断点 lg 隐藏），本件
 * 只呈形态与转发点击；页签切换经 onTabChange 回调宿主直改 Tabs index
 * （内建 bar 隐藏态 index 直改切页，清栈语义宿主承担）。
 */
import { TokenColorMode, tokenColor, FLOAT_BAR_HEIGHT, FLOAT_BAR_HEIGHT_COMPACT,
  MATERIAL_FLOAT_BAR, TAB_ICON_SIZE, TAB_TEXT_SIZE } from '../theme/Token';

/** 胶囊页签项（图标+文案资源键，与 Tabs 内建页签同三键三语）。 */
interface FloatBarItem {
  icon: Resource;
  label: Resource;
}

@ComponentV2
export struct FloatNavBar {
  @Param currentTab: number = 0;
  @Param mode: TokenColorMode = 'light';
  /** 横屏矮视口紧凑态（高 48vp 兜底，常态 64vp）。 */
  @Param compact: boolean = false;
  @Param onTabChange: (index: number) => void = (_index: number): void => {};
  private items: FloatBarItem[] = [
    { icon: $r('sys.symbol.house'), label: $r('app.string.tab_home') },
    { icon: $r('sys.symbol.clock'), label: $r('app.string.tab_history') },
    { icon: $r('sys.symbol.gearshape'), label: $r('app.string.tab_settings') }
  ];

  private barHeight(): number {
    return this.compact ? FLOAT_BAR_HEIGHT_COMPACT : FLOAT_BAR_HEIGHT;
  }

  private itemColor(index: number): string {
    return this.currentTab === index ? tokenColor('brand', this.mode) :
      tokenColor('textSecondary', this.mode);
  }

  build() {
    Row() {
      ForEach(this.items, (item: FloatBarItem, index: number) => {
        Column({ space: 2 }) {
          SymbolGlyph(item.icon)
            .fontSize(TAB_ICON_SIZE)
            .fontColor([this.itemColor(index)])
          Text(item.label)
            .fontSize(TAB_TEXT_SIZE)
            .fontColor(this.itemColor(index))
        }
        .layoutWeight(1)
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .onClick(() => {
          this.onTabChange(index);
        })
      }, (item: FloatBarItem, index: number) => index.toString())
    }
    .width('100%')
    .height(this.barHeight())
    .borderRadius(this.barHeight() / 2)
    .backgroundColor(tokenColor('floatBarBackground', this.mode))
    .backgroundBlurStyle(MATERIAL_FLOAT_BAR, {
      colorMode: this.mode === 'dark' ? ThemeColorMode.DARK : ThemeColorMode.LIGHT
    })
  }
}