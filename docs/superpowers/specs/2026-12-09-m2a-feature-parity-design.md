# M2-0.2a 功能对齐设计（六项中低复杂度批）

## 意图

0.2a 批：六项功能双端语义对齐（macOS 补 PIN/收藏/菜单栏角标；Windows 补
广播/诊断/接收访问控制）。以「有端」实现为规格参照，补齐端按平台惯例
实现——语义对等、形态平台化（延续 0.1 形态对齐哲学）。

**Why**：0.2 拆两小批难易分档（BOSS 2026-12-09 拍板），0.2a 六项中低
复杂度先行快交付，0.2b（剪贴板同步/截图监视/Web 分享/QR）待 0.2a
合流后启动；M2 全部完成升 0.2.0。

## 决策记录（BOSS 2026-12-09 拍板 + 评审裁定）

| 决策 | 结论 |
|---|---|
| M2 拆批 | 两小批难易分档：0.2a 六项 / 0.2b 四项 |
| 开工序 | 0.2a 先行 |
| 版本策略 | 开发期版本号保持 0.1.0 不动；M2 全部完成统一升 0.2.0 |
| 台账措辞修正 | 「Dock 徽章」→**菜单栏角标**（LSUIElement 无 Dock，对等 Windows 任务栏角标） |
| **角标统一语义** | =进行中接收（含等待确认）的文件数、文本不计——对齐 Windows 实码；不做未读数 |
| **PIN 锁定** | macOS 仅做 401 校验，**不做错 PIN 计数锁定**（自用够用；Windows 参照端的 RateLimited 锁定为不对齐子项，甄别记录） |
| **Windows 接收模型** | 新增**独立接收访问控制维度**（四档 full/ask/trusted/off，对齐 macOS receivePolicy），与既有 AutoSave 三档（保存行为维度）**并存不互替** |

## 六项功能设计

### 1. PIN（macOS 补，双端语义对齐）

- **接收侧**：HTTP 层 `handlePrepareUpload`（HTTPTransferServer.swift
  路由决策前）校验 `?pin=`，错/缺返回 401；设置页 `settingsReceiving`
  小节加 PIN 开关与码设置（与接收策略档位控件相邻）
- **发送侧（必做，评审补）**：FileSender 遇对端 401 → 弹 PIN 输入框 →
  带 `?pin=` 重试（参照 Windows 全链：SendRequest.Pin → AwaitingPin
  弹框 → PinRequired 重发）
- **组合场景约束**：PIN 校验插入位置不得短路 ask 档通知链路——对端
  输对 PIN 后仍正常弹通知 Accept/Decline；PIN 错误收 401 不弹通知

### 2. 收藏设备（macOS 补，参照 Windows Favorite*）

- 收藏标记持久化落 RuntimeConfiguration 新增字段（macOS 设备为
  main.swift `devices` 字典，无独立 DeviceStore——评审术语修正）；
  菜单栏设备列表 KNOWN DEVICES 之上加 Favorites 分组；收藏/取消在
  设备行入口。收藏键粒度（fingerprint vs 组 key，含同名冲突组合并
  交互）留实施计划裁定

### 3. 菜单栏角标（macOS 补，对等 Windows 任务栏角标）

- NSStatusItem button（现有 DropTargetView subview 基础上）加角标
  叠加；**统一语义：进行中接收（含等待确认）的文件数、文本不计**
  （对齐 Windows IncomingTransferOverlay 实码）；数字超 9 显示 9+；
  无计数隐藏。计数源=TransferCoordinator（AirLaneRuntimeCore）与
  main.swift activeTransfers 状态（评审术语修正，无 SessionStore）

### 4. 广播发送（Windows 补，参照 macOS Broadcast to All）

- 参照语义（main.swift:2668-2676 实码）：遍历所有含在线设备的组、
  逐台尝试 prepare-upload、allSuccessful 汇总——Windows 发送页设备
  卡加「发送到全部」入口按此语义实现；确认提示（设备数预览）为
  **Windows 形态自加项**（macOS 参照为 drop 即发无确认，标注非参照
  语义）

### 5. 诊断+日志管理（Windows 补，参照 macOS 三件套）

- 参照实码三件套：Run Diagnostics / Export Logs / **Clear Logs**
  （main.swift:3794-4132，设置页三小节）；诊断摘要 **7 项**：Network
  path / Receiver / TLS identity / Storage / Automation / Runtime /
  Capabilities——Windows 侧按可探测项对应实现；组播绑定检查为
  Windows 可探测时的对应项或标注新增项，不虚构指标
- 落点：设置页 About 区扩展（或新建诊断区，计划裁定）

### 6. 接收访问控制（Windows 补，参照 macOS receivePolicy 四档）

- **新增独立访问控制维度**（四档 full_access/ask/trusted_only/off）
  ——与既有 AutoSave 三档（保存行为维度：Off/Favorites/On）**并存
  不互替**，设置页接收区两组控件独立呈现
- 确认环节挂「信任此设备」勾选（IncomingTransferCoordinator 的
  Accept/Decline 环节）；信任列表 fingerprint 持久化；设置页信任
  列表管理（新建 Devices 分区或并入现有区，留计划裁定）

## 非目标

- 0.2b 四项（剪贴板同步/截图监视/Web 分享/QR）
- 双端实现形态统一（语义对等即可）
- PIN 错误锁定（裁定不对齐子项）
- 版本号变更（开发期保持 0.1.0）

## 验收标准

1. 六项功能双端语义对等实测（需双端+手机配合）：①PIN 双向（含
   **macOS→开启 PIN 的 Windows** 方向的输入重试）②PIN+ask 组合：
   输对 PIN 仍弹通知、输错收 401 不弹③收藏置顶/角标计数（进行中
   接收文件数）④广播多设备逐台结果⑤诊断导出/日志三件⑥访问控制
   四档与 AutoSave 并存联动
2. macOS：`swift build` 零错误 + 既有 SelfTest 全绿 + 新增功能含
   自测 case（runCase 扩展）
3. Windows：`dotnet build AirLane.slnx` 零 error + `dotnet test`
   不低于基线（口径：tests 三工程 [TestMethod] 合计，展开后计数法
   写明）+ 新增功能含对应测试
4. 残留门禁：品牌/上游痕迹 grep 零新增（词表沿用 0.1 稿口径：
   airsend 豁免 6 处活链、LocalSendDotNet 协议语义名、resw 协议串）
5. 六项在 issue 与本文档双落档，实测记录回写 issue #2

## 留给实施计划核实

- PIN/收藏新字段的 RuntimeConfiguration decode 兼容（沿用
  notificationsEnabled 的 decodeIfPresent 先例，版本号不升；实码
  其余字段 decode 严格+版本校验，直接加字段会炸旧配置）
- 收藏键粒度（fingerprint vs 设备组 key，同名冲突组合并交互
  main.swift:998-1008）
- 角标 view 实现（subview 叠加 vs 重绘模板图）
- Windows 诊断项的健康检查指标集（按 Windows 可探测项对应 7 项
  摘要；组播绑定是否可探测）
- Windows 设置页信任管理落点（新建 Devices 分区 vs 并入现有区）
- 各项文件落点细化（macOS：HTTPTransferServer/FileSender/
  RuntimeConfiguration/AirLaneSettingsView/main.swift 菜单与角标；
  Windows：ReceivePage/SendPage/IncomingTransferCoordinator/
  AppSettingsStore/设置分区）
