/**
 * 视觉 token 常量层（A 稿 §3 HarmonyOS Design 官方规范落地）：色彩 22 token
 * Light/Dark 双值形、五档圆角、4-8vp 间距栅格、字体层级、页签 48vp、材质六档。
 * 本批 Light 基线渲染；暗黑经同名 token 换值（token 函数双值形，Dark 值按
 * 官方暗黑 token 表对齐——雪域灰系官方未公布具体 Dark 值，此处为对齐值）。
 * 组件一律消费本层常量，不私藏色值/圆角/字号。
 */

/** 色彩模式（双值形入参：Light 基线 / Dark 同名换值）。 */
export type TokenColorMode = 'light' | 'dark';

/** 色彩 token 双值对（Light 落地值 + Dark 对齐值）。 */
export interface TokenColorPair {
  light: string;
  dark: string;
}

/** 图标底座双色调（前景 + 软底）。 */
export interface TokenTint {
  fg: string;
  soft: string;
}

/**
 * 色彩 21 token（A 稿 §3.1）：品牌高亮/品牌渐变辅/页面底/卡片底/分组底/
 * 主文字/次文字/弱文字/成功（含软底）/危险（含软底）/警示（含软底）/
 * 附加紫（含软底）/按压交互/选中交互/浮层底/浮层钮底/投影。软底为功能色
 * 派生浅底（徽章/图标底座承载）。
 */
const COLOR_TOKENS: Map<string, TokenColorPair> = new Map<string, TokenColorPair>([
  ['brand', { light: '#0A59F7', dark: '#317AF7' }],
  ['brandGradient', { light: '#4D8DFF', dark: '#5B93FF' }],
  ['pageBackground', { light: '#F1F3F5', dark: '#191A1C' }],
  ['cardBackground', { light: '#FFFFFF', dark: '#202224' }],
  ['groupBackground', { light: '#E5E5EA', dark: '#2E3033' }],
  ['textPrimary', { light: '#191A1C', dark: '#E6E6E6' }],
  ['textSecondary', { light: '#7D8798', dark: '#98A0AC' }],
  ['textTertiary', { light: '#A6AEBC', dark: '#6B7280' }],
  ['success', { light: '#1FBD7A', dark: '#23C783' }],
  ['successSoft', { light: '#E4F8EF', dark: '#123527' }],
  ['danger', { light: '#EF4B4B', dark: '#F25C5C' }],
  ['dangerSoft', { light: '#FDECEC', dark: '#3D1F1F' }],
  ['warning', { light: '#FF9E2C', dark: '#FFA940' }],
  ['warningSoft', { light: '#FFF3E2', dark: '#3D2E17' }],
  ['purple', { light: '#8A63F4', dark: '#9D7BF7' }],
  ['purpleSoft', { light: '#EFE9FD', dark: '#2B2340' }],
  ['pressed', { light: '#1A000000', dark: '#1AFFFFFF' }],
  ['selected', { light: '#330A59F7', dark: '#33317AF7' }],
  // 浮层底（Toast/多选条/自检台 toast）：dark 为 80% 分组底色叠深色页面底，
  // 浮层亮于页面底的亮度阶，深灰底白字不反转（对齐系统深色 toast 观感）。
  ['overlayBackground', { light: '#CC191A1C', dark: '#CC2E3033' }],
  // 浮层白透次级钮底/组件投影：双档同值（对比语义非主题语义；投影 dark
  // 加深候选 #33000000 属真机校准项）。
  ['overlayButton', { light: '#33FFFFFF', dark: '#33FFFFFF' }],
  ['shadowColor', { light: '#1A000000', dark: '#1A000000' }],
  // 悬浮胶囊玻璃底色（浅色白透/深色深灰透，叠 COMPONENT_THICK 模糊呈玻璃
  // 质感；60% 透明度初值为方向锚，真机观感校准项）。
  ['floatBarBackground', { light: '#99FFFFFF', dark: '#99202224' }]
]);

/** token 函数双值形：按色彩模式取同名 token 值（暗黑同名换值单口）。 */
export function tokenColor(name: string, mode: TokenColorMode): string {
  const pair: TokenColorPair | undefined = COLOR_TOKENS.get(name);
  if (pair === undefined) {
    return mode === 'light' ? '#191A1C' : '#E6E6E6';
  }
  return mode === 'light' ? pair.light : pair.dark;
}

/** 品牌渐变端色（进度条/渐变按钮：品牌高亮→品牌渐变辅，A 稿 S05 渐变蓝）。 */
export function brandGradientColors(mode: TokenColorMode): string[] {
  return [tokenColor('brand', mode), tokenColor('brandGradient', mode)];
}

/**
 * 设备类型底座色（A 稿 S01 dev-card：mobile 蓝/desktop 紫/tablet 绿；
 * 其余类型回落次文字中性色）。
 */
export function deviceTypeTint(deviceType: string, mode: TokenColorMode): TokenTint {
  if (deviceType === 'mobile') {
    const tint: TokenTint = { fg: tokenColor('brand', mode), soft: tokenColor('selected', mode) };
    return tint;
  }
  if (deviceType === 'desktop') {
    const tint: TokenTint = { fg: tokenColor('purple', mode), soft: tokenColor('purpleSoft', mode) };
    return tint;
  }
  if (deviceType === 'tablet') {
    const tint: TokenTint = { fg: tokenColor('success', mode), soft: tokenColor('successSoft', mode) };
    return tint;
  }
  const tint: TokenTint = { fg: tokenColor('textSecondary', mode), soft: tokenColor('groupBackground', mode) };
  return tint;
}

/**
 * 文件类型图标域色（A 稿 S02 五类域色+剪贴板/文本紫域）：按 MIME 前缀映射，
 * 未识别类型回落文档蓝。
 */
export function fileTypeTint(fileType: string, mode: TokenColorMode): TokenTint {
  if (fileType.startsWith('image/')) {
    const tint: TokenTint = { fg: tokenColor('success', mode), soft: tokenColor('successSoft', mode) };
    return tint;
  }
  if (fileType.startsWith('video/')) {
    const tint: TokenTint = { fg: tokenColor('warning', mode), soft: tokenColor('warningSoft', mode) };
    return tint;
  }
  if (fileType.startsWith('text/') || fileType === 'clipboard') {
    const tint: TokenTint = { fg: tokenColor('purple', mode), soft: tokenColor('purpleSoft', mode) };
    return tint;
  }
  if (fileType === 'application/zip' || fileType === 'application/x-rar-compressed' ||
    fileType === 'application/x-7z-compressed' || fileType === 'application/x-tar' ||
    fileType === 'application/gzip') {
    const tint: TokenTint = { fg: tokenColor('textSecondary', mode), soft: tokenColor('groupBackground', mode) };
    return tint;
  }
  const tint: TokenTint = { fg: tokenColor('brand', mode), soft: tokenColor('selected', mode) };
  return tint;
}

/** 五档圆角（A 稿 §3.2 官方核心规格）。 */
export const RADIUS_BADGE: number = 4;
export const RADIUS_ICON: number = 8;
export const RADIUS_CARD: number = 16;
export const RADIUS_BUTTON: number = 20;
export const RADIUS_SHEET: number = 32;

/** 4-8vp 间距栅格（A 稿 §3.3：基数 4/8，卡片间距 12）。 */
export const SPACE_4: number = 4;
export const SPACE_8: number = 8;
export const SPACE_12: number = 12;
export const SPACE_14: number = 14;
export const SPACE_16: number = 16;
export const SPACE_28: number = 28;
export const SPACE_36: number = 36;

/** 屏幕边距（左右 16/顶 36/底 28，官方口参数）。 */
export const SCREEN_MARGIN_H: number = 16;
export const SCREEN_MARGIN_TOP: number = 36;
export const SCREEN_MARGIN_BOTTOM: number = 28;

/** 行内边距 14×16（A 稿 §3.3 行规格）。 */
export const ROW_PADDING_V: number = 14;
export const ROW_PADDING_H: number = 16;

/** 底部页签（平铺式 48vp+图标 24vp+文字 10vp）。 */
export const TAB_BAR_HEIGHT: number = 48;
export const TAB_ICON_SIZE: number = 24;
export const TAB_TEXT_SIZE: number = 10;

/**
 * 悬浮胶囊导航栏规格（BOSS 参考图定标）：左右边距 16/底边距 12（指示条
 * inset 由根 Stack 避让承接不双计）/高 64（横屏矮视口紧凑兜底 48）/圆角
 * 高度之半全圆角（由高度派生）。lg 侧边页签不悬浮（TabBarStyle.SIDEBAR）。
 */
export const FLOAT_BAR_MARGIN_H: number = 16;
export const FLOAT_BAR_MARGIN_B: number = 12;
export const FLOAT_BAR_HEIGHT: number = 64;
export const FLOAT_BAR_HEIGHT_COMPACT: number = 48;

/**
 * 一多断点与限宽数值单源（A 稿 §9 大屏/折叠一多断点表，官方 sm/md/lg 断点同值）：
 * sm<600vp 单列+底部页签；md 600-840vp Navigation 分栏；lg≥840vp 侧边页签+
 * 全屏流居中限宽。断点枚举直译三分支消费本常量，零第二映射源。
 */
export const BREAKPOINT_MD: number = 600;
export const BREAKPOINT_LG: number = 840;
/**
 * 矮视口紧凑阈值（vp）：宽断点只描述横向形态，手机横屏虽宽但视口矮
 * （≈300vp），分栏/侧边页签会留半屏空栏且纵向裁切——矮视口强制 sm 单列
 * 全宽可滚（紧凑形态），高视口（平板/折叠展开）保持宽断点分栏。
 */
export const COMPACT_HEIGHT: number = 480;
/** 全屏流（S04/S05/S06/S07）md/lg 居中内容列限宽（操作流单列卡片不并排）。 */
export const FLOW_MAX_WIDTH: number = 600;
/** lg 侧边页签竖列导航宽度。 */
export const SIDE_BAR_WIDTH: number = 96;

/** 字体层级（A 稿 §3.4：HarmonyOS Sans 全局默认族，等宽 monospace）。 */
export const FONT_TITLE_LARGE: number = 32;
export const FONT_TITLE_LARGE_WEIGHT: number = 750;
export const FONT_TITLE_SECONDARY: number = 18;
export const FONT_TITLE_SECONDARY_WEIGHT: number = 700;
export const FONT_CARD_TITLE: number = 16;
export const FONT_CARD_TITLE_WEIGHT: number = 600;
export const FONT_BODY: number = 15;
export const FONT_SUBTITLE: number = 11.5;
export const FONT_PROGRESS_LARGE: number = 26;
export const FONT_PROGRESS_LARGE_WEIGHT: number = 750;
export const FONT_MONOSPACE: string = 'monospace';

/** 进度最短动画 400ms（A 稿 §6 官方进度条规范）。 */
export const PROGRESS_MIN_ANIMATION_MS: number = 400;

/** Toast 消隐 2.3s / 拒收气泡消隐 5.2s / 应用内通知卡消隐 4.6s（A 稿 5.8/5.6/5.7）。 */
export const TOAST_DURATION_MS: number = 2300;
export const REJECT_BUBBLE_DURATION_MS: number = 5200;
export const NOTICE_DURATION_MS: number = 4600;

/** S07 完成钮自动回主页倒计时 10s（成功完成态；主动交互即取消）。 */
export const DONE_COUNTDOWN_SECONDS: number = 10;

/** 改名输入上限 30 字（A 稿 5.4）。 */
export const RENAME_MAX_LENGTH: number = 30;

/**
 * 材质五档（A 稿 §3.5 沉浸光感，ArkUI material 承载）：页签条/主按钮条
 * THIN+渐变蒙层、顶部悬浮 ULTRA_THIN、居中对话框 THICK、半模态 ULTRA_THICK；
 * 气泡/通知卡走系统通知样式对齐（非模糊档）。用户三档强度系统级跟随，
 * 应用不自建材质开关。
 */
export const MATERIAL_TAB_BAR: BlurStyle = BlurStyle.COMPONENT_THIN;
export const MATERIAL_CAPSULE: BlurStyle = BlurStyle.COMPONENT_ULTRA_THIN;
export const MATERIAL_DIALOG: BlurStyle = BlurStyle.COMPONENT_THICK;
export const MATERIAL_SHEET: BlurStyle = BlurStyle.COMPONENT_ULTRA_THICK;
/** 悬浮胶囊玻璃材质（THICK 档模糊+floatBarBackground 玻璃底色双值对；
 *  colorMode 随 effectiveColorMode——app 深浅与系统不一致时色温正确）。 */
export const MATERIAL_FLOAT_BAR: BlurStyle = BlurStyle.COMPONENT_THICK;

/** 遮罩色（覆盖层 scrim：30% 黑，点按行为由各覆盖层规格定义）。 */
export const SCRIM_COLOR: string = '#4D000000';
