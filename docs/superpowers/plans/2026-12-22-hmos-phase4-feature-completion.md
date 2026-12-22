# AirLane 鸿蒙客户端阶段 4 功能补齐批实施计划（最终态全集收口）

日期：2026-12-22 ｜ 状态：定稿（评审-修复闭环全闭合：receiving-code-review 处置全采纳，4 Critical+8 Important+6 Minor 评审意见全数修复无技术反驳；可派工实施）
分支：doc/hmos-phase4-plan（自 main ca06ed1 拉出）｜ 执行席：鸿蒙施工席（Windows 开发机 + DevEco Studio 26 / HarmonyOS 7 模拟器；任务书自包含交付模式）
派工席位：协调席（本计划为「实施者无法独自做出的决策」集合，非代码转录）

## Header

- **Goal**：鸿蒙端 13 项功能全集收口（上位稿 §10 阶段 4）：④剪贴板双向同步（D1 甲：
  发向=粘贴导入用户可见交互，收向=自动写回+抑制门/3 秒去重窗）⑤Web 分享 53319
  （D3 甲：仅分享页形态——HTML 上传+下载列表+口令/token，不做 LocalSend 规范
  download API）⑥QR 呈现（@ohos/qr-code-generator 裸矩阵，扫码侧 D8 不做）⑬截图
  监视（D2 甲：媒体库根订阅+DISPLAY_NAME 模式+date_added 新鲜度窗）＋⑦历史揭示
  等价（源路径入史，D7 甲：重试规格持久化重启可用）⑧设置三组+下载目录行（D5 甲：
  授权目录默认+沙箱兜底）⑨揭示等价物（预案实现+跳转形态挂真机）⑩ShareExtension
  双向（接收转正+发起侧隐式 Want）⑪常驻通知完整形态+S14 服务卡片（2×4 主+2×2
  上架必含）⑫i18n 全量键表对账（D5 甲：macOS 主源语义平移+四新域）＋一多收口
  （D4 甲：md 分栏+lg 侧边页签+全屏流居中限宽）＋次级记档（S01 快捷行 4 钮/S04
  第三分支剪贴板）。真机互操作硬闸验收（A 稿 §12）**明确挂起真机（挂起≠完成）**；
  当前可验验收面=host 单测全绿零回退+构建闸+emulator 渲染清单+i18n 三目录对账。
- **Architecture**：架构 A 定档承袭（纯 ArkTS 收编 App 进程）+三段分层承袭：
  runtime/ 装配逻辑（host 单测可验，零设备 API 直依，依赖全注入）、store/ 与
  netstack/ 设备壳、ui/ 与 pages/ ArkUI 层（@ObservedV2 MVI）。阶段 2/3 core/
  netstack/policy 接口全消费不重写；既有交付面改动走本计划白名单（Global
  Constraint 9 明列）。新功能域沿同构分层落地：剪贴板判定/抑制门/Web 访问控制/
  截图规则/QR 矩阵=runtime 纯函数（PoC 纯函数转正先例，阶段 2 计划:177-180），
  pasteboard/photoAccessHelper/TCPSocketServer/picker/want=netstack 设备壳（PoC
  件转正），屏与组件=pages/ui。设备服务接入沿用 EngineParts 注入面（可选件
  null 兜底，host fake 同形可观测）——runtime 零设备 API 直依纪律不破。
- **Tech Stack**：ArkTS（Stage 模型，API 26）、ArkUI V2（@ObservedV2/@Trace）、
  Navigation+Tabs（D1 阶段 3 选型，D4 本批断点收口）、pasteboard/photoAccessHelper/
  fileshare.persistPermission/DocumentViewPicker/Form Kit/ShareExtensionAbility/
  notificationManager、TCPSocketServer（明文 53319）、hypium host 单测
  （`entry/src/test/` LocalUnit 形态）、hvigorw CLI。三方依赖零新增
  （`@ohos/qr-code-generator` ^2.0.3 MIT 存量已声明；需引新库停下上报协调席）。
- **Spec 路径**（单源，冲突以 spec 为准）：
  - `docs/superpowers/specs/2026-12-20-harmonyos-ui-design.md`（A 稿：15 屏逐屏
    规格/§7 映射表/§8 i18n 域/§9 一多断点/§10 权限降级/§1 演示物剔除——UI 单源）
  - `docs/superpowers/specs/2026-12-20-harmonyos-core-logic.md`（B 稿：§8.3 Web/
    §8.4 剪贴板与截图/§9 选型表/§10 持久化/§12 裁决——逻辑单源）
  - `docs/superpowers/specs/2026-12-11-harmonyos-client-research-design.md`（上位
    稿：§8 功能全集 13 项验收口径/§10 阶段 4 范围/§11 留裁决）
  - `docs/superpowers/plans/2026-12-21-hmos-phase3-core-transfer.md`（阶段 3 计划：
    deferred 项单源——D2 设置三组:741/D5 i18n:744/D6 授权目录:745/Constraint 11
    一多:114-115/真机挂起专节:639-679/Minor 清单/D7 重试持久化:335）
  - 阶段 3 实际代码（main ca06ed1 `harmonyos/entry/src/main/ets/`）——Consumes
    签名事实源
  - `ai-spec/protocol.md`（协议事实源）、`docs/NAMING.md`（命名宪章——新命名
    先入宪，任务 1 落地）、macOS `AirLaneLocalization.swift`（仅 i18n 键表语义
    主源参考，不复制代码结构）
- **For agentic workers**：REQUIRED SUB-SKILL superpowers:subagent-driven-development
  / executing-plans，Steps checkbox。逻辑任务（1-11 中带测试的任务）持
  test-driven-development 纪律（红绿法：先写失败测试、跑验失败、最小实现、跑验过、
  commit——顺序不可跳）；UI 任务（12-20）验收=构建闸+emulator 装机渲染清单
  （每屏逐项走查回执），不写 host 单测；测试形态一律 hypium `describe/it/expect`
  （`entry/src/test/` LocalUnit）；逐任务小步推进，每任务独立 commit。

## Global Constraints（逐行钉值，全部任务的硬边界）

1. **基线承袭**：HarmonyOS 7、API 26 唯一基线不向下兼容；bundleName
   `com.believems.hmos.airlane`；deviceType=mobile（module.json5 现含 phone/
   tablet/2in1 三值，D4 一多形态消费 tablet/2in1，不动）；version=`"2.2"`。
2. **类库优先**：零新增三方 ohpm 依赖（存量 `@ohos/qr-code-generator` ^2.0.3
   MIT 已声明，NOTICE 已覆盖）；Web 服务器明文 TCP 复用系统能力
   TCPSocketServer（B 稿 §9）；需引新库停下上报协调席。
3. **PIN 与口令安全钉面**：接收 PIN 值永不入日志/UI 状态/事件/事件 payload/
   历史原因/断言文本（测试 pin-stub 占位），值只进 AssetPinStore+SessionPinSlot
   临时面+出站 `?pin=` 拼装（阶段 3 Constraint 3 全文承袭）。**Web 分享令牌
   （webShareToken）口径独立**：令牌本体即 URL 路径段（`/t/<token>`），按 B 稿
   §8.3 属非秘密设置入 preferences 与 S11 链接卡呈现；**日志一律脱敏
   `/t/<redacted>`**，测试断言只比对「生成长度/字符集/等值性」不回显值本体。
4. **E2 指纹单档不降级（终态）承袭**：出站全经 TlsOutboundClient 指纹自比断连，
   零 `@ohos.net.http` 直发；入站判序 403>401>门卫单源（routePrepareUpload
   Security）不改。**Web 53319 明文 HTTP+无客户端证书=协议规范形态**（浏览器
   拒绝自签证书，protocol.md 关键约束），其访问控制=口令/令牌门+接收门卫四档
   链路（B 稿 §8.3），非 E2 降级——本条钉死防误判。
5. **Web 通道硬闸**：53319 固定不配置（B 稿 §6 端口表）；监听生命周期=分享开启
   期间，关→释放重绑；口令开→链接携 `/t/<8 位随机令牌>`；错令牌与错口令同计数
   （`WEB_PIN_MAX_ATTEMPTS=3`/`WEB_PIN_LOCKOUT_MS=60000`，母本同值）；锁定窗内
   请求→429；访客上传进接收门卫四档链路（合成 Web 对端：alias=`'Web browser'`、
   指纹=SHA-256(`"<ip>|<ua>"`) 大写十六进制——母本 WebShareServer 同形态）；
   Web 上传同受剪贴板负载判定与剪贴板 64MB 钳（判定函数内置）；Web 页内嵌值
   一律转义（`\x3C` 封死 `</script>`+HTML 实体转义+口令输入钳 4-16——macOS 母本
   1.1 批教训对齐）。
6. **剪贴板钉面（B 稿 §8.4+D1 甲）**：文本判定集=`clipboard.txt`/官方 10-13 位
   纯数字名 `.txt`+MIME `text/plain`+整会话单文件+≤64MB（`CLIPBOARD_MAX_BYTES
   =67108864`）+大小写不敏感+文本单文件填 protocol `preview`；图片判定四形态
   （`clipboard.png`/`clipboard-image.<png|jpg|bmp|gif>`/`Mac_Clipboard_<数字>.png`/
   `clipboard_` 前缀+png|jpg|jpeg|gif|bmp）+MIME 与扩展名匹配+64MB+图片不填
   preview；写回=文本 `MIMETYPE_TEXT_PLAIN`/图片 `MIMETYPE_PIXELMAP`+
   image.createPixelMap；抑制门=写回全程标志+写后 `CLIPBOARD_SUPPRESS_WINDOW_MS
   =500` 时间窗（PocClipboard 形态）+双向 3 秒去重窗
   （`CLIPBOARD_DEDUP_WINDOW_MS=3000`，内容键=文本本体/文件 sha256Hex）；发向=
   S04「粘贴导入」用户可见交互（授权弹窗→读取→预览→发送），**不做静默后台读**
   （A 稿 §10 定稿）；收向写回自动；空剪贴板载荷直接拒收不进史（判定函数天然
   false 兜底）。
7. **截图钉面（B 稿 §8.4+D2 甲）**：监听=媒体库根订阅
   （photoAccessHelper.registerChange DEFAULT_PHOTO_URI+forChildUris=true）+
   新增类通知（NOTIFY_ADD/NOTIFY_ALBUM_ADD_ASSET）+DISPLAY_NAME `screenshot`
   前缀（大小写不敏感）+`SCREENSHOT_FRESH_WINDOW_MS=60000` 新鲜度窗（date_added
   距 now 0-60000ms）；glob 排除规则（`*` 任意/`?` 单字符、整文件名匹配大小写
   不敏感、零规则=全发、单条 `*`=事实关停）；自动发送=单设备+必须 trusted+
   `screenshotWatch` 开关+64MB 预检；命中规则跳过并**入史一笔活动**（direction
   outgoing/terminalState cancelled/reason `'screenshot_excluded'`——A 稿 S10
   「记一笔活动（历史可见）」兑现形态）；截图三未知（粒度/延迟/后台）+华为条文
   真机实测，禁止则降级预案（通知快捷动作/分享面板触发发送最近截图，A 稿:640）
   报 BOSS 重裁；READ_IMAGEVIDEO ACL 受限权限授权链挂真机。
8. **状态机/队列/事件钉值承袭**（阶段 2/3 全数有效）：9 态三不变量、
   `PROGRESS_THROTTLE_MS=100`、`INCOMING_DECISION_TIMEOUT_SECS=60`、
   `OUTBOUND_SESSION_LIMIT=3`、queued 取消零远端报文/inFlight 发 `/cancel`、
   群发 401 failFast、重试=新会话不复活终态、`file_not_found` 不可重试
   （`isRetryableFailure` 矩阵本批零改动——`screenshot_excluded` 在矩阵内
   可重试，其挡重试钮的真实门槛是 terminalState!=='failed'）、
   Constraint 15 两层序号（EventHub 引擎级序号=UI 唯一源，会话级/队列级序号
   不漏给 UI）、`HISTORY_LIMIT_PER_DIRECTION=500` 双向剪枝。**重试使能查询
   零副作用铁律（C1 修复钉面）**：S02 渲染期属性函数高频调
   `retrySessionForHistory`（使能判定），任何入队/建会话动作只准发生在
   执行面 `retryFromHistory`（用户点击触发一次恰一入队）——两函数职责
   永不合并。
9. **既有交付面改动白名单（本批全部，计划外零改动）**：
   `core/history/HistoryPrune.ets`（HistoryEntryRecord 增 sourcePath/fileType 两
   可选字段——D7 甲载体，其余零动）、`runtime/Snapshot.ets`（SettingsSnapshot 增
   九可选字段）、`runtime/EngineRuntime.ets`（EngineParts 增五可选件+dispatch 增
   动作面+saveSettings 联动+retrySessionForHistory 只读重构+retryFromHistory
   执行面新增+webAuthorize 编排新增）、
   `runtime/ReceiveCoordinator.ets`（ReceiveDeps 增 clipboardSink 一字段+
   onCompleted 一处调用）、`runtime/OutboundCoordinator.ets`（retrySpecs 保留+
   historyEntriesFromOutbound 增 fileSources 参）、`runtime/HistoryRecorder.ets`
   （两映射函数填 sourcePath/fileType）、`store/SettingsStore.ets`（默认/解析
   扩展）、`store/StoreSchema.ets`（历史表两列+迁移纯函数）、
   `store/HistoryStore.ets`（readRow 扩两列+开库 ALTER TABLE 执行——I5 载体）、
   `netstack/NotifyGateway.ets`（publishPersistent 增 recentSummary 默认参——
   `recentSummary: string = ''`，既有单参调用点 PocDiscovery:721 零改动保锚）、
   `ui/AppModels.ets`（NavIntent 扩展+noticeQueue）、`ui/AppHost.ets`（新件
   装配+hubHandler 前缀分发扩展）、`ui/viewmodel/NavParams.ets`（route 增
   compose+ComposePreset）、`ui/theme/Token.ets`（断点常量+限宽数值——
   任务 19 载体）、
   `entryability/EntryAbility.ets`（分享回链）、`module.json5`/
   `form_config.json`/`main_pages.json`（转正命名与注册）、pages/ 与
   ui/viewmodel/ 既有屏扩展（任务 Files 明列）。**零改动硬锚**：core 其余全部
   （session/transfer/identity/security/discovery/Text）、netstack
   HttpServerSubset/TlsOutboundClient/MulticastAnnouncer/IdentityVault/
   LiveViewTracker/BackgroundTaskGuard/CertDigest/DeviceStagingEnv/HttpWire、
   policy/ 全部、poc/ 保留件（PocDiscovery/PocIdentity/PocCertIssuer/PocLog/
   PocText/PocHttpCompare——PocText re-export 壳保留，PocDiscovery 仍消费）。
   改动处存量断言逐字保锚零回退。
10. **AirSend GPL 只读零复制**；macOS 母本（WebShareService/WebShareServer/
    AirLaneLocalization）仅语义级参考不复制代码结构（常量值与纯函数语义可对齐，
    代码形态平行实现）；poc/ 自有件转正迁移（阶段 2 先例）。
11. **UI 形态单源=A 稿文字规格+token 表（D9 甲）承袭**：零演示种子/零模拟计时器
    （卡片演示数据 `makePocFormDemoData` 随转正删除，产品卡片数据全部来自引擎
    快照）；UI 文案零硬编码（$r 键引用，PoC 自检台除外）；原型不入仓不引为
    实施验收依据；新屏导航遵循 A 稿 §2 页面栈语义（S10/S11 二级页入栈、返回
    弹栈）。
12. **一多收口（D4 甲，本批全做）**：sm<600vp 单列+底部页签（现状）；md
    600-840vp Navigation 分栏（S01 左设备列表+S08 右详情联动——push 转分栏，
    详情替换右栏而非入栈；S02 左列表右筛选常驻；页签保持底部）；lg≥840vp 侧边
    页签+全屏流（S04/S05/S06/S07）居中限宽 ≤600vp 内容列；多选/批次/流页在
    md/lg 保持单列卡片居中（操作流不并排）；分栏模式底部页签跟随一级分栏；
    断点源=window `breakpointChange`（官方 600/840 断点与 A 稿 §9 表同值）；
    不硬套特殊比例屏。
13. **过程词禁令**：入库代码/注释/commit/页面文案零过程叙事（批次/原为/改为/
    曾/临时/占位待补零残留——含转正件注释，描述最终形态与设计理由）；新命名
    先入 NAMING 宪章再用（任务 1 一次入宪）；commit scope 一律 `hmos`；不碰
    macos/windows 两域任何文件。
14. **挂起≠完成纪律**：真机挂起项专节所列验收未执行且如实标注；模拟器 netstack
    5 缺陷承袭（组播 addMembership/出站 TLSSocket 接收路径/入站 TLSSocketServer
    connect 回调/剪贴板 getData/卡片 FormExtension 宿主不拉起）——**不为绕过
    模拟器缺陷改协议语义或砍安全档**；emulator 渲染验不含协议面结论。
15. **存量锚保锚**：阶段 2/3 全部存量 host 用例全绿零回退（逐文件 `it(` 计数
    回执核对，阶段 3 Minor6 口径）；OutboundCoordinator/ReceiveCoordinator/
    EngineRuntime 扩展不得弱化修笔 2/3 与 I3-I5 既有锚（401 单条历史 defer
    入史先承接后摘原 R5 无空洞、pinRetried 单次上限、迟到回调 no-op、最新批
    恒保留有界）。
16. **接口扩展字段可选性统一钉值（I1 修复钉面，全批一律）**：本批对既有
    接口的全部新增字段一律声明**可选**（`?`）——SettingsSnapshot 九字段
    （`clipboardTextSync?`/`clipboardImageSync?`/`clipboardTarget?`/
    `screenshotWatch?`/`screenshotTarget?`/`screenshotRules?`/`webShare?`/
    `webShareToken?`/`downloadDirUri?`）、HistoryEntryRecord 两字段
    （`sourcePath?`/`fileType?`）、EngineParts 五件（`clipboard?`/
    `screenshot?`/`webShare?`/`reveal?`/`downloadDir?`——可选+可 null 双兜底，
    引擎消费 `?? null`）、NavIntent 新字段（`compose?`）、DoneNavParam
    （`clipboard?`）。**消费侧兜底**：boolean→任务 1 默认档、string→`''`、
    数组→`[]`、对象→`null`（`??` 形态）；**生产构造面**（parseSettings/
    历史映射函数/引擎动作/装配面）产出完整字段不留 undefined。存量字面量
    构造（SettingsSnapshot 多文件/HistoryEntryRecord 测试构造/EngineParts
    fake 构造/NavIntent 构造点）零改动零回退——构建闸破裂即违反本条，
    逐点改存量字面量补字段属禁用形态（churn 最小纪律）。
17. **Web 通道门卫链路等价钉面（C2-C4 修复钉死）**：Web 上传授权与 TLS
    通道同链路——先 `coordinator.authorize`（evaluateAccess 门卫四档）再按
    AuthorizationDecision 分支（REJECT→403+declined 入史；ACCEPT/
    ACCEPT_PARTIAL→直放行零 UI 桥；仅 AWAIT_DECISION→UI 决策桥），
    **不得绕过四档直挂 UI 确认**；Web 会话授权接受后必经
    `coordinator.beginSession` 登记（机器+入史+事件链同构，未登记会话的
    onCompleted 恒 no-op）；Web 决策必登记 decisionSessions（后台通知按钮
    可匹配）；Web 确认接受后**不导航 S06**（`web-` 前缀判别——Web 确认只
    推进上传，接收进度页无 Web 会话数据）。

## Review Focus（评审焦点：spec 隐含但任务测试最易漏的 7 类咬人面——F6/F7 为评审修复环新增）

执行计划评审时逐条核以下输入/失败模式是否被 owning task 的测试钉死：

| # | 咬人输入/失败模式 | 期望行为 | 钉死的 owning task |
|---|---|---|---|
| F1 剪贴板抑制门+双向去重+64MB | 自身写回触发 on('update') 回调（写回中标志/写后 500ms 窗内迟到回调）；3 秒内同内容再次到达（回环）；文本按 UTF-8 字节数、图片按像素字节数计 64MB 边界（67108864 恰好过/超 1 拒）；多文件会话/非剪贴板名/MIME 失配不误判 | 写回中与写后 500ms 窗内 update 回调全部被抑制门吞掉；同内容键 3 秒内不二次写回（不同内容立即放行）；64MB 边界两态预检拒导/拒发并通知；判定集六反例（多文件/错 MIME/错名/超限/非单文件/preview 填充规则）全 false 或正确分支 | 任务 2（判定集+抑制/去重窗纯函数）+任务 6（写回编排 dedup 消费+门联动）+任务 12（S04 预检呈现） |
| F2 Web 口令注入消毒+错 3 锁定+令牌同计数 | 访客文件名/口令含 `</script>`、`<script>`、HTML 实体攻击串；错令牌与错口令交替（同一计数器）；第 3 次错误后 60 秒窗内正确口令也 429；锁定到期自动复位；口令长度 3/4/16/17 钳制 | 页面内嵌值 `\x3C` 封死脚本闭合+HTML 实体转义，注入串原样呈现零执行；错令牌与错口令同一计数器同锁定；3 次后 60s 内一律 429（含正确口令）、到期复位；口令钳 4-16（3/17 拒） | 任务 4（escapeWebText/webPinAttempt/renderWebSharePageHtml 矩阵测试） |
| F3 截图 glob 排除+新鲜度窗+目标信任门槛 | date_added 距 now 60000 恰好/超 1；DISPLAY_NAME `Screenshot_123.png`/`SCRrenshot` 大小写变体/非 screenshot 前缀；glob `Scr??nshot*`/`*CleanShot*`/单条 `*`；目标未设置/目标撤销信任/目标离线/broadcast；命中排除规则的截图 | 新鲜度窗 [0,60000] 闭区间；前缀大小写不敏感、非前缀不中；glob 整名匹配两通配符+单条 `*`=事实关停；目标三缺一（未设/未信任/不在线）不发送且零出站会话；命中规则→跳过+入史一笔 `screenshot_excluded` | 任务 5（isScreenshotCandidate/matchesExcludeRules/screenshotSendTarget 矩阵）+任务 9（watcher→sendScreenshot 链路+入史） |
| F4 ShareExtension 载荷双通道+URI 授权+S04 预置 | systemShare.getSharedData 不可用（syscap 缺失/异常）；want.parameters stream 为单 string/string[]/混杂类型；纯文本/单文件/多文件/空载荷四形；分享 URI 授读权限转发到主 Ability（跨 Ability 重授）；冷启动回链（pendingWant）与热回链（onNewWant）两路 | 主通道失败回退 want.parameters 直解不炸；stream 两形归一去重；四形载荷正确分流（空载荷不进 S04）；want 携 FLAG_AUTH_READ_URI_PERMISSION 转发+主 Ability 回链 ComposePreset 预置（文件分支预选/文本分支预填）；冷/热两路同入 NavIntent 单源 | 任务 11（shareExtractFromWant 双通道矩阵+回链纯函数）+任务 21（端到端回链走查） |
| F5 授权目录重激活兜底+一多断点切换 | 重启后 persistPermission 失效（activate false）；激活失败时来收向会话；授权目录被系统回收；sm↔md↔lg 断点切换时二级栈/页签/多选态不丢不叠；md 下 S01→S08 分栏联动（详情替换右栏非入栈）；lg 全屏流限宽 | 激活失败回退沙箱 `filesDir/Download/AirLane` 不静默丢文件（S03 行如实呈现激活态）；接收中会话不受目录切换影响（stagingRoot 会话建立时已定）；断点切换布局切换但 Navigation 栈保持（不重置不重复入栈）；md 分栏右栏替换语义；lg 内容列 ≤600vp 居中 | 任务 10（激活失败回退沙箱+dispatch 流测试）+任务 19（断点切换走查清单+分栏联动目验） |
| F6 重试使能查询副作用 | S02 渲染期属性函数高频调使能查询（每行渲染/刷新各一次）；使能查询与点击执行共用一个函数时副作用随渲染触发（向对端自动重发文件）；点击一次但两段式查询+执行各入队一次 | `retrySessionForHistory` 只读零副作用（渲染期任意次调用零入队——fake executor.start 恒未被调）；`retryFromHistory` 执行面点击一次恰一入队（入队计数=点击计数）；内存命中走 retryOutbound 既有语义、重建路径入队一次返回新 sessionId | 任务 3（双函数拆分+零副作用/恰一入队测试）+任务 17（点击侧单函数消费） |
| F7 Web 门卫四档桥+会话登记+导航闭合 | Web authorize 桥绕过 evaluateAccess 直挂 UI 确认（OFF 档仍弹卡/TRUSTED_ONLY 未信任 Web 合成对端可被接受）；Web 会话未 beginSession（onCompleted 恒 no-op 不入史）；Web 决策未登记 decisionSessions（后台通知按钮失配）；Web 确认接受后导航 S06 空会话破损 | authorize 先评估四档：OFF→REJECT 恒 403 零 UI 桥调用+declined 入史；TRUSTED_ONLY 未信任→同 OFF；FULL_ACCESS→直放行零 UI 桥；ASK→UI 桥挂起（60s 服务器单源收尾）；接受后 establish（beginSession 登记）+upload 流式 progress+onProgress(100)→onCompleted 时序；web- 前缀会话接受后零 S06 导航、上传继续 | 任务 8（webAuthorize 四档矩阵+establish/progress/declined 钩+settleConfirm web- 前缀判别）+任务 21 走查（Web Ask 接受→无 S06 导航、上传继续） |

## File Structure

```
harmonyos/entry/src/main/ets/
├── runtime/                  装配逻辑层（host 可测；零设备 API 直依，依赖全注入）
│   ├── Snapshot.ets          Modify：SettingsSnapshot 增九可选字段（④⑤⑬⑧/D5 设置面）
│   ├── EngineRuntime.ets     Modify：EngineParts 增五可选件+dispatch 新动作面+webAuthorize 编排+重试双函数
│   ├── ReceiveCoordinator.ets   Modify：ReceiveDeps 增 clipboardSink+onCompleted 挂点
│   ├── OutboundCoordinator.ets  Modify：historyEntriesFromOutbound 增 fileSources 参
│   ├── HistoryRecorder.ets   Modify：两映射函数填 sourcePath/fileType
│   ├── ClipboardRules.ets    Create（转正 poc/clipboard/PocClipboardRules）
│   ├── ClipboardGate.ets     Create：抑制门+双向 3 秒去重窗（注入时钟）
│   ├── ClipboardSync.ets     Create：收向写回编排+ClipboardFace 设备接口+发向导入动作面
│   ├── WebShareLogic.ets     Create：Web 访问控制（令牌/口令/锁定）+路由+页面渲染纯逻辑
│   ├── ScreenshotRules.ets   Create：截图候选/排除规则/发送目标判定纯函数
├── store/
│   ├── StoreSchema.ets       Modify：历史表两列+列迁移纯函数
│   ├── SettingsStore.ets     Modify：九字段默认/解析
│   ├── FormCardStore.ets     Create：卡片数据持久面（preferences，跨进程可读）
├── netstack/                 设备壳（host 不测；构建闸+emulator/真机）
│   ├── ClipboardPort.ets     Create（转正 PocClipboard）：pasteboard 读写+PNG 打包
│   ├── ScreenshotWatcher.ets Create（转正 PocScreenshotWatcher）：媒体库订阅+资产查询
│   ├── WebShareServer.ets    Create（转正 PocPlainHttpServer）：53319 明文 HTTP+路由分发
│   ├── RevealGateway.ets     Create：揭示等价物（want 预案三通道）
│   ├── DownloadDirGateway.ets Create：授权目录选取/持久化/重激活
│   ├── ShareOutGateway.ets   Create（转正 PocShareSender）：发起侧隐式 Want
│   ├── NotifyGateway.ets     Modify：publishPersistent 增最近传输摘要默认参（单参调用点零改动）
├── share/                    系统分享域（⑩ 接收侧）
│   ├── SharePayload.ets      Create（转正 PocShareRules）：三载荷分流+Want 直解纯函数
│   ├── ShareReceiveAbility.ets Create（转正 PocShareReceiver）：onSessionCreate→主应用回链
│   ├── ShareLandingPage.ets  Create（转正 PocShareLanding）：面板内落地页
├── form/
│   └── FormAbility.ets       Create（转正 PocFormAbility）：卡片提供方（数据读持久面）
├── widget/pages/
│   ├── ServiceCard2x2.ets    Create（转正 PocCard2x2）
│   ├── ServiceCard2x4.ets    Create（转正 PocCard2x4）
├── ui/
│   ├── AppModels.ets         Modify：NavIntent 扩展+noticeQueue 状态面
│   ├── AppHost.ets           Modify：新件装配（剪贴板/截图/Web/揭示/目录/卡片/分享回链）
│   ├── viewmodel/NavParams.ets  Modify：route 增 'compose'+ComposePreset/ShareHandoff
│   ├── viewmodel/QrMatrix.ets   Create（转正 PocQr 纯函数）：文本→QR 裸矩阵
│   ├── viewmodel/ComposeViewModel.ets  Modify：剪贴板导入态+第三分支负载构造
│   ├── viewmodel/SettingsViewModel.ets Modify：三组状态面
│   ├── viewmodel/WebShareViewModel.ets Create
│   ├── components/QrCodeCard.ets   Create：Canvas 矩阵渲染（168vp）
│   ├── components/InAppNoticeCard.ets  Create：5.7 应用内通知卡（4.6s 消隐）
├── pages/
│   ├── ComposePage.ets       Modify：分段条三分支（文件/文本/剪贴板）
│   ├── SettingsPage.ets      Modify：三组+下载目录行
│   ├── HomePage.ets          Modify：快捷行 4 钮
│   ├── HistoryPage.ets       Modify：成功行揭示+重试持久化消费
│   ├── DonePage.ets          Modify：剪贴板完成态+分享动作
│   ├── DeviceDetailPage.ets  Modify：Web 分享地址行（⑥ 辅屏）
│   ├── RulesPage.ets         Create：S10 截图排除规则
│   ├── WebSharePage.ets      Create：S11 Web 分享
│   ├── Index.ets             Modify：新页路由+一多断点+通知卡宿主
├── entryability/EntryAbility.ets  Modify：分享回链路由
└──（poc/ 转正件删除+保留件零接触；core/netstack 既有件按白名单零改动）
```

测试落点统一 `harmonyos/entry/src/test/*.test.ets`（host 单测），
`List.test.ets` 逐任务追加注册。

### PoC 资产处置表（本批涉及件；转正先例=阶段 2 计划:177-180）

| PoC 模块 | 处置 | 衔接说明 |
|---|---|---|
| PocClipboardRules | **语义转正**→runtime/ClipboardRules（任务 2） | 判定集/globMatch/64MB 全保留（存量测试断言迁移保锚）；删旧件+PocClipboard/PocScreenshotWatcher/PocDiscovery import 修正 |
| PocClipboard | **语义转正**→netstack/ClipboardPort（任务 9） | 抑制窗/前台粘贴导入/64MB 预检语义保留；图片导入改「PNG 落临时文件」产品形态（writeDemoImage 演示物删除） |
| PocScreenshotWatcher | **语义转正**→netstack/ScreenshotWatcher（任务 9） | 媒体库根订阅/DISPLAY_NAME/新鲜度窗/排除规则/权限申请语义保留；排除规则改读设置快照；hit 回调接引擎发送链 |
| PocPlainHttpServer | **语义转正**→netstack/WebShareServer（任务 8） | TCPSocketServer 监听/连接缓冲语义保留；扩全路由（页面/上传/下载）+长超时+门卫链路回调 |
| PocQr | **纯函数转正**→ui/viewmodel/QrMatrix（任务 7） | encodeText 裸矩阵保留；PixelMap 渲染改 Canvas（组件域，任务 14） |
| PocShareReceiver/PocShareRules/PocShareLanding | **语义转正**→share/ShareReceiveAbility+SharePayload+ShareLandingPage（任务 11） | 双通道解析/三载荷分流保留；「PoC 占位待发送列表」改主应用回链（want 转发+授读标志） |
| PocShareSender | **语义转正**→netstack/ShareOutGateway（任务 11） | 隐式 Want sendData 语义保留；演示文件改真实 URI 入参 |
| PocFormAbility/PocCard2x2/PocCard2x4 | **语义转正**→form/FormAbility+widget/pages/ServiceCard2x2/2x4（任务 18） | 卡片键表/生命周期登记语义保留；演示数据删除改 FormCardStore 持久面；module/form_config 转正命名 |
| PocIdentity/PocCertIssuer/PocLog/PocText/PocHttpCompare/PocDiscovery | **保留 poc/ 不动** | PocText 壳保留（PocDiscovery 仍消费 pocEncodeUtf8/pocDecodeUtf8——消费未归零不删壳，阶段 2 纪律） |

## 任务分解（21 任务按依赖序；每任务一个 commit）

> 逻辑任务（1-11）通用尾步：① host 单测（验证命令 A）全绿零回退；② 构建闸
> （验证命令 B）0 错误；③ `git add` 白名单仅本任务 Files（禁 `-A`）；④ commit
> `feat(hmos): <中文最终形态描述>`。UI 任务（12-20）通用尾步：① 构建闸 0 错误
> +host 存量单测全绿（回归）；② emulator 装机+渲染清单逐项回执；③ i18n 键数
> 校验（验证命令 D）；④ 白名单 add；⑤ commit。收口任务 21 尾步含端到端走查。

### 任务 1：设置快照扩展与阶段 4 命名入宪（runtime/store 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/runtime/Snapshot.ets`（SettingsSnapshot 增九字段）
- Modify: `harmonyos/entry/src/main/ets/store/SettingsStore.ets`（defaultSettings/parseSettings 扩展）
- Modify: `harmonyos/entry/src/test/StoreMapping.test.ets`（新增字段解析测试）
- Modify: `harmonyos/entry/src/test/EngineRuntime.test.ets`（fake parts 构造面零回退核验——本任务只加字段不动件）
- Modify: `docs/NAMING.md`（阶段 4 命名表一次入宪，见步骤 5 清单）

Interfaces:
- Produces: `SettingsSnapshot` 增九可选字段（Constraint 16 可选性钉面；全部
  非秘密，B 稿 §10 preferences 面；parseSettings 生产面产出完整字段）：
  `clipboardTextSync?: boolean`（默认 true）、`clipboardImageSync?: boolean`（默认
  true）、`clipboardTarget?: string`（指纹，`''`=未选择——剪贴板写回配对对端，
  决策 P1 见决策点表）、`screenshotWatch?: boolean`（默认 false）、
  `screenshotTarget?: string`（`''`=未选择）、`screenshotRules?: string[]`（默认
  `[]`）、`webShare?: boolean`（默认 false）、`webShareToken?: string`（`''`=口令
  关；非空=口令开+链接 `/t/<token>` 携带——B 稿 §10「Web 令牌」钉 preferences）、
  `downloadDirUri?: string`（`''`=沙箱兜底，D5 甲）——消费侧一律按默认档
  `??` 兜底（Constraint 16），存量字面量零改动
- Consumes: 既有 `SettingsSnapshot` 六字段与 `parseSettings` 损坏回退语义（null/
  坏 JSON/非法值逐项回落默认——新字段同口径：布尔非 boolean 回落默认、指纹/URI
  非字符串回落 `''`、规则数组非数组/含非字符串项过滤回落 `[]`）

TDD 步骤:
1. [ ] 写失败测试（StoreMapping.test.ets 追加）：`parseSettings_phase4Defaults`
   （null 输入→九新字段全默认：true/true/''/false/''/[]/false/''/''）；
   `parseSettings_phase4PartialOverride`（合法 JSON 只覆盖 clipboardTextSync=
   false+webShareToken='abcd2345'+screenshotRules=['S*']→其余默认）；
   `parseSettings_phase4BadValuesFallBack`（clipboardTarget=123/规则=['a',5]/
   webShareToken=true→回落 ''/['a']/''）；`defaultSettings_phase4Values`。
2. [ ] 跑验失败（验证命令 A）。
3. [ ] 实现（字段+默认+解析；JSON 键名=字段名同构）。
4. [ ] 跑验过+构建闸+存量全绿。
5. [ ] NAMING.md 阶段 4 命名表入宪（一次写全本批）：runtime 件（`ClipboardRules`
   /`isClipboardTextPayload`/`isClipboardImagePayload`/`globMatch`/
   `CLIPBOARD_MAX_BYTES`；`ClipboardGate`/`ClipboardDedupGate`/
   `CLIPBOARD_SUPPRESS_WINDOW_MS`/`CLIPBOARD_DEDUP_WINDOW_MS`；`ClipboardSync`/
   `ClipboardFace`/`ClipboardTextImport`/`ClipboardImageImport`/
   `clipboardWritebackPlan`/`ClipboardWritebackOutcome`/`ClipboardSyncCoordinator`；
   `WebShareLogic`/`WEB_SHARE_PORT`/`WEB_PIN_MAX_ATTEMPTS`/`WEB_PIN_LOCKOUT_MS`/
   `WEB_TOKEN_LENGTH`/`WEB_PIN_ALPHABET`/`WEB_SESSION_PREFIX`（Web 会话 id 前缀
   单源——服务器生成与 AppHost 决策导航判别共用）/`generateWebShareToken`/
   `webPinAttempt`/
   `webPeerFingerprint`/`webRouteOf`/`renderWebSharePageHtml`/`WebShareFileView`/
   `escapeWebText`/`WebPinDecision`；`ScreenshotRules`/
   `SCREENSHOT_FRESH_WINDOW_MS`/`isScreenshotCandidate`/`matchesExcludeRules`/
   `addExcludeRule`/`removeExcludeRule`/`screenshotSendTarget`；`SettingsSnapshot`
   九新字段名）；core 扩展（`HistoryEntryRecord.sourcePath`/`fileType`）；store 件
   （`FormCardStore`/`FormCardData`/`DeviceQuick`/`historyColumnsToAdd`）；netstack
   件（`ClipboardPort`/`ScreenshotWatcher`/`ScreenshotWatchFace`/`ScreenshotHit`/
   `WebShareServer`/`WebShareControlFace`/`WebShareDeps`/`RevealGateway`/
   `RevealFace`/`RevealOutcome`/`RevealTarget`/`DownloadDirGateway`/
   `DownloadDirFace`/`ShareOutGateway`/`publishPersistent(onlineCount,
   recentSummary = '')`（默认参形态））；share 件（`SharePayload`/`SharePayloadKind`/
   `shareClassify`/`shareExtractFromWant`/`SHARE_KEY_STREAM`/`SHARE_KEY_TEXT`/
   `SHARE_MIME_TEXT`/`ShareReceiveAbility`/`ShareLandingPage`）；form/widget 件
   （`FormAbility`/`ServiceCard2x2`/`ServiceCard2x4`）；ui 件（`QrMatrix`/
   `qrMatrixOf`/`QrCodeCard`/`InAppNoticeCard`/`NoticeItem`/`ComposePreset`/
   `ShareHandoff`）；pages 件（`RulesPage`/`WebSharePage`）；
   EngineRuntime 新件面与动作面名（五 face 字段+`importClipboardText`/
   `importClipboardImage`/`toggleWebShare`/`regenerateWebShareToken`/
   `sendScreenshot`/`revealHistoryEntry`/`pickDownloadDir`/
   `refreshDownloadDirActivation`/`downloadDirState`/`recordScreenshotExcluded`/
   `retryFromHistory`/`webAuthorize`——retry 双函数拆分：`retrySessionForHistory`
   只读使能面+`retryFromHistory` 执行面；`webAuthorize` Web 通道门卫四档编排）；
   事件文法（`clipboard:written:
   text|image`/`web:visitor:<ip>:uploaded:<n>`/`screenshot:dropped:no_target`/
   `screenshot:autosent:<sessionid>`——经 EventKind 既有枚举承载，payload 前缀
   分发，零 PIN/令牌本体）。
6. [ ] commit `feat(hmos): 设置快照扩展——剪贴板/截图/Web 分享/下载目录九字段（默认档与损坏回退）与阶段 4 全批命名入宪`

### 任务 2：剪贴板负载判定转正与抑制/去重门（runtime 域）

Files:
- Create: `harmonyos/entry/src/main/ets/runtime/ClipboardRules.ets`
- Create: `harmonyos/entry/src/main/ets/runtime/ClipboardGate.ets`
- Create: `harmonyos/entry/src/test/ClipboardRules.test.ets`（迁移 PocClipboardRules.test.ets 存量断言+新增判定集反例）
- Create: `harmonyos/entry/src/test/ClipboardGate.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Delete: `harmonyos/entry/src/main/ets/poc/clipboard/PocClipboardRules.ets`、`harmonyos/entry/src/test/PocClipboardRules.test.ets`
- Modify: `harmonyos/entry/src/main/ets/poc/clipboard/PocClipboard.ets`、`poc/screenshot/PocScreenshotWatcher.ets`、`pages/PocDiscovery.ets`（import 改指 runtime/ClipboardRules，行为零回退）

Interfaces:
- Produces:
  - `export const CLIPBOARD_MAX_BYTES = 67108864;`
  - `export function isClipboardTextPayload(fileName: string, mime: string, size: number): boolean`（mime=text/plain+clipboard.txt 或 10-13 位纯数字名.txt+≤64MB+大小写不敏感——语义逐字承袭 PocClipboardRules）
  - `export function isClipboardImagePayload(fileName: string, mime: string, size: number): boolean`（四形态+MIME 与扩展名匹配+≤64MB）
  - `export function globMatch(pattern: string, name: string): boolean`（`*`/`?` 整名匹配大小写不敏感——⑬ 排除规则共用）
  - `export const CLIPBOARD_SUPPRESS_WINDOW_MS = 500;`（D1 钉值，PocClipboard:11 承袭）
  - `export const CLIPBOARD_DEDUP_WINDOW_MS = 3000;`（B 稿 §8.4 双向 3 秒去重窗）
  - `export class ClipboardDedupGate { constructor(clock: (() => number) | null); recordWrite(contentKey: string, nowMs: number): void; suppressionActive(nowMs: number): boolean; duplicateOfRecentWrite(contentKey: string, nowMs: number): boolean; }`（recordWrite=写回开始即记：抑制窗至 now+500ms+内容键窗至 now+3000ms；内容键=文本本体或 SavedFileSummary.sha256Hex——图片以摘要为键免读文件）
- Consumes: 无设备依赖（纯函数+注入时钟）

TDD 步骤:
1. [ ] 写失败测试 `ClipboardRules.test.ets`（存量断言迁移保锚：文本判定正例两形态/图片四形态/MIME 失配/大小写变体/64MB 边界 67108864 过、67108865 拒/负 size 拒/globMatch 两通配符+锚定整名+转义字符）+新增反例：`textPayload_multiFileSessionNotJudgedHere`（单会话单文件由调用方保证——判定函数仅单文件形态，多文件判定归任务 6 clipboardWritebackPlan 的 files.length===1 门槛，本任务注释钉口径）；`globMatch_starAloneMatchesAll`（`'*'` 对任意名 true——单条 `*`=事实关停语义载体）。
2. [ ] 写失败测试 `ClipboardGate.test.ets`：`suppressionActive_duringAndAfterWrite`（recordWrite(t=1000)→1000/1499 均 true、1500 起 false——闭区间钉 500ms）；`duplicateOfRecentWrite_threeSecondWindow`（同键 1000→3999 true、4000 false）；`duplicateOfRecentWrite_differentKeyPasses`（异键 1000→1000 即 false）；`gate_writeReentryOverwrites`（同键二次 recordWrite 覆盖窗起点）。
3. [ ] 跑验失败。
4. [ ] 实现（判定集迁移零语义改动+门类；poc 三件 import 修正）。
5. [ ] 跑验过+构建闸+存量全绿。
6. [ ] commit `feat(hmos): 剪贴板负载判定与抑制门转正——文本/图片判定集+64MB 钳+glob 匹配+写回抑制 500ms 与双向 3 秒去重窗`

### 任务 3：历史记录源路径与重试规格重建（core/store/runtime 域；⑦+D7 甲）

Files:
- Modify: `harmonyos/entry/src/main/ets/core/history/HistoryPrune.ets`（HistoryEntryRecord 增 sourcePath/fileType 两可选字段）
- Modify: `harmonyos/entry/src/main/ets/store/StoreSchema.ets`（两列+迁移纯函数）
- Modify: `harmonyos/entry/src/main/ets/store/HistoryStore.ets`（建库后应用列迁移）
- Modify: `harmonyos/entry/src/main/ets/runtime/HistoryRecorder.ets`（两映射填新字段）
- Modify: `harmonyos/entry/src/main/ets/runtime/OutboundCoordinator.ets`（historyEntriesFromOutbound 增 fileSources 参）
- Modify: `harmonyos/entry/src/main/ets/runtime/EngineRuntime.ets`（retrySessionForHistory 只读资格判定重构+retryFromHistory 执行面新增——C1 拆双函数）
- Modify: `harmonyos/entry/src/test/StoreMapping.test.ets`、`HistoryRecorder.test.ets`、`OutboundCoordinator.test.ets`、`EngineRuntime.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - `HistoryEntryRecord` 增两可选字段（Constraint 16——存量构造零破裂，消费侧 `?? ''` 兜底）：`sourcePath?: string`（收向=SavedFileSummary.finalPath；发向=fileSources[fileId] 源 URI/沙箱路径；`''`=不可得）、`fileType?: string`（透传 FileMetadata.fileType，如 'text/plain'/'image/png'——发向重试规格重建消费；`''`=未知）——八字段→十字段（新字段 NULL/undefined 读回与消费一律映射 `''`）
  - `StoreSchema`：`HISTORY_COLUMNS` 增 `'source_path'`/`'file_type'`；`CREATE_HISTORY_TABLE_SQL` 建表含两列；`export function historyColumnsToAdd(existingColumnNames: string[]): string[]`（已含列排除——空输入（全量新建）返回 `[]`；缺列返回缺失清单，供 ALTER TABLE 迁移；**迁移零 UPDATE 回填**——ALTER ADD COLUMN 后存量行新列 NULL，读回映射 `''` 即口径闭环，不逐行回填）
  - `HistoryStore.readRow` 扩列：textColumns 增 `'source_path'`/`'file_type'` 两列（isColumnNull→null 的既有形态不动，映射层 `?? ''` 兜底）——八列读面→十列
  - `historyEntriesFromIncoming(request, saved, finishedAtMs)` 填 `sourcePath=saved[i].finalPath`/`fileType=request.files[i].fileType`（按 fileId 对位）；`historyEntriesFromIncomingFailure` 填 `fileType` 同源+`sourcePath=''`
  - `historyEntriesFromOutbound(spec, files, terminalState, reason, finishedAtMs, fileSources: Record<string, string>)`——末参新增，`sourcePath=fileSources[files[i].id] ?? ''`
  - **重试双函数拆分（C1 修复钉面——使能查询与执行面职责分离）**：
    - `EngineRuntime.retrySessionForHistory(record): string | null`——**只读资格判定，零副作用**（渲染期属性函数高频消费：内存 retrySpecs 命中返回该 sessionId；内存未命中时重建资格判定全过（`direction==='outgoing' && terminalState==='failed' && isRetryableFailure(reason) && sourcePath!=='' && parts.registry.get(record.peerFingerprint)!==null`）返回 `''` 占位（空串=重建路径可达——重建 sessionId 由执行面生成，消费面 HistoryPage.retryEnabled 仅判非 null）；任一不过→null。**函数体零 enqueue 零建会话零事件零落库**——UI 渲染期调用 N 次与调用 0 次引擎状态全同）
    - `EngineRuntime.retryFromHistory(record): string | null`——**执行面（用户点击触发，一次恰一入队）**：内存 retrySpecs 命中→`retryOutbound(sessionId)`（既有语义承袭：原 spec 重入队新会话+PIN 投影索引继承）；内存未命中且重建资格全过→`parts.registry.get(record.peerFingerprint)` 取 PeerRecord（在表即建，**不要求 online**——lastSeenMs 不参与判定，瞬时离线可恢复）→构造单文件 spec（`files=[makeFileMetadata('retry', record.fileName, record.size, record.fileType !== '' ? record.fileType : 'application/octet-stream', null, null)]`；**target 三元组钉值（I7）**：`targetAddress=peerRecord.address`/`targetPort=peerRecord.info.port`/`targetAlias=resolvedAlias(peerViews() 指纹对位项)`；`pinPromptPolicy=PROMPT`）+`fileSources={'retry': record.sourcePath}`→`enqueueOutbound` 返回新 sessionId；peer 不在表/资格不过→null（重试钮禁用如实呈现）
- Consumes: `PeerRegistry`（现势公开面 **`get(fingerprint): PeerRecord | null`**——按指纹在表查询；lastSeenMs/online 不参与重建判定；host fake 同形只实现 get；**禁止为重试链新增 listAll/lookup 等公开面**——白名单纪律）、`makeFileMetadata`、`isRetryableFailure`、`resolvedAlias`（Snapshot 既有导出，peerViews() 对位）

TDD 步骤:
1. [ ] 写失败测试：`historyRecordRow_roundtripTenFields`（StoreMapping——十字段往返+迁移：`historyColumnsToAdd(['direction'])`→`['peer_fingerprint',...]` 全缺失清单；`['direction','source_path','file_type',...]` 全列→`[]`）；`historyRow_legacyEightColumnMapsEmpty`（**I5 钉面**：八列旧行 source_path/file_type 为 NULL→映射层产出十字段且新字段 `''`——迁移零回填口径闭环）；`historyEntries_sourcePathIncoming`（saved.finalPath 逐文件入 record）；`historyEntries_sourcePathOutbound`（fileSources 映射入 record+缺映射键→''）；**C1 使能查询零副作用组**：`retrySessionForHistory_zeroSideEffects`（重建资格全过的 record 连续调使能查询 3 次——fake executor.start 恒未被调+enqueue 零发生+retrySpecs 表不变+零事件——「渲染期调 N 次与 0 次引擎状态全同」钉死）；`retrySessionForHistory_rebuildEligibleReturnsPlaceholder`（内存未命中+资格全过→返回 `''` 占位非 null）；`retrySessionForHistory_notEligibleReturnsNull`（incoming/非 failed/file_not_found/sourcePath 空/peer 不在表五反例→null）；**C1 执行面组**：`retryFromHistory_rebuildsSpecViaRegistry`（无内存 retrySpecs+fake registry get 在表→返回新 sessionId+executor 收到单文件 spec：fileName/size/fileType 等值+fileSources 源路径等值+**target 三元组等值断言（I7）**：targetAddress=peerRecord.address/targetPort=peerRecord.info.port/targetAlias=resolvedAlias(peerViews 对位) 三值与 fake 注入现势全等——D7 甲「重启后重试钮可用」凭证）；`retryFromHistory_inMemorySpecPrefersRetryOutbound`（内存表命中→走 retryOutbound 既有语义（不重建——spec 投影索引继承断言））；`retryFromHistory_singleClickExactlyOneEnqueue`（重建路径点击一次→enqueueOutbound 恰一次（计数断言=1，非 0 非 2——「两段式双入队」反例钉死）；同 record 第二次点击（retrySpecs 已有新会话）→第二跳走内存命中不重复重建）；`retryFromHistory_peerMissingReturnsNull`（registry get→null→返回 null 零入队）；`retryFromHistory_notEligibleRejected`（使能五反例同口径→null）。
2. [ ] 跑验失败。
3. [ ] 实现（可选字段+列迁移+readRow 扩列+映射+双函数拆分；HistoryStore 开库执行 `historyColumnsToAdd` 驱动的 ALTER TABLE——迁移纯函数 host 钉死、执行面设备侧；**迁移零 UPDATE 回填**）。
4. [ ] 跑验过+构建闸+存量全绿（既有历史/重试断言逐字保锚；存量 HistoryEntryRecord 测试字面量零改动——Constraint 16 验证点）。
5. [ ] commit `feat(hmos): 历史记录源路径与文件类型入史——发向失败记录重试规格经设备表重建（重启后可用）与历史表两列迁移；重试拆只读使能面与执行面（使能查询零副作用）`

### 任务 4：Web 分享访问控制与页面纯逻辑（runtime 域；⑤）

Files:
- Create: `harmonyos/entry/src/main/ets/runtime/WebShareLogic.ets`
- Create: `harmonyos/entry/src/test/WebShareLogic.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - 常量：`WEB_SHARE_PORT = 53319`、`WEB_PIN_MAX_ATTEMPTS = 3`、`WEB_PIN_LOCKOUT_MS = 60000`、`WEB_TOKEN_LENGTH = 8`（B 稿钉值；macOS 母本默认 6——鸿蒙按 B 稿 8 定档，差异如实）、`WEB_PIN_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'`（无歧义字符集，母本同表）、`WEB_SESSION_PREFIX = 'web-'`（Web 会话 id 前缀单源——WebShareServer 会话簿生成与 AppHost settleConfirm 决策导航判别共用常量，零魔串漂移）
  - `export function generateWebShareToken(random: () => number): string`（8 位逐字符取样；随机源注入——生产 CSPRNG 等价 Math.random 注入面，host 确定性注入可测）
  - `export interface WebPinDecision { allowed: boolean; statusCode: number; }`（statusCode 0=纯函数面放行哨兵——**非 HTTP 语义**，服务器侧消费时 0 映射 200 响应；401=错口令/429=锁定窗内直传；allowed 布尔为放行判定主面，statusCode 仅供服务器响应码映射——M1 修复注记，实现注释同步钉明）
  - `export function webPinAttempt(attempts: Map<string, { count: number; lockedUntilMs: number }>, address: string, submitted: string | null, expectedToken: string, nowMs: number): WebPinDecision`（锁定窗内（lockedUntilMs>now）一律 429 含正确口令；口令关（expectedToken===''）恒放行并清计数；错/缺→count++、达 3→lockedUntilMs=now+60000，回 401；对→清计数放行——错令牌与错口令同一计数器）
  - `export function webPeerFingerprint(ip: string, userAgent: string, sha256Hex: (text: string) => string): string`（SHA-256(`"<ip>|<ua>"`) 大写十六进制——母本同形态；摘要函数注入）
  - `export type WebRoute = { kind: 'index' } | { kind: 'tokenIndex'; token: string } | { kind: 'prepareUpload' } | { kind: 'upload'; sessionId: string; fileId: string; token: string } | { kind: 'download'; sessionId: string; fileId: string };`
  - `export function webRouteOf(path: string, method: string): WebRoute | null`（`/` GET/`/t/<token>` GET/`/api/localsend/v2/prepare-web-upload` POST/`/api/localsend/v2/upload?…` POST/`/api/localsend/v2/download?…` GET；方法不符/未知路径/多段 token→null（404））
  - `export interface WebShareFileView { fileId: string; fileName: string; size: number; }`
  - `export function escapeWebText(value: string): string`（`<`→`\x3C`+`>`→`\x3E`+`&`→`\x26`+`"`→`\x22`+`'`→`\x27`——JS 字面量与 HTML 双上下文封死）
  - `export function clampWebPinInput(raw: string): string`（长度钳 4-16：超 16 截断/不足 4 由调用方拒——母本 1.1 批教训同口径）
  - `export function renderWebSharePageHtml(input: { files: WebShareFileView[]; pinRequired: boolean; sessionId: string; peerAlias: string }): string`（单页 HTML：上传表单（JS fetch 逐文件 prepare-web-upload→upload）+下载列表锚点+口令输入框 maxlength=16；全部内插值经 escapeWebText——fileName 攻击面封死；零外部资源引用）
- Consumes: `SettingsSnapshot.webShareToken`（口令开关判定=token 非空）

TDD 步骤:
1. [ ] 写失败测试：`generateToken_lengthAndAlphabet`（注入确定性随机→8 位+字符集子集+两次同随机源等值）；`webPinAttempt_lockoutMatrix`（错 1/2 次→401 计数递增；第 3 错→401 且锁 60s；锁内正确→429；锁内错误→429 不续锁（窗口固定）；到期后正确→放行+计数清零；口令关→任意提交含 null 放行；错令牌与错口令同计数（expectedToken 单源比对））；`webPeerFingerprint_upperHex`（注入 fake sha256 返回定值→大写+入参拼接形态断言）；`webRouteOf_matrix`（五路由正例+方法不符/未知路径/`/t/a/b` 多段→null）；`escapeWebText_closesScriptInjection`（`'</script><script>alert(1)</script>'`→输出不含字面 `</script>` 子串（`\x3C` 形态）+HTML 实体转义五字符全覆盖）；`clampWebPinInput_bounds`（3 位原样返回（调用方拒）/16 位原样/17 位截 16）；`renderPage_escapesAllInterpolation`（fileName=`'<img src=x onerror=alert(1)>'`→渲染串中无 `<img` 原文、含 `\x3C` 形态；口令开→表单呈现+maxlength=16；口令关→无表单；下载列表项数=files 数）。
2. [ ] 跑验失败。
3. [ ] 实现（纯函数零设备依赖）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): Web 分享访问控制与页面纯逻辑——8 位无歧义令牌/错 3 锁定 60 秒（令牌口令同计数）/Web 对端合成指纹/路由判定/页面渲染全内插值转义`

### 任务 5：截图候选判定与自动发送目标解析（runtime 域；⑬）

Files:
- Create: `harmonyos/entry/src/main/ets/runtime/ScreenshotRules.ets`
- Create: `harmonyos/entry/src/test/ScreenshotRules.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces:
  - `export const SCREENSHOT_FRESH_WINDOW_MS = 60000;`（D2 甲钉值，PocScreenshotWatcher:13 承袭）
  - `export function isScreenshotCandidate(displayName: string, dateAddedMs: number, nowMs: number): boolean`（`screenshot` 前缀大小写不敏感+`0<=nowMs-dateAddedMs<=60000` 闭区间；dateAddedMs 缺失以 0 计=不新鲜——PoC 形态承袭）
  - `export function matchesExcludeRules(rules: string[], displayName: string): boolean`（globMatch 任一命中；零规则=false（全发））
  - `export function addExcludeRule(rules: string[], pattern: string): string[]`（空串/既有重复拒绝——返回原序新数组；A 稿 S10「重复规则拒绝」）
  - `export function removeExcludeRule(rules: string[], pattern: string): string[]`（不存在=no-op 新数组）
  - `export function screenshotSendTarget(settings: SettingsSnapshot, peers: PeerView[]): PeerView | null`（`screenshotWatch` 开+`screenshotTarget` 非空+该指纹在 peers 且 `trusted` 且 `online`→PeerView；任一不满足→null——broadcast 排除由「必须具体指纹」天然兑现）
- Consumes: `globMatch`（任务 2）、`SettingsSnapshot`、`PeerView`

TDD 步骤:
1. [ ] 写失败测试：`candidate_prefixAndFreshness`（`Screenshot_123.png`/`screenshot`/`SCREENSHOT-x` true；`photo.png` false；date_added 距 now 0/60000 true、60001/-1 false）；`excludeRules_globMatrix`（`'Scr??nshot*'` 命中 `Scr11nshotA.png` 不命中 `ScrnshotA.png`；`'*CleanShot*'` 命中；单条 `'*'` 命中任意（关停）；零规则 false；大小写不敏感）；`addRemoveRule_dedupe`（空串不加/重复不加/正常加；remove 不存在 no-op）；`sendTarget_gateMatrix`（watch 关→null；target 空→null；target 在表但 trusted=false→null；offline→null；全满足→PeerView 等值；peers 空→null）。
2. [ ] 跑验失败。
3. [ ] 实现。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): 截图监视判定纯函数——DISPLAY_NAME 前缀+60 秒新鲜度窗+glob 排除规则（零规则全发/单条星号关停）+自动发送信任目标门`

### 任务 6：剪贴板收向写回编排与引擎件面扩展（runtime 域；④）

Files:
- Create: `harmonyos/entry/src/main/ets/runtime/ClipboardSync.ets`
- Modify: `harmonyos/entry/src/main/ets/runtime/ReceiveCoordinator.ets`（ReceiveDeps 增 clipboardSink+onCompleted 挂点）
- Modify: `harmonyos/entry/src/main/ets/runtime/EngineRuntime.ets`（EngineParts 增 `clipboard` 件+dispatch 两导入动作+写回装配）
- Create: `harmonyos/entry/src/test/ClipboardSync.test.ets`
- Modify: `harmonyos/entry/src/test/ReceiveCoordinator.test.ets`、`EngineRuntime.test.ets`、`List.test.ets`

Interfaces:
- Produces:
  - `export interface ClipboardTextImport { ok: boolean; text: string; byteLength: number; rejectReason: string; }`
  - `export interface ClipboardImageImport { ok: boolean; path: string; size: number; width: number; height: number; rejectReason: string; }`（path=PNG 临时文件沙箱路径——发向出站 readFileChunk 数据源）
  - `export interface ClipboardFace { readTextByUser(): Promise<ClipboardTextImport>; importImageToPngFile(dir: string): Promise<ClipboardImageImport>; writeText(text: string): Promise<void>; writeImageFile(path: string): Promise<void>; }`（设备接口定义在 runtime——netstack/ClipboardPort 实现；64MB 预检在实现侧：文本 UTF-8 字节数/图片像素字节数，超限 ok=false 拒导）
  - `export interface ClipboardWritebackPlan { kind: 'text' | 'image'; path: string; contentKey: string; previewText: string; }`
  - `export function clipboardWritebackPlan(request: IncomingRequest, saved: SavedFileSummary[], settings: SettingsSnapshot): ClipboardWritebackPlan | null`（写回四门槛全过才非 null：①整会话单文件（files.length===1 且 saved.length===1）；②判定集命中（text→isClipboardTextPayload(fileName=request.files[0].fileName, mime=fileType, size)/image→isClipboardImagePayload——fileType 字段承载 MIME 值，发向构造侧同源）；③发送方指纹===settings.clipboardTarget（配对对端，P1——`''` 目标=不写回）；④类型开关（text→clipboardTextSync/image→clipboardImageSync）；contentKey：text=文件内容（读侧填）/image=saved[0].sha256Hex；previewText=text 时取内容、image 空）
  - `export class ClipboardSyncCoordinator { constructor(port: ClipboardFace | null, gate: ClipboardDedupGate, readTextFile: (path: string) => Promise<string>); async handleIncoming(request: IncomingRequest, saved: SavedFileSummary[], settings: SettingsSnapshot, onEngineEvent: (payload: string) => void): Promise<ClipboardWritebackOutcome> }`（编排：plan null→{written:false}；文本=readTextFile(finalPath)→contentKey=内容→gate.duplicateOfRecentWrite 查重→重复跳过→port.writeText 前后 gate.recordWrite→成功 emit `clipboard:written:text`；图片=contentKey=sha256Hex→查重→port.writeImageFile(finalPath) 包 gate.recordWrite→emit `clipboard:written:image`；port null/异常→{written:false}（容错不炸接收链）；事件 payload 零内容零键值）
  - `export interface ClipboardWritebackOutcome { written: boolean; kind: 'text' | 'image'; }`
  - `ReceiveDeps` 增 `clipboardSink?: ((request: IncomingRequest, saved: SavedFileSummary[]) => void) | null`（Constraint 16 可选——null=零行为兼容，既有调用点不传即旧语义；消费侧 `?? null`）；`ReceiveCoordinator.onCompleted` 在入史编排后 fire-and-forget 调 sink（异常吞——sink 失败不阻断终态收尾）
  - `EngineParts` 增 `clipboard?: ClipboardFace | null`（Constraint 16 可选——存量 fake 构造零改动，消费侧 `?? null`）；`EngineRuntime` 增 dispatch：`importClipboardText(): Promise<ClipboardTextImport>`/`importClipboardImage(cacheDir: string): Promise<ClipboardImageImport>`（件 null→{ok:false, rejectReason:'clipboard_unavailable'}）；装配：sink=Coordinator.handleIncoming 闭包（settings/onEngineEvent 经引擎闭包注入——写回后 emit `transfer_changed` 触发快照 refresh+AppHost 通知卡消费）
- Consumes: `IncomingRequest`/`SavedFileSummary`、`isClipboardTextPayload`/`isClipboardImagePayload`（任务 2）、`ClipboardDedupGate`（任务 2）、`SettingsSnapshot`（任务 1）、既有 `ReceiveDeps` 四字段+onCompleted 既有语义（入史先行后摘表 R5 锚不动——sink 挂在入史之后）

TDD 步骤:
1. [ ] 写失败测试 `ClipboardSync.test.ets`：`writebackPlan_gateMatrix`（单文件 clipboard.txt+text/plain+目标匹配+开关开→plan kind text；四门槛逐项破坏→null：双文件/clipboard.png+imageSync 关/目标不匹配（异指纹）/目标空/文件名非判定集）；`handleIncoming_textRoundTrip`（fake port+fake readTextFile→writeText 收到内容+gate recordWrite 被调+事件 `clipboard:written:text`）；`handleIncoming_duplicateSkipped`（gate 预置同 sha256Hex 键 3 秒内→writeText 未被调+written=false——回环防钉死）；`handleIncoming_imageUsesShaKey`（fake port.writeImageFile(finalPath) 收路径——不读文件内容）；`handleIncoming_portFailureTolerated`（fake port throw→written=false 不外溢）；`sinkFiresAfterHistory`（fake saveHistory 先于 sink 调用序断言——R5 时序锚延伸）；`importActions_delegateToFace`（fake face 两导入透传+null 件→unavailable）。
2. [ ] 跑验失败。
3. [ ] 实现（Coordinator+Deps 挂点+件面+动作）。
4. [ ] 跑验过+构建闸+存量全绿（ReceiveCoordinator 既有断言保锚：unknownOrTerminalSessionCallbacksAreNoOp 等逐字不回退）。
5. [ ] commit `feat(hmos): 剪贴板收向写回编排——单文件判定+配对目标+双开关四门槛+3 秒去重+抑制门包写+引擎剪贴板件面与粘贴导入动作`

### 任务 7：QR 裸矩阵纯函数转正（ui/viewmodel 域；⑥）

Files:
- Create: `harmonyos/entry/src/main/ets/ui/viewmodel/QrMatrix.ets`
- Create: `harmonyos/entry/src/test/QrMatrix.test.ets`（迁移 PocQr.test.ets 断言）
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Delete: `harmonyos/entry/src/main/ets/poc/qr/PocQr.ets`、`harmonyos/entry/src/test/PocQr.test.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（QR 自检台节 import 改指 ui/viewmodel/QrMatrix；渲染走 PixelMap 的自检台演示段改 Canvas 或保留最小重绘——行为零回退为准）

Interfaces:
- Produces: `export interface QrMatrix { size: number; modules: boolean[][]; }`、`export function qrMatrixOf(text: string): QrMatrix`（qrcodegen.QrCode.encodeText(text, Ecc.MEDIUM) 逐格抄矩阵——纯函数零设备 API；Ecc 档承袭 PoC 定值）
- Consumes: `@ohos/qr-code-generator`（存量依赖，host 可 import——纯 ArkTS）

TDD 步骤:
1. [ ] 写失败测试（存量断言迁移保锚）：`matrix_deterministicForUrl`（`http://192.168.1.20:53319` 两次生成 size/modules 全等）；`matrix_squareAndNonEmpty`（size>0=模块边长、modules.length===size、行内 length===size、布尔值域）；`matrix_growsWithText`（短链 vs 长链（口令开带 token 形态）→长文 size>=短文 size）。
2. [ ] 跑验失败。
3. [ ] 实现（迁移+PocDiscovery import 修正）。
4. [ ] 跑验过+构建闸。
5. [ ] commit `feat(hmos): QR 裸矩阵纯函数转正——链接文本到模块矩阵（Ecc.MEDIUM 版本自适应），PixelMap 渲染面移交组件域`

### 任务 8：Web 分享服务器转正与引擎开关联动（netstack 域；⑤）

Files:
- Create: `harmonyos/entry/src/main/ets/netstack/WebShareServer.ets`
- Modify: `harmonyos/entry/src/main/ets/runtime/EngineRuntime.ets`（EngineParts 增 `webShare?: WebShareControlFace | null`+dispatch `toggleWebShare`/`regenerateWebShareToken`+`webAuthorize` 编排+saveSettings 联动）
- Modify: `harmonyos/entry/src/main/ets/ui/AppHost.ets`（真实 WebShareServer 装配+deps 闭包接引擎接收链——authorize 桥 decisionSessions 登记+establish/progress/declined 三钩+settleConfirm web- 前缀判别）
- Modify: `harmonyos/entry/src/test/EngineRuntime.test.ets`、`List.test.ets`
- Delete: `harmonyos/entry/src/main/ets/poc/webshare/PocPlainHttpServer.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（webshare 自检台节改指新件——行为零回退）

Interfaces:
- Produces:
  - `export interface WebShareControlFace { start(): Promise<void>; stop(): Promise<void>; isRunning(): boolean; }`
  - `export interface WebShareDeps { settings: () => SettingsSnapshot; recentFiles: () => WebShareFileView[]; authorize: (sessionId: string, request: IncomingRequest) => Promise<AuthorizationResult | null>; establish: (sessionId: string, request: IncomingRequest) => void; progress: (sessionId: string, fileId: string, percent: number) => void; declined: (request: IncomingRequest, reason: string) => void; stagingPath: (request: IncomingRequest, fileId: string) => string; settle: (sessionId: string, outcome: { kind: 'completed'; saved: SavedFileSummary[] } | { kind: 'failed'; reason: string }) => void; onEvent: (payload: string) => void; sha256Hex: (bytes: Uint8Array) => Promise<string>; clock: () => number; log: (line: string) => void; }`（**C2/C3/C4 修复钉面**：`log` 一律 `/t/<redacted>` 脱敏——Constraint 3；`authorize`（sessionId 由服务器生成传入）=AppHost 桥两步——①`decisionSessions.set(request, sessionId)` 自登记（C4——与 TLS 通道 bridgedResolver 同形态同位置：Web 决策挂起后 decideIncoming 查表命中、后台通知接受/拒绝按钮 matchConfirmCandidate 匹配 Web 会话）②调 `engine.webAuthorize(sessionId, request)`（门卫四档评估先行——C2，详见下条 EngineRuntime）；`establish`=AppHost 桥接 `coordinator.beginSession`（C3——机器登记+onCompleted/onFailed 入史链+事件链激活；未登记会话 settle 恒 no-op）；`progress`=AppHost 桥接 `coordinator.onProgress`（C3——upload 流式期间逐块推进）；`declined`=AppHost 桥接 `coordinator.recordDeclined`（C3——与 TLS 通道 onDeclined 桥同构：四档拒/用户拒绝 reason='declined'、决策超时 reason='decision_timeout'，declined 入史与门卫链路对称）；`recentFiles`=stagingRoot 扫描 mtime 降序前 20 文件（决策 P2））
  - `WebShareServer implements WebShareControlFace`：TCPSocketServer listen `0.0.0.0:53319`（固定）+每连接缓冲至 `\r\n\r\n`；**请求解析口径（I6 修复钉面——HttpWire.parseHttpRequest 为全请求解析器，body 不完整恒返回 null，不可作流式收的驱动器）**：非 upload 路由（页面/口令表单/prepareUpload/download 请求头）收完整请求（header+Content-Length 定长 body 全量缓冲）后经 `parseHttpRequest` 解析一次成型；upload 路由自行解析请求行+`content-length` 头（复用 `contentLengthAcceptable`/`HTTP_BODY_LIMIT_BYTES` 上限判定，`buildHttpResponse` 构造非流式响应），body 分片**流式喂 `InboundUploadStream.feed`** 不全量缓冲（HttpServerSubset handleMessage 同形态）；chunked→400 拒（页面 JS 以 ArrayBuffer 上传恒 Content-Length，差异如实）；路由经 `webRouteOf`：index/tokenIndex→口令门（`webPinAttempt`，令牌取路径段/表单口令取 body 参数——错令牌与错口令同计数）→`renderWebSharePageHtml`（页面 sessionId 服务端生成内嵌）+响应经 `buildHttpResponse`（全量 body 页面）；prepareUpload→body JSON {fileName,size,sha256?}→合成 `IncomingRequest`（sender=合成 DeviceInfo：alias `'Web browser'`/fingerprint=`webPeerFingerprint(ip, ua)`/deviceType `'web'`/port 0/protocol `'http'`/version `'2.2'`——B 稿合成身份钉值）→生成 sessionId（`WEB_SESSION_PREFIX` 前缀）→`awaitDecisionOutcome(() => deps.authorize(sessionId, request), 60s)`（Web 决策 60s 超时单源收尾——C4；AppHost decideIncoming 的 UI 兜底计时器对 Web 同样成立，双路径同归拒绝）→结果分支（**C2 钉面**）：ACCEPT/ACCEPT_PARTIAL→200 {sessionId,fileId,token}（Web 会话簿：单文件一令牌，与 TLS 通道会话互不串——`web-` 前缀+逐文件 token；**响应发出前调 `deps.establish(sessionId, request)`**——C3 接受即登记，机器 QUEUED 起步）；REJECT→403+`deps.declined(request, 'declined')`（四档拒与用户拒绝同口径——declinedReasonForAuthorization 语义承袭）；null（决策超时）→403+`deps.declined(request, 'decision_timeout')`；upload→token 校验→body 流式写 staging（InboundUploadStream 复用：`.part`→fsync→摘要→原子改名；**流式期间逐块调 `deps.progress(sessionId, fileId, percent)`**——C3 对齐 TRANSFER_PROGRESS 面）→sha256 符→**`deps.progress(sessionId, fileId, 100)` 先行再 `deps.settle completed`**（C3——settleUpload 的 onProgress(100)→onCompleted 时序同构：机器 TRANSFERRING 收口后才 finishCompleted）（saved 构造含 finalPath/size/sha256Hex——写回判定/入史同链）/不符→422+`settle failed('sha256_mismatch')`（Web 会话簿同删）；download→sessionId/fileId 校验+文件存在→**流式响应自构头**（`HTTP/1.1 200 OK`+`Content-Length: <文件字节数>`+Content-Type+`Connection: close`——I6：下载为文件流不适用 buildHttpResponse 全量 body 形态，响应头自构+分块 send（长超时——浏览器分钟级下载，B 稿 §8.3））；`body 上限=HTTP_BODY_LIMIT_BYTES`（1GiB 承袭，`contentLengthAcceptable` 复用）；stop→off/close/会话簿清空（端口释放重绑语义）
  - `EngineParts` 增 `webShare?: WebShareControlFace | null`（Constraint 16 可选——存量 fake 构造零改动）；`EngineRuntime` 增 `webAuthorize(sessionId: string, request: IncomingRequest): Promise<AuthorizationResult | null>`（**C2 修复核心——Web 通道授权编排，门卫四档评估先行**：①调 `coordinator.authorize(request)`（evaluateAccess 四档单源评估，与 TLS 通道同函数同语义）→REJECT→直接返回 REJECT 结果（入史由 WebShareServer 侧经 deps.declined 统一——服务器单点入史与 HttpServerSubset establishSession 同构）；ACCEPT/ACCEPT_PARTIAL→直接返回（零 UI 桥调用——FULL_ACCESS 直放行）；②仅 AWAIT_DECISION→`coordinator.pendingDecision(sessionId, request, hooks.incomingDecide)`（UI 决策桥——Ask 档弹接收确认/后台通知，Web 端响应挂起至决策；用户接受→ACCEPT/拒绝→REJECT/null→null）。**编排不绕过 evaluateAccess、不无条件挂 UI 桥**——OFF 档浏览器上传直接 REJECT 403（拒绝一切档不失效）、TRUSTED_ONLY 未信任 Web 合成对端 REJECT 403（白名单档不失效））；`toggleWebShare(enabled: boolean): Promise<{ ok: boolean; reason: string }>`（开：settings.webShare=true 持久+face.start()——若口令关自动生成 8 位令牌（token 空→generateWebShareToken）+emit config_changed；失败→设置回滚+reason 透传；关：face.stop()+持久+emit）；`regenerateWebShareToken(): string`（旧链接失效——token 重生成+持久+config_changed；口令关态调用先开后生成）；`saveSettings` 联动：webShare 值变化→同步 start/stop face
  - `AppHost` 装配：`new WebShareServer(deps)`，deps.settings=引擎设置闭包、**deps.authorize=(sessionId, request)=>{ this.decisionSessions.set(request, sessionId); return engine.webAuthorize(sessionId, request); }**（C4 自登记+engine.webAuthorize 桥——两步闭包）、**deps.establish=(sessionId, request)=>coordinator.beginSession(sessionId, request)**、**deps.progress=(sessionId, fileId, percent)=>coordinator.onProgress(sessionId, fileId, percent)**、**deps.declined=(request, reason)=>coordinator.recordDeclined(request, reason)**（C3 三钩）、deps.recentFiles=stagingRoot 扫描闭包、deps.settle=coordinator.onCompleted/onFailed、deps.onEvent=(payload)=>hub.emit(TRANSFER_CHANGED, payload)（`web:visitor:<ip>:uploaded:<n>` 文法——任务 1 已入宪）；**settleConfirm 增 web- 前缀判别（C4）**：`if (accepted && !entry.sessionId.startsWith(WEB_SESSION_PREFIX))` 才发 S06 导航意图——Web 确认接受只推进上传（会话数据在 Web 会话簿，接收进度页无对应数据源），不跳接收页
- Consumes: `HttpWire.parseHttpRequest`/`contentLengthAcceptable`/`HTTP_BODY_LIMIT_BYTES`/`buildHttpResponse`（零改动复用——I6 口径：parseHttpRequest 仅全量请求面、upload 流式自行解析、非流式响应用 buildHttpResponse、下载流自构头）、`InboundUploadStream(env, dir, fileName, expectedSha256, …)`（签名以现势代码为准——`feed(chunk)` 流式喂入）、`webRouteOf`/`webPinAttempt`/`renderWebSharePageHtml`/`webPeerFingerprint`/`generateWebShareToken`/`WEB_SESSION_PREFIX`（任务 4）、`ReceiveCoordinator.authorize`（四档评估单源——C2）/`pendingDecision`/`beginSession`/`onProgress`/`recordDeclined`（C3 三链）、`awaitDecisionOutcome`（netstack 既有导出——Web 侧决策超时单源同构复用）、`DeviceStagingEnv`

TDD 步骤:
1. [ ] 写失败测试 `EngineRuntime.test.ets` 追加（fake WebShareControlFace+gate 四档切换+fake hooks.incomingDecide 计数器）：`toggleWebShare_startStopFlow`（开→face.start 被调+settings.webShare=true+持久面写入（fake SettingsStore 断言）+config_changed 事件；关→stop+false 持久）；`toggleWebShare_startFailureRollsBack`（face.start reject→ok=false+reason 非空+设置回滚 false）；`toggleWebShare_enablesPinTokenOnDemand`（token 空时开→token 变 8 位非空——B 稿「开启自动生成」）；`regenerateToken_invalidatesOld`（旧 token≠新 token+持久+口令关态先开后生成）；`saveSettings_webShareDeltaDrivesFace`（saveSettings webShare true→false→face.stop 被调）；**C2 四档×Web 合成对端矩阵（webAuthorize 编排）**：`webAuthorize_offGateRejectsNoUiBridge`（gate=OFF→返回 REJECT+incomingDecide 零调用——「pendingDecision 零调用恒 403」：拒绝一切档浏览器上传不弹确认卡）；`webAuthorize_trustedOnlyUntrustedRejects`（gate=TRUSTED_ONLY+Web 合成对端未受信→REJECT+零 UI 桥——白名单档不失效）；`webAuthorize_fullAccessAllowsDirectly`（gate=FULL_ACCESS→ACCEPT+acceptedFiles 全量 token+incomingDecide 零调用——直放行零 UI）；`webAuthorize_askGateRoutesUiBridge`（gate=ASK→AWAIT→incomingDecide 恰一次调用（UI 桥唯一档）+decide true→ACCEPT）；`webAuthorize_askUserRejectReturnsReject`（ASK+decide false→REJECT——用户拒绝透传）。WebShareServer 设备壳行为（listen/路由/流式/establish/progress 时序）host 不测——路由判定已在任务 4 纯函数钉死、webAuthorize 四档矩阵本任务钉死，服务器壳构建闸+emulator 生命周期走查（Web Ask 接受→无 S06 导航、上传继续——任务 21 收口走查项）。
2. [ ] 跑验失败。
3. [ ] 实现（服务器+件面+webAuthorize 编排+动作+AppHost 装配（authorize/establish/progress/declined 四桥+settleConfirm web- 判别）+PocDiscovery import 修正+删旧 PoC 件）。
4. [ ] 跑验过+构建闸+存量全绿。
5. [ ] commit `feat(hmos): Web 分享 53319 明文服务——页面/上传进门卫四档链路（Web 合成对端，四档评估先行）/会话登记与进度钩/下载流式长超时/口令令牌门与引擎开关联动（启停持久+失败回滚+令牌按需生成）`

### 任务 9：剪贴板设备壳与截图监视器转正（netstack 域；④⑬）

Files:
- Create: `harmonyos/entry/src/main/ets/netstack/ClipboardPort.ets`（implements ClipboardFace）
- Create: `harmonyos/entry/src/main/ets/netstack/ScreenshotWatcher.ets`
- Modify: `harmonyos/entry/src/main/ets/runtime/EngineRuntime.ets`（EngineParts 增 `screenshot?: ScreenshotWatchFace | null`+dispatch `sendScreenshot`+saveSettings 联动）
- Modify: `harmonyos/entry/src/main/ets/ui/AppHost.ets`（ClipboardPort/ScreenshotWatcher 真实件注入+hit→dispatch 链）
- Modify: `harmonyos/entry/src/test/EngineRuntime.test.ets`、`List.test.ets`
- Delete: `harmonyos/entry/src/main/ets/poc/clipboard/PocClipboard.ets`、`poc/screenshot/PocScreenshotWatcher.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（clipboard/screenshot 自检台节改指新件——行为零回退）

Interfaces:
- Produces:
  - `ClipboardPort implements ClipboardFace`：`readTextByUser()`（getData→getRecord(0) mime 校验→toPlainText→UTF-8 字节数 64MB 预检——PocClipboard 语义转正）；`importImageToPngFile(dir)`（getData→pixelMap→getImageInfo 像素 64MB 预检→image.createImagePacker packing PNG→写 `<dir>/clipboard.png`→返回 path/size/width/height——发向数据源落临时文件）；`writeText(text)`（64MB 预检+createData(MIMETYPE_TEXT_PLAIN)+setData——**抑制门由 ClipboardSyncCoordinator 包调用**，本件不做抑制簿记（单一职责，门在 runtime））；`writeImageFile(path)`（fs 读 PNG→image.createPixelMap→createData(MIMETYPE_PIXELMAP)+setData→pixelMap.release——B 稿写回形态）；`onUpdate(cb: () => void): void`（systemPasteboard.on('update') 挂载——**M4 职责钉面：onUpdate 仅承载抑制记账**（AppHost 路由 ClipboardDedupGate.suppressionActive→吞——自身写回触发的迟到回调不外溢）；**3 秒回环判定不在监听侧**——回环去重单源在收向 Coordinator（任务 6 handleIncoming 消费 duplicateOfRecentWrite）；外部更新零读取零动作（D1 甲：不做静默后台读——监听零去重判定零动作触发，仅抑制窗记账））
  - `export interface ScreenshotHit { uri: string; displayName: string; size: number; }`
  - `export interface ScreenshotWatchFace { start(): Promise<void>; stop(): void; isRunning(): boolean; setHitListener(listener: ((hit: ScreenshotHit) => void) | null): void; setSkipListener(listener: ((hit: ScreenshotHit, pattern: string) => void) | null): void; }`
  - `ScreenshotWatcher implements ScreenshotWatchFace`：媒体库根订阅+NOTIFY_ADD/NOTIFY_ALBUM_ADD_ASSET+extraUris 优先 uris 兜底+资产查询（DISPLAY_NAME/SIZE/DATE_ADDED_MS）+`isScreenshotCandidate`（注入 now）+排除规则取 `settings().screenshotRules`（闭包注入）+64MB 预检+READ_IMAGEVIDEO requestPermissionsFromUser（未授权不注册订阅，如实打点——ACL 受限授权链挂真机）——PocScreenshotWatcher 语义转正
  - `EngineParts` 增 `screenshot?: ScreenshotWatchFace | null`（Constraint 16 可选——存量 fake 构造零改动）；`EngineRuntime.sendScreenshot(hit: ScreenshotHit): string | null`（`screenshotSendTarget(settings, peerViews())`→null→emit `screenshot:dropped:no_target`（TRANSFER_CHANGED payload）+返回 null；命中（返回 PeerView，对位 peerRecord 同源）→单文件 spec（`files=[makeFileMetadata('screenshot', hit.displayName, hit.size, 'image/png', null, null)]`；**target 三元组钉值（I7，与任务 3 重建分支同形）**：`targetAddress=PeerView.address`/`targetPort=PeerView.port`/`targetAlias=resolvedAlias(PeerView)`（peerViews() 对位项——noteAlias 镜像合成单源）；`pinPromptPolicy=PROMPT`）+`fileSources={'screenshot': hit.uri}`→enqueueOutbound+emit `screenshot:autosent:<sessionId>`；返回 sessionId）；`EngineRuntime.recordScreenshotExcluded(hit: ScreenshotHit): void`（命中排除规则的跳过入史：direction outgoing/terminalState cancelled/reason `'screenshot_excluded'`/fileName=displayName/size=hit.size+emit history_changed——A 稿 S10「记一笔活动（历史可见）」兑现，AppHost 经 watcher skip 监听路由至此）
  - `saveSettings` 联动：`screenshotWatch` 值变化→face.start/stop；规则表变化→watcher 闭包即时生效（settings 闭包读现势）
- Consumes: `ClipboardFace`（任务 6）、`isScreenshotCandidate`/`matchesExcludeRules`（任务 5）、`screenshotSendTarget`（任务 5）、pasteboard/image/photoAccessHelper/abilityAccessCtrl kit、`PocLog` 保留消费（自检台打点）

TDD 步骤:
1. [ ] 写失败测试 `EngineRuntime.test.ets` 追加（fake ScreenshotWatchFace+fake parts）：`sendScreenshot_targetMissingDrops`（目标空→无出站（fake executor start 未被调）+`screenshot:dropped:no_target` 事件入流）；`sendScreenshot_enqueuesSingleFileSpec`（目标齐→executor 收 spec：单文件 id='screenshot'/displayName/size/'image/png' 等值+fileSources 含 hit.uri+**target 三元组等值断言（I7）**：targetAddress=PeerView.address/targetPort=PeerView.port/targetAlias=resolvedAlias(PeerView) 三值与 fake registry/notes 注入现势全等+`screenshot:autosent:` 事件）；`screenshotWatchToggle_drivesFace`（saveSettings 开→face.start；关→stop）；`recordScreenshotExcluded_writesActivity`（fake HistoryStore 收 direction outgoing/terminalState cancelled/reason 'screenshot_excluded'/fileName 记录）。设备壳（pasteboard/photoAccessHelper）host 不测。
2. [ ] 跑验失败。
3. [ ] 实现（两转正件+件面+动作+AppHost 注入+PocDiscovery import 修正+删旧两件）。
4. [ ] 跑验过+构建闸+存量全绿。
5. [ ] commit `feat(hmos): 剪贴板设备壳与截图监视器转正——pasteboard 读写/PNG 打包落盘+媒体库根订阅候选判定+自动发送链与排除入史（引擎件面联动）`

### 任务 10：揭示网关与授权目录链路（netstack 域；⑨+D5 甲）

Files:
- Create: `harmonyos/entry/src/main/ets/netstack/RevealGateway.ets`
- Create: `harmonyos/entry/src/main/ets/netstack/DownloadDirGateway.ets`
- Modify: `harmonyos/entry/src/main/ets/runtime/EngineRuntime.ets`（EngineParts 增 `reveal?`/`downloadDir?` 两可选件+dispatch 三动作+启动激活）
- Modify: `harmonyos/entry/src/main/ets/ui/AppHost.ets`（两真实件注入+启动激活流程）
- Modify: `harmonyos/entry/src/test/EngineRuntime.test.ets`、`List.test.ets`

Interfaces:
- Produces:
  - `export type RevealOutcome = 'opened' | 'fellBackToManager' | 'unavailable';`
  - `export interface RevealTarget { path: string; fileType: string; }`（path=历史 sourcePath 或 saved finalPath；fileType=历史 fileType）
  - `export interface RevealFace { reveal(target: RevealTarget): Promise<RevealOutcome>; }`
  - `RevealGateway implements RevealFace`（D6 预案三通道：fileType image/*|video/*→相册定位 want（photoAccessHelper 相册 URI 形态——真机实证后校准）；其余→隐式 Want `ohos.want.action.viewData`+fileUri（打开文件）；两通道失败→文件管理器 want 兜底；全失败→`'unavailable'`——跳转形态未实证，预案实现+真机挂起，各通道失败降级链如实打点）
  - `export interface DownloadDirFace { pick(): Promise<string | null>; activate(uri: string): Promise<boolean>; }`
  - `DownloadDirGateway implements DownloadDirFace`（pick=DocumentViewPicker select(FOLDER)→URI；activate=@ohos.fileshare.persistPermission 重激活（重启后失效语义——A 稿 §10「重启后需激活·点按重新授权」））
  - `EngineParts` 增 `reveal?: RevealFace | null`、`downloadDir?: DownloadDirFace | null`（Constraint 16 可选——存量 fake 构造零改动）；dispatch 增：`revealHistoryEntry(record: HistoryEntryRecord): Promise<RevealOutcome>`（`record.sourcePath ?? ''` 空→`'unavailable'`；件 null→`'unavailable'`；否则 face.reveal）；`pickDownloadDir(): Promise<{ ok: boolean; uri: string }>`（face.pick→非空→settings.downloadDirUri=uri 持久+activate→成功 setStagingRoot(uri)+emit config_changed、失败保持沙箱+ok=false reason 透传——D5 甲「授权目录为默认+沙箱兜底」）；`refreshDownloadDirActivation(): Promise<boolean>`（已存 URI 重激活→成功 setStagingRoot、失败保持沙箱）；`downloadDirState(): { uri: string; active: boolean }`（同步查询：uri=`settings.downloadDirUri ?? ''`、active=引擎内激活结果标志——S03 行右值数据源，不进 AppSnapshot 零快照手术）；启动序：`start()` 内 `settings.downloadDirUri ?? ''` 非空→downloadDir.activate→成功 setStagingRoot(uri)/失败留沙箱（stagingRoot 默认 `filesDir/Download/AirLane` 承袭）
- Consumes: DocumentViewPicker/@ohos.fileshare.persistPermission/want（kit 面）、`HistoryEntryRecord.sourcePath`（任务 3）、既有 `setStagingRoot`（EngineRuntime 现势签名）

TDD 步骤:
1. [ ] 写失败测试 `EngineRuntime.test.ets` 追加（fake 两件）：`revealDelegatesByRecord`（sourcePath 非空→face.reveal 收 RevealTarget 等值+返回透传；空/件 null→'unavailable'）；`pickDownloadDir_persistsAndActivates`（fake pick 返回 uri→activate true→settings 持久+stagingRoot 切换断言（stagingRoot 经 fake receiveDeps 查询面可见））；`pickDownloadDir_activationFailKeepsSandbox`（activate false→stagingRoot 仍沙箱默认+ok=false）；`startActivatesPersistedDir`（parts 启动前 settings 预置 uri→fake activate true→启动后 stagingRoot=uri）；`startActivationFailureFallsBackSandbox`（activate false→沙箱+引擎不 error 态）。
2. [ ] 跑验失败。
3. [ ] 实现（两网关+件面+动作+启动激活+AppHost 注入）。
4. [ ] 跑验过+构建闸+存量全绿。
5. [ ] commit `feat(hmos): 揭示等价网关与授权目录链路——历史源路径三通道揭示（预案+真机校准挂起）+目录选取持久重激活与沙箱兜底（D5 甲）`

### 任务 11：ShareExtension 双向转正（share/netstack/module 域；⑩）

Files:
- Create: `harmonyos/entry/src/main/ets/share/SharePayload.ets`（转正 PocShareRules）
- Create: `harmonyos/entry/src/main/ets/share/ShareReceiveAbility.ets`（转正 PocShareReceiver）
- Create: `harmonyos/entry/src/main/ets/share/ShareLandingPage.ets`（转正 PocShareLanding——产品形态落地页）
- Create: `harmonyos/entry/src/main/ets/netstack/ShareOutGateway.ets`（转正 PocShareSender）
- Modify: `harmonyos/entry/src/main/ets/ui/viewmodel/NavParams.ets`（NavIntent.route 增 `'compose'`+`compose: ComposePreset | null` 新字段）
- Modify: `harmonyos/entry/src/main/ets/ui/AppModels.ets`（NavIntent 消费面类型联动）
- Modify: `harmonyos/entry/src/main/ets/ui/AppHost.ets`（handleWantRoute 增 compose 路由分发）
- Modify: `harmonyos/entry/src/main/ets/entryability/EntryAbility.ets`（onNewWant/pendingWant 走 compose 路由）
- Modify: `harmonyos/entry/src/main/module.json5`（PocShareReceiver→ShareReceiveAbility：name/srcEntry 转正命名；label `$string:share_extension_label` 承袭）
- Modify: `harmonyos/entry/src/main/resources/base/profile/main_pages.json`（`poc/share/PocShareLanding`→`share/ShareLandingPage`）
- Create: `harmonyos/entry/src/test/SharePayload.test.ets`（迁移 PocShareRules.test.ets 断言）
- Modify: `harmonyos/entry/src/test/NavParams.test.ets`、`List.test.ets`
- Delete: `poc/share/PocShareReceiver.ets`、`poc/share/PocShareLanding.ets`、`poc/share/PocShareRules.ets`、`poc/share/PocShareSender.ets`、`test/PocShareRules.test.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（share 自检台节 import 改指新件）

Interfaces:
- Produces:
  - `SharePayload.ets`：`export enum SharePayloadKind { TEXT, SINGLE_URI, MULTI_URI, EMPTY }`、`export interface SharePayload { kind: SharePayloadKind; text: string; uris: string[]; }`、`export function shareClassify(text: string, uris: string[]): SharePayload`、`export function shareExtractFromWant(parameters: Record<string, Object> | undefined, wantUri: string, wantType: string): SharePayload`、`export function shareHandoffEligible(payload: SharePayload): boolean`（kind!==EMPTY——空载荷不进 S04 回链）、`export const SHARE_KEY_STREAM = 'ability.params.stream'`/`SHARE_KEY_TEXT = 'ability.params.text'`/`SHARE_MIME_TEXT = 'text/plain'`（语义逐字承袭 PocShareRules）
  - `export interface ShareHandoff { text: string; uris: string[]; }`、`export interface ComposePreset { targets: string[]; share: ShareHandoff | null; }`（NavParams——分享回链 compose={targets:[], share:{text,uris}}；卡片速发 compose={targets:[fp], share:null}——两消费面同构单源）
  - `NavIntent` 增字段：`route: 'session' | 'receive' | 'history' | 'compose' | 'home'`（route 联合类型成员扩展——存量 'session'/'receive'/'history' 赋值零破裂；'home' 任务 18 消费）、`compose?: ComposePreset | null`（Constraint 16 可选——既有三 route 消费面零改动，消费侧 `?? null` 兜底）
  - `ShareReceiveAbility extends ShareExtensionAbility`：`onSessionCreate(want, session)`→双通道解析（主 systemShare.getSharedData→SharedRecord content/uri 归一；异常回退 `shareExtractFromWant(want.parameters, want.uri, want.type)`）→**主应用回链**：`this.context.startAbility({ abilityName: 'EntryAbility', parameters: { [WANT_ROUTE_KEY]: 'compose', airlaneShareText: text, airlaneShareUris: uris }, flags: FLAG_AUTH_READ_URI_PERMISSION })`（授读标志转发——URI 临时权限转发链真机实证，失败降级=载荷先拷沙箱中转（PoC ⑤ 降级预案承袭，真机裁））→`session.loadContent('share/ShareLandingPage', storage)`（落地页：载荷摘要（类型/字符数/文件数）+「已在 AirLane 打开发送选择流」说明——面板内呈现，A 稿 S15「分享面板选择→拉起应用发送流」）
  - `ShareOutGateway`：`shareText(text: string): Promise<void>`/`shareFiles(uris: string[], type: string): Promise<void>`（隐式 Want `ohos.want.action.sendData`+stream 列表+FLAG_AUTH_READ_URI_PERMISSION——发起侧语义转正，演示文件删除改真实 URI 入参）
  - `AppHost.handleWantRoute` 增：route 'compose'→`AppViewModel.requestNavigation({route:'compose', sessionId:'', compose:{targets:[], share:{text: parameters['airlaneShareText'] ?? '', uris: parameters['airlaneShareUris'] ?? []}}})`（want.parameters 消费键与 ShareReceiveAbility 写入键同源常量——`AIRLANE_SHARE_TEXT`/`AIRLANE_SHARE_URIS` 定义 NavParams 导出）
- Consumes: `systemShare.getSharedData`（@kit.ShareKit）、`WANT_ROUTE_KEY`（NavParams 既有）、`FLAG_AUTH_READ_URI_PERMISSION`

TDD 步骤:
1. [ ] 写失败测试 `SharePayload.test.ets`（存量断言迁移保锚：classify 四形矩阵/extractFromWant stream 单 string+string[] 两形/去重/text 回退 want.uri+`shareHandoffEligible_emptyRejected`（kind EMPTY→false、其余三形→true））；`NavParams.test.ets` 追加：`navIntentComposeRouteCarriesPreset`（compose 路由携 preset 等值断言）。
2. [ ] 跑验失败。
3. [ ] 实现（四件转正+路由扩展+module/main_pages 转正+PocDiscovery import 修正+删旧四件）。
4. [ ] 跑验过+构建闸+存量全绿。
5. [ ] commit `feat(hmos): 系统分享双向转正——接收侧双通道载荷解析+主应用回链（授读转发）+落地页与发起侧隐式 Want 分享`

### 任务 12：S04 剪贴板面板第三分支（pages 域；④ UI）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/ComposePage.ets`（分段条三分支+剪贴板面板）
- Modify: `harmonyos/entry/src/main/ets/ui/viewmodel/ComposeViewModel.ets`（剪贴板导入态+负载构造）
- Modify: `harmonyos/entry/src/main/resources/{base,zh_CN,en_US}/element/string.json`（clipboard 域键——A 稿 §8 前缀表：clipboard_paste_import_text/image、clipboard_auth_hint、clipboard_preview_label_txt/png、clipboard_too_large、compose_tab_clipboard）

Interfaces:
- Produces:
  - ComposePage 剪贴板面板（A 稿 S04:245-247）：两「粘贴导入」大按钮（文本/图片+授权提示副行——perms_clipboard_read_hint 域键）+导入预览卡（文本内容截断呈现/图片缩略 Image(path)+`clipboard.txt/clipboard.png` 标签）+64MB 超限不导并发通知（Toast+rejectReason 呈现）；compose-bar 摘要第三形态（`剪贴板 · 类型 · 大小`——A 稿 S04:248-249）；发送使能=目标非空+已导入；发送→文本=临时文件 `${cacheDir}/clipboard.txt`（fs 写 UTF-8——ComposeViewModel 既有文本包装同构）+`makeFileMetadata(fileId, 'clipboard.txt', byteLength, 'text/plain', null, text)`（preview 填文本——B 稿文本单文件填 preview）；图片=导入所得 PNG path+`makeFileMetadata(fileId, 'clipboard.png', size, 'image/png', null, null)`（图片不填 preview）→fileSources 携 path→dispatch.sendOutbound；分段条三分支互斥（文件/文本/剪贴板——现两分支扩三，A 稿 S04:240-241）
  - ComposeViewModel 增：`importedText: ClipboardTextImport | null`/`importedImage: ClipboardImageImport | null`/`importClipboard(kind)`（dispatch.importClipboardText/importClipboardImage(cacheDir) 消费）/`clipboardPayload()`（发送时构造 files+fileSources——vm 纯计算 host 可测沿用既有 ComposeViewModel.test 形态）
- Consumes: `dispatch.importClipboardText/importClipboardImage`（任务 6）、`Token`、`$r` 键

TDD 步骤:
1. [ ] 写失败测试 `ComposeViewModel.test.ets` 追加（vm 纯计算，host）：`clipboardTextPayload_wrapsPreview`（导入文本→payload：单文件 clipboard.txt/text/plain/size=字节长/preview=文本本体）；`clipboardImagePayload_omitsPreview`（导入图片→单文件 clipboard.png/image/png/preview null/fileSources 指向 path）。
2. [ ] 跑验失败→实现 vm→跑验过+构建闸。
3. [ ] emulator 渲染验：分段条三分支互斥切换；剪贴板面板两按钮+授权提示副行（emulator 剪贴板 getData 缺陷→导入失败态 Toast 如实呈现+授权提示照常——读链挂真机）；文本/图片预览卡形态（经自检台注入 clipboard 面板假导入态——开发验证面预览形态）；摘要第三形态+发送禁用（未导入）/使能（导入态注入）。
4. [ ] i18n 键数校验过。
5. [ ] commit `feat(hmos): 发送内容选择页剪贴板第三分支——粘贴导入两按钮+预览卡+64MB 预检+clipboard.txt/png 负载构造`

### 任务 13：S10 截图排除规则屏（pages 域；⑬ UI）

Files:
- Create: `harmonyos/entry/src/main/ets/pages/RulesPage.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/Index.ets`（navDestination 注册 RulesPage）
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（rules 域键——A 稿 §8 四新域：rules_title/rules_add_hint/rules_empty/rules_note/rules_note_star_rules_all/rules_sample_*×6）

Interfaces:
- Produces（A 稿 S10:374-386 逐行）：nav-head 返回+规则列表卡（rule-row：等宽模式码+删除钮）+添加卡（输入框+「添加」钮+示例 chips 六枚：`Screenshot*`/`屏幕快照*`/`*CleanShot*`/`*Snipaste*`/`Scr??nshot*`/`*私人*`）+说明 note；输入 glob 模式回车/添加（重复拒绝 Toast——addExcludeRule 纯函数）；示例 chip 点击即加；删除即移；零规则空态（「零规则 = 全部截图发送（向后兼容默认）」说明）；单条 `*`=事实关停（说明 note 明示——matchesExcludeRules 单源语义呈现）；规则变更→dispatch.saveSettings（screenshotRules 增删后快照持久）+watcher 闭包即时生效（任务 9 语义）
- Consumes: `addExcludeRule/removeExcludeRule`（任务 5）、`SettingsSnapshot.screenshotRules`、`$r` rules 域键、Token（等宽 monospace）

TDD 步骤:
1. [ ] 构建闸过+存量单测绿。
2. [ ] emulator 渲染验：零规则空态说明；输入添加+重复拒绝 Toast；六示例 chip 点击即加；删除即移；单条 `*` 时关停说明 note 呈现；返回弹栈；规则持久回读（重进页）。
3. [ ] i18n 键数校验过。
4. [ ] commit `feat(hmos): 截图排除规则屏——glob 规则增删（重复拒绝）+示例 chips+零规则全发与单条星号关停说明`

### 任务 14：S11 Web 分享屏、QR 卡与设备首页快捷行（pages+ui 组件域；⑤⑥ UI+次级记档）

Files:
- Create: `harmonyos/entry/src/main/ets/pages/WebSharePage.ets`
- Create: `harmonyos/entry/src/main/ets/ui/viewmodel/WebShareViewModel.ets`
- Create: `harmonyos/entry/src/main/ets/ui/components/QrCodeCard.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/Index.ets`（navDestination 注册 WebSharePage）
- Modify: `harmonyos/entry/src/main/ets/pages/DeviceDetailPage.ets`（连接信息组增 Web 分享地址行——⑥ 辅屏）
- Modify: `harmonyos/entry/src/main/ets/pages/HomePage.ets`（快捷行 4 钮——服务卡片/系统分享/Web 分享三钮补齐）
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（webshare 域键+home 快捷键——A 稿 §8：webshare_title/status_on/off/status_note_plain_http/link_label/copy/qr_hint/pin_toggle/pin_on_note/pin_off_confirm_title/body、home_quick_card/share/web）

Interfaces:
- Produces（A 稿 S11:388-409 逐行）：
  - 状态卡（ws-ico+「分享进行中/已停止」+副题「明文 HTTP · 端口 53319 · 与主传输服务独立」+开关——toggleWebShare 消费；停止态副题「监听已停止 · 端口已释放 · 开启后重绑」）
  - 链接卡（等宽 code+复制钮）：口令开=`http://<本机 IP>:53319/t/<token>`、关=裸 `http://<ip>:53319`；复制=页面级 pasteboard 直写（`pasteboard.createData(MIMETYPE_TEXT_PLAIN)+setData`——**M2 钉面：页面级一次性 UI 动作，非 ClipboardPort 写回面、不经 ClipboardDedupGate 抑制门**——设计理由：无监听动作后果（不触发 onUpdate 再监听链），与收向写回编排（任务 6）职责分离；**实现注释钉明本口径**，页面级设备交互同 DocumentViewPicker 先例）+Toast
  - 二维码卡（168vp QrCodeCard——`qrMatrixOf(webShareLink(...))` 矩阵 Canvas 白底黑块渲染；说明「可扫出真实链接」）
  - 口令卡（访问口令开关+动态副题：开=「链接携带访问令牌 · 免输口令」/关=「局域网访客免口令直传」）；口令关闭→ConfirmDialog 危险确认（免口令后果明示——S03 同源交互）；**M6 呈现面同步**：页面口令说明文案与 WebShareViewModel/页面实现注释同步注记「访问令牌 8 位（`WEB_TOKEN_LENGTH`，B 稿钉值；macOS 母本默认 6 位——鸿蒙按 B 稿 8 定档，跨端差异如实呈现不误导位数预期）」——任务 4 常量注记的呈现面兑现
  - 本机 IP 源=`@ohos.net.connection` 现势主网口地址（页面级设备交互；取不到呈现「–」如实——真机组网后自动）
  - DeviceDetailPage 连接信息组增「Web 分享」kv 行（webShare 开时呈现 `http://<ip>:53319`+口令开携 token+复制钮——B 稿 §8.2 ⑥ 辅屏）
  - HomePage 快捷行 4 钮（A 稿 S01 quick-row）：多选群发（既有）+服务卡片（guide 半模态：桌面长按图标添加说明——应用不代系统添加卡片，如实形态）+系统分享（ShareOutGateway 分享最近接收文件=快照 history 最新收向 completed 记录的 sourcePath——无记录 Toast 引导「暂无可分享文件」，决策 P5）+Web 分享（push S11）
  - `WebShareViewModel`：`webShareLink(ip: string, token: string): string`（token 空→裸链接/非空→`/t/${token}`——host 测：`webShareLink_twoForms`）
- Consumes: `qrMatrixOf`（任务 7）、`dispatch.toggleWebShare/regenerateWebShareToken`（任务 8）、`ShareOutGateway`（任务 11）、`SettingsSnapshot.webShare/webShareToken`、`HistoryEntryRecord.sourcePath`（任务 3）、Token

TDD 步骤:
1. [ ] 写失败测试 `WebShareViewModel` 纯函数（新建 vm 测试小件——`webShareLink_twoForms`）→跑验失败→实现→跑验过。
2. [ ] 构建闸+存量单测绿。
3. [ ] emulator 渲染验：状态卡两态（开=emulator 53319 监听可起——明文 TCPSocketServer emulator 可用）+副题文案；链接卡等宽呈现+复制钮（写剪贴板后 Toast——写向无 emulator 缺陷，回验经自检台 paste 指示或粘贴输入框手工核对）；QR 卡 168vp 矩阵渲染（真实链接矩阵——可扫性挂真机）；口令卡两态+关闭危险确认链；S08 Web 地址行两态（开/关不呈现）；S01 快捷行 4 钮（服务卡片 guide 半模态/系统分享无记录 Toast+有记录（自检台种子）跳分享链/Web 分享跳 S11）；「模拟访客上传请求」演示物零呈现（A 稿 §1 剔除清单核对）。
4. [ ] i18n 键数校验过。
5. [ ] commit `feat(hmos): Web 分享屏——状态/链接/二维码/口令四卡（口令开链接携 8 位令牌+关闭危险确认）与设备详情 Web 地址行、首页快捷行四钮`

### 任务 15：S03 设置三组与下载目录行（pages 域；⑧+D5 甲）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/SettingsPage.ets`
- Modify: `harmonyos/entry/src/main/ets/ui/viewmodel/SettingsViewModel.ets`
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（settings 域扩展：settings_clipboard_group/text/image/target、settings_screenshot_group/watch/target/rules、settings_web_group/toggle/pin/link_entry、settings_download_dir/current/reactivate/hint）

Interfaces:
- Produces（A 稿 S03:204-207 逐行）：
  - 剪贴板同步组：双 Toggle（clipboardTextSync/clipboardImageSync）+目标设备行（右值=resolvedAlias/「未选择」→DevicePickerSheet single 受信任单选→settings.clipboardTarget 持久；无受信任设备引导空态——A 稿 5.5；目标语义=写回配对对端——决策 P1）
  - 截图监视组：开关+目标设备行（同上单选受信任）+「排除规则」行→push RulesPage（任务 13 已注册）
  - Web 分享组：开关（toggleWebShare→Toast 回显「监听已开启/停止」；关→ConfirmDialog 危险确认后 stop）+口令开关（开=regenerateWebShareToken 若空+Toast；关=危险确认「免口令后果明示」→token 清空——链接变裸形态）+「分享链接与二维码」行→push WebSharePage（任务 14 已注册）
  - 通用组下载目录行：右值=downloadDirState()（uri 名/沙箱 `Download/AirLane`）+点击=pickDownloadDir（授权激活成功 Toast/失败回沙箱提示——D5 甲兜底文案）+副行「目录授权已持久化 · 重启后需激活 · 点按重新授权」（A 稿 §10:642 钉文案语义）+重启失效态=refreshDownloadDirActivation 点按重激活
  - 通知三开关/门卫/安全/关于组既有不动
- Consumes: `SettingsSnapshot` 九字段（任务 1）、`dispatch.toggleWebShare/regenerateWebShareToken/pickDownloadDir/refreshDownloadDirActivation/downloadDirState`（任务 8/10）、`DevicePickerSheet`（single 模式）、`ConfirmDialog`、RulesPage/WebSharePage 路由（任务 13/14）

TDD 步骤:
1. [ ] 构建闸过+存量单测绿。
2. [ ] emulator 渲染验：三组全形态渲染（开关/行/右值）；剪贴板双开关持久回读（重进页）；目标设备行→受信任单选半模态（自检台种子信任设备注入）/无信任空态引导；截图组三行+规则行跳 S10；Web 开关开（Toast 回显——53319 明文监听 emulator 可起，状态核对经 S11）/关（危险确认链）；口令开关两向+危险确认；「分享链接与二维码」行跳 S11；下载目录行两态（沙箱/授权名）+点击走 DocumentViewPicker（emulator 可拉起——PoC 批未列缺陷）+持久回读；语言切换后三组文案即时切换（i18n 回归）。
3. [ ] i18n 键数校验过。
4. [ ] commit `feat(hmos): 设置页三组与下载目录行——剪贴板双开关与配对目标/截图开关与目标与规则入口/Web 分享与口令开关（危险确认链）/授权目录选取与沙箱兜底呈现`

### 任务 16：S07 剪贴板完成态与应用内通知卡（pages+ui 域；④ 5.7）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/DonePage.ets`
- Modify: `harmonyos/entry/src/main/ets/ui/viewmodel/NavParams.ets`（DoneNavParam 增 clipboard 字段）
- Modify: `harmonyos/entry/src/main/ets/pages/ReceiveProgressPage.ets`/`BatchPage.ets`（DoneNavParam 构造点联动——收向终态构造 clipboard 透传）
- Create: `harmonyos/entry/src/main/ets/ui/components/InAppNoticeCard.ets`
- Modify: `harmonyos/entry/src/main/ets/ui/AppModels.ets`（noticeQueue 状态面）
- Modify: `harmonyos/entry/src/main/ets/ui/AppHost.ets`（引擎事件→前台通知卡/后台系统通知路由）
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（clipboard 完成态+notify 扩展键：clipboard_badge_written/clipboard_preview_label/clipboard_image_paste_hint、notify_clipboard_title/notify_web_request_title/format）

Interfaces:
- Produces:
  - DonePage（A 稿 S07:316-320）：剪贴板蓝底对勾（70vp——区别成功绿）+落地紫徽章「已写入剪贴板」（写回发生时——DoneNavParam.clipboard 携 {kind}）+扩展块（text=文本预览截断/image=「已写入剪贴板，可在其他应用粘贴」提示）；文件态既有绿徽章不动
  - `DoneNavParam` 增 `clipboard?: { kind: 'text' | 'image'; previewText: string } | null`（Constraint 16 可选——收向终态构造：ClipboardWritebackOutcome 消费——AppHost 终态导航链透传；发向 null/缺省；消费侧 `?? null`）
  - `NoticeItem { title: Resource; body: string; route: NavIntent | null; }`+`AppViewModel` 增 `@Trace noticeQueue: NoticeItem[]`（FIFO+单卡呈现 4.6s 消隐——A 稿 5.7）；`InAppNoticeCard`（logo+标题+副题+动作钮（查看/打开）——点击 route→requestNavigation）
  - **AppHost 路由（I8 钉面——hubHandler 事件分发消费面明列）**：`AppHost.hubHandler`（既有 `reject:` 前缀同一订阅器，零第二订阅源）扩前缀分发：`clipboard:written:*`→剪贴板通知卡、`web:visitor:*:uploaded:*`→Web 请求通知卡「Web 分享请求 · 访客 <ip> 上传了 <n> 个文件（经门卫裁决）」——A 稿 5.7 文案例；前台（onForeground/onBackground 桥既有）走 noticeQueue（InAppNoticeCard 单卡 4.6s 消隐）、后台走 NotifyGateway 系统通知（publishIncomingRequest 同族通道复用——`NotifyGateway.publishTransferResult`/`publishIncomingRequest` 既有公开面，零新增通知入口）；序号消费沿 acceptsEvent 既有闸（引擎级序号单源不破）
- Consumes: `ClipboardWritebackOutcome`（任务 6）、引擎事件（TRANSFER_CHANGED payload 前缀）、`NavIntent`

TDD 步骤:
1. [ ] 构建闸过+存量单测绿（AppModels 状态面为薄壳——判定逻辑零新增纯函数）。
2. [ ] emulator 渲染验：DonePage 剪贴板完成态（紫徽章+蓝对勾+文本预览/图片提示——经预览注入 NavParam）；通知卡呈现/4.6s 消隐/动作钮跳转（S02 方向预置）——事件经自检台注入 `clipboard:written:text` 形态（开发验证面）；后台态切系统通知通道（emulator 通知发布可验）。
3. [ ] i18n 键数校验过。
4. [ ] commit `feat(hmos): 剪贴板完成态与应用内通知卡——紫徽章/文本预览/图片粘贴提示+前台通知卡（4.6s 消隐）与后台系统通知双通道`

### 任务 17：S02 历史页揭示与重试持久化消费（pages 域；⑦+D7 甲）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/HistoryPage.ets`
- Modify: `harmonyos/entry/src/main/ets/ui/viewmodel/HistoryViewModel.ets`
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（history 域扩展：history_reveal_open/locate、history_retry_unavailable_peer、history_screenshot_excluded 等）

Interfaces:
- Produces（A 稿 S02:187-190 逐行）：
  - 记录行点击（成功态）：接收方向→`dispatch.revealHistoryEntry(record)`（相册/文件定位——RevealOutcome Toast 回显）；发送方向→同 dispatch（打开源文件——`record.sourcePath ?? ''`）；失败/取消态点击无动作（既有语义）
  - **重试钮双函数消费（C1 修复钉面——使能查询与点击执行严格分面）**：使能=HistoryPage.retryEnabled 属性函数调 `dispatch.retrySessionForHistory(record)`（**只读资格判定**——渲染期高频安全，零副作用经任务 3 钉死）；**点击=HistoryViewModel.retry 改单函数调 `dispatch.retryFromHistory(record)`**（执行面：内存命中走 retryOutbound 既有语义/未命中重建 spec 入队——两路对 UI 透明，返回新 sessionId 供 BatchPage 路由；**删除既有两段式形态（retrySessionForHistory 取 id 后 retryOutbound 二跳）**——重建路径返回的会话不在 retrySpecs 投影表面，两段式第二跳会 null 失灵，单函数即唯一消费形态）；null（peer 不在表/不可重试）→禁用态+提示
  - 截图排除活动记录呈现（terminalState cancelled+reason screenshot_excluded——徽章灰+副行「截图监视 · 命中排除规则」文案；**I3 修正钉面：screenshot_excluded 的重试钮排除经既有 `terminalState!=='failed'` 门槛自然生效**（排除活动记录 terminalState=cancelled；`isRetryableFailure` 矩阵本批零改动——该函数对 screenshot_excluded 返回 true，挡钮的唯一事实门槛是终态判定，实现注释钉明防误改矩阵）
- Consumes: `dispatch.revealHistoryEntry/retrySessionForHistory/retryFromHistory`（任务 3/10——**重试三面**：使能只读/执行入队/揭示）、`HistoryEntryRecord.sourcePath?/fileType?`（任务 3，`?? ''` 兜底）、`matchesHistoryFilter`（既有——类型 chips clipboard 前缀命中已含截图排除记录）

TDD 步骤:
1. [ ] 构建闸过+存量单测绿（HistoryFilter 既有断言保锚——screenshot_excluded 记录 fileName 为截图名自然入 image/clipboard 类；HistoryViewModel 无既有 host 单测——retry 改单函数属 UI 消费面改动，行为锚在任务 3 执行面测试钉死）。
2. [ ] emulator 渲染验：成功行点击→RevealOutcome Toast 三态（经自检台注入历史记录+fake 网关结果——跳转链本身挂真机 D6）；失败行重试钮两态（registry 注入在表 peer→可点→**点击恰一次入队**+Toast+BatchPage 路由——反复渲染列表页后点击仍恰一次入队（C1 消费面回执）；不在表→禁用+提示）；重启后重试可达（模拟器杀进程重启→记录在库+registry 重新发现后钮可用——emulator 组播缺陷下 registry 空为常态，走「手动添加」注入 peer 后验）；截图排除记录灰徽章+副行+无重试钮（terminalState cancelled 门槛）。
3. [ ] i18n 键数校验过。
4. [ ] commit `feat(hmos): 历史页揭示与重试——成功行打开/定位（收向相册文件/发向源文件）+重试钮双路可达（使能只读查询零副作用+点击单函数执行恰一入队，内存规格与设备表重建）+截图排除活动记录呈现`

### 任务 18：S14 服务卡片与常驻通知完整形态（widget/form/netstack 域；⑪）

Files:
- Create: `harmonyos/entry/src/main/ets/form/FormAbility.ets`（转正 PocFormAbility）
- Create: `harmonyos/entry/src/main/ets/store/FormCardStore.ets`
- Create: `harmonyos/entry/src/main/ets/widget/pages/ServiceCard2x2.ets`
- Create: `harmonyos/entry/src/main/ets/widget/pages/ServiceCard2x4.ets`
- Modify: `harmonyos/entry/src/main/ets/netstack/NotifyGateway.ets`（publishPersistent 增最近传输摘要参——签名 `publishPersistent(onlineCount: number, recentSummary: string = ''): void`（**I2 修复钉面：默认参形态**，摘要空串=无最近传输仅在线数——既有单参调用点 PocDiscovery:721 `publishPersistent(2)` 零改动保锚；实施尾步 `grep -rn "publishPersistent(" harmonyos/entry/src` 全调用点核对——双参形态仅 AppHost 常驻通知完整形态消费面，其余调用点一律默认参兼容零改动）
- Modify: `harmonyos/entry/src/main/ets/ui/AppHost.ets`（快照→FormCardStore 写+同进程 formProvider 推送+常驻通知摘要）
- Modify: `harmonyos/entry/src/main/module.json5`（PocFormAbility→FormAbility：name/srcEntry）
- Modify: `harmonyos/entry/src/main/resources/base/profile/form_config.json`（PocCard2x2/2x4→ServiceCard2x2/2x4 转正命名——form name/src/displayName/desc 键同步）
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（widget 域键——A 稿 §8 四新域：widget_quick_send/widget_recent/widget_no_device/widget_card_display_2x2/2x4）
- Create: `harmonyos/entry/src/test/FormCardStore.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`
- Delete: `poc/form/PocFormAbility.ets`、`widget/pages/PocCard2x2.ets`、`widget/pages/PocCard2x4.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`（form 自检台节改指新件）

Interfaces:
- Produces:
  - `export interface DeviceQuick { alias: string; fingerprint: string; }`
  - `export interface FormCardData { onlineCount: number; recent1: string; recent2: string; device1: DeviceQuick; device2: DeviceQuick; device3: DeviceQuick; }`（2×2 消费 onlineCount/recent1；2×4 全量——键表经 formBindingData LocalStorageProp 同名注入）
  - `FormCardStore`（preferences `'airlane_form_card'` JSON 持久——跨进程可读面：FormAbility（卡片进程）读/AppHost（主进程）写；`load(): FormCardData`（损坏回退零值形态）/`save(data: FormCardData): Promise<void>`）
  - `FormAbility`（onAddForm/onUpdateForm→FormCardStore.load→formBindingData——30 分钟被动基频；onRemoveForm 销记；演示数据 makePocFormDemoData 删除）
  - `ServiceCard2x2`（在线设备数+最近一条传输摘要；整卡点击 postCardAction router→EntryAbility want route `'home'`——直达 S01 页签根：NavIntent route 增 `'home'`（页签切换意图，Index 消费切 tab））；`ServiceCard2x4`：速发钮→`route:'compose'`+compose={targets:[fingerprint], share:null}（参数键 `airlaneCardTarget`）；最近行→route 'history'（方向预置既有）；卡片编译域受限零 import、postCardAction 内联字面量（PoC 形态承袭）
  - AppHost：快照变化（peers_changed/history_changed/heartbeat 节流）→FormCardData 组装（在线=online 计数、速发=收藏置顶+在线前 3、recent=history 收向+发向最新两条「fileName · 别名 · 终态」摘要串）→FormCardStore.save+同进程 formProvider.updateForm 推送（FormAbility formIds 登记簿同进程面——跨进程时退化 30 分钟基频+onAddForm 读新值，如实）+NotifyGateway.publishPersistent(onlineCount, recentSummary)（常驻通知完整形态——最近传输摘要差集补齐，上位稿:867-868）
  - NavIntent route 增 `'home'`（AppModels/Index 消费面联动——通知/卡片点按回页签根）
- Consumes: formProvider/formBindingData（@kit.FormKit）、`FormCardStore`、`NavIntent`（任务 11 扩展面）、`resolvedAlias`

TDD 步骤:
1. [ ] 写失败测试 `FormCardStore.test.ets`：`formCardRoundTrip_saveLoad`（save→load 字段全等）；`formCardLoad_corruptFallsBackZero`（坏 JSON/null→零值形态：onlineCount 0/recent 空串/device 三空）；`formCardData_projection`（组装纯函数 `formCardDataOf(snapshot: AppSnapshot): FormCardData`——定义在 FormCardStore.ets 导出（store 域纯函数 host 可测，AppHost 消费）：在线计数=peers.online 数、速发=收藏置顶在线前 3 截断、recent=history 最新两条摘要——注入假快照断言）。
2. [ ] 跑验失败→实现→跑验过。
3. [ ] 构建闸+存量单测绿。
4. [ ] emulator 渲染验：卡片 UI 走 ArkUI 预览器/DevEco 卡片预览（宿主不拉起——挂真机）：2×2 三行形态（零数据空态「暂无传输」）；2×4 头部+速发三钮+最近两行（零数据省略）；常驻通知完整形态（在线数+最近传输摘要——通知发布 emulator 可验）；module/form_config 转正命名装机核对（卡片添加入口桌面侧挂真机）。
5. [ ] i18n 键数校验过。
6. [ ] commit `feat(hmos): 服务卡片与常驻通知完整形态——2×2/2×4 产品卡（速发/最近传输，数据持久面+同进程推送）与常驻通知在线+最近摘要`

### 任务 19：一多断点收口（ui 域；D4 甲）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/Index.ets`（断点布局三态+分栏联动）
- Modify: `harmonyos/entry/src/main/ets/pages/HomePage.ets`、`DeviceDetailPage.ets`（md 分栏联动消费面——详情右栏呈现参数化）
- Modify: `harmonyos/entry/src/main/ets/ui/theme/Token.ets`（断点常量与限宽数值——`BREAKPOINT_MD=600`/`BREAKPOINT_LG=840`/`FLOW_MAX_WIDTH=600`）
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（若分栏/侧边页签需辅助键——零硬编码核对）

Interfaces:
- Produces（A 稿 §9:620-632 全表逐行）：
  - 断点源：`window.getLastWindow`→`on('breakpointChange')`（官方 sm/md/lg 断点 600/840 与 A 稿表同值）+`Token` 常量单源
  - sm（<600）：现状形态零变化（回归锚）
  - md（600-840）：Navigation 分栏——S01 设备列表左主栏+S08 详情右栏联动（S01→S08 push 转分栏：详情替换右栏而非入栈——NavPathStack 双栏形态消费；分栏模式底部页签跟随一级分栏保持；S02 左列表右筛选常驻（chips 列右栏化）
  - lg（≥840）：底部页签→侧边页签（左侧竖列导航——页签语义同三值）；S04/S05/S06/S07 全屏流居中限宽（内容列 ≤600vp 居中卡片化——`FLOW_MAX_WIDTH`）；多选/批次/流页 md/lg 保持单列卡片居中（操作流不并排）
  - 断点切换态保持：Navigation 栈/页签 index/多选模式/Overlay 挂起态不丢不叠（sm↔md↔lg 往返切换走查）
- Consumes: `NavPathStack`（既有）、window breakpoint API、`Token`

TDD 步骤:
1. [ ] 构建闸过+存量单测绿（断点布局为纯 UI 面：breakpoint 枚举值直译 A 稿 §9 表内联 Index 三分支，零第二映射源、零新增纯函数）。
2. [ ] emulator 渲染验：sm 回归（现状形态零变化——全部既有走查项抽查）；断点注入预览（PocDiscovery 组件预览节注入三断点尺寸——sm/md/lg 三形态布局目验：md 分栏双栏/S02 筛选右栏/lg 侧边页签+全屏流限宽 ≤600vp 居中）；断点往返切换态保持（md 下进入 S08 右栏→切 sm→栈语义正确；多选模式切换断点不丢）；平板/2in1 模拟器若在位则装机走查三断点（DevEco Device Manager 平板档案——不可用则如实挂真机/平板）。
3. [ ] i18n 键数校验过。
4. [ ] commit `feat(hmos): 一多断点收口——md Navigation 分栏（S01/S08 联动+S02 筛选右栏）与 lg 侧边页签+全屏流居中限宽（断点切换态保持）`

### 任务 20：i18n 全量键表对账（resources 域；⑫ D5 甲）

Files:
- Modify: `resources/{base,zh_CN,en_US}/element/string.json`（全量键表对账增补——本批各任务键+对账缺口键）
- Modify: `harmonyos/entry/src/main/ets/pages/SettingsPage.ets`（语言行双语核验路径——既有，走查载体）

Interfaces:
- Produces: 三目录全量键表（键名集合一致）+A 稿 15 屏+覆盖层+系统面（S13 常驻/S14 卡片/S15 分享）逐屏文案全覆盖零硬编码；四新域（batch.*/liveview.*/widget.*/rules.*——A 稿 §8:607-615）键集就位；macOS `AirLaneLocalization.swift` 语义平移对账（~471 键字典+模式规则——**方法**：逐屏对账而非逐键平移：同概念（门卫四档/信任/PIN/历史/传输状态/剪贴板/Web 分享/通知）术语与 zh 语义对齐 macOS zh-Hans 侧（如「已写入剪贴板」「接收 PIN」等既有译文用词一致）；macOS 独有 UI（菜单栏/托盘/拖拽区）不移植（鸿蒙不承诺超集——上位稿 §8.12 不对称声明）；鸿蒙独有（实况窗/卡片/分享面板/断点）以 A 稿文字为准）；base=英文兜底（macOS en 侧为英文源串语义）
- Consumes: macOS `AirLaneLocalization.swift`（只读语义参考）、A 稿 §8 键域表、上位稿 §8.12 域前缀表（十二域+四新域）

TDD 步骤:
1. [ ] 对账执行：A 稿逐屏文案清单→逐条映射键（既有/新增）；缺口键三目录齐补；macOS 同概念术语核对（抽查清单：门卫四档名/PIN 相关/历史筛选名/剪贴板域/常驻通知文案——每屏至少 3 键抽核语义一致）。
2. [ ] 验证命令 D 双脚本全过（三目录键名集合一致+`$r` 引用零悬空）+页面源零硬编码扫描（grep 逐 pages/components 源文件中文串——PoC 自检台与注释除外；`UI 文案零硬编码`）。
3. [ ] emulator 渲染验：语言切换 zh_CN↔en_US 全屏即时生效（15 屏逐屏切换目验——覆盖 S01-S15 与覆盖层：本任务走查全屏清单）；重启保留（偏好语言持久）。
4. [ ] commit `feat(hmos): i18n 全量键表对账——15 屏+系统面全覆盖四新域（batch/liveview/widget/rules）与 macOS 主源术语语义对齐，双语零缺键零硬编码`

### 任务 21：端到端装配收口与全批验收（装配+走查收口）

Files:
- Modify: `harmonyos/entry/src/main/ets/ui/AppHost.ets`（装配终审——任务 8/9/10/11/18 各自装配面的全量核对+遗漏补齐）
- Modify: `harmonyos/entry/src/main/ets/entryability/EntryAbility.ets`（回链终审——compose/home 路由+分享回链）
- Modify: `harmonyos/entry/src/main/ets/pages/Index.ets`（宿主终审——通知卡宿主+新页路由+NavIntent compose 消费）
- Modify: `harmonyos/entry/src/main/ets/pages/ComposePage.ets`（ComposePreset 预置消费——分享回链文件/文本预置）
- Modify: 按走查发现的装配缺口（Files 明列——零计划外文件）

Interfaces:
- Produces: 全批装配闭合：分享回链 S04 预置（file 分支预选分享 URIs 文件——fs.stat 构造 FileMetadata/text 分支预填 shareText）；卡片回链 compose/home 路由；五引擎件（clipboard/screenshot/webShare/reveal/downloadDir）设备件注入核对；EngineParts 全字段非空装配（AppHost 侧）与 host fake 零漂移；PocDiscovery 自检台全功能零回退（转正 import 后）
- Consumes: 任务 1-20 全部产物

TDD 步骤:
1. [ ] 构建闸+host 单测全绿零回退（逐文件 `it(` 计数回执核对——本批新增全数+存量基线）。
2. [ ] emulator 端到端走查（收口清单）：启动→三页签+引擎容错行（组播缺陷态如实）；S01 快捷行 4 钮+下拉刷新；S01→S04 文件/文本/剪贴板三分支（剪贴板导入失败态）；S03 三组+目录行；S10 规则；S11 四卡+QR+S08 地址行；S02 揭示/重试（注入态——反复渲染后点击恰一次入队 C1 消费面）；S07 剪贴板完成态（注入态）；通知卡/常驻通知完整形态；**Web Ask 决策链（C4 消费面）**：自检台注入 web:visitor 事件+Web 决策挂起→确认卡接受→**无 S06 导航（停留当前页）、上传继续推进**（经 fake 上传流走查——模拟器无真实浏览器对端，走自检台注入态验路由行为）；分享回链（自检台模拟 want 注入→S04 预置呈现）；一多三断点（注入预览）；自检台全功能零回退。
3. [ ] grep 销项核验：全仓 `阶段 4`/`归阶段 4`/`Poc 前缀转正残注`/过程词（批次/原为/改为/曾/临时/占位待补）清零（PocDiscovery 自检台合法域除外——转正件注释全为最终形态描述）；演示常量随转正删除核对（**M3 补全清单**：`makePocFormDemoData`（任务 18）/`POC_WEB_SHARE_BODY`（任务 8）/`POC_QR_SCALE`+`POC_QR_BORDER`（任务 7 转正——PixelMap 渲染常量不随 Canvas 形态迁移）/`POC_CLIPBOARD_DEMO_IMAGE_SIDE`（任务 9 转正——writeDemoImage 演示物）——逐常量 grep 零残留销项）。
4. [ ] i18n 验证命令 D 双脚本过+全屏键覆盖走查（承任务 20）。
5. [ ] commit `feat(hmos): 阶段 4 功能补齐批端到端收口——五引擎件装配终审/分享与卡片回链/预置消费/自检台零回退与全批销项`

## 真机挂起项专节（本批运行时验收的显式边界）

**host 单测+构建闸+emulator 渲染清单为当前可验验收面；以下验收明确挂起
真机（HarmonyOS 7 设备到位后由统一验证模式回执；挂起≠完成）：**

1. **阶段 3 承袭 8 项**（阶段 3 计划真机挂起专节 639-679 全文有效）：双向互传
   硬闸/门卫四档+信任链/PIN 三档/群发 K=3+取消分档抓包/三态汇总/历史落库/
   空组播 register 手动添加；模拟器 netstack 5 缺陷承袭；真 fs 落盘与系统
   可见面；asset 持久化链路；大文件吞吐与 DATA_TRANSFER 长时任务+实况窗
   >10 分钟；NDK FFI 证书签发（真机互传验收前置）；实况窗真实运行；通知
   真实触达。
2. **剪贴板（④）**：粘贴导入读链（emulator getData 读空缺陷——授权弹窗形态
   实测+读取成功+文本/图片两态）；写回抑制门实测（写回不触发再监听）；
   与 Mac 文本+图片互发+官方手机版剪贴板文本收（A 稿 §12 硬闸行）；
   3 秒去重窗回环实测（Mac↔鸿蒙 往返）；授权弹窗频次/焦点限制记录（PoC
   ④ 验收项）。
3. **截图监视（⑬）**：媒体库根订阅三未知实测（粒度/延迟/后台到达）；
   READ_IMAGEVIDEO ACL 受限授权链（弹框/拒绝/profile 缺声明三态）；真机
   截图→自动发送至唯一可信目标最小闭环；华为侧截屏监听/剪贴板后台读条文
   核验（上位稿 §11-5——禁止则降级预案报 BOSS 重裁：通知快捷动作/分享面板
   触发发送最近截图）。
4. **Web 分享（⑤）**：同网段他机浏览器（含手机）访问
   `http://<鸿蒙 IP>:53319` 上传（进门卫链路四档逐档+Ask 决策往返）+下载
   （长连接分钟级）各一次；口令/令牌全链（开=链接携 token 免输/错 3 锁定
   60s 实测/429 到期复位/口令关危险确认后免口令）；与 Mac/Win Web 分享行为
   同口径对照；页面注入面浏览器实测（转义渲染核对）。
5. **QR（⑥）**：他端手机相机扫出正确 URL（鸿蒙 QR↔对端浏览器——A 稿 §12
   硬闸行）。
6. **揭示等价（⑦⑨）**：openFile/相册 URI 定位/文件管理器定位三跳转形态实证
   （D6——预案实现真机校准，形态不达再报 BOSS 裁）；通知点开定位文件；
   旧记录边界态目验（**M5**：阶段 4 前入库的旧历史记录 `fileType` 为空/
   `sourcePath` 为空——相册/打开通道按 fileType 分流不可判，走文件管理器
   通道与 `'unavailable'` Toast 态如实呈现，不误跳空通道）。
7. **分享集成（⑩）**：相册/文件管理器/备忘录分享文本与文件（单/多文件三形）
   →分享面板出现 AirLane→拉起发送选择流→发送成功；URI 临时权限转发链
   （授读标志跨 Ability）实测——失败降级=载荷先拷沙箱中转（PoC ⑤ 预案）
   报协调席；发起侧分享到其他应用成功；富类型差异核验（华为 Share Kit）。
8. **服务卡片（⑪）**：卡片宿主拉起（FormExtension 模拟器不拉起缺陷）——
   桌面添加 2×2/2×4 卡片、速发钮直达 S04、最近行跳 S02、数据 30 分钟基频+
   关键事件推送实测、跨进程数据面（FormCardStore 文件读一致性）。
9. **授权目录（D5）**：DocumentViewPicker 选取+persistPermission 持久+重启后
   失效→重激活链路实测（激活入口 S03 行）；授权目录系统回收态兜底；媒体库
   分流（SaveButton/photoAccessHelper）形态实证后定档（上位稿:651-668——
   本批不实施，实证后呈报形态）。
10. **一多（D4）**：平板/折叠真机 md/lg 断点实机走查（分栏联动/侧边页签/
    居中限宽）；小折叠外屏实况窗呈现位（A 稿 §9——随真机）。
11. **i18n（⑫）**：语言切换真机重启保留+双语逐屏终验（承任务 20 emulator 面
    的真机复核）。

## 验证命令（每任务通用闸——执行席 DevEco 环境跑，承袭阶段 3）

- **A host 单测**（逻辑任务当前可验验收面）：
  ```bash
  cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' test --mode module -p product=default
  ```
  （`entry/src/test/` LocalUnit 形态；DEVECO_SDK_HOME 显式注入；本批结束时
  存量用例全绿零回退+逐文件 `grep -c "it("` 计数回执核对——阶段 3 Minor6
  口径承袭+新增全数通过）
- **B 构建闸**：
  ```bash
  cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' assembleHap --mode module -p product=default
  ```
  （SignHap 无签名配置跳过属预期——模拟器装机免签名）
- **C emulator 装机+渲染验**（UI 任务验收面）：构建闸产物 HAP 经 DevEco
  Device Manager 模拟器装机→逐屏渲染清单走查（各任务「渲染验」步骤逐项
  回执：截图+文字确认）；走查结论不含协议面判断（模拟器 netstack 平台
  缺陷承袭——Constraint 14）。
- **D i18n 键名集合一致性+键引用扫描**（每 UI 任务尾步；仓库根执行；脚本
  承袭阶段 3）：
  ```bash
  node -e 'const fs=require("fs");const keys=p=>new Set(JSON.parse(fs.readFileSync(p,"utf8")).string.map(s=>s.name));const b=keys("harmonyos/entry/src/main/resources/base/element/string.json"),z=keys("harmonyos/entry/src/main/resources/zh_CN/element/string.json"),e=keys("harmonyos/entry/src/main/resources/en_US/element/string.json");const same=(x,y)=>x.size===y.size&&[...x].every(k=>y.has(k));console.log(same(b,z)&&same(b,e)?"三目录键名集合一致 "+b.size:"键名集合不一致");process.exit(same(b,z)&&same(b,e)?0:1)'
  node -e 'const fs=require("fs"),path=require("path");const keys=new Set(JSON.parse(fs.readFileSync("harmonyos/entry/src/main/resources/base/element/string.json","utf8")).string.map(s=>s.name));const bad=[];const walk=d=>{for(const f of fs.readdirSync(d)){const p=path.join(d,f);if(fs.statSync(p).isDirectory()){walk(p);}else if(p.endsWith(".ets")){const t=fs.readFileSync(p,"utf8");for(const m of t.matchAll(/\$r\((.)app\.string\.([A-Za-z0-9_]+)\1\)/g)){if(!keys.has(m[2])){bad.push(p+":"+m[2]);}}}}};walk("harmonyos/entry/src/main/ets");console.log(bad.length===0?"页面 $r 键引用全部存在":"悬空引用 "+bad.join(", "));process.exit(bad.length===0?0:1)'
  ```

## 决策点（D1-D8 均 BOSS 拍板甲；P1-P5 计划层定档呈报）

### BOSS 已裁定（本计划直接落地，不再开放）

| # | 议题 | 裁定 | 落点 |
|---|---|---|---|
| D1 | 剪贴板发向形态 | **甲：用户可见「粘贴导入」**（S04 按钮→授权→读取→发送），不做静默后台读；收向写回自动；on('update') 事件驱动+500ms 抑制窗 | 任务 2/6/9/12 |
| D2 | 截图监听形态 | **甲：媒体库根订阅+DISPLAY_NAME 模式+date_added 时间判定 PoC 形态转正**（60 秒新鲜度窗）；三未知+华为条文真机实测，禁止再降范围报 BOSS 重裁 | 任务 5/9；真机挂起 3 |
| D3 | Web 分享范围 | **甲：仅分享页形态**（HTML 上传+下载列表+口令/token 对齐 mac/win 母本），不做 LocalSend 规范 download API | 任务 4/8/14 |
| D4 | 一多范围 | **甲：本批全做** md 分栏+lg 侧边页签+全屏流居中限宽 | 任务 19 |
| D5 | 授权目录/媒体库分流 | **甲：授权目录为默认+沙箱兜底**；媒体库分流真机实证后定形态（本批不实施） | 任务 10/15；真机挂起 9 |
| D6 | 揭示等价跳转形态 | 预案实现+真机实证校准（openFile/相册 URI/文件管理器三通道），不达再报 | 任务 10/17；真机挂起 6 |
| D7 | retrySpecs 持久化 | **甲（BOSS 默认）：入史扩展字段持久化，重启后重试钮可用**——本计划明裁：sourcePath/fileType 入史+registry 现势重建 spec（C1 修复后拆双函数：使能查询只读零副作用/点击执行恰一入队） | 任务 3/17 |
| D8 | QR 扫码侧 | **甲（BOSS 默认）：scan Kit 本批不做**（B 稿首版不承诺）——QR 仅呈现侧 | 任务 7/14 |

### 计划层设计定档（P1-P5，spec 未细化处由本计划定档，回执呈报 BOSS 知悉）

| # | 议题 | 定档 | 理由 |
|---|---|---|---|
| P1 | D1 甲形态下 S03 剪贴板「目标设备」语义 | **收向写回的配对对端**：仅来自该受信任目标的剪贴板负载执行自动写回（双开关分类型）；未选择目标=写回自动化不生效（收到的剪贴板负载按普通文件落盘）；发向无自动化（S04 粘贴导入手动选目标） | D1 甲消除自动发送后，目标行余下的自动化语义唯一收向；与截图组「单设备+trusted」安全形态对称；A 稿 5.5 单选「仅受信任设备」门槛一致；门卫链路不受影响（写回是会话完成后的本机动作） |
| P2 | Web 分享页「下载列表」内容源 | stagingRoot 接收目录现有文件（mtime 降序前 20） | A 稿 S11 无 offer 文件选择 UI；硬闸需下载面；macOS 母本 send 模式需显式清单（鸿蒙无对应 UI）；取接收目录现势为最简诚实形态（口令门+门卫把关访问） |
| P3 | Web 上传交换形态 | 单文件一协商（prepare-web-upload→upload），页面 JS 逐文件循环；body 恒 Content-Length 定长（无 chunked） | Web 会话 id 恒 `web-` 前缀（`WEB_SESSION_PREFIX` 单源）——token 会话簿（逐文件令牌）自建于服务器、机器/入史/事件面经 `coordinator.beginSession` 登记（C3——与 TLS 通道共用收尾链但 id 前缀隔离互不串）；HttpServerSubset 零改动（白名单纪律）；fetch 以 ArrayBuffer 上传恒 Content-Length，差异如实 |
| P4 | 卡片数据通道 | FormAbility 读 FormCardStore（preferences 文件，跨进程）+主进程关键事件写+同进程 formProvider 推送；跨进程退化 30 分钟基频+onAddForm 读新值 | 官方约束被动基频 30 分钟；同进程推送为 PoC 实证形态；数据面单源持久化 |
| P5 | S01 快捷「系统分享」钮对象 | 分享最近接收文件=快照 history 最新收向 completed 记录的 sourcePath（无记录 Toast 引导） | A 稿 S01 未细化分享对象语义；数据源=快照 history（任务 3 sourcePath 在位）零新增查询面；空态诚实引导 |

## 全批验收（阶段 4 完成判据）

- **13 项功能全集对账（上位稿 §8 验收口径逐项，可验面）**：
  ①发现（阶段 3 在位）②接收四档（在位）③发送群发（在位）④剪贴板（判定
  集/写回/抑制/去重 host 全绿+S03/S04/S07/5.7 渲染清单——互发互通挂真机）
  ⑤Web 分享（访问控制纯函数全绿+服务器构建+四卡渲染——浏览器链挂真机）
  ⑥QR（矩阵纯函数+卡片渲染——扫码挂真机）⑦历史（源路径入史+揭示/重试
  （使能查询零副作用+点击恰一入队）host 全绿+渲染清单）⑧设置（三组+目录行渲染+持久回读）⑨揭示（网关
  dispatch 流 host+渲染——跳转挂真机）⑩分享（载荷纯函数+回链路由 host+
  落地页渲染——面板链挂真机）⑪常驻+卡片（FormCardStore host+完整形态
  通知渲染——宿主挂真机）⑫i18n（三目录一致+零硬编码+双语即时切换全屏
  走查）⑬截图（判定纯函数+发送链 host+规则屏渲染——订阅链挂真机）。
- host 单测全绿：存量（阶段 2/3 全部）零回退（逐文件计数回执核对）+本批
  新增（设置扩展/剪贴板判定与门/历史十字段（含八列旧行空回填映射）/重试
  双函数拆分（使能零副作用+执行恰一入队+重建三元组等值）/Web 访问控制
  （纯函数+webAuthorize 四档矩阵）/截图规则/写回编排/QR 矩阵/引擎件面
  联动/分享载荷/卡片持久）全数通过。
- 构建闸 0 错误；PoC 资产处置表落实（八组转正删旧+PocDiscovery import
  修正无回退；保留件零接触）。
- emulator 渲染清单全项回执（任务 12-21 各清单汇总；模拟器不可达面如实
  标注——走预览注入形态验渲染、协议结论零声明）。
- i18n 三目录键名集合一致+页面 `$r` 键引用零悬空+页面源零硬编码
  （验证命令 D+扫描走查——任务 20 收口）。
- 一多三断点形态就位（D4 甲——sm 回归零变化锚+md/lg 注入预览走查；
  真机/平板面挂起如实）。
- 白名单纪律：既有交付面改动止于 Constraint 9 清单（grep 核计划外零改
  动）；commit 逐任务白名单 add 零 `-A`；全批不碰 macos/windows；scope=hmos
  （NAMING.md 随任务 1）。
- 真机挂起项专节 11 项未执行且如实标注（挂起≠完成）；真机批回执后销项。

## 红线（实施中任何时点违反即停下上报）

- 协议 wire 形态与 protocol.md 冲突以规范为准并回写 ai-spec，不自创；零
  私有扩展（Web 分享页 AJAX 端点为分享页自身表单面，非 LocalSend 客户端
  协议端点——D3 甲口径）
- 安全面降级（E2 绕过/入站判序变动/PIN 泄露路径/Web 口令注入消毒弱化）
  显式呈报禁静默；Web 令牌日志脱敏纪律（`/t/<redacted>`）
- **重试使能查询副作用（C1）**：任何使 `retrySessionForHistory` 产生入队/
  建会话/事件/落库效果的实现即停下上报（渲染期属性函数高频消费——副作用
  化=向对端自动重发文件的安全事故）；**Web 通道绕门卫（C2）**：任何使 Web
  authorize 桥跳过 `coordinator.authorize` 四档评估直挂 UI 确认的实现即停下
  上报（OFF/TRUSTED_ONLY 档失效面）；Web 会话未经 beginSession 登记或决策
  未登记 decisionSessions 即 settle/收尾的形态同红线
- PIN 值永不入日志/事件/UI 状态/断言文本；Web 令牌断言不回显值本体
- 剪贴板静默后台读零实现（D1 甲——读取仅经「粘贴导入」用户可见交互）；
  截图监视华为条文禁止时停下报 BOSS 重裁，不静默降级
- 模拟器跑不通的 netstack 行为按「平台缺陷挂真机」处置，不为绕过模拟器
  器缺陷改协议语义或砍安全档（Web 上传进门卫/剪贴板读/截图订阅/卡片宿主
  四面照此）
- 既有交付面改动止于 Global Constraint 9 白名单（core 仅 HistoryPrune 两
  字段；HttpServerSubset/TlsOutboundClient/MulticastAnnouncer/policy 零改
  动）；改动处存量断言逐字保锚零回退；修笔 2/3 与 I3-I5 锚不弱化
- AirSend GPL 零复制；macOS 母本仅语义参考（常量对齐+语义平移，代码平行
  实现）；UI 域零演示种子零模拟计时器（卡片/自检台演示数据随转正删除/
  限定自检台域）；原型不入仓不引为实施验收依据
- 过程词零残留（代码/注释/commit/文案）；新命名先入 NAMING 宪章（任务 1）
- 需新增三方依赖即停下上报协调席（本批零新增承诺）
