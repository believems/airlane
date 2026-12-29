# S07 完成页「完成」钮 10 秒倒计时自动点击 — 设计稿（HarmonyOS 域）

- 域：harmonyos/（单 HAP，ArkTS + ArkUI，API 26 基线）
- 落点核心：`entry/src/main/ets/pages/DonePage.ets`
- 前置物性质：superpowers specs 设计稿
- 实施排期：互传修复任务测试通过后派工（同工作树串行）；本稿＋评审闭环先行
- 引用口径：仓库行号以 HEAD `5f55064` 为基准（互传修复已合流，锚点实核）；
  实施以符号定位（§3.7）。SDK 契约引自
  `C:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/`
  （component/common.d.ts、component/nav_destination.d.ts、
  api/@ohos.arkui.observer.d.ts、api/@ohos.arkui.UIContext.d.ts，均实核）。

---

## 1. 背景与目标

S07 完成页（DonePage）是接收/发送终态的落点屏：成功英雄卡＋底部双钮
（「查看历史」/「完成」）。「完成」钮手点回 S01（DonePage `done_done` 钮
onClick 内 `navStack.clear()`，`DonePage.ets:291-302`）。互传是高频短
流程，完成后用户多数情况无后续操作，停留 S07 需手动一点才能回主页。

目标：成功完成态下「完成」钮承载 10 秒倒计时（文案逐秒递减），归零自动
触发与手点完全相同的动作（回 S01）；用户任何主动交互即取消倒计时，把
控制权交还用户。失败态不计倒计时，保留重试入口。

非目标：Win/macOS 完成卡同款能力（另列对齐件，不在本稿范围）；倒计时
时长的用户配置面（不做）；失败态自动重试（不做）。

## 2. 已定案决策（BOSS 2026-12-26 委托协调席推荐案，不再开决策点）

1. 倒计时 10 秒，显示在「完成」按钮文案上（如「完成 (10s)」逐秒递减），
   归零自动触发**与手点完全相同的动作**（回 S01 主页，走既有导航 seam）。
2. **只计成功完成态**（接收/发送/剪贴板完成）；失败态不计（保留重试入口
   给用户）。
3. **用户任何主动交互（点击/滚动）即取消本次倒计时**（防自动跳走打断用户
   看保存路径/冲突重命名说明/剪贴板预览）；取消后只剩手点。
4. 范围仅 harmonyos/；Win/macOS 完成卡同款另列对齐件不在本稿。
5. 实施排期＝互传修复任务测试通过后才派工（同工作树串行）；本设计稿＋
   评审闭环先行。

## 3. 勘察结论（设计依据，全部实核）

### 3.1 DonePage 现状

- `DonePage.ets:24-29`：`@ComponentV2` 自定义组件，`@Param navStack:
  NavPathStack | null`、`@Param param: DoneNavParam | null`。**非 @Entry 页**
  ——产品主导航栈内仅 Index 为 @Entry（`Index.ets:228`）；全仓其余 @Entry
  为自检台 `PocDiscovery.ets:545`、分享落点 `share/ShareLandingPage.ets:13`、
  卡片 `widget/pages/ServiceCard2x2.ets:12`/`ServiceCard2x4.ets:19`，均与
  DonePage 无涉。`onPageShow/onPageHide` 在本组件不可用。
- `DonePage.ets:38-43`：`aboutToAppear` 初始化剪贴板载荷＋英雄卡弹性入场
  （`animateTo` springMotion）。push/replace 两路进入均触发本钩子（组件创建
  即触发）。
- `DonePage.ets:49-62`：`@Monitor('model.snapshot')` 剪贴板写回异步补呈——
  收向完成且 clipboard 缺省时，快照变化重读 `AppHost.clipboardWritebackOfPath`
  补呈紫徽章/预览。被动数据驱动，无用户手势参与。
- `DonePage.ets:74-76`：`completed()`＝`param.outcome === 'completed'`，
  成功态判定单源（接收/发送/剪贴板完成共用；剪贴板完成态只是 completed ＋
  写回载荷在位，`DonePage.ets:65` clipboardActive）。
- 「完成」钮 `Button($r('app.string.done_done'))`，onClick 仅
  `navStack.clear()`（`DonePage.ets:291-302`，符号锚 `done_done` 钮）。
- 「查看历史」钮 onClick `onOpenHistory(direction)`＋`navStack.clear()`
  （`DonePage.ets:278-290`）。
- 失败态出站重试钮（`DonePage.ets:203`＋`canRetry` :118）。
- 根 Column 包裹全部内容（:142，Scroll 内容区 :143＋底部双钮 Row）——
  页面级触摸捕获的单点落位。
- DonePage 当前**无 aboutToDisappear**（全文件实核）；定时器/观察者清理
  钩子需新增。

### 3.2 S07 路由与导航 seam

- 进入 S07 两路：
  - 收向：`ReceiveProgressPage.ets:104` `replacePath({ name: 'DonePage' })`
    （终态路由 `routeIfTerminal`，`ReceiveProgressPage.ets:67` 起）；
  - 发向：`BatchPage.ets:252` `pushPath({ name: 'DonePage' })`
    （`viewResult`，`BatchPage.ets:219` 起）。
  两路均创建新 DonePage 组件实例 → `aboutToAppear` 是统一创建 seam。
- 宿主分发：`Index.ets:127-138` 全局 `@Builder productPageMap` 的 DonePage
  分支，NavDestination 内 FlowNavShell 薄壳包装（`FlowNavShell.ets:12-33`，
  sm 全宽透传 / md/lg 限宽居中，无自身手势/滚动逻辑）。
- `Index.ets:279-284`：`navStack.setInterception({ didShow })` 单 seam 更新
  `navStackDepth`（悬浮胶囊可见性消费，`Index.ets:355-358`）。clear 落定后
  didShow 触发 → 胶囊自动回现。**自动触发走 clear() 即天然复用本 seam，
  零改动。**
- clear() 幂等有既有消费先例：页签切换恒 clear（`Index.ets:529-532`
  onChange）、回链 home/history clear（`Index.ets:394,399`）——空栈再 clear
  无操作是仓内常态。
- `NavParams.ets:85-97`：`receiveNavAction` 去重纯函数——治理的是 **S06 进入**
  的 push/replace 叠栈（栈顶已 S06 → replace），消费点 `Index.ets:419-423`。
  S07 的退出动作是 `clear()`（全栈清空，幂等），不存在叠栈问题；防双跳靠
  定时器单发＋clear 幂等（§6），不需要新去重函数。
- 回链意图：`AppModels.ets:121` `@Trace navIntent` 单槽，`Index.ets:376-384`
  @Monitor 消费 → `navigate`（`Index.ets:391-424`）。倒计时期间新接收完成
  经此推 S06 盖顶（边缘场景 §7.4）。
- 模态覆盖层：接收确认卡/PIN 对话框渲染于 Index 根 Stack 的 overlayLayer
  （`Index.ets:564` 消费 `model.overlay`，builder :459 起），是 DonePage 根
  Column 的**兄弟子树**——其触摸不冒泡进 DonePage（§5.3 覆盖层取消边）。
  `AppModels.ets:118` `@Trace overlay: OverlayState | null` 实核在位。
- 返回手势：`Index.ets:427-438` `onBackPress` 默认交弹栈 → DonePage 弹出
  销毁 → aboutToDisappear 清理兜底。

### 3.3 前后台桥现状

- `EntryAbility.ets:101-113`：onForeground/onBackground → `AppHost.setForeground`。
- `AppHost.ets:337`：`foregroundValue` 为 **private 普通字段**（非
  @Trace，不投影进 model）；`setForeground`（`AppHost.ets:431-440`）只
  驱动覆盖层泵与实况窗，**无页面可订阅的可见性旗标**。DonePage 若走 model
  订阅需新开投影面——主选设计不选（§5.4 选 uiObserver，单文件自足）。

### 3.4 i18n 实况（「三语」前提核实）

- locale 目录实核：`entry/src/main/resources/` 下仅 `base`（英文兜底）、
  `zh_CN`、`en_US` 三个 string.json（`dark` 仅颜色资源，`rawfile` 非文案）。
  **实际两语（中/英）三文件**，无第三语言；base 与 en_US 英文同值。
- `done_done` 键：三文件各 `string.json:640-642`——base/en_US「Done」、
  zh_CN「完成」。实施按「done_done 条目之后」符号锚定插入。
- 占位符先例：`settings_dev_console_countdown`（三文件 `string.json:156-158`）
  用 `%d`（zh「再点 %d 次进入开发自检台」）；`done_file_count`
  （zh_CN `string.json:608-610`「%d 个文件」）同 `%d` 形态。
- 命令式取串：`LocaleText.ets:23-31` `localeString`/`localeStringFormat`
  按应用偏好语言覆写 locale 解析（与 $r 渲染同口径）——按钮文案动态取串
  必须走此模块（应用内语言偏好场景正确）。

### 3.5 既有先例与 SDK 契约实核

- 版本行连点倒数 Toast（彩蛋入口）：`SettingsPage.ets:99-117`
  `onVersionRowTap`——纯函数 `nextVersionTapCount`
  （`SettingsViewModel.ets:55-60`）＋常量 `VERSION_TAP_WINDOW_MS`/
  `VERSION_TAP_TRIGGER`（`SettingsViewModel.ets:45-48`）＋
  `localeStringFormat` 占位符文案。**模式复用：决策逻辑抽纯函数入
  viewmodel 域、常量同文件承载、文案走占位符键。** 其计数由点击事件驱动
  （无定时器）；本设计的逐秒递减与状态机需定时器＋reducer，是新增面。
- setInterval/clearInterval 先例：`EngineRuntime.ets:186,195`（心跳）、
  `HttpServerSubset.ets:293,305`（空闲回收）。
- UI 组件定时器清理先例：`ToastHost.ets:22-24`（aboutToDisappear →
  clearTimer）、`InAppNoticeCard.ets:50-54`（timerId 置 -1 哨兵）、
  `ReceiveProgressPage.ets:50-52` → `ReceiveViewModel.ets:137-144`
  （dispose 清 waitTimer，-1 哨兵）。
- **SDK 契约（全部 d.ts 实核）**：
  - `common.d.ts:23648-23656`（onVisibleAreaChange NOTE）明文不支持
    「clipping by sibling nodes, clipping by siblings of any ancestor node,
    **window-level occlusion**, and component rotation」——可见比例只计
    组件相对全部祖先节点（至窗口边界）的裁剪面积。**应用退后台（窗口级）
    与被盖顶（兄弟遮挡）均不在其计算面**；本设计不采用 onVisibleAreaChange。
  - `nav_destination.d.ts:314-345`：`VisibilityChangeReason` 枚举
    TRANSITION=0 / CONTENT_COVER=1 / **APP_STATE=2**（「Visibility changes
    due to switching between the foreground and background states」，
    since 21）；`onShown`（:696）/`onHidden`（:716）是文档化的页面可见性
    生命周期（含前后台语义）。
  - `api/@ohos.arkui.UIContext.d.ts:4838`：`getUIObserver(): UIObserver`。
  - `api/@ohos.arkui.observer.d.ts:911`：`on('navDestinationUpdate',
    callback: Callback<NavDestinationInfo>)`（since 11）；
    `NavDestinationState.ON_SHOWN=0`/`ON_HIDDEN=1`（observer.d.ts:51-71，
    与 onShown/onHidden 同一生命周期源）；`NavDestinationInfo`
    （observer.d.ts:297 起）含 `name`(:317)/`state`(:327)/`index`(:339)/
    `navDestinationId`(:359，since 12，唯一 id)。
  - `common.d.ts:26632`：自定义组件方法
    `queryNavDestinationInfo(): NavDestinationInfo | undefined`（since 11，
    仅在组件处于 NavDestination 内时有效）——DonePage 可查自身归属的
    navDestinationId，作观察者事件归属过滤。
  - `common.d.ts:20100-20104`（onTouch）：触摸事件**默认冒泡**、
    stopPropagation 才截断；「Mouse left-click events are converted to touch
    events and will also trigger this callback」——鼠标点击已入捕获面。
- **onTouch / uiObserver / queryNavDestinationInfo 全仓 grep 零命中**——
  触摸捕获与导航观察者是新增 API 面，无既有行为可回归；SDK 契约已实核，
  运行时行为（退后台触发/归属过滤/ON_SHOWN 时序）列模拟器实证硬项（§10）。

### 3.6 Token 与 host 测试基线

- `Token.ets:194-200` 已有 UI 时长常量区：`PROGRESS_MIN_ANIMATION_MS`/
  `TOAST_DURATION_MS`/`REJECT_BUBBLE_DURATION_MS`/`NOTICE_DURATION_MS`
  （后者供 `InAppNoticeCard.ets:13,54` 消费）——倒计时时长常量落此区。
- host 测试：`entry/src/test/` hypium（`describe/it/expect`，范式见
  `AnnounceTiming.test.ets:11-44`、`NavParams.test.ets:31-40`），
  `List.test.ets` 聚合注册。**基线口径＝派工时点实跑计数**：HEAD `5f55064`
  实核 487 个 it() 用例（词边界 `(^|[^A-Za-z])it\(`，互传修复任务 +21 已
  合流）。基线以派工时点实跑为准，本稿不钉死总数（预期＝基线＋16，§8）。

### 3.7 行号口径与符号锚

实施以符号定位为准（行号 HEAD `5f55064` 基准，实核吻合）：DonePage
（aboutToAppear :38、`@Monitor('model.snapshot')` :49、根 Column :142、
retry :203、view_history :278、done_done :291）、string.json（done_done
条目 :640 之后插入）、AppHost（foregroundValue :337/setForeground :431
符号）、测试面（List.test.ets 注册尾部追加）。

## 4. UI 规格

### 4.1 文案格式（新键 `done_done_countdown`，占位符承载）

| 文件 | 键值 |
|---|---|
| `resources/base/element/string.json` | `"Done (%ds)"` |
| `resources/en_US/element/string.json` | `"Done (%ds)"` |
| `resources/zh_CN/element/string.json` | `"完成 (%ds)"` |

- 示例：zh「完成 (10s)」→「完成 (9s)」→…→「完成 (1s)」→ 自动回 S01；
  en「Done (10s)」同节奏。
- 键设计取**新键带 %d 占位符**，不取「done_done ＋后缀拼接」：拼接把括号/
  空格/单位硬编码进代码，语序与标点无法随 locale 走；占位符键把整句格式
  收进资源，与 `settings_dev_console_countdown` 先例同构。单位「s」为两语
  通用符号，随键值承载（BOSS 示例形态）。
- 键数变化：**+1 键 × 3 文件 = +3 条目**（插入各文件 done_done 条目之后，
  符号锚定）。`done_done` 键值零改动——失败态与取消后仍消费。
- 取串路径：倒计时中经 `localeStringFormat(context,
  $r('app.string.done_done_countdown'), seconds)`（`LocaleText.ets:28-31`，
  应用偏好语言同口径）；非倒计时态直传 `$r('app.string.done_done')`。

### 4.2 递减节奏与归零动作

- 时长常量 `DONE_COUNTDOWN_SECONDS = 10`（Token.ets 时长区）；节拍
  `DONE_COUNTDOWN_TICK_MS = 1000`（DoneCountdown.ets，§5.1）。
- 页面显示落定（ON_SHOWN，§5.2）即显示「完成 (10s)」；每 1000ms 递减 1；
  显示序列 10→9→…→1，递减至 0 的同一 tick 内立即触发 finish()（0s 文案
  不上屏），总时长约 10s。
- 归零动作＝手点「完成」的同一 handler（§6）：清栈回 S01，无第二动作路径。
- 按钮样式（高 44/圆角/brand 底/白字）零改动，仅文案承载倒计时；
  「查看历史」钮全程静态文案。
- 倒计时仅驱动文案，不加进度环/动画（英雄卡入场动画保持现状，
  `DonePage.ets:40-42`）。

## 5. 状态机

### 5.1 逻辑承载：准入/递减/状态机全量入纯函数（host 可验）

新文件 `entry/src/main/ets/ui/viewmodel/DoneCountdown.ets`（技术标识命名，
与 `NavParams.ets`/`SettingsViewModel.ets` 纯函数承载先例同文法；命名入
宪章登记，§9.1）。全部决策逻辑（准入、递减、状态转移、归零触发判定）
为纯函数；组件只持状态＋定时器/导航副作用。

```typescript
import { DoneNavParam } from './NavParams';
import { DONE_COUNTDOWN_SECONDS } from '../theme/Token';

/** 倒计时节拍（ms）：每 tick 剩余秒减 1。 */
export const DONE_COUNTDOWN_TICK_MS: number = 1000;

/** 倒计时准入：仅成功完成态（收/发/剪贴板完成共用 completed 判定）。 */
export function doneCountdownEnabled(param: DoneNavParam | null): boolean {
  return param !== null && param.outcome === 'completed';
}

/** 剩余秒演进：递减 1，0/负输入钳 0（防御，调用方值域 {0..10}）。 */
export function nextDoneCountdownSeconds(prev: number): number {
  return prev > 0 ? prev - 1 : 0;
}

/** 状态相位：idle 未准入 / armed 待首次显示 / counting 计数中 / cancelled 终态。 */
export type DoneCountdownPhase = 'idle' | 'armed' | 'counting' | 'cancelled';
/** 驱动事件：shown/hidden 来自导航观察者（§5.4），touch/overlay 来自交互面。 */
export type DoneCountdownEvent = 'shown' | 'hidden' | 'touch' | 'overlay' | 'tick';

export interface DoneCountdownState {
  phase: DoneCountdownPhase;
  seconds: number;
}

/** 转移决策：次态＋副作用旗标（组件按旗标执行定时器/导航，决策本身零副作用）。 */
export interface DoneCountdownDecision {
  state: DoneCountdownState;
  startTimer: boolean;
  stopTimer: boolean;
  finish: boolean;
}

/** 初始态：准入成立 armed（待首次显示开计），否则 idle（永不计）。 */
export function initialDoneCountdownState(enabled: boolean): DoneCountdownState {
  return { phase: enabled ? 'armed' : 'idle', seconds: 0 };
}

/**
 * 状态机转移（纯函数）：armed 对 hidden 免疫（转场/未显示不取消）、首次
 * shown 开计；counting 态 hidden/touch/overlay 取消、tick 递减、归零 finish；
 * cancelled 终态无恢复边；idle 恒惰性。
 */
export function reduceDoneCountdown(state: DoneCountdownState,
  event: DoneCountdownEvent): DoneCountdownDecision {
  const keep: DoneCountdownDecision =
    { state: state, startTimer: false, stopTimer: false, finish: false };
  if (state.phase === 'idle' || state.phase === 'cancelled') {
    return keep;
  }
  if (state.phase === 'armed') {
    if (event === 'shown') {
      return { state: { phase: 'counting', seconds: DONE_COUNTDOWN_SECONDS },
        startTimer: true, stopTimer: false, finish: false };
    }
    if (event === 'touch' || event === 'overlay') {
      return { state: { phase: 'cancelled', seconds: 0 },
        startTimer: false, stopTimer: true, finish: false };
    }
    return keep; // hidden/tick：未显示/未开计，免疫
  }
  // counting
  if (event === 'tick') {
    const next: number = nextDoneCountdownSeconds(state.seconds);
    if (next === 0) {
      return { state: { phase: 'cancelled', seconds: 0 },
        startTimer: false, stopTimer: true, finish: true };
    }
    return { state: { phase: 'counting', seconds: next },
      startTimer: false, stopTimer: false, finish: false };
  }
  if (event === 'hidden' || event === 'touch' || event === 'overlay') {
    return { state: { phase: 'cancelled', seconds: 0 },
      startTimer: false, stopTimer: true, finish: false };
  }
  return keep; // shown：防御 no-op
}
```

`Token.ets` 时长区（`Token.ets:200` 后）新增：

```typescript
/** S07 完成钮自动回主页倒计时 10s（成功完成态；主动交互即取消）。 */
export const DONE_COUNTDOWN_SECONDS: number = 10;
```

时长是 UI 规格值（与 TOAST/NOTICE 时长同类）入 Token；节拍是定时器机制
细节，与纯函数同文件（`VERSION_TAP_WINDOW_MS` 先例）。

DonePage 侧承载（状态＋副作用，决策全委托 reducer）：

- `@Local cd: DoneCountdownState = initialDoneCountdownState(false)`——
  aboutToAppear 置 `initialDoneCountdownState(doneCountdownEnabled(this.param))`；
  每次事件整体替换（@Local 驱动重渲染）。按钮文案：`cd.phase === 'counting' &&
  cd.seconds > 0` → 占位符串，否则 `$r('app.string.done_done')`。
- `private countdownTimer: number = -1`——setInterval 句柄，-1 哨兵
  （`InAppNoticeCard.ets`/`ReceiveViewModel.ets:111` 先例）。
- `private doneNavId: string = ''`——自身 NavDestination 唯一 id（懒获取，
  §5.4 归属过滤）。
- `private navObserverCb: Callback<NavDestinationInfo> | null = null`——
  观察者回调引用（off 须同引用）。
- 以上字段均带初始值（ArkTS 严格模式类字段须初始化；countdownTimer=-1、
  doneNavId='' 哨兵），准入态 aboutToAppear 再置。
- `private applyDecision(event: DoneCountdownEvent)`：
  `const d = reduceDoneCountdown(this.cd, event); this.cd = d.state;`
  按旗标执行——startTimer → `setInterval(() => this.applyDecision('tick'),
  DONE_COUNTDOWN_TICK_MS)`；stopTimer → clearCountdownTimer()（幂等）；
  finish → `this.finish()`。
- `private finish()`：clearCountdownTimer()＋`navStack !== null →
  navStack.clear()`。**手点 onClick 与归零 finish 旗标共用此唯一出口**；
  手点路径无条件执行（失败态 idle/取消后 cancelled 也能手点回 S01），
  自动路径经 reducer 门控。

### 5.2 启动 seam：aboutToAppear 准入 ＋ ON_SHOWN 开计

**选择：`aboutToAppear`（`DonePage.ets:38`）做准入门控与观察者注册；
定时器在自身 NavDestination 的 ON_SHOWN 事件启动（§5.4 观察者）。**

理由：
1. `onPageShow` 不可用——DonePage 是 NavDestination 内的 @ComponentV2
   （`DonePage.ets:24`），非 @Entry 页（产品主导航栈内仅 Index 为 @Entry），
   onPageShow 永不触发；`aboutToAppear` 是 push（`BatchPage.ets:252`）/
   replace（`ReceiveProgressPage.ets:104`）两路进入的统一创建钩子。
2. aboutToAppear 触发于导航转场期间，页面尚未显示落定。ON_SHOWN 是
   文档化的「页面显示」生命周期（`nav_destination.d.ts:677-696`，与
   onShown 同源），显示落定后触发——**开计＝ON_SHOWN，转场不占额度，
   10 秒足额留给阅读**（触发时序列模拟器实证项，§10）。
3. 准入与开计分离消化转场竞态：armed 态对 hidden 免疫（reducer 明文），
   创建即被盖顶的极端场景（§7.5）下倒计时推迟到该页真正显示时才开始，
   符合「给用户 10 秒」的本意。

状态转移（每 DonePage 实例独立，全量由 `reduceDoneCountdown` 承载）：

```
idle（失败态/param 缺省，永不计；任何事件惰性）
armed（准入成立，待首次显示）
  ├─ shown（自身 id）──→ counting（开计 10s，startTimer）
  ├─ touch / overlay ──→ cancelled（stopTimer）
  └─ hidden / tick ──→ armed（免疫，无副作用）
counting
  ├─ tick 递减至 0 ──→ cancelled ＋ finish（stopTimer＋清栈回 S01）
  ├─ tick 未到 0 ──→ counting（seconds-1）
  ├─ hidden / touch / overlay ──→ cancelled（stopTimer）
  └─ shown ──→ counting（防御 no-op）
cancelled（终态：无恢复边；任何事件惰性，只剩手点 finish）
```

`aboutToDisappear`（新增钩子）：任何状态下清定时器＋注销观察者（§5.5）。

### 5.3 交互取消的事件捕获面

**选择：根 Column 单点 `.onTouch`（`TouchType.Down`）＋
`@Monitor('model.overlay')` 覆盖层取消边，两入口同归 reducer 取消语义。**

- 页内触摸：ArkUI 触摸事件默认冒泡（`common.d.ts:20100-20104` 契约明文，
  stopPropagation 才截断；全仓 stopPropagation 零命中），根 Column 的
  onTouch 收到页面内一切手指按下——内容区点按、Scroll 拖拽起手、底部双钮
  点按全覆盖。Down 是最早的意图信号，手指落下即取消，不等抬手/点击判定。
  鼠标左键点击经触摸转换同入捕获面（d.ts 明文）。
- **不另挂 Scroll onScroll**：滚动起手必经触摸 Down，单 seam 已覆盖；
  onScroll 还会被惯性/程序化滚动触发，语义反而不纯（「主动交互」应以手势
  为准）。
- **覆盖层取消边**：接收确认卡/PIN 对话框渲染于 Index 根
  Stack 的 overlayLayer（`Index.ets:564`），是 DonePage 根 Column 的兄弟
  子树——其触摸不冒泡进 DonePage，onTouch 捕获面护不到。DonePage 增
  `@Monitor('model.overlay')`（`AppModels.ets:118` `@Trace overlay` 实核
  在位，model 已是 @Param 零新管道）：overlay 非 null →
  `applyDecision('overlay')`。语义依据：覆盖层弹出意味着用户即将/正在
  决策（主动交互前置），与「被动补呈不取消」正交——补呈是数据到达，
  覆盖层是交互邀请。overlay 解除（null）不恢复（cancelled 终态）。
- 「完成」钮自身被点：Down 先取消倒计时，onClick 再 finish()——结果同归
  S01，无竞态（finish 幂等，§6）。「查看历史」/重试同理：Down 取消＋
  onClick 走各自导航。
- 边界清单（如实列，按决策 3 接受）：本页无输入框，不涉键盘交互；
  外接键盘/滚轮、无障碍读屏激活（不产生常规 Down 冒泡）、系统通知栏下拉
  （窗口级遮挡）不在捕获面；鼠标点击经触摸转换**已覆盖**（红利非缺口）。

### 5.4 可见性 seam：uiObserver 单文件（主选）＋定稿退路

**主选：DonePage 内 `this.getUIContext().getUIObserver().on(
'navDestinationUpdate', cb)`，aboutToAppear 注册／aboutToDisappear 注销。
零 Index/AppModels 改动，单文件自足。**

契约依据（§3.5 实核）：`UIContext.d.ts:4838` getUIObserver；
`observer.d.ts:911` on('navDestinationUpdate')；`NavDestinationState.
ON_SHOWN/ON_HIDDEN`（observer.d.ts:51-71）与 NavDestination.onShown/
onHidden 同一生命周期源——后者文档化含 APP_STATE 前后台语义
（`nav_destination.d.ts:344`，since 21；API 26 基线满足）。**不采用
onVisibleAreaChange**：其契约明文不支持窗口级遮挡与兄弟节点裁剪
（`common.d.ts:23648-23656`），退后台/被盖顶两关键场景无契约支撑。

事件归属过滤（多 DonePage 实例并存，§7.4）：

- 观察者回调收全 UIContext 的 NavDestination 状态事件，须按归属过滤：
  **navDestinationId 级匹配**（`NavDestinationInfo.navDestinationId`，
  observer.d.ts:359，唯一 id）。name 同为 'DonePage' 不足以区分实例，
  明确不取 name 级过滤。
- 自身 id 获取：`this.queryNavDestinationInfo()`（`common.d.ts:26632`，
  组件处于 NavDestination 内时有效）。**懒获取**——aboutToAppear 时组件
  可能尚未挂载（查询返 undefined），故在首个观察者回调内获取：此时导航
  已发生、组件树已挂载，查询可达；获取前查询返 undefined 则忽略该事件
  （防御）。获取后缓存 `doneNavId`，后续事件直比。
- 回调形态：

```typescript
private onNavDestinationUpdate(info: NavDestinationInfo): void {
  if (this.doneNavId === '') {
    const own: NavDestinationInfo | undefined = this.queryNavDestinationInfo();
    if (own === undefined) {
      return;
    }
    this.doneNavId = own.navDestinationId;
  }
  if (info.navDestinationId !== this.doneNavId) {
    return;
  }
  if (info.state === NavDestinationState.ON_SHOWN) {
    this.applyDecision('shown');
  } else if (info.state === NavDestinationState.ON_HIDDEN) {
    this.applyDecision('hidden');
  }
}
```

- idle（失败态）实例亦注册全局观察者：reducer 惰性门控下无害；可选按
  `doneCountdownEnabled` 门控注册以省噪声（不强制，两形态均正确）。
- 前后台语义：ON_HIDDEN（APP_STATE 源）→ counting 取消；回前台 ON_SHOWN
  到达时 cancelled 终态无恢复边——**页面不可见即取消，回前台不恢复**。
  理由：cancelled 终态使状态机无恢复边，简单可预期；用户切回应用是主动
  行为，落点应稳定（不遭「回来瞬间被自动跳走」的惊吓）；且避免后台节流
  恢复后定时器追帧连跳。回前台后只剩手点，与「取消后只剩手点」决策同口径。
- **实证闸**：observer d.ts 未逐字枚举 APP_STATE 触发（onShown/onHidden
  的 reason 枚举是文档化锚点，observer 同源推定）——退后台触发与 id 归属
  过滤列模拟器实证硬项（§10 功能链 6/8）。

**退路（定稿形态，改动面预声明）**：

**触发判据单一**：模拟器实证 uiObserver 对退后台不触发（功能链 6 不达，
APP_STATE 语义缺失）。**前置依赖预声明：退路以功能链 8 通过为前提**——
退路 shown 栈顶门控同样消费 queryNavDestinationInfo（index 归属源），
query 失效场景退路同归失效，救不了；链 8 不达一律走设计重审（§10），
不进退路。启用形态＝NavDestination.onShown/onHidden 文档化 seam
（`nav_destination.d.ts:696/716`，APP_STATE 明文）：

- `Index.ets` DonePage 分支（:127-138）NavDestination 挂
  `.onShown(() => { productNavContext.model.doneShownSeq += 1; })`、
  `.onHidden(() => { productNavContext.model.doneHiddenSeq += 1; })`
  （全局 @Builder 无状态，经 productNavContext.model 投影，与既有
  model/dispatch/nav 管道同构，零新管道形态）。
- `AppModels.ets` +`@Trace doneShownSeq: number = 0`、
  `@Trace doneHiddenSeq: number = 0` 两字段。
- DonePage 以 `@Monitor('model.doneShownSeq')`/`@Monitor('model.doneHiddenSeq')`
  替代观察者注册；归属判定：hidden 序列变化 → `applyDecision('hidden')`
  （reducer 门控——armed 免疫、cancelled 惰性，counting 至多一个实例，
  不变量保证响应归属唯一；时序有 `nav_destination.d.ts:361-363` 注记支撑：
  栈顶页生命周期回调在导航序列中最后触发，旧页 onHidden 先于新页
  onShown）；shown 序列变化 → 仅当
  `this.navStack !== null &&
  this.queryNavDestinationInfo()?.index === this.navStack.size() - 1`
  （自身为栈顶；navStack 可空守卫前置，query undefined 侧
  `undefined === number` 恒 false 天然安全）才 `applyDecision('shown')`
  （防深层 armed 实例误开计）。
- 退路改动面：Index.ets（+2 回调）、AppModels.ets（+2 @Trace 字段，初始值
  0）、DonePage.ets（Monitor 替代观察者）。**§9 零改动承诺以主选为口径；
  退路改动面在此预声明，启用即按本清单修订，不存在「退路推翻零改动」的
  矛盾——两套改动面均为定稿设计，由链 6 实证闸二选一（以链 8 通过为
  前置）。**

### 5.5 定时器与观察者清理（防泄漏/防偷跑）

- `clearCountdownTimer()` 私有方法：`countdownTimer >= 0` → clearInterval＋
  置 -1。幂等，任意态可调（stopTimer 旗标与 finish 均消费）。
- 定时器清理触发点：reducer stopTimer/finish 旗标（touch/overlay/hidden/
  归零）、**aboutToDisappear（新增）**。
- 观察者注销：aboutToDisappear 内
  `getUIObserver().off('navDestinationUpdate', this.navObserverCb)`
  （同引用注销，observer.d.ts off 契约）——组件销毁必注销，杜绝悬挂回调
  持有已销毁实例。
- aboutToDisappear 兜底覆盖：返回手势弹栈（`Index.ets:427-438`）、
  replacePath 被替换（收向新终态路由）、clear() 销毁——组件销毁必清，
  杜绝后台页定时器偷跑与句柄泄漏（`ToastHost.ets:22-24` 先例同构）。
- setInterval 句柄与观察者回调为组件私有字段，实例间不共享；多实例并存
  场景（§7.3/7.4）各清各的。

### 5.6 剪贴板异步补呈交互语义

**选择：被动补呈不取消、不重置倒计时；仅用户主动交互（含覆盖层弹出）
取消。**

- 补呈是 `@Monitor('model.snapshot')` 数据驱动（`DonePage.ets:49-62`），
  无手势参与，不属决策 3 的「主动交互」——不触取消。
- 不重置理由：重置会让自动跳走时刻随写回完成时刻漂移（写回晚到 8s 则
  跳走推迟到 18s），用户无法形成稳定预期；且补呈不改变「用户是否在看」
  的事实——真在看的用户自然会触摸/滚动，取消面已护住阅读场景。
- 残余风险如实列：预览在第 9s 补呈、用户静读不触摸时第 10s 仍会跳走。
  按决策 3 口径接受（触摸即停是护城河）；不采「触摸可停止」提示键
  （决策 3 未要求提示面）。
- 补呈逻辑本身零改动（判定/簿记/消费全保持，`DonePage.ets:49-62`）。

## 6. 自动触发语义（与手点同 handler ＋ 导航去重）

- `finish()` 私有方法：`clearCountdownTimer()`＋`navStack !== null →
  navStack.clear()`。**手点 onClick（现有内联 clear 逻辑）与 tick 归零
  finish 旗标共用此唯一出口**——动作、导航 seam、落点完全一致，无第二
  路径。手点无条件（任何相位可点）；自动经 reducer 门控（仅 counting
  归零可达）。
- 防双跳三层：
  1. **定时器单发**：归零决策 stopTimer＋finish 同帧发出，clearInterval
     先于 clear，tick 回调不可能二次进入；
  2. **clear() 幂等**：归零 tick 与用户同时点「完成」的竞态下，两次 finish
     收敛同一终态（空栈再 clear 无操作，仓内先例 `Index.ets:529-532,394,399`），
     UI 单线程序列化，无叠栈/双跳；
  3. **离页即清**：任何导航离开（查看历史/重试/返回/被替换/退后台）都经
     触摸取消、ON_HIDDEN 取消或 aboutToDisappear 清掉定时器，不存在
     「页面已走、定时器还在」的偷跳路径。
- 既有 seam 零改动复用：clear 落定 → `setInterception didShow`
  （`Index.ets:279-284`）更新栈深 → 悬浮胶囊回现（`Index.ets:355-358`）；
  回链去重 `receiveNavAction`（`NavParams.ets:92-97`）治理 S06 进入，与本
  退出动作正交，不动。S07 退出不需要新去重纯函数——clear 幂等即去重语义。

## 7. 边缘清单

| # | 场景 | 行为 |
|---|---|---|
| 7.1 | 失败态（收/发，outcome='failed'） | `doneCountdownEnabled` 返 false → idle 恒惰性；文案恒「完成」；重试钮（`DonePage.ets:203`）与失败原因呈现零改动 |
| 7.2 | 剪贴板完成态（收向 completed＋写回载荷） | 计入倒计时（completed 判定单源）；写回晚到补呈不取消不重置（§5.6） |
| 7.3 | 页面重入（再次导航到 DonePage） | push/replace 均创建新实例 → 新实例独立准入/开计；旧实例 aboutToDisappear 已清定时器＋注销观察者，无跨实例串扰 |
| 7.4 | 倒计时中收到新传输完成路由 | 新接收经 navIntent（`Index.ets:376-384`）推 S06 盖顶 → 旧 DonePage 收自身 id 的 ON_HIDDEN → counting 取消（id 级归属过滤，name 级不取）；S06 终态 replacePath 新 DonePage（`ReceiveProgressPage.ets:104`）→ 新实例全新倒计时；新页 finish 的 clear 清全栈（含旧 DonePage），无僵尸、无旧定时器偷跳清新页 |
| 7.5 | 创建即被盖顶（转场中 S06 已压上） | armed 态对 hidden 免疫（reducer 明文）；待该页真正显示（自身 ON_SHOWN）才开计——10 秒足额给到看见页面的时刻 |
| 7.6 | 多文件群发完成态（BatchPage） | 全成（`ALL_SUCCEEDED`，`BatchPage.ets:222`）→ outcome='completed' → 计入；部分成功/全败 → 'failed' → 不计（重试入口保留） |
| 7.7 | 倒计时中点「查看历史」 | Down 取消＋onClick 走 onOpenHistory＋clear（`DonePage.ets:285-290`），落历史页，无自动跳走竞态 |
| 7.8 | 倒计时中返回手势 | 弹栈销毁 → aboutToDisappear 清定时器＋注销观察者；落点为栈下页，无偷跳 |
| 7.9 | 应用退后台/回前台 | ON_HIDDEN（APP_STATE 生命周期源）取消；回前台 ON_SHOWN 到达时 cancelled 终态不恢复，文案恒「完成」，只剩手点（§5.4；observer 退后台触发为实证硬项） |
| 7.10 | md/lg 断点（FlowNavShell 限宽右栏） | 观察者/onTouch 挂在 DonePage 自身，与断点包装正交；右栏形态同语义（模拟器实证项） |
| 7.11 | 应用内语言偏好切换（倒计时中） | 文案经 localeStringFormat 每 tick 取串，随偏好语言口径（`LocaleText.ets:28-31`）；设置页在二级栈，切换语言必经触摸→已取消，实际仅静态文案受益 |
| 7.12 | 倒计时中弹接收确认卡/PIN 对话框 | `@Monitor('model.overlay')` 非 null → overlay 事件取消（覆盖层兄弟子树触摸不达 onTouch，§5.3）；用户在覆盖层读卡/决策不被自动跳走打断；覆盖层解除不恢复 |
| 7.13 | 多 DonePage 实例并存的事件归属 | navDestinationId 级过滤（§5.4）：自身 id 懒获取缓存，异 id 事件忽略；name 级过滤明确不取（同名不足以区分） |

## 8. host 断言清单（新文件 `entry/src/test/DoneCountdown.test.ets`）

hypium 范式（`AnnounceTiming.test.ets:11-44` 同构），`List.test.ets` 增补
import＋注册调用（加法式，不动既有注册）。准入/递减/状态机决策全量入
纯函数（§5.1），host 全覆盖；定时器/观察者/触摸属 UI 集成面，归模拟器
功能链（§10）。

| it 用例 | 断言 |
|---|---|
| `enabled_completedDirections` | incoming/outgoing completed 均 true |
| `enabled_failedExcluded` | incoming/outgoing failed 均 false（重试入口保留的准入门） |
| `enabled_nullParam` | null → false（param 缺省防御） |
| `enabled_clipboardVariant` | completed＋clipboard 载荷在位 → true（剪贴板完成态计入） |
| `tick_decrement` | nextDoneCountdownSeconds：10→9、2→1、1→0 |
| `tick_clampDefensive` | 0→0、-1→0（防御输入钳 0） |
| `constants_pinned` | DONE_COUNTDOWN_SECONDS=10、DONE_COUNTDOWN_TICK_MS=1000 |
| `reducer_armedShownStarts` | armed＋shown → counting/seconds=10/startTimer=true（首次显示开计） |
| `reducer_armedHiddenImmune` | armed＋hidden → armed 无旗标（转场/未显示免疫）；armed＋tick 同惰性 |
| `reducer_armedTouchCancels` | armed＋touch / armed＋overlay → cancelled/stopTimer（开计前交互即终态，后续 shown 不开计） |
| `reducer_countingHiddenCancels` | counting＋hidden → cancelled/stopTimer/finish=false（退后台/被盖顶取消，不触发导航） |
| `reducer_countingTouchOverlayCancels` | counting＋touch / counting＋overlay → cancelled/stopTimer |
| `reducer_tickDecrement` | counting(10)＋tick → counting(9) 无旗标；counting(2)＋tick → counting(1) |
| `reducer_tickZeroFinishes` | counting(1)＋tick → cancelled/stopTimer＋finish=true（归零触发判定） |
| `reducer_cancelledTerminal` | cancelled＋shown/tick/hidden/touch 全惰性无旗标（终态无恢复边） |
| `reducer_idleInert` | idle＋shown/touch/tick 全惰性（失败态永不计）；initialDoneCountdownState(true/false) → armed/idle |

用例数：16（准入/递减/常量 7＋状态机 9）。**预期总数＝派工时点基线实跑
＋16**（HEAD `5f55064` 实测 487，以派工时点实跑为准，不钉死总数）。

## 9. 零回退面与改动清单

### 9.1 改动文件清单（实施落点，主选形态）

1. `entry/src/main/ets/ui/theme/Token.ets`（+DONE_COUNTDOWN_SECONDS）
2. `entry/src/main/ets/ui/viewmodel/DoneCountdown.ets`（新：节拍常量＋
   准入/递减/reducer 纯函数＋类型）
3. `entry/src/main/ets/pages/DonePage.ets`（cd 状态/观察者注册注销/id 归属
   过滤/触摸取消/overlay Monitor/aboutToDisappear/finish 抽取/按钮文案）
4. `entry/src/main/resources/{base,en_US,zh_CN}/element/string.json`
   （各 +done_done_countdown，done_done 条目之后符号锚定）
5. `entry/src/test/DoneCountdown.test.ets`（新）＋`entry/src/test/List.test.ets`
   （注册）
6. `docs/NAMING.md`（命名登记，**先入宪章再用**——实施首个动作；参照
   `NAMING.md:844-850` 版本行连点/倒数 Toast 键的登记格式）：

| 名称 | 类别 | 语义 |
|---|---|---|
| `DONE_COUNTDOWN_SECONDS` | ui/theme 常量 | S07 完成钮自动回主页倒计时 10s（成功完成态，主动交互即取消；与 TOAST_DURATION_MS/NOTICE_DURATION_MS 同族） |
| `DONE_COUNTDOWN_TICK_MS` | ui/viewmodel 常量 | 倒计时节拍 1000ms（每 tick 剩余秒减 1） |
| `doneCountdownEnabled` | ui/viewmodel 纯函数 | 倒计时准入（仅 outcome='completed'，收/发/剪贴板完成共用判定单源） |
| `nextDoneCountdownSeconds` | ui/viewmodel 纯函数 | 剩余秒演进（递减 1，0/负输入钳 0；调用方值域 {0..10}） |
| `DoneCountdownPhase` / `DoneCountdownEvent` | ui/viewmodel 类型 | 状态相位 idle/armed/counting/cancelled；驱动事件 shown/hidden/touch/overlay/tick |
| `DoneCountdownState` / `DoneCountdownDecision` | ui/viewmodel 接口 | 状态（phase+seconds）/转移决策（次态+startTimer/stopTimer/finish 副作用旗标） |
| `initialDoneCountdownState` / `reduceDoneCountdown` | ui/viewmodel 纯函数 | 初始态（准入 armed/未准入 idle）/状态机转移（armed 对 hidden 免疫、首次 shown 开计、cancelled 终态无恢复、tick 归零 finish） |
| `done_done_countdown` | i18n 键（zh/en/base 三目录） | 倒计时钮文案：zh_CN「完成 (%ds)」/en_US 与 base「Done (%ds)」（%d 参数化占位，localeStringFormat 传 number；done 组域键连续） |
| DonePage `cd` / `countdownTimer` / `doneNavId` / `navObserverCb` | pages 页面字段 | 倒计时状态（@Local）/setInterval 句柄（-1 哨兵）/自身 NavDestination id（懒获取缓存）/观察者回调引用（off 同引用） |
| DonePage `applyDecision` / `finish` / `clearCountdownTimer` / `onNavDestinationUpdate` | pages 私有方法 | reducer 决策应用（副作用旗标执行）/手点与归零共用出口（清定时器+clear）/幂等清定时器/观察者回调（id 归属过滤+shown/hidden 分发） |

### 9.2 零回退面（主选形态）

- DonePage 既有行为：失败态呈现/重试、查看历史、英雄卡入场、剪贴板补呈、
  冲突重命名说明——全保持；「完成」钮手点动作语义不变（同一 clear）。
- i18n：`done_done` 及全部既有键值零改动；仅 +1 新键 × 3 文件。
- 导航面：**Index.ets / NavParams.ets / AppModels.ets / AppHost.ets /
  EntryAbility.ets 零改动**；setInterception、receiveNavAction、navIntent
  消费全不动。
- host 基线：派工时点既有用例零改动零回退；新测试文件加法式注册。
- Token：仅 +1 常量（时长区），既有 token 零改动。
- **退路改动面（预声明，链 6 不达且链 8 通过时启用，§5.4）**：Index.ets
  （DonePage 分支 +onShown/onHidden 两回调）、AppModels.ets（+doneShownSeq/
  doneHiddenSeq 两 @Trace 字段，初始值 0）；其余清单不变。启用即按此修订
  零改动口径，两套形态均定稿，无未设计管道。

## 10. 验证计划

**构建闸**（改动后必跑，AGENTS 口径）：

```bash
cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' assembleHap --mode module -p product=default
```

（SignHap 无签名配置跳过属预期；DEVECO_SDK_HOME 显式注入。）

**host 单测**：DevEco LocalTest 管线全量跑 `entry/src/test`（hypium），
预期＝派工时点基线实跑＋16，零失败（既有用例全绿＋新增 16）。

**模拟器功能链**（HarmonyOS 7 模拟器，Hyper-V 前置；每项链路截屏留证）：

1. 手机 LocalSend → 鸿蒙收文件成功 → S07 显示落定后文案「完成 (10s)」逐秒
   递减 → 静置归零自动回 S01（截屏：10s/5s/回 S01 后；ON_SHOWN 开计时序
   以首帧文案出现时刻实证）。
2. 收成功 → 倒计时中触摸内容区/滚动 → 文案回「完成」→ 静置 15s 不跳。
3. 收剪贴板文本（写回晚到场景）→ 补呈紫徽章/预览时倒计时不中断不重置 →
   归零回 S01（截屏补呈瞬间文案）。
4. 鸿蒙 → 手机/macOS 发送成功 → 倒计时归零回 S01。
5. 失败态（拒收/超时）→ 文案恒「完成」＋重试钮在位 → 静置 15s 不跳。
6. 倒计时中退后台 → 回前台 → 文案「完成」不恢复、不跳（**uiObserver
   APP_STATE 触发实证硬项**；不触发且链 8 通过则启用 §5.4 定稿退路重验）。
7. 倒计时中点「查看历史」→ 落历史页，无二次跳转。
8. 倒计时中新接收完成 → S06 盖顶 → 旧页不偷跳（**id 归属过滤实证硬项**：
   旧实例 ON_HIDDEN 取消、新实例 ON_SHOWN 开计，异 id 事件不串）；新终态
   页全新倒计时。
9. 倒计时中弹接收确认卡（新接收 Ask）→ 倒计时即取消（overlay Monitor）；
   读卡超 10s 不跳；接受后正常推 S06。
10. 英文环境（系统语言/应用偏好语言各一次）→「Done (10s)」格式与递减正确。
11. md/lg 断点（窗口拉宽）→ 右栏形态倒计时/取消/归零同语义。
12. 多文件群发全成 → 计入；部分成功 → 不计（重试入口保留）。

**API 实证硬项汇总**（新增 API 面无仓内先例，§3.5）：uiObserver 退后台
触发（链 6）、id 归属过滤（链 8）、ON_SHOWN 显示落定时序（链 1）、根
Column onTouch 对 Scroll/子钮的冒泡覆盖（链 2，契约已实核、运行时复核）。
失败路由（与 §5.4 对齐）：链 6 不达且链 8 通过 → 启用定稿退路重验；
链 8 不达 → 一律设计重审（退路 shown 门控同依赖 queryNavDestinationInfo，
query 失效退路同归失效，§5.4 前置依赖）；链 1/链 2 不达 → 按 §11 对应
关注点重审。

**真机**：验收延后，末段窗口合窗（AGENTS 口径）；模拟器全链通过为派工
验收基线。

## 11. 评审关注点自列

1. **uiObserver APP_STATE 实证依赖**：ON_SHOWN/ON_HIDDEN 与 onShown/
   onHidden 同源（后者 APP_STATE 文档化），observer d.ts 未逐字枚举前后台
   触发——功能链 6 为实证闸；退路已定稿（§5.4：Index 分支回调＋model
   序列槽＋栈顶归属判定，改动面预声明），触发判据单一（APP_STATE 不触发）
   且以链 8 通过为前置（query 依赖预声明）；链 8 不达走设计重审，不进
   退路。
2. **id 归属懒获取时序**：首个观察者回调内 queryNavDestinationInfo 获取
   自身 id（aboutToAppear 时可能未挂载）；获取前 undefined 忽略事件。
   挂载先于自身 ON_SHOWN（显示生命周期晚于组件挂载），注册至挂载间到达
   的事件皆他页事件，忽略无害；自身 ON_SHOWN 极端丢失时 armed 滞留，
   下次 shown（如回前台）可恢复开计——降级为迟开计而非永久失效
   （链 1/8 实证）。
3. **开计时刻＝ON_SHOWN（显示落定）**：转场不占额度，10 秒足额给阅读；
   触发时序列实证项。较「首个可见比例>0」方案语义更足（后者转场首帧露出
   即开计）。
4. **剪贴板补呈残余风险**：预览晚到（如第 9s）且用户静读不触摸时仍会归零
   跳走——按决策 3 接受；不采提示键（决策 3 未要求提示面）。
5. **setInterval 漂移**：节拍非墙钟对齐，负载下 10 tick 可能略超 10s；
   UX 倒计时非协议计时，接受；后台节流场景已被 ON_HIDDEN 取消覆盖。
6. **非触摸输入边界**：鼠标点击经触摸转换已覆盖（d.ts 明文）；外接键盘/
   滚轮、无障碍激活、系统栏下拉不取消（按决策 3 接受，如实列边界）。
7. **常量落点二分**：时长入 Token（UI 规格值，TOAST/NOTICE 同类）、节拍
   入 DoneCountdown.ets（机制细节，VERSION_TAP_WINDOW_MS 先例）——不违
   Token 单源纪律。
8. **命名入宪章**：全部新增名（文件内常量/纯函数/类型/i18n 键/页面成员）
   按 NAMING.md:844-850 先例格式登记（§9.1 表），实施首个动作先入宪章
   再用；命名本身技术直白、无航空隐喻，合宪。
9. **两语三文件**：实际中/英两语三文件（base 英文兜底）；第三语言引入时
   新键随全 locale 同步纪律走。
10. **基线口径**：派工时点实跑（HEAD `5f55064` 实测 487，不钉死预期
    总数）；新增 16 用例加法式注册。
11. **覆盖层取消边语义**：overlay 非 null 即取消（交互邀请＝主动交互
    前置），解除不恢复；与被动补呈正交。请确认此语义扩展贴决策 3 本意。
