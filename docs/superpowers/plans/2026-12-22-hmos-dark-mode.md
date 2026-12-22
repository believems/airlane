# AirLane 鸿蒙深色模式实施计划

日期：2026-12-22 ｜ 状态：评审-修复闭环定稿可派工（With fixes：2 Critical+3 Important+4 Minor 全采纳修复；设计稿评审-修复闭环全闭合后生成；本计划为施工单源）
分支：doc/hmos-dark-mode-plan（自 main 6a19049 拉出）｜ 执行席：鸿蒙施工席小Y（Windows 开发机 +
DevEco Studio 26 / HarmonyOS 7 模拟器；任务书自包含交付模式，无法回会话问 BOSS）
派工席位：协调席（本计划为「实施者无法独自做出的决策」集合，非代码转录）

## Header

- **Goal**：鸿蒙端补齐深色模式——跟随系统+手动覆盖三档（system/light/dark），全 UI 屏
  深浅双形态渲染，Token 双值消费链激活，硬编码色收编，色值经官方暗黑规范对齐校准。
  范围仅鸿蒙端（`harmonyos/`），macOS/Windows 双端零触碰。当前可验验收面=host 单测
  全绿零回退+构建闸+emulator 渲染清单+i18n 三目录一致；真机校准 8 项挂起（挂起≠完成）。
- **Architecture**：设计稿甲案承袭（Token.ets TS 常量双值对+响应式 effectiveMode 源，MVI
  同构）+阶段 4 三段分层承袭：runtime/ 装配逻辑（host 单测可验，零设备 API 直依）、
  ui/ ArkUI 层（@ObservedV2 MVI：事件→静默 refresh→快照投影）、EntryAbility/AppHost
  设备壳（colorMode 读取/监听/强制唯一落点）。appearance 变化零旁路——复用既有
  SettingsViewModel→AppDispatch.saveSettings→EngineRuntime（emit `config:settings`+
  scheduleRefresh 异步产快照）→AppHost.onSnapshot→model.applySnapshot→UI 回读同一条链；
  applyAppearance 注入点即 onSnapshot 口。系统层强制=`ApplicationContext.setColorMode`
  （对齐 macOS NSApp.appearance 唯一强制点）；Token 层渲染源=effectiveColorMode()。
- **Tech Stack**：ArkTS Stage 模型（API 26 / HarmonyOS 7 唯一基线不向下兼容）、ArkUI
  状态管理 V2（@ObservedV2/@Trace/@Param/@ComponentV2/@Local）、AbilityKit
  `UIAbility.onConfigurationUpdate`+`ConfigurationConstant.ColorMode`+`ApplicationContext.
  setColorMode`、resources dark 限定词目录、hypium host 单测（`entry/src/test/`
  LocalUnit 形态）、hvigorw CLI。三方依赖零新增（需引新库停下上报协调席）。
- **Spec 路径**（单源，冲突以 spec 为准）：
  - `docs/superpowers/specs/2026-12-22-hmos-dark-mode-design.md`（深色模式设计稿单源：
    色值/API 契约/注入链形态/硬编码清单/真机挂起 8 项——本计划全部从该稿论证）
  - `docs/superpowers/specs/2026-12-20-harmonyos-ui-design.md`（A 稿：15 屏逐屏规格/
    Token 表/i18n 域——UI 上游）
  - `docs/superpowers/specs/2026-12-20-harmonyos-core-logic.md`（B 稿：MVI/持久化上游）
  - `docs/superpowers/plans/2026-12-22-hmos-phase4-feature-completion.md`（阶段 4 计划：
    验证命令口径/真机挂起纪律/白名单纪律承袭源）
  - 现势代码 `harmonyos/entry/src/main/ets/`（main 6a19049 阶段 4 合流态——Consumes
    签名事实源，符号名优先、行号辅助）
  - macOS `AirLaneAppearance.swift` / Windows `AppTheme.cs`（三档语义与文案对齐参照，
    仅语义不复制结构）、`ai-spec/protocol.md`（协议事实源——本批零协议面改动）、
    `docs/NAMING.md`（命名宪章，任务 1 落地）
- **For agentic workers**：REQUIRED SUB-SKILL superpowers:subagent-driven-development
  / executing-plans，Steps checkbox。逻辑任务（1-4）持 test-driven-development 纪律
  （红绿法：先写失败测试、跑验失败、最小实现、跑验过、commit——顺序不可跳）；设备壳
  任务（5）与 UI 任务（6-13）验收=构建闸+emulator 装机渲染清单（逐项走查回执），不写
  host 单测；测试形态一律 hypium `describe/it/expect`（`entry/src/test/` LocalUnit）；
  逐任务小步推进，每任务独立 commit，scope 一律 `hmos`。

## Global Constraints（逐行钉值，全部任务的硬边界）

1. **runtime 零设备 API 直依**：colorMode 读取/监听/强制（AbilityKit API）全部落
   EntryAbility（装配侧）与 AppHost（设备 API 边界先例：preferences/context/notify
   均在此）；`resolveEffectiveColorMode`/`appearanceColorModeOf`/`shouldApplyAppearance`
   纯函数入参收纯值（boolean systemDark / AppearanceSetting 字面量），host 单测可验。
2. **Token 单源**：所有颜色经 `ui/theme/Token.ets`（含新增 3 token）；组件零私藏色值。
   `Color.White` 深底白字正当豁免类（brand 按钮白字/浮层白字，双档同值属对比语义）、
   QR 内容色（白底黑码）、实况窗 brand 常量（LiveViewTracker）、widget sys.color 四类
   豁免保留（设计稿 §6.9 豁免表——零回归）。
3. **Constraint 16 可选性承袭**（SettingsSnapshot 四域先例同构）：`appearance?` 可选字段
   +消费侧 `?? 'system'` 兜底+存量字面量构造零破裂（Snapshot.test.ets `makeSettings`
   六字段构造不改）+parseSettings 白名单解析+fullSettings 完整产出。构建闸破裂即违反本条。
4. **MVI 同构零旁路**：设置切换档走 SettingsViewModel→dispatch.saveSettings→EngineRuntime
   （emit `config:settings` 自订阅 scheduleRefresh 异步产快照）→AppHost.onSnapshot→
   model.applySnapshot→UI 回读。appearance 变化不新增第二条事件链；applyAppearance
   注入点=AppHost.onSnapshot 内 applySnapshot 之后（进度/设备等非档位快照刷新同过此口，
   幂等 gate 保证零重复 setColorMode）。
5. **保锚零回退**：不改任何浅色基线行为；appearance 缺失/非法一律 system 档；
   systemDark 缺省 false（浅色）——浅色系统用户观感与阶段 4 合流态一致，唯一
   例外=分享落地页注记色 Color.Gray→textSecondary 统一微调（统一次级文字色
   系：Color.Gray #808080 非 Token 色收编为 textSecondary；白底对比度
   3.95→3.63:1 微降仍达 AA 大字线，设计稿 §5.3 量化表；设计稿 §6.9 有意
   微调豁免）；除该微调外逐屏零变化。
6. **过程词零残留**：入库代码/注释/commit/页面文案零过程叙事（批次/原为/改为/曾/
   临时/占位待补零残留），只描述最终形态与设计理由。
7. **命名入宪**：新增命名见设计稿 §12 清单（17 条，含 `fullBleed`/`previewMode`）
   +本计划新增 2 条（`appearanceColorModeOf`/`shouldApplyAppearance`），任务 1
   一次写入 NAMING.md。
8. **白名单 git add 纪律**：显式文件清单（每任务 Files），禁 `-A`；commit 前自查
   本任务临时代号 grep 清零。
9. **双端零碰**：`macos/`、`windows/` 目录零改动（git diff 核验）。
10. **既有交付面改动白名单（本批全部，计划外零改动）**：
    `runtime/Snapshot.ets`（AppearanceSetting 类型+appearance 可选字段）、
    `store/SettingsStore.ets`（默认/解析扩展）、`ui/AppModels.ets`（re-export+三纯函数+
    AppViewModel systemDark/effectiveColorMode）、`ui/viewmodel/SettingsViewModel.ets`
    （fullSettings/setAppearance）、`ui/AppHost.ets`（外观面三方法+两调用点）、
    `entryability/EntryAbility.ets`（onConfigurationUpdate+启动注入）、
    `ui/theme/Token.ets`（3 新 token+头注计数）、`ui/components/FlowNavShell.ets`
    （新件）、`ui/components/SbCapsule.ets`（mode 源改造+阴影收编）、
    `ui/components/ToastHost.ets`/`RejectBubble.ets`/`InAppNoticeCard.ets`（色值收编）、
    `pages/` 12 页（getter 改造；HomePage 另含 2 处收编、Index 另含全局层+页签+
    FlowNavShell、SettingsPage 另含外观组）、`pages/PocDiscovery.ets`（注入+补传+收编）、
    `share/ShareLandingPage.ets`+`share/ShareReceiveAbility.ets`（mode 注入+收编）、
    `resources/dark/element/color.json`（新件）、`resources/{base,zh_CN,en_US}/element/
    string.json`（外观 5 键）、`docs/NAMING.md`、`entry/src/test/`（新增 2 文件+3 既有
    文件追加+List.test.ets 注册）。**零改动硬锚**：core/ 全部、netstack/ 全部（含
    HttpServerSubset/TlsOutboundClient/LiveViewTracker——实况窗 brand 常量豁免不动）、
    policy/ 全部、runtime/ 其余（EngineRuntime/Coordinator/Recorder 等零改动——
    saveSettings 快照透传自动携带 appearance）、widget/ 全部（sys.color 自适应）、
    form/ 全部、module.json5/main_pages.json/form_config.json 零改动。改动处存量断言
    逐字保锚零回退（存量 host 基线 366 项/46 文件，词边界 `grep -rE "\bit\("`
    精确计数实证（=hvigorw Tests run 数；子串匹配口径含 emit(/split(/
    makeScreenshotHit( 等虚高）——实施首日跑验记录逐文件计数回执，收口任务
    核对零回退+新增全绿）。
11. **阶段 4 安全与先例锚承袭**：PIN 值永不入日志/UI 状态/事件/断言文本；E2 指纹
    单档、Web 通道门卫、剪贴板/截图链路等阶段 4 全部修复钉面（C1-C4/修笔 2/3/
    I3-I5/Constraint 15）零触碰零弱化——本批为外观域，任何触及上述面的实现即停下
    上报；emulator netstack 平台缺陷承袭（不为绕缺陷改语义）。

## Review Focus（评审焦点：spec 隐含但任务测试/走查最易漏的 7 类咬人面）

执行计划评审与走查时逐条核以下输入/失败模式是否被 owning task 钉死：

| # | 咬人输入/失败模式 | 期望行为 | 钉死的 owning task |
|---|---|---|---|
| F1 三档解析边界 | appearance 值 null/缺失/非法串（'blue'/数字/坏 JSON）；快照 settings.appearance 为 undefined；系统深浅两态 | 非法与缺失一律回落 system 档（跟随系统）；resolveEffectiveColorMode 六格矩阵（三档×systemDark 两态）钉死；浅色系统+缺失观感=阶段 4 合流态 | 任务 2（六格矩阵+gate）+任务 4（parseSettings 白名单五形态+存量 JSON 零破裂） |
| F2 system 档实时跟随 | system 档下系统深浅切换（控制中心快捷开关）；onConfigurationUpdate 触发源多元（语言/字号变更同样回调） | onConfigurationUpdate 无过滤转发（勿加「深浅未变即不转发」分支）→onSystemColorModeUpdate 幂等赋值→systemDark @Trace→页面实时刷新；无关触发值不变零动作 | 任务 5（注入链+转发钉面）+任务 7（页面刷新消费面首验）+任务 14 走查（system 档系统深浅切换实时跟随+已压栈页） |
| F3 手动档固定+订阅阻断 | light/dark 档期间系统深浅切换；固定档期间 config.colorMode 陈旧；切回 system 档 | 手动档 setColorMode(LIGHT/DARK) 固定、不依赖系统通知（订阅被系统阻断语义自洽）；切回 system=setColorMode(NOT_SET)+重读 config.colorMode 校准 systemDark（值可能陈旧）；手动档下系统深浅切换 UI 零跟随 | 任务 2（gate+映射纯函数）+任务 5（applyAppearance 语义钉面）+任务 14 走查（深色系统+手动 light 两向）+真机挂起 6 |
| F4 保锚零回退 | 浅色系统用户（appearance 缺省/持久 system）；存量偏好 JSON（无 appearance 键）；存量 SettingsSnapshot 六字段字面量 | 解析回退 system；六字段字面量构造零破裂；浅色观感与阶段 4 一致（页面底/卡片/文字/功能色逐屏零变化；落地页注记色 Color.Gray→textSecondary 统一微调为设计稿 §6.9 有意豁免——除该微调外零变化） | 任务 4（存量 JSON 零破裂+defaultSettings）+任务 14 走查（浅色基线回归逐屏零变化锚） |
| F5 幂等 gate | 进度/设备等非档位快照高频刷新（每次都过 onSnapshot）；渲染期反复调用 | lastAppliedAppearance 记忆值：档位不变零 setColorMode 重调（shouldApplyAppearance 纯函数 host 钉死 null→任意 true/同值 false/异值 true）；AppHost 消费面单点 | 任务 2（gate 三态测试）+任务 5（消费+调用点） |
| F6 PocDiscovery 注入通路 | 自检台 previewModel（独立 AppViewModel，快照无 appearance、systemDark 恒 false→深色下恒 light）；8 处 overlay 构造点零 mode 传参 | aboutToAppear 单点注入（AppHost.current().model.effectiveColorMode()→previewModel.systemDark+@State previewMode 同源同写一次）→嵌套 12 页 getter/SbCapsule/overlay 全链走通；重进页刷新为验收口径（V1 组件无法观察 V2 状态，非实时跟随） | 任务 13（注入+补传）+任务 14 走查（自检台 12 产品屏+SbCapsule+overlay 深浅双形态） |
| F7 getter 编译降级 | ArkTS struct 私有 getter 本仓零先例（V2 装饰器体系编译接受度未实证） | 首个改造件（SbCapsule，任务 6）即编译验证载体：编译过→12 页同形态；编译拒绝→降级 `mode(): TokenColorMode` 方法+全量 `this.mode`→`this.mode()` 替换（语义等价，@Trace 依赖经方法调用建立不受影响）——降级触发即回执呈报 | 任务 6（载体+降级预案）+任务 7（12 页同形态跟进） |

## File Structure

```
harmonyos/entry/src/main/
├── ets/
│   ├── runtime/
│   │   └── Snapshot.ets          Modify：AppearanceSetting 类型定义+SettingsSnapshot.appearance 可选字段
│   ├── store/
│   │   └── SettingsStore.ets     Modify：defaultSettings 增 appearance:'system'+parseSettings 白名单解析
│   ├── ui/
│   │   ├── AppModels.ets         Modify：re-export 类型+resolveEffectiveColorMode/appearanceColorModeOf/
│   │   │                            shouldApplyAppearance 三纯函数+AppViewModel @Trace systemDark+effectiveColorMode()
│   │   ├── AppHost.ets           Modify：外观面（onSystemColorModeUpdate/calibrateSystemDark/applyAppearance/
│   │   │                            lastAppliedAppearance）+bootstrap/onSnapshot 两调用点
│   │   ├── viewmodel/
│   │   │   └── SettingsViewModel.ets  Modify：fullSettings 增 appearance 兜底+setAppearance 动作
│   │   ├── theme/
│   │   │   └── Token.ets         Modify：overlayBackground/overlayButton/shadowColor 三 token+头注计数 21
│   │   └── components/
│   │       ├── FlowNavShell.ets  Create：全屏流 NavDestination 薄壳（限宽+双档底色，@BuilderParam 内容槽）
│   │       ├── SbCapsule.ets     Modify：mode 源改 model.effectiveColorMode（getter 形态）+阴影收编
│   │       ├── ToastHost.ets     Modify：toast 底收编 overlayBackground
│   │       ├── RejectBubble.ets  Modify：阴影收编 shadowColor
│   │       ├── InAppNoticeCard.ets  Modify：阴影收编 shadowColor
│   ├── pages/
│   │   ├── Index.ets             Modify：全局层组件构造点补传 mode+页签双 hex 收编+productPageMap 4 处
│   │   │                            Stack+Column 包装收敛 FlowNavShell
│   │   ├── HomePage.ets          Modify：getter 改造+多选条 2 处收编（overlayButton/overlayBackground）
│   │   ├── HistoryPage/SettingsPage/ComposePage/BatchPage/ReceiveProgressPage/DonePage/
│   │   │   DeviceDetailPage/PinSettingsPage/TrustManagePage/RulesPage/WebSharePage.ets
│   │   │                            Modify：getter 改造（删 @Param mode 声明+增 getter，页内引用零改动）
│   │   ├── SettingsPage.ets      Modify（另）：外观三档组（radio 形态+Toast 回显）
│   │   ├── PocDiscovery.ets      Modify：previewModel systemDark 注入+@State previewMode+8 处 overlay 补传
│   │   │                            +6 处 hex 收编（QR 2 处保留）
│   ├── share/
│   │   ├── ShareReceiveAbility.ets  Modify：loadContent 前 LocalStorage 增 mode 键（本进程 config.colorMode）
│   │   └── ShareLandingPage.ets     Modify：Color.Gray 2 处收编 tokenColor('textSecondary', mode)
│   └── entryability/
│       └── EntryAbility.ets      Modify：onConfigurationUpdate 重写+onWindowStageCreate 构造后系统深浅注入
├── resources/
│   ├── dark/element/color.json   Create：start_window_background #191A1C（触发系统组件自动深色化）
│   └── {base,zh_CN,en_US}/element/string.json  Modify：外观 5 键（各 370→375）
└── test/
    ├── Appearance.test.ets       Create：解析/映射/gate/投影 host 断言组
    ├── Token.test.ets            Create：token 双值钉值断言组
    ├── StoreMapping.test.ets     Modify：parseSettings appearance 白名单组
    ├── EngineRuntime.test.ets    Modify：setAppearance 持久化完整产出组
    └── List.test.ets             Modify：新测试文件注册
```

（组件层 13 处 `@Param mode` 声明中 12 组件保留零改动——纯展示组件不引入 model
依赖，@Param 值同步链闭环；SbCapsule 特例改造见任务 6。）

## 任务分解（14 任务按依赖序；每任务一个 commit）

> 逻辑任务（1-4）通用尾步：① host 单测（验证命令 A）全绿零回退；② 构建闸
> （验证命令 B）0 错误；③ `git add` 白名单仅本任务 Files（禁 `-A`）；④ commit
> `feat(hmos): <中文最终形态描述>`。设备壳与 UI 任务（5-13）通用尾步：① 构建闸
> 0 错误+host 存量单测全绿（回归）；② emulator 装机+渲染清单逐项回执；③ 涉 i18n
> 键任务跑验证命令 D；④ 白名单 add；⑤ commit。任务 14 尾步含端到端走查与全批销项。

### 任务 1：Token 三新 token 与全批命名入宪（ui/theme+docs 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/ui/theme/Token.ets`
- Create: `harmonyos/entry/src/test/Token.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Modify: `docs/NAMING.md`

Interfaces:
- Produces:
  - COLOR_TOKENS 增 3 条双值对（钉值）：`['overlayBackground', { light: '#CC191A1C', dark: '#CC2E3033' }]`（浮层底——Toast/多选条/自检台 toast）、`['overlayButton', { light: '#33FFFFFF', dark: '#33FFFFFF' }]`（浮层白透次级钮底，双档同值）、`['shadowColor', { light: '#1A000000', dark: '#1A000000' }]`（组件投影，双档同值——dark 校准候选 #33000000 真机项）。头注「色彩 14 token」与列表注释同步改 21（消计数陈旧——18 既有+3 新）。
  - SCRIM_COLOR/brandGradientColors/deviceTypeTint/fileTypeTint 零改动（双档自动）。
- Consumes: 既有 `tokenColor(name: string, mode: TokenColorMode): string`、
  `TokenColorMode`（Token.ets:10/51——未知名回落值语义不动）。

TDD 步骤:
1. [ ] 写失败测试 `Token.test.ets`：`tokenNewPairs_valuesPinned`（tokenColor('overlayBackground','light')==='#CC191A1C' 且 'dark'==='#CC2E3033'；tokenColor('overlayButton','light')===tokenColor('overlayButton','dark')==='#33FFFFFF'；tokenColor('shadowColor','light')===tokenColor('shadowColor','dark')==='#1A000000'）；`tokenKnownNames_lightDarkNonEmpty`（21 名逐个：`tokenColor(name,'light')!==''` 且 `tokenColor(name,'dark')!==''`——名字数组内联 21 项断言双值非空，双档同值对 overlayButton/shadowColor 不断言不等）。
2. [ ] **host 加载小样**（先于实现执行）：Token.ets 顶层含 ArkUI 全局枚举常量（`BlurStyle.COMPONENT_THIN` 等 MATERIAL 五档）——LocalUnit 环境模块加载未实证。先写最小 `it`（仅 import Token.ets+断言 `tokenColor('brand','light')==='#0A59F7'`——正式保留的基线值断言）跑验 A：加载失败（BlurStyle undefined 类报错）即触发降级路径——Token 断言组整组移除、双值验证改挂构建闸+任务 10/14 渲染走查（toast 底/多选条/阴影视觉核对），**降级非静默：回执呈报协调席知悉**；加载通过则全组保留。
3. [ ] 跑验失败（小样通过形态下）。
4. [ ] 实现（3 token+头注计数；零其它改动）。
5. [ ] 跑验过+构建闸+存量全绿。
6. [ ] NAMING.md 一次写入全批命名（设计稿 §12 表 17 条：`AppearanceSetting`/`appearance`/`resolveEffectiveColorMode`/`systemDark`/`effectiveColorMode`/`onSystemColorModeUpdate`/`applyAppearance`/`calibrateSystemDark`/`lastAppliedAppearance`/`setAppearance`/`FlowNavShell`/`fullBleed`/`previewMode`/`overlayBackground`/`overlayButton`/`shadowColor`+i18n 5 键；本计划新增 2 条：`appearanceColorModeOf`/`shouldApplyAppearance`——均技术英文直白无航空隐喻，NAMING 宪章口径）。
7. [ ] commit `feat(hmos): 色彩 token 三新增——浮层底/浮层钮底/投影双值对与头注计数 21，全批外观命名入宪`

### 任务 2：AppearanceSetting 类型与解析/映射/幂等门纯函数（runtime+ui 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/runtime/Snapshot.ets`（AppearanceSetting 类型定义）
- Modify: `harmonyos/entry/src/main/ets/ui/AppModels.ets`（re-export+三纯函数）
- Create: `harmonyos/entry/src/test/Appearance.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - `runtime/Snapshot.ets`：`export type AppearanceSetting = 'system' | 'light' | 'dark';`（字面量联合直写，与 SettingsSnapshot 同文件——类型定义落 runtime 层，ui 层 re-export，零 runtime↔ui import 环）
  - `ui/AppModels.ets`：`export { AppearanceSetting } from '../runtime/Snapshot';`（设置域消费面单语义源）+三纯函数：
    - `export function resolveEffectiveColorMode(appearance: AppearanceSetting, systemDark: boolean): TokenColorMode`——'light'→'light'；'dark'→'dark'；'system'→systemDark?'dark':'light'
    - `export function appearanceColorModeOf(appearance: AppearanceSetting): ConfigurationConstant.ColorMode`——'dark'→COLOR_MODE_DARK；'light'→COLOR_MODE_LIGHT；'system'→COLOR_MODE_NOT_SET（三档→系统枚举单源映射，AppHost 唯一消费；import ConfigurationConstant from '@kit.AbilityKit'——ui 层 import AbilityKit 枚举先例：SettingsPage common/bundleManager）
    - `export function shouldApplyAppearance(lastApplied: AppearanceSetting | null, appearance: AppearanceSetting): boolean`——`lastApplied !== appearance`（null 首调恒 true；同值 false——幂等 gate 判定，AppHost 唯一消费）
- Consumes: `TokenColorMode`（Token.ets:10）；`ConfigurationConstant`（@kit.AbilityKit）。

TDD 步骤:
1. [ ] 写失败测试 `Appearance.test.ets`：`resolve_sixCellMatrix`（('light',false)→'light'、('light',true)→'light'、('dark',false)→'dark'、('dark',true)→'dark'、('system',false)→'light'、('system',true)→'dark' 六格全钉）；`colorModeMap_threeTiers`（appearanceColorModeOf('dark')===COLOR_MODE_DARK、('light')===COLOR_MODE_LIGHT、('system')===COLOR_MODE_NOT_SET 三档钉值）；`gate_nullThenStable`（shouldApplyAppearance(null,'system')===true、('system','system')===false、(null,'dark')===true）；`gate_differentTiersTrue`（('light','dark')/('dark','system')/('system','light') 全 true）。
2. [ ] **ConfigurationConstant 加载小样**：AppModels 新增 '@kit.AbilityKit' import 在 LocalUnit 的加载可行性未实证（AppModels 现零 kit import；SettingsViewModel.test 间接消费 AppModels 链存在）。写一条最小 `it` import AppModels 调 `shouldApplyAppearance` 跑验 A：加载失败即触发降级——`appearanceColorModeOf` 移至 `ui/AppHost.ets` 设备壳内私有方法（不导出，仅 AppHost 消费；构建闸+装机验），`shouldApplyAppearance`/`resolveEffectiveColorMode` 留 AppModels（零 kit 依赖 host 铁测），`colorModeMap_threeTiers` 断言组随迁移移除，回执呈报；通过则三函数全留。
3. [ ] 跑验失败。
4. [ ] 实现（类型+re-export+三纯函数）。
5. [ ] 跑验过+构建闸+存量全绿（AppModels 纯增量——SettingsViewModel.test/HomeViewModel.test 等间接消费面零回退）。
6. [ ] commit `feat(hmos): 外观三档类型与解析/映射/幂等门纯函数——system/light/dark 解析矩阵+系统枚举单源映射+档位不变零重调判定`

### 任务 3：AppViewModel systemDark 与 effectiveColorMode 投影（ui 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/ui/AppModels.ets`（AppViewModel 增 @Trace systemDark+effectiveColorMode()）
- Modify: `harmonyos/entry/src/test/Appearance.test.ets`（追加投影断言组）

Interfaces:
- Produces:
  - `AppViewModel` 增：`@Trace systemDark: boolean = false;`（系统深浅现势，装配侧维护）+方法
    `effectiveColorMode(): TokenColorMode`——`snapshot === null` 或 `snapshot.settings.appearance === undefined` 时 appearance 取 'system'（消费侧兜底），否则取快照值；返回 `resolveEffectiveColorMode(appearance, this.systemDark)`（方法内读 snapshot/systemDark 两 @Trace——依赖求值期建立，现势 vm.settings(model) 同构形态；@Computed 不采，设计稿 §5.1-6 定案）
- Consumes: `resolveEffectiveColorMode`（任务 2）、`AppSnapshot.settings`。

TDD 步骤:
1. [ ] 写失败测试 `Appearance.test.ets` 追加：`effective_nullSnapshotFollowsSystem`（new AppViewModel() 无快照+systemDark=false→'light'；置 systemDark=true→'dark'）；`effective_manualTierOverridesSystem`（快照 settings.appearance='dark'+systemDark=false→'dark'；appearance='light'+systemDark=true→'light'——手动档压系统）；`effective_missingAppearanceFallsBack`（快照 settings 无 appearance 键（六字段字面量构造）+systemDark=true→'dark'；+false→'light'——缺失即 system 档）。快照构造用 `mergeSnapshot` 纯组装（Snapshot.ets 既有导出，settings 用六字段字面量——Constraint 16 存量形态）。
2. [ ] 跑验失败。
3. [ ] 实现（@Trace 字段+方法）。
4. [ ] 跑验过+构建闸+存量全绿。
5. [ ] commit `feat(hmos): AppViewModel 外观投影——系统深浅 @Trace 与快照 appearance 解析为生效色彩模式（缺失兜底跟随系统）`

### 任务 4：持久化链——快照字段/默认解析/设置动作（runtime+store+viewmodel 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/runtime/Snapshot.ets`（SettingsSnapshot 增 appearance 可选字段）
- Modify: `harmonyos/entry/src/main/ets/store/SettingsStore.ets`（defaultSettings/parseSettings 扩展）
- Modify: `harmonyos/entry/src/main/ets/ui/viewmodel/SettingsViewModel.ets`（fullSettings/setAppearance）
- Modify: `harmonyos/entry/src/test/StoreMapping.test.ets`、`harmonyos/entry/src/test/EngineRuntime.test.ets`

Interfaces:
- Produces:
  - `SettingsSnapshot` 增 `appearance?: AppearanceSetting;`（注释：外观三档默认 system 跟随系统，消费侧 ?? 'system' 兜底）
  - `defaultSettings()` 增 `appearance: 'system'`；`parseSettings` 增白名单：`typeof raw === 'string'` 且三值之一→直通；否则（含缺失/null/数字/任意串）→'system'（language 的 en_US/zh_CN 白名单同构先例 SettingsStore.ets:117）
  - `SettingsViewModel`：`fullSettings` 增 `appearance: base.appearance ?? 'system'`（完整字段产出——单域写不冲掉其余域）；`setAppearance(model: AppViewModel, dispatch: AppDispatch | null, value: AppearanceSetting): void`——fullSettings 基底+赋值+`dispatch.saveSettings(next)`（setLanguage 同构 SettingsViewModel.ets:140-147）
- Consumes: `defaultSettings`/`parseSettings` 既有损坏回退语义（null/坏 JSON 回默认——新字段同口径）；`AppDispatch=EngineRuntime`（AppDispatch.ets type 别名——setAppearance 测试传真引擎实例）。

TDD 步骤:
1. [ ] 写失败测试 `StoreMapping.test.ets` 追加：`parseSettings_appearanceWhitelist`（合法 JSON appearance 三值各直通；`'blue'`/`123`/缺失键→'system'；null 输入→defaultSettings 全字段含 appearance==='system'；坏 JSON `'{bad'`→默认）；`parseSettings_legacyJsonZeroBreak`（无 appearance 键的合法 JSON→既有 15 字段值全等+appearance==='system'——存量偏好文件零破裂）；`defaultSettings_appearanceSystem`（defaultSettings().appearance==='system'）。
2. [ ] 写失败测试 `EngineRuntime.test.ets` 追加（fake parts+真 EngineRuntime 既有形态）：`setAppearance_persistsFullSnapshot`（vm.setAppearance(model, engine, 'dark')→经事件链等待（scheduleRefresh 异步形态既有 it 先例）后 engine.getSnapshot().settings.appearance==='dark'，且同快照 screenshotWatch/webShareToken 等既有域值不变——fullSettings 跨域保留）；`setAppearance_engineNullNoop`（dispatch null 不炸——setAppearance 早退分支）。
3. [ ] 跑验失败。
4. [ ] 实现（字段+默认+白名单+fullSettings+动作；Snapshot.test.ets 存量六字段字面量零改动自动验证 Constraint 16）。
5. [ ] 跑验过+构建闸+存量全绿。
6. [ ] commit `feat(hmos): 外观档持久化链——快照可选字段+默认 system 与白名单解析（非法回落跟随系统）+设置动作全量基底写`

### 任务 5：设备壳——EntryAbility 系统深浅注入/AppHost 外观面/启动窗深色资源（装配域）

Files:
- Modify: `harmonyos/entry/src/main/ets/entryability/EntryAbility.ets`
- Modify: `harmonyos/entry/src/main/ets/ui/AppHost.ets`
- Create: `harmonyos/entry/src/main/resources/dark/element/color.json`

Interfaces:
- Produces:
  - `EntryAbility`：`onWindowStageCreate` 内 `new AppHost(this.context)`+`AppHost.mount(host)` 之后、`host.bootstrap()` 之前增系统深浅注入：`host.onSystemColorModeUpdate(this.context.config.colorMode)`（原值直传——判 `=== COLOR_MODE_DARK` 统一在 AppHost.onSystemColorModeUpdate 内，`COLOR_MODE_NOT_SET` 等非 DARK 值按浅色，设计稿 §5.2-1 默认浅色语义；首帧 system 档用户深浅正确——appearance 持久档尚未加载，默认 system；不引入 onCreate 预读 preferences 第二同步读取路径，设计稿 §6.4 定案）；新增重写 `onConfigurationUpdate(newConfig: Configuration): void`——`this.host !== null` 时 `host.onSystemColorModeUpdate(newConfig.colorMode)`，**零过滤分支**（触发源多元如实转发，值不变幂等覆盖——设计稿 §5.2-3 钉面；与启动注入同形态原值直传）。import 增 `Configuration`（@kit.AbilityKit；ConfigurationConstant 仅 AppHost 侧消费）。
  - `AppHost` 增外观面（设备 API 边界，对齐 macOS applyStoredAppearance 幂等唯一入口同构）：
    - `onSystemColorModeUpdate(colorMode: ConfigurationConstant.ColorMode): void`——`calibrateSystemDark(colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK)`+`applyAppearance()`
    - `private calibrateSystemDark(dark: boolean): void`——仅赋值零回调（if 值变才赋；结构上无递归）
    - `private lastAppliedAppearance: AppearanceSetting | null = null`（幂等 gate 记忆值）
    - `applyAppearance(): void`——appearance 取 `this.model.snapshot?.settings.appearance ?? 'system'`；`shouldApplyAppearance(this.lastAppliedAppearance, appearance)` false→return（进度/设备等非档位快照刷新零重复 setColorMode）；true→记忆+`appearanceColorModeOf(appearance)` 经 `this.context.getApplicationContext().setColorMode(mode)`；appearance==='system' 时 setColorMode(NOT_SET) 后重读 `this.context.config.colorMode === COLOR_MODE_DARK` 校准 calibrateSystemDark（固定档期间订阅被系统阻断、值可能陈旧——恢复跟随即校准）
    - 调用点两处：bootstrap 内 `this.model.applySnapshot(bootSnapshot)`（AppHost.ets:669）之后调 `this.applyAppearance()`（初始档）；`onSnapshot`（:1207-1215）内 `this.model.applySnapshot(snapshot)` 之后调 `this.applyAppearance()`（设置切换档经 config:settings→scheduleRefresh→onSnapshot 唯一链覆盖——零旁路，hubHandler 无 config: 分支即证）
  - `resources/dark/element/color.json`：`{"color":[{"name":"start_window_background","value":"#191A1C"}]}`（=pageBackground dark——启动窗与首帧页面底同色衔接无跳变；dark 限定词目录出现即触发系统组件自动深色化：启动窗+系统弹层+半模态默认底+未显式着色 SymbolGlyph——设计稿 §5.2-5 官方规则；base 值 #FFFFFF 零变化）
- Consumes: `AppHost(context: common.UIAbilityContext)` 构造既有、`readonly model: AppViewModel`（:296）、`onSnapshot` 私有（:1207）、bootstrap `engine.onSnapshot` 订阅/hub.subscribe/applySnapshot(bootSnapshot)（:657/:666/:668-669）、`shouldApplyAppearance`/`appearanceColorModeOf`（任务 2，经 './AppModels' import；P2 降级触发则 appearanceColorModeOf 改 AppHost 内私有，随回执口径）、`ConfigurationConstant`（@kit.AbilityKit）。

TDD 步骤（设备壳不写 host 单测——验收=构建闸+装机行为）:
1. [ ] 实现三面（EntryAbility 注入+重写/AppHost 外观面+两调用点/dark color.json）。
2. [ ] 构建闸 0 错误+host 存量单测全绿（回归——AppHost/EntryAbility 不在 host 测面，逻辑已由任务 2 纯函数钉死）。
3. [ ] emulator 渲染验（本任务验收面=系统层——页面 getter/全局层补传在任务 7/8，Token 层此时恒 light）：系统深色下杀进程重启→启动窗深色（dark 资源首帧面）；系统深色下系统弹层/半模态自动深色化目验（dark 目录已就位）；浅色系统用户装机观感零变化（保锚）；页面 Token 层此时仍浅色属预期（getter/补传在任务 7/8），勿误判注入链 bug。
4. [ ] 白名单 add+commit `feat(hmos): 外观设备壳——系统深浅注入与 onConfigurationUpdate 转发/应用外观唯一入口（setColorMode 三档映射+幂等 gate+system 档恢复校准）/启动窗深色资源`

### 任务 6：SbCapsule mode 源特例（getter 编译验证载体，ui/components 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/ui/components/SbCapsule.ets`

Interfaces:
- Produces: SbCapsule 删 `@Param mode: TokenColorMode = 'light';` 声明；增私有 getter
  `private get mode(): TokenColorMode { return this.model.effectiveColorMode(); }`——
  build 内 4 处 `this.mode` 引用零改动（:54/:59/:63/:67——依赖链：UI 属性绑定→getter→
  model.effectiveColorMode()→snapshot/systemDark @Trace 求值期建立依赖）。Index 构造点
  `SbCapsule({ model: this.model })`（Index.ets:514）零改动；PocDiscovery PagePreviewHost
  构造点（:532）同链自动生效（this.model 即 previewModel——任务 13 注入后返回真实档）。
- Consumes: `@Require @Param model: AppViewModel`（SbCapsule.ets:16 既有）、
  `AppViewModel.effectiveColorMode()`（任务 3）。

TDD 步骤（UI 任务——构建闸+渲染清单）:
1. [ ] 实现（删声明+增 getter——**本任务即 ArkTS struct 私有 getter 编译验证载体（F7）**：构建闸通过→任务 7 12 页同形态；编译拒绝→降级 `mode(): TokenColorMode` 方法+本件 4 处 `this.mode`→`this.mode()` 替换，回执呈报降级触发，任务 7 沿用方法形态）。
2. [ ] 构建闸 0 错误+host 存量单测全绿。
3. [ ] emulator 渲染验：自检台 PagePreviewHost 胶囊浅色形态不回归（胶囊深浅双形态并入任务 13/14 走查——Index 侧胶囊需活跃传输（emulator 无协议流）、自检台深色链路需任务 13 previewModel 注入，本任务仅验证 getter 形态编译通过+浅色基线不回归）。
4. [ ] 白名单 add+commit `feat(hmos): 状态栏胶囊 mode 源改模型投影——外观档经 AppViewModel 生效色彩模式驱动（model 注入链单源）`

### 任务 7：12 产品页 getter 改造（pages 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/` 下 12 文件：`HomePage.ets`、`HistoryPage.ets`、`SettingsPage.ets`、`ComposePage.ets`、`BatchPage.ets`、`ReceiveProgressPage.ets`、`DonePage.ets`、`DeviceDetailPage.ets`、`PinSettingsPage.ets`、`TrustManagePage.ets`、`RulesPage.ets`、`WebSharePage.ets`

Interfaces:
- Produces: 每页同构两行改动——删 `@Param mode: TokenColorMode = 'light';` 声明+增
  `private get mode(): TokenColorMode { return this.model.effectiveColorMode(); }`
  （任务 6 已验证 getter 形态；若已降级则用方法形态+页内 `this.mode` 引用全量替换
  为 `this.mode()`）。页 build/@Builder 内既有 `this.mode` 引用零改动（getter 替换原
  @Param 名位）；页内子组件构造点 21 处 `mode: this.mode` 零改动（父页重渲染时经
  @Param 值同步刷新子组件）；已压栈 NavDestination 页面同样实时响应（依赖建立于
  页面组件自身）。
- Consumes: 12 页既有 `@Param model: AppViewModel` 声明（各页 model 默认构造+装配面
  注入既有形态——Index/PocDiscovery 构造点零改动）。

TDD 步骤（UI 任务）:
1. [ ] 实现（12 页同构两行——`import` 中 TokenColorMode 类型保留供 getter 返回类型）。
2. [ ] 构建闸 0 错误+host 存量单测全绿。
3. [ ] emulator 渲染验（抽查 3 页+全量走查留任务 14）：Home/Settings/History system 档系统深浅切换实时刷新（F2 消费面首验；设置页切档两向留任务 11 外观组建成后复验）；页内子组件（DeviceCard/TransferBadge 等）同刷；已压栈 Compose 后切深浅→压栈页实时刷新（@Param 响应链实证——设计稿 §8.2-1）。
4. [ ] 白名单 add+commit `feat(hmos): 12 产品页 mode 源改模型投影——页面色彩模式经 getter 走快照外观+系统深浅（子组件 @Param 传递链零改动）`

### 任务 8：Index 全局层补传与页签收编（pages 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/Index.ets`

Interfaces:
- Produces:
  - 全局层组件构造点补传 `mode: this.model.effectiveColorMode()`（Index @Local model 的 snapshot/systemDark @Trace 依赖经构造表达式求值期建立，build 重渲染时重求值重传）：ToastHost（:479）、overlayLayer 内 ReceiveConfirmSheet（:405）/PeerPinDialog（:416）、RejectBubble（:487）、InAppNoticeCard（:503）；SbCapsule（:514）零传（任务 6 组件内自取）。
  - 页签 tabItem 双态 fontColor（:391/:394）双 hex `'#0A59F7'/'#7D8798'` 收编：`tokenColor('brand', this.model.effectiveColorMode())`（选中态）与 `tokenColor('textSecondary', this.model.effectiveColorMode())`（未选中态）。
- Consumes: `tokenColor`/`Token` 常量 import（Index.ets:27 既有）、各组件 `@Param mode` 声明保留（组件零改动）、`effectiveColorMode()`（任务 3）。

TDD 步骤（UI 任务）:
1. [ ] 实现（5 处补传+2 处收编）。
2. [ ] 构建闸 0 错误+host 存量单测全绿。
3. [ ] emulator 渲染验：深浅切换→页签双态色/Toast（触发一条）/气泡/通知卡/Overlay 确认卡（自检台或真实流触发）/PIN 对话框深浅双形态——全局层无白底残留。
4. [ ] 白名单 add+commit `feat(hmos): 全局层外观补传与页签收编——Toast/气泡/通知卡/确认卡/PIN 对话框色彩模式接入+页签双态色走 token`

### 任务 9：FlowNavShell 薄壳与全屏流底色收敛（ui/components+pages 域）

Files:
- Create: `harmonyos/entry/src/main/ets/ui/components/FlowNavShell.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/Index.ets`（productPageMap 4 处包装收敛）

Interfaces:
- Produces:
  - `FlowNavShell`（@ComponentV2）：`@Require @Param model: AppViewModel`+`@Param fullBleed: boolean = false`+`@BuilderParam` 内容槽（@BuilderParam 转发具体写法留施工席——productPageMap 全局 @Builder 内 `FlowNavShell({ model: productNavContext.model, fullBleed: productNavContext.breakpoint === 'sm' }) { DonePage({...}) }` 尾随闭包即 builderparam，设计稿 §6.6 骨架+§10 留细节项）。build：Stack>Column 内容槽 `.constraintSize({ maxWidth: this.fullBleed ? '100%' : FLOW_MAX_WIDTH })`+外层 `.backgroundColor(this.fullBleed ? Color.Transparent : tokenColor('pageBackground', this.model.effectiveColorMode()))`——全局 @Builder 无状态刷新（设计稿 §5.1-4 官方实证）经薄壳组件 @Param model 承载响应；4 处 Done/Compose/Batch/ReceiveProgress 的 Stack+Column 同构重复收敛为单一组件。Pin/Trust/DeviceDetail/Rules/WebShare 五分支零涉及（直构造形态）。
  - Index productPageMap 4 分支：删 Stack+Column 包装，页面组件包 FlowNavShell 尾随闭包。
- Consumes: `FLOW_MAX_WIDTH`（Token.ets:150 既有）、`tokenColor`、`AppViewModel`、SbCapsule({model}) 同构先例（@Require @Param model 传 ObservedV2 实例）。

TDD 步骤（UI 任务）:
1. [ ] 实现（新件+4 分支收敛——页面组件构造参数零改动，仅外层包装换壳）。
2. [ ] 构建闸 0 错误+host 存量单测全绿。
3. [ ] emulator 渲染验：全屏流四页深浅切换双形态（md/lg 外圈深底+内容列限宽居中；sm 透明全宽零变化——基线回归锚）；三断点往返切换栈保持（阶段 4 断点走查不回退）。
4. [ ] 白名单 add+commit `feat(hmos): 全屏流薄壳组件——四流页限宽包装收敛为 FlowNavShell（双档底色经模型投影，全局 Builder 无状态刷新经组件承载）`

### 任务 10：浮层与阴影硬编码收编（pages+ui/components 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/HomePage.ets`（2 处）
- Modify: `harmonyos/entry/src/main/ets/ui/components/ToastHost.ets`（1 处）
- Modify: `harmonyos/entry/src/main/ets/ui/components/SbCapsule.ets`（1 处）
- Modify: `harmonyos/entry/src/main/ets/ui/components/RejectBubble.ets`（1 处）
- Modify: `harmonyos/entry/src/main/ets/ui/components/InAppNoticeCard.ets`（1 处）

Interfaces:
- Produces（设计稿 §6.9 收编表 6 处，逐位钉值）:
  - HomePage :454 多选条取消钮底 `'#33FFFFFF'`→`tokenColor('overlayButton', this.mode)`；:476 多选条底 `'#CC191A1C'`→`tokenColor('overlayBackground', this.mode)`（页面 getter 已在——任务 7）
  - ToastHost :60 toast 底 `'#CC191A1C'`→`tokenColor('overlayBackground', this.mode)`（组件 @Param mode 保留——构造点任务 8 已补传）
  - SbCapsule :69 / RejectBubble :98 / InAppNoticeCard :99 阴影 `color: '#1A000000'`→`color: tokenColor('shadowColor', this.mode)`（SbCapsule 为 getter 形态、其余组件 @Param）
  - QR（QrCodeCard.ets:34/:36、PocDiscovery.ets:1138/:1140）与 LiveViewTracker brand 常量、Color.White 白字类、widget sys.color 零改动（豁免表——走查核对不回归）
- Consumes: `overlayBackground`/`overlayButton`/`shadowColor`（任务 1）、各面 `this.mode` 源（任务 6-8）。

TDD 步骤（UI 任务）:
1. [ ] 实现（6 处逐位替换）。
2. [ ] 构建闸 0 错误+host 存量单测全绿+`grep -rn "#[0-9A-Fa-f]\{6,8\}" harmonyos/entry/src/main/ets/pages harmonyos/entry/src/main/ets/ui harmonyos/entry/src/main/ets/share | grep -v theme/Token`（仓库根执行）命中仅剩 QR 豁免 4 行（QrCodeCard.ets:34/:36+PocDiscovery.ets:1138/:1140）与 PocDiscovery 浮层 6 行（:426/:434/:442/:452/:461/:469——任务 13 收编）——三目录消费面收编销项（全仓收口口径见任务 14）。
3. [ ] emulator 渲染验：多选条深色形态（深底白字+透钮）、Toast 深色（深灰底白字不反转——设计稿 §10-15 观感对齐系统深色 toast）、气泡/通知卡/胶囊深色+阴影轮廓。
4. [ ] 白名单 add+commit `feat(hmos): 浮层与阴影色收编 token——多选条/Toast 浮层底与组件投影双值对（深色浮层不反转观感）`

### 任务 11：设置页外观三档组与 i18n（pages+resources 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/SettingsPage.ets`
- Modify: `harmonyos/entry/src/main/resources/{base,zh_CN,en_US}/element/string.json`

Interfaces:
- Produces:
  - SettingsPage 新增「外观」独立分组（组语义=功能域）：插位通知组（:560 groupTitle settings_group_notify）与通用组（:587 settings_group_general）之间；radio 三档复用 gateRow 形态（radio-row 即点即切）——行文案 `$r('app.string.appearance_system'/'appearance_light'/'appearance_dark')`；行点击 `vm.setAppearance(this.model, this.dispatch, 档)`+Toast 回显 `$r('app.string.appearance_changed')`（「外观已切换」——radio 选中态已示档名，Toast 回显切换事实，appearance_changed 键与三行键各司其职零冗余；stringOf 取串入队同 gateRow 先例 SettingsPage.ets:311-312 形态）；Radio checked 判定 `vm.settings(this.model).appearance ?? 'system'`（渲染期回读快照——config:settings 事件驱动联动）；选中色 `tokenColor('brand', this.mode)`（radioStyle 同形态）。
  - i18n 三目录各增 5 键（370→375，键名集合一致）：`settings_group_appearance`（外观/Appearance）、`appearance_system`（跟随系统/Follow System）、`appearance_light`（浅色/Light）、`appearance_dark`（深色/Dark）、`appearance_changed`（外观已切换/Appearance changed）——文案语义对齐 macOS AirLaneAppearance displayName（Follow System/Light/Dark）。
- Consumes: `vm.setAppearance`（任务 4）、`vm.settings(model)`（SettingsViewModel.ets:61-64 既有）、gateRow/radio 形态先例、`$r` 键。

TDD 步骤（UI 任务）:
1. [ ] 实现（分组+三行+回显+5 键×3 目录）。
2. [ ] 构建闸 0 错误+host 存量单测全绿+验证命令 D 双脚本过（三目录键名集合一致 375+$r 零悬空）。
3. [ ] emulator 渲染验：三档即点即切（全 App 即时深/浅/system 切换——appearance 链端到端消费面首验）；Toast 回显；radio 选中态随快照回读；杀进程重启档位保持（preferences 持久）；切 system 档后系统深浅变化恢复跟随（onConfigurationUpdate 订阅恢复——emulator 系统深浅切换配合）；插位与组序形态；语言切换 zh↔en 外观组文案即时切换。
4. [ ] 白名单 add+commit `feat(hmos): 设置页外观组——跟随系统/浅色/深色三档即点即切+持久化回读+切换回显（i18n 三目录五键）`

### 任务 12：分享落地页深色（share 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/share/ShareReceiveAbility.ets`
- Modify: `harmonyos/entry/src/main/ets/share/ShareLandingPage.ets`

Interfaces:
- Produces:
  - ShareReceiveAbility：落地页 LocalStorage 注入增第五键——loadContent 前增 `storage.setOrCreate('mode', this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ? 'dark' : 'light')`（本进程 config.colorMode 直读——share 侧无 AppHost 装配面，四键注入先例 :100-104 同构）；import ConfigurationConstant。
  - ShareLandingPage：`@LocalStorageProp('mode') mode: TokenColorMode = 'light'`（类型安全直用——tokenColor 形参即 TokenColorMode，注入值 'dark'/'light' 字面量与联合类型兼容）+`Color.Gray` 2 处（:59/:63）收编 `tokenColor('textSecondary', this.mode)`（import tokenColor/TokenColorMode）；**已知边界如实**：落地页经本进程 config.colorMode 渲染，主 App 手动档的 setColorMode 同进程传导行为官方未承诺——实测前不假设跟随手动档、不假设按系统深浅（真机挂起 8 定论；实测传导失效再评估 share 侧直读 preferences 增强，设计稿 §11-B 备档不预做）。
- Consumes: LocalStorage 四键注入既有形态（:100-105）、`tokenColor`、`context.config.colorMode`。

TDD 步骤（UI 任务）:
1. [ ] 实现（注入第五键+2 处收编）。
2. [ ] 构建闸 0 错误+host 存量单测全绿。
3. [ ] emulator 渲染验：系统深色下拉起系统分享面板→AirLane 落地页深色（标题/类型/摘要/注记文字次级色深色形态）；系统浅色→除落地页注记色统一微调（Color.Gray→textSecondary 统一次级文字色系：Color.Gray #808080 非 Token 色收编为 textSecondary；白底对比度 3.95→3.63:1 微降仍达 AA 大字线，设计稿 §5.3 量化表；设计稿 §6.9 有意微调豁免）外浅色零变化；`grep -rn "Color.Gray" harmonyos/entry/src/main/ets`（仓库根执行）清零。
4. [ ] 白名单 add+commit `feat(hmos): 分享落地页深色——本进程色彩模式注入与注记文字次级色 token 化（档位传导挂真机实测）`

### 任务 13：PocDiscovery 自检台深色链路（pages 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`

Interfaces:
- Produces:
  - `@State previewMode: TokenColorMode = 'light'`（V1 @State——@Entry 是 V1 组件，@Local 为 V2 装饰器仅 @ComponentV2 可用，设计稿 §6.10-b 钉面）；import TokenColorMode/tokenColor 补齐。
  - `aboutToAppear`（:687）增单点注入：`const host: AppHost | null = AppHost.current(); const mode: TokenColorMode = host !== null ? host.model.effectiveColorMode() : 'light'; this.previewModel.systemDark = mode === 'dark'; this.previewMode = mode;`（import AppHost 已在 :61；AppHost 空引用兜底 light——开发验证面独立运行形态）。一处字段注入使嵌套 12 页 getter（PagePreviewHost build :473-513 直构 8 页+previewPageMap :283-356 二级栈 7 页，8∪7=12）与 PagePreviewHost 内 SbCapsule（:532，this.model 即 previewModel）全链走通 effectiveColorMode 的 systemDark 通路（previewEngine 快照无 appearance 字段恒走 system 档——正确）。
  - 8 处 overlay 构造点补传：页级 7 处（ReceiveConfirmSheet :2849/PeerPinDialog :2862/ConfirmDialog :2875/RenameSheet :2888/DevicePickerSheet :2903/RejectBubble :2918/ToastHost :2930）补传 `mode: this.previewMode`（@State 赋值触发 build 重渲染、overlay @Param 更新机制不变）；PagePreviewHost 内 ToastHost（:524）补传 `mode: this.model.effectiveColorMode()`（V2 构造表达式求值期取值）。previewPageMap 产品屏构造点（:283-356）零改动（页面 getter 形态经注入通路自动生效）。
  - hex 收编 6 处（QR 2 处保留）：软底 `'#33FFFFFF'` 5 处（:426/:434/:442/:452/:461）→`tokenColor('overlayButton', this.previewMode)`；toast 底 `'#CC191A1C'`（:469）→`tokenColor('overlayBackground', this.previewMode)`；QR 画布 :1138/:1140 白底黑码保留（扫码器可靠性基线）。
  - **验收口径**：V1 组件无法观察 V2 状态，深浅切换后**重进自检台页刷新**为验收口径（非实时跟随——设计稿 §6.10 定案，开发验证面如实形态）。
- Consumes: `AppHost.current()`（AppHost.ets:292 既有）、`previewModel: AppViewModel`（:635 既有）、`PagePreviewHost`（:365 @ComponentV2 @Require @Param model）、`AppViewModel.systemDark`（任务 3）。

TDD 步骤（UI 任务）:
1. [ ] 实现（@State+注入+8 处补传+6 处收编）。
2. [ ] 构建闸 0 错误+host 存量单测全绿。
3. [ ] emulator 渲染验：系统深色→重进自检台（router 返回再入）→12 产品屏预览全量深色（Home/History/Settings/Compose/Batch/ReceiveProgress/Done/DeviceDetail/Pin/Trust/Rules/WebShare 逐屏走查——F6 注入通路 12 页全覆盖）+SbCapsule/7 类 overlay/ToastHost 深色形态；系统浅色→重进全浅（保锚）；QR 白底黑码两态不回归；自检台既有功能（发现/传输/webshare 各节）零回退。
4. [ ] 白名单 add+commit `feat(hmos): 自检台深色链路——页进入外观档单点注入（12 屏预览+SbCapsule 全链）与 overlay 补传/软底收编（重进页刷新口径）`

### 任务 14：端到端走查收口与全批销项（走查收口）

Files:
- Modify: 按走查发现的装配缺口（Files 明列——零计划外文件）

Interfaces:
- Produces: 全批装配闭合与验收销项（无新接口——深浅切换全屏走查+回归+grep 销项）。
- Consumes: 任务 1-13 全部产物。

TDD 步骤:
1. [ ] host 单测全绿零回退（存量 366 项基线逐文件词边界 `grep -rEc "\bit\("` 计数回执核对+本批新增全数）+构建闸 0 错误。
2. [ ] emulator 端到端走查（收口清单，设计稿 §8.2）：逐屏深浅切换（系统深浅切换 system 档实时跟随+设置三档切换即时生效）×12 产品页+Index 全局层（页签/Toast/气泡/通知卡/胶囊/Overlay 确认卡/PIN 对话框）+已压栈二级页（Compose 压栈后切深浅实时刷新——@Param 响应链实证）；深色渲染正确性逐屏（pageBackground 深底/卡片深底/文字三阶对比/功能色/brand 按钮/浮层底/阴影——无白底残留、无不可读对比）；一多三断点（sm/md/lg）×深浅两态（FlowNavShell 限宽底色/sm 透明）；QR 深浅两态白底黑码（豁免不回归）；浅色基线回归（浅色系统全屏走查观感与阶段 4 一致——保锚零回退；落地页注记色 Color.Gray→textSecondary 统一微调为设计稿 §6.9 有意浅色微调豁免，不触发保锚红线，回归口径=除注记色统一微调外零变化）；自检台重进刷新深浅双态；分享落地页深浅双态。
3. [ ] grep 销项核验（内嵌命令均仓库根执行）：过程词族（批次/原为/改为/曾/临时/占位待补）全仓 ets/资源/commit 清零；Token 外 hex 消费面清零（全仓命中仅余 7 行=QR 豁免 4（QrCodeCard.ets:34/:36+PocDiscovery.ets:1138/:1140）+LiveViewTracker 豁免 1（:29 实况窗 brand 常量）+非消费面 2（LiveViewTracker.ets:10 注释内文档示例+WebShareLogic.ets:407 分享 HTML 内嵌 CSS，非 App UI 消费面）——与设计稿 §6.9/§13.6 全仓 21 行命中口径对齐：21=消费面 19（本批收编 14+豁免 5）+非消费面 2 排除，收编后余 7）；`Color.Gray` 清零；`grep -rn "setColorMode\|onConfigurationUpdate\|config.colorMode" harmonyos/entry/src/main/ets` 命中仅 EntryAbility/AppHost/ShareReceiveAbility 三装配面（runtime 零设备 API 直依销项）；`git diff main --stat` 文件清单对照 File Structure（计划外零改动）；双端零碰（`git diff main --stat -- macos windows` 空）。
4. [ ] i18n 验证命令 D 双脚本过（375×3+零悬空）。
5. [ ] 白名单 add+commit `feat(hmos): 深色模式端到端收口——全屏深浅双形态走查（system 实时跟随/三档即时/压栈页响应/三断点）与全批销项（Token 单源/装配面单点/保锚回归）`

## 真机挂起项专节（本批运行时验收的显式边界）

**host 单测+构建闸+emulator 渲染清单为当前可验验收面；以下验收明确挂起真机
（HarmonyOS 7 设备到位后回执；挂起≠完成）：**

1. **深色渲染真机校准**：OLED 真机观感（对比度/亮度阶/浮层/阴影）——设计稿 §5.3
   量化自洽（WCAG 双档 AAA/AA）已过，真机观感终验。
2. **brand dark 值定案**：#317AF7 基线真机校准（判据=深色下主按钮白字可读性+深底
   brand 文字/图标清晰度；校准区间 #2E6BE8…#4D8DFF 单 token 单值不拆双）。
3. **shadowColor dark 与 SCRIM_COLOR 双档观感**：shadow 候选加深 #33000000；黑遮罩
   深浅两通用确认。
4. **启动窗深色真机形态**：系统深色下启动窗 #191A1C 呈现（与首帧页面底衔接）。
5. **系统组件自动深色化清单核验**：dark 目录出现后系统弹层/半模态 Sheet 默认底/
   SymbolGlyph 未显式着色者的隐式系统行为真机核（App 内 sys.color 零直依已实证）。
6. **onConfigurationUpdate 真机行为**：system 档系统深浅切换实时通知；light/dark 档
   期间无通知（系统阻断语义）；切回 system 档订阅恢复+setColorMode(NOT_SET) 后
   config.colorMode 重读校准正确性。
7. **深浅切换性能**：默认全量重绘路径真机流畅度——不足再评估
   configColorModeChangePerformanceInArkUI metadata（Non-goal 承袭，前提=纯状态绑定
   已满足）。
8. **同进程落地页档位传导**：主 App 手动切 light/dark 档后拉起分享落地页，实测
   config.colorMode 实际档位（浅色系统+手动 dark / 深色系统+手动 light 两向）——
   传导生效则落地页跟随手动档、失效则按系统深浅；结论回写设计稿 §6.10/§11-B
   （失效时评估 share 侧直读 preferences appearance 增强——不预做）。

## 验证命令（每任务通用闸——执行席 DevEco 环境跑，承袭阶段 4）

- **A host 单测**（逻辑任务当前可验验收面）：
  ```bash
  cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' test --mode module -p product=default
  ```
  （`entry/src/test/` LocalUnit 形态；DEVECO_SDK_HOME 显式注入；存量基线 366 项/
  46 文件全绿零回退+逐文件词边界 `grep -rEc "\bit\("` 计数回执核对（精确口径=
  hvigorw Tests run 数）+本批新增全数通过）
- **B 构建闸**：
  ```bash
  cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' assembleHap --mode module -p product=default
  ```
  （SignHap 无签名配置跳过属预期——模拟器装机免签名）
- **C emulator 装机+渲染验**（设备壳与 UI 任务验收面）：构建闸产物 HAP 经 DevEco
  Device Manager 模拟器装机→各任务渲染清单逐项回执（截图+文字确认）；走查结论
  不含协议面判断（模拟器 netstack 平台缺陷承袭——Constraint 11）。
- **D i18n 键名集合一致性+键引用扫描**（任务 11 尾步与任务 14 收口；仓库根执行）：
  ```bash
  node -e 'const fs=require("fs");const keys=p=>new Set(JSON.parse(fs.readFileSync(p,"utf8")).string.map(s=>s.name));const b=keys("harmonyos/entry/src/main/resources/base/element/string.json"),z=keys("harmonyos/entry/src/main/resources/zh_CN/element/string.json"),e=keys("harmonyos/entry/src/main/resources/en_US/element/string.json");const same=(x,y)=>x.size===y.size&&[...x].every(k=>y.has(k));console.log(same(b,z)&&same(b,e)?"三目录键名集合一致 "+b.size:"键名集合不一致");process.exit(same(b,z)&&same(b,e)?0:1)'
  node -e 'const fs=require("fs"),path=require("path");const keys=new Set(JSON.parse(fs.readFileSync("harmonyos/entry/src/main/resources/base/element/string.json","utf8")).string.map(s=>s.name));const bad=[];const walk=d=>{for(const f of fs.readdirSync(d)){const p=path.join(d,f);if(fs.statSync(p).isDirectory()){walk(p);}else if(p.endsWith(".ets")){const t=fs.readFileSync(p,"utf8");for(const m of t.matchAll(/\$r\((.)app\.string\.([A-Za-z0-9_]+)\1\)/g)){if(!keys.has(m[2])){bad.push(p+":"+m[2]);}}}}};walk("harmonyos/entry/src/main/ets");console.log(bad.length===0?"页面 $r 键引用全部存在":"悬空引用 "+bad.join(", "));process.exit(bad.length===0?0:1)'
  ```

## 决策点

### BOSS 已裁定（设计稿 §10-1/2/3，不再开放）

| # | 议题 | 裁定 | 落点 |
|---|---|---|---|
| 1 | 范围 | 仅鸿蒙端；双端零碰 | 全批 Global Constraint 9 |
| 2 | 形态 | 跟随系统+手动覆盖三档（设置 system/浅色/深色；对齐 mac/win 三档） | 任务 4/11 |
| 3 | 构建路径 | 甲案：Token.ets 双值形+响应式 mode 源（MVI 同构）；乙（sys.color）丙（资源化）已否决 | 全批架构 |

### 协调席 how 调用（设计稿 §10-4…11，已采纳为设计裁定）

| # | 调用 | 本计划落点 |
|---|---|---|
| 4 | 色值来源 | Token 预留 dark 值+量化复核；brand dark #317AF7 保留+真机校准（挂起 2） | 任务 1；真机挂起专节 |
| 5 | mode 源架构 | SettingsStore appearance 可选字段+AppViewModel 响应式（@Trace systemDark+effectiveColorMode 方法） | 任务 3/4 |
| 6 | 系统监听 | EntryAbility onConfigurationUpdate→AppHost+启动读 context.config.colorMode | 任务 5 |
| 7 | mode 注入 | 页面 getter+组件 @Param 双形态 | 任务 6/7/8 |
| 8 | 启动窗 | dark/element/color.json 补值+系统级约束如实 note | 任务 5；真机挂起 4 |
| 9 | 设置项 | 外观组三档+持久化+i18n 三目录 | 任务 11 |
| 10 | 适配范围 | 全 UI 屏；16 处硬编码收编+豁免四类保留；widget 不动 | 任务 7-13 |
| 11 | 发布组织 | 阶段 4 合流后独立外观功能 | 本计划即独立批 |

### 设计稿实证定案（§10-12/13/14/15，承袭不重开）

setColorMode 唯一系统强制点（双轨同源）/productPageMap 经 FlowNavShell 薄壳承载/
PocDiscovery 与 ShareLandingPage 非实时形态/toast 浮层深色不反转——分别落任务 5/9/
12+13/10。

### 计划层定档（P1-P3，spec 未细化处由本计划定档，回执呈报 BOSS 知悉）

| # | 议题 | 定档 | 理由 |
|---|---|---|---|
| P1 | applyAppearance 纯逻辑面拆分 | 三档→枚举映射与幂等 gate 判定拆为 `appearanceColorModeOf`/`shouldApplyAppearance` 两纯函数落 ui/AppModels（AppHost 唯一消费方）——AppHost 设备壳保持薄，gate 行为 host 可测（null 首调/同值 false/异值 true 钉死） | 设计稿 §6.4 applyAppearance 为内联形态；幂等 gate 是最易咬人面（F5——非档位快照高频刷新），纯函数化后 host 断言钉死而 AppHost 不入 host 测面；命名入宪（任务 1） |
| P2 | host LocalUnit 加载未实证面 | Token.ets（顶层 BlurStyle 常量）与 AppModels 新增 ConfigurationConstant import 两处做首日加载小样；失败降级路径=对应断言组移除挂构建闸+渲染走查，回执呈报（非静默降级） | 两处均为 ArkUI/AbilityKit 全局枚举在 LocalUnit 的加载可行性未实证（本机无 DevEco 无法预验）；显式降级路径优于盲写测试后卡壳 |
| P3 | 外观切换 Toast 文案 | 用 `appearance_changed` 键（「外观已切换」）而非回显档名——radio 选中态已示档名，Toast 回显切换事实零冗余；三行键+changed 键各司其职 | 设计稿 §6.8 正文「Toast 回显档名」与键表 appearance_changed 并存两可；三档名键已承担档名呈现，changed 键语义唯一无歧义 |

### 留施工席的实现细节（不改变设计语义）

- AppHost 构造后注入 systemDark 的具体形态（设计稿 §6.4 推荐 onWindowStageCreate
  构造后方法调用——本计划任务 5 已按推荐落，写法细节留）。
- PocDiscovery 页级 overlay 补传 previewMode 用 V1 @State 而非 @Local（§6.10-b）。
- FlowNavShell 内容槽 @BuilderParam 转发具体写法（尾随闭包形态，§6.6/§10）。
- 外观组插位微调（通知组与通用组之间为基准位，组序约束时可调相邻位次）。
- getter 降级预案触发后的全量替换范围（任务 6 载体验证+任务 7 跟进）。

## 全批验收（完成判据）

- **设计稿 §8.1 host 可测面 5 项全钉**：resolveEffectiveColorMode 六格矩阵；parseSettings
  appearance 白名单五形态+存量 JSON 零破裂；defaultSettings 含 appearance:'system'；
  setAppearance 全量基底持久+跨域保留；Token 18+3 双值钉值（P2 降级形态如实回执）。
- host 单测全绿：存量 366 项基线零回退（逐文件词边界计数回执核对）+本批新增
  （Token/Appearance/StoreMapping/EngineRuntime 断言组）全数通过。
- 构建闸 0 错误；emulator 渲染清单全项回执（任务 5-14 各清单汇总——深浅双形态
  逐屏/三断点/全局层/自检台/落地页；模拟器不可达面如实标注，协议结论零声明）。
- i18n 三目录键名集合一致（375×3）+`$r` 键引用零悬空（命令 D 双脚本）。
- 销项清单过：Token 外 hex 消费面清零（豁免 5 行=QR 4+实况窗 brand 常量 1，
  全仓余 7 行口径见任务 14 步骤 3）+Color.Gray 清零+colorMode 设备 API 三
  装配面单点（EntryAbility/AppHost/ShareReceiveAbility）+过程词零残留+双端
  零碰+`git diff main --stat` 对照 File Structure 计划外零改动。
- 白名单纪律：commit 逐任务白名单 add 零 `-A`；NAMING.md 19 条新命名随任务 1 入宪。
- 真机挂起 8 项未执行且如实标注（挂起≠完成）；真机批回执后销项。

## 红线（实施中任何时点违反即停下上报）

- 双端零碰：`macos/`、`windows/` 任何文件改动即停下上报。
- 保锚零回退：任何浅色基线观感变化（浅色系统用户走查发现差异）即停下上报——
  appearance 缺省 system+systemDark 缺省 false 是硬锚；唯一豁免=分享落地页
  注记色 Color.Gray→textSecondary 统一微调（统一次级文字色系：Color.Gray
  #808080 非 Token 色收编为 textSecondary；白底对比度 3.95→3.63:1 微降仍达
  AA 大字线，设计稿 §5.3 量化表；设计稿 §6.9 有意微调裁定，不触发本红线
  ——落地页浅色回归口径=除注记色统一微调外零变化），其余任何浅色差异均停
  摆上报。
- Token 单源：任何绕开 Token.ets 的按档写死色分支、任何第二色值源即停下上报。
- Constraint 16：SettingsSnapshot 存量字面量构造因本批破裂（构建闸红）、或消费侧
  兜底链断档即停下上报。
- 安全面降级显式呈报：本批触及 PIN/E2/门卫/剪贴板/截图/Web 通道任何既有钉面
  （阶段 4 C1-C4/修笔 2/3/I3-I5/Constraint 15）即停下上报；模拟器跑不通的 netstack
  行为按「平台缺陷挂真机」处置，不为绕缺陷改语义。
- 过程词零残留（代码/注释/commit/文案）；新命名先入 NAMING 宪章（任务 1）。
- 零新增三方依赖（需引新库停下上报协调席）。
- 降级路径显式：getter 编译降级（F7）与 host 加载小样降级（P2）触发均回执呈报，
  不静默。
