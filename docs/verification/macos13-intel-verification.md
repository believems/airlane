# AirLane macOS 13（Intel）实机验证单

供 BOSS 携包在 Intel Mac（macOS 13，老M 的机器）上执行。目标：实证 universal 产物（x86_64 切片）在
macOS 13 Intel 实机上可启动、设置窗降级行为可用、互传可用。本单由小M 预写
（2026-12-11，本机 ARM Mac 门禁全绿后），实机结论以回执为准。

产物形态：`AirLane.app` 为 universal x86_64+arm64 胖二进制，声明面
LSMinimumSystemVersion=13.0（源 Info.plist 与二进制内嵌 __TEXT __info_plist 段双一致，
LC_BUILD_VERSION minos=13.0 双 slice 已验）；设置窗 11 处 macOS 14/15+ SwiftUI API
已条件化，13 上走降级形态（见第三节行为预期）。

## 一、前置

1. 产物获取方式：协调席提供的**正式 Apple Development 签名 universal zip**（zip 路径见交付消息）；
   拷到 Intel 机后校验 `lipo -info AirLane.app/Contents/MacOS/AirLane` 应含 x86_64、
   `codesign -dv AirLane.app` 的 Authority 应为 Apple Development 签发。
2. 系统版本回报：执行 `sw_vers` 与 `uname -m`，把输出原文拍照或抄回（期望
   ProductVersion 13.x、架构 x86_64）。
3. 工具链运行时背景：Intel macOS 13 系统 /usr/lib/swift 为 Swift 5.7 时代，本产物由
   Swift 6.4 工具链构建——若报 Swift 运行时符号缺失（dyld Symbol not found），按第四节
   采集口径贴原文，兜底方案（工具链运行时库嵌入 Contents/Frameworks+rpath）已在
   施工席预案中，凭实机结论触发后续笔。

## 二、步骤

### 1. 解压启动

1. 解压 zip 得 `AirLane.app`，放入「应用程序」或任意本地目录。
2. 双击启动；若 Gatekeeper「未知开发者」拦：右键 App →「打开」→ 再「打开」
   （未公证+Apple Development/自签形态预期一次性确认，非阻断）。
3. 预期：菜单栏出现 AirLane 图标（飞机/航线形态），Dock 无常驻图标（菜单栏形态 app），
   进程存活（活动监视器可见 AirLane，或 `pgrep -x AirLane` 有 pid）。
4. 首次启动本机网络授权弹窗点「允许」（LocalSend 发现/传输需要）。

### 2. 设置窗五项降级行为逐项核对

菜单栏图标 → 打开设置窗（或点击 Dock 图标 reopen），逐项核对：

| # | 项 | 预期（macOS 13 降级形态） | 核对法 | 结果 |
|---|---|---|---|---|
| 1 | 下拉联动与选中联动 | 传输页「已发送/已接收」下拉切换后选中行重置到首行；选中行点击/新增行时选中行联动滚动定位正常；键盘/点击在行间移动时焦点随选中行迁移正常 | 切换下拉若干次+增删传输记录+行间移动焦点观察 | ☐ |
| 2 | 焦点环显示 | 传输行预览按钮 Tab/点击聚焦时显示**系统默认焦点环**（14+ 的无焦点环形态在 13 上不可用，显示焦点环属预期） | Tab 在传输行间移动观察 | ☐ |
| 3 | 空格预览快捷键 | 传输行聚焦后按空格**不触发** Quick Look 预览——13 上 onKeyPress 不可用，属预期降级；点击预览按钮/双击等其他预览入口保留可用 | 聚焦行按空格（应无反应）→点击预览按钮（应出预览） | ☐ |
| 4 | 窗口空白区拖拽 | 按住设置窗**空白区域**（卡片间隙/页面留白）可拖动整窗——13 上走 AppKit isMovableByWindowBackground，标题栏拖拽不受影响，按钮/滑块/滚动区点击不受影响 | 空白区按住拖动+控件正常点按 | ☐ |
| 5 | 列表滚动入场动画 | 传输列表/各分区卡片首次出现有淡入+位移动画（13 上由「滚入视口触发」降级为「出现即触发」，时序略早但动画本身完整） | 打开传输页/滚动列表观察 | ☐ |

### 3. 与手机 LocalSend 互传一发一收

1. 手机（LocalSend 客户端）与 Intel Mac 同一局域网。
2. Mac → 手机：菜单栏选手机设备 → 发送任意文件 → 手机收到内容一致。
3. 手机 → Mac：手机向 Mac 发送任意文件 → Mac 收到（默认落接收目录）。本包为 Apple Development
   正式签名，通知**应可出现**；若未出现，如实记录「13 上通知未出」并确认已在该机「系统设置→通知」
   允许 AirLane（以落盘+历史记录为准判定互传本身）。
4. 回执记录：两方向各一发文件名+大小+耗时体感。

### 4. 退出重启

1. 菜单栏图标 → 退出 AirLane。
2. 确认进程消失（`pgrep -x AirLane` 无输出）。
3. 重新双击启动 → 菜单栏图标回归、设置窗可再开。
4. （可选）重启 Mac 一次再启动，观察一致。

## 三、13 降级行为对照说明（供异常时定位）

11 处 API 分叉边界：onChange 双参×6 与 focusEffectDisabled/onKeyPress 为 macOS 14+
分叉；WindowDragGesture+allowsWindowActivationEvents 与 onScrollVisibilityChange 为
macOS 15+ 分叉。14/15+ 系统上行为与既有完全一致；13 上为上表降级形态。若 13 上
出现本表未列的 UI 异常（崩溃/卡死/布局坏），按第四节采集。

## 四、故障采集口径（启动失败/运行崩溃时）

1. **终端直接运行二进制**，贴 dyld/运行时报错原文：
   ```bash
   /path/to/AirLane.app/Contents/MacOS/AirLane
   ```
   报错形如 `dyld[pid]: Symbol not found: ... expected in /usr/lib/swift/libswift...`
   之类的整段原文直接贴回执（这正是判断是否需嵌入工具链运行时库的关键证据）。
2. `sw_vers` 输出原文。
3. 日志路径：`~/Library/Application Support/AirLane/.logs/.airlane.log`
   （崩溃前最后 20 行贴回执；应用打不开时该文件也可能有启动段日志）。
4. 崩溃报告（若有）：`~/Library/Logs/DiagnosticReports/AirLane-*.ips` 最新一份贴
   文件名+首 30 行。

## 五、回执模板

```
【AirLane macOS 13 Intel 实机验证回执】
执行人：BOSS    日期：____
系统：sw_vers 原文＝____    uname -m＝____
产物：zip＝____    lipo -info＝____（应含 x86_64）    codesign Authority＝____

1. 启动：☐过 ☐拦（Gatekeeper 右键打开后 ☐可开 ☐不可开）
   菜单栏图标：☐正常 ☐异常（描述）
   进程存活：☐是 ☐否
2. 设置窗五项：
   ① 下拉联动：☐过 ☐异常____
   ② 焦点环显示：☐过 ☐异常____
   ③ 空格快捷键不可用（预期）：☐符合 ☐不符____；点击预览入口：☐可用 ☐不可用
   ④ 空白区拖拽：☐过 ☐异常____（控件点按是否受影响：☐否 ☐是____）
   ⑤ 入场动画：☐过 ☐异常____
3. 互传：发（Mac→手机）：☐过 文件=____；收（手机→Mac）：☐过 文件=____
4. 退出重启：☐过 ☐异常____
5. dyld/运行时报错（如有）：原文粘贴＝____
6. 结论：☐ 13 实机可用（可转正口径） ☐ 需运行时库嵌入兜底（触发后续笔） ☐ 其他____
```
