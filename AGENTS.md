# AGENTS.md — AirLane 项目 agent 指令

## 项目形态

AirLane：原生多平台局域网文件互传工具（macOS + Windows，HarmonyOS 第三端
PoC 在研），兼容 LocalSend v2.2 协议，与现有 LocalSend 客户端（含手机端）
直接互传。纯原生 UI——macOS 走 SwiftUI、Windows 走 WinUI 3、HarmonyOS 走
ArkTS+ArkUI，拒绝跨平台套壳。演进全在本仓 git 历史。

## 平台与验证环境

| 域 | 技术栈 | 验证环境 |
|---|---|---|
| macOS | Swift + SwiftUI（NSStatusItem 菜单栏，SwiftUI 负责设置与主窗口面），HTTP 层 Network.framework（NWListener）自实现，UDP 组播；macos/ 为 AirSend vendored fork，SwiftPM 零外部依赖 | 本机（ARM Mac）闭环验证 |
| Windows | C# + WinUI 3（Windows App SDK），托盘 H.NotifyIcon，HTTP 层 ASP.NET Core Kestrel | 本机无 Windows——代码产出标注「未本机验证」，由持 Windows 环境的协作者回执编译/测试结果 |
| HarmonyOS | ArkTS + ArkUI（Stage 模型，单 HAP），协议栈收编 App 进程（架构甲）；harmonyos/ 独立工程 | Windows 开发机 + DevEco Studio 26 / HarmonyOS 7 模拟器（需 Hyper-V）；真机验收延后 |

最低支持：macOS 13（universal x86_64+arm64 构建，设置窗 14/15+ SwiftUI API 已条件化降级，Info.plist LSMinimumSystemVersion=13.0）/ Windows 10 1809（WinAppSDK）/ HarmonyOS 7（API 26，唯一基线不向下兼容）。

## GitHub 访问分工（本协作线铁律）

**协调席职责（1.0 版本定档）**：协调席只负责协调、安排与验收任务，
不亲自实施；一切动手工作（编码/批量修改/构建验证执行）一律派后台
子代理推进。协调席保留：任务拆解与派发、评审与验收、GitHub 岗操作
（issue/PR/release/push）、交接提示词的生成与流转。

**只有协调席能访问 GitHub**，其余协作者一律走 Gitee（国内直连）：

- issue / PR / release / tag / GitHub push 等全部 GitHub 操作由协调席代理执行
- 执行席（子代理/协作者）完成开发后**只推 Gitee** 开发分支
- 协调席从 Gitee 拉分支评审，合流后 `git push` 一条命令双发（GitHub+Gitee）
- 远程配置：`origin`（fetch=GitHub，push=GitHub+Gitee 双发）、`gitee`（fetch=Gitee，拉执行席分支用）
- **Windows 席位（开发席位）**：Windows 电脑（小T）无 GitHub 访问，经 SSH
  访问 Gitee（`git@gitee.com:folowind/airlane.git`，SSH 已通）取码与推码；
  Windows 侧承担界面开发（与 macOS 端 AirLane 形态对齐），在 Gitee 推开发
  分支，协调席从 Gitee 拉分支评审合流；构建/运行/互传验证由 Windows 侧
  自行执行并回执（全程不依赖 GitHub）

## 代码产出最终形态纪律（代码 / 注释 / commit message 全域生效）

代码库只保留「最终形态」：入库内容只描述「现在是什么、为什么这样设计」，
演进历史交给 git。提交前自查三件：①过程词族（批次/轮次/原为/改为/曾/临时）
零残留 ②本任务临时代号 grep 清零 ③悬空引用（指向仓外不存在之物）删除。

## Git 分支纪律（单人 GitFlow + 双仓）

主分支 `main`。分支命名小写英文+短横线：

| 功能 `feature/<描述>` | 修复 `bugfix/<描述>` | 文档 `doc/<描述>` |
|---|---|---|
| 重构 `refactor/<描述>` | 紧急修复 `hotfix/<描述>` | 发布 `release/<版本号>` |

- 任务从 `main` 拉新分支；开发中定期 `git rebase origin/main` 保持同步
- 执行席推 Gitee → 协调席 `git fetch gitee` 拉分支评审 → 合流 `main`（squash 笔保留批次详述）→ 双发 push → 删两侧远端分支
- **授权面（需 BOSS 同意）**：`main` 上的 commit（合流动作）与所有 push
- **红线**：禁止直接在 `main` 改动；commit 前编译闸必须过；禁 amend 已有
  commit、force push、`--hard reset`（除非 BOSS 明确要求）

## Superpowers 工作流（需求从方案到落地）

所有新需求（feature/重构等创造性任务）默认走全链路：

1. **讨论方案**——会话内对齐基本方向
2. **`/brainstorming`** 完善设计（配合只读勘察摸现状，决策点以问答卡片提请
   BOSS 拍板）→ 设计稿入 `docs/superpowers/specs/`
3. **评审闭环（BOSS 2026-12-13 强化铁律）**：所有设计在完成初版确认后必须
   评审——`/requesting-code-review` 发起评审、按 `/receiving-code-review`
   口径处理意见并**修复发现的问题**、修正后回写设计稿；**评审-修复闭环
   未完成不得派工实施**。小功能/双端对齐件的设计同受约束，不因体量小豁免
4. **方案正文同步 GitHub issue**——协作者看 issue 即知全貌，无需进会话
5. **`/writing-plans`** 生成实施计划 → `docs/superpowers/plans/`（正文同步 issue）；
   实施计划初版确认后同受第 3 步评审闭环约束
6. **后台子代理逐任务推进执行**（分层派发：macOS 域 / Windows 域 / 协议域）

Bug 修复不经本链路，直接走 Bug 修复纪律。

## 执行席交接纪律（提示词代码块）

给执行席派活、执行席回执，一律用**代码块提示词**（方便 BOSS 转交与协调席
续操作）：

- **派工提示词**须含：任务目标、分支名、落点文件、验收命令、Gitee 推送要求
- **回执提示词**须含：分支名、完成态、验证证据（命令+结果）、遗留点

模板见 [docs/superpowers/README.md](docs/superpowers/README.md)。

## 汇报规范

结论先行；「已完成」与「已验证」分列（不自动划等号）；验证写明方法/结果/
覆盖范围，未验证如实写未验证与原因；待定夺点整理为带推荐倾向的编号选项。

## 验证命令（改动后必跑）

- macOS 域：`cd macos && swift build`；六个 SelfTests 均为 executableTarget，逐个实跑：

  ```bash
  swift run AirLaneRuntimeCoreSelfTests
  swift run AirLaneUpdaterSelfTests
  swift run AirLaneDragHandoffSelfTests
  swift run AirLaneAutomationSupportSelfTests
  swift run AirLaneConsoleSupportSelfTests
  swift run AirLaneDiscoverySupportSelfTests
  ```

  （`swift test` 对 executableTarget 报 no tests found，不作验证口径）；
  打包 `bash build.sh` 产出 `dist/AirLane.app`
- Windows 域：`cd windows && dotnet build && dotnet test`（需 Windows 环境，
  本机不可达时如实标注「未本机验证」）
- HarmonyOS 域：`cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node
  '<DevEco>/tools/hvigor/bin/hvigorw.js' assembleHap --mode module -p
  product=default`（DEVECO_SDK_HOME 须显式注入，shell 不继承用户级变量；
  SignHap 无签名配置跳过属预期——模拟器装机免签名，真机才需调试 Profile）；
  模拟器运行前置 Hyper-V（Windows 特性，启用后需重启）
- 协议联调冒烟：本机起 macOS 端 + 手机 LocalSend 发/收各一次

## Commit 规范

`<type>(<scope>): <中文描述>`——type=`feat|fix|docs|refactor|test|chore`，
scope=`macos|windows|hmos|shared|docs`，中文描述写最终结论；Bug 修复写具体问题
与根因；禁过程叙事。

## Bug 修复纪律

修改前追踪完整执行路径，先定位根因再动手，不修症状；根因假设列证据
（`file:line`）；优先小范围精准修复；读取条件分支的所有分支。

## 文档纪律

开发过程中不写不改文档（文档是收口产物）；例外两件：设计稿与实施计划
（superpowers specs/plans，开工前置物）随流程本身产出。过程产物（台账/
验证记录）不入库。

## 命名纪律

产品与组件命名遵循 [docs/NAMING.md](docs/NAMING.md)：品牌层 AirLane，组件用
航空系隐喻，动作词与技术语义保持直白。新命名先入宪章再用。

## ai-spec 领域知识

[ai-spec/protocol.md](ai-spec/protocol.md)：LocalSend v2.2 协议核实要点——
实现任何协议面（发现/传输/证书）前必读。

## BOSS 质量原则

不计成本，尽可能完美——不为省 token/工时降低测试与验收完备性；范围裁剪
不静默降级，显式列决策点提请拍板。
