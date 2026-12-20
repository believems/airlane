# AirLane 鸿蒙客户端核心逻辑设计稿（协议引擎与进程架构）

日期：2026-12-20 ｜ 状态：评审闭环过（1C/9I/8M 全采纳回写，2026-12-20）
归属：鸿蒙域（HarmonyOS 7 客户端）｜ 上位稿：`2026-12-11-harmonyos-client-research-design.md`（13 项功能全集/协议口径/架构候选 A/B）
证据源：`ai-spec/protocol.md`（协议事实，冲突以规范为准）+ AirSend 安卓 Rust daemon 调研（状态机与工程语义，仅语义级采纳不复制代码）+ macOS 母本源码锚点（PIN/Web/剪贴板语义）
姊妹稿：`2026-12-20-harmonyos-ui-design.md`（UI，A 稿）、`2026-12-20-harmonyos-poc-taskbook.md`（PoC，C 稿）

> 总纲约束（Gitee IL1ZZ5）：HarmonyOS 7 唯一基线不向下兼容；**类库
> 优先**（ohpm 逐能力域检索，自研仅限无库薄层，选型报备+许可入鸿蒙侧
> NOTICE）；LocalSend v2.2 零私有扩展+对官方端互操作硬闸；纯 ArkTS
> Stage+ArkUI 原生；设计按最终态全景出全、实施分阶段。

## 1. 总则

- **协议事实源**：`ai-spec/protocol.md`（发现 UDP 组播
  `224.0.0.167:53317`；传输 HTTPS；端点族 `/api/localsend/v2/`：
  register/prepare-upload/upload/cancel/prepare-download/download/info；
  纯二进制 body 无 multipart；PIN `?pin=`+401；sha256 422）。
- **AirLane 严格口径（不继承 AirSend 安卓弱口径，12-11 稿 §6.6 全表
  生效）**：服务端强制客户端证书+指纹 403；出站不信任一切（验指纹）；
  PIN 实现 401+会话级策略；接收 sha256 校验（422）；剪贴板判定文件名
  +MIME 双因子+64MB。
- **本稿范围**：协议引擎六域模块划分、传输状态机、进程架构、端口与
  证书策略、PIN/QR/Web 母本对齐、类库选型、UI 分层、持久化。UI 形态
  归 A 稿；架构语言候选（ArkTS 全自研 vs Rust NDK，12-11 稿 §5 留裁决
  §11-1）与本稿**进程拓扑**维度正交：两候选均为进程内形态，本稿推荐
  对两候选同时成立。
- AirSend campus fallback（prepare-upload 失败的备用通道）是私有
  扩展，对标准 LocalSend 客户端无互操作价值，**鸿蒙版不做**（互操作
  面按标准协议走，总纲零私有扩展）。

## 2. 协议引擎模块划分（六域）

> 分层对齐 12-11 稿候选 A 口径：protocol 模块零 UI 零策略；policy
> 注入接口对齐 AirSend `IncomingTransferHandler` trait 粒度（语义级）。

```
core/
├── discovery/     发现域
│   ├── MulticastAnnouncer   组播 announce（有 peer 30s/无 peer 5s 自适应；
│   │                        announce=true 才触发对端回应）+应用层自滤
│   │                        fingerprint（防自我发现）
│   ├── MulticastListener    组播监听→解析 DeviceInfo→入设备表
│   ├── RegisterFallback     单播 register 兜底（已知地址 POST /register，
│   │                        端口候选轮询+1s 超时+Connection:close）
│   └── SubnetProber         /24 切片主动探测（范围候选，依赖本地 IP 枚举，
│                             254 地址×并发×短超时；「无 peer 才扫」节流）
├── transfer/      传输域
│   ├── HttpServerSubset     HTTP/1.1 服务器子集（TLSSocketServer 承载；
│   │                        请求行+headers+Content-Length 定长 body；
│   │                        Connection:close 默认；状态码 204/400/401/403/
│   │                        409/422/429/500；body 上限留评审定值）
│   ├── UploadSession        入站会话（prepare-upload→token 闸→逐文件
│   │                        upload→sha256 校验 422→staging 落盘）
│   ├── DownloadSession      出站会话（prepare-upload 请求+每文件 token+
│   │                        并行 upload；失败按 retry spec 处置）
│   ├── CancelChannel        取消分档（queued=本地撤销无远端报文；
│   │                        inFlight=POST /cancel?sessionId=）
│   └── WebShareServer       独立明文 HTTP 53319（与主传输独立：长连接+长
│                             超时支持浏览器分钟级下载；见 §8.3）
├── identity/      证书域
│   ├── CertAuthority        自签证书生成（NDK OpenSSL 单点；RSA-2048 或
│   │                        EC P-256 留裁决；CN=别名；EKU 双值
│   │                        serverAuth+clientAuth；SHA-256 签名；3650 天）
│   ├── FingerprintKit       DER SHA-256 指纹（certFramework 解析+cryptoFramework
│   │                        摘要；fingerprint=证书 DER 的 SHA-256 十六进制）
│   └── IdentityVault        身份持久化（私钥+证书入 asset；出站出示与监听
│                             同一张证书；身份恒定防指纹漂移）
├── security/      PIN 域
│   ├── ReceiverPinGate      接收门（§8.1 母本纯函数语义）
│   ├── PeerPinMemory        发送侧按指纹 PIN 记忆（§8.1 母本语义）
│   └── AccessPolicy         接收门卫四档（off/trusted/ask/full+
│                             AwaitingAcceptance 决策超时）
├── session/       会话域
│   ├── TransferMachine      9 态状态机（§3）
│   ├── EventHub             事件总线（broadcast+序号；§5 事件流契约）
│   └── RetrySpec            重试规格（§3.6）
└── history/       历史域
    ├── HistoryStore         关系库读写（每方向限额剪枝 §3.5）
    └── HistoryProjection    活跃 transfers+持久 history 合并视图
policy/（策略注入，UI 侧装配）
├── IncomingTransferHandler 等价接口：authorize（门卫+PIN+指纹）/stagingPath/
│                            progress/completed/failed/cancelled
└── AutomationPolicy        剪贴板/截图自动发送（仅受信任目标）
```

## 3. 9 态传输状态机（协议引擎核心契约）

### 3.1 会话 9 态与文件级 5 态

- 会话态：`queued → preparing → transferring → (paused) →
  终态{completed | failed | cancelled | declined}`；**入站首态
  `awaiting_acceptance`**（Ask 档挂起等决策）。
- 文件级 5 态：`queued/transferring/completed/failed/cancelled`；
  终态收尾时逐文件归位（终态覆盖未完成文件子状态，已完成文件保留
  completed）。
- 鸿蒙 UI 映射（A 稿）：awaiting_acceptance→接收确认半模态；
  queued/preparing→批次页「排队中」+不定态进度（官方 LoadingProgress
  口径）；transferring→批次/接收页定值进度；paused→保留态（UI 暂不
  露出，为将来断点续传预留）；四终态→徽章三态+完成页/历史。

### 3.2 三条不变量（写进引擎，违规即断言失败）

1. **终态必经 finish 方法**：`transition` 拒绝直接进入终态，只有
   `finishCompleted/finishFailed/finishCancelled/finishDeclined` 四个
   收尾入口能置终态（收尾=文件归位+入库+摘表+剪枝原子序列）。
2. **进度单调不回退**：文件与会话两级进度 max clamp（新值小于旧值
   时保留旧值）。
3. **终态后一切写入被拒**：终态会话的进度回调/取消/重试请求全部
   拒绝（重试=新会话按 retry spec 重新入队，不复活终态会话）。

### 3.3 进度节流与事件流

- `set_file_progress` 100ms 节流发 `transfer_progress` 事件；传满
  （100%）立即发不节流。
- 事件集：`transfer_changed / transfer_progress / peers_changed /
  history_changed / config_changed` + `heartbeat`（心跳周期 10s，
  进程内保留为组件存活契约）。
- 每事件带单调递增 `sequence` 序号；UI 侧按序号丢弃乱序旧事件
  （事件契约语义继承自 daemon EventHub 模式，鸿蒙进程内实现）。

### 3.4 取消语义（分档）

- 出站 queued：本地撤销，**不产生远端 cancel 报文**（验收抓包验证）。
- 出站 transferring：发 `POST /cancel?sessionId=`，随后本地转
  cancelled（对端回终态为准）。
- 入站 awaiting_acceptance：决策「拒绝」→declined（对端收到 204
  拒绝 token 空）。
- 入站 transferring：本机侧取消入口不设（A 稿 S06 口径，与
  LocalSend 家族接收语义一致）；对端发起 /cancel 时本机会话转
  cancelled。

### 3.5 双向剪枝（历史限额）

- 终态入库后 `prune_recent`：**每方向保留 history_limit 条**终态
  记录（收/发各自限额，默认值对齐双端口径，实施定值入配置）。
- 剪枝只作用于持久历史，不作用于活跃会话视图。

### 3.6 retry spec

- 出站发起时克隆完整规格（目标/文件集/PIN 记忆态/负载形态）存
  `retry_specs`。
- 失败按错误码判 retryable：`file_not_found`（源文件已不存在）不
  可重试，其余（连接中断/超时/401 后补 PIN/5xx）均可重试。
- `retry_transfer` 用原 spec 重新入队为新会话；401 失败重试且对端
  PIN 未记住→先弹 PIN 对话框（A 稿 5.2）再入队。

### 3.7 出站并行与群发失败隔离

- 出站会话并发上限 **K=3**（对齐 macOS 母本 `OutboundTransferQueue`
  `outboundSessionLimit=3` 同值；超出台排队）。
- 群发遇 401（PIN）**不逐台弹窗**：该台直接记失败（failFast），
  失败隔离不阻断其余台；单台发送遇 401 弹 PIN 重试（对齐 M3A 定档
  +母本 main.swift 语义）。
- 批次终态三态汇总（全部成功/部分成功/全部失败）由事件流聚合。

### 3.8 入站决策超时

- Ask 档 awaiting_acceptance 无决策超时：安卓为 90s；**鸿蒙收紧为
  60s**（通知触达更及时+移动端确认场景更短；实施常量
  `INCOMING_DECISION_TIMEOUT_SECS=60`）。超时=declined（原因
  decision_timeout，入史）。对照说明：macOS 母本常驻 HUD 场景无
  对应超时常量（桌面常驻面板无超时消隐语义）——鸿蒙 60s 为移动端
  通知触达形态的取舍，与 macOS 桌面口径并存无冲突。

## 4. 进程架构决策（拓扑：收编 vs 独立）

### 4.1 选项

| 维度 | 甲：协议栈收编 App 进程 | 乙：ServiceExtensionAbility 独立进程 |
|---|---|---|
| 形态 | 单 HAP：协议引擎在 App 进程 Worker/TaskPool 线程运行；UI 与引擎进程内事件流 | 协议栈独立常驻进程+IPC Kit 桥（重演安卓 daemon+UDS 形态） |
| 常驻能力 | 传输期 DATA_TRANSFER 长时任务（bgMode=dataTransfer）维持组播监听+HTTPS 服务；空闲期不承诺常收（通知唤起补偿） | 理论上后台独立存活面更大 |
| 可用性 | 三方上架形态**完全可用** | **三方上架形态不可用**：ServiceExtensionAbility 属受限能力（需系统级授权，普通应用 AGC 上架不可声明）——待 PoC 环境实证 HarmonyOS 7 API level 下开放度，文档级结论为「不可用于三方应用」 |
| IPC 复杂度 | 无跨进程通道：安卓双 UDS（命令+反推）在鸿蒙无对应物也无需；事件流退化为进程内契约（序号+心跳+节流语义保留为组件间契约） | 需 IPC Kit 双向桥+独立进程生命周期管理（成本≈安卓 daemon 体系） |
| 与 12-11 架构候选关系 | 候选 A（ArkTS 自研）与候选 B（Rust NDK 进程内 FFI）**均为此形态** | 与候选 B 的进程外 daemon 形态（若走 Rust 独立进程）才需要 |

### 4.2 推荐（呈裁决 E1）

**推荐甲（协议栈收编 App 进程）**。理由：

1. 乙在上架形态不可达——ServiceExtensionAbility 受限于系统应用/
   特定授权场景（文档级结论+开工首日 DevEco 实证：API 标记
   systemapi 与否、截图入 PoC 报告——C 稿 §0 首日核验项），AirLane
   面向 AGC 上架分发，独立常驻进程路线没有落地面；即使技术上可行
   也承担被审核拒绝风险。
2. 甲的能力面够用：鸿蒙沙箱内 App 进程即可绑定组播 socket+起
   TLSSocketServer 监听；传输期以 DATA_TRANSFER 长时任务+实况窗
   维持（系统硬约束即为此设计）；空闲期不承诺常收是鸿蒙生态统一
   口径（12-11 稿 §7.4 已定），独立进程并不能突破该约束（乙的
   「常驻收益」在鸿蒙上不成立）。
3. 甲消除全部跨进程复杂度：无 IPC 桥、无进程生命周期对齐、崩溃域
   由 Worker 线程边界承担（引擎跑 Worker，UI 主线程崩溃不直接
   打断传输中的 socket 任务）。
4. 安卓拆 daemon 的动机（绕「无 root 不能常驻网络服务+剪贴板
   system_server 钩子」）在鸿蒙不存在：无 root 生态、剪贴板走前台
   会话级口径（A 稿 §10）。
5. **后置备案**：若未来确需后台网络常驻与 UI 分离（且华为对三方
   开放独立进程形态），再以当时开放的进程形态重演 daemon 路线；
   事件流契约（§3.3 序号+心跳语义）在进程内实现，未来跨进程迁移
   时语义不变。

## 5. 与 UI 分层（MVI+事件流）

```
[ArkUI 层]  @ObservedV2/@ViewModel 状态视图  ←─ 快照/事件驱动刷新
[Action 层] UI 意图 → dispatch（46 类 action 语义全集：门卫/发送/接受/
            拒绝/取消/重试/信任/PIN/设置…）
[Facade 层] Repository：事件驱动静默 refresh+getSnapshot 单请求全量
            （活跃 transfers+持久 history 合并）+乐观回显
[引擎层]    Worker 线程协议引擎（§2 六域）；EventHub 广播事件
```

- **同步模型**：事件到达→collectLatest→静默 refresh（单请求全量
  快照），不做增量 patch（语义继承 daemon「事件只做脏标记、快照做
  数据」模式，实现简单且一致性强）。
- 事件流节流链：引擎 100ms 节流（§3.3）→UI 层再按页面速率合并
  （批次页逐台行刷新、接收页 400ms 最短动画口径对齐官方进度条）。
- Toast/气泡/通知桥：Action 失败/成功统一全局事件反馈（A 稿 5.6-5.8）。
- 覆盖层与引擎的关系：接收确认半模态=awaiting_acceptance 态的 UI
  投影；对端 PIN 对话框=401 重试链的 UI 投影；状态机是唯一事实源，
  UI 全部由状态+事件驱动（MVI 单向）。

## 6. 端口分配表（含与安卓差异说明）

| 用途 | 端口 | 口径 |
|---|---|---|
| UDP 组播发现 | `224.0.0.167:53317` | 协议规范值（组播组 224.0.0.0/24） |
| TCP HTTPS 传输（监听+advertised） | `53317`（可配置） | 协议规范值；**鸿蒙默认 53317**（总纲 IL1ZZ5「HTTPS 53317」+protocol.md 规范值；AirLane 双端传输口均 53318——macOS `NetworkPorts.swift:5` 与 Windows `LocalSendOptions.cs:13` 同值，12-14 端口对齐批 IL2JXX 落定） |
| Web 分享（明文 HTTP） | `53319` | 总纲+双端口径（macOS 母本 `NetworkPorts.webSharePort=53319`）；**固定不配置**；分享开→监听，分享关→释放重绑 |
| 出站探测候选数组 | `[advertised, 53317, 53318, 53319]` | advertised=device.port **权威**；候选仅在 advertised 不可达/失配时兜底；**按响应形态判别**（TLS 握手+`/info` 端点形态）防误撞明文 Web 分享端口 |

**与安卓 53319 默认的差异（必写明）**：

- AirSend 安卓默认传输口 **53319 是 campus 变体私有约定**，非
  LocalSend 标准（其 announcement 候选 [53319,53318]、探测候选
  [53317,53318,53319]）。鸿蒙版**不继承**该默认：监听/advertised
  走规范值 53317。
- 53319 在鸿蒙版语义=Web 分享专用（与安卓 campus 传输口恰好同值
  不同语义）——故探测候选命中 53319 时必须按响应形态判别后才采信。
- AirLane 双端 53318 vs 鸿蒙 53317：advertised 权威直达+候选数组
  兜底已覆盖（双端 advertise 携带 53318，鸿蒙出站直连即达；
  advertised 不可达/失配时 53318 在候选数组内兜底）——端口差无需
  额外对齐动作。
- 53318 保留在候选数组以兼容 **AirLane macOS**（fork 遗留传输口
  `NetworkPorts.transferPort=53318`；其 advertise 携带该值，正常
  场景 advertised 权威直达，候选仅兜底）。
- 对官方 LocalSend（全部 53317）：advertised 权威直连，无需兜底。

## 7. 证书校验策略（决策点 E2）

- **接收侧（服务器）——无决策，AirLane 严格标准强制**：TLS 握手层
  要求客户端证书（TLSSocketServer `isBidirectionalAuthentication=true`）；
  `/prepare-upload` 请求体 `info.fingerprint` 与所出示证书指纹不一致
  →**403**（先于 PIN 与访问策略，12-11 稿 §6.2+protocol.md 客户端
  证书事实标准）。
- **发送侧（出站）——安卓现状=单防线**：AirSend 安卓出站 HTTP 完全
  不校验对端证书（danger_accept_invalid_certs+no_proxy），安全模型
  全押「指纹白名单」比对——即只比对 announce/register 带来的
  info.fingerprint 字符串，通道本身可被中间人替换证书而不被察觉
  （指纹值与证书解绑）。
- **鸿蒙定档（呈裁决 E2：指纹强制单档，终态）**：
  - **验指纹强制——载体：出站走 TLSSocket
    `secureOptions{skipRemoteValidation}`+`getRemoteCertificate()`
    自比指纹**：TLS 握手完成后取对端证书→算 DER SHA-256→与
    info.fingerprint 比对；不一致→断开连接记失败（防「指纹字符串
    可信但通道证书被替换」的解绑攻击）。实现等价官方
    certificatePinning（SHA-256）。`@ohos.net.http` 无
    skipRemoteValidation 通道（B 线查证），不承载出站校验档——其
    caPath 通道属证书链信任形态，已随单档化排除，仅存联调对照用途。
  - 定档理由：指纹强制即终态——与官方端一致、零新增信任面；
    LocalSend 无 CA 分发面，证书链可选档的 CA 来源存在缺口（首次
    连接前无 CA 可信源），故不设证书链增强档。
- 出站 HTTP 一律**出示本机证书**（与监听同一张身份，protocol.md
  客户端证书事实标准）；无「HTTPS 容忍匿名」档（LocalSendDotNet
  同口径）。

## 8. PIN / QR / Web（macOS 母本对齐——三项的母本均为本仓 macOS 版，安卓端无此三项）

### 8.1 PIN（接收门+发送侧记忆）

- **接收门（ReceiverPinGate，母本纯函数语义）**：`pinEnabled` 关→
  放行；启用且存储返回非空码→与提交值比对；启用但码不可得（nil/空
  ——读取失败按未配置处理的 fail-open 口径，与「启用未设码」防锁死
  共用分支）→放行。校验在 prepare-upload 入口（`?pin=`，错误/缺失
  401）。
- **存储**：PIN 本体入系统 Asset（设备锁绑定，AuthType 口径对齐
  12-11 稿 §7.3）；**描述与日志永不携带 PIN 值**。
- **发送侧记忆（PeerPinMemory，母本四 API 语义）**：按对端指纹
  `loadPin/savePin/deletePin/listPinnedFingerprints`；401 时自动作废
  记忆并重新弹窗（对端改 PIN 场景）；「记住」勾选默认开（A 稿 5.2）。
  存 asset 按指纹键。
- **会话级策略**：单台 401→弹窗重试；群发 401→failFast 该台记失败
  （§3.7）。
- **PIN 输入与确认卡的关系**：协议链路 PIN（401）先于 Ask 确认
  决策——UI 侧裁决 D1（A 稿 §11）：确认卡不含 PIN 输入。

### 8.2 QR 码（呈现连接信息）

- 母本语义：Web 分享页 QR 呈现完整连接地址（含端口）供对端扫码
  （macOS `WebShareQrCode`）。
- 鸿蒙：S11 二维码卡呈现 `http://<本机 IP>:53319`（口令开=带
  `/t/<token>`）；生成选型见 §9；扫码侧（扫他端 QR）范围候选待
  查证（scan Kit），首版不承诺。

### 8.3 Web 分享（53319 明文 HTTP 域）

- 独立明文 HTTP 服务：与主传输服务独立（监听生命周期=分享开启期间；
  长连接+长超时，支持浏览器分钟级下载——母本 WebShareServer 语义）。
- **浏览器必须走未加密 HTTP**（浏览器拒绝自签证书，protocol.md
  关键约束）——53319 固定不配置。
- 访问控制（母本 WebShareService 语义全套对齐）：
  - 口令开→分享链接携带 `/t/<8 位随机令牌>`（令牌本体即口令，
    日志脱敏 `/t/<redacted>`）；访客带令牌→免输口令。
  - 无令牌访问根路径→口令输入表单页（JS 装回 API 请求）。
  - **错令牌与错口令同计数：连续 3 次错误锁定 60 秒**（母本
    `maximumPinAttempts=3`/`pinLockoutDuration=60` 同值）；锁定窗口
    内请求→429。
  - 口令关（危险确认后）→局域网任何访客免口令直传。
- 访客上传链路：浏览器上传→**进接收门卫四档链路**（合成 Web 对端
  身份：alias 固定「Web browser」形态、合成指纹与真 peer 同为
  SHA-256 形态不可判来源——母本 webPeerAlias 语义；完成通知分流与
  来源文案共用）。
- Web 上传同样受剪贴板负载判定（clipboard.txt/png 识别）与 64MB
  预检。

### 8.4 剪贴板与截图（负载约定，双端同口径）

- 文本判定集：`clipboard.txt` / 官方 10-13 位纯数字名 `.txt`（版本
  差异双口径都兼容）；**整会话单文件+MIME text/plain+文件名形态+
  ≤64MB（67108864 同值常量）**；大小写不敏感；文本单文件填
  protocol `preview` 字段。
- 图片判定四形态：`clipboard.png`（自动同步统一形态）/
  `clipboard-image.<png|jpg|bmp|gif>` / `Mac_Clipboard_<数字>.png` /
  `clipboard_` 前缀+png|jpg|jpeg|gif|bmp 扩展（宽化兼容不校验日期
  结构）+MIME+64MB 同口径；图片不填 preview。
- 空剪贴板载荷直接拒收不进史（母本同语义）。
- 发送侧：64MB 预检超限不发并通知；文本发送固定包装 clipboard.txt
  （text/plain 单文件项）。
- 写回：文本→pasteboard `createData(MIMETYPE_TEXT_PLAIN)`；图片→
  `MIMETYPE_PIXELMAP`+image.createPixelMap（文档示例形态）。
- **抑制/去重**：写入前后标志/序列号抑制（防写回触发再监听）+
  双向 3 秒去重窗口（防回环）。
- 截图监视：单设备+必须 trusted+独立开关+glob 排除规则（`*`/`?`，
  整文件名匹配大小写不敏感；命中跳过并记活动）；监听形态 PoC ④
  （photoAccessHelper 相册变更通知），降级预案见 C 稿。

## 9. 类库选型表（类库优先总纲落地）

> 检索方法：逐能力域在 ohpm（含 OpenHarmony tpc 三方仓）检索，判据
> =维护活跃度/许可清洁/能力覆盖/无重量级传递依赖；**选型报备+许可
> 入鸿蒙侧 NOTICE**。当前结论如实：协议核心域无成熟可依赖库，界定
> 为自研薄层（对齐 12-11 稿候选 A/B 两形态的公共工作量项）。

| 能力域 | ohpm/系统能力候选 | 自研薄层界定 | 报备口径 |
|---|---|---|---|
| 组播 socket | 系统能力 `@ohos.net.socket` MulticastSocket（API 11+，bind/addMembership/TTL 全备） | 无自研 | 系统能力无 NOTICE 负担 |
| TLS 服务器/客户端 | 系统能力 `@ohos.net.socket` TLSSocketServer/TLSSocket（isBidirectionalAuthentication/getRemoteCertificate） | 无自研 | 同上 |
| HTTP 客户端（出站） | 系统能力 `@ohos.net.http`（clientCert/caPath/requestInStream） | 无自研；`@ohos/axios` 不采（便利层价值低于协议要求的低层控制面）；**出站校验载体=TLSSocket（§7 指纹自比）——`@ohos.net.http` 无 skipRemoteValidation、不承载出站校验档，仅联调对照** | 同上 |
| HTTP/1.1 服务器子集 | ohpm 检索无成熟服务器库（如实；检索关键词 http-server/ohos 待开工复核） | **自研薄层**（§2 transfer/HttpServerSubset：定长 body+Connection:close+八状态码） | 自研代码归鸿蒙仓 |
| 证书签发 | ArkTS 无签发 API（文档确认）；NDK OpenSSL（候选 A 单点 FFI）/Rust openssl（候选 B） | 自研调用薄层（NDK 单点小而深，12-11 稿 §7.3） | OpenSSL 许可入 NOTICE |
| 证书解析/摘要 | 系统能力 certFramework+cryptoFramework | 无自研 | — |
| QR 生成 | 三方 qrcode 生成库（OpenHarmony tpc 形态候选，MIT）**PoC 首周检索定名报备**；系统能力 scan Kit 生成侧待查证 | 兜底=内嵌轻量 QR 绘制纯 TS（MIT/自研） | 选定库许可入 NOTICE |
| 事件总线 | 系统能力 `@ohos.events.emitter` 可为进程内底座 | 序号+心跳+节流契约自研薄层（§3.3） | — |
| 状态管理 | ArkUI V2（@ObservedV2）内建 | 无自研 | — |
| JSON/DTO | 语言内建 | 平行 DTO（字段集以 protocol.md 为准，非标扩展不引入） | — |
| 持久化 | 系统能力 `@ohos.data.preferences`/`relationalStore`/`@ohos.security.asset` | 无自研 | — |
| glob 匹配 | 无成熟轻量库诉求 | 自研薄层（`*`/`?` 两通配符，<50 行） | 自研 |
| 通知/实况窗/卡片/分享 | 系统能力 notificationManager/Live View Kit/Form Kit/ShareExtensionAbility | 无自研 | — |
| 剪贴板/相册 | 系统能力 pasteboard/photoAccessHelper | 负载判定/抑制门自研薄层（§8.4） | — |

- 候选 B（Rust NDK）若中选：napi-rs/ohos-rs+openssl 归入引擎自研
  面，NOTICE 增补（vendored wylited/localsend crate 复用则 Apache-2.0
  声明+归属，12-11 稿 §3 红线）。
- **红线（总纲+12-11 稿 §3）**：不复制 AirSend 任何代码；协议实现按
  LocalSend v2.2 公开协议规范平行实现；MIT/Apache 归属入 NOTICE。

## 10. 数据模型与持久化选型

| 数据 | 存储 | 口径 |
|---|---|---|
| 本机 PIN 本体 | `@ohos.security.asset`（设备锁绑定 AuthType） | 描述/日志/管理面永不显示值；修改即旧 PIN 失效 |
| 对端 PIN 记忆 | asset（按指纹键） | 四 API 语义 §8.1；401 自动作废 |
| TLS 私钥+证书 | asset | 身份恒定防指纹漂移；出站需明文 key 文件→asset 取出落沙箱临时文件+用后即删（工程权衡，12-11 稿 §7.3） |
| 设备表（指纹/别名/备注/地址/端口/收藏/信任/lastSeen） | relationalStore | 信任与 PIN 记忆相互独立（取消信任不清 PIN，对齐 12-19 适配定案） |
| 传输历史 | relationalStore | 方向/对端指纹+别名/文件名/大小/时间/终态/原因；每方向限额剪枝（§3.5） |
| 非秘密设置（门卫档/双开关/目标/规则/语言/别名/Web 令牌） | preferences | 键值全量快照写；配置损坏恢复（默认档回退）语义继承 |
| 演示/会话态（批次/选中/确认挂起） | 内存（@ObservedV2） | 不持久化 |

## 11. 互操作硬闸（核心逻辑侧验收，与 A 稿 §12 同口径）

- 协议链路：鸿蒙↔Mac↔Win↔官方手机版，register→prepare-upload→
  upload→cancel 全链路发+收各一次；sha256 不符→422 实测（人为篡改
  body）；PIN 三档逐档各验一次（无 PIN（PIN 关）放行/错缺 PIN→401/
  对 PIN→放行）+发送侧记住 PIN 后免弹、对端改 PIN 后作废重记各一次；
  指纹不匹配→403 先于 PIN。
- 门卫四档：逐档各验一次（Off 拒/TrustedOnly 白名单拒与信任放行/
  Ask 确认/FullAccess 直存）+信任链（加信任→TrustedOnly 由拒转放
  行、撤信任→复拒，各验一次）。
- 端口：对官方端（53317）advertised 直连；对 Mac（advertised=53318）
  直连；对安卓 AirSend（advertised=53319+Web 同值）形态判别后采信
  ——安卓 AirSend 为探测兼容目标，不入硬闸三组验收（三组=Mac/Win/
  官方手机版）；Web 分享他机浏览器上传+下载。
- 状态机不变量：终态必经 finish（单测断言直接 transition 终态被拒）；
  进度回退被 clamp（单测）；终态后写入被拒（单测）；取消分档报文
  （queued 无远端报文抓包/inFlight 对端收到 /cancel）。
- 剪贴板：与 Mac 文本+图片互发；官方手机版剪贴板文本收；写回不触发
  再监听（抑制门实测）；64MB 边界预检。
- 节流与事件：100ms 节流单测（高速进度回调下事件间隔≥100ms，传满
  立即发）；序号单调单测。

## 12. 裁决点汇总（呈 BOSS 拍板）

| # | 议题 | 推荐 | 出处 |
|---|---|---|---|
| D1 | 接收确认卡 PIN 位置（401 先于确认卡） | PIN 协议层前置，确认卡剔除演示 PIN 块（UI 贴近原型其余部分） | A 稿 §11（共口径） |
| D2 | 默认门卫档+默认 PIN | 「每次询问」+PIN 默认关（原型演示值仅演示） | A 稿 §11 |
| D3 | 端口显示 53317+「LocalSend v2.2 兼容」 | 保留 | A 稿 §11（共口径） |
| D4 | 应用图标圆角 | 视觉隐喻优先（14-15px），按 AGC 图标规范按视觉隐喻出图、接受系统蒙版裁切，形态如实标注 | A 稿 §11 |
| E1 | 进程拓扑：收编 App 进程 vs ServiceExtensionAbility 独立 | **收编**（乙在上架形态不可用+收益不成立+消除 IPC 复杂度） | 本稿 §4 |
| E2 | 出站证书校验档 | **指纹强制单档**（终态：与官方端一致、零新增信任面；LocalSend 无 CA 分发面，证书链可选档 CA 来源缺口故不设） | 本稿 §7 |
| E3 | 入站决策超时（安卓 90s） | 收紧为 60s | 本稿 §3.8 |
| （承袭） | 架构候选 A/B、传输端口 53317 已有倾向、版本字段、body 上限、RSA vs EC 等 | 见 12-11 稿 §11 留裁决清单（未消项继续有效） | 上位稿 |

（完；本稿为纯设计文档，不含实现代码；协议事实源为
ai-spec/protocol.md，与规范冲突时以规范为准并回写；AirSend 仅作
语义级参考，锚点表述不构成代码来源。）
