# AirLane 鸿蒙客户端阶段 2 协议引擎批实施计划（逻辑层先行）

日期：2026-12-21 ｜ 状态：初稿（待评审闭环，未过评审禁派实施）
分支：doc/hmos-phase2-plan（自 main b6ce683 拉出）｜ 执行席：鸿蒙施工席（Windows 开发机 + DevEco Studio 26 / HarmonyOS 7 模拟器；任务书自包含交付模式）
派工席位：协调席（本计划为「实施者无法独自做出的决策」集合，非代码转录）

## Header

- **Goal**：落地鸿蒙端 LocalSend v2.2 协议引擎——逻辑层（emulator-independent，
  宿主机 hypium 单测可验）全量实现 + netstack 集成层（组播绑定/五端点
  TLS 路由/出站客户端/证书持久化）代码同步写出。运行时互操作验收
  （register→prepare-upload→upload→cancel 全链路+与 AirLane Mac/Win
  互传）**明确挂起真机**；当前可验验收面=host 单测全绿+构建闸。
- **Architecture**：B 稿六域模块（core/{discovery,transfer,identity,security,
  session}）+ policy 注入层 + netstack 集成层（设备 API 薄壳，逻辑下沉
  core）。进程形态=架构 A 定档（纯 ArkTS 收编 App 进程，E1 已决）。
  分层铁律：**core 零 UI、零设备 API 直依、零 PoC 设施依赖**——文件
  系统/摘要/存储/时钟全部经注入接口；netstack 承载 core 逻辑消费
  `@ohos.net.socket`/`@ohos.security.asset` 等系统能力。PoC 已验证模块
  按处置表转正（迁移/改造/扩展），非重写。
- **Tech Stack**：ArkTS（Stage 模型，API 26）、hypium host 单测
  （`entry/src/test/`，LocalUnit 形态——PoC 批 60/60 先例）、hvigorw
  CLI、`@ohos.net.socket`（MulticastSocket/TLSSocketServer/TLSSocket）、
  `cert`/`cryptoFramework`（解析/摘要）、`@ohos.security.asset`（身份
  持久化）。零新增三方 ohpm 依赖（B 稿 §9：协议核心域无成熟库，
  自研薄层已定档；本批不引入新库即无 NOTICE 增补面）。
- **Spec 路径**（单源，冲突以 spec 为准）：
  - `docs/superpowers/specs/2026-12-20-harmonyos-core-logic.md`（B 稿：六域/9 态契约/端口表/证书 E2/PIN 语义）
  - `docs/superpowers/specs/2026-12-11-harmonyos-client-research-design.md`（上位稿：§5 分工/§6 协议口径/§10 阶段 2/§11 留裁决）
  - `docs/superpowers/specs/2026-12-20-harmonyos-ui-design.md`（A 稿：仅接口/权限降级参考，UI 本身不做）
  - `ai-spec/protocol.md`（协议事实源，字段集/端点/错误码以它为准）
  - `docs/NAMING.md`（hmos 域命名宪章——新命名先入宪再用，任务 1 落地）
- **For agentic workers**：执行各任务时持 test-driven-development 纪律
  （红绿法：先写失败测试、跑验失败、再最小实现、跑验过、commit——
  步骤顺序不可跳）；逐任务小步推进，每任务独立 commit；测试形态一律
  hypium `describe/it/expect`，运行走「验证命令」节的 host 单测命令。

## Global Constraints（逐行钉值，全部任务的硬边界）

1. **基线**：HarmonyOS 7、API 26 唯一基线不向下兼容
   （`build-profile.json5` compatibleSdkVersion=26.0.1 已就位，不动）；
   bundleName `com.believems.hmos.airlane`（不动）。
2. **类库优先**：ohpm 逐能力域检索后方可自研薄层；选型报备+许可入
   鸿蒙侧 NOTICE。本批结论承袭 B 稿 §9：协议核心域自研薄层，零新增
   三方依赖；若实施中发现需引库，停下上报协调席，不擅自引入。
3. **PIN 永不入日志**：PIN 值不得出现在任何日志、错误消息、事件
   payload、测试断言输出中（B 稿 §8.1；测试用占位串如 `pin-stub`）。
4. **安全降级显式（E2 已决：指纹强制单档，终态）**：出站 TLS 握手后
   `getRemoteCertificate()`→DER SHA-256→与 `info.fingerprint` 自比，
   不一致断开记失败；**无「HTTPS 容忍匿名」档**；入站校验判序
   **403（指纹）先于 401（PIN）先于访问策略**（B 稿 §7/§8.1）。
   任何安全面降级（如 getRemoteCertificate 不可用）显式呈报，禁静默。
5. **AirSend GPL 只读零复制**：安卓 Kotlin 域 GPL-3.0（550/636 文件
   SPDX 头），仅设计级语义参考；Rust/Swift MIT 区参考附归属；
   本批全部代码为 AirLane 平行实现（上位稿 §3 红线）。
6. **不碰 macos/windows 两域任何文件**；commit scope 一律 `hmos`
   （docs 域任务用 `docs` scope——本批仅 NAMING.md 增补随任务 1 的
   hmos commit 走，PoC 批先例）。
7. **协议钉值**（protocol.md/B 稿 §6）：组播 `224.0.0.167:53317`（TTL
   255、loopback 开+应用层自滤 fingerprint）；传输口 53317 可配置
   （advertised 权威）；出站候选 `[advertised, 53317, 53318, 53319]`
   （advertised 不可达/失配才兜底，按响应形态判别防误撞 53319 Web 口）；
   端点族 `/api/localsend/v2/` 五端点（register/info/prepare-upload/
   upload/cancel——prepare-download/download 归 Web 分享批，本批不做）；
   文件传输纯二进制 body 无 multipart；`Connection: close` 默认无
   keepalive；状态码族 204/400/401/403/409/422/429/500；token=UUID v4；
   prepare-upload 响应只回接受的文件 token（部分接收语义）；version
   字段 `"2.2"`（Poc 实装值；联调批实测定档，承袭上位稿 §11-4 留裁决）；
   deviceType=`mobile`、protocol=`https`、download 默认 false；**零私有
   扩展**（campus fallback 不做）；协议事实冲突以 protocol.md 为准并回写。
8. **状态机钉值**（B 稿 §3）：9 态（awaiting_acceptance/queued/
   preparing/transferring/paused + 终态 completed/failed/cancelled/
   declined）+文件级 5 态；三不变量（终态必经 finish* / 进度 max
   clamp / 终态后写入被拒）；`PROGRESS_THROTTLE_MS=100`（传满 100%
   立即发、首次必发）；`INCOMING_DECISION_TIMEOUT_SECS=60`（超时=
   declined，原因 decision_timeout）；事件五类
   transfer_changed/transfer_progress/peers_changed/history_changed/
   config_changed + heartbeat（周期 10s）带单调递增 sequence；重试=
   新会话不复活终态；`file_not_found` 不可重试。
9. **队列钉值**（B 稿 §3.7）：出站并发上限 `OUTBOUND_SESSION_LIMIT=3`
   （macOS `OutboundTransferQueue` 同值）；queued 取消=本地撤销**无
   远端报文**；inFlight 取消=发 `POST /cancel?sessionId=`；群发遇 401
   该台 failFast 记失败不弹窗、失败隔离不阻断其余台；取消分档与
   三态汇总（全部成功/部分成功/全部失败）。
10. **staging 钉值**（B 稿 §2/PoC 已验证形态）：`.part` 流式写→fsync→
    sha256 摘要比对→冲突探测「stem (N).ext」循环→原子改名去 .part；
    校验不符**不删文件**仅标记（422 由路由层回）；失败清理 .part 残件。
11. **门卫与 PIN 钉值**（B 稿 §8.1/§8.2）：四档 off/trusted/ask/full
    （off→拒；trusted→白名单；ask→信任即放行否则确认；full→直存）；
    PIN 三分支（pinEnabled 关→放行；启用且存储非空码→比对（错/缺
    401）；启用但码不可得→**放行**——fail-open 防锁死分支）；发送侧
    按指纹记忆 PIN（load/save/delete/list 四 API；401 自动作废重弹）；
    「记住」勾选默认开归 UI 批。
12. **每方向历史剪枝**（B 稿 §3.5）：每方向 history_limit 条，默认
    500（对齐双端 OutgoingHistoryStore 上限口径）；本批仅做纯函数与
    handler 回调形态（D4 决策点推荐甲）。
13. **body 上限**：推荐 1GiB（对齐 AirSend `http.rs:153-154` 先例）——
    上位稿 §7.2 留「或更保守」未消，列决策点 D5 呈报。
14. **过程词禁令**：入库代码/注释/commit 零过程叙事（批次/原为/改为/
    临时），描述最终形态与设计理由。
15. **两层序号独立（阶段 2 裁定，钉死）**：TransferMachine 会话内序号
    （lastSequence/nextSequenceValue）PoC 保锚保留——61 项 expect 断言含
    序号单调，不可破——供会话内节流/排序内部用；EventHub 引擎级全局
    序号独立单源（跨会话）。**阶段 2 两层不交互**；接线
    （TransferMachine.onEvent 回调→EventHub.emit 引擎级重编号、UI 消费
    引擎级序号）归阶段 3 UI 装配批。评审建议「TransferMachine 放弃自产
    序号」不取——破 PoC 保锚（61 项断言含序号单调逐字迁移），会话内
    节流/排序即失去内部序号源。

## Review Focus（评审焦点：spec 隐含但任务测试最易漏的 5 类咬人面）

执行计划评审时逐条核以下输入/失败模式是否被 owning task 的测试钉死：

| # | 咬人输入/失败模式 | 期望行为 | 钉死的 owning task |
|---|---|---|---|
| R1 | 对端 DeviceInfo 容错输入：坏 JSON、缺 version/deviceModel/deviceType、port 非数字、fingerprint 大小写不一、announce 缺省 | 解析不崩：坏包返回 null 丢弃（组播噪声）；可选字段缺省值兜底（version=''、protocol='https'、download=false、announce=false）；fingerprint 比对统一 trim+lowercase 容错 | 任务 1（DeviceInfo 测试）+任务 8（fingerprintsMatch） |
| R2 | prepare-upload 部分接收与全拒：响应 files 只含部分文件 token；对端拒收回 403 | 发送侧只对有 token 的文件发起 upload；403 全拒=会话失败收尾（finishFailed，failureCode 归拒收类），不产生 upload 请求 | 任务 2（DTO 测试）+任务 10（队列编排测试）+任务 13（响应构造测试） |
| R3 | PIN 三分支与判序：启用但码不可得（读取失败）被误写为拒；指纹不匹配与 PIN 错同时发生 | 码不可得=放行（fail-open，与「启用未设码」共用分支——防锁死）；判序恒 403 先于 401 先于门卫 | 任务 6（三分支×判序矩阵测试） |
| R4 | 取消分档临界：queued 台取消恰逢并行窗空位启动（即将 inFlight）；终态会话再取消 | queued→inFlight 竞态互斥：撤销动作原子判排队位（未出队=本地撤销零报文；已出队=走 cancelInFlight 发远端 /cancel）；终态后取消被拒（不变量③） | 任务 10（队列竞态测试，注入受控 executor 复现临界） |
| R5 | staging 异常路径：写盘中断（abort/抛错）残留 .part、sha256 不符、重复 open、finish 后复用 | abort 与 finish 内部异常均清理 .part 残件；校验不符不删文件仅 sha256Matched=false（422 语义归路由层）；一次 open 对应一次 finish/abort，终态后实例拒复用 | 任务 9（内存 fake 文件系统注入复现四路径） |

## File Structure

```
harmonyos/entry/src/main/ets/
├── core/                        逻辑层（零 UI 零设备 API 直依零 PoC 设施依赖）
│   ├── Text.ets                 新建：encodeUtf8/decodeUtf8 纯函数（PocText 迁移）
│   ├── discovery/
│   │   ├── DeviceInfo.ets       转正迁移：设备信息模型+JSON 编解码+容错+自滤判定
│   │   └── PeerRegistry.ets     转正扩展：内存设备表（lastSeen/信任/收藏/自滤）
│   ├── transfer/
│   │   ├── ProtocolMessages.ets 新建：prepare-upload 请求/响应 DTO+FileMetadata+token 生成
│   │   ├── Staging.ets          转正改造：staging 编排（StagingFs/StagingDigest 注入）+冲突重命名纯函数
│   │   └── OutboundQueue.ets    新建：K=3 出站队列调度器+取消分档+失败隔离+三态汇总
│   ├── identity/
│   │   ├── Fingerprint.ets      转正拆分：bytesToHex 纯函数+指纹编排（DigestSource 注入）+比对容错
│   │   └── IdentitySource.ets   新建：身份供给接口（certPem/keyPem/fingerprintHex）
│   ├── security/
│   │   ├── AccessPolicy.ets     新建：门卫四档决策纯函数
│   │   ├── ReceiverPinGate.ets  新建：接收 PIN 门纯函数（三分支）
│   │   └── PeerPinMemory.ets    新建：发送侧按指纹 PIN 记忆（PinStore 注入）
│   ├── history/
│   │   └── HistoryPrune.ets     新建：每方向 500 条限额剪枝纯函数
│   └── session/
│       ├── TransferMachine.ets  转正迁移：9 态状态机（PocTransferMachine 去前缀）+决策超时扩展
│       ├── RetrySpec.ets        新建：retryable 判定+决策超时判定+PinPromptPolicy
│       └── EventHub.ets         新建：事件总线（五事件+heartbeat+单调序号）
├── policy/
│   └── IncomingTransferHandler.ets  新建：策略注入接口（authorize/stagingPath/progress/completed/failed/cancelled）
├── netstack/                    集成层（设备 API 薄壳；逻辑已下沉 core；运行验收挂真机）
│   ├── MulticastAnnouncer.ets   转正拆分：组播 announce+监听（PocMulticast 迁移，PocLog 剥离）
│   ├── HttpWire.ets             新建：HTTP/1.1 报文解析/构造纯函数（PocTlsServer/Client 内嵌函数抽离）
│   ├── HttpServerSubset.ets     转正扩展：TLSSocketServer 五端点路由（PocTlsServer 扩展 2→5 端点）
│   ├── TlsOutboundClient.ets    转正扩展：出站 TLSSocket 三请求+E2 指纹自比（PocTlsClient 扩展）
│   ├── IdentityVault.ets        新建：asset 身份持久化+沙箱临时文件+用后即删+CertIssuer 注入
│   ├── DeviceStagingEnv.ets     新建：StagingFs/StagingDigest 设备真实现（fileIo/cryptoFramework 薄壳）
│   └── CertDigest.ets          新建：DigestSource 的 cryptoFramework 实现+EncodingBlob→DER→指纹封装
└── poc/                         PoC 自检台（保留，改 import 指向 core/netstack——真机验收载体）
```

测试落点统一 `harmonyos/entry/src/test/*.test.ets`（host 单测，PoC 批
60/60 先例路径），`List.test.ets` 逐任务追加注册。

### PoC 资产处置表（转正/复用/保留边界）

| PoC 模块 | 处置 | 衔接说明 |
|---|---|---|
| PocTransferMachine | **转正迁移**→core/session/TransferMachine | 9 态+三不变量+100ms 节流 100% 保留（61 项 expect 断言（15 用例）同步迁移保锚）；仅去 Poc 前缀+扩决策超时（任务 3/4） |
| PocStaging | **转正改造**→core/transfer/Staging | 编排语义（.part→fsync→摘要→冲突→原子改名）保留；fs/摘要改注入接口（host 可测化）；剥离 PocLog（任务 9） |
| PocFingerprint | **拆分转正**→core/identity/Fingerprint+netstack/CertDigest | pocBytesToHex 纯函数直接复用去前缀；certFramework/cryptoFramework 调用归 netstack 承载（任务 8，re-export 兼容壳过渡至任务 9 删） |
| PocDeviceInfo | **转正迁移**→core/discovery/DeviceInfo | 字段集已按 protocol.md 核实，容错解析形态保留；扩 isOwnAnnouncement 自滤（任务 1） |
| PocPeerRegistry | **转正扩展**→core/discovery/PeerRegistry | 指纹键控+lastSeen 形态保留；扩信任/收藏位（任务 11） |
| PocMulticast | **转正拆分**→netstack/MulticastAnnouncer | bind/addMembership/TTL/loopback 承载形态保留；announce 间隔决策抽纯函数；PocLog 剥离改注入回调（任务 12） |
| PocTlsServer | **转正扩展**→netstack/HttpServerSubset | 双向握手+getRemoteCertificate 已验证形态保留；端点族 info/register 两端点扩至五端点+状态码族（任务 13） |
| PocTlsClient | **转正扩展**→netstack/TlsOutboundClient | bind 0.0.0.0:0+connect 超时双保险+skipRemoteValidation 形态保留；info/register 两请求扩至三请求+指纹不匹配即断开（E2 强化：PoC 仅记录，生产记失败断连）（任务 14） |
| PocIdentity | **保留**（poc/ 预置证书联调形态）+新增 netstack/IdentityVault（asset 生产形态） | 两形态同归 IdentitySource 接口（PoC 任务书「两步走」先例延续；D1 决策点定签发形态） |
| PocText | **迁移**→core/Text.ets；poc/PocText.ets **改 re-export 兼容壳保留至阶段 4**（PocClipboard/PocPlainHttpServer/PocDiscovery 等保留件仍消费 pocEncodeUtf8/pocDecodeUtf8，消费归零后删壳），非本批删除 | utf8 编解码纯函数无设备依赖 |
| PocLog | **保留 poc/**，core/netstack 零依赖 | 自检台设施；引擎日志经注入回调，生产日志形态归后续批 |
| PocHttpCompare | **保留 poc/**（联调对照通道，B 稿 §7 定位） | 非生产面不动 |
| PocClipboardRules/PocQr/PocShare* | **保留 poc/ 不动**（阶段 4 域） | 本批零接触 |

## 任务分解（14 任务按依赖序；每任务一个 commit，TDD 红绿法）

> 每任务通用尾步（不在各任务重复展开）：
> ① 跑 host 单测（验证命令 A）全绿；② 跑构建闸（验证命令 B）0 错误；
> ③ `git add` 白名单仅本任务 Files 列表（禁 `-A`）；④ commit
> `feat(hmos): <中文最终形态描述>`。

### 任务 1：DeviceInfo 模型与 JSON 编解码+全批命名入宪（discovery 域）

Files:
- Create: `harmonyos/entry/src/main/ets/core/Text.ets`
- Create: `harmonyos/entry/src/main/ets/core/discovery/DeviceInfo.ets`
- Create: `harmonyos/entry/src/test/DeviceInfo.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Modify: `harmonyos/entry/src/main/ets/poc/PocText.ets`（**改 re-export 不删除**——`pocEncodeUtf8/pocDecodeUtf8` 转为 core/Text 两函数的别名导出；PocClipboard/PocPlainHttpServer 等保留件继续消费旧名）
- Delete: `harmonyos/entry/src/main/ets/poc/discovery/PocDeviceInfo.ets`
- Modify（import 波及面，本任务内一次改齐）：`pages/PocDiscovery.ets`、`poc/discovery/PocMulticast.ets`、`poc/discovery/PocPeerRegistry.ets`、`poc/tls/PocTlsServer.ets`、`poc/tls/PocTlsClient.ets`、`poc/tls/PocHttpCompare.ets`（以上改指 core/discovery/DeviceInfo；`makeOwnDeviceInfo` 纯函数随迁可导）
- Modify: `docs/NAMING.md`（鸿蒙域阶段 2 命名表一次入宪——本批全部新名，见下方清单）

Interfaces:
- Produces:
  - `export interface DeviceInfo { alias: string; version: string; deviceModel: string; deviceType: string; fingerprint: string; port: number; protocol: string; download: boolean; announce: boolean; }`（字段集=protocol.md §设备信息对象，零私有扩展）
  - `export function deviceInfoToJson(info: DeviceInfo): string`
  - `export function deviceInfoFromJson(text: string): DeviceInfo | null`
  - `export function isOwnAnnouncement(info: DeviceInfo, ownFingerprint: string): boolean`（自滤：指纹 trim+lowercase 容错比对）
  - `export function makeOwnDeviceInfo(fingerprint: string, model: string, announce: boolean, alias: string, port: number): DeviceInfo`（model/alias/port 归调用方注入——PoC 形态 alias/port 硬编码于函数体（POC_ALIAS/POC_TRANSFER_PORT），core 化后两值入参；**pocDeviceModel() 不迁移**（deviceInfo.productModel 属设备 API，core 零设备 API 直依；自检台侧内联取 productModel）。全仓 5 个调用点须补齐 alias/port 两参：`pages/PocDiscovery.ets:530,548`（自检台保留件，补 `POC_ALIAS, POC_TRANSFER_PORT`——常量经 core/discovery/DeviceInfo 或 poc 侧保留导出消费）；`poc/discovery/PocMulticast.ets:136,173` 与 `poc/tls/PocTlsServer.ets:164`（随任务 12/13 迁移重写，改用注入的 alias/port 值，迁移重写前先按 POC_ALIAS/POC_TRANSFER_PORT 等值补参保编译）。所有调用方按自检台 POC_ALIAS/POC_TRANSFER_PORT 或 netstack 注入值补齐 alias/port，实施后 grep 全仓 `makeOwnDeviceInfo(` 核零遗漏）
  - `export function encodeUtf8(text: string): Uint8Array` / `export function decodeUtf8(bytes: Uint8Array): string`
  - 常量：`DISCOVERY_PORT=53317`、`MULTICAST_GROUP='224.0.0.167'`、`PROTOCOL_VERSION='2.2'`、`DEVICE_TYPE_MOBILE='mobile'`、`DEFAULT_PROTOCOL='https'`（`TRANSFER_PORT=53317` 同组——B 稿 §6 鸿蒙默认传输口）
- Consumes: 无（首块基石）

TDD 步骤:
1. [ ] 写失败测试 `DeviceInfo.test.ets`：
   - `decodeRoundtrip_validAnnouncement`：合法 announce JSON→对象→再序列化字段全等（version/deviceModel/deviceType 全在场）
   - `malformedJson_returnsNull`：`'not-json{'`→null；空串→null
   - `missingOptionalFields_getDefaults`：仅 alias/fingerprint/port 三必需字段的 JSON→version=''、deviceModel=''、deviceType=''、protocol='https'、download=false、announce=false
   - `missingRequiredFields_returnsNull`：缺 alias / 缺 fingerprint / 缺 port 各一例→null
   - `isOwnAnnouncement_caseInsensitive`：`'ABCD…'` vs `'abcd…'`→true；异指纹→false
   - `encodeUtf8_roundtrip`：中英混排串 encode→decode 全等
2. [ ] 跑 host 单测验失败（新测试红、存量 60 用例保持绿）。
3. [ ] 实现：`core/Text.ets` 落 encodeUtf8/decodeUtf8（PocText 两函数纯逻辑迁移）；`PocText.ets` 改为别名 re-export（`export { encodeUtf8 as pocEncodeUtf8, decodeUtf8 as pocDecodeUtf8 } from '../core/Text'`）；`DeviceInfo.ets` 迁移 PocDeviceInfo 容错解析形态（必需字段判缺返回 null）+`makeOwnDeviceInfo` 参数化（alias/port 注入——全仓 5 个调用点同步补参：`PocDiscovery.ets:530,548` 补 `POC_ALIAS, POC_TRANSFER_PORT`（常量经 core/discovery/DeviceInfo 或 poc 侧保留导出消费）；`PocMulticast.ets:136,173`/`PocTlsServer.ets:164` 先按 POC_ALIAS/POC_TRANSFER_PORT 等值补参保编译，任务 12/13 迁移重写时改用注入值；实施后 grep 全仓 `makeOwnDeviceInfo(` 核零遗漏）+新增 `isOwnAnnouncement`；删 PocDeviceInfo.ets，六个波及文件 import 改指新位；`pages/PocDiscovery.ets` 新增 `import { deviceInfo } from '@kit.BasicServicesKit'`，pocDeviceModel() 四处调用（:359,:363,:530,:548）改为 `deviceInfo.productModel`（pocDeviceModel 不迁移，设备 API 归自检台侧内联）。
4. [ ] 跑 host 单测验过+构建闸。
5. [ ] NAMING.md 鸿蒙域阶段 2 命名表入宪（一次写全本批，逐名登记）：core/ 六域+policy 目录名（discovery/transfer/identity/security/session/history/policy）；`DeviceInfo`/`deviceInfoFromJson`/`deviceInfoToJson`/`isOwnAnnouncement`/`makeOwnDeviceInfo`/`DISCOVERY_PORT`/`MULTICAST_GROUP`/`TRANSFER_PORT`/`PROTOCOL_VERSION`/`DEVICE_TYPE_MOBILE`/`DEFAULT_PROTOCOL`；`Text`/`encodeUtf8`/`decodeUtf8`；`TransferMachine`/`TransferSessionState`/`TransferFileState`/`TransferEventKind`/`PROGRESS_THROTTLE_MS`/`PROGRESS_FULL`（任务 3 转正名）；`decisionTimedOut`/`isRetryableFailure`/`retryFailureReason`/`INCOMING_DECISION_TIMEOUT_SECS`/`PinPromptPolicy`；`EventHub`/`EventKind`/`EngineEvent`/`HEARTBEAT_PERIOD_SECS`/`acceptsEvent`；`FileMetadata`/`FileMetadataTimes`/`PrepareUploadRequest`/`PrepareUploadResponse`/`makeFileMetadata`/`generateToken`/`acceptedFileIds`；`Staging`/`StagingFs`/`StagingDigest`/`StagingEnv`/`StagingResult`/`makeConflictFreeName`/`sha256ExpectationMatches`；`Fingerprint`（模块）/`bytesToHex`/`fingerprintOfDer`/`DigestSource`/`IdentitySource`/`fingerprintsMatch`；`AccessGate`/`AccessDecision`/`evaluateAccess`/`PinCheckInputs`/`checkReceiverPin`/`inboundRejectStatus`；`PeerPinMemory`/`PinStore`；`OutboundQueue`/`OUTBOUND_SESSION_LIMIT`/`OutboundSessionKind`/`OutboundSpec`/`OutboundResult`/`OutboundExecutor`/`CancelOutcome`/`SendBatchOutcomeKind`/`summarizeBatch`；`PeerRegistry`/`PeerRecord`；`IncomingTransferHandler`/`IncomingRequest`/`AuthorizationDecision`/`AuthorizationResult`/`AcceptedFile`/`SavedFileSummary`；`HistoryPrune`（模块）/`HistoryEntryRecord`/`pruneRecent`/`HISTORY_LIMIT_PER_DIRECTION`；netstack 七件（`MulticastAnnouncer`/`HttpWire`/`HttpServerSubset`/`TlsOutboundClient`/`IdentityVault`/`DeviceStagingEnv`/`CertDigest`/`CertIssuer`）+`CryptoDigestSource`/`fingerprintOfEncodingBlob`+`nextAnnounceIntervalMs`/`parseHttpRequest`/`buildHttpRequest`/`buildHttpResponse`/`HttpRequestParts`/`V2_API_PREFIX`/`HTTP_BODY_LIMIT_BYTES`/`UploadRoute`/`uploadRequestRoute`/`cancelRequestRoute`/`routePrepareUploadSecurity`/`RouteSecurityInputs`/`buildPrepareUploadResponse`/`PreparedResponse`/`uploadTokenValid`/`candidateOutboundPorts`/`prepareUploadPath`/`shouldDisconnectOnFingerprintMismatch`。备注：上表 netstack 公开符号已覆盖；执行席逐任务落地后回补被跨模块消费的私有辅助符号（仅当跨模块消费时入宪）。
6. [ ] commit `feat(hmos): 协议引擎逻辑层基石——DeviceInfo 模型与 JSON 容错编解码（组播自滤判定+utf8 纯函数层），阶段 2 全批命名入宪`

### 任务 2：协议消息 DTO（prepare-upload/upload/cancel 线上形态）（transfer 域）

Files:
- Create: `harmonyos/entry/src/main/ets/core/transfer/ProtocolMessages.ets`
- Create: `harmonyos/entry/src/test/ProtocolMessages.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - `export interface FileMetadataTimes { modified: number; accessed: number; }`
  - `export interface FileMetadata { id: string; fileName: string; size: number; fileType: string; sha256: string | null; preview: string | null; metadata: FileMetadataTimes | null; }`（字段集=protocol.md §prepare-upload；fileType 枚举 image/video/audio/others/file）
  - `export interface PrepareUploadRequest { info: DeviceInfo; files: FileMetadata[]; }`
  - `export interface PrepareUploadResponse { sessionId: string; files: Record<string, string>; }`（id→token，只含被接受文件——部分接收语义）
  - `export function makeFileMetadata(id: string, fileName: string, size: number, fileType: string, sha256: string | null, preview: string | null): FileMetadata`（metadata 可选缺 null）
  - `export function prepareUploadRequestToJson(req: PrepareUploadRequest): string`（sha256/preview null 时字段不序列化——官方 wire 形态；metadata null 不序列化）
  - `export function parsePrepareUploadRequest(text: string): PrepareUploadRequest | null`（坏 JSON/缺 info/缺 files→null；files 逐项缺 id/fileName/size/fileType→null；sha256/preview/metadata 缺省 null）
  - `export function prepareUploadResponseToJson(resp: PrepareUploadResponse): string` / `export function parsePrepareUploadResponse(text: string): PrepareUploadResponse | null`（缺 sessionId/缺 files→null）
  - `export function generateToken(randomSource: () => number = Math.random): string`（UUID v4 形态：8-4-4-4-12 十六进制，第 13 位固定 '4'，第 17 位 variant 位 [89ab]；随机源参数化——host 测试注入确定性假源断言形态，设备侧默认 Math.random。token 安全语义（对端猜 token 伪造 upload）由双向证书 TLS 通道+会话绑定承担，非密码学随机可接受——口径显式钉死不静默）
  - `export function acceptedFileIds(response: PrepareUploadResponse): string[]`（响应 token 子集提取——R2 咬人面的发送侧判定输入）
- Consumes: `DeviceInfo`（任务 1）

TDD 步骤:
1. [ ] 写失败测试：`roundtrip_fullRequest`（全字段请求 toJson→parse 全等，null 字段在 wire 上不出现——断言序列化串不含 `"sha256"` 键名当 sha256=null）；`roundtrip_partialAcceptResponse`（files 只含 2/3 文件 token→parse 后 acceptedFileIds 恰为该 2 项）；`emptyFilesResponse_parses`（files 空对象→parse 成功、acceptedFileIds 为空数组——协议解析容错边界形态；403 全拒不走此路径）；`badJson_returnsNull`；`missingMandatoryFileField_returnsNull`（缺 size 一例）；`generateToken_shapeAndUniqueness`（确定性假源注入断言 UUID v4 形态（第 13 位 '4'、第 17 位 variant）；默认源 100 次无重复）。
2. [ ] 跑验失败。
3. [ ] 实现（JSON 编排+容错分支与 DeviceInfo 同风格；generateToken 按签名随机源参数化——`cryptoFramework` 设备 API 不入 core，host 单测经参数化可验形态）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): prepare-upload 协议消息 DTO——请求/响应线形态编解码（null 字段不出 wire+部分接收 token 子集提取）与 UUID v4 token 生成`

### 任务 3：TransferMachine 转正迁移（session 域）

Files:
- Create: `harmonyos/entry/src/main/ets/core/session/TransferMachine.ets`
- Create: `harmonyos/entry/src/test/TransferMachine.test.ets`
- Delete: `harmonyos/entry/src/main/ets/poc/transfer/PocTransferMachine.ets`
- Delete: `harmonyos/entry/src/test/PocTransferMachine.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（import 改指 core/session/TransferMachine）

Interfaces:
- Produces（=PocTransferMachine 去前缀，签名逐字保留）:
  - `export enum TransferSessionState { AWAITING_ACCEPTANCE='awaiting_acceptance'; QUEUED='queued'; PREPARING='preparing'; TRANSFERRING='transferring'; PAUSED='paused'; COMPLETED='completed'; FAILED='failed'; CANCELLED='cancelled'; DECLINED='declined'; }`
  - `export enum TransferFileState { QUEUED='queued'; TRANSFERRING='transferring'; COMPLETED='completed'; FAILED='failed'; CANCELLED='cancelled'; }`
  - `export enum TransferEventKind { TRANSFER_CHANGED='transfer_changed'; TRANSFER_PROGRESS='transfer_progress'; }`
  - `export const PROGRESS_THROTTLE_MS = 100;` / `export const PROGRESS_FULL = 100;`
  - `export class TransferMachine { constructor(sessionId: string, onEvent: (kind: TransferEventKind, sequence: number, payload: string) => void, clock: (() => number) | null) ... }`——公开方法逐字保留：`sessionId()/sessionState()/sessionProgress()/lastSequence()/fileCount()/fileState()/fileProgress()/fileName()/addFile/transition/setFileProgress/completeFile/failFile/finishCompleted/finishFailed/finishCancelled/finishDeclined/cancel`
- Consumes: 无

TDD 步骤:
1. [ ] 写「迁移测试」=原 `PocTransferMachine.test.ets` 整体复制为 `TransferMachine.test.ets`（describe 改名 `TransferMachineTest`，import 改新路径，61 项 expect 断言（15 用例）逐字保锚——三不变量×9 态×节流×序号全数保留，这是 PoC 验证语义的生产继承凭证）；清理迁移测试中的 PoC 遗留注释（如「运行后置」等设备侧后置语义）——host 单测形态无设备侧后置。
2. [ ] 跑验失败（新路径尚无实现）。
3. [ ] 实现=PocTransferMachine 全文迁移去 Poc 前缀（类/枚举/常量/私有方法零逻辑改动——迁移即转正）；删旧两文件；PocDiscovery.ets import 修正。
4. [ ] 跑验过（61 项断言全绿）+构建闸。
5. [ ] commit `feat(hmos): 传输状态机转正——9 态三不变量状态机自 PoC 迁入 core/session（语义零改动，断言全数保锚）`

### 任务 4：TransferMachine 决策超时扩展+RetrySpec（session 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/core/session/TransferMachine.ets`
- Create: `harmonyos/entry/src/main/ets/core/session/RetrySpec.ets`
- Create: `harmonyos/entry/src/test/RetrySpec.test.ets`
- Modify: `harmonyos/entry/src/test/TransferMachine.test.ets`

Interfaces:
- Produces:
  - `export const INCOMING_DECISION_TIMEOUT_SECS = 60;`（B 稿 §3.8 钉值）
  - `export function decisionTimedOut(enteredAwaitingAtMs: number, nowMs: number): boolean`（`nowMs-enteredAwaitingAtMs >= 60000`）
  - TransferMachine 扩展：`finishDeclined(reason: string): void`（签名变更带原因；事件 payload `session:declined:<reason>`；`decision_timeout` 为超时路径保留原因值）；新增 `enteredAwaitingAtMs(): number`（构造时刻起算——机器自 awaiting_acceptance 起步，构造即入该态）
  - `export enum PinPromptPolicy { PROMPT = 'prompt'; FAIL_FAST = 'fail_fast'; }`（单台 401 弹窗重试/群发 failFast——B 稿 §3.7；retry spec 载荷=OutboundSpec（任务 10），两处共用此枚举）
  - `export function isRetryableFailure(failureCode: string): boolean`（`'file_not_found'`→false；其余（'connection_lost'/'timeout'/'unauthorized'/'server_error'/'fingerprint_mismatch'…）→true）
  - `export function retryFailureReason(declinedByTimeout: boolean): string`（超时路径返回 `'decision_timeout'`——收口常量单源）
- Consumes: `FileMetadata`（任务 2）

TDD 步骤:
1. [ ] 写失败测试（RetrySpec.test.ets+TransferMachine.test.ets 追加）：
   - `decisionTimedOut_boundary`：59999ms→false、60000ms→true、60001ms→true
   - `isRetryableFailure_matrix`：file_not_found→false；connection_lost/timeout/unauthorized/server_error/空串→true
   - `finishDeclined_withReason`：awaiting_acceptance 态调 finishDeclined('decision_timeout')→态=DECLINED、事件 payload 含 `session:declined:decision_timeout`
   - `finishDeclined_terminalRejected`：终态后再调→抛错含「不变量③」
   - `enteredAwaitingAtMs_reflectsConstruction`：构造后立取=注入时钟当前值
2. [ ] 跑验失败。
3. [ ] 实现（机器内仅加 reason 透传+时间戳记录，不改既有迁移图；RetrySpec 纯函数）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 会话决策超时与重试规格——入站 awaiting 60s 超时判定（decision_timeout 入 declined 原因）与 retryable 失败码矩阵`

### 任务 5：EventHub 事件总线（session 域）

Files:
- Create: `harmonyos/entry/src/main/ets/core/session/EventHub.ets`
- Create: `harmonyos/entry/src/test/EventHub.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - `export enum EventKind { TRANSFER_CHANGED='transfer_changed'; TRANSFER_PROGRESS='transfer_progress'; PEERS_CHANGED='peers_changed'; HISTORY_CHANGED='history_changed'; CONFIG_CHANGED='config_changed'; HEARTBEAT='heartbeat'; }`（B 稿 §3.3 事件集）
  - `export const HEARTBEAT_PERIOD_SECS = 10;`
  - `export interface EngineEvent { kind: EventKind; sequence: number; payload: string; }`
  - `export class EventHub { constructor(clock: (() => number) | null); subscribe(handler: (event: EngineEvent) => void): void; unsubscribe(handler: (event: EngineEvent) => void): void; emit(kind: EventKind, payload: string): void; heartbeatTick(nowMs: number): void; lastSequence(): number; }`——emit 每发必 sequence+1（全局单调）；heartbeatTick 距上次心跳 ≥10s 才发（HEARTBEAT，payload 空串）
  - `export function acceptsEvent(lastSeenSequence: number, event: EngineEvent): boolean`（消费侧乱序丢弃：`event.sequence > lastSeenSequence`）
- Consumes: 无

TDD 步骤:
1. [ ] 写失败测试：`emit_sequenceMonotonic`（连发 5 事件 sequence 1..5 严格递增）；`heartbeat_periodGated`（注入假时钟：第 1 次 tick 立即发、9999ms 后 tick 不发、10000ms 后 tick 发——三次断言）；`subscribe_unsubscribe_dispatch`（两订阅者各收全量；退订后不再收）；`acceptsEvent_dropsStale`（lastSeen=5：sequence 5→false、6→true）；`heartbeat_carriesFreshSequence`（心跳与业务事件共用同一序号流——心跳后业务事件序号续增）。
2. [ ] 跑验失败。
3. [ ] 实现（序号单源在 hub——**会话级序号 PoC 保锚不动**：TransferMachine 会话内 lastSequence/nextSequenceValue 保留（61 项断言含序号单调），供会话内节流/排序内部用；**引擎级序号 hub 单源**：跨会话全局单调。阶段 2 两层不交互；接线（TransferMachine.onEvent 回调→EventHub.emit 引擎级重编号、UI 消费引擎级序号）归阶段 3 UI 装配批——Global Constraint 15）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 引擎事件总线——五事件+heartbeat 10s 周期门与全局单调序号（消费侧乱序丢弃判定）`

### 任务 6：门卫四档与 PIN 接收门（security 域）

Files:
- Create: `harmonyos/entry/src/main/ets/core/security/AccessPolicy.ets`
- Create: `harmonyos/entry/src/main/ets/core/security/ReceiverPinGate.ets`
- Create: `harmonyos/entry/src/test/AccessPolicy.test.ets`
- Create: `harmonyos/entry/src/test/ReceiverPinGate.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - `export enum AccessGate { OFF='off'; TRUSTED_ONLY='trusted_only'; ASK='ask'; FULL_ACCESS='full_access'; }`
  - `export enum AccessDecision { REJECT; AWAIT_DECISION; ALLOW; }`（AWAIT_DECISION→会话进 awaiting_acceptance）
  - `export function evaluateAccess(gate: AccessGate, senderTrusted: boolean): AccessDecision`（off→REJECT；trusted_only→senderTrusted?ALLOW:REJECT；ask→senderTrusted?ALLOW:AWAIT_DECISION；full_access→ALLOW——B 稿 §2/上位稿 §8.2 四档矩阵）
  - `export interface PinCheckInputs { pinEnabled: boolean; storedPin: string | null; submittedPin: string | null; }`
  - `export function checkReceiverPin(inputs: PinCheckInputs): boolean`（关→true；启用且 storedPin 非空串→submittedPin===storedPin；启用但 storedPin null/空→true——fail-open 分支与「启用未设码」共用，R3 咬人面）
  - `export function inboundRejectStatus(fingerprintMatches: boolean, pinOk: boolean): number`（判序单源：指纹不符→403 先行（此时不看 pinOk）；指纹符而 pinOk false→401；两者过→0 表示放行交门卫——403 先于 401 先于策略，netstack 路由消费）
- Consumes: 无

TDD 步骤:
1. [ ] 写失败测试：
   - `evaluateAccess_matrix`：4 档×2 信任态=8 组合逐一断言（off 恒 REJECT/full 恒 ALLOW/trusted 双向/ask 双向）
   - `checkReceiverPin_threeBranches`：关+任意提交→true；启用+存储 'pin-stub'+对码→true；启用+存储+错码→false；启用+存储+null 提交→false（缺失=错）；启用+存储 null→任意提交→true（fail-open）；启用+存储空串→true（与 null 同分支）
   - `inboundRejectStatus_ordering`：指纹不符+pinOk true→403；指纹不符+pinOk false→403（403 先于 401）；指纹符+pinOk false→401；指纹符+pinOk true→0
   - PIN 值不入任何测试断言文本（用 'pin-stub' 占位——Global Constraint 3）
2. [ ] 跑验失败。
3. [ ] 实现（三纯函数零依赖）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 接收安全决策纯函数——门卫四档矩阵+PIN 三分支 fail-open+403/401 判序单源`

### 任务 7：PeerPinMemory 发送侧记忆（security 域）

Files:
- Create: `harmonyos/entry/src/main/ets/core/security/PeerPinMemory.ets`
- Create: `harmonyos/entry/src/test/PeerPinMemory.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - `export interface PinStore { load(fingerprint: string): string | null; save(fingerprint: string, pin: string): void; delete(fingerprint: string): void; listFingerprints(): string[]; }`（设备侧实现归阶段 3+ asset——本批 host 用内存 fake；接口即四 API 契约）
  - `export class PeerPinMemory { constructor(store: PinStore); loadPin(fingerprint: string): string | null; savePin(fingerprint: string, pin: string): void; deletePin(fingerprint: string): void; listPinnedFingerprints(): string[]; invalidateOnUnauthorized(fingerprint: string): boolean; }`——invalidateOnUnauthorized=401 自动作废（删记忆并返回是否曾有记忆；返回值供编排层决定是否重弹）
- Consumes: 无（存储经注入）

TDD 步骤:
1. [ ] 写失败测试：`fourApi_roundtrip`（save→load 全等→list 含指纹→delete→load null→list 空）；`invalidateOnUnauthorized_dropsMemory`（先 save，invalidateOnUnauthorized→true 且 loadPin null；无记忆时 invalidate→false）；`independentByFingerprint`（两指纹各自存取互不串扰）；PIN 值断言用 'pin-stub'。
2. [ ] 跑验失败。
3. [ ] 实现（薄委托 store+invalidate 语义）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 发送侧按指纹 PIN 记忆——四 API 契约与 401 自动作废语义（存储注入接口，asset 实现后置）`

### 任务 8：指纹计算与身份供给接口（identity 域）

Files:
- Create: `harmonyos/entry/src/main/ets/core/identity/Fingerprint.ets`
- Create: `harmonyos/entry/src/main/ets/core/identity/IdentitySource.ets`
- Create: `harmonyos/entry/src/main/ets/netstack/CertDigest.ets`（设备侧摘要承载——`DigestSource` 的 cryptoFramework 实现+EncodingBlob→DER→指纹封装）
- Create: `harmonyos/entry/src/test/Fingerprint.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Modify: `harmonyos/entry/src/main/ets/poc/tls/PocFingerprint.ets`（**改 re-export 不删除**——`pocBytesToHex` 转为 core 位 bytesToHex 别名导出；PocStaging 尚未迁移（任务 9）继续消费兼容名）
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`、`harmonyos/entry/src/main/ets/poc/identity/PocIdentity.ets`、`harmonyos/entry/src/main/ets/poc/tls/PocTlsServer.ets`、`harmonyos/entry/src/main/ets/poc/tls/PocTlsClient.ets`（pocFingerprintOfPem/ofBlob 消费改指 netstack/CertDigest）

Interfaces:
- Produces:
  - `export function bytesToHex(bytes: Uint8Array): string`（PocFingerprint 逐字迁移去前缀）
  - `export interface DigestSource { sha256(data: Uint8Array): Promise<Uint8Array>; }`（设备侧=CryptoDigestSource（netstack/CertDigest，cryptoFramework 承载）；host=假实现）
  - `export async function fingerprintOfDer(der: Uint8Array, digest: DigestSource): Promise<string>`（DER→SHA-256→hex 编排——cert 侧取 DER 的设备调用归 netstack，本函数只编排）
  - `export function fingerprintsMatch(a: string, b: string): boolean`（双侧 trim+lowercase 容错——R1 咬人面的统一比对口径）
  - `export interface IdentitySource { readonly certPem: string; readonly keyPem: string; readonly fingerprintHex: string; }`（出站出示与监听同一张证书的契约面——B 稿 §7「出站 HTTP 一律出示本机证书」；实现：PocIdentity（预置联调）与 IdentityVault（asset 生产，任务 14））
  - netstack 侧（CertDigest.ets）：`export class CryptoDigestSource implements DigestSource`（cryptoFramework createMd('SHA256') 封装）；`export async function fingerprintOfEncodingBlob(blob: cert.EncodingBlob, digest: DigestSource): Promise<string>`（cert.createX509Cert→getEncoded 取 DER→fingerprintOfDer——PocTlsServer/PocTlsClient/PocIdentity 的原 pocFingerprintOfBlob/ofBlob 设备形态归位，运行挂真机、本任务只保编译过）
- Consumes: 无

TDD 步骤:
1. [ ] 写失败测试：`bytesToHex_knownVector`（`[0x00,0x0f,0xff]`→`'000fff'`；空数组→`''`）；`fingerprintOfDer_orchestration`（假 DigestSource 记录入参返回定值 32 字节→结果=定值 hex，断言摘要器恰被调一次且入参=DER 原样）；`fingerprintsMatch_caseAndSpaceTolerant`（`'AB'` vs `'ab'`→true；带空白→true；异值→false；空串 vs 空→false（空指纹不可判匹配——防把缺失当吻合））。
2. [ ] 跑验失败。
3. [ ] 实现（hex 逐字迁移；编排+容错比对新增；netstack/CertDigest 承载设备 API；PocFingerprint.ets 改 re-export 兼容壳（pocBytesToHex 别名），PocStaging 在任务 9 迁移后该壳即删）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 指纹计算与身份供给——hex 纯函数+DER 摘要编排（摘要注入）+比对容错单源+IdentitySource 契约（出站与监听同证书，设备承载归 netstack）`

### 任务 9：Staging 转正与 sha256 校验编排（transfer 域）

Files:
- Create: `harmonyos/entry/src/main/ets/core/transfer/Staging.ets`
- Create: `harmonyos/entry/src/test/Staging.test.ets`
- Create: `harmonyos/entry/src/main/ets/netstack/DeviceStagingEnv.ets`（StagingFs/StagingDigest 的设备侧真实现——薄壳，运行挂真机）
- Delete: `harmonyos/entry/src/main/ets/poc/transfer/PocStaging.ets`
- Delete: `harmonyos/entry/src/test/PocStaging.test.ets`
- Delete: `harmonyos/entry/src/main/ets/poc/tls/PocFingerprint.ets`（兼容壳——PocStaging 删除后 pocBytesToHex 消费归零）
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（staging 自检台 import 改指新位+消费 DeviceStagingEnv）

Interfaces:
- Produces:
  - `export interface StagingFs { exists(path: string): boolean; mkdir(path: string): void; listNames(dir: string): string[]; openWrite(path: string): number; write(handle: number, data: ArrayBuffer): void; sync(handle: number): void; close(handle: number): void; rename(from: string, to: string): void; unlink(path: string): void; }`
  - `export interface StagingDigest { update(data: Uint8Array): Promise<void>; digest(): Promise<Uint8Array>; }`
  - `export interface StagingEnv { fs: StagingFs; createDigest(): StagingDigest; }`（注入聚合——host 假实现/设备真实现同构）
  - `export function makeConflictFreeName(existingNames: Set<string>, fileName: string): string`（PocStaging 逐字迁移——签名零改动，7 项既有断言随测试文件迁移保锚）
  - `export interface StagingResult { finalPath: string; renamed: boolean; sha256Hex: string; sha256Matched: boolean; }`
  - `export class Staging { constructor(env: StagingEnv); async openStaging(dir: string, fileName: string): Promise<void>; async writeChunk(chunk: Uint8Array): Promise<void>; async finish(expectedSha256: string | null): Promise<StagingResult>; abort(): void; isOpen(): boolean; }`（编排语义=PocStaging：.part→写→fsync→digest→比对（消费 sha256ExpectationMatches 单源）→冲突探测→原子改名；校验不符不删文件；abort/finish 异常均清理 .part——R5 咬人面；一次 open 对应一次 finish/abort）
  - `export function sha256ExpectationMatches(actualHex: string, expected: string | null): boolean`（比对容错单源：expected 为 null/空串→true（无期望=无比对）；非空→actual 与 expected 双侧 trim+lowercase 比对——Staging.finish 与路由层 422 判定共用此单源）
- Consumes: `bytesToHex`（任务 8，finish 摘要 hex 化）

TDD 步骤:
1. [ ] 写失败测试 `Staging.test.ets`：
   - 迁移 7 项 makeConflictFreeName 断言（PocStaging.test.ets 逐字保锚；清理迁移测试中的 PoC 遗留注释（如「运行后置」等设备侧后置语义）——host 单测形态无设备侧后置）
   - host 假实现 `MemoryStagingEnv`（`Map<string, ArrayBuffer>` 模拟文件系统+确定性假摘要——写入字节拼接后映射 32 字节定值「摘要」）
   - `happyPath_partToFinal`：写 3 块→finish(null)→finalPath 无 .part 后缀、renamed=false、sha256Matched=true
   - `sha256Mismatch_keepsFile`：finish('期望错值')→sha256Matched=false 且最终文件仍在（不删——断言 fs.exists(finalPath)）
   - `expectedCaseInsensitive`：期望值大写 hex→小写实际→matched=true
   - `abort_cleansPart`：open→写 1 块→abort→.part 不存在、isOpen()=false
   - `finishFailure_cleansPart`：注入 fs.rename 抛错的假实现→finish 抛错且 .part 已清理
   - `reopenAfterFinish_rejected`：finish 后再 openStaging 同实例→抛错含「不可重复」或未打开语义（Poc 原语义保留）
2. [ ] 跑验失败。
3. [ ] 实现（PocStaging 编排迁移：fs/md 调用点全部改走 env 注入；PocLog 调用删除——core 零 PoC 设施；DeviceStagingEnv.ets 用 fileIo/cryptoFramework 实现两接口——运行挂真机、本任务只保编译过）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): staging 落盘引擎转正——.part 流式写+摘要比对+冲突重命名+原子改名编排（文件系统/摘要注入化，host 内存假实现全路径覆盖）`

### 任务 10：OutboundQueue K=3 队列调度器（transfer 域）

Files:
- Create: `harmonyos/entry/src/main/ets/core/transfer/OutboundQueue.ets`
- Create: `harmonyos/entry/src/test/OutboundQueue.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - `export const OUTBOUND_SESSION_LIMIT = 3;`
  - `export enum OutboundSessionKind { QUEUED='queued'; IN_FLIGHT='in_flight'; }`
  - `export interface OutboundSpec { targetFingerprint: string; targetAlias: string; targetAddress: string; targetPort: number; files: FileMetadata[]; pinPromptPolicy: PinPromptPolicy; }`（出站会话完整载荷——**兼 retry spec 形态**（B 稿 §3.6「克隆完整规格存 retry_specs」即本结构，重试=原 spec 重新入队）；群发多台=每台一份 spec 入队）
  - `export interface OutboundResult { sessionId: string; success: boolean; failureCode: string; }`
  - `export interface OutboundExecutor { start(spec: OutboundSpec, sessionId: string): Promise<OutboundResult>; cancelInFlight(sessionId: string): Promise<void>; }`（协议交互抽象——真实实现=TlsOutboundClient 任务 14；host=fake 受控）
  - `export class OutboundQueue { constructor(executor: OutboundExecutor, clock: (() => number) | null, onEvent: ((kind: TransferEventKind, sequence: number, payload: string) => void) | null); enqueue(spec: OutboundSpec): string; cancel(sessionId: string): CancelOutcome; sessionKind(sessionId: string): OutboundSessionKind | null; activeCount(): number; queuedCount(): number; }`——enqueue 即排；并行窗≤3 立即 start 超出台排队；执行完成驱动出队推进；onEvent=null 静默（事件接线归阶段 3）
  - `export interface CancelOutcome { removedFromQueue: boolean; sentRemoteCancel: boolean; }`（queued 台：removedFromQueue=true+sentRemoteCancel=false——**零远端报文**；inFlight 台：removedFromQueue=false+sentRemoteCancel=true（调 executor.cancelInFlight→POST /cancel）；未知/终态会话：两者 false 且整体拒绝——R4 咬人面）
  - `export interface SendBatchSummaryInput { results: OutboundResult[]; }`
  - `export enum SendBatchOutcomeKind { ALL_SUCCEEDED; PARTIALLY_SUCCEEDED; ALL_FAILED; }`
  - `export function summarizeBatch(input: SendBatchSummaryInput): SendBatchOutcomeKind`（全成/部分/全败——空输入→ALL_FAILED（无会话即无成功））
- Consumes: `FileMetadata`（任务 2）、`PinPromptPolicy`（任务 4）、`TransferEventKind`（任务 3）

TDD 步骤:
1. [ ] 写失败测试（executor 用受控 fake——start 返回挂起 Promise，测试手动 resolve）：
   - `parallelWindowLimit_three`：连 enqueue 5 台→activeCount=3、queuedCount=2；resolve 1 台→下一台自动入窗（activeCount 回 3）
   - `cancelQueued_noRemoteTraffic`：第 4 台（queued）cancel→outcome removedFromQueue=true/sentRemoteCancel=false，且 executor.cancelInFlight **未被调用**（fake 记录调用数=0——B 稿 §3.4 抓包语义的 host 等价锚）；该台被 resolve 后永不成会话
   - `cancelInFlight_sendsRemoteCancel`：inFlight 台 cancel→cancelInFlight 恰被调一次（sessionId 参数正确）
   - `queuedToInFlightRace_atomic`：resolve 一台制造空位与 cancel(第 4 台) 在同 tick 竞态——outcome 二值互斥不双真（要么本地撤销成功零报文、要么已成 inFlight 走远端 cancel；实现取「入窗判定先于 cancel 判定」定序，测试钉死该定序）
   - `failureIsolation_401FailFast`：3 台在窗、1 台 resolve {success:false, failureCode:'unauthorized'}→其余 2 台不受影响仍在窗（fake start 仍挂起）；失败台出窗后第 4 台补位
   - `summarizeBatch_threeKinds`：[成,成]→ALL_SUCCEEDED；[成,败]→PARTIALLY_SUCCEEDED；[败,败]→ALL_FAILED；[]→ALL_FAILED
   - `unknownSession_cancelRejected`：cancel('no-such')→outcome 全 false
2. [ ] 跑验失败。
3. [ ] 实现（Map 有序结构+完成回调推进；竞态定序=入窗判定先于取消判定——写入类注释说明该定序即 B 稿 §3.4 分档语义的裁决）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 出站队列调度器——K=3 并行窗+取消分档（queued 零报文/inFlight 远端 cancel+竞态定序）+失败隔离与三态汇总`

### 任务 11：PeerRegistry、策略注入接口与历史剪枝（discovery/policy/history 域）

Files:
- Create: `harmonyos/entry/src/main/ets/core/discovery/PeerRegistry.ets`
- Create: `harmonyos/entry/src/main/ets/policy/IncomingTransferHandler.ets`
- Create: `harmonyos/entry/src/main/ets/core/history/HistoryPrune.ets`
- Create: `harmonyos/entry/src/test/PeerRegistry.test.ets`
- Create: `harmonyos/entry/src/test/IncomingTransferHandler.test.ets`
- Create: `harmonyos/entry/src/test/HistoryPrune.test.ets`
- Delete: `harmonyos/entry/src/main/ets/poc/discovery/PocPeerRegistry.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`、`harmonyos/entry/src/main/ets/poc/discovery/PocMulticast.ets`、`harmonyos/entry/src/main/ets/poc/tls/PocTlsServer.ets`（import 改指新位）

Interfaces:
- Produces:
  - `export interface PeerRecord { info: DeviceInfo; address: string; lastSeenMs: number; trusted: boolean; favorite: boolean; }`
  - `export class PeerRegistry { constructor(clock: (() => number) | null, ownFingerprint: string); upsert(info: DeviceInfo, address: string): boolean; setTrusted(fingerprint: string, trusted: boolean): void; setFavorite(fingerprint: string, favorite: boolean): void; isTrusted(fingerprint: string): boolean; get(fingerprint: string): PeerRecord | null; snapshot(): PeerRecord[]; size(): number; }`——upsert 指纹键控更新 lastSeen；**自滤**：isOwnAnnouncement 命中返回 false 不入表（B 稿 §2 防自我发现）；信任与 PIN 记忆相互独立（B 稿 §10 设备表口径）
  - `export interface IncomingRequest { sender: DeviceInfo; remoteAddress: string; files: FileMetadata[]; submittedPin: string | null; }`
  - `export enum AuthorizationDecision { REJECT; AWAIT_DECISION; ACCEPT; ACCEPT_PARTIAL; }`
  - `export interface AcceptedFile { fileId: string; token: string; }`
  - `export interface AuthorizationResult { decision: AuthorizationDecision; acceptedFiles: AcceptedFile[]; }`
  - `export interface IncomingTransferHandler { authorize(request: IncomingRequest): AuthorizationResult; stagingPath(request: IncomingRequest, fileId: string): string; onProgress(sessionId: string, fileId: string, progressPercent: number): void; onCompleted(sessionId: string, saved: SavedFileSummary[]): void; onFailed(sessionId: string, reason: string): void; onCancelled(sessionId: string): void; }`（六方法=B 稿 §2 policy 层粒度——authorize（门卫+PIN+指纹三判定合成）/stagingPath/progress/completed/failed/cancelled；实现方=阶段 3 UI 装配）
  - `export interface SavedFileSummary { fileId: string; fileName: string; finalPath: string; size: number; sha256Hex: string; }`
  - `export const HISTORY_LIMIT_PER_DIRECTION = 500;`（每方向默认限额——双端口径同值）
  - `export interface HistoryEntryRecord { direction: 'incoming' | 'outgoing'; peerFingerprint: string; peerAlias: string; fileName: string; size: number; finishedAtMs: number; terminalState: string; reason: string; }`
  - `export function pruneRecent(entries: HistoryEntryRecord[], limit: number): HistoryEntryRecord[]`（每方向保留最近 limit 条终态记录：按 finishedAtMs 降序取前 limit，方向各自独立剪枝——B 稿 §3.5「剪枝只作用于持久历史，不作用于活跃会话视图」由调用方保证（本函数输入即终态持久集）；D4 甲的纯函数兑现，RDB 落库归阶段 3）
- Consumes: `DeviceInfo`/`isOwnAnnouncement`（任务 1）、`FileMetadata`（任务 2）

TDD 步骤:
1. [ ] 写失败测试：
   - PeerRegistry：`upsert_newPeerCreatesRecord`（trusted/favorite 默认 false、lastSeen=注入时钟）；`upsert_updatesLastSeenKeepsTrust`（upsert 同指纹两次→lastSeen 更新、setTrusted(true) 后再 upsert 信任保留）；`selfAnnouncement_filtered`（ownFingerprint 同值 upsert→返回 false、size=0）；`twoFingerprints_isolated`（信任互不串扰）；`trustToggles`（set true→false 回落）
   - IncomingTransferHandler.test.ets：接口契约测试=写一个测试桩实现（记录六方法调用）+编译过断言（接口形态即契约，host 测试钉桩可构造可调用——`authorize` 桩返回 ACCEPT_PARTIAL 带指定 token 子集，验证接口可表达部分接收语义）
   - HistoryPrune.test.ets：`pruneRecent_keepsLatestPerDirection`（单方向 600 条入参→出参恰 500 条且为 finishedAtMs 最新的 500）；`independentDirections`（incoming 600+outgoing 10→各方向独立剪枝后 500/10）；`underLimit_unchanged`（50 条→50 条原序）；`limitZero_empty`（limit=0→空数组）
2. [ ] 跑验失败。
3. [ ] 实现（registry=Map 迁移扩展；handler=纯接口定义文件零逻辑）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 设备注册表、策略注入与历史剪枝——指纹键控+自滤+信任收藏位+IncomingTransferHandler 六方法契约（部分接收可表达）+每方向 500 条限额剪枝纯函数`

### 任务 12：netstack 组播发现（MulticastAnnouncer/Listener）

Files:
- Create: `harmonyos/entry/src/main/ets/netstack/MulticastAnnouncer.ets`
- Create: `harmonyos/entry/src/test/AnnounceTiming.test.ets`
- Delete: `harmonyos/entry/src/main/ets/poc/discovery/PocMulticast.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（import 改指 netstack）

Interfaces:
- Produces:
  - `export function nextAnnounceIntervalMs(hasPeers: boolean): number`（false→5000、true→30000——B 稿 §2 自适应）
  - `export class MulticastAnnouncer { constructor(sendRegister: (address: string, port: number, own: DeviceInfo) => Promise<void>, log: (line: string) => void); async start(identity: IdentitySource, registry: PeerRegistry, deviceModel: string, announcePayload: (fingerprint: string, model: string, announce: boolean) => string): Promise<void>; stop(): void; isRunning(): boolean; }`——bind(0.0.0.0:53317)+addMembership(224.0.0.167)+setMulticastTTL(255)+setLoopbackMode(true)+on('message') 监听（解析→registry.upsert（自滤在内）→对端 announce=true 时调注入的 sendRegister——register 报文发送的真实实现归任务 14 TlsOutboundClient 接线）；announce 定时=nextAnnounceIntervalMs(registry.size()>0) 循环重排；**日志经构造注入回调**（默认 no-op——core/netstack 零 PocLog）；任一 socket 步失败原样上抛（PoC 逐调用打点形态保留——netstack 缺陷 2 的诊断面）
- Consumes: `IdentitySource`（任务 8）、`PeerRegistry`（任务 11）、`DeviceInfo`（任务 1）

TDD 步骤:
1. [ ] 写失败测试 `AnnounceTiming.test.ets`：`nextAnnounceInterval_fastWhenAlone`（false→5000）；`slowWhenPeersPresent`（true→30000）——announce 间隔决策纯函数 host 钉值。组播报文编解码已由任务 1 DeviceInfo 测试覆盖（同一编解码路径）。
2. [ ] 跑验失败。
3. [ ] 实现（PocMulticast 迁移改造：interval 决策抽纯函数；PocLog 改注入回调；对端 register 回应经注入的 `sendRegister` 回调抽象——出站实现任务 14 接线；socket 绑定/加组代码同步写出，**运行时行为挂真机**（模拟器 addMembership 缺陷 2）——本任务 host 可验面=纯函数+编译+自检台 import 修正后 60+新增全绿）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 组播发现集成层——announce 自适应间隔纯函数+加组/监听/TTL255 承载（PocMulticast 转正，日志注入化，运行验收挂真机）`

### 任务 13：netstack HttpServerSubset（五端点 TLS 路由+HTTP 线格式）

Files:
- Create: `harmonyos/entry/src/main/ets/netstack/HttpWire.ets`
- Create: `harmonyos/entry/src/main/ets/netstack/HttpServerSubset.ets`
- Create: `harmonyos/entry/src/test/HttpWire.test.ets`
- Create: `harmonyos/entry/src/test/PrepareUploadRouting.test.ets`
- Delete: `harmonyos/entry/src/main/ets/poc/tls/PocTlsServer.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（import 改指 netstack）

Interfaces:
- Produces:
  - `export interface HttpRequestParts { method: string; path: string; headers: Record<string, string>; body: string; }`（header 键统一小写）
  - `export function parseHttpRequest(text: string): HttpRequestParts | null`（请求行+headers+\r\n\r\n+Content-Length 定长 body 满足才完整（不满足返回 null——等待更多分片）；无 Content-Length 视 body 空）
  - `export function buildHttpResponse(status: number, contentType: string, body: string): string`（状态行+Content-Type+Content-Length（utf8 字节数）+Connection: close）
  - `export const V2_API_PREFIX = '/api/localsend/v2/';`
  - `export const HTTP_BODY_LIMIT_BYTES = 1073741824;`（1GiB——决策点 D5 推荐值，评审可改）
  - `export interface UploadRoute { sessionId: string; fileId: string; token: string; }`
  - `export function uploadRequestRoute(path: string): UploadRoute | null`（解析 `/upload?sessionId=&fileId=&token=` 三参——缺参 null）
  - `export function cancelRequestRoute(path: string): string | null`（解析 `/cancel?sessionId=`）
  - `export function routePrepareUploadSecurity(inputs: RouteSecurityInputs): number`（安全门判定纯函数，判序=B 稿 §7 单源：body 超限→**400**（B 稿状态码族无 413，族内归 400）；解析失败→400；指纹不符→403（先于 PIN——此时不看 pinOk）；指纹符而 pinOk false→401；全过→0 放行交门卫；`RouteSecurityInputs { fingerprintMatches: boolean; pinOk: boolean; parsedRequest: PrepareUploadRequest | null; bodyBytes: number; }`）
  - `export function buildPrepareUploadResponse(authorization: AuthorizationResult, sessionId: string): PreparedResponse`（门卫/handler 结果→wire 纯函数：REJECT 或 acceptedFiles 空集→403——空接受集视同全拒的依据：macOS 母本 `macos/Sources/AirLane/Service/HTTPTransferServer.swift:1368-1371`（allowed=false→finishDeclined+403 Forbidden）；母本为全收/全拒二元（allowed 布尔），鸿蒙 ACCEPT_PARTIAL 但 acceptedFiles 空集语义等同 declined（全拒），故 403 而非 200+空 files——与母本拒收口径一致；ACCEPT/ACCEPT_PARTIAL→200+sessionId+token 映射 JSON（部分接收=子集 token——protocol.md「只回接受的文件 token」）；`PreparedResponse { statusCode: number; body: string; }`）
  - `export class HttpServerSubset { async start(identity: IdentitySource, handler: IncomingTransferHandler, registry: PeerRegistry, pinGate: (submittedPin: string | null) => boolean, deviceModel: string, log: (line: string) => void): Promise<void>; stop(): void; isRunning(): boolean; }`——TLSSocketServer bind(0.0.0.0:53317)+isBidirectionalAuthentication:true+on('connect')→getRemoteCertificate→指纹提取（任务 8 编排）→逐连接收拢完整请求（HttpWire.parseHttpRequest）→五端点路由（info=200 DeviceInfo JSON；register=registry.upsert+204；prepare-upload=routePrepareUploadSecurity→evaluateAccess→AWAIT_DECISION 时会话挂 awaiting_acceptance（60s 超时链路）→handler.authorize→buildPrepareUploadResponse；upload=token 闸+Staging 写+sha256 比对（不符 422）；cancel=会话取消 204）→Connection: close 逐请求即关
  - `export function uploadTokenValid(sessionId: string, fileId: string, token: string, activeTokens: Map<string, Map<string, string>>): boolean`（token 闸纯函数：会话存在+文件在接受集+token 匹配——409/400 判定前置）
- Consumes: `IdentitySource`/`fingerprintOfDer`（任务 8）、`IncomingTransferHandler`/`AuthorizationResult`（任务 11）、`inboundRejectStatus`/`checkReceiverPin`/`evaluateAccess` 输入面（任务 6）、`Staging`/`sha256ExpectationMatches`（任务 9）、`DeviceInfo`/`deviceInfoToJson`（任务 1）、`parsePrepareUploadRequest`/`generateToken`（任务 2）、`PeerRegistry`（任务 11）

TDD 步骤:
1. [ ] 写失败测试 `HttpWire.test.ets`：
   - `parseHttpRequest_complete`：GET 无 body/POST 带 Content-Length 满足→method/path/headers（小写键）正确
   - `parseHttpRequest_partialReturnsNull`：只有请求行无头区终结→null；头区终结但 body 不足 Content-Length→null
   - `parseHttpRequest_noContentLengthEmptyBody`：POST 无 Content-Length→body=''
   - `buildHttpResponse_shape`：状态行+三头+\r\n\r\n+body；Content-Length=body utf8 字节数（中文 body 断言）；恒含 `Connection: close`
   - `uploadRequestRoute_parsesAndValidates`：三参全→解析值正确；缺 token→null
   - `cancelRequestRoute_parses`：有 sessionId→值；无参→null
2. [ ] 写失败测试 `PrepareUploadRouting.test.ets`：
   - `routePrepareUploadSecurity_ordering403First`（指纹不符+pin 错→403）；`401WhenPinWrong`（指纹符+pin 错→401）；`badBody400`（parse null→400）；`bodyOverLimit400`（bodyBytes 超 1GiB→400）
   - `buildPrepareUploadResponse_rejectForbidden403`（REJECT→403 空体——macOS 母本 :1371 拒收口径）；`emptyAcceptedSetTreatedAsReject403`（ACCEPT_PARTIAL 但 acceptedFiles 空→403）；`accepted200`（ACCEPT 全收→200+sessionId+token 全映射 JSON）；`partialAccept200subsetTokens`（ACCEPT_PARTIAL 子集→200 只含子集 token）
   - `uploadTokenValid_matrix`：会话在+token 对→true；会话在+token 错→false；会话不在→false；文件不在接受集→false
3. [ ] 跑验失败。
4. [ ] 实现（HttpWire 纯函数=PocTlsServer/PocTlsClient 内嵌 pocHttpRequestComplete/响应拼装抽离扩展；路由判定纯函数消费任务 6/8/9/11 产物；TLSSocketServer 承载壳=PocTlsServer 迁移扩展 2→5 端点，日志注入化；**运行时互操作挂真机**——模拟器 TLSSocketServer connect 回调缺陷 3）。
5. [ ] 跑验过+构建闸。
6. [ ] commit `feat(hmos): 传输服务器子集——HTTP/1.1 线格式解析/构造+五端点路由判定（403/401/422/204 判序+token 闸+部分接收）+TLSSocketServer 双向认证承载（运行验收挂真机）`

### 任务 14：netstack 出站客户端与身份持久化（TlsOutboundClient+IdentityVault）

Files:
- Create: `harmonyos/entry/src/main/ets/netstack/TlsOutboundClient.ets`
- Create: `harmonyos/entry/src/main/ets/netstack/IdentityVault.ets`
- Create: `harmonyos/entry/src/test/OutboundWire.test.ets`
- Delete: `harmonyos/entry/src/main/ets/poc/tls/PocTlsClient.ets`
- Modify: `harmonyos/entry/src/main/ets/netstack/HttpWire.ets`（增补 buildHttpRequest）
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（import 改指 netstack；PocHttpCompare 保留 poc/ 不动）

Interfaces:
- Produces:
  - `export function candidateOutboundPorts(advertisedPort: number): number[]`（`[advertised, 53317, 53318, 53319]` 去重保序——advertised 权威，候选兜底；B 稿 §6 端口表）
  - `export function prepareUploadPath(pin: string | null): string`（`'/api/localsend/v2/prepare-upload'`；pin 非空→`?pin=<encodeURIComponent(pin)>`——URL 拼接纯函数，PIN 值不出日志由调用方保证）
  - `export function buildHttpRequest(method: string, host: string, port: number, path: string, contentType: string, body: string): string`（`HttpWire.ets` 增补——请求侧拼装：请求行+Host+Content-Type+Content-Length（utf8 字节数）+Connection: close；GET 无 body 不带 Content-Type/Length；出站三请求共用）
  - `export function shouldDisconnectOnFingerprintMismatch(matches: boolean): boolean`（E2 单档语义：不匹配→true 必断开——显式函数钉死「无容忍档」）
  - `export class TlsOutboundClient implements OutboundExecutor { constructor(identity: IdentitySource, digest: DigestSource, log: (line: string) => void); async start(spec: OutboundSpec, sessionId: string): Promise<OutboundResult>; async cancelInFlight(sessionId: string): Promise<void>; }`——每请求：bind 0.0.0.0:0→connect（timeout 8s 双保险，PoC 形态保留）→getRemoteCertificate→fingerprintOfDer→fingerprintsMatch(spec.targetFingerprint) 不匹配即断开返回 `{success:false, failureCode:'fingerprint_mismatch'}`（E2 强化：PoC 仅记录，生产断连）→prepare-upload（携 pin 记忆）→解析响应 token 子集→逐文件 POST /upload（二进制 body）→汇总；401→failureCode='unauthorized'（编排层消费 failFast/prompt 策略）；403 全拒→failureCode='declined'（R2 拒收类码）；连接失败→'connection_lost'；超时→'timeout'
  - `export class IdentityVault implements IdentitySource { async load(context: common.UIAbilityContext): Promise<void>; readonly certPem: string; readonly keyPem: string; readonly fingerprintHex: string; }`——asset 存取（密钥+证书）、首启动经注入 `CertIssuer` 接口生成（`export interface CertIssuer { issue(alias: string): Promise<{ certPem: string; keyPem: string; fingerprintHex: string; }>; }`——D1 决策点：NDK OpenSSL FFI 实现或预置形态），出站需明文 key 文件时 asset 取出落沙箱临时文件+用后即删（B 稿 §7.3 工程权衡）；身份恒定防指纹漂移（加载失败显式呈报，不静默重建）
- Consumes: `IdentitySource`/`fingerprintOfDer`/`fingerprintsMatch`/`DigestSource`（任务 8）、`OutboundExecutor`/`OutboundSpec`（任务 10）、`ProtocolMessages`（任务 2）、`PeerPinMemory`（任务 7——PIN 记忆消费在编排层接线，本类接受注入回调）

TDD 步骤:
1. [ ] 写失败测试 `OutboundWire.test.ets`：
   - `candidateOutboundPorts_advertisedFirst`（advertised=53318→`[53318,53317,53319]` 去重；advertised=53317→`[53317,53318,53319]`）
   - `prepareUploadPath_pinAppended`（null→裸路径；'pin-stub'→`?pin=pin-stub`；含保留字符 pin→encodeURIComponent 断言）
   - `shouldDisconnectOnFingerprintMismatch_singleLane`（false→true 断开；true→false——E2 单档两分支）
   - `buildHttpRequest_shape`（POST 带 body：请求行+Host+Content-Type+Content-Length=body utf8 字节数+Connection: close；GET 无 body：无 Content-Type/Length 头）
2. [ ] 跑验失败。
3. [ ] 实现（三纯函数+HttpWire 增补 buildHttpRequest+TlsOutboundClient 迁移扩展（PocTlsClient 的 bind/connect 超时双保险/skipRemoteValidation/响应收拢形态逐字保留；出站三请求构造统一走 buildHttpRequest）+IdentityVault（asset API 代码同步写，运行挂真机；CertIssuer 注入接口——D1 呈报后实现，推荐 NDK OpenSSL FFI；本任务先落接口+预置证书联调实现（PocIdentity 形态挂 poc/ 侧接线））。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 出站 TLS 客户端与身份持久化——E2 指纹自比断连单档+端口候选权威序+?pin= 拼装+asset 身份保险库（签发经 CertIssuer 注入，运行验收挂真机）`

## 真机挂起项专节（本批运行时验收的显式边界）

**逻辑层 host 单测为当前可验验收面；以下互操作验收明确挂起真机（HarmonyOS 7 设备到位后由统一验证模式回执）：**

1. **全链路互操作**（上位稿 §10 阶段 2 验收口径）：鸿蒙端 register→prepare-upload→
   upload→cancel 全链路（发+收各向）；与 AirLane macOS/Windows 互传单文件；
   指纹不匹配→403 先于 PIN、PIN 错缺→401、sha256 篡改→422 逐项实测
   （人为篡改 body）；门卫四档逐档+信任链各验一次（B 稿 §11 硬闸口径，
   真机批执行）。
2. **模拟器 netstack 平台缺陷 5 项**（PoC 批诊断服务器法隔离论证已档，
   真机 14 项清单承袭——本批受影响面标注）：
   - TLSSocket 接收路径（模拟器出站发送后响应不达）——影响任务 14 运行验证
   - 组播 addMembership v4bind（slirp 不支持 IGMP 加组，2301022 Invalid
     argument）——影响任务 12 运行验证
   - 入站 TLSSocketServer connect 回调（模拟器不触发）——影响任务 13 运行验证
   - 剪贴板 getData（模拟器剪贴板服务不可用）——阶段 4 域，本批零接触，仅清单承袭
   - 卡片 FormExtension 跨进程（模拟器卡片宿主不拉起）——阶段 4 域，本批零接触，仅清单承袭
3. **staging 设备侧真文件系统链路**（任务 9 DeviceStagingEnv）：PoC 批
   已在模拟器实证过 .part→fsync→sha256→原子改名全链路；转正后 host 用
   内存 fake 覆盖编排，真 fs 路径回归归真机批。
4. **IdentityVault asset 持久化**（任务 14）：asset API 与「asset 取出落
   沙箱临时文件+用后即删」链路需设备侧；D1 签发形态落地依赖同批。
5. **组播真实环境行为**（路由器过滤概率/TTL 实效/切网重绑）：PoC 任务书
   ①记录项承袭，归真机批。

## 验证命令（每任务通用闸——执行席 DevEco 环境跑）

- **A host 单测**（当前可验验收面）：
  ```bash
  cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' test --mode module -p product=default
  ```
  （`entry/src/test/` LocalUnit 形态；DEVECO_SDK_HOME 须显式注入，shell
  不继承用户级变量；PoC 批 LocalUnit 全绿先例——本批结束时存量+新增
  全绿，转正迁移的断言逐字保锚零回退）
- **B 构建闸**：
  ```bash
  cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' assembleHap --mode module -p product=default
  ```
  （SignHap 无签名配置跳过属预期——模拟器装机免签名，真机才需调试 Profile）

## 决策点（呈协调席，带推荐倾向——实施前拍板）

| # | 议题 | 选项 | 推荐 | 理由 |
|---|---|---|---|---|
| D1 | 证书自签形态（ArkTS 无签发 API 实证——B 稿 §9/cryptoFramework 无 X509 签发） | 甲：NDK OpenSSL FFI 单点（B 稿定档形态）乙：预置证书延续 PoC（每包同指纹，伤每设备唯一指纹模型）丙：cryptoFramework 深挖（文档已确认无签发 API，无落地形态） | **甲**，实施序=本批先落 `CertIssuer` 注入接口+预置证书联调（任务 14），NDK FFI 单点在真机批前补齐——两步走与 PoC 任务书先例一致 | 乙的指纹唯一性破绽不可接受；丙无 API 依据；甲是 B 稿 §7.3 定档且 FFI 单点小而深、不拖累逻辑层先行 |
| D2 | PoC 模块处置（转正迁移 vs 双轨保留） | 甲：整体迁移转正（poc/ 删旧文件+自检台改 import 保留真机验收载体）乙：core/ 新建+poc/ 双轨并存 | **甲** | 乙=同一语义两份代码必然漂移（DRY 红线）；甲的迁移成本=import 修正+去前缀，PoC 断言全数保锚即生产继承凭证 |
| D3 | 传输队列 K=3 归属阶段 | 甲：阶段 2 纯逻辑实现（本计划任务 10，host 单测可验）乙：归阶段 3 与 UI 同批 | **甲** | BOSS 拍板「逻辑层先行」的范围明确含「传输队列 K=3 逻辑」；纯逻辑无 UI 依赖现在就可 host 验证，阶段 3 只做装配与事件消费 |
| D4 | history 域归属 | 甲：阶段 2 仅 handler 回调形态+剪枝纯函数（无 RDB 落库）乙：阶段 2 含 relationalStore HistoryStore | **甲** | 落库无消费面（历史页/快照归阶段 3+）；B 稿不变量①「入库」经 handler.onCompleted 注入即满足契约；RDB 形态随阶段 3 UI 落地一次到位 |
| D5 | HttpServerSubset body 上限取值 | 甲：1GiB（对齐 AirSend `http.rs:153-154` 先例，超限归 400）乙：更保守（如 512MB） | **甲** | 局域网大文件场景 1GiB 先例已被 AirSend/AirLane 生态验证；上位稿 §7.2 留「或更保守」无实证依据；真机联调可再收 |

## 全批验收（阶段 2 完成判据）

- host 单测全绿：存量断言（转正任务逐字保锚）+ 本批新增全数零回退；
  验证命令 A 输出全 pass。
- 构建闸：验证命令 B 0 错误（33 任务绿口径承袭）。
- 转正完成度：PoC 资产处置表全部落实——core/ 零 PoC 设施依赖
  （grep 核：core/ 与 policy/ 下无 `PocLog`/`poc/` import）、netstack 零
  PocLog 直依（日志经注入回调）。
- 三不变量/节流/判序/分档/K=3/60s 超时全部有 host 断言钉死
  （B 稿 §11 状态机不变量单测口径兑现——终态必经 finish 单测断言直接
  transition 终态被拒、进度回退被 clamp、终态后写入被拒、queued 取消零
  报文）。
- 真机挂起项专节所列 5 类互操作验收**未执行且如实标注**（挂起≠完成）；
  真机批回执后销项。
- Commit 逐任务白名单 add，零 `-A`；全批不碰 macos/windows；scope=hmos。

## 红线（实施中任何时点违反即停下上报）

- 协议 wire 形态与 protocol.md 冲突时以规范为准并回写 ai-spec，不自创
- 零私有扩展（campus fallback/download API 不做——归 Web 分享批）
- 安全面降级（getRemoteCertificate 不可用/指纹校验绕过）显式呈报禁静默
- PIN 值永不入日志/事件/断言文本
- GPL 区零复制；MIT 区参考附归属
- 模拟器跑不通的 netstack 行为按「平台缺陷挂真机」处置，不为绕过模拟器
  缺陷改协议语义或砍安全档
