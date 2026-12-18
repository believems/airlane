# 对端 PIN 设备级记忆设计（IL2XN1）

日期：2026-12-15 ｜ 状态：评审闭环已过（v2 修订稿，评审 1C/6I/8M 全采纳回写）
归属：Mac 发送侧 ｜ 1.0 必做（BOSS 定档「都在 1.0 做，不留遗留」）

## 1. 背景与问题

发送侧对端 PIN 现状无记忆：

- 401 弹窗 `requestPeerPin`（`main.swift:3003`）每次即弃，无任何存储
- 单目标 `.prompt`（弹窗重试一次）、多目标 `.failFast`（不弹直接失败，
  `main.swift:3390` `sendToSelectedGroups`）
- 剪贴板同步同管道：自动（`main.swift:3990/4030`）与手动（`main.swift:
  4872/4918`）都调 `sendToSelectedGroups` 且 source 值相同（`.clipboard` /
  `.clipboardImage`）——**按 source 无法区分手动/自动**，自动链路单目标
  时同样走 `.prompt` 弹模态（`onPinRequired` 挂接 `main.swift:4351-4353`）
- 截图自动同步（`handleNewScreenshot`，`main.swift:4065`）走
  `sendFilesWithFallback` 默认 `.prompt`——同为无人值守链路，同病

结论：对端开 PIN 时，手动剪贴板发送每次弹窗（不可用级体验），自动剪贴板
同步与自动截图同步弹模态或挂死（完全不可用）。

## 2. 决策记录

| # | 决策 | 日期 | 备注 |
|---|---|---|---|
| 18 | 对端 PIN 按设备指纹存 Keychain，设备级记忆进 1.0 | 2026-12-15 | BOSS 拍板「设备级记忆」 |
| 19 | 已记 PIN 的修改路径 = 401 自动作废重记 + 手动清除；**不做明文编辑面** | 2026-12-15 | 删了重记走同一弹窗交互，少一个 PIN 明文暴露面 |
| 20 | 无人值守自动链路（剪贴板文本/图片/截图）禁模态弹窗 | 2026-12-15 | 无记忆时静默失败+单次去抖通知 |
| 21 | `PinPromptPolicy` 新增 `.silent` 档：401 时先作废记忆、不回调 `onPinRequired`、抛 `pinRejected`；`sendToSelectedGroups` 增策略入参，自动调用点（剪贴板/截图）显式传 `.silent`，手动路径维持 `.prompt` 不变 | 2026-12-15 | 评审 C1/I5 修订：source 枚举无法区分，须显式策略入参 |

## 3. 存储

新组件 `PeerPinStore`，放 `AirLaneRuntimeCore`（对齐 `PinSecretStore.swift`
形态：public actor + service 参数化 init + InMemory 实现带失败注入与写
计数钩子供测试）：

- Keychain `kSecClassGenericPassword`，service `airlane.peer-pin.v1`
  （与自身 PIN 的 service 隔离），account = 对端设备指纹（归一化小写 hex，
  与 `DiscoveryIdentity.fingerprintsMatch` 同一归一化形态）
- API：`loadPin(fingerprint:) / savePin(fingerprint:, pin:) /
  deletePin(fingerprint:) / listPinnedFingerprints() / storageAvailable`
- `savePin(nil)` = 删除（对齐自身 PIN 语义）；幂等：删不存在的键不报错
- `storageAvailable` 语义：`listPinnedFingerprints()` 探针调用，返回
  false 仅当 Keychain 操作抛错（errSecInteractionNotAllowed 锁屏态 /
  errSecAuthFailed ACL / 其他统一归不可用）；不可用时记忆功能整体降级
  ——手动链路回到现状弹窗（无记住勾选），自动链路回到静默失败；
  Trusted Devices 页显示存储不可用状态行（对齐 `AirLaneReceiverPinStatus`
  三态先例）
- 生命周期：PeerPinStore 装配在 **App 级单例**（不随网络栈重建销毁）；
  FileSender 每次 `restartNetworkingStack` 重建（`main.swift:4341-4353`），
  须在重建后随 `setOnPinRequired` 同点位逐次注入 store 引用

**安全纪律**：PIN 值永不入日志（FileLogger/logTransfer）、console activity、
设置快照、传输历史、通知正文、issue；管理面只显示「已记住」状态与设备
别名，不显示 PIN 值。

## 4. 链路行为矩阵

| 场景 | 无记忆 | 有记忆 | 记忆失效（带记忆 PIN 发送仍 401） |
|---|---|---|---|
| 手动单发（.prompt） | 401 → 弹窗（记住勾选默认勾）→ 存 | 首发即带 `?pin=` | 自动作废记忆 → 弹窗重记（新值替换）；用户点 Cancel 则记忆保持空，下次发送回到无记忆流程再弹窗（无需回滚作废——决策 19 收敛态） |
| 群发（.failFast） | 现状不弹不变 | 各目标首发即带各自记忆 PIN | **无条件作废记忆**（先于策略 guard 执行）→ 该台按 pin_rejected 收口，不弹窗 |
| 自动剪贴板同步（.silent） | 静默失败 + 单次去抖通知 | 首发即带记忆 PIN | 无条件作废记忆 → 静默失败 + 单次去抖通知 |
| 自动截图同步（.silent） | 同上 | 同上 | 同上 |
| 信任设备 | PIN 与信任（指纹层）独立叠加，互不影响 | 同左 | 同左 |

### 4.1 注入与 401 分流语义（评审 I1/I2 修订）

注入点与 401 处理各归其位，单一顺序语义：

```
performDirectTransfer（FileSender.swift:553 起，构建首次请求处）:
    pin = peerPinStore?.loadPin(device.fingerprint)   // 发出前查记忆
    if pin != nil { requestURL 带 ?pin= }             // 仅记忆命中才带

401 到达（FileSender.swift:569 起的 401 分支）:
    peerPinStore?.deletePin(device.fingerprint)       // ① 无条件先作废（先于策略 guard）
    switch context.pinPolicy {
    case .prompt:                                     // ② 手动单发：弹窗重记
        (pin, remember) = onPinRequired(alias, fingerprint)
        if pin != nil {
            request 带 ?pin= 重试一次
            if 重试成功 && remember { store.savePin(fingerprint, pin) }
        } else { throw pinRejected }                  // Cancel
    case .failFast, .silent:                          // ③ 群发/自动：不弹
        throw pinRejected
    }
```

- `resolvePeerPin`（定义 `FileSender.swift:644-653`，`574` 为调用点）承载
  弹窗重记逻辑；**401 处不再做记忆注入**（首发已带，401 即记忆已证伪）
- 对端关 PIN 后记忆仍在：首发带 `?pin=`，LocalSend 服务端关 PIN 时忽略
  该参数（ai-spec/protocol.md 核实），无害

### 4.2 弹窗改动

`requestPeerPin`（`main.swift:3003`）：

- 签名扩展：入参带指纹，返回 `(pin, remember)` 二元组（`onPinRequired`
  契约同步改 `(alias, fingerprint) async -> (String?, Bool)`，
  `FileSender.swift:137/174`）
- 新增「Remember this device」复选（默认勾）；重记场景文案注明「输入将
  替换该设备已记住的 PIN」
- 保存动作归属 FileSender 侧（经 store 保存），弹窗只回值——UI 层不碰
  Keychain

### 4.3 去抖通知（评审 I4 修订：新建，非复用）

NotificationService 现无任何节流/去抖（已核实零命中），新建：

- App 级字典 `[归一化指纹: 最近通知时间]`（内存态，不进快照不进配置）
- 键 = 归一化指纹（不含别名防撞名误判）；同键会话内只发一次
- 重置条件：该设备任一发送成功后清除该键（下次失败可再提醒一次）
- 通知文案归 ClipboardSync 分类（走分类闸 + 母闸，两者关则不发）；
  文案「X requires a PIN. Send manually once to remember it.」
- 触发点：自动路径（.silent）批次结果消费处（`main.swift:3991-3999`
  现仅 logTransfer 的 switch 处扩展）与截图链路失败收口处

## 5. 管理面（设置窗 Trusted Devices 页）

- Trusted Devices 页（`.settingsTrustedDevices`，`AirLaneSettingsView.swift:
  1227-1258`）新增分区「Remembered PINs」：列表行 = 设备别名 + 指纹短缀
  （前 8 位）+ 行内「Clear」操作（对齐 `revokeTrustedPeer` 行内撤销形态，
  `1241`）
- 不显示 PIN 值；设备已消失（指纹不在当前 peers）仍可清除（键直接删）；
  孤儿条目（对端重装产生新旧两条并存）在列表中 dim 显示并标注「offline
  peer」，不做自动清理（用户自行 Clear）
- Keychain 不可用时显示状态行（禁列清单）
- 新 UI 文案（Remember this device / Remembered PINs / 通知文案）同步补
  双语键与 zh-Hans.lproj 落点（AirLaneMenuLocalizationTests 测试族覆盖）

## 6. Win 端对齐

**双端都进 1.0**（决策 18 不限平台；BOSS 已令小T 对齐勘察）：Mac 件先行
实施；Win 侧对齐设计（小T 勘察+对齐稿在途）随后接力实施，双端完成前
不发版。活体验证分两段：

- 段一（Mac 件完成后即可）：Mac→Win 单向——对端（Win，D7 设备级 PIN
  开）场景验证 Mac 记忆六判据
- 段二（Win 件完成后）：双向剪贴板同步自动走通

## 7. 测试计划（评审 I3 修订：两层落点）

**层一 AirLaneRuntimeCoreSelfTests**（PeerPinStore 单测，RuntimeCore
依赖内可编译）：

- 存/取/删幂等、savePin(nil) 删除语义、指纹归一化与 fingerprintsMatch
  同形态
- InMemory 失败注入降级、storageAvailable 探针
- 真 Keychain 轮测挂 `AIRLANE_RUN_KEYCHAIN_TESTS=1` 门控（对齐
  RuntimeCoreSelfTests 现有真 Keychain 先例）

**层二 app SelfTestRunner loopback**（FileSender 链路，`main.swift:7056`
PIN_CORRECT_RETRY 骨架处扩展）：

- 记忆命中首发即带 `?pin=`（请求 URL 断言）
- 401 无条件作废：failFast/silent 401 后 `listPinnedFingerprints` 不再
  含该指纹
- 手动单发重记路径：记住勾选勾/不勾两分支（勾=存储、不勾=不存）
- Cancel 收敛：记忆保持空
- silent 401 不回调 onPinRequired（断言零弹窗调用）
- 群发（MultiTargetSendCoordinator，Tests 骨架）带记忆 PIN、无记忆
  failFast 现状不回归
- 去抖矩阵：同设备两次只发一次 / 异设备各一次 / 分类闸关不发 /
  母闸关不发 / 成功后重置可再提醒

## 8. 实施边界

触碰：`AirLaneRuntimeCore/PeerPinStore.swift`（新）+ RuntimeCoreSelfTests、
`Service/FileSender.swift`（PinPromptPolicy 增 `.silent`、首发注入、401
作废+分流、onPinRequired 契约）、`main.swift`（requestPeerPin 弹窗勾选、
PeerPinStore App 级装配+重建注入、自动调用点传 .silent、去抖通知、
SelfTestRunner 扩用例）、`UI/AirLaneSettingsView.swift` + 快照 +
actions（Trusted Devices 分区）、`AirLaneLocalization`/zh-Hans.lproj。

不做：PIN 明文编辑/显示、跨设备 PIN 同步、孤儿自动清理、Win 侧实现
（小T 对齐件接力，双端完成前不发版）。

## 9. 评审处置记录（2026-12-15）

评审结论：修订后定稿（1 Critical / 6 Important / 8 Minor）。

| 项 | 处置 |
|---|---|
| C1 自动链路静默派发无实现路径 | 采纳→决策 21 + §4.1 伪代码 |
| I1 首发注入与 401 分流矛盾 | 采纳→§4.1 单一顺序语义 |
| I2 failFast 下作废不发生 | 采纳→作废先于策略 guard 无条件执行 + 层二用例 |
| I3 测试落点错位 | 采纳→§7 两层落点重写 |
| I4 节流先例不存在 | 采纳→§4.3 新建去抖（键/范围/重置全定义） |
| I5 截图链路遗漏 | 采纳→矩阵与决策 21 纳入截图链路 |
| I6 范围张力与活体矛盾 | 采纳→§6 双端都进 1.0、活体分两段（呈 BOSS 确认） |
| M1-M8 | 全采纳→§3 storageAvailable 语义/生命周期、§4.1 签名、§4.1 关 PIN 说明、§5 孤儿 dim、§5 本地化、§4.1 行号、§4 Cancel 收敛态 |
