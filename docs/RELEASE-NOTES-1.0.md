> 本文档为 1.0.0 发版说明框架与发布步骤；事实源分工＝分发命令见 `docs/DISTRIBUTION.md`，本文件只做 release note 文案骨架与发布序列。

# AirLane 1.0 发版说明框架（release note 骨架 + Gitee Release 发布步骤 + 发版前检查清单）

> 起草席产出（2026-12-11）。用途：1.0.0 发版说明的可填空骨架——第一部分填空后即成 Gitee Release 页正文终稿；第二、三部分为发布操作与销项依据。
> 事实源：`docs/DISTRIBUTION.md`（分发操作手册，本框架引用不重复）、`README.md`、`THIRD_PARTY_NOTICES.md`、`macos/Package.swift`、`docs/superpowers/specs/` 各批设计稿、Gitee issue（IL1SB5/IL1SBJ/IL21WA 等）。
> 裁决口径（须体现，不得改写）：**Windows 仅支持 x64，不支持 Windows on ARM（arm64）**；macOS 最低系统版本=**macOS 13 或更高**（BOSS 2026-12-11 裁决支持 macOS 13/Intel；仓内 Package.swift `.macOS(.v13)`+Info.plist 13.0 已落地；Intel/macOS 13 实机验证结论={{待填:实机回执}}）；分发性质=自用/小范围、免公证；版本链 0.1.0→0.2.0→1.0.0，**1.0.0 为首个分发版**（此前版本从未对外发布，0.x 各版均为内部开发批次）。
> 编辑纪律：占位符统一 `{{待填:…}}` 形态（文末汇总）；不确定的事实标「待核」不编造；面向最终用户——开发侧挂账（测试 flake/测试 Ignore/时钟校准等）不写入。

---

# 一、Release Note 文案骨架（1.0.0，面向最终用户，可填空形态）

## 1. 标题与一句话定位

```
AirLane 1.0.0
```

候选文案（可直用或微调）：

> AirLane 是一款原生（非跨平台框架）局域网文件互传工具：macOS 菜单栏 / Windows 系统托盘常驻，兼容 LocalSend v2.2 协议，可与同一局域网内的 LocalSend 客户端（含 iOS / Android 手机端）直接互发互收文件与剪贴板内容，无需账号、无需服务端。

{{待填:发布日期}}

## 2. 核心能力清单（用户视角；以仓内实际功能为准）

**发现与传输**

- **自动发现设备**：同一局域网内自动发现（UDP 组播），零配置、无需配对或登录。
- **文件互传**：多文件会话并行传输；拖拽到菜单栏图标（macOS）/托盘设备行（Windows）直发；也可经文件选择器发送。
- **多选群发与广播**：勾选任意多台设备群发（逐台独立会话、逐台进度与结果）；或「发送到全部」一键广播。
- **传输队列**：发送会话自动排队（同时最多 3 个进行中），可逐条取消（进行中的取消会按协议通知对端）；重试入口为 macOS（Windows 侧重试入口留后续版本）。

**自动化同步**

- **剪贴板持续同步**：文本与图片（PNG）双向自动同步、不回环；可指定同步目标设备；图片单次上限 64MB（超限不同步并提示）。
- **截图自动发送**：监视截图并自动发送给受信任的指定设备（单设备）。

**Web 分享与二维码**

- **Web 分享**：生成 `http://<局域网IP>:53319` 链接——分享模式供浏览器直接下载文件，接收模式供浏览器向本机上传；支持 PIN 保护与自动接受。
- **二维码**：Web 分享链接的二维码，扫码即达分享页。

**接收管控**

- **接收门卫四档**：全部接收（full_access）/ 每次询问（ask）/ 仅受信任设备（trusted_only）/ 关闭接收（off），双端同语义。
- **PIN 保护**：接收端可设置 PIN；发送端遇 PIN 要求时自动弹窗补输重试。
- **收藏与受信任设备**：收藏设备置顶分组；受信任设备列表管理。

**记录与提醒**

- **传输历史**：历史记录查看（macOS 菜单栏 / Windows 托盘 flyout 与管理台）。
- **系统通知**：接收到达（通知上直接 Accept / Decline 快捷裁决）、传输完成（含 Show in Finder 揭示文件）、传输失败摘要三场景。
- **接收角标**：菜单栏（macOS）/任务栏（Windows）角标显示进行中的接收文件数。

**运维与形态**

- **诊断与日志**：诊断摘要、导出日志、清理日志三件套；macOS 日志位于 `~/Library/Application Support/AirLane/.logs/`。
- **常驻后台**：macOS 菜单栏常驻（菜单支持键盘操作）；Windows 系统托盘常驻+托盘 flyout 日常操作面；Windows 默认启动到托盘不弹主窗。
- **macOS 单实例门**：重复启动时第二实例自动退出并激活已有实例（1.0 新增门卫）。

## 3. 平台支持表

| 平台 | 系统要求 | 架构 | 安装形态 |
|---|---|---|---|
| macOS | macOS 13 或更高 | universal（Apple Silicon arm64 + Intel x86_64 同一包）{{待填:Intel/macOS 13 实机验证结论——通过则保留本行，未通过则按兜底后结论改写}} | zip 解压，拖入「应用程序」 |
| Windows | Windows 10（1809）或更高 | **仅 x64。不支持 Windows on ARM（arm64）** | 裸 exe + zip，免安装（AOT self-contained，.NET 与 WinAppSDK runtime 自捆绑，零依赖） |

## 4. 安装说明

### macOS

1. 解压 `AirLane-mac-1.0.0.zip`，将 `AirLane.app` 拖入「应用程序」（Applications）文件夹。
2. **首次打开（未公证形态，须如实说明）**：本应用使用 Apple Development 证书签名，**未做公证（notarization）**——首次打开会遇 Gatekeeper「未知开发者」类提示。处理方式：在 Finder 中**右键点击 AirLane.app →「打开」→ 再点「打开」**完成一次性确认，此后启动不再提示。
3. 首次运行请允许两项授权：**本地网络**（设备发现需要）、**通知**（接收到达/完成/失败提醒）。
4. 排障日志位置：`~/Library/Application Support/AirLane/.logs/`。

### Windows

1. 解压 `AirLane-win-x64-1.0.0.zip` 到任意目录，直接运行 `AirLane.exe`——**免安装**，无任何运行时依赖（.NET / WinAppSDK 已自捆绑）。
2. 首次运行遇 SmartScreen「未知发布者」提示时：点「更多信息」→「仍要运行」（**每个版本仅首次**，同版本后续启动不再提示）。
3. 运行后常驻系统托盘（含气泡通知）；支持把程序固定到任务栏后使用 JumpList。
4. 卸载＝删除整个目录（裸 exe 形态不在系统写注册项，无残留）。

## 5. 已知限制

- **Windows 仅支持 x64，不支持 Windows on ARM（arm64），暂无支持计划**（BOSS 2026-12-11 终裁；背景：.NET NativeAOT arm64 链接器上游缺陷 dotnet/runtime #133835 LNK1322）。Windows on ARM 设备可依赖系统 x64 仿真运行（不保证、未验证）。
- **自用 / 小范围分发形态**：macOS 为 Apple Development 证书签名、**未公证**（Gatekeeper 首启确认，见安装说明）；Windows 裸 exe 无代码签名（SmartScreen 首启确认）。未上架 App Store / Microsoft Store。
- **无自动更新**：应用内更新通道未启用（1.0 不带更新源），新版本需手动获取。
- 无鸿蒙 / iOS / Android 客户端——与手机互传请使用 LocalSend 官方客户端（协议互通，见兼容性说明）。
- Windows 裸 exe（unpackaged）形态下部分系统集成面不激活：开始菜单自动条目、执行别名、ShareTarget、`airlane://` 协议、开机自启（startupTask）、Toast 激活、ExplorerCommand 右键菜单、任务栏接收徽标（JumpList 与托盘气泡通知可用）。

## 6. 已知问题与注意事项

- **降级备注（必含，口径＝DISTRIBUTION.md 4.3 原文）**：从 1.0 **降级到旧版本（0.x）再升级回 1.0** 的路径上，旧版本会复活已移除的 AutoSave 设置键；再次升级到 1.0 时将按**保守矩阵迁移**（如 Off+FullAccess→Ask 等）——即此前显式选择「全部接收（FullAccess）」的用户会被保守迁移为「每次询问（Ask）」，**属预期行为**，如需可在设置中手动改回。
- macOS 通知授权依赖 Apple Development 签名形态（自签/ad-hoc 形态实测会被系统拒绝）——若通知不弹出，请确认使用的是官方分发的 zip 包，而非自行构建的产物。
- Windows 侧部分依赖 winapp 驱动的场景可能不可用（外部依赖，如实标注，不影响主流程）。
- 极快拖放场景存在漏接观察项（待实机复核结论回填；若验收确认不漏接则删除本条）。{{待核:0.3b 拖放挂载鸡-蛋窗口观察项（DropTargetView 极快拖放漏接）实机结论}}
- 编辑口径注（终稿时删除本行）：HistoryPageTests 时序 flake、Reactor 框架层 3 例测试 Ignore、两机时钟校准等为开发/运维侧挂账，不写入面向用户的发布说明。

## 7. 兼容性说明

- AirLane **兼容 LocalSend 协议 v2.2**：与 LocalSend 官方客户端（含 iOS / Android 手机端）在同一局域网内直接互传，互为收发双方，无需任何服务端或云端中转。
- 传输走 HTTPS（自签证书）REST API，端口 53317；设备发现走 UDP 组播 `224.0.0.167:53317`。
- AirLane 是独立开发的**非官方** LocalSend 协议兼容客户端，与 LocalSend 官方项目**无关联、未获其背书**；LocalSend 名称仅用于协议兼容与识别说明。
- 兼容验证方式：安装后与任一 LocalSend 客户端做一次互传冒烟（发现 → 发送 → 接收 → 完成通知）。

## 8. 致谢与开源许可

> AirLane 的 macOS 端基于开源项目 [AirSend](https://github.com/Avi7ii/AirSend)（MIT License）的 vendored fork 深度改造而来，Windows 端基于 [Tonarink / LocalSendDotNet](https://github.com/kusutori/Tonarink)（Apache-2.0）的 vendored fork 深度改造而来；协议实现参考 [LocalSend](https://github.com/localsend/localsend) 官方协议规范（Apache-2.0）。感谢以上上游项目与作者。
>
> 分发包内随附各上游 LICENSE、NOTICE 及修改声明（修改记录以仓库 git 历史为准）；其他随附第三方组件（Material Icons 字体等）的完整许可清单见仓库 `THIRD_PARTY_NOTICES.md`。

（致谢段引用 THIRD_PARTY_NOTICES.md 与包内合规件，不重复许可全文。）

---

# 二、Gitee Release 发布步骤

> 定位：1.0.0 首个分发版发布操作序列。操作手册事实源＝`docs/DISTRIBUTION.md`（本节引用其条目编号，不重复正文）。**BOSS 2026-12-11 裁决：Gitee+GitHub 双发；tag=`v1.0.0`**——本节先 Gitee 面操作序列，再 GitHub 面（步骤 5b）。

## 步骤 1：发版前置销项

按「三、发版前检查清单」逐项勾销（统一验证 IL1RQJ 全清单+1.0 补遗、合规、版本三处落点核对全过）。

## 步骤 2：版本号三处落点核对（DISTRIBUTION.md 4.1）

发版前四处同值核对（升版动作卡＝`docs/superpowers/plans/2026-12-11-m3-1.0-distribution.md` Task 9）：

| 落点 | 键 | 1.0.0 目标值 |
|---|---|---|
| `macos/Info.plist` | CFBundleShortVersionString | 1.0.0 |
| `macos/Info.plist` | CFBundleVersion | 1000（主×1000+次×10+修 映射，4.2 节） |
| `windows/src/AirLane.App/AirLane.App.csproj` | `<Version>` | 1.0.0 |
| `windows/src/AirLane.App/Package.appxmanifest` | Identity Version（四段制） | 1.0.0.0 |

升版后按检查单重打双端分发物，zip 命名版本号联动。

## 步骤 3：分发物构建与发布物清单

- **macOS 包**：`AirLane-mac-1.0.0.zip`——按 DISTRIBUTION.md 第一节命令（`SIGNING_IDENTITY="Apple Development: <完整显示名> (TEAMID)" CI=true AIRLANE_ARTIFACT_ZIP=dist/AirLane-mac-1.0.0.zip bash build.sh`）+ `codesign -dv` Authority 人工核对（防静默回退 ad-hoc）。
- **Windows x64 包**：`AirLane-win-x64-1.0.0.zip`——按 DISTRIBUTION.md 第二节命令（或总装脚本 `windows/scripts/publish-dist.ps1`），显式 `-p:AirLanePackaged=false` 锁 unpackaged。**仅产 x64 包，不产 arm64 包**（BOSS 2026-12-11 终裁：不支持 Windows on ARM，暂无支持计划）。
- **合规件**：两包内合规件按 DISTRIBUTION.md 3.2/3.3 组装与核对（macOS：LICENSE+修改声明+NOTICE 口径文本；Windows：LICENSE+NOTICE 副本+修改声明）。
- {{可选:校验和文件——自用/小范围形态不建公示渠道（DISTRIBUTION 设计稿口径：对外公开分发时再触发）；若 BOSS 要求随 Release 附 SHA-256 则此处补}}

## 步骤 4：tag 命名定档

**定档：`v1.0.0`**（BOSS 2026-12-11 裁决；v 前缀业界惯例，Gitee/GitHub Release 页默认识别）。版本号字面（Info.plist/csproj）仍为 `1.0.0`，tag 前缀仅作发布标识。

tag 目标：发版 commit（默认 main 分支，可用 `--target` 指定具体 commit）。

## 步骤 5：创建 Gitee Release

发布页正文＝「一、Release Note 文案骨架」填空后的**终稿**（降级备注条必在场）。

CLI 通道（gitee-cli v0.3.4，Gitee 不走代理）：

```bash
gitee release create \
  --tag v1.0.0 \
  -n "AirLane 1.0.0" \
  --target main \
  -b "$(cat <Release Note 终稿文件>)" \
  -R folowind/airlane
```

附件上传：CLI `release create` 无附件参数（v0.3.4 帮助实证）——两个 `zip` 附件走 **Gitee 网页 Releases 页面**（仓库页 → 发行版 (Releases) → 对应 release 编辑 → 上传附件）上传；{{待核:Gitee API 附件端点（attach_files 形态）可用性，若可用可脚本化}}。

## 步骤 6：发布后装机验收与收尾

- 装机验收：按 DISTRIBUTION.md 5.1（macOS 净机：解压→Gatekeeper 右键打开→本地网络 TCC→通知授权→与手机互传冒烟）与 5.2（Windows 净机：解压→SmartScreen 首启→托盘常驻含气泡→互传冒烟）执行。
- 里程碑收口：Gitee 里程碑 1.0（id 232888 为 0.3.0，**1.0=232889**）下 issue 状态核对。
- backlog（IL1RP6）版本链状态更新：1.0 发出。
- **GitHub 面双发（BOSS 裁决）**：代码先推 origin（GitHub，周五例行或发版特批）→ `gh release create v1.0.0 <两个 zip> --title "AirLane 1.0.0" --notes-file <Release Note 终稿>`（GitHub 侧附件可命令行直传；网络差时按既定代理守护流程重试，两轮不通求助 BOSS）。两端 Release 正文同稿、分发物同文件（同一构建产物双传，校验和一致）。

---

# 三、发版前检查清单（勾选项形态）

## A. 构建面（DISTRIBUTION.md 一/二节）

- [ ] macOS：Apple Development 证书剩余有效期核对（`security find-identity -v -p codesigning`，临期 <30 天先续期）
- [ ] macOS：分发构建实跑（SIGNING_IDENTITY 完整显示名逐字一致+CI=true+AIRLANE_ARTIFACT_ZIP）
- [ ] macOS：`codesign -dv dist/AirLane.app` 的 Authority 与所传身份一致（防静默回退 ad-hoc）
- [ ] macOS：`spctl -a -vv` 评估如实记录（预期 rejected——未公证形态，非构建失败）
- [ ] Windows：x64 publish+zip 实跑（`-p:AirLanePackaged=false` 显式锁 unpackaged；总装脚本或命令同源）
- [ ] Windows：**本版仅 x64，确认无 arm64 zip 混入发布物**
- [ ] zip 命名版本号与三处落点一致：`AirLane-mac-1.0.0.zip` / `AirLane-win-x64-1.0.0.zip`

## B. 合规面（DISTRIBUTION.md 3.1–3.4）

- [ ] 逐依赖义务表 16 条核对完毕（含 .NET/WinAppSDK 许可文本随附——3.4 待 Windows 席位回填项已回填）
- [ ] WinAppSDK 分发定性已确认（原待决项销项）：2.6.5 稳定版 Microsoft Windows App SDK 标准条款，§3(a)(i) 允许随应用部署的文件再分发（含 self-contained 部署）——口径与许可原文依据见 `DISTRIBUTION.md` 3.1 #4；发版前核对 zip 内 `license.txt` 随附在场
- [ ] Win2D 义务等级与随附形态已确认（原待决项销项）：Distributable Code 条件式可再分发——口径见 `DISTRIBUTION.md` 3.1 #7（协调席确认结论已落义务表）
- [ ] macOS 包内合规件齐全（LICENSE+修改声明+NOTICE 口径文本；解压逐件在场核对）
- [ ] Windows 包内合规件齐全（LICENSE+NOTICE 副本+修改声明）
- [ ] 修改声明含两上游快照 commit 锚定（AirSend `7af38d2` / Tonarink `8de1b9da`）与 git 历史指引
- [ ] `macos/LICENSE` SHA-256 核对（`97df7d49…022ed`，DISTRIBUTION 六节）

## C. 版本面（DISTRIBUTION.md 4.1–4.3）

- [ ] 四处版本落点同值：1.0.0 / 1000 / 1.0.0 / 1.0.0.0
- [ ] CFBundleVersion 映射公式核对（1.0.0→1000）
- [ ] 发版顺序前置核对：0.2.0 合流升版已完成、IL1RQJ 全清单勾销、链路完成态

## D. 统一验证销项（IL1RQJ 全清单+1.0 补遗六项）

- [ ] IL1RQJ 统一验证清单全项勾销（Mac 菜单批 19 项+快速拖放+0.3b 实机项、Win10 三项+8a 装机+AutoSave 迁移+0.3a 实机 13 项+闪窗目视、C 段六项、全量终验等）
- [ ] 通知三场景验活（Apple Development 签名形态解锁后）
- [ ] macOS 分发物净机装机（5.1）
- [ ] Windows 分发物净机装机（5.2）
- [ ] macOS 单实例双开验收（IL21WA：dist .app 双开→第二份秒退+第一份激活）
- [ ] AOT discovery 疑点（首查项）+托盘浮层+2.6.5 冒烟补帧（统一验证挂账项）
- [ ] 降级再升级路径实测（AutoSave 键复活→保守矩阵迁移，4.3 备注口径实证）

## E. 文案与发布面

- [ ] README 两处修正已落地核对（签名口径修正+unofficial 定位句——1.0 实施批动作，设计稿项三动作清单 #4）
- [ ] Release Note 终稿填空完成（本文档占位符全销、待核项全定）
- [ ] 降级备注条在场（4.3 口径原文）
- [ ] tag 定档（v1.0.0，BOSS 已裁）
- [ ] Gitee Release 创建+附件上传完成
- [ ] 装机验收（5.1/5.2）通过
- [ ] 里程碑 232889 收口、backlog 版本链更新
- [ ] GitHub Release 双发完成（代码推 origin+gh release create v1.0.0 同稿同物）

---

# 四、占位符与待核清单汇总

## 占位符（{{待填:…}}，发版前必须全销）

| # | 位置 | 占位内容 |
|---|---|---|
| 1 | 一.1 | {{待填:发布日期}} |
| 2 | 一.3 / 头部裁决口径 | {{待填:Intel/macOS 13 实机验证结论（最低版本已定 13 或更高；实机通过=销项；dyld 不兼容则触发 Swift 运行时库嵌入兜底笔后复验）}} |
| 3 | 二.3 | {{可选:校验和文件是否随 Release 附 SHA-256}} |

## 待核项（不确定的事实，标「待核」，有能力核实时回填）

| # | 事项 | 现状口径 |
|---|---|---|
| 1 | macOS x86_64 支持 | **已落地**（IL257P：build.sh 改 universal、11 处 API 条件化、声明面下探 13；本机门禁全绿）——仅余 Intel macOS 13 实机验证（Swift 6 运行时在 13 的 dyld 兼容须实机实证，兜底=嵌入工具链 Swift 库） |
| 2 | 极快拖放漏接观察项 | 0.3b 评审 P2（DropTargetView 会话作用域挂载鸡-蛋窗口）——实机验收漏接则修、不漏则关闭；release note 该条待实机结论定去留 |
| 3 | Gitee API 附件上传端点 | CLI `release create` 无附件参数（v0.3.4 实证）；API attach_files 通道可用性待核，网页上传为兜底主路径 |
| 4 | 界面本地化语种 | ui-alignment 设计稿口径「macOS 2 语 / Windows 6 语」——具体语种清单仓内文档未列，release note 未写语言项，待核后可补 |
| 5 | Windows 重试入口 | 0.3a 定档「Windows 本批不做重试入口，留后续批」——release note 已如实按 macOS-only 写；若 1.0 后补批落地需改写 |
| 6 | WinAppSDK / Win2D 合规定性 | **已确认（原待决销项）**：WinAppSDK＝2.6.5 稳定版标准条款、§3(a)(i) 允许随应用部署的文件再分发（DISTRIBUTION 3.1 #4，许可原文已入仓 `docs/licenses/`）；Win2D＝Distributable Code 条件式可再分发（DISTRIBUTION 3.1 #7）——检查清单 B 节两项原待决项已改已确认口径 |

---

# 五、文档间口径冲突记录（起草席发现，如实上报）

1. **IL1SBK 编号引用歧义**：backlog（`issue4-body.md` / IL1RP6）与 1.0 分发设计稿均把「M3-1.0 分发就绪批」挂在 **IL1SBK**；但 Gitee 上 `IL1SBK` 的实际正文是「分发合规备忘：License 保留与修改标注（1.0 前落地）」长期项——「1.0 分发就绪批」的施工台账（Mac 域 T1-T10、Windows 域换轨链等）在 Gitee issue 列表（全量 8 条核对）中无独立 issue 承载，仅存在于 backlog 正文与 specs/plans 文档。发版收口时若按「IL1SBK=1.0 分发就绪批」引用或关闭 issue，会把分发合规长期项误收口——**已处置（2026-12-11）**：IL1SBK 标题消歧为「M3-1.0 分发就绪批（主载体；含分发合规备忘）」，正文头部补定位说明——一个 issue 承载，合规长期约束保留。
2. **README 版本规划表滞后**：`README.md` 状态节仍写「版本规划（当前 0.1）：0.1 开发中 / 0.2 规划 / 1.0 规划」且版本号落位写 0.1.0——与现状（0.1/0.2/0.3a/0.3b/1.0 开发面收官、即将升 1.0.0）明显滞后。1.0 实施计划已列 README 两处修正（:36 签名口径+unofficial 定位句），但版本规划表按设计稿口径「不动」（版本表与版本链一致）；发版时 README 状态滞后是否更新（含版本落位值）未在任何文档定档——建议发版批裁决，避免 Release 发布时 README 与发版事实不符。
3. **设计稿义务表与 DISTRIBUTION.md 实测结论的时间差**：`2026-12-11-m3-1.0-distribution-design.md` 义务表把 WinAppSDK 记为「MIT（待核实）」、Win2D 记为「MIT」；`DISTRIBUTION.md` 3.1 后续核实结论为 WinAppSDK=专有条款（换轨前 2.6.6-experimental 实测为 Engineering Preview 条款；笔 `5cc1315` 换轨 2.6.5 稳定版后为 Microsoft Windows App SDK 标准条款，许可原文已入仓 `docs/licenses/`）、Win2D=专有 Microsoft Software License Terms（上游仓 MIT 交叉证据）。属演进非矛盾——**发版以 DISTRIBUTION.md 3.1 最新口径为准**（本框架已按此引用），但若引用设计稿需注意版本差。
4. **发布渠道口径**：设计稿项五「发 1.0（tag+release 由协调席 GitHub/Gitee 双发）」；本任务书仅要求 Gitee Release 发布步骤。**已裁决（2026-12-11 BOSS）：Gitee+GitHub 双发**，本框架步骤 5/5b 两面俱全。
5. **macOS 最低系统版本**：仓内三处（Package.swift `.macOS(.v15)`、README 技术栈表「macOS 15+」、设计稿未另行声明）一致为 macOS 15.0+，无冲突；**已落地（2026-12-11）**：BOSS 裁决支持 macOS 13，Package.swift/Info.plist/README/AGENTS.md 已同步下探 13（IL257P）；余 Intel 实机验证。
