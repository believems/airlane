# M1 双仓 fork 落地 实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把 AirSend（macOS）与 Tonarink（Windows）vendored fork 进 AirLane 仓，砍除、彻底品牌化，双端与手机 LocalSend 双向互传。

**Architecture:** 快照选择性拷贝（按砍除清单）→ 清理死配置（Sparkle/Bonjour）→ 品牌化（显示层 + 内部标识符）→ 构建验证。macOS 域本机闭环；Windows 域文件级操作在本机完成、构建与互传回执由 BOSS 的 Windows 电脑承担。

**Tech Stack:** macOS——SwiftPM（`Package.swift` 七 target：AirSend 主 target + Updater/DragHandoff/AutomationSupport/ConsoleSupport/DiscoverySupport/RuntimeCore）、`build.sh` 打 .app；Windows——.NET 11 RC + WinUI 3 + `.slnx` 解决方案。

**Spec:** `docs/superpowers/specs/2026-12-09-m1-fork-adoption-design.md`（本计划从 spec 论证，执行者两份都读）

## Global Constraints

- 快照锁版：AirSend `7af38d2c877d39f9dc3395165c3085fdb606d1b6`、Tonarink `8de1b9da3bcd5c695e2ada0aeb5a8d5335b463ea`；不建 upstream、不跟上游、不回流
- 基线：macOS 15+ / Win10 2004+ / .NET 11 RC（`11.0.100-rc.3`）/ Windows App SDK 2.6.6-experimental
- `LocalSendDotNet` 协议语义命名保留（非品牌痕迹）
- 来源项目名残留 grep 清零（例外：`THIRD_PARTY_NOTICES.md` 档案区、`LocalSendDotNet` 协议语义、代码内 LocalSend 协议字符串如 API 路径）
- 分支：`feature/m1-fork-adoption`（从 `origin/main` 拉出，批次结束合流）；commit 中文 `<type>(<scope>): <描述>`，scope 用 `macos`/`windows`/`docs`
- 验证闸：macOS 域每任务 `swift build` 过；Windows 域文件级修改无本机构建，靠回执门禁（Task 6）

## Review Focus（易错面与归属测试）

1. **砍除过度**（误砍被依赖项，教训：`Tonarink.CommandLine`）→ Task 1/5 每砍一项后清点引用，Task 2 构建必过
2. **品牌化替换误伤**（全局替换殃及许可证文本/NOTICE/LocalSend 协议字符串）→ Task 3/5 替换步骤带排除清单，收尾 grep 用白名单例外
3. **构建假绿**（`build.sh` 产物不等于能启动）→ Task 4 运行级验证（菜单栏图标出现 + 组播端口监听）
4. **macOS 防火墙拦 53317** → Task 4 预检步骤
5. **Windows 域未验证漂移**（文件改完无回执就合流）→ Task 6 回执门禁：无回执不合流

---

### Task 1: 分支建立与双仓快照落库

**Files:**
- Create: `macos/`（AirSend 选择性快照）
- Create: `windows/`（Tonarink 选择性快照）
- Create: `THIRD_PARTY_NOTICES.md`

**Interfaces:**
- Produces: 仓库顶层目录 `macos/`（入口 `macos/Package.swift`、`macos/build.sh`、`macos/Info.plist`、`macos/Sources/`、`macos/Tests/`、`macos/AppIcon.icns`、`macos/ThirdPartyNotices.md`）与 `windows/`（入口 `windows/Tonarink.slnx`、`windows/src/` 六项目、`windows/Directory.Packages.props`、`windows/Directory.Build.props`、`windows/NuGet.Config`、`windows/NOTICE`、`windows/LICENSE`、`windows/global.json`）——后续所有任务都操作这两个入口

- [ ] **Step 1: 建分支与取快照源**

```bash
cd /Users/xiangli/workspace/AirLane
git fetch origin && git checkout -b feature/m1-fork-adoption origin/main
rm -rf /tmp/airlane-recon && mkdir -p /tmp/airlane-recon
git clone --depth 1 git@github.com:Avi7ii/AirSend.git /tmp/airlane-recon/AirSend
git clone --depth 1 git@github.com:kusutori/Tonarink.git /tmp/airlane-recon/Tonarink
git -C /tmp/airlane-recon/AirSend rev-parse HEAD   # 须为 7af38d2c877d39f9dc3395165c3085fdb606d1b6
git -C /tmp/airlane-recon/Tonarink rev-parse HEAD  # 须为 8de1b9da3bcd5c695e2ada0aeb5a8d5335b463ea
```

Expected: 两个 SHA 与 Global Constraints 完全一致（上游若有新提交则加 `--branch`/checkout 到锁版 SHA）。

- [ ] **Step 2: 选择性拷贝 AirSend → `macos/`**

取 `AirSend-macOS/` 全量（含 `Sources/ Tests/ script/ build.sh Package.swift Package.resolved Info.plist AppIcon.icns ShareExtension.entitlements ThirdPartyNotices.md`），排除 `RELEASE_NOTES_v2.1.md`、`SPARKLE_RELEASE.md`、`.hidden_artifacts/`、`.codex/`。

```bash
rsync -a --exclude 'RELEASE_NOTES*' --exclude 'SPARKLE_RELEASE.md' \
  --exclude '.hidden_artifacts' --exclude '.codex' \
  /tmp/airlane-recon/AirSend/AirSend-macOS/ /Users/xiangli/workspace/AirLane/macos/
```

验证：`ls macos/` 与 Interfaces 的 macos 入口清单一致。

- [ ] **Step 3: 选择性拷贝 Tonarink → `windows/`**

取根级 `Tonarink.slnx`、`LocalSendDotNet.Core.slnx`、`Directory.Build.props`、`Directory.Packages.props`、`NuGet.Config`、`LICENSE`、`NOTICE`、`global.json` + `src/` 六项目（`LocalSendDotNet.Core`、`Tonarink.App`、`Tonarink.Application`、`Tonarink.CommandLine`、`Tonarink.ExplorerCommand`、`LocalSendDotNet.Resources`）+ `tests/` 的 `LocalSendDotNet.Core.Tests` 与 `Tonarink.App.WinUI.Tests`。砍：`website/ store-listing/ samples/ tools/ .grok/ .agents/ .codex/ build/ CHANGELOG.md CODE_SIGNING_POLICY.md PRIVACY*.md SECURITY.md TODO.md README*.md` 及 `src/` 内 `Web/ WidgetProvider/ Cli/ Hybrid/ Hybrid.ShareExtension/ Blazor.Shared/ FSharp/ Mobile/ LocalSend.Mobile/ LocalSend/`、`tests/` 其余项目。

- [ ] **Step 4: 写 `THIRD_PARTY_NOTICES.md`**

内容：两来源仓 URL、快照 SHA（Step 1 实测值）、许可证（MIT / Apache-2.0）、取入/砍除范围一句话、自用不分发声明（将来分发须补声明保留与修改标注）。

- [ ] **Step 5: 引用清点与提交**

`grep -rn "Tonarink.Cli\b\|Tonarink.Web\b\|Tonarink.WidgetProvider\b" windows/src/` 须零命中（被砍项目无人引用）；`grep -rn "Tonarink.CommandLine" windows/src/Tonarink.App/` 须有命中（保留项仍被依赖）。

```bash
git add -A && git commit -m "feat(macos): M1 双仓 vendored 快照落库（AirSend+Tonarink 按砍除清单）"
```

（注：单 commit 同时含两端时 type 取 feat、scope 取主导端，正文说明两端。）

### Task 2: macOS 域死配置清理（Sparkle / Bonjour）与构建跑通

**Files:**
- Modify: `macos/Package.swift`（移除 Sparkle 包依赖与 `ENABLE_SPARKLE` define）
- Modify: `macos/Info.plist`（删 `NSBonjourServices` 数组与 `SUFeedURL`/`SUPublicEDKey`/`SUEnableAutomaticChecks`）
- Modify: `macos/build.sh`（删 `SPARKLE_FRAMEWORK_NAME` 变量与 Sparkle.framework 捆绑段）
- Modify: `macos/Sources/AirSendUpdater/`（若代码无条件 `import Sparkle`，包上 `#if ENABLE_SPARKLE` 守卫；无 Sparkle 时走既有 DisabledUpdaterController 路径）

**Interfaces:**
- Produces: `macos/` 可独立构建（`swift build` 零 Sparkle 依赖），后续任务都在此基线上改

- [ ] **Step 1: 清理四处死配置**（按 Files 清单逐文件改）

- [ ] **Step 2: 构建与测试**

```bash
cd macos && swift build && swift test
```

Expected: build 零错误；test 通过（若 Updater 测试依赖 Sparkle 条件编译，随 define 移除相应跳过，如实记录跳过数）。

- [ ] **Step 3: 删除后回归确认 Bonjour 不参与发现**

`grep -rn "NSBonjourServices\|NSNetService\|NWBrowser" macos/Sources/` 零命中（发现走 UDP 组播，与 spec 协议事实一致）。

- [ ] **Step 4: Commit**

```bash
git add -A && git commit -m "refactor(macos): 移除 Sparkle 自更新链路与 Bonjour 死配置"
```

### Task 3: macOS 域品牌化

**Files:**
- Modify: `macos/Info.plist`（`CFBundleIdentifier`、`CFBundleName` → AirLane 系）
- Modify: `macos/build.sh`（`APP_NAME`/`EXECUTABLE_NAME` → `AirLane`）
- Modify: `macos/Package.swift`（包名 `AirSend-macOS` → `AirLane`，target 名与 `Sources/` 目录名同步）
- Modify: `macos/Sources/**`（模块目录名与 `import` 语句、字符串文案）
- Modify: `macos/Sources/AirSend/Service/CertificateManager.swift:23`（证书存储目录 `AirSend-macOS` → `AirLane`）
- Replace: `macos/AppIcon.icns`（AirLane 占位图标）

**Interfaces:**
- Consumes: Task 2 的可构建基线
- Produces: App 名/可执行名/Bundle ID/证书目录/模块名全部 AirLane 系；`macos/build.sh` 产出 `AirLane.app`

- [ ] **Step 1: 标识符与显示名替换**

逐项替换（**禁用全仓无脑 sed**）：`Info.plist` 标识键、`build.sh` 两变量、`CertificateManager.swift` 目录名、`Package.swift` 包/target 名 + `Sources/` 目录改名（`AirSend` → `AirLane`，其余六 target 名保留功能语义仅去品牌：如 `AirSendUpdater` → `AirLaneUpdater`）。

- [ ] **Step 2: 源码 import 与文案替换**

`grep -rn "AirSend" macos/Sources/` 逐条处理：`import` 与类型前缀跟 target 改名走；UI 字符串（`AirSendLocalization` 等）文案值换 `AirLane`。**排除**：`macos/ThirdPartyNotices.md`（依赖档案）、含 "LocalSend" 的协议字符串（API 路径、组播组等）不动。

- [ ] **Step 3: 占位图标**

生成 AirLane 占位 `.icns`（`iconutil` 从简易 PNG 或系统模板图标制作；BOSS 后续可换正式雁形图标）替换 `macos/AppIcon.icns`。

- [ ] **Step 4: 构建 + 打包 + 残留 grep**

```bash
cd macos && swift build && swift test && bash build.sh && ls dist/
grep -rniE "airsend" macos/ --include="*.swift" --include="*.plist" --include="*.sh" --include="Package.swift"
```

Expected: 构建测试全绿、`dist/AirLane.app` 产出；grep 仅 `ThirdPartyNotices.md` 命中。

- [ ] **Step 5: Commit**

```bash
git add -A && git commit -m "feat(macos): AirLane 品牌化（显示层+标识符+模块名）"
```

### Task 4: macOS 域互传验收（含手机实测）

**Files:** 无新增（验证任务，产出验收记录于 issue #2 评论）

**Interfaces:**
- Consumes: Task 3 的 `dist/AirLane.app`

- [ ] **Step 1: 运行级预检**

```bash
lsof -i UDP:53317 -i TCP:53317    # 期望 AirLane 监听（或空，启动后再查）
/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate  # 防火墙状态；若开，放行 AirLane
open macos/dist/AirLane.app       # 菜单栏图标出现 = 运行成功
```

- [ ] **Step 2: 手机互见**

手机与 Mac 同 Wi-Fi，开 LocalSend：手机设备列表出现 AirLane（desktop）；AirLane 面板出现手机。

- [ ] **Step 3: 双向互传实测（需 BOSS 手机配合）**

手机 → AirLane 发一文件（落盘 `~/Downloads/` 或 App 默认目录）；AirLane → 手机拖拽发一文件。各记录：方向 / 文件名与大小 / 结果。

- [ ] **Step 4: 验收记录回写 issue #2（GitHub 岗，协调席操作）**

### Task 5: Windows 域品牌化（文件级，本机无构建验证）

**Files:**
- Modify: `windows/src/Tonarink.App/Package.appxmanifest`（Identity Name → `AirLane.App`、DisplayName/PublisherDisplayName → AirLane、protocol `tonarink` → `airlane`、ExecutionAlias → `airlane.exe`、StartupTask → `AirLaneStartup`、Verb → `SendWithAirLane`、COM CLSID/AppId 重新生成）
- Modify: `windows/src/*/*.csproj`（AssemblyName/RootNamespace → AirLane 系；**`LocalSendDotNet.Core` 项目名与命名空间不动**）
- Modify: `windows/src/**`（命名空间与 `using` 语句按 csproj rename 走；UI 字符串文案）
- Modify: `windows/Tonarink.slnx` 重命名为 `AirLane.slnx`（`LocalSendDotNet.Core.slnx` 文件名保留）+ 两 slnx 内项目路径与名称同步

**Interfaces:**
- Consumes: Task 1 的 `windows/` 结构
- Produces: Windows 域 AirLane 化源码，交 Task 6 构建回执

- [ ] **Step 1: appxmanifest 与 csproj 标识替换**（CLSID/AppId 用 `uuidgen` 生成新值）

- [ ] **Step 2: 命名空间 rename**（`Tonarink.` 前缀 → `AirLane.`，工具批量 + 逐文件核查；`LocalSendDotNet` 前缀除外）

- [ ] **Step 3: 残留 grep（本机能做的验证）**

```bash
grep -rniE "tonarink" windows/ --include="*.cs" --include="*.csproj" --include="*.appxmanifest" --include="*.slnx" | grep -v "LocalSendDotNet"
```

Expected: 零命中（`NOTICE`/`LICENSE` 档案除外）。

- [ ] **Step 4: Commit**

```bash
git add -A && git commit -m "feat(windows): AirLane 品牌化（包身份+扩展点+命名空间）"
```

### Task 6: Windows 构建回执派工包 + 收尾

**Files:**
- Modify: `AGENTS.md`（验证命令节：macos 域 `cd macos && swift build && swift test`；windows 域 `cd windows && dotnet build AirLane.slnx`（回执环境 .NET 11 RC）；Windows 取码路径节）
- Modify: `README.md`（技术栈描述更新为 fork 实况）

**Interfaces:**
- Consumes: Task 5 的 windows 域源码（已推 Gitee `feature/m1-fork-adoption`）
- Produces: 交 BOSS 的 Windows 派工提示词与回执提示词（下方代码块）

**Windows 取码机制（Windows 无 GitHub 访问）：**
- 基础代码备料全部在协调席侧完成（Task 1 Windows 侧落库 + Task 5 品牌化），推 `feature/m1-fork-adoption` 至 Gitee
- Windows 电脑（小T）经 SSH 访问 Gitee：clone → checkout → 构建/运行/互传 → 回执，**不改代码不推分支**；构建问题回执后由协调席侧执行席修复再推 Gitee，Windows `git pull` 重验

- [ ] **Step 1: AGENTS.md / README.md 更新并 commit**（`docs: 验证命令与 README 对齐 fork 实况`）

- [ ] **Step 2: 派工提示词（交付 BOSS，代码块）**

```text
任务目标：Windows 环境编译运行 AirLane Windows 端并互传验收（纯验证席位，不改代码不推分支；基础代码已在 Gitee 仓 feature/m1-fork-adoption 分支 windows/ 目录备齐）
取码方式（只走 Gitee，SSH 已通）：
  git clone git@gitee.com:folowind/airlane.git
  cd airlane && git checkout feature/m1-fork-adoption
环境要求：Windows 10 2004+ / .NET 11 RC SDK（11.0.100-rc.3，global.json 已锁定，dotnet 自动提示安装）
验收命令：
  cd windows && dotnet build AirLane.slnx            # 预期：零 error，记录 warning 数
  运行 src/Tonarink.App 产物（或 dotnet run --project src/Tonarink.App）  # 预期：托盘图标 + 主窗口，显示名 AirLane
  与手机 LocalSend 互传：手机→电脑 收一文件；电脑→手机 发一文件
失败处理：构建/运行问题如实记入回执，由协调席侧修复后推 Gitee，你 git pull 后重新验证（不自行改码）
回执提示词（完成后填写交回协调席）：
  分支名：feature/m1-fork-adoption（本机验证，无代码改动）
  完成态：<全部通过 / 哪项失败+现象>
  验证证据：dotnet build 输出摘要（error/warning 计数）+ 截图 + 互传记录
  遗留点：<无 / 待修清单>
```

- [ ] **Step 3: 回执门禁**

Windows 回执（或 BOSS 明确豁免）齐备前，`feature/m1-fork-adoption` 不得合流 main——合流由协调席执行双发 push。

---

## 执行方式（既定）

后台子代理逐任务推进（subagent-driven-development）；macOS 域任务（Task 1–4）派本机执行席；Task 6 派工提示词交 BOSS 转 Windows 电脑执行。合流与 push 由协调席在 BOSS 授权下执行。
