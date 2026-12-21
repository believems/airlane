# AirLane 鸿蒙客户端阶段 3 核心收发批实施计划（最小可用产品）

日期：2026-12-21 ｜ 状态：评审闭环定稿+re-评审裁定回写（N1-N7，
2026-12-21）；前轮 2C+15I+15M 处置回写（编号落点可核度 C2/I8/M9，
其余编号无档——原始意见清单未入库、处置并入整体回写；15M 逐项去向
见「前轮评审 15 Minor 处置清单」节）+D7-D10 裁定甲，2026-12-21；
服务器会话生命周期钩子为最大骨架级改造）
分支：doc/hmos-phase3-plan（自 main b9cf7ff 拉出）｜ 执行席：鸿蒙施工席（Windows 开发机 + DevEco Studio 26 / HarmonyOS 7 模拟器；任务书自包含交付模式）
派工席位：协调席（本计划为「实施者无法独自做出的决策」集合，非代码转录）

## Header

- **Goal**：交付鸿蒙端最小可用产品——UI 骨架（A 稿 15 屏中的 8 核心屏+设置
  族二级屏+覆盖层组件族，emulator 渲染可验）+ 引擎装配/接线（host 单测
  可验：**服务器会话生命周期钩子（C1/C2 骨架级改造：即时放行与决策完成
  双路径机器登记+摘表终态容错）**、接收四档+决策注入（M5）/落盘/多选
  群发+队列 K=3 装配/取消分档（M6）/三态汇总/事件接线（三序号源→引擎
  级重编号）/401→PIN 记忆作废（remember 通道含本次 PIN 临时面）/会话
  超时清理（M4）/
  422 通知+摘表（M3）/M9 处置/历史与设备持久化（内存镜像）/通知三
  场景）。真机双向互传验收（上位稿 §10 阶段 3 口径）**明确挂起真机
  （挂起≠完成）**；当前可验验收面=host 单测全绿+构建闸+emulator 渲染
  清单。UI 骨架子集=任务书定档的 8 核心屏+设置族二级屏（对上位稿 §10
  「UI 骨架」的细化）；历史/设置屏本批交付最小形态，完整形态收口
  （设置全分组/揭示等价/i18n 全量键）归阶段 4。
- **Architecture**：架构 A 定档（纯 ArkTS 收编 App 进程，E1 已决）+类库
  优先。三段分层：**runtime/ 装配编排层**（逻辑，host 单测可验，零设备
  API 直依——依赖全部经注入，承袭阶段 2 core 纪律）、**store/ 与
  netstack/ 设备壳**（relationalStore/preferences/asset/notification/
  LiveViewKit 等设备 API 薄壳，运行挂模拟器/真机）、**ui/ 与 pages/
  ArkUI 层**（@ObservedV2 MVI：事件→静默 refresh→快照投影，B 稿 §5）。
  阶段 2 core/netstack/policy 接口全部消费不重写（约束 7/15 钉值不动）；
  既有交付面文件改动仅三处（任务 4 服务器接线含会话生命周期钩子
  onSessionEstablished+任务 5 出站进度回调/队列字段处置），任务 17 为
  netstack 新建转正件不动既有件。
- **Tech Stack**：ArkTS（Stage 模型，API 26）、ArkUI V2 状态
  （@ObservedV2/@Trace）、Navigation+Tabs（D1 决策推荐）、
  @ohos.data.relationalStore / @ohos.data.preferences /
  @ohos.security.asset、notificationManager+WantAgent / Live View Kit /
  backgroundTaskManager（DATA_TRANSFER）、hypium host 单测
  （`entry/src/test/` LocalUnit 形态，阶段 2 先例）、hvigorw CLI。零新增
  三方 ohpm 依赖（UI 组件全走系统能力与官方规范形态；若实施中发现需引
  库，停下上报协调席）。
- **Spec 路径**（单源，冲突以 spec 为准）：
  - `docs/superpowers/specs/2026-12-20-harmonyos-ui-design.md`（A 稿：15 屏逐屏规格/导航流/token 表/覆盖层/演示物剔除——UI 骨架单源）
  - `docs/superpowers/specs/2026-12-20-harmonyos-core-logic.md`（B 稿：模块/9 态/事件流/MVI 分层/PIN 语义/数据模型选型）
  - `docs/superpowers/specs/2026-12-11-harmonyos-client-research-design.md`（上位稿：§8 功能全集/§10 阶段 3 验收/§11 留裁决）
  - `docs/superpowers/plans/2026-12-21-hmos-phase2-protocol-engine.md`（阶段 2 计划：Constraint 15 两层序号/D1-D5 决策/验收口径）
  - 阶段 2 实际代码（main b9cf7ff `harmonyos/entry/src/main/ets/{core,netstack,policy}/`）——Consumes 签名的唯一事实源
  - `ai-spec/protocol.md`（协议事实源）、`docs/NAMING.md`（hmos 域命名宪章——新命名先入宪，任务 1 落地）
- **For agentic workers**：逻辑任务（2-7）持 test-driven-development 纪律
  （红绿法：先写失败测试、跑验失败、再最小实现、跑验过、commit——顺序
  不可跳）；UI 任务（1/8-16）验收=构建闸+emulator 装机渲染清单（每屏
  逐项走查回执），不写 host 单测；测试形态一律 hypium
  `describe/it/expect`；逐任务小步推进，每任务独立 commit。

## Global Constraints（逐行钉值，全部任务的硬边界）

1. **基线**：HarmonyOS 7、API 26 唯一基线不向下兼容
   （compatibleSdkVersion=26.0.1 已就位，不动）；bundleName
   `com.believems.hmos.airlane`（不动）；deviceType=`mobile`、
   version=`"2.2"`（承袭阶段 2 钉值，联调批实测定档）。
2. **类库优先**：ohpm 逐能力域检索后方可自研薄层；选型报备+许可入
   鸿蒙侧 NOTICE。本批 UI 域结论：通知/实况窗/长时任务/持久化/状态
   管理全走系统能力（B 稿 §9 选型表），零新增三方依赖即零 NOTICE 增补。
3. **PIN 永不入日志/UI 状态/事件/事件 payload/测试断言文本**（B 稿
   §8.1 扩面到 UI 域）：PIN 输入框掩码+值只进 AssetPinStore、出站重试
   本次临时面（任务 5 `SessionPinSlot`——runtime 私有内存构件非持久面，
   hold→重试会话出站拼装→settle 即 release 清除）与出站 `?pin=` 拼装
   （prepareUploadPath）——临时面同受本约束禁面辖制（不落日志/事件/UI
   状态/断言文本），值终点唯一为出站拼装；「已记住」状态与设备名可
   显示，值不可（A 稿 S09 安全口径）；测试用 `'pin-stub'` 占位。
4. **E2 指纹单档不降级（终态）**：出站必经 TlsOutboundClient 指纹自比
   断连；装配层不得绕过（不得经 @ohos.net.http 直发）；入站判序 403
   （指纹）先于 401（PIN）先于门卫（netstack routePrepareUploadSecurity
   单源，装配不改判序）；任何安全面降级显式呈报禁静默。
5. **AirSend GPL 只读零复制**：安卓 Kotlin 域 GPL-3.0；仅设计级语义
   参考；本仓 poc/ 自有 PoC 件可转正迁移（阶段 2 先例）；macOS
   AirLaneLocalization.swift 仅作 i18n 键表主源语义参考不复制代码结构。
6. **不碰 macos/windows 两域任何文件**；commit scope 一律 `hmos`
   （NAMING.md 增补随任务 1 的 hmos commit 走，阶段 2 先例）。
7. **Constraint 15 两层序号接线归本批（钉死）**：TransferMachine 会话内
   序号（lastSequence 自产）与 OutboundQueue 队列级序号（自产）**保留
   不动**（61 项保锚断言含序号单调）；EventHub 引擎级全局序号为**UI
   消费唯一序号源**。接线形态：TransferMachine/OutboundQueue 的
   onEvent 回调→runtime 层桥→`EventHub.emit(kind, payload)` 引擎级
   重编号；UI/快照消费一律 `acceptsEvent(lastSeen, event)` 乱序丢弃。
   禁止把会话级/队列级序号漏给 UI。
8. **状态机与队列钉值承袭**（阶段 2 Constraint 8/9 全数有效）：9 态+
   三不变量（终态必经 finish\*/进度 max clamp/终态后写入被拒）、
   `PROGRESS_THROTTLE_MS=100`、`INCOMING_DECISION_TIMEOUT_SECS=60`、
   `OUTBOUND_SESSION_LIMIT=3`、queued 取消零远端报文/inFlight 发
   `/cancel`、群发 401 failFast 不逐台弹窗、重试=新会话不复活终态、
   `file_not_found` 不可重试。
9. **M3-M6/M9 接线面为本批义务**（阶段 2 记档逐项消除，落点见任务
   3/4/5）：M3=upload 422 时 handler.onFailed 接线+同摘会话表
   （activeTokens/sessions 同删——终态一次性，防回收扫描二次触发）；
   M4=接受后未 upload 会话超时回收（钉值 `INBOUND_SESSION_IDLE_TIMEOUT_
   SECS=300`，超时=failed 终态，reason `'session_idle_timeout'`，无对端
   意志表达不入 cancelled）；M4/M3 摘表后对端迟到 cancel 等迟到回调一律
   静默容错——coordinator 六方法对未知/已终态 sessionId 为 no-op（任务
   3 钉死）；M5=AWAIT_DECISION 交互决策注入替换纯超时盲区（60s 决策
   超时唯一源=服务器侧 awaitDecisionOutcome，coordinator/UI 不自设第二
   超时）；M6=出站 inFlight 取消后的迟到失败结果映射 cancelled（非
   failed）；M9=enqueuedAtMs 处置（决策点 D3 裁定甲：删字段，startedAtMs
   同族无消费一并删除——两字段零断言依赖已核）。
10. **UI 形态单源=A 稿文字规格+token 表（D9 裁定甲）**：token 表
    （A 稿 §3：色彩/五档圆角/4/8vp 基数/字体层级/材质五档）；导航流
    （A 稿 §2：3 页签+二级页入栈+返回弹栈+全屏流后台不断流）；演示物
    剔除清单（A 稿 §1）严格执行——零演示种子/零模拟计时器；UI 文案
    零硬编码（$r 键引用，PoC 自检台除外）。原型
    （`hmos-prototype/index.html`，BOSS 已确认的评审介质）**不入仓**，
    不作为实施与验收的引用依据——与原型表述冲突处以 A 稿文字规格为准。
11. **一多断点**：本批以 sm（<600vp 手机竖屏）为验收基线；md/lg 分栏
    （A 稿 §9）不做（D1 导航选型为其预留，阶段 4 收口）；不硬套特殊屏。
12. **落盘目录（MVP 钉值）**：应用沙箱 `${filesDir}/Download/AirLane`
    （PoC 批目录写入验证（C 稿编号②）已定沙箱链路形态）；DocumentViewPicker+
    persistPermission 授权目录与媒体库分流归阶段 4（A 稿 §10 主链路，
    D6 决策点确认）。
13. **过程词禁令**：入库代码/注释/commit/页面文案零过程叙事（批次/
    原为/改为/曾/临时/占位待补），描述最终形态与设计理由；「自检台」
    入口为开发验证面常驻形态（非临时物）。
14. **挂起≠完成纪律**：真机挂起项专节所列验收未执行且如实标注；模拟器
    netstack 5 缺陷（PoC 批已档）承袭——**不为绕过模拟器缺陷改协议
    语义或砍安全档**；emulator 渲染验不含协议面结论。

## Review Focus（评审焦点：spec 隐含但任务测试最易漏的 5 类咬人面）

执行计划评审时逐条核以下输入/失败模式是否被 owning task 的测试钉死：

| # | 咬人输入/失败模式 | 期望行为 | 钉死的 owning task |
|---|---|---|---|
| R1 事件序号与 refresh 竞态 | 引擎级事件乱序到达（重编号前旧序号）；两次 refresh 迟到完成覆盖新快照 | UI 只认引擎级序号（acceptsEvent 严格大于）；refresh 收尾比对 hub.lastSequence()，迟到 refresh（快照序号<已应用序号）丢弃不覆盖 | 任务 2（快照合并）+任务 7（runtime refresh 守卫） |
| R2 决策与超时竞态（M4/M5） | 60s 决策超时与用户接受同 tick 到达；接受后对端长期不 upload；决策挂起期间同对端再发 prepare-upload（新会话）；422 终态/300s 回收摘表后对端迟到 cancel 或再回调 | 超时先到→declined 拒迟到接受（403 一次、不复活）；接受后 300s 无 upload→failed('session_idle_timeout') 摘表；并存会话各自独立 sessionId 决策互不串扰；摘表后迟到回调对未知/已终态会话一律 no-op（coordinator 容错+服务器摘表后才通知），同会话二次 onFailed 不抛 | 任务 3（决策流三路径+终态容错）+任务 4（超时/回收判定+摘表通知时序） |
| R3 取消终态映射与分档消费（M6） | inFlight 取消后 executor 迟到失败结果；queued 取消恰逢入窗（阶段 2 R4 定序承袭）；终态会话再取消 | 已发远端 cancel 的会话迟到 settle 一律映射 cancelled（failureCode 不外露为 failed）；CancelOutcome 二值互斥由 UI 正确分档回显（本地撤销/远端 cancel 两文案）；终态取消被拒 | 任务 5（M6 映射+二值消费）+任务 12（分档回显） |
| R4 401 流转与 PIN 安全 | 单台 401（记忆失效/未记）；群发 401；用户取消 PIN 弹窗/取消勾选「记住」提交；PIN 值路径 | 401→invalidateOnUnauthorized→（仅 PROMPT 策略）弹 PIN→提交按勾选决定（默认勾选=记住→savePin 持久记忆，重试取 PIN 经 PinStore；取消勾选=remember:false 不 savePin，本次 PIN 经 sessionPin 临时面随重试会话携带（loadPin 临时覆盖优先）——remember 通道+重试终态后临时面释放）+原 spec 重入队新会话；取消=记失败不入队；群发 failFast 该台直接记失败不弹窗；PIN 值全程不入日志/事件/UI 状态 | 任务 5（401 编排+remember 通道含临时面）+任务 9（PIN 对话框值流）+任务 17（pinPrompt UI 桥+loadPin 装配） |
| R5 终态入库与摘表时序+剪枝边界 | 会话 finish 终态瞬间快照请求（入库未落）；终态后迟到进度事件；历史查询与剪枝并发 | 入史先行后摘活跃表（history 内存镜像同步更新后才摘活跃机器），快照要么旧态要么含历史记录、不出现「既不在活跃也无历史」空洞；终态后迟到写入被状态机拒（不变量③）且 UI 丢弃；pruneRecent 只作用持久集不作用活跃视图 | 任务 3（入史时序）+任务 2（快照一致性）+任务 7（history 内存镜像时序+终态瞬间快照测试）+任务 6（剪枝边界） |

## File Structure

```
harmonyos/entry/src/main/ets/
├── runtime/                  装配编排层（逻辑 host 可测；零设备 API 直依，依赖全注入）
│   ├── Snapshot.ets          快照模型与合并纯函数（活跃传输/设备/历史/设置→AppSnapshot）
│   ├── ReceiveCoordinator.ets   接收策略生产实现（IncomingTransferHandler 实现+M5 决策流+beginSession 机器登记唯一入口+未知/终态会话容错）
│   ├── OutboundCoordinator.ets 出站编排（事件接线/进度驱动/401 作废+PIN 重试含 remember 通道与本次 PIN 临时面/M6 映射/三态批次/重试与 fileSources 传递/historyEntriesFromOutbound）
│   ├── HistoryRecorder.ets   终态→历史记录映射纯函数（入史编排单源）
│   └── EngineRuntime.ets     进程内单例总装配+事件流接线+history 内存镜像+动作面（getSnapshot/dispatch）
├── store/                    设备侧持久化壳（relationalStore/preferences/asset）
│   ├── StoreSchema.ets       建表 DDL/列名/行↔记录映射纯函数
│   ├── HistoryStore.ets      RDB 传输历史（HistoryRecorder 消费）
│   ├── PeerStore.ets         RDB 设备表（备注名/信任/收藏/手动设备持久面）
│   ├── SettingsStore.ets     preferences 设置快照（门卫档/通知开关/别名/语言）
│   └── AssetPinStore.ets     asset PIN 存储（PinStore 设备实现+本机接收 PIN）
├── netstack/                 集成层（承袭阶段 2；本批三处接线改造+三件 PoC 转正）
│   ├── HttpServerSubset.ets  Modify：M3 422 通知+摘表/M4 会话回收/M5 决策注入+会话生命周期钩子 onSessionEstablished（任务 4）
│   ├── TlsOutboundClient.ets Modify：出站进度回调注入（任务 5）
│   ├── NotifyGateway.ets     转正新建：通知三场景+授权引导（PocNotify 语义转正）
│   ├── LiveViewTracker.ets   转正新建：实况窗进度/终态卡（PocLiveView 语义转正）
│   └── BackgroundTaskGuard.ets  转正新建：DATA_TRANSFER 长时任务起停（PocBackgroundTask 转正）
├── ui/                       ArkUI 层
│   ├── AppModels.ets         @ObservedV2 根状态+快照投影 ViewObject
│   ├── theme/Token.ets       视觉 token 常量（A 稿 §3 色彩/圆角/间距/字体）
│   ├── components/           DeviceCard/TransferBadge/ProgressTrack/
│   │                         ReceiveConfirmSheet/PeerPinDialog/ConfirmDialog/
│   │                         RenameSheet/DevicePickerSheet/ToastHost/RejectBubble/
│   │                         SbCapsule（状态栏胶囊——数据源同 LiveViewTracker）
│   └── viewmodel/            各屏 ViewModel（dispatch→EngineRuntime/事件→refresh）
├── pages/                    屏（Index 主容器+核心 8 屏+设置族二级屏）
│   ├── Index.ets             主容器（Tabs 3 页签+Navigation 二级栈）
│   ├── HomePage.ets          S01 设备首页（tab=home）
│   ├── HistoryPage.ets       S02 历史（tab=history）
│   ├── SettingsPage.ets      S03 设置（tab=settings）
│   ├── ComposePage.ets       S04 发送·内容选择
│   ├── BatchPage.ets         S05 批次传输
│   ├── ReceiveProgressPage.ets  S06 接收进度
│   ├── DonePage.ets          S07 完成态
│   ├── DeviceDetailPage.ets  S08 设备详情
│   ├── PinSettingsPage.ets   S12 设置接收 PIN（D4 推荐归本批）
│   ├── TrustManagePage.ets   S09 信任与 PIN 管理（D4 推荐归本批）
│   └── PocDiscovery.ets      保留（真机验收载体；自检台入口=设置→关于组）
├── entryability/EntryAbility.ets   Modify：装配启动+onNewWant 回链分发（任务 17）
└──（core/ policy/ poc/ widget/ 全部不动——阶段 2 交付面零重写；poc/ 转正件删旧留壳按处置表）
```

测试落点统一 `harmonyos/entry/src/test/*.test.ets`（host 单测），
`List.test.ets` 逐任务追加注册。

### PoC 资产处置表（本批涉及件）

| PoC 模块 | 处置 | 衔接说明 |
|---|---|---|
| PocNotify | **语义转正**→netstack/NotifyGateway | 通知三场景（接收请求拉起/传输结果/常驻）+requestEnableNotification 授权链语义保留；设备 API 壳重写为生产形态（任务 17） |
| PocLiveView | **语义转正**→netstack/LiveViewTracker | PROGRESS 模板+100ms 节流再节流语义保留；数据源改 EngineRuntime 事件流（任务 17；运行挂真机） |
| PocBackgroundTask | **语义转正**→netstack/BackgroundTaskGuard | DATA_TRANSFER 起停语义保留；起停挂接传输事件（任务 17） |
| PocIdentity/PocCertIssuer | **保留**（预置证书联调形态） | IdentityVault 的 CertIssuer 注入实现——emulator 装配用；NDK OpenSSL FFI 生产签发挂真机批（阶段 2 D1 两步走承袭） |
| PocClipboard/PocQr/PocShare\*/PocScreenshotWatcher/PocFormAbility/PocPlainHttpServer/PocHttpCompare | **保留 poc/ 不动**（阶段 4 域） | 本批零接触 |
| PocDiscovery | **保留+扩充** | 真机验收载体；任务 8/9 增「组件预览」节（开发验证面） |

## 任务分解（17 任务按依赖序；每任务一个 commit）

> 逻辑任务（2-7）通用尾步：① host 单测（验证命令 A）全绿；② 构建闸
> （验证命令 B）0 错误；③ `git add` 白名单仅本任务 Files（禁 `-A`）；
> ④ commit `feat(hmos): <中文最终形态描述>`。
> UI 任务（1/8-16）通用尾步：① 构建闸 0 错误+host 单测存量全绿（回归）；
> ② emulator 装机+渲染清单逐项回执；③ 白名单 add；④ commit。
> 收口任务 17 尾步含端到端走查。

### 任务 1：导航骨架与阶段 3 命名入宪（pages 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/Index.ets`（重构为主容器：底部 3 页签 Tabs+Navigation 二级栈）
- Create: `harmonyos/entry/src/main/ets/pages/HomePage.ets`、`HistoryPage.ets`、`SettingsPage.ets`（三页签根屏空态形态——空态卡按 A 稿各屏状态分支）
- Modify: `harmonyos/entry/src/main/resources/base/profile/main_pages.json`（按 D1 裁决注册）
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（导航域键：app_name 承袭+tab_home/tab_history/tab_settings+各屏空态文案）
- Modify: `docs/NAMING.md`（阶段 3 命名表一次入宪，见步骤 5 清单）
- Modify: `harmonyos/entry/src/main/ets/pages/SettingsPage.ets` 含「开发自检台」行（router 跳 PocDiscovery——开发验证面常驻入口）

Interfaces:
- Produces: `Index` 主容器组件（Tabs 三页签 barPosition=Bottom+TabContent×3；Navigation 二级栈宿主）；`HomePage/HistoryPage/SettingsPage` 页签根屏组件（空态渲染+标题）
- Consumes: `router`（PocDiscovery 跳转保留）；`$r('app.string.*')` 资源引用

TDD 步骤:
1. [ ] 构建闸过+存量 host 单测全绿（纯 UI 无新逻辑测试）。
2. [ ] emulator 装机渲染验：三页签互斥可切（默认 home）；各根屏空态卡渲染（图标+文案+标题）；「开发自检台」行可达 PocDiscovery 且自检台原有功能无回退；返回弹栈回页签根。
3. [ ] NAMING.md 阶段 3 命名表入宪（一次写全本批）：目录 `runtime/`/`store/`/`ui/`/`ui/theme/`/`ui/components/`/`ui/viewmodel/`；runtime 件（`Snapshot`/`AppSnapshot`/`TransferView`/`FileLineView`/`BatchView`/`PeerView`/`mergeSnapshot`/`transferViewFromMachine`/`staleSnapshot`/`resolvedAlias`/`PEER_ONLINE_TIMEOUT_MS`/`ReceiveCoordinator`/`ReceiveDeps`/`beginSession`/`pendingDecision`/`DecisionResolver`/`OutboundCoordinator`/`OutboundDeps`/`SessionPinSlot`/`HistoryRecorder`/`historyEntriesFromOutbound`/`historyEntriesFromIncoming`/`rejectBubbleEligible`+拒收事件文法 `reject:<fingerprint>`/`EngineRuntime`/`EngineParts`/`EngineHooks`/`RuntimeStatus`）；store 件（`StoreSchema`/`HistoryStore`/`deleteEntries`/`PeerStore`/`SettingsStore`/`AssetPinStore`/`PeerNote`/`SettingsSnapshot`/`storeOwnPin`/`loadOwnPin`/`deleteOwnPin`）；netstack 三件转正名+改造符号（`NotifyGateway`/`LiveViewTracker`/`BackgroundTaskGuard`/`decisionResolver`/`onSessionEstablished`/`INBOUND_SESSION_IDLE_TIMEOUT_SECS`/`inboundSessionExpired`/`awaitDecisionOutcome`/`uploadFailureNotice`/`onUploadProgress`/`noticeScenario`）；ui 件（`AppViewModel`/`Token`/`DeviceCard`/`TransferBadge`/`ProgressTrack`/`ReceiveConfirmSheet`/`PeerPinDialog`/`ConfirmDialog`/`RenameSheet`/`DevicePickerSheet`/`ToastHost`/`RejectBubble`/`SbCapsule`/`AppHost`/`OverlayState`/`WANT_ROUTE_KEY`）；pages 十二屏名（`Index`/`HomePage`/`HistoryPage`/`SettingsPage`/`ComposePage`/`BatchPage`/`ReceiveProgressPage`/`DonePage`/`DeviceDetailPage`/`PinSettingsPage`/`TrustManagePage`/`PocDiscovery` 承袭）；viewmodel 域（`HomeViewModel`/`ComposeViewModel`/`BatchViewModel`/`ReceiveViewModel`/`HistoryViewModel`/`HistoryFilter`/`matchesHistoryFilter`/`SettingsViewModel`/`DeviceDetailViewModel`/`AppDispatch`）。
4. [ ] i18n 键数一致性校验（验证命令 D）三目录零缺键。
5. [ ] commit `feat(hmos): 产品导航骨架——底部三页签主容器与二级栈（空态根屏+自检台开发入口），阶段 3 全批命名入宪`

### 任务 2：快照模型与合并纯函数（runtime 域）

Files:
- Create: `harmonyos/entry/src/main/ets/runtime/Snapshot.ets`
- Create: `harmonyos/entry/src/test/Snapshot.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - `export interface PeerView { fingerprint: string; alias: string; noteAlias: string | null; deviceModel: string; deviceType: string; address: string; port: number; online: boolean; trusted: boolean; favorite: boolean; lastSeenMs: number; manual: boolean; }`（别名优先级 noteAlias>alias 由调用方渲染层取 resolvedAlias——`export function resolvedAlias(view: PeerView): string`）
  - `export const PEER_ONLINE_TIMEOUT_MS = 90000;`（S01 离线沉底判定单源：3×慢 announce 周期（30s，nextAnnounceIntervalMs 有对端档）——now-lastSeenMs 超时即 online=false；任务 7 快照重建消费，UI 不自定阈值）
  - `export interface TransferView { sessionId: string; direction: 'incoming' | 'outgoing'; peerAlias: string; peerFingerprint: string; state: string; sessionProgress: number; fileCount: number; files: FileLineView[]; failureReason: string; }`
  - `export interface FileLineView { fileId: string; fileName: string; progress: number; state: string; }`
  - `export interface BatchView { sessionIdList: string[]; outcome: SendBatchOutcomeKind | null; succeeded: number; total: number; }`
  - `export interface AppSnapshot { sequence: number; peers: PeerView[]; activeTransfers: TransferView[]; batch: BatchView | null; history: HistoryEntryRecord[]; settings: SettingsSnapshot; runtimeError: string; }`
  - `export function transferViewFromMachine(sessionId: string, direction: 'incoming' | 'outgoing', peerAlias: string, peerFingerprint: string, fileIds: string[], machine: TransferMachine): TransferView`（读 sessionState/fileCount/fileState/fileProgress/fileName 投影；fileIds 入参=文件 ID 列表——TransferMachine 的 files 为 private Map 且无公开文件 ID 枚举方法（core/session/TransferMachine.ets，阶段 2 交付面禁改），投影遍历的文件序列由调用方传入：接收侧=IncomingRequest.files[].id、出站侧=OutboundSpec.files[].id（两协调器持有请求/规格原文可得——Consumes 口径））
  - `export function mergeSnapshot(sequence: number, peers: PeerView[], active: TransferView[], batch: BatchView | null, history: HistoryEntryRecord[], settings: SettingsSnapshot, runtimeError: string): AppSnapshot`
  - `export function staleSnapshot(applied: AppSnapshot, incoming: AppSnapshot): boolean`（R1：incoming.sequence<=applied.sequence→true 丢弃）
- Consumes: `TransferMachine`（`sessionId()/sessionState()/sessionProgress()/fileCount()/fileState(fileId)/fileProgress(fileId)/fileName(fileId)` 真实签名——files 私有无 ID 枚举面，故 transferViewFromMachine 追加 fileIds 入参）、`SendBatchOutcomeKind`、`HistoryEntryRecord`

TDD 步骤:
1. [ ] 写失败测试：`transferViewFromMachine_projectsStates`（构造机器→addFile 2 项→transition/setFileProgress→fileIds 入参取 addFile 时两个 ID→视图 state/progress/fileCount 投影全等）；`resolvedAlias_noteOverrides`（noteAlias 非空优先/空回落 alias）；`mergeSnapshot_fullShape`（七输入→快照字段全等）；`staleSnapshot_dropsEqualAndOlder`（seq 5 vs 5→true、5 vs 4→true、5 vs 6→false）。
2. [ ] 跑验失败。
3. [ ] 实现（纯投影函数零副作用）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 运行时快照模型——活跃传输/设备/历史/设置合并投影与迟到快照丢弃判定（UI 单请求全量数据面）`

### 任务 3：接收协调器（runtime 域，IncomingTransferHandler 生产实现+M5 决策流+会话登记与终态容错）

Files:
- Create: `harmonyos/entry/src/main/ets/runtime/ReceiveCoordinator.ets`
- Create: `harmonyos/entry/src/main/ets/runtime/HistoryRecorder.ets`
- Create: `harmonyos/entry/src/test/ReceiveCoordinator.test.ets`
- Create: `harmonyos/entry/src/test/HistoryRecorder.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - `export interface ReceiveDeps { gate: () => AccessGate; stagingRoot: () => string; saveHistory: (entries: HistoryEntryRecord[]) => Promise<void>; onEngineEvent: (payload: string) => void; }`（设置门卫档与落盘根经注入回调查询——快照一致性由事件驱动）
  - `export class ReceiveCoordinator implements IncomingTransferHandler`：
    - `constructor(deps: ReceiveDeps, clock: (() => number) | null)`
    - `authorize(request: IncomingRequest): AuthorizationResult`——evaluateAccess(deps.gate(), registry 信任态) 消费：AccessDecision.REJECT→{decision:AuthorizationDecision.REJECT, acceptedFiles:[]}（同时 onEngineEvent 发 `reject:<fingerprint>` 拒收事件——RejectBubble 触发链唯一事件源，payload 零 PIN 值；文法不含 sessionId 段，接口事实=authorize 签名仅持 request 无 sessionId（policy/IncomingTransferHandler.ets，交付面禁改），服务器 servePrepareUpload 生成 sessionId 在 authorize 判定之后且不向 handler 传入——REJECT 路径等价语义：服务器不建会话、每次 prepare-upload 恰调一次 authorize、每请求恰一次拒收事件（此处请求=一次 prepare-upload 交换），UI 侧去重按 fingerprint（「每设备每会话一次降级判定」以请求粒度等价兑现——同一请求零重复事件，同设备重复请求经 seen 集合降级））；AccessDecision.ALLOW→{decision:AuthorizationDecision.ACCEPT, acceptedFiles:全文件 token}（`generateToken()` 逐文件——注：AccessDecision 三值为 REJECT/AWAIT_DECISION/ALLOW，映射到 AuthorizationDecision 的 ACCEPT 语义）；AWAIT_DECISION→{decision:AWAIT_DECISION, acceptedFiles:[]}
    - `setTrustedLookup(lookup: (fingerprint: string) => boolean): void`（信任查询注入——引擎侧接 PeerRegistry.isTrusted+PeerStore 合成）
    - `pendingDecision(sessionId: string, request: IncomingRequest, decide: (request: IncomingRequest) => Promise<boolean | null>): Promise<AuthorizationResult | null>`——与任务 4 `DecisionResolver` 签名同形统一桥接（服务器传 sessionId，decide 注入 UI 决策桥）；**仅转发 decide 零自设超时**（60s 决策超时唯一源=服务器侧 awaitDecisionOutcome，I7 单源裁定）；decide true→ACCEPT 全文件 token；decide false→REJECT 空集；decide 挂起即挂起（由服务器 race 收尾）；机器登记与计时锚不在此方法——pendingDecision 不构造机器不消费 enteredAwaitingAtMs（机器登记唯一经 beginSession/onSessionEstablished，超时计时锚唯一为服务器 race 起点——两语义分离澄清）
    - `beginSession(sessionId: string, request: IncomingRequest): void`（机器登记唯一入口：构造 TransferMachine+transition(QUEUED)（AWAITING→QUEUED 合法边）+addFile 逐项——由 HttpServerSubset 的 onSessionEstablished 回调驱动（即时放行与 AWAIT_DECISION 决策完成两路径均经此，S06 数据链唯一登记点）
    - 六方法实现（**对未知/已终态 sessionId 一律静默容错 no-op 不抛**——M3 摘表/M4 回收摘表后对端迟到 cancel 等迟到回调的兜底语义，C2）：`authorize`（上）/`stagingPath(request, fileId): string`（stagingRoot()+按文件名不分子目录——staging 编排自带冲突重命名；收向 `clipboard.txt/clipboard.png` 等剪贴板形态文件按普通文件落盘，写回剪贴板判定与抑制门归阶段 4 剪贴板域（D2 口径））/`onProgress(sessionId, fileId, progressPercent)`（机器懒迁移至 TRANSFERRING：QUEUED→PREPARING→TRANSFERRING 顺流两跳（已在 TRANSFERRING 直用，PAUSED→TRANSFERRING 恢复）→setFileProgress→onEngineEvent）/`onCompleted(sessionId, saved: SavedFileSummary[])`（机器 finishCompleted+historyEntriesFromIncoming 入史）/`onFailed(sessionId, reason)`（机器 finishFailed+入史）/`onCancelled(sessionId)`（机器 finishCancelled+入史）
    - `machineOf(sessionId: string): TransferMachine | null`（快照投影消费）
  - `export function historyEntriesFromIncoming(request: IncomingRequest, saved: SavedFileSummary[], finishedAtMs: number): HistoryEntryRecord[]`（每文件一条，peerFingerprint=request.sender.fingerprint）
  - `export function historyEntriesFromIncomingFailure(request: IncomingRequest, reason: string, finishedAtMs: number): HistoryEntryRecord[]`（失败/拒绝/取消路径——文件名取 request.files 逐项）
- Consumes: `IncomingTransferHandler`（六方法真实签名）、`IncomingRequest`/`AuthorizationResult`/`AuthorizationDecision`/`AcceptedFile`/`SavedFileSummary`、`evaluateAccess(gate: AccessGate, senderTrusted: boolean): AccessDecision`、`AccessGate`、`TransferMachine(sessionId, onEvent, clock)`、`generateToken()`（randomSource 默认参可直接零参调用）、`HistoryEntryRecord`

TDD 步骤:
1. [ ] 写失败测试：`authorize_fourGateMatrix`（off→REJECT/trusted+未信→REJECT/trusted+信任→ACCEPT 全 token/ask+未信→AWAIT_DECISION/ask+信任→ACCEPT/full→ACCEPT——6 组合含 token 逐文件生成）；`authorizeRejectEmitsEvent`（REJECT 路径 onEngineEvent 收 `reject:<fingerprint>` 文法 payload——恰两段冒号分隔（前缀+指纹）、零 sessionId 段（authorize 签名无 sessionId 的接口事实钉死）、零 PIN 值——拒收气泡触发链凭证）；`pendingDecision_forwardsDecide`（decide 挂起时 pendingDecision 保持挂起不自行收尾——超时单源在服务器侧的转发语义凭证；假时钟推进 60000ms 仍挂起）；`pendingDecision_acceptFullTokens`（decide true→ACCEPT+token 数=文件数）；`pendingDecision_rejectEmpty`（decide false→REJECT 空集）；`sessionLifecycle_instantAcceptRegistersMachine`（beginSession→machineOf 在表+sessionState=QUEUED+fileCount 投影——C1 机器登记落点凭证）；`onProgress_drivesMachineAfterEstablishment`（beginSession 后 onProgress 懒迁移 QUEUED→PREPARING→TRANSFERRING+fileProgress 投影+onEngineEvent 驱动——C1「即时 ACCEPT→服务器回调→机器登记→onProgress 驱动」数据链闭环）；`onCompleted_finishesAndRecords`（finishCompleted 后 historyEntries 每文件一条+direction='incoming'+terminalState='completed'）；`onFailed_recordsReason`（在表非终态会话 reason 透传）；`onCancelled_terminalState`；`unknownOrTerminalSessionCallbacksAreNoOp`（未知 sessionId 与已终态会话的 onProgress/onCompleted/onFailed/onCancelled 四回调均静默 no-op 不抛——C2 容错钉死：M3 摘表/M4 回收后迟到 cancel 不炸）；`pinNeverInPayload`（事件 payload 串不含 'pin-stub'——R4）。
2. [ ] 跑验失败。
3. [ ] 实现（协调器+HistoryRecorder 纯函数）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 接收策略生产实现——门卫四档授权（拒收事件源）+决策流转发（超时单源在服务器）+会话登记与懒迁移数据链+终态容错入史编排（IncomingTransferHandler 装配）`

### 任务 4：服务器接线改造 M3/M4/M5+会话生命周期钩子（netstack 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/netstack/HttpServerSubset.ets`
- Create: `harmonyos/entry/src/test/ServerGate.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（start 调用点补第八/九参两 `null` 保编译+自检台行为零回退——与 TDD 步骤 3 对应）

Interfaces:
- Produces:
  - `export const INBOUND_SESSION_IDLE_TIMEOUT_SECS = 300;`（M4 钉值，本文件导出）
  - `export function inboundSessionExpired(acceptedAtMs: number, nowMs: number): boolean`（`now-accepted >= 300000`）
  - `export async function awaitDecisionOutcome(resolver: () => Promise<AuthorizationResult | null>, timeoutMs: number): Promise<AuthorizationResult | null>`（M5 竞态单源：resolver 与超时 Promise.race；resolver null/超时先到/reject（catch→null，异常不外溢炸请求路径）→null（declined 语义）；构造注入 timeoutMs=60000 调用方；超时计时锚=race 起点即本函数调用时刻，不消费机器 enteredAwaitingAtMs）
  - `export function uploadFailureNotice(outcome: 'completed' | 'oversize' | 'error', sha256Matched: boolean, errorText: string): { statusCode: number; notifyFailed: boolean; reason: string }`（M3 判定单源：completed+不符→{422, true, 'sha256_mismatch'}；completed+符→{204, false, ''}；oversize→{400, true, 'upload_oversize'}；error→{500, true, errorText 透传}——error 分支 reason 取 `result.errorText` 现状透传语义保留（诊断信息不丢失，M3 记档口径=透传非固化）；oversize 通知为显式行为变更（阶段 2 现状仅 400 不通知）：变更理由=失败会话一次性终态收尾（通知+摘表），不依赖 M4 兜底回收）
  - `HttpServerSubset.start` 签名扩展（既有七参后追加两参，破坏性改动同步全调用点）：第八参 `decisionResolver: ((sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>) | null`+第九参 `onSessionEstablished: ((sessionId: string, request: IncomingRequest) => void) | null`（两 null=既有纯超时零会话通知行为——PocDiscovery 自检台兼容）；**会话生命周期钩子（C1）**：即时放行路径（authorize 同步 ACCEPT/ACCEPT_PARTIAL→buildPrepareUploadResponse 200→`sessions.set` 前）与 AWAIT_DECISION 决策完成路径（resolver 非 null→`awaitDecisionOutcome(() => decisionResolver(sessionId, request), INCOMING_DECISION_TIMEOUT_SECS*1000)`→null→declined 403 既有路径；非 null→buildPrepareUploadResponse 200）**双钩同点**调用 `onSessionEstablished(sessionId, request)`——服务器会话建立对 handler 的唯一通知口（此前即时放行三档 sessions.set 对 handler 零通知，S06 机器登记链断——本钩闭合）
  - M3 接线：settleUpload 的 422 分支补 `handler.onFailed(sessionId, 'sha256_mismatch')`+**同摘会话表（activeTokens+sessions 同删）**（判定经 uploadFailureNotice 单源；oversize 分支同型：通知+摘表）
  - M4 接线：InboundSession 增 acceptedAtMs；`setInterval(60s)` 扫描过期会话（回收前查会话仍在 sessions 表——已摘表会话跳过）→ `handler.onFailed(sessionId, 'session_idle_timeout')`+摘表（activeTokens/sessions 同删）；stop() 清 interval
  - cancel 路由摘表通知时序（C2）：`/cancel` 处理形态=「会话在表→摘表+`handler.onCancelled(sessionId)`；不在表→摘表幂等跳过+不通知」——M4 300s 回收摘表后对端迟到 cancel 静默容错（coordinator no-op 双保险）
- Consumes: `IncomingRequest`/`AuthorizationResult`、`buildPrepareUploadResponse`、`INCOMING_DECISION_TIMEOUT_SECS`、`UploadStreamResult`（`{outcome, staging, errorText}` 真实字段）

TDD 步骤:
1. [ ] 写失败测试 `ServerGate.test.ets`：`inboundSessionExpired_boundary`（299999→false/300000→true）；`uploadFailureNotice_matrix`（completed×sha256 两态+oversize+error 共 4 组合断言 statusCode/notifyFailed/reason——oversize/error 不看 sha256；error 分支 reason=errorText 透传断言）；`awaitDecisionOutcome_resolverFirst`（resolver 立即 resolve ACCEPT→得该结果）；`awaitDecisionOutcome_timeoutWins`（resolver 挂起+timeoutMs=0→null）；`awaitDecisionOutcome_nullResolver`（resolve(null)→null）；`awaitDecisionOutcome_rejectYieldsNull`（resolver reject→catch→null（declined）——异常不外溢）。onSessionEstablished 双钩与摘表通知时序为服务器运行面行为（TLSSocketServer host 不可实例），落点行为经任务 3 容错测试+任务 7 装配链测试钉闭环，本任务设备壳行为如实标注 emulator/真机验。
2. [ ] 跑验失败。
3. [ ] 实现（三纯函数+HttpServerSubset 接线改造：会话生命周期双钩/M3 通知+摘表/M4 回收/cancel 摘表通知时序；`awaitDecisionOutcome` 用注入 timeoutMs（host 测 0/短值）；PocDiscovery 调用点补 `null` 两参保编译+自检台行为零回退）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 传输服务器交互接线——会话生命周期钩子（即时放行与决策完成双路径机器登记通知）+AWAIT 决策注入竞态单源+422/oversize 失败通知与摘表（M3）+会话 300s 空闲回收（M4）`

### 任务 5：出站编排器（runtime 域：事件接线/M6/401/进度/三态/M9）

Files:
- Create: `harmonyos/entry/src/main/ets/runtime/OutboundCoordinator.ets`（含 `historyEntriesFromOutbound` 纯函数——出站终态→历史记录映射落点单文件，与接收侧 ReceiveCoordinator 内 historyEntriesFromIncoming 同构分置）
- Modify: `harmonyos/entry/src/main/ets/netstack/TlsOutboundClient.ets`（构造器追加 `onUploadProgress: ((sessionId: string, fileId: string, percent: number) => void) | null` 第 7 参——注入点=uploadFile 内 streamUploadBody 的 sendChunk 回调闭包：按累计已发送字节/文件总长计算 percent 回调（streamUploadBody 导出签名与循环不改）；null 兼容既有调用点）
- Modify: `harmonyos/entry/src/main/ets/core/transfer/OutboundQueue.ets`（按 D3 裁决甲删 enqueuedAtMs 字段；startedAtMs 同族无消费一并删除——两字段零断言依赖已核（grep 全仓仅 OutboundQueue.ets 内部赋值无任何测试引用，OutboundQueue.test.ets 零清理项，不列本任务 Files 仅随验证命令 A 回归跑验）；不动其余任何逻辑）
- Create: `harmonyos/entry/src/test/OutboundCoordinator.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（TlsOutboundClient 构造点补 null 参保编译）

Interfaces:
- Produces:
  - `export interface OutboundDeps { hub: EventHub; pinMemory: PeerPinMemory; sessionPin: SessionPinSlot; saveHistory: (entries: HistoryEntryRecord[]) => Promise<void>; pinPrompt: (targetAlias: string, targetFingerprint: string) => Promise<{ pin: string; remember: boolean } | null>; clock: (() => number) | null; }`（pinPrompt 桥返回 `{pin, remember}|null`——remember 通道承载 A 稿 5.2「记住此设备的 PIN」勾选语义（默认勾选=记住→savePin 持久记忆；取消勾选=remember:false 不持久记忆、本次 PIN 经 sessionPin 临时面随重试会话使用——「不记忆仅本次使用」的兑现通道）；null=用户取消）
  - `export interface SessionPinSlot { hold(fingerprint: string, pin: string): void; resolve(fingerprint: string): string | null; release(fingerprint: string): void; }`（**本次 PIN 临时通道构件（N2）**——存在理由：`OutboundSpec` 六字段无 pin（core/transfer/OutboundQueue.ets），出站 PIN 取值唯一经 TlsOutboundClient 构造注入的 loadPin 闭包→PinStore 持久面；401 invalidateOnUnauthorized 已删旧记忆+remember:false 不写 PinStore→无临时面则重试会话取空 PIN→对端再 401→弹窗循环断链。语义：hold=remember:false 时暂存本次 PIN（同指纹重复 hold 覆盖）；resolve=loadPin 取值口（装配侧组装为「临时覆盖优先→PinStore 持久记忆」——任务 17 AppHost）；release=重试会话 settle 终态后清除（PIN 不长驻内存，后续重发回弹窗流）；构件为 runtime 私有内存面，同受 Constraint 3 禁面辖制（值不落日志/事件/UI 状态/断言文本，终点唯一为出站 `?pin=` 拼装））
  - `export class OutboundCoordinator`：
    - `constructor(executor: OutboundExecutor, deps: OutboundDeps)`（内部 `new OutboundQueue(executor, clock, (kind, seq, payload) => this.onQueueEvent(payload))`——队列事件→引擎级重编号接线）
    - `enqueueOutbound(spec: OutboundSpec, fileSources: Record<string, string>): string`（fileSources=fileId→文件 URI/沙箱路径映射——出站 readFileChunk 取文件的数据源，无此映射则重试/发送路径 file_not_found 虚设；建出站机器：构造 TransferMachine→transition(QUEUED)（awaiting→queued 合法边）+addFile 逐项→queue.enqueue(spec)；返回 sessionId）
    - `enqueueBatch(specs: OutboundSpec[], fileSources: Record<string, string>): string[]`（群发逐台 enqueue（同批共享 fileSources 映射）+batchId 归组登记）
    - `cancelOutbound(sessionId: string): CancelOutcome`（queue.cancel 消费；`sentRemoteCancel=true`→登记 pendingCancelSet（M6）+机器仅 TRANSFERRING 态转 PAUSED 占位、其余非终态留原态待 settle——PREPARING→PAUSED 为状态机非法迁移（合法边仅 TRANSFERRING↔PAUSED），不预迁）
    - `retryOutbound(sessionId: string): string | null`（原 spec+原 fileSources 重入队新会话——retry spec 形态；isRetryableFailure 已滤的由调用方禁用按钮）
    - **retrySpecs 内存表**：失败终态会话的 OutboundSpec+fileSources 在机器摘表后保留（B 稿 §3.6「克隆完整规格存 retry_specs」兑现）——批次页（任务 12）与历史页（任务 14）的重试钮均消费此表；重试消费后清除；进程重启后表空（历史页失败行重试钮按 spec 可达性禁用并如实呈现——历史记录八字段无源路径，spec 持久化归阶段 4 联调裁断）
    - `onUploadProgress(sessionId: string, fileId: string, percent: number): void`（注入 TlsOutboundClient 第 7 参——机器 PREPARING→TRANSFERRING+setFileProgress→hub）
    - `machineOf(sessionId): TransferMachine | null`（快照投影）
    - `batchViews(): BatchView[]`（批次登记表终态聚合——summarizeBatch 消费）
  - 私有编排（host 钉死）：`onQueueEvent(payload)`——`outbound:<id>:queued|in_flight|cancelled|completed|failed:<code>` 解析→机器迁移（in_flight→PREPARING；**cancelled 事件（queued 取消）→机器 finishCancelled 终态收尾**）→`hub.emit(EventKind.TRANSFER_CHANGED, payload)`（引擎级重编号——**队列级序号丢弃不透传**）；settle 路径（completed/failed）→M6 映射（pendingCancelSet 命中→finishCancelled 覆盖失败终态，失败码不外露）→401 处置（`failureCode==='unauthorized'`）：`pinMemory.invalidateOnUnauthorized(spec.targetFingerprint)`→（spec.pinPromptPolicy===PROMPT）fire-and-forget `deps.pinPrompt`→非 null→**remember 双通道**：remember=true→savePin 持久记忆（重试会话取 PIN 经 loadPin→PinStore）/remember=false→不 savePin+`deps.sessionPin.hold(spec.targetFingerprint, pin)` 本次临时面（重试会话取 PIN 经 loadPin 临时覆盖优先——OutboundSpec 无 pin 字段，无此通道则重试不带 PIN 必再 401 弹窗循环）→原 spec+fileSources 重入队（新会话机器重建）/null→记失败入史；重试会话 settle 终态（completed/failed/cancelled 任一）→`sessionPin.release(spec.targetFingerprint)` 清除临时面（仅 remember:false 会话持有本次 PIN；release 幂等——临时面无值即 no-op，终态路径无条件调用）；FAIL_FAST→直接记失败入史；→其余失败码→finishFailed+historyEntriesFromOutbound 入史；**入史时序（R5/I6）**：终态入史经 deps.saveHistory（EngineRuntime 注入的 history 内存镜像同步更新+异步落库编排），机器摘表在镜像更新之后——终态瞬间快照不出现「既不在活跃也无历史」空洞
  - `export function historyEntriesFromOutbound(spec: OutboundSpec, files: FileMetadata[], terminalState: string, reason: string, finishedAtMs: number): HistoryEntryRecord[]`（每文件一条 outgoing 记录——落点 OutboundCoordinator.ets）
- Consumes: `OutboundQueue(executor: OutboundExecutor, clock, onEvent)`/`enqueue(spec): string`/`cancel(sessionId): CancelOutcome`/`OutboundSpec {targetFingerprint, targetAlias, targetAddress, targetPort, files, pinPromptPolicy}`/`OutboundResult {sessionId, success, failureCode}`、`TransferMachine`、`EventHub.emit(kind, payload)`、`PeerPinMemory.invalidateOnUnauthorized(fingerprint): boolean`/`savePin/loadPin`、`summarizeBatch(input): SendBatchOutcomeKind`、`PinPromptPolicy.PROMPT/FAIL_FAST`、`isRetryableFailure`、`FileMetadata`、`HistoryEntryRecord`

TDD 步骤:
1. [ ] 写失败测试（executor 用阶段 2 同款受控 fake——start 返回挂起 Promise 手动 resolve）：
   - `queueEventReNumbered_byHub`（enqueue 1 台→hub 订阅者收到的 sequence 为 hub 全局单调（跨会话/与 heartbeat 共流），payload 保留 `outbound:*` 文法——R1/Constraint 7 接线凭证）
   - `inFlightCancelLateFailureMappedCancelled`（inFlight 台 cancel→resolve {success:false, failureCode:'connection_lost'}→机器终态=CANCELLED 非 FAILED、历史 terminalState='cancelled'——M6）
   - `queuedCancelFinishesMachineCancelled`（queued 台 cancel→onQueueEvent 收 `outbound:<id>:cancelled`→机器 finishCancelled 终态+摘表——queued 取消收尾分支（此前仅 in_flight→PREPARING 一支））
   - `unauthorized_singlePromptRetriesWithNewSession`（PROMPT 策略 resolve 401→invalidate 被调（pinMemory fake 记录）→pinPrompt 返回 {pin:'pin-stub', remember:true}→savePin 被调→新会话入队（fake executor start 第 2 次调用）且 sessionId 不同）
   - `pinPromptRememberFalse_skipsSaveStillRequeues`（pinPrompt 返回 {pin:'pin-stub', remember:false}→savePin 未被调+仍重入队新会话+**重试会话取到本次 PIN**：测试侧构造 fake loadPin 闭包=`sessionPin.resolve 临时覆盖优先→pinMemory 持久面`（与任务 17 AppHost 装配同构），断言重入队后第二次 executor start 求值 fake loadPin(spec.targetFingerprint) 返回 'pin-stub'——钉「重试携带本次 PIN」非仅「savePin 未调+重入队」（N2 断链点：无临时面则此处返回 null）；且重试会话 resolve 终态后 sessionPin.resolve 返回 null（release 清除）——A 稿 5.2 取消勾选「不记忆仅本次使用」语义闭环）
   - `unauthorized_batchFailFastNoPrompt`（FAIL_FAST 策略 401→pinPrompt 未被调→该台入史 failed('unauthorized')）
   - `pinPromptCancelled_recordsFailure`（pinPrompt 返回 null→不入队、入史 failed）
   - `progressDrivesMachine`（onUploadProgress 3 次递增→机器 TRANSFERRING+fileProgress 投影 3 值+hub 收 TRANSFER_PROGRESS）
   - `batchThreeKinds`（3 台 batch：全成/部分/全败→batchViews outcome 三态——summarizeBatch 消费）
   - `retryReenqueuesOriginalSpec`（retryOutbound→新 sessionId+executor 收到等值 spec+fileSources 等值断言（fake executor 记录入参映射逐键比对——I5 数据源随 spec 兑现））
   - `pinNeverInEventOrHistory`（全程事件 payload 与历史 reason 不含 'pin-stub'——R4）
2. [ ] 跑验失败。
3. [ ] 实现（协调器+TlsOutboundClient 进度回调注入（sendChunk 闭包计数）+D3 处置（enqueuedAtMs/startedAtMs 删除）；PocDiscovery 构造点补参）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 出站编排器——队列事件引擎级重编号接线（queued 取消收尾分支）+出站进度驱动+401 记忆作废与单台 PIN 重试（remember 通道/群发 failFast）+取消迟到失败映射 cancelled（M6）+fileSources 数据源随 spec+批次三态视图`

### 任务 6：持久化壳（store 域：历史/设备/设置/PIN）

Files:
- Create: `harmonyos/entry/src/main/ets/store/StoreSchema.ets`
- Create: `harmonyos/entry/src/main/ets/store/HistoryStore.ets`
- Create: `harmonyos/entry/src/main/ets/store/PeerStore.ets`
- Create: `harmonyos/entry/src/main/ets/store/SettingsStore.ets`
- Create: `harmonyos/entry/src/main/ets/store/AssetPinStore.ets`
- Create: `harmonyos/entry/src/test/StoreMapping.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - `export interface PeerNote { fingerprint: string; noteAlias: string | null; manual: boolean; address: string; port: number; }`（持久面；manual=true 时 address/port 为手动录入连接参数）
  - `export function peerNoteFromRow(row: Record<string, NullableValueType>): PeerNote | null` / `peerRowValues(note: PeerNote): (string | number | null)[]`（行↔记录映射纯函数——R5 剪枝边界同域钉死）
  - `export function historyRecordFromRow(row: ...): HistoryEntryRecord | null` / `historyRowValues(record: HistoryEntryRecord): ...`（同构往返）
  - `export interface SettingsSnapshot { gate: AccessGate; notifyRequest: boolean; notifyComplete: boolean; notifyFail: boolean; alias: string; language: 'zh_CN' | 'en_US'; }`（D2 裁决范围——剪贴板/截图/Web 组不在本批）
  - `export function defaultSettings(): SettingsSnapshot`（gate=ASK（D2 A 稿裁决默认档）、三通知 true、alias='我的鸿蒙设备'（A 稿 5.4 回退名）、language 跟随系统（zh_CN 兜底））
  - `export function parseSettings(json: string | null): SettingsSnapshot`（null/坏 JSON→defaultSettings——损坏恢复语义，B 稿 §10）
  - `export class HistoryStore { constructor(rdb: relationalStore.RdbStore | null); async insertEntries(records: HistoryEntryRecord[]): Promise<void>; async queryRecent(direction: 'incoming' | 'outgoing', limit: number): Promise<HistoryEntryRecord[]>; async deleteEntries(direction: 'incoming' | 'outgoing'): Promise<void>; }`（insert 后按方向 pruneRecent 剪枝——`HISTORY_LIMIT_PER_DIRECTION` 消费；deleteEntries=方向化清空（S02 清空钮/dispatch.clearHistory 消费——I9 动作面），仅清当前方向不动另一方向；rdb=null 时内存形态（host/emulator 兜底，deleteEntries 同步清内存镜像））
  - `export class PeerStore { constructor(rdb: relationalStore.RdbStore | null); async upsertNote(note: PeerNote): Promise<void>; async removeNote(fingerprint: string): Promise<void>; async queryNotes(): Promise<PeerNote[]>; }`
  - `export class SettingsStore { constructor(prefs: preferences.Preferences | null); async load(): Promise<SettingsSnapshot>; async save(snapshot: SettingsSnapshot): Promise<void>; }`（prefs=null→内存态返回 defaultSettings）
  - `export class AssetPinStore implements PinStore`（**同步内存缓存面 implements**——PinStore 四 API 为同步契约（load: `string | null`/save: `void`/delete: `void`/listFingerprints: `string[]`），async 签名无法 implements：本类以内存缓存承载同步契约，构造后 `preload(): Promise<void>` 启动预载 asset 对端 PIN 全量入缓存；save/delete 同步更新缓存+异步落 asset（缓存为消费真值面，asset 为持久面）；对端记忆按指纹键）+**异步本机 PIN 面**：`async storeOwnPin(pin: string): Promise<void>`/`async loadOwnPin(): Promise<string | null>`/`async deleteOwnPin(): Promise<void>`（本机接收 PIN 独立键，写后即时同步刷新内存缓存——任务 7 pinGate 桥的 ownPin 缓存即本类缓存，统一缓存架构不设第二缓存）；asset 设备 API 运行挂模拟器/真机——host 单测经注入 fake asset 面钉缓存同步语义（save 后 load 即命中/删除即失效/ownPin 写后缓存即时新值），PeerPinMemory 消费面以本类内存缓存形态直连回归
- Consumes: `HistoryEntryRecord`/`pruneRecent(entries, limit)`/`HISTORY_LIMIT_PER_DIRECTION=500`、`AccessGate`、`PinStore`（四 API **同步契约**：`load(fingerprint): string | null`/`save(fingerprint, pin): void`/`delete(fingerprint): void`/`listFingerprints(): string[]`）、`checkReceiverPin(PinCheckInputs)`（loadOwnPin 消费方——EngineRuntime pinGate 桥）

TDD 步骤:
1. [ ] 写失败测试：`peerNoteRow_roundtrip`（含 null noteAlias/manual 两态往返）；`historyRecordRow_roundtrip`（八字段往返+null reason 兜底空串）；`parseSettings_nullAndBadJsonFallBack`（null/'not-json'→defaultSettings 全字段）；`parseSettings_partialOverride`（合法 JSON 覆盖 gate/alias，其余默认）；`defaultSettings_values`（gate=ASK/通知 true）；`historyInsert_prunesPerDirection`（rdb=null 内存形态：insert 600 条同方向→queryRecent 恰 500 最新；两方向独立——R5）；`deleteEntries_clearsDirectionOnly`（两方向各 2 条→deleteEntries('incoming')→incoming 空+outgoing 全在——I9 方向化清空）；`pinCache_syncFaceImplementsPinStore`（save 同步返回后 load 即命中缓存+listFingerprints 即含新键——同步契约兑现+preload 预载语义）；`ownPinWriteRefreshesCache`（storeOwnPin 后内存缓存即时新值/deleteOwnPin 后缓存空——统一缓存架构）。
2. [ ] 跑验失败。
3. [ ] 实现（映射纯函数+设备壳；rdb/prefs/asset null 兜底形态——host 可构造；AssetPinStore 缓存真值面+异步落库顺序）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 持久化设备壳——历史/设备备注/设置三库（行映射纯函数+每方向 500 剪枝+方向化清空+损坏回退默认档）与 asset 双域 PIN 存储（同步缓存面+异步本机 PIN 面）`

### 任务 7：引擎总装配与 AppViewModel（runtime+ui 域收口）

Files:
- Create: `harmonyos/entry/src/main/ets/runtime/EngineRuntime.ets`
- Create: `harmonyos/entry/src/main/ets/ui/AppModels.ets`
- Create: `harmonyos/entry/src/test/EngineRuntime.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - `export interface EngineParts { identity: IdentitySource; announcerStart: () => Promise<void>; serverStart: (decisionResolver: DecisionResolver, onSessionEstablished: (sessionId: string, request: IncomingRequest) => void) => Promise<void>; executor: OutboundExecutor; registry: PeerRegistry; hub: EventHub; history: HistoryStore; notes: PeerStore; settings: SettingsStore; pinStore: AssetPinStore; sessionPin: SessionPinSlot; }`（件全注入——设备侧由 EntryAbility 组装真实件、host 组装 fake 件；sessionPin=本次 PIN 临时通道构件（N2）共享面：AppHost 构造实例两处消费——TlsOutboundClient loadPin 闭包（临时覆盖优先→pinStore）与 OutboundCoordinator deps.sessionPin（401 remember:false 暂存/释放），host 测试注入 fake 件同形可观测）
  - `export type DecisionResolver = (sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>;`（桥接定义唯一单源——与任务 3 `pendingDecision(sessionId, request, decide)` 前两参同形，服务器/装配/协调器三处共用此形）
  - `export interface EngineHooks { incomingDecide: (request: IncomingRequest) => Promise<boolean | null>; pinPrompt: (targetAlias: string, targetFingerprint: string) => Promise<{ pin: string; remember: boolean } | null>; }`（UI 决策桥——半模态/对话框的异步面；pinPrompt 返回 remember 通道（I4）；60s 决策超时唯一协议源在服务器 awaitDecisionOutcome——AppHost 侧 UI 收尾通知链见任务 17（I7））
  - `export class EngineRuntime { constructor(parts: EngineParts, hooks: EngineHooks, clock: (() => number) | null); async start(): Promise<void>; status(): RuntimeStatus; getSnapshot(): AppSnapshot; onSnapshot(handler: (snapshot: AppSnapshot) => void): void; dispatch：sendOutbound(spec, fileSources: Record<string, string>)/sendBatch(specs, fileSources)/cancelOutbound(sessionId)/retryOutbound(sessionId)/setGate(gate)/setTrusted(fingerprint, trusted)/setFavorite(fingerprint, favorite)/upsertNote(note)/removeManual(fingerprint)/saveSettings(snapshot)/saveOwnPin(pin)/deleteOwnPin()/clearHistory(direction)/deletePeerPin(fingerprint)/listPeers() 同步动作面（同步返回或 void，全部经引擎件编排——clearHistory→HistoryStore.deleteEntries、deletePeerPin→pinStore.delete（I9））；addManualPeer(address, port, fingerprint): Promise<{ ok: boolean; errorText: string }> 异步网络动作单独归类（单播 register 探测——I9：网络 IO 不混入同步面） }`（dispatch 面=B 稿 §5 46 类 action 语义全集的 MVP 消费子集——全集随功能补齐批扩展，fileSources=fileId→文件 URI/沙箱路径映射供出站 readFileChunk 查询（I5 数据源链：dispatch→enqueueOutbound→retrySpecs 表全程携带））
  - `RuntimeStatus = 'idle' | 'running' | 'error'`（error 态携带 runtimeError 字符串——emulator 上组播 bind 失败容错：start 失败不崩、S01 呈空态+引擎错误行）
  - **history 内存镜像（I6/R5）**：EngineRuntime 持 history 镜像列表（初始=HistoryStore.queryRecent 两方向装载；saveHistory（注入两协调器的实现）=**同步更新镜像**+异步落 HistoryStore；终态摘活跃机器表在镜像更新之后——终态瞬间 getSnapshot 不出现「既不在活跃也无历史」空洞）
  - 装配链（start 内序）：identity 已就绪（EntryAbility 先 load）→ReceiveCoordinator（deps.gate=settings 门卫档查询+setTrustedLookup（registry.isTrusted+notes 合成））→OutboundCoordinator（executor=parts.executor，TlsOutboundClient 的 onUploadProgress 接 coordinator；deps.saveHistory=镜像同步更新编排、deps.pinPrompt=hooks.pinPrompt 直通、deps.sessionPin=parts.sessionPin（N2 本次 PIN 临时通道：401 remember:false 暂存→重试会话经 loadPin 临时覆盖优先取值→settle 释放））→serverStart（**双钩注入**：decisionResolver=(sessionId, request)=>coordinator.pendingDecision(sessionId, request, hooks.incomingDecide)+onSessionEstablished=(sessionId, request)=>coordinator.beginSession(sessionId, request)——C1 装配链闭合：即时放行与决策完成两路径机器登记唯一经此钩）→announcerStart→hub.subscribe(事件→refresh 调度)
  - refresh 编排：hub 事件到达→脏标记+短窗合并（微任务级）→`getSnapshot()` 重建（staleSnapshot 守卫，R1；peers 投影 online 判定=now-lastSeenMs>`PEER_ONLINE_TIMEOUT_MS`（90000）单源——S01 离线沉底判定）→onSnapshot 分发（AppViewModel 静默替换）；heartbeat 经周期 heartbeatTick（10s——进程存活契约）
  - pinGate 桥（server 注入）：`checkReceiverPin({pinEnabled: 缓存非空, storedPin: 缓存值, submittedPin})`——server pinGate 签名 `(submittedPin: string | null) => boolean` 为同步契约：装配侧「pinEnabled=false 时恒 true（快路径）」+启用时以缓存值同步比对（**ownPin 缓存=AssetPinStore 内存缓存（任务 6 统一缓存架构，不设第二缓存）**——storeOwnPin/deleteOwnPin 即时刷新；host 钉死缓存语义）
  - `AppModels.ets`：`@ObservedV2 export class AppViewModel { @Trace snapshot: AppSnapshot | null; @Trace toast: string; @Trace overlay: OverlayState | null; ... applySnapshot(s: AppSnapshot)（stale 守卫复用）; showOverlay(o)/dismissOverlay(); }`（OverlayState=接收确认/PIN 对话框挂起态载体——消费 EngineHooks 的 UI 侧实现。**AppViewModel 薄壳化**：stale 判定与快照合并等判定逻辑全部落 runtime 纯函数（Snapshot.ets 的 staleSnapshot/mergeSnapshot），@ObservedV2 类仅持 @Trace 状态字段与转发方法——判定语义 host 经纯函数钉死，不依赖装饰类 host import 可验性（Minor10））
- Consumes: 全部阶段 2 件真实签名（IdentitySource/PeerRegistry/EventHub/HttpServerSubset.start 九参（第八参 decisionResolver+第九参 onSessionEstablished）/OutboundExecutor/MulticastAnnouncer.start）、任务 2-6 产物

TDD 步骤:
1. [ ] 写失败测试（parts 全 fake——announcerStart/serverStart 可注入失败）：
   - `startFullChain_running`（全 fake 件 start→status running+快照非 null）。
   - `announcerFailure_toleratedAsErrorState`（announcerStart reject→status error+runtimeError 非空+getSnapshot 仍可用（peers 空）——emulator 组播缺陷容错锚）。
   - `incomingDecisionFlow_endToEnd`（fake serverStart 捕获 decisionResolver→注入 prepare 请求→调 resolver→hooks.incomingDecide true→返回 ACCEPT 结构（token 数=文件数）；false→REJECT；挂起+超时由任务 4 awaitDecisionOutcome 已钉——唯一协议超时源，I7）。
   - `sessionEstablishedHook_registersIncomingMachine`（fake serverStart 捕获 onSessionEstablished→调用 (sessionId, request)→machineOf(sessionId) 机器在表+sessionState=QUEUED+fileCount 投影——C1 装配链钩子闭环：服务器会话建立→coordinator.beginSession 机器登记→S06 数据链）。
   - `snapshotRefresh_guardedBySequence`（两次 hub 事件→快照 sequence 递增+onSnapshot 恰两次新快照；乱序注入旧快照→stale 丢弃——R1）。
   - `terminalSnapshotHasNoHole`（入站会话终态（onCompleted）瞬间 getSnapshot：快照含该会话历史记录（镜像同步更新先于摘表）或旧活跃态——R5/I6 空洞防钉死）。
   - `pinGateSyncCache`（storeOwnPin 后 pinGate('wrong')=false/pinGate('pin-stub')=true/未设置 pinGate(null)=true——AssetPinStore 统一缓存即时语义）。
   - `dispatchSetTrusted_flowsToCoordinator`（setTrusted→authorize 走信任放行——四档矩阵抽查一档）。
   - `dispatchActions_surfaceComplete`（clearHistory('incoming')→fake HistoryStore.deleteEntries('incoming') 被调；deletePeerPin(fp)→fake pinStore.delete(fp) 被调；addManualPeer 注入 fake register 探测链→ok/err 两态返回——I9 动作面三类）。
   - `heartbeatDrivesPeriodicRefresh`（假时钟推 10s+1000ms→恰一次 HEARTBEAT 序号入流）。
2. [ ] 跑验失败。
3. [ ] 实现（EngineRuntime+AppModels 薄壳；判定逻辑全落 runtime 纯函数）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 引擎总装配——件注入式 runtime（会话生命周期双钩/PIN 统一缓存门/事件驱动快照 refresh 守卫/history 内存镜像终态无空洞/心跳）与 @ObservedV2 薄壳根状态模型`

### 任务 8：视觉 token 与基础组件（ui 域）

Files:
- Create: `harmonyos/entry/src/main/ets/ui/theme/Token.ets`
- Create: `harmonyos/entry/src/main/ets/ui/components/DeviceCard.ets`
- Create: `harmonyos/entry/src/main/ets/ui/components/TransferBadge.ets`
- Create: `harmonyos/entry/src/main/ets/ui/components/ProgressTrack.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（增「组件预览」节——开发验证面）
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（组件域键）

Interfaces:
- Produces: `Token.ets` 常量族（A 稿 §3 落地：色彩 14 token（Light 值+暗黑同名换值留 ConfigurationKeys 跟随——本批 Light 基线+暗黑换值实现为 token 函数双值形）/五档圆角/4-8vp 栅格/字体层级/页签 48vp+材质五档（页签条 THIN+渐变蒙层/对话框 THICK/半模态 ULTRA_THICK 等——ArkUI material 形态承载））；`DeviceCard`（42vp 类型图标底座+别名+徽标组（收藏/信任/PIN）+机型副题+在线圆点+行尾信息钮——A 稿 S01 dev-card）；`TransferBadge`（成功绿/失败红/取消灰三态徽章——A 稿 S02）；`ProgressTrack`（线性进度：品牌渐变蓝/400ms 最短动画（animateTo）/不定态 LoadingProgress 形态——A 稿 S05）
- Consumes: `Token` 常量、`PeerView`（DeviceCard 入参）

TDD 步骤:
1. [ ] 构建闸过+存量单测绿。
2. [ ] emulator 渲染验（PocDiscovery 组件预览节）：DeviceCard 三态（mobile 蓝/desktop 紫/tablet 绿+收藏+信任+PIN 徽标组合）；TransferBadge 三态文案与色；ProgressTrack 定值/不定态两形态+400ms 动画目验。
3. [ ] i18n 键数校验过。
4. [ ] commit `feat(hmos): 视觉 token 与基础组件——HarmonyOS Design 官方 token 常量层+设备卡/终态徽章/进度轨道（组件预览挂自检台）`

### 任务 9：覆盖层组件族（ui 域）

Files:
- Create: `harmonyos/entry/src/main/ets/ui/components/ReceiveConfirmSheet.ets`（5.1 接收确认半模态）
- Create: `harmonyos/entry/src/main/ets/ui/components/PeerPinDialog.ets`（5.2 对端 PIN 对话框）
- Create: `harmonyos/entry/src/main/ets/ui/components/ConfirmDialog.ets`（5.3 通用确认）
- Create: `harmonyos/entry/src/main/ets/ui/components/RenameSheet.ets`（5.4 改名半模态）
- Create: `harmonyos/entry/src/main/ets/ui/components/DevicePickerSheet.ets`（5.5 设备选择器）
- Create: `harmonyos/entry/src/main/ets/ui/components/ToastHost.ets`（5.8 全局 Toast）
- Create: `harmonyos/entry/src/main/ets/ui/components/RejectBubble.ets`（5.6 拒收气泡）
- Modify: `harmonyos/entry/src/main/ets/ui/AppModels.ets`（OverlayState 状态机：kind=receiveConfirm/peerPin/confirm/rename/picker+bubble/toast 队列）
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（组件预览节扩充）
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（覆盖层域键——A 稿裁决 D1：确认卡零 PIN 输入块，PIN 校验为协议层前置步骤）

Interfaces:
- Produces: 七组件+`OverlayState` 形态（receiveConfirm：对端卡+文件列表+拒绝/接受双钮+遮罩不可点关+返回=拒绝（onBackPress 桥）；peerPin：掩码输入+错误行 shake+记住勾选默认开+取消/发送+**遮罩点击=取消发送（A 稿 5.2——resolve null，不关弹误发）**；confirm：标题/正文/双钮（危险红）；rename：30 字上限+双场景文案参数；picker：multi（仅在线多选）/single（仅受信任单选）双模式；ToastHost：2.3s 消隐底部居中；RejectBubble：5.2s 消隐+「去信任」动作——触发链消费任务 3 authorize REJECT 拒收事件（payload 文法 `reject:<fingerprint>`）+每设备首现一次判定（`rejectBubbleEligible(seen, fingerprint)` 纯函数，同 fingerprint 二次拒收起降级 Toast——A 稿 5.6「每设备每会话一次」在 REJECT 事件无 sessionId 段形态下的等价粒度（authorize 无 sessionId 参数，事件文法无会话标识，去重单源=fingerprint），host 钉死随任务 17 装配））
- Consumes: `Token`、`IncomingRequest`（确认卡文件列表投影）、`PeerView`

TDD 步骤:
1. [ ] 构建闸过+存量单测绿。
2. [ ] emulator 渲染验（预览节+交互）：确认卡文件列表滚动/接受拒绝按钮/遮罩行为（点遮罩不关）；PIN 对话框掩码输入+勾选态+错误行呈现（输入错值路径走预览节固定态）；Confirm 危险红钮；Rename 30 字截断；Picker 双模式空态；Toast 消隐计时（秒级目验）；Bubble 动作钮。
3. [ ] i18n 键数校验过。
4. [ ] commit `feat(hmos): 覆盖层组件族——接收确认半模态（A 稿裁决 D1：确认卡零 PIN 输入）/对端 PIN 对话框（记忆勾选默认开）/通用确认/改名/设备选择器/Toast/拒收气泡`

### 任务 10：S01 设备首页（pages 域+装配接线）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/HomePage.ets`（空态根屏→全形态）
- Create: `harmonyos/entry/src/main/ets/ui/viewmodel/HomeViewModel.ets`
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（设备域键）

Interfaces:
- Produces: HomePage 全形态（A 稿 S01：强调型标题头+本机身份卡（别名+机型+「改名」chip→RenameSheet）+快捷操作行（**本批 1 钮：多选群发**；服务卡片/系统分享/Web 分享 3 钮归阶段 4——A 稿快捷行 4 钮本批 1+3 校正（Minor15：单目标发送经设备行点击进 S04 非快捷行承载））+在线设备节（计数+dev-card 列表+收藏置顶+离线 62% 透明沉底——online 判定=PEER_ONLINE_TIMEOUT_MS（90000）单源，Minor13）+空态卡（重新扫描/手动添加双 chip→manual peer 半模态（**录入 IP+端口+完整指纹三字段**（D7 裁定甲：完整指纹 64 位十六进制录入+格式校验，E2 单档不破——指纹自比断连既有链路不变）→`dispatch.addManualPeer(address, port, fingerprint)` 单播 POST /register 探测——复用 `TlsOutboundClient.register(host, port, own, expectedFp): Promise<ExchangeOutcome>` 出站链路（阶段 2 已实现，sendRegister 注入同构，expectedFp=用户录入完整值）；探测成功（200+对端 DeviceInfo）→PeerStore manual note 入库+PeerRegistry upsert；探测失败→Toast 错误呈现不入库））+页脚门卫摘要行+多选模式 selbar（暗色浮条：已选 N 台+取消+发送→S04 targets）+下拉刷新（Refresh 组件→DiscoverNow=**registry 快照重建**（快照即时重建+online 阈值判定即时刷新）；即时 announce 触发挂真机——模拟器 addMembership 平台缺陷不可验，不为绕过缺陷改 MulticastAnnouncer 或扩红线（D10 裁定甲））+设备行点击（在线→S04 单目标/离线→Toast）+行尾信息钮→S08
- Consumes: `AppViewModel.snapshot.peers`（PeerView[]）、`AppDispatch`（EngineRuntime dispatch 面——addManualPeer 异步动作）、`DeviceCard`、`RenameSheet`、`DevicePickerSheet`（多选入口形态）、`ToastHost`

TDD 步骤:
1. [ ] 构建闸过+存量单测绿。
2. [ ] emulator 渲染验：空设备→空态卡两 chip 呈现+手动添加表单弹出/三字段录入（非法 IP/非 64 位指纹格式校验态）；注入式验证走 S08（离线态发送禁用）；本机身份卡改名保存→快照 alias 变化（设置档持久）；多选模式进入/勾选/取消路径；快捷行 1 钮呈现（多选群发；无服务卡片/分享钮占位——零悬空）；下拉刷新指示呈现（快照重建即时刷新；emulator 组播不可用→刷新后仍空态+引擎错误行呈现——容错锚，即时 announce 挂真机如实标注）；页脚摘要文案随门卫档变化（联动设置页改档回切验证）。
3. [ ] i18n 键数校验过。
4. [ ] commit `feat(hmos): 设备首页——在线设备卡列表（收藏置顶/离线沉底 90s 单源）+本机身份卡+多选群发选择栏+空态手动添加（IP+端口+完整指纹三字段单播 register 探测）+下拉刷新快照重建与门卫摘要页脚`

### 任务 11：S04 发送·内容选择页（pages 域+装配接线）

Files:
- Create: `harmonyos/entry/src/main/ets/pages/ComposePage.ets`
- Create: `harmonyos/entry/src/main/ets/ui/viewmodel/ComposeViewModel.ets`
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（发送域键）

Interfaces:
- Produces: ComposePage（A 稿 S04：nav-head 返回+标题+「添加设备」chip→DevicePickerSheet(multi)；目标 chips 区可移除；内容类型分段条（文件/文本/剪贴板三分支——**本批文件+文本两分支**，剪贴板面板归阶段 4（D2 关联：粘贴导入属剪贴板功能域）；文件面板=file-row 卡+勾选+「+ 选择文件」（DocumentViewPicker 多选→URI 文件清单（fs.stat 取 size+文件名）→FileMetadata 构造+fileId→URI 映射随 dispatch.sendOutbound 的 fileSources 传递）；文本面板=textarea+说明（clipboard.txt 负载——文本发送包装逻辑本批入 OutboundSpec 构造：单文件 `clipboard.txt`/text/plain——B 稿 §8.4 发送侧约定归剪贴板功能域但文本面板发送即此形态，如实按 A 稿文本面板语义实现）；compose-bar 摘要+「发送」主按钮（使能=目标非空+内容非空）；发送动作→dispatch.sendOutbound/sendBatch→S05（**PIN 弹窗不在 S04 预判（D8 裁定甲，任务 11/16 就地口径统一引用）**——对端 PIN 启用态发送前无协议预知端点，弹窗统一由 401 流触发（任务 5 pinPrompt→任务 17 Overlay）：单台 PROMPT 策略遇 401 弹 PeerPinDialog 提交后原 spec 重入队；A 稿 5.2 触发面「发送遇 401 且未记住」为准确单源，S04 交互描述与 D8 冲突处以 D8 为准（A 稿 S04 与 D8 同步））；无目标/空内容两禁用态
- Consumes: `PeerView`、`makeFileMetadata(id, fileName, size, fileType, sha256, preview)`（真实签名）、`PeerPinMemory.loadPin`（出站 upload 路径 `?pin=` 拼装消费——TlsOutboundClient 构造注入的 loadPin 闭包经 AppHost 组装为 sessionPin 临时覆盖优先→PinStore（N2），S04 页面本体不调用（D8：发送前不预判））、`AppDispatch.sendOutbound(spec, fileSources)/sendBatch(specs, fileSources)`（I5：fileId→URI 映射随 dispatch 传递）、`OutboundSpec`（构造目标六字段）、`FilePicker`（@kit.CoreFileKit DocumentViewPicker）、fs（@kit.CoreFileKit——文件 stat/读块）

TDD 步骤:
1. [ ] 构建闸过+存量单测绿。
2. [ ] emulator 渲染验：目标 chips 增删；分段条两分支切换；文件选择器拉起（DocumentViewPicker 模拟器可用——PoC 批剪贴板/相册域之外未列缺陷）；选后 file-row 呈现+勾选/摘要联动（N 个文件·总量）；文本面板输入→摘要（字数→clipboard.txt）；发送禁用两态→使能；发送→S05 进入且批次页有该台记录（装配链 emulator 内环：executor 对 emulator 不可达——S05 呈失败态属预期容错（failureCode connection_lost——连接 8s 超时后落失败；渲染验覆盖失败态呈现链））；PIN 弹窗交互经任务 9 组件预览验（值流掩码/勾选/错误行），401 触发链凭证在任务 5 已 host 钉死（emulator 无 401 实测面——如实）。
3. [ ] i18n 键数校验过。
4. [ ] commit `feat(hmos): 发送内容选择页——目标 chips+文件/文本两面板（FilePicker 多选→元数据构造/clipboard.txt 文本包装）+发送使能与 PIN 前置链`

### 任务 12：S05 批次传输页（pages 域+装配接线）

Files:
- Create: `harmonyos/entry/src/main/ets/pages/BatchPage.ets`
- Create: `harmonyos/entry/src/main/ets/ui/viewmodel/BatchViewModel.ets`
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（批次域键 batch_*）

Interfaces:
- Produces: BatchPage（A 稿 S05：nav-head+汇总 chip 四态（发送中蓝/全部成功绿/全部失败红/部分成功 N/M 橙——BatchView.outcome 消费）；队列说明 note（并行上限 3 台）；逐台批次卡（32vp 设备图标+别名+状态行四分支（排队中/发送中 X%·速度/成功/失败·原因）+行内进度条三色+动作钮两态（进行/排队→取消；失败→重试））；底部 batch-foot（全部取消/完成回 S01））；逐台取消→dispatch.cancelOutbound→CancelOutcome 分档回显 Toast（本地撤销/已发取消请求两文案——R3）；失败重试→（需要 PIN 场景 peerPin 链）dispatch.retryOutbound；速度计算（进度差/时间窗——BatchViewModel 纯计算）；返回不中断（后台流+状态栏胶囊=任务 17 sbCapsule 组件——数据源同 LiveViewTracker 事件链（A 稿 5.8 蓝点脉冲+点击回链 S05））
- Consumes: `BatchView`/`TransferView`（出站方向投影）、`CancelOutcome`、`AppDispatch.cancelOutbound/retryOutbound`、`ProgressTrack`、`TransferBadge`

TDD 步骤:
1. [ ] 构建闸过+存量单测绿。
2. [ ] emulator 渲染验：单台/多台批次卡呈现（emulator 连接失败链：排队中→发送中→失败·原因 全链目验——connection_lost 失败终态渲染）；汇总 chip 四态（部分成功态经预览注入或手动混排场景）；取消按钮两态（queued 态点击→Toast 本地撤销文案；inFlight 态→已发取消请求文案——emulator 出站不可达时限时窗内点击可验 inFlight 分档）；重试钮（失败态呈现）；全部取消/完成钮；返回后台流（返回首页传输继续失败收尾——事件刷新批次页）。
3. [ ] i18n 键数校验过。
4. [ ] commit `feat(hmos): 批次传输页——逐台状态四分支+行内进度+汇总 chip 四态+取消分档回显与失败重试装配`

### 任务 13：S06 接收进度页+S07 完成态（pages 域+装配接线）

Files:
- Create: `harmonyos/entry/src/main/ets/pages/ReceiveProgressPage.ets`
- Create: `harmonyos/entry/src/main/ets/pages/DonePage.ets`
- Create: `harmonyos/entry/src/main/ets/ui/viewmodel/ReceiveViewModel.ets`
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（接收/完成域键）

Interfaces:
- Produces: ReceiveProgressPage（A 稿 S06：nav-head「接收中」+「实况窗同步中」徽章（实况窗本体挂任务 17/真机——徽章为 UI 态呈现）；接收卡（对端行+逐文件行（类型图标+文件名+行内进度+百分比）+26vp 大百分比+实时速度+总进度条渐变蓝）；返回不中断；接收中无取消钮（入站取消走对端发起——A 稿语义）；lock-hint 提示卡（点击收起））；DonePage（A 稿 S07：完成英雄卡（70vp 对勾圈弹性入场+落地徽章「已保存到 Download/AirLane」（文件态——「已写入剪贴板」紫徽章归阶段 4 随剪贴板判定域）+扩展块（重命名说明「同名冲突自动重命名」——判定源=SavedFileSummary.finalPath 的 basename≠fileName（SavedFileSummary 五字段无 renamed、StagingResult.renamed 不出 IncomingTransferHandler 传递面，以终名/原名对比呈现重命名事实——Minor5）））+底部双钮（查看历史→S02 方向预置/完成→S01）；失败态（红圈叉+失败原因+出站方向可重试入口））；进入路由：接收确认「接受」→S06；S06 完成/失败→S07；S05 全终态→用户进 S07
- Consumes: `TransferView`（incoming 方向投影：files/progress/failureReason）、`SavedFileSummary.finalPath`（重命名说明判定源——basename≠fileName 即呈现，Minor5）、`AppViewModel`、`ProgressTrack`

TDD 步骤:
1. [ ] 构建闸过+存量单测绿。
2. [ ] emulator 渲染验：接收确认接受后 S06 进入（经组件预览链或手动导航+快照注入态——接收流 emulator 不可达（TLSSocketServer connect 缺陷），页面渲染验走「快照投影注入」预览形态（PocDiscovery 组件预览节注入假 TransferView——开发验证面，不入产品路径））；逐文件行进度滚动目验（注入递增序列）；大百分比/速度呈现；完成→S07 英雄卡+落地徽章+重命名说明两态；失败态原因文案；双钮路由（S02 方向预置/S01）。
3. [ ] i18n 键数校验过。
4. [ ] commit `feat(hmos): 接收进度与完成态页——逐文件双轨进度+总进度渐变+完成英雄卡（落地徽章/冲突重命名说明/失败态）`

### 任务 14：S02 历史页（pages 域+装配接线）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/HistoryPage.ets`（空态根屏→全形态）
- Create: `harmonyos/entry/src/main/ets/ui/viewmodel/HistoryViewModel.ets`
- Create: `harmonyos/entry/src/main/ets/ui/viewmodel/HistoryFilter.ets`（过滤判定纯函数——无 ArkUI 装饰器，host 可测）
- Create: `harmonyos/entry/src/test/HistoryFilter.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（历史/筛选域键）

Interfaces:
- Produces: HistoryPage（A 稿 S02：头部大标题+清空按钮→ConfirmDialog（方向化文案）；方向分段条（接收/发送）→HistoryStore.queryRecent(direction, HISTORY_LIMIT_PER_DIRECTION) 拉全量后内存过滤；搜索框实时过滤（文件名/对端名不区分大小写）；时间 chips（全部/今天/近 7 天）；类型 chips（全部/图片/视频/文档/压缩包/剪贴板——A 稿 S02 六类）；记录行（38vp 类型图标+主名+方向化副行「来自/发往 X·时间·大小」+右侧徽章三态+失败原因展开行+失败行「重试」钮（仅出站+isRetryableFailure+retrySpecs 表可达（任务 5 内存表含 fileSources——进程重启后禁用）））；**成功行点击无动作（I1：打开/定位文件=揭示等价物归阶段 4（上位稿 §10 ⑨）——HistoryEntryRecord 八字段无源路径，本批不承诺打开行为；失败/取消态点击同无动作）**；清空→dispatch.clearHistory(direction)（当前方向全删——HistoryStore.deleteEntries 消费）+history_changed 刷新；空态（过滤无结果/无记录两空态）
  - `export function matchesHistoryFilter(record: HistoryEntryRecord, filter: { direction: 'incoming' | 'outgoing'; query: string; timeWindow: 'all' | 'today' | 'week'; fileType: 'all' | 'image' | 'video' | 'document' | 'archive' | 'clipboard' }, nowMs: number): boolean`（组合交集判定单源：搜索词大小写不敏感子串、时间窗按 finishedAtMs、**类型按 fileName 扩展名映射单源（Minor2：HistoryEntryRecord 八字段无 fileType——image=png/jpg/jpeg/gif/webp/heic、video=mp4/mov/avi/mkv、document=pdf/doc/docx/txt/md/xls/xlsx/ppt、archive=zip/rar/7z/tar/gz、clipboard=fileName `clipboard.` 前缀命中——扩展名映射表为类型判定唯一单源，无字段兜底双源）**）
- Consumes: `HistoryEntryRecord`（八字段）、`AppDispatch.clearHistory(direction)/retryOutbound(sessionId)`（I9 动作名）、`isRetryableFailure(failureCode)`、`ConfirmDialog`、`TransferBadge`

TDD 步骤:
1. [ ] 写失败测试 `HistoryFilter.test.ets`：`matches_caseInsensitiveQuery`（搜索词命中文件名/对端名大小写变体）；`matches_timeWindows`（today 边界=当日 0 点/week=近 7 天/all 恒真——注入 nowMs 钉边界）；`matches_fileTypeChips`（六类：image/video/document/archive 扩展名映射+clipboard 前缀命中+未匹配扩展归 document 外全不中（all 恒真）——扩展名映射单源钉死）；`intersection_semantics`（搜索+时间+类型三条件全过才真——组合交集）。
2. [ ] 跑验失败。
3. [ ] 实现纯函数（零 ArkUI 装饰器）。
4. [ ] 跑验过+构建闸+存量单测绿。
5. [ ] emulator 渲染验：方向切换两列表（注入历史记录——沙箱 DB 有记录：先经 S06 emulator 接收流不可行→经「自检台写入测试历史」入口（开发验证面）或 DB 初始空→空态链先验，记录态经自检台种子入口验（种子入口仅 dev 形态——自检台域不违演示物纪律（产品页零种子）））；搜索/时间/类型 chips 组合过滤；徽章三态+失败原因行；重试钮出站失败态呈现（进程内存 spec 可达时）；清空确认→列表空。
6. [ ] i18n 键数校验过。
7. [ ] commit `feat(hmos): 传输历史页——方向分段+搜索+时间/类型双 chips 组合过滤（判定纯函数单源）+三态徽章记录行+出站失败重试与方向化清空`

### 任务 15：S03 设置页+S12 PIN 设置+S09 信任管理（pages 域+装配接线）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/SettingsPage.ets`（空态根屏→全形态）
- Create: `harmonyos/entry/src/main/ets/pages/PinSettingsPage.ets`
- Create: `harmonyos/entry/src/main/ets/pages/TrustManagePage.ets`
- Create: `harmonyos/entry/src/main/ets/ui/viewmodel/SettingsViewModel.ets`
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（设置/PIN/信任管理域键）

Interfaces:
- Produces:
  - SettingsPage（A 稿 S03 本批分组（D2 裁决范围）：接收门卫组（radio-row 四档单选即点即切+Toast 回显→dispatch.setGate+config_changed 刷新页脚摘要）/安全组（「接收 PIN」行→S12（右值已开启/未设置）；「信任设备管理」行→S09（右值 N 台受信任·M 台已记 PIN））/通知组（三开关独立→SettingsSnapshot 持久）/通用组（设备名行→RenameSheet 本机场景（对端将看到——announce 别名联动）/语言行 zh_CN↔en_US 即时生效（应用偏好语言））/关于组（版本/协议版本「LocalSend v2.2 兼容」/开源声明→ConfirmDialog（MIT+NOTICE 说明）/开发自检台行——承袭任务 1）+后台策略脚注（A 稿 §10 后台常收边界文案）。剪贴板/截图/Web 分享三组不呈现（D2 归阶段 4 随本体）
  - PinSettingsPage（A 稿 S12：PIN 编辑卡（新 PIN+确认 PIN 双输入（掩码+数字键盘）+保存（4-16 位+两次一致校验→dispatch.saveOwnPin→AssetPinStore）/关闭 PIN（危险红字+ConfirmDialog 后果明示→dispatch.deleteOwnPin；**已关态再点关闭→Toast「接收 PIN 已是关闭状态」（A 稿 S12 状态分支——Minor12）**）+说明 note（asset 存储/修改即旧 PIN 失效/对端记忆作废重记语义文案））
  - TrustManagePage（A 稿 S09：受信任设备组（计数+manage-row：图标+别名+指纹前 8 位等宽+在线态+信任 Toggle（关=危险确认同 S08 语义）/已记住 PIN 设备组（计数+行+「清除」钮→dispatch.deletePeerPin(fingerprint)（I9 动作名——AssetPinStore 缓存+asset 双删））+两组空态引导文案；行点击→S08）
- Consumes: `SettingsSnapshot`（gate/notify 三开关/alias/language）、`AccessGate` 四值、`PeerPinMemory.listPinnedFingerprints()`、`PeerView.trusted`、`AppDispatch.setGate/saveSettings/saveOwnPin/deleteOwnPin/setTrusted/deletePeerPin`、`RenameSheet`、`ConfirmDialog`

TDD 步骤:
1. [ ] 构建闸过+存量单测绿。
2. [ ] emulator 渲染验：门卫四档单选即点即切（Toast 回显+S01 页脚联动）；PIN 行右值两态；S12 双输入不一致/长度不符 Toast 拦截+保存成功态+关闭 PIN 危险确认链+已关态再点关闭 Toast 分支（Minor12）；S09 两组空态（无信任无记忆）→有记录态（经自检台种子）；信任 Toggle 危险确认；PIN 清除钮；通知三开关持久（重进页回读）；语言切换即时生效（全屏文案切换目验）；开源声明对话框；自检台行可达。
3. [ ] i18n 键数校验过（双语切换本页即验键覆盖）。
4. [ ] commit `feat(hmos): 设置族三屏——门卫四档单选/接收 PIN 编辑（asset 存储）/信任与 PIN 记忆管理/通知开关/语言切换与开源声明（D2 范围：剪贴板/截图/Web 组归阶段 4）`

### 任务 16：S08 设备详情页（pages 域+装配接线）

Files:
- Create: `harmonyos/entry/src/main/ets/pages/DeviceDetailPage.ets`
- Create: `harmonyos/entry/src/main/ets/ui/viewmodel/DeviceDetailViewModel.ets`
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（详情域键）

Interfaces:
- Produces: DeviceDetailPage（A 稿 S08：detail-hero（64vp 大图标+别名+在线态·机型）+「发送文件」主按钮（离线禁用→S04 单目标）；属性组（备注名行→RenameSheet（本地显示层/留空清除恢复对端别名）+收藏 Toggle+信任 Toggle（关走危险确认「其 PIN 记忆将保留」）+**对端 PIN 本批两态（D8 裁定甲：对端 PIN 开启态无协议预知端点，橙锁「对端开启」态归联调批——不猜测呈现）**：已记住=绿锁+「已记住 PIN·不显示 PIN 值」+清除钮（dispatch.deletePeerPin）/未知=灰锁；）；连接信息组（kv 等宽行：地址 `ip:port`/协议 `HTTPS · LocalSend v2`/设备类型/**指纹完整值等宽呈现+复制钮（D7 裁定甲：完整 64 位十六进制展示（等宽可换行）+复制入剪贴板+Toast 回显——替代截断呈现，E2 指纹透明可见性）**）+说明 note（信任与 PIN 独立语义））
- Consumes: `PeerView`（全字段）、`resolvedAlias`、`AppDispatch.setTrusted/setFavorite/upsertNote`、`PeerPinMemory.listPinnedFingerprints()`（已记住态判定）、`RenameSheet`、`ConfirmDialog`

TDD 步骤:
1. [ ] 构建闸过+存量单测绿。
2. [ ] emulator 渲染验：在线/离线两态（发送钮禁用联动+图标沉底）；备注名改名保存→S01 列表别名联动；收藏 Toggle→S01 置顶联动；信任 Toggle+危险确认文案；PIN 两态行（已记住态经自检台种子指纹；值不显示——安全口径目验；灰锁未知态）；连接信息等宽排版；完整指纹 64 位呈现+复制钮（复制后剪贴板回验+Toast——D7）。
3. [ ] i18n 键数校验过。
4. [ ] commit `feat(hmos): 设备详情页——信任/收藏/备注名属性组+PIN 记忆两态（值永不显示）+等宽连接信息（完整指纹展示与复制）与发送入口`

### 任务 17：通知三场景/长时任务/实况窗接线与端到端收口（netstack 转正+收口）

Files:
- Create: `harmonyos/entry/src/main/ets/netstack/NotifyGateway.ets`
- Create: `harmonyos/entry/src/main/ets/netstack/LiveViewTracker.ets`
- Create: `harmonyos/entry/src/main/ets/netstack/BackgroundTaskGuard.ets`
- Create: `harmonyos/entry/src/main/ets/ui/components/SbCapsule.ets`（状态栏胶囊——I12 补 owning task：A 稿 5.8 蓝点脉冲+点击回链 S05/S06，数据源同 LiveViewTracker）
- Modify: `harmonyos/entry/src/main/ets/entryability/EntryAbility.ets`（装配启动+onNewWant 回链分发）
- Create: `harmonyos/entry/src/main/ets/ui/AppHost.ets`（EngineRuntime 设备件组装（真实件工厂：IdentityVault+PocCertIssuer/announcer/server/TlsOutboundClient 含 onUploadProgress 桥/三 store/AssetPinStore/sessionPin 实例构造）+EngineHooks UI 实现（ReceiveConfirmSheet/PeerPinDialog 驱动——OverlayState 挂起/恢复））
- Modify: `harmonyos/entry/src/main/ets/pages/Index.ets`（AppHost 挂载+Overlay 宿主层+ToastHost/Bubble/SbCapsule 全局呈现）
- Delete: `harmonyos/entry/src/main/ets/poc/notify/PocNotify.ets`、`poc/liveview/PocLiveView.ets`、`poc/bgtask/PocBackgroundTask.ets`（转正后删旧件；PocDiscovery 对应自检台节改指 netstack 新件——import 修正）
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（三 PoC 件 import 改指 netstack 转正件）
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（通知/实况窗域键 notify_\*/liveview_\*/menu_\*）
- Modify: `harmonyos/entry/src/main/module.json5`（requestPermissions 增通知相关声明（如需）——核对 notificationManager 权限面）

Interfaces:
- Produces:
  - `NotifyGateway`（notificationManager 生产形态：`async ensurePermission(): Promise<boolean>`（requestEnableNotification+拒绝后 openNotificationSettings 引导）/`publishIncomingRequest(request: IncomingRequest, sessionId: string): void`（Ask 档后台可操作通知：接受/拒绝动作钮 WantAgent 拉起+parameters 携带 sessionId；前台态不发布系统通知（Overlay 直弹））/`publishTransferResult(kind: 'completed'|'failed'|'cancelled', summary: string, wantParams): void`（三场景之二——点开定位 S02/S07；前台态传输结果呈现走 S05/S06/S07 页面本体，A 稿 5.7 应用内通知卡预演形态随剪贴板/Web 场景归阶段 4）/`publishPersistent(onlineCount: number): void`（常驻「AirLane 运行中」——menu 域键））
  - `LiveViewTracker`（`startProgress(direction: 'incoming'|'outgoing', peerAlias: string, fileCount: number): void`/`updateProgress(percent: number): void`/`finish(kind: 'completed'|'failed'): void`——PocLiveView PROGRESS 模板转正；100ms 引擎节流+实况窗频控再节流（PoC 定值承袭）；运行挂真机（模拟器形态 PoC 已验））
  - `BackgroundTaskGuard`（`begin(context): Promise<void>`（DATA_TRANSFER startBackgroundRunning）/`end(): Promise<void>`——起停挂接传输事件（首个会话入窗起/全终态止））
  - `SbCapsule`（状态栏胶囊组件——I12 owning task 落实：传输中前台可见实况胶囊（蓝点脉冲+方向图标+「发送中/接收中 X%」+A 稿 5.8 形态），点击回链对应传输页（S05/S06——导航意图经 AppViewModel）；数据源同 LiveViewTracker 事件链（与实况窗同源数据，A 稿 5.8）；无活跃传输不呈现；挂 Index 宿主层）
  - `EntryAbility`：onWindowStageCreate→AppHost 组装（identity=IdentityVault(PocCertIssuer).load（失败→RuntimeStatus error 容错）→EngineRuntime.start 后台启动不阻塞 loadContent）+Index 挂载；`onNewWant`（通知/实况窗/卡片回链：want.parameters 目标路由（session/receive/history）→AppViewModel 导航意图（S05/S06/S02）——路由参数常量单源 `WANT_ROUTE_KEY`）
  - `AppHost.ets`：EngineHooks.incomingDecide=OverlayState 挂起 ReceiveConfirmSheet（onBackPress=拒绝）→用户决策 resolve；**60s 超时 UI 收尾通知链（I7）**：协议超时唯一源=服务器 awaitDecisionOutcome（race），AppHost 挂起确认卡时起同值兜底计时器（常量 `INCOMING_DECISION_TIMEOUT_SECS` 单源消费——非第二协议超时源，仅 UI 收尾呈现）→超时→ReceiveConfirmSheet dismiss+Toast「已超时自动拒绝」；pinPrompt=PeerPinDialog 挂起（提交→resolve `{pin, remember}`（记住勾选态——I4；remember=false 时本次 PIN 经 sessionPin 临时面随重试会话携带（N2）——A 稿 5.2「不记忆仅本次使用」兑现链：hold→loadPin 临时覆盖优先→重试 settle 释放）/取消或遮罩点击→resolve null）；**RejectBubble 触发链（Minor11）**：消费任务 3 authorize REJECT 拒收事件（`reject:<fingerprint>` payload）→`rejectBubbleEligible(seen, fingerprint)` 每设备首现一次判定（fingerprint 去重——事件文法无 sessionId 段的等价粒度）→首现气泡/复现降级 Toast（A 稿 5.6）；NotifyGateway 消费（后台态 Ask 请求→可操作通知；前台态 Overlay 直弹——前后台判定 onForeground/onBackground 桥）；SbCapsule 挂 Index 宿主层（数据源同 LiveViewTracker）
- Consumes: `EngineRuntime`/`EngineHooks`/`OverlayState`、notificationManager/WantAgent（API 面）、Live View Kit、backgroundTaskManager（DATA_TRANSFER）、`PocCertIssuer.issue(alias: string): Promise<IdentitySource>`（CertIssuer 真实签名——IdentityVault 构造注入）、`IdentityVault(issuer: CertIssuer)`+`load(context)/materializeKeyFile()/cleanupKeyFile(path)`（真实签名）、`MulticastAnnouncer` 真实签名（构造 `(sendRegister: (address, port, own) => Promise<void>, log: (line) => void)` 两参；`start(identity, registry, deviceModel, announcePayload)` 四参）、`HttpServerSubset.start` **九参**（第八参 decisionResolver+第九参 onSessionEstablished——会话生命周期双钩装配）、`TlsOutboundClient` 构造七参（含 onUploadProgress；loadPin 闭包由 AppHost 组装为「sessionPin.resolve 临时覆盖优先→pinStore.load 持久记忆」——N2 本次 PIN 重试通道装配面，OutboundSpec 无 pin 字段、loadPin 为出站 PIN 取值唯一口）+`register(host, port, own, expectedFp): Promise<ExchangeOutcome>`（出站 register 真实链路——sendRegister 注入与手动添加探测共用）、`INCOMING_DECISION_TIMEOUT_SECS`（AppHost 超时兜底计时器常量单源）

TDD 步骤:
1. [ ] 构建闸过+存量单测绿（三转正件设备 API 壳 host 不测；判定纯函数（通知场景映射 `noticeScenario(terminalState, foreground)`、拒收气泡降级判定 `rejectBubbleEligible(seen, fingerprint)`——Minor11 若抽出则 host 钉死：同设备（同 fingerprint）第二次起 false））。
2. [ ] emulator 端到端渲染走查（收口清单）：启动→Index 三页签+空态+引擎容错行（组播 bind 失败态如实呈现）；设置改门卫档→S01 页脚联动；自检台全功能无回退（三 PoC 件转正后）；通知授权请求呈现（首次启动 Ask 场景模拟——通知发布 emulator 可验（notificationManager 模拟器可用——PoC 批已验））；实况窗形态（PocLiveView 转正后模拟器预览链——如实标注运行验收挂真机）；回链走查（通知点击→onNewWant→导航意图——emulator 通知点击链可验（WantAgent 拉起））；**sbCapsule 呈现（I12：传输事件注入态——蓝点脉冲+方向图标+百分比+点击回链 S05/S06；无传输不呈现）**；**决策超时 UI 收尾链（I7：确认卡挂起 60s 无操作→自动 dismiss+Toast「已超时自动拒绝」——协议超时单源在服务器，走查验 UI 收尾呈现）**；**拒收气泡触发链（Minor11：TrustedOnly 档 REJECT 事件注入→首现气泡+「去信任」/同设备二次→降级 Toast）**。
3. [ ] i18n 键数校验+全批键引用扫描（grep 页面源零硬编码中文——PoC 自检台与注释除外；验证命令 D 扩充口径）。
4. [ ] commit `feat(hmos): 通知三场景与实况窗接线收口——可操作通知/WantAgent 回链/DATA_TRANSFER 起停/状态栏胶囊/决策超时 UI 收尾链/拒收气泡触发链/引擎设备件组装与 UI 决策桥（PoC 三件转正）`

## 真机挂起项专节（本批运行时验收的显式边界）

**host 单测+构建闸+emulator 渲染清单为当前可验验收面；以下验收明确挂起
真机（HarmonyOS 7 设备到位后由统一验证模式回执；挂起≠完成）：**

1. **双向互传验收**（上位稿 §10 阶段 3+A 稿 §12 互操作硬闸）：鸿蒙↔
   AirLane macOS/Windows/官方 LocalSend 手机端发+收各一次；门卫四档
   逐档+信任链（加信任→TrustedOnly 拒转放行/撤信任→复拒）；PIN 三档
   （无 PIN 放行/错缺 401/对 PIN 放行）+记住后免弹+对端改 PIN 作废
   重记；多选群发 3 台以上（K=3 排队边界）；取消分档抓包（queued 零
   远端报文/inFlight 对端收 /cancel）；三态汇总与明细一致；历史完整
   落库；PIN 值全程不外露复核；**空组播环境单播 register 手动添加
   （D7 三字段录入含完整指纹）后互传成功（A 稿 §12 发现行硬闸——I10
   增补，与 D7 录入面联动）**。
2. **模拟器 netstack 平台缺陷 5 项承袭**（PoC 批诊断已档）：组播
   addMembership（emulator 上 S01 恒空态+引擎错误行——容错锚已建但
   发现链不可验；**下拉刷新即时 announce 触发面随组播链挂真机（D10
   裁定甲：本批下拉刷新=registry 快照重建，即时 announce 真机验）**）；
   出站 TLSSocket 接收路径（S05 emulator 呈失败态）；
   入站 TLSSocketServer connect 回调（S06/接收流 emulator 不可达——
   接收流渲染验走预览注入形态）；剪贴板 getData（阶段 4 域零接触）；
   卡片 FormExtension（阶段 4 域零接触）。
3. **真 fs 落盘与沙箱目录链路**：DeviceStagingEnv 真 fs 路径（.part→
   fsync→sha256→原子改名）+落盘目录用户可见性/「文件」App 定位/相册
   媒体库刷新（photoAccessHelper 分流归阶段 4）——emulator 沙箱写入
   可部分验（自检台既有链路），系统可见面挂真机。
4. **asset 持久化链路**：IdentityVault（私钥/证书存取+明文 key 临时
   文件用后即删）+AssetPinStore（本机 PIN+对端记忆双域）——asset
   API 运行需设备/模拟器实测（模拟器 asset 可用性未档，如实挂真机）。
5. **大文件吞吐与峰值**（候选 A 风险项）：ArkTS 流式收发 GC 压力/
   1GiB body 上限/长传输（>10 分钟）DATA_TRANSFER+实况窗持续更新
   硬约束实测。
6. **NDK FFI 证书签发**（阶段 2 D1 两步走承袭）：本批 emulator 装配用
   PocCertIssuer 预置证书（每包同指纹——仅联调形态）；NDK OpenSSL FFI
   生产签发（每设备唯一指纹）真机批前补齐——**真机互传验收前必须
   落地**，否则指纹唯一性破绽带入验收。
7. **实况窗真实运行**：前台服务合约创建+频控+进程存活依赖+锁屏/
   通知中心/胶囊三位一体——模拟器形态在位（PoC），生产链路挂真机。
8. **通知真实触达**：后台态 Ask 可操作通知拉起决策/三场景通知点击
   回链/常驻通知点按——emulator 部分可验（授权+发布），后台行为挂
   真机。

## 验证命令（每任务通用闸——执行席 DevEco 环境跑）

- **A host 单测**（逻辑任务当前可验验收面）：
  ```bash
  cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' test --mode module -p product=default
  ```
  （`entry/src/test/` LocalUnit 形态；DEVECO_SDK_HOME 须显式注入，shell
  不继承用户级变量；本批结束时**存量用例全绿零回退**——回执时逐文件
  `grep -c "it("` 计数与阶段 2 交付基线核对（Minor6：不锁死文档内数字
  口径，以「全绿零回退+计数回执核对」为验收语义）+新增全数通过）
- **B 构建闸**：
  ```bash
  cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' assembleHap --mode module -p product=default
  ```
  （SignHap 无签名配置跳过属预期——模拟器装机免签名）
- **C emulator 装机+渲染验**（UI 任务验收面）：构建闸产物 HAP 经
  DevEco Device Manager 模拟器装机（或 `hdc install <产物 HAP 路径>`）
  →逐屏渲染清单走查（各任务「渲染验」步骤所列项逐项回执：截图+文字
  确认）；走查结论不含协议面判断（模拟器 netstack 平台缺陷承袭）。
- **D i18n 键名集合一致性+键引用扫描**（每 UI 任务尾步；过程产物不入库；仓库根执行）：
  ```bash
  node -e 'const fs=require("fs");const keys=p=>new Set(JSON.parse(fs.readFileSync(p,"utf8")).string.map(s=>s.name));const b=keys("harmonyos/entry/src/main/resources/base/element/string.json"),z=keys("harmonyos/entry/src/main/resources/zh_CN/element/string.json"),e=keys("harmonyos/entry/src/main/resources/en_US/element/string.json");const same=(x,y)=>x.size===y.size&&[...x].every(k=>y.has(k));console.log(same(b,z)&&same(b,e)?"三目录键名集合一致 "+b.size:"键名集合不一致");process.exit(same(b,z)&&same(b,e)?0:1)'
  node -e 'const fs=require("fs"),path=require("path");const keys=new Set(JSON.parse(fs.readFileSync("harmonyos/entry/src/main/resources/base/element/string.json","utf8")).string.map(s=>s.name));const bad=[];const walk=d=>{for(const f of fs.readdirSync(d)){const p=path.join(d,f);if(fs.statSync(p).isDirectory()){walk(p);}else if(p.endsWith(".ets")){const t=fs.readFileSync(p,"utf8");for(const m of t.matchAll(/\$r\((.)app\.string\.([A-Za-z0-9_]+)\1\)/g)){if(!keys.has(m[2])){bad.push(p+":"+m[2]);}}}}};walk("harmonyos/entry/src/main/ets");console.log(bad.length===0?"页面 $r 键引用全部存在":"悬空引用 "+bad.join(", "));process.exit(bad.length===0?0:1)'
  ```
  （第一条：三目录**键名集合**一致（同名集合蕴含同数且防同名漂移——Minor7 升级自键数比较）；第二条：扫描全部 `.ets` 源内 `$r('app.string.*')` 引用（正则以 `.` 匹配引号字符+`\1` 反向引用——脚本内零单引号字面量，shell 单引号串可直跑），引用键在 base 键集不存在即悬空引用失败——两命令均过才通过。现状基线注记：任务 1 前存量 `Index.ets` 引用的 `app_name` 键尚未入库（任务 1 导航域键新增），UI 任务从任务 1 起跑此闸即消零）

## 前轮评审 15 Minor 处置清单（逐项去向索引）

> 前轮评审（2C+15I+15M，处置回写于 git 8e6bdf5）的 Minor 逐项去向
> 索引：15 项落点如下（6 项 Minor1/3/4/8/9/14 原始意见经协调席据前轮
> 评审报告补录，处置均已在 8e6bdf5 落位）。

| 编号 | 去向 |
|---|---|
| Minor1 | 原始意见：authorize 返回枚举 ALLOW 与 AuthorizationDecision.ACCEPT 混写易误读。处置：任务 3 authorize 注记 AccessDecision 三值 REJECT/AWAIT_DECISION/ALLOW 映射到 AuthorizationDecision.ACCEPT 语义（line 271，无独立 ACCEPT 枚举值） |
| Minor2 | 任务 14 `matchesHistoryFilter` 类型判定按 fileName 扩展名映射单源（image/video/document/archive 扩展名表+clipboard 前缀命中；HistoryEntryRecord 八字段无 fileType，无字段兜底双源） |
| Minor3 | 原始意见：startedAtMs 与 enqueuedAtMs 同族无消费字段应一并处置。处置：随 D3 裁定甲一并删除（line 320，OutboundQueue.ets 两字段零断言依赖已核——grep 全仓仅内部赋值无测试引用，OutboundQueue.test.ets 零清理项，随验证命令 A 回归跑验） |
| Minor4 | 原始意见：出站进度回调注入点表述含糊（streamUploadBody 是否改签名）。处置：任务 5 TlsOutboundClient 第 7 参 onUploadProgress 注入点=uploadFile 内 streamUploadBody 的 sendChunk 回调闭包按累计字节/总长计 percent，streamUploadBody 导出签名与循环不改（line 319/357） |
| Minor5 | 任务 13 重命名说明判定源=SavedFileSummary.finalPath 的 basename≠fileName（五字段无 renamed、StagingResult.renamed 不出 IncomingTransferHandler 传递面） |
| Minor6 | 验证命令 A 存量用例验收口径=全绿零回退+逐文件 `it(` 计数回执核对（不锁死文档内数字） |
| Minor7 | 验证命令 D 三目录键名集合一致+页面 `$r` 键引用悬空扫描（升级自键数比较） |
| Minor8 | 原始意见：historyEntriesFromOutbound 落点文件不明。处置：落 OutboundCoordinator.ets 纯函数（line 318 Create/340 导出签名，与接收侧 ReceiveCoordinator 内 historyEntriesFromIncoming 同构分置，出站终态→历史记录映射单文件） |
| Minor9 | 原始意见：awaitDecisionOutcome 的 resolver reject 路径未定义（异常外溢炸请求）。处置：reject→catch→null（declined 语义，异常不外溢）+测试 awaitDecisionOutcome_rejectYieldsNull 钉死（line 300 实现/309 测试） |
| Minor10 | 任务 7 AppViewModel 薄壳化（stale/快照合并判定落 runtime 纯函数，@ObservedV2 类仅持 @Trace 状态与转发） |
| Minor11 | 任务 17 RejectBubble 触发链（`rejectBubbleEligible` host 钉死+TrustedOnly 走查项；任务 9 组件+任务 3 authorizeRejectEmitsEvent 事件源联动）——事件文法经本轮 re-评审裁定修正为 `reject:<fingerprint>`（N1） |
| Minor12 | 任务 15 S12 已关态再点关闭→Toast「接收 PIN 已是关闭状态」分支 |
| Minor13 | 任务 2 `PEER_ONLINE_TIMEOUT_MS=90000` 定义（S01 离线沉底判定单源）+任务 10 消费 |
| Minor14 | 原始意见：pendingDecision 计时锚与 beginSession 机器登记语义重叠易混。处置：两语义分离澄清——pendingDecision 仅转发 decide 零自设超时、不构造机器不消费 enteredAwaitingAtMs；机器登记唯一经 beginSession/onSessionEstablished，超时计时锚唯一为服务器 awaitDecisionOutcome race 起点（line 273/300） |
| Minor15 | 任务 10 快捷行 4 钮本批 1+3 校正（单目标发送经设备行点击进 S04，非快捷行承载） |

## 决策点（D1-D10 均已 BOSS 拍板甲）

> D1-D6 为初稿决策点（BOSS 2026-12-21 初版确认均甲）；D7-D10
> 为本评审环裁定点（BOSS 已拍板均甲，裁定结果与 A 稿及对应任务全文
> 同步，
> 全文口径以裁定为准）。

| # | 议题 | 选项 | 推荐 | 理由 |
|---|---|---|---|---|
| D1 | UI 导航承载 | 甲：Navigation+Tabs（NavDestination 二级栈）乙：router.pushUrl 平铺 | **已裁定：甲**（BOSS 2026-12-21 初版确认） | A 稿 §9 最终态 md/lg 断点=Navigation 分栏（S01→S08 push 转分栏联动）；router 平铺未来必迁移；页签级 Tabs+二级 Navigation 与 A 稿 §2 页面栈语义同构；PocDiscovery 保留 router 独立页（开发验证面不迁） |
| D2 | 设置页分组范围 | 甲：本批=门卫/安全（PIN+信任）/通知/通用/关于；剪贴板/截图/Web 分享三组整组归阶段 4 随功能本体乙：三组做占位行（呈现禁用态+「阶段 4」引导） | **已裁定：甲**（BOSS 2026-12-21 初版确认） | 乙的「有开关无功能」悬空态违反 A 稿 §10 权限降级「能力边界明示不静默」的精神（明示应随能力本体同批）；甲零悬空引用；上位稿 §10 阶段 4 明列④⑤⑬归批 |
| D3 | M9 enqueuedAtMs 处置（阶段 2 记档「接线消费或删」） | 甲：删字段（OutboundQueue/OutboundEntry 同步清理）乙：消费入排队时长统计（历史 reason/批次页显示排队时长） | **已裁定：甲**（BOSS 2026-12-21 初版确认） | MVP 无排队时长需求面（YAGNI）；保留无消费字段=记档永续；未来要统计时 git 可寻回；删除面小（core 一字段+无既有断言） |
| D4 | S09 信任管理/S12 PIN 设置归属 | 甲：归本批（计划任务 15 含两屏）乙：归阶段 4（设置页两行暂不可跳/右值仍呈现） | **已裁定：甲**（BOSS 2026-12-21 初版确认） | 信任链与 PIN 三档是阶段 3 验收口径（门卫四档+PIN 双向）的管理面闭环——验收需要的「加信任/清 PIN 记忆/改本机 PIN」操作无落点则验收不可执行；两屏体量小（两组列表+一编辑卡） |
| D5 | i18n 键表范围 | 甲：本批屏域键先行（8 屏+覆盖层+设置族域键），全量键表对账（macOS AirLaneLocalization.swift 主源平移）归阶段 4 收口乙：本批全量平移 | **已裁定：甲**（BOSS 2026-12-21 初版确认） | 全量平移（约数百键）大量键无消费屏（悬空键违反零悬空引用纪律——键引用扫描会暴露未用键）；i18n 功能全集验收（§8.12 全 UI 无硬编码+两语无缺键）对**已实现屏**本批即验（验证命令 D+键引用扫描），全量归阶段 4 收口时对账 |
| D6 | 接收落盘目录形态 | 甲：沙箱 `filesDir/Download/AirLane` 固定（本批钉值）乙：本批做 DocumentViewPicker+persistPermission 授权目录链路 | **已裁定：甲**（BOSS 2026-12-21 初版确认） | PoC 批已验沙箱链路（「PoC 定形态」口径兑现）；授权目录是 A 稿 §10 独立能力面（重激活/失效重授权 UI 链路）体量独立成批；用户可见性/媒体库分流已列真机挂起+阶段 4；乙拖 MVP 主线 |
| D7 | 手动添加录入面字段 | 甲：录入 IP+端口+**完整指纹**三字段（D7）乙：仅录 IP+端口，指纹从 register 响应自动取 | **已裁定：甲**（BOSS 2026-12-21） | 乙=指纹未验先信（先入表后比对，E2 fail-closed 被架空为先放行后断连）；甲录入即声明预期指纹——register 探测对 expectedFp 自比断连同 E2 单档不破（空/失配不发送）；A 稿 S08 完整指纹展示+复制与裁定同步（详情页可核验录入值）；任务 10 录入面/任务 7 addManualPeer 按此实施 |
| D8 | 对端 PIN 开启态的 UI 预知 | 甲：S04 发送不预判弹窗、统一 401 触发 PIN 流；S08 本批两态（已记住绿锁/未知灰锁——对端开启态无协议预知端点，不猜测呈现）乙：发送前探测/盲猜对端 PIN 开启态预判弹窗（S08 橙锁三态全量） | **已裁定：甲**（BOSS 2026-12-21） | LocalSend v2.2 无「查询对端 PIN 启用态」端点（零私有扩展红线）——乙必引入私有探测或盲猜；401 触发流是协议真实信号（任务 5 pinPrompt 链已 host 钉死）；任务 11/16 就地口径统一引用本裁定；A 稿 S04/S08 与裁定同步 |
| D9 | UI 形态单源载体 | 甲：A 稿文字规格+token 表为唯一可执行单源；原型（BOSS 已确认的评审介质）不入仓、不引为实施与验收依据乙：原型入仓作实施对照物 | **已裁定：甲**（BOSS 2026-12-21） | 原型为一次性确认介质（演示物需剔除/px↔vp 平移/与鸿蒙规范冲突需裁决——三重转写成本）；A 稿文字规格已含全部状态分支与 token 钉值；入仓对照物=第二单源漂移风险；Constraint 10 与裁定同步、A 稿 §1 口径同步 |
| D10 | DiscoverNow 下拉刷新语义 | 甲：本批降级为 registry 快照重建（快照+online 阈值判定即时刷新），即时 announce 触发挂真机（模拟器 addMembership 缺陷不可验——不扩红线不改 MulticastAnnouncer）乙：为模拟器可验实现即时 announce 旁路 | **已裁定：甲**（BOSS 2026-12-21） | 乙=为绕过模拟器平台缺陷改实现形态（红线明令禁止）；快照重建本体 emulator 可验（渲染清单覆盖）；announce 触发面真机验（挂起项 2 已增补联动）；任务 10 下拉刷新按此实施 |

## 全批验收（阶段 3 完成判据）

- host 单测全绿：存量用例全绿零回退（逐文件 `grep -c "it("` 计数回执
  与阶段 2 交付基线核对——Minor6 口径）+本批新增（快照/接收协调器/
  历史记录映射/服务器门/出站编排/历史过滤/持久化映射/引擎装配）全数
  通过（验证命令 A）。
- 构建闸 0 错误（验证命令 B；33 任务绿口径承袭）。
- emulator 渲染清单全项回执：8 核心屏+设置族两屏+覆盖层七件+SbCapsule
  逐项（验证命令 C 各任务清单汇总）；接收流/发现链的模拟器不可达面如实
  标注（走预览注入形态验渲染、协议结论零声明）。
- i18n 三目录键名集合一致+页面 `$r` 键引用零悬空（验证命令 D——
  Minor7 口径）+页面源零硬编码文案（键引用扫描 grep——PoC 自检台
  与注释除外）。
- **会话生命周期钩子链闭合凭证（C1）**：即时放行与 AWAIT 决策完成
  两路径机器登记均有落点——任务 3（sessionLifecycle_instantAccept_
  RegistersMachine+onProgress_drivesMachineAfterEstablishment）+任务 4
  （onSessionEstablished 双钩）+任务 7（sessionEstablishedHook_
  registersIncomingMachine 装配闭环）三任务测试在档。
- **终态容错无撞车凭证（C2）**：任务 3 unknownOrTerminalSession
  CallbacksAreNoOp（未知/已终态 no-op）+任务 4 摘表通知时序（M3 422
  摘表/M4 回收摘表/cancel 在表才通知三路径）——同会话二次 onFailed
  /迟到 cancel 不抛，M3 与 M4 状态机不变量③不撞车。
- M3-M6/M9 记档逐项销项：grep 阶段 3 代码「阶段 3」「M3」「M4」「M5」
  「M6」「M9」记档注释清零（接线完成后注释改为最终形态描述或删除）。
- Constraint 7 接线凭证：引擎级序号单测（任务 5 queueEventReNumbered_
  byHub+任务 7 snapshotRefresh 守卫）在档；UI 无会话级/队列级序号
  消费（grep 核 ViewObject/ViewModel 无 lastSequence 直引机器）。
- PoC 资产处置表落实：三件转正删旧+PocDiscovery import 修正无回退；
  poc/ 其余件零接触。
- 真机挂起项专节 8 项**未执行且如实标注**（挂起≠完成）；真机批回执后
  销项。
- Commit 逐任务白名单 add，零 `-A`；全批不碰 macos/windows；scope=hmos
  （NAMING.md 随任务 1）。

## 红线（实施中任何时点违反即停下上报）

- 协议 wire 形态与 protocol.md 冲突时以规范为准并回写 ai-spec，不自创
- 零私有扩展；campus fallback/download API/Web 分享不做（归阶段 4）
- 安全面降级（E2 绕过/判序变动/PIN 泄露路径）显式呈报禁静默
- PIN 值永不入日志/事件/UI 状态/断言文本
- GPL 区零复制；macOS 键表仅语义参考不复制代码结构
- 模拟器跑不通的 netstack 行为按「平台缺陷挂真机」处置，不为绕过模拟
  器缺陷改协议语义或砍安全档
- 阶段 2 core/netstack/policy 交付面除本计划明列的三处文件改动（任务 4
  服务器接线（start 追加 decisionResolver+onSessionEstablished 两参、
  摘表/cancel 通知时序改造均在 HttpServerSubset.ets 单文件内）/任务 5
  出站进度回调（sendChunk 闭包计数，streamUploadBody 导出签名不改）/
  任务 5 队列字段处置（D3：enqueuedAtMs+startedAtMs 删除，零断言依赖
  已核））外零改动（任务 17 为 netstack 新建转正件+删除 poc/ 旧件，
  不动既有交付面）；改动处存量断言逐字保锚零回退
- UI 域零演示种子零模拟计时器（A 稿 §1 剔除清单）；「组件预览/种子
  历史」仅存于 PocDiscovery 自检台域（开发验证面）
