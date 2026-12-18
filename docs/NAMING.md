# 命名宪章 — AirLane 品牌与航空系

产品名 **AirLane**：Air + Lane，Lane 又暗藏 LAN（局域网），一语三关；中文语境
可称「空航」。只作品牌层——产品名、仓名、文档标题、App 显示名。组件与角色
用航空系隐喻，**结构换航空、动作保持直白**：发送、接收、取消、配对等动作词
与技术语义不用隐喻，保证一眼看懂。

## 组件命名映射

| 面 | 航空系定名 | 技术标识（代码/目录/API 用） |
|---|---|---|
| 设备发现层（UDP 组播） | 塔台 | `tower`（模块）/ `discover`（动作） |
| 组播 announce 消息 | 信标 | `announce` |
| 设备注册（POST /register） | 航班报备 | `register` |
| HTTP 服务层 | 航站楼 | `terminal`（模块）/ `server` |
| 一次传输会话 | 航班 | `session` / `flight`（UI 显示） |
| 文件传输 | 摆渡 | `transfer` |
| 传输历史 | 航班日志 | `history` |
| 接收确认 / PIN 验证 | 落地许可 | `approval` / `pin` |
| 设备身份（证书+指纹） | 航空执照 | `identity` / `fingerprint` |
| 菜单栏常驻入口 | 塔台信标位 | `MenuBarExtra` |
| 主窗口（历史/设置） | 航站楼大厅 | `MainWindow` |
| 剪贴板/文本互传 | 空邮 | `clipboard` |

## 使用规则

1. **品牌层**（README 标题、App 名称、文档封面）：用「AirLane」
2. **代码层**：一律用技术标识（英文直白），隐喻只出现在文档与 UI 文案
3. **动作词零隐喻**：发送/接收/取消/重试/暂停保持直白
4. 新命名先入本宪章再用，禁止临时代号入库

## 技术命名登记（非组件级）

端口域函数/属性/常量与消息键等非组件级命名在此登记（组件级见上表）：

| 命名 | 类型 | 语义 |
|---|---|---|
| `V2Constants.DiscoveryPort` | 协议常量（internal） | LocalSend v2 组播发现固定端口 53317（组播收/发绑定与目标单源） |
| `LocalSendNode.EffectivePort` | 公共属性 | 运行时实际监听 TCP 端口（Running 态非空；意图口 `LocalSendOptions.Port` 的运行时对偶） |
| `AppRuntimeState.AppliedPort` | runtime 快照字段 | 本会话启动时的用户意图口快照（`AppliedMulticastGroup` 同族，needsRestart 判据用） |
| `CandidateListenPorts(options)` | 函数（internal） | TCP 监听备选候选序列（默认口四段链/显式口单候选——Mac `candidateListenPorts` 对偶命名） |
| `CandidateProbePorts(options)` | 函数（internal） | 对端子网探测候选口序（Mac `candidateProbePorts` 对偶命名） |
| `CoreText.PortUnavailableCandidates` | Core 消息条目 | TCP 备选链全耗尽终态消息（候选链清单＋处置指引） |
| `SettingsServerRunningPort` / `SettingsServerRunningPortAlternate` | resw 键 | 设置页服务器状态行实际口展示（备选生效时 Alternate 区分标注） |
| `NetworkStartFailedGuidance` | resw 键 | 启动失败 InfoBar 处置指引（关占用进程/重启/防火墙规则，含 Defender 首次监听授权弹窗属预期说明） |
| `DragDropUacOffGuidance` | resw 键 | UAC 关闭环境拖拽已知限制的应用内引导（发送页顶部/设置页发送节 Warning InfoBar，docs/drag-drop-uac-limitation.md） |
