# AirLane 鸿蒙传输底座 C++ 下沉根治方案（B 案）设计稿

日期：2026-12-29 ｜ 状态：v2 评审闭环修复版（初版确认后经评审，五 P1＋十四 P2 全采纳修复回写；评审-修复闭环达成，转 writing-plans 实施链）
归属：鸿蒙域（HarmonyOS 7 客户端传输底座）｜上位稿：`2026-12-20-harmonyos-core-logic.md`（六域划分与 E2 出站指纹单档承袭）
证据源：`ai-spec/protocol.md`（协议事实，冲突以规范为准）＋真机病灶实证链（仓内提交锚）＋五强开源对标（AloeSend/Jupiter 等外部调研，2026-12-28 会话定档）＋本仓 C++ 工程先例（libairlanecert.so 真机稳定）
现状基线：`bugfix/hmos-ui-immersive-glass-refresh@a414a6e`（鸿蒙开发基线整合态）＋在途整合线 `bugfix/hmos-upload-failfast@18321bf`、`bugfix/hmos-gallery-savebutton@9147bf3`——本文全部 file:line 锚取 a414a6e，标注「在途」的锚取对应线头提交

## 0. 背景与定档（BOSS 已拍板）

1. **病灶**：`@ohos.net` API 层（TLSSocket/socket 的事件回投）存在尾部丢包/停摆，实证形态为「读死写活」——收包 `message` 派发停、`conn.send` 写通道仍活。真机传输不可靠，用户不可用。
2. **五强开源对标结论**：AloeSend（Dart VM＋Rust 原生栈，零 `@ohos.net`，AppGallery 在架）与 Jupiter（Rust 整栈，零 netstack 补丁）两方开源实证＋本仓 libairlanecert.so（C++ OpenSSL，真机稳定）一方自证，三方共同指向同一结论：**原生栈绕开 netstack 层即根治，且全版本自持、不依赖系统升级修复**。
3. **BOSS 定档**：全面解决问题后才发鸿蒙 1.0（首个公开版本）；不等官方修复。路线已定 **B 案：C++ 传输底座下沉，保留 ArkTS 协议编排层**。
4. **在途整合**：鸿蒙三线整合（`bugfix/hmos-ui-immersive-glass-refresh@a414a6e` 为基线，`bugfix/hmos-upload-failfast`、`bugfix/hmos-gallery-savebutton` 两线并入）合流为开发基线，本设计稿的现状锚点与实施落点均以该合流态为准。

## 1. 病灶解剖与根治原理

### 1.1 病灶实证链（仓内提交锚）

| 证据 | 锚 | 内容 |
|---|---|---|
| 尾部楔定案 | `cda2a01` 提交记录 | 探针矩阵定案：尾部楔在 hdc fport/native 收包通路，与 ArkTS 回调形态无关——进度全摘/5% 步进两档均楔，主线程活而 `message` 事件停 |
| 读死写活确诊 | `18321bf`（在途）提交记录 | 停摆写回 5xx 探测：写通道成功＝尾损确诊（收包派发停、写仍活）；写抛异常＝连接全死 |
| 平台 EINVAL 承袭 | `HttpServerSubset.ets:617-633` | 对端先闭后 `send/close` 回 `TLS_ERR_SYS_EINVAL`——native 摘连接表后的查表失败语义，ArkTS 层只能静默容错 |
| 事件序倒置 | `TlsOutboundClient.ets:419-430` | close 先于 message 的事件序实证，需 300ms 宽限窗防已发响应误判假败 |

病灶定位在 netstack 的 native→ArkTS 事件回投通路：数据到达内核后经 netstack 内部派发进入 ArkTS 事件循环的链路停摆，而 socket 本身的读写系统调用面仍正常。ArkTS 层任何修补（进度摘除、步进闸、fail-fast 探测、事件序宽限）都只能更快地确诊与止损，无法恢复收包。

### 1.2 根治原理

把传输数据面整体迁出 `@ohos.net`：C++ 底座用 NDK 的 POSIX socket（`socket/bind/listen/accept/connect/read/write`）直连内核，TLS 会话用仓内 vendored OpenSSL 自持承载。收包不再经过 netstack 事件回投链路，停摆类病灶的整条通路消失：

- 同步阻塞 `read`（或 `poll` 定时唤醒）直接感知数据到达/EOF/RST，不依赖任何回调派发；
- 读侧与写侧同属一个 fd 的同一调用面，读写同生死，「读死写活」形态在结构上不可再现；
- 线程、缓冲、超时全部由本仓 C++ 代码掌控，全版本自持，不依赖系统升级。

这正是 AloeSend/Jupiter 已验证的路线，也是本仓 libairlanecert.so（OpenSSL FFI，真机稳定运行）的工程形态在传输域的推广。

## 2. 现状锚点（a414a6e 逐文件核实）

### 2.1 入站服务端（病灶主现场，下沉替换面）

`harmonyos/entry/src/main/ets/netstack/HttpServerSubset.ets`（952 行）：

- TLSSocketServer `listen 0.0.0.0:53317`、`isBidirectionalAuthentication=false`（`:273-287`）——netstack 服务端二档约束（TWO_WAY 按系统预置 CA 验链自签必拒、NONE 不索取，无中间档），身份钉扎归应用层 payload 自述指纹；
- `connect`/`error` 订阅须 listen 成功后注册（`:288-296`，listen 前注册不生效的 d.ts 契约）；逐连接 `message`/`close`/`error` 订阅（`:400-411`）；
- 逐字节收拢请求：头区 ASCII 解析一次定 method/path/Content-Length/Transfer-Encoding（`handleMessage :448-546`），双框收拢 CL 定长与 chunked 增量（`resolveBodyFraming` 消费 `:492`，chunked 优先 CL 忽略防 smuggling）；
- 五端点路由 info/register/prepare-upload/upload/cancel（`serveRequest :773-833`）；prepare-upload 安全门判序 400/403/401（`servePrepareUpload :835-882`）；register 应用层指纹闸 403 fail-closed（`:799-810`）；
- AWAIT 决策经 decisionResolver 注入＋`awaitDecisionOutcome` 60s 竞态单源（`:174-196`）；
- 会话/令牌表 `activeTokens`/`sessions`（`:248-250`）；upload token 闸＋元数据闸＋文件名门卫前置（`tryStartUploadStream :641-712`）；
- upload 流式收尾 `settleUpload :723-771`（settle_error 断路、终态一次性摘表）；失败通知单源 `uploadFailureNotice :204-220`（204/422/400/500）；断连终态 `abandonUpload :420-436`＋`connectionLostNeedsFailure :227-230`；
- 300s 空闲回收（`INBOUND_SESSION_IDLE_TIMEOUT_SECS :52`，锚=最后喂入时刻 `touchSessionActivity`；60s 扫描周期 `:54`、`reclaimIdleSessions :355-372`）；
- 响应对端先闭守卫（`respond :615-634`，EINVAL 静默承袭）；
- 15s 停摆 fail-fast：**在途线 `18321bf`**——`UPLOAD_STALL_FAIL_FAST_MS=15000`（InboundUploadStream.ets:41）＋停摆锚链内推进刷新＋`uploadStallFailFastDue` 四守卫（HttpServerSubset.ets:261，未收尾＋会话在表＋定长未收满＋停摆≥15s）＋1s 扫描（`:62`、`scanForStalledUploads :449`）＋`probeStalledUpload` 写回 500 探测（`:488`，写成功=upload_stalled／写失败=connection_lost，`stallProbeTerminalReason :280`）。

### 2.2 落盘与帧解码（下沉核心件）

- `core/transfer/InboundUploadStream.ets`（135 行）：串行链 feed（`:76-110`）、空块跳写保完成判定（`:84-99`）、超定长/超上限拒收、进度 99 钳＋≥5% 步进闸（`progressStepReached :37-39`）、abort 清残件（`:117-123`）；
- `core/transfer/Staging.ets`（224 行）：`.part` 流式写→fsync→sha256 比对（不符不删仅标记，`:148`）→冲突改名 `makeConflictFreeName`（`:59-73`，「stem (N).ext」）→rename 去 `.part`；abort/finish 异常清残件（`:174-179`、`:203-224`）；
- `netstack/DeviceStagingEnv.ets`（89 行）：fileIo＋cryptoFramework SHA-256 设备壳；公共目录 rename 拒绝窗回退 copy+unlink（`:41-63`）；
- `netstack/ChunkedFraming.ets`（210 行）：RFC 7230 §4.1 增量状态机（`feedChunked :100-182`）、chunk-size 解析守卫（`parseChunkSize :67-92`）、CL 共存优先序（`resolveBodyFraming :204-210`）。

### 2.3 出向客户端（下沉替换面）

`netstack/TlsOutboundClient.ets`（513 行，implements OutboundExecutor）：

- 每请求 bind 0.0.0.0:0→connect 8s 双保险（`:27`、`:441-453`）；message/close/error 订阅须 bind 后注册（`:406-439`）；
- 握手层 `skipRemoteValidation`＋握手后 `getRemoteCertificate` DER SHA-256 指纹自比（E2 单档：失配即断不发送，`:454-466`）；
- 端口候选 [advertised, 53317, 53318, 53319]（`candidateOutboundPorts :46-55`），指纹失配不兜底下一端口；
- prepare-upload 响应超时跨决策窗 `(60+10)s`（`PREPARE_UPLOAD_RESPONSE_TIMEOUT_MS :38`）；close/message 事件序宽限窗 300ms（`CLOSE_GRACE_MS :33`、`:419-430`）；
- upload 流式逐块读送 1MiB（`UPLOAD_CHUNK_BYTES :155`、`streamUploadBody :162-175`）；2xx 全区间成功档（`uploadStatusLane :117-128`）；204 剪贴板短路（`prepareUploadStatusLane :94-108`）；
- 会话 ID 权威＝接收方回传远端会话 ID（`uploadPath :74-77`、`cancelPath :80-85`）；
- `fetchInfo`/`register` 发现面探测同栈（`:296-307`）；响应收拢 `HttpResponseReader.ets`（168 行，CL/chunked 双框＋malformed fail-closed）。

### 2.4 发现层（不下沉面）

`netstack/MulticastAnnouncer.ets`（304 行）：`socket.MulticastSocket` 加组 224.0.0.167:53317、TTL 255、loopback 开；免 JS bind 直 addMembership 形态（`:127-146`，JS bind 先行致加组 EINVAL 的根因注释 `:14-19`）；announce 自适应 5s/30s（`:34-35`）；burst 3 发×300ms（`:39-41`）；发现 RX seam `onDiscovered`（`:277-283`）。端口常量 `core/discovery/DeviceInfo.ets:5-7`。

### 2.5 既有原生资产（工程先例，直接复用）

- `entry/src/main/cpp/CMakeLists.txt`：`airlanecert` SHARED（napi_init.cpp＋cert_issuer.cpp）、vendored `libcrypto.a` 静态链、`OHOS_ARCH` 与 `lib/<abi>/` 对位（NDK ohos.toolchain.cmake 注入）；
- `entry/src/main/cpp/napi_init.cpp`（177 行）：napi `async_work`＋Promise 形态、worker 线程执行不触碰 env、私钥 `OPENSSL_cleanse` 卫生——B 案 NAPI 壳的工程范式；
- `entry/src/main/cpp/cert_issuer.cpp`（222 行）：RSA-2048/X509 v3/PEM 导出（签发域不动，承袭）；
- `entry/src/main/cpp/third_party/openssl`：3.5.10 双 abi（arm64-v8a 10,348,662B／x86_64 10,540,026B）libcrypto.a＋142 头文件，来源 pin 与复现命令在 README；**libssl.a 不在归档面**（签发能力面最小化时未取）；
- `entry/src/main/cpp/types/libairlanecert/index.d.ts`＋`oh-package.json5` 依赖登记（`libairlanecert.so`）；全仓唯一 import 落点 `netstack/CertSignerFFI.ets:9`。

### 2.6 协议编排层（保留面）

- `runtime/EngineRuntime.ets`（1673 行）：件全注入装配（`EngineParts :83-111`）、serverStart 三钩（decisionResolver/onSessionEstablished/onDeclined）注入（`startNetworkParts :1435-1490`）、pinGate 桥（`:257-265`）、入史镜像同步、快照 refresh、心跳 10s；
- `runtime/ReceiveCoordinator.ets`（330 行）：门卫四档 authorize（`:63-86`）、pendingDecision 零自设超时（超时唯一源在服务器，`:100-118`）、beginSession 机器登记唯一入口（`:126-139`）、终态三收尾＋C2 容错（未知/已终态静默 no-op，`:175-245`）、终态直发退役；
- `policy/IncomingTransferHandler.ets`（48 行）：authorize/stagingPath/onProgress/onCompleted/onFailed/onCancelled 六方法注入面；
- `core/session/TransferMachine.ets`（405 行）：9 态会话机＋文件级状态＋100ms 进度节流闸；`core/session/EventHub.ets`（83 行）：引擎事件＋心跳；
- `ui/AppHost.ets`：serverStart 装配（`:880-945`，ReceiveHandlerBridge＋三钩桥接）、TlsOutboundClient 构造注入（`:665-687`，loadPin/readFileChunk/onUploadProgress）、出站数据源 `readChunk` 按 fileSources 检索（`:1086-1100`，fileIo 按路径/URI 读块 `readChunkFs :297-309`）、组播 sendRegister 回调接线；
- `netstack/HttpWire.ets`（362 行）：HTTP/1.1 线格式纯函数层（body 上限 1GiB `:18`、响应构造 Connection:close `:163-167`、upload/cancel 路由 `:218-249`、安全门判序 `:256-264`、prepare-upload 响应构造 `:310-322`、register 指纹闸 `:344-346`、token 闸 `:351-362`、errorTextOf 兜底 `:30-43`）——host 单测全覆盖；既有符号语义零改动，迁址批并入 HttpServerSubset 六纯函数符号（§6.1 迁址清单，纯迁址零语义改动）。

### 2.7 host 测试现状

LocalUnit 形态（hypium describe/it/expect，`entry/src/test/` 57 文件），运行口径 `cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' test --mode module -p product=default`。用例基数 621@a414a6e（提交记录口径）；在途两线各＋5（停摆判定矩阵、建资语境选型矩阵），合流后基数以合流核数为准。

## 3. 下沉边界（问题 1）

### 3.1 底座承担面（C++）

**入站服务端数据面**（替换 HttpServerSubset 的字节层）：
- TCP 监听与 accept 循环（含三分类容错与连接限额，§4.3）；
- TLS 会话（vendored OpenSSL，SSL_CTX 服务端档；证书档策略见 BD4）；
- HTTP/1.1 请求帧解析：请求行＋headers 解析、Content-Length 定长框、Transfer-Encoding:chunked 增量解码（ChunkedFraming 状态机语义平移）、双框优先序（chunked 优先 CL 忽略）、body 上限守卫；
- upload 数据面全程 native：token 闸（native 会话/令牌表）→ `.part` fd 直写（512KiB BufWriter，16 块聚合上限）→ OpenSSL EVP 增量 SHA-256 → fsync → 冲突改名 → 去残件——**字节零过 NAPI**；
- upload 响应直写（204/422/400/500，uploadFailureNotice 语义平移）；
- 15s 停摆 fail-fast、300s 会话空闲回收、TCP keepalive 死端检测（§6.3）；
- 控制面请求（info/register/prepare-upload/cancel）的 body 收拢（受 1GiB 上限守卫）后整块上抛 ArkTS。

**出站客户端数据面**（替换 TlsOutboundClient 的字节层）：
- TCP connect（端口候选循环）＋TLS 会话（client 档，出示本机证书）；
- 握手后对端证书 DER SHA-256 指纹自比（E2 单档语义不变）；
- 请求发送（文本一次性／upload 定长头＋源文件 fd 直读流送）＋响应收拢（CL/chunked 双框＋malformed fail-closed）；
- connect 8s/响应超时（prepare 跨决策窗 70s）语义平移。

### 3.2 保留面（ArkTS 协议编排层）

- 五端点控制面路由语义：指纹闸/PIN 门判序/决策流（60s 竞态单源）/拒绝入史/register 双向回包——现有 HttpWire/ProtocolMessages/ReceiveCoordinator 全套纯函数与编排**零语义改动**，消费面由底座桥事件承载（netstack 事件面退役）；
- 决策桥/PIN 弹窗/会话机器/入史镜像/快照投影/图库与剪贴板 sink/实况窗/后台任务守卫/组播发现全链；
- 出站编排：OutboundQueue/OutboundCoordinator 的队列、重试、群发隔离、PIN 记忆、状态档映射（2xx 全区间/204 短路/失败码族）——C++ 只回原始 outcome，档判定归 ArkTS host 可测面；
- register 单播探测链（EngineRuntime `probeRegister` 三消费面：手动添加/离线行重探/重扫补探测，AppHost `setRegisterProbe` 注入闭包现绑 `TlsOutboundClient.register`，AppHost.ets:762-769）：注入闭包切至 C++ 底座 `exchange` 通用方法（requestText＝register 请求 JSON，§5.3）——TlsOutboundClient 退役后探测链不经 netstack，**随阶段 3 出站切换一并接线，不后置（1.0 全解决口径，任务 7）**；ExchangeOutcome 消费面随 §6.1 迁址独立件。

### 3.3 控制面/数据面跨层分工表

| 面 | 承载 | 跨层内容 | 频次 |
|---|---|---|---|
| upload body 字节流（入） | C++ | **零跨层**（fd 直写） | 每文件 GB 级 |
| upload 源文件字节流（出） | C++ | **零跨层**（fd 直读） | 每文件 GB 级 |
| 控制面请求（register/prepare/cancel/info） | C++ 收字节→ArkTS 路由→C++ 回写 | bodyText＋响应串各一次（bodyText 超 64KB 留 staging 临时文件引用，§5.1 限幅） | 每请求一次（KB 级） |
| 决策/PIN 回传 | ArkTS→C++ 同步调用 | 决策结果＋token 表 | 每会话一次 |
| 进度/终态/日志事件 | C++→ArkTS 事件队列 | 小结构体 | ≥5% 步进＋终态一次 |
| 出站 exchange 结果 | C++→ArkTS 事件 | outcome 结构体（含 bodyText） | 每请求一次 |

数据面零跨层是本设计的核心收益：GB 级字节不再进 ArkTS 堆（无 Uint8Array 拷贝、无 GC 压力、无事件循环依赖），ArkTS 只见控制语义。

### 3.4 落盘位置论证（BD2）

**甲（推荐）：落盘归 C++ fd 直写。**
- 跨层拷贝代价：乙案每个 body chunk 需 NAPI ArrayBuffer 拷贝（双向至少各一次 memcpy）＋TSF 队列往来，1GiB 文件即 GB 级额外拷贝与千级队列事件；
- ArkTS 事件循环依赖：乙案写链是 ArkTS Promise 串行链（现状 `InboundUploadStream.feed` 即此形态），UI 动画/卡顿直接钳制写盘速率，C++ 侧须以背压窗（信用额度）约束缓冲，TCP 窗口随之被 ArkTS 循环延迟挟持——主线程活而 `message` 停的实证已证明传输期 ArkTS 循环不可托付；
- 甲案整链（socket→BufWriter→fd）在 native 线程闭环，背压由内核 TCP 流控天然承载（写盘慢→rcvbuf 满→窗口收缩），ArkTS 零参与数据路径。

**乙：落盘留 ArkTS（InboundUploadStream 保用）。** 收益是保留存量 host 可测件；代价如上。乙案仅在一个场景下成立——若 C++ 落盘在真机暴露系统性不可用问题（概率低：cert_issuer 已实证 NDK 文件面可用），可作降级逃生档，不作主路线。

Staging 语义（`.part`/fsync/sha256 不符不删/冲突改名/残件清理/rename 拒绝窗回退）在 C++ 平移为同契约实现（§6.1 语义表钉死），host 可测性由 C++ 纯逻辑单测承载（§8.1）。

### 3.5 发现层（UDP 组播）后置论证（BD9）

组播无停摆病症：announce 为短报文周期发送（5s/30s 自适应＋burst 3 发），无长流字节面；netstack 加组 EINVAL 已由免 bind 形态解决（`MulticastAnnouncer.ets:127-146`，真机实证）；偶发丢包由周期重发自愈，无会话状态可损。**结论：发现层留 ArkTS netstack，不随本批下沉**。底座事件队列与控制面形态预留 `discoveryAnnounce/discoveryRecv` 两个方法位（§5.3），后续若组播面出病症可平移，不动桥契约。

### 3.6 Web 分享（53319 明文 HTTP）不动

`WebShareServer.ets` 走 TCPSocketServer＋浏览器短请求/分钟级下载，无 LocalSend 互操作面，无停摆实证（浏览器侧重传自愈）。留 netstack 承载；其 upload 路由共用的 `InboundUploadStream`/`Staging`/`DeviceStagingEnv` 保留（ArkTS 版与 C++ 版双实现单契约，契约=§6.1 语义表）。

**隐性依赖面（拆除批须迁址先行）**：WebShareServer.ets:42 自 HttpServerSubset import 三符号——`awaitDecisionOutcome`（决策竞态单源，:622 消费）/`uploadFailureNotice`＋`UploadFailureNotice`（upload 失败通知映射单源，:450 消费）。拆除 HttpServerSubset 前先行纯函数迁址：三符号迁 `HttpWire.ets`（HTTP 端点终端判定语义归位，零 kit 依赖面兼容），WebShareServer import 改指 HttpWire——迁址子任务先行于删除（任务表迁址批，§11）。若后续 Web 上传面出病症，同形态下沉（底座已具备明文 HTTP 能力，去 TLS 配置即可）。

## 4. 工程形态（问题 4）

### 4.1 模块与库

```
entry/src/main/cpp/
├── CMakeLists.txt            # airlanecert（承袭）＋ airlanetrans（新增）双目标
├── napi_init.cpp / cert_issuer.cpp          # 签发域（不动）
├── transport/
│   ├── trans_core/           # 纯逻辑：零 NAPI、零 OHOS 专有头（host 可编译）
│   │   ├── http_framer.{h,cpp}      # 请求行/headers/CL/chunked 增量状态机
│   │   ├── staging.{h,cpp}          # .part/fsync/sha256/冲突改名/残件清理
│   │   ├── limits.h                 # 1GiB/64/8/15s/300s/keepalive 等参数单源
│   │   └── event_queue.{h,cpp}      # 事件多路复用队列（容量/合并/必达分级）
│   ├── trans_net/            # 设备面：POSIX socket＋OpenSSL TLS＋线程
│   │   ├── listener.{h,cpp}         # accept 循环＋三分类容错
│   │   ├── session.{h,cpp}          # 入站 TLS 会话（framer＋staging 接线）
│   │   ├── outbound.{h,cpp}         # 出站 exchange（connect/指纹自比/流送）
│   │   └── keepalive.h              # SO_KEEPALIVE 参数钉值
│   └── napi_glue.cpp         # TSF 事件队列＋控制面方法导出（airlanetrans.so）
└── third_party/openssl/      # lib/<abi>/{libcrypto.a, libssl.a}（libssl 扩档）
```

- **`libairlanetrans.so`**：NAPI 壳＋trans_net＋trans_core，静态链 vendored libcrypto.a＋libssl.a，零运行时三方动态库依赖（承袭 airlanecert 自包含形态）；航空隐喻定名「跑道」，技术标识 `airlanetrans`（入 NAMING.md 宪，实施首任务）；
- **`libairlanetrans_core.a`**：trans_core 独立静态库目标，host 工具链（MSVC 与 clang 双工具链均可——开发机 MSVC 构建跑 ctest，协调席 Mac clang 已复跑验证）可编译，承载纯逻辑单测（§8.1）——与 airlanecert 分立、不并库：签发域与传输域生命周期/评审面独立，并库使 cert 域承担传输域编译面波动（BD3）；
- HAP 打包走既有 `externalNativeOptions`（`entry/build-profile.json5` abiFilters 双 abi），`types/libairlanetrans/index.d.ts`＋oh-package 依赖登记照 airlanecert 先例；ArkTS 侧唯一 import 落点 `netstack/TransportBridgeFFI.ets`（对应 CertSignerFFI 先例）。

### 4.2 线程模型（BD7）

- **主线程**：ArkTS UI（现状不变）；
- **acceptor 线程**×1：阻塞 accept，三分类容错（§6.3），新连接分派；
- **会话线程**（每入站连接 1 条，池化复用）：阻塞 read/poll 驱动 framer→staging，控制面请求收拢后投事件队列；15s 停摆检测并入本线程 poll 超时（无独立扫描定时器）；
- **出站 exchange 线程**（有界池，上限 4 并发 exchange）：每次 exchange 一条（connect→TLS→发送→收响应→关闭）；
- **idle 回收线程**×1：60s 周期扫描会话表（300s 语义）；
- ArkTS 侧零线程知识：全部经事件队列回调回主线程。

SIGPIPE 全局忽略（`signal(SIGPIPE, SIG_IGN)`，so 加载时一次性）——写已闭连接回 EPIPE 走错误路径，不炸进程。

**地址族声明（IPv4-only，现状同口径）**：底座 socket 族取 `AF_INET`（入站 listen `0.0.0.0:53317`、出站 connect IPv4 地址、组播 224.0.0.167），与现状 netstack 栈同一口径——本批不改变地址族面。后续若升双栈（IPv6+happy eyeball），改动收在 trans_net 的 socket 建立面（listener/session/outbound），事件契约（remoteAddress 字段形态）与编排面零改动，不构成桥契约风险。

**线程/内存预算表（正常/极限并发两档量级）**：

| 项 | 正常态 | 极限并发（64 连接全开） |
|---|---|---|
| 线程总量 | 主线程＋acceptor 1＋idle 1＋出站池 ≤4＋会话线程＝活跃连接数（常态 1-8）≈ ≤15 | acceptor 1＋idle 1＋出站 4＋会话 64＝70 线程（会话池上限即 64，连接限额钳死） |
| 线程栈 | 1MB/线程（pthread 默认量级，按触摸页 RSS 实耗远低） | 70×1MB≈70MB 虚拟地址（实际 RSS 按各线程触摸页计，量级数 MB-十余 MB） |
| BufWriter 聚合缓冲 | 512KiB×16 块＝8MB/连接（超限即同步 flush，§4.3） | 64×8MB＝512MB **上限量级**（极限假设：全部连接同时持满聚合窗——正常互操作 ≤10 并发不可达，攻击面由 §4.3/§6.3 控制面超时钉界） |
| upload 流写缓冲 | 出站 1MiB chunk＋入站 512KiB BufWriter 稳态 | 同左（受 8 并发 upload 钳制） |

**LMK 评估**：传输期 App 为前台进程（adj 活档），LMK 按优先级先杀后台再触前台；512MB 极限缓冲假设下 LMK 介入前已有连接限额＋控制面超时＋聚合窗 flush 三道闸收敛实际占用。**BufWriter 聚合块上限随设备内存适配**：`totalMemory` 分档（低内存设备 <4GB 档聚合上限 16 块→8 块，4MB/连接），limits.h 单源钉值＋装机档读取，语义（聚合 flush 上限）不变。

### 4.3 连接与资源限额（五强可抄参数）

| 参数 | 值 | 语义 |
|---|---|---|
| 并发连接上限 | 64 | 超限 accept 后回 429 并关（协议族内状态码） |
| 活跃 upload 会话并发上限 | 8 | prepare-upload 时超限回 429（errorText=upload_busy） |
| body 上限 | 1GiB | 承袭 `HTTP_BODY_LIMIT_BYTES`（HttpWire.ets:18） |
| BufWriter | 512KiB／16 块聚合上限 | 超上限即同步 flush（防缓冲无界） |
| 停摆 fail-fast | 15s | §6.3 语义平移 |
| 会话空闲回收 | 300s（60s 扫描） | 语义平移 |
| TCP keepalive | idle 60s／interval 10s／count 3 | 死端检测（keepalive 探测失败→连接全死→connection_lost） |
| 控制面头区收齐超时 | 30s | 请求行＋headers 未收齐即断连（防慢速攻击持连接占位） |
| 控制面 body 逐块超时 | 30s | body 相邻数据块 30s 无新数据即断连（防慢速攻击膨胀 64×8MB 聚合缓冲面，§6.3） |
| accept 三分类 | 瞬态/资源/致命 | §6.3 |

### 4.4 vendored OpenSSL 扩档（libssl.a）

TLS 会话需要 libssl（SSL_CTX/SSL_accept/SSL_connect）。现有归档只取 libcrypto.a（签发能力面最小化），**扩档**：同一来源 pin、同一 Configure 基线（`no-shared no-tests no-apps no-docs no-comp no-zlib` 本就产出 libssl.a）、双 abi 各补 `lib/libssl.a`＋README 归档表/字节数/sha256 回写。上游零修改、来源零变化，纯归档面扩展。TLS 1.2/1.3 由 OpenSSL 默认策略承载（LocalSend 客户端自签证书互操作无 SAN 依赖——指纹自比不消费 SAN）。

### 4.5 单 HAP 单进程不破

`libairlanetrans.so` 加载进 App 进程（架构甲：协议栈收编 App 进程），线程归 .so 自持，无新 Ability/新进程。组播（ArkTS）、Web 分享（ArkTS）、签发（airlanecert）进程拓扑零变化。

## 5. NAPI 桥契约（问题 2）

### 5.1 C++→ArkTS：单 ThreadsafeFunction 事件队列

- 一条 TSF 多路复用全部事件（少通道＝少生命周期管理面）；**全事件 NonBlocking 投递**（零 CallBlocking——主线程卡顿不反压 C++ 工作线程；必达语义靠有界队列＋背压承载，不靠同步阻塞投递），ArkTS 主线程统一回调分发；
- 队列容量纪律（**有界容量＋背压**，无无限累积路径）：**request 事件**（控制面请求上抛）队列上限 256——投满即背压暂停 accept（摘监听就绪位，OS backlog 自限后续连接排队，不丢已收请求），ArkTS 消费出队后恢复 accept；对端狂发控制面请求的积压上限即 256 条（每条正文受下述 64KB 限幅，最坏量级 ≤16MB），OOM 面消除；**终态/错误/出站 outcome 事件**＝本机驱动的收口事件（产率受 64 连接/8 并发 upload 限额钳制，消费即出队，稳态积压为零，与 request 同队列计数分级）；**可合并事件**（uploadProgress）容量 256，满则丢弃（进度语义=最新值快照，丢旧无损——终态 100% 恒发收口）；**日志事件**容量 64 满即丢（诊断尽力而为）；
- **bodyText 限幅（截断即拒，fail-closed）**：request 事件的 bodyText 超 64KB 不上抛全量正文——事件携 `bodyTruncated` 标记＋`bodyTextFile`（stagingRoot 下控制面临时位路径），消费面不读该临时文件（超限请求按空正文处置——解析失败自然 400），临时文件随响应写回/连接收口清理（staging 目录零堆积）；常规控制面 payload（register/prepare 元数据）为 KB 级，限幅界超常态的攻击/异常形态；
- 事件结构统一 `{ kind: string, ...fields }` 普通对象（全 string/number/boolean 字段，零共享 buffer）。

### 5.2 事件类型表（C++→ArkTS）

| kind | 字段 | 语义（对齐现状锚） |
|---|---|---|
| `log` | line | 诊断日志（仅携会话异常文本与握手失败信息，不携请求路径；请求路径的日志脱敏由 ArkTS 打点侧 requestLogLine 经 sanitizeLogPath 完成，与 request 事件行同口径；PIN 值不入任何日志，仅出现在 request 事件的 submittedPin 字段供 ArkTS 判定——不入任何其他事件） |
| `request` | reqId, method, path, submittedPin, bodyText, bodyTextFile, bodyTruncated, remoteAddress | 控制面请求整块上抛（body 已收拢＋UTF-8 解码）。**path＝原始未脱敏值**——ArkTS 侧路由与请求日志行（requestLogLine）原封消费，日志脱敏在打点侧完成（log 事件行同口径）；**submittedPin＝C++ 原生提取 raw query 的 pin 值**（extractPin 解析语义平移 C++，仅作字段供给——PIN 值只出现在本字段供 ArkTS 判定，不入任何日志/其他事件；PIN 401 判定责任单源留 ArkTS，§6.4）；bodyText 超 64KB 留临时文件改携 bodyTextFile＋bodyTruncated（§5.1 限幅——截断即拒，消费面不读临时文件） |
| `uploadProgress` | sessionId, fileId, percent | ≥5% 步进闸＋99 钳（C++ 平移 `progressStepReached`/`uploadProgressPercent` 语义） |
| `uploadSettled` | sessionId, fileId, outcome(completed/oversize/error), statusCode, reason, finalPath, size, sha256Hex, sha256Matched, renamed | 终态必达；outcome→状态码/reason 映射＝`uploadFailureNotice` 单源语义（completed+符=204 不通知失败、不符=422 sha256_mismatch、oversize=400、error=500 透传 reason；`upload_stalled`/`connection_lost`/`settle_error` 归 error 族） |
| `sessionIdleTimeout` | sessionId | 300s 回收终态（onFailed(session_idle_timeout) 消费） |
| `decisionTimeout` | sessionId, request | 60s 决策超时（ArkTS 未回传决策时 C++ 单源收口 403＋declined 通知）——见 5.3 注 |
| `outboundOutcome` | reqId, ok, statusCode, responseText, bodyText, errorText, timedOut, fingerprintHex, fingerprintMatches | 出站 exchange 结果（对齐 `ExchangeOutcome` 形态——interface 迁独立件 `core/transfer/ExchangeOutcome.ets`，§6.1 迁址清单） |
| `exchangeFlowCredit` | reqId | 兜底桥喂档信用窗空出通知（§5.4——C++ 每写出一个 chunk 即投递一次，ArkTS 收到即续推 chunkProvide） |
| `serverFatal` | errorText | acceptor 致命判死（引擎 error 态＋可重启路径） |

### 5.3 ArkTS→C++：控制面方法表（全部同步 napi 调用，主线程发起）

| 方法 | 签名 | 语义 |
|---|---|---|
| `startServer` | (config: {certPem, keyPem, port, staging 根不受此层}) → void | TLS 服务端起监听（listen 失败 reject） |
| `stopServer` | () → void | **五步停止序列**：①停 acceptor（close 监听 fd，摘三分类循环）→②关全部活跃连接 fd（阻塞 read/write 即刻 unblock 返回，会话线程走出阻塞点；在途 upload 流先中止清残件）→③只 join acceptor 与 idle 回收线程（会话/出站线程为 detach 形态，靠②的强制关唤醒自退）→④排空以 500ms 封顶（未及投递的残留事件由泵线程持续投递——必达不破）→⑤释放（会话/令牌表清空；TSF 保持注册态供二次 startServer 复用）；停止期在途 upload 的读唤醒为超时（EAGAIN）形态时静默退出，为断连/错误（EOF/EIO）形态时按断连终态判定收口（表内即在途即发 connection_lost，经④与泵线程送达）；停机序在停止期间保持全事件 NonBlocking 投递口径（§5.1） |
| `respondControl` | (reqId, statusCode, contentType, body) → void | 控制面响应回写（响应写失败＝连接已关，静默容错同 `respond` 守卫语义） |
| `registerSession` | (sessionId, files: [{fileId, fileName, sha256, size, token}], stagingDir) → void | 会话/令牌表登记（prepare 200 后；stagingDir=引擎 stagingRoot 现势） |
| `cancelSession` | (sessionId) → void | 摘表＋在途 upload 连接按取消语义处置 |
| `updatePinGate` | (enabled) → void | **PIN 配置变更通知（仅通知语义，签名收窄为 enabled 单参——参数接收即弃，C++ 零持有）**：设置变更时推送；运行时 401 判定责任单源在 ArkTS 安全门（request 事件 submittedPin 字段供给，§6.4），C++ 不持有判定逻辑与开关状态；PIN 值零跨层（不入任何日志/事件/方法参数） |
| `exchange` | (reqId, spec: {address, port, certPem, keyPem, expectedFingerprint, requestText, timeoutMs}) → void | 出站文本 exchange（connect→指纹自比→发送→收拢→outcome 事件）；register 单播探测复用本方法（requestText＝register 请求 JSON，AppHost setRegisterProbe 注入闭包拼装，§3.2——任务 7 接线） |
| `exchangeUpload` | (reqId, spec 同上＋{headerText, sourcePath, size}) → void | 出站文件上传 exchange（源 fd 直读流送） |
| `exchangeUploadChunked` | (reqId, spec 同上＋{headerText, size}) → void | 兜底桥喂档（§5.4） |
| `chunkProvide` | (reqId, data: ArrayBuffer) → boolean | 桥喂档数据供给——返回 true＝受理入窗／false＝信用窗满拒绝（ArkTS 须停推，待 `exchangeFlowCredit` 事件续推；§5.4 反压双向契约） |
| `cancelExchange` | (reqId) → void | 出站取消（关连接，outcome 按取消收尾） |
| `setDebugLog` | (enabled) → void | 日志事件开关 |
| `discoveryAnnounce` | （占位——签名留待发现层批定稿） | BD9 预留方法位（§3.5：发现层暂留 ArkTS 不随本批下沉，后续组播面若出病症可平移、不动桥契约）；本批方法表仅占位 |
| `discoveryRecv` | （占位——签名留待发现层批定稿） | 同上——组播接收平移位 |

注（决策超时单源）：60s 决策超时唯一源在 C++（对齐现状「超时单源在服务器」纪律，`awaitDecisionOutcome` 语义平移为 native 定时器）。ArkTS 决策桥回传走 `respondControl`＋`registerSession`；C++ 计时到点未收到回传即回 403＋发 `decisionTimeout` 事件（ArkTS 侧 onDeclined 入史 decision_timeout）。ArkTS UI 侧 60s 收尾兜底计时器保留（呈现面收口，非第二协议源——现状同构）。

### 5.4 出站读源两档（BD6）

- **主档：fd 直读。** ArkTS 在 exchangeUpload 前把 fileSources 逐项归一为真实路径（沙箱路径直用；`file://` URI 经 `fileUri.FileUri(uri).path` 解析——停机坪网关同先例）。C++ `open(2)` 直读：`pread` 读满定长或 EOF 短读即错（`streamUploadBody` 短读守卫语义平移）。
- **兜底档：桥喂。** 路径不可解析或 native open 失败（EACCES 等）的源（媒体库 URI 形态），走 `exchangeUploadChunked`：数据供给由 ArkTS 主动 `chunkProvide` 推送。**反压双向契约**：`chunkProvide` 返回 boolean——true＝受理入窗／false＝信用窗满拒绝（ArkTS 立即停推）；C++ 每写出一个 chunk 即投递一次 `exchangeFlowCredit` 事件（§5.2）告知可续推。无反向请求数据事件——「窗满即拒＋写出即通知」＝推拉折中形态（防 ArkTS 卡顿时供块堆积，也防 C++ 空窗干等超时）。此档吞吐受 ArkTS 循环钳制，仅覆盖小众源形态（截图直发等），主流量（沙箱/下载目录源）恒走主档。

### 5.5 .d.ts 契约（ArkTS 消费面）

`types/libairlanetrans/index.d.ts`：按 5.2/5.3 表全量声明（事件回调为 `onEvent(cb: (ev: TransportEvent) => void)` 注册制）。ArkTS 侧消费分层：

- `netstack/TransportBridgeFFI.ets`：唯一 `libairlanetrans.so` import 落点（薄壳， implements `TransportBridge` 接口）；
- `netstack/TransportBridge.ets`：**纯接口定义**（零 kit import，host 可 import）——事件类型/控制面方法/配置形态；
- `netstack/TransportGlue.ets`：桥事件→现有路由语义的粘合层（request 事件→指纹闸/PIN 门/决策流→respondControl＋registerSession；uploadSettled→handler 六方法；零 kit import，host 可测——见 §8.2）。

## 6. 协议语义保真（问题 3）

### 6.1 语义平移表（C++ 等价机制＋现状锚）

| 语义 | 现状锚 | C++ 等价机制 |
|---|---|---|
| 15s 停摆 fail-fast（四守卫＋写回 500 探测＋写活写死终态分族） | 18321bf（在途） | 会话线程 `poll(15s)` 超时＋定长未收满→写回 500（reason=upload_stalled）＋关连接；写失败→connection_lost 同族。native 下「停摆」= 读超时的直感判定，无需独立扫描定时器 |
| 300s 空闲回收（锚=最后喂入、60s 扫描、终态一次性） | HttpServerSubset.ets:52/:355-372 | idle 线程 60s 扫描 native 会话表（lastActivity 由 feed/写盘推进刷新）→摘表＋`sessionIdleTimeout` 事件 |
| chunked 增量收拢（跨包续接/malformed fail-closed/终止符归 body） | ChunkedFraming.ets 全件 | http_framer 状态机逐语义平移（相位/行续接/CRLF 匹配/上限守卫同构） |
| CL 共存优先序（防 smuggling） | ChunkedFraming.ets:204-210 | 同判定单源平移 |
| body 上限 1GiB＋CL 非法 400 | HttpWire.ets:18/:277-279 | limits.h 同值＋头区解析同判定 |
| upload 失败通知单源（204/422/400/500＋reason 族） | HttpServerSubset.ets:204-220 | settle 路径同映射（uploadSettled 事件＋native 直写响应同状态码） |
| settle 异常断路（终态必达） | HttpServerSubset.ets:723-771 | C++ settle 整体 try/catch 同构：异常→摘表＋error/settle_error＋500 必写 |
| 断连终态（未收尾＋会话在表→failed(connection_lost)，幂等防二次） | HttpServerSubset.ets:227-230/:420-436 | read EOF/RST/error→同三条件判定（`!uploadSettled && uploadSessionId !== '' && sessionPresent`，HttpServerSubset.ets:227-230 实现口径；settled 位置位先于写回，同幂等序） |
| 空块跳写保完成判定（零长 body 空喂即收尾） | InboundUploadStream.ets:84-99 | staging 写前同判定 |
| sha256 不符不删仅标记（422） | Staging.ets:148 | staging 同语义（比对失败留终件＋sha256Matched=false） |
| 冲突改名「stem (N).ext」＋10000 探测上限 | Staging.ets:59-73 | 同算法平移 |
| rename 拒绝窗回退 copy+unlink | DeviceStagingEnv.ets:41-63 | `rename(2)` 失败（EXDEV/EACCES）→copy+unlink 回退同构 |
| 2xx 全区间成功档/204 短路/失败码族 | TlsOutboundClient.ets:94-128 | C++ 只回 statusCode 原值，档判定留 ArkTS（HttpWire 纯函数零改动） |
| 会话 ID 权威=远端回传 | TlsOutboundClient.ets:74-85 | ArkTS 编排拼路径（零改动），C++ 只发文本 |
| 出站端口候选序＋指纹失配不兜底 | TlsOutboundClient.ets:46-55/:235-237 | ArkTS 编排逐端口发起 exchange（零改动），C++ 单 exchange 失配即 fingerprint_mismatch 终态 |
| E2 指纹单档（握手不验链＋握手后自比＋失配不发送） | TlsOutboundClient.ets:454-466 | SSL_VERIFY_NONE＋`SSL_get_peer_certificate`＋X509_digest(SHA-256) 自比（OpenSSL 原生面） |
| prepare 响应超时跨决策窗 70s／connect 8s | TlsOutboundClient.ets:27/:38 | 同值平移（poll 超时） |
| 对端先闭响应守卫（EINVAL 静默） | HttpServerSubset.ets:615-634 | 写已闭 fd→EPIPE 错误路径静默容错（同语义，SIGPIPE 已忽略） |
| upload 进度 99 钳＋≥5% 步进＋100 收尾恒发 | InboundUploadStream.ets:23-39 | 写盘后同判定发 uploadProgress（TransferMachine 100ms 节流留 ArkTS 双闸） |
| 每会话文件逐个串行上传＋失败即断 | TlsOutboundClient.ets:268-275 | ArkTS 编排逐文件发起 exchangeUpload（零改动） |
| 取消语义（幂等摘表/迟到 cancel 静默） | HttpServerSubset.ets:820-830 | cancelSession 摘表幂等；对端迟到 cancel 路由到 ArkTS→已摘表 no-op |
| ExchangeOutcome 事件契约（outcome 结构体形态：ok/statusCode/responseText/bodyText/errorText/timedOut/fingerprintHex/fingerprintMatches） | TlsOutboundClient.ets:177（interface 定义） | outboundOutcome 事件字段与之同构；interface 迁独立件 `core/transfer/ExchangeOutcome.ets`（netstack 退役不牵连编排面 import），消费面改指见下方迁址清单 |

**纯函数迁址清单（HttpServerSubset 导出面逐符号归宿，拆除批前置物）**

HttpServerSubset.ets 全部 10 个导出符号（a414a6e 基线）逐个归宿；ServerGate.test.ets:2-4 导入其中 9 符号（常量/纯函数/interface 面，类本体不在测试 import 面），import 随迁址改指零悬空：

| 符号（基线锚） | 归宿 | 消费面改指 |
|---|---|---|
| `awaitDecisionOutcome`（:174-196） | **HttpWire.ets**（决策竞态单源纯函数，Web 分享域＋glue 消费） | WebShareServer.ets:42、ServerGate.test |
| `uploadFailureNotice`（:204-220） | **HttpWire.ets**（upload 失败通知映射单源） | WebShareServer.ets:42、ServerGate.test |
| `UploadFailureNotice`（:139，interface） | **HttpWire.ets**（随 uploadFailureNotice 归位） | WebShareServer.ets:42、ServerGate.test |
| `sanitizeLogPath`（:127） | **HttpWire.ets**（请求日志脱敏纯函数）；C++ log 事件打点为同语义双实现单契约（§5.2） | ServerGate.test（requestLogLine 消费链） |
| `requestLogLine`（:135） | **HttpWire.ets**（请求日志行单源，TransportGlue 消费） | ServerGate.test |
| `declinedReasonForAuthorization`（:152） | **HttpWire.ets**（拒绝入史判定纯函数，TransportGlue 消费） | ServerGate.test |
| `INBOUND_SESSION_IDLE_TIMEOUT_SECS`（:52） | **C++ limits.h 单源**（300s 钉值；ArkTS 常量退役） | ServerGate.test（边界用例随迁 C++ 单测等价钉值） |
| `inboundSessionExpired`（:164） | **C++**（idle 扫描判定语义平移，§6.1；ArkTS 版退役） | ServerGate.test（边界用例随迁 C++ 单测） |
| `connectionLostNeedsFailure`（:227-230） | **C++**（read EOF/RST 三条件判定语义平移——`!uploadSettled && uploadSessionId !== '' && sessionPresent`，「四守卫」专指 `uploadStallFailFastDue` 勿混用，§6.1；ArkTS 版退役） | ServerGate.test（矩阵用例随迁 C++ 单测） |
| `HttpServerSubset` 类（:232） | **退役**（C++ 底座＋TransportGlue 承接，§7.2 阶段 5） | — |

**ExchangeOutcome 迁址**：interface 迁独立件 `harmonyos/entry/src/main/ets/core/transfer/ExchangeOutcome.ets`（编排域类型，netstack 退役不牵连消费方）；消费面 import 改指四方（a414a6e 基线全量核查）：TlsOutboundClient.ets:177（定义迁出后自身 import）、EngineRuntime.ets:48、AppHost.ets:77、PocDiscovery.ets:14（评审意见列三方，全量核查补 PocDiscovery——同族全修口径）。

迁址纪律：HttpWire 归宿六符号均为零 kit 依赖纯函数/interface（HttpWire 本体现状即零 kit import，host 可测面不破；AuthorizationResult 类型为纯 interface import 不破纯度）；迁址批先行于 HttpServerSubset/TlsOutboundClient 删除（§11 任务表依赖序）；ServerGate.test import 面随迁同步改指。

### 6.2 语义退役表（病灶形态消失，不移植）

| 退役件 | 原因 |
|---|---|
| close/message 事件序宽限窗（CLOSE_GRACE_MS=300） | native 单一读流，响应完整性由帧判定（CL/chunked 收满）＋EOF 定界，无事件倒置形态 |
| 1s 停摆扫描定时器（scanForStalledUploads） | poll 超时即停摆判定，免扫描免 ConnBuffer 持连接引用直发 |
| 停摆写回探测的「写活确诊」语义保留但内涵收窄 | native 写成功=本机栈受理（同现状 conn.send 语义），死端检测归 keepalive |
| listen 后订阅/connect 前 bind 等 d.ts 事件契约序列 | 无 netstack 事件面，顺序契约自然消失 |
| errorTextOf 的 BusinessError 兜底链（code N/JSON/err.name） | C++ 错误统一 errno/SSL error 串化，ArkTS 侧仅呈文不解析 |

### 6.3 C++ 等价机制（五强可抄设计落地）

- **TCP keepalive 60s/10s/3 探**：`setsockopt(SO_KEEPALIVE/TCP_KEEPIDLE/TCP_KEEPINTVL/TCP_KEEPCNT)`——死端检测兜底（应用层 15s 停摆判定覆盖「对端活而不发」形态，keepalive 覆盖「对端全死」形态，两者互补）；
- **accept 三分类容错**：EAGAIN/ECONNABORTED（瞬态）→立即重试；EMFILE/ENFILE/ENOBUFS/ENOMEM（资源）→指数退避（100ms 起、10s 封顶）保监听；EBADF/EINVAL 等（致命）→判死停 acceptor＋`serverFatal` 事件（引擎 error 态呈现，可走重启路径）；
- **连接限额 64/8**：超限即 429（协议族内状态码，官方错误码族含 429）；
- **精确尺寸读**：出站 `pread` 循环读满或 EOF 短读即错（`streamUploadBody` 守卫语义）；入站 staging 写满定长即收尾（超定长拒收 400 同 oversize 族）；
- **读错误不静默**：所有 native IO 错误（errno/SSL error）必经事件或日志上抛，映射失败码族（connection_lost/timeout/file_not_found），零吞错路径；
- **控制面超时（防慢速攻击）**：头区 30s 收齐（请求行＋headers 未收齐即断连）＋body 逐块 30s 无新数据断连（§4.3 限额表）——慢速攻击持连接缓慢喂字节，无逐块超时则 64 连接×8MB 聚合缓冲（512MB 上限量级）被低成本撑满；两道超时把攻击成本钉为「30s 内必推进否则断」，与 accept 背压（§5.1）共同封住连接位与缓冲面。

### 6.4 端点行为映射（控制面零改动佐证）

| 端点 | ArkTS 保留语义 | C++ 承担 |
|---|---|---|
| GET /info | ownInfoPayload 200 | body 收拢上抛＋响应回写 |
| POST /register | 双向回包＋payload 指纹闸 403＋upsert＋PEERS_CHANGED | 同上＋remoteAddress 供给 |
| POST /prepare-upload | 安全门判序（403 指纹空先于 401 PIN——**401 判定责任单源在 ArkTS**：安全门 gate 消费 request 事件 submittedPin 字段（C++ 原生提取供给，§5.2），判定逻辑与判序零改动；path 原始未脱敏上抛保 ArkTS 消费面原封）＋决策流（60s C++ 单源）＋token 生成＋registerSession 回传＋200/403 | body 收拢上抛（含 submittedPin 字段）＋响应回写＋决策定时器＋token 表登记 |
| POST /upload | fileName 门卫（isSafeUploadFileName 语义随元数据入 registerSession 前校验，ArkTS 侧）＋终态事件消费 | token 闸＋流式落盘＋sha256＋响应直写＋停摆/断连终态 |
| POST /cancel | 摘表编排＋onCancelled＋幂等 | cancelSession 执行＋在途连接处置 |

## 7. 渐进替换与回退（问题 5、7）

### 7.1 策略：直接切换＋回退开关（BD5）

影子模式否决论证：同一端口（53317）同一时刻只能有一个栈监听，双栈并行不可行；异端口影子无对照价值（对端只连 advertised 端口，影子栈收不到真实流量）。故取**配置开关直接切换**：

- `SettingsStore` 增键 `transportStack: 'native' | 'netstack'`（默认 `native`）；
- AppHost 装配按键选择 `NativeServerGlue＋TransportBridgeFFI` 或存量 `HttpServerSubset/TlsOutboundClient`——两套 serverStart/executor 装配件同 `EngineParts` 接口形态，引擎层零感知；
- 开关为验证期工程件（设置页不露 UI，改值走调试通道/本地配置文件），矩阵验收（§10）全绿后进入拆除批。

### 7.2 阶段表与验收口径

| 阶段 | 内容 | 验收口径 |
|---|---|---|
| 1 底座成件 | libssl 扩档＋trans_core 纯逻辑＋host 单测＋NAPI 壳 | C++ 单测全绿（帧/staging/限额/事件队列）；assembleHap 0 错；.so 载入冒烟（真机起停一次） |
| 2 入站切换 | TransportGlue＋NativeServerGlue 接线（AppHost serverStart 走桥） | LocalUnit 全绿（glue 桩测试新增）；模拟器收发冒烟；真机矩阵·收向全绿 |
| 3 出站切换 | exchange/exchangeUpload 接线（executor 装配切桥）＋读源归一＋兜底桥喂＋register 探测接线（setRegisterProbe 切底座 exchange，§3.2） | LocalUnit 全绿；真机矩阵·发向全绿 |
| 4 矩阵验收 | §10 全矩阵＋回退开关双向验证 | 尾损停摆事件归零判定；开关切 netstack 路可用 |
| 5 拆除 | 旧路退役，**纯函数迁址先行**（§6.1 迁址清单：HttpServerSubset 六符号迁 HttpWire、ExchangeOutcome 迁独立件、ServerGate.test/四方消费面 import 改指——迁址子任务完成零悬空后才删源件）→删 HttpServerSubset/TlsOutboundClient/ChunkedFraming/HttpResponseReader 四主件＋两 test 件（ChunkedFraming/HttpResponseReader 拆卸后主代码零消费者——Web 分享域走 parseHttpRequest CL 定长面，唯一消费方即被拆的入站/出站两件；两 test 件随主件退役；ServerGate.test 拆分留档不删，最终形态纪律零残留）；InboundUploadStream/Staging/DeviceStagingEnv 保用归 Web 分享域；TransportBridge fake 留测试面；开关退役 | LocalUnit 全绿（ServerGate.test 迁址改指后同绿）＋assembleHap 0 错＋真机冒烟 |

### 7.3 逃生通道（BD8）

- 验证期：回退开关（7.1），任何真机未知问题即切回 netstack 路排查归因；
- 发版形态：**矩阵全绿即拆旧路，1.0 不带 netstack 回退路径**——netstack 传输路本身是病灶源（尾损不可用），保留它不构成真逃生；真机长尾问题的逃生通道＝发版后热修（AGC 更新），C++ 底座单点收敛的热修粒度优于双栈并存的排查面。若 BOSS 裁定 1.0 须带逃生，则开关随 1.0 出（隐藏键），拆除批后置——呈裁决。

## 8. host 可测面（问题 6）

### 8.1 C++ 纯逻辑 host 单测（trans_core）

- 形态：CMake 测试目标 `airlanetrans_tests`（host 工具链编译 trans_core＋注入式文件/摘要假件——MSVC 与 clang 双工具链均可：开发机 MSVC（cl＋DevEco cmake/ninja）构建跑 ctest，协调席 Mac clang 已复跑验证），`ctest` 运行于开发机；
- 覆盖：HTTP 帧解析（头区跨包/CL 完整性/chunked 相位矩阵/malformed fail-closed/上限守卫——对齐 ChunkedFraming.test/HttpResponseReader.test 的 22＋用例语义）、staging（.part 生命周期/sha256 比对/冲突改名/残件清理/短读守卫）、事件队列（必达不丢/可合并丢旧/容量上限）、限额与超时判定（15s 边界/300s 边界/三分类矩阵/64/8 限额）；
- 设备面验证两形态（trans_net 不再整体黑箱）：
  - **trans_net 接口化 host 可测**：POSIX socket 调用面（socket/bind/listen/accept/connect/read/write/close/setsockopt）抽为 `NetSyscall` 接口层依赖注入，host 单测以 mock syscall 返回序列驱动 listener/session/outbound 的逻辑分支（accept 三分类退避矩阵/五步停止序列时序/超时触发判定/错误分族路由）——设备面控制逻辑在 host 可测；
  - **真机错误码回归**：`test_runner` napi 方法暴露于 LocalUnit 调用（真机/模拟器执行环境），跑 errno 串化与分族矩阵——accept 三分类真实形态（EMFILE 注入走 ulimit 压制观测）、connect EADDRNOTAVAIL/ECONNREFUSED、write EPIPE（对端先闭）、open EACCES（公共目录）等，底座错误面钉死；
  - OpenSSL TLS 握手/互操作面仍落模拟器冒烟＋真机矩阵（§10）——与 airlanecert「设备壳挂真机」同纪律。

### 8.2 ArkTS 桥接层 fake 注入面

- `TransportBridge` 纯接口（§5.5）＝ host 可 import 的 fake 注入面：`FakeTransportBridge` 以脚本化事件序列驱动（请求事件→断言 respondControl/registerSession 调用序；settled 事件→断言 handler 六方法终态）；
- `TransportGlue` 的路由粘合语义（指纹闸判序/PIN 门/决策超时消费/token 登记时序/幂等摘表）全部 LocalUnit 钉死——**较现状净增可测面**：现 HttpServerSubset 的 serveRequest 控制流是 netstack 设备壳（host 不可实例，落点靠纯函数间接钉），glue 化后整条控制流 host 直测；
- 既有 621 LocalUnit 零回退：HttpWire/ProtocolMessages/ReceiveCoordinator/TransferMachine 等保留面用例不动；HttpServerSubset 纯函数用例（ServerGate/InboundUploadStream 停摆矩阵等）随拆除批迁移至 glue/native 对应用例（语义等价平移）。

### 8.3 测试分层表

| 层 | 形态 | 覆盖 |
|---|---|---|
| C++ 纯逻辑 | ctest（host） | 帧解析/staging/队列/限额判定 |
| ArkTS glue | LocalUnit＋FakeTransportBridge | 控制面路由全流/事件消费/终态映射 |
| ArkTS 保留面 | LocalUnit（存量） | 编排/机器/入史/快照（零改动零回退） |
| 设备壳 | 模拟器冒烟＋真机矩阵 | TLS 互操作/性能/稳定性 |

## 9. 风险表（问题 7）

| 风险 | 等级 | 缓解 |
|---|---|---|
| vendored libssl.a 交叉编译产出（双 abi） | 低 | 同 Configure 基线必产 libssl（no-shared 形态）；README 复现命令既有；x86_64 libdir 形态差异已踩坑归档 |
| NDK POSIX socket 在应用沙箱的可用性 | 低 | `ohos.permission.INTERNET` 已声明（module.json5）；AloeSend/Jupiter 同形态在架实证；cert_issuer 实证 NDK 系统调用面可用 |
| TSF 生命周期/线程安全缺陷（C++ 崩溃波及 App 进程） | 中 | 事件结构全值拷贝零共享 buffer；stop() 严格 join 序；单测＋ASan 跑 host 测试；崩溃即真机矩阵红灯（验收含 72h 稳定性） |
| 公共下载目录 native 写权限（DAC 与 fileIo 差异） | 中 | 停机坪真实路径由 ArkTS 归一后传入；native open 失败→回退沙箱 .part＋ArkTS 终置（copy+unlink 先例）——落地为 staging 目录策略两档，矩阵验收覆盖公共目录收向 |
| 双实现漂移（ArkTS Staging 与 C++ staging 语义分叉） | 低 | §6.1 语义表为双实现单契约；两侧各自测试钉同值边界 |
| 行为漂移归因困难（切换即多变量） | 中 | 阶段 2/3 入站出站分步切；阶段间矩阵分向验收；开关可即时归位 |
| 出站 URI 源直读失败 | 低 | §5.4 兜底桥喂档（信用窗限界） |
| 429 限额对官方客户端互操作影响 | 低 | 64 连接远超正常互操作并发（官方客户端并行 upload＝文件数级，≤10） |
| SSL_VERIFY_PEER 升级档（BD4 官方形态）开启后第三方弱客户端不可达 | 低 | 弱客户端无证书呈现能力→握手即断不可达；**1.0 不开此档**（切换批平移现偏离 payload 指纹闸；矩阵绿后再评估升档，BD4） |

## 10. 验收总口径（问题 8，鸿蒙 1.0 发版唯一门槛）

**真机对官方 LocalSend 客户端互传全绿＋尾损停摆事件归零**：

1. 互传矩阵（官方 LocalSend 手机端↔AirLane 鸿蒙真机，双向）：
   - 大文件：≥1GiB 视频单发/单收（含公共下载目录与图库两收向）；
   - 长时：连续传输 ≥30min（多文件累积 ≥5GiB）零中断；
   - 多次：同矩阵重复 ≥20 轮零失败（含隔夜 72h 挂机稳定性观察）；
   - 并发：≥3 设备同时向本机发送＋本机同时群发 ≥3 设备；
   - 干扰项：传输中前后台切换/锁屏解锁/弱信号（远 AP）各 ≥5 轮；
   - PIN 族：开关两态（开→对 PIN 收向 200＋错 PIN 401 各 ≥5 轮；关→免 PIN 收向 ≥5 轮）＋60s 决策超时（浮卡不动 60s→403 到达＋ArkTS UI 收尾一致，≥5 轮——C++ 单源 403 与呈现面收口时序一致性专项观测）＋PIN remember 重试（记忆命中免弹直收，≥5 轮）；
   - 剪贴板收向：文本＋图片各 ≥3 轮全链写回（接收落盘→剪贴板 sink 写回→粘贴验证内容一致）；
2. 尾损停摆归零判据：全矩阵零 `upload_stalled`/零 `connection_lost`（非人为断连）/零 500 settle_error——出现任一即不通过；
3. 工程闸：LocalUnit 全绿＋C++ host 单测全绿＋assembleHap/SignHap 0 错；
4. 回退开关双向可用验证（阶段 4）；
5. 兼容面：macOS AirLane↔鸿蒙互传抽测各一轮（跨端协议一致性）；鸿蒙↔Windows AirLane 互传各 1 轮（双端收发一致性）。

## 11. 实施任务拆解草案（问题 9，粗粒度——writing-plans 细化基准）

| # | 任务 | 落点 | 依赖 |
|---|---|---|---|
| 0 | 命名入宪（airlanetrans/跑道、TransportBridge 系名入 NAMING.md） | docs/NAMING.md | — |
| 1 | vendored OpenSSL 扩档 libssl.a 双 abi＋README 回写 | cpp/third_party/openssl | — |
| 2 | trans_core 纯逻辑（framer/staging/limits/event_queue）＋host 单测 | cpp/transport/trans_core | — |
| 3 | NAPI 壳（TSF 队列＋控制面方法＋d.ts）＋TransportBridge 纯接口＋FakeTransportBridge | cpp/transport/napi_glue.cpp、ets/netstack/TransportBridge.ets | 2 |
| 4 | trans_net（listener/session/outbound/keepalive＋NetSyscall 接口化注入面，§8.1）＋.so 成链 | cpp/transport/trans_net | 1、2、3 |
| 5 | TransportGlue（控制面路由粘合）＋LocalUnit 用例 | ets/netstack/TransportGlue.ets | 3 |
| 6 | 入站切换：AppHost serverStart 按 transportStack 键选装配＋NativeServerGlue | ets/ui/AppHost.ets、ets/netstack/ | 4、5 |
| 7 | 出站切换：executor 装配切桥＋读源归一＋兜底桥喂（含 chunkProvide 反压接线）＋**register 探测切换**（AppHost setRegisterProbe 注入闭包切底座 exchange 通用方法，§3.2——不后置，1.0 全解决口径） | ets/ui/AppHost.ets、ets/netstack/ | 6 |
| 8 | 真机矩阵验收＋尾损归零判定＋开关双向验证 | 真机 | 7 |
| 9 | 纯函数迁址批：HttpServerSubset 六符号迁 HttpWire（§6.1 迁址清单）＋ServerGate.test import 改指＋WebShareServer import 改指 | ets/netstack/HttpWire.ets、ets/netstack/HttpServerSubset.ets、ets/netstack/WebShareServer.ets、ets/test/ServerGate.test.ets | — |
| 10 | ExchangeOutcome 迁址：interface 迁 core/transfer/ExchangeOutcome.ets＋四方消费面 import 改指（TlsOutboundClient/EngineRuntime/AppHost/PocDiscovery） | ets/core/transfer/、ets/netstack/、ets/runtime/、ets/ui/、ets/pages/ | — |
| 11 | 拆除批：HttpServerSubset/TlsOutboundClient/ChunkedFraming/HttpResponseReader 及其 test 退役（§7.2 阶段 5——**迁址批 9/10 先行**）＋InboundUploadStream/Staging/DeviceStagingEnv 保用归 Web 分享域＋开关退役＋用例迁移 | ets/netstack/、ets/test/ | 8、9、10 |

席位适配（小Y·鸿蒙席）：C++ NDK 经验已有（cert_issuer 批先例——napi async_work/OpenSSL 链接/双 abi 构建全链走通）；新面为 POSIX socket 线程模型＋OpenSSL TLS 会话（libssl）＋TSF 事件队列，任务 2-4 需 C++ 多线程评审侧重（线程安全/生命周期/停机序）；任务 5-7 为 ArkTS 域，既有编排经验直接复用。拆解粒度与 TDD 红绿序归 writing-plans 批出。

## 12. 决策点汇总（呈 BOSS 拍板）

| # | 议题 | 推荐 | 出处 |
|---|---|---|---|
| BD1 | 下沉边界：数据面全下沉（入站＋出站）＋控制面留 ArkTS | **全数据面下沉**（字节零过 NAPI；控制语义复用 host 可测面） | §3.1-3.3 |
| BD2 | 落盘位置：C++ fd 直写（甲）vs ArkTS 落盘（乙） | **甲**（跨层拷贝＋ArkTS 循环依赖双论证；乙仅作降级逃生档） | §3.4 |
| BD3 | .so 形态：独立 airlanetrans vs 并入 airlanecert | **独立**（域生命周期/评审面分立；CMake 同树双目标） | §4.1 |
| BD4 | 服务端客户端证书档：平移现偏离（payload 指纹闸）vs 升级官方事实标准（强制呈现＋免链校验＋指纹比对 403） | **底座双档能力齐备，切换批先平移（归因零漂移），矩阵绿后评估开官方档**（OpenSSL 可达官方形态；第三方弱客户端兼容风险入表） | §3.1、§6.1、风险表 |
| BD5 | 替换策略：直接切换＋回退开关 vs 影子模式 | **直接切换＋开关**（同端口双栈互斥，影子无对照价值） | §7.1 |
| BD6 | 出站读源：native fd 直读＋URI 兜底桥喂 | **主档直读＋兜底桥喂**（吞吐与兼容双全） | §5.4 |
| BD7 | 线程模型：acceptor＋会话线程＋出站池 vs 单线程事件循环（epoll） | **线程池模型**（代码直白性/评审面/单 HAP 线程预算宽松；epoll 单循环复杂度不值） | §4.2 |
| BD8 | 回退开关与旧路拆除时机 | **矩阵全绿即拆，1.0 不带 netstack 逃生路径**（病灶路非真逃生；逃生=AGC 热修）；若裁带逃生则开关随 1.0 出 | §7.3 |
| BD9 | 发现层（UDP 组播）下沉 | **不随本批下沉**（无病症：短报文周期自愈＋加组 EINVAL 已解）；桥契约预留方法位 | §3.5 |

（完；本稿为纯设计文档，不含实现代码；协议事实源为 ai-spec/protocol.md，与规范冲突时以规范为准并回写；五强对标为语义级参考，锚点表述不构成代码来源；v2 评审闭环修复版——五 P1＋十四 P2 全采纳回写完毕，评审-修复闭环达成，实施走 writing-plans 链路。）
