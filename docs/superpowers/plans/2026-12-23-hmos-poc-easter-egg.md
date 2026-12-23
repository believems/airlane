# AirLane 鸿蒙开发自检台彩蛋入口实施计划

日期：2026-12-23 ｜ 状态：可派工（设计稿评审-修复闭环全闭合后生成；本计划为施工单源，锚点已对 main@67e70b6 合流实态 re-anchor）
分支：doc/hmos-poc-easter-egg-plan（自 doc/hmos-poc-easter-egg 7689863 拉出）｜ 施工分支：feature/hmos-poc-easter-egg（施工席自 main@67e70b6 拉出）
执行席：鸿蒙施工席小Y（Windows 开发机 + DevEco Studio 26 / HarmonyOS 7 模拟器；任务书自包含交付模式，无法回会话问 BOSS）
派工席位：协调席（本计划为「实施者无法独自做出的决策」集合，非代码转录）

## Header

- **Goal**：设置页「关于」组常驻「开发自检台」入口行删除，改为版本行连点 5 次彩蛋进
  PocDiscovery——乙倒数 Toast（第 3/4 次点弹「再点 N 次进入开发自检台」）+甲每次直进
  （零持久化解锁位）+连点窗口 1000ms（闭区间含等号，超窗本轮作废从 1 重计）。计数演进
  纯函数入 SettingsViewModel.ets 供 host 断言钉死；i18n 键集 375→374（三目录）。
  PocDiscovery 页本体零改动（仅入口路径变化）；macOS/Windows 双端零碰。
- **Architecture**：三层承袭设计稿定案——①判定层：`nextVersionTapCount` +
  `VERSION_TAP_WINDOW_MS`/`VERSION_TAP_TRIGGER` 纯函数与常量落 SettingsViewModel.ets
  （S03/S12 设置域纯函数现役承载，host 单测钉死窗口/边界/防御语义）；②交互层：
  SettingsPage 页面内存态 `@Local versionTapCount`/`lastVersionTapAtMs`（零持久化，
  Constraint 16 口径）+`onVersionRowTap`（Date.now 时间源，第 5 次清零+router.pushUrl，
  第 3/4 次 localeStringFormat 直连 enqueueToast 倒数）；③承载层：`plainRow` @Builder
  扩展可选参 `onTap`（valueRow 带闭包先例同形态，协议行不传参零改动）。超窗主重置机制：
  lastVersionTapAtMs 陈旧→elapsed 超窗→纯函数返 1，Tabs 保留实例残留计数随超窗自然作废。
- **Tech Stack**：ArkTS Stage 模型（API 26 / HarmonyOS 7 唯一基线）、ArkUI 状态管理 V2
  （@ComponentV2/@Local/@Builder）、`router.pushUrl`、`localeStringFormat`（ui/theme/
  LocaleText.ets 命令式取串）、`enqueueToast` FIFO 队列（2.3s 消隐）、hypium host 单测
  （entry/src/test/ LocalUnit）、hvigorw CLI。三方依赖零新增（需引新库停下上报协调席）。
- **Spec 路径**（单源，冲突以 spec 为准）：
  - `docs/superpowers/specs/2026-12-23-hmos-poc-easter-egg-design.md`（本批设计稿单源：
    交互规格/纯函数行为表/i18n 变更/删除面/走查 12 条——本计划全部从该稿派生）
  - `docs/superpowers/plans/2026-12-22-hmos-dark-mode.md`（验证命令 A-D/白名单纪律/
    Global Constraints 形态承袭源）
  - 现势代码 `harmonyos/entry/src/main/ets/`（main@67e70b6 合流实态——Consumes 签名
    事实源，符号名优先、行号辅助，本计划行号均已实态亲核）
  - `docs/NAMING.md`（命名宪章，任务 3 落地）、`ai-spec/protocol.md`（本批零协议面改动）
- **For agentic workers**：REQUIRED SUB-SKILL superpowers:subagent-driven-development
  / executing-plans，Steps checkbox。任务 1（逻辑任务）持 test-driven-development 纪律
  （红绿法：先写失败测试、跑验失败、最小实现、跑验过、commit——顺序不可跳）；任务 2/3
  （UI 任务）验收=构建闸+emulator 走查子集回执；任务 4 收口走查+全批销项。测试形态一律
  hypium `describe/it/expect`；每任务独立 commit，scope 一律 `hmos`。

## Global Constraints（逐行钉值，全部任务的硬边界）

1. **双端零碰**：`macos/`、`windows/` 目录零改动（`git diff main --stat -- macos windows`
   空——销项口径见任务 4）。
2. **保锚零回退**：设置页其余各组（接收门卫/安全/剪贴板/截图/Web/通知/通用）、关于组
   协议行与开源许可行（含 Apache-2.0 开源声明弹窗）交互与呈现零碰；外观组与深色批交付
   面零碰（行序/文案/三档切换零改动——本批仅关于组行删除+版本行点击逻辑，与 mode 供给
   形态无耦合）；PocDiscovery 页本体零改动；`main_pages.json`/`module.json5` 零改动。
3. **Constraint 16 零新持久字段**：彩蛋计数为页面内存态（@Local），不写 preferences/
   RDB/asset，SettingsSnapshot 零新字段，快照零变化。
4. **安全面零碰**：门卫/PIN/指纹/证书链路零改动；彩蛋仅改变自检台进入路径，自检台本体
   的开发验证语义与数据面零变化；任何触及安全钉面的实现即停下上报。
5. **Token 单源**：本批零色值新增（行删除+点击逻辑，视觉面零改动）；不引入任何绕开
   Token.ets 的色值。
6. **零可选链调用惯例**：回调/可空对象判定用显式 `!== undefined`/`!== null` 形态（AppHost
   applyAppearance `snapshot !== null` 同惯例；设计稿 §4 plainRow onTap 判定钉死此口径）；
   `??` 空值合并为仓库现役惯例（`appearance ?? 'system'` 等）不在约束范围。
7. **白名单 git add 纪律**：显式文件清单（每任务 Files），禁 `-A`；commit 前自查本任务
   临时代号 grep 清零。
8. **过程词零残留**：入库代码/注释/commit/文案零过程叙事（批次/原为/改为/曾/临时/占位
   待补零残留），只描述最终形态与设计理由。
9. **零新依赖**：不引任何三方库。
10. **既有交付面改动白名单（本批全部，计划外零改动）**：
    `ui/viewmodel/SettingsViewModel.ets`（常量+纯函数追加）、`entry/src/test/
    SettingsViewModel.test.ets`（断言组追加）、`pages/SettingsPage.ets`（版本行交互+
    入口行删除+头注同步）、`resources/{base,zh_CN,en_US}/element/string.json`（i18n
    双删一增）、`docs/NAMING.md`（8 项新命名入宪+:545 行语义同步）。**零改动硬锚**：
    core/、netstack/、policy/、runtime/、store/、form/、widget/、ui/AppModels.ets、
    ui/AppHost.ets、ui/theme/、ui/components/、entryability/、pages/ 其余 13 页、
    share/、entry/src/test/ 其余 47 文件（List.test.ets 注册链零改动——
    settingsViewModelTest() :89 已注册）。
11. **host 存量断言逐字保锚零回退**：main@67e70b6 实态基线 381 it/48 文件（词边界
    `grep -rEc "\bit\("` 逐文件求和口径，=hvigorw Tests run 数；施工首日跑验记录总数
    回执，收口任务核对 381+新增全绿）。
12. **命名入宪**：新增命名 8 项（设计稿 §7 清单技术标识部分）一次写入 NAMING.md
    （任务 3）；:545 SettingsPage 行语义同步；删除面两键为死键清除不入宪。

## File Structure

```
harmonyos/entry/src/
├── main/
│   ├── ets/
│   │   ├── ui/viewmodel/
│   │   │   └── SettingsViewModel.ets      Modify：VERSION_TAP_WINDOW_MS/VERSION_TAP_TRIGGER
│   │   │                                    常量+nextVersionTapCount 纯函数（trustedPeerViews :43 后追加）
│   │   └── pages/
│   │       └── SettingsPage.ets           Modify：plainRow 可选参 onTap+@Local 连点态+
│   │                                        onVersionRowTap+版本行调用（任务 2）；入口行
│   │                                        整段+前置 Divider 删除+头注同步（任务 3）
│   └── resources/
│       └── {base,zh_CN,en_US}/element/string.json
│                                          Modify：settings_dev_console 槽位换
│                                            settings_dev_console_countdown+删 _desc 键
│                                            （375→374×3）
└── test/
    └── SettingsViewModel.test.ets         Modify：nextVersionTapCount 断言组追加
                                            （既有 describe 内，零新文件零注册改动）
docs/NAMING.md                             Modify：鸿蒙域彩蛋入口命名节（8 项）+SettingsPage 行同步
```

## 任务分解（4 任务按依赖序；每任务一个 commit）

> 逻辑任务（1）通用尾步：① host 单测（验证命令 A）全绿零回退；② 构建闸（验证命令 B）
> 0 错误；③ `git add` 白名单仅本任务 Files（禁 `-A`）；④ commit `feat(hmos): <中文
> 最终形态描述>`。UI 任务（2/3）通用尾步：① 构建闸 0 错误+host 存量单测全绿（回归）；
> ② emulator 装机+走查子集逐项回执（验证命令 C）；③ 涉 i18n 键任务跑验证命令 D；
> ④ 白名单 add；⑤ commit。任务 4 为收口走查与全批销项（预期零代码改动零 commit；走查
> 揭出缺口按白名单修复后 commit `fix(hmos): ...`）。

### 任务 1：连点计数纯函数与常量 + host 断言组（ui/viewmodel 域，TDD 红绿法）

Files:
- Modify: `harmonyos/entry/src/main/ets/ui/viewmodel/SettingsViewModel.ets`
- Modify: `harmonyos/entry/src/test/SettingsViewModel.test.ets`

Interfaces:
- Produces（设计稿 §4 代码块单源，落 SettingsViewModel.ets :43 `trustedPeerViews`
  函数后、:45 `@ObservedV2 class SettingsViewModel` 前）:
  ```ts
  /** 版本行连点窗口（相邻间隔 ≤ 此值计同轮，ms）。 */
  export const VERSION_TAP_WINDOW_MS: number = 1000;
  /** 版本行连点触发次数（第 5 次进入开发自检台）。 */
  export const VERSION_TAP_TRIGGER: number = 5;

  /**
   * 版本行连点计数演进：首点/清零态/超窗/防御输入一律返 1（本轮第 1 次）；
   * 窗口内递增；prevCount=4 且窗口内返 5（触发形态，调用方清零并进台）。
   * 调用方契约：versionTapCount 持久值域 {0..4}（5 触发即清零，永不存 5）。
   */
  export function nextVersionTapCount(prevCount: number, elapsedMs: number): number {
    if (prevCount <= 0 || prevCount >= VERSION_TAP_TRIGGER || elapsedMs > VERSION_TAP_WINDOW_MS) {
      return 1;
    }
    return prevCount + 1;
  }
  ```
- Consumes: 现役纯函数先例 `pinInputError`（SettingsViewModel.ets:21）/`trustedPeerViews`
  （:35）；SettingsViewModel.test.ets 既有 import 面（:3）扩展 `nextVersionTapCount`/
  `VERSION_TAP_WINDOW_MS`/`VERSION_TAP_TRIGGER`；List.test.ets 注册链零改动
  （settingsViewModelTest() :89 已注册现役）。

TDD 步骤:
1. [ ] 红：SettingsViewModel.test.ets 既有 `describe('settingsViewModelTest')` 内追加
   断言组（设计稿 §9 单源，it 拆分粒度可并组施工、断言全集不可裁）：
   - `nextVersionTapCount_firstAndClearedToStart`：`nextVersionTapCount(0,0)===1`、
     `nextVersionTapCount(0,999999)===1`（首点/清零态）
   - `nextVersionTapCount_windowChainIncrements`：`(1,100)===2`、`(2,500)===3`、
     `(3,500)===4`（窗口内递增链）
   - `nextVersionTapCount_triggerShape`：`(4,500)===5`、`(4,1000)===5`（触发形态）
   - `nextVersionTapCount_expiredResetsToFirst`：`(1,1001)===1`、`(2,1001)===1`、
     `(3,1001)===1`、`(4,1001)===1`（超窗重置——行为表全行覆盖闭合）
   - `nextVersionTapCount_windowBoundaryInclusive`：`(2,1000)===3`（≤ 语义钉死）
   - `nextVersionTapCount_defensiveInputsClamp`：`(-1,0)===1`、`(5,0)===1`、
     `(99,100)===1`（防御输入归 1）
   - `versionTapConstants_pinned`：`VERSION_TAP_WINDOW_MS===1000`、
     `VERSION_TAP_TRIGGER===5`（常量钉值）
2. [ ] 跑验 A 失败（红——符号未定义编译红即失败态）。
3. [ ] 绿：SettingsViewModel.ets 追加常量+纯函数（零其它改动；头注零触碰）。
4. [ ] 跑验 A 过（381+新增全绿）+构建闸 B 0 错误。
5. [ ] 白名单 add（两文件）+commit `feat(hmos): 版本行连点计数演进纯函数——窗口 1000ms 闭区间含等号与触发 5 次语义 host 断言钉死`

### 任务 2：SettingsPage 版本行彩蛋交互（pages 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/SettingsPage.ets`

Interfaces:
- Produces:
  - `plainRow` 签名扩展（:450）：`plainRow(title: Resource, valueFn: () => string,
    onTap?: () => void)`；Row 尾挂 `.onClick((): void => { if (onTap !== undefined) {
    onTap(); } })`（显式 undefined 判定——Constraint 6；valueRow :345 带 onTap 闭包
    参数现役先例同形态）。协议行消费（:662）不传参零改动；行视觉零变化（现役
    plainRow 无按压反馈态，维持一致）。无障碍微变（协议行标记可操作 no-op）为协调席
    接受档（设计稿 §4 注记），不触发红线。
  - `@Local` 连点态（versionName :44 后插入）：
    `@Local versionTapCount: number = 0;`（值域 {0..4}，注释：连点计数页面内存态
    零持久化）、`@Local lastVersionTapAtMs: number = 0;`（上次点击时刻，0=无）。
  - `private onVersionRowTap(): void`（toast helper :68-70 后插入，设计稿 §4 代码块
    单源）：
    ```ts
    private onVersionRowTap(): void {
      const now: number = Date.now();
      const next: number = nextVersionTapCount(this.versionTapCount, now - this.lastVersionTapAtMs);
      if (next === VERSION_TAP_TRIGGER) {
        this.versionTapCount = 0;
        this.lastVersionTapAtMs = 0;
        router.pushUrl({ url: 'pages/PocDiscovery' });
        return;
      }
      this.versionTapCount = next;
      this.lastVersionTapAtMs = now;
      if (next >= 3) {
        const context: common.UIAbilityContext =
          this.getUIContext().getHostContext() as common.UIAbilityContext;
        this.model.enqueueToast(localeStringFormat(context,
          $r('app.string.settings_dev_console_countdown'), VERSION_TAP_TRIGGER - next));
      }
    }
    ```
    （时间源 Date.now；首次点击 lastVersionTapAtMs=0→elapsed 巨大→超窗分支返 1，
    契约自洽无首点特判；倒数 Toast 不走 `toast(res)` helper——其仅收 Resource，按页内
    localeStringFormat→enqueueToast 直连先例 :171-172。）
  - 版本行调用（:660）加第三参：`this.plainRow($r('app.string.settings_version'),
    (): string => this.versionName, (): void => { this.onVersionRowTap(); })`。
  - import 扩展（:20）：`import { SettingsViewModel, trustedPeerViews,
    nextVersionTapCount, VERSION_TAP_TRIGGER } from '../ui/viewmodel/SettingsViewModel'`
    ——页面消费集两项（VERSION_TAP_WINDOW_MS 页面零消费不 import，避免 unused
    import；常量钉值经任务 1 host 断言单源）。
- Consumes: `router`（SettingsPage.ets:17 既有 import）、`common`（:15 既有）、
  `localeStringFormat`（:27 既有 import 零改动——main 合流实态已在）、
  `enqueueToast` FIFO（AppModels.ets:166-169，2.3s 消隐）、`router.pushUrl
  'pages/PocDiscovery'`（入口行 onClick :699-701 同 URL 现役形态——本任务阶段入口行
  未删，彩蛋与常驻行并存为预期形态，入口行删除在任务 3）。

TDD 步骤（UI 任务——构建闸+emulator 走查）:
1. [ ] 实现（plainRow 扩展+@Local 态+方法+版本行调用+import）。
2. [ ] 构建闸 0 错误+host 单测全绿（381+任务 1 新增零回退）。
3. [ ] emulator 走查子集（设计稿 §9 清单 12 条中本任务可验 11 条：1 连点 5 次进台/
   2 甲循环/3 倒数 Toast 文案与 2.3s 消隐/4 快速连点 FIFO 依次呈现/5 第 5 次进台前无
   Toast/6 超时重置/7 切页签重置（等 >1s 后静默）/9 版本行散点单击无副作用/10 协议行
   无点击响应+开源许可行弹窗回归/11 深浅双形态倒数 Toast/12 语言切换倒数 Toast 文案；
   第 8 条「旧入口行消失」在任务 3——本任务阶段入口行在位属预期）。回执逐条+截图。
4. [ ] 白名单 add（单文件）+commit `feat(hmos): 版本行连点 5 次进开发自检台彩蛋——倒数 Toast 与超窗重置页面内存态（plainRow 可选点击回调扩展）`

### 任务 3：入口行删除 + i18n 双删一增 + NAMING 入宪（pages+resources+docs 域）

Files:
- Modify: `harmonyos/entry/src/main/ets/pages/SettingsPage.ets`
- Modify: `harmonyos/entry/src/main/resources/base/element/string.json`
- Modify: `harmonyos/entry/src/main/resources/zh_CN/element/string.json`
- Modify: `harmonyos/entry/src/main/resources/en_US/element/string.json`
- Modify: `docs/NAMING.md`

Interfaces:
- Produces:
  - SettingsPage：删自检台入口 Row 整段 :670-701（wrench 图标块+`settings_dev_console`
    /`settings_dev_console_desc` 双键文本列+chevron+onClick pushUrl）+其前置 Divider
    :669——开源许可行 :664-668 升为关于组末行（组内 4 行 3 Divider→3 行 2 Divider，
    末行后无分隔线）；头注 :11-12 关于组段同步为彩蛋口径：「/关于（版本/协议版本
    LocalSend v2.2 兼容/开源声明 Apache-2.0+THIRD_PARTY_NOTICES——版本行连点 5 次
    进开发自检台彩蛋入口）」（「开发自检台常驻入口」段替换，开源声明段照基线原样保留）。
  - i18n 三目录（键集 375→374）：`settings_dev_console` 槽位（各目录 :152）条目替换为
    `settings_dev_console_countdown`（放原槽位，关于组域键连续）；删
    `settings_dev_console_desc` 条目（各目录 :156）。值（设计稿 §5 单源）：
    zh_CN `再点 %d 次进入开发自检台`；en_US 与 base `Tap %d more times to open the
    developer test bench`（占位符 %d，localeStringFormat 传 number——zh :57
    `widget_online_count`「在线设备 %d 台」现役参数化键同形态）。
  - NAMING.md：①深色批节（:801-830）后、「## 使用规则」（:832）前新增「鸿蒙域
    彩蛋入口命名（版本行连点进自检台）」节（照深色批节形态——导语+名称/类别/语义
    三列表；鸿蒙域节聚拢）8 项：`nextVersionTapCount`（纯函数）、`VERSION_TAP_WINDOW_MS`/
    `VERSION_TAP_TRIGGER`（常量）、`versionTapCount`/`lastVersionTapAtMs`（SettingsPage
    @Local 字段）、`onVersionRowTap`（SettingsPage 私有方法）、`plainRow` 可选参
    `onTap`（@Builder 签名扩展）、`settings_dev_console_countdown`（i18n 键行——含
    三目录值与 %d 形态注记）；节内另注死键清除行（`settings_dev_console`/
    `settings_dev_console_desc` 随常驻入口行删除清除，非命名）。②:545 SettingsPage 行
    语义同步：「关于组含开发自检台行——开发验证面常驻入口」同步为「版本行连点 5 次
    进开发自检台彩蛋入口」。
- Consumes: 任务 1/2 产物（纯函数+交互）；i18n 键消费面 grep 实证旧双键仅 SettingsPage
  入口行两处（main 态 :683/:686），随行删除成死键一并删除零悬空。

TDD 步骤（UI 任务）:
1. [ ] 实现（删行+删 Divider+头注+i18n 三目录+NAMING）。
2. [ ] 构建闸 0 错误+host 存量单测全绿+验证命令 D 双脚本过（三目录键名集合一致
   374+`$r` 键引用零悬空）。
3. [ ] emulator 走查子集（设计稿 §9 第 8 条+第 10 条回归）：关于组仅版本/协议/开源许可
   三行，无扳手图标行无 chevron，行间分隔线 2 条且末行（开源许可）后无分隔线；开源
   许可行点击弹开源声明弹窗（Apache-2.0 文案）既有行为回归；倒数 Toast 三语言文案
   复核（zh/en 切换）。
4. [ ] 白名单 add（五文件）+commit `feat(hmos): 关于组常驻自检台入口行删除改版本行连点彩蛋单入口——i18n 倒数键替换双死键（键集 374×3）与命名入宪`

### 任务 4：收口走查与全批销项（走查收口）

Files:
- Modify: 按走查发现的缺口（Files 明列——预期零改动）

Interfaces:
- Produces: 全批验收销项（无新接口——emulator 终态走查+grep 销项+对账）。
- Consumes: 任务 1-3 全部产物。

TDD 步骤:
1. [ ] host 单测全绿零回退（main 基线 381+本批新增全数；Tests run 总数回执）+
   构建闸 0 错误。
2. [ ] emulator 端到端走查（设计稿 §9 走查 12 条逐项终态复核——彩蛋七条+入口行消失
   +关于组回归+深浅双形态+语言切换；截图+文字确认逐条回执）。
3. [ ] grep 销项核验（仓库根执行）：三目录键名集合一致 374×3+`$r` 零悬空（命令 D
   双脚本）；旧键零残留（`git grep -rn "settings_dev_console_desc" harmonyos` 零命中+
   `git grep -rnE "settings_dev_console([^_]|$)" harmonyos` 零命中——countdown 新键
   不误伤）；过程词族（批次/原为/改为/曾/临时/占位待补）全仓 ets/资源/commit 清零；
   双端零碰（`git diff main --stat -- macos windows` 空）；`git diff main --stat`
   文件清单对照 File Structure 白名单（计划外零改动）；NAMING 8 项入宪+:545 同步
   在位。
4. [ ] 走查全过即收口回执（预期零代码改动零 commit）；揭出缺口按白名单修复后
   commit `fix(hmos): <缺口与根因>` 并复跑步骤 1-3。

## 验证命令（每任务通用闸——执行席 DevEco 环境跑，承袭深色批口径）

- **A host 单测**（逻辑任务当前可验验收面）：
  ```bash
  cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' test --mode module -p product=default
  ```
  （`entry/src/test/` LocalUnit 形态；DEVECO_SDK_HOME 显式注入；存量基线 381 it/
  48 文件全绿零回退+本批新增全数通过——基线系 main@67e70b6 实态词边界
  `grep -rEc "\bit\("` 逐文件求和实测口径）
- **B 构建闸**：
  ```bash
  cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' assembleHap --mode module -p product=default
  ```
  （SignHap 无签名配置跳过属预期——模拟器装机免签名）
- **C emulator 装机+走查**（UI 任务验收面）：构建闸产物 HAP 经 DevEco Device Manager
  模拟器装机→各任务走查子集/终态 12 条逐项回执（截图+文字确认）；走查结论不含协议面
  判断（模拟器 netstack 平台缺陷承袭深色批 Constraint 11 口径）。
- **D i18n 键名集合一致性+键引用扫描**（任务 3 尾步与任务 4 收口；仓库根执行）：
  ```bash
  node -e 'const fs=require("fs");const keys=p=>new Set(JSON.parse(fs.readFileSync(p,"utf8")).string.map(s=>s.name));const b=keys("harmonyos/entry/src/main/resources/base/element/string.json"),z=keys("harmonyos/entry/src/main/resources/zh_CN/element/string.json"),e=keys("harmonyos/entry/src/main/resources/en_US/element/string.json");const same=(x,y)=>x.size===y.size&&[...x].every(k=>y.has(k));console.log(same(b,z)&&same(b,e)?"三目录键名集合一致 "+b.size:"键名集合不一致");process.exit(same(b,z)&&same(b,e)?0:1)'
  node -e 'const fs=require("fs"),path=require("path");const keys=new Set(JSON.parse(fs.readFileSync("harmonyos/entry/src/main/resources/base/element/string.json","utf8")).string.map(s=>s.name));const bad=[];const walk=d=>{for(const f of fs.readdirSync(d)){const p=path.join(d,f);if(fs.statSync(p).isDirectory()){walk(p);}else if(p.endsWith(".ets")){const t=fs.readFileSync(p,"utf8");for(const m of t.matchAll(/\$r\((.)app\.string\.([A-Za-z0-9_]+)\1\)/g)){if(!keys.has(m[2])){bad.push(p+":"+m[2]);}}}}};walk("harmonyos/entry/src/main/ets");console.log(bad.length===0?"页面 $r 键引用全部存在":"悬空引用 "+bad.join(", "));process.exit(bad.length===0?0:1)'
  ```
  （期望输出「三目录键名集合一致 374」+「页面 $r 键引用全部存在」）

## 决策点

### BOSS 已裁定（设计稿 §1，不再开放）

| # | 议题 | 裁定 | 落点 |
|---|---|---|---|
| 1 | 进度反馈 | 乙：倒数 Toast（第 3 次 N=2、第 4 次 N=1） | 任务 2 |
| 2 | 解锁态 | 甲：每次连点直进，零持久化解锁位 | 任务 2（Constraint 3） |

### 小M 技术定档（设计稿 §3/§4/§5，承袭不重开）

连点窗口 1000ms（闭区间含等号）、纯函数落 SettingsViewModel.ets、plainRow 可选参
扩展（不新建专用 Builder）、键名 `settings_dev_console_countdown`——均依据见设计稿。

### 计划层定档（spec 细节处由本计划定档，回执呈报知悉）

| # | 议题 | 定档 | 理由 |
|---|---|---|---|
| P1 | SettingsPage import 消费集 | 仅扩展 `nextVersionTapCount`/`VERSION_TAP_TRIGGER` 两项，`VERSION_TAP_WINDOW_MS` 不 import | 设计稿 §4 import 面列三项，但 onVersionRowTap 代码仅消费两项；VERSION_TAP_WINDOW_MS 页面零用途，unused import 违最终形态纪律，常量钉值经 host 断言单源（任务 1） |
| P2 | 断言 it 拆分粒度 | 设计稿 §9 七组断言给 7 个 it 命名建议，并组施工允许，断言全集不可裁 | 对齐仓库 it 命名先例风格（pinInputError_lengthAndMatchMatrix）；粒度非验收面，覆盖全集是 |
| P3 | 走查阶段划分 | 任务 2 验 12 条中 11 条（入口行并存形态），任务 3 补第 8 条+第 10 条回归，任务 4 全量 12 条终态复核 | 单任务走查面收敛可回执；入口行删除后彩蛋为唯一入口须终态复核防并存形态误判 |

## 全批验收（完成判据）

- 设计稿 §9 host 断言组全钉：行为表全行覆盖（含 next(2,1001) 超窗行与 next(2,1000)
  边界含等号行）+常量钉值（1000/5）。
- host 单测全绿：存量 381 it/48 文件基线零回退+本批新增全数通过（Tests run 总数回执）。
- 构建闸 0 错误；emulator 走查 12 条全项回执（截图+文字确认）。
- i18n 三目录键名集合一致 374×3+`$r` 键引用零悬空（命令 D 双脚本）；旧双键零残留。
- 销项清单过：过程词零残留+双端零碰（`git diff main --stat -- macos windows` 空）+
  `git diff main --stat` 对照 File Structure 计划外零改动+NAMING 8 项入宪+:545 行
  语义同步在位。
- 白名单纪律：commit 逐任务白名单 add 零 `-A`。
- 真机形态（真机连点节奏/Toast 观感）随项目真机验收阶段延后，本批不设专项挂起。

## 红线（实施中任何时点违反即停下上报）

- 双端零碰：`macos/`、`windows/` 任何文件改动即停下上报。
- 保锚零回退：设置页其余组/外观组/深色批交付面/PocDiscovery 本体任何行为变化即停下
  上报；关于组开源声明 Apache-2.0 文案回归 MIT 旧值即停下上报（基线漂移）。
- Constraint 16：任何新增持久化字段（preferences/RDB/asset/快照字段）即停下上报
  ——彩蛋计数必须保持页面内存态。
- 安全面降级显式呈报：触及 PIN/E2/门卫/剪贴板/截图/Web 通道任何既有钉面即停下上报。
- 零可选链调用（?.）：任何 ?. 可选链调用写法入码即停下上报（显式 undefined/null
  判定惯例；`??` 空值合并为仓库现役惯例不在本条约束范围）。
- 过程词零残留（代码/注释/commit/文案）；新增命名先入 NAMING 宪章（任务 3）。
- 零新增三方依赖（需引新库停下上报协调席）。
- 施工入口闸：开工前查验 main@67e70b6 基线在位（settings_opensource_message 三目录
  Apache-2.0+THIRD_PARTY_NOTICES 与键集 375×3）；基线漂移先停下上报修正再施工。
