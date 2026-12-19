# 信任入口批适配设计（IL4AMN）

日期：2026-12-19 ｜ 状态：评审闭环已过（v2 修订稿，3I/4M 全采纳回写）
归属：Windows 域 ｜ 1.1.0 批（IL4AMN）

## 1. 意图与背景

feature/trust-entry 分支（12-15 开发完成）含 12 笔独有 commit（f51d6c2..282562c，
父链连续，f51d6c2^=6b72917），实现**设备详情页信任开关 + TrustedOnly 拒收托盘
气泡**两功能。挂起原因：其「取消信任连带清对端 PIN」语义与 PIN 件 D3 定案
（Remove 信任仅清信任面、PIN 记忆保留转孤儿）冲突。

勘察实证（2026-12-19，行级锚点见分支 12 笔与 main 4794ac7 对照）：

- 12 笔**不触碰 TrustedDeviceStore 本体**——「连带清 PIN」是 m2b 基线旧
  store 语义的**文案与测试残留**，分支侧实体仅三件：确认窗文案（六语
  `RemoveTrustConfirmBody`）、Dialog doc 注释、守护测试
  `RemoveTrustAlsoClearsTheDevicePin`
- main 4794ac7 上 D3 终态已成：`IsTrusted` 拆分（`TrustedDeviceStore.cs:23`）、
  `Remove` 降级保 PIN（:274-308）、`RemovePin` 独立入口（:318+）、对立守护
  测试 `TrustedDeviceModelSplitTests`（:77-104，:100 断言 GetPin 保留）
- 文本冲突面：仅 `docs/NAMING.md` 一处 add/add（双侧同锚点各自追加）；
  其余 12 笔触面（DeviceDetailsPage/IncomingTransferCoordinator/resw 插入区）
  与 main 演进区域不重叠，3-way 可净套
- 语义冲突面：分支守护测试 `RemoveTrustAlsoClearsTheDevicePin`（:62-74，
  :74 断言 GetPin IsNull）在 main 语义下**必红**，与 ModelSplitTests :100
  正面互斥

## 2. 决策记录

| # | 决策 | 依据 |
|---|---|---|
| 22 | 取消信任**不动 PIN**（对齐 D3 定案，不追加 RemovePin 调用） | D3 已为 1.0 定案；main 已有 RememberedPinPanel 管理面（RememberedPinRowCard），详情页再挂清 PIN 即双入口冗余；本批为适配批不重开产品决策 |
| 23 | 合入方式=**cherry-pick 12 笔**到新分支 `feature/trust-entry-adapt`（自 main 4794ac7 拉），不做整支 rebase | 12 笔父链连续且触面已精确量化；rebase 整支会拖入 83 笔血统噪声（squash 已吸收） |
| 24 | 随批带入的设计稿/计划文档**同批对齐 D3 改写**（非删非补注） | 文档纪律：入库内容只描述终态；D3 口径是终态，历史表述由 git 承载 |

## 3. 适配方案

### 3.1 cherry-pick 序列（12 笔，逐笔 3-way）

```
git checkout feature/trust-entry-adapt   # 自 4794ac7 拉的新分支
git cherry-pick f51d6c2 3a01983 f67034d 3e1cabc db9bc70 \
                 93d988a 3651729 8e93eeb faaf2b0 59cd97e 9461ab0 282562c
```

预期冲突仅一处：**9461ab0 的 NAMING.md add/add**——基线锚点
`NetworkStartFailedGuidance` 后分支追加信任入口三名、main 已追加
`DragDropUacOffGuidance`；解法=两串行并置按节排序。282562c 的 NAMING 行
编辑骑在该解之上。

### 3.2 D3 语义改造（cherry-pick 完成后一笔收口）

**文案层（8 处，六语定稿见下表）**：

1-6. 六语 `windows/src/AirLane.App/Strings/{en-US,zh-CN,ja-JP,ko-KR,fr-FR,
    es-ES}/App.resw` 的 `RemoveTrustConfirmBody` 按下表逐字替换：

| 语 | 定稿文案（{device} 参数化占位） |
|---|---|
| zh-CN | 取消信任“{device}”后，该设备将不再被自动信任。其 PIN 记忆将保留，可在设置的「已记住 PIN 的设备」中管理。 |
| en-US | After removing trust for "{device}", it will no longer be trusted automatically. Its remembered PIN will be kept and can be managed in Settings under "Devices with remembered PIN". |
| ja-JP | 「{device}」の信頼を解除すると、このデバイスは自動的に信頼されなくなります。記憶された PIN は保持され、設定の「PIN を記憶したデバイス」で管理できます。 |
| ko-KR | "{device}" 신뢰를 제거하면 이 기기는 더 이상 자동으로 신뢰되지 않습니다. 저장된 PIN은 유지되며 설정의 "PIN이 저장된 기기"에서 관리할 수 있습니다. |
| fr-FR | Après le retrait de la confiance pour « {device} », il ne sera plus approuvé automatiquement. Son PIN mémorisé sera conservé et pourra être géré dans les paramètres sous « Appareils avec un PIN mémorisé ». |
| es-ES | Al quitar la confianza de «{device}», dejará de considerarse de confianza automáticamente. Su PIN recordado se conservará y podrá gestionarse en la configuración, en «Dispositivos con PIN recordado». |

约束：管理面名称六语逐字对齐 main 既有 `SettingsRememberedPins` 键现值
（「已记住 PIN 的设备」/「Devices with remembered PIN」/「PIN を記憶した
デバイス」/「PIN이 저장된 기기」/「Appareils avec un PIN mémorisé」/
「Dispositivos con PIN recordado」——均已实核）；引号惯例按
`TrustEntryCopyTests.cs:19-21` 注释保真（fr « » 带空格、es «» 无空格、
zh 弯引号）。

7. `RemoveTrustConfirmDialog.cs:15-16` doc 注释改「正文说明 PIN 记忆保留
    与管理入口」。
8. `docs/NAMING.md` 的 `RemoveTrustConfirmDialog` 行描述去「明示连带清 PIN」。

**NAMING.md add/add 冲突解终态**（3.1 冲突的合并顺序）：三新名
（TrustedOnlyRejectionNotifier/IsTrustedOnlyRejection/RemoveTrustConfirmDialog）
与三补录名（BalloonTipService/PeerPinNotice/NotificationGate）归
服务/组件节，`DragDropUacOffGuidance` 居 resw 键节；`282562c` 对
`IsTrustedOnlyRejection` 类型列的行编辑骑行在该解之上，应用后人工复核
该行保持「函数（public static）」形态。

**测试层（3 处）**：

1. `TrustedDeviceTrustEntryTests.RemoveTrustAlsoClearsTheDevicePin`
   （:62-74）：改写为 D3 口径断言——Remove 返回 true、Contains=false、
   **GetPin 保留 "1234"**、记录降级 PIN-only（IsTrusted=false）；方法名改
   `RemoveTrustKeepsRememberedPin` 对齐行为语义。
2. 同文件类注释（:7）改「取消信任降级信任面、保留 PIN 记忆」。
3. `TrustEntryCopyTests` 六语期望字面量表（:42-50）按下表逐字同步
   （含 device 参数代入形态，与 resw 同源对齐）。

**文档层（随批对齐，含计划内嵌文案面）**：

- 设计稿（分支带入的 2026-12-15-trust-entry-design.md）：:47-51 取消信任
  语义段、:122 守护断言描述、:43-44 过时的「设置页行内编辑补配」陈述
  （main 已是 RememberedPinPanel 形态）——三处按 D3/main 终态改写。
- 计划（2026-12-15-trust-entry.md）：:110（内嵌 zh-CN resw 块）、:121
  （六语对照表整行）、:405/:454/:483/:602（内嵌测试代码与 NAMING 行）、
  :134/:582（commit message 模板句）——**计划内所有内嵌
  RemoveTrustConfirmBody 文案面同批按定稿表改写**。

### 3.3 不做的事

- **不改 TrustedDeviceStore 本体**（main 终态即 D3 终态，详情页 Remove
  调用 `DeviceDetailsPage.cs:119` 天然兼容新语义）
- 不追加 `RemovePin` 到详情页（决策 22）
- 不动 IncomingTransferCoordinator 接线（基线两侧一致，原样可套）
- 不做 Mac 域任何改动（信任入口批为 Win 域批）

## 4. 验收

- `dotnet build windows/AirLane.slnx` 0 error；`dotnet test
  windows/tests/AirLane.App.WinUI.Tests/AirLane.App.WinUI.Tests.csproj`
  全绿（精确路径——windows/ 根有两个 slnx，dotnet 自动发现有歧义）
- 改写后的 TrustedDeviceTrustEntryTests 与 main 既有
  TrustedDeviceModelSplitTests **双守护并存全绿**
- 语义残留 grep（扫面=3.2 改造触碰文件+分支带入文件集，**排除**
  main 既有正确反向断言形态如 TrustedDevicePinDpapiTests:201
  「不被…连带清除」）：旧关键词族「连带清 PIN／一并清除／removed
  as well／合わせて削除／함께 삭제／également supprimé／también se
  eliminará」零命中（六语全覆盖）
- 手册冒烟（Win 席执行）两条：
  1. 详情页信任开关三态（未信任→信任→取消信任）+取消信任后 PIN 记忆
     仍在（设置-已记住 PIN 的设备可见该行）
  2. 拒收气泡链：TrustedOnly 档+非信任设备发起→托盘气泡出现→同设备
     同会话再拒静默→详情页加信任→重发直收
- 协调席 delta 亲核：12 笔 cherry-pick 结果与 3.2 改造清单逐项对表

## 5. 实施边界

触碰：上述 8 文案+3 测试+2 文档+NAMING 冲突解，全部在
`feature/trust-entry-adapt` 分支；分支推 Gitee 待协调席评审。

不做：store 本体/双端语义回改/IL4AMN 范围外功能。

## 6. 来源锚

- 勘察报告（2026-12-19，行级锚点全量见 IL4AMN 节点）
- D3 定案：docs/superpowers/specs/2026-12-15-peer-pin-memory-design.md 决策 19
- main D3 守护：windows/tests/AirLane.App.WinUI.Tests/Devices/
  TrustedDeviceModelSplitTests.cs:77-104

## 7. 评审处置记录（2026-12-19）

评审结论：修订后定稿（0 Critical / 3 Important / 4 Minor，全采纳）。

| 项 | 处置 |
|---|---|
| I-1 计划文档锚点漏 :110/:121 | 采纳→文档层补两锚点+「计划内所有内嵌文案面同批改写」声明 |
| I-2 六语文案未定稿+管理面名称漂移 | 采纳→3.2 六语定稿表+SettingsRememberedPins 键值六语对齐+引号惯例约束 |
| I-3 验收 grep 必然误报（main 反向断言含「连带清除」） | 采纳→grep 扫面限定改造文件集+显式排除反向断言形态 |
| M-1 grep 缺四语关键词 | 采纳→六语关键词族全列 |
| M-2 拒收气泡无冒烟 | 采纳→验收补冒烟第 2 条（TrustedOnly 全链） |
| M-3 dotnet 命令 slnx 歧义 | 采纳→精确路径（windows/AirLane.slnx+测试 csproj） |
| M-4 NAMING 合并终态未定 | 采纳→3.2 补终态顺序+282562c 骑行复核提示 |

评审实证背书（Strengths 摘要）：12 笔触面 16 文件+1220/-2 独立复核成立；
main/分支锚点全命中；cherry-pick 冲突预判完整（六语 resw 插入区与 main
演进区不重叠全净套）；Notifier 四依赖签名一致；决策 22/23 与 main 现状
一致；双守护测试 DoNotParallelize 串行安全。
