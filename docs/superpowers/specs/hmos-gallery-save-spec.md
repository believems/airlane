# 图库落地批「收到图片/视频写入系统图库」设计稿（鸿蒙域）

- 委托链：BOSS → 协调席 → 设计席（只读勘察 + 稿落 draft）→ 评审闭环 → 鸿蒙域执行席实施
- 状态：v3 评审闭环通过（评审-修复闭环完成），实施完成归档
- 评审报告：draft 工作区（过程产物不入仓）；评审残留三项 Minor（硬错误清 pending/201 保留、HistoryRecorder fileId 透传＋懒清、启动序措辞＋fileId 最新 finishedAtMs＋在飞锚）随实施一并落地
- 实施落点：`bugfix/hmos-ui-immersive-glass-refresh` 分支（hmos 开发分支，承乙批 public-download 9b4dce7）；V-G1~V-G8 模拟器实证先行，端到端取证目录 `airlane-realdevice-evidence/gallery-batch/`（不入仓）
- 关联：乙批「接收文件直落公共下载目录」（hmos-public-download-spec，停机坪公共下载目录为本批下载副本落点）、S07 完成页倒计时（hmos-done-countdown-spec）、S02 历史揭示
- 本稿核心结论（先读）：收到图片/视频在接收完成后经 `photoAccessHelper.createAsset`（WRITE_IMAGEVIDEO 受限权限路径）写入系统图库，与公共下载目录副本构成「双落」默认形态；下载副本去留由设置开关 `galleryKeepDownloadCopy` 控制（关态＝图库成功后清理下载副本，gallery-only）。**WRITE_IMAGEVIDEO 为受限权限，装机须 debug Profile 携其 ACL——V-G1 实证 falsify 原「免审批/自动携权」假设，见 §2.2.5／§7.1。**

---

## 1. 目标与范围

### 1.1 目标

接收完成的图片/视频自动写入系统图库（相册可见），对齐 BOSS「收到媒体直接进图库」期望；下载副本保留与否可配置；未授权/受限态诚实回落下载副本并登记待存，授权后前台懒补存。

### 1.2 BOSS 决策（定档，不再开议）

| 决策 | 定档 |
|---|---|
| D1 | 自动为主＋SaveButton 手动兜底（手动只增不删，成功 Toast 注「下载副本仍保留」，key `gallery_manual_saved_keep_copy`） |
| D2 | 覆盖图片＋视频（`photoTypeOfMime` image/video 两档） |
| D3 | `galleryKeepDownloadCopy` 默认开＝双落；关＝图库成功后清理下载副本（`unlinkFile` 后 `sourcePath` 改写 `galleryUri`，**非前置跳过下载**） |
| D4 | 拒授回落下载副本＋DoneBadge 第四态 `gallery` |
| D5 | 默认开＋首次前台懒申请（`not_requested ∧ foreground` 触发 `requestPermissionsFromUser`） |
| D6 | 不做存量回填（pending 清单仅消费 pending 行） |

### 1.3 范围

- 图库落地网关 `GallerySaveGateway`（createAsset→URI→fileIo 拷贝，源路径直拷无沙箱约束）
- `gallerySink` 挂 `ReceiveCoordinator.onCompleted`（clipboardSink 同构 fire-and-forget）
- `beginSession` 快照两开关（在飞免疫：中途改设置不影响在飞会话）
- 后置清理双 sink 落定计数闸（域隔离，30s 超时兜底）
- 持久待存清单（`galleryPending`＋`galleryKeepCopy` 快照）
- StoreSchema 4 列×5 处（DDL/HISTORY_COLUMNS/historyColumnType/historyRecordFromRow/historyRowValues）
- 权限三态机（granted/not_requested/denied）
- DoneBadge 第四态 `gallery`、设置开关、SaveButton 手动兜底、revealHistoryEntry＋RevealGateway 媒体通道、i18n×3

### 1.4 非目标

- macOS / Windows 端任何改动
- 存量历史回填图库（D6）
- 音频入库（D2 仅图片/视频）

---

## 2. 勘察结论（设计依据）

### 2.1 仓内现状链

| 面 | 现状 | 证据 |
|---|---|---|
| 接收完成钩子 | `ReceiveCoordinator.onCompleted` 调 clipboardSink | `runtime/ReceiveCoordinator.ets` |
| 下载副本落点 | 乙批停机坪公共下载目录 `Download/<包名>/` | hmos-public-download-spec |
| 历史源路径 | `HistoryEntryRecord.sourcePath`，入史取 `file.finalPath` | `core/history/HistoryPrune.ets`、`runtime/HistoryRecorder.ets` |
| 完成页徽章 | `DonePage.savedBadge()` 公共/沙箱二态 | `pages/DonePage.ets`、`ui/viewmodel/DoneBadge.ets` |
| 揭示 | `revealHistoryEntry` 乙批三通道链 | `runtime/EngineRuntime.ets`、`netstack/RevealGateway.ets` |

### 2.2 平台媒体写入面核实（API 26 基线）

#### 2.2.1 createAsset 受限权限路径

`photoAccessHelper.createAsset(photoType, extension, PhotoCreationConfig)` 需 `ohos.permission.WRITE_IMAGEVIDEO`（user_grant 受限）。返回媒体 URI（`file://media/Photo/<id>/...`），续以 `fileIo.openSync(uri, READ_WRITE)`＋`writeSync` 拷入源文件字节。`getSupportedPhotoFormats` 返回小写无点扩展名集（格式闸）；`getAssets` 查询用 `FetchResult.getCount/getObjectByPosition`（**非 hasNext**），predicates 用 `limit(total, offset)`（**非 limitAs**）。

#### 2.2.2 权限申请面

`abilityAccessCtrl.requestPermissionsFromUser`（懒申请弹窗）／`checkAccessToken`（授态判定）／`requestPermissionOnSetting`（拒授后跳系统设置）。`PermissionRequestResult`／`Permissions` 自 `@kit.AbilityKit` 导入（**非 abilityAccessCtrl 命名空间**）。SaveButton 安全组件为全局 ambient（**非 kit export**），`SaveButtonCallback=(event:ClickEvent,result:SaveButtonOnClickResult,error?)=>void`，`userCancelEvent(true)`，`CANCELED_BY_USER=2`（since 21）；**uitest 注入不触发安全组件授权，真实手势归手工/真机**。

#### 2.2.3 ACL 装机闸

受限权限装机时 bm 校验 profile `allowed-acls` 须覆盖声明的受限权限；`provisionBypassForSideload:true` 仅编译期生效，**不绕过 hdc install**。DevEco 自动签名按**现势 module.json5 声明**派生 ACL。

#### 2.2.4 媒体 URI 揭示约束

media URI（`file://media/` 前缀）仅相册通道可解析，文件管理器/三通道链不可解析；揭示失败回落 sourcePath。

#### 2.2.5 V-G1 签名假设 falsify 回写（实证纠正）

> **原假设**：WRITE_IMAGEVIDEO 或可免审批/自动携权装机。
> **实证 falsify（V-G1）**：装机报 9568289（WRITE grant failed）——debug Profile 缺 WRITE_IMAGEVIDEO ACL。**须 DevEco 自动签名重建 debug Profile 携 WRITE_IMAGEVIDEO ACL，且重签前 module.json5 须含 WRITE 声明，否则按现势派生丢权。**
> **清理时序教训（执行席自记）**：阻断停报后的脚手架清理曾把 module.json5 的 WRITE_IMAGEVIDEO 声明还原（删除），致 BOSS 随后在 DevEco 重签时按现势声明派生 ACL 丢掉 WRITE（FILE_ACCESS_PERSIST 同被丢佐证）。**教训：签名相关声明的清理必须晚于 Profile 重签——重签前 module.json5 须保留全部受限权限声明，清理还原须候签名落定后进行。** BOSS 二次重签（module.json5 WRITE 声明在位）后 p7b allowed-acls=[READ_IMAGEVIDEO, WRITE_IMAGEVIDEO]，装机过。

---

## 3. 权限面

`ohos.permission.WRITE_IMAGEVIDEO`（受限 user_grant）：module.json5 requestPermissions 增声明（reason `$string:gallery_permission_reason`，usedScene EntryAbility when inuse）。debug Profile allowed-acls 须含 READ_IMAGEVIDEO＋WRITE_IMAGEVIDEO（§2.2.5）。READ_IMAGEVIDEO 沿用（截图监视既有）。

---

## 4. 机制选项（定档 D1）

- 主选：自动入库（接收完成 gallerySink）＋SaveButton 手动兜底（只增不删）。
- 备选（弃）：仅手动／仅自动无兜底——D1 定档自动为主＋手动兜底。

---

## 5. 落地设计

### 5.1 分层

- runtime 纯函数（host 可验，零设备 API）：`GallerySavePlan.ets`（photoTypeOfMime/extensionOf/sanitizeGalleryTitle/planGallerySaves/galleryPermissionState/galleryPendingRetained）、`GalleryCleanupGate.ets`（initialCleanupState/withSinkSettled/withCleanupIntent/cleanupReady，GALLERY_CLEANUP_TIMEOUT_MS=30000）。
- netstack 设备壳（host 不测）：`GallerySaveGateway.ets`（implements GallerySaveFace；ensurePermission 在飞 Promise 闸/isGranted/saveToGallery createAsset→拷贝，permissionDenied=code 201/supportedFormats 缓存）。
- 编排：`EngineRuntime`（handleGallerySink/applyGallerySaved/applyGalleryPending/reportSinkSettled/registerCleanupIntent/executeCleanupIntents/consumeGalleryPending/saveHistoryEntryToGallery/revealHistoryEntry galleryUri 优先）。

### 5.2 关键不变量

- title 净化：剔扩展名（`dot>=0` 含纯扩展名 dotfile 回落 'AirLane'）＋非法字符 `\ / : * ? " ' ` < > | { } [ ]` 剔除＋钳 200。
- 三分档计划：eligible＝快照图库开关开 ∧ MIME image/video ∧ 扩展名支持 ∧ finalPath 非空；saveAllowed→save／¬saveAllowed→pending／¬eligible→skip；supportedExts 空不作格式闸。
- 硬失败不入 pending（下载副本即终态，手动兜底）；权限类失败（201/permissionDenied）保留 pending 下一前台再试。
- 双 sink 落定计数闸域隔离（clipboard/gallery 各自报告），intents>0 ∧ 双落定→执行清理；30s 超时兜底。
- 在飞快照：beginSession 摄 galleryAutoSave/galleryKeepDownloadCopy，中途改设置不影响在飞会话。
- 手动只增不删：saveHistoryEntryToGallery 回补 galleryUri 不清副本（即便 keepCopy 关）。

### 5.3 StoreSchema 4 列×5 处

`gallery_uri TEXT, gallery_pending INTEGER, gallery_keep_copy INTEGER, file_id TEXT`；DDL＋HISTORY_COLUMNS＋`historyColumnType`（gallery_pending/gallery_keep_copy/size/finished_at_ms→INTEGER 余 TEXT）＋historyRecordFromRow（NULL→''/false）＋historyRowValues。HistoryStore.updateGalleryStates/queryGalleryPending/clearGalleryPending；migrateColumns ALTER 用 historyColumnType。

### 5.4 徽章与揭示

DoneBadge 第四态 `gallery`（MEDIA_URI_PREFIX='file://media/' 优先于 public 判定）；galleryBadge(galleryUri,eligible)→saved/manual/none。双落＝public 徽章＋gallery chip；关态清理后 sourcePath=galleryUri→gallery-only 徽章。RevealGateway media URI 仅相册通道，失败回落 sourcePath。

### 5.5 改动文件清单

新增：`runtime/GallerySavePlan.ets`、`runtime/GalleryCleanupGate.ets`、`netstack/GallerySaveGateway.ets`、`test/GallerySave.test.ets`。
改动：StoreSchema/HistoryPrune/HistoryRecorder/HistoryStore/ReceiveCoordinator/EngineRuntime/Snapshot/SettingsStore/SettingsViewModel/DoneBadge/RevealGateway/AppHost/SettingsPage/DonePage/HistoryPage/module.json5/i18n×3/NAMING.md；测试 EngineRuntime/HistoryRecorder/ReceiveCoordinator/StoreMapping/List。

---

## 6. 实施清单（§6 全清单落地）

GallerySaveGateway／gallerySink 挂 onCompleted／beginSession 两开关快照／后置清理双 sink 计数闸／持久 pending（galleryPending＋galleryKeepCopy）／StoreSchema 4 列×5 处／权限三态机／DoneBadge 第四态 gallery／设置开关 galleryKeepDownloadCopy 后置清理／SaveButton 手动只增不删／revealHistoryEntry＋RevealGateway／i18n×3（11 gallery 键）＋3 Minor。

---

## 7. 验证门禁（V-G1~V-G8 模拟器实证先行，全过落码）

### 7.1 V-G1 装机闸（falsify 回写，见 §2.2.5）

WRITE_IMAGEVIDEO 受限权限装机须 debug Profile 携 ACL；重签前 module.json5 须含 WRITE 声明否则按现势派生丢权。实证：缺 ACL 报 9568289；BOSS DevEco 重建 Profile（WRITE 声明在位）后 allowed-acls=[READ,WRITE]，装机过。

### 7.2 V-G2~V-G8 机制闸

- V-G2 createAsset→getAssets 可见（红 120x120 PNG 实证，1x1 透明 PNG 不可见＋索引延迟教训）；FetchResult getCount/getObjectByPosition、predicates.limit。
- V-G3 授态即存（saveAllowed=granted）。
- V-G4 权限三态／拒授不重弹。
- V-G6 SaveButton 真实手势授权——uitest 注入不触发，归手工/真机。
- V-G7 media URI 揭示相册通道（hipreview 打开）。

### 7.3 门禁结果（实施后）

- host 单测 583 通过 0 败 0 错（548 基线＋35 新增）；`test --mode module -p module=entry@default --no-daemon`（hvigor 守护进程复用前次失败残留态会致执行期挂起，--no-daemon 消解）。
- i18n parity base/zh_CN/en_US 各 388 键，gallery 族 11 键三语齐备。
- assembleHap BUILD SUCCESSFUL 0 错。
- 模拟器端到端：图入库（Photo/13 IMG）／视频入库（Photo/14 VID）／双落徽章（public＋gallery chip）／关态清理徽章（gallery-only）／拒授回落→pending→复授前台补存（Photo/17）／系统图库独立佐证（4 图＋1 视频 00:01 可见）。
- 传输注记：app 单端口 53317（prepare＋upload 同口）；hdc fport 单连接退化——upload 须独立 host 口转发至 dev 53317，每发送前重建 fport＋prepare 关闭后延时再连 upload，否则大数据停滞。

### 7.4 遗留（归手工/真机或 host 已钉）

- V-G6 SaveButton 真实手势：归手工/真机（host saveHistoryEntryToGallery_manualOnlyAddsNoCleanup 钉逻辑）。
- 在飞快照免疫：host ReceiveCoordinator/EngineRuntime gallery 快照测试钉死。
- badge sandbox/none 域：host DoneBadge.test 钉死。

---

## 8. 铁律遵守

真机零触碰零配置改动（仅模拟器验证）；PIN 零日志；主仓工作树未切分支；阻断停报（V-G1 签名阻断曾停报候 BOSS 重签，未硬闯）。