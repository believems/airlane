# Intel 可用性四合一设计稿（模糊特效开关 + 静默启动 + 根因修复 + 端口可见化）

状态：待 BOSS 确认 → 待设计评审闭环（requesting-code-review / receiving-code-review）
域：macos（Windows 侧无对应面，不涉及）
日期：2026-12-14

---

## 1 背景与证据

### 1.1 问题

老M（Intel macOS 13，核显）联调回执（IL2IJO）：设置窗 TAB 切换页签时
4.69 秒至分钟级无响应；同一构建在 ARM Mac 上流畅。卡顿仅出现在设置窗
渲染链路，传输与发现功能不受影响。

### 1.2 证据锚点（全部实读代码核实，行号为当前 main 现状）

| # | 证据 | 锚点 |
|---|---|---|
| E1 | 设置窗入场动画终值 blur 半径下限 0.001（非 0），动画结束 gaussianBlur CAFilter 仍挂 layer | `macos/Sources/AirLane/UI/AirLaneSettingsView.swift:1840-1847`（页入场 `max(0.001, 6*(1-focus))`）、`:2012-2018`（传输行入场同构） |
| E2 | 入场 settle 后的中和机制只把 inputRadius 置 0.0，滤镜对象仍留在 `layer.filters` 数组参与合成 | `macos/Sources/AirLane/UI/AirLaneSettingsWindowController.swift:599-629`（`:612` `setValue(0.0, forKey: "inputRadius")`） |
| E3 | Intel 机统一日志实测：单次 TAB 切换单程 settled 滤镜中和计数 15→87，日志 39 笔；瞬时入场 gaussianBlur 约 79 个（75 处 `settingsPageEntrance` 调用 + 11 卡槽标题/配件 2 处/卡 + 页首标题 2 处） | `AirLaneSettingsView.swift` 全文 `settingsPageEntrance` 命中 75 行（含 1 行函数定义）；`SettingsAnimatedCard`（`:2185-2246`）每卡挂 title/accessory 两个入场宿主（`:2222-2230`）；页首标题/副标题（`:391-395`） |
| E4 | `shouldRasterize` 挂 hostingView 根 layer：开窗置 false，settle 后置 true；TAB 切页路径无任何复位——新页入场动画全程在 rasterize=true 下重建整树（每帧全窗重栅格化 × 数十 blur） | `AirLaneSettingsWindowController.swift:631-635`（`setSettledRasterizationEnabled`）、`:353`（唯一置 false 点，`showSettingsWindow`）、`:435`（settle 后置 true）；切页触发点 `AirLaneSettingsView.swift:1500-1510`（`selectCategory`） |
| E5 | 窗级背景模糊走私有 API `CGSSetWindowBackgroundBlurRadius`，半径 50，非 macOS 26 系统常开（Intel 13 生效）——全窗级 blur 采样叠加内容层 blur | `AirLaneSettingsWindowController.swift:283`（`backgroundBlurRadius: Int32 = 50`）、`:403-417`（`configureWindowBackgroundBlurIfNeeded`，一次性配置）、`:539-580`（SkyLight dlopen 私有符号） |
| E6 | TAB 切页以 `selectedCategory.rawValue` 参与 trigger 串，`selectCategory` 内 `withAnimation` 改 `@AppStorage` 值 → 全部入场宿主 `.id(trigger)` 身份变化 → 整树重建重入场 | `AirLaneSettingsView.swift:203-204`（`@AppStorage("airlane.console.selectedCategory.v2")`）、`:398`、`:427-446`（section trigger 构造）、`:1711-1714`（`.id("settings-page-entrance|...")`） |
| E7 | Dock AX 监控回调：observer runloop source 挂主线程 commonModes，回调在主线程做同步 `AXUIElementCopyAttributeValue` XPC 往返 | `macos/Sources/AirLane/UI/DockAccessibilityDragMonitor.swift:62-69`（`CFRunLoopAddSource(CFRunLoopGetMain(), ..., .commonModes)`）、`:209-220`（`copyAttribute` 同步调用） |
| E8 | 通知 category 注册在主线程同步 XPC（启动秒内 Security 告警最强嫌疑）；SMAppService 历史阻塞源已后台化；URLSession `delegateQueue=nil` 两处与 `SecPKCS12Import` 均在非主线程/actor，排除主嫌疑 | `macos/Sources/AirLane/Service/NotificationService.swift:81-95`（`activate()` → `refreshCategories()` → `setNotificationCategories`）、`main.swift:180-204`（后台化注释）、`Service/FileSender.swift:788`、`Service/UDPDiscoveryService.swift:87`、`Service/HTTPTransferServer.swift:1836`（`SecPKCS12Import`） |
| E9 | TLS 指纹校验（含 `SecTrustCopyCertificateChain`）位于 SessionDelegate，运行于 URLSession 并发队列，非主线程 | `macos/Sources/AirLane/Service/SessionDelegate.swift:107` |
| E10 | 传输服务器监听失败仅落日志与诊断行一行小字，无重试无备选；`NO FALLBACK` 注释防的是 HTTPS→HTTP 协议降级错配（protocol 字段已对外宣告），不针对端口 | `main.swift:3992`（`startTransferServer`）、`:4137-4151`（catch + NO FALLBACK 注释）、`HTTPTransferServer.swift:555-560`（同步 catch 只捕构造异常）、`:544-549`（EADDRINUSE 走 `.failed` 异步态） |
| E11 | UDP 发现已有自动重启：`onTransportFailure` → `restartDiscoveryService`，重入闸 + 2 秒 cooldown | `main.swift:4349-4365`（`:4358` cooldown 判定） |
| E12 | 端口失败 banner 呈现范式已存在（WebShare 监听失败三呈现位）：控制台活动 + 菜单地址行 + 设置页警告行 | `main.swift:4887-4906`（`onStartFailed` → `webShareListenError` + `recordConsoleActivity` + `updateMenu`）、`UI/WebShareAddressMenuItemView.swift:15-62`、`UI/AirLaneSettingsView.swift:1205-1217`（`SettingsWebShareNoticeRow`） |
| E13 | 冷启动不弹任何窗：`applicationDidFinishLaunching` 无设置窗创建/显示调用；DropZone `parkHidden` 隐藏停靠；`LSUIElement=true` | `main.swift:3156-3234`（`:3164` statusItem、`:3197` parkHidden）、`macos/Info.plist:15-16`；设置窗仅两显示入口：菜单 `openSettingsWindow`（`main.swift:5892`）与 `applicationShouldHandleReopen`（`:5898`） |
| E14 | 外观偏好存储族先例：`airlane.ui.appearance.v1`，无值回落默认、非法值读写双回落 | `macos/Sources/AirLane/UI/AirLaneAppearance.swift:38-57` |

### 1.3 实况与任务输入的差异（如实注记，不改设计方向）

1. 「静默启动开关关闭 = 现状行为（启动弹主窗）」与代码实况不符：现状冷启动
   本就静默（E13）。开关的「关闭」态是**新增**的启动显窗行为，而非现状回归；
   「开启」态=把现状静默行为显式定档。本稿按 BOSS 拍板的目标语义设计，
   差异如实入档。
2. 「settled 滤镜 radius 置 0.001」的完整事实分两层：入场动画端终值下限
   0.001（E1，`AirLaneSettingsView.swift:1844/:2016`），中和端置 0.0
   （E2）。两层叠加的净效果=滤镜对象永久挂树参与合成，Intel 核显逐帧
   churn。修复按「移除滤镜对象」定档（3.4-2）。

---

## 2 需求清单（四件，BOSS 裁决原文入档）

| # | 需求 | BOSS 裁决（2026-12-14） |
|---|---|---|
| 1 | 界面模糊特效开关 | 「设置页新增开关；智能默认+用户覆盖形态——无用户值时按 CPU 架构取默认（arm64 → 开；x86_64 → 关，Rosetta 跑 x86_64 判关为正确行为无需特判）；用户手动切换后用户值优先持久化（key 形态 airlane.ui.effects.v1，与 airlane.ui.appearance.v1 同族）；设置页显示当前生效态＋『恢复智能默认』次级入口（清值回落架构默认）」 |
| 2 | 静默启动开关 | 「启动仅常驻菜单栏（NSStatusItem），主窗口不弹出、不激活应用（LSUIElement=true 下纯菜单栏形态）；用户点菜单『打开设置』才显窗；设置页『静默启动』开关默认开启；用户值优先持久化（airlane.ui.silent-launch.v1）；关闭=启动弹主窗」 |
| 3 | 接收端口失败可见化 | 「NWListener 启动失败（EADDRINUSE 等）从『状态页一行小字』升级为 UI 可见错误（通知/banner 形态选一并给理由）＋自动备选端口」——协议约束按实况判定可行性（3.3） |
| 4 | TAB 卡顿根因修复 | 修复面按证据定档：栅格化复位缺失、settled 滤镜摘除、特效开关（件 #1）、Dock AX 回调迁移、通知 category 注册后台化、端口可见化（件 #3）六件（3.4） |

---

## 3 逐件设计

### 3.1 界面模糊特效开关（件 #1）

#### 行为规格

**生效值解析（三态，纯函数）**

```
用户值存在（UserDefaults.object(forKey:) 非 nil 且为 Bool）
    → 生效值 = 用户值（true/false）
用户值不存在
    → 生效值 = 智能默认 = 编译期常量 smartDefaultEnabled：
      #if arch(arm64)
        true    // arm64 slice（含 arm64e 家族）
      #else
        false   // x86_64 slice
      #endif
```

- 存储读必须用 `object(forKey:)` 判存在性：`bool(forKey:)` 无值返回
  false，无法区分「用户未设置」与「用户关」。
- 智能默认为编译期常量（`#if arch(arm64)`）：universal 双 slice 各自
  编译各自定档——arm64 slice 判开、x86_64 slice 判关。Rosetta 转译
  进程执行的是 x86_64 slice 代码，判关自动成立，与「Rosetta 跑
  x86_64 判关为正确行为」裁决完全一致，无运行时特判；arm64e 属
  arm64 家族同判开，边界自动正确；零运行时开销、无 SDK API 依赖
  （运行时架构查询 API 不存在于当前 SDK，编译期判定为唯一可靠形态）。
- `reduceMotion`（系统辅助功能）优先级高于开关：系统层减弱动态效果
  开启时，入场动画维持现有禁用分支（`AirLaneSettingsView.swift:1831`
  先例），开关不影响。

**设置页 UI（与语言/外观行同区：`transfersMode` 通用卡，
`AirLaneSettingsView.swift:925-949` 先例同构）**

- 「界面模糊特效」开关行：
  - 当前生效态文案三形：「开（智能默认 · Apple Silicon）」「关（智能
    默认 · Intel）」「开/关（用户设置）」——生效来源与架构来源一并
    可见。
  - 用户点开关 → 写用户值 → 即时生效。
  - 「恢复智能默认」次级入口：仅用户值存在时显示；点击移除存储键 →
    生效值回落架构默认 → 开关行回到智能默认态文案。
- 切换即时生效的实现依赖：
  - SwiftUI 面的装饰 blur 条件分支随视图重渲自然摘除（@ViewBuilder
    分支不挂 `.blur` 修饰符）；
  - 已挂树的 settled 入场滤镜由升级后的中和机制摘除（3.4-2，目标
    语义：开关关闭时滤镜零挂树）；
  - 窗级背景 blur 显式复位（下述作用面 d）。

**作用面（四处）**

a. **常驻装饰 blur 四处条件化**：`AirLaneSettingsView.swift:1602`
   （侧栏分隔线主层 blur 5）、`:1619`（分隔线细缝 blur 1.0）、
   `:2473`（图标底光 blur 2.5）、`:2479`（图标光晕 blur 1.2）。
   实现形态：`@ViewBuilder` 条件分支，开关关闭时整个 `.blur` 修饰符
   不上树。不采用 `blur(radius: 0)` 等效写法——radius 0 是否仍挂
   CAFilter 属运行时未确认项，不押注（开放问题 O1）。

b. **入场宿主 blur 两处条件化**：`SettingsPageEntranceHost`
   （`:1840`）与传输行入场宿主（`:2012`）。实现形态：两处判式各自
   扩展，语义统一为「`reduceMotion` 开**或**特效关 → 静态直渲」：
   - blur 半径与进度直通判式（`:1831-1832`、`:2012` 一带）：条件从
     `reduceMotion` 扩为 `reduceMotion || !effectsEnabled`（命中即
     blur 0、进度直通 1，与现有 reduceMotion 分支同构）；
   - task 体早退判式（`:1850` guard）：从 `guard !reduceMotion else
     { return }` 扩为 `guard !reduceMotion && effectsEnabled else
     { return }`——`reduceMotion` 开或特效关即早退，不启动入场动画
     任务、不投递 settle 通知（特效关时若仍发 settle 通知会触发一次
     无意义的 neutralize 扫描，早退判式从源头避免）。

   **effectsEnabled 状态传递（宿主取值面）**：现状宿主仅经
   `@Environment(\.accessibilityReduceMotion)` 取系统值
   （`AirLaneSettingsView.swift:1812`），effectsEnabled 传递两案：
   - 方案一（定档）：`@Environment` 自定义 key——私有
     `AirLaneEffectsEnabledKey: EnvironmentKey`（默认 true）+
     `EnvironmentValues` 扩展，`AirLaneSettingsView` 根部
     `.environment(\.airLaneEffectsEnabled, ...)` 单点注入门面
     `effectiveValue`。与 reduceMotion 取值形态同构，75 处调用点零
     签名变更；根注入点单一，切换时 environment 值变化驱动全树重估，
     与装饰 blur 的 @ViewBuilder 分支同步生效。
   - 方案二（弃）：显式参数沿视图链传递——75 处调用点签名全扩、
     store→子视图逐层穿参，改动面大且 LazyVStack 行级宿主断裂点多。
   key 命名 `airLaneEffectsEnabled` 入宪（6 表）。

c. **中和机制升级（目标语义）**：开关关闭时 settled 入场滤镜零挂树。
   现状中和（`AirLaneSettingsWindowController.swift:599-629`）置
   inputRadius 0.0 但保留滤镜对象；升级为从 `layer.filters` 数组
   **剔除** settled gaussianBlur（识别判据保留现有半径范围
   `(0, 0.01]`，选择性剔除、不碰非入场滤镜）。开关关闭路径的额外
   兜底：切换动作触发一次全量中和扫描（不等待 settle 通知）。

d. **窗级背景 blur 纳入开关**：`CGSSetWindowBackgroundBlurRadius`
   半径 50（`AirLaneSettingsWindowController.swift:283`）在开关关闭
   时不调用 `AirLaneWindowBackgroundBlur.apply`；已配置的窗口在切换
   时复位（半径 0 + `NSVisualEffectView.blendingMode` 回
   `.behindWindow`，即 `AirLaneSettingsGlassContainer` 非 26 分支的
   原生形态）。窗级 blur 的全窗采样代价大于任何单个 SwiftUI blur，
   Intel 13 上必须随开关同关。

**数据形态**

- 键：`airlane.ui.effects.v1`（与 `airlane.ui.appearance.v1` 同族
  命名，E14 先例）。
- 存储：`UserDefaults.standard`，值域 Bool，无值=智能默认。
- 门面（照 `AirLaneAppearance` 同构）：`AirLaneVisualEffectsPreference`
  ——`smartDefaultEnabled`（编译期常量，`#if arch(arm64)` 定档）、
  `effectiveValue`（用户值存在取用户值、否则取编译期常量的运行时
  覆盖解析）、`hasUserValue`、`setUserValue(_:)`、
  `resetToSmartDefault()`。
- 设置窗快照传递：`AirLaneSettingsSnapshot` 新增
  `effectsEnabled`/`effectsSource`（智能默认/用户值）两字段（现有
  开关行快照字段同构先例：`launchAtLoginEnabled` 等，
  `AirLaneSettingsWindowController.swift:140-194`）；Actions 新增
  `setEffectsEnabled`/`resetEffectsToSmartDefault` 回写。

**落点锚点**

| 改动 | 文件:锚点 |
|---|---|
| 门面新文件 | `macos/Sources/AirLane/UI/AirLaneVisualEffectsPreference.swift`（新建，与 `AirLaneAppearance.swift` 同目录同构） |
| 装饰 blur 条件化 | `AirLaneSettingsView.swift:1602/1619/2473/2479` |
| 入场宿主判式扩展 | `AirLaneSettingsView.swift:1831/1840-1847/1850`（页入场）、`:2005-2019`（传输行） |
| effectsEnabled 注入 | `AirLaneSettingsView.swift` 根部 `.environment(\.airLaneEffectsEnabled, ...)` + EnvironmentKey 定义 |
| 中和机制升级 | `AirLaneSettingsWindowController.swift:599-629` |
| 窗级 blur 开关化 | `AirLaneSettingsWindowController.swift:283/403-417` |
| 设置行 UI + 快照/Actions | `AirLaneSettingsView.swift`（通用卡区域）、`AirLaneSettingsWindowController.swift:140-251`、`main.swift:971-1145`（Actions 装配） |

**测试面**

- 生效值解析矩阵（SelfTests 以参数注入智能默认值测纯函数覆盖逻辑）：
  用户值 true/false 覆盖注入默认、无值取注入默认、清值回落注入默认；
  当前构建 slice 的编译期默认值断言（ARM 构建机断言开；x86_64 构建面
  由老M 机编译闸覆盖关）。
- AirLaneAppearanceMatrixTests 同族矩阵扩展（键族一致性：
  `airlane.ui.*.v1` 前缀断言）。
- 开关关闭时入场宿主 task 不投递 settle 通知（可注入观测）。
- 中和升级后的摘陧行为：settled gaussianBlur 从 filters 数组消失
  （SelfTests 用边CALayer 构造验证剔除函数）。
- reduceMotion 优先级：系统减弱动态 + 用户开特效 → 入场动画仍禁。

---

### 3.2 静默启动开关（件 #2）

#### 实况基线（实读启动链）

`applicationDidFinishLaunching`（`main.swift:3156-3234`）完成：菜单栏
statusItem 创建（`:3164`）、DropZone 隐藏停靠（`:3197`）、菜单装配、
网络栈异步启动（`:3216-3233`）。**全程无设置窗创建/显示调用**——设置窗
只在两个入口出现：菜单「打开设置」（`openSettingsWindow`，
`main.swift:5892`）与 Finder/Dock reopen
（`applicationShouldHandleReopen`，`:5898`）。`LSUIElement=true`
（`Info.plist:15-16`），设置窗可见期 `setDockIconVisibleForSettingsWindow`
（`main.swift:1168-1170`）动态切 `.regular`/`.accessory`。

即：现状冷启动已是纯菜单栏静默形态（含开机登录启动场景）；本开关把该
行为显式定档为默认，并新增「关闭=启动弹主窗」路径。

#### 行为规格

- **开启（默认）**：启动仅常驻菜单栏，主窗口不弹出、不激活应用——
  维持现状启动序列，零行为变更。
- **关闭**：启动序列尾部显窗——复用 `openSettingsWindow` 同路径
  （`ensureSettingsWindowController` + `showSettingsWindow`，含
  `activateAppBeforeModalPanel` 激活与 `makeKeyAndOrderFront`，
  `AirLaneSettingsWindowController.swift:350-366`），Dock 图标可见性
  联动由现有 `onWindowVisibilityChanged` 回调自动成立。
- 显窗时机定档：`applicationDidFinishLaunching` 末尾（网络栈 Task
  派发之后、函数返回前）主线程直调 `openSettingsWindow` 等价路径——
  与用户手点菜单同语义、同链路，不引入新时机分支。
- 开关关闭态下 reopen/Finder 双击行为不变（仍走 `:5898` 显窗，幂等）。

#### 数据形态

- 键：`airlane.ui.silent-launch.v1`。
- 存储：`UserDefaults.standard`，值域 Bool，**无值=开（默认开）**。
  读用 `object(forKey:)` 判存在性（与 3.1 同理：区分未设置与显式关）。
- 门面：`AirLaneSilentLaunchPreference`（照
  `AirLaneVisualEffectsPreference` 同构）。
- 设置页：设置页通用卡新增「静默启动」开关行（与 3.1 同区）；快照
  字段 `silentLaunchEnabled` + Actions `setSilentLaunchEnabled`。

#### 落点锚点

| 改动 | 文件:锚点 |
|---|---|
| 门面新文件 | `macos/Sources/AirLane/UI/AirLaneSilentLaunchPreference.swift`（新建） |
| 启动显窗分支 | `main.swift:3234`（`applicationDidFinishLaunching` 末尾） |
| 设置行 + 快照/Actions | 同 3.1 装配面 |

#### 测试面

- 存储三态矩阵：无值→开、true→开、false→关、清值回落开。
- SelfTests 可测门面纯函数；启动链显窗分支属 AppKit 生命周期，由
  老M 机复测覆盖（7.2）。

---

### 3.3 接收端口失败可见化 + 自动备选端口（件 #3）

#### 实况基线（实读失败路径）

- 传输监听（HTTPS 模式）：`HTTPTransferServer.start(p12Data:)`
  （`HTTPTransferServer.swift:415`）构造 `NWListener`（`:486`）并
  `listener.start(queue:)`。**端口占用（EADDRINUSE）不在同步路径抛
  出**：构造 catch（`:555-560`）只捕参数构造异常；占用失败经
  `listener.stateUpdateHandler` 的 `.failed` 态异步到达
  （`:544-549`），落 `listenerState = "failed: ..."` →
  `healthSnapshot()`（`:239-244`）→ 诊断行
  `value: "Stopped" / detail: "HTTPS · failed: ..."`（`main.swift:700-703`）
  ——即「状态页一行小字」，无 banner、无重试、无备选。
- `startTransferServer` 的 catch（`main.swift:4146-4151`）：日志 +
  `diagnosticsError` + `NO FALLBACK` 注释。**注释原意**：HTTPS 模式
  启动失败禁止静默回退 plain HTTP——发现消息 `protocol` 字段已宣告
  https，静默降级会造成对端按 https 连接即失败的协议错配（fail
  loudly 原则）。该约束针对**协议形态**，不针对**端口号**：备选端口
  不改变 protocol 字段，只要 announce/register 的 `port` 字段同步
  回写实际监听端口，即不构成协议错配——NO FALLBACK 约束保留原语义，
  备选端口与之不冲突。
- UDP 发现已有自愈：`onTransportFailure` → `restartDiscoveryService`
  （`main.swift:4349`），重入闸 + 2 秒 cooldown（`:4358`）。

#### 协议约束核实（ai-spec/protocol.md 实据）

- 传输端口并非协议常量：规范要点「传输（TCP HTTP）`53317`（TCP/UDP
  同端口，均可配置）」（`ai-spec/protocol.md:11`）；设备信息对象含
  `port` 字段（`:21`），register/announce 均携带——**端口是对端宣告
  值，不是约定常量**。发现组播端口 53317 才是固定常量（`:10`），本件
  不触碰。
- AirLane 现状传输端口 53318（`NetworkPorts.swift:5`，相对 LocalSend
  默认 53317 的自选偏离，与同机共存 LocalSend 官方客户端不抢口）；
  web share 独立 53319（`:8`）。
- announce 现状固定写死端口：`sendAnnouncement` 构造
  `MulticastDto(port: Int(NetworkPorts.transferPort))`
  （`UDPDiscoveryService.swift:191`）——**备选生效后此处的取值是实际
  监听端口**。
- 对端发现不受备选端口破坏：子网探测 `candidateProbePorts()`
  （`UDPDiscoveryService.swift:588-600`）已按
  `[53318, 53319, 53317]` 多端口逐个探测（https 模式序；http 模式
  53317 前置），AirLane 换口后仍能被其他 AirLane 端扫到；LocalSend
  官方端按 announce 的 `port` 字段直连，字段回写后同样无感。

**结论：自动备选端口可行**（协议按 port 字段宣告，无固定端口约束）。

#### 行为规格

**备选端口链（HTTPS 与 HTTP 传输监听同规则）**

```
首选 53318 → 依次备选 53319 → 53317 → 随机高位端口（IANA 动态段
49152-65535 内取一）
```

- 备选序与子网探测序的对齐关系如实注记（实施批评审 P2-7）：一致性
  仅在 https 形态成立（探测序 `[53318, 53319, 53317]`）；http 形态
  探测序为 `[53319, 53318, 53317]`（`UDPDiscoveryService.swift` 的
  `candidateProbePorts`），与监听候选序 `[53318, 53319, 53317]` 不一
  致——实现不改：监听链序与 Windows 稿的一致是更重要的对齐面，http
  探测序差异属既有形态。
- 触发点：`listener.stateUpdateHandler` 的 `.failed` 态，错误 POSIX
  code 判 EADDRINUSE（48）类端口不可用；其他错误（证书/参数类）不
  备选、直接走可见化。
- 重试范式与 UDP 自愈同构：重入闸 + 短 cooldown（沿用 2 秒语义），
  逐候选重起 `NWListener`；单候选失败继续下一候选。
- 备选重试 2 秒冷却窗的宣告语义注记（实施批评审 P2-3，记档不处置）：
  窗口内 announce 周期（30s 广播）仍按旧端口宣告，对端在窗口内可能
  连旧口失败、下一宣告自愈；窗口极短（2 秒）且备选场景罕见，改动面
  不值当，按评审记档。
- 成功监听后：announce/register 的 `port` 字段回写实际端口
  （`sendAnnouncement` 参数化，`UDPDiscoveryService.swift:191` 落点）；
  诊断行/健康快照展示实际端口。
- 全候选耗尽：不再重试，进入终态可见化（下述 banner），并停止发现
  宣告携带失效端口（announce 不发或标注不可用——发失效端口会误导
  对端连接，终态下发现宣告停止，与传输监听死亡一致）。

**失败可见化（banner 形态，选型及理由）**

形态选型：**banner 三呈现位复用 WebShare 范式（E12），不加系统通知**。

理由：
1. 范式已在仓内验证：`WebShareServer.onStartFailed` →
   `webShareListenError` 状态 + 控制台活动 + 菜单呈现 + 设置页警告行
   （`main.swift:4887-4906`），呈现代码三处现成（菜单地址行
   `WebShareAddressMenuItemView.swift:15-62`、设置页警告行
   `AirLaneSettingsView.swift:1205-1217`、控制台活动
   `recordConsoleActivity`）。
2. 端口失败属**设备本机状态**而非「用户不在场也需要知道」的事件：
   静默启动形态下应用无窗，但菜单栏图标常驻，菜单地址行是用户下次
   交互的第一触点；系统通知会在传输完全不可用前打扰（备选链还没跑完
   就通知属误报）。
3. 系统通知授权与通知三分类语义（传输结果类）与本事件不匹配——通知
   分类是面向「结果告知」，端口失败是「持续状态」，banner+状态行才
   是持续状态的正确载体。

呈现内容：
- **终态（全候选耗尽）**：三呈现位 banner——控制台活动「接收服务
  启动失败」+ 失败原因；菜单地址行/状态行呈现失败态与处置入口；
  设置页状态卡警告行（`SettingsWebShareNoticeRow` 同构视图）+ 用户
  处置指引（关闭占用 53317-53319 端口的进程 / 重启 AirLane / 检查
  防火墙 / 如遇系统防火墙「允许传入连接」提示请点允许——备选高位
  端口首次监听会触发该系统弹窗，属预期行为非故障）。
- **备选生效（非首选端口在听）**：静默降级不打扰，但可查：诊断行
  显示实际端口（`main.swift:700-703` 的 detail 升级为
  「HTTPS · port 53319」），控制台活动记一笔「端口备选生效」。
- 文案走 `FailureReasonPresentation` 可读文案体系（`main.swift:3134`
  先例：原因分类转可读文案而非技术原文/错误码）。

**数据形态**

- 实际监听端口为运行时状态（`HTTPTransferServer` 持有，构造参数
  `port: UInt16 = NetworkPorts.transferPort`，`HTTPTransferServer.swift:204`
  语义不变，值随备选链更新），不持久化——每次启动重新跑备选链，
  首选永远 53318，不把运行时端口固化为用户态。
- 健康快照 `TransferServerHealthSnapshot`（`:239-244`）新增
  `effectivePort` 字段；菜单/设置页快照传递。

**落点锚点**

| 改动 | 文件:锚点 |
|---|---|
| 备选端口状态机 | `HTTPTransferServer.swift:415-560`（start 状态链：`.failed` 态处理 + 候选重试） |
| 端口宣告回写 | `UDPDiscoveryService.swift:191`（`sendAnnouncement` 参数化）；调用面 `main.swift` announce/register 构造点 |
| banner 三呈现位 | `main.swift:4887-4906`（范式源）、`:700-703`（诊断行）、`AirLaneSettingsView.swift:1205-1217`（警告行同构）、`StatusMenuController.swift:236-244/587-589`（菜单行装配） |
| 终态停止失效宣告 | announce 周期发送点（`broadcastTimer` 链） |

**测试面**

- 备选序纯函数：候选列表有序去重、与 `candidateProbePorts` 序一致性。
- 状态机：EADDRINUSE 触发下一候选；非端口错误不备选；全耗尽进终态
  且不再宣告；重入闸/cooldown 生效（SelfTests 注入假 listener 态）。
- announce DTO 端口字段回写正确（DTO 构造单测）。
- 端到端占用场景（本机预占 53318）→ 备选生效 → 手机 LocalSend 发送
  成功（协议联调冒烟，7.2）。

---

### 3.4 TAB 卡顿根因修复（件 #4）

根因复合且分层：主根因是设置窗渲染链在 Intel 核显上的合成放大（栅格
化 + 滤镜堆积 + 窗级 blur 三叠加），次级是主线程上的同步 XPC 杂音。
修复按收益/风险排序六件，前两件为 P0。

#### 1. P0 shouldRasterize 生命周期复位（修复面最小、收益最大）

- 现状：`shouldRasterize` 只在开窗置 false（`AirLaneSettingsWindow
  Controller.swift:353`）、settle 后置 true（`:435`）；TAB 切页
  （`selectCategory`，`AirLaneSettingsView.swift:1500-1510`）无复位
  ——新页整树入场动画全程在 rasterize=true 下运行：每帧内容变化
  即全窗内容重新栅格化位图，叠加数十 blur，Intel 核显耗时被放大到
  秒级。与卡顿期间主线程 mach_msg 空闲（等待渲染）的特征吻合。
- 修复：切页触发点复位——`selectCategory` 变更 `selectedCategory
  RawValue` 前/后调用与 `showSettingsWindow:353` 相同的复位
  （`setSettledRasterizationEnabled(false, scale:)`），新页 settle
  通知到达后既有 neutralize 链自动恢复 true（`:432-439` 无需改动）。
- 独立修复项，不并入特效开关（开关关闭也应享受栅格化生命周期正确性）。

#### 2. P0 settled 入场滤镜摘除（中和机制升级）

- 现状：入场动画终值半径下限 0.001（E1），settle 后中和只置 0.0
  （E2）——滤镜对象永挂 `layer.filters`，Intel 核显每个合成周期都
  要过一遍（日志 39 笔、单程 15→87 个，E3）。
- 修复：`neutralizeSettledEntranceBlurFilters`（`AirLaneSettings
  WindowController.swift:599-629`）从改值升级为**数组剔除**——
  识别判据保留现有半径范围 `(0, 0.01]` 的 settled gaussianBlur，
  从 `layer.filters` 中移除该对象，保留非入场滤镜。settle 后 0.12
  秒执行（`:419-430` 时序保留）：动画已终、剔除无视觉跳变。
- 回归风险：滚动中 settle 通知与新入场交错（旧动画未终新卡片入
  场）——识别判据 `(0, 0.01]` 只命中已完成动画的 settled 滤镜，进行
  中动画半径 > 0.01 不误删；验证计划覆盖交错场景（7.1）。
- 与特效开关关系：开关关闭时入场动画根本不跑（3.1-b），滤镜源头
  零产生；开关开启时本项保证 settle 后零挂树。两项互补。

#### 3. P1 特效开关（件 #1 引用）

六件中的特效总闸：装饰 blur 四处条件化 + 入场宿主判式扩展 + 窗级
`CGSSetWindowBackgroundBlurRadius` 开关化（3.1 作用面 a/b/d）。
开关关闭时：入场 blur 零产生、装饰 blur 零挂树、窗级背景 blur 关闭
——Intel 上的合成负载大头直接消失。

#### 4. P1 Dock AX 回调迁移后台队列

- 现状：Dock AX 监控常驻、事件驱动（无轮询风暴），但 observer
  runloop source 挂主线程 commonModes（`DockAccessibilityDrag
  Monitor.swift:62-69`），回调在主线程做同步
  `AXUIElementCopyAttributeValue` XPC 往返（`:209-220`）——AX 事件
  到达即阻塞主线程一个 XPC 往返，与渲染卡顿叠加。
- 修复：runloop source 挂自建串行后台队列（AX observer 允许挂任意
  runloop）；`copyAttribute` 系全链在后台队列执行，UI 相关结果经
  `DispatchQueue.main.async` 回主。监控语义（拖拽识别）不变，仅
  执行线程迁移。
- 回归面：`AirLaneDragHandoffSelfTests` 全量重跑（拖拽识别语义）。

#### 5. P2 setNotificationCategories 后台化（启动告警小修）

- 现状：`NotificationService.activate()` 启动路径主线程同步调
  `UNUserNotificationCenter.setNotificationCategories`
  （`NotificationService.swift:81-95`）——启动秒内主线程 Security
  告警的最强嫌疑（E8）。
- 修复：`setNotificationCategories` 迁后台（串行后台队列包裹）；无
  消费方等待完成态，不置标记——FIFO 串行序即最终生效语义（快速连续
  重注册按派发序落地，语言切换调用点同样受益）。
- A1 其余嫌疑已排除：URLSession `delegateQueue=nil` 两处
  （`FileSender.swift:788`、`UDPDiscoveryService.swift:87`）回调跑
  URLSession 自有并发队列；`SecPKCS12Import`（`HTTPTransfer
  Server.swift:1836`）与证书链校验（`SessionDelegate.swift:107`）
  均非主线程。SMAppService 历史阻塞源已后台化（`main.swift:180-204`）。
  LSSharedFileList 全仓零命中（系统侧确认）。

#### 6. P2 端口可见化 + 备选端口（件 #3 引用）

接收链路自愈能力（B 类），与 TAB 卡顿无直接因果，但属 Intel
可用性同域缺口：监听失败静默化是「功能坏了自己不知道」的可见性问题，
按 3.3 落地。

#### 附：`.id(trigger)` 整树重建的可替代方案评估

TAB 切页经 `.id(trigger)`（`AirLaneSettingsView.swift:1711-1714`）
触发整树身份重建，是所有入场动画重新激活的结构性源头。可替代方案
（SwiftUI namespace matchedGeometry 转场、trigger 拆分静态/动态部
分、切页仅动 List 差量）改动面横跨全部 75 处调用点与卡片结构，属
大手术；而 P0 两件 + 特效开关已覆盖卡顿的合成放大机制（rasterize
复位 + 滤镜摘除 + blur 源头消失后，重建本身是纯 SwiftUI 差量渲染，
ARM 实测流畅证明重建不是瓶颈）。定档：**特效开关关闭即绕过整树重
建的主要代价**；`.id(trigger)` 结构性重构留 1.x 优化项（记入
docs/superpowers 后续计划，不在本设计落地范围）。

---

## 4 决策记录表

| # | 决策 | 拍板 | 依据 |
|---|---|---|---|
| D1 | 特效开关智能默认 + 用户覆盖：无用户值按架构取默认（arm64 开 / x86_64 关，Rosetta 判关正确无需特判）；用户值优先持久化；恢复智能默认=清值回落。修订（评审 P0，2026-12-14）：架构判别定档为编译期 `#if arch(arm64)`（运行时架构查询 API 经评审实测不存在于当前 SDK，弃用） | BOSS 2026-12-14 原话（2 表）+ 评审修订（2026-12-14） | Intel 卡顿证据链（E1-E6）；键族先例（E14）；编译期双 slice 与 Rosetta 语义一致性（3.1 生效值解析） |
| D2 | 静默启动开关默认开启：启动仅常驻菜单栏不弹窗不激活；关闭=启动弹主窗 | BOSS 2026-12-14 原话（2 表） | LSUIElement 纯菜单栏形态现状（E13）；实况差异注记 1.3-1 |
| D3 | 端口备选可行（按序重试 53318→53319→53317→高位随机 + announce port 回写），NO FALLBACK 原语义（防协议降级错配）保留 | 设计席按协议实据判定（评审确认） | 协议 port 字段可配置（`ai-spec/protocol.md:11/:21`）；子网探测多端口先例（`UDPDiscoveryService.swift:588-600`）；NO FALLBACK 注释实义（E10） |
| D4 | 失败可见化选 banner（复用 webShare 三呈现位范式），不加系统通知 | 设计席（评审确认） | 持续状态 vs 事件通知语义差异；仓内范式现成（E12） |
| D5 | shouldRasterize 复位为独立修复项，不并入特效开关 | 设计席 | 开关关闭也应有正确的栅格化生命周期；两改动正交 |
| D6 | `.id(trigger)` 整树重构不做，开关关闭即绕过，留 1.x 优化项 | 设计席（BOSS 复核点） | 改动面 vs 收益评估（3.4 附） |
| D7 | 窗级 CGSSetWindowBackgroundBlurRadius 纳入特效开关作用面 | 设计席 | 全窗 blur 代价大于单 blur（E5）；Intel 13 生效 |

## 5 开放问题

| # | 问题 | 需谁定 | 推荐倾向 |
|---|---|---|---|
| O1 | `blur(radius: 0)` 是否仍挂 CAFilter（运行时未确认）——已用 @ViewBuilder 分支绕开，实施批可实机自证一次以留档 | 实施批 | 不依赖该行为，保持条件分支形态 |
| O2 | 启动秒内 Security 告警本体确认：最强嫌疑 `setNotificationCategories` 主线程 XPC（E8），修复后老M 机日志对表验证；若告警仍在，残留面重查 | 老M 复测 | 按 5 号修复项落地后复测归档 |
| O3 | settingsAbout 节 12 节定义 vs 11 渲染槽：`pageSections(.settings)` 返回 12 节（`AirLaneSettingsView.swift:491-505`，`:504` settingsAbout），`pageSectionSlotCount = 11`（`:34`，`ForEach 0..<11` `:425`）——About 节永不渲染，疑似既有 bug，实施批顺带修（槽计数改 12 或节定义收敛，倾向后者按节动态渲染） | 实施批（评审过形态） | `ForEach` 改按 sections 动态计数，消除常量槽 |
| O4 | 备选链末位「随机高位端口」的取值策略（一次随机重试 vs 小范围扫描） | 评审 | 一次随机（49152-65535 单值），失败即终态——避免扫描变端口风暴 |
| O5 | 静默启动关闭态的显窗时机（didFinishLaunching 尾部直显 vs 网络栈就绪后显） | 评审 | 尾部直显（3.2 定档理由）——与菜单点击同链路，不引入新时机分支 |
| O6 | 静默关态 + 首启通知授权叠序：罕见场景（全新安装 + 用户先关静默后首启）下，`notificationService.activate()` 的授权请求系统弹窗与启动显窗同帧，叠序未定档。低风险（授权弹窗居系统层，两窗共存不互斥），记档不处置 | 记档 | 不处置，保持两链路各自独立 |

## 6 入宪清单（NAMING，实施批落 docs/NAMING.md）

| 命名 | 类型 | 语义 |
|---|---|---|
| `airlane.ui.effects.v1` | 存储键 | 界面模糊特效开关用户值（`airlane.ui.*.v1` 族，appearance 先例同族） |
| `airlane.ui.silent-launch.v1` | 存储键 | 静默启动用户值（同族） |
| `AirLaneVisualEffectsPreference` | 门面类型 | 特效开关偏好门面（AirLaneAppearance 同构） |
| `airLaneEffectsEnabled` | EnvironmentKey | effectsEnabled 注入设置树的自定义环境键（`@Environment` 取值，reduceMotion 同构形态） |
| `AirLaneSilentLaunchPreference` | 门面类型 | 静默启动偏好门面（同构） |
| `SettingsVisualEffectsRow` | 视图（私有） | 特效开关设置行（SettingsLanguageRow 同构族） |
| `SettingsSilentLaunchRow` | 视图（私有） | 静默启动设置行（同族） |
| 备选端口链 `candidateListenPorts()` | 函数 | 传输监听备选候选序列（与子网探测 `candidateProbePorts` 对偶命名） |

命名原则核对：品牌层无新增；存储键走 `airlane.ui` 直白技术语义族；
视图名沿 Settings 前缀族；无航空隐喻误用。

## 7 验证计划

### 7.1 本机（ARM Mac）验证

- 构建：`cd macos && swift build`（commit 前编译闸）。
- SelfTests（executableTarget，逐个实跑）：
  - `swift run AirLaneAppearanceMatrixTests`（testTarget 形态，`swift
    test` 口径）——扩展：特效/静默启动存储三态矩阵 + 键族一致性。
  - `swift run AirLaneConsoleSupportSelfTests`——扩展：快照新字段
    （effectsEnabled/effectsSource/silentLaunchEnabled）等值传递、
    设置行 Actions 回写链；shouldRasterize 复位专项（selectCategory
    触发路径断言 `setSettledRasterizationEnabled(false, scale:)`
    被调——注入观测桩记录栅格化开关调用序列，settle 通知后断言恢复
    true，覆盖 3.4-1 的复位语义）。
  - `swift run AirLaneDiscoverySupportSelfTests`——扩展：备选端口
    状态机（EADDRINUSE→下一候选、非端口错误直通终态、全耗尽停止
    宣告、cooldown/重入闸）、announce DTO port 回写。
  - `swift run AirLaneDragHandoffSelfTests`——全量重跑（Dock AX
    回调迁后台队列后拖拽识别语义回归）。
  - `swift run AirLaneRuntimeCoreSelfTests` / `AirLaneUpdaterSelfTests`
    / `AirLaneAutomationSupportSelfTests`——无改动面，基线回归跑。
- 手动面（设置窗交互）：开关切换即时生效（装饰 blur 摘除、入场
  动画禁用）；恢复智能默认回落；reduceMotion 优先级；静默启动两态
  冷启行为；滚动中 settle 与新入场交错时滤镜剔除无视觉跳变。

### 7.2 老M 机（Intel macOS 13）复测清单

| # | 项 | 通过判据 |
|---|---|---|
| R1 | TAB 切换响应 | 目标 < 300ms/次（现状 4.69s~分钟级）；特效开/关两态分别测 |
| R2 | 滤镜挂树计数 | 统一日志中和/剔除计数：开关关闭=0；开启=settle 后挂树 0（剔除生效） |
| R3 | shouldRasterize 生命周期 | 切页期间日志/Instruments 确认复位 false、settle 后恢复 true |
| R4 | 窗级背景 blur | 开关关闭时窗背景无 CGSSetWindowBackgroundBlurRadius（视觉+私有调用日志） |
| R5 | 启动秒内 Security 告警 | setNotificationCategories 后台化后主线程告警消失或归因残留面（O2 对表） |
| R6 | Dock 拖拽识别 | AX 迁后台后拖拽到 Dock 识别与移交语义不回归 |
| R7 | 端口占用场景 | 本机预占 53318 → 启动 AirLane 备选生效（诊断行显示实际端口）→ 手机 LocalSend 发送成功 |
| R8 | 端口全耗尽场景 | 预占 53317/53318/53319 → 终态 banner 三呈现位可见 + 处置指引 + 无失效端口宣告 |
| R9 | 静默启动 | 默认开：冷启动无窗纯菜单栏；关：冷启动弹设置窗；两态各一次 |
| R10 | 协议联调冒烟 | 手机 LocalSend ↔ AirLane 发/收各一次（备选端口态与非备选态） |
| R11 | 特效开关切换即时生效 | 设置页切换开关：装饰 blur 立即摘除/恢复、窗级背景 blur 复位/重配、生效态文案三形与恢复默认入口显隐正确（实施批评审 P2-8 补条） |

### 7.3 未验证项如实清单

- Windows 侧无对应面，不涉及。
- 窗级 blur 私有 API 在 macOS 14/15 的行为面未实测（本机 13/26
  两端有，14/15 依赖协作者环境）；设计上仅「关态不再调用」，无新增
  系统版本行为依赖。
- Rosetta 转译进程的智能默认判关行为（arm64 机器跑 x86_64 转译）
  按 BOSS 裁决「无需特判」，不设专项验证。
