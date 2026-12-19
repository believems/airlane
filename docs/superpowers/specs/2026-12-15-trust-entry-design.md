# 信任入口批设计（详情页信任开关＋TrustedOnly 拒收提示）

## 意图

信任设备此前只有一条加入通路：接收确认弹窗（仅「每次询问」档弹出）里
的「信任此设备」勾选。接收访问控制选「仅信任设备」时，非信任设备的
传入被门卫直接拒收且无任何可见提示——入口在该档位下永不可达，同时
拒收静默让用户不知情（发送方与接收方两头困惑）。本批补两个面：

1. 设备详情页新增信任开关——信任获得独立、常驻的入口；
2. TrustedOnly 档拒收时发托盘气泡——拒收从静默变为每设备每会话一次
   的轻提示，并指引新入口。

零新增存储：`TrustedDeviceStore.Trust/Remove/Entries` 现有 API 与
`trusted-devices.json` 持久化直接承载。范围 Windows 域先行；macOS 对端
对齐由协调席另行立项。

## 实施基线

本设计以 `feature/m2b-windows`（领先 main 71 提交，含
BalloonTipService 气泡降级链、TrustedDevice.Pin DPAPI 存储、
NotificationGate 通知四分类门控、PeerPinNotice 节流先例、PortCopyTests
资源键测试式）为工作基线——上述「现有」参照在 main 上不存在。实施
分支 `feature/trust-entry` 已变基至 m2b 顶（Boss 拍板）；m2b 合入
main 后本批随主干血统合流。

## 详情页信任开关

### 落位与形态

- `DeviceDetailsPage` 顶部操作行（现有 `HStack(12)`）第三枚
  `ActionButton`，与心形（收藏）、盾牌（验证）并排。
- 图标复用现有 `AppIcons.Contact`（\uE716）——信任语义由文案承载，
  图标仅辅助，零新命名。
- 已信任时 accent 点亮（与心形已收藏点亮模式对偶）；文案两态：
  未信任=「信任此设备」（`TrustAction`）、已信任=「取消信任」
  （`RemoveTrustAction`）。

### 动作语义

- **信任（轻一键）**：直调
  `TrustedDeviceStore.Trust(new TrustedDevice(指纹, 设备当前别名, 设备类型) { TrustedAt = DateTimeOffset.Now })`
  （IncomingTransferOverlay.cs 确认窗信任先例同式构造；Pin 落默认
  null）。PIN 与信任解耦：PIN 记忆由发送侧「记住此设备」产生、在
  设置「已记住 PIN 的设备」面板（RememberedPinPanel）中管理。
  即时生效——Ask 档下该设备立刻免确认直收，TrustedOnly 档下
  立刻放行。
- **取消信任（弹确认）**：新建 `RemoveTrustConfirmDialog` 组件
  （`DeleteFavoriteDialog` 同式轻确认形态），正文说明「取消信任后该
  设备将不再被自动信任，其 PIN 记忆将保留、可在设置「已记住 PIN
  的设备」中管理」（`TrustedDeviceStore.Remove` 降级信任面、保留
  PIN 记忆的行为显式告知）。确认才执行移除，取消关闭不动数据。

### 响应式联动

- 详情页以 `UseExternalStore` 订阅 `TrustedDeviceStore.Changed`（与
  收藏订阅同式）：接收确认弹窗勾选、设置页 expander 移除、详情页
  开关三处任一变更，其余两面即时重渲。

## TrustedOnly 拒收托盘气泡

### 触发条件

- 门卫 `ReceiveAccessDecision.Reject` 分支内，仅当「访问模式 ==
  TrustedOnly 且发送方指纹不在信任列表」时发送。信任该设备或切档
  后条件判据自然不再成立。
- Off 档（拒绝所有人）维持静默：用户明确全关，提示是噪声（原设计
  意图保留）。Ask 档非信任走 Confirm 确认窗，本身可见，不涉气泡。

### 通道、门控与文案

- 通知分类归 **Transfers（传输结果）**：`TrustedOnlyRejectionNotifier`
  发送前先查 `NotificationGate.CanShow(settings, NotificationCategory.Transfers)`，
  用户关闭该分类即静默（与 TryShow false 同口径），通知 kind 定
  `trusted-only-rejection`。
- `BalloonTipService.TryShow(title, message)`：系统不支持 App 通知时
  自动降级托盘气泡（现有链路）；返回 false（托盘不可用）由 Notifier
  记诊断日志——直调通道内部不记，日志归属在调用方。
- 标题「传输已拒收」（`TrustedOnlyRejectionTitle`）；正文「{设备名}
  不在信任列表，已拒绝该传输。可在其设备详情页将其加入信任。」
  （`TrustedOnlyRejectionMessage`）六语。`TrustAction`（「信任此
  设备」）与现有 `TrustDevicePrompt`（确认窗勾选文案）同义双源，
  跨键文案一致性由资源键测试守护。

### 判据与节流

- 触发判据提为纯函数 `IsTrustedOnlyRejection(decision, mode)`
  （`decision == Reject && mode == TrustedOnly`）：coordinator 门卫
  Reject 分支仅接线调用，四案判定（TrustedOnly+非信任、Off 静默、
  Ask 走 Confirm）全部落单测，不依赖 coordinator 集成环境。
- 每设备每会话一次：进程内存指纹 `HashSet`，重启清零。同设备反复
  重试只提示一次，无通知风暴；PeerPinNotice 的 10 分钟窗口节流是
  高频动作（剪贴板同步）口径，本处会话级即可（拒收重试频率远低）。
- 取消信任后同会话该设备再被拒仍静默：HashSet 会话记忆不清除——
  重提示同一设备的既知拒收是纯打扰，静默是节流语义的自然推论。

## 命名登记（新命名预告，实施批同步入 NAMING.md）

- `RemoveTrustConfirmDialog`——详情页取消信任确认对话框组件
- `TrustedOnlyRejectionNotifier`——TrustedOnly 拒收气泡节流器
  （会话级 HashSet 指纹去重，PeerPinNotice.NotifyOnce 指纹去重
  思想的窗口口径变体：彼为 10 分钟窗口，此为会话级）
- `IsTrustedOnlyRejection`——拒收判据纯函数（decision/mode 双参）
- 入宪时顺带补录通知域既有名（BalloonTipService、PeerPinNotice、
  NotificationGate——m2b 既有物未入宪，补齐新名入宪旧名缺位的缺口）

## 边界与已知限制

- **离线设备进不了详情页**：气泡指引「设备详情页信任」依赖设备仍在
  附近列表（发现过期约 2 分钟）。窗口期外兜底：切「每次询问」档等
  对方再发、确认窗勾信任（原通路保留）。不做离线信任管理面。
- 信任别名编辑不在本批：别名取设备当前名，改名走收藏名独立面。

## 验收锚点

- `DeviceDetailsPage` 信任按钮三态流（未信任→一键信任落盘→取消确认
  流），`UseExternalStore` 联动重渲
- `IsTrustedOnlyRejection` 纯函数四案 + `TrustedOnlyRejectionNotifier`
  节流与门控（同文件单测，参照 `PeerPinNoticeTests` 落点）：TrustedOnly+
  非信任发一次、同设备第二次不发、Off 静默（判据不成立）、Ask 档
  Confirm 不涉气泡（判据不成立）、Transfers 分类关闭时静默
- `Trust` 落盘条目字段（Alias/DeviceType/TrustedAt、Pin=null）与
  `Remove` 降级信任面、保留 PIN 记忆的守护断言
- `TrustAction/RemoveTrustAction/TrustedOnlyRejectionTitle/
  TrustedOnlyRejectionMessage` 键族六语齐备（`PortCopyTests` 同式
  资源键测试）＋ `TrustAction` 与 `TrustDevicePrompt` 跨键同义文案
  一致性守护
- UIA 冒烟：详情页按钮状态翻转三态
