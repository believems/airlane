# PIN 秘密存储对齐（双端）设计稿

日期：2026-12-13
状态：已评审修订版（评审闭环完成；五项裁决 BOSS 2026-12-13 拍板，裁决记录见 §9）
范围：macOS 域 + Windows 域 + 协议面边界说明（不改协议行为）

## 0. 定档与结论速览

PIN 是秘密，落盘必须加密；信任指纹、收藏、历史等不是秘密，保持明文。

- macOS：接收 PIN 从 `runtime-config.json` 明文迁移到 Keychain（Security 框架
  SecItem generic password）；`pinEnabled` 开关留在配置面。
- Windows：`TrustedDevice.Pin`（trusted-devices.json）与 `ReceivePin`
  （settings.json，macOS 接收 PIN 的对称面）用 DPAPI
  （CryptProtectData/CryptUnprotectData）加密落盘（ReceivePin 纳入为已定
  裁决，见 §9 裁决记录 1）；开关（`ReceivePinEnabled`）留在配置面。
- 存储加密不改变传输行为：`?pin=` 在 HTTPS 会话内传输（TLS 已护），Web
  Share 面的 PIN 在明文 HTTP 上过线——该传输面现状独立存在，本设计不改，
  边界见 §2.4。
- 双端旧明文档一次性迁移（幂等），解密/读取失败按「未配置」口径处理并显式
  提示（不静默降安全），操作日志与文案不落秘密值。

## 1. 现状锚点

锚点基于 feature/m2b-macos@9375ce9 与 gitee/feature/m2b-windows@9fd26c9；双端
锚点行号经 `git show` 对两提交逐文件实测。

### 1.1 macOS 现状

接收 PIN（落盘明文，本设计主体）：

| 面 | 锚点 | 现状 |
|---|---|---|
| 字段 | `macos/Sources/AirLaneRuntimeCore/RuntimeConfiguration.swift:161-162` | `pinEnabled: Bool` + `pinCode: String` 同文件明文 |
| 解码 | `RuntimeConfiguration.swift:239-240` | `decodeIfPresent` 容缺省（旧档无键默认空） |
| 归一 | `RuntimeConfiguration.swift:256,306-307` | `normalized()` 去首尾空白 |
| 持久化 | `RuntimeConfiguration.swift:343-410` | `RuntimeConfigurationStore` actor；文件 `~/Library/Application Support/AirLane/runtime-config.json`（:358-362）；原子写 + 文件 0o600 / 目录 0o700（:392-400） |
| 损坏备份 | `RuntimeConfiguration.swift:379-389,402-409` | 解析失败整档挪 `runtime-config.corrupt-<stamp>.json`——明文 PIN 随档残留 |
| 写入 | `main.swift:5060-5064`（setPinEnabled）、`:5066-5070`（applyPinCode）、`:5075-5088`（showSetPinDialog，NSSecureTextField） | 经 `persistRuntimeConfiguration` 串行 Task 链（`:2340-2358`） |
| 读取（闸） | `main.swift:2695-2699`（shouldAdmitIncomingPin）← `:3859-3862`（setOnPinValidation） | 服务端从 `request.queryParams["pin"]` 取提交值比对，错/缺 401（`Service/HTTPTransferServer.swift:1053-1063`） |
| 设置页 | `UI/AirLaneSettingsView.swift:1014-1021`（开关）、`:1027-1035`（Set PIN 命令行） | 值不渲染；快照 `pinCode` 字段（`main.swift:900-901` → `UI/AirLaneSettingsWindowController.swift:163-164`）仅携带未展示 |
| 空码语义 | `main.swift:2691-2694` 注释 | 启用但空码＝闸开（防锁死），UI 先引导设码 |

发送侧（无落盘，非本设计主体）：对端 401 时弹 `requestPeerPin`（`main.swift:2796-2810`）单次输入重试（`Service/FileSender.swift:134-136`），无设备级 PIN 记忆——与 Windows `TrustedDevice.Pin` 不对称，见 §5。

Web Share PIN（无落盘）：`main.swift:93` `webSharePin` 内存变量（`:4867-4889` 设置），`Service/WebShare/WebShareService.swift:116` 内存态，重启失效；浏览器侧 prompt 输入（`WebShareHtml.swift:46-48,140-141`）。本设计不迁移（无落盘面），见 §2.4。

Keychain 既有面：**零**。全仓 `SecItem`/`kSecClass` 无命中；`Security` 框架仅
用于 `SecPKCS12Import`（`AirLaneRuntimeCore/OutboundClientIdentity.swift:3,32`、
`Service/HTTPTransferServer.swift:1808`）——p12 内存导入做 TLS 客户端身份，
证书本体落盘 `Application Support/AirLane/certificate.p12`
（`Service/CertificateManager.swift:26`），不进 Keychain。本设计是仓内
Keychain 存储首个使用面。

签名身份：`macos/build.sh:26-84` 三路解析——`SIGNING_IDENTITY` 显式指定、
钥匙串内 `Apple Development:…`（首选）、`AirLane Development` 自签（稳定命名
身份）、ad-hoc `-` 兜底。与 Keychain ACL 的关系见 §4.5。

测试缝：SwiftPM `executableTarget` 自制 SelfTests（`macos/Package.swift`）；
`Tests/AirLaneRuntimeCoreSelfTests/main.swift:639-653` 已覆盖 PIN 容缺省 +
round-trip + trim；`RuntimeConfigurationStore.init(fileURL:)` 支持测试重定向。

操作日志：`logUserAction(name)`（`main.swift:763`）动作串无参数；PIN 设置/
开关动作当前不记日志（§6 补契约）。

本地化：zh-en 双语表（`UI/AirLaneLocalization.swift`，PIN 相关键
`:284-287,507-573`）。

### 1.2 Windows 现状

设备级发送 PIN（trusted-devices.json 明文）：

| 面 | 锚点 | 现状 |
|---|---|---|
| 记录 | `windows/src/AirLane.App/Services/Devices/TrustedDeviceStore.cs:7-15` | `TrustedDevice(Fingerprint, Alias, DeviceType?, Pin?)`，Pin 值明文（源码注释以「明文与信任关系同域」为设计立场——本设计稿取代该立场：PIN 是秘密，加密落盘） |
| 文件 | `TrustedDeviceStore.cs:24-26` | `AppPlatform.DataDirectory/trusted-devices.json`（打包=ApplicationData LocalFolder，未打包=GetForUnpackaged，`Services/Platform/AppPlatform.cs:92-99`） |
| 查询 | `TrustedDeviceStore.cs:84-90`（GetPin） | 指纹大小写不敏感归一；空白视同未配置 |
| 写入 | `TrustedDeviceStore.cs:99-120`（SetPin） | 缓存/修订号即时生效；落盘 500ms 尾随防抖（`PinFlushDelay`，:49）合并击键级写盘；`ProcessExit` 兜底 flush（:52-55）；静默不触发 `Changed`（不打断行内输入） |
| 读失败 | `TrustedDeviceStore.cs:229-248` | JSON/IO/权限异常 → 诊断上报 + 空表 |
| 保存 | `TrustedDeviceStore.cs:251-256` | source-gen JSON + `AtomicFile.WriteAllText` |

六处 GetPin 入口：托盘弹窗 `Components/Tray/TrayFlyoutPanel.cs:590`、发送主链
`Pages/Send/UseSendTransfer.cs:86`、弹窗判定 `:281`、已存判定 `:399`、自动
剪贴板同步 `Services/Automation/AutoClipboardSync.cs:26`、自动截图同步
`Services/Automation/AutoScreenshotSync.cs:28`（后两者构造注入可替换缝）。

设置页行内编辑：`Pages/Settings/ReceiveSettingsSection.cs:211-226` PasswordBox
击键级调 `SetPin`（MaxLength 32），防抖合并由 Store 承担。发送弹窗
`Components/Dialogs/TransferPinDialog.cs`（PasswordBox，MaxLength 32）。拒收
通知 `Services/Automation/PeerPinNotice.cs`（10 分钟窗口单次；诊断日志只记
「saved PIN rejected / no device PIN configured」，不落值）。

接收 PIN（settings.json 明文，与 macOS 接收 PIN 对称面，已定纳入 DPAPI
通道，§9 裁决记录 1）：

| 面 | 锚点 | 现状 |
|---|---|---|
| 字段 | `Services/Settings/AppSettingsStore.cs:129-130` | `ReceivePinEnabled: bool?` + `ReceivePin: string?` |
| 文件 | `AppSettingsStore.cs:11` | `AppPlatform.DataDirectory/settings.json`，**无 FilePathOverride 测试缝、无 store 文件面测试** |
| 归一 | `Models/SettingsModels.cs:141-143`（ResolvedReceivePin） | 启用且非空白才取值，trim |
| 消费 | `Hooks/LocalSendNode/LocalSendNodeLifecycle.cs:64` → `LocalSendDotNet.Core/Transport/V2Server.cs:204-224` | 传入 node；协议层 3 次错 PIN 锁定 |
| CLI | `Cli/CliSettings.cs:25,72` | 读取时 `showSecrets ? ReceivePin : "<redacted>"`（**既有秘密脱敏先例**）；可设置 |
| 设置页 | `Pages/Settings/ReceiveSettingsSection.cs:156-162`（draft 编辑）、`NetworkSettingsSection.cs:97-98`（Applied vs Resolved 重启判定） | draft 形态，应用时一次写盘 |

Web Share PIN（无落盘）：`Pages/Web/WebSharePage.cs:20-37` 页面内存态，
`LocalSendNode.SetWebSharePin`（`LocalSendDotNet.Core/LocalSendNode.cs:364`），
重启失效。本设计不迁移。

DPAPI 既有面：**零**。全树 `CryptProtectData`/`ProtectedData` 无命中，本设计
是首个使用面。

六语：`Strings/{en-US,es-ES,fr-FR,ja-JP,ko-KR,zh-CN}/App.resw`。操作日志：
`AppDiagnostics.LogOperation(action)`（`Services/Platform/AppDiagnostics.cs:64-70`）
动作串无参数，天然不落值。

测试缝：`TrustedDeviceStore.FilePathOverride`（`TrustedDeviceStore.cs:35-44`，
ReceiveHistoryStore 同式）+ `PinFlushDelay`/`PinDiskFlushes`（:49-50）；
`tests/AirLane.App.WinUI.Tests/Devices/TrustedDevicePinTests.cs` 已覆盖
round-trip / 空白视同未配置 / 静默写 / 未知指纹忽略 / 防抖合并。
协议库另有 `tests/LocalSendDotNet.Core.Tests/PinSecurityTests.cs`（PIN 计数
与锁定集成测试，不受本设计影响）。

### 1.3 协议面（传输形态，不改）

- PIN 以查询参数 `?pin=` 传入，错误/缺失 401（`ai-spec/protocol.md:69-72`）。
- HTTPS 档下客户端证书校验先于 PIN（`ai-spec/protocol.md:58-60`）。
- macOS 接收闸在 HTTPS 会话内（TLS 保护传输面）；Windows V2Server 同理。
- Web Share 面例外：双端均为 socket 级明文 HTTP（macOS
  `WebShareServer.swift:50` BSD socket，分享链接 `http://`，`main.swift:4743`；
  Windows `LocalSendDotNet.Core/WebShare/WebShareService.cs` socket 同式），
  PIN 以 query 明文过线——见 §2.4 边界。

## 2. 威胁模型与边界

### 2.1 秘密与非秘密划分

| 数据 | 定性 | 处置 |
|---|---|---|
| 接收 PIN（Mac `pinCode` / Win `ReceivePin`） | 秘密：拿到即可向机主冒充授权发送 | 入秘密存储（Keychain / DPAPI） |
| 设备级发送 PIN（Win `TrustedDevice.Pin`） | 秘密：拿到即可冒充本机向对端提交授权 | 入 DPAPI |
| 信任指纹（证书公钥 SHA-256）、手动对端、收藏、传输历史 | 非秘密：网络公告与本机可见信息的派生物，泄露不产生冒充能力 | 保持明文 |

指纹保持明文的理由：指纹本身是公钥摘要，发现协议（UDP 组播/register 响应）
对局域网公开；它承载「谁被信任」的判定语义，需要人可读可审计（用户核对、
JSON 肉眼检查、跨端备份恢复），加密它不减少攻击面反而破坏可审计性。历史/
收藏同理——不含凭据。边界：`Alias` 若用户填入敏感文本属用户自担，非本设计
对象。

### 2.2 DPAPI 用户域语义（Windows）

CryptProtectData 绑定当前 Windows 用户 + 本机。诚实清单：

| 威胁 | 挡 / 不挡 |
|---|---|
| 离线拆盘（盘被拔走挂别机读文件） | **挡**：无该用户的 Windows 凭据无法解 blob |
| 同机其他用户账户读文件 | **挡**：DPAPI 主密钥按用户隔离 |
| 同机同用户下运行的其他进程（恶意软件随手解密） | **部分挡**：`CryptUnprotectData` 对同用户进程无系统级拦截——附加 entropy 使「不带 entropy 的随手解密」失败；针对性攻击（读取二进制提取硬编码 entropy）不设防。此为 DPAPI 的设计边界，如实声明，不夸大 |
| 云/整机备份后异机恢复 | DPAPI blob 依赖原机用户主密钥：域环境经漫游/备份策略可能可解（BYOD 无域场景不可解）；本设计不依赖此面 |
| 锁屏/重启首解锁窗口 | **无窗口限制**：DPAPI 解密在用户登录会话内随时可用，不存在「首次解锁前不可读」形态——与 Keychain 的 accessible 档位不对称（§5 对齐表末行） |

### 2.3 Keychain 登录域语义（macOS）

SecItem generic password 存 login keychain，受登录口令派生密钥保护：

| 威胁 | 挡 / 不挡 |
|---|---|
| 离线拆盘（FileVault 之外的目录直接读盘） | FileVault 开启：全盘加密已挡；未开启：login keychain 以登录口令派生密钥加密，**挡**无口令读盘 |
| 同机其他用户账户 | **挡**：keychain 按用户归属 |
| 同机同用户其他进程 | **部分挡**：Keychain ACL 按签名身份授权——本应用创建的条目默认仅同签名身份免弹窗访问；无签名/ad-hoc 进程访问会触发用户授权弹窗（用户可拒绝）。比 DPAPI 多一层用户可见闸，但不防用户被诱导放行 |
| iCloud 钥匙串同步 / Time Machine 备份恢复到他机 | `ThisDeviceOnly` 属性阻断同步，备份恢复的条目在他机不可解——选型见 §4.1 |

### 2.4 存储加密 ≠ 传输加密

- HTTPS 面（prepare-upload `?pin=`）：TLS 会话内传输，存储加密不改变此面，
  也无需改变。
- Web Share 面双端均为明文 HTTP，PIN 以 query 过线——**该面现状与本设计
  无关**（本设计只做落盘对齐），但威胁模型如实标注：Web Share PIN 在传输
  中可被同网段嗅探。Web Share PIN 双端均为会话内存态不落盘，无存储迁移。
  是否为 Web Share 面补 TLS 或改 body 传输：维持现状为已定裁决（§9 裁决
  记录 5），post-1.0 独立立项，本边界在此留档。

### 2.5 与既有信任面的一致性

certificate.p12 落盘明文（§1.1）为既有形态：p12 有导出口令（默认
`localsend`）但口令内置于二进制，其实际保护等同明文。1.0 分发设计稿
（2026-12-11-m3-1.0-distribution-design.md）已处置证书面；PIN 是唯一新增
Keychain/DPAPI 面，本设计不扩大到证书（列为 §9 观察项，不默认实施）。

### 2.6 提示通道口径（fail-open 的强制可见底线）

解密/读取失败按未配置处理（§3.5/§4.4），其「不静默降安全」的判定不依赖
任何通知开关：

- 强制可见底线＝设置页 PIN 行内联状态（双端）。设置页不设门控路径——
  用户进入设置页即必见；该行不属于任何通知分类，不经通知中心，不受
  通知总开关与分类开关影响。
- Windows `PeerPinNotice`（§1.2）为增强通道：它受剪贴板同步分类门控
  （通知发送点接入分类门控），可能被用户的分类关闭吞掉——设计不依赖
  它作为唯一可见通道，仅作自动链路的主动提醒。
- macOS 不为解密失败新增弹式通知（弹通知会引入对通知授权与分类门控的
  依赖）：通道＝console 活动留痕（`recordConsoleActivity` warning）+ 设置
  页内联状态。
- 「不静默」的判定标准：每次进入设置页必见内联状态＋诊断日志留痕，与
  用户的通知开关状态无关。

## 3. Windows 方案

### 3.1 API 选型

P/Invoke `crypt32.dll` 的 `CryptProtectData`/`CryptUnprotectData` 直调（byte[]
进出，带 `CRYPTPROTECT_UI_FORBIDDEN`）。理由：零新增 NuGet 依赖（仓内
`Directory.Packages.props` 中央包管理保持零扰动）；两函数各一个签名，封装层
约 40 行，测试面完全受控。备选 `System.Security.Cryptography.ProtectedData`
包被否：引入包仅为两函数封装，且该包版本与 .NET 目标版本的组合需另行验证。
DPAPI 调用仅限 `AirLane.App`（Windows-only 程序集），不进协议库
`LocalSendDotNet.Core`（保持跨平台纯净）。

### 3.2 blob 形态与 entropy

- 落盘形态：`Pin` / `ReceivePin` 字段值为 `"dpapi:v1:<base64(密文)>"`；未
  配置保持 `null`。前缀自描述，明文/密文判据 = 值是否以 `dpapi:` 开头。
- entropy：固定应用级字节串（UTF-8 `"AirLane.pin.v1"`），硬编码于
  `AirLane.App` 内部。取舍：entropy 防同用户进程不带 entropy 的随手解密；
  不防针对性反编译（§2.2 已声明）。不引入每条目随机 entropy——随机值无处
  安全存放，等于把秘密换了个地方。
- 封装：`Services/Secrets/DpapiPinCipher`（internal static）：`Encrypt(string)
  -> string`（输出带前缀 base64）、`Decrypt(string) -> string?`（前缀不符返回
  null 且不抛——明文判别交迁移层；DPAPI 失败返回 null）。空串/空白输入
  由调用侧 trim 逻辑先行归一（沿用现有 trim 语义）。

### 3.3 trusted-devices.json 迁移

时机：`TrustedDeviceStore.LoadCore()`（`TrustedDeviceStore.cs:229-248`）读档
后单遍处理，构造内存缓存时解密：

1. 逐条目：`Pin` 值 `null` 或空 → 保持；以 `dpapi:` 开头 → 解密得明文入
   内存缓存（落盘不动）；非空且无前缀 → **明文旧档**，解密（即原值）入内存
   缓存并置脏标记。
2. 存在脏标记 → 立即 `SaveCore`（全部 Pin 以密文形态写出，其余字段不动）。
   一次写盘完成迁移，天然幂等：重跑时全部已带前缀，无脏标记、零写盘。
3. 迁移写盘走现有 `AtomicFile.WriteAllText` 原子路径，与 `Trust`/`Remove`
   的同步写盘互斥由既有 `Gate` 锁保证。

防抖交互：迁移发生在 Load（缓存构建）阶段，早于任何 `SetPin` 防抖调度；
`SetPin` 链路不变——防抖窗内的 flush 落盘的是已加密缓存（`SaveCore` 出口
统一走加密序列化），`PinDiskFlushes` 语义与计数不受影响。关键设计点：
**加密收敛在 SaveCore/序列化出口一处**，`SetPin`/`Trust`/`Remove`/迁移全部
经同一出口，避免多路径各自加密的漂移。

保存路径加密失败口径：`SaveCore` 出口加密（CryptProtectData）失败时，
`AppDiagnostics.Report` 上报（不含 PIN 值），内存保留明文缓存照常服务
`GetPin`（运行时行为不受影响），本次不写盘——明文形态永不落盘是硬边界，
宁可丢一次持久化也不破坏「文件中无明文秘密」；下次 `SetPin`/`Trust`/
`Remove` 的同步写盘或防抖 flush 携带同一缓存重试加密。settings.json 的
`ReceivePin` 保存（§3.4）同口径。两文件迁移相互独立、无顺序要求——
任一文件的迁移/加密失败不牵连另一文件的处理（迁移判据按文件内值自判，
无跨文件状态）。

### 3.4 settings.json（ReceivePin）迁移

`AppSettingsStore.LoadCore()`（`AppSettingsStore.cs:23`）同式：`ReceivePin`
值以 `dpapi:` 开头 → 解密；非空无前缀 → 明文旧值置脏；有脏标记 → 解析后
一次重写（`AtomicFile.WriteAllText`）。`Save` 出口统一加密序列化。设置页
draft 保存（Apply 时一次写盘）天然走加密出口。本文件迁移与
trusted-devices.json 迁移（§3.3）相互独立、无顺序要求，保存路径加密失败
口径亦同 §3.3。

`ResolvedReceivePin`（`SettingsModels.cs:141-143`）语义不变：解密后的明文
仅在内存对象上解析，设置页/CLI/NodeLifecycle 消费面不改。CLI
`CliSettings.cs:25` 的 `<redacted>` 逻辑不变。

### 3.5 解密失败处置

- `TrustedDevice.Pin` 解密失败（DPAPI 返回失败/前缀后 base64 损坏）：该条目
  按未配置处理（`GetPin` → null），发送链路走既有「未配置 PIN」路径（对端
  401 → 弹窗请求输入，用户重输即恢复）；`AppDiagnostics.Report` 上报一次
  （含设备指纹与别名，**不含 PIN 值**）；`PeerPinNotice` 既有
  `AutoSyncPinNotConfigured` 口径承接自动链路提示。
- `ReceivePin` 解密失败：按未配置处理（`ResolvedReceivePin` → null）。接收
  闸语义沿用 macOS 同口径（§4.4）：`ReceivePinEnabled` 为 true 且码不可得 =
  闸按「启用但空」行为。Windows 现状 `ResolvedReceivePin` 为 null 时协议层
  不要求 PIN——与 macOS「空不锁死」对称，防锁死优先。**知情性要求**：解密
  失败必须产生用户可见提示（诊断日志 + 下次进入设置页时接收 PIN 行内联
  状态「PIN 无法读取，需重新设置」——强制可见底线见 §2.6，不依赖
  `PeerPinNotice` 增强通道），不允许静默降安全。

fail-open（防锁死）与 fail-closed（解密失败即拒绝全部上传）的取舍取
fail-open + 强制可见提示（已定裁决，§9 裁决记录 4）：对端拿不到 PIN 本就
只是 401 循环，锁死本机接收只会让用户失去文件接收能力且无从自救；fail-
closed 不取。

### 3.6 测试缝

- `TrustedDevicePinTests` 既有面全保留：FilePathOverride 重定向 + 防抖
  断言不变（加密对测试透明）。
- 新增单测组（迁入 `tests/AirLane.App.WinUI.Tests/Devices/`）：
  a) 旧明文档迁移：手写明文 `Pin` 的 trusted-devices.json → Load → 落盘值带
     `dpapi:v1:` 前缀 → 重 Load 解密一致；再 Load 无写盘（幂等，可用
     文件时间戳/内容哈希断言）。
  b) 解密失败：手造 `dpapi:v1:<垃圾base64>` → `GetPin` null + 诊断上报被
     调用（AppDiagnostics 可注入断言缝——`OperationLogRecorder` 同式注入或
     测试专用 listener）。
  c) DPAPI round-trip：Encrypt → Decrypt 还原；空值/前缀判别；同用户进程
     可解性由 a/b 间接覆盖（测试进程即同用户）。
  d) 防抖 + 加密交互：击键序列后 `PinDiskFlushes == 1` 且落盘值为密文。
- `AppSettingsStore` 补 `FilePathOverride` 缝（对齐
  `TrustedDeviceStore.FilePathOverride` 式，internal，写即失效缓存），新增
  settings.json ReceivePin 迁移/失败同构单测（迁入
  `tests/AirLane.App.WinUI.Tests/Settings/`）。

## 4. macOS 方案

### 4.1 SecItem 属性集

- `kSecClass`: `kSecClassGenericPassword`。
- `kSecAttrService`: `"com.airlane.runtime"`（固定串；无 bundle id 依赖——
  `swift run` 调试形态无签名 bundle，service 串是唯一稳定锚）。
- `kSecAttrAccount`: `"receiver-pin"`（单条目；设备级发送 PIN Mac 侧无此面，
  无需多 account）。
- 值：PIN UTF-8 data（`kSecValueData`）。
- `kSecAttrAccessible`: `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`。
  取舍：接收闸在后台常驻工作（局域网对端随时可能发 prepare-upload），
  `WhenUnlocked` 会在锁屏期间令闸失效；`AfterFirstUnlock` 保证登录后首次
  解锁起全程可读、重启后首次解锁前不可读（该窗口内闸按未配置口径，见
  §4.4）。`ThisDeviceOnly` 阻断 iCloud 钥匙串同步与备份迁移到他机——PIN
  是设备本地秘密，无跨设备同步需求。
- 更新语义：写 PIN 用 `SecItemUpdate`（存在即更新）；置空用 `SecItemDelete`。
  条目不存在视为「未设置」，`errSecItemNotFound` 是正常返回不是错误。

### 4.2 模块与访问面

新增 `AirLaneRuntimeCore/PinSecretStore.swift`（与
`RuntimeConfigurationStore` 同模块——SelfTests 已引该模块，Security 框架
已被该模块 import（`OutboundClientIdentity.swift:3`），无新依赖）：

```swift
public protocol PinSecretStoring: Sendable {
    func loadPin() throws -> String?
    func savePin(_ pin: String?) throws   // nil/空 = 删除条目
}
public actor KeychainPinSecretStore: PinSecretStoring { /* SecItem 封装 */ }
```

读写路径改造（消费点全部收口到协议注入的 store 实例）：

- 读取：`shouldAdmitIncomingPin`（`main.swift:2695-2699`）改为 await store
  读取（无内存缓存——Keychain 本机调用开销在每次 prepare-upload 路径上
  可忽略，直读消除缓存一致性面；写后立即可读，无需失效逻辑）。空码语义
  不变（启用 + Keychain 无值 = 闸开防锁死）。
- 写入：`applyPinCode`（`main.swift:5066-5070`）→ 写 Keychain；配置面不再
  存 PIN 值。`setPinEnabled`（`:5060-5064`）不变（开关留配置面）。
- `showSetPinDialog`（`main.swift:5075-5088`）回显当前 PIN 改读 Keychain。
- 序列化：`AirLaneRuntimeConfiguration.pinCode` 字段删除；`pinEnabled`
  保留。编码侧删键；解码侧 `pinCode` 键容缺省逻辑随字段一并移除（旧档含
  `pinCode` 键时解码忽略未知键——`JSONDecoder` 默认行为，无害）。配置文件
  中明文清零由此结构性达成，非靠约定。
- 快照字段：`AirLaneSettingsWindowController.swift:163-164` 的
  `pinCode: String` 改 `hasReceiverPin: Bool`（UI 面只需「是否已设置」，
  值不进快照——设置窗不携带秘密）；`main.swift:900-901` 装配点同改。编译器
  保证全使用点收口。

SecItem 调用与 UI 上下文无关（Security 框架非 AppKit 依赖，无窗口/
前台要求）：AirLane 以 LSUIElement 菜单栏常驻形态运行，无前台窗口时
Keychain 读写照常可用——接收闸的后台直读（§4.2 读取路径）不依赖任何
窗口在场。

### 4.3 迁移（启动一次性）

`RuntimeConfigurationStore.load`（`RuntimeConfiguration.swift:364-390`）后、
进入事件循环前，装配序列执行：

1. 读 runtime-config.json 解出的 `pinCode` 非空 → 写入 Keychain →
   重写配置（`pinCode` 键消失）→ 完成。幂等：`pinCode` 已空（无键）则零
   操作；Keychain 已有值且配置明文非空 → 以配置明文覆盖 Keychain（迁移源
   是唯一权威，避免双源歧义）后清配置。顺序为先写秘密、后清配置明文：
   两步之间崩溃，配置明文仍在场（下次启动重迁）；反向顺序的崩溃窗里
   秘密已丢而明文已清，PIN 无处可寻。崩溃窗本身由覆盖规则收敛——
   重启后重迁以配置明文覆盖 Keychain，两源不会撕裂出第三种状态；配置
   重写走 `RuntimeConfigurationStore.save` 原子写（§1.1），落盘文件无
   半写撕裂形态。「迁移成功」＝Keychain 写入成功且配置重写成功两步皆
   成，任一步失败即按第 3 条失败口径处理。
2. 损坏备份档处置：`runtime-config.corrupt-*.json`（§1.1）含旧明文 PIN 的
   残留面。迁移成功后删除应用支持目录下全部
   `runtime-config.corrupt-*.json`：损坏档不可恢复使用（仅诊断残留价值），
   明文秘密残留不可接受（删除为已定裁决，§9 裁决记录 2）。清理在迁移成功
   判定满足时执行（含既往启动已迁移完成的稳态），迁移未成功当次启动跳过
   清理、随重试收敛；每次启动幂等重算（不依赖迁移状态位），清理失败仅记
   console 警告不阻断启动。
3. 迁移失败（Keychain 写失败）：保留配置明文（不删源），console 活动记录
   警示，下次启动重试（幂等保证重试安全）。不因迁移失败阻断启动。

### 4.4 读取失败处置

`KeychainPinSecretStore.loadPin` 出错分类：

- `errSecItemNotFound`：正常「未设置」，返回 nil。
- 其他 OSStatus（钥匙串不可用 / 重启后首次解锁前 / ACL 拒绝）：返回 nil
  + console 活动警示（`recordConsoleActivity` warning 条目）。闸行为 = 启用
  但空 = 放行（防锁死口径，与 Windows §3.5 对称）。**知情性要求**：设置页
  PIN 行在「启用但不可读」状态显示「PIN 存储不可用，接收保护未生效」内联
  状态（新增文案，§6；强制可见底线口径见 §2.6——macOS 通道＝console 活动
  + 设置页内联，不加弹式通知），不静默降安全。
- Keychain 写失败（savePin 抛错）：`persistRuntimeConfiguration` 的既有
  错误口径（console 活动「Settings not saved」）承接；PIN 值仍在 NSSecure
  TextField 会话内，用户重试。

### 4.5 Keychain ACL 与换签弹窗风险

Keychain 条目 ACL 的 designated requirement 绑定创建者的签名身份。事实链：

- 本仓无 Keychain 先例（§1.1），换签行为无本仓实测记录——以下按 ACL 语义
  推导，实机验证列入验收矩阵（§7）。
- `dist/AirLane.app` 用稳定命名身份签（build.sh 三路：Apple Development /
  AirLane Development）——同一身份的重签（含新构建）ACL 匹配，不弹窗。
- 风险面一：签名形态切换（Apple Development → Developer ID 分发 / 自签 ↔
  团队身份）。首次以新身份访问既有条目触发系统授权弹窗（「AirLane 想使用
  钥匙串中的机密信息」），用户点「始终允许」后 ACL 追加新身份、不再弹。
  一次性成本，非阻断。
- 风险面二：`swift run` 调试（无签名/ad-hoc 二进制）访问 Keychain——
  ad-hoc 签名哈希随构建变化，每次新构建首次访问都可能弹窗。缓解：开发
  验证以打包产物（稳定身份）为准；`swift run` 冒烟接受弹一次窗点允许。
  测试路径默认不经真 Keychain（§4.6 环境开关口径），SelfTests 不受弹窗面
  影响。
- 缓解不动用 `SecAccessCreate`/自定义 ACL（需 designated requirement 手工
  描述，复杂且引入新风险面）；不引入 keychain access group（无团队
  entitlement 锚点）。

### 4.6 测试缝

- 注入协议：`PinSecretStoring` 上加内存实现
  `InMemoryPinSecretStore`（`AirLaneRuntimeCore` 内 public，SelfTests 与
  未来自动化均可用）。迁移幂等 / 失败处置 / 空码语义全走内存实现，测试
  不触碰真 Keychain、无弹窗、无环境依赖。
- 真 Keychain 路径测试：`KeychainPinSecretStore` 以 service 后缀参数构造
  （`init(service: String)`，生产用 `"com.airlane.runtime"`，测试用
  `"com.airlane.selftests"`）。round-trip 用例（add → copy → update →
  delete → notFound）由环境开关 `AIRLANE_RUN_KEYCHAIN_TESTS=1` 显式启用，
  **默认跳过**：跳过原因有二——无钥匙串会话（headless SSH 等）返回错误
  OSStatus；`swift run` 无签名二进制每次重构建 cdhash 变化，首次访问触发
  系统授权弹窗且交互会话会阻塞等待弹窗应答，测试进程无法无人值守。跳过
  报告为「跳过」而非失败（显式口径：真 Keychain 交互验证归打包产物
  实机面，§7.3；§4.5 的「SelfTests 不受弹窗面影响」即指默认跳过路径）。
- 既有 PIN 配置测试（`Tests/AirLaneRuntimeCoreSelfTests/main.swift:639-653`）
  中 round-trip/trim 断言迁往 PinSecretStore 面（trim 归一收口在 savePin
  入口：空/纯空白 = 删除条目，保持既有「空白视同未配置」语义）；容缺省
  断言保留（`pinEnabled` 键容缺省逻辑不变）。
- 迁移单测：构造含 `pinCode` 明文的旧档 → 走迁移 → 断言 Keychain 内存实现
  收到值 + 配置重写后 `pinCode` 键消失 + corrupt 备份档被清理；重跑断言
  零操作（幂等）。

## 5. 双端语义对齐表

| 语义 | macOS | Windows |
|---|---|---|
| 接收 PIN 存储 | Keychain generic password（`com.airlane.runtime`/`receiver-pin`） | DPAPI blob（settings.json `ReceivePin` = `dpapi:v1:…`） |
| 接收 PIN 开关 | `pinEnabled` 留 runtime-config.json | `ReceivePinEnabled` 留 settings.json |
| 设备级发送 PIN 存储 | 无此面（弹窗单次输入，不记忆） | DPAPI blob（trusted-devices.json `Pin`） |
| Web Share PIN | 内存态不落盘（现状维持） | 内存态不落盘（现状维持） |
| 配置面明文清零 | `pinCode` 字段删除（键消失） | 两文件值恒为 `dpapi:` 前缀 blob 或 null |
| 迁移幂等 | `pinCode` 键空 = 零操作 | `dpapi:` 前缀已备 = 零写盘 |
| 解密/读取失败 | 按未设置处理 + 设置页内联警示（不静默） | 按未配置处理 + 诊断上报 + 设置页内联警示（不静默） |
| 防锁死口径 | 启用 + 无码 = 闸开 | `ResolvedReceivePin` null = 不要求 PIN |
| 操作日志 | 动作串无参数（§6 契约） | 动作串无参数（现状即满足，§6 补动作） |
| CLI 脱敏 | 无 CLI PIN 面 | `showSecrets` `<redacted>` 既有先例不变 |
| 测试隔离 | 注入协议 + 内存实现 + service 后缀（真 Keychain 用例默认跳过） | FilePathOverride + 防抖断言 + 垃圾 blob 单测 |
| 六处 GetPin 入口携带语义 | 无对应面（Mac 发送侧弹窗单次输入） | 加密对入口透明——入口读内存缓存（Load 时已解密），六处调用点零改动 |
| 自动链路拒收提示 | 无对应面（既有不对齐：Win 有 PeerPinNotice，Mac 无） | PeerPinNotice 承接（增强通道，§2.6） |
| 锁屏/重启首解锁窗口 | 有（AfterFirstUnlock：重启后首次解锁前 Keychain 不可读，闸按未配置口径） | 无（DPAPI 登录会话内随时可解，§2.2） |

双端不对齐的既有事实（如实记录，非本设计制造）：Mac 无设备级发送 PIN
记忆（每次 401 弹窗）；Windows 有。是否为 Mac 补设备级 PIN 记忆属功能平
议题（超本设计范围，§9 观察项）。

## 6. 文案与日志

### 6.1 新增用户可见串（不新增传输行为文案）

macOS（zh-en，入 `AirLaneLocalization` 表）：

| 键（英文源） | 中文 | 用途 |
|---|---|---|
| `PIN storage unavailable. Receiver protection is not active. Enter a PIN to restore it.` | PIN 存储不可用，接收保护未生效。重新输入 PIN 可恢复。 | 设置页 PIN 行内联状态（Keychain 不可读） |
| `PIN stored securely in the keychain.` | PIN 已安全存储于钥匙串。 | 设置页状态行（迁移完成后一次性提示/常态状态） |

Windows（六语，入各 `App.resw`）：

| 键 | 用途 |
|---|---|
| `SettingsPinStorageUnavailable` | 设置页接收 PIN 行内联状态（解密失败）——六语 |
| `SettingsDevicePinDecryptionFailed` | 信任设备行 PIN 解密失败内联提示（该设备需重输）——六语 |

翻译由实施阶段补齐六语（en-US 基准 + zh-CN + es/fr/ja/ko），键名入
`App.resw` 全六文件，缺键即构建门禁失败（resw 既有约定）。

### 6.2 操作日志字段契约

操作日志只记动作与对象指纹/别名，永不记 PIN 值（双端动作串无参数形态天然
满足）。新增动作：

- macOS `logUserAction`：`receiver-pin-set` / `receiver-pin-cleared`（apply
  空值时）/ `pin-migrated-to-keychain`（迁移完成一次）。
- Windows `AppDiagnostics.LogOperation`：`Receiver PIN set.` / `Receiver PIN
  cleared.` / `Trusted device PIN updated.` / `Legacy PIN values migrated to
  DPAPI storage.`（迁移完成一次）。

诊断日志的解密失败上报（§3.5/§4.4）同契约：含指纹/别名、错误码，不含值。

## 7. 验收矩阵

### 7.1 macOS 门禁（自动化，实施阶段全绿）

`swift build` + 六 SelfTests 全实跑，新增断言：

| 验收项 | 载体 |
|---|---|
| Keychain store round-trip（内存实现 + 真 Keychain 可跳过口径） | AirLaneRuntimeCoreSelfTests |
| 迁移幂等（明文→Keychain→键消失→重跑零操作） | AirLaneRuntimeCoreSelfTests |
| corrupt 备份档清理 | AirLaneRuntimeCoreSelfTests |
| 空码语义（启用 + 无码 = 闸开） | 既有测试面扩展 |
| 迁移失败保留明文源 + 警示 | AirLaneRuntimeCoreSelfTests |
| `pinCode` 键从容缺省（`pinEnabled` 不变） | 既有容缺省断言保留 |

### 7.2 Windows 门禁（自动化，本机无 Windows 环境——由持 Windows 环境协作者回执）

`dotnet build` + `dotnet test`，新增断言：

| 验收项 | 载体 |
|---|---|
| trusted-devices.json 明文→密文迁移 + 幂等 | TrustedDevicePinTests 扩展 |
| ReceivePin 迁移 + 幂等（新 FilePathOverride 缝） | 新 Settings 测试组 |
| 垃圾 blob 解密失败 → null + 诊断上报 | 双测试组 |
| 防抖 flush 计数 + 密文落盘交互 | TrustedDevicePinTests 扩展 |
| DPAPI round-trip + 前缀判别 | DpapiPinCipher 单测 |
| 六语 resw 键齐全 | 既有资源门禁 |

### 7.3 实机项（归 BOSS / 小Y 验证面）

- Mac：dist 产物（稳定签名身份）设 PIN → 重启 → 接收闸仍工作；锁屏期间
  接收闸行为（AfterFirstUnlock 口径）；Time Machine 备份恢复他机后 Keychain
  条目不可用（ThisDeviceOnly 口径）；换签形态切换的授权弹窗一次性确认；
  旧版明文档实机迁移一次成功——预置含 `pinCode` 明文的 runtime-config.json
  （及 corrupt 备份档）启动一次，验证 Keychain 有值 + 文件中键消失 +
  corrupt 档清理三态，再启动一次零操作（幂等）。
- Windows：实机设设备 PIN / 接收 PIN → 重启 → 读取正常；旧版升级路径（明
  文档在场）迁移一次成功；解密失败路径实机复现（手改文件）+ 提示可见。
- 协议联调冒烟：手机 LocalSend 发/收各一次（PIN 开/关两态）。

## 8. 实施阶段划分建议

并行两线（域间零耦合：Mac 改 AirLaneRuntimeCore/main.swift，Win 改
AirLane.App，无共享代码）：

- Mac 线：PinSecretStore 协议与 Keychain 实现 + 迁移 + 消费点收口 + SelfTests
  （单分支 feature/pin-secret-keychain）。
- Windows 线：DpapiPinCipher + trusted-devices.json / settings.json 双迁移 +
  AppSettingsStore 测试缝 + 单测（单分支 feature/pin-secret-dpapi）。

各自走执行席交接纪律（Gitee 推分支 → 协调席评审合流）。**BOSS 2026-12-13
铁律：本设计稿确认后必走 requesting-code-review 评审 + receiving-code-review
修复回写闭环（设计稿回写修订），闭环节点完成后才派施工。**验收 7.3 实机
项在合流后由 BOSS / 小Y 执行，不阻塞合流。

## 9. 裁决记录与风险

裁决记录（五项均经 BOSS 2026-12-13 拍板，方案按结论固化，不再悬置）：

1. **Windows ReceivePin 纳入 DPAPI 通道——已裁决：纳入。** `ReceivePin`
   （settings.json 明文）是 macOS 接收 PIN 的对称面，不纳入则双端「接收
   PIN 存储加密」不对齐（Mac 入 Keychain、Windows 明文）；纳入后同
   DPAPI 通道，方案见 §3.4。
2. **macOS corrupt 备份档处置——已裁决：迁移成功后删除。** 迁移成功后
   删除应用支持目录下全部 `runtime-config.corrupt-*.json`：损坏档不可
   恢复使用（仅诊断残留价值），明文秘密残留不可接受；清理每次启动幂等
   执行（§4.3）。
3. **Keychain accessible 档位——已裁决：`AfterFirstUnlockThisDeviceOnly`。**
   接收闸后台常驻工作（局域网对端随时可发 prepare-upload），取锁屏期间
   闸保持可用；重启后首次解锁前不可读的窗口按未配置口径处理（§4.4）；
   `ThisDeviceOnly` 阻断 iCloud 钥匙串同步与他机备份恢复（§2.3）。
4. **解密失败 fail-open vs fail-closed——已裁决：fail-open + 强制可见
   提示。** 按未配置处理防锁死（§3.5/§4.4），「不静默」的强制可见底线
   ＝设置页 PIN 行内联状态（不经通知门控，§2.6），fail-closed 锁死接收
   且用户无从自救，不取。
5. **Web Share 传输面——已裁决：维持现状，post-1.0 独立立项。** 双端
   Web Share 均明文 HTTP、PIN 过线可嗅探（Web Share 定位是局域网便利面，
   双端内存态 PIN 每会话重设）；1.0 不改传输面，边界留档于 §2.4，补
   TLS / 改 body 传输独立立项另行设计。

观察项（不构成裁决请求）：

- certificate.p12 明文面（§2.5 已述）：1.0 若 BOSS 认为证书私钥也须入
  Keychain（SecItem import 为 identity），属独立设计。

风险登记：

- Keychain 弹窗行为无本仓先例，语义推导已列 §4.5，实机项 7.3 兜底。
- DPAPI 对「同用户进程」的防御边界有限（§2.2）——设计不夸大，文案不用
  「绝对安全」表述。
- Swift `JSONDecoder` 对未知键默认忽略：旧档 `pinCode` 键在新版解码下无害
  静默丢弃；新版配置在旧版二进制下读回（降级）时 `pinCode` 缺省 = 空 = 闸
  按「启用但无码」口径——降级路径明文已不在场，闸为开。如实记录：升
  级后降级运行会丢失 PIN 保护状态（非秘密泄露，是可用性损失）。
- Windows 双文件降级路径（新版写的 `dpapi:` blob 被旧版二进制当普通值
  读）分两形态，如实记录：trusted-devices.json 的 `Pin` 被旧版当明文
  PIN 携带 → 对端 401 → `PeerPinNotice` 提示引导重输，重输后旧版以明文
  重存，自愈路径成立；settings.json 的 `ReceivePin` 被旧版当比对值 →
  发送方提交任何值都比对失败，接收闸锁死，用户需进设置页重输——破坏
  性如实声明（降级运行属非常规路径，不为之设计兼容层）。
