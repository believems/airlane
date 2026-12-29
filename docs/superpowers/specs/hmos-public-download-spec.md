# 乙批「接收文件直落公共下载目录」设计稿（鸿蒙域）

- 委托链：BOSS → 协调席 → 设计席（只读勘察 + 稿落 draft 工作区；仓内零改动、零构建）
- 状态：v2 已过两轮评审闭环（复审通过，残留 R-Minor-1 随归档同步），实施完成归档
- 评审报告：draft 工作区 `hmos-public-download-review.md`（过程产物不入仓，27 项「已核实为准确」清单结论随稿保留）
- 实施落点：`bugfix/hmos-ui-immersive-glass-refresh` 分支（基于 6300aae）；V1-V7 模拟器实证先行（V1/V2/V3/V5/V7 过，V6 按 §7.3-③ 预案降级上报），端到端取证目录 `airlane-realdevice-evidence/legacy-batch/yi-verify/`（不入仓）
- 关联：D5 甲（授权目录为默认+沙箱兜底，phase4 计划任务 10/15）、ef99cb3（公共 Download 拒写根因修+诚实徽章）、S07 先例（hmos-done-countdown-spec，draft 归档先例）
- 本稿核心变更结论（先读）：**「接收文件直落公共下载目录」在手机上存在免审批实现路径**——`DocumentViewPicker.save()` 的 **DOWNLOAD 模式**（API 12 起）：无弹窗静默保存、系统自动创建 `Download/<包名>/` 目录、返回目录 URI 自带持久化权限、文件名由应用自控、**对音频/图片/视频/文档类文件的保存操作无需申请任何权限**（官方指南原文，出处见 §2.2.5）。媒体文件与非媒体文件（PDF/文本/压缩包）全类型覆盖，**不依赖 WRITE_IMAGEVIDEO、不需要新发 AGC 受限权限审批**。原设想的「WRITE_IMAGEVIDEO 受限审批」路线降级为可选支线（图库可见性增强，决策点 D2）。且 C1 勘察证据（本机 release Profile 已携 READ_IMAGEVIDEO＋FILE_ACCESS_PERSIST ACL）表明原设想的 READ_IMAGEVIDEO 申请面大概率已发生——AGC 面按 §6 门控第 0 步实见分流双分支。

---

## 1. 目标与范围

### 1.1 目标

接收文件直落系统「下载」目录下本应用子目录，对齐 BOSS 观察的其他应用形态（下载目录下各自子目录），替代现状沙箱 `filesDir/Download/AirLane` 落盘。

### 1.2 范围

- 接收落盘根从沙箱切换到公共下载目录（媒体与非媒体文件一体覆盖：图片/视频/音频/PDF/文本/压缩包等全类型——机制见 §2.2.5，`DOWNLOAD` 模式按「文档类文件」统一承载，无类型分叉）
- 后台接收时序（应用退后台/未在前台时的落盘与迁移）
- 沙箱存量文件迁移与历史记录源路径改写
- 落盘呈现诚实徽章、i18n 三语、设置页落地目录行改造
- AGC 受限权限申请面按「已批/未批」双分支组织（§6 门控第 0 步裁决；本稿只做申请面与材料，不实施权限相关功能变更）

### 1.3 非目标

- 媒体文件入图库（相册可见性）——独立支线，决策点 D2，本批不实施
- 2in1/平板设备形态（`READ_WRITE_DOWNLOAD_DIRECTORY` 等大屏目录权限路线）——验收基线为手机（HarmonyOS 7 / API 26，AGENTS.md 基线表）；`module.json5:7-11` deviceTypes 虽声明 phone/tablet/2in1 三形态，tablet/2in1 非验收面（M1 修正：原「唯一基线为手机」引证错位），本稿结论（含权限设备面）均按手机验收面成立
- macOS / Windows 端任何改动

---

## 2. 勘察结论（设计依据，全部实核）

### 2.1 仓内现状链（只读勘察）

| 面 | 现状 | 证据（file:line） |
|---|---|---|
| 权限声明 | `requestPermissions` = INTERNET / GET_NETWORK_INFO / KEEP_BACKGROUND_RUNNING / FILE_ACCESS_PERSIST（user_grant 形态声明）/ READ_IMAGEVIDEO（user_grant）；**无 WRITE_IMAGEVIDEO** | `harmonyos/entry/src/main/module.json5:15-45` |
| 签名 Profile | debug Profile（`default_harmonyos_*.p7b`，DevEco 自动签名产物）ACL=[READ_IMAGEVIDEO, FILE_ACCESS_PERSIST]；**release Profile（`airlane-release.p7b`，AGC 手工发布产物：type=release＋app_gallery 分发＋developer-id＋华为 CBG Release 证书链）ACL 同=[READ_IMAGEVIDEO, FILE_ACCESS_PERSIST]**——发布 Profile 携 ACL＝申请动作已发生（有效期起 2026-12-23，绑定 app-identifier 6917624980057098645、version-code:2）（C1：原「均＝自动签名产物」归因错误，评审逐字节实证纠正） | `~/.ohos/config/airlane-release.p7b` 内嵌 Profile JSON 逐字节解析（allowed-acls 逐字）＋`~/.ohos/config/default_harmonyos_*.p7b`＋`harmonyos/.sign/sign-config.json5` |
| 落盘根决策 | `stagingRootValue` / `sandboxRootValue`（`Download/AirLane`）/ `downloadDirActiveValue` 三态；激活编排单源在 `activateDownloadDir`：activate→probeWritable→可写则 stagingRoot=URI，否则回退沙箱+`downloaddir:fallback` 一次性知会 | `harmonyos/entry/src/main/ets/runtime/EngineRuntime.ets:149-152,176-177,457-490` |
| 授权目录网关 | `DownloadDirGateway`：DocumentViewPicker select(FOLDER)→URI→`fileShare.persistPermission`（READ|WRITE）；重启后 `activatePermission` 重激活；`probeWritable` 以 openSync(CREATE)→write→close→unlink 实证 | `harmonyos/entry/src/main/ets/netstack/DownloadDirGateway.ets:38-110` |
| staging 编排 | `Staging`（core/transfer）：.part 流式写→fsync→sha256 比对→「stem (N).ext」冲突重命名→原子改名；零设备 API 直依（StagingEnv 注入） | `harmonyos/entry/src/main/ets/core/transfer/Staging.ets:91-224` |
| 设备侧环境 | `DeviceStagingEnv`：fileIo 实现StagingFs（路径式，非 URI 式） | `harmonyos/entry/src/main/ets/netstack/DeviceStagingEnv.ets:10-48` |
| 接收面 | `ReceiveCoordinator.stagingPath` 返回 `stagingRoot()` 目录（不拼文件名）；落盘契约=目录消费 | `harmonyos/entry/src/main/ets/runtime/ReceiveCoordinator.ets:129-136` |
| 诚实徽章 | `DonePage.savedBadge()`：`finalPath.startsWith('file://')` 判公共域显「已保存到 Download/AirLane」，否则「已保存到应用目录」 | `harmonyos/entry/src/main/ets/pages/DonePage.ets:200-211` |
| 设置行 | S03 下载目录行：右值=downloadDirState()，点击 pickDownloadDir，副行「重启后需激活 · 点按重新授权」 | phase4 计划任务 15（`docs/superpowers/plans/2026-12-22-hmos-phase4-feature-completion.md:716-728`） |
| 设置持久 | `downloadDirUri` 键（''=沙箱兜底） | `harmonyos/entry/src/main/ets/store/SettingsStore.ets:40,132` |
| persistPermission 调用点 | **全仓唯一**=DownloadDirGateway.pick()；share/reveal 链零使用（grep 实证） | `grep -rn persistPermission harmonyos/entry/src/main/ets`（仅 DownloadDirGateway.ets + EngineRuntime 注释） |
| 历史源路径 | `HistoryEntryRecord.sourcePath?: string`；入史 `sourcePath: file.finalPath` | `harmonyos/entry/src/main/ets/core/history/HistoryPrune.ets:21`、`runtime/HistoryRecorder.ets:33` |
| Web 分享扫描 | `recentFiles=stagingRoot 扫描 mtime 降序前 20`——stagingRoot 换公共目录后自动跟随 | `harmonyos/entry/src/main/ets/netstack/WebShareServer.ets:79` |
| 截图监视 | READ_IMAGEVIDEO 唯一消费点：`ScreenshotWatcher`（requestPermissionsFromUser 主动申请→photoAccessHelper registerChange→NOTIFY_ADD 查 DISPLAY_NAME/SIZE 入史；未授权不启动如实打点） | `harmonyos/entry/src/main/ets/netstack/ScreenshotWatcher.ets:10-13,67-129` |

### 2.2 平台文件面逐 API 核实（API 26 基线）

> 出处标注：〔OH〕=OpenHarmony 官方文档仓 master 分支（gitee.com/openharmony/docs，其权限/版本表已含 API 26 条目，本稿引用为 raw markdown 直读）；〔HW〕=华为开发者官方文档（developer.huawei.com/consumer/cn/doc/，本稿取官方 `.md` 纯文本通道直读）。华为 SPA 页无法程序化直读的结论处均已换用 .md 通道，无一处臆测。

#### 2.2.1 公共 Download 根直写：三路全断（复核甲鉴别，坐实平台限制）

| 路 | 结论 | 出处 |
|---|---|---|
| fileShare 授权写 | 甲实证：`activatePermission/persistPermission` WRITE_MODE 对公共 Download 根 URI 授读不授写——mkdir 13900012 EACCES / openSync 子文件 13900002 ENOENT / 新鲜 picker 授权亦拒 | ef99cb3（commit message 验证段）+ `DownloadDirGateway.ets:11-23` 注释 |
| 目录权限 | `ohos.permission.READ_WRITE_DOWNLOAD_DIRECTORY`（"允许应用访问公共目录下Download目录及子目录"）user_grant、normal（API 12 起）、起始 API 11——**支持设备「PC/2in1 | Tablet」，不含 Phone** | 〔HW〕doccenter-capabilities/permissions-for-all-user.md；〔OH〕permissions-for-all-user.md 双源一致 |
| 目录路径获取 | `Environment.getUserDownloadDir()`（ohos.file.environment）仅 2in1 设备（SystemCapability.FileManagement.File.Environment.FolderObtain） | 〔OH〕request-dir-permission.md（该页实为「获取并使用公共目录」Environment 文档） |
| 文档类权限 | `READ_DOCUMENT/WRITE_DOCUMENT`：system_basic user_grant，起始 API 9，**API 12 废弃**——「WRITE_DOCUMENT 类权限」路线不存在活权限 | 〔OH〕restricted-permissions.md 受限权限清单表 |

**结论**：手机上不存在「声明某权限→直写 Download 根」的路径；甲的拒写鉴别为平台设计而非接线缺陷。非媒体文件入公共目录的活机制见 §2.2.5。

#### 2.2.2 受限开放权限目录全景（补令①盘点底表）

〔HW〕doccenter-capabilities/restricted-permissions.md（华为受限开放权限清单，含审核时长）与〔OH〕restricted-permissions.md（含 API 26 新增条目）双源核对（SHORT_TERM_WRITE_IMAGEVIDEO 授权方式两源分歧：〔OH〕载 user_grant、〔HW〕载 system_grant——取华为页值；本稿不申请该权限，分歧影响零，M2 如实注记）：

| 权限 | 授权方式 | 级别 | ACL | 起始 | 支持设备 | AGC 审核时长〔HW〕 |
|---|---|---|---|---|---|---|
| READ_IMAGEVIDEO | user_grant | system_basic | 是 | 9 | 全设备 | 预计 3 个工作日 |
| WRITE_IMAGEVIDEO | user_grant | system_basic | 是 | 9 | 全设备 | **申请后立即通过** |
| READ_AUDIO | user_grant | system_basic | 是 | 9 | 全设备 | 预计 3 个工作日 |
| WRITE_AUDIO | user_grant | system_basic | 是 | 9 | 全设备 | 预计 3 个工作日 |
| SHORT_TERM_WRITE_IMAGEVIDEO | system_grant | system_basic | 是 | 12 | 全设备 | 预计 3 个工作日（30 分钟短时授权） |
| FILE_ACCESS_PERSIST | system_grant | normal（API 12 起） | 是 | 11 | 全设备 | **申请后立即通过** |
| READ_WRITE_DOWNLOAD_DIRECTORY | user_grant | normal（API 12 起） | 是 | 11 | **PC/2in1、Tablet（无手机）** | （开放权限清单页提示：当前版本仍需按受限权限方式申请） |
| MEDIA_LOCATION | user_grant | normal | — | 12 | 全设备 | （媒体位置信息；本应用无场景，不申请） |

无关项排除：受限清单中的 CUSTOM_SCREEN_RECORDING（录屏，manual_settings，企业向）、INTERCEPT_INPUT_EVENT 等与本应用零交集（盘点见 §3）。

一次性授权（`requestPermissionsFromUser` 的「每次询问」）适用面=READ_PASTEBOARD/位置类，**不含媒体权限**（〔OH〕one-time-authorization.md）——媒体权限只有「弹窗授权」与「AGC 受限申请 ACL」两条路。

#### 2.2.3 媒体库写入面（photoAccessHelper / MediaLibraryKit）

- 写入 API `createAsset`（PhotoType.IMAGE/VIDEO）落**图库**（相册体系），物理位于 Pictures 体系——**不落 Download**；需要 WRITE_IMAGEVIDEO（AGC 受限）或临时授权通道。
- SaveButton 安全控件（〔OH〕savebutton.md）：点击免权限弹框获得临时保存授权——API 19 及之前持续 10 秒、API 20 起 1 分钟；"onClick 触发后一分钟内通过 createAsset 接口创建图片文件，一分钟后 createAsset 权限收回""使用 uri 打开文件，可以持续写入内容"；仅图片/视频媒体，**非媒体不在范围**；"用户点击一次控件，仅获取一次授权调用"（批量保存=多次点击，体验差）。
- SHORT_TERM_WRITE_IMAGEVIDEO（30 分钟短时授权）：场景为"应用无法使用安全保存控件（例如 H5 网页应用等）""连续多次保存图片/视频的场景，无法使用保存确认弹框"〔HW〕受限清单——本应用是原生 ArkUI 应用，SaveButton 可用，不构成申请场景。
- 音频：媒体库 photoAccessHelper 管图片/视频，**音频不入 mediaLibrary 管理**；音频发送走 AudioViewPicker（免权限）、音频接收=普通文件（走 §2.2.5）。READ_AUDIO/WRITE_AUDIO 无使用场景。

#### 2.2.4 发送侧可预见扩展（补令①逐项映射）

- 从图库/文件管理选文件发送：PhotoViewPicker / AudioViewPicker / DocumentViewPicker select——picker 返回 URI 带临时读授权，**零权限申请**。
- 剪贴板收向写回：现有实现已闭环，无新权限。
- 后台保活：KEEP_BACKGROUND_RUNNING（system_grant normal，长时任务）——非受限，不涉审批。
- 通知：notificationManager.requestEnableNotification，非权限面。
- **结论：可预见功能矩阵中，除 ScreenshotWatcher 的 READ_IMAGEVIDEO 外，无任何功能需要新增受限权限。**

#### 2.2.5 核心发现：`DocumentViewPicker.save()` DOWNLOAD 模式（乙批主选机制）

〔OH〕save-user-file.md（指南）+ js-apis-file-picker.md（reference，API 26 主干）双出处：

- 枚举：`picker.DocumentPickerMode`：`DEFAULT = 0`、`DOWNLOAD = 1`，**since API 12**（≤26 基线，可用）。
- 指南原文（关键句照录）：
  - 「使用Picker对音频、图片、视频、文档类文件的保存操作**无需申请权限**。」
  - DOWNLOAD 模式：「**跳过文件选择界面直接保存**」「**自动创建在`Download/包名/`目录**」「**返回的URI已具备持久化权限， 用户可在该URI下创建文件**」
  - 注意事项：「DOWNLOAD模式创建的目录仅用于保存文件，目录之间无访问隔离，不建议保存应用敏感数据。」
- reference 原文：pickerMode 设为 DOWNLOAD 时「用户配置的参数 newFileNames、defaultFilePathUri 和 fileSuffixChoices 将不会生效」（文件名不走 newFileNames——见下，文件名由应用在目录内自建时完全自控）。
- 官方示例代码形态（save-user-file.md 原样）：`save()` 返回**目录 URI**；应用以 `new fileUri.FileUri(uri + '/test.txt').path` 转真实路径后 `fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE)` 自建文件并写入——**文件名应用全权自控**。
- DEFAULT 模式对照：返回文件 URI 仅临时读写权限（应用退出后台即失效）——DOWNLOAD 模式返回目录 URI 具持久化权限，是唯一免弹窗免权限的持久公共目录面。
- 调用约束（reference）：picker 接口「需要应用在界面UIAbility中调用，否则无法拉起FilePicker应用」——**前台 UIAbility 约束成立**：save() 须前台调用；持久化目录 URI 可存档复用，取到一次后 fileIo 直操作不再依赖前台（§5.2 时序设计）。
- 设备面：指南与 reference 均无设备限制条款（手机适用）；API 26 模拟器/真机实证列 §12。
- `autoCreateEmptyFile`：since API 23（≤26 可用），默认 true（pre-creates empty files and returns an array of the file URIs）——**DOWNLOAD 模式下该参数行为未文档化**（本稿此前「仅 DEFAULT 相关、不涉及」系推断，评审 M4 纠正为实证项：V1 断言首次 `save(DOWNLOAD)` 是否留意外空文件）。
- 引证精度（M6）：「返回目录 URI／已具备持久化权限」为指南（save-user-file.md）**单源**——本机 d.ts 与 reference 的 save() 返回值说明仅「URIs of the documents saved」，未载目录形态（与指南无矛盾）；该主张最终确认并入 V1 实证。

#### 2.2.6 沙箱与公共域操作等价性（Staging 复用依据）

fileIo 对 file://docs URI 与其 FileUri 转换出的真实路径等价可用（官方示例即 URI→path→openSync）；甲的探针证明 Download 根 URI 读面可用（openSync folder OK 读可写不可）。本应用子目录拥有持久化读写授权后，`DeviceStagingEnv` 的路径式 StagingFs（exists/mkdir/listNames/openWrite/write/sync/close/rename/unlink）在「公共目录真实路径」上语义不变——**Staging 编排零改动**，仅换 root 供给（§5.1）。冲突重命名、sha256 摘要、.part 残件清理全链保留。

### 2.3 AGC 受限权限申请流程核实（〔HW〕官方原文）

| 项 | 结论 | 出处 |
|---|---|---|
| 入口（主） | HarmonyOS 开发者中心 →「开发者管理」→ 左侧导航「ID、证书和Profile > APP ID」→「ACL权限」页签 → 选择应用 → 申请开通/批量申请 | 〔HW〕doccenter-getting-started/agc-help-apply-acl-0000002394212138 |
| 入口（旧形态） | AGC「开发与服务」→ 项目 →「项目设置」→「ACL权限」页签（界面演进并存，以实际界面为准） | 〔HW〕doccenter-capabilities/screentimeguard-permission-application |
| **打包申请** | **一次申请多权限成立**：UI「批量申请」**一次最多可申请 30 条权限**；REST API `aclPermissionList` 为数组（官方建议单次 ≤20 条防超时）——「单条权限的审批结果会通过互动中心和邮件通知您，**无需等待所有权限审核完毕，通过后即可使用**」 | 〔HW〕agc-help-apply-acl；〔HW〕doccenter-connect-api/agc-help-provision-api-applyacl |
| 表单与材料 | 「根据实际业务需求填写使用场景并提交」；申请阶段「**如实填写业务使用场景并按要求提交相关举证材料**」；不同权限申请界面有差异「请以实际界面展示为准」 | 〔HW〕agc-help-apply-acl；〔HW〕doccenter-capabilities/declare-permissions-in-acl；〔HW〕restricted-permissions.md |
| REST API 面 | 申请接口 body 仅两字段：`aclPermissionList`（数组：name+reason）+ `attachment`（可选，附件 objectId——先调「获取上传文件地址」「上传文件」接口获得）；**无独立演示视频字段**（视频如要求，走 attachment 通用上传）；「建议开发者单次提交的受限ACL权限申请列表中，权限数量不超过20条，否则调用该接口可能超时」一句——**设计席通道复核可复现（逐字，2026-12-27 二次直取）**，评审席一次访问返回壳未复现（I7：引用保留逐字＋出处，分支乙提审前 BOSS 窗口兜底复核 §6.3） | 〔HW〕doccenter-connect-api/agc-help-provision-api-applyacl |
| 演示视频规格 | **官方公开文档无硬性规格**（时长/分辨率/格式/是否真机实录均无公开条款）；要求以申请页实时展示为准（BOSS 亲办时核对，§6.3） | 全文检索结论（agc-help-apply-acl / declare-permissions-in-acl / restricted-permissions / ability-kit-faq-0019 / applyacl API 五页均无视频规格条款） |
| 审核周期 | 各权限审核时长在受限开放权限列表公开（READ_IMAGEVIDEO 3 工作日 / WRITE_IMAGEVIDEO 立即 / FILE_ACCESS_PERSIST 立即）；结果=互动中心消息+邮件 | 〔HW〕restricted-permissions.md；〔HW〕declare-permissions-in-acl |
| Profile 关联 | 发布 Profile 申请页勾选「受限ACL权限（HarmonyOS API9及以上）」→ 已获批 ACL 权限全部进 Profile；「申请发布 Profile 在添加 Profile 页面时必须同时申请对应权限，否则应用将在审核时被驳回」 | 〔HW〕declare-permissions-in-acl；〔HW〕agc-help-release-profile |
| 调试阶段 | 「在自动签名的过程中，将由DevEco Studio完成向HarmonyOS开发者中心申请受限权限的步骤，开发者可直接使用」——现 debug Profile ACL=[READ_IMAGEVIDEO, FILE_ACCESS_PERSIST] 即此产物 | 〔HW〕declare-permissions-in-acl；仓内 `.sign/sign-config.json5` |
| 违规后果 | 「若存在违规使用，将驳回应用上架申请；情节严重者，将撤销该受限权限的使用授权」；上架时华为校验「应用是否严格按照申请场景合规使用该权限」 | 〔HW〕declare-permissions-in-acl；〔HW〕restricted-permissions.md |
| 账号类型 | screentimeguard 权限入口「目前仅对企业开发者开放，个人开发者不可见」；**媒体权限（IMAGEVIDEO/AUDIO 族）的账号类型限制官方公开文档未载**——BOSS 亲办时在 ACL 权限页签实见为准（§6.3 核对项） | 〔HW〕screentimeguard-permission-application |
| 申请原因写法 | 华为官方参考原文（媒体库 FAQ）：READ_IMAGEVIDEO＝「应用存在克隆备份场景，需要在不同设备之间同步媒体文件，无法通过PhotoPicker访问媒体文件。」WRITE_IMAGEVIDEO＝「应用存在克隆备份场景，需要将其他设备/云端的媒体文件数据同步到本地」等三条 | 〔HW〕doccenter-dev-faq/ability-kit-faq-0019 |

**本机已批证据（C1 裁决输入，2026-12-27 勘察）**：`~/.ohos/config/airlane-release.p7b` 内嵌 Profile 逐字节解析——`type:release`、`app-distribution-type:app_gallery`、`app-identifier:6917624980057098645`、`acls.allowed-acls=[ohos.permission.READ_IMAGEVIDEO, ohos.permission.FILE_ACCESS_PERSIST]`、`version-code:2`、有效期起 2026-12-23、华为 CBG Developer Relations CA G2 签发 Release 证书链。发布 Profile 携 ACL＝申请动作已发生；ACL 批准挂 APP ID（app-identifier）名下持久有效，已批权限无须重新申请（华为条款「添加 Profile 页面时申请使用相应权限」的反面即已批随 Profile 生效）。**最终裁决以 §6.1 门控第 0 步 AGC 页签实见为准**（Profile 携 ACL 与 ACL 页签「已通过」现势理论一致，但被撤/被吊销状态只能实见排除）。

---

## 3. 权限全景盘点（逐权限一节，材料素材随节）

> 补令②落点：每节含【用途场景（审批文稿素材）/受限原因/属性/是否须 AGC/退路】。总原则：**声明与使用严格一致**（上架合规审查红线，§2.3 违规后果）。

### 3.1 `ohos.permission.INTERNET` / `GET_NETWORK_INFO` / `KEEP_BACKGROUND_RUNNING`

- 属性：均 system_grant normal 开放权限，非受限——**不涉 AGC 审批**。
- 用途：局域网 HTTP/UDP 互传与发现、网络信息查询、长时任务保活（BackgroundTaskGuard）。
- 处置：保留原样，无动作。

### 3.2 `ohos.permission.READ_IMAGEVIDEO`（受限，**须 AGC**）

- 用途场景（现状唯一消费点）：`ScreenshotWatcher`——监听图库新增截图（registerChange NOTIFY_ADD），将截图快传活动条目入「最近活动」史。后台监听形态无法用 PhotoPicker（用户手选）替代。
- 审批文稿素材（基于官方参考写法改写）：「应用为局域网文件互传工具，存在设备间同步/克隆媒体文件场景；截图快传需要在图库新增截图时即时感知并生成可发送的活动条目，为后台被动监听形态，无法通过 PhotoPicker 由用户手动选择实现，申请 READ_IMAGEVIDEO。」
- 属性：user_grant、system_basic、ACL 使能、全设备；AGC 审核预计 3 个工作日。
- 运行时：仍走 requestPermissionsFromUser 弹窗（受限权限≠免弹窗，AGC 批准只是允许上架使用）；用户拒绝→监视不启动（现有如实降级链保留）。
- **退路（被拒）**：截图快传功能整体降级——未授权不注册订阅（现状已实现）；引导用户到设置页 `requestPermissionOnSetting` 手动开（官方路径）；全拒则功能下线，主链路（互传/落盘）零依赖此权限。
- **申请面现势（C1）**：本机 release Profile 已携 READ_IMAGEVIDEO ACL（§2.3 证据段）＝大概率已批——是否仍需提交申请以 §6.1 第 0 步 AGC 页签实见分流（已批=零申请；未批/被撤=分支乙按本节材料提交）。

### 3.3 `ohos.permission.FILE_ACCESS_PERSIST`（受限 normal；去留=决策点 D3）

- 用途场景：现状唯一支撑点=DownloadDirGateway.persistPermission（甲授权目录链）。
- 属性：system_grant、normal（API 12 起）、全设备；AGC「申请后立即通过」；「本地调试可直接声明（API 12+），如果应用需要上架应用市场：仍需按受限权限申请方式使用该权限」〔HW〕。
- 乙批主选后：DOWNLOAD 模式 URI「已具备持久化权限」为平台原生语义，**全仓将无 persistPermission 调用点**。
- **推荐：撤声明**（module.json5 删条目；发布 Profile 重建时不再勾选 FILE_ACCESS_PERSIST ACL——§6.1 分支甲步骤含此收尾，M7）——「撤声明即无审批需求」为**推理口径**（华为公开文档无「停止使用即免审」明文，〔OH〕declare-permissions-in-acl 仅载调试方式不可用于发布；方向与华为「声明-使用一致性」上架校验逻辑一致，M8 降格注记）。
- **退路**：若实施中实证 DOWNLOAD 模式 URI 持久化在某平台版本失效，则恢复声明并随批申请（立即通过，无周期风险）。

### 3.4 `ohos.permission.WRITE_IMAGEVIDEO`（受限；是否随批=决策点 D2）

- 用途场景（仅当图库保存功能立项）：接收的图片/视频「保存到图库」增强（SaveButton 批量形态受限时的替代）。
- 官方场景建议原文：「使用安全控件或授权弹窗的方式，将用户指定的媒体资源保存到图库中」；申请原因参考「应用存在克隆备份场景，需要将其他设备/云端的媒体文件数据同步到本地」。
- 属性：user_grant、system_basic、全设备；AGC「申请后立即通过」（周期近零）。
- **推荐：本批不申请**——乙批主选不需要它；无功能支撑的权限声明在上架合规审查中是负资产（§2.3 违规后果）；留待图库功能立项时随批申请（立即通过，无周期代价）。
- **退路**：功能立项时申请即过；或永以 SaveButton 单文件形态覆盖（零审批）。

### 3.5 `ohos.permission.READ_AUDIO` / `WRITE_AUDIO`（受限；不申请）

- 盘点结论：发送侧音频走 AudioViewPicker（免权限）；接收侧音频=普通文件落 DOWNLOAD 目录（§2.2.5）；媒体库不管音频。**无使用场景，不申请**。
- 若未来做「音频库全量同步」类功能：申请原因参考官方「应用需要克隆、备份或同步音频类文件」句式，随批申请。

### 3.6 其余受限目录项（READ_WRITE_DOWNLOAD_DIRECTORY / MEDIA_LOCATION / SHORT_TERM_WRITE_IMAGEVIDEO / CUSTOM_SCREEN_RECORDING 等）

- READ_WRITE_DOWNLOAD_DIRECTORY：手机不支持（支持设备 PC/2in1|Tablet，§2.2.1）——不申请、不声明。
- MEDIA_LOCATION：无位置信息场景——不申请。
- SHORT_TERM_WRITE_IMAGEVIDEO：ArkUI 原生应用可用 SaveButton，不构成申请场景——不申请。
- CUSTOM_SCREEN_RECORDING / 输入监听族 / 内核族：零交集——不申请。

### 3.7 盘点总表（AGC 包形态）

| 权限 | 声明现状 | 乙批后声明 | AGC 申请（C1 双分支） |
|---|---|---|---|
| INTERNET / GET_NETWORK_INFO / KEEP_BACKGROUND_RUNNING | 有 | 有 | 否（非受限） |
| READ_IMAGEVIDEO | 有 | 有（ScreenshotWatcher） | **按 §6.1 第 0 步实见分流**：分支甲（已批——本机证据支持）=零申请；分支乙（未批/被撤）=申请（预计 3 工作日） |
| FILE_ACCESS_PERSIST | 有 | **撤**（D3） | 否（撤声明＋Profile 重建不勾选，M7） |
| WRITE_IMAGEVIDEO | 无 | 无（D2 不申请） | 否（D2 张力与 C1 联动见决策点表） |
| READ_AUDIO / WRITE_AUDIO / 其余 | 无 | 无 | 否 |

**推荐包**：分支甲=**零申请**（仅 Profile 重建收尾＋合规自查）；分支乙=单条 READ_IMAGEVIDEO。打包机制已核实可扩（≤30 条），BOSS 拍板 D2/D3 反向选择时包随之扩——打包申请面不变（§6）。

---

## 4. 机制选项表（≥3 项，带推荐倾向）

| 项 | A：DOWNLOAD 模式直落（**主选**） | B：沙箱＋导出增强 | C：WRITE_IMAGEVIDEO＋mediaLibrary（媒体）/另路（非媒体） | D：授权目录 pick（甲现状） |
|---|---|---|---|---|
| 机制 | `DocumentViewPicker.save(pickerMode=DOWNLOAD)` 首次前台静默取目录 URI（持久化）→ fileIo 直写 `Download/com.believems.hmos.airlane/` | 保持沙箱落盘；DonePage 增 SaveButton（媒体）/DocumentViewPicker.save DEFAULT（非媒体）逐次导出 | 媒体：photoAccessHelper.createAsset 落图库（AGC 审批 WRITE_IMAGEVIDEO）；非媒体：仍需 picker 逐次或留沙箱——**非媒体无解** | DocumentViewPicker 选任意文件夹+fileShare persistPermission/activate+probeWritable |
| 覆盖类型 | **全类型**（音频/图片/视频/文档类文件，官方明文） | 全类型（但逐文件交互） | 仅媒体；**非媒体无免审批路径**（与 BOSS 目标直接冲突） | 任意（但手机 Download 根拒写——目标目录不可用） |
| 用户体验 | **零交互静默**（首次自动、此后无感） | 每文件一次点击/弹窗（批量接收=连环弹窗） | 零交互（落图库）但图库≠下载目录；SaveButton 逐文件点击 | 一次选目录+重启后需重激活（现状副行文案） |
| 权限/审批 | **零权限、零审批** | 零权限（SaveButton/picker 语义） | **AGC 受限审批**（WRITE_IMAGEVIDEO，立即通过但增合规审查面） | FILE_ACCESS_PERSIST（受限）+ Download 根写死路 |
| 落点形态 | `Download/com.believems.hmos.airlane/`（平台固定包名目录，D1） | 应用沙箱（公共目录不可见） | 图库相册（非下载目录） | 用户所选目录（Download 拒写） |
| 落盘语义 | 持久化目录 URI→真实路径，**Staging 编排零改动**（§2.2.6） | 现状不动，仅加导出面 | 图库 URI 体系与 Staging 路径式编排**不适配**（需另一套媒体编排） | 现状已实现 |
| 工作量 | 中：网关件替换+激活编排改写+迁移编排+UI 三处（§5 改动清单） | 小：仅 UI 导出件 | 大：媒体/非媒体双编排+审批材料+合规对齐 | 0（已完成，但目标不可达） |
| 与沙箱共存/迁移 | 沙箱降为兜底（前台不可得目录 URI 时暂落，前台迁移）；存量全量迁移（§5.4） | 沙箱即主库，无迁移 | 媒体在图库、非媒体在沙箱——双域并存呈现复杂 | 沙箱兜底现状 |
| 风险 | DOWNLOAD 模式设备行为需模拟器实证（§8.1）；目录名为包名（D1） | 无平台风险，但体验不达 BOSS 目标 | 合规审查风险（§3.4）；非媒体目标不可达 | 平台已证死路（ef99cb3） |
| **推荐** | **★ 主选**——唯一同时满足「全类型/零交互/零审批/真落下载目录子目录」的路径 | 备选（被实证驳回时回退） | 不推荐（目标错位） | 退役（D4） |

---

## 5. 落地设计（主选 A，达可派工形态）

### 5.1 架构变化总览

```
现状：DocumentViewPicker(FOLDER)+fileShare.persist/activate → probeWritable → stagingRoot=URI|沙箱
主选：DocumentViewPicker.save(DOWNLOAD) 首次前台静默 → 目录URI（持久化）→ FileUri→path → probeWritable
      → stagingRoot=公共真实路径；失败/未取到 → 沙箱兜底根（原语义不变）
```

- `DownloadDirGateway.ets` 退役（pick/activate 全链）；`probeWritable` 逻辑迁入新件。
- 新 netstack 件 `PublicDownloadGateway`（命名提案见 §10.4）：
  - `ensureDir(): Promise<PublicDirOutcome>`——有存档 URI 直用；无则前台 `save({pickerMode: DOWNLOAD})` 取目录 URI→`settings.publicDownloadUri` 持久→返回 `{ok, uri, path}`；取消/失败返回 `{ok:false}`。
  - `probeWritable(path): Promise<boolean>`——自 DownloadDirGateway 原样迁入（探针文件用毕即清、不 mkdir——公共子目录系统已建）。
  - `resolvePath(uri): string`——`fileUri.FileUri(uri).path` 薄壳。
- `EngineRuntime` 改造：
  - `activateDownloadDir` 改写为 `ensurePublicDownload()`（单源决策保留：ensure→probe→可写 `stagingRootValue=公共path`；不可写/失败 `=sandboxRootValue`）。**探针失败自愈（I2）**：失败→清空 `publicDownloadUri` 键→下一前台时机重走 ensureDir（`save(DOWNLOAD)` 重取——用户经文件管理器删除子目录等失效场景可恢复，不留永久降级）；`downloaddir:fallback` 知会仅在「公共→沙箱」**状态跃迁沿**发一次（防每启动重复 Toast）。
  - `pickDownloadDir`/`refreshDownloadDirActivation` 退役（D4）；`downloadDirState()` 保留，uri=publicDownloadUri、active=探针结果。
  - 启动序：`publicDownloadUri` 非空→`ensurePublicDownload()`（URI 存档时无需前台——fileIo 直操作；仅首次缺 URI 时挂起待前台）。
- `SettingsStore`：新键 `publicDownloadUri: string`；`downloadDirUri` 读弃（存量值不迁移——语义不同，D4 退役面）；探针失败清键写入面（I2 自愈）。
- `SettingsSnapshot.downloadDirUri` 字段裁定（C2 补）：**改名 `publicDownloadUri`**（语义随键变），连带透传 5 文件：`ui/viewmodel/SettingsViewModel.ets:103`、`runtime/Snapshot.ets:95`、`pages/WebSharePage.ets:183`、`pages/PocDiscovery.ets:1844,1878`（预览种子桩）、`pages/RulesPage.ets:80`；原字段名重指向方案（名实不符）不推荐。
- 接收面零改动：`ReceiveCoordinator.stagingPath` 契约（目录消费）、`Staging`、`makeConflictFreeName`、sha256、`DeviceStagingEnv` 全部原样。

### 5.2 前台约束与时序（后台接收编排）

picker 调用前台约束（§2.2.5）与接收可能后台发生（信任档 ALLOW 自动接收无 UI）共存：

```
首次（无存档 URI）：
  前台时机（EntryAbility ON_SHOWN / 页面活跃）→ ensureDir()（静默 save，无弹窗）→ 存档 URI → 探针 → stagingRoot 切换
  后台到达的接收：stagingRoot 仍=沙箱 → 沙箱暂落（现状链路）→ 前台时机触发迁移（§5.4）
非首次（有存档 URI）：
  启动序直取存档 URI→探针→stagingRoot=公共路径；后台接收直接公共落盘（fileIo 不依赖前台）
```

- 前台时机钩子（M5 修正）：**EntryAbility `onForeground`→`AppHost.setForeground(true)` 为现成桥**（`EntryAbility.ets:104-108`→`AppHost.ets:431-433`），`ensurePublicDownload()` 挂该桥回前台分支——ON_SHOWN 是 DonePage 内 NavDestination 观察者（`DonePage.ets:83,96`），不采用（原稿 S07 件面复用表述有误）。
- 迁移编排抽纯函数 `planSandboxMigration(names, existingPublicNames): MigrationPlan`（逐文件冲突重命名复用 `makeConflictFreeName`）+ 设备壳执行件——host 可验。

### 5.3 接收落盘编排（批下直写形态）

- 落盘链不变：`stagingPath`→Staging openStaging(dir, fileName)→writeChunk→finish（fsync/sha256/冲突重命名/rename）。dir 由 stagingRoot 决策单源供给。
- 失败语义不变：finish 异常清 .part；sha256 不符不删仅标记；`downloaddir:fallback` 回退沙箱不丢文件。
- DOWNLOAD 模式目录内 unlink（.part 清理/迁移删源）以 fileIo 执行——目录为应用专属目录（无访问隔离注意事项仅涉跨应用敏感数据，本目录内容即本应用落盘物），unlink 可用性列模拟器实证项 V2；实证不过则改「写前探测文件名占用（accessSync）+失败文件留置待迁移清理」降级，不阻断主链。

### 5.4 存量沙箱文件迁移（一次全量；与在途接收竞态显式防面）

- **门控（I1）**：仅当**无活跃入站会话**时执行（装配侧查询面供给：`EngineRuntime.incomingSessions` 空＋无 openStaging 在途实例）；有活跃会话则延后至下一前台时机。迁移若与活会话并发：copyFile 复制半成品＋unlink 删源→`Staging.finish` 的 `fs.rename(partPath, finalPath)` 因源名已删 ENOENT→会话失败＋公共目录遗留半成品垃圾——此为本设计显式防面，不依赖隐式排队。
- **输入排除（I1）**：迁移输入排除 `*.part`（在途会话半成品不迁移；其终态由 Staging.finish 原路径收尾）。
- 动作：逐文件 `makeConflictFreeName`（对公共目录现有名单）→ `fs.copyFile(sandbox, public)` → unlink 沙箱源 → `HistoryStore` 改写受影响条目 `sourcePath`（HistoryEntryRecord.sourcePath 更新；HistoryStore 增最小更新面 `updateSourcePaths(pairs)`——host 纯函数可验）。
- 幂等与容错（I1）：copyFile→unlink 逐文件幂等（存在即跳）；单文件失败不阻断批次（留沙箱、下轮重试）；迁移可重入直至清零。
- 如实注记（评审 I1 纠正）：Staging **无全局串行队列**（ReceiveCoordinator 多会话并发、每会话独立 Staging 实例）；finish 的 listNames→rename 存在 TOCTOU 窗为**存量缺陷不归本稿**（收口另立 bugfix 批）；本稿以门控保证迁移期无 Staging 写入，不引入新并发面。

### 5.5 落盘呈现（诚实徽章三态+i18n+设置行）

- `DonePage.savedBadge()` 判定扩展（现 `file://` 前缀单判）：公共域=路径前缀∈{存档公共目录真实路径}→新键 `done_saved_badge_public`（文案「已保存到系统下载目录」，扩展块路径行展示全路径）；沙箱域=现状键 `done_saved_badge_sandbox`「已保存到应用目录」；`done_saved_badge`（file:// 旧形态）随 D4 退役删键。
- 新增/改造 i18n 键（三语 base/zh_CN/en_US 对账，键集一致性脚本沿用 phase4 任务 20 口径）：
  - 新：`done_saved_badge_public`、`settings_landing_dir`（行名）、`settings_landing_dir_active`/`_pending`（激活态副行）
  - `settings_download_dir` 键族 8 键全去向（M3 补全，`base/element/string.json:1440-1468` 实键）：`settings_download_dir`（:1440）→改「落地目录」行名沿用；`_current`（:1444，沙箱右值文案）→退役（右值恒公共目录名）；`_hint`（:1452，URI 非空副行）→退役（语义并入 `_active`/`_pending`）；`_reactivate`（:1448）/`_pick_hint`（:1456）/`_busy`（:1460）→退役（pick 流面）；`_activated`（:1464）→退役（并入 `_active`）；`_fallback`（:1468，SettingsPage:318 行内失败 Toast）→退役（行内失败 Toast 随 pick 流删；回退知会统一走 AppHost `downloaddir:fallback` 事件链，`downloaddir_fallback_toast` 键保留）。
- `SettingsPage`（C2 纠正：原稿误写 RulesPage）S03 下载目录行（行渲染 `SettingsPage.ets:694-700`＋`dirState`/`dirValueText`/`tapDownloadDir` 双流逻辑 `:262-321`）：改「落地目录」行——右值=系统下载子目录名（`com.believems.hmos.airlane`，D1 文案如实）；点击无选取交互（pick/refresh 双流退役），副行=激活态（「已激活」/「待前台激活」）。`RulesPage.ets:80` 无任何 UI 行（仅设置透传映射），不承担本改造。
- 回退 Toast：`downloaddir:fallback` 事件文案沿用（三语已有，AppHost 事件链）。

### 5.6 host 测试面（新文件 `entry/src/test/PublicDownload.test.ets`）

- `planSandboxMigration` 纯函数：空目录/重名冲突串行递增/单失败幂等/**含 `*.part` 输入排除**/活跃会话门控分档，五档断言（I1）。
- `PublicDirOutcome` 状态机：无 URI→pending；有 URI→probe ok/fail 分叉；**fail→清键→回 pending（自愈环，I2）**；fallback 事件仅跃迁沿发（断言「同失败态二启动不重复发」）；fake gateway 注入（EngineParts.downloadDir 件面契约改名为 publicDir，可选+可 null 双兜底惯例不变）。
- 徽章判定：三态前缀判定纯函数化（badgeDomain(path, publicRoot)）host 直测。
- **存量测试面改造预算（I4 修正：原「存量 fake 构造零改动」不成立）**：`EngineRuntime.test.ets:490` 以 `downloadDir: this.dir` 字面量构造 EngineParts——字段改名 `publicDir` 即编译错（ArkTS 字面量多余属性报错），一处改名；`:795`、`:2136-2264`（pickDownloadDir/activation 族 it 块）等**下载目录族断言约十余处**（grep 匹配 34 行）随 SettingsStore 键改造重写——工时计入实施计划。
- i18n 键集一致性+`$r` 悬空引用两条既有脚本沿用。

### 5.7 改动文件清单（实施落点；C2 修正版）

| 文件 | 动作 |
|---|---|
| `netstack/PublicDownloadGateway.ets` | 新增（ensureDir/probeWritable/resolvePath） |
| `netstack/DownloadDirGateway.ets` | 删除（probeWritable 迁出；**在途分支正扩充本件 +42 行**——实施待其合流，§10.1） |
| `runtime/EngineRuntime.ets` | ensurePublicDownload 改写（含 I2 失败清键自愈）；pickDownloadDir/refreshDownloadDirActivation 退役；EngineParts 件面改名 downloadDir→publicDir |
| `runtime/Snapshot.ets` | `SettingsSnapshot.downloadDirUri`→`publicDownloadUri` 改名（:95） |
| `runtime/SandboxMigration.ets`（或并入 EngineRuntime 纯函数区） | 新增 planSandboxMigration（含 `*.part` 排除/活跃会话门控，I1） |
| `store/SettingsStore.ets` | publicDownloadUri 新键（downloadDirUri 读弃；失效清键写入面，I2） |
| `store/HistoryStore.ets` | updateSourcePaths 最小更新面 |
| `pages/SettingsPage.ets` | S03 下载目录行改落地目录行（行渲染 :694-700＋dirState/dirValueText/tapDownloadDir 双流退役 :262-321；**C2 纠正：落点在此非 RulesPage**） |
| `pages/DonePage.ets` | savedBadge 三态 |
| `ui/AppHost.ets` | `setForeground(true)` 回前台分支挂 ensurePublicDownload（M5 现成桥；fallback 事件跃迁沿语义 I2） |
| `ui/viewmodel/SettingsViewModel.ets` | downloadDirUri 透传改名（:103） |
| `pages/WebSharePage.ets` | downloadDirUri 透传改名（:183） |
| `pages/PocDiscovery.ets` | 预览引擎 downloadDirUri 种子桩改名/改值（:1844、:1878） |
| `pages/RulesPage.ets` | downloadDirUri 透传改名（:80；无 UI 行——C2 纠正） |
| `module.json5` | FILE_ACCESS_PERSIST 删（D3） |
| `resources/{base,zh_CN,en_US}/element/string.json` | §5.5 键表（8 键去向＋4 新键：done_saved_badge_public、settings_landing_dir/_active/_pending，三语对账） |
| `entry/src/test/PublicDownload.test.ets` | 新增 |
| `entry/src/test/EngineRuntime.test.ets` | fake 构造一处改名（:490）＋下载目录族断言约十余处重写（I4） |
| `entryability/EntryAbility.ets` | 零改动（onForeground→setForeground 桥现成，M5）——列为验证锚 |

---

## 6. AGC 审批提交面（C1 重构：门控第 0 步＋「已批/未批」双分支）

### 6.1 门控第 0 步与双分支总控

**第 0 步（BOSS 亲办，5 分钟）**：登录 AGC→「开发者管理」→「ID、证书和Profile > APP ID」→「ACL权限」页签→选择应用 `com.believems.hmos.airlane`（app-identifier 6917624980057098645）→核对 `ohos.permission.READ_IMAGEVIDEO` 现势，按实见分流：

| 分支 | 实见状态 | 申请面 | 依据 |
|---|---|---|---|
| **分支甲（已批）** | 已通过（或审核中且关联本机 release Profile） | **零申请**：材料坍缩为「发布 Profile 重建收尾＋合规自查」（§6.2-甲）＋§6.3 常备核对项 | 本机 `airlane-release.p7b` 已携 READ_IMAGEVIDEO＋FILE_ACCESS_PERSIST ACL（§2.3 证据段）＝申请动作已发生；ACL 批准挂 APP ID 持久有效，已批无须重申 |
| **分支乙（未批/被撤）** | 未申请/申请被拒/已吊销 | 单条 READ_IMAGEVIDEO 申请（§6.2-乙，打包机制可扩 D2/D3 反向案） | ACL 页签实见排除已批态 |

### 6.2 材料清单

**分支甲（已批，申请面=零）**：

| # | 材料 | 产制面 | 席上可代办 vs BOSS 亲办 |
|---|---|---|---|
| 1 | 发布 Profile 重建（version-code 变更时）——**勾选「受限ACL权限」时仅保留实批且实用权限：D3 拍板撤 FILE_ACCESS_PERSIST 后不得再勾选**（M7；声明-使用一致性） | 步骤清单席上代拟 | BOSS 亲办（AGC 内操作，席上可远程指引） |
| 2 | 合规自查清单（module.json5 声明＝实装使用逐条对账；§3.7 表即对账底稿） | 席上代办 | — |
| 3 | 归档演示视频（§7，降为归档用途，无提交时限） | 席上产制 | — |

**分支乙（未批，提交申请）**：

| # | 材料 | 产制面 | 席上可代办 vs BOSS 亲办 |
|---|---|---|---|
| 1 | 申请原因文本（§3.2 素材已成稿） | 席上代拟，BOSS 粘贴提交 | 文稿=席上代办；提交=BOSS 亲办 |
| 2 | 使用场景说明文档（应用功能概述+权限使用点+截图） | 席上代拟（本稿 §1/§3 抽取+页面截图） | 席上代办成稿；上传=BOSS |
| 3 | 演示视频（模拟器录屏，§7 脚本） | 席上产制（录屏/剪辑/转码全链） | 席上产制成片；上传=BOSS |
| 4 | AGC 账号登录（含验证码配合） | — | **BOSS 亲办**（账号密码；席上可配合验证码转发） |
| 5 | 账号资质文件（若表单要求；媒体权限账号类型限制官方文档未载，实见为准） | BOSS 提供扫描件 | **BOSS 亲办**（资质文件只有账号主体可出） |
| 6 | 提交与状态跟踪 | — | BOSS 亲办（互动中心+邮件回执转席上） |

### 6.3 提交/重建时实见核对项（官方公开文档无载、须表单实见——BOSS 亲办窗口内完成）

1. READ_IMAGEVIDEO ACL 现势（即第 0 步；分支甲确认后本清单 2-4 项作废）。
2. 演示视频硬性要求（格式/时长上限/大小/是否须真机实录）——以申请页提示为准；若要求真机实录触发 §7.4 附注退路。
3. 媒体权限对本账号类型（个人/企业）是否可见可申请。
4. 举证材料的具体字段（说明文档 vs 附件 vs 视频）＋REST「单次 ≤20 条」建议句兜底复核（I7）。
5. 重建发布 Profile 时 ACL 勾选面与 D3 拍板一致性（M7）。

### 6.4 周期与被拒退路（分支乙适用）

- 周期（官方清单值）：READ_IMAGEVIDEO 预计 3 个工作日；FILE_ACCESS_PERSIST/WRITE_IMAGEVIDEO 立即通过（若扩包）。结果互动中心+邮件；批量申请下单条独立通知，不互等。
- 被拒退路：READ_IMAGEVIDEO 被拒→截图监视降级链（§3.2，主链路零依赖）；材料补强（场景描述对齐官方参考句式+视频重录）后可再申。
- 合规红线（双分支通用）：上架时华为校验「应用是否严格按照申请场景合规使用该权限」——视频与说明文档描述的场景必须与实装行为一致（本稿 §5 主选实现即如实场景，无粉饰点）。

---

## 7. 演示视频（产制定案：模拟器内录屏；用途随 §6 分支分流）

### 7.1 要求核实结论（补令①，带出处）

- AGC 受限权限申请对演示视频的**公开文档硬性规格不存在**：五篇官方文档（agc-help-apply-acl / declare-permissions-in-acl / restricted-permissions / ability-kit-faq-0019 / applyacl REST API）均无时长/分辨率/格式/真机实录条款；REST API 仅通用 attachment 字段。
- 结论：视频规格以申请页实见为准（§6.3-2）；材料按保守形态预备：**MP4（H.264）+ ≤2 分钟 + 720p 以上 + 场景可读**——此为预备值非官方规格，提交页有明示规格时以规格为准重切。
- BOSS 定案：虚拟机（模拟器）内录屏产出，真机实录条款删除（降为 §7.4 附注退路）。
- **用途分流（C1）**：分支乙（未批）＝举证材料（有提交时限，工时按 §7.3 预算）；分支甲（已批）＝归档演示（无提交时限，工时减半，镜头可裁剪至主场景三镜）。

### 7.2 录屏工具链核实（逐命令面，带出处）

| 通道 | 结论 | 出处/证据 |
|---|---|---|
| 模拟器自带录制钮 | **无**——工具栏全清单仅「截屏」（图片存本地，路径可配置），无录制/录屏钮 | 〔HW〕doccenter-deveco-studio/ide-emulator-toolbar.md |
| hdc 录屏命令 | **无**——官方 hdc 命令参考无 snapshot/capture/record 类命令（唯一 record 字样为 `OHOS_HDC_CMD_RECORD` 命令行操作记录，非屏幕录制） | 〔HW〕doccenter-capabilities/hdc.md |
| 模拟器实时画面帧流 | 存在（`Emulator -start <name> -streamOutput` 共享内存 RGBA 帧流，26.0.1+）——**「支持Linux、macOS，暂不支持Windows」**，本宿主 Windows 10 19045，不可用 | 〔HW〕doccenter-deveco-studio/ide-emulator-video.md |
| 宿主侧录制 | **主选 ffmpeg gdigrab**（本机无 ffmpeg——`where ffmpeg` 空，列为安装项 `winget install Gyan.FFmpeg`）；备选 OBS Studio（GUI） | 本机实测 + 通用工具链 |
| 本机 Game Bar | Microsoft.XboxGamingOverlay 未检出（Get-AppxPackage 空）——零安装路线不可用 | 本机实测 |
| 本机模拟器 | DevEcoStudio26.0 + Emulator26.0 + Sdk 已装（`C:\Program Files\Huawei\`） | 本机实测 |

**产制路径（定案）**：ffmpeg 安装后 gdigrab 捕获模拟器窗口：
`ffmpeg -f gdigrab -framerate 30 -i title="<模拟器窗口标题>" -c:v libx264 -pix_fmt yuv420p -r 30 agc_demo.mp4`
（窗口标题以实际为准；若 AGC 要求纯设备画面，用 `-offset_x/-offset_y/-video_size` 裁去窗口边框工具栏；分辨率=模拟器窗口实际尺寸，建议窗口最大化至设备比例≥720 宽；30fps。）演示操作由 hdc/点击注入或手工点击模拟器窗口完成。

### 7.3 视频脚本（分镜清单，中英双语；推荐包下两幕+可选第三幕）

> 时长目标 ≤120s（预备规格）；每镜头旁白=申请原因的同口径陈述（合规一致性红线 §6.4）。

| # | 画面（模拟器实录） | 时长 | 旁白（中） | Narration (EN) |
|---|---|---|---|---|
| 1 | 应用首页（AirLane，设备列表） | 4s | 这是局域网文件互传应用 AirLane。 | This is AirLane, a LAN file transfer app. |
| 2 | 另一设备（PC 端 LocalSend）选中图片+PDF+压缩包三件发送；模拟器弹出接收确认 | 10s | 另一台设备向本机发送三类文件：图片、PDF 文档、压缩包。 | Another device sends three files: an image, a PDF document, and an archive. |
| 3 | 接受→接收进度页 | 8s | 用户确认接收，传输经局域网加密通道完成。 | The user accepts; the transfer completes over an encrypted LAN channel. |
| 4 | 完成页徽章特写：「已保存到系统下载目录」+路径行 | 8s | 接收的文件自动保存到系统下载目录的应用专属子目录，无需用户手动选择位置。 | Received files are saved automatically into the app's dedicated subfolder of the system Download directory, with no manual location picking. |
| 5 | 打开系统「文件管理」→下载→`com.believems.hmos.airlane`→三件文件可见；打开 PDF 预览 | 12s | 在系统文件管理器的下载目录中可以直接看到并打开这些文件。 | The files are directly visible and openable in the Download folder of the system Files app. |
| 6 | （READ_IMAGEVIDEO 段）截图快传场景演示——产制通道见下「镜头 6 通道实证」（I5） | 12s | 应用在图库新增截图时即时感知并生成快传活动条目，此能力需要读取图片视频权限（READ_IMAGEVIDEO）。 | The app detects new screenshots in the media library and records a quick-send activity entry, which requires the READ_IMAGEVIDEO permission. |
| 7 | （可选 WRITE_IMAGEVIDEO 段，仅 D2 反向拍板+分支乙时）完成页点「保存到图库」→图库相册出现该图 | 10s | 用户可将接收的媒体文件一键保存到图库（WRITE_IMAGEVIDEO 场景）。 | The user can save received media to the Gallery with one tap (WRITE_IMAGEVIDEO scenario). |
| 8 | 收尾：应用名+落盘路径总览 | 4s | 以上即本应用权限使用场景的完整演示。 | The above demonstrates the complete permission usage scenarios of this app. |

- 分镜取舍（C1/D5/D7 联动）：分支乙推荐包＝镜头 1-6（≈54s 成片，含转场）；分支甲归档版＝镜头 1-5（≈42s，READ_IMAGEVIDEO 段可裁）；镜头 7 仅 D2 反向拍板且分支乙时补。
- **镜头 6 产制通道实证（I5，补 V6）**：「模拟器内图库新增截图」通道未文档化未实证——产制前按序尝试：①`hdc file send` 截图文件至媒体库扫描路径+媒体库扫描触发（若模拟器支持 mediascan 类指令）；②模拟器内应用/系统动作触发媒体库 NOTIFY_ADD（如模拟器浏览器存图/第三方存图应用）；③旁白口径降格预案（通道全败时）：改摄「ScreenshotWatcher 现场授权弹窗（requestPermissionsFromUser）＋截图快传开关交互＋排除规则演示」，旁白改为申请原因同口径的功能陈述——三案任一可产即排产，全败上报协调席改脚本。
- 旁白双语说明：AGC 表单为中文，中文旁白为提交正文；英文版供归档与跨区审核备用。

### 7.4 附注（降级保留）

若 §6.3-2 实见「须真机实录」：退路=BOSS 手机系统录屏（控制中心录屏钮）按本脚本操作（HAP 由席上提供+安装/操作步骤清单），成片回传席上剪辑；画面级画质差异可接受（无公开规格强制相机级）。

---

## 8. 风险与回退

### 8.1 实证风险（模拟器前置验证清单，先行于实施）

- V1：`save({pickerMode: DOWNLOAD})` 在 API 26 模拟器静默完成、返回目录 URI、目录形态=`Download/com.believems.hmos.airlane`；**无意外空文件断言**（autoCreateEmptyFile 在 DOWNLOAD 模式行为未文档化，M4-①）；**重复调用 save() 的目录复用/重名行为**（URI 失效重取场景会触发，联动 I2，M4-②）；目录显示名实见（V1 原有项）。
- V2：目录 URI→真实路径后 fileIo 全操作面（open/write/fsync/close/rename/unlink/**mkdir**/listFile）实测——mkdir 为 D1② 嵌套方案与迁移依赖面（M4-③），probeWritable「不 mkdir」前提是目录系统已建；unlink 若受限触发 §5.3 降级；真实路径（非 URI）形态下全算子复测。
- V3：重启后存档 URI 权限仍在（「已具备持久化权限」语义实测）；**文件管理器手动删除子目录后的探针行为与自愈链**（I2：探针失败→清键→下前台重取）。
- V4：后台接收→前台迁移链路端到端；**在途接收与迁移并发的专项场景**（I1：迁移门控在有活跃会话时正确延后、`.part` 不被迁移）。
- V5：WebShareServer recentFiles 对公共目录真实路径的 mtime 扫描。
- V6：模拟器内「图库新增截图」产制通道（I5，§7.3 镜头 6 三案序贯尝试）。
- V7：RevealGateway 对公共真实路径的揭示链（`RevealGateway.ets:44-45` fileUri.getUriFromPath 成立，但 viewData Want 打开与文件管理器兜底未验——§9「兼容」断言的实证化）。
- 风险处置：V1 不成立（异常弹窗/目录名不符）→ 稿回改、评审重入；主选降级=选项 B（沙箱+导出增强），架构面（迁移编排/徽章三态）全部复用，仅落盘根回沙箱。

### 8.2 合规风险

- 声明-使用一致性：AGC 包=实装使用面（§3.7）；演示视频场景=实装行为（§7.3 旁白同口径）。
- DOWNLOAD 模式「目录之间无访问隔离，不建议保存应用敏感数据」：本目录内容为用户主动接收的文件，非应用敏感数据——语义合规；隐私说明文案如实（不宣称隔离）。

### 8.3 回退矩阵

| 层 | 回退 |
|---|---|
| 运行时落盘 | 探针失败/ensure 失败→沙箱兜底根（现状语义，downloaddir:fallback 知会） |
| 后台时序 | 迁移失败→沙箱留存不丢文件，下轮重试（幂等） |
| AGC 被拒 | §6.4 降级链（主链路零依赖权限） |
| 机制被实证驳回 | 选项 B 全套接管（§8.1） |

---

## 9. 沙箱存量文件处置

- 策略：**一次全量迁移入公共目录**（§5.4）——历史「查看/揭示」保持可达（RevealGateway sourcePath 为真实路径→fileUri→viewData/文件管理器兜底，通道与现设计兼容）。
- 不迁移的替代（若 BOSS 倾向保守）：存量留沙箱、仅新接收入公共目录——DonePage 徽章与揭示面如实分域；不推荐（历史揭示跨域分裂，体验不齐）。
- 清理：迁移成功文件即 unlink 沙箱源（无双重占用）；迁移为一次性编排+幂等重试，无后台常驻。

## 10. 零冲突声明

### 10.1 与「退出功能」/在途件

- 主仓在途分支 `bugfix/hmos-ui-immersive-glass-refresh`：`git diff --stat main...bugfix/...` 实测与本稿 §5.7 交叠 **8 文件**（`DownloadDirGateway.ets +42`／`AppHost.ets +99`／`module.json5 +10`／`DonePage.ets +127`／`SettingsPage.ets +25`／`EngineRuntime.ets +148`／`PocDiscovery.ets +46`／三语 `string.json +30×3`——复审 R-Minor-1 同步：PocDiscovery 入清单）——在途正扩充 DownloadDirGateway（probeWritable）而本稿计划删除、在途加 DonePage 倒计时而本稿改 savedBadge（I3 修正：原「交叠仅 2 文件」表述不实，误导排期）；缓解：实施批开工**必须**先等在途件合流，基于合流结果 rebase 落笔（本稿行号引证基于在途态，合流后行号复核一次）；交叠区功能正交，无逻辑冲突。
- 退出功能（若在途）：本设计不动 EntryAbility 生命周期/UI 导航栈/退出链路；`stop()` 心跳清理面零触碰。
- Web 分享 recentFiles（stagingRoot 扫描）：自动跟随新根，零改动（验证项 V5：公共目录下 mtime 扫描实测）。

### 10.2 与协议面/其他平台

- LocalSend v2.2 协议零触碰（ai-spec/protocol.md 范围外）；macOS/Windows 域零触碰。

### 10.3 文档纪律

- 本稿随流程产出不入仓；候选实施批开工时归档（承 S07 先例 `docs/superpowers/specs/hmos-done-countdown-spec.md`）。

### 10.4 命名登记（实施批首动作）

- 提案：`PublicDownloadGateway`（公共下载落地网关；中文说明「落盘公共目录网关」）、`ensureDir/ensurePublicDownload`、`planSandboxMigration`、`SandboxMigration`、i18n 键 `done_saved_badge_public`/`settings_landing_dir` 族。
- 航空隐喻候选：落盘公共目录=「停机坪」（apron）——是否入宪章归实施批首动作（NAMING.md 先登记再用，本稿仅提案）。

## 11. 决策点清单（带推荐倾向）

| # | 决策点 | 选项 | 推荐 |
|---|---|---|---|
| D1 | 公共目录落点形态 | ①`Download/com.believems.hmos.airlane/`（平台固定包名目录，对齐其他应用形态）②其下再嵌 `AirLane` 子目录（**依赖 mkdir 算子实证，M4-③**）③维持沙箱 | **①**——平台约定形态，包名目录即「各自子目录」的鸿蒙实现；文档显示名以实机为准（V1 实证） |
| D2 | WRITE_IMAGEVIDEO 是否随批申请 | ①不申请（图库功能立项时随批，立即通过）②随批申请（立即通过，但无功能支撑=合规审查负资产） | **①**。⚠**与 BOSS「一次都申请了」指令存在张力，显式提请拍板（I6）**：设计发现（DOWNLOAD 模式零权限覆盖乙批目标）构成推翻预设的正当依据，但最终以 BOSS 拍板为准；**且与 C1 分流联动——分支甲（已批）下「随批」语义消解（无批可随，D2 自动收敛为①）** |
| D3 | FILE_ACCESS_PERSIST 去留 | ①撤声明＋发布 Profile 重建不勾选（M7 收尾）②保留声明并随批申请 | **①**（persistPermission 全仓唯一调用点已实证；「撤声明即免审」为推理口径 M8，方向与上架一致性校验逻辑一致） |
| D4 | 授权目录 pick 流（甲 D5 甲形态）退役 | ①退役（SettingsPage 行改静态落地目录行，C2 落点）②保留双轨（pick 任意目录+DOWNLOAD 固定目录并存） | **①**——Download 根拒写使 pick 流对目标形态无效，双轨增维护面 |
| D5 | AGC 申请面形态（C1 重构：原「仅 READ_IMAGEVIDEO 单条申请」推荐被证据撼动） | **分支甲（第 0 步实见已批）**：零申请＋发布 Profile 重建收尾＋合规自查；**分支乙（未批/被撤）**：单条 READ_IMAGEVIDEO 申请（扩包随 D2/D3） | **按第 0 步实见分流**；本机证据（release Profile 携 ACL）指向分支甲概率高 |
| D6 | 沙箱存量处置 | ①全量迁移入公共目录（**实施细节前置：I1 门控＋.part 排除＋I2 自愈落地为 §5.4/§5.1 设计**）②留沙箱分域 | **①**（方向成立，细节已按评审补齐后方可派工） |
| D7 | 视频覆盖段落 | ①分支乙=镜头 1-6／分支甲归档=镜头 1-5；②+WRITE_IMAGEVIDEO 镜头 7（仅 D2 反向拍板+分支乙） | **①**（D2/C1 联动；镜头 6 产制通道按 I5 三案序贯，V6 实证） |

## 12. 验证计划

- host：`PublicDownload.test.ets`（§5.6 断言清单，含 I1 五档/I2 自愈环）+ `EngineRuntime.test.ets` 改造后基线零破（I4）+ 既有六 SelfTests 基线零破（host 编排面验证口径按 AGENTS.md）。
- 模拟器：V1-V7 实证清单（§8.1）+ 互传冒烟（PC LocalSend 发图片/PDF/压缩包三类→模拟器收→落盘公共目录→文件管理器可见→DonePage 徽章/揭示链）+ 本视频拍摄（§7）即 V1-V3 的可视化回执；镜头 6 产制通道 V6 先行裁决。
- AGC：第 0 步实见截图回执（BOSS 账号）→ 分支甲：Profile 重建回执＋合规自查单；分支乙：提交回执+审核状态跟踪，通过后 Profile 下载与发布签名（实施批外，BOSS 面）。

## 13. 评审关注点自列

1. D1 包名目录观感是否可接受（`com.believems.hmos.airlane`）——若 BOSS 坚持「AirLane」字样名，唯一平台面=嵌套子目录（V2 mkdir 实证）或 bundleName 变更（身份/证书代价，不建议）。
2. DOWNLOAD 模式文档为 OpenHarmony 主干出处——华为闭源实现是否有未载行为差异（首用是否弹一次性确认等）由 V1 实证兜底，评审需确认「实证先行于实施」的排期可接受。
3. READ_IMAGEVIDEO 场景描述（截图监视）是否值得 AGC 申请——功能价值与审批/合规成本权衡（若 BOSS 认为不值，可整包撤空：无受限权限则零 AGC 动作，上架最简）。
4. 演示视频预备规格（MP4/≤2min/720p）为非官方保守值——提交页实见规格可能触发重切，材料工时按可重切预算。
5. 后台接收迁移（§5.2）前台时机挂 EntryAbility onForeground→AppHost.setForeground 现成桥（M5 修正后落点，原 ON_SHOWN 方案已废）——桥内新挂 ensurePublicDownload 编排是否引入耦合需评审确认。
