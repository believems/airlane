# 拖拽发送与 UAC 的已知限制

AirLane Windows 端的拖拽发送（把文件/文件夹拖到应用窗、发送卡或托盘
flyout 上）在 **UAC 开启**环境走 WinUI XAML drag-drop 管线
（`AllowDrop`/`OnDrag*`）；在 **UAC 关闭（注册表 `EnableLUA=0`）** 环境
该管线失效（上游 microsoft-ui-xaml #10119，OS/框架层缺陷至今未修），
改走 **`WM_DROPFILES` 原生消息兜底**（业内已发布先例：Collapse Launcher
PR#894、Win11 记事本同款；调研见
[drag-drop-industry-research.md](drag-drop-industry-research.md)）。

## 影响面

| 环境 | 拖拽发送 | 机制 |
|---|---|---|
| UAC 开启（Windows 默认；`EnableLUA` 缺失视为开启） | 正常可用 | XAML `OnDrag*` 主路 |
| UAC 关闭（`EnableLUA=0`） | 可用（真实文件/文件夹路径） | `WM_DROPFILES` 原生兜底 |
| UAC 开启但应用被提权 | 可用（真实路径） | 同 `WM_DROPFILES` 兜底口径 |

其余发送/接收能力（含托盘 flyout 的点击发送）在各环境均正常。

## UAC 关闭 / 提权环境的兜底限制

`WM_DROPFILES` 为 shell 直投消息面，与 XAML/OLE 全功能面相比：

- **仅真实文件/文件夹路径**（HDROP）；不支持虚拟文件（Outlook 附件/
  压缩包内未落盘内容等 `CFSTR_FILEDESCRIPTOR` 源）；
- 无 DragEnter/Leave/Over 效果协商、无系统拖拽影像、无悬停高亮；
- 托盘 flyout 上 drop 统一入**主窗发送列表**并导航（无逐设备行协商）；
- 落点须在目标客户区内（DPI 感知判定），界外 drop 拒收。

## 可用替代（任何环境）

- **发送页选择按钮**：文件 / 文件夹 / 文本 / 剪贴板四个选择入口；
- **命令行发送**：`AirLane send` CLI（见 README 命令行章节）；
- **托盘 flyout**：点选设备行发送待发列表。

应用内引导：发送页顶部与设置页「发送」节各有一条 Warning InfoBar
（`DragDropUacOffGuidance`，六语），UAC 关闭时常驻说明原生通道与上述限制。

## 设计口径

- 两面按 `UacPolicy`（`EnableLUA` 只读判据）互斥：UAC 开启→XAML 面；
  UAC 关闭/提权→`WM_DROPFILES` 面（`DragAcceptFiles`＋
  `ChangeWindowMessageFilterEx`＋WndProc subclass＋`DragQueryFile`→
  现有入列表入口）；退出配对还原。
- 曾尝试并撤除的路线：进程内 OLE `RegisterDragDrop` 直挂 WinUI HWND
  （WinUI/OLE 交互崩溃链，#8940 决定原生失误即进程级死亡）、独立
  `AirLane.DropHelper` 兄弟进程承载 OLE（无业内先例、维护面过重）。
  演进与崩溃修复记录见 git 历史；路线评估见调研报告 §7。
