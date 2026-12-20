# 发送体验增强批设计（IL4AMR 件1：发起发送进度可见化）

日期：2026-12-19 ｜ 状态：评审闭环已过（v2 修订稿，4C/7I/7M 全采纳回写）
归属：Mac 域 + Windows 域 ｜ 1.1.0 批（IL4AMR）

## 1. 意图与背景

12-19 BOSS 实测：从状态项菜单「发送文件…」发起发送后**全程看不到任何
进度**（非传输异常——日志 Initiating send+Wakelock 可证在跑），结果只能
事后看传输页活动行。

勘察定根因（代码层零失焦隐藏逻辑）：**菜单发起链路全程不开任何窗**——
⌘O 只弹 NSOpenPanel 模态选文件，选完后 accessory（LSUIElement）app 无
任何可见面；发送中唯一实时可见面=状态栏菜单进度卡（需用户自己打开
菜单，已覆盖任意 source 的活跃出站记录 StatusMenuController.swift:
100-110）。

**现成资产**：拖放路径完整悬浮进度窗范式（DropZoneWindow 单例面板
main.swift:3393 创建 parkHidden 常驻）——但批次呈现生命周期（成员
收集/回调/计时器/收尾三态）全部锁在拖放路径内。

## 2. 决策记录（BOSS 2026-12-19 拍板）

| # | 决策 | 备注 |
|---|---|---|
| 30 | 进度呈现通道=**悬浮进度窗复用**（拖放范式解耦到菜单发起路径） | 不抢前台零打断，规避 macOS 27 activate 打断风险 |
| 31 | 状态栏角标**扩出站**——语义定案=「一切非终态出站记录计 1」（出站在途会话数，含单发与重试；与入站在途文件数混算共享 9+ 封顶） | 混算为 BOSS 拍板语义；badgeCount 谓词改写（见 3.2） |
| 32 | Win 对齐=**flyout 设备行尾 16px 转圈升级真进度**（百分比+微型进度条；顶部 TransferCard 已是真进度保留不重造） | 不 Restore 主窗不抢焦点 |

范围裁定：**仅用户主动入口弹悬浮进度窗**——.silent 自动链路三条
（main.swift:4095-4105/:4142-4151/:4187-4209）排除；传输页按钮入口
窗已开维持现状；拖放路径**除重入政策显式变更项（见 3.1 并发）外**
行为不变。

## 3. 设计

### 3.1 Mac：批次呈现生命周期抽件（拖放与菜单同管道）

悬浮窗复用的实质是**把拖放路径的批次呈现生命周期四件套从
didPerformDrop 本地抽为共享件**，拖放与菜单两入口同管道调用：

**① 成员收集判据（token 化）**：入批判据（main.swift:2634-2646）从
`isDropBatchRunning && source == .dropZone` 改为**批次进行+批代 token
匹配当前 dropBatchScope**（token 机制已存在 ：2636 与 FileSender.swift:
316-317）；source 过滤删除。:2623-2633 归属语义注释同步重写。

**② token 全链路透传**：`sendToSelectedGroups` 现仅 `.files` 分支传
`batchScope`（main.swift:3514-3525）——`sendTextWithFallback`/
`sendImageWithFallback`（:3551/:3598）与 ClipboardSender.sendText/
sendImage（ClipboardSender.swift:12-29）**加 batchScope 参数透传**
（FileSender.sendData 已支持，FileSender.swift:226-234）；⌘S 剪贴板
多目标批次与单发同获归属。

**③ 回调与计时器接线**：8 秒后台化计时器（:3757-3781）、120 秒安全
网（:3785-3812）、setOnAccepted（:3850-3905）、setOnCancelled
（:3814-3847）抽入共享 presenter；两回调的归属守卫（:3828/:3863 的
`source == .dropZone`）**放宽为 token 匹配**。菜单批次无 prepare/
accept 相位——初始状态行文案直接「Sending to n devices...」（复用
现有键 ：2710，不造新键），无 Requesting 中间态。

**④ 并发与重入政策**：`isDropBatchRunning/dropBatchScope/
dropBatchSessionIDs/isDropBatchAccepted` 为单槽（:3747-3751）——
**单槽面板=单批**（与 :3691-3696 既有定案同口径）：
- 菜单入口（⌘O/⌘S）对齐 didPerformDrop 的拒绝语义（:3697）——批次
  进行中再发起（菜单或拖放）拒绝并通知「已在发送中」
- **拖放路径显式变更项**：菜单批次进行中拖放被拒（现状可并发第二批）
  ——如实列为行为变更（设计取舍：单槽无歧义优先），回归断言更新
- 拖放批次进行中按 ⌘O/⌘S 同拒绝

**⑤ 刷新守卫泛化**（防拖放回归）：`refreshDropBatchAggregatedProgress`
守卫（:2680）从 `isPerformingDrop` 改为**相位守卫**——
`isDropBatchRunning && !isShowingError && !isShowingSuccess`（:2683
成功守卫同口径扩到错误态；聚合非 nil 的 setProgress 已有视图守卫
:483 无碍；降级分支 setStatusText（:2710/:2716）同随相位守卫）——
修多目标拖放单台取消后 "Cancelled" 错误窗被降级文案覆写的既有竞态。

**⑥ 入口区分**：`chooseFilesToSend/sendClipboard` 加
`showsFloatingProgress: Bool` 参数（菜单快捷键入口 true，设置窗
store.actions 转发 main.swift:1059-1063 传 false——窗已开）；交叉
场景裁定：设置窗开着时从菜单 ⌘O=菜单入口（弹悬浮窗，主窗不动）。

**触发点**：⌘O 发送文件（:5128-5175 发送启动后）与 ⌘S 发送剪贴板
（:4982/:5025/:5077）；多目标=聚合进度，单发=单行进度；行为完全
复用拖放范式（进度+8 秒后台化+点击最小化+收尾三态）。

**收尾三态修正**（评审 M1）：成功 1.2s 自隐/部分成功 3s/全败 **3s**
（:3941-4071 实证，非常驻）；菜单批次收尾=面板三态+**既有通知链路
保留**（chooseFilesToSend :5158-5172/sendClipboardText :5052-5069，
与拖放路径通知+面板同构，不另发明去重）。

不做：主窗带前台/菜单卡引导/速度与百分比数字/通知 action 按钮。

### 3.1-联动修订（2026-12-19，IL4CYC v4 拍板紧凑 HUD）

BOSS 拍板 Mac 纯进度呈现改**紧凑 HUD 胶囊**（IL4CYC v4 稿）——本节 3.1
的 presenter 驱动对象从 dropZone 大窗改 **TransferHUDWindow**（拖放预览
期仍用大窗，落放进入传输后切 HUD）；四件套（token 判据/透传/回调计时器/
重入单槽）语义不变，仅呈现载体换 HUD；grace 自动隐接收也启用（HUD 不
常驻目标）。详见 2026-12-19-mac-incoming-dismiss-design.md v4。

### 3.2 Mac：角标扩出站（决策 31）

- `badgeCount`（main.swift:6828-6832）谓词扩：`direction == .incoming
  在途文件数`（现语义不变）+ `direction == .outgoing && 非终态` 记录
  **每条计 1**（出站在途会话数——含单发/重试/批次各目标，天然贴合
  现谓词形态；出站文本/图片记录按记录计数不按 files，避开 previewText
  语义差）；注释（:6826-6827）混算语义同步改写
- **既有角标自测更新**（main.swift:7195-7230 #43-46：构造 outgoing 3
  文件 transferring 记录断言 count==3 只计入站——扩后该记录计 1，
  断言期望值同步改）

### 3.3 Win：flyout 行内真进度（决策 32）

- **行尾升级**：TrayFlyoutPanel 设备行尾 16px indeterminate 转圈
  （:311-314）升真进度——百分比+微型进度条；数据源=TrayFlyoutStore
  .Snapshot.Outgoing（AppShell.cs:264-276 以 BytesTransferred/
  TotalBytes/State 连续重发布，已实证）；**顶部 TransferCard 已是
  determinate 真进度（:400-437）保留不重造**（ResolveTransfer 仅
  TotalBytes<=0 或 Preparing/WaitingForAcceptance 时 indeterminate
  :468-478 维持）
- **保持开状态机**（发送激活期）：TrayFlyoutHost 失焦即收
  （OnDeactivated :369-379，IsPinned 除外）——发送激活期置 **sticky
  位抑制 OnDeactivated**；用户显式收起（托盘 Toggle/点击别处）置
  latch 不再自动弹；发送终态释放 sticky 并尊重用户既有 IsPinned
  钉状态
- 收尾：行内转完成态（复用 flyout 行状态机）；托盘完成通知
  （NotifyCompleted TraySendCoordinator.cs:79-85）维持
- 托盘发送不走主窗任务栏通道（TrayFlyoutHost ShowInTaskbar=false
  :94；TaskbarTransferProgress 挂主窗 OutgoingTransferOverlay.cs:
  71-80——主窗 overlay 路径不受影响，仅旁注）
- 不做：Restore 主窗/Win 悬浮新组件

## 4. 测试计划

- **Mac**：
  - loopback：⌘O/⌘S 发起→悬浮窗弹出+聚合/单行进度断言；token 透传
    （剪贴板文本/图片批次归属）；8 秒后台化+120 秒安全网对菜单批次
    触发；收尾三态（成功 1.2s/部分 3s/全败 3s）+通知并存；相位守卫
    （Cancelled 错误窗不被降级文案覆写——既有竞态回归断言）
  - **并发用例**：菜单批次中拖放被拒/拖放批次中 ⌘O 被拒/拒绝通知
  - **拖放路径回归**：既有拖放用例全量+重入拒绝语义变化断言更新
  - 角标：混算（入站文件+出站会话）+封顶 9+/单发/重试计数/入站
    回归/**既有自测 #43-46 期望值更新**
  - **自动链路反断言**：.silent 三条零弹窗
- **Win**：行尾进度绑定（进度流→百分比/进度条/Preparing indeterminate
  边界）；sticky 状态机（发送中点别处不收起/显式收起后不自动弹/终态
  释放尊重 IsPinned）；顶部卡与行尾并存
- **活体验收**：Mac ⌘O 发大文件→悬浮窗全程可见→点击最小化→菜单进度
  卡→三态收尾；Win flyout 发送→行尾真进度→完成态；双端自动链路零
  弹窗；对端离线全拒时菜单批次 8 秒后台化语义

## 5. 实施边界

分支 `feature/1.1-features`；拆域 Mac（3.1+3.2）/Win（3.3）零共享文件
（已实证）。**Mac 域内与同分支 2.1/2.2 串行协调**：2.1 失败明细呈现
（dropZone 收尾纯文本 showError 不改形态）与本稿收尾三态复用互不矛盾
（失败明细行 `sendBatchFailureLines` main.swift:3541-3548 为只读共享依
赖）；Win 2.1（OutgoingBatchRunner.cs）与 3.3（TrayFlyoutPanel.cs）
无同文件冲突。

不做：主窗带前台/菜单卡引导/速度数字/通知 action/Win Restore/自动链
路可见化/全败常驻改板。

## 6. 来源锚

- 勘察报告（2026-12-19，IL4AMR 节点全量锚点）
- 决策 30-32（2026-12-19 问答卡拍板）
- 12-19 BOSS 实测现象+拖放悬浮窗范式全链锚点

## 7. 评审处置记录（2026-12-19）

评审结论：修订后定稿（4 Critical / 7 Important / 7 Minor，全采纳）。

| 项 | 处置 |
|---|---|
| C1 成员收集 source 过滤锁死（聚合输入恒空集） | 采纳→3.1① token 判据+注释重写 |
| C2 剪贴板链无 batchScope（⌘S 无归属） | 采纳→3.1② ClipboardSender+fallback 加参透传 |
| C3 计时器/回调锁拖放本地+守卫 source 硬编码 | 采纳→3.1③ 共享 presenter+守卫放宽 token 匹配+初始文案复用键 |
| C4 单槽批次句柄无重入政策（并发互覆写） | 采纳→3.1④ 单槽=单批+拒绝语义+拖放显式变更项 |
| I1 刷新守卫简单删引入拖放回归（Cancelled 覆写竞态） | 采纳→3.1⑤ 相位守卫泛化（顺修既有竞态） |
| I2 设置窗与菜单同函数来源歧义 | 采纳→3.1⑥ 入口参数+交叉场景裁定 |
| I3 Win 任务栏通道陈述错（托盘不走） | 采纳→3.3 删句+旁注 |
| I4 Win 保持开无状态机落点 | 采纳→3.3 sticky/latch/终态释放三件 |
| I5 角标三缺口（单发重试/自测必破/混算单位） | 采纳→决策 31 语义定案+谓词形态+#43-46 更新 |
| I6 Win 前提不准（顶部卡已真进度） | 采纳→决策 32 精确化（行尾升级+卡片保留） |
| I7 菜单失败双反馈未裁定 | 采纳→通知链路保留同构 |
| M1-M7（全败 3s 非常驻/锚点区间/初始相位/拆域串行协调/sendBatchFailureLines 只读依赖/测试补并发角标竞态/谓词形态/文案键复用） | 全采纳→各节落位 |
