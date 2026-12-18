# M2-0.2b 功能对齐设计（四项中高复杂度批，长线开发模式）

## 意图

0.2b 批：四项功能双端语义对齐（Windows 补剪贴板持续同步/截图监视；
macOS 补 Web 分享双页/QR 码）。M2 第二小批，完成后升 0.2.0。

**执行模式（BOSS 2026-12-09 定档）**：长线开发——两大包并行、施工
会话自主连续推进、阶段回执（2–3 次/包）、协调席阶段验收；设计稿
评审已完成在途修正（本版含全部修正批裁定）。

## 四项设计（参照移植，对齐哲学同 0.2a）

### 1. 剪贴板持续同步（Windows 补，参照 macOS）

- 参照：`macos/Sources/AirLane/Service/ClipboardService.swift`（监听）+
  `ClipboardSender.swift`（发送）+ 设置页自动化开关区
- Windows 实现：Clipboard 内容变化监听 → 文本自动发送；设置 Send 区
  开关+目标设备
- **发送目标约束（评审 I2）**：文本=当前选中多组（无 trusted 限定），
  参照 main.swift:2820-2843 语义
- **接收回写+回环抑制（评审 I1，核心防御）**：对端 clipboard.txt 到
  达 → 写回 Windows 剪贴板 → **本次变化不触发再发送**（对应 macOS
  `suppressedChangeCounts` + `deliveryGate` 机制）——A↔B 双向开同步
  不回环
- M2 仅文本（图片归截图同步语义，见第 2 项）

### 2. 截图监视发送（Windows 补，参照 macOS）

- 参照：`macos/Sources/AirLane/Service/ScreenshotWatcher.swift`（截图
  目录监听）+ `ClipboardService.swift`（图片剪贴板监听）+ main.swift
  截图自动化段
- **参照纪律（评审 I3 修正，BOSS 2026-12-09 拍板）**：#10 已收窄为仅
  campus 砍除（commit 149c741），截图侧 macOS 文件未被触碰，Windows
  侧可直接读工作树现状；唯 main.swift 因 campus 清理行号漂移，本文
  行号锚点为 149c741 工作树核实值
- **发送目标约束（评审 I2）**：截图=单设备且必须 trusted，broadcast
  拒发（参照 main.swift:2890-2901）
- Windows 实现：截图探测（选型报备：目录监听/剪贴板截图格式探测）→
  截图文件自动发送；图片剪贴板监听为同轨可选项（与截图共用开关语
  义，参照 macOS 工作树现状，实现与否报备裁定）；设置自动化区开关
- **验收口径（评审 I3-c 修正，BOSS 2026-12-09 拍板）**：macOS 截图
  监视保留（#10 仅砍 campus），Windows 补齐后截图监视**双端对齐
  成立**，原「单端能力/不对齐子项」口径作废

### 3. Web 分享双页（macOS 补，参照 Windows）

- **底座裁定（评审 C1 修正）**：PlainHTTPCompatServer 是协议降级通道
  （HTTPS 健康时不监听明文、仅路由协议 API、单请求即关）——**不可
  直接作 Web 分享底座**。可复用：BSD socket 骨架+HTTP 解析模式；须
  新写：HTML 页面生成/下载路由/浏览器会话管理
- **端口裁定**：Web 分享用独立新端口（固定 53319，NetworkPorts 常量；
  自用单用户+对齐 Windows 固定端口行为，不设配置面）——避免与
  HTTPS 主传输（53318）共存复杂度；服务独立超时策略（浏览器下载
  长连接，不用 compat 的单请求即关与 120 秒超时）
- **协议面参照（评审 I5，四件 585 行）**：`windows/src/LocalSendDotNet.
  Core/WebShare/` 的 WebShareService.cs（会话/PIN 尝试锁定/自动接受）
  + WebShareHtml.cs（页面生成规格）+ WebShareUserAgent.cs（浏览器 UA
  探测）+ Public/WebShare.cs——macOS 补齐须语义对等移植或重写
- UI 参照：`windows/src/AirLane.App/Pages/Web/WebSharePage.cs`
  （WebShareMode 双模式复用，无独立 WebReceive 文件）
- macOS 实现：设置/菜单 Web 分享入口 → 分享模式生成 `http://<ip>:
  <53319>` 链接与页面；接收模式浏览其他设备分享页（浏览器上传）；
  QR 为链接入口（第 4 项）

### 4. QR 码（macOS 补，参照 Windows 用途）

- 参照用途：Windows QrCodeCanvas 仅用于 WebShareQrDialog（Web 分享
  链接二维码）——macOS 对齐此用途（Web 分享链接 QR 展示面板）
- macOS 实现：CoreImage CIQRCodeGenerator（系统原生零依赖）；纠错级
  M/尺寸 256 起步（实施可调报备）
- 注（评审 M1/M3）：Windows 为 QrCodeGenerator 库+Win2D 圆角渲染；
  macOS 用方形原生渲染即可（视觉差异记录，不对齐子项）；「设备详情
  显示自身二维码」为超出参照的自加项——不做

## 非目标

- 剪贴板图片同步（图片归截图同步语义，Windows 侧可选同轨报备）
- QR 圆角视觉对齐（记录差异）
- 版本号变更（M2 全完由协调席统一升 0.2.0）

## 验收标准（评审 I6 细化）

1. **场景实测**（编号可逐条勾选）：
   - 剪贴板：①A 复制→B 粘贴即达 ②接收回写不回环（双向开同步 5 分钟
     无风暴）③无目标时静默
   - 截图：④截图→trusted 单设备自动发送 ⑤broadcast 拒发
   - Web：⑥分享链接浏览器打开下载 ⑦PIN+自动接受语义 ⑧接收模式
     浏览器上传
   - QR：⑨扫码即达分享页
2. macOS：`swift build`+SelfTests 绿+新功能自测 case；#10 收窄为仅
   campus 砍除——campus 在 Tests 无引用，六 SelfTests 数量不变（已逐
   套确认 10/2/13/8 断言/4/3，全绿）
3. Windows：`dotnet build` 零 error+`dotnet test` 基线不低于
   `[TestMethod]` 合计展开后口径+新增功能测试
4. 并行纪律附检：#10 campus 砍除后 macOS 侧 grep 零残留（已达成，
   commit 149c741 复核）
5. 四项在 issue #5 与本文档双落档，实测记录回写 #5

## 留给实施计划核实

- Windows ClipboardMonitor 的 API 选型（Clipboard.ContentChanged vs
  轮询）与前后台行为
- 截图探测选型（目录监听 vs 剪贴板截图格式探测）+图片监听可选同轨
- Web 分享服务实现骨架（复用 BSD socket 模式的程度）+
  CIQRCodeGenerator 参数
