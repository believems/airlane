# 鸿蒙开发自检台彩蛋入口设计稿（版本行连点 5 次进 PocDiscovery）

- 日期：2026-12-23
- 域：HarmonyOS（`harmonyos/` 单 HAP 工程）
- 基线：main@67e70b6（深色批 cf2ea3e 与 MIT 小修 67e70b6 已合流，
  2026-12-23）；施工前查验已过——settings_opensource_message 三目录
  Apache-2.0+THIRD_PARTY_NOTICES 与键集 375×3 协调席亲核（执笔侧
  `git show main` 复核在位）。施工入口闸：若派工前基线漂移，先修正
  基线再派工。行号锚点以 main@9d52df1 实证为准＋深色批合流后关于组
  区段整体 +40 行偏移注记（两态区段 diff 实证零内容差异；计划阶段
  对合流实态 re-anchor）
- 施工分支：`feature/hmos-poc-easter-egg`（施工席小Y）
- 性质：交互形态改造批（入口路径变化），PocDiscovery 页本体零改动

## 1. 需求与 BOSS 裁定

设置页「关于」组的常驻「开发自检台」入口行删除，改为安卓/鸿蒙开发者
选项式彩蛋：连续点击版本号 5 次进入自检台（PocDiscovery）。

BOSS 已拍板两项决策（原话语义）：

| 决策点 | 裁定 | 语义 |
|---|---|---|
| 进度反馈 | **乙：倒数 Toast** | 第 3 次起每次点击 Toast「再点 N 次进入开发自检台」（第 3 次 N=2、第 4 次 N=1） |
| 解锁态 | **甲：每次连点直进** | 无持久化解锁位——每次进入自检台都需重新连点 5 次，不写任何设置持久字段 |

第 1/2 次点击静默（无任何反馈），与安卓「开发者选项」彩蛋节奏一致：
前两次无感、过半后开始倒数、末次直达。

## 2. 现状实证锚点（main@9d52df1）

- `harmonyos/entry/src/main/ets/pages/SettingsPage.ets`
  - 头注 :1-13，其中 :10-11 描述关于组「/关于（版本/协议版本
    LocalSend v2.2 兼容/开源声明 MIT+NOTICE/开发自检台常驻入口）」
    （9d52df1 态引文；MIT 小修 67e70b6 合流后该行为「开源声明
    Apache-2.0+THIRD_PARTY_NOTICES」——本稿基线含该修）
  - `@Local versionName: string = ''` :40；aboutToAppear 经
    bundleManager.getBundleInfoForSelfSync 填充 :46-57（失败落 ''）
  - `toast(res: Resource)` :64-66 = `this.model.enqueueToast(this.stringOf(res))`
    ——仅收 Resource 形态，参数化文案不能走此 helper
  - `valueRow(icon, iconTint, title, valueFn, onTap)` :317——@Builder 带
    onTap 闭包参数的现役先例（开源许可行 :624 消费）
  - `plainRow(title: Resource, valueFn: () => string)` :421-434——无
    onTap 参数；仅 2 个消费点（版本行 :620、协议行 :622）
  - 关于组 :618-665：groupTitle :618 → 版本行 plainRow :620 → Divider
    :621 → 协议行 :622 → Divider :623 → 开源许可 valueRow :624-628 →
    Divider :629 → 自检台入口 Row :630-661（wrench 图标 :632 +
    settings_dev_console :643 / settings_dev_console_desc :646 双键 +
    chevron :653 + onClick router.pushUrl 'pages/PocDiscovery' :659-661，
    入口行为组内末行，其后无 Divider）
- i18n 键消费面：`settings_dev_console` / `settings_dev_console_desc`
  全仓仅 SettingsPage :643/:646 两处消费（grep 实证）；三目录
  string.json 各 :152/:156（zh「开发自检台」/「协议与传输链路开发
  验证面」，en 与 base「Developer test bench」/「Protocol and transfer
  verification surface」）——删除入口行则两键为死键，须一并删除
- 占位符形态：string.json 现役参数化键一律 `%d`/`%s`（如 zh :57
  「在线设备 %d 台」）；命令式取串 `localeStringFormat(context, res,
  ...args: (string | number)[])`（`ui/theme/LocaleText.ets:28-31`）
- Toast 机制：`enqueueToast(message: string)`（`ui/AppModels.ets:122-124`）
  FIFO 队列，队首 ToastHost 呈现 2.3s 后出队；ComposePage :151 有
  localeStringFormat→enqueueToast 直连先例
- Toast 跨页形态：ToastHost 挂 Index.ets:479 与 PocDiscovery.ets:524；
  PocDiscovery 自持独立 AppViewModel（页面成员 previewModel :635 自建；
  previewNavContext 模块级载体 :236-240 初始 model 在
  PagePreviewHost.aboutToAppear :384 覆写为传入 model；PagePreviewHost
  @Require @Param model :366）——设置页 Toast 队列与自检台页不共享
- 深色批合流后（cf2ea3e，main@67e70b6 态）：外观组 groupTitle :615
  （关于组前）、关于组 :658；`private get mode()` :40 替代 @Param
  mode；i18n 375 键（9d52df1 态 370）
- 路由：`pages/PocDiscovery` 已注册（main_pages.json:4），router.pushUrl
  路径零变化
- 测试形态：hypium `describe/it/expect`（entry/src/test/，List.test.ets
  :48-92 注册链）；SettingsViewModel.test.ets:3 import
  pinInputError/trustedPeerViews（纯函数直测先例）；
  SettingsViewModel.ets:11 transitive import AppModels.ets——
  SettingsViewModel.test 经 List.test.ets:87 注册 host 跑通（现役），
  @ObservedV2 装饰类经此链可载已验证

## 3. 交互规格

**点击目标＝版本行整行**。定案：扩展 `plainRow` 可选参数
`onTap?: () => void`（不新建版本行专用 Builder）。理由：

- valueRow :317 已实证 @Builder 带闭包参数形态可行，扩展签名零新形态；
- plainRow 仅 2 消费点，可选参数下协议行零改动保锚（不传＝无点击响应）；
- 版本行与协议行视觉形态完全一致，专用 Builder 须复制 11 行布局代码
  （:423-433），与最终形态零重复纪律相悖。

**连点窗口＝相邻两次点击间隔 ≤1000ms**（小M 技术默认定档：与安卓
开发者选项彩蛋节奏同量级；超窗即本轮作废，下次点击从第 1 次重新计）。
1000ms 为闭区间含等号（elapsed 恰 1000 仍算同轮）。

**逐次行为**（next＝本次点击后的计数）：

| 点击序（窗口内） | next | 反馈 |
|---|---|---|
| 第 1 次 | 1 | 静默 |
| 第 2 次 | 2 | 静默 |
| 第 3 次 | 3 | Toast「再点 2 次进入开发自检台」 |
| 第 4 次 | 4 | Toast「再点 1 次进入开发自检台」 |
| 第 5 次 | 5 | 计数清零 + `router.pushUrl({ url: 'pages/PocDiscovery' })`，无 Toast |

- 超窗（间隔 >1000ms）：本轮作废，本次点击即新一轮第 1 次（next=1，
  静默）；不弹「已重置」类提示（安卓同形，保持彩蛋克制）。
- 普通单击版本行（散点、间隔超窗）：无副作用——无 Toast、无导航、
  无视觉变化；计数内存态随超窗自然作废。
- Toast 呈现走既有 FIFO 队列：连点节奏快于 2.3s 时两条倒数 Toast
  依次呈现；若第 4 次 Toast 尚未消隐即第 5 次进台，设置页被 router
  页栈覆盖、且自检台页 Toast 队列独立（§2 实证），未消隐 Toast 不
  泄漏进自检台——有意形态，无需处理。
- 计数态为页面内存态零持久化；超窗自然重置是主重置机制
  （lastVersionTapAtMs 陈旧→elapsed 超窗→纯函数返 1，即使 Tabs
  保留组件实例残留计数，返回后再点间隔超窗即从 1 计）；组件销毁则
  @Local 另行重置；Tabs 无 cachedMaxCount 配置（Index :437），
  TabContent 保留/销毁随 API 生命周期语义，残留不违反甲裁定
  （零持久化）。

## 4. 计数逻辑形态

**定案：抽纯函数 `nextVersionTapCount(prevCount, elapsedMs)`，落
`ui/viewmodel/SettingsViewModel.ets`**，不落 AppModels.ets、不内联。
理由：

- AppModels.ets 头注（:1-5）自述定位「仅持 @Trace 状态字段与转发
  方法——判定逻辑全部落纯函数」，UI 域判定塞入将破坏其状态薄壳纪律；
- SettingsViewModel.ets 是 S03/S12 设置域纯函数现役承载
  （pinInputError/trustedPeerViews 先例），版本行连点即设置页域判定，
  同域同文件聚拢；host 单测直测先例成立（SettingsViewModel.test.ets）；
- 内联 @Local 形态被弃：窗口判定/防御 clamp 逻辑只能在 emulator 人工
  走查验证，无法 host 断言钉死，违背「判定语义经纯函数钉死」分层铁律。

### 纯函数与常量（SettingsViewModel.ets 追加）

```ts
/** 版本行连点窗口（相邻间隔 ≤ 此值计同轮，ms）。 */
export const VERSION_TAP_WINDOW_MS: number = 1000;
/** 版本行连点触发次数（第 5 次进入开发自检台）。 */
export const VERSION_TAP_TRIGGER: number = 5;

/**
 * 版本行连点计数演进：首点/清零态/超窗/防御输入一律返 1（本轮第 1 次）；
 * 窗口内递增；prevCount=4 且窗口内返 5（触发形态，调用方清零并进台）。
 * 调用方契约：versionTapCount 持久值域 {0..4}（5 触发即清零，永不存 5）。
 */
export function nextVersionTapCount(prevCount: number, elapsedMs: number): number {
  if (prevCount <= 0 || prevCount >= VERSION_TAP_TRIGGER || elapsedMs > VERSION_TAP_WINDOW_MS) {
    return 1;
  }
  return prevCount + 1;
}
```

行为表（断言单源）：

| prevCount | elapsedMs | 返回 | 语义 |
|---|---|---|---|
| 0 | 任意 | 1 | 首次点击/触发后清零态 |
| 1 | 800 | 2 | 窗口内递增 |
| 2 | 1000 | 3 | 边界含等号（≤） |
| 2 | 1001 | 1 | 超窗重置从 1 计 |
| 3 | 500 | 4 | 窗口内递增（Toast 倒数 1） |
| 4 | 500 | 5 | 触发形态（host 清零+进台） |
| 4 | 1000 | 5 | 边界含等号 |
| 4 | 1001 | 1 | 超窗重置 |
| -1 / 5 / 99 | 任意 | 1 | 防御输入归 1 |

### SettingsPage 侧状态与处理（@ComponentV2）

```ts
@Local versionTapCount: number = 0;      // 连点计数（值域 {0..4}）
@Local lastVersionTapAtMs: number = 0;   // 上次点击时刻（0=无）

private onVersionRowTap(): void {
  const now: number = Date.now();
  const next: number = nextVersionTapCount(this.versionTapCount, now - this.lastVersionTapAtMs);
  if (next === VERSION_TAP_TRIGGER) {
    this.versionTapCount = 0;
    this.lastVersionTapAtMs = 0;
    router.pushUrl({ url: 'pages/PocDiscovery' });
    return;
  }
  this.versionTapCount = next;
  this.lastVersionTapAtMs = now;
  if (next >= 3) {
    const context: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.model.enqueueToast(localeStringFormat(context,
      $r('app.string.settings_dev_console_countdown'), VERSION_TAP_TRIGGER - next));
  }
}
```

- import 面：SettingsPage :19 既有
  `import { SettingsViewModel, trustedPeerViews } from '../ui/viewmodel/SettingsViewModel'`
  扩展引入 nextVersionTapCount / VERSION_TAP_TRIGGER；
  VERSION_TAP_WINDOW_MS 页面零消费不 import（计划 P1 定档，
  避 unused import；常量钉值经 host 断言单源）。
- 时间源 `Date.now()`（页面交互级精度足够，不引入单调钟）。
- 首次点击 lastVersionTapAtMs=0 → elapsed 巨大 → 纯函数走超窗分支
  返 1，契约自洽，无需首点特判。
- 倒数 Toast 不走 `toast(res)` helper（其仅收 Resource）：按
  ComposePage :151 先例 localeStringFormat 直连 enqueueToast。
- 版本行调用形态：`this.plainRow($r('app.string.settings_version'),
  (): string => this.versionName, (): void => { this.onVersionRowTap(); })`。
- plainRow 扩展：签名加可选参 `onTap?: () => void`，Row 挂
  `.onClick((): void => { if (onTap !== undefined) { onTap(); } })`
  ——显式 undefined 判定（本仓零可选链先例；深色批合流后 main 既有
  AppHost.applyAppearance 显式 null 判定同惯例）；协议行不传参零
  行为，行视觉零变化（现役 plainRow 无按压反馈态，维持一致）。
- 无障碍微变（协调席接受档）：plainRow 挂 onClick 后协议行无障碍
  标记为可操作（无行为 no-op）——同组 valueRow 一直挂 onClick 先例，
  ArkUI 无干净的条件手势绑定形态，接受此微变；读屏走查为可选项。

## 5. i18n 变更（键集 375 → 374，深色批合流后基线）

三目录 string.json 同步：

- **删** `settings_dev_console`、`settings_dev_console_desc`（各目录
  :152/:156 槽位，grep 实证消费面仅入口行两处，随入口行删除成死键）；
- **增** `settings_dev_console_countdown`（放原 settings_dev_console
  槽位，关于组域键连续）：

| 目录 | value |
|---|---|
| zh_CN | `再点 %d 次进入开发自检台` |
| en_US | `Tap %d more times to open the developer test bench` |
| base | `Tap %d more times to open the developer test bench` |

- 占位符 `%d`（现役参数化键同形态，localeStringFormat 传 number）；
  PocDiscovery 页内键零改动。

## 6. 入口行删除面与头注同步

- 删 SettingsPage 自检台入口 Row 整段 :630-661（wrench 图标块 +
  双键文本列 + chevron + onClick）；
- 删其前 Divider :629（开源许可行升为组内末行，末行后无分隔线：
  关于组 4 行 3 Divider → 3 行 2 Divider）；
- 关于组行序：版本 / 协议版本 / 开源声明（常驻行仅此三行，彩蛋入口
  不占行位）；
- SettingsPage 头注 :10-11 同步为彩蛋口径：「/关于（版本/协议版本
  LocalSend v2.2 兼容/开源声明 Apache-2.0+THIRD_PARTY_NOTICES——
  版本行连点 5 次进开发自检台彩蛋入口）」——头注「开发自检台常驻
  入口」段替换为彩蛋口径，开源声明段照基线原样保留；
- docs/NAMING.md :545 SettingsPage 行语义「关于组含开发自检台行——
  开发验证面常驻入口」同步为「版本行连点 5 次进开发自检台彩蛋入口」
  （实施批随 §7 清单一并入宪）。

## 7. NAMING 新增清单（实施批入宪）

全部技术标识（英文直白），无航空隐喻词：

| 名称 | 类别 | 中文说明 |
|---|---|---|
| `nextVersionTapCount` | ui/viewmodel 纯函数 | 版本行连点计数演进（首点/清零态/超窗/防御输入返 1，窗口内递增，prevCount=4 窗口内返 5 触发形态） |
| `VERSION_TAP_WINDOW_MS` | ui/viewmodel 常量 | 版本行连点窗口 1000ms（相邻间隔 ≤ 此值计同轮） |
| `VERSION_TAP_TRIGGER` | ui/viewmodel 常量 | 版本行连点触发次数 5（进开发自检台） |
| `versionTapCount` / `lastVersionTapAtMs` | SettingsPage @Local 字段 | 连点计数（值域 {0..4}，页面态零持久化）/ 上次点击时刻（0=无） |
| `onVersionRowTap` | SettingsPage 私有方法 | 版本行点击处理（计数演进+第 3/4 次倒数 Toast+第 5 次清零进台） |
| `plainRow` 可选参 `onTap` | SettingsPage @Builder 签名扩展 | 行点击回调（可选，不传＝无点击响应；版本行消费，协议行零改动） |
| `settings_dev_console_countdown` | i18n 键（zh/en/base） | 倒数 Toast 文案（%d 参数） |
| 删除面：`settings_dev_console` / `settings_dev_console_desc` | i18n 键 ×2 ×3 目录 | 常驻入口行删除后死键清除 |
| `NAMING.md` :545 SettingsPage 行语义同步 | 入宪动作项 | 行描述「关于组含开发自检台行——开发验证面常驻入口」改为「版本行连点 5 次进开发自检台彩蛋入口」（§6 同步项列入宪清单） |

## 8. 保锚与边界

- 设置页其余行为零变化：接收门卫/安全/剪贴板/截图/Web/通知/通用各组、
  关于组协议行与开源许可行（含开源声明弹窗，Apache-2.0 文案）交互
  与呈现零碰；
- 外观组与深色批交付面零碰（外观组行序/文案/三档切换零改动；本批
  改动仅关于组行删除+版本行点击逻辑，与 mode 供给形态无耦合——
  @Param mode 与深色批 getter mode 两形态下 onTap 逻辑同一）；
- 零新增设置持久字段（Constraint 16 口径不变）：彩蛋计数为页面内存态，
  不写 preferences/RDB/asset，快照零新字段；
- 安全面零碰：门卫/PIN/指纹/证书链路零改动；彩蛋仅改变自检台的
  进入路径，自检台本体的开发验证语义与数据面零变化；
- 双端零碰：macOS/Windows 无自检台，无对齐件；
- PocDiscovery 页本体零改动（仅入口路径变化），router.pushUrl 的
  url、main_pages.json 注册零变化；
- plainRow 协议行消费零改动（可选参不传＝现行为）；valueRow 等其余
  @Builder 零碰。

## 9. 验收面

**host 纯函数断言组**（SettingsViewModel.test.ets 追加 describe 块，
List.test.ets 注册链零改动——settingsViewModelTest() 已注册）：

- 首点/清零态：next(0, 0)===1、next(0, 999999)===1；
- 窗口内递增链：next(1,100)===2、next(2,500)===3、next(3,500)===4；
- 触发形态：next(4,500)===5、next(4,1000)===5；
- 超窗重置：next(1,1001)===1、next(2,1001)===1、next(3,1001)===1、
  next(4,1001)===1（行为表全行覆盖闭合）；
- 边界含等号：next(2,1000)===3（≤ 语义钉死）；
- 防御输入：next(-1,0)===1、next(5,0)===1、next(99,100)===1；
- 常量钉值：VERSION_TAP_WINDOW_MS===1000、VERSION_TAP_TRIGGER===5。

**构建闸与单测**（Windows 开发机 + DevEco 26）：

```bash
cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' test --mode module -p product=default
cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' assembleHap --mode module -p product=default
```

存量断言逐字保锚零回退（Tests run 计数＝深色批合流后 main 实跑基线
＋本批新增全数通过）；键集对账：三目录 `grep -c '"name"'` 一致且
＝深色批合流后基线−1（375→374）。

**emulator 走查清单**：

1. 5 连点（间隔 <1s）进自检台：版本行第 5 次点击直接 push 至
   PocDiscovery，自检台功能面正常；
2. 甲循环闭环：从自检台返回设置后，再连点 5 次可再次进台（每次
   直进、无解锁残留）；
3. 第 3 次点击弹「再点 2 次进入开发自检台」、第 4 次弹「再点 1 次」
   （文案、参数插值、Toast 2.3s 消隐）；
4. 快速连点（第 3/4 次间隔短于 2.3s）：两条倒数 Toast FIFO 依次
   呈现；
5. 第 5 次点击进台，进台前无 Toast 弹出；
6. 超时重置：点 3 次（见倒数 Toast）→ 等 >1s → 再点 1 次无任何反馈
   （新一轮第 1 次）→ 继续连点 4 次才进台（计数已重置从 1 计）；
7. 切页签重置：点 4 次（见倒数 Toast）→ 切首页 → 切回设置 → 等
   >1s → 再点应静默（新一轮第 1 次），无计数泄漏（Tabs 保留实例
   时的超窗主重置机制验证）；
8. 旧入口行消失：关于组仅版本/协议/开源许可三行，无扳手图标行、
   无 chevron、组内分隔线 2 条（行间）且末行（开源许可）后无分隔线；
9. 版本行单击（散点、间隔 >1s）无副作用：无 Toast、无导航、无视觉
   变化；
10. 关于组其余行回归：协议行无点击响应、开源许可行点击弹开源声明
    弹窗（Apache-2.0 文案，既有行为）；
11. 深浅双形态走查（基线含深色批）：浅色/深色两态关于组三行呈现、
    倒数 Toast 呈现正常；
12. 语言切换回归：设置语言行 zh/en 切换后倒数 Toast 文案随语言
    （localeStringFormat 随应用偏好语言口径）。

## 10. 实施时序与决策点

**时序**：本批实施基线＝main@67e70b6（深色批 cf2ea3e 与 MIT 小修
  67e70b6 已合流，2026-12-23：i18n 375 键含 Apache 值修正、
  SettingsPage 含外观组、getter mode 形态）；施工分支
  `feature/hmos-poc-easter-egg`（施工席小Y），实施计划由 writing-plans
  从本稿派生（计划阶段对合流实态 re-anchor 行号）。

**施工入口闸（基线查验）**：开工前查验 settings_opensource_message
  三目录 Apache-2.0+THIRD_PARTY_NOTICES 与键集 375×3 在位（协调席
  亲核、执笔侧 `git show main` 复核在位；若基线漂移先修正再派工）。
  本批删 dev_console 两键＋增 countdown 一键，与 MIT 值修正同触三
  目录 string.json 但不同键——语义零冲突，键集终态一致（374）。

**决策点**：无待 BOSS 拍板项。进度反馈（乙）与解锁态（甲）已由
BOSS 拍板；连点窗口 1000ms、plainRow 扩展签名、纯函数落点
SettingsViewModel.ets、键名 settings_dev_console_countdown 均为
小M 技术定档（依据见 §3/§4/§5）。
