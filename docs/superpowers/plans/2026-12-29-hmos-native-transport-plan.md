# AirLane 鸿蒙传输底座 C++ 下沉（B 案）实施计划

日期：2026-12-29 ｜ 状态：v2 评审闭环修复版（初版确认后经评审，七 Important＋十一 Minor 全采纳修复回写；评审-修复闭环达成，BOSS 定稿后派工）
归属：鸿蒙域（HarmonyOS 7 客户端传输底座）
上位稿（单源）：`docs/superpowers/specs/2026-12-29-hmos-native-transport-design.md`（484 行 v2 评审闭环定稿）——本计划为其 §11 任务 0-11 草案的 TDD 细化，语义冲突一律以设计稿为准
执行席位：小Y（Windows 开发机＋DevEco Studio 26＋HarmonyOS 7 模拟器＋鸿蒙真机；C++ NDK 工程经验=cert_issuer 先例——napi async_work/OpenSSL 链接/双 abi 构建全链走通）
产出形态：`libairlanetrans.so`（C++ 传输底座，POSIX socket＋vendored OpenSSL TLS，ArkTS 协议编排层保留），真机互传矩阵全绿＋尾损停摆归零，旧 netstack 传输路拆除

## 1. 单源与基线（Consumes）

1. **单源设计稿**：`2026-12-29-hmos-native-transport-design.md` v2 定稿（已合流 main c4a7013）。语义表 §6.1、桥契约 §5、限额表 §4.3、验收总口径 §10 为施工唯一依据；本计划只做任务化细化，不引入新语义。
2. **基线锚定**：鸿蒙三线整合先行合流 main——`bugfix/hmos-ui-immersive-glass-refresh@a414a6e`（基线线）＋`bugfix/hmos-upload-failfast@18321bf`＋`bugfix/hmos-gallery-savebutton@9147bf3`。本计划全部 file:line 锚=设计稿同口径（a414a6e＋在途线头——标注「在途」的锚取对应线头提交）；**合流后首件动作=按符号名全量复核锚，漂移回写**（本计划与设计稿同步对齐合流态）；开工前置条件=合流完成＋下述基数实测落档＋**小Y 真机在位与 hdc 连通核实**——真机暂缺则矩阵行标「待真机就位补」，模拟器先行开放工面（任务 4 真机错误码回归与阶段 2-4 真机面随真机就位补跑，host/模拟器面排程不空转）。
3. **host 用例基数**：合流后以 `hvigorw test` 实测核数为准（量级：a414a6e 线 621＋18321bf 线＋5＋9147bf3 线＋5＋整合新增，如实核）。本计划全文以**「合流基数」**指代该实测值；每任务验收口径统一为「合流基数＋本任务新增全绿，零回退」。
4. **re-评审 P2 三处残余**：设计稿三处笔误随任务 0 修正（详见任务 0 落点）——修正合流后的设计稿文件本体。
5. **协议事实源**：`ai-spec/protocol.md`，冲突以规范为准并回写。

## 2. 验证命令口径（全任务统一，DevEco 路径按开发机实装代入）

| 面 | 命令 | 判定 |
|---|---|---|
| ArkTS host 单测（LocalUnit） | `cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' test --mode module -p product=default` | 全绿＋用例计数=合流基数＋本任务新增，零回退（运行前置=模拟器在线或真机 hdc 连通） |
| C++ 纯逻辑单测（host） | `cmake -S harmonyos/entry/src/main/cpp/transport -B harmonyos/entry/src/main/cpp/transport/build-host -DTRANSPORT_HOST_TESTS=ON -DCMAKE_BUILD_TYPE=Debug -G Ninja -DCMAKE_C_COMPILER='<DevEco>/sdk/default/openharmony/native/llvm/bin/clang' -DCMAKE_CXX_COMPILER='<DevEco>/sdk/default/openharmony/native/llvm/bin/clang++' && cmake --build harmonyos/entry/src/main/cpp/transport/build-host && ctest --test-dir harmonyos/entry/src/main/cpp/transport/build-host --output-on-failure` | ctest 100% pass（build-host 为构建产物目录，不入库；工具链与 openssl README 复现命令同源——`<NDK>`=`<DevEco>/sdk/default/openharmony/native`，DevEco 路径按开发机实装代入） |
| ASan 收口轮（阶段 1 收口前置） | 同 C++ host 单测命令形态：构建目录改 `build-host-asan`，追加 `-DCMAKE_C_FLAGS='-fsanitize=address -fno-omit-frame-pointer' -DCMAKE_CXX_FLAGS='-fsanitize=address -fno-omit-frame-pointer'` | ctest 100% pass 且零 address 报告（build-host-asan 同为构建产物目录，不入库） |
| NDK 构建 | `cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' assembleHap --mode module -p product=default` | 0 错（SignHap 无签名跳过属预期——模拟器装机免签名） |
| 模拟器冒烟 | DevEco 模拟器装 HAP＋hdc log 观察 | 冒烟动作完成＋零崩溃＋零 `serverFatal` |
| 真机矩阵 | hdc 装机＋对端官方 LocalSend 客户端（手机）执行 §6 节点表轮次 | 矩阵行全绿＋尾损判据归零 |

C++ host 单测形态按设计稿 §8.1：CMake 测试目标 `airlanetrans_tests`（host 工具链编译 trans_core＋trans_net 逻辑层，注入式文件/摘要/syscall 假件），`ctest` 运行于开发机。ASan 收口轮（上表末行）=阶段 1 收口前置动作——任务 2/4 host 用例累计后以 `-fsanitize=address` 全量复跑一轮，内存面零报告才进阶段 2（设计稿 §9「TSF 生命周期/线程安全缺陷」风险行缓解口径）。

## 3. 总体战术与红线

### 3.1 战术总纲（host 可测面先行）

```
纯逻辑静态库＋接口化 mock（任务 2/4：host ctest 可测）
  → NAPI 壳＋纯接口＋fake（任务 3：契约面先钉）
  → 装配切换（任务 5-7：glue 全流 LocalUnit 直测 → 真机分向切换）
  → 矩阵验收（任务 8：全矩阵＋尾损归零）
  → 迁址批（任务 9/10：零语义搬符号，import 零悬空）
  → 拆除批（任务 11：退役旧件，用例等价平移）
```

TDD 红绿法定义：每个逻辑面先写用例（C++ 侧断言失败/编译失败=红；ArkTS 侧 LocalUnit 断言失败=红），再实现至全绿（绿）；既有面改动的等价性证明=改动前后用例计数与断言语义不变（迁址批专用口径）。

### 3.2 红线（全任务恒置）

1. **PIN 零外露**：PIN 值不入任何日志/事件/方法参数——C++ 侧仅 `request` 事件 `submittedPin` 字段供给（raw query 提取语义平移），`updatePinGate` 收窄为 `enabled` 布尔；401 判定责任单源留 ArkTS 安全门（设计稿 §6.4）。
2. **安全核心硬锚语义平移不改**：register 指纹闸 403 fail-closed（`HttpServerSubset.ets:799-810` 语义）；prepare-upload 判序 400/403/401（403 指纹空先于 401 PIN，`servePrepareUpload :835-882`）；upload token 闸＋元数据闸＋文件名门卫前置；60s 决策超时单源；私钥缓冲 `OPENSSL_cleanse` 卫生承袭。
3. **合流基数零回退**：既有 LocalUnit 用例零删除零改断言；退役面用例按设计稿 §8.2 等价平移（ArkTS 退役→C++ host 单测/glue 用例顶上，计数不减）。
4. **编译闸**：commit 前 LocalUnit＋ctest＋assembleHap 三闸全过；Windows 域面（本计划不触碰）不受波及。
5. **分支纪律**：每任务自合流后 main 拉独立分支（命名见各任务），推 Gitee 回执，协调席评审合流；本计划文档线 `doc/hmos-native-transport-plan` 随计划定稿合流。
6. **最终形态纪律**：代码/注释/commit 零过程词；退役件删除后全仓 grep 零残留。

## 4. 任务依赖图

```
0 命名入宪＋设计稿 P2 修正
├─→ 1 OpenSSL libssl 扩档 ──────────────────────┐
├─→ 2 trans_core＋host 单测 ──┬──→ 3 NAPI 壳＋接口＋fake ──┐
│                             └───────────────────────────┤
│                                                        ↓
│                     4 trans_net＋.so 成链（依赖 1、2、3）
│                                                        │
│                                                        ├──→ 6 入站切换 ←─ 5 TransportGlue ←─ 3
│                                                        │        │
│                                                        │        ↓
│                                                        └──→ 7 出站切换
│                                                                 ↓
9 迁址批（HttpWire 六符号）──┐                                8 真机矩阵验收
10 ExchangeOutcome 迁址 ─────┼──→ 11 拆除批 ←──────────────── 8
```

依赖序说明：任务 4 依赖任务 1、2、3（napi_glue.cpp 壳为任务 3 产出，方法体真实现落任务 4；合流序 3 先于 4）；任务 9/10 迁址批与切换批（2-7）逻辑独立、可穿插执行（推荐排程见决策点 D3），硬约束仅为**先行于任务 11**；任务 8 为任务 11 的硬前置（矩阵全绿=拆除令前置条件）。

## 5. 任务细化（任务 0-11）

### 任务 0：命名入宪＋设计稿 P2 三处修正

- **目标**：`airlanetrans`（跑道）与 TransportBridge 系命名入 NAMING.md 宪章（先入宪后用码）；设计稿三处 P2 笔误修正归档。
- **分支**：`doc/hmos-trans-naming`
- **落点文件**：
  - `docs/NAMING.md`——新增「鸿蒙域传输底座命名（NDK C++ 传输底座）」一节（落「鸿蒙域证书签发命名」节后、「使用规则」节前），登记：`airlanetrans`（napi 模块名，`libairlanetrans.so`，品牌前缀+能力词，航空隐喻「跑道」仅文档层）、`airlanetrans_core.a`（host 可编纯逻辑静态库）、`airlanetrans_tests`（ctest 目标）、`TransportBridge`（纯接口）、`TransportBridgeFFI`（FFI 壳，全仓唯一 `libairlanetrans.so` import 落点）、`TransportGlue`（路由粘合）、`NativeServerGlue`（入站装配件）、`FakeTransportBridge`（测试 fake）、`NetSyscall`（syscall 注入接口）、`test_runner`（LocalUnit 错误码回归导出面）、`types/libairlanetrans/`（d.ts 契约目录）——表格形态对齐 airlanecert 节先例。
  - `docs/superpowers/specs/2026-12-29-hmos-native-transport-design.md`——三处修正：
    1. §6.1 语义表 ExchangeOutcome 行现状锚 `TlsOutboundClient.ets:89（interface 定义）`→`TlsOutboundClient.ets:177（interface 定义）`；
    2. §6.1 ExchangeOutcome 迁址段四方锚 `TlsOutboundClient.ets:89 … AppHost.ets:66 …`→`TlsOutboundClient.ets:177（定义迁出后自身 import）、EngineRuntime.ets:48、AppHost.ets:77、PocDiscovery.ets:14`；
    3. §6.1 语义表「断连终态」行与迁址清单 connectionLostNeedsFailure 行的「四守卫判定」措辞→「三条件判定」（`!uploadSettled && uploadSessionId !== '' && sessionPresent`，`HttpServerSubset.ets:227-230` 实现口径；「四守卫」专指 `uploadStallFailFastDue`，勿混用）。
- **TDD 红绿序**：纯文档任务免红绿；验收=人工核对修正后锚与 a414a6e 实测行号一致。
- **验收命令**：`grep -n 'AppHost.ets:77\|TlsOutboundClient.ets:177\|三条件判定' docs/superpowers/specs/2026-12-29-hmos-native-transport-design.md`（三模式各至少一处命中）；NAMING.md 新节条目齐。
- **依赖序**：无（首任务）。
- **席位可验面**：纯文档，任意席位。

### 任务 1：vendored OpenSSL 扩档 libssl.a 双 abi

- **目标**：`third_party/openssl/lib/<abi>/libssl.a` 归档就位（TLS 会话依赖），来源 pin 与 Configure 基线与既有 libcrypto.a 完全同源（`no-shared no-tests no-apps no-docs no-comp no-zlib` 本就产出 libssl.a），纯归档面扩展，上游零修改。
- **分支**：`feature/hmos-openssl-libssl`
- **落点文件**：
  - `harmonyos/entry/src/main/cpp/third_party/openssl/lib/arm64-v8a/libssl.a`（新增）
  - `harmonyos/entry/src/main/cpp/third_party/openssl/lib/x86_64/libssl.a`（新增）
  - `harmonyos/entry/src/main/cpp/third_party/openssl/README.md`（归档表/字节数/sha256 回写；x86_64 libdir 形态差异坑照既有归档注记）
- **TDD 红绿序**：归档面任务；「红」=链接消费前符号缺失即验收失败，「绿」=下述符号抽查在档。
- **验收命令**：`shasum -a 256 lib/*/libssl.a` 与 README 回写值一致；`'<DevEco>/sdk/default/openharmony/native/llvm/bin/llvm-nm' --defined-only lib/arm64-v8a/libssl.a | grep -c 'SSL_CTX_new\|SSL_accept\|SSL_connect\|SSL_set_fd'` ≥4（x86_64 同口径）；既有 libcrypto.a sha256 复核不变（零再构建佐证）。
- **依赖序**：无（与任务 2 并行）。
- **席位可验面**：小Y Windows 开发机执行 Configure 交叉编译（README 复现命令，cert_issuer 先例同链路）；产物即时核验，无设备依赖。

### 任务 2：trans_core 纯逻辑＋host 单测

- **目标**：传输底座纯逻辑层成件——HTTP 帧解析（双向）、staging 落盘语义、事件队列、限额常量单源；零 NAPI、零 OHOS 专有头、零真 OpenSSL 依赖（文件/摘要经注入接口），host 工具链可编译可测。
- **分支**：`feature/hmos-trans-core`
- **落点文件**（`harmonyos/entry/src/main/cpp/transport/`）：
  - `trans_core/limits.h`——设计稿 §4.3 限额表全值单源（并发连接 64/活跃 upload 8/body 1GiB/BufWriter 512KiB×16 块/停摆 15s/空闲 300s＋60s 扫描/keepalive 60s-10s-3/控制面头区 30s/控制面 body 逐块 30s/connect 8s/prepare 响应 70s/低内存档聚合 8 块）；
  - `trans_core/http_framer.{h,cpp}`——请求帧（请求行/headers/CL 定长/chunked 增量状态机：相位/行续接/CRLF 匹配/终止符归 body/malformed fail-closed/上限守卫）＋响应帧收拢（CL/chunked 双框＋malformed fail-closed）双向一体（chunked 状态机共用）；CL 共存优先序（chunked 优先 CL 忽略，防 smuggling）；
  - `trans_core/staging.{h,cpp}`——`.part` fd 直写（BufWriter 512KiB/16 块聚合超限同步 flush）/fsync/OpenSSL EVP 增量 SHA-256（经 Digest 注入接口）/比对不符不删仅标记/冲突改名「stem (N).ext」＋10000 探测上限/rename(2) 拒绝窗（EXDEV/EACCES）回退 copy+unlink/残件清理/空块跳写保完成判定/短读守卫/超定长拒收——设计稿 §6.1 语义表逐行平移；文件面经 StagingFileIO 注入接口（host mock 假件）；
  - `trans_core/event_queue.{h,cpp}`——TSF 投递前的事件多路复用队列：request 上限 256（投满背压标记供 acceptor 消费）/进度可合并 256 满丢旧（快照语义）/日志 64 满丢/终态与错误必达分级同队计数；
  - `trans_core/digest_if.h`＋`trans_core/file_io_if.h`——摘要与文件注入契约（host 假件/设备真实现两态）；
  - `CMakeLists.txt`——`airlanetrans_core` STATIC 目标；`if(TRANSPORT_HOST_TESTS)` 分支产出 `airlanetrans_tests`（tests 源＋极简断言 harness，决策点 D1）；
  - `tests/`——`test_http_framer.cpp`（chunked 相位矩阵/跨包续接/malformed/上限边界——语义对齐既有 ChunkedFraming.test＋HttpResponseReader.test 的 22＋用例，计数 ≥40）、`test_staging.cpp`（.part 生命周期/sha256 比对两态/冲突改名序列/残件/短读/拒收边界，≥25）、`test_event_queue.cpp`（必达不丢/可合并丢旧/容量上限/背压标记，≥12）、`test_limits.cpp`（限额常量钉值，≥10）。
- **TDD 红绿序**：先建 CMakeLists＋全部 tests 源（空实现下编译失败=红）→逐件实现至 ctest 100%（绿）。
- **验收命令**：§2 口径 ctest 全绿（用例总量 ≥87）＋LocalUnit 全绿（合流基数零回退——本任务不动 ArkTS 面）＋assembleHap 0 错（trans_core 尚未挂入 NDK 目标，验证既有链路不破即可）。
- **依赖序**：无（与任务 1 并行；任务 3/4 的前置）。
- **席位可验面**：小Y Windows 开发机 host 编译＋ctest，无设备依赖；OpenSSL 摘要真实现归任务 4 设备面。

### 任务 3：NAPI 壳＋TransportBridge 纯接口＋FakeTransportBridge

- **目标**：桥契约面成件——napi 模块 `libairlanetrans.so` 壳（TSF 事件队列＋控制面方法导出）、ArkTS 侧纯接口与 fake，host 可测的契约钉死层。
- **分支**：`feature/hmos-trans-napi`
- **落点文件**：
  - `harmonyos/entry/src/main/cpp/transport/napi_glue.cpp`——napi 模块注册＋`onEvent` 注册制（单 TSF，全事件 NonBlocking 投递）＋设计稿 §5.3 方法表全 14 方法导出——12 实义方法（startServer/stopServer/respondControl/registerSession/cancelSession/updatePinGate/exchange/exchangeUpload/exchangeUploadChunked/chunkProvide/cancelExchange/setDebugLog）＋`discoveryAnnounce`/`discoveryRecv` 两占位方法（BD9 预留方法位：最小占位签名导出、调用即 reject，签名细形留待发现层批定稿时扩定）；request 事件 `bodyText` 64KB 限幅判定落点钉本件事件构造面（超限正文留 staging 临时文件、事件改携 `bodyTextFile`＋`bodyTruncated`——设计稿 §5.1；本任务桩态钉构造分支，真数据流接线归任务 4）；此任务内 trans_net 未接线，方法体接 trans_core 事件队列与桩态（startServer 立即 reject 属桩语义，设备面接线归任务 4）；
  - `harmonyos/entry/src/main/cpp/CMakeLists.txt`——增 `airlanetrans` SHARED 目标（napi_glue.cpp＋trans_core 静态链；libssl 链入位归任务 4），对齐 airlanecert 双目标树；
  - `harmonyos/entry/src/main/cpp/types/libairlanetrans/{Index.d.ts,oh-package.json5}`——按 §5.2 事件表（log/request/uploadProgress/uploadSettled/sessionIdleTimeout/decisionTimeout/outboundOutcome/exchangeFlowCredit/serverFatal 九类字段全量）＋§5.3 方法表 14 方法声明（12 实义＋2 BD9 占位，占位形态与 napi_glue 同口径）；oh-package 依赖登记照 libairlanecert 先例；
  - `harmonyos/entry/src/main/ets/netstack/TransportBridge.ets`——纯接口（零 kit import，host 可 import）：事件类型联合＋方法签名＋配置形态；
  - `harmonyos/entry/src/main/ets/netstack/FakeTransportBridge.ets`——implements TransportBridge 的脚本化 fake（事件序列注入/调用记录断言面），零 kit import；
  - `harmonyos/entry/src/test/TransportBridge.test.ets`——接口形态与 fake 行为用例（事件九类字段完备性/方法参数透传/fake 调用记录序，≥15）。
- **TDD 红绿序**：先写 TransportBridge.test.ets（红）→接口＋fake 实现（绿）→napi_glue.cpp＋d.ts 落地→assembleHap 0 错。
- **验收命令**：LocalUnit 全绿（合流基数＋新增 ≥15）＋assembleHap 0 错＋模拟器载入冒烟（HAP 装入后 `libairlanetrans.so` import 不抛、`onEvent` 注册可调、`setDebugLog(true)` 往返一次收 log 事件——桩态即验载入与 TSF 通路）。
- **依赖序**：任务 2。
- **席位可验面**：开发机 LocalUnit＋模拟器载入冒烟；真机免（此任务无 socket 面）。

### 任务 4：trans_net＋NetSyscall 接口化＋.so 成链

- **目标**：设备面成件——POSIX socket＋OpenSSL TLS 会话＋线程模型落地；syscall 与 SSL 调用面接口化注入，控制逻辑 host 可测；`airlanetrans.so` 全链成件（阶段 1 收口）。
- **分支**：`feature/hmos-trans-net`
- **落点文件**（`harmonyos/entry/src/main/cpp/transport/trans_net/`）：
  - `net_syscall.h`——socket/bind/listen/accept/connect/read/write/close/setsockopt/poll 注入契约（host mock/设备真实现两态）；
  - `posix_syscalls.cpp`——真实现件（**不进 host 测试目标**）；
  - `tls_engine.h`——SSL 调用面注入契约（SSL_CTX 构造/握手/读写/peer 证书 DER SHA-256 摘要——E2 单档 `SSL_VERIFY_NONE`＋握手后自比语义的设备实现归此件接口；host mock 驱动逻辑分支）——设计稿 §8.1 NetSyscall 接口化口径在 SSL 面的同构推广（计划细化条款）；
  - `listener.{h,cpp}`——acceptor 线程：阻塞 accept＋三分类容错（瞬态重试/资源指数退避 100ms 起封顶 10s/致命判死→serverFatal）＋连接限额 64（超限回 429 关连接）＋request 背压暂停/恢复 accept；
  - `session.{h,cpp}`——会话线程（池化，上限 64）：poll 驱动 http_framer→staging 接线；15s 停摆判定（poll 超时＋定长未收满→写回 500 upload_stalled＋关连接；写失败→connection_lost 族）；300s 空闲锚（feed/写盘推进刷新）＋idle 回收线程归本件（60s 周期扫描会话表→超时摘表＋`sessionIdleTimeout` 事件，设计稿 §4.2 idle 回收线程×1——test_session 空闲 300s 边界用例对应）；控制面头区 30s/body 逐块 30s 超时；upload 响应直写（uploadFailureNotice 映射平移）；settled 置位先于写回幂等序；对端先闭 EPIPE 静默容错；
  - `outbound.{h,cpp}`——出站 exchange 线程（有界池 ≤4）：connect（8s）→TLS 握手→指纹自比（失配即终态不发送）→请求发送（文本一次性/上传定长头＋fd `pread` 精确尺寸读）→响应收拢→outcome 事件；端口候选循环由 ArkTS 编排逐次发起（C++ 单 exchange 语义）；prepare 响应超时 70s；兜底桥喂档信用窗（2×1MiB）＋`exchangeFlowCredit` 事件；
  - `keepalive.h`——SO_KEEPALIVE 参数钉值（idle 60s/interval 10s/count 3）；
  - `harmonyos/entry/src/main/cpp/transport/CMakeLists.txt`——`TRANSPORT_HOST_TESTS` 分支增 trans_net 逻辑源入 `airlanetrans_tests` 编译面（listener/session/outbound/keepalive.h/net_syscall.h/tls_engine.h；posix_syscalls.cpp 排除——真实现件不进 host 测试目标）＋test_listener/test_session/test_outbound/test_stop_sequence/test_decision 五件编入；
  - `harmonyos/entry/src/main/cpp/CMakeLists.txt`——airlanetrans 链入 `libssl.a`＋`libcrypto.a`（vendored 双 abi）；SIGPIPE 全局忽略（so 初始化时 `signal(SIGPIPE, SIG_IGN)`）；
  - `harmonyos/entry/src/main/cpp/transport/napi_glue.cpp`——方法体接真实现（startServer 起监听/stopServer 五步停止序列：停 acceptor→关活跃 fd→join 全线程→排空 TSF→释放）＋60s 决策定时器单源（prepare-upload 到达即启动 native 定时器，到点未回传=写回 403＋`decisionTimeout` 事件；respondControl 决策响应提前到达即取消；到点后迟到回传静默容错——设计稿 §5.3 注口径）＋request 事件 `bodyText` 64KB 限幅判定接真数据流（控制面 body 收拢后超限正文留 staging 临时文件、事件改携 `bodyTextFile`＋`bodyTruncated`——设计稿 §5.1）；
  - `harmonyos/entry/src/main/cpp/transport/tests/test_listener.cpp`（accept 三分类退避矩阵/限额 429/背压暂停恢复，≥15）、`test_session.cpp`（停摆 15s 边界/空闲 300s 边界/头区与 body 双超时/断连三条件终态/幂等序，≥20）、`test_outbound.cpp`（connect 超时/指纹失配终态/精确尺寸读短守卫/信用窗反压/取消退路，≥15）、`test_stop_sequence.cpp`（五步停止时序/TSF 排空送达，≥8）、`test_decision.cpp`（决策定时器边界：到期 403＋decisionTimeout 事件/提前回传取消/到点后迟到回传幂等——终态已回静默容错零二次写回/stopServer 中止在途定时器，≥5）——全部 NetSyscall/TlsEngine mock 驱动；
  - `harmonyos/entry/src/main/cpp/transport/napi_glue.cpp` 增 `test_runner` 导出（LocalUnit 错误码回归入口：errno 串化与分族矩阵真机执行面）。
- **TDD 红绿序**：先写四组 mock 用例（红）→listener/session/outbound/停止序列实现至 ctest 100%（绿）→posix_syscalls＋tls_engine OpenSSL 真实现＋.so 成链→模拟器起停冒烟→真机 `test_runner` 错误码回归。
- **验收命令**：ctest 全绿（host 用例总量 ≥87＋本任务 ≥63）＋LocalUnit 全绿＋assembleHap 0 错＋模拟器起停冒烟（startServer→log 事件到达→stopServer→二次 startServer 复活，往返一次零 serverFatal 零崩溃）＋真机错误码回归（`test_runner` 跑 errno 分族矩阵：EMFILE ulimit 压制观测/ECONNREFUSED/EPIPE 对端先闭/EACCES 公共目录，LocalUnit 用例形态断言）。
- **依赖序**：任务 1、2、3（napi_glue.cpp 壳为任务 3 产出，方法体真实现落本任务）。
- **席位可验面**：小Y Windows host ctest＋模拟器冒烟＋真机错误码回归；OpenSSL TLS 互操作面归模拟器/真机矩阵（阶段 2/3 覆盖）。**阶段 1 验收节点在此收口**（§6 节点表）。

### 任务 5：TransportGlue＋LocalUnit 用例

- **目标**：桥事件→现有路由语义的粘合层成件，控制面整条流程 host 直测（较现状净增可测面：现 HttpServerSubset serveRequest 控制流是 netstack 设备壳 host 不可实例）。
- **分支**：`feature/hmos-trans-glue`
- **落点文件**：
  - `harmonyos/entry/src/main/ets/netstack/TransportGlue.ets`——零 kit import：request 事件→五端点路由（指纹闸 403 fail-closed→PIN 门 401（submittedPin 消费，判定逻辑与判序零改动）→决策流（respondControl＋registerSession 回传；**fileName 门卫**——prepare 决策通过后、registerSession 回传前校验，`isSafeUploadFileName` 单源沿用（定义 `runtime/WebShareLogic.ets`，Web 分享域共用件不退役），不合法 fileName→回 400、不落盘不登记会话，设计稿 §6.4 upload 行门卫口径）→respondControl 响应）；uploadSettled→handler 六方法终态映射（completed/oversize/error×reason 族）；uploadProgress→onProgress（≥5% 步进与 99 钳归 C++，glue 直转）；sessionIdleTimeout→onFailed(session_idle_timeout)；decisionTimeout→onDeclined 入史 decision_timeout；outboundOutcome→OutboundExecutor 消费面（ExchangeOutcome 形态）；cancel 幂等；requestLogLine 日志行（脱敏在打点侧）。
  - `harmonyos/entry/src/test/TransportGlue.test.ets`——FakeTransportBridge 脚本化事件序列驱动（≥45）：request→respondControl/registerSession 调用序矩阵；prepare 判序 400/403/401 三态矩阵；register 指纹闸两态；uploadSettled 全 outcome×reason 映射（204/422/400/500 与 stalled/lost/settle_error 族）；settled 终态必达与幂等；cancel 幂等；uploadProgress 转发；idle/decision 超时终态。
- **TDD 红绿序**：先写 TransportGlue.test.ets（红）→glue 实现（绿）。
- **验收命令**：LocalUnit 全绿（合流基数＋新增 ≥45；含任务 3 的 ≥15）。
- **依赖序**：任务 3。
- **席位可验面**：纯 host 面，开发机 LocalUnit。

### 任务 6：入站切换

- **目标**：AppHost serverStart 装配按 `transportStack` 键双路选择（native=NativeServerGlue＋TransportBridgeFFI／netstack=存量 HttpServerSubset），引擎层零感知；阶段 2 收口。
- **分支**：`feature/hmos-trans-inbound-switch`
- **落点文件**：
  - `harmonyos/entry/src/main/ets/netstack/NativeServerGlue.ets`——TransportGlue＋TransportBridgeFFI 的 serverStart 装配件（对齐 HttpServerSubset 的 identity/handler/registry/pinGate/decisionResolver 注入面）；
  - `harmonyos/entry/src/main/ets/netstack/TransportBridgeFFI.ets`——implements TransportBridge 的 FFI 薄壳（全仓唯一 `libairlanetrans.so` import 落点，照 CertSignerFFI 先例）；
  - `harmonyos/entry/src/main/ets/ui/AppHost.ets`——serverStart 装配点（合流态 `:880-945`）按键选装配；存量路径原样保留（回退面）；
  - `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`——`:20` HttpServerSubset 类装配随本批切 TransportGlue/新底座（自检台入站诊断面）；
  - `harmonyos/entry/src/main/ets/store/SettingsStore.ets`——增键 `transportStack: 'native' | 'netstack'`，默认 `native`，设置页不露 UI（验证期工程件，改值走调试通道）；
  - `harmonyos/entry/src/test/`——装配选择与键读写用例（≥8）。
- **TDD 红绿序**：先写装配选择用例（红）→装配实现（绿）→模拟器收发冒烟→真机矩阵·收向。
- **验收命令**：LocalUnit 全绿（合流基数＋新增）＋模拟器收发冒烟（模拟器 HAP 起 native 栈收一个文件完整落盘）＋真机矩阵·收向子集全绿（§6 节点表阶段 2 行）＋开关回退验证（切 netstack 键后收向冒烟一轮可用）。
- **依赖序**：任务 4、5。
- **席位可验面**：小Y 真机（对端=手机官方 LocalSend 发向本机）；开发机 LocalUnit＋模拟器。

### 任务 7：出站切换

- **目标**：出站 executor 装配切桥＋读源归一＋兜底桥喂＋register 探测切换（§3.2 不后置条款）；阶段 3 收口。
- **分支**：`feature/hmos-trans-outbound-switch`
- **落点文件**：
  - `harmonyos/entry/src/main/ets/ui/AppHost.ets`——TlsOutboundClient 构造注入点（合流态 `:665-687`）双路选择（native=TransportBridgeFFI exchange/exchangeUpload 装配 executor）；出站数据源 `readChunk` 归一层（`file://` URI 经 `fileUri.FileUri(uri).path` 解析为真实路径，沙箱路径直用——停机坪网关先例）；`setRegisterProbe` 注入闭包（合流态 `:762-769`）切底座 `exchange` 通用方法（requestText=register 请求 JSON 拼装）；
  - `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`——`:14` TlsOutboundClient 装配随本批切新出站（自检台出站诊断面）；
  - `harmonyos/entry/src/main/ets/netstack/`——出站装配件（OutboundExecutor 形态对齐：exchangeUpload fd 直读主档＋exchangeUploadChunked 桥喂兜底档接线，chunkProvide 返参反压契约＋exchangeFlowCredit 续推接线）；
  - `harmonyos/entry/src/test/`——读源归一与反压接线用例（≥12）。
- **TDD 红绿序**：先写归一/反压用例（红）→装配实现（绿）→真机矩阵·发向。
- **验收命令**：LocalUnit 全绿（合流基数＋新增）＋真机矩阵·发向子集全绿（§6 节点表阶段 3 行，含 register 探测三消费面：手动添加/离线行重探/重扫补探测；含桥喂档一例：媒体库 URI 源直发）＋开关回退验证（切 netstack 键后发向冒烟一轮可用）。
- **依赖序**：任务 6。
- **席位可验面**：小Y 真机（本机发→对端手机官方 LocalSend/macOS AirLane 收）。

### 任务 8：真机矩阵验收＋尾损归零＋开关双向

- **目标**：设计稿 §10 验收总口径全量执行——鸿蒙 1.0 发版唯一门槛；阶段 4 收口。
- **分支**：验收执行任务（无码改动不设码分支；矩阵期发现缺陷走 `bugfix/hmos-trans-*` 独立线修复后矩阵重跑受影响行）。
- **落点文件**：无新增（缺陷修复除外）。
- **TDD 红绿序**：不适用（验收执行任务）；矩阵行=红绿判据本体。
- **验收命令与矩阵全量**（设计稿 §10 逐行落表）：

| 矩阵行 | 轮次/口径 | 判据 |
|---|---|---|
| 大文件双向 | ≥1GiB 视频单发/单收，公共下载目录＋图库两收向 | 全绿 |
| 长时 | 连续传输 ≥30min，多文件累积 ≥5GiB | 零中断 |
| 多次 | 同矩阵重复 ≥20 轮＋隔夜 72h 挂机 | 零失败 |
| 并发 | ≥3 设备同发本机＋本机群发 ≥3 设备 | 全绿 |
| 干扰 | 前后台切换/锁屏解锁/弱信号各 ≥5 轮 | 全绿 |
| PIN 族 | 开：对 PIN 200＋错 PIN 401 各 ≥5 轮；关：免 PIN ≥5 轮；60s 决策超时（浮卡不动→403 到达＋UI 收尾一致）≥5 轮；remember 记忆命中 ≥5 轮 | 全绿 |
| 剪贴板 | 文本＋图片各 ≥3 轮全链写回（落盘→sink→粘贴一致） | 全绿 |
| 尾损归零 | 全矩阵零 `upload_stalled`/零非人为 `connection_lost`/零 500 `settle_error` | 归零 |
| 工程闸 | LocalUnit 全绿＋ctest 全绿＋assembleHap/SignHap 0 错 | 全绿 |
| 开关双向 | native⇄netstack 双向切换后收/发冒烟各一轮可用 | 双向可用 |
| 兼容面 | macOS AirLane⇄鸿蒙互传抽测各一轮；鸿蒙⇄Windows AirLane 互传各一轮 | 全绿 |

- **依赖序**：任务 7。
- **席位可验面**：小Y 真机＋对端设备组（手机官方 LocalSend＋macOS AirLane（小M 侧配合）＋Windows AirLane（小T 侧配合））；72h 挂机段穿插迁址批（决策点 D3）。

### 任务 9：纯函数迁址批（HttpServerSubset 六符号→HttpWire）

- **目标**：拆除批前置物——HttpServerSubset 六个零 kit 依赖纯函数/interface 符号迁址 HttpWire.ets（HTTP 端点终端判定语义归位），消费面 import 改指零悬空；**零语义改动**（用例计数与断言不变=等价证明）。
- **分支**：`refactor/hmos-purefn-relocate`
- **落点文件**：
  - `harmonyos/entry/src/main/ets/netstack/HttpWire.ets`——迁入六符号：`awaitDecisionOutcome`（决策竞态单源）/`uploadFailureNotice`＋`UploadFailureNotice`（失败通知映射单源）/`sanitizeLogPath`/`requestLogLine`/`declinedReasonForAuthorization`；
  - `harmonyos/entry/src/main/ets/netstack/HttpServerSubset.ets`——六符号导出面收窄（迁出后自身改 import HttpWire；`INBOUND_SESSION_IDLE_TIMEOUT_SECS`/`inboundSessionExpired`/`connectionLostNeedsFailure` 三符号仍留待拆除批随类退役，对应 ServerGate 边界用例此时不动——退役与用例平移归任务 11）；
  - `harmonyos/entry/src/main/ets/netstack/WebShareServer.ets`——`:42` import 改指 HttpWire（awaitDecisionOutcome/uploadFailureNotice/UploadFailureNotice 三符号消费）；
  - `harmonyos/entry/src/test/ServerGate.test.ets`——import 改指（迁入 HttpWire 的六符号对应用例）。
- **TDD 红绿序**：迁址前 ServerGate.test 全绿落基线→迁址＋import 改指→同绿（用例计数零变化=红绿等价证明；断言零改动）。
- **验收命令**：LocalUnit 全绿（合流基数零回退）＋`grep -rn "from '.*HttpServerSubset'" harmonyos/entry/src/` 预期命中=AppHost.ets（类装配双路选择，netstack 回退路径保留至任务 11）＋PocDiscovery.ets 零命中（其 HttpServerSubset import 已随任务 6 装配切换消除——若命中即任务 6 切换缺陷回退，走 bugfix/hmos-trans-* 线修复，不计入本任务预期）＋ServerGate.test.ets（暂留三符号＋HttpWire 六符号 import 留档）；WebShareServer.ets 零命中（改指 HttpWire 完成）＋`grep -n "awaitDecisionOutcome\|uploadFailureNotice\|sanitizeLogPath\|requestLogLine\|declinedReasonForAuthorization" HttpWire.ets` 定义唯一。
- **依赖序**：无（逻辑独立；硬约束=先行于任务 11；推荐排程见 D3）。
- **席位可验面**：纯 host 面，开发机 LocalUnit。

### 任务 10：ExchangeOutcome 迁址

- **目标**：interface 迁独立件 `core/transfer/ExchangeOutcome.ets`（编排域类型，netstack 退役不牵连编排面 import），四方消费面改指。
- **分支**：`refactor/hmos-exchange-outcome-relocate`
- **落点文件**：
  - `harmonyos/entry/src/main/ets/core/transfer/ExchangeOutcome.ets`——interface 定义迁入（`ok/fingerprintHex/fingerprintMatches/statusCode/responseText/bodyText/errorText/timedOut` 字段原样）；
  - 四方 import 改指：`netstack/TlsOutboundClient.ets:177`（定义迁出后自身 import）、`runtime/EngineRuntime.ets:48`、`ui/AppHost.ets:77`、`pages/PocDiscovery.ets:14`。
- **TDD 红绿序**：迁址前相关 test 全绿落基线→迁址＋四方改指→同绿（零语义零断言改动）。
- **验收命令**：LocalUnit 全绿（零回退）＋`grep -rn "ExchangeOutcome" harmonyos/entry/src/main/ets/ | grep import`——import 落点四方全部指向 `core/transfer/ExchangeOutcome`，TlsOutboundClient 零再定义。
- **依赖序**：无（同任务 9 独立面；先行于任务 11）。
- **席位可验面**：纯 host 面，开发机 LocalUnit。

### 任务 11：拆除批（删除六件：四主件＋两 test 件）

- **目标**：旧 netstack 传输路退役（阶段 5 收口）——迁址零悬空前置核验后删除；保用件归位；开关退役；退役用例等价平移。
- **分支**：`refactor/hmos-netstack-teardown`
- **落点文件**：
  - 删除六件（四主件＋两 test 件）：`netstack/HttpServerSubset.ets`、`netstack/TlsOutboundClient.ets`、`netstack/ChunkedFraming.ets`、`netstack/HttpResponseReader.ets`＋`test/ChunkedFraming.test.ets`、`test/HttpResponseReader.test.ets`（两 test 件随主件退役——帧解析语义已平移至 test_http_framer）；`test/ServerGate.test.ets` 拆分留档不删（HttpWire 六符号用例保留、三符号用例退役，见下条）；
  - `test/ServerGate.test.ets` 用例面拆分：HttpWire 六符号用例保留（任务 9 import 已改指，文件留档）；`INBOUND_SESSION_IDLE_TIMEOUT_SECS`/`inboundSessionExpired`/`connectionLostNeedsFailure` 三符号用例退役——等价语义钉在任务 2/4 C++ host 单测（limits 钉值/idle 边界/断连三条件）；
  - `netstack/InboundUploadStream.ets`/`Staging.ets`/`DeviceStagingEnv.ets`——**保用**归 Web 分享域（ArkTS 版与 C++ 版双实现单契约=§6.1 语义表）；`test/InboundUploadStream.test.ets`/`test/Staging.test.ets` 随保用件保留（feed 串行链/空块跳写/超定长/进度步进闸等保用面用例零回退）；
  - `AppHost.ets`/`store/SettingsStore.ets`——netstack 装配路径与 `transportStack` 键退役（NativeServerGlue 唯一路）；
  - 退役用例计数快照→顶上新增对照清单（验收逐项勾对语义覆盖；「待定」=拆除批前置以实测计数落档）：

| 退役面（计数快照） | 顶上新增（对应计数） |
|---|---|
| `ChunkedFraming.test.ets` 全件 22 用例＋`HttpResponseReader.test.ets` 全件 16 用例（帧解析两件合计 38） | 任务 2 `test_http_framer` ≥40（请求/响应双向 chunked 相位矩阵/跨包续接/malformed fail-closed/上限守卫/响应收拢语义内含）＋`test_staging` ≥25（定长收尾/短读/超定长拒收边界） |
| `ServerGate.test.ets` 三符号相关用例（计数待定——拆除批前置实测快照落档） | 任务 4 `test_session` ≥20（idle 300s 边界/断连三条件/停摆判定）＋任务 2 `test_limits` 钉值＋任务 5 `TransportGlue.test` ≥45（控制面路由等价＋净增可测面） |

  停摆 fail-fast 判定面（uploadStallFailFastDue 四守卫＋probe 终态分族，随 HttpServerSubset 退役；用例计数并入 ServerGate 待定快照）→任务 4 `test_session` ≥20 内含；InboundUploadStream 保用面用例原地保留零平移。
- **TDD 红绿序**：前置核验（任务 9/10 grep 零悬空＋矩阵全绿记录在档）→删除→LocalUnit＋ctest＋assembleHap 三闸→真机冒烟。
- **验收命令**：LocalUnit 全绿（合流基数口径的等价平移核对——上表对照清单逐项勾对，退役用例数≤C++/glue 顶上新增数，计数不降）＋ctest 全绿＋assembleHap 0 错＋真机冒烟（收/发各一轮）＋全仓 grep 零残留（`grep -rn "HttpServerSubset\|TlsOutboundClient\|ChunkedFraming\|HttpResponseReader\|transportStack" harmonyos/entry/src/` 零命中——保用件 InboundUploadStream/Staging/DeviceStagingEnv 与 WebShareServer 不在词表内，改指后零命中天然成立；PocDiscovery 的 HttpServerSubset/TlsOutboundClient import 已随任务 6/7 装配切换消除，grep 零命中预期不破）。
- **依赖序**：任务 8（矩阵全绿＋BOSS 拆除令，决策点 D2）＋任务 9＋任务 10。
- **席位可验面**：小Y 真机冒烟；开发机三闸。

## 6. 五阶段验收节点表（对齐设计稿 §7.2/§10）

| 阶段节点 | 覆盖任务 | 验收口径（全过才进下阶段） | 席位 |
|---|---|---|---|
| 1 底座成件 | 0-4 | ctest 全绿（≥150 host 用例）；LocalUnit 全绿（合流基数零回退）；assembleHap 0 错；.so 载入冒烟（模拟器/真机 startServer⇄stopServer 往返＋零 serverFatal）；真机 errno 分族回归（test_runner）；ASan 收口轮全绿（§2 末行——`-fsanitize=address` 零报告） | 小Y |
| 2 入站切换 | 5-6 | LocalUnit 全绿（glue ≥45＋装配 ≥8 新增）；模拟器收发冒烟；真机·收向子集全绿：≥1GiB 单收（公共目录＋图库两收向）、多次 ≥5 轮、PIN 开关两态＋对/错 PIN 各 ≥3 轮＋60s 超时 ≥3 轮＋remember ≥3 轮、剪贴板文本＋图片各 ≥2 轮、干扰三项各 ≥2 轮；开关切 netstack 收向冒烟一轮可用 | 小Y＋手机端 |
| 3 出站切换 | 7 | LocalUnit 全绿；真机·发向子集全绿：≥1GiB 单发、长时 ≥15min 累积、多次 ≥5 轮、群发 ≥3 设备、register 探测三消费面（手动添加/离线重探/重扫补探测）、桥喂档 URI 源直发一例；开关切 netstack 发向冒烟一轮可用 | 小Y＋对端组 |
| 4 矩阵验收 | 8 | §10 全矩阵双向全绿（含 72h 挂机）；尾损停摆归零判据；工程闸三闸；开关双向；兼容面（macOS 抽测＋Windows 互传） | 小Y＋小M＋小T |
| 5 拆除 | 9-11 | 迁址批零悬空核验→拆除→LocalUnit 全绿（等价平移核对）＋assembleHap 0 错＋真机收/发冒烟各一轮＋全仓零残留 | 小Y |

**最终验收=真机互传矩阵全绿＋尾损停摆归零（§10 全口径）**——鸿蒙 1.0 发版唯一门槛。

## 7. 决策点（呈 BOSS 拍板，均带推荐）

| # | 议题 | 选项 | 推荐 |
|---|---|---|---|
| D1 | C++ host 单测 harness 形态 | a) 自写极简断言宏＋ctest（零外部依赖） b) vendored doctest/catch2（框架报告面全） | **a**——承袭仓零外部依赖纪律（macOS SwiftPM/harmonyos cpp 同口径）；用例量级（≤300）自写 harness 成本可控；b 引入 vendored 三方面与 airlanecert 零依赖形态冲突 |
| D2 | 拆除令裁决点 | a) 矩阵全绿即自动进拆除批 b) 矩阵全绿后呈 BOSS 拆除令一次再进（拆除不可逆＋BD8 已定档矩阵全绿即拆） | **b**——BD8 定档维持，但任务 11 动作不可逆且触发 main 合流授权面，呈令一次符合授权面红线；令下即拆不再二议 |
| D3 | 迁址批（任务 9/10）排程 | a) 穿插在任务 8 的 72h 挂机等待窗执行 b) 任务 8 完成后串行执行 | **a**——迁址纯 host 面零设备依赖，挂机窗产能利用；迁址批自任务 7 合流后 main 拉分支，AppHost.ets 与切换批无物理冲突 |

## 8. 执行席位分工与交接纪律

- **小Y（鸿蒙席，主力执行）**：任务 0-7、9-11 全码面＋阶段 1-3 验收；任务 8 矩阵执行与回执。C++ 面新知识点=POSIX 线程模型/TLS 会话/TSF（任务 2-4 需多线程评审侧重：线程安全/生命周期/停机序——设计稿 §11 席位适配）；ArkTS 面（任务 5-7）既有编排经验直接复用。
- **小M（macOS 席，配合）**：任务 8 兼容面 macOS AirLane⇄鸿蒙互传抽测对端；本计划文档线合流操作（协调席）。
- **小T（Windows 席，配合）**：任务 8 兼容面 Windows AirLane⇄鸿蒙互传对端。
- **交接纪律**：每任务派工提示词含任务目标/分支/落点/验收命令（本计划各任务节即单源）；回执提示词含分支名/完成态/验证证据（命令＋结果）/遗留点；推 Gitee 开发分支，协调席拉审合流。
- **合流序**：切换批（2-7）按依赖序逐任务合流；迁址批（9/10）在切换批后合流（D3 排程穿插执行时执行在前合流在后）；拆除批（11）最后合流。

## 9. 暂停与回退条款

1. **阶段间红灯**：任一阶段节点未全过不进下阶段；红灯项走 `bugfix/hmos-trans-*` 线修复，受影响矩阵行重跑。
2. **验证期回退**：真机未知问题即切 `transportStack=netstack` 归位排查（开关在阶段 4 完成前恒在）。
3. **降级逃生档（BD2 乙案）**：仅当 C++ 落盘在真机暴露系统性不可用问题时启用（概率低：cert_issuer 已实证 NDK 文件面可用）——启用须呈 BOSS 拍板，不静默降级。
4. **契约疑点**：施工中发现的语义歧义/设计稿冲突，停下上报协调席裁定，不擅改契约；协议事实冲突回写 ai-spec。
5. **发版形态**：矩阵全绿即拆旧路，1.0 不带 netstack 回退路径（BD8 定档；若 BOSS 裁定带逃生则开关随 1.0 出、拆除批后置——D2 呈令时一并裁决）。

（完；本计划为设计稿 §11 草案的 TDD 细化单源施工稿；任务 0-11 十二任务、五阶段验收节点、三决策点；v2 评审闭环修复版——七 Important＋十一 Minor 全采纳修复回写，评审-修复闭环达成，BOSS 定稿后派工实施。）
