# 对端 PIN 设备级记忆 · Win 侧对齐设计（IL2XN1 关联）

## 意图与基线

Mac 侧已定「对端 PIN 设备级记忆」（Gitee issue folowind/airlane IL2XN1，BOSS 裁决进 1.0）：
发送方对 401 的 PIN 输入每次即弃无记忆 → 对端开 PIN 时无人值守链路（自动剪贴板同步）
完全不可用。Win 侧对齐同款语义。

**基线声明**：本稿现状核实（file:line）基于 `feature/m2b-windows`（D7 设备级 PIN／DPAPI／
UseSendTransfer／AutoClipboardSync 所在；main 上 D7 面不存在）。doc 分支按任务书自 main 拉出
（纯文档）；**实施基线 = m2b 合入 main 之后**，实施分支届时自 m2b 血统拉出。本稿只勘察+设计，
不动实现代码。

**定案摘要**（IL2XZX 一轮四裁定 + 二轮评审处置，Mac 席裁定、BOSS 认按技术最优）：
①401 弹窗加「记住此设备」勾选默认勾、**重试成功才存**；②带记忆 401 **先作废再分流、当次会话
立即重弹重记**；③PIN 记忆解耦信任 = **模型拆分**（信任标记字段，非去门控直通，C1 安全级）；
④群发不逐台弹（批汇总单次通知）；⑤CLI 补 GetPin 回退、无记忆 401 报错禁弹窗；⑥托盘第二 401
输入面同加记住勾选；⑦去抖补成功后重置。详见第三节定案记录。

## 一、Win 侧现状核实（file:line 均对 m2b）

1. **401 处理**：`Pages/Send/UseSendTransfer.cs:280-324`。手动前台 401 且
   `string.IsNullOrEmpty(TrustedDeviceStore.GetPin(fp))`（:281）才弹会话级 PIN 窗
   （`OutgoingPinPrompt`）；输入值仅作会话 pin 重试（:313 `SubmitSessionAsync(..., enteredPin, ...)`），
   **不写设备记忆**。全仓 `SetPin` 唯一写入点 = 设置页
   `Pages/Settings/ReceiveSettingsSection.cs:238`。**带记忆 PIN 仍 401** 时 :281 条件不成立
   → 不弹窗、直接失败终态（:352），无作废无重记。
2. **自动剪贴板同步**：`Services/Automation/AutoClipboardSync.cs:26,261,293-302`。
   `_getDevicePin = TrustedDeviceStore.GetPin` 带保存值直通（注入 :261）；401 →
   `PeerPinNotice.NotifyOnce(..., savedPinRejected: devicePin is not null)`（:302）静默+10 分钟
   节流通知，**无模态弹窗**；**无成功后重置**（去抖键不因发送成功清除）。截图同步同构
   （`AutoScreenshotSync`）。
3. **DPAPI 存储**：`Services/Devices/TrustedDeviceStore.cs`。`TrustedDevice.Pin` 按指纹 DPAPI
   密封（`DpapiPinCipher`，entropy 固定应用级），落盘 `trusted-devices.json`。**可复用同构**；
   但 **PIN 寄居信任**：`SetPin` 对未信任指纹直接 return（:127-128），`Remove` 整条删连带清 PIN。
4. **出站点全景**：单一漏斗 `LocalSendDotNet.Core/LocalSendNode.cs:516`
   `_client.PrepareUploadAsync(endpoint, fp, dto, options.Pin, token)`。每设备 pin 注入点**四处**：
   `UseSendTransfer.cs:86`（`pin ?? GetPin(fp)`）、`TrayFlyoutPanel.cs:590`、
   `AutoClipboardSync.cs:26/261`、`AutoScreenshotSync.cs:28`。入口=手动单发／群发／拖拽／系统分享／
   托盘快捷／剪贴板同步／截图同步／CLI，全部汇聚此漏斗（无第二 prepare 调用点）。
5. **信任谓词消费面（C1 安全级依据）**：`TrustedDeviceStore.Contains` = **记录存在性**
   （`TrustedDeviceStore.cs:89-93`），被三处消费——TrustedOnly 接收裁决
   （`IncomingTransferCoordinator.cs:43`）、截图自动发送信任闸（`AutoScreenshotSync.cs:27`）、
   信任徽标（`IncomingTransferOverlay.cs:42`）。**若仅去 SetPin 门控而不拆模型**，对未信任指纹存
   PIN 即产生记录 → Contains=true → TrustedOnly 自动接收未信任设备文件、截图自动发未信任设备
   = 安全旁路。故解耦必须模型拆分（见 D3）。
6. **CLI 与托盘第二输入面**：`CliTransfers.cs:18-20` CLI send 仅取 `--pin` 参数、**无 GetPin 回退**；
   托盘拖放 `TransferPinDialog`（`TrayFlyoutPanel.cs:590-636`）是**第二个 401 输入面**（现无记住勾选）。

## 二、六条对齐语义逐条对齐（WinUI 3 形态；Mac §4 实为 5 场景矩阵，本稿按六条对齐语义组织）

1. **存储（D3/C1：模型拆分，同文件两独立面）**：复用 `TrustedDeviceStore.Pin` DPAPI 同构
   （按指纹索引、密封落盘）。解耦=**模型拆分**而非去门控直通：
   a. `TrustedDevice` 增信任标记字段（`IsTrusted` bool 或 `TrustedAt` 可空语义）；
   b. 信任谓词（`Contains`/`Entries`/信任列表过滤/TrustedOnly 接收裁决/截图信任闸）**全部改判该标记**；
   c. `SetPin` 允许任意指纹写 PIN 面（PIN-only 记录 `IsTrusted=false`）；
   d. `Remove` 信任仅清信任标记、不清 PIN 面；
   e. 存量 `trusted-devices.json` 迁移：既有记录默认 `IsTrusted=true`；
   f. 回归测试断言：PIN-only 记录不翻转任何信任谓词。
   不跨端互读不迁移（PIN 是本端记忆非同步物）。
2. **有记忆即带**：现状已满足（`pin ?? GetPin`）。保持仅当 `GetPin` 非空才带 `?pin=`。
   **CLI 补回退（I2）**：`SendOptions.Pin` 为空时补 `GetPin(fp)` 回退（带记忆直通）；无记忆 401
   **直接报错**（脚本入口禁交互弹窗）。**群发注入链（M4）**：批次 `:526` 传 `pin:null` 依赖
   `:86` 的 `pin ?? GetPin` 回退实现带记忆直通，实施时勿误伤该依赖。
3. **无记忆**：
   - 手动单发 401 → `OutgoingPinPrompt` 加「记住此设备」CheckBox（默认勾）；提交带输入 PIN 重试，
     **重试 2xx 成功才** `SetPin(fp, enteredPin)` 落库（D1 成功才存）；重试仍 401 **不入库**、
     **当次会话立即重弹重输**（M1：:281 守卫在重试会话内即成立，非「下次手动单发」）。
     落点精确（M2）：弹窗提交回调闭包内 / `ResolveRetryAsync` 挂点 `:408-411` 的成功终态处 SetPin，
     非泛指「成功终态分支」。`OutgoingPinPrompt` 契约扩展：`Action<string>` → 携 remember 位
     （`OutgoingTransferViewState.cs:56-59`）。
   - 群发：**不逐台弹**（D2：禁模态+禁重复通知，形态各端原生）。`allowPinPrompt:false`；带记忆直通
     （依赖 :86 回退，见 M4）；无记忆／被拒台静默计入批汇总首因 + 单次批通知，去掉群发 pinGate 逐台弹窗。
   - 自动剪贴板／截图：静默失败 + `PeerPinNotice` 去抖通知，**禁模态**；**补成功后重置（I3）**：
     `AutoClipboardSync.cs:286` Completed 分支与 `AutoScreenshotSync` 成功分支调用新增 `Reset` 方法
     清除该设备去抖键；键归一化与 `TrustedDeviceStore.Normalize`（ToUpperInvariant）同族。
   - 托盘拖放（I6）：`TransferPinDialog`（`TrayFlyoutPanel.cs:590-636`）加「记住此设备」勾选
     （同 D1 成功才存语义），消除第二套语义。
   - CLI（I2）：无记忆 401 直接报错，禁交互弹窗。
4. **失效自愈（I1：先作废再分流、当次重记）**：带记忆 PIN 发送仍 401（`PinRequired.InvalidPin` 且
   `GetPin` 非空）→ **作废动作置于 `UseSendTransfer.cs:280` 弹窗守卫之前**（先作废再分流，与 Mac
   §4.1 同序）→ 带 PIN 被拒的**当次交互内直接弹窗重记**（重记文案补「输入将替换该设备已记住的 PIN」）。
   **连带修复**：两处引导文案条件（`:399` 单发 / `:580` 批汇总）现以 `GetPin(...) is not null` 判
   「保存值被拒」——作废前置后 GetPin 已空、引导静默消失；改为**作废前捕获局部变量
   `hadSavedPin = GetPin(fp) is not null`**，两处改判该变量。自动链路作废 + 静默节流通知（不弹窗）。
5. **管理面（D4 清除-only + I5 三件）**：设置页「已记住 PIN 的设备」列表（独立于信任列表），只显示
   「已记住」状态（别名+指纹短缀），行内仅「清除」（`SetPin(fp,null)`），**PIN 值永不显示**；设值唯一
   入口=401 弹窗记住勾选。I5 三件：①孤儿条目（设备离线/不在发现列表）dim + 「offline peer」标注；
   ②存储不可用状态行——现 `IsPinUnreadable` 内联提示（`ReceiveSettingsSection.cs:225-229`）在
   PinEditor 收敛后迁至管理面列表顶部状态行呈现（解密失败设备行内标「需重记」）；③指纹短缀按各端
   原生惯例（Win 维持现有 12 位、Mac 8 位，不强求同数）。
6. **安全纪律**：PIN 值永不入日志/通知/设置快照/传输历史/issue。现状 D7 已守（诊断只带别名+指纹）；
   新增面（记住勾选/作废/管理列表/CLI 报错）沿用同纪律：通知与报错文案只提设备名不提值；快照/历史不携 pin。

## 三、定案记录（IL2XZX 一轮四裁定 + 二轮评审处置）

- **D1 记住写入时机 = 成功才存（改板）**。重试 2xx 成功才 SetPin；重试仍 401 不入库、当次会话立即
  重弹（M1）。落点=弹窗提交回调闭包 / `ResolveRetryAsync` `:408-411` 成功终态（M2 精确化）。
  依据：记忆库只存被对端验证过的值。原「提交即存」作废。
- **D2 群发被拒台通知 = 双端契约统一（禁模态+禁重复通知），形态各端原生**。Win 批汇总首因+单次通知；
  Mac 批次结果+活动记录。语义对齐即合规。
- **D3 解耦存储 = 模型拆分（C1 安全级修订，替代一轮「去门控」表述）**。最终规格：
  a. `TrustedDevice` 增信任标记字段（`IsTrusted` bool 或 `TrustedAt` 可空语义）；
  b. 信任谓词（`Contains`/`Entries`/信任列表过滤/TrustedOnly 接收裁决/截图信任闸）全部改判该标记；
  c. `SetPin` 允许任意指纹写 PIN 面（PIN-only 记录 `IsTrusted=false`）；
  d. `Remove` 信任仅清信任标记、不清 PIN 面；
  e. 存量 `trusted-devices.json` 迁移既有记录默认 `IsTrusted=true`；
  f. 回归断言 PIN-only 记录不翻转任何信任谓词。
  依据：`Contains`=记录存在性（:89-93）被三处消费（Coordinator:43/ScreenshotSync:27/Overlay:42），
  去门控直通会致 TrustedOnly 自动接收未信任设备=安全旁路。同文件两独立面、不跨端互读不迁移。
- **D4 管理面 = 双端统一清除-only**（+I5 孤儿 dim/存储不可用状态行/短缀各端原生）。
- **I1 重记时机**：作废前置 :280 守卫之前、当次重记；`hadSavedPin` 局部变量修复 :399/:580 引导条件。
- **I2 CLI**：`SendOptions.Pin` 空补 GetPin 回退；无记忆 401 报错禁弹窗；注入点清单四处。
- **I3 去抖**：补成功后 Reset（Clipboard:286/Screenshot 成功分支）；键归一化同 Normalize 族。
- **I6 托盘**：TransferPinDialog 加记住勾选（同 D1）。

## 四、测试计划

- 单测·存储/信任谓词（D3/C1）：`SetPin` 任意指纹可存（PIN-only `IsTrusted=false`）；`Remove` 信任仅清
  标记不清 PIN；存量迁移默认 `IsTrusted=true`；**PIN-only 记录不翻转 `Contains`/信任列表过滤/
  TrustedOnly 接收裁决/截图信任闸**（覆盖 Coordinator:43 与 ScreenshotSync:27 两消费点）。
- 单测·记住/作废（D1/I1）：记住勾选=重试 2xx 成功后才 SetPin 断言；重试仍 401 不落库（GetPin 保持空／
  旧值不被错值覆盖）；**同 401 重记时机断言**（作废先于 :280 守卫、当次弹窗）；`hadSavedPin` 引导条件
  （:399/:580 改判局部变量）用例；**Cancel 收敛案**（取消弹窗记忆保持空）。
- 单测·去抖矩阵五案（I3）：同设备两次只发一次／异设备各一次／分类闸关不发／母闸关不发／
  **成功后重置可再提醒**。
- 单测·CLI（I2）：Pin 空补 GetPin 回退带记忆直通；无记忆 401 报错不弹窗。
- 资源键六语：记住勾选／重记替换提示／管理面清除／孤儿 offline 标注／存储不可用状态行／批汇总被拒
  首因／CLI 报错（PortCopyTests 同式）。
- 集成/冒烟：对端开 PIN → 手动单发 401 勾记住→重试成功→二次发送自动带 pin 免弹；勾记住但输错→
  重试 401 不入库→**当次会话立即重弹**；改对端 PIN → 带记忆 401 先作废→当次重记（文案含替换提示）；
  自动剪贴板对未记忆设备静默+单次通知不弹窗、成功后重置可再提醒；群发混合不逐台弹、批汇总单次通知；
  托盘拖放 401 勾记住成功才存；CLI 带记忆直通/无记忆报错；管理面仅别名+短缀+清除、孤儿 dim、无值回显。
- 安全断言：日志/通知/快照/历史/CLI 报错 grep 无 pin 值。

## 五、实施边界（M2）

触碰文件清单：`TrustedDeviceStore.cs`（模型拆分/迁移/谓词）、`UseSendTransfer.cs`（记住/作废前置/
hadSavedPin/ResolveRetryAsync 挂点）、`OutgoingTransferViewState.cs:56-59`（OutgoingPinPrompt 携
remember 位）、`TrayFlyoutPanel.cs:590-636`（托盘记住勾选）、`AutoClipboardSync.cs`（Reset/注入）、
`AutoScreenshotSync.cs`（Reset/信任闸改判标记）、`IncomingTransferCoordinator.cs:43` 与
`IncomingTransferOverlay.cs:42`（谓词改判标记）、`CliTransfers.cs:18-20`（GetPin 回退/报错）、
`ReceiveSettingsSection.cs`（管理面收敛/状态行）、`PeerPinNotice.cs`（Reset/归一化）、resw 六语、测试工程。
实施基线 = m2b 合入 main 之后；双端完成前不发版。

## 六、红线复核

本稿仅勘察+设计；未改任何实现代码；doc 分支不合 main；实施基线 = m2b 合入 main 之后。
