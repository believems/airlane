# Windows 端口对齐批设计稿（首选 53318 + TCP/UDP 拆分 + 备选链 + 端口回写 + 失败可见化）

- 来源：Gitee issue IL2JXX（协调席已立件）；BOSS 2026-12-14 拍板「Win 端口面同病同治+切 53318 首选」。
- 对照面：macOS 侧 `docs/superpowers/specs/2026-12-14-intel-usability-design.md` 3.3 节（端口可见化+自动备选）；本稿落点全部按 Windows 代码实况独立设计（代码读通道 `gitee/feature/m2b-windows` HEAD 5ba673b）。
- 范围铁律：静默启动件不动（Win 已达成目标形态，issue 来源段定档）；WebShare 53319 固定不动（双端明文约定）。

## 1 背景与证据

### 1.1 问题

- 默认传输口 53317 与 LocalSend 官方客户端同口（`LocalSendOptions.cs:9`）——同机共存时官方端先占 53317，AirLane 启动即 `PortUnavailableException` 进 Faulted，用户只见「网络服务无法启动」。
- TCP/UDP 端口语义未分离：`LocalSendOptions.Port` 单一 init-only 值同时喂 TCP 监听、UDP 组播收发、announce 端口字段、子网探测口、Identity 展示（E2/E4/E6/E7/E9/E12/E13）——TCP 口一旦漂移，UDP 组播绑定与目标随口漂移，官方端组播互通断裂（组播 53317 是协议常量）。
- 无备选链：`V2Server.StartAsync` 单口监听，占用异常直接上抛（E4），失败即 Faulted。
- 无端口回写：announce/register/prepare 的 `port` 字段全部取 `options.Port` 静态配置值（E9），监听口漂移后即宣告失效端口。
- 失败可见化不完整：Faulted 时设置页浮层 InfoBar 显示异常消息（E21），但全局状态件仅显示泛文案「故障」（E22），无备选链结果、无处置指引（关闭占用进程/防火墙授权）、无防火墙指引文案。

### 1.2 证据锚点（全部实读 `gitee/feature/m2b-windows` 代码核实，行号为该分支现状）

| # | 锚点 | 实况 |
|---|---|---|
| E1 | `windows/src/LocalSendDotNet.Core/Public/LocalSendOptions.cs:9` | `DefaultPort = 53317`（与官方同口） |
| E2 | `LocalSendOptions.cs:25-26` | `Port { get; init; } = DefaultPort`，注释「TCP server and UDP discovery port」——单一值双语义 |
| E3 | `LocalSendOptions.cs:10-11` | `DefaultWebSharePort = 53319`，注释「双端一致的明文约定，不可配置」 |
| E4 | `Transport/V2Server.cs:36-73` | `StartAsync`：`:47` `ListenAnyIP(options.Port)` 单口；`:69-73` `catch ContainsAddressInUse` → `throw PortUnavailableException(options.Port, ...)`——无备选、无重试 |
| E5 | `V2Server.cs:288-296` | `ContainsAddressInUse`：深层遍历 `AddressInUseException` / `SocketException.AddressAlreadyInUse`——占用判定函数现成 |
| E6 | `Discovery/V2MulticastDiscovery.cs:103` | 组播接收绑定 `receiver.Bind(new IPEndPoint(IPAddress.Any, options.Port))`——随 TCP 口漂移 |
| E7 | `V2MulticastDiscovery.cs:196` | 组播发送目标 `SendToAsync(..., new IPEndPoint(options.MulticastAddress, options.Port))`——同上漂移 |
| E8 | `V2MulticastDiscovery.cs:38` | `DiscoveryStartFailed(options.Port)` 失败文案携带配置口 |
| E9 | `Protocol/ILocalSendProtocolAdapter.cs:16-27` | `CreateDeviceInfo` 的 `Port = options.Port`（`:23`）——announce/register/prepare 端口字段唯一取值源 |
| E10 | `LocalSendNode.cs:644/:651` | `CreateLocalInfo(announce:)` 单源委托（`:644`）；`new V2MulticastDiscovery(_options, () => CreateLocalInfo(announce: true), ...)`（`:651`） |
| E11 | `LocalSendNode.cs:392/:507/:734/:764` | `RegisterAsync(..., CreateLocalInfo(), ...)`（手动信任注册/announce 回发）、`PrepareUploadRequestDto { Info = CreateLocalInfo() }`（发送 prepare）、子网扫描注册（`:734`）——全部经 `CreateLocalInfo` 求值 |
| E12 | `LocalSendNode.cs:70-72` | `Identity` 属性构造 `LocalSendIdentity(..., _options.Port, ...)`——展示面口消费点 |
| E13 | `LocalSendNode.cs:730` | 子网探测 `new DeviceEndpoint(address, _options.Port, ...)`——对端探测口取本机配置口（单口） |
| E14 | `LocalSendNode.cs:111-148` | 启动序：server 先（`:112`）→ discovery 后（`:113`）→ Running 后开维护循环（`:116`）；启动失败 catch（`:120-148`）清理全部资源 → `SetState(Faulted, exception)` 上抛——announce 只在 TCP 启动成功后发出的现状结构 |
| E15 | `LocalSendNode.cs:1188-1208` | `MaintainAsync`：`PeriodicTimer(AnnouncementInterval)` 周期 announce（`:1200`）＋设备/冷却过期清理 |
| E16 | `LocalSendNode.cs:325-336` | WebShare `PortUnavailableException` 处理范式：附属监听失败不拖垮状态机，`_webShareListenError` 标记＋`PublishWebShare`（`:327-328` 注释明示「如实标记不可用，端口释放后重新开关分享即可恢复」） |
| E17 | `Transport/WebShareServer.cs:60-72` | ListenError 抛出范式：绑定失败一律转 `PortUnavailableException`，附属监听失败不抛穿开启路径（`:63-65` 注释明示设计意图） |
| E18 | `Pages/Settings/NetworkSettingsSection.cs:120-127` | `nodeState switch`——Faulted 归入「SettingsServerStopped」泛文案，无失败详情差异 |
| E19 | `NetworkSettingsSection.cs:194-206` | 端口卡片：NumberBox（`:202`）＋ description 按 `Port == LocalSendOptions.DefaultPort` 双文案（`:195-198`：默认=普通描述，非默认=警告文案） |
| E20 | `NetworkSettingsSection.cs:319-326` | WebShare ListenError 内嵌警示行范式：`TextBlock(WebShareListenError(error, port)).Foreground(Theme.SystemCritical)`，嵌在地址卡 VStack |
| E21 | `Pages/Settings/SettingsPage.cs:47-55` | `Runtime.Error` 以 FloatingInfoBarHost InfoBar 呈现（`NetworkStartFailed` 标题、Error 级、`IsClosable=false`）——主监听启动失败现状可见化通道 |
| E22 | `Components/Shell/NetworkStatusPane.cs:284-297`、`:31` | 全局常驻状态件：`StatusText` Faulted→`NodeFaulted` 泛文案；Error/Faulted→`SystemCritical` 色 |
| E23 | `Components/Tray/TrayFlyoutPanel.cs:54-63` | 托盘面板同构状态文案+色 |
| E24 | `Components/Shell/FloatingInfoBarHost.cs:18-51` | 右上浮层宿主（fade/slide 进出场动画、页面级 Owner 槽位）——瞬态通知形态 |
| E25 | `Models/SettingsModels.cs:44/:69/:102-134` | `AppSettings` record 含 `Port` 字段，`Default.Port: LocalSendOptions.DefaultPort`（`:128`） |
| E26 | `Services/Settings/AppSettingsStore.cs:245/:262-315` | `AppSettingsFile.Port`（`int?`，`:245`）经 `FromSettings` **无条件落盘**（`:299` `Port = settings.Port`）——保存过任意设置的用户档内已有 `Port: 53317`，存量迁移面存在 |
| E27 | `AppSettingsStore.cs:50-135` | `Load`：档在则 `stored?.ToSettings() ?? Default`；仓内迁移先例——ReceivePin DPAPI 一次性幂等迁移（`:69-97`）、AutoSave 档位遗留解析（`:199-202`）、PowerToysPeek 遗留字段（`:228-231`） |
| E28 | `Hooks/LocalSendNode/LocalSendNodeLifecycle.cs:55-62` | `CreateOptions`：`Port = settings.Port`——设置口进入节点配置的链路 |
| E29 | `Hooks/LocalSendNode/UseLocalSendNode.cs:109-149` | `RunNodeSessionAsync` 启动失败 catch（`:144-148`）→ `AppRuntimeAction.Failed(NodeState, exception.Message)` → runtime `Error` |
| E30 | `Pages/Settings/SettingsInputDraft.cs:8-60` | 端口编辑草稿（`double Port`）＋ `ApplyTo` 落 `AppSettings`（`:54`）＋ `TryValidate` 范围校验（`:34-35`） |
| E31 | `LocalSendDotNet.Core/docs/core-api.md:7/:9` | 文档语义面：`:9`「`PortUnavailableException` and `IdentityLoadException` remain fatal」；`:7` Lifecycle 段描述 UDP 绑定与子网扫描 |
| E32 | `tests/LocalSendDotNet.Core.Tests/ReliabilityTests.cs:176-203/:255-258` | `OccupiedTcpPortProducesActionableException`（占口→Faulted→释放重试 Running）；`TestOptions(port)` 传随机空闲口 |
| E33 | `tests/LocalSendDotNet.Core.Tests/PublicApiBaseline.txt` | 公共 API 形态 SHA-256 哈希基线（单行）——新增公共成员即触碰，需同步更新 |
| E34 | `ai-spec/protocol.md` 网络常量表 | 发现（UDP 组播）`224.0.0.167:53317` 固定；传输（TCP HTTP）`53317`（TCP/UDP 同端口，均可配置）；设备信息对象含 `port` 字段（对端宣告值） |
| E35 | `NetworkSettingsSection.cs:84-90` | `needsRestart` 判据含 `identity.Port != Props.Settings.Port`（`:90`）——备选生效后实际口≠配置口会误报 |
| E36 | `AirLane.App/Strings/*/App.resw:622`（六语言） | `WebShareListenError` 文案先例：「The web share port is unavailable on this system: {error}. Close the app using port {port} or check firewall rules.」——含防火墙指引文案形态 |
| E37 | Mac 对照面：`macos/Sources/AirLane/Service/NetworkPorts.swift:3-9`（三口常量 53317/53318/53319）；`UDPDiscoveryService.swift:191`（announce 取 transferPort）、`:585-600`（`candidateProbePorts` https 序 `[53318, 53319, 53317]`、http 序 `[53319, 53318, 53317]`）；Mac 设计稿 3.3 节（备选链/回写/banner 选型） |
| E38 | `LocalSendNode.cs:728-729/:740` | `ProbeScannedHostAsync` 超时结构：每 host 单 CTS（`CreateLinkedTokenSource`＋`CancelAfter(DiscoveryTimeout)` 500ms）包住 probe（`:731`）与 register（`:734`）；外层 catch（`:740-743`）一次失败（含超时）即弃该 host——无下一口重试 |
| E39 | `windows/src/AirLane.CommandLine/CliTransfers.cs:69-74` | CLI 手动地址两路径：URI 形态无显式口兜底 `LocalSendOptions.DefaultPort`（`:69-70`，单源正确）；裸 IP/host 形态 `DeviceAddress.TryParse` 兜底 `DeviceAddress.DefaultPort`（`:73-74`） |
| E40 | `windows/src/AirLane.Application/DeviceAddress.cs:5-39` | `DeviceAddress.DefaultPort = 53317`（`:7`，独立于 `LocalSendOptions.DefaultPort` 的双源）；TryParse 两处兜底（`:12/:29`）；`:39` 端口省略格式化判据 `port == DefaultPort ? host : host:port` |
| E41 | `windows/src/AirLane.Application/AppModels.cs:51`、`AirLaneAppState.cs:157` | `AirLaneSettings.Port` 默认值与 `NormalizeSettings` 兜底取 `DeviceAddress.DefaultPort`——`AirLaneSettings`/`AirLaneAppState` 全仓无活跃消费方（仅 `PlatformServices.cs:17-19` 接口声明与 `AirLaneJsonContext.cs:5` 序列化声明），休眠面 |
| E42 | `windows/src/AirLane.App/Services/Devices/SendDeviceResolver.cs:81-89` | GUI 手动地址路径 `TryParseAddress`：`port = LocalSendOptions.DefaultPort`（`:84`，单源正确） |
| E43 | `Pages/Send/SendPageVisuals.cs:133`＋`Strings/*/App.resw` `PortInUseHint` 键（六语言） | Faulted 态空态卡描述行取 `PortInUseHint`；en-US 文案「Check whether port 53317 is in use…」（`:227`）——**字面 53317 硬编码**，zh-CN 抽验同形（六语言各文件键文案均含字面 53317） |
| E44 | `Components/Dialogs/FavoriteDeviceDialog.cs:56` | 手动收藏设备端口输入框 `placeholderText: "53317"`——字面量硬编码 |
| E45 | `Strings/en-US/App.resw:400-402` | `SettingsPort`（Port）／`SettingsPortDescription`（「UDP and TCP port used for device discovery and file transfers」——双语义表述，拆分后自相矛盾）／`SettingsPortWarning`（参数化 `{port}` 注入 `DefaultPort`，自动跟随） |
| E46 | `windows/src/LocalSendDotNet.Resources/` | Core 消息资源：`CoreMessage.cs:56`（`PortUnavailable` 枚举）＋`CoreText.cs:116`（访问器）＋`Messages.resx`（默认/en）＋`Messages.es/fr/ja/ko/zh.resx`（五语言）共六份 |
| E47 | `windows/src/AirLane.App/Cli/CliSettings.cs:8/:26-27` | CLI `settings` 子命令读写 GUI 同一 `AppSettings` 模型（`AppSettingsStore`/settings.json）——3.5 存量迁移天然覆盖 CLI 设置面 |

### 1.3 实况与任务输入的差异（如实注记，不改设计方向）

1. 任务书列 announce/register/prepare 消费点 `LocalSendNode.cs:644/:651/:392/:507/:734/:764`——六点全部实核吻合；但 port 字段**取值源**在 `ILocalSendProtocolAdapter.cs:23`（`CreateDeviceInfo`），LocalSendNode 六点是调用与委托传递点。回写实施落点是适配器签名（3.3 节）。
2. 任务书未列的两处口消费点（实读新发现）：`LocalSendNode.cs:70-72`（Identity 展示面，E12）与 `LocalSendNode.cs:730`（子网探测目标口，E13）。后者催生 3.6 节对端探测序扩展件——默认口切 53318 后单口探测即漏官方端 53317 兜底发现。
3. 失败可见化两案（WebShare ListenError 内嵌行 / FloatingInfoBarHost）**均已在役且各司其职**：`Runtime.Error` 已走 FloatingInfoBarHost InfoBar（E21），WebShare ListenError 走设置页/WebSharePage 内嵌警示行（E20＋`Pages/Web/WebSharePage.cs:132-136`）。选型实为「扩展现有通道」，3.4 节给结论与理由。
4. 存量设置迁移面：任务书「若默认值从未持久化则无迁移面」——实况为**有迁移面**（E26：`FromSettings` 无条件写 Port，保存过任意设置的档带 53317）。
5. issue 勘察锚点 `V2Server.cs:36-73（候选序重试）`为实施面锚点；该段现状是单口监听＋占用转异常（E4），与「Win 现状无备选」结论一致。
6. Mac 侧 cooldown/重入闸参照：Win 启动结构不同——Kestrel `StartAsync` 同步抛出占用异常（E4），Mac `NWListener` 是异步 `.failed` 回调。备选循环在单次 `StartAsync` 内同步推进，`LocalSendNode._lifecycle` 信号量（`LocalSendNode.cs:96`）已提供串行闸——无需独立 cooldown/重入闸，3.2 节如实定档。
7. 跨文档注记（评审 P2-7）：Mac 设计稿 3.3 节 `:296-300` 表述「http 模式 53317 前置」与 Mac 代码 `candidateProbePorts` http 序 `[53319, 53318, 53317]`（`UDPDiscoveryService.swift:588-590`，53319 前置、53317 末位）**矛盾**——Mac 稿修正笔挂 Mac 实施批完成后另行处置（Mac 域文档笔，不越域代改）；本稿 http 探测序按 Mac **代码**实况 `[53319, 53318, 53317]` 对齐（E37 引代码实况，正确不动）。
8. 默认口第二独立源（评审 P1-2 实读新发现）：`DeviceAddress.DefaultPort = 53317`（E40）独立于 `LocalSendOptions.DefaultPort`——CLI 裸 IP 手动路径（E39 `:73-74`）经它取默认口；切 53318 后两源分裂（CLI 裸 IP 默认仍 53317）。收敛设计见 3.8 节。

### 1.4 协议约束核实（ai-spec/protocol.md 实据）

- 传输端口并非协议常量：规范「传输（TCP HTTP）`53317`（TCP/UDP 同端口，均可配置）」（E34）；设备信息对象 `port` 字段是**对端宣告值**——对端按字段直连，端口漂移只要回写即无感。
- 发现组播端口 53317 是固定常量（E34）——AirLane 拆分后 UDP 组播收/发恒 53317，与官方端组播互通不受 TCP 备选影响。
- 协议「TCP/UDP 同端口」表述与 AirLane 拆分形态的偏离如实注记：AirLane 双端统一取「组播口恒定 53317＋传输口独立可选」形态（Mac `NetworkPorts.swift` 三常量先例，E37）。组播互通按常量口闭环（对端 announce 发组播组 53317 口、AirLane 恒绑 53317 收；AirLane 发 53317 组播口、官方端绑 53317 收）。极端场景「官方端用户自改 UDP 口致组播漂移」不在兼容面（与 Mac 侧同口径）。
- 结论：**TCP 备选链可行**（协议按 port 字段宣告，无固定端口约束）；UDP 组播口**不得**随 TCP 漂移（协议常量）。

## 2 需求清单（BOSS 裁决原文入档）

来源 issue IL2JXX「对齐目标（Mac 同序）」＋任务书已定输入（BOSS 2026-12-14 拍板，不再设问）：

1. 首选端口 53318（避让官方口）；备选链 53318→53319→53317→一次随机高位，EADDRINUSE 触发按序重试（cooldown/重入闸按 Mac 设计参照——Win 结构差异见 3.2 定档）。
2. 拆 TCP/UDP 端口语义：UDP 组播绑定与目标固定 53317 协议常量（修「组播绑 options.Port」漂移隐患——`V2MulticastDiscovery.cs:103/:196` 两处）；TCP 监听走备选链。
3. 端口回写：监听成功后 announce/register/prepare 的 port 字段取实际监听口（Port init-only 单源改运行时 effectivePort——消费点实核见 1.2/1.3）。
4. 失败可见化：banner/错误行呈现＋防火墙指引文案（两案选一并给理由，3.4 节）。
5. WebShare 53319 固定不动（`DefaultWebSharePort` 注释「双端一致的明文约定，不可配置」——`LocalSendOptions.cs:10-11`）。
6. 静默启动件不动（Win 已达成目标形态）。

## 3 逐件设计

### 3.1 端口语义拆分（TCP / UDP）

**现状**：`LocalSendOptions.Port`（init-only，E2）单值同时驱动五个消费面——TCP 监听（E4）、UDP 组播收（E6）/发（E7）、announce 端口字段（E9）、子网探测口（E13）、Identity 展示（E12）。

**落点**：

- `LocalSendOptions.DefaultPort` 53317 → **53318**（注释更新：相对 LocalSend 官方默认 53317 的自选偏离，避让同机共存官方端；与 Mac `NetworkPorts.transferPort` 双端一致）。
- `LocalSendOptions.Port` 语义收窄为 **TCP 监听意图口**（用户配置口；默认 53318）。注释「TCP server and UDP discovery port」同步为 TCP-only 语义（UDP 组播口是协议常量，不入 Options）。
- 新增协议常量 `V2Constants.DiscoveryPort = 53317`（`Protocol/V2/V2Dtos.cs:5-9` 常量类现有成员 Version/BasePath 同族；internal——组播口是协议内部常量，非宿主配置面）。
- `V2MulticastDiscovery.cs:103`（接收绑定）与 `:196`（发送目标）取值从 `options.Port` 落地为 `V2Constants.DiscoveryPort`；`:38` `DiscoveryStartFailed(options.Port)` 文案口同步取常量（组播失败诊断描述的是协议口，与 TCP 配置口无关）。
- `MulticastAddress` 保持用户可配（`AppSettings.MulticastGroup`，E25）——组播**地址**可配与组播**端口**恒定的语义区分在 `LocalSendOptions` 注释写明（对齐 LocalSend 官方「组播组可配、端口默认 53317」面）。
- WebShare 面（`WebShareServer`、`LocalSendOptions.cs:10-11`）零触碰。

**效果**：TCP 口（含备选漂移）不再影响 UDP 组播绑定与目标——E6/E7 漂移隐患根除；组播互通按协议常量闭环（1.4 节论证）。

### 3.2 TCP 备选端口状态机

**候选序**：

```
默认口（未显式改口）：53318 → 53319 → 53317 → 随机高位（49152-65535 取一）
显式改口（settings.Port ≠ DefaultPort）：仅用户口单候选
```

- 备选序与对端探测序对齐（3.6 节 `CandidateProbePorts` 同序，Mac `candidateProbePorts` 先例 E37）——对端子网探测路径最短。
- 随机高位：一次随机取值重试（`Random.Shared.Next(49152, 65536)`），失败即终态——避免扫描变端口风暴（Mac 设计稿 O4 决策同口径）。
- 显式口尊重用户意图：占用失败即 Faulted（现状语义保留，开放问题 O1 推荐）。

**触发判定**：复用 `ContainsAddressInUse`（E5，`V2Server.cs:288-296` 深层遍历判定）。非占用异常（证书/参数/IO 类）不进备选、直接上抛——备选对非占用错误无意义（占用换口可解，证书错误换口不可解）。

**状态机实现（`V2Server.StartAsync` 内同步循环）**：

```
foreach candidate in CandidateListenPorts(options.Port):
    builder = CreateSlimBuilder + ConfigureKestrel(ListenAnyIP(candidate)) + Build + MapRoutes
    try: await app.StartAsync(ct)
        → _effectivePort = candidate
        → _application = app      // 簿记：仅成功候选落入字段（V2Server.cs:68 现状赋值点）
        → return
    catch ex when ContainsAddressInUse(ex):
        await app.DisposeAsync()   // 失败候选即弃，不落 _application 字段
        continue                   // （DisposeAsync :300-304 对 null 短路——字段恒指唯一活实例）
    // 非占用异常直接上抛（不捕获）
throw PortUnavailableException(首选口, 候选链清单, 最后异常)   // 全候选耗尽终态
```

- 每候选完整重建 `WebApplication`（Kestrel 绑定失败后实例不可复用，重建成本为启动路径一次性毫秒级）。
- `_application` 簿记（评审 P2-5 定档）：仅成功候选赋值（E4 `:68` 现状赋值语义保持）；失败候选即 Dispose 弃、不落字段——`DisposeAsync`（`:300-304`）对 `_application is null` 短路，字段恒指唯一活实例，备选循环不产生半启动实例泄漏。
- **与 Mac 结构差异定档**：Win 备选循环在单次 `StartAsync` 内同步推进（Kestrel 占用同步抛出，E4）；`LocalSendNode._lifecycle` 信号量（`LocalSendNode.cs:96`）保证启动串行——**不引入独立 cooldown/重入闸**（Mac 侧闸与 cooldown 服务于 NWListener 异步回调形态，Win 无此形态；「逐候选推进＋全耗尽终态」语义与 Mac 对齐）。
- 候选序尾段随机口以 internal 可注入形态供测试定值（`LocalSendOptions.WebSharePort` internal 测试注入同构先例，`LocalSendOptions.cs:29-31` 注释）——终态/耗尽测试不依赖系统随机。

**与 core-api.md「PortUnavailableException remain fatal」的关系（文档同步面）**：

- fatal 语义保留：`PortUnavailableException` 抛出必进 Faulted（E14 启动失败清理路径不变），异常仍是终态载体、不静默降级。
- 收窄的是触发面：「端口占用」从必然 fatal 收窄为「默认口全候选耗尽或显式口占用」。`core-api.md:9` 该句重写为备选链语义（默认口自动备选、全链耗尽或显式口占用才 fatal）；`core-api.md:7` Lifecycle 段补「TCP listening port falls back through a candidate chain; the announced port always reflects the effective listener」表述。实施批同步更新。

**全链失败终态（评审 P2-1 异常通道定档）**：

- `PortUnavailableException` 新增构造重载 `(int port, IReadOnlyList<int> candidates, Exception innerException)`（`Exceptions.cs:37-48` 落点；现有 `(int port, Exception innerException)` 构造保留——单占用场景与既有调用方/测试兼容）：`Candidates` 属性承载候选链清单，`Port` 属性**链耗尽态取首选候选口**（公共 API 形态稳定——`ReliabilityTests.cs:190` `Assert.AreEqual(port, exception.Port)` 现有断言语义保持；`E32` 测试不因重载破坏）。
- 终态消息走 `CoreMessage`/`CoreText` 新条目（E46：`CoreMessage.cs:56` `PortUnavailable` 枚举族＋`CoreText.cs:116` 访问器族——新条目列全部尝试过的候选口）；**六语言 resx 同步**——`Messages.resx`（默认）＋`Messages.es/fr/ja/ko/zh.resx` 共六份（E46 清单，两字母文化名——与 App 层 `App.resw` 六目录是两套资源面，O8 范围声明覆盖两套）。
- Faulted 后 announce/发现/传输全停（E14 清理路径现状语义——零失效端口宣告，与传输监听死亡一致）。

### 3.3 effectivePort 单源与宣告回写

**取值源与传递链**：

- `V2Server` 持有 `_effectivePort`（StartAsync 成功即定值，运行期只读，无锁——`_lifecycle` 串行闸内定值）。
- `LocalSendNode` 暴露公共查询 `public int? EffectivePort`（Running 态非空；Created/Faulted 态 null）。
- `ILocalSendProtocolAdapter.CreateDeviceInfo` 签名扩展为 `(DeviceIdentity identity, LocalSendOptions options, int effectivePort, bool announce = false)`（internal 接口自由改）；`Port = effectivePort`（E9 取值源单点落地）。
- `LocalSendNode.CreateLocalInfo`（E10，`:644`）从 `_server.EffectivePort` 取值传入——announce/register/prepare 六消费点（E10/E11）全部经此单源，每次宣告即时求值（`Func<DeviceInfoDto>` 委托调用时构造，`V2MulticastDiscovery.cs:134` announce 求值点、各 `RegisterAsync`/`PrepareUploadAsync` 请求时构造——运行时口变化即取新值），六调用点形态零改动。

**回写时机与 announce 零窗口语义（开放问题 O3 如实定档）**：

- 启动序现状：server 先（E14 `:112`）、discovery 后（`:113`）、announce 首发在 `StartDiscoveryAsync`（`:657`）——**announce 只在 TCP 启动成功后发出是现状结构事实**，备选链期间（TCP 候选逐一尝试中）零 announce。
- 窗口语义：备选链同步串行推进，每候选失败毫秒级（Kestrel 绑定失败即时抛出），全链典型耗时亚秒；此窗口内本机不宣告、不接收（无 TCP 监听）——与现状「启动中」窗口同性质，不引入新的可用性空洞。窗口内对端发来的连接按「服务未启动」失败，对端无 AirLane 设备条目过期机制损伤（`DeviceExpiration` 2 分钟，E15 维护清理——秒级窗口远小于过期窗）。
- 全链失败终态下发现宣告停止（E14 清理路径）——不发失效端口。

**Identity 展示面（E12）**：

- `LocalSendIdentity.Port` 语义「listening TCP port」（`Models.cs:139`）填 `EffectivePort`——启动成功后的 Identity 快照即实际监听口（App 层 `RunNodeSessionAsync` E29 `:129-137` dispatch 天然携带）。
- Starting 态过渡取值（评审 P2-4 定档）：`Identity` 属性取 `_server?.EffectivePort ?? _options.Port`——启动窗口内（server 未成、EffectivePort null）以**意图口**兜底，展示面不空；Running 后为实际口。Starting 态的 Identity 不参与 announce/register（宣告六消费点全部在 server 成功后可达），兜底值仅展示用，无协议面影响。

**needsRestart 判据拆分（E35，实况驱动）**：

- `NetworkSettingsSection.cs:90` `identity.Port != Props.Settings.Port` 在「默认口＋备选生效」态会误报需重启（实际口 53319 ≠ 配置口 53318）。
- 判据落点：runtime 状态新增 `AppliedPort` 快照（`AppRuntimeAction.Started` 扩字段，`StartSession` 时记 `sessionSettings.Port`——与 `AppliedMulticastGroup`/`AppliedReceivePin`/`AppliedNetworkWhitelist` 同族先例，`LocalSendNodeRuntime.cs:124-128`）；`needsRestart` 比对 `AppliedPort != Props.Settings.Port`（用户意图口），`identity.Port`（实际口）仅用于展示。
- 状态行升级：`NetworkSettingsSection` 服务器卡 description（E18 `:116-128`）Running 分支显示实际监听口（「运行中 · 端口 {port}」形态，新 resw 键）；备选生效（`EffectivePort ≠ 首选候选口`）状态行文案区分（「运行中 · 端口 {port}（备选）」）——Mac「静默降级不打扰，但可查」同口径：可查面=设置页状态行实际口，无弹窗。

**持久化语义**：`EffectivePort` 纯运行时状态，不持久化——每次启动重跑备选链，首选恒 53318（默认态）；`AppSettings.Port` 恒存**意图口**（用户配置口/默认口），不存备选结果（Mac 设计稿 3.3「数据形态」同口径）。

### 3.4 失败可见化（banner 选型）

**选型结论：主通道走 Runtime.Error → SettingsPage FloatingInfoBarHost InfoBar（现状通道，E21），辅 NetworkStatusPane/TrayFlyoutPanel 全局状态件细化；不采用 NetworkSettingsSection 内嵌 ListenError 行方案。**

理由：

1. 通道零新增：启动失败已走 `RunNodeSessionAsync` catch → `AppRuntimeAction.Failed(Message)`（E29）→ `Runtime.Error` → `SettingsPage.cs:47-55` InfoBar（Error 级、不可关闭、`NetworkStartFailed` 标题）——端口终态只是该通道的一个消息源，呈现代码全部现成。
2. 语义匹配：主监听失败是**节点级终态**（Faulted、无服务在运行）——浮层 InfoBar＋全局状态件（NetworkStatusPane E22 常驻左栏/顶栏+托盘 E23）是节点级状态的正确载体；WebShare ListenError 内嵌行（E20）承载的是**附属服务的持续可查状态**（WebShare 有独立开关与地址行上下文，E16/E17 范式注释明示「附属监听失败不拖垮分享状态机」）——主监听复用该形态会错位（主监听失败时设置页网络节本无地址行可嵌）。
3. 改动面对比：内嵌行方案需给 `NetworkSettingsSection` 新增 Error props 传递链（现 props 无 error 面，E18/E19）；主通道方案仅文案升级＋全局状态件文案细化。
4. 双端形态对齐（Mac 3.3 banner 三呈现位）：Win 三呈现位=NetworkStatusPane（全局常驻）＋SettingsPage InfoBar（详情）＋TrayFlyoutPanel（托盘）——同构对齐。

**呈现内容**：

- **终态（全候选耗尽/显式口占用）**：SettingsPage InfoBar 标题 `NetworkStartFailed`＋正文为候选链清单终态消息（`CoreText` 升级条目，3.2 节）；InfoBar 下方补处置指引文案（新 resw 键，六语言同步，E36 六目录）：关闭占用候选端口的进程 / 重启 AirLane / 检查防火墙——含 Windows Defender 首次监听授权弹窗指引（「首次在端口上监听会触发 Windows 防火墙『允许访问』提示，点允许属预期，非故障」——E36 `WebShareListenError` 文案形态先例）。
- **备选生效（非首选口在听）**：不打扰、可查——设置页网络节状态行显示实际端口（3.3 节状态行升级）；无弹窗无浮层。
- NetworkStatusPane `StatusText`（E22 `:293` Faulted→`NodeFaulted`）保持泛文案（全局件职责是状态色与入口，详情在设置页）；`SystemCritical` 色现状已对（`:31`）。

**硬编码 53317 文案面收敛（评审 P1-2③，纳入本件改动面）**：

- `PortInUseHint`（E43：`SendPageVisuals.cs:133` Faulted 态空态卡描述行消费；六语言 resw 键文案含字面 53317）——文案重写指新默认＋候选链语义（「检查端口 {port}（默认 53318，占用时自动备选 53319/53317/高位）是否被占用」形态，端口值参数化注入 `LocalSendOptions.DefaultPort`），与 3.2 终态消息/3.4 处置指引同文案族统一设计（O8 终稿）；六语言同步。
- `FavoriteDeviceDialog.cs:56` 端口输入框 placeholder 字面量 `"53317"`（E44）——改引用常量插值（`LocalSendOptions.DefaultPort`），消除字面双源。

### 3.5 设置页交互与存量迁移

**NumberBox 交互（E19 `:194-206`）**：

- 双文案判据保持值判别（`Port == LocalSendOptions.DefaultPort`）——与运行时显式/默认判据（`settings.Port != DefaultPort`）同构，零模型形态改动（不加显式标志字段）。
- 文案体系升级：默认态描述补「端口被占用时自动尝试备选端口」；显式态警告补「显式端口被占用时接收服务不启动（不自动换口）」——两态语义向用户如实交代（O1 推荐的落地面）。
- `SettingsPortDescription` 六语言重写（评审 P2-3）：现状文案「UDP and TCP port used for device discovery and file transfers」（E45，六语言同形）与 3.1 拆分后语义**自相矛盾**（UDP 组播口恒 53317 协议常量、不再随本设置走）——重写为 TCP-only＋备选说明（「File transfers listen on this TCP port; discovery multicast is fixed at 53317. If the port is busy, alternates are tried automatically」形态）；`SettingsPortWarning`（E45 `{port}` 参数化）自动跟随新默认，文案本身零改动。

**存量设置迁移（E25/E26/E27，开放问题 O2 推荐落地）**：

- 实况：`AppSettingsFile.Port` 无条件落盘（E26）——保存过任意设置的档内带 `Port: 53317`（旧默认值落盘）。
- 迁移落点：`AppSettingsStore.Load` 值归一——`stored.Port == 53317`（旧默认）→ 内存档 `Port = 53318`（新默认）＋置脏一次重写盘档（DPAPI 迁移 E27 `:69-97` 幂等同构：重跑时档内 53318＝新默认不再触发；中途崩溃半迁移态由值判据收敛）。
- **写盘条件落地（评审 P2-2）**：值归一必须并入 `portDirty` 脏标记机制——`AppSettingsStore.LoadCore` 的写盘短路判定（`:116` `!pinDirty && detected == loaded && stored?.FilePreviewPathsAreOverrides == true` → return 不写）在纯内存归一下恒满足（detected 与 loaded 同值），存量档**每次冷载重跑归一、盘档永不收敛**。定档：`stored.Port == 53317` 时置 `portDirty = true`（同 `pinDirty` 机制 `:74-97`），短路判定并入 `!portDirty`——归一一次落盘；CLI 与 GUI 共用此档（E47），迁移覆盖两入口。
- 歧义如实注记：「用户显式设回 53317」与「旧默认值落盘」不可区分，归一按默认处理。AirLane Windows 未发布，存量档全部为内部联调机产生（小T/联调环境），真用户显式改口面不存在；公开发布后旧默认值不再产生，歧义窗口自然闭合。
- `SettingsInputDraft`（E30）形态零改动（草稿/ApplyTo/校验链不变）；「默认值不落盘（Port 落 null 走缺省）」方案**不采用**——需改 `AppSettings`/`AppSettingsFile`/`SettingsInputDraft` 三层模型与 null 语义，值判别＋一次性迁移已达成同等目标且改动面最小。

### 3.6 对端子网探测序扩展（实况驱动新增件）

**现状**：`ProbeScannedHostAsync`（E13/E38，`LocalSendNode.cs:723-745`）以 `DeviceEndpoint(address, _options.Port, ...)` 单口探测对端——假设「对端监听口=本机配置口」；超时结构为每 host 单 CTS 共用 500ms 预算（`:728-729` 包住 probe＋register），外层 catch（`:740-743`）一次失败即弃该 host。

**问题**：默认口切 53318 后，子网扫描探不到 53317 上的 LocalSend 官方端（手机/官方客户端默认口）——组播 announce 仍在（3.1 拆分保互通），但**子网扫描兜底发现面断裂**（官方端静止未 announce 或组播丢包时，扫描是唯一发现路径）。且若沿用「每 host 单 500ms 预算＋失败即弃」结构扩展多口：Windows 防火墙默认对未知应用入站静默 drop（发送方表现为超时而非 RST）——首候选口吃满 500ms 即弃该 host，后续候选口根本不探，多口序形同虚设（评审 P1-1 实况）。Mac 侧 `candidateProbePorts` 多口探测是「对端发现不受备选端口破坏」的既成论据（E37）。

**落点（评审 P1-1 四点定档）**：

- 新增候选探测序函数 `CandidateProbePorts(options)`：https 模式 `[53318, 53319, 53317]`（备选链序＋Mac https 序对齐）；http 模式 `[53319, 53318, 53317]`（Mac **代码** http 序对齐，E37/E38——Mac 稿表述矛盾见 1.3-7 注记）；序尾追加 `options.Port` 去重兜底（企业内统一自选口的两台 AirLane 互扫场景——现状单口探测此场景可用，扩展后由尾插兜底保持）。
- **每口独立超时预算**：口循环内每候选新建 CTS，预算＝`DiscoveryTimeout`（500ms/口，非每 host 共享）；命中口的 register 沿现状共用该口预算（`:734` 语义）。
- **口内失败续探**：catch 从 host 外层（`:740-743`）移到口循环内层——单口失败（含超时/拒绝）记 logDebug 后继续下一候选口；全口耗尽才弃该 host；命中即注册返回（`RegisterAsync` `:734` 现状链路不变）。50 并发 gate（`:703`）不变。
- **成本推算**：本网段无监听口返回 connection refused（RST 即时，不吃预算），仅防火墙静默 drop 的口吃满 500ms——正常网络下每 host 三口的实际增量为毫秒级；**最坏全 drop 场景每 host 1.5s（3 口×500ms），/24 子网（254 host÷50 并发 gate）墙钟由约 2.5s 升至约 7.5s**，仍在子网扫描后台异步吞吐面内（`ScanSubnetsAsync` 为后台任务，不阻塞启动——E14 `:118` fire-and-forget 现状）。

### 3.8 CLI/Application 默认口双源收敛（评审 P1-2，实况驱动新增件）

**现状三路径实核**（手动指定对端地址时的默认口取值）：

| 路径 | 锚点 | 默认口来源 | 切 53318 后 |
|---|---|---|---|
| GUI 手动地址 | `SendDeviceResolver.cs:81-89`（E42，`:84`） | `LocalSendOptions.DefaultPort` | 自动跟随，零改动 |
| CLI URI 形态（`http(s)://ip[:port]`） | `CliTransfers.cs:69-70`（E39） | `LocalSendOptions.DefaultPort`（无显式口时兜底） | 自动跟随，零改动 |
| CLI 裸 IP/host 形态 | `CliTransfers.cs:73-74`（E39）→ `DeviceAddress.TryParse` | `DeviceAddress.DefaultPort = 53317`（E40 `:7`，**独立第二源**） | **不跟随——CLI 裸 IP 默认仍 53317，双源分裂** |

**落点**：

- `DeviceAddress.DefaultPort`（`AirLane.Application/DeviceAddress.cs:7`）收敛为 `LocalSendOptions.DefaultPort` 引用（常量折叠单源）——CLI 裸 IP 路径自动跟随新默认；`DeviceAddress.cs:39` 端口省略格式化判据（`port == DefaultPort`）随常量收敛自动跟随（新默认 53318 省略不写、53317 显式写出——格式化语义正确）。
- `DeviceAddress` 的另两个消费点（E41：`AppModels.cs:51` `AirLaneSettings.Port` 默认值、`AirLaneAppState.cs:157` `NormalizeSettings` 兜底）为**休眠面**——`AirLaneSettings`/`AirLaneAppState` 全仓无活跃消费方（仅 `PlatformServices` 接口声明与 `AirLaneJsonContext` 序列化声明）。定档：**注明休眠不改动**（避免对无消费方的抽象层做手术引入回归面）；常量收敛后休眠面取值自动同步，将来激活时无需二次迁移。
- 决策覆盖（D14）：三路径默认口在收敛后全部单源 `LocalSendOptions.DefaultPort`（53318）；用户显式带口（URI `:port`、`ip:port` 形态）不受影响（现状解析优先，E39/E42）。

### 3.9 WebShare 53319 与备选链互抢时序（边界定档）

- 备选链第二候选 53319 与 WebShare 固定明文口同值。互抢时序：主监听启动即绑（E14 `:112`）先于 WebShare 惰性启动（分享开启才绑，`LocalSendNode.cs:39-40` 注释）——
  - WebShare 已在运行（用户先开分享）→ 备选试 53319 得 EADDRINUSE（本机自占）→ 自动跳 53317，行为正确；
  - 备选先占 53319（WebShare 未开）→ 用户后开分享 → WebShare 绑定失败进 ListenError（E16 附属不拖垮范式，端口释放后重开可恢复）。
- 定档：**先绑先得＋现有 ListenError 恢复面承载，零特判**——互抢是低概率边缘（需默认口 53318 恰被占用且 WebShare 恰后开），现有范式已有如实可见与恢复路径；引入「WebShare 启用态预判跳过 53319」需读设置态入 Core 层，耦合不值。开放问题 O5 呈报拍板。

## 4 决策记录表

| # | 决策 | 拍板 | 依据 |
|---|---|---|---|
| D1 | 首选传输口 53318（`DefaultPort` 53317→53318），避让官方口 | BOSS 2026-12-14 | issue IL2JXX 目标；Mac `NetworkPorts.transferPort` 双端一致（E37） |
| D2 | 备选链 53318→53319→53317→一次随机高位（49152-65535），EADDRINUSE 按序重试 | BOSS 2026-12-14 | issue IL2JXX 目标；随机一次不扫描（Mac O4 同口径）；与探测序对齐（3.6） |
| D3 | UDP 组播收/发恒协议常量 53317（`V2Constants.DiscoveryPort` 新增），TCP 走备选链 | BOSS 2026-12-14 | issue IL2JXX 目标；协议常量实据（E34）；E6/E7 漂移隐患根除 |
| D4 | announce/register/prepare 端口字段取运行时 effectivePort（宣告单源 `CreateDeviceInfo` 落地） | BOSS 2026-12-14 | issue IL2JXX 目标；E9 取值源＋E10/E11 六消费点实核 |
| D5 | WebShare 53319 固定不动 | BOSS 2026-12-14 | 双端明文约定（E3）；附属服务零触碰 |
| D6 | 静默启动件不动 | BOSS 2026-12-14 | issue 来源段定档（Win 已达成目标形态） |
| D7 | 失败可见化主通道=Runtime.Error→SettingsPage FloatingInfoBarHost InfoBar（现状通道）＋NetworkStatusPane/Tray 全局状态件；不采用内嵌 ListenError 行 | 设计席（开放评审） | E21 通道现状在役；节点级终态 vs 附属持续状态的载体语义区分（3.4 理由） |
| D8 | 对端子网探测序扩展为多口序（https `[53318,53319,53317]`＋用户口尾插兜底）纳入本批 | 设计席（BOSS 范围呈报点） | E13 单口探测实况——默认口切换后官方端兜底发现断裂；Mac `candidateProbePorts` 先例（E37） |
| D9 | 显式改口判定走值判别（`Port != DefaultPort`）＋存量 53317 档一次性值归一迁移 | 设计席（开放问题 O1/O2 推荐落档） | E19 现状判据同构；E26 迁移面实核＋E27 幂等迁移先例 |
| D10 | needsRestart 判据拆分：runtime 新增 `AppliedPort` 意图口快照，`identity.Port`（实际口）仅展示 | 设计席（修订：评审 P2-6 锚点修正） | E35 误报实况驱动；`AppliedMulticastGroup` 同族先例依据锚点为 `LocalSendNodeRuntime.cs:124-128`（E28 是 `CreateOptions` 链路，快照族真源在 Runtime record） |
| D11 | 备选循环在 `StartAsync` 内同步推进，不引入独立 cooldown/重入闸 | 设计席 | E4 Kestrel 同步抛出 vs Mac NWListener 异步回调的结构差异（1.3-6）；`_lifecycle` 串行闸现成 |
| D12 | WebShare 53319 与备选链互抢按先绑先得＋现有 ListenError 恢复面承载，零特判 | 设计席（开放问题 O5 呈报） | E16/E17 附属不拖垮范式现成；互抢概率与耦合成本权衡（3.9） |
| D13 | `PortUnavailableException` fatal 语义保留，触发面收窄（默认口全链耗尽或显式口占用才抛出）；core-api.md 同步改写 | 设计席 | E31 文档语义面；E14 Faulted 路径不变 |
| D14 | CLI 三路径默认口收敛：`DeviceAddress.DefaultPort` 落地为 `LocalSendOptions.DefaultPort` 引用单源；`AirLaneSettings`/`AirLaneAppState` 面注明休眠不改动 | 设计席（修订：评审 P1-2） | E39/E40/E41/E42 三路径实核——双源分裂（GUI/CLI-URI 单源正确、CLI 裸 IP 第二源 53317）；休眠面无活跃消费方 |
| D15 | `PortUnavailableException` 新增 `(port, candidates, inner)` 构造重载承载候选链清单，`Port` 属性链耗尽态取首选口（API 稳定）；终态消息 `CoreMessage` 新条目＋`Messages.*.resx` 六语言同步 | 设计席（修订：评审 P2-1） | E46 Core 资源六份清单；`Exceptions.cs:37-48` 落点；`ReliabilityTests.cs:190` 现有断言语义保持 |
| D16 | 子网探测每口独立超时预算（500ms/口）＋口内失败续探（catch 移口内层），全口耗尽才弃 host | 设计席（修订：评审 P1-1） | E38 每 host 单 CTS＋外层 catch 即弃的实况——防火墙静默 drop 场景多口序失效；成本推算 3.6 节（最坏 7.5s/子网，后台异步面内） |

## 5 开放问题

| # | 问题 | 需谁定 | 推荐倾向 |
|---|---|---|---|
| O1 | 用户显式改口（设置页 NumberBox）与备选链关系 | BOSS | 显式口尊重用户意图，占用失败即 Faulted（现状语义保留）；默认口（未改）才自动备选——判据走值判别 `Port != DefaultPort`（3.5 节落地形态） |
| O2 | 存量设置迁移：已存 `Port=53317` 的档（实核：保存过任意设置的档必带旧默认值，E26） | BOSS | 值归一一次性迁移：53317 视为旧默认落盘，归一 53318＋置脏重写（DPAPI 幂等迁移同构，E27）；「默认值不落盘」方案不采用（三层模型改动面大，3.5 节权衡） |
| O3 | 备选期间发现面：announce 只在 TCP 成功后发（备选链期间零 announce） | 呈报定档 | 如实接受秒级零宣告窗口：备选同步串行毫秒级/候选，窗口远小于对端 `DeviceExpiration` 2 分钟——与「启动中」窗口同性质，非新增可用性空洞（3.3 节论证） |
| O4 | 全链失败（四候选全占用）终态形态 | BOSS | Faulted＋SettingsPage InfoBar 终态消息（候选链清单）＋处置指引（关占用进程/重启/防火墙授权指引）＋发现宣告停止（3.2/3.4 节） |
| O5 | 备选链第二候选 53319 与 WebShare 固定口互抢时序 | 评审 | 先绑先得＋现有 ListenError 恢复面承载，零特判（D12；Mac 侧同构形态） |
| O6 | 对端探测序扩展（3.6 节）是否纳入本批范围 | BOSS | 纳入——默认口切换后单口探测断官方端兜底发现，与「端口对齐」目的直接耦合；剥离则本批留下发现面回归 |
| O7 | http 模式探测序形态（Mac 对齐 `[53319,53318,53317]` vs 官方口前置） | 评审 | 对齐 Mac 序（双端一致优先）；Win 默认 https、http 为罕见配置，序差异影响面小 |
| O8 | 终态 InfoBar 处置指引与防火墙文案的 resw 键命名与文案终稿 | 实施批（评审过文案） | 走 `App.resw` 六语言同步（E36 目录）；文案形态复用 `WebShareListenError` 先例（error/port 参数化＋防火墙指引句式）。**范围声明（评审 P2-1 补）**：文案面覆盖两套资源——App 层 `App.resw` 六目录（InfoBar 指引、`PortInUseHint` 重写、`SettingsPortDescription` 重写）＋Core 层 `Messages.*.resx` 六份（E46：候选链终态消息新条目） |

## 6 入宪清单（NAMING，实施批落 docs/NAMING.md）

| 命名 | 类型 | 语义 |
|---|---|---|
| `V2Constants.DiscoveryPort` | 协议常量（internal） | LocalSend v2 组播发现固定端口 53317（组播收/发绑定与目标单源） |
| `LocalSendNode.EffectivePort` | 公共属性 | 运行时实际监听 TCP 端口（Running 态非空；意图口 `LocalSendOptions.Port` 的运行时对偶） |
| `AppRuntimeState.AppliedPort` | runtime 快照字段 | 本会话启动时的用户意图口快照（`AppliedMulticastGroup` 同族，needsRestart 判据用） |
| `CandidateListenPorts(options)` | 函数（internal） | TCP 监听备选候选序列（默认口四段链/显式口单候选——Mac `candidateListenPorts` 对偶命名） |
| `CandidateProbePorts(options)` | 函数（internal） | 对端子网探测候选口序（Mac `candidateProbePorts` 对偶命名） |

命名原则核对：品牌层无新增；技术语义直白（effective/candidate/applied 族与仓内 `AppliedMulticastGroup`、Mac `candidateProbePorts` 现有族对偶）；无航空隐喻误用。resw 键（O8）与 `CoreText` 新条目实施批按文案终稿命名入档。

## 7 验证计划

### 7.1 dotnet test 面（Core.Tests，Windows 席位执行）

- `ReliabilityTests`：
  - 现状保留：`OccupiedTcpPortProducesActionableException`（E32，显式随机口占用→Faulted→释放重试 Running——显式语义下行为不变）；
  - 新增：默认口备选链测试（占 53318 → Running＋`EffectivePort`＝备选口＋announce DTO `port` 字段＝备选口）；占 53318/53319/53317 三口＋注入定值高位口 → 全耗尽 Faulted＋`PortUnavailableException` 终态消息含候选清单；非占用异常（证书类注入）不进备选直接上抛；候选序纯函数（默认链/显式单候选/随机段范围）。
- 组播拆分断言：`V2MulticastDiscovery` 接收绑定与发送目标口恒 53317（TCP 口注入非默认值时组播口不变）；`DiscoveryStartFailed` 文案口为常量口。
- 探测序与续探（评审 P1-1⑤/D16）：https/http 序＋用户口尾插去重纯函数；**子网探测首候选超时后继续探测下一口**（注入首口 drop/超时桩＋次口命中桩——断言次口 probe 被调、设备注册成功）；每口独立预算（首口吃满 `DiscoveryTimeout` 后次口仍有完整预算）。
- announce/register/prepare 回写：`CreateDeviceInfo(effectivePort)` DTO 断言（E9 落点单测）；六消费点经 `CreateLocalInfo` 传递回归（`NodeIntegrationTests`/`ProtocolTests` 全量重跑）。
- 终态异常通道（评审 P2-1）：`PortUnavailableException` 新重载 `Candidates` 清单断言＋`Port`＝首选候选口断言（`ReliabilityTests.cs:190` 现有断言语义保持）；`CoreMessage` 新条目六语言 resx 键齐备（默认＋es/fr/ja/ko/zh）。
- `PublicApiBaselineTests`：新增公共成员（`EffectivePort` 等）后基线哈希同步更新（E33）。
- `WebShareTests`/`TransportReliabilityTests`/`PinSecurityTests` 全量回归（WebShare 口 53319 零触碰面验证）。

### 7.2 WinUI.Tests 面

- `AppSettingsStore` 迁移测试（评审 P2-2 强化）：存量 `Port:53317` 档 Load 归一 53318＋**盘档实际重写断言**（portDirty 触发 Write——迁移后重读文件，档内 `Port`＝53318；非内存态收敛）＋幂等（重跑不触发重写）；`Port:6000` 显式档不迁移；无档走新默认。
- `SettingsPageBehaviorTests`/`SettingsInputDraftTests` 扩展：端口行三态文案（默认/显式警告/备选生效实际口展示）；needsRestart 判据 `AppliedPort` 对比（备选生效态不误报）。
- 默认口三路径一致性（评审 P1-2④）：`SendDeviceResolver.TryParseAddress` 无口输入断言默认＝`LocalSendOptions.DefaultPort`（E42）；`DeviceAddress.DefaultPort` 常量收敛断言＝`LocalSendOptions.DefaultPort`（E40）；`DeviceAddress` 端口省略格式化判据随新默认（53318 省略、53317 显式）——CLI 路径（`CliTransfers`）无自动化测试工程承载，一致性由常量单源收敛保证＋联调 R8 复测（7.3）。
- resw 键文案重写断言：`SettingsPortDescription`/`PortInUseHint` 重写后六目录齐备且不含字面「53317」默认表述（`PortInUseHint` 参数化端口值断言）；新键六目录齐备（`LocaleRebuildSemanticsTests` 现有面）。

### 7.3 联调复测（与 Mac 端口批同场验收，Windows 席位＋ARM Mac 本机）

| # | 项 | 通过判据 |
|---|---|---|
| R1 | Win 独立默认启动 | 监听 53318；announce `port` 字段＝53318；组播收发恒 53317 |
| R2 | Win 端口备选 | 预占 53318 → Win 备选 53319 生效（设置页状态行显示实际口）→ 手机 LocalSend 发送成功（按 announce 字段直连）；**备选生效零打扰断言（评审 P2-8）：全程无弹窗、无浮层、无系统通知** |
| R3 | Win 全耗尽 | 预占 53318/53319/53317 → Faulted＋设置页 InfoBar 终态消息（候选清单）＋处置指引可见；无失效端口宣告 |
| R4 | Mac↔Win 同场 | Mac（端口批后）与 Win 互发互收各一次：双端默认态（53318↔53318）与一端备选态（Mac 占 53318 时 Win 备选/反之） |
| R5 | 官方端兜底发现 | 官方 LocalSend 端静默（不发 announce）→ Win 子网扫描多口序扫到官方端（53317）；**补防火墙 drop 场景（评审 P1-1④）：Windows 防火墙默认拒绝（首候选 53318 静默 drop、仅官方端 53317 可达）→ 首口超时后续探次口命中官方端** |
| R6 | WebShare 不回归 | WebShare 开启走 53319 明文链接正常；备选占 53319 后开分享得 ListenError 提示与恢复（先绑先得语义，O5 定档后复测） |
| R7 | 防火墙指引 | 全新系统首次启动（或高位口首次监听）触发 Defender 授权弹窗 → 允许后监听成功；文案指引与实际弹窗行为一致 |
| R8 | 静默启动件不回归（评审 P2-8，需求件 #6 验收闭环） | 冷启动至 Running 全程无窗口弹出（托盘常驻形态保持）；备选链执行期间同样零窗口 |
| R9 | CLI 裸 IP 默认口 | `airlane send <裸IP> <file>`（无端口）→ 探测/注册走 53318 新默认并传输成功（D14 常量收敛联调面） |

### 7.4 未验证项如实清单

- 本机（ARM Mac）无 Windows 构建环境：`dotnet build`/`dotnet test` 全部未本机验证——由 Windows 席位（小T）按 7.1/7.2 执行并回执。
- 7.3 R1-R9 为实机场景，同样由 Windows 席位执行回执；R4 双端同场需 Mac 端口批（Mac 设计稿 3.3 实施后）同窗口联调。
- EADDRINUSE 在 Windows 上的具体异常形态（`AddressInUseException` vs `SocketException.AddressAlreadyInUse`）已在 `ContainsAddressInUse`（E5）双覆盖，但备选循环的实机触发路径依赖 7.3 R2 实测留档。

## 8 实施规模核对（issue 粗估对表，含评审修订增量）

- Core：`V2Server` 备选循环＋`EffectivePort`＋`_application` 簿记（约 60-100 行）；`CreateDeviceInfo` 签名与常量（约 20 行）；`V2MulticastDiscovery` 拆分（约 10 行）；`LocalSendNode` 查询转发（约 20 行）；`Exceptions` 构造重载＋`CoreMessage`/`CoreText` 新条目（约 30 行）；探测序扩展＋口内续测（约 50 行）；文档同步（约 20 行）——合计约 210-250 行，落在 issue 粗估 150-300 行区间。
- UI/App/Application：`AppSettingsStore` 迁移＋portDirty（约 35 行）；`NetworkSettingsSection` 状态行/文案（约 40 行）；`DeviceAddress` 常量收敛（约 5 行）；`FavoriteDeviceDialog` placeholder（约 2 行）；App resw 六语言新键/重写（约 40 行）＋Core `Messages.*.resx` 六语言新条目（约 12 行）；runtime `AppliedPort`（约 15 行）——合计约 150 行，落在 issue 粗估 100-200 行区间。
- 测试：Core.Tests 新增/改造约 250-350 行（续测桩/异常重载/终态清单）；WinUI.Tests 新增约 150-200 行（迁移写盘断言/三路径一致性/文案断言）。
