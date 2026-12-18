# AirLane 分发操作手册

本手册为双端分发物（macOS `.app`+zip / Windows 裸 exe+zip）的构建、合规与装机验收操作入口。职责分离：`THIRD_PARTY_NOTICES.md` 为第三方义务声明清单与仓内许可归档索引，本手册为分发操作手册——义务的「是什么」见前者，「怎么随附、怎么核对」见本文。

分发形态定档（BOSS 2026-12-11 五裁决）：macOS＝Apple Development 证书签名（免公证自用/小范围形态，双轨过渡）；Windows＝AOT self-contained 裸 exe+zip（MSIX 通道保留 opt-in）；版本链 0.1.0→0.2.0→1.0.0（CFBundleVersion 主×1000+次×10+修单调映射）。

定位口径：AirLane 为独立开发的非官方 LocalSend 协议兼容客户端，与 LocalSend 官方项目无关联、未获其背书；LocalSend 名称仅用于协议兼容与识别说明（双端 NOTICE 模板形态见 `windows/NOTICE`，macOS 分发物 NOTICE 同口径）。

---

## 一、macOS 分发构建

构建通道＝`macos/build.sh`（构建→组装 .app→签名→校验→dist+可选 zip 全链既有）。分发构建＝优先级 1 通道显式传身份（Apple Development 证书就位后）：

```bash
# 1) 抄录 Apple Development 完整显示名（security 输出引号内全文，含 "(TEAMID)" 后缀）
security find-identity -v -p codesigning
# 2) 分发构建（macos/ 下执行；CI=true 免重启；AIRLANE_ARTIFACT_ZIP 产出分发 zip）
cd macos
SIGNING_IDENTITY="Apple Development: <显示名> (TEAMID)" CI=true AIRLANE_ARTIFACT_ZIP=dist/AirLane-mac-<版本>.zip bash build.sh
# 3) 人工核对 Authority（防 build.sh 静默回退 ad-hoc 混入分发物）
codesign -dv dist/AirLane.app
# Authority= 行须与所传身份一致；TeamIdentifier= 行为 Apple personal team 团队 ID（10 位）；flags=0x0（Apple Development 不加 hardened runtime）
```

附注：

- **完整名逐字一致**：`SIGNING_IDENTITY` 的值必须是 `security find-identity -v -p codesigning` 输出**引号内全文**（含 `"(TEAMID)"` 后缀）——build.sh 以字面精确匹配钥匙串清单，名称不完全一致时**静默回退 ad-hoc 并打印警告**（构建不中断）。这是第 3 步 Authority 人工核对存在的原因：防静默回退产物混入分发物。
- **Apple Development 不加 hardened runtime**：build.sh 仅对 Developer ID Application 身份追加 `--timestamp --options runtime`；Apple Development 形态 flags=0x0（与免公证自用口径一致，零额外配置）。
- **`spctl -a -vv` 评估如实记录**：预期 `rejected`（未公证形态）——这不是构建失败，Gatekeeper「右键打开」路径归装机验收（见第五节）。
- **日常开发构建不受影响**：不传 `SIGNING_IDENTITY` 照走自签 `AirLane Development` 优先级 2 通道（双轨并存）。
- **universal 构建形态**：build.sh 现为 universal 构建（`--arch x86_64 --arch arm64`）——产物为 Apple Silicon（arm64）+Intel（x86_64）双架构同一 `.app`。

**证书续期节奏（检查单项）**：Apple Development codesigning 证书有效期公开口径 1 年（免费 personal team 同）——每次分发构建前核对证书剩余有效期（`security find-identity -v -p codesigning` 输出行含有效期区间），临期（剩余 < 30 天）先续期再出分发物；续期后重打包并重跑装机验收冒烟。

**实测状态**：本节命令在本手册建稿批未实跑（分发构建实跑归证书就位后的统一验证，见挂账）。

---

## 二、Windows 分发构建

仅 x64 publish（win-x64），AOT self-contained 裸跑零依赖（WinAppSDK runtime 自捆绑）。**不支持 Windows on ARM（arm64），暂无支持计划**（BOSS 2026-12-11 终裁）：

```powershell
cd windows
dotnet publish src/AirLane.App/AirLane.App.csproj -p:PublishProfile=win-x64-aot -p:AirLanePackaged=false
# 产物：artifacts\publish\native-aot\win-x64\（AOT self-contained 裸跑零依赖）
# 合规件先复制进产物目录（windows/LICENSE、windows/NOTICE、修改声明——见合规检查单）
Compress-Archive -Path artifacts\publish\native-aot\win-x64\* -DestinationPath dist\AirLane-win-x64-<版本>.zip
```

附注：

- **显式 `-p:AirLanePackaged=false` 锁 unpackaged 形态**（裁决②）：防止 csproj 默认值变化时静默滑入 MSIX 形态。
- **输出命名按版本号**：`AirLane-win-x64-<版本>.zip`（与 macOS `AirLane-mac-<版本>.zip` 对称）。
- **总装脚本（已采纳）**：仅 x64 publish+合规件组装+zip 的一键化脚本 `windows/scripts/publish-dist.ps1` 归 Windows 席位落地实跑（命令与本节同源；脚本已收窄仅 win-x64，调用口径＝`publish-dist.ps1 -Rid win-x64`）。

**MSIX opt-in 通道（保留，非默认）**：需要系统集成面（执行别名/开始菜单条目/ShareTarget/`airlane://` 协议/startupTask/Toast 激活/ExplorerCommand 右键菜单/任务栏接收徽标/干净卸载）时以 `-p:AirLanePackaged=true` 走 MSIX 形态——签名默认关（`AppxPackageSigningEnabled=false`），自签证书（`CN=AirLane`）需接收方逐机导入受信任存储（自用/小范围每人一次）；裸 exe 形态下 JumpList（显式 AUMID 启用）与托盘气泡通知可用，SmartScreen 每版本首启一次 Run anyway 即过。

**实测状态**：x64 经总装脚本全链已实测（395/397 批，见第六节）；手工逐条命令未单独实跑。

---

## 三、合规检查单

发版前逐项核对。义务声明的事实源＝`THIRD_PARTY_NOTICES.md`（含仓内许可归档索引）。

### 3.1 逐依赖义务表（16 条汇总）

许可类型以**包元数据/上游声明为准**；本表「核实结论」按 2026-12-11 核实记录回填（NuGet nuspec + nupkg 包内文本 + 上游仓交叉证据）：

| # | 依赖 | 进入分发物 | 许可 | 随附义务 | 核实结论 |
|---|---|---|---|---|---|
| 1 | AirSend（`macos/` 快照基线） | 代码基线（改造后二进制） | MIT | 法定两项：保留版权声明+随附许可全文（MIT 无 modification notice 义务）；「标注修改」为项目自设口径 | 已归档 `macos/LICENSE`（锁上游 `7af38d2` 原文，SHA-256 `97df7d495cf851f1a7f43857c0132e0c6b160d3320b516d1305686d8106022ed`） |
| 2 | Tonarink/LocalSendDotNet（`windows/` 快照基线） | 代码基线（改造后二进制） | Apache-2.0 | 随附 LICENSE（§4(a)）+NOTICE（§4(d)，含内嵌第三方声明）+标注修改（§4(b)）——均为 Apache-2.0 §4 法定义务 | 已归档 `windows/LICENSE`+`windows/NOTICE` |
| 3 | .NET runtime（self-contained 捆绑） | 嵌入 exe | MIT | 许可文本随附（publish 输出预期不自带，需手工随附：自 SDK 安装目录 LICENSE.TXT 或 dotnet/runtime 仓 MIT 全文） | 395 批实测：publish 产物自带 0 件；SDK 目录 `LICENSE.TXT` 随附在 zip（见 3.4） |
| 4 | Windows App SDK runtime（自捆绑） | 嵌入 | **Microsoft Windows App SDK 标准条款（专有许可，非 MIT、非 Engineering Preview）；现用版本 2.6.5 稳定版（笔 `5cc1315` 换轨）** | §3(a)(i) 允许随应用部署的文件再分发、明确覆盖自包含部署——原文：「Any files that are binplaced with your application by the WindowsAppSDK NuGet package are, by definition, permitted to be redistributed.  This applies to both framework package dependent and self-contained deployments.」；义务＝许可文本随附（nupkg 内 `license.txt`，zip 内随附） | 原文入仓 `docs/licenses/Microsoft.WindowsAppSDK-2.6.5-license.txt`（md5 `982f7e83d817f7495f5773100522d21c`——NuGet 包内原文 CRLF 行尾的字节级值，仓内经 `docs/licenses/.gitattributes` 关闭行尾转换，clone/show 所得与此值一致）；换轨前 2.6.6-experimental 为 Engineering Preview 条款禁分发，已换轨解除 |
| 5 | CommunityToolkit.WinUI.Controls.SettingsControls | 静态链接 | MIT | 公告级（许可文本随附） | nuspec `<license type="expression">MIT</license>`（.NET Foundation 版权） |
| 6 | CommunityToolkit.WinUI.Controls.Segmented | 静态链接 | MIT | 公告级（许可文本随附） | nuspec expression MIT |
| 7 | Microsoft.Graphics.Win2D | 静态链接 | **专有 Microsoft Software License Terms（包元数据 licenseUrl 所指 EULA 定性）；上游仓 microsoft/Win2D `LICENSE.txt` 实质为 MIT（形态差异在案）** | EULA §2a 定性软件为 Distributable Code：允许 object code 形式随自开发程序分发——条件＝程序须有显著主要功能、分发链条款保护传导、版权声明保留、indemnify, defend, and hold harmless Microsoft（补偿、辩护并使 Microsoft 免受损害）等 §2(a)(ii) 要件；§2(a)(iii) 限制＝Windows 平台限定、禁改版权/商标声明、禁 Excluded License 形态等——全文见存档 §2(a)(ii)/(iii)；义务等级与随附形态**协调席已确认（2026-12-11）：Distributable Code 条件式可再分发成立，条件与义务＝上文 §2(a)(ii) 要件与 §2(a)(iii) 限制原文** | T3 定性：nuspec 无 license 字段、licenseUrl 指向 `eula_win2d_10012014.htm`（原 URL 已失效，存档全文实证）；nupkg 包内无许可文件；上游仓 LICENSE.txt（Microsoft 版权+MIT 全文）交叉证据 |
| 8 | Microsoft.UI.Reactor | 静态链接 | MIT | 公告级（许可文本随附） | nupkg 包内 LICENSE 实测 `MIT License / Copyright (c) Microsoft Corporation` |
| 9 | Microsoft.UI.Reactor.Advanced | 静态链接 | MIT | 公告级（许可文本随附） | nuspec expression MIT |
| 10 | Net.Codecrete.QrCodeGenerator | 静态链接 | MIT | 公告级（许可文本随附） | nuspec expression MIT（Manuel Bleichenbacher 版权） |
| 11 | Material Icons 字体（`Assets/MaterialIcons-Regular.ttf`） | 资源嵌入 | Apache-2.0 | NOTICE 声明+许可文本随附 | `windows/NOTICE` 已声明 |
| 12 | LottieGen.MsBuild | 构建工具（PrivateAssets=all） | MIT | 无（不入分发物） | csproj 已标 PrivateAssets |
| 13 | LocalSend（协议参考，零代码复制） | 非代码引用 | Apache-2.0（官方项目） | 无代码义务；非官方/非关联/协议兼容声明 | `windows/NOTICE` 已声明；事实源 `ai-spec/protocol.md` |
| 14 | PowerToys Peek（可选调用） | 不捆绑 | MIT | 无（不捆绑） | `windows/NOTICE` 已声明 |
| 15 | QuickLook（可选调用） | 不捆绑 | GPLv3 | 无（不捆绑，进程间调用不构成衍生分发） | `windows/NOTICE` 已声明 |
| 16 | ClashBarX（仅参考设计规格） | 零代码复制 | GPLv3 | 无代码义务；边界声明（防 GPL 传染质疑） | `docs/superpowers/specs/2026-12-09-menu-visual-unify-design.md` 已声明 |

另：macOS 系统 framework（SystemConfiguration 等）与 sqlite3 为系统组件动态链接，随 OS 分发，无随附义务（不计入条目）。

### 3.2 分发包内合规件齐全性

- **macOS 包**（zip 内随 `AirLane.app`）：`macos/LICENSE`（AirSend MIT 全文，哈希核对见 3.1 #1）+ 修改声明（见 3.3）+ NOTICE 口径文本（双端 LocalSend 非关联非背书声明，形态对齐 `windows/NOTICE`）。
- **Windows 包**（win-x64 zip 内置产物目录根）：`windows/LICENSE`（Tonarink Apache-2.0 全文）+ `windows/NOTICE`（上游 NOTICE 原文，含 Material Icons/PowerToys/QuickLook/LocalSend 声明）副本 + 修改声明（见 3.3）。
- 核对动作：解压分发 zip，逐件在场核对（漏件＝合规缺口，不出包）。

### 3.3 修改声明在场核对

- AirSend 侧（macOS）：修改声明指向仓库 git 历史为完整修改记录，以 `THIRD_PARTY_NOTICES.md` 快照 commit（`7af38d2`）为锚定基线——不逐文件罗列（义务拆写口径见该文件 AirSend 节）。
- Tonarink 侧（Windows）：同上，快照 commit `8de1b9da` 锚定（Apache-2.0 §4(b) 法定义务，实务同形态）。
- 核对动作：分发物内修改声明文件在场，且内容含两上游快照 commit 锚定与 git 历史指引。

### 3.4 .NET / WinAppSDK 许可文本随附

- .NET runtime：MIT 全文来源＝SDK 安装目录 `LICENSE.TXT` 或 `https://raw.githubusercontent.com/dotnet/runtime/main/LICENSE.TXT`（计划批实测可达）。
- WinAppSDK runtime：许可文本来源＝nupkg 包内 `license.txt`（**2.6.5 稳定版 Microsoft Windows App SDK 标准条款，定性见 3.1 #4**——原文已入仓 `docs/licenses/Microsoft.WindowsAppSDK-2.6.5-license.txt`，md5 `982f7e83d817f7495f5773100522d21c`（自 api.nuget.org 2.6.5 元包解包，与 nupkg 包内原文逐字节一致；行尾保护与 clone/show 核验口径见 3.1 #4）；随附形态已确认：`license.txt` 随附在 zip（总装脚本组装、395 批实证，与 .NET 行同口径））。nupkg 包内另有 `NOTICE.txt`（第三方声明清单，340893 字节，md5 `66462d9742f1069c5b672f735bf7ef47`，自 api.nuget.org 2.6.5 元包解包）——340KB 不入仓，仅在此记录来源与校验值。
- 实测结论（395 批）：Windows x64 publish 产物自带许可文本 **0 件**（「预期不自带」实证成立）；.NET MIT 全文自 SDK 安装目录 `LICENSE.TXT`、WinAppSDK 自 nupkg 内 `license.txt`，五源许可文本随附在 zip（总装脚本 `windows/scripts/publish-dist.ps1` 组装）。

---

## 四、版本核对检查单

### 4.1 三处版本号落点同值核对

| 落点 | 键 | 当前值（0.1.0 形态） | 1.0 发版目标值 |
|---|---|---|---|
| `macos/Info.plist:11-12` | CFBundleShortVersionString | 0.1.0 | 1.0.0 |
| `macos/Info.plist:13-14` | CFBundleVersion | 100 | 1000 |
| `windows/src/AirLane.App/AirLane.App.csproj:17` | `<Version>` | 0.1.0 | 1.0.0 |
| `windows/src/AirLane.App/Package.appxmanifest:14` | Identity Version（四段制） | 0.1.0.0 | 1.0.0.0 |

核对动作：发版前四处同值核对（版本语义一致；appxmanifest 为四段制同源值）。

### 4.2 CFBundleVersion 单调映射规则（裁决⑤）

映射公式＝主×1000＋次×10＋修：

| 版本 | CFBundleVersion | 备注 |
|---|---|---|
| 0.1.0 | 100 | 口径遗留值，不回改（映射规则自 0.2.0 起始） |
| 0.2.0 | 200 | 统一验证全过合流 main 时升版（同步修正遗留值） |
| 1.0.0 | 1000 | IL1RQJ 全清单+补遗全勾、重打双端分发物前 |
| 1.0.1 | 1001 | 未来补丁版示例 |

0.3.0 仅为 M3 批次里程碑口径（Gitee 里程碑 232888），三处版本号无 0.3.0 落点（版本链 0.1.0→0.2.0→1.0.0）。

### 4.3 升版时点

升级动作卡（三处清单+映射+执行检查单）＝M3-1.0 分发就绪批实施计划 Task 9（`docs/superpowers/plans/2026-12-11-m3-1.0-distribution.md`）；升版批届时引用执行，升版后本节 4.1 当前值列同步更新、zip 命名版本号联动（`AirLane-mac-1.0.0.zip` / `AirLane-win-x64-1.0.0.zip`）。

发版说明（release note）备注口径：降级到旧版本再升级的路径上，旧版会复活 AutoSave 键，再次升级时将按保守矩阵迁移（Off+FullAccess→Ask 等）——用户显式选择的 FullAccess 会被保守迁为 Ask，属预期行为，1.0 发版说明须含此条（来源：0.3b Windows 域评审 P2-3 挂账转正）。

---

## 五、装机验收

### 5.1 macOS 净机验收

1. 干净用户账户解压分发 zip（`AirLane-mac-<版本>.zip`）。
2. Gatekeeper「未知开发者」路径：首次启动右键打开（未公证+Apple Development 形态预期弹一次性确认，非阻断）。
3. 本地网络 TCC 授权（Info.plist `NSLocalNetworkUsageDescription` 已声明）。
4. 通知授权（Apple Development 签名形态下系统应放行——自签/ad-hoc 形态被拒已实证；实测归统一验证通知三场景）。
5. 与手机（LocalSend 客户端）互传冒烟：发现→发送→接收→完成通知。

### 5.2 Windows 净机验收

1. 净机解压 `AirLane-win-x64-<版本>.zip`。
2. SmartScreen 首启路径：每版本首启一次「Run anyway」（后续同版本不再提示）。
3. 托盘常驻（含气泡通知；winapp 驱动缺失相关场景如实标注，外部依赖不阻塞）。
4. 互传冒烟：发现→发送→接收（与 macOS/手机端 LocalSend 客户端互传）。

---

## 六、双域命令实测状态与归档核对

- macOS 命令：本批未实跑（运行纪律——分发构建实跑归证书就位后统一验证）；机制正确性由 build.sh 机制核对（M3-1.0 批 Task 7）与统一验证背书。
- Windows 命令：x64 经总装脚本全链已实测（395/397 批）；手工逐条命令未单独实跑。
- 归档完整性核对：`macos/LICENSE` SHA-256＝`97df7d495cf851f1a7f43857c0132e0c6b160d3320b516d1305686d8106022ed`（21 行/1082 字节，锁上游 `7af38d2` 原文——`shasum -a 256 macos/LICENSE` 即验）。
