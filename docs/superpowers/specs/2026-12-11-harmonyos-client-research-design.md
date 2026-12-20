# AirLane 鸿蒙客户端调研报告与最终态设计稿（A/B 线汇总笔）

> 日期：2026-12-11；执笔：小M（协调席汇总笔，纯文档任务，不写实现代码）
> 基线：`feature/m2b-macos@fc57fcf`（`fc57fcfb273c92a902ae3d4fc6eb0cccc6b2ec2b`）。
> 勘正确认（协调席 2026-12-11）：任务书原文「fc57cff」系笔误，实际 HEAD
> 短哈希为 `fc57fcf`，以 `git log -1` 实证值为准；开工时工作树干净。
> 来源：A 线 AirSend 安卓客户端调研笔记（`/tmp/airsend-android-research-notes.md`，
> 上游仓只读快照在位 `/tmp/airsend-research`，HEAD
> `7af38d2c877d39f9dc3395165c3085fdb606d1b6`）；B 线 HarmonyOS 能力映射
> 报告（`/tmp/airlane-hmos-research/AirLane-HarmonyOS能力调研-B线-2026-12-11.md`，
> 原始文档缓存 `refs/` 28+ 份，OpenHarmony docs master+5.0R 双分支取证）。
> 定位（协调席补充令，BOSS 2026-12-11 拍板）：第二部分按**最终态全景**出全
> ——功能清单=AirLane macOS/Windows 双端现状全集逐项鸿蒙方案化；**实施才
> 分阶段**，设计不降范围。未查能力在对应功能项内标「待 PoC 定形态」
> （实现细节的分阶段，不是功能缺省）。
> 纪律：A/B 线锚点如实引用（file:line 或文档章节）；协议细节以本仓
> `ai-spec/protocol.md` 与调研实证为准，禁编造；查不到的标「待 PoC /
> 待文档验证」。本文不 build、不运行 GUI、不碰任何实现代码。

---

## 第一部分 调研报告

### 1. AirSend 安卓客户端十项调研（A 线）

A 线锚点说明：`patches/localsend/src/...`、`airsend_daemon/src/...`、
`Android/...`、`xposed/...` 均指上游仓 `/tmp/airsend-research` 内路径（只读
快照，HEAD 7af38d2）。

#### 1.1 总体架构：Kotlin UI + Rust 协议引擎 + Xposed 三组件 UDS 解耦

- monorepo 双端（macOS Swift / Android），**无共享代码层**，双语言独立实现
  同一 v2 wire 协议（A 线 Q1）：
  - `AirSend-macOS/`：Swift 6.2 菜单栏 app（Model/Service/UI 分层，
    `Model/MulticastDto.swift`、`Service/{UDPDiscoveryService,
    HTTPTransferServer,CertificateManager,SessionDelegate,ClipboardService...}.swift`）
  - `Android/`：`app/`=InstallerX Revived（`com.rosan.installer`）fork +
    miuix(Compose) UI，applicationId=com.airsend、versionName=5.0.2
    （`app/build.gradle.kts:22,40-43`）；`airsend_daemon/`=Rust 守护进程
    5.0.2（tokio+axum+reqwest+openssl vendored+rusqlite+notify），经
    `[patch.crates-io]` 依赖 vendored `localsend=0.2.2`
    （`airsend_daemon/Cargo.toml` 末段）；`patches/localsend/`=协议实现库
    Localsend-rs（discovery/server/transfer/models/campus_fallback）；
  另有 `app-process/`、`hidden-api/`、`root-module/`、`magisk_module/`
  （/data/adb/modules/airsend_daemon）、`third_party/miuix`
- **三组件完整模式**（README「Android 端说明」）：① Kotlin 前台服务
  （AirSendService，开机自启）② Rust daemon（Magisk/KernelSU 随系统启动，
  脱离 App 生命周期）③ LSPosed 模块（system_server 内 hook 剪贴板）
- **UI 无 protocol 知识**：app 经抽象 UDS IPC（`\0airsend_ipc`，JSON-lines +
  legacy 行命令）与 daemon 通信；Kotlin runtime 层完整 MVVM
  （`ui/page/airsend/runtime/{AirSendRuntimeRepository,ViewModel,State,
  IpcClient,AndroidRuntimeReader...}.kt`）——协议引擎与 UI 之间以 IPC 边界
  解耦，是三端可借鉴的核心结构先例。

#### 1.2 组播发现与自适应 announce + fallback 链

- 组播 `224.0.0.167:53317`（`lib.rs:379-380` join_multicast_v4；
  `DISCOVERY_PORT=53317` `ports.rs:1`）；socket 0.0.0.0:53317 +
  SO_BROADCAST + multicast loop v4 + TTL 255（`lib.rs:371-374`）
- 端口口径：**发现 53317 双端一致；传输 Mac=53318（`NetworkPorts.swift`）
  Android=53319（`ports.rs:2`）**；互探候选 `[advertised,53318,53319]`
  （`discovery/http.rs:13-23`），`device.port` 字段保持权威
- announce 循环自适应：有 peer 30s / 无 peer 5s（`lib.rs:438-471`）；
  announce=HTTP register + 组播双发（`discovery/mod.rs:9-13`）；自滤
  fingerprint（`mod.rs:20-22`）；对端 announce=true 才回应（`mod.rs:35-45`）
- fallback 链四层：
  ① HTTP `/register` 单播（端口候选轮询，1s 超时，Connection:close，
    `http.rs:26-66`）
  ② /24 切片探测 `GET /api/localsend/v2/info`（48 并发、450ms 预算、无 peer
    时每 30s，`lib.rs:310-335,459-465,479-526`）
  ③ campus_fallback 私有 envelope（UDS，chunk 600B/窗口 24/≤1MB/90s 过期，
    `campus_fallback.rs:12-18`）
  ④ legacy 全段广播 192.168.0.0/16（`http.rs:68-87`，代码在但入口未见调用）
- 电池/doze：**Kotlin 侧无 WifiManager.MulticastLock**（全仓 grep 无命中；
  manifest 声明 CHANGE_WIFI_MULTICAST_STATE 但未用 Java 锁）——root daemon
  是原生 root 进程不受 app 层组播过滤约束；电池优化豁免引导在设置页
  （`MiuixPreferredPage.kt:296-299`）
- 权限（`AndroidManifest.xml:4-18`）：INTERNET、RECEIVE_BOOT_COMPLETED、
  FOREGROUND_SERVICE(+CONNECTED_DEVICE)、CHANGE_WIFI_MULTICAST_STATE、
  POST_NOTIFICATIONS、READ_MEDIA_IMAGES/VIDEO、READ_EXTERNAL_STORAGE(maxSdk 32)
- 网络韧性（对鸿蒙有参考价值）：3s 轮询绑定变化、连续 3 次确认→daemon
  自重启重绑 socket（`main.rs:413-470`）；绑定检测=ip addr/route/UDP 三级，
  接口优先级 wlan>eth>usb>bridge，排除 tun/wg/tailscale/rmnet
  （`lib.rs:98-142,202-308`）；出站不固定源地址防「Cannot assign requested
  address」（`main.rs:342-358`）；ARP 邻居钉住 `su ip neigh replace`
  （`lib.rs:528-588`）

#### 1.3 TLS 实现现状（安卓弱口径实证）

- Android 证书：openssl vendored 生成 RSA-2048 自签（CN="AirSend Android
  Module"、3650 天、**EKU 仅 serverAuth**、SAN localhost/127.0.0.1、
  SHA-256 签名），持久化 `/data/adb/airsend/server-cert.pem(0644)+
  server-key.pem(0600)`，启动加载失败即重建（`main.rs:97-242`）
- fingerprint=cert.digest(SHA-256) 十六进制（X509 DER 哈希，`main.rs:73-76`）
  ——**与 AirLane 协议口径一致**（`ai-spec/protocol.md:25`）
- 服务端：rustls `with_single_cert` + **`with_no_client_auth()`**
  （`server/http.rs:60-62`）——**不要求客户端证书，偏离官方 LocalSend
  默认行为**（官方 Web 分享关闭时握手层强制客户端证书，
  `ai-spec/protocol.md:52-59`）
- 出站客户端：reqwest `danger_accept_invalid_certs(true)` + `no_proxy()`
  （`main.rs:338-342`）——**Android 侧信任一切 + 无指纹 pin**
- macOS 对照（AirLane fork 继承形态）：openssl CLI 生成
  （`CertificateManager.swift:142`），fingerprint=SHA256(DER)（`:215-218`）；
  出站 URLSession SessionDelegate **TOFU**：无期望指纹→直接放行，有期望→
  不匹配取消（`SessionDelegate.swift:75-108`）；**出站被质询时出示设备
  证书**（`SessionDelegate.swift:88-95`，注释原文含 "The peer requested a
  client certificate... Present the loaded device credential"；与
  `ai-spec/protocol.md:60-63` 事实标准同口径=发送侧被要求时必须出示——
  原文「同样无客户端证书出示」与代码事实相反，勘正）；mac 真实弱口径仅在
  服务端侧：TLS 握手不要求对端证书（`HTTPTransferServer.swift:404`
  set_peer_authentication_required(false)，指纹校验移交应用层）；服务端
  协议版本 min TLS1.2 / max TLS1.3（`HTTPTransferServer.swift:397-398`；
  本仓 mac 侧注释 `:1814` 自称「强制 TLS 1.2」与代码自身存在出入，本稿
  以代码为准）；证书 EKU 含 serverAuth+clientAuth（openssl 配置
  `CertificateManager.swift:130`；原文误标 `HTTPTransferServer.swift:1638`
  ——该处实为 isClipboardPayload 1MB 判定，勘正）；此勘正不影响 §6.2
  设计方向（鸿蒙出示证书恰与 mac 现状互通）
- 代理解毒：daemon 启动强制 `NO_PROXY=*`、清除全部代理 env
  （`main.rs:247-254`）——局域网工具在 VPN/代理环境下的连接卫生先例

#### 1.4 HTTP 服务器五端点 + DTO + 会话状态机

- 路由（`server/http.rs:138-152`）：POST `/register`、GET `/info`、POST
  `/prepare-upload`、POST `/upload`、POST `/cancel`；**无
  /prepare-download//download**（README「Download API 未实现」）；body
  上限 1GiB（`http.rs:153-154`）
- DTO：`FileMetadata{id,fileName,size,fileType,sha256?,preview?,
  metadata{modified,accessed}?}`（`models/file.rs:8-29`，发送侧 sha256 恒
  计算 `file.rs:47`）；`PrepareUploadRequest{info,files}` /
  `Response{sessionId,files:token}`（`upload.rs:73-85`）；token=UUID v4
- 会话状态机：`SessionStatus` Pending/Active/Completed/Failed/Cancelled
  （`transfer/session.rs:18-25`）；upload 闸=Active+token 匹配
  （`upload.rs:333-357`）；cancel→Cancelled（`upload.rs:663-679`）
- **协议库/策略解耦模式（鸿蒙版直接对齐的结构先例）**：
  `IncomingTransferHandler` trait（authorize/staging_path/progress/completed/
  failed/cancelled，`upload.rs:41-71`），daemon 在 `ipc.rs:321+` 实现
  ReceivePolicy：FullAccess(默认)/Off/TrustedOnly（`ipc.rs:375-395`；legacy
  Ask 归一化为 FullAccess `config.rs:143-146`）——协议层零 UI 零策略，接收
  策略/落盘/进度全部经 trait 注入
- 安卓弱口径两项（AirLane 严格口径的对立面）：**无 PIN**（全仓无 ?pin=
  处理、无 401，grep 实证）；**接收侧无 sha256 校验**（无 422）
- 剪贴板截胡：text/plain ≤1MB 不落盘直接推 UDS（`upload.rs:26,375-410`）
  ——**仅按 MIME，不看文件名**（与 macOS/AirLane 文件名+MIME 双因子约定
  不同，见 §2.3）

#### 1.5 文件系统

- root 模式：POSIX 直写 `/sdcard/Download/AirSend`（`config.rs:72-75` 默认）、
  image/video→`/sdcard/Pictures/AirSend`（`upload.rs:416-422`）；冲突自动
  重命名「stem (N).ext」循环探测（`upload.rs:436-461`）；图片/视频落盘后
  `am broadcast MEDIA_SCANNER_SCAN_FILE` 刷相册（`upload.rs:514-527`）；
  **流式写盘不整包缓存**、失败清理残文件（`upload.rs:476-499`）；managed
  路径经 staging_path+completed 回调（`upload.rs:532-652`）；目的路径校验
  限共享存储绝对路径（`config.rs:304-319`）——root 直写，不用 SAF
- no-root 模式：app 私有目录（env AIRSEND_DOWNLOAD_DESTINATION→
  externalFilesDir/Download，`AirSendService.kt:92-108`）；分享出口 URI→
  PathUtils 实路径，失败拷贝 cache/airsend-outgoing（24h 保留，
  `AndroidRuntimeReader.kt:237-260`）；SAF 树 URI→/storage/emulated/0 映射
  （resolveDirectory，`AndroidRuntimeReader.kt:262-276`）；写文档
  `openOutputStream(uri,"wt")`
- 对鸿蒙的含义：root 直写路径在鸿蒙无对应物（无 root 生态），鸿蒙版对应
  链路是 picker 目录授权+URI 写（B 线 §1 第 5 项，见 §7.5）；「流式写盘+
  失败清残+应用层冲突重命名+媒体目录分流」四条语义可平移。

#### 1.6 分享与剪贴板集成

- manifest：ShareTargetActivity 承接 SEND+SEND_MULTIPLE `*/*`
  （`AndroidManifest.xml:100-113`）；ColorOS 弹性窗口规避：
  finishAndRemoveTask+PendingIntent 转发自家 AirSendShareDialogActivity
  （`ShareTargetActivity.kt:27-52,46-53`）
- Direct Share：AirSendShareShortcutPublisher 按在线设备发布快捷方式，订阅
  daemon peers_changed 事件、hash 去重后更新（`AirSendService.kt:371-488`）
- 剪贴板写入（Mac→Android）：daemon→UDS `\0airsend_app_ipc`→app
  LocalServerSocket 接收→主线程 setPrimaryClip（no-root，
  `AirSendService.kt:230-285`）/ Xposed system_server UID 1000 直写（root，
  绕 Android 10+ 后台剪贴板限制，`ClipboardHook.kt`）
- 剪贴板读出（Android→Mac）：Xposed hook
  `ClipboardService$ClipboardImpl.setPrimaryClip`（system_server，
  `ClipboardHook.kt:52-70`）/ no-root OnPrimaryClipChangedListener
  （`AirSendService.kt:287-312`）；**事件驱动监听**（非轮询）；防回环
  isWritingFromSync 标志 500ms（`ClipboardHook.kt:22-24,46-48`）；双端 3s
  去重窗（`AirSendService.kt:47,271-280`；`main.rs:64`）
- 截图推送（⑬ 截图监视项参考，§8.13——2026-12-11 裁决纳入）：root=
  inotify 双目录（/data/media/0/{Pictures,
  DCIM}/Screenshots）+1s EXT4 刷盘延迟+碎片过滤（`main.rs:502-601`）；
  no-root=MediaStore ContentObserver+screenshot 名匹配+600ms 延迟
  （`AirSendService.kt:314-354`）

#### 1.7 前后台策略

- 完整模式：daemon=Magisk 模块系统级启动，发现/传输**永不随 app 生命周期
  停止**；app 侧 AirSendService 前台服务（connectedDevice 类型
  `manifest:145-147`、START_STICKY `AirSendService.kt:214`、BootReceiver
  BOOT_COMPLETED `manifest:120-127`）
- 服务自裁：root daemon 可达时 app 前台服务 stopSelf
  （`AirSendService.kt:146-165`）；前台契约先静默通知立即履行再按偏好调整
  （`AirSendService.kt:62-77`）
- 通知渠道 visible(IMPORTANCE_LOW)/silent(IMPORTANCE_MIN)
  （`AirSendService.kt:167-185`）
- no-root 模式：ProcessBuilder 拉起捆绑 daemon（libairsend_daemon.so，env
  AIRSEND_DATA_DIR 沙箱，`AirSendService.kt:82-119`），服务 onDestroy 即杀
  进程（`AirSendService.kt:499-502`）——**双档运行模式同一代码**（完整/
  基础），每子系统特权/无特权两档，是鸿蒙受限后台的降级链设计先例
- root daemon 控制：su -c 脚本（start/repair/stop，supervisor
  /system/bin/airsend_supervisor，`AndroidRuntimeReader.kt:109-176`）

#### 1.8 PIN 与信任模型（安卓=无 PIN+指纹白名单）

- **无 PIN**（协议 ?pin= 完全未实现）；替代=信任指纹白名单：
  config.json `trusted_peer_fingerprints` + `preferred_target` +
  `manual_peers{id,alias,address,port,fingerprint}`（`config.rs:34-59`）
- 自动同步（剪贴板/截图）只发可信目标（trusted_automatic_target，
  `main.rs:693-714`）——与 AirLane 截图同步「单设备且必须 trusted」裁定
  同语义（M2B 设计第 2 项，`docs/superpowers/specs/2026-12-09-m2b-feature-parity-design.md:37`）
- 接收裁决 ReceivePolicy：FullAccess 默认全收 / TrustedOnly 白名单 / Off
  （`ipc.rs:375-395`）；信任增删走 IPC（`ipc.rs:924-962`）
- 持久化：`/data/adb/airsend/config.json`（0600、临时文件+rename 原子写+
  fsync、损坏备份恢复，`config.rs:170-290`）——**明文 JSON 非 keystore**；
  传输历史 rusqlite history.db；TLS 身份 PEM 文件持久化（防指纹漂移）

#### 1.9 i18n

- App 语言仅**中/英**（`AirSendLocale.kt` AirSendAppLanguage{zh-CN,en}，
  SharedPreferences airsend_locale/language_v1，Android 13+ per-app locale
  迁移）；values/strings.xml 含 286 个 airsend 键，其他语言目录几乎零翻译
  （bg/es/in 各 2 键）；macOS 平行实现（`AirLaneLocalization.swift`
  zh-Hans/en 字典+UserDefaults airsend.ui.language.v1）
- AirLane 双端现状（本仓实读）：macOS 双语字典
  （`macos/Sources/AirLane/UI/AirLaneLocalization.swift`，preferenceKey
  `airlane.ui.language.v1`）；Windows 六语资源
  （`windows/src/AirLane.App/Strings/{en-US,zh-CN,fr-FR,es-ES,ja-JP,ko-KR}/
  App.resw`，约 570 键粗计）——双端语言覆盖不对称，如实声明；鸿蒙版最终
  态取 zh_CN/en_US 双语口径（见 §8.12）

#### 1.10 协议版本口径

- API 路径=`/api/localsend/v2/`；`DeviceInfo.version` 字段=**app/daemon
  版本号**（daemon 5.0.2 `main.rs:292`、lib 默认 3.5.0 `device.rs:158`、
  macOS=AirSendAppMetadata.version `UDPDiscoveryService.swift:171`）——
  **不是协议版本 "2.2"**；全仓无 "2.2" 协议串；无版本协商逻辑（对端
  version 缺省按 "2.0" 显示 `HTTPTransferServer.swift:951`）；内部 UDS IPC
  protocolVersion=1（`protocol.rs:5`，`ipc.rs:1749-1750` hello op）
- AirLane 双端现状（本仓实读，口径不一致，如实记录）：Windows
  `V2Dtos.cs:7` `public const string Version = "2.2"`（协议版本语义）；
  macOS fork 继承 AirSend 形态填 app 版本号。`ai-spec/protocol.md:21`
  规范语义为协议版本 "2.0"。鸿蒙版口径见 §6.7 与留裁决清单。

### 2. 双端共享设计模式（零共享代码+平行实现+约定对齐）

- **零共享代码**：macOS(Swift/Network.framework/URLSession) 与
  Android(Rust/Kotlin) 各自独立实现 v2 wire 协议——第三端（鸿蒙）沿用的
  正是「**平行实现+约定对齐**」而非共享库模式；AirLane 自身（macOS fork
  +Windows C# 重写）已是同一模式的第二轮回，鸿蒙是第三端
- 一致性手段四条（A 线 Q10）：
  1. **平行 DTO 同字段**（Swift MulticastDto ↔ Rust DeviceInfo，均含非标
     macAddress 扩展+announce 标志）——约定文档化是唯一对齐工具
  2. **平行端口常量但传输端口刻意分叉**（53318/53319）+**候选端口数组
     互探 `[advertised,53318,53319]`**（`discovery/http.rs:13-23`）兜底，
     device.port 字段保持权威——为多端各自端口留余地
  3. 平行策略枚举（ReceivePolicy↔macOS 接收策略；AirLane 双端为
     Off/TrustedOnly/Ask/FullAccess 四档，见 §8.2）
  4. 双端各自的 fallback/HTTP compat（Rust CampusEnvelope↔Swift
     CampusFallbackCoordinator+PlainHTTPCompatServer）
- **不一致实证（既有债）**：Android 剪贴板截胡只看 MIME（text/plain≤1MB
  `upload.rs:375`），macOS/AirLane 用**文件名+MIME 双因子**约定
  （clipboard.txt/10–13 位数字名 .txt；clipboard.png 等四形态，AirLane M3A
  设计定档）——双端负载约定不统一是 AirSend 的既有债，**鸿蒙版必须统一
  按 AirLane 双因子约定实现**（见 §6.5）
- IPC 命名双端复用：airsend_ipc/airsend_app_ipc 抽象 UDS 双通道（Xposed 与
  Kotlin 共用同一通道名）——鸿蒙无 UDS 需求（单进程内分层即可），该先例
  仅作架构分层参考
- 鸿蒙痕迹：**无**（全仓无 harmony/ohos/鸿蒙；唯一 grep 命中是
  "CannotConnectToHost" 含 ohos 子串的误报 `FileSender.swift:672`）——
  鸿蒙版是从零第三端，无上游可继承

### 3. License 红线专节（设计采信前置约束）

许可事实分层（A 线 §0，上游仓 7af38d2 实证）：

| 层 | 许可 | 锚点 |
|---|---|---|
| 仓库根 | **MIT**（Copyright (c) 2026 Thom Yorke & Contributors） | `/tmp/airsend-research/LICENSE:1-3`；本仓 `THIRD_PARTY_NOTICES.md:6-7,25`（快照 commit 7af38d2、原文归档 `macos/LICENSE`） |
| Android Kotlin 侧 | **GPL-3.0-only**（550/636 个 .kt/.java 文件带 SPDX 头，`com/rosan/installer/**`=InstallerX Revived fork 部分） | `AndroidRuntimeReader.kt:1`、`AirSendAuthorizationMode.kt:1-2`（A 线计数） |
| AirSend 自研 Kotlin（`com/airsend/**`，15 文件） | 无文件级头，依仓根 MIT 推定 | A 线 §0 |
| vendored 协议库 `Android/patches/localsend`（wylited/localsend 0.2.2） | **Apache-2.0** | `patches/localsend/Cargo.toml`（license 字段） |
| Rust daemon（`airsend_daemon/src/**` 自研部分）与 macOS Swift | 无文件级头，依仓根 MIT | A 线 §0 |

**对鸿蒙客户端的三条红线（本设计稿全篇生效）：**

1. **严禁复制安卓 Kotlin 代码**：安卓 Kotlin 域 550/636 文件 GPL-3.0 头
   （InstallerX fork 传染区）；自研 15 文件虽依仓根 MIT 推定，但与 GPL 区
   同仓同语言甄别成本高——**统一按「不复制任何安卓 Kotlin 代码」执行**，
   仅允许设计级参考（架构/策略/流程语义）。抄安卓 Kotlin=进入 GPL-3.0 区。
2. **Rust vendored localsend crate=Apache-2.0**：若候选 B 复用该库（源码
   形态或编译产物），**必须带 Apache-2.0 声明与归属**（NOTICE 义务），
   入仓 THIRD_PARTY_NOTICES.md 同 macos/LICENSE 先例。
3. **AirSend Rust daemon 自研部分（MIT）可参考**：协议流程/降级链/连接
   卫生语义可参考甚至按 MIT 复用（附归属）；macOS Swift（MIT，本仓已
   vendored）同理。设计参考无传染；红线只在「复制 GPL 区代码」。

AirLane 仓侧既有合规锚点：`THIRD_PARTY_NOTICES.md`（AirSend 快照 7af38d2 +
MIT 归档）、`macos/LICENSE`、`windows/NOTICE`——鸿蒙席若引入第三方
（Rust crate/NDK OpenSSL 等）按同模式增补。

### 4. HarmonyOS 能力映射（B 线 14 项）与三难点

#### 4.1 14 项协议需求→鸿蒙能力映射总表

| # | 需求 | 定性 | 风险 | 关键 API（B 线锚点：OpenHarmony docs，gitee.com/openharmony/docs，master+5.0R 双分支） |
|---|---|---|---|---|
| 1 | UDP 组播发现 | 可行 | 低 | `@ohos.net.socket` MulticastSocket（API 11+）：bind(0.0.0.0:53317)+`addMembership`+`setMulticastTTL`+`setLoopbackMode`；广播 `UDPSocketSendOptions.broadcast`；权限 INTERNET（normal）。**无组播锁等价物（wifi.md 全文查证缺失）** |
| 2 | TCP/TLS 服务端 | 变通 | 中 | `TLSSocketServer`（10+）bind+listen（TLSSecureOptions cert/key/ca/protocols TLSv1.2 默认）；**双向认证 `isBidirectionalAuthentication`（12+）+`getRemoteCertificate()`**；**HTTP Server 官方 SDK 缺口→自研 HTTP/1.1 子集**；**运行时自签证书 ArkTS API 缺口（master+5.0R 查证无签发类）→NDK OpenSSL 自签** |
| 3 | TLS 客户端证书+解析/指纹 | 可行 | 低 | `TLSSocket.connect` secureOptions{ca,cert,key}（9+，cert+key 齐备自动双向）；http `clientCert`（11+）；certFramework `createX509Cert`（解析/getEncoded DER）；cryptoFramework `createMd('SHA256')` |
| 4 | 本地 HTTP 客户端（信任自签） | 可行 | 低 | `@ohos.net.http`（9+）`caPath`（10+，沙箱 .pem，仅 .pem 后缀）+certificatePinning（12+，SHA-256）；**无跳过校验选项（skipRemoteValidation 仅 TLSSocket，http 确认无）**——信任自签=收对端 CA 写沙箱+caPath 指定，等价且更合规；大文件接收必须 `requestInStream`（10+，默认接收上限 5MB/23 起 50MB，maxLimit 可调）；multipart=`multiFormDataList`（11+，能力储备） |
| 5 | 文件系统（接收落盘） | 可行偏变通 | 中低 | `DocumentViewPicker.select`+`DocumentSelectMode{FOLDER}`（11+，单次最多 1 目录 API 20 前）；select=临时只读、save=临时读写；`@ohos.fileshare.persistPermission`（11+，重启后需激活）；`@ohos.file.fs` URI 写；图库 SaveButton。**目录静默写入链路待 PoC**；兜底=沙箱+确认式导出 |
| 6 | 剪贴板 | 可行 | 低 | `@ohos.pasteboard`：写 createData(MIMETYPE_TEXT_PLAIN/MIMETYPE_PIXELMAP)+writeData；**读监听 `on('update')`（7+）事件驱动（优于 AirLane 双端 3 秒轮询先例）**；读取有授权弹窗管控（华为侧，知识补充待验证）→接收侧做用户可见「粘贴导入」交互 |
| 7 | 后台保活 | 变通 | **高** | backgroundTaskManager `startBackgroundRunning`+`backgroundModes:["dataTransfer"]`+KEEP_BACKGROUND_RUNNING；**硬约束：首次进度更新超 10 分钟未更新即取消+进度通知必须实况窗**；WIFI_INTERACTION 仅系统应用；空闲常驻监听无合规通道 |
| 8 | 通知 | 可行 | 低 | `@ohos.notificationManager`（9+）publish；`requestEnableNotification`（10+）；`NotificationActionButton`+WantAgent 动作按钮；实况窗（liveView）/ContinuousTaskNotification（12+） |
| 9 | 分享接收集成 | 可行 | 低 | `ShareExtensionAbility`（API 10+，Stage）出现在系统分享面板；隐式 Want+skills；华为 Share Kit 细节=知识补充待验证 |
| 10 | 持久化 | 可行 | 低 | `@ohos.data.preferences`（9+，轻量 KV）；`@ohos.data.relationalStore`（10+，RDB/SQLite）；`@ohos.security.asset`（PIN/私钥安全存储，AuthType/Accessibility 设备锁绑定；明文 key 取出落沙箱临时文件属工程权衡） |
| 11 | i18n | 可行 | 低 | `resources/{base,zh_CN,en_US}/element/string.json`+`$r('app.string.xxx')` 运行时自动匹配；应用偏好语言优先 |
| 12 | 开发环境 | 可行 | 低 | DevEco Studio（SDK 内嵌）+Command Line Tools；hapsigner 本地全链路（密钥/CSR/证书/Profile/签名）；**hdc USB+无线（tmode port+tconn IP:port）局域网真机调试不依赖华为云**；自动签名需华为账号一次性（知识补充待验证） |
| 13 | 框架档位 | 无风险 | — | 纯 ArkTS Stage 模型（FA 不再主推）；**最低 API 12（HarmonyOS 5.0/NEXT 基线）**——所需关键 API（组播 11+/TLS 服务端 10+/双向 12+/http clientCert 11+/picker 11+）全部可用；4.x 双框架设备不在目标范围 |
| 14 | 风险综合 | — | — | 三难点汇总见 §4.2；总体结论：**技术可行性成立，无平台级硬阻断** |

#### 4.2 三难点综合结论（B 线）

1. **后台保活（组播常驻监听）→变通（偏高，三难点之首）**：传输期
   DATA_TRANSFER+实况窗可靠；空闲常驻受「10 分钟无进度更新即取消」硬约束
   （WIFI_INTERACTION 三方不可用）。设计口径：前台使用期全程监听；后台靠
   通知点击/wantAgent 唤醒；**产品文案不承诺后台常收**。唯一可能影响
   「秒级响应」体验的项。
2. **TLS 双向认证 HTTPS 服务器→变通（中）**：传输层完整（TLSSocketServer
   10+、isBidirectionalAuthentication 12+、客户端证书/指纹获取齐备），需
   自研两块：HTTP/1.1 服务器有限子集（路由集小无 keepalive，工作量可控）
   与运行时自签证书（ArkTS 无签发 API→NDK OpenSSL 自签，或预置共享证书
   的降级方案——降级方案伤唯一指纹模型，不采）。工程量问题非平台阻断。
3. **文件落盘→可行偏变通（中低）**：FOLDER 选择（11+）、persistPermission
   （11+）、fs URI 写、图库 SaveButton 全链路存在；「选定目录后续静默写入」
   的目录级授权精确链路需 PoC；兜底=沙箱接收+确认式导出（体验降级但功能
   不缺失）。

#### 4.3 未定位项汇总（A/B 线如实）

B 线未定位/确认缺失（详见 B 线报告 §3-4）：
- 华为站全部页面正文（JS SPA 工具抓取仅得壳）：DevEco 版本/系统要求、
  自动签名/免费个人证书细节、AGC 发布流程、「纯血鸿蒙」官方表述、华为
  Share Kit 完整规格——均标知识补充待浏览器人工验证
- wifiManager 组播锁等价物：**确认不存在**（js-apis-wifi.md 全文查证，
  非未定位）
- ArkTS 运行时 X509 自签签发 API：**确认不存在公开 API**（master+5.0R；
  有 CSR 18+/PKCS12 21+，无签发）
- @ohos.net.http 跳过证书校验：**确认不存在**（skipRemoteValidation 仅
  TLSSocket）
- 系统级文件名冲突处理 API：未定位（应用层自理，业界惯例）
- 后台剪贴板读取官方限制条文：OpenHarmony 文档未载明（华为隐私口径需
  人工验证）
- 本地网卡地址枚举（/24 探测所需 @ohos.net.connection 形态）：**本轮 B 线
  未覆盖，待文档验证**（小M 汇总笔补充标注，A 线 /24 探测是 fallback 链
  项之一）

A 线未核实项（如实）：官方 LocalSend 客户端对 version="5.0.2" 注册包的
实际兼容行为（未实机验证）；campus_fallback 876 行仅读头部；macOS
PlainHTTPCompatServer.swift 细节未逐行；no-root 捆绑 daemon gradle 构建链
未追溯；翻译覆盖仅 grep 键计数；AirLane fork 基线与上游 HEAD 对应关系未在
该任务核对（本仓侧以 THIRD_PARTY_NOTICES.md:6 快照锚为准）。

---

## 第二部分 设计稿（鸿蒙客户端最终态全景）

> 定位重申（协调席补充令）：**最终态全景设计**——功能清单=AirLane 双端
> 现状全集（13 项，§8——2026-12-11 截图监视裁决纳入后全集）；实施分
> 阶段（§10）每阶段交付最终态的子集，
> **不降范围**。未查能力在功能项内标「待 PoC 定形态」。

### 5. 架构分层选型（留裁决：BOSS 拍板）

两候选都必须支撑 §8 最终态全集；工作量矩阵按全集算。

#### 5.1 候选 A：ArkTS 全自研协议层

- 形态：单 HAP 应用，纯 ArkTS（Stage，API 12+）。分层对齐 A 线「协议引擎
  独立+策略注入」模式：`protocol` 模块（发现/传输/DTO/会话状态机，零 UI
  零策略）+ `policy` 模块（IncomingTransferHandler 等价 interface：
  authorize/stagingPath/progress/completed/failed/cancelled，对齐
  `upload.rs:41-71` trait 粒度）+ ArkUI UI 层。网络栈=MulticastSocket/
  TLSSocketServer/TLSSocket/@ohos.net.http；HTTP/1.1 子集在 ArkTS 实现；
  自签证书走 NDK OpenSSL（ArkTS 经 FFI 调用签名函数，或用 hapsigner 思路
  的预置+运行时混合——**NDK FFI 单点小而深**）。
- 利：无 Rust 交叉编译/FFI 工程链；DevEco 单仓单语言，调试面单一；B 线
  14 项能力全部直接消费；升级跟随 API 版本简单。
- 弊：HTTP/1.1 服务器子集+TLS 双向+流式收发全在 ArkTS 层，大文件吞吐与
  GC 压力**待 PoC 实证**；三端三语言平行实现（AirLane 本就是平行实现
  模式，此为一致代价非新增）；协议逻辑无法与桌面端共享（零共享代码模式
  下两候选相同）。
- 工作量定性（按全集）：协议引擎（发现+TLS+HTTP 子集+会话）中偏大；
  NDK OpenSSL 仅证书签发单点（小而深）；UI/集成层与其他候选相同。

#### 5.2 候选 B：Rust 引擎经 NDK + ArkTS UI 薄壳

- 形态：Rust 协议引擎编译为 ohos 目标（rustc aarch64-unknown-linux-ohos，
  **NDK Rust 工具链与 DevEco .so 打包链路待 PoC**），以 napi-rs/ohos-rs
  形态进程内直调（AirSend 三组件用 UDS 解耦是因为 root 跨进程，鸿蒙单
  进程内 FFI 即可，IPC 层省略）。协议引擎两条子路线（License 红线约束
  下）：
  - B1 复用 vendored wylited/localsend crate（Apache-2.0，须带声明）：
    组播/路由/会话/策略 trait 现成（AirSend 5.0.2 实证），**但需改造其
    TLS 弱口径**（rustls `with_no_client_auth`→客户端证书校验，对齐
    AirLane 严格标准）
  - B2 参考 AirSend Rust daemon MIT 自研部分重写（MIT，归属声明）：吸收
    流程/降级链语义，按 AirLane 严格口径写网络栈
  - 网络栈走 Rust（socket/组播/rustls+openssl/HTTP 服务器 axum 或手写），
    或仅协议逻辑在 Rust、网络仍走 ArkTS API（后者 FFI 边界碎，不推荐）
- 利：对齐 A 线「协议引擎独立+策略注入 trait」最直接；性能（流式/并发）
  稳；**三难点之二（TLS 双向服务器+自签）在 Rust 栈内是已验证形态**
  （AirSend daemon openssl vendored 自签+rustls 先例，改造成双向）；协议
  引擎可为后续第三端复用奠基。
- 弊：**NDK Rust→HAP 工程链路待 PoC**（交叉编译/.so 打包/napi FFI/调试
  体验）；双语言边界（系统能力——picker/通知/长时任务/剪贴板/分享——
  全在 ArkTS 侧，引擎与系统层之间需桥接设计）；B1 路线背负 Apache-2.0
  vendored fork 的长期维护分叉；DevEco 对 Rust 生态支持形态属知识补充
  待验证。
- 工作量定性（按全集）：FFI+构建链是新增大头（风险集中在 PoC 可消化的
  工程问题）；协议引擎省（B1）/中（B2）；UI/集成层与候选 A 相同。

#### 5.3 支撑矩阵与推荐

| 最终态需求 | 候选 A | 候选 B |
|---|---|---|
| 发现层（组播+announce+fallback） | ArkTS MulticastSocket | Rust socket（或 ArkTS 桥） |
| TLS 双向服务器+自签 | TLSSocketServer(12+)+NDK OpenSSL 签发+ArkTS HTTP 子集 | Rust rustls+openssl（AirSend 先例改双向） |
| 大文件流式收发 | requestInStream（接收向实证）/发送向请求体形态**待 PoC** | Rust 流式（AirSend 流式写盘先例） |
| 后台保活/通知/分享/剪贴板/文件授权/picker/i18n | ArkTS（两候选相同，均在 ArkTS 层） | 同左（经桥接调用引擎） |
| License 合规 | 仅参考语义（MIT 区） | B1 须 Apache-2.0 声明；B2 MIT 归属 |

**推荐（小M 倾向，最终 BOSS 拍板）**：PoC 批（§10 阶段 1）三件最小验证按
候选 A 路径执行（全部是 ArkTS 层事），**增设第四件 PoC：NDK Rust 工程链路
可行性**（候选 B 的唯一结构性未知）。PoC 结果出齐后裁决：NDK 链路成本可
接受→候选 B（B1 复用+双向改造 或 B2 重写，届时一并裁决）；成本超预期→
候选 A 退守（HTTP 子集自研是两候选共同必做项，沉没成本最小）。裁决项入
§11 留裁决清单。

### 6. 协议与安全最终态口径（AirLane 严格标准）

**明确声明：不继承 AirSend 安卓弱口径**（§1.3/§1.4 实证的五项：服务端无
客户端证书、出站信任一切无 pin、无 PIN、接收无 sha256 校验（无 422）、
剪贴板仅 MIME 截胡）。协议事实源=本仓 `ai-spec/protocol.md`（与规范冲突
时以规范为准并回写该文件）。

#### 6.1 协议事实源与端点

- 网络常量：发现 UDP 组播 `224.0.0.167:53317`（组播组 224.0.0.0/24，
  非 mDNS）；传输 TCP HTTPS 53317 可配置（`ai-spec/protocol.md:6-14`）
- 端点族 `/api/localsend/v2/`：register/prepare-upload/upload/cancel/
  prepare-download/download/info（`ai-spec/protocol.md:29-39`）；**文件
  传输纯二进制 body，无 multipart**（`:41`——@ohos.net.http 的
  multiFormDataList 是能力储备，协议实现不使用）
- 设备信息对象（register/announce 通用）：alias/version/deviceModel/
  deviceType/fingerprint/port/protocol/download/announce（`:19-23`）；
  deviceType 枚举含 mobile/desktop/headless/web/server——鸿蒙端取
  `mobile`（deviceModel 填设备型号）
- 错误码：204/400/401（PIN 错）/403/409/422（sha256 失败）/429/500
  （`:74-78`）
- 会话时序与 Download 流明文 HTTP 约束（`:80-95`）按 protocol.md 执行

#### 6.2 TLS 双向认证与客户端证书（AirLane 严格标准核心）

- 接收侧（服务器）：TLS 握手层**要求客户端证书**（等价官方 Web 分享关
  闭默认形态，`ai-spec/protocol.md:52-59`）；`/prepare-upload` 请求体
  `info.fingerprint` 与所出示证书不一致→**403**（先于 PIN 与访问策略）
- 实现形态（候选 A）：TLSSocketServer `isBidirectionalAuthentication=true`
  （API 12+）+`getRemoteCertificate()` 取对端证书→指纹校验（B 线 §1 第
  2 项）；（候选 B）：rustls/openssl 客户端证书校验（改造点）
- 发送侧（客户端）：所有出站 HTTPS 请求**出示与监听端同一张证书**的身份
  （`ai-spec/protocol.md:60-63`）；TLSSocket secureOptions{cert,key} 齐备
  即双向（B 线 §1 第 3 项）；http 模块用 `clientCert`（API 11+）
- 信任对端自签：接收对端 CA→写沙箱 .pem→`caPath` 指定完成校验（等价
  「信任自签」且符合指纹模型；**无跳过校验选项**，B 线确认），可叠加
  certificatePinning（12+，SHA-256）

#### 6.3 fingerprint 与身份持久化

- fingerprint=HTTPS 证书 DER 的 **SHA-256**（十六进制；`ai-spec/protocol.md:25`；
  A 线同口径锚 `main.rs:73-76`）；ArkTS 侧=cryptoFramework
  `createMd('SHA256')`+certFramework `createX509Cert` getEncoded DER
- **身份必须持久化**：重启后指纹漂移会被对端当作伪装（`ai-spec/protocol.md:62-63`）；
  私钥入 asset（§7.3），指纹恒定

#### 6.4 PIN（鸿蒙版必须实现，AirSend 安卓未实现）

- 接收方开启 PIN 后：prepare-upload 必须带 `?pin=`，错误/缺失→**401**
  （`ai-spec/protocol.md:70-73`）
- 发送侧 PIN 会话级策略（对齐 AirLane 双端 M3A 定档）：单台发送 401→弹
  PIN 重试；多选群发遇 401→**不逐台弹窗，该台记失败**（failFast），失败
  隔离不阻断其余台（M3A 设计 `:41,280-287`；Windows 先例
  `UseSendTransfer.cs:286-292` 注释锚点）
- PIN 存储入 asset（设备锁绑定，§8.8）

#### 6.5 剪贴板负载判定（文件名+MIME 双因子+64MB，对齐 AirLane 双端约定）

v2 协议无剪贴板专用信令——剪贴板内容走普通文件传输，识别靠负载约定
（`ai-spec/protocol.md` 语义+AirLane M3A 定档）：

- 文本侧判定集：`clipboard.txt` / 官方 10–13 位数字名 `.txt`（两种官方
  形态是版本差异，双口径都兼容；UUID 名靠 MIME 因子覆盖）（M3A 设计
  `:67-72`）
- 图片侧判定四形态：`clipboard.png`（双端自动同步统一形态）、
  `clipboard-image.<png|jpg|bmp|gif>`（Windows 手动发送既有）、
  `Mac_Clipboard_<数字>.png`（macOS 旧版互通）、`clipboard_` 前缀+
  `png|jpg|jpeg|gif|bmp` 扩展（官方 `clipboard_<日期>_<时间>.<ext>` 宽化
  兼容，不校验日期结构）（M3A 设计 `:206-215`）
- 判定条件：**整会话单文件 + MIME 匹配 + 文件名形态匹配 + 大小 ≤
  64MB=67108864（同值常量，接收判定与发送侧预检共用）**；文件名与 MIME
  判定大小写不敏感；发送侧预检超限不发并通知（M3A 设计 `:206-215`）
- 歧义边界（如实继承 AirLane 取舍）：用户主动发一个恰好叫 clipboard.png
  的文件会被写回剪贴板——双端既有取舍，鸿蒙对齐接受
- preview：文本单文件填 protocol `preview`（官方形态）；图片不填（M3A
  `:67-72,206-215` 语义）

#### 6.6 明确不继承的 AirSend 安卓弱口径清单（对照表）

| 项 | AirSend 安卓现状（A 线锚点） | 鸿蒙版最终态（AirLane 严格） |
|---|---|---|
| 服务端客户端证书 | `with_no_client_auth()`（server/http.rs:60-62） | 双向强制，指纹不匹配 403 |
| 出站校验 | 信任一切+无 pin（main.rs:338-342） | caPath 信任对端+客户端证书出示 |
| PIN | 无（无 ?pin= 无 401） | 401 语义+会话级 failFast/prompt |
| 接收 sha256 | 无校验（无 422） | 校验失败 422（protocol.md:74-78） |
| 剪贴板截胡 | 仅 MIME text/plain≤1MB（upload.rs:375-410） | 文件名+MIME 双因子+64MB（§6.5） |

#### 6.7 版本字段口径

- 规范语义：version=协议版本 "2.0"（`ai-spec/protocol.md:21`）；AirLane
  Windows 填 "2.2"（`V2Dtos.cs:7`），macOS fork 继承 app 版本号口径
  （§1.10）——**双端现状不一致，如实记录**
- 鸿蒙版：对齐 Windows/规范语义（协议版本 "2.2"）为**默认倾向**，联调批
  与官方客户端+双端实测后定档（官方对非 "2.x" version 的兼容行为 A 线未
  实证）——入留裁决清单

### 7. 横切基础设施设计

#### 7.1 发现层

- 组播通道：MulticastSocket `constructMulticastSocketInstance()`→
  bind(0.0.0.0:53317)→`addMembership(224.0.0.167)`→`setMulticastTTL(255)`
  （对齐 A 线 TTL 255 形态；B 线锚点 js-apis-socket.md MulticastSocket
  章节，API 11+）；`setLoopbackMode` 配置+**应用层自滤 fingerprint**
  （对齐 AirSend mod.rs:20-22，防自我发现）
- 自适应 announce：有 peer 30s / 无 peer 5s（对齐 AirSend lib.rs:438-471
  策略）；announce=组播+HTTP register 双发；对端 announce=true 才回应
- 单播 register fallback：对已知地址 POST /register（端口候选轮询+1s
  超时+Connection:close，对齐 AirSend http.rs:26-66）
- **候选端口数组互探 `[advertised,53318,53319]`**（对齐 AirSend
  discovery/http.rs:13-23 与 AirLane 互探约定）：advertised=device.port
  权威，候选数组仅在 advertised 不可达/失配时兜底；判别=TLS 握手+
  `/api/localsend/v2/info` 端点响应形态（防误撞明文 Web 分享端口——
  AirLane macOS Web 分享固定 53319 与 AirSend Android 传输 53319 同值
  不同语义，互探必须按响应形态判别后采信）
- /24 切片探测（fallback 链降级项）：**范围候选**——依赖本地网卡地址
  枚举（@ohos.net.connection 形态本轮 B 线未查，§4.3）→标「待文档验证+
  待 PoC 定形态」；v0 不承诺，裁决入留裁决清单
- **鸿蒙自身传输端口候选设计（留裁决）**：选项一=默认 53317（协议规范
  值+总纲 IL1ZZ5「HTTPS 53317」；AirLane 双端传输口经 12-14 端口对齐批
  IL2JXX 统一为 53318——macOS `NetworkPorts.swift:5` 与 Windows
  `LocalSendOptions.cs:13` 同值，鸿蒙不随迁保持规范值，端口差由
  advertised 权威+候选数组兜底覆盖）+可配置，advertised 权威，
  不需加入他端候选数组（就是规范值）；选项二=独立分叉端口（如 53320，
  需双端候选数组同步维护，动机仅「同机与官方 LocalSend 客户端共存」）。
  小M 倾向选项一（同机共存属边角场景，配置项可解；分叉成本是全网协议
  面的）——BOSS 拍板
- **无组播锁的环境风险备案**：鸿蒙无 Android MulticastLock 等价物
  （B 线 js-apis-wifi.md 全文查证缺失，文档级确认）；个别路由器/WiFi
  省电策略过滤组播包时应用层无锁可申请——缓解=单播 register fallback+
  自适应 announce 加频；低概率环境风险，产品侧如实备案（AirSend 用 root
  daemon 绕过 app 层过滤，鸿蒙无此通道，不适用）

#### 7.2 HTTP/1.1 服务器自研子集

- 承载：TLSSocketServer bind(0.0.0.0:<port>)+listen（TLSConnectOptions
  secureOptions{cert,key,ca,`isBidirectionalAuthentication:true`,
  protocols TLSv1.2 默认}）（B 线 §1 第 2 项）
- 路由 v2（最终态全集含 Web 分享另立，§8.5）：`/api/localsend/v2/` 下
  POST register、GET info、POST prepare-upload、POST upload、POST cancel
  五端点（对齐 AirSend 五端点集+AirLane 接收侧必备；prepare-download/
  download 为 Download API，**留后续批与 Web 分享协同设计**——最终态全集
  内的 Download 流归 Web 分享项管辖）
- HTTP/1.1 子集范围：请求行+headers 解析、Content-Length 定长 body 读取、
  **Connection:close 默认（无 keepalive 复用）**——对齐 A 线连接卫生先例
  （发现/传输请求强制 Connection:close 防换网后 keep-alive 串流，
  http.rs:36-41 注释；无空闲连接池；超时口径对齐 3s/20s 形态
  lib.rs:382-387）；chunked 传输编码不实现（要求对端 Content-Length，
  官方客户端 upload 带长度）；状态码 204/400/401/403/409/422/429/500
- body 上限：对齐 AirSend 1GiB（http.rs:153-154）或更保守——**留评审定值**
- DTO：ArkTS interface（或 Rust struct，按架构候选）平行实现
  protocol.md §设备信息对象+§prepare-upload 结构（零共享代码模式下的
  第三份平行 DTO，对齐 §2 约定：字段集以 ai-spec/protocol.md 为准，
  非标扩展不引入）
- 会话状态机：Pending/Active/Completed/Failed/Cancelled 五态+token 闸+
  cancel 语义（对齐 AirSend session.rs:18-25 形态+AirLane 双端行为）
- 流式收发：接收侧 upload body 流式写盘不整包缓存+失败清残（对齐 AirSend
  upload.rs:476-499 语义；ArkTS 形态=TLSSocketServer on('message') 分片→
  fs 流式写，**分片粒度与吞吐待 PoC**）；发送侧=@ohos.net.http
  requestInStream 接收向（50MB 上限+maxLimit；**发送向大文件请求体形态
  http 模块文档未载明→待 PoC**，备选=TLSSocket 客户端直写 HTTP/1.1）；
  multipart 不用于协议（§6.1）

#### 7.3 证书与指纹（生成/解析/持久化）

- 生成：**NDK OpenSSL 自签，每设备唯一**（B 线变通推荐；ArkTS 无签发
  API，master+5.0R 双分支确认）。参数对齐 AirSend 先例（main.rs:97-242
  形态）+AirLane 严格口径修正：RSA-2048（或 EC P-256，留裁决）、
  CN=设备别名、**EKU 含 serverAuth+clientAuth**（双向必需；AirSend Android
  仅 serverAuth 是其弱口径的一部分，不继承；macOS fork 形态即双 EKU，
  HTTPTransferServer.swift:1638）、SAN 含本机地址（可选）、SHA-256 签名、
  有效期对齐先例 3650 天
- 解析：certFramework `createX509Cert(EncodingBlob)`→getSubjectName/
  getEncoded DER（B 线 §1 第 3 项）；指纹=cryptoFramework
  `createMd('SHA256')`+update+doFinal→十六进制串（§6.3）
- 持久化：私钥+证书入 `@ohos.security.asset`（AuthType/Accessibility 设备
  锁绑定）；TLSSecureOptions/http clientCert 需明文 key 文件→**asset 取出
  明文落沙箱临时文件+用后及时清理**（B 线 §1 第 10 项工程权衡，如实）；
  身份恒定防指纹漂移（§6.3）
- 证书生命周期：首启动生成；加载失败→重建（对齐 AirSend main.rs:97-242
  语义）但**重建即指纹漂移**，须提示对端重录信任（产品口径如实）

#### 7.4 后台保活与常驻策略（含剪贴板监听）

- 传输期：DATA_TRANSFER 长时任务（module.json5
  `backgroundModes:["dataTransfer"]`+`reqPermissions:
  ohos.permission.KEEP_BACKGROUND_RUNNING`+startBackgroundRunning(context,
  bgMode, wantAgent)）+**实况窗进度更新**（硬约束：首次进度更新超 10 分钟
  未更新即取消+进度通知必须实况窗——B 线 §1 第 7 项原文）；自建 socket
  不托管 @ohos.request，挂起规则不触发
- 空闲期：**不承诺空闲后台常收**（产品口径如实；三难点之首，§4.2）；
  补偿=通知点击/wantAgent 唤起（最近传输/接收请求通知）+前台使用期全程
  监听；WIFI_INTERACTION 三方不可用，不采
- 常驻形态等价物：鸿蒙无菜单栏/托盘——**常驻通知（通知栏入口）+分享
  面板入口（ShareExtensionAbility）**双入口（详见 §8.11）
- 剪贴板监听：`systemPasteboard.on('update')`（API 7+）**事件驱动，优于
  AirLane 双端 3 秒轮询先例**（B 线 §1 第 6 项；AirSend Android
  OnPrimaryClipChangedListener 同为事件先例 AirSendService.kt:287-312）；
  读取授权弹窗备案（华为隐私管控，知识补充待验证）：接收侧「粘贴导入」
  做成用户可见交互（点按→授权弹窗→读取→发送），**不做静默后台读取**
  （后台态读取另有限制，待华为文档验证）；防回环=写入前后标志/序列号
  抑制（对齐 AirSend isWritingFromSync 500ms ClipboardHook.kt:22-24 +
  AirLane macOS 序列号抑制 M3A 语义）
- 代理/VPN 连接卫生：对齐 AirSend 先例（启动清除代理 env NO_PROXY=*
  main.rs:247-254 防代理劫持局域网）；鸿蒙网络栈默认代理行为**待 PoC 收口
  验证**（@ohos.net.http 的代理默认行为形态待实证）

#### 7.5 文件落盘链路

- 主链路：DocumentViewPicker `select(FOLDER)`（11+，单次最多 1 目录 API
  20 前）→`@ohos.fileshare.persistPermission`（11+）持久化授权（**重启后
  需激活**——激活接口同文件；卸载即清除）→`@ohos.file.fs` open/write
  URI 写入（B 线 §1 第 5 项）
- **目录静默写入 PoC 项**：「选目录→持久化→后续静默写入新文件」的目录级
  授权精确链路（select(FOLDER) 临时权限只读；目录写入授权可能需 save/
  持久化激活组合）——**待 PoC 定形态**
- 兜底降级（PoC 失败时定档）：接收至应用沙箱→每批经 picker save 导出
  （newFileNames 预置文件名）——确认式体验降级，功能不缺失
- 冲突重命名：应用层实现「stem (N).ext」循环探测（对齐 AirSend
  upload.rs:436-461 先例+AirLane 双端同语义；鸿蒙侧无系统级冲突 API，
  B 线确认应用层自理）；Windows 侧具体实现锚点未逐行核对（如实）
- 媒体目录分流（对齐 AirSend image/video→Pictures 分流先例
  upload.rs:416-422）：鸿蒙图库走 SaveButton 安全控件「用户无感保存」/
  photoAccessHelper——**待 PoC 定形态**（refs 有
  js-apis-photoAccessHelper.md 缓存，链路未在本设计逐项核实）
- 首批 PoC 三件最小验证（§10 阶段 1）：①目录静默写入链路；②组播加组
  （bind+addMembership+TTL 实机收发）；③TLSSocketServer 双向握手（自签
  客户端+服务端证书、isBidirectionalAuthentication、getRemoteCertificate
  指纹提取）；**增设④NDK Rust 工程链路可行性**（架构候选 B 依赖，
  §5.3）

### 8. 最终态功能全集（13 项：mac/win 现状锚点+鸿蒙方案+验收口径）

> 现状锚点为本仓实读（基线 fc57fcf）；「待 PoC 定形态」标注=实现细节
> 分阶段，不是功能缺省（协调席补充令第 6 条）。

#### 8.1 ① 发现与设备管理

- mac/win 现状：UDP 组播发现（mac `UDPDiscoveryService.swift`；win
  LocalSendDotNet.Core/Discovery/`DeviceStore.cs`）；信任设备（win
  `ReceiveAccessPolicy.cs:21-26` senderTrusted 判定；mac 信任指纹模型）；
  收藏 favorite（win `FavoriteDeviceDialog.cs:56`（含 port 占位 53317）；
  mac `DeviceMenuItemView.swift`/`StatusMenuController.swift` 含 favorite
  语义）；别名（win `SettingsModels.cs:52,98,133-134` Alias/ResolvedAlias；
  mac alias 设置）；设备卡呈现（mac `DeviceMenuItemView.swift`/
  `BroadcastMenuItemView.swift` 设备卡菜单形态；win 接收页/发送页设备列表）
- 鸿蒙方案：发现层按 §7.1；设备管理=relationalStore 信任设备表
  （fingerprint/alias/address/port/favorite/lastSeen）+ArkUI 设备列表页
  （卡片含别名/型号/在线态/收藏星标）；手动添加设备（manual peer 形态，
  对齐 AirSend manual_peers config.rs:34-59 语义）
- 验收口径：真机与 AirLane mac/Windows/官方 LocalSend 三方在组播正常
  环境互相发现≤5s（announce 周期内）；收藏与别名重启保留；无组播环境
  单播 register 可手动加设备并完成传输

#### 8.2 ② 接收：访问控制四档+确认双通道+落盘

- mac/win 现状：四档 Off/TrustedOnly/Ask/FullAccess（win
  `ReceiveAccessPolicy.cs:6-28`：Off→Reject、TrustedOnly/Ask→信任即
  Allow、非信任 Ask→确认、FullAccess→Allow）；**Windows 现状=门卫+
  AutoSave 双维度并存**（`SettingsModels.cs:7/14/53` AutoSaveMode 枚举+
  「并存的两维度」注释+字段；管线真实消费 access==Allow 且
  settings.AutoSave 分支 `IncomingTransferCoordinator.cs:32-36`；UI
  三档控件 `ReceivePage.cs:26-28/175-187`；CLI `CliSettings.cs:13/49`）
  ——「单维度门卫：Allow 即存盘，无 AutoSave 第二维度」是 0.3b Windows
  定稿的目标态而非代码现状（协调席补充令定档），Gitee IL1SBJ（0.3b
  Windows 域 AutoSave 清理，在途）落地后清理为单维度；接收确认双通道=
  通知+面板（win `IncomingTransferOverlay.cs` 接收面板；mac
  NotificationService+菜单栏面板）；落盘+冲突重命名（AirSend 先例
  upload.rs:436-461；Windows 实现锚点未逐行核对，如实）
- 鸿蒙方案：四档枚举+Ask 档走「通知动作按钮（接受/拒绝）+应用内接收
  面板」双通道（notificationManager NotificationActionButton+WantAgent，
  B 线 §1 第 8 项）；Allow 即落盘（单维度门卫，无第二维度——与 IL1SBJ
  清理后的 Windows 口径一致，**依赖 IL1SBJ 落地：若 0.3b 清理变卦须
  同步改本口径**，留裁决 §11-7）；落盘链路 §7.5；PIN 前置（§6.4：
  证书指纹校验先于 PIN 先于访问策略，401/403 语义）
- 验收口径：四档各自语义实测（Off 拒收、TrustedOnly 仅白名单、Ask 双
  通道确认、FullAccess 直存）；PIN 开启时无 PIN/错 PIN→401；指纹不
  匹配→403 先于 PIN；落盘后文件名冲突自动「stem (N).ext」

#### 8.3 ③ 发送：多选群发+队列+取消分档+三态汇总+PIN 会话级

- mac/win 现状：多选群发勾选集合会话态（M3A 设计 `:367`：多选 N 台→
  N 条会话入队→前 K 台并行、其余 queued）；**传输队列 K=3**（mac
  `OutboundTransferQueue.swift:5` `outboundSessionLimit=3`）；取消分档
  （M3A 设计 `:351-352`：queued=本地 finishCancelled 无远端 cancel、
  inFlight=转发 POST /cancel?sessionId=）；三态汇总（win
  `UseSendTransfer.cs:16-39` SendBroadcastSummary 先例+macOS M3A 新增
  部分成功态 `:280-284`）；PIN 会话级（§6.4：单台 401 弹窗重试、群发
  failFast 不逐台弹）
- 鸿蒙方案：发送页多选设备（勾选集合）+发送队列（并发上限 K=3 同值，
  queued/inFlight 状态机+分档取消：queued 本地撤销、inFlight 转发
  /cancel）；批次终态三态汇总（全部成功/部分成功/全部失败）通知+页面
  呈现；失败隔离（单台失败/被拒/PIN 不阻断其余台）
- 验收口径：3 台以上群发实测队列排队与并行边界（K=3）；queued 项取消
  不产生远端 cancel 报文（抓包/日志验证）、inFlight 项取消对端收到
  /cancel 并回终态；三态汇总与逐台明细一致；群发遇 401 不弹窗该台
  记失败、单台发送 401 弹 PIN 重试

#### 8.4 ④ 剪贴板同步：双向文本+图片+双开关+64MB+抑制/去重

- mac/win 现状：**双端不对称，如实声明**——mac 侧 M3A 已实：双向文本+
  图片（M3A 设计图片剪贴板批 `:195-215`：负载形态/判定四形态/64MB 同值/
  双端同口径表 `:398-401`）、双开关文本/图片分挂（文本=
  isAutoClipboardSyncEnabled+图片=isAutoScreenshotSyncEnabled，
  `main.swift:166/179`）、clipboard.png 负载特征物在位
  （`ClipboardPayloadRules.swift:81`/`ClipboardSender.swift:31`）、抑制/
  去重门（mac 序列号抑制写回引发的再监听，M3A 流程图语义）；win 现状=
  仅文本手动路径：`ClipboardTextService.cs`（UI 手动复制+写入重试）+
  文本接收旁路（`IncomingTransferCoordinator.cs:87-91`）；win 侧全仓无
  ClipboardSyncEnabled/ClipboardWatcher/clipboard.png/
  isClipboardImagePayload/ClipboardSyncTarget 任何特征物（M3A 设计稿
  `:249-265` 所称「既有 ClipboardSyncEnabled」与 win 代码事实不符，
  该失实被本文继承，勘正——「双向文本+图片+双开关」win 侧为 M3A 设计稿
  口径、代码未实施）；64MB=67108864 同值常量（M3A `:39`）；剪贴板目标
  设备（可信目标列表，对齐 AirSend trusted_automatic_target
  main.rs:693-714 语义）
- 鸿蒙方案：文本双向（接收判定 §6.5 文本侧集+写回 pasteboard
  createData(MIMETYPE_TEXT_PLAIN)+writeData；发送=「粘贴导入」用户可见
  交互读取（授权弹窗 §7.4）→clipboard.txt 发送）；图片双向（判定四形态
  +MIME+64MB；写回 MIMETYPE_PIXELMAP+image.createPixelMap——B 线文档示例
  原文形态；发送=相册选图/粘贴导入→clipboard.png）；双开关文本/图片
  分挂+目标设备（仅可信目标，对齐 M2B 截图同语义）；抑制/去重门（事件
  驱动 on('update')+写入标志抑制+去重窗）
- 验收口径：与 AirLane mac/Windows 双端剪贴板文本/图片互发互通（四形
  态判定集+MIME+大小写不敏感实测；**win 侧参验基线以联调批形态为准
  ——留裁决 §11-8，保守基线=mac 全量+win 文本**）；64MB 边界（超限
  预检不发+通知）；写回不触发再监听（抑制门实测）；双开关各自独立生效

#### 8.5 ⑤ Web 分享：独立明文 53319 HTTP 服务+分享页

- mac/win 现状：独立明文 HTTP 服务固定 **53319**（M2B 设计 `:52-63`：
  端口裁定独立新端口固定 53319 NetworkPorts 常量，与 HTTPS 主传输 53318
  共存，服务独立超时策略；浏览器访问 `http://<ip>:53319`+分享页上传）；
  mac `Service/WebShare/` 文件族 `{WebShareService,WebShareServer,
  WebShareHtml,WebShareDomain,WebShareQrCode,WebShareUserAgent}.swift`
  （原稿「WebSharePage.swift」全仓不存在，页面文案结构体
  WebSharePageStrings 实居 `WebShareDomain.swift`——功能锚无缺仅名称
  失配，勘正）；win `WebSharePage.cs`（+WebShareStrings.cs）
- 鸿蒙方案：同口径独立明文 53319 HTTP 服务（**浏览器下载必须走未加密
  HTTP——浏览器拒绝自签证书，ai-spec/protocol.md:93-95 关键约束**）；
  服务器承载=候选 A 时 HTTP 子集同栈复用（明文 TLSSocketServer 换普通
  TCPSocket 监听形态——**普通 socket 服务器监听形态待 PoC**（B 线聚焦
  TLS 栈，明文 TCP 服务器属 @ohos.net.socket UDPSocket/TCPSocket 常规能
  力，未逐一核实文档章节，标待文档验证）；候选 B 时 Rust 栈复用）；
  分享页（HTML 渲染+上传表单+下载列表）；PIN 支持（web 场景 ?pin=）
- 验收口径：同网段浏览器（含他机手机浏览器）访问
  `http://<鸿蒙机 IP>:53319` 完成上传（进接收链路四档门卫）与下载；
  与 AirLane 双端 Web 分享行为同口径（端口/页面形态/PIN）

#### 8.6 ⑥ QR 码（连接信息呈现）

- mac/win 现状：Web 分享页 QR（mac `WebShareQrCode.swift`；win
  `QrCodeCanvas.cs`）——呈现完整连接地址（含端口）供对端扫码
- 鸿蒙方案：ArkUI Canvas 自绘 QR（或系统能力——**QR 生成系统 API 形态
  待文档验证**（B 线未单列扫码/生成项；scan Kit 生成侧未查，标待查证，
  兜底=内嵌轻量 QR 绘制纯 TS 实现，MIT/自研均可）；呈现
  `http://<ip>:53319`（Web 分享）与设备连接信息；扫码侧（相机扫描他端
  QR）=**范围候选待查证**（scan Kit 权限/能力未在 B 线范围，如实标注）
- 验收口径：QR 可被他端手机相机/微信扫出正确 URL；Web 分享页与设备详情
  页两处呈现；扫码侧若纳入则实测扫 AirLane 双端 QR 直连

#### 8.7 ⑦ 传输历史页

- mac/win 现状：mac `TransferHistoryStore.swift`（rusqlite/本地存储形态
  继承 AirSend history.db 语义）+历史菜单；win `HistoryPage.cs`+
  `HistoryFilter.cs`+`HistorySearchBox.cs`+`HistoryFileTypePicker.cs`+
  `HistoryTypeReveal.cs`（记录/筛选/搜索/类型分组/揭示）
- 鸿蒙方案：relationalStore 传输历史表（方向/对端指纹+别名/文件名/大小/
  时间/终态/失败明细）；历史页（列表+按类型筛选+搜索+失败明细展开+完成
  项「打开/揭示」动作）
- 验收口径：收发记录完整落库（含失败明细）；筛选/搜索/排序可用；完成
  项可跳文件管理/相册定位（联动 §8.9 揭示）

#### 8.8 ⑧ 设置页

- mac/win 现状：mac `AirLaneSettingsView.swift`+
  `AirLaneSettingsWindowController.swift`；win `SettingsModels.cs`+
  `Pages/Settings/ReceiveSettingsSection.cs`（接收四档/语言/剪贴板目标/
  各开关组/关于与版本）
- 鸿蒙方案：ArkUI 设置页分组：访问控制四档、PIN（开/关+修改，存
  asset）、语言（zh_CN/en_US，§8.12）、剪贴板双开关+目标设备（可信列
  表勾选）、Web 分享开关、通知开关组、别名/设备名、下载目录（picker
  FOLDER+persistPermission 状态+重新授权入口）、关于（版本/协议版本/
  开源声明——**License 声明页必须含 Apache-2.0/MIT 归属，§3 红线**）
- 验收口径：每设置项持久化（preferences）且重启生效；PIN 修改后旧 PIN
  401；下载目录授权状态可视化+失效重授权入口

#### 8.9 ⑨ 通知三场景+完成点开揭示等价

- mac/win 现状：通知三场景（接收请求/完成/失败）双端同口径（mac
  `NotificationService.swift`；win `AppNotificationService`（`App.cs:13,46,57`
  初始化/后台动作/关停锚点））；完成点开=Finder 揭示（mac M3B 项 7a 升级
  正式实施；win `HistoryTypeReveal.cs` 资源管理器揭示）
- 鸿蒙方案：notificationManager 三场景+`requestEnableNotification`（10+）
  授权引导+拒绝后 `openNotificationSettingsWithResult` 二次申请（B 线
  §1 第 8 项）；完成通知点开（WantAgent 拉起 UIAbility）→**揭示等价物=
  fs.open 打开文件 / 文件管理器定位 / 相册定位**（具体跳转形态
  **待 PoC 定形态**——openFile/相册 URI 定位链路未实证）；实况窗进度
  见 §7.4/§8.10
- 验收口径：三场景通知在授权后逐场景实测；完成通知点开落至文件（或
  定位）；拒绝授权→设置引导闭环

#### 8.10 ⑩ 分享集成+实况窗进度

- mac/win 现状：win 分享目标（`ShareTargetActivationBroker.cs` 系统分享
  接收）；mac 拖拽/服务面板（DropZoneWindow.swift 等）；进度呈现=传输
  面板/菜单传输卡（mac `TransferProgressMenuView.swift`）
- 鸿蒙方案：**ShareExtensionAbility（API 10+，Stage）接收系统分享面板
  文本/文件**（B 线 §1 第 9 项；华为 Share Kit 富类型细节=知识补充待
  验证，OpenHarmony 基座核心已确认）；发起侧=系统分享（分享到其他应用
  走隐式 Want/系统分享面板）；**实况窗进度（传输中）**=DATA_TRANSFER
  长时任务的进度更新载体（§7.4 硬约束——进度通知类型必须实况窗）；
  接收确认通知动作按钮（§8.2）
- 验收口径：系统相册/文件管理器分享文本与文件→鸿蒙端出现在分享面板→
  接收后进发送选择流；传输期间实况窗进度持续更新（>10 分钟长传不被
  取消——实测一个大文件/慢速链路场景）

#### 8.11 ⑪ 常驻形态：托盘等价物

- mac/win 现状：mac 菜单栏 NSStatusItem 常驻（README 技术栈表）；win
  系统托盘 H.NotifyIcon（README）+`TrayMenuHost.cs`/`TrayFlyoutHost.cs`
  /`TrayFlyoutPanel.cs`（托盘菜单+飞出面板）
- 鸿蒙方案：**鸿蒙无菜单栏/托盘，等价物=常驻通知（通知栏入口）**：
  「AirLane 运行中」常驻通知（可展示在线态/最近传输摘要）+点击 WantAgent
  拉起主 UIAbility；辅以分享面板入口（§8.10）与实况窗（传输期）三入口
  组合；**后台常驻范围受 §7.4 约束（不承诺空闲后台常收）**——常驻通知
  的常驻能力形态（通知常驻与后台执行是两回事）**待 PoC 定形态**
- 验收口径：常驻通知存在且点击可达主界面；退后台后通知唤起链路可用；
  产品文案不含「后台常收」承诺（口径合规检查）

#### 8.12 ⑫ i18n：resources zh_CN/en_US 全量键表

- mac/win 现状：mac 双语字典（`AirLaneLocalization.swift` zh-Hans/en，
  preferenceKey airlane.ui.language.v1）；win 六语（Strings/{en-US,zh-CN,
  fr-FR,es-ES,ja-JP,ko-KR}/App.resw 约 570 键粗计）——**双端语言覆盖
  不对称，如实声明**（鸿蒙版不承诺 Windows 六语超集）
- 鸿蒙方案：`resources/{base,zh_CN,en_US}/element/string.json` 三目录
  （base=英文兜底）+`$r('app.string.xxx')` 引用+应用内语言切换（应用
  偏好语言优先，B 线 §1 第 11 项）；**全量键清单实施时以 mac
  AirLaneLocalization.swift 双语键表为主源平移**（同为双语口径）+按鸿蒙
  特有 UI 项（实况窗/分享面板/权限引导）增补。鸿蒙键名表（域前缀命名，
  骨架如下，实施时全量展开）：

| 域（键名前缀） | 覆盖 | 代表键（app.string.*） |
|---|---|---|
| app.* | 全局/关于 | app_name、app_settings、app_about、app_version、app_protocol_version、app_license_notice |
| menu.* | 常驻通知/主入口 | menu_running_title、menu_running_body、menu_open、menu_recent_transfers |
| device.* | 设备管理 | device_list_title、device_favorite、device_alias、device_trust、device_add_manual、device_offline、device_model |
| send.* | 发送 | send_page_title、send_select_all、send_queue_queued、send_cancel_queued、send_cancel_inflight、send_pin_prompt、send_pin_wrong、send_summary_all_ok、send_summary_partial、send_summary_all_failed |
| receive.* | 接收 | receive_access_off、receive_access_trusted_only、receive_access_ask、receive_access_full、receive_confirm_title、receive_confirm_accept、receive_confirm_reject、receive_conflict_renamed |
| transfer.* | 传输/实况窗 | transfer_progress_title、transfer_liveview_speed、transfer_complete、transfer_failed、transfer_cancelled、transfer_history_title、transfer_history_search、transfer_history_filter_all |
| clipboard.* | 剪贴板 | clipboard_sync_text、clipboard_sync_image、clipboard_target_devices、clipboard_paste_import、clipboard_too_large、clipboard_image_written |
| webshare.* | Web 分享 | webshare_toggle、webshare_url_hint、webshare_qr_hint、webshare_pin_required |
| notify.* | 通知 | notify_request_title、notify_complete_title、notify_failed_title、notify_open_file、notify_locate_gallery |
| share.* | 分享面板 | share_extension_label、share_received_text、share_received_files |
| settings.* | 设置 | settings_language、settings_language_zh、settings_language_en、settings_download_dir、settings_reauthorize、settings_notifications、settings_alias |
| perms.* | 权限引导 | perms_notification_denied、perms_notification_open_settings、perms_clipboard_read_hint、perms_folder_reauthorize |

- 验收口径：全 UI 无硬编码文案（键引用扫描）；语言切换即时生效+重启
  保留；zh_CN/en_US 两套全量无缺键（键数一致校验脚本形态留实施）

#### 8.13 ⑬ 截图监视

> **BOSS 2026-12-11 裁决：纳入最终态（13 项全集）**——华为侧截屏监听/
> 剪贴板后台读取条文风险后置到 PoC/联调批暴露，若条文禁止再降范围
> （届时报 BOSS 重裁）

- mac/win 现状：mac `ScreenshotWatcher.swift`（AirSend fork 继承，
  inotify 形态）；win M2B 批截图监视（M2B 设计 `:26-39`：Windows 补齐，
  探测选型=目录监听/剪贴板截图格式探测报备；发送目标约束=单设备且必须
  trusted，broadcast 排除——M2B:37）
- 鸿蒙方案：对齐双端语义（单设备+trusted+独立开关）；监听形态待查证
  （相册/截图目录监听能力、photoAccessHelper 变更通知、后台监听约束
  B 线未取证——photoAccessHelper ChangeRequest/相册 URI 订阅形态待
  文档验证+后台态约束待 PoC）；华为侧截屏监听/剪贴板后台读取条文风险
  后置 PoC/联调批暴露（裁决行，§11-6 条文验证项联动）
- 验收口径：截图产生→同步链路实测（真机截图自动发送至预设唯一可信
  目标）；64MB 同口径（超限预检不自动发+通知，对齐 §8.4 边界语义）；
  仅可信目标（单设备+trusted，broadcast 排除——M2B:37 同语义）

### 9. 开发环境与施工席位

- 档位：纯 ArkTS Stage 模型，**最低 API 12**（HarmonyOS 5.0/NEXT 基线；
  B 线 §1 第 13 项结论：所需关键 API 在 12 全部可用；4.x 双框架设备不在
  目标范围）
- 工具链：DevEco Studio（SDK 内嵌，B 线 tools/command-line-tools-overview.md
  佐证）+独立 Command Line Tools；hapsigner 本地全链路（密钥对/CSR/证书/
  Profile/应用签名；DevEco 自动化签名一键完成——文档原文佐证）；调试
  签名自动方案需登录华为账号一次性获取调试证书/Profile（知识补充待验证）
- 真机：**DevEco+hdc 无线真机调试，局域网 TCP 直连（tmode port+tconn
  IP:port+hdc install），不依赖华为云**（B 线 §1 第 12 项：dfx/hdc.md
  原文「hdc 支持 USB 和无线两种连接调试方式」）；发布证书走 AGC（知识
  补充待验证）
- **施工席位（BOSS 2026-12-11 明令）：施工在 BOSS 另找的鸿蒙开发机执行
  席——本仓小M 侧不装任何鸿蒙环境**（不装 DevEco/SDK/NDK，不跑 hdc）；
  本仓产出=设计与任务书；鸿蒙施工席另设，按「任务书自包含交付模式同
  Windows 席」协同（分批任务书现状锚点+范围+验收口径自包含；实机验证
  项归统一验证模式，不要求施工席自证产品语义）
- 本设计稿内全部「待 PoC」项即首批任务书的验证需求来源（§10 阶段 1）

### 10. 通往最终态的分阶段路径（5 阶段，每阶段交付最终态子集，不降范围）

> 模式：任务书自包含交付（同 Windows 席先例）；实机验证项归统一验证
> 模式。各阶段以「最终态的哪个子集可用」定义完成度。

- **阶段 1 PoC 批（架构裁决输入）**：三件最小验证（①目录静默写入链路
  ②组播加组实机收发 ③TLSSocketServer 双向握手+指纹提取）+增设④NDK
  Rust 工程链路（候选 B 依赖）+增补⑤DATA_TRANSFER 长时任务申请+实况窗
  进度发布链路最小验证（评审建议采纳——原四件命中难点三①/发现层②/
  难点二③/架构 B 依赖④，难点一「后台保活」三难点之首（§4.2）无覆盖；
  文档实证≠实机行为，成本低收益高；不改变架构 A/B 裁决依赖——保活
  两候选同走 ArkTS 层，§5 架构分工表）+增补（发送向大文件请求体形态/
  明文 TCP 服务器形态/常驻通知形态——§7.2/§8.5/§8.11 待 PoC 项）。
  产出=PoC 报告→架构候选裁决（§11-1）+兜底路径定档（目录链路失败→
  沙箱+导出定档）
- **阶段 2 协议引擎批（无 UI）**：发现层（组播+自适应 announce+单播
  fallback+候选端口互探）+TLS 身份（NDK OpenSSL 自签+指纹+asset 持久化）
  +HTTP 服务器子集（五端点+会话状态机+双向认证+PIN 401/403+422）+发送
  客户端（出站客户端证书+caPath 信任+requestInStream/流式形态）+策略注入
  接口（IncomingTransferHandler 等价）。验收=最小自测（本机双进程或
  真机+脚本对端）打通 register→prepare-upload→upload→cancel 全链路与
  AirLane mac/Windows 互传单文件
- **阶段 3 核心收发批（最小可用产品）**：UI 骨架（设备列表+发送页+
  接收面板+常驻通知入口）+设备管理子项（§8.1 收藏/别名/手动添加设备
  ——「不降范围」对账口径下明列归属阶段 3，防验收漏锚）+接收四档+
  落盘（PoC 定形态）+多选群发+队列 K=3+取消分档+三态汇总+通知三场景。
  验收=真机与 AirLane 双端+官方 LocalSend 手机端双向互传（README 兼容
  验证方式口径）
- **阶段 4 功能补齐批（最终态全集收口）**：④剪贴板同步（双向文本+
  图片+双开关+抑制门）⑤Web 分享 53319+分享页 ⑥QR ⑦历史页 ⑧设置页
  ⑨揭示等价 ⑩ShareExtensionAbility+实况窗 ⑪常驻通知完整形态 ⑫i18n
  全量键+⑬截图监视（BOSS 裁决纳入后归批，§8.13）。验收=§8 各项
  验收口径逐项过
- **阶段 5 联调批（终验）**：三方互通矩阵（鸿蒙↔AirLane mac↔AirLane
  Windows↔官方 LocalSend 含手机端，发/收/群发/PIN/剪贴板/Web 分享全
  场景）；弱网/大文件/冲突/断连重试；版本字段口径实测定档（§6.7）；
  License 声明页与 NOTICE 增补终检（§3）。验收=统一验证模式实机报告

### 11. 留裁决清单

1. **架构候选 A（ArkTS 全自研）vs B（Rust NDK 引擎）**——PoC 批（含
   增设④NDK Rust 链路）结果出齐后 BOSS 拍板；B1（复用 Apache-2.0
   vendored crate+双向改造）vs B2（参考 MIT 自研部分重写）为子裁决
   （§5.3 推荐：PoC 先行、候选 B 链路通过则倾向 B）
2. **鸿蒙自身传输端口**：默认 53317（规范值+可配置，小M 倾向）vs 独立
   分叉端口（同机共存动机）——§7.1
3. **PoC 结果依赖项**：目录静默写入（失败→沙箱+导出兜底定档）；NDK
   Rust 链路（失败→候选 A 定档）；发送向大文件请求体形态（备选 TLSSocket
   直写）；明文 TCP 服务器形态（Web 分享用）；常驻通知常驻能力形态
4. **版本字段口径**（§6.7）：协议版本 "2.2"（倾向，对齐 Windows+规范
   语义）vs app 版本号（mac fork 现状）——联调批实测定
5. ~~**截图监视范围候选**（§8.13）：做/不做~~ **已决（2026-12-11
   BOSS）：纳入最终态 13 项全集**（§8.13 转正）；华为侧截屏监听/
   剪贴板后台读取条文风险后置 PoC/联调批，禁止则降范围重裁
6. **其他升级项**：/24 切片探测是否纳入（依赖 @ohos.net.connection
   本地 IP 枚举形态，待文档验证）；媒体目录分流（SaveButton/
   photoAccessHelper）PoC 排期；body 上限取值（1GiB 对齐 vs 更保守）；
   证书算法（RSA-2048 vs EC P-256）；QR 扫码侧（scan Kit）是否纳入；
   caPath 临时文件卫生细节；剪贴板后台读取的华为侧条文验证；华为站
   知识补充项人工验证批次（自动签名/Share Kit/AGC 发布）
7. **鸿蒙接收门卫单维度口径×Windows IL1SBJ 落地状态联动确认**（§8.2）：
   鸿蒙按单维度设计=与 0.3b 清理后 Windows 口径一致，依赖 IL1SBJ
   （AutoSave 字段与 CLI 清理，在途）落地；0.3b 清理若变卦（AutoSave
   双维度保留）须同步改 §8.2 鸿蒙口径——联调批前复核
8. **win 侧 M3A 剪贴板批实施批次×鸿蒙联调批验收基线对齐**（§8.4）：
   验收「与双端互发互通」须明确 win 侧以哪一批形态参验（保守基线=
   mac 全量+win 文本）；鸿蒙联调批（阶段 5）排期前确认

### 12. 决策记录

| # | 议题 | 裁决 | 日期 | 依据 |
|---|---|---|---|---|
| 1 | 架构候选 A/B | 待评审 | — | — |
| 2 | 传输端口 | 待评审 | — | — |
| 3 | 版本字段口径 | 待评审 | — | — |
| 4 | 截图监视范围 | 纳入最终态（12→13 项，§8.13 转正）；华为条文风险后置 PoC/联调批，禁止则降范围重裁 | 2026-12-11 | BOSS 裁决（留裁决⑤ 消项） |
| 5 | （评审新增） | 待评审 | — | — |
| 6 | 独立评审 | 有条件通过；三 P1 现状锚点+四 P2 勘正落地 | 2026-12-11 | 笔 84871d4+3baf8fd |

---

（完；本文为纯文档产出，不含实现代码；A/B 线原始笔记与 refs 缓存为
事实源，如与本稿冲突以原始笔记+ai-spec/protocol.md 为准并回写。）
