# 业内拖拽做法调研报告（WinUI 3 / UAC 关闭环境）

调研日期：2026-12-17。方法：只读审查本仓现状与 git 演进史＋联网查证 Microsoft Learn、
microsoft-ui-xaml / WindowsAppSDK / terminal / Files / LocalSend / ShareX / Collapse /
Chromium / Qt / dotnet 一手来源。配套已知限制文档：[drag-drop-uac-limitation.md](drag-drop-uac-limitation.md)。

## 0. 总览结论

1. **EnableLUA=0 下 XAML 拖拽失效是 OS/框架层缺陷，至今未修**（WASDK 2.5.1 仍复现）。
   根因社区逆向：系统 broker `DataExchangeHost.exe` 的 `CDragDropBroker::GetOLETarget`
   对完整性级别 > High 阈值一律 `E_ACCESSDENIED`，未考虑 UAC 关闭情形；Terminal 团队
   内部确认「OS 在 EnableLUA=0 时直接禁用 XAML drag/drop」（MSFT:35616520）。
2. **业内在 UAC 关闭/提权环境仍能拖入的应用全部走 Win32 原生面**：OLE `RegisterDragDrop`
   （LocalSend/ShareX/Electron/Qt/WPF/WinForms）或 `WM_DROPFILES`/`DragAcceptFiles`
   （Win11 记事本、Collapse Launcher）。**WinUI 3 已发布先例＝Collapse Launcher：
   主 HWND `DragAcceptFiles`＋`ChangeWindowMessageFilterEx`＋WndProc subclass 收
   `WM_DROPFILES`**（PR #894，2026-08 合并随稳定版发布）。
3. **无主流应用用「兄弟/helper 进程承载 drop target」先例**。业内对提权/UAC-off 口径
   二选一：原生 Win32 面，或检测提权→禁用+明示限制（Files/Terminal）。
4. **推荐路线 A**：UAC 关闭时启用 `WM_DROPFILES` 原生兜底（Collapse/记事本同款），
   XAML 面保持 UAC 正常主路；路线 B（现状限制+引导）为业内合格底线；进程内 OLE 直挂
   与 helper 进程均不推荐（本仓已实证崩溃链/维护面）。

## 1. 官方推荐与限制

- 官方唯一推荐面＝XAML `AllowDrop`＋`DragEnter/DragOver/Drop`＋`GetStorageItemsAsync`；
  整窗接收需非 null 背景；`DragOver` 设 `AcceptedOperation`；**先设 effect 再访问
  StorageItems（await 会让 drag 事件先行结束，#8108 by-design）**。
- 官方明示**提权进程不支持 drag/drop**（MikeHillberg，#7690 comment-1296558843）。
- unpackaged 无专属拖拽限制；真实坑在异步时序与 DataExchangeHost 依赖。
- 文档：https://learn.microsoft.com/en-us/windows/apps/develop/data/drag-and-drop

## 2. #10119 / #8940 现状

- #10119 以「重复 #8108」关闭但 EnableLUA=0 根因无人认领；2026-09 报告 WASDK 2.5.1 仍复现；
  原报告者验证唯一有效 workaround＝EnableLUA=1＋重启。
- #8940 仍 open：DispatcherQueue 回调逃逸异常托管层接不住、进程直接结束；**原生 AV 是
  SEH，托管 catch 不可能接住**＝进程内 OLE「崩即全崩」的结构性原因。
- 升级 WASDK 2.x / 改 manifest(asInvoker) **均不解决** LUA=0（2.x release notes 无相关修复；
  LUA=0 全会话 High IL 无中 IL 可降）。
- 证据：https://github.com/microsoft/microsoft-ui-xaml/issues/10119 、/8940 、/8108 、/9296 ；
  https://github.com/microsoft/terminal/issues/11668 、/6661 ；
  https://github.com/NyaMisty/PunchDataExchangeHost （根因逆向，仅证据非方案）。

## 3. 业内机制对照

| 应用 | 框架 | 机制 | LUA=0 |
|---|---|---|---|
| LocalSend | Flutter | desktop_drop＝裸 OLE RegisterDragDrop | 工作 |
| ShareX | Avalonia/WinForms | OLE 封装 | 工作 |
| Electron/VS Code | Chromium | 自持 OLE DropTargetWin | 工作 |
| Qt/WPF/WinForms | 各自 | OLE 封装 | 工作 |
| Win11 记事本 | WinUI 3 | **WM_DROPFILES＋DragQueryFile**（社区逆向） | 工作 |
| Collapse Launcher | WinUI 3 提权 | **DragAcceptFiles＋消息过滤＋subclass WM_DROPFILES**（PR#894 已发布） | 工作 |
| Files App | WinUI 3 | XAML；检测提权→禁用+提示（PR#15795） | 失效→引导 |
| Windows Terminal | XAML islands | XAML；提权禁用 tab 重排+替代操作 | 失效→接受限制 |

`WM_DROPFILES` 只支持真实文件路径（HDROP），不支持虚拟文件/无 DragOver 协商/无拖拽影像；
对 AirLane「拖本地文件/文件夹进窗发送」语义足够。

## 4. 进程内 OLE 挂 WinUI HWND 已知坑（本仓逐条踩遍）

子 HWND hit-test 仲裁（DesktopChildSiteBridge 吞 targeting）／与 XAML 自注册冲突
（DRAGDROP_E_ALREADYREGISTERED）／STA＋OleInitialize（MTA 致 RPC_E_CHANGED_MODE）／
PreserveSig＋STGMEDIUM 字段序（缺则签名错位毁栈 c0000409）／CCW 生命周期 re-render
churn（拖拽活跃期 Revoke 释放活跃 CCW→原生 AV→#8940 进程级死亡）／需 IDropTargetHelper
拖拽影像。社区无干净官方样本；windows-rs #4537 显示微软 reactor 团队亦需多层协调。

## 5. helper 进程隔离无业内先例

未检索到主流应用采用兄弟进程持 drop target＋IPC 回传。微软官方 broker 指南方向相反
（UI 保持中 IL、特权活给提权兄弟），且 LUA=0 无中 IL 会话可用，不构成解法。
本仓 DropHelper 五连修（STA→EntryPoint→双管生命周期→断管退避→gate）实证维护面过重。

## 6. UAC-off 普遍性与业内口径

无权威占比；属少数但真实持续场景（企业 GPO/内网/遗留兼容，用户常无法自行开启）。
业内口径三分：原生面照常支持（多数非 XAML）／检测禁用+引导（Files/Terminal）／靠机制天然免疫
（LocalSend 等）。对 AirLane 企业内网目标用户，「引导开 UAC」不可行；「禁用+引导+替代入口」
是业内合格口径，「原生面兜底」是超出业内平均的加分项。

## 7. 可行路线

- **路线 A（推荐）**：UAC-off 时 `WM_DROPFILES` 原生兜底（Collapse/记事本同款）：
  `DragAcceptFiles`＋`ChangeWindowMessageFilterEx(WM_DROPFILES/WM_COPYDATA/WM_COPYGLOBALDATA)`
  ＋subclass 收 `WM_DROPFILES`→`DragQueryFile`→现有 `AddDroppedItemsAsync` 同入口；
  退出还原。悬停高亮可选（Collapse 50ms 轮询同款）。约 200-400 行、1-3 人日、低风险
  （无 COM 回调/CCW/STA；错误最多丢一次 drop 不进程级崩）；顺带覆盖「UAC 开启但应用提权」。
  限制：仅真实路径、无虚拟文件/协商/影像；落点区域自管（DPI 感知）；drop 路径按不可信输入校验。
- **路线 B（底线）**：维持现状 XAML 面＋已知限制＋引导＋替代入口（Files/Terminal 同款），
  工作量 0；代价 LUA=0 用户失去拖拽核心交互。
- **路线 C（不推荐）**：进程内 OLE 直挂——本仓已踩遍崩溃链，#8940 决定原生失误即进程级死亡。
- **路线 D（不推荐）**：恢复 DropHelper——无先例、维护面已实证过重。
- **不要**把升级 WASDK 2.x / 改 manifest 列候选（证据表明不解决）。

## 附：关键证据索引

- 官方：learn.microsoft.com/windows/apps/develop/data/drag-and-drop；win_cert 9.2 UAC 指南；
  WASDK 1.7/2.0 release notes
- 上游：microsoft-ui-xaml #10119/#8108/#9296/#8940/#10447/#7690/#10713/#8489；
  WindowsAppSDK #253/#7017；terminal #7754/#11668/#6661、pull/20050（未合并）；
  windows-rs #4537、pull/4540
- 应用：Files PR#15795、issues/14498；Collapse PR#894、WindowUtility.cs；
  localsend pubspec＋flutter-plugins desktop_drop_plugin.cpp；ShareX DragDropUploadWindow；
  Avalonia OleDropTarget.cs；chromium drop_target_win.cc；qtbase qwindowsdrag.cpp；
  dotnet/wpf DragDrop.cs；dotnet/winforms Control.cs＋OLE/DropTarget.cs；
  NyaMisty/PunchDataExchangeHost（仅证据）
- 本仓锚点：docs/drag-drop-uac-limitation.md、UacPolicy.cs、AppShell.cs、SendItemsCard.cs；
  git 3964d02/b0e99ca/964b6f1/f096ff8/4b38cd5/e17cddc 及当前回退

置信度：官方口径/各框架机制一手核实（高）；记事本 WM_DROPFILES 社区逆向（中，两处独立+实测背书）；
OLE 在 LUA=0 正常基于机制推断+无缺陷报告（中高）；UAC-off 占比定性（中）。
