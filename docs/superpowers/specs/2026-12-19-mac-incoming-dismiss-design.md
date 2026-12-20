# Mac 传输进度紧凑 HUD 胶囊设计（IL4CYC × IL4AMR 3.1 联动）

日期：2026-12-19 ｜ 状态：v6 定稿（v5 复审 2P1/3P2 文书矛盾回写闭环）
归属：Mac 域 ｜ 1.1.0 批（IL4CYC 主件 + IL4AMR 3.1 联动）

## 1. 意图（BOSS 四轮澄清后定准）

①「接收窗常驻关不掉」→②实测点击能隐藏、传输不断→③痛点=「不知道能点」
（可发现性）→④「大卡片笨重，要 Mac 原生好看形态」→**拍板紧凑 HUD 胶囊**。
Mac 接收/发送纯进度呈现改紧凑 HUD（音量 HUD 式小胶囊），不常驻、可点
收起、可发现。

## 2. 现状根因（代码+BOSS 实测+两轮评审证实）

- 点击隐藏**部分工作**：mouseDown（DropZoneWindow.swift:190-196）仅外围
  衬垫区触发；**hit-test 盲区**——contentBox 内子视图（progressBar/
  iconView/statusLabel）默认 mouseDown 静默吞事件，点窗主视觉区无响应
  （v1 评审代码证实）→用户「不知道能点/点了没反应」
- **setProgress 不 re-show**（:481-494/:670-672 无窗口可见性操作）——
  re-show 假设证伪（BOSS 实测+评审互证）；终态 showSuccess/showError
  （:4371/:4406）re-show 系设计意图（完成提示保留）非缺陷
- 现大卡片 360×300（windowSize :5，contentBox 240×180）笨重
- 菜单进度行含全方向（activeTransfers :100-110，不依赖 isPerformingDrop）

## 3. 设计

### 3.1 TransferHUDWindow 组件

- 形态：非激活 NSPanel（先例 DropZoneWindow.swift:686-700
  [.borderless,.nonactivatingPanel,.hudWindow]+.floating），约 280×72；
  一行=方向图标+百分比+细进度条+状态短文
- 材质：NSVisualEffectView .hudWindow（先例 DropZoneContentView :228-230）
  +深色切换（AirLaneSettingsWindowController.swift:713-720 先例）；
  **跟随 AirLaneVisualEffectsPreference**（:21-27 x86_64 智能默认关/用户
  可关→关态纯色退化）
- 锚定：复用 dropZone 锚定/clamp 几何链（**DropZoneWindow.swift:792-867**
  抽公共件：clampWindowOrigin :792/锚定 :851-867），菜单栏下
- **点击热区=全胶囊**（避 hit-test 盲区）：胶囊级 hitTest 返回 self 或
  透明覆盖层接收点击，子视图不吞事件；**终态（✓/错误）自隐期内点击=
  立即收起**（定案）
- 可发现：进行中胶囊底/tooltip「点击收起 · 传输继续」；**终态自隐期切换
  「点击关闭」**（传输已结束，「传输继续」失实）；本地化入表

### 3.2 行为（不常驻+可收起+分口径）

- **接收 grace 独立路径**（I1，不复用发送 8 秒批次件 :3756-3781）：
  ①计时起点=showIncomingTransferStarted；②生命周期=终态/新会话取消、
  每会话一个；③**终态恒 re-show**（与收起态无关，:4371/:4406 保留）；
  ④收起/grace 按会话；重写 :3762-3772 注释与守卫口径
- **点击收起分口径**（I2）：接收=hide+updateMenu（**不置
  isRequestingInBackground**——该位驱动「Waiting for phone」发送等待行
  StatusMenuController.swift:566-569，接收置位会出错行）；发送=维持现
  onClickDuringTransfer 语义（hide+refreshActivity+updateMenu）
- 进度刷新：两条接收链均迁 HUD（runtimeEvents 桥 :2649-2651 +
  transferServer.setOnProgress 直回调 :4339-4343）；hide 后只更新菜单行
- **预览期 HUD 抑制**（M4）：isPreviewActive||isAcceptingDragSession 期间
  HUD show 延后到预览收尾（防两浮窗同锚重叠）
- 收尾：成功 ✓ 1.2s/部分/全败 3s 自隐+既有通知保留

### 3.3 拖放形态切换（C1 时序定案）

- 预览期仍大窗（drag preview 零变化）；**落放切 HUD 时序**：切换点=
  didPerformDrop 入口（drag session 已 AppKit 收尾/鼠标释放）显式
  `dropView.cancelDragSession()` 清接受态再 hide（否则 hide 被
  :1001-1004 isAcceptingDragSession 守卫 BLOCKED）
- **dropZone 残留状态合同（确定性清单）**：cancelDragSession 只清
  isAcceptingDragSession；**保留位=isPerformingDrop+transferDirection**
  （hide completion :1031 的 !isPerformingDrop 复位判断、终态 re-show
  守卫均依赖）直到批次收尾由 HUD 接管
- **方向守卫三类定处置**：①接收分支（:3772/3879/4369/4404 的 receiving
  比较）读位对象迁 presenter、载体换 HUD（不恒 false——合同保留
  transferDirection）；②发送分支（:3836/3962/3995/4051 的 .sending
  守卫）**明确不动**；③删「恒 false 死代码需清」与「评估」两矛盾表述
- 重入拒绝反馈（M5）：对齐 IL4AMR④「已在发送中」通知（现仅日志 :3697）
- Requesting 相位文案（:3738）迁 HUD 状态短文；菜单批次初始文案直发
  （IL4AMR 已定）——两入口 HUD 初始文案口径对齐

### 3.4 工作量口径与分支依赖（I3/I4 修正）

- **非「仅换载体」**：=presenter 抽件（IL4AMR 3.1，现代码直锁 dropZone
  无 presenter）+**接收呈现链迁 HUD（IL4CYC 补件）**+方向守卫三类迁移
  （接收分支读位迁 presenter 载体换 HUD/发送分支不动/见 3.3 清单）
- 接收接线面明列：:2650/3361-3367/4341/4369-4375/4404-4412+两条进度链
- **分支依赖**：IL4AMR 3.1 presenter 抽件**先**→IL4CYC HUD **后**，同
  Mac 批分支串行（feature/mac-incoming-dismiss 自含 presenter 的基线拉
  或两件同分支串行合入）；IL4AMR 3.1-联动节为随件回写产物

## 4. 连带面与回归

- 拖放预览/落放判定零变化（切换点清接受态后）；并发单槽拒绝语义载体无关
- dismiss 期间拖放被拒=既有 prepareForDragPreview 守卫（:663）预期行为
  （不新增问题；提示「接收进行中拖放暂不可用」列后续不在本件）
- hide() 接收不 reset 守卫（:1031）=期望行为注明
- 发送侧/收尾三态/通知零变化

## 5. 测试计划（补 M8 六缺口+hit-test）

- 切换点竞态：落放→HUD 替换/接受态清理/预览回归
- 接收 grace 生命周期/新会话 re-show/收起后终态恒 re-show
- 特效关态（x86_64 默认关）HUD 纯色退化
- 预览期 HUD 抑制（M4）/拖放重入拒绝感知（M5）
- hit-test 热区：点胶囊任意区（含进度条/图标）触发收起；终态期点击立即隐
- 取消路径回归：:3836 发送取消分支（方向不匹配走日志、不覆盖接收呈现）
  接收迁 HUD 后零变化
- 活体：接收/发送 HUD 呈现→grace 隐→菜单行→点击收起传输继续→收尾
- 本地化/多语言长度/浅深目视

## 6. 实施边界

Mac 批分支串行（IL4AMR 3.1→IL4CYC）；新 TransferHUDWindow.swift+
main.swift（presenter 驱动/接收链迁 HUD/切换时序/grace 独立/分口径收起/
方向守卫三类迁移）+本地化键+IL4AMR 联动节。不做：拖放预览大窗改形/传输层/
**接收呈现链之外的 isPerformingDrop 消费面**（:3836 发送取消分支、hide
completion 复位判断等不动）/Win 域/弃选形态。

## 7. 评审处置记录（2026-12-19，v4 评审 1C/4I/8M 全采纳）

| 项 | 处置 |
|---|---|
| C1 落放切 HUD 被接受态守卫拦死 | 采纳→3.3 切换时序 cancelDragSession+状态合同保留定案 |
| I1 接收 grace 复用发送件不可行 | 采纳→3.2 独立路径四件事 |
| I2 收起置位不实+接收错行 | 采纳→3.2 分口径（接收不置 isRequestingInBackground） |
| I3 presenter 不存在+接收链不在抽件范围 | 采纳→3.4 工作量口径+接收接线面明列 |
| I4 分支依赖 | 采纳→3.4 串行依赖 |
| M1-M8 | 全采纳→材质先例/尺寸 360×300/两进度链/预览抑制/重入反馈/终态点击/Requesting 文案/测试六缺口 |
| v1 增量 hit-test 盲区 | 并入→2/3.1 全胶囊热区 |
| v5 复审 P1-1 状态合同与死代码表述互斥 | 采纳→3.3 确定性清单+方向守卫三类+删矛盾表述 |
| v5 复审 P1-2 §6 把主件列禁区 | 采纳→6 改「接收呈现链之外的消费面」 |
| v5 复审 P2-1 锚定行号失准 | 采纳→3.1 DropZoneWindow.swift:792-867 |
| v5 复审 P2-2 终态提示失实 | 采纳→3.1 终态切「点击关闭」 |
| v5 复审 P2-3 缺取消回归 | 采纳→5 补 :3836 回归 |
