# 鸿蒙深色模式设计稿（hmos Dark Mode）

- **Goal**：鸿蒙端补齐深色模式——跟随系统+手动覆盖三档（system/light/dark），
  全 UI 屏深浅双形态渲染，Token 双值消费链激活，色值经官方暗黑规范对齐校准。
- **范围**：仅鸿蒙端（`harmonyos/`）。macOS/Windows 双端深色为 1.1.0 存量能力，
  本批零触碰。
- **形态**：设置页「外观」三档（跟随系统/浅色/深色），用户可覆盖系统；三档
  语义、文案、持久化口径与 macOS `AirLaneAppearance` / Windows `AppTheme` 对齐。
- **Architecture 承袭**：阶段 4 架构甲（B 稿 MVI：事件→静默 refresh→快照投影）
  + Token.ets 双值形单源。runtime 零设备 API 直依纪律不变，设备 API 边界仍在
  EntryAbility/AppHost 装配侧。
- **Tech Stack**：ArkTS Stage 模型（API 26 / HarmonyOS 7 唯一基线）、ArkUI
  状态管理 V2（@ObservedV2/@Trace/@Param/@ComponentV2）、AbilityKit
  `UIAbility.onConfigurationUpdate` + `ApplicationContext.setColorMode`、
  preferences 持久化、resources dark 限定词目录。
- **Spec 路径单源**：本文件是鸿蒙深色模式的唯一设计源。实施计划（plans/）
  依本稿生成；色值、API 契约、注入链形态以本稿为准。
- **状态**：评审-修复闭环定稿（深度评审 With fixes：2 Critical+4 Important+
  6 Minor 全采纳修复回写，协调席独立实核 C1/C2/I1/I4 属实；PocDiscovery
  深色链路断链修复定案、设置切换注入链与硬编码计数口径统一，详见 §6.4/
  §6.9/§6.10 修复钉面；re-评审判定 12 项原发现全闭合，随附 2 P1+3 Minor
  定点修订已闭合——§6.10-b previewMode 装饰器口径、ShareReceiveAbility
  同进程前提、§6.10-a 预览页坐标、§13.6 hex 计数排除口径、§6.4 onCreate
  草图与 §10 注入形态统一）。
- **For agentic workers**：施工席无需回会话确认——所有 API 签名/机制证据/文件
  坐标/改动清单均在本稿内自包含。代码坐标基于阶段 4 合流实核态
  （worktree HEAD 475e307）；后续行号可能漂移，**定位一律以符号名优先，
  行号辅助**。

---

## 1. Intent & why

深色模式是平台级标准能力：HarmonyOS 系统深色开启后，未适配应用呈现全白刺眼
界面。macOS/Windows 双端已有三档外观（1.1.0），鸿蒙端为三端中唯一缺口。
夜间/暗光环境下深色降低视觉疲劳；深色也是 HarmonyOS 用户的高频系统设置项
（控制中心快捷开关直达）。本批使鸿蒙端与其他两端能力与语义完全对齐：
跟随系统为主、手动覆盖为辅。

---

## 2. Goals / Non-goals / Anti-goals

### Goals

1. 外观三档（system/light/dark）：system 档跟随系统深浅实时切换；light/dark
   强制全 App 深浅，即时生效并持久化。
2. 全 UI 屏深浅双形态：12 个产品页 + 13 个通用组件（含 SheetHandle）+
   Index 全局层（页签/Overlay/Toast/气泡/通知卡/胶囊）+ 自检台页（页进入
   读一次快照形态，§6.10）+ 分享落地页。
3. Token 双值消费链激活：`tokenColor(name, mode)` 按 effectiveMode 取值，
  色值单源 Token.ets。
4. 硬编码色收编：Token 外 hex（QR 内容色与实况窗 brand 常量两类豁免，
   §6.9）与 `Color.Gray` 全部收编 Token 双值。
5. 启动窗深色：dark 限定词目录补 start_window_background 深色值。
6. host 可测：三档解析/映射/持久化全链纯函数化，SelfTest 形态可验。

### Non-goals

- macOS/Windows 双端任何改动（本批双端零碰）。
- scan（扫码页）、协议发现/传输、widget 卡片、FormAbility 等无关面。
- 品牌色/设计语言变更——只做深浅双形态，不改浅色基线的任何观感。
- 一多断点/布局/交互逻辑变更。
- 深浅切换高性能模式 metadata（`configColorModeChangePerformanceInArkUI`，
  API 20+）——默认全量重绘路径足够（单屏组件规模），真机性能列入校准观察项。

### Anti-goals

- 丢品牌色控制（弃 brand token 用系统默认色）。
- 浅色硬编码残留（深色下白底白字/黑底黑字的不可读面）。
- 手动覆盖失效（选深色档仍跟系统切换）或覆盖不完整（Token 层切了、系统
  组件层没切的双轨分裂）。
- 强改系统级机制：启动窗坚持按系统深浅渲染，不做越权干预（mac/win 同
  口径，见 §7）；分享落地页经本进程 config.colorMode 渲染、不引入设置
  装配面（ShareReceiveAbility 与主应用同进程、share 侧无 AppHost 装配面，
  档位传导语义真机实测 §8.3-8，§6.10）。
- 第二色值源（绕开 Token.ets 的任何按档写死色分支）。

---

## 3. Constraints（承袭阶段 4 架构纪律）

1. **runtime 零设备 API 直依**：colorMode 读取/监听/强制（AbilityKit API）
   全部落 EntryAbility（装配侧）与 AppHost（设备 API 边界先例：preferences/
   context/notify 均在此）；`resolveEffectiveColorMode` 纯函数入参收纯值，
   host 单测可验。
2. **Token 单源**：所有颜色经 `ui/theme/Token.ets`（含新增 token）；组件零
   私藏色值。`Color.White/Color.Black` 的正当豁免类见 §6.9。
3. **Constraint 16 可选性承袭**（SettingsSnapshot 四域先例，Snapshot.ets:59-64
   「四域扩展字段一律可选：消费侧 ?? 兜底，生产构造面产出完整字段」）：
   `appearance?` 可选字段 + 消费侧 `?? 'system'` 兜底 + 存量字面量构造零破裂 +
   parseSettings 白名单解析 + fullSettings 完整产出。
4. **MVI 同构**：设置变更走 SettingsViewModel→AppDispatch.saveSettings→
   EngineRuntime（emit `config:settings`+自订阅 scheduleRefresh 异步产快照）→
   AppHost.onSnapshot→model.applySnapshot→UI 回读。appearance 变化零旁路，
   复用同一条链（设置切换档的 applyAppearance 注入点即 onSnapshot 口，
   §6.4）。
5. **保锚零回退**：深色批不改任何浅色基线行为；appearance 缺失/非法一律
   system 档（跟随系统），与现势观感无缝衔接。
6. **过程词零残留**：入库内容描述最终形态。
7. **命名入宪**：新增命名见 §12，入 NAMING 宪章口径（技术标识英文直白，
   无航空隐喻词——appearance/mode/color 均直白）。
8. **白名单 git add 纪律**：显式文件清单，禁 `-A`。
9. **双端零碰**：`macos/`、`windows/` 目录零改动。

---

## 4. Approaches（BOSS 已裁定甲案）

### 甲案（采纳）：Token.ets 双值形 + 响应式 effectiveMode 源（MVI 同构）

色彩承载 = Token.ets TS 常量双值对（现势已预留），mode 源 =
AppViewModel 状态 + 快照 settings.appearance 投影。渲染层
`tokenColor(name, mode)` 按 effectiveMode 取值；系统层强制 =
`ApplicationContext.setColorMode`（对齐 macOS NSApp.appearance 唯一强制点）。

- 优点：品牌色完全控制；Token 双值已预留零浪费；深浅切换点单源；
  host 纯函数可测；与现势 MVI（快照投影）同构，注入链改造面小（§6.5）。
- 代价：mode 需经状态绑定传播（V2 机制已实证，§5.1）；系统组件层与
  Token 层双轨需同源驱动（setColorMode 同步，§6.4）。

### 乙案（已否决）：弃 Token 用 sys.color 系统资源

全 UI 换 `$r('sys.color.*')` 系统分层参数，深浅自动切换。

- 否决理由：丢品牌色控制（brand/渐变/功能色软底均非系统资源）；全组件
  属性改造面巨大；Token 双值预留浪费。

### 丙案（已否决）：颜色全资源化（base/dark 双目录 color.json）

Token 值迁 resources base/dark 双目录，`$r('app.color.*')` 消费。

- 否决理由：tokenColor(name, mode) 动态取名的函数形（deviceTypeTint/
  fileTypeTint 等按类型映射）在资源 ID 形态下需拆散为静态引用，大重写；
  手动覆盖需 WithTheme/setColorMode 额外 override 机制；TS 常量层本就
  具备双值能力，资源化为同义重复。

**附**：ArkUI 亦有「反色能力」（ForceDark，API 20+ CAPI
`OH_ArkUI_SetForceDarkConfig`）——自动对颜色属性反色。官方定位「管理上
不如资源配置和主题方式精细可控」，对品牌色同样失控，不采。

---

## 5. 关键机制实证（施工依据，全部含证据坐标）

### 5.1 ArkUI V2 响应式传播——mode 注入机制定案

**定案：@ObservedV2/@Trace 源 + 方法读取依赖 + @Param 组件链**（现势
MVI 最契合，无需 @Provider/@Consumer、无需 @Computed）。证据与推理：

1. **@Trace 依赖在求值期建立、函数调用透明**：官方文档
   （arkts-new-observedV2-and-trace.md）「被 @Trace 装饰的属性变化时，仅会
   通知 property 关联的组件进行刷新」——「关联的组件」即求值期间读取该属性
   的组件；@Trace 依赖收集是运行时属性 getter 拦截，任意函数调用深度均建立
   依赖。**现势代码已是此形态在用**：SettingsPage 全屏经
   `this.vm.settings(this.model)`（方法内读 `model.snapshot` @Trace，
   SettingsPage.ets:61-64 / SettingsViewModel.ets:61-64）驱动回读渲染——
   方法调用读 @Trace 的响应式传播在阶段 4 浅色 MVP 已被实跑验证。
2. **@Param 传 @ObservedV2 实例**：官方 @Param 文档（arkts-new-param.md）
   「对于复杂类型如类对象，@Param 会接受数据源的引用」「当装饰的变量类型为
   类对象时……对类成员属性的观察依赖 @ObservedV2 和 @Trace」；官方用例
   （同文档）明确：子组件 build 中读 `this.info.name`（@Trace）→ 属性变化
   「可观测到对应 UI 刷新」。工程先例：SbCapsule（@Require @Param model:
   AppViewModel，SbCapsule.ets:16）、PocDiscovery 的 PagePreviewHost
   （PocDiscovery.ets:366）均此形态。
3. **@Param 值同步**：官方 @Param 文档「当数据源也是状态变量时，数据源的
   修改会同步给 @Param」——父页重渲染时子组件 @Param mode 接收新值。
4. **全局 @Builder 无状态刷新**（arkts-builder.md）：「调用 @Builder 装饰
   的函数默认按值传递。当传递的参数为状态变量时，状态变量的改变不会引起
   @Builder 函数内的 UI 刷新」且「严格禁止在其内部定义状态变量」。推论：
   Index.ets 的 productPageMap（全局 @Builder，:107）内 NavDestination 外层
   属性（4 处 backgroundColor）无法响应 mode 变化，需薄壳组件承载（§6.6）；
   其内构造的**页面组件自身**不受此限（页面 build 读 `this.model.xxx`
   @Trace 的依赖建立于页面组件，与构造处按值传引用无关——引用经
   productNavContext.model 传入后实例恒定，@Trace 观察正常工作，已压栈
   NavDestination 页面同样实时响应）。
5. **不采 @Provider/@Consumer**：V2 跨层级装饰器可覆盖 NavDestination 子树，
   但现势全 UI 状态走「model 实例传递」单源（AppViewModel @Param 注入各屏），
   再引入 @Provider 会形成第二传播源，与 MVI 单源形态异构；且 PocDiscovery
   页为 V1 @Entry 组件，V2 装饰器不可用，覆盖不全。
6. **不采 @Computed**：官方（arkts-new-computed.md）「@ObservedV2 装饰的类
   中的 @Computed……异步初始化」「对于简单计算，不建议使用计算属性」——
   effectiveMode 解析为轻量三元逻辑，方法读取形态（同 vm.settings 先例）
   无异步首算疑点、零新机制。
7. **官方「不推荐」形态辨析**（dark-adaptation.md「深浅色模式的使用建议与
   注意事项」）：官方不推荐的是属性设置中**读非状态源**（全局变量/
   AppStorage.get/context.config 直读）的函数返回值——无依赖追踪，依赖
   全量重绘。本方案的 `tokenColor(name, this.mode)` 中 `this.mode` 是
   @Trace/@Param 状态读取（页面 getter → model 快照 + systemDark @Trace），
   依赖在求值期建立、最小化更新成立，非该反模式。

### 5.2 colorMode API 契约（AbilityKit）

1. **Configuration.colorMode**：`ConfigurationConstant.ColorMode`，取值
   `COLOR_MODE_NOT_SET`（未设置）/`COLOR_MODE_LIGHT`/`COLOR_MODE_DARK`，
   默认浅色（js-apis-app-ability-configuration.md Configuration 表）。
2. **启动读取**：`this.context.config.colorMode`（UIAbilityContext.config；
   官方示例 dark-adaptation.md「应用监听深浅色模式切换事件」a 步）。
3. **变化监听**：重写 `onConfigurationUpdate(newConfig: Configuration): void`
   （Ability 基类回调，js-apis-app-ability-ability.md「Ability.
   onConfigurationUpdate」；订阅随 UIAbility 生命周期持续，销毁自动失效，
   dark-adaptation.md「在 UIAbility 组件中订阅回调」说明节）。**触发源
   多元如实 note**：语言、字体大小等其它配置变更同样触发
   onConfigurationUpdate——回调内不假设「仅深浅切换才回调」，也不加
   「深浅未变即不转发」的过滤；转发目的端 onSystemColorModeUpdate 幂等
   赋值天然覆盖无关触发（值不变零动作），施工席勿加过滤分支。
4. **应用级强制**：`ApplicationContext.setColorMode(ConfigurationConstant.
   ColorMode)`（API 11+，envchange.md「设置深浅色模式」）。生效优先级
   「UIAbility/UIExtensionAbility > 应用 > 系统」。**关键语义：设置固定档
   后不再收到 onConfigurationUpdate 的深浅变化通知**（dark-adaptation.md
   「应用使用 setColorMode 手动设置深浅色的情况下，将不会收到
   onConfigurationUpdate 回调」）。恢复跟随 = `setColorMode
   (COLOR_MODE_NOT_SET)`（官方示例 dark-adaptation.md「系统判定应用深浅色
   模式的规则」节）。
5. **系统组件深色判定规则**（dark-adaptation.md「系统判定应用深浅色模式的
   规则」）：应用未调 setColorMode 时，**工程 dark 目录下有深色资源 → 系统
   组件（启动窗/系统弹层/半模态默认底/SymbolGlyph 未显式着色者等）在深色
   模式下自动切换深色；dark 目录无深色资源 → 保持浅色**。本批补
   dark/element/color.json 后该规则自动生效，系统层与 Token 层深浅形态
   因此天然对齐（真机核验清单 §8.3）。

### 5.3 HarmonyOS 官方暗黑 token 规范复核结论

1. **官方 sys.color 暗黑具体值未随公开文档发布**（OpenHarmony 公开仓无
   值表；HarmonyOS 商用侧值不公开）——Token.ets 头注「雪域灰系官方未公布
   具体 Dark 值，此处为对齐值」属实。18 个 token 的 dark 值维持「对齐值，
   真机校准」定档。
2. **量化自洽复核（本稿实测计算，WCAG 2.x 对比度）**：

   | 校验项 | light | dark | 判定 |
   |---|---|---|---|
   | textPrimary on cardBackground | 17.41:1 | 12.79:1 | 双档 AAA |
   | textSecondary on cardBackground | 3.63:1 | 6.05:1 | dark 达 AA 且优于 light |
   | textTertiary on cardBackground | 2.23:1 | 3.30:1 | dark 达大字 AA 线且优于 light |
   | success/danger/warning/purple on card（dark） | — | 7.27/4.91/8.36/5.02 | 全部 ≥AA |
   | 卡片底 vs 页面底亮度阶差 | 1.112 | 1.091 | 深色层次关系保持同阶 |
   | pageBackground dark #191A1C 非纯黑 | — | ✓ | 符合官方深色背景原则（避免纯黑） |
   | brand dark #317AF7 on card | 5.55（白字 on light brand） | 4.00 / 白字 3.99 | 见下校准项 |

3. **brand dark 校准点（唯一待定值）**：单 brand 值无法同时满足
   「brand on card ≥4.5」与「白字 on brand ≥4.5」（物理互斥：亮蓝利于
   文字对比、深蓝利于白字对比；实测算例 #2E6BE8 白字 4.79/on card 3.33，
   #4D8DFF on card 4.99/白字 3.20）。基线保持 #317AF7：主按钮白字 15vp
   medium 属「大字」边界（AA 大字线 3.0 达标），文字强调 4.00 观感达标。
   **真机校准判据**：深色下主按钮白字可读性+深底上的 brand 文字/图标
   清晰度；校准空间为 #2E6BE8…#4D8DFF 区间微调（单 token 单值纪律不拆
   双 brand）。

---

## 6. 设计主体

### 6.1 色值体系（Token.ets 最终形态）

18 个既有 token 双值维持（§5.3 复核通过），新增 3 个 token 消硬编码：

```ts
['overlayBackground', { light: '#CC191A1C', dark: '#CC2E3033' }],  // 浮层底（Toast/多选条/自检台 toast）
['overlayButton',     { light: '#33FFFFFF', dark: '#33FFFFFF' }],  // 浮层上白透次级钮底（双档同值）
['shadowColor',       { light: '#1A000000', dark: '#1A000000' }]   // 组件投影（双档同值，dark 校准候选 #33000000）
```

- overlayBackground dark #CC2E3033：80% 分组底色叠深色页面底（有效色
  #2A2C2E），白字对比 13.23:1；浮层亮于页面底的亮度阶正确（深色模式浮层
  原则），观感对齐系统深色 toast（深灰底白字，不反转为浅底）。light 值
  即现用 #CC191A1C（白字 9.6:1）。
- shadowColor dark 初值同 light（深背景上黑投影仍提供轮廓分离）；真机
  校准候选加深至 #33000000（§8.3）。
- `SCRIM_COLOR`（#4D000000 覆盖层遮罩）双档同值——黑遮罩深浅两通用，
  Token 内单值常量维持，真机校准确认项。
- `brandGradientColors/deviceTypeTint/fileTypeTint` 经 tokenColor 自动双档，
  零改动。
- **Token.ets 头注计数顺手修正**（施工项）：头注「色彩 14 token」与实态
  不符（现 18 条 token 双值对，本批新增 3 条后 21 条）——深色批触碰
  Token.ets 时一并改头注计数为 21，消除计数陈旧。

### 6.2 AppearanceSetting 类型与解析纯函数

```ts
/** runtime/Snapshot.ets（SettingsSnapshot 同文件——字面量联合直写，
 *  类型定义落 runtime 层，ui 层仅 re-export，零 runtime↔ui import 环）。 */
export type AppearanceSetting = 'system' | 'light' | 'dark';

/** ui/AppModels.ets（re-export 同名类型——设置域消费面单语义源）。 */
export { AppearanceSetting } from '../runtime/Snapshot';

/** ui/AppModels.ets（与 AppViewModel 同文件） */
/** 三档→生效色彩模式解析纯函数（host 可验；systemDark 由装配侧注入）。 */
export function resolveEffectiveColorMode(appearance: AppearanceSetting,
  systemDark: boolean): TokenColorMode {
  if (appearance === 'light') { return 'light'; }
  if (appearance === 'dark') { return 'dark'; }
  return systemDark ? 'dark' : 'light';
}
```

- 纯值入参（boolean systemDark），零 AbilityKit import——runtime 零设备 API
  纪律不破。`resolveEffectiveColorMode` 落点 `ui/AppModels.ets`（与
  AppViewModel 同文件）；`AppearanceSetting` 类型定义落点
  `runtime/Snapshot.ets`（字面量联合直写）、`ui/AppModels.ets` re-export——
  全链 import 方向 ui→runtime 单向（与现势 AppModels import Snapshot 同向），
  零跨层环。

### 6.3 SettingsSnapshot/SettingsStore/SettingsViewModel（持久化链）

1. `runtime/Snapshot.ets` SettingsSnapshot 增可选字段（Constraint 16 承袭）：

   ```ts
   /** 外观三档（默认 system 跟随系统；消费侧 ?? 'system' 兜底）。 */
   appearance?: AppearanceSetting;
   ```

   （`AppearanceSetting` 字面量联合类型定义与本字段同落
   `runtime/Snapshot.ets`（§6.2 定案），`ui/AppModels.ets` re-export 同名
   类型供设置域消费面——全链 import 方向 ui→runtime 单向，零跨层环；
   字面量联合与 re-export 均为 TS 静态形态，无运行时依赖。）

2. `store/SettingsStore.ets`：defaultSettings 增 `appearance: 'system'`；
   parseSettings 增白名单解析（非 'system'/'light'/'dark' 字符串回落
   'system'——与 language 的 en_US/zh_CN 白名单同构先例 :117）。

3. `ui/viewmodel/SettingsViewModel.ets`：fullSettings 增
   `appearance: base.appearance ?? 'system'`（完整字段产出）；新增
   `setAppearance(model, dispatch, value: AppearanceSetting)`——fullSettings
   基底+赋值+dispatch.saveSettings（与 setLanguage 同构，SettingsViewModel
   :140-147）。

### 6.4 mode 源架构（AppViewModel + AppHost 外观面 + EntryAbility）

**AppViewModel（ui/AppModels.ets）增**：

```ts
@Trace systemDark: boolean = false;   // 系统深浅现势（装配侧维护）

/** 生效色彩模式（快照 appearance 投影+系统深浅解析——方法内 @Trace 读取
 *  建立依赖，现势 vm.settings(model) 同构形态）。 */
effectiveColorMode(): TokenColorMode {
  const snapshot: AppSnapshot | null = this.snapshot;
  const appearance: AppearanceSetting = snapshot !== null ?
    (snapshot.settings.appearance ?? 'system') : 'system';
  return resolveEffectiveColorMode(appearance, this.systemDark);
}
```

**AppHost（ui/AppHost.ets，设备 API 边界）增外观面**（对齐 macOS
`AirLaneAppearance.applyStoredAppearance` 幂等唯一入口同构）：

```ts
/** 系统深浅更新（EntryAbility onConfigurationUpdate 注入；幂等）。 */
onSystemColorModeUpdate(colorMode: ConfigurationConstant.ColorMode): void {
  this.calibrateSystemDark(colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
  this.applyAppearance();
}

/** systemDark 校准（仅赋值、零回调——applyAppearance 的 system 档复用，
 *  结构上无递归）。 */
private calibrateSystemDark(dark: boolean): void {
  if (this.model.systemDark !== dark) {
    this.model.systemDark = dark;
  }
}

/** 上次已应用外观档（幂等 gate 记忆值：档位不变零 setColorMode 重调）。 */
private lastAppliedAppearance: AppearanceSetting | null = null;

/** 外观档应用唯一入口（幂等）：Token 层经快照 appearance→effectiveColorMode
 *  自动生效；系统资源层经 setColorMode 强制（system 档恢复跟随+订阅）。 */
applyAppearance(): void {
  const appearance: AppearanceSetting = /* 快照 settings.appearance ?? 'system' */;
  if (this.lastAppliedAppearance === appearance) {
    return;   // 幂等 gate：进度/设备等非档位快照刷新零重复 setColorMode
  }
  this.lastAppliedAppearance = appearance;
  const mode: ConfigurationConstant.ColorMode = appearance === 'dark' ?
    ConfigurationConstant.ColorMode.COLOR_MODE_DARK : (appearance === 'light' ?
    ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT :
    ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
  this.context.getApplicationContext().setColorMode(mode);
  if (appearance === 'system') {
    // 恢复跟随后主动校准 systemDark（固定档期间订阅被系统阻断，值可能陈旧）；
    // setColorMode(NOT_SET) 后重读 config 校准——calibrateSystemDark 仅赋值
    // 零回调，结构上无递归
    this.calibrateSystemDark(this.context.config.colorMode ===
      ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
  }
}
```

调用点（双路径，mac 启动早期+设置切换同构）：
- bootstrap 装配：settings 装载完成、bootSnapshot 应用后（AppHost.ets:669
  `model.applySnapshot(bootSnapshot)` 之后）调 applyAppearance（初始档）。
- 设置切换档：**AppHost.onSnapshot（:1207-1216）内 `model.applySnapshot`
  之后**调 applyAppearance。config:settings 事件的实际链路 =
  EngineRuntime 自订阅（:159-162 hubHandler→scheduleRefresh 异步产新
  快照）→onSnapshot 回调（AppHost :657-658 订阅）→applySnapshot；AppHost
  hubHandler（:363-377）仅 reject:/clipboard:written:/web:visitor: 三前缀
  分发、无 config: 分支——applyAppearance 落 onSnapshot 口即完整覆盖设置
  链（进度/设备等其余快照刷新同过此口，lastAppliedAppearance 幂等 gate
  保证非档位变化零重复 setColorMode）。

**EntryAbility（entryability/EntryAbility.ets）增**：

```ts
onCreate(...): void {
  // 冷启动回链（既有）
  this.pendingWant = want;
}

onWindowStageCreate(...): void {
  // 既有 AppHost 构造；构造后立即注入系统深浅（首帧 system 档正确）：
  // this.context.config.colorMode 此处直读，无需 onCreate 读存中间值。
  // host.onSystemColorModeUpdate(
  //   this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
}

onConfigurationUpdate(newConfig: Configuration): void {
  const host: AppHost | null = this.host;
  if (host !== null) {
    host.onSystemColorModeUpdate(newConfig.colorMode);
  }
}
```

时序语义（如实 note）：
- **首帧**：onWindowStageCreate 内 AppHost 构造后立即读
  context.config.colorMode 注入 systemDark → 首帧 system 档用户深浅正确
  （appearance 持久档尚未加载完成，默认 system——与启动窗「按系统深浅」
  口径一致）。
- **手动档用户首帧后短窗切换**：bootstrap settings 加载完成 → applyAppearance
  → effectiveColorMode 切档（一次视觉切换）。与启动窗约束（§7）口径连贯，
  不引入 preferences 第二同步读取路径（双源风险）。可选增强（§11-A）：
  onCreate 同步预读 preferences appearance 消首帧闪变——本稿主案不采。

**setColorMode 双轨同源说明**：effectiveColorMode（Token TS 层渲染源）与
setColorMode（系统资源层强制）同由快照 appearance 驱动、同经 applyAppearance
唯一入口落定，永不背离。system 档 = setColorMode(NOT_SET)（跟随系统+
onConfigurationUpdate 订阅活跃）；light/dark 档 = setColorMode(LIGHT/DARK)
（系统层强制+订阅被系统阻断——强制档不依赖系统通知，语义自洽）。

### 6.5 mode 注入链（页面 getter + 组件 @Param 双形态）

**页面级（12 页：Home/History/Settings/Compose/Batch/ReceiveProgress/Done/
DeviceDetail/PinSettings/TrustManage/Rules/WebShare）**：

- 删 `@Param mode: TokenColorMode = 'light';` 声明。
- 增私有 getter（struct 成员，@Builder 内 `this.mode` 引用零改动——依赖链：
  UI 属性绑定 → getter → model.effectiveColorMode() → snapshot/systemDark
  @Trace 求值期建立依赖）：

```ts
private get mode(): TokenColorMode {
  return this.model.effectiveColorMode();
}
```

- 页面 build/@Builder 内所有 `this.mode` 引用**零改动**（getter 替换原
  @Param 的名位）。页面内子组件构造点 21 处 `mode: this.mode` 零改动
  （父页重渲染时经 @Param 值同步刷新子组件——§5.1-3）。
- 页面自身响应：mode 变化（系统切换/设置切档）→ 页面 build 依赖刷新 →
  子组件 @Param 重传——**已压栈 NavDestination 页面同样实时响应**（依赖
  建立于页面组件自身，§5.1-4）。
- **getter 形态降级预案**：ArkTS struct 私有 getter 本仓零先例（V2 装饰器
  体系对 getter 的编译接受度未实证）——施工首日先做小样验证（单页加
  getter 编译跑闸）；若编译拒绝，降级为 `mode(): TokenColorMode` 方法+
  全量替换 `this.mode` 引用为 `this.mode()`（语义等价，@Trace 依赖经方法
  调用建立的机制不受影响，§5.1-1）。

**组件级（13 组件持 `@Param mode` 声明：ConfirmDialog/DeviceCard/
DevicePickerSheet/InAppNoticeCard/PeerPinDialog/ProgressTrack/
ReceiveConfirmSheet/RejectBubble/RenameSheet/SbCapsule/SheetHandle/ToastHost/
TransferBadge）**：除 SbCapsule（特例见下）外 12 组件保留
`@Param mode: TokenColorMode = 'light';` 与组件间 `mode: this.mode` 传递
4 处（DevicePickerSheet×2/ReceiveConfirmSheet×1/RenameSheet×1）零改动——
纯展示组件不引入 model 依赖，@Param 值同步链闭环（页面内 21 处+组件间
4 处=全仓 `mode: this.mode` 传递 25 处）。

**SbCapsule 特例**：已持 `@Require @Param model: AppViewModel`
（SbCapsule.ets:16）——删 @Param mode，内部 `this.mode` 改读
`this.model.effectiveColorMode()`（或同款 getter），Index 构造点零改动。
PocDiscovery 侧构造点（PagePreviewHost 内 `SbCapsule({ model: this.model })`，
PocDiscovery.ets:532）同链自动生效：this.model 即 previewModel，经 §6.10
页进入 systemDark 注入后 effectiveColorMode 返回真实档。

**Index 全局层组件构造点补传 mode（现缺口——Index 构造这些组件时零传
mode，全靠默认 light）**：

| 构造点（Index.ets） | 组件 | 处置 |
|---|---|---|
| :479 | ToastHost | 补传 `mode: this.model.effectiveColorMode()` |
| overlayLayer :405/:416 | ReceiveConfirmSheet / PeerPinDialog | 补传同上 |
| :487 | RejectBubble | 补传同上 |
| :503 | InAppNoticeCard | 补传同上 |
| :514 | SbCapsule | 零传（model 已传，组件内自取） |

Index @Local model 的 snapshot/systemDark @Trace 依赖经方法调用在构造
表达式求值期建立（Index build 重渲染时重求值重传）。

**页签 tabItem（Index.ets:391/:394）**：硬编码 `'#0A59F7'/'#7D8798'` 收编
`tokenColor('brand', this.model.effectiveColorMode())` 与
`tokenColor('textSecondary', this.model.effectiveColorMode())`（选中/未选中
双态）。

### 6.6 productPageMap 全屏流底色（薄壳组件）

Index.ets 4 处（:126/:148/:169/:192）`tokenColor('pageBackground', 'light')`
位于全局 @Builder productPageMap 内——无状态刷新（§5.1-4）。收编为薄壳
组件（与 SbCapsule({model}) 同构）：

```ts
/** ui/components/FlowNavShell.ets */
@ComponentV2
export struct FlowNavShell {
  @Require @Param model: AppViewModel;
  /** sm 全宽透传（基线零变化）；md/lg 内容列限宽+卡片化外圈底色。 */
  @Param fullBleed: boolean = false;

  build() {
    Stack() {
      Column() {
        /* 内容槽：@BuilderParam 承载页面（实施时以 NavDestination 内
           builderparam 转发形态落地——productPageMap 全局 @Builder 内
           FlowNavShell({ model: productNavContext.model, fullBleed: ... }) {
             DonePage({ ... })
           } 的尾随闭包即 builderparam） */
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
```

- 4 处 Done/Compose/Batch/ReceiveProgress 的 Stack+Column 包装收敛进
  FlowNavShell（同构重复消重，最终形态单一组件）。
- fullBleed 判定取 productNavContext.breakpoint === 'sm'（构造期按值传入，
  断点切换仅属性变化——现势行为等价保持）。
- Pin/Trust/DeviceDetail/Rules/WebShare 五页无外层包装（productPageMap 直构
  造页面），零涉及。

### 6.7 启动窗深色资源

`resources/dark/element/color.json` 新增：

```json
{
  "color": [
    { "name": "start_window_background", "value": "#191A1C" }
  ]
}
```

- 值 = pageBackground dark（启动窗与 App 首帧页面底同色，衔接无跳变）。
- dark 限定词目录出现即触发系统组件自动深色化（§5.2-5）——启动窗+系统
  弹层+未显式着色 SymbolGlyph 一并对齐深色。
- base 值 #FFFFFF 维持（浅色零变化）。

### 6.8 设置页外观组 + i18n

**SettingsPage**：新增独立分组（组语义=功能域，radio 三档复用 gateRow
形态——即点即切+Toast 回显），插位在「通知」组与「通用」组之间（外观属
全局视觉域，先于设备域通用组）：

```
外观（settings_group_appearance）
  ○ 跟随系统（appearance_system）    ← Radio group 'appearance'
  ○ 浅色（appearance_light）
  ○ 深色（appearance_dark）
```

- 行点击：`vm.setAppearance(model, dispatch, 档)`（fullSettings 基底持久）
  +Toast 回显档名（gateRow 回显先例 SettingsPage.ets:311-312）。
- Radio checked 判定：`vm.settings(model).appearance ?? 'system'`（渲染期
  回读快照——config:settings 事件驱动联动）。
- 选中色 `tokenColor('brand', this.mode)`（gateRow radioStyle 同形态）。

**i18n 键（base/zh_CN/en_US 三目录齐补，各 5 键）**：

| 键 | zh_CN | en_US |
|---|---|---|
| `settings_group_appearance` | 外观 | Appearance |
| `appearance_system` | 跟随系统 | Follow System |
| `appearance_light` | 浅色 | Light |
| `appearance_dark` | 深色 | Dark |
| `appearance_changed` | 外观已切换 | Appearance changed |

文案语义对齐 macOS `AirLaneAppearanceMode.displayName`（Follow System/
Light/Dark）与 Windows 主题档文案。

### 6.9 硬编码收编清单与豁免面

**收编（14 行 hex + 2 行 Color.Gray；全仓 Token 外 hex grep 命中 21 行 =
消费面 19 行（收编 14（Index 2+HomePage 2+ToastHost 1+PocDiscovery 6+
阴影 3）+QR 豁免 4+LiveViewTracker 豁免 1）+非消费面 2 行排除
（LiveViewTracker.ets:10 注释内 #FFF1F3F5 文档示例、WebShareLogic.ets:407
分享 HTML 内嵌 CSS 色值串——非 App UI 消费面，§13.6 同口径））**：

| 位置 | 现值 | 收编为 |
|---|---|---|
| Index.ets:391/:394 页签双态 | #0A59F7 / #7D8798 | tokenColor('brand'/'textSecondary', effective) |
| HomePage.ets:454 多选条取消钮底 | #33FFFFFF | overlayButton |
| HomePage.ets:476 多选条底 | #CC191A1C | overlayBackground |
| ToastHost.ets:60 toast 底 | #CC191A1C | overlayBackground |
| PocDiscovery.ets:426/434/442/452/461 软底 | #33FFFFFF | overlayButton |
| PocDiscovery.ets:469 toast 底 | #CC191A1C | overlayBackground |
| RejectBubble.ets:98 / SbCapsule.ets:69 / InAppNoticeCard.ets:99 阴影 | #1A000000 | shadowColor |
| ShareLandingPage.ets:59/:63 辅助注记 | Color.Gray | tokenColor('textSecondary', mode) |

注：上表 ShareLandingPage 注记色收编为全批唯一浅色观感微调——Color.Gray
（#808080，白底 3.95:1）换 textSecondary light（#7D8798，白底 3.63:1）微降
仍达 AA 大字线（§5.3 量化表），收编理由=统一次级文字色系（Color.Gray 非
Token 色收编为 textSecondary），属有意微调豁免（保锚口径=除该微调外浅色
零变化，§9）。

**保留不收编（正当豁免类，逐项理由）**：

| 面 | 值 | 理由 |
|---|---|---|
| QrCodeCard.ets:34/:36、PocDiscovery.ets:1138/:1140 QR 画布 | #ffffff/#000000 | **QR 内容色不随主题**：白底黑码是扫码器可靠性基线（对比度最大化），深色主题反转 QR 会伤扫码成功率 |
| LiveViewTracker.ets:29 `CAPSULE_BACKGROUND_COLOR` | #FF317AF7 | **系统实况窗渲染面 brand 恒定值**：实况窗卡片由 Live View Kit 系统侧渲染（非 App 内 UI 层），值径直提交系统、不经 tokenColor 消费链，深浅双档语义不适用；brand 恒定值即最终形态 |
| Color.White 按钮文字（on brand/浮层深底，26 处分布） | 白 | 「深底白字」正当类：brand 按钮白字、浮层白字双档同值；属对比语义而非主题语义 |
| widget 卡片（ServiceCard2x2/2x4 sys.color 5+6 处） | $r('sys.color.*') | 桌面卡片进程已系统自适应，零改动 |

### 6.10 PocDiscovery（自检台）与 ShareLandingPage（分享落地页）

- **PocDiscovery**：`@Entry @Component`（V1，router 独立页，开发验证面）。
  hex 收编如 §6.9（QR 4 处保留）。**深色链路定案：previewModel systemDark
  注入+overlay 构造点补传双形态**——自检台深浅渲染经两条通路落定：
  - **(a) previewModel systemDark 页进入注入（产品屏/SbCapsule 通路）**：
    PocDiscovery 持本地独立预览模型 `previewModel: AppViewModel`
    （PocDiscovery.ets:635），快照源为本地 previewEngine
    （:1531/:1537 applySnapshot，无 appearance 字段、systemDark 恒
    false，深色下 effectiveColorMode 恒 'light'）；产品屏预览链
    （previewPageMap 构造点 :288-349 经 previewNavContext.model、
    PagePreviewHost 构造点 :2937 传 previewModel）与 PagePreviewHost 内
    SbCapsule（:532，this.model 即 previewModel）全部终到该实例——
    **@Entry aboutToAppear（:687）读 `AppHost.current().model.
    effectiveColorMode()`，写入 `this.previewModel.systemDark =
    （mode === 'dark'）`**（AppHost 空引用兜底 false）。一处字段注入使
    嵌套 12 页 getter、SbCapsule 全链走通 effectiveColorMode 的
    systemDark 通路——12 页 = PagePreviewHost build :473-507 直构 8 页
    （Home/History/Settings/Compose/Rules/WebShare/ReceiveProgress/
    Done，model:this.model）+ previewPageMap 二级栈 7 页（:288-349，经
    previewNavContext.model=previewModel、PagePreviewHost aboutToAppear
    :383-386 装载）的并集（Compose/Done/ReceiveProgress 三页两处出现，
    8∪7=12）。
  - **(b) 原生 overlay 构造点 mode 补传（V1 读一次静态传参）**：
    PocDiscovery 页内 8 处组件构造点零 mode 传参（全靠默认 light），
    补传 mode=页进入快照——页级 7 处（@Entry build 内
    ReceiveConfirmSheet :2849/PeerPinDialog :2862/ConfirmDialog :2875/
    RenameSheet :2888/DevicePickerSheet :2903/RejectBubble :2918/
    ToastHost :2930）经 `@State previewMode: TokenColorMode = 'light'`
    （V1 @State——PocDiscovery @Entry 是 V1 组件，@Local 为 V2 装饰器仅
    @ComponentV2 可用；aboutToAppear 内与 previewModel.systemDark 同源
    同写一次，@State 赋值触发 build 重渲染、overlay @Param 更新机制不变）
    补传 `mode: this.previewMode`；PagePreviewHost 内 ToastHost（:524）
    补传 `mode: this.model.effectiveColorMode()`（V2 构造表达式求值期
    取值，previewModel 已注入 systemDark）。previewPageMap 产品屏构造点
    （:288-349）零传参零改动——页面组件为 getter 形态（§6.5），经 (a)
    通路自动生效。
  - **验收口径**：V1 组件无法观察 V2 状态，深浅切换后**重进页刷新**为
    自检台验收口径（非实时跟随，§10-14）；产品屏/SbCapsule/overlay
    全量深浅双形态走查含在 §8.2-1。
- **ShareLandingPage**：ShareReceiveAbility 与主应用同进程
  （module.json5 无独立 process 声明），但 share 侧无 AppHost 装配面
  （AppHost.mount 仅 EntryAbility.ets:42——share 侧无 model，落地页取
  本进程 `context.config.colorMode`、不依赖 AppHost 的设计正确）。
  Color.Gray 收编 tokenColor('textSecondary', mode)；mode 取本进程
  `context.config.colorMode`（ShareReceiveAbility loadContent 前读取经
  LocalStorage 注入或构造传参）。**已知边界：落地页经本进程
  config.colorMode 渲染，实际档位取决于应用级 setColorMode 同进程
  传导行为**——主 App 手动切 light/dark 档后，setColorMode 是否传导至
  落地页会话的 config.colorMode 属系统行为（应用级 setColorMode 同进程
  语义+UIExtension 会话窗口 Configuration 判定规则，官方文档未承诺），
  真机实测定论（§8.3-8）；实测前不假设「按系统深浅渲染」、不假设
  「跟随手动档」——落地页手动档深色正确性的兜底路径=share 侧直接读
  preferences appearance（§11-B，实测传导失效时再升级）。

### 6.11 逐屏适配范围（验收走查清单）

Index（页签/全局层）+ 12 产品页 + 13 组件 + PocDiscovery +
ShareLandingPage 全量。走查口径见 §8.2。

---

## 7. 启动窗系统级约束（如实 note）

启动窗为系统级渲染（Ability 进程拉起、窗口创建前）：**深浅只跟随系统
colorMode**（dark 限定词目录资源机制）。手动覆盖档（light/dark）下，启动
那一瞬仍按系统深浅呈现，进 App 后（首帧起 Token 层按 effectiveColorMode）
按档位。macOS（启动窗先于 NSApp.appearance 应用）与 Windows（启动画面
先于 RequestedTheme 注入）同理——三端行为一致，属平台机制约束非缺陷。
分享落地页（ShareReceiveAbility 与主应用同进程、share 侧无 AppHost
装配面）经本进程 config.colorMode 渲染，实际档位取决于应用级
setColorMode 同进程传导行为（§6.10；与启动窗「纯系统深浅」不同口径——
落地页进程内配置面存在传导可能，真机实测 §8.3-8 定论）。

---

## 8. 验收口径

### 8.1 host 可测面（纯函数测试；宿主形态由实施计划定）

1. `resolveEffectiveColorMode` 三档×systemDark 两态六格矩阵。
2. `parseSettings` appearance 白名单：合法三值直通/非法串/缺失/null/
   坏 JSON → 'system'；存量 JSON（无 appearance 键）全字段零破裂。
3. `defaultSettings` 含 appearance:'system'。
4. fullSettings 增 appearance 完整产出且 ?? 'system' 兜底。
5. Token 双值：18+3 token 双值对齐（overlayBackground/shadowColor 等
   新 token 存在性+双值非空）。

### 8.2 emulator 渲染面（模拟器走查）

1. 逐屏深浅切换走查：系统深浅切换（system 档实时跟随）+ 设置三档切换
   （即时生效）×12 产品页+Index 全局层（页签/Toast/气泡/通知卡/胶囊/
   Overlay 确认卡/PIN 对话框）+已压栈二级页（Compose 压栈后切深浅，页面
   实时刷新——@Param 响应链实证）。
2. 深色渲染正确性：pageBackground 深底/卡片深底/文字三阶对比/功能色/
   brand 按钮/浮层底/阴影——逐屏无白底残留、无不可读对比。
3. 设置三档：radio 即点即切+Toast+持久化（杀进程重启档位保持）+切换
   system 档后系统深浅变化恢复跟随（onConfigurationUpdate 订阅恢复）。
4. 一多三断点（sm/md/lg）×深浅两态：FlowNavShell 限宽底色（md/lg 外圈
   深色）/sm 透明（零变化）。
5. QR 深浅两态均白底黑码（豁免面不回归）。
6. 构建闸：`cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node
   '<DevEco>/tools/hvigor/bin/hvigorw.js' assembleHap --mode module -p
   product=default`（SignHap 无签名跳过属预期）。

### 8.3 真机挂起项（无法 emulator 替代的验收，如实挂起）

1. 深色渲染真机校准：OLED 真机观感（对比度/亮度阶/浮层/阴影）。
2. brand dark 值校准（§5.3-3 判据：深色主按钮白字可读性+深底 brand 文字
   清晰度；#2E6BE8…#4D8DFF 区间）。
3. shadowColor dark 与 SCRIM_COLOR 双档观感（候选 #33000000）。
4. 启动窗深色真机形态（系统深色下启动窗 #191A1C 呈现）。
5. 系统组件自动深色化清单核验（dark 目录出现后：系统弹层/半模态 Sheet
   默认底/SymbolGlyph 未显式着色者——App 内 sys.color 零直依已实证
   （grep ets/ 仅 widget 有），系统组件面为隐式系统行为需真机核）。
6. onConfigurationUpdate 真机行为：system 档下系统深浅切换实时通知；
   light/dark 档期间无通知（系统语义）；切回 system 档订阅恢复+
   setColorMode(NOT_SET) 后 config.colorMode 重读校准正确性。
7. 深浅切换性能（默认全量重绘路径）真机流畅度——若不足再评估
   configColorModeChangePerformanceInArkUI metadata（前提=纯状态绑定已
   满足，本稿 §2 Non-goals 已列不做）。
8. 同进程落地页 config.colorMode 实际档位核验：主 App 手动切 light/dark
   档后拉起分享落地页，实测落地页 config.colorMode 实际档位（应用级
   setColorMode 同进程语义+UIExtension 会话窗口 Configuration 判定规则
   真机确认；浅色系统+手动 dark / 深色系统+手动 light 两向都要测）——
   传导生效则落地页跟随手动档、失效则按系统深浅；实测结论回写
   §6.10/§11-B（失效时评估 share 侧直接读 preferences appearance 增强
   升级）。

---

## 9. 与阶段 4 UI 衔接

- **发布定位**：阶段 4 UI（浅色基线 MVP）合流后的独立外观功能。阶段 4
  Token.ets 双值形为深色铺路预留（头注自述「本批 Light 基线渲染；暗黑经
  同名 token 换值」），本批即该预留消费链的激活：25 处 `@Param mode`
  声明（12 页+13 组件）、`tokenColor(name, mode)` 双值入参、全仓 25 处
  `mode: this.mode` 传递链全部从静态 light 消费转为 effectiveColorMode
  响应式消费。
- **零回退保证**：appearance 缺省 = system 档 + systemDark 缺省 false
  （浅色）——除分享落地页注记色 Color.Gray→textSecondary 统一微调（统一
  次级文字色系：Color.Gray #808080 非 Token 色收编为 textSecondary；白底
  对比度 3.95→3.63:1 微降仍达 AA 大字线，§5.3 量化表；§6.9 收编裁定的有
  意微调豁免）外，浅色系统用户观感与阶段 4 合流态一致（保锚零回退
  Constraint 5）。
- 实施顺序依赖：Token 新增 3 token → AppearanceSetting/纯函数/AppViewModel
  → SettingsSnapshot/Store/ViewModel → EntryAbility/AppHost → 页面 getter
  改造 → Index 全局层+FlowNavShell → Poc/ShareLanding → 启动窗资源 →
  i18n → 走查（详见实施计划，本稿不展开任务拆分）。

---

## 10. 决策点表

### BOSS 已裁定（不再开放）

| # | 决策 | 内容 |
|---|---|---|
| 1 | 范围 | 仅鸿蒙端；双端零碰 |
| 2 | 形态 | 跟随系统+手动覆盖三档（设置 系统/浅色/深色；对齐 mac/win 三档） |
| 3 | 构建路径 | 甲案：Token.ets 双值形+响应式 mode 源（MVI 同构）；乙（sys.color）丙（资源化）已否决 |

### 协调席 how 调用（已采纳为设计裁定）

| # | 调用 | 本稿落点 |
|---|---|---|
| 4 | 色值来源 | Token 预留 dark 值为基础+官方暗黑规范对齐复核（§5.3：官方值未公开，量化判据实测+真机校准定档）；brand dark #317AF7 保留+校准判据 |
| 5 | mode 源架构 | SettingsStore appearance 三档可选字段（Constraint 16 承袭）+ AppViewModel 响应式（@Trace systemDark+effectiveColorMode 方法，@Computed/@Provider 经 §5.1 实证排除） |
| 6 | 系统监听 | EntryAbility onConfigurationUpdate→AppHost（仅 system 档产出变化）+ 启动读 context.config.colorMode |
| 7 | mode 注入 | @Param mode 链改 effectiveColorMode 响应式驱动——实证定案：页面 getter+组件 @Param 双形态（§5.1/§6.5） |
| 8 | 启动窗 | dark/element/color.json 补值+系统级约束如实 note（§7） |
| 9 | 设置项 | 「外观」组三档+持久化+i18n 三目录齐补（§6.8） |
| 10 | 适配范围 | 全 UI 屏；16 处硬编码收编（14 行 hex+2 行 Color.Gray；QR 4 行与实况窗 brand 常量 1 行豁免保留；阴影深色复核）；widget 不动（§6.9） |
| 11 | 发布组织 | 阶段 4 合流后独立外观功能（§9） |

### 本稿新增裁定（实证推导出的必要设计定案）

| # | 裁定 | 依据 |
|---|---|---|
| 12 | setColorMode 系统层强制点（双轨同源） | App 内 sys.color 零直依（grep 实证仅 widget），但 dark 目录出现触发系统组件自动深色化（§5.2-5 官方规则）；纯 TS 方案在「手动浅色档+系统深色」下系统组件层分裂——setColorMode 为唯一消歧机制，且与 macOS NSApp.appearance 唯一强制点同构 |
| 13 | productPageMap 4 处底色经 FlowNavShell 薄壳组件承载 | 全局 @Builder 无状态刷新（§5.1-4 官方实证），顺带消四处同构重复 |
| 14 | PocDiscovery/ShareLandingPage 非实时形态 | V1 组件/share 侧无 AppHost 装配面的机制边界（§6.10；ShareReceiveAbility 与主应用同进程），自检台重进页刷新为验收口径（页进入 systemDark 注入+overlay 补传双通路）；分享落地页经本进程 config.colorMode 渲染、实际档位取决于应用级 setColorMode 同进程传导（真机实测 §8.3-8） |
| 15 | toast/浮层深色不反转（深灰底白字） | 对齐 HarmonyOS 系统深色 toast 观感+浮层亮度阶原则（§6.1 overlayBackground） |

### 留施工席的实现细节（不改变设计语义）

- AppHost 构造后注入 systemDark 的具体形态（构造入参 vs 构造后方法调用，
  §6.4 推荐后者）。
- PocDiscovery 页级 overlay 补传的 previewMode 用 V1 @State 而非 @Local
  （@Entry 是 V1 组件，@Local 为 V2 装饰器仅 @ComponentV2 可用，§6.10-b）。
- FlowNavShell 内容槽 @BuilderParam 转发的具体写法（尾随闭包）。
- 外观组插位微调（通知组与通用组之间为基准位，实施时如遇组序约束可
  调整相邻位次——组语义不变）。

---

## 11. 真需 BOSS 拍板项（无——本稿设计面无新增待裁）

范围/形态/路径均已 BOSS 拍板；协调席 how 调用全部采纳落点；§10-12/15
为本稿实证推导的设计定案（技术必要性充分，如需上诉复核请点名条目）。
可选增强两项主案均不采，列此备档：
- **§11-A**：onCreate 同步预读 preferences appearance（消手动档首帧
  闪变；代价=SettingsStore 第二读取路径）。
- **§11-B**：ShareLandingPage share 侧直接读 preferences appearance 档
  （落地页按手动档渲染兜底；触发条件=§8.3-8 实测 setColorMode 同进程
  传导失效——传导生效时零需要；代价=share 侧引入设置装配面）。
若 BOSS 要求「手动档启动零闪变极致形态」再升级 A/B。

---

## 12. 新增命名清单（入 NAMING 宪章口径）

| 名称 | 类别 | 说明 |
|---|---|---|
| `AppearanceSetting` | runtime/Snapshot 定义+ui/AppModels re-export 类型 | 外观三档字面量联合（'system'/'light'/'dark'；定义落 runtime 层、ui 层 re-export，零跨层 import 环） |
| `appearance` | SettingsSnapshot 可选字段 | 外观持久档（Constraint 16 可选） |
| `resolveEffectiveColorMode` | ui/AppModels 纯函数 | 三档+系统深浅→TokenColorMode 解析（host 可验） |
| `systemDark` | AppViewModel @Trace 字段 | 系统深浅现势（装配侧维护） |
| `effectiveColorMode()` | AppViewModel 方法 | 生效色彩模式投影（快照 appearance+systemDark） |
| `onSystemColorModeUpdate` | AppHost 方法 | 系统深浅注入入口（幂等） |
| `applyAppearance` | AppHost 方法 | 外观档应用唯一入口（setColorMode 强制+幂等 gate） |
| `calibrateSystemDark` | AppHost 私有方法 | systemDark 校准（仅赋值零回调，结构上无递归） |
| `lastAppliedAppearance` | AppHost 私有字段 | applyAppearance 幂等 gate 记忆值（档位不变零重调） |
| `setAppearance` | SettingsViewModel 方法 | 外观档持久（fullSettings 基底） |
| `FlowNavShell` | ui/components 组件 | 全屏流 NavDestination 薄壳（限宽+双档底色） |
| `fullBleed` | FlowNavShell @Param 参数 | sm 全宽透传判定（true=不限宽+透明底，md/lg 限宽+外圈底色，§6.6） |
| `previewMode` | PocDiscovery @State 字段 | 自检台页进入外观档快照（V1 @State，页级 overlay 补传源，§6.10-b） |
| `overlayBackground` | Token 色彩 token | 浮层底（Toast/多选条） |
| `overlayButton` | Token 色彩 token | 浮层白透次级钮底 |
| `shadowColor` | Token 色彩 token | 组件投影 |
| i18n 5 键 | string.json | settings_group_appearance/appearance_system/appearance_light/appearance_dark/appearance_changed |

全部技术标识英文直白，无航空隐喻词（appearance/mode/shell/overlay 均
直白技术语义），符合 NAMING 宪章「结构换航空、动作保持直白」边界。
`FlowNavShell` 的 Shell 为容器直白词（同现势 SbCapsule/ToastHost 家族）。

---

## 13. 现状缺口与坐标总表（勘察实证，施工定位用）

1. **模式解析源缺口**：EntryAbility.ets（全 81 行）零 onConfigurationUpdate
   重写、零 colorMode 读取（onCreate 仅 pendingWant）。
2. **mode 注入链缺口**：25 处 `@Param mode: TokenColorMode = 'light'`
   （12 页+13 组件，组件含 SbCapsule/SheetHandle/ToastHost 等）；
   `mode: 'light'` 字面量传参 **0 处**（全靠默认值）；`mode: this.mode`
   传递 25 处已铺好（页面内 21+组件间 4——DevicePickerSheet×2/
   ReceiveConfirmSheet×1/RenameSheet×1）；Index 全局层组件构造零传
   mode（§6.5 表），PocDiscovery 侧 8 处 overlay 构造点零传 mode
   （§6.10-b）。
3. **Index.ets**：productPageMap 全局 @Builder 内 4 处
   `tokenColor('pageBackground', 'light')`（:126/:148/:169/:192）+页签
   tabItem 双态 fontColor :391/:394 硬编码双 hex。
4. **启动窗**：base/element/color.json 单值 #FFFFFF；resources 无 dark
   目录（base/en_US/zh_CN/rawfile 四目录形态）。
5. **SettingsPage**：8 组结构（gate/security/clipboard/screenshot/web/
   notify/general/about），零外观组。
6. **Token 外硬编码**：全仓 grep 命中 21 行 hex=消费面 19 行（收编 14+
   QR 豁免 4+LiveViewTracker 豁免 1，清单与口径 §6.9）+非消费面 2 行
   排除（LiveViewTracker.ets:10 注释内 #FFF1F3F5 文档示例、
   WebShareLogic.ets:407 分享 HTML 内嵌 CSS 色值串——非 App UI 消费面，
   不入收编与豁免清单）+2 行 Color.Gray+SCRIM_COLOR 单值（Token 内）+
   26 处 Color.White/Black（豁免类）。
7. **i18n**：三目录各 370 键，零 appearance 键。
8. **AppViewModel**：@ObservedV2 七 @Trace 字段（AppModels.ets:84-147）；
   AppHost readonly model（:296）、hub.subscribe（:666）、applySnapshot
   （:669 bootstrap/:1208 onSnapshot 内）、onSnapshot（:1207-1216，
   applyAppearance 注入点）、hubHandler（:363-377，仅 reject:/
   clipboard:written:/web:visitor: 三前缀、无 config: 分支）、
   EngineRuntime 自订阅（:159-162 scheduleRefresh）、emit
   config:settings（EngineRuntime.ets:727）。
9. **设置链**：SettingsSnapshot（Snapshot.ets:65-90）四域可选先例；
   parseSettings 白名单（SettingsStore.ets:93-129）；fullSettings 基底
   （SettingsViewModel.ets:70-89）；saveSettings→emit config:settings
   （EngineRuntime.ets:722-727）。
10. **widget**：sys.color 自适应（2x2 五处/2x4 六处），零改动。
11. **双端参照**：macOS AirLaneAppearance.swift（三档枚举 rawValue 持久化
    →NSApp.appearance 唯一强制点 system=nil/light=aqua/dark=darkAqua+
    applyStoredAppearance 幂等双路径）；Windows AppTheme.cs（ThemeIndex
    0/1/2→ElementTheme.Default/Light/Dark）。

（行号基准：阶段 4 合流实核态 worktree HEAD 475e307；定位一律符号名
优先、行号辅助——后续组件抽取类重构会持续移动行位。）
