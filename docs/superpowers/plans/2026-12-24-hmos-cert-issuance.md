# AirLane 鸿蒙证书身份签发实施计划

日期：2026-12-24 ｜ 状态：可派工（设计定档 D-A~D-E 全部已消；Consumes 锚点对
main@b4358cb 实态逐条亲核）
分支：doc/hmos-cert-issuance-plan（自 main@b4358cb 拉出）｜ 施工分支：
feature/hmos-cert-issuance（施工席自 main@b4358cb 拉出）
执行席：鸿蒙施工席小Y（Windows 开发机 + DevEco Studio 26 / HarmonyOS 7 模拟器
+ 真机；任务书自包含交付模式，无法回会话问 BOSS）
派工席位：协调席（本计划为「实施者无法独自做出的决策」集合，非代码转录）

## Header

- **Goal**：证书身份从 PoC 预置夹具（rawfile `poc-identity.pem`+
  `poc-identity-key.pem`，RSA-2048 自签 CN=AirLane PoC，每包同指纹
  9c554bfec1ab5576…）切换为运行时正式签发——每设备唯一指纹。签发单点=NDK
  OpenSSL NAPI（D-A 甲）；算法 RSA-2048（D-B）；持久化=asset（D-C，
  IdentityVault 已实现面零重写仅换 issuer 注入）；证书参数按 D-D（CN=设备别名/
  EKU serverAuth+clientAuth 双值/keyUsage digitalSignature+keyEncipherment/
  SHA-256 签名/3650 天/SAN 不填）；materializeKeyFile 死代码保留挂真机（D-E）。
  PoC 夹具保留供自检台诊断（PocIdentity 直读+PocHttpCompare 联调对照零改动）。
  macOS/Windows 双端零碰。
- **Architecture**：四层分工——①C++ 层（`entry/src/main/cpp/`）：OpenSSL
  libcrypto 静态链入 napi 模块 `libairlanecert.so`，导出单函数
  `issueIdentity(alias)`（Promise+async_work worker 线程签发，OpenSSL X509 构造
  单源含全部证书参数）；②core 纯函数层（`core/identity/IdentityIssuance.ets`）：
  CertSigner 契约（napi 调用形态的抽象接口）+签发产物 PEM 形态校验纯函数
  ——host 单测可验；③netstack 设备层（`netstack/ProductionCertIssuer.ets`+
  `netstack/CertSignerFFI.ets`）：编排件 implements 既有 CertIssuer（signer/
  别名供给/指纹计算三注入——对齐 TlsOutboundClient 构造注入先例），FFI 壳为
  全仓唯一 `.so` import 文件（host 测试 import 图零渗透）；④装配层
  （AppHost.ets:350）：`new IdentityVault(new PocCertIssuer(context))` →
  `new IdentityVault(new ProductionCertIssuer(new CertSignerFFI(), …))`——
  IdentityVault 本体零改动。IdentityVault.load 既有语义不变：首启动 asset 未命中
  →经注入 issuer 签发入 asset；指纹以证书实际 DER SHA-256 复算为准
  （IdentityVault.ets:63-80 既有链路零触碰）。
- **Tech Stack**：HarmonyOS NDK（DevEco Studio 26 自带 llvm clang
  aarch64/x86_64-unknown-linux-ohos triple+sysroot）+ CMake（hvigor
  externalNativeOptions 通道）+ OpenSSL 3.5 LTS（libcrypto.a 静态链，Apache-2.0，
  vendored 预编译入仓）+ napi_async_work 线程模型 + ArkTS netstack 薄壳 + hypium
  host 单测（fake signer/fake 指纹注入形态）。ohpm 依赖零新增（OpenSSL 为 native
  vendored 三方，NOTICE 义务面，非 ohpm 依赖）。
- **Spec 路径**（单源，冲突以 spec 为准）：
  - `docs/superpowers/specs/2026-12-20-harmonyos-core-logic.md`（§2:61-68
    identity 域架构/§7:250-276 E2 指纹校验单档/§9:361 证书签发选型 NDK OpenSSL
    候选 A 单点/§10:384 TLS 私钥+证书 asset 持久化）
  - `docs/superpowers/specs/2026-12-20-harmonyos-poc-taskbook.md`（:66-70 NDK
    签发参数母本/`:106-107` 降级预案——本计划降级预案节同源）
  - `docs/superpowers/specs/2026-12-11-harmonyos-client-research-design.md`
    （§7.3:607-624 证书生成/解析/持久化全口径+生命周期/§4.3:351-352 ArkTS 无
    签发 API 实证/§11:1001 证书算法留裁决——已消 D-B）
  - `docs/superpowers/plans/2026-12-21-hmos-phase2-protocol-engine.md`
    （D1 甲：CertIssuer 注入接口+预置联调先行，NDK FFI 真机批前补齐——本批
    即该补齐件；IdentityVault/CertDigest/PocCertIssuer 产出契约源）
  - `docs/superpowers/plans/2026-12-23-hmos-poc-easter-egg.md`（验证命令 A-D/
    白名单纪律/host 基线词边界计数口径承袭源）
  - 现势代码 `harmonyos/entry/src/main/ets/`（main@b4358cb 实态——Consumes
    签名事实源，符号名优先、行号辅助，本计划行号均已实态亲核）
  - `ai-spec/protocol.md`（协议面零改动；指纹=证书 DER SHA-256 口径）、
    `docs/NAMING.md`（命名宪章，任务 7 入宪）
  - 母本参照：`macos/Sources/AirLane/Service/CertificateManager.swift`
    （:126 CN 常量形态/:129-130 keyUsage critical+EKU 双值/:139-142 openssl
    req -x509 -newkey rsa:2048 -sha256 -days 3650）、
    `windows/src/LocalSendDotNet.Core/Security/DeviceIdentity.cs`（:55-56
    RSA.Create(2048)+CertificateRequest SHA256）
- **For agentic workers**：REQUIRED SUB-SKILL superpowers:subagent-driven-development
  / executing-plans，Steps checkbox。逻辑任务（4/5）持 test-driven-development
  纪律（红绿法：先写失败测试、跑验失败、最小实现、跑验过、commit——顺序不可跳）；
  C++ 任务（2/3）验收=构建闸+`.so` 双 abi 产出+host 单测回归（C++ 件无 host
  单测面——设备侧行为验收归任务 6 装配后统一冒烟，如实）；装配任务（6）验收=
  构建+host 回归+模拟器冒烟；文档任务（7）与
  收口任务（8/9）走查销项。每任务独立 commit，scope 一律 `hmos`；任务 1 零代码
  零 commit（核验记录回执形态交付）。

## Global Constraints（逐行钉值，全部任务的硬边界）

1. **双端零碰**：`macos/`、`windows/` 目录零改动（`git diff main --stat --
   macos windows` 空——销项口径见任务 8）。
2. **IdentityVault 已实现面零重写**：`netstack/IdentityVault.ets` 仅经装配层
   切换 issuer 注入（AppHost.ets:350）；load/queryAsset/storeAsset/
   materializeKeyFile/cleanupKeyFile/asset 标签集全部零改动（D-C 定档=asset
   持久化已实现，本批零触碰）。CertIssuer 接口（IdentityVault.ets:26-28）
   签名零改动。
3. **安全硬锚零碰**：PIN 零外露（Constraint 3 口径）、E2 指纹校验链
   （TlsOutboundClient.ets:356-364 出端自比/HttpServerSubset.ets:250-259 入端
   双向认证/PrepareUploadRouting 403 判序）、AccessPolicy 门卫、TransferMachine
   状态机语义全部零改动——本批只换身份供给源，通道与校验语义零触碰。私钥
   PEM 全程零日志零 UI 呈现（仅 asset 存储与 materializeKeyFile 链路消费；
   C++ 侧 PEM 缓冲随 work context delete 释放；ArkTS 侧字符串归 GC，与
   PocCertIssuer 既有链同安全面）；错误路径仅透传 OpenSSL error 串不含 PEM。
4. **PoC 夹具保留**（自检台诊断面）：rawfile `poc-identity.pem`/
   `poc-identity-key.pem` 两文件零删；`poc/identity/PocIdentity.ets`/
   `PocCertIssuer.ets`、`poc/tls/PocHttpCompare.ets`（:4/:33/:44-45 夹具消费
   链）零改动；PocDiscovery 自检台 PoC 诊断面（:654 PocIdentity 直读块）
   零改动（P11 甲切换位 :773 及 import 面除外——见决策点）。夹具非生产
   身份：生产路径零夹具
   回退（签发失败显式上抛不静默降级夹具）。
5. **host 存量断言保锚零回退**：main@b4358cb 实态基线 392 it/48 文件（词边界
   `grep -rEc "\bit\("` 逐文件求和口径，=hvigorw Tests run 数）全绿零回退+
   本批新增全数通过（施工首日跑验记录总数回执，收口任务核对 392+新增）。
6. **i18n 三目录 375×3 零改动零回退**：本批零 UI 文案面（identity 签发无用户
   可见文案——失败经既有引擎 error 态与日志呈现）；验证命令 D 双脚本过
   （键名集合一致 375+`$r` 键引用零悬空——纯回归）。
7. **白名单 git add 纪律**：显式文件清单（每任务 Files），禁 `-A`；commit 前
   自查本任务临时代号 grep 清零。
8. **过程词零残留**：入库代码/注释/commit/文案零过程叙事（批次/原为/改为/曾/
   临时/占位待补零残留），只描述最终形态与设计理由。
9. **`.so` import 隔离**：`libairlanecert.so` import 全仓唯一落点
   `netstack/CertSignerFFI.ets`；`entry/src/test/` 全部文件及其传递 import 图
   零 `.so` import（host 测试运行时无 native 模块装载——泄漏即 host 测试崩，
   设计上从 import 图隔离）；`grep -rn "libairlanecert" entry/src/test/` 零命中
   （任务 8 销项）。
10. **零新增网络三方 ohpm 依赖**：entry/oh-package.json5 本地 file: 接线 1 处 + lock
    伴随文件属 d.ts 声明必要面（BOSS 裁定甲授权）；根 oh-package.json5 零改动；
    OpenSSL vendored 为 native 三方（THIRD_PARTY_NOTICES 义务面），非 ohpm 依赖。
11. **证书参数单源**：D-D+P9 参数表（决策点节）=证书构造唯一单源——C++ 常量
    直钉，不经 ArkTS 传参（参数域归证书层，编排域归 ArkTS）；实现偏离参数表
    即停下上报。
12. **命名入宪**：新增命名（任务 7 清单）一次写入 NAMING.md 鸿蒙域节。

## File Structure

```
harmonyos/entry/src/main/
├── cpp/                                      New：NDK native 模块根
│   ├── CMakeLists.txt                        New：airlanecert 模块构建（链 vendored
│   │                                          libcrypto.a，双 abi）
│   ├── napi_init.cpp                         New：napi 模块注册+issueIdentity 导出
│   │                                          （async_work 线程编排）
│   ├── cert_issuer.cpp/.h                    New：OpenSSL X509 构造（参数表单源）
│   └── third_party/openssl/                  New：vendored OpenSSL
│       ├── include/openssl/*.h               New：3.5.x 头文件全集
│       ├── lib/arm64-v8a/libcrypto.a         New：静态库（真机）
│       ├── lib/x86_64/libcrypto.a            New：静态库（模拟器）
│       ├── LICENSE                           New：OpenSSL Apache-2.0 许可全文
│       └── README.md                         New：来源 pin+sha256+Configure 命令行
│                                              （可复现归档）
├── ets/
│   ├── core/identity/IdentityIssuance.ets    New：CertSigner 契约+IssuedPemPair+
│   │                                          validateIssuedPemPair 纯函数（TDD）
│   ├── netstack/ProductionCertIssuer.ets     New：implements CertIssuer（signer/
│   │                                          别名供给/指纹计算三注入编排）
│   ├── netstack/CertSignerFFI.ets            New：libairlanecert.so import 唯一
│   │                                          落点（设备壳，host import 图隔离）
│   ├── netstack/CertDigest.ets               Modify：fingerprintOfPem 便捷导出
│   │                                          （PEM→EncodingBlob→既有链路一行编排）
│   └── ui/AppHost.ets                        Modify：:61 import 面（PocCertIssuer→
│                                              ProductionCertIssuer+CertSignerFFI）+
│                                              :350 装配切换+:3-4 头注同步
├── resources/rawfile/                        零改动（夹具保留）
└── build-profile.json5                       Modify：buildOption 增
                                               externalNativeOptions（P6 接线）
harmonyos/entry/src/test/
├── IdentityIssuance.test.ets                 New：断言组（校验纯函数+编排件
│                                              TDD 双段）
└── List.test.ets                             Modify：注册链一行追加（49 文件）
harmonyos/.gitignore                          Modify：`/oh_modules`→`**/oh_modules`
                                              （entry/oh_modules 本地依赖目录需
                                              ignore）
harmonyos/build-profile.json5                 Modify：app 级新增
                                              `tsImportSoCheck: true`（.so import
                                              类型声明校验开关）
harmonyos/entry/oh-package.json5              Modify：新增 `"libairlanecert.so":
                                              "file:./src/main/cpp/types/libairlanecert"`
                                              本地依赖（d.ts 声明接线）
harmonyos/entry/oh-package-lock.json5         New：ohpm 伴随锁文件（本地依赖自动
                                              生成）
THIRD_PARTY_NOTICES.md                        Modify：OpenSSL 3.5 节（Apache-2.0
                                              义务+归档索引）
docs/NAMING.md                                Modify：鸿蒙域证书签发命名节
```

（硬锚零改动：IdentityVault.ets、HttpServerSubset.ets、TlsOutboundClient.ets、
poc/ 全目录、pages/PocDiscovery.ets、module.json5、main_pages.json5、三目录
string.json、根 oh-package.json5、AppHost.ets 其余装配链。）

## 任务分解（9 任务按依赖序；每任务一个 commit，任务 1 除外）

> 逻辑任务（4/5）通用尾步：① host 单测（验证命令 A）全绿零回退；② 构建闸
> （验证命令 B）0 错误；③ `git add` 白名单仅本任务 Files（禁 `-A`）；④
> commit `feat(hmos): <中文最终形态描述>`。C++ 任务（2/3）通用尾步：① 构建闸
> 0 错误+验证命令 F `.so` 双 abi 产出；② host 单测全绿（回归——test import 图
> 零 `.so` 渗透核验）；③ 白名单 add；④ commit。装配任务（6）尾步加模拟器
> 冒烟（验证命令 C）。任务 8/9 收口（预期零代码改动零 commit；走查揭出缺口按
> 白名单修复后 commit `fix(hmos): ...`）。

### 任务 1：首日环境核验（Windows 小Y 侧，零代码零 commit）

目标：签发链路四个外部前置逐一实证（API 无签发复核/NDK 工具链/perl+OpenSSL
交叉编译/native 构建通道），卡点即停上报协调席（进入降级预案评估，禁自行
绕行）。

落点：无代码改动——核验命令+结果+截图（必要处）整理为回执文本交协调席。

步骤：
1. [ ] **cert d.ts 签发面复核**（B 线 §4.3:351-352 实证复核——API 26 佐证）：
   ```bash
   find "<DevEco>/sdk" -name "@ohos.security.cert.d.ts" -o -name "@ohos.security.cryptoFramework.d.ts"
   grep -nE "issue|createX509|selfSign|signCert" "<上述 d.ts 路径>"
   ```
   预期：仅 CSR（createX509CertRequest 等）/PKCS12/解析查询面，无自签签发 API
   ——与 12-11 稿 §4.3「确认不存在公开 API」一致。若出现签发 API 形态：停下
   上报（D-A 前提动摇，需协调席重裁签发路径）。
2. [ ] **NDK 工具链可用性**：
   ```bash
   "<DevEco>/sdk/default/openharmony/native/llvm/bin/clang" --version
   "<DevEco>/sdk/default/openharmony/native/llvm/bin/clang" -print-targets
   ls "<DevEco>/sdk/default/openharmony/native/sysroot"
   ```
   预期：clang 就位、默认 target 含 `aarch64-unknown-linux-ohos`（x86_64 同
   triple 族）、sysroot 存在。路径形态随 DevEco 安装位漂移——以 `find
   <DevEco>/sdk -name clang -path "*llvm*"` 定位为准记录实路径。
3. [ ] **CMake 可用性**（hvigor native 构建引擎）：`find "<DevEco>/sdk" -name
   cmake -path "*native*"` 定位并 `--version`（预期 3.x 就位；P5 版本记录）。
4. [ ] **perl+OpenSSL 交叉编译试跑**（Configure 需要 perl——Strawberry Perl 或
   MSYS2 perl 任一）：下载 openssl-3.5.x（openssl-library.org/source/ 官方
   源码包，T1 当日最新 3.5 补丁，记录版本号+sha256+下载 URL）；
   ```bash
   perl Configure linux-aarch64 no-shared no-tests no-apps no-docs no-comp no-zlib \
     --prefix=<out> --cc=clang \
     --cross-compile-prefix=<NDK>/llvm/bin/ \
     -target aarch64-unknown-linux-ohos --sysroot=<NDK>/sysroot
   make -j8 && make install_sw
   ```
   预期：`<out>/lib/libcrypto.a` 产出+头文件 install。参照系：OpenHarmony
   `third_party_openssl`（gitee.com/openharmony/third_party_openssl，
   Apache-2.0）的 OHOS 适配 Configure 参数——上游无 ohos 官方目标
   （NOTES-ANDROID.md 仅 android 族），`linux-aarch64`+OHOS clang/sysroot 为
   推荐形态，编译参数不达即参照 third_party_openssl 校准再试。x86_64 同法
   （`linux-x86_64`+`x86_64-unknown-linux-ohos`）。失败两次仍不通：停下上报。
5. [ ] **native 构建通道冒烟**（不落入本仓——独立临建目录模板工程）：DevEco
   新建含 C++ 的模板工程（Native C++ 模板）→ assembleHap 产出含 `libentry.so`
   的 HAP → 模拟器装机运行调用成功。预期：通道全通（externalNativeOptions→
   CMake→.so→HAP 打包→napi import）。模板 cmake_minimum_required 值记录
   （P5 定稿值）。

验收（回执含全部命令+结果）：
- [ ] 四项核验全过：d.ts 无签发 API/clang+cmake+sysroot 就位/perl+Configure
      产出 libcrypto.a（arm64-v8a+x86_64 双份）/native 通道冒烟通。
- [ ] 卡点如实：任一失败→停下上报协调席（含失败命令全文+报错原文），待降级
      预案裁决，禁自行绕行（如改用动态库分发/非官方 OpenSSL 分支/裁剪参数
      范围超 P3 基线）。

### 任务 2：NDK 模块脚手架 + OpenSSL vendored 入仓（cpp 域）

目标：`libairlanecert.so` 构建链路全通——CMake 模块+externalNativeOptions 接线
+vendored libcrypto.a（任务 1 双 abi 产物）+napi 注册骨架（issueIdentity 导出
显式 reject「签发实现未装配」——零静默纪律）。

Files:
- New: `harmonyos/entry/src/main/cpp/CMakeLists.txt`
- New: `harmonyos/entry/src/main/cpp/napi_init.cpp`
- New: `harmonyos/entry/src/main/cpp/cert_issuer.h`
- New: `harmonyos/entry/src/main/cpp/third_party/openssl/`（include+lib 双
  abi+LICENSE+README——任务 1 产物归仓）
- Modify: `harmonyos/entry/build-profile.json5`

Interfaces:
- Produces:
  - `CMakeLists.txt`：`cmake_minimum_required(VERSION <P5 值>)`；项目
    `airlanecert`（SHARED）；源文件 napi_init.cpp（+任务 3 增 cert_issuer.cpp）；
    include 路径含 `third_party/openssl/include` 与 NDK napi 头（DevEco 模板
    原生接线）；链接 `third_party/openssl/lib/${OHOS_ARCH}/libcrypto.a`（OHOS
    宏/架构变量以模板实测形态定稿——arm64-v8a 与 x86_64 两目录分别对位）。
  - `napi_init.cpp`：napi_module `nm_name="airlanecert"`（→ `libairlanecert.so`）
    +`Init` 注册单导出 `issueIdentity(alias: string): Promise<{certPem:
    string; keyPem: string}>`——本任务骨架形态：参数校验（非 string/空串→
    TypeError reject）后 reject `Error('签发实现未装配')`（显式错误零静默）。
  - `entry/build-profile.json5`：module buildOption 增
    `externalNativeOptions: { path: "./src/main/cpp/CMakeLists.txt", arguments:
    "", cppFlags: "", abiFilters: ["arm64-v8a", "x86_64"] }`（P6 形态——
    buildOptionSet/obfuscation 其余零改动）。
  - `third_party/openssl/README.md`：来源 URL+版本+sha256+双 abi Configure
    命令行全文（任务 1 实跑记录）——可复现归档（最终形态 provenance，非过程
    记录）。
- Consumes: 任务 1 全部产物（clang/sysroot/perl/libcrypto.a/模板 cmake 版本）；
  DevEco Native C++ 模板（napi_init 结构先例——nm_flags/nm_register_func/
  constructor 注册形态照模板）；`harmonyos/build-profile.json5`（app products 除
  tsImportSoCheck 校验开关外零改动——externalNativeOptions 归 module 级）。

步骤:
1. [ ] vendored 归仓（include+lib 双 abi+LICENSE 自源码包原样+README）。
2. [ ] CMakeLists+napi_init 骨架+build-profile 接线。
3. [ ] 构建闸 0 错误+验证命令 F：HAP 内 `libs/arm64-v8a/libairlanecert.so` 与
   `libs/x86_64/libairlanecert.so` 双份在位。
4. [ ] host 单测全绿（回归——本任务零 ets 改动，test import 图零渗透核验：
   `grep -rn "libairlanecert" entry/src/test/` 零命中）。
5. [ ] 白名单 add+commit `feat(hmos): NDK 签发模块脚手架——airlanecert napi 骨架与 OpenSSL 3.5 vendored 静态库双 abi 入仓`

### 任务 3：C++ 签发实现（OpenSSL X509 构造，参数表单源）

目标：`issueIdentity` 完整落地——RSA-2048 keygen+X509 自签构造（D-D+P9 参数
表逐项）+PEM 双串输出+async_work worker 线程执行+OpenSSL 错误显式上抛。

Files:
- New: `harmonyos/entry/src/main/cpp/cert_issuer.cpp`
- Modify: `harmonyos/entry/src/main/cpp/napi_init.cpp`（骨架 reject → 真实现
  挂接）
- Modify: `harmonyos/entry/src/main/cpp/cert_issuer.h`（声明面）

Interfaces:
- Produces（参数表=证书构造唯一单源，Constraint 11）：

| 项 | 值 | 母本/决策锚 |
|---|---|---|
| 密钥算法 | RSA-2048（EVP_PKEY keygen） | D-B；macOS :139/windows :55 |
| 签名算法 | SHA-256（X509_sign+EVP_sha256） | D-D；macOS :142/win :56 |
| CN | 调用方传入 alias（=设备别名，P10） | D-D |
| EKU | serverAuth+clientAuth 双值（X509V3 string 形态 "serverAuth,clientAuth"） | D-D；夹具同形态实证 |
| keyUsage | critical, digitalSignature, keyEncipherment | D-D+P9；macOS :129 |
| 有效期 | notBefore=now-86400s、notAfter=now+3650d | D-D+P9；win :60 -1d 形态 |
| serial | 128bit 随机正整数（RAND_bytes 16B 首字节高位清零） | P9；三端母本随机 serial 惯例 |
| SAN | 不设 | D-D 覆盖：taskbook :66-70 含 SAN 为 PoC 口径；生产证书 E2 指纹校验不消费 SAN，从简不设（macOS 母本含 SAN 但协议面不校验） |
| 版本/BasicConstraints | X509 v3；BasicConstraints CA:false 非关键（对齐 win :57 形态，TLS 端证书惯例） | P9 |
| 输出 | certPem（BEGIN CERTIFICATE）+keyPem（PKCS#8 BEGIN PRIVATE KEY——夹具同形态，TLSSecureOptions 兼容实证） | P9 |

  - `cert_issuer.cpp`：`bool IssueIdentity(const std::string& alias,
    std::string& certPem, std::string& keyPem, std::string& err)`——执行序列：
    EVP_PKEY_CTX keygen（2048）→X509_new/version 3/serial/subject+issuer 同名
    （自签）→有效期→X509V3 扩展（X509V3_EXT_conf_nid string 形态构造 EKU+key
    Usage+BasicConstraints）→X509_set_pubkey→X509_sign→BIO_s_mem 双串导出
    （PEM_write_bio_X509/PEM_write_bio_PrivateKey PKCS#8）；错误路径：任一步
    失败→ERR_get_error 链拼入 err 返回 false（调用方 reject，零静默）。
  - `napi_init.cpp`：issueIdentity 挂 async_work（napi_create_async_work）——
    Execute（worker 线程）调 IssueIdentity；Complete（ArkTS 线程）resolve
    `{certPem, keyPem}` 或 reject `Error(err)`；napi_async_work 资源句柄
    生命周期按模板形态（work 挂 context 结构体，Complete 内 delete）。
- Consumes: 任务 2 产物（模块骨架+libcrypto.a 链接面）；OpenSSL 3.5 API
  （EVP/X509/PEM/BIO——libcrypto 域，P3 裁剪面内）；DevEco napi async 模板
  形态。

步骤:
1. [ ] cert_issuer.cpp 实现（参数表逐项直钉常量——零运行时可配项）。
2. [ ] napi_init 挂接 async_work。
3. [ ] 构建闸 0 错误+验证命令 F 双 abi `.so` 产出。
4. [ ] host 单测全绿（回归）。
5. [ ] 白名单 add+commit `feat(hmos): OpenSSL X509 自签签发单点——RSA-2048/EKU 双值/keyUsage critical/SHA-256/3650 天 napi 异步导出`

（运行验收归任务 6 统一冒烟——本任务阶段 AppHost 仍为 PoC 装配，
`issueIdentity` 无生产调用方，模拟器行为验收延后装配切换后闭合。）

### 任务 4：签发契约与纯函数层 + host 断言组（core/identity 域，TDD 红绿法）

目标：CertSigner 契约（napi 调用形态抽象——host 可注入 fake）+签发产物 PEM
形态校验纯函数（防 FFI 输出损坏静默入 asset——显式上抛纪律的 core 层落点）。

Files:
- New: `harmonyos/entry/src/main/ets/core/identity/IdentityIssuance.ets`
- New: `harmonyos/entry/src/test/IdentityIssuance.test.ets`
- Modify: `harmonyos/entry/src/test/List.test.ets`

Interfaces:
- Produces（`core/identity/IdentityIssuance.ets`——纯逻辑零 kit import，host
  可验；DigestSource 注入先例同族 Fingerprint.ets:19-21）:
  ```ts
  /** 签发供给契约：napi 调用形态抽象（设备真实现=netstack/CertSignerFFI，
   * host 单测注入假签发器；alias=证书 CN 值）。 */
  export interface CertSigner {
    issueRaw(alias: string): Promise<IssuedPemPair>;
  }

  /** 签发产物对：证书+私钥 PEM 原文（PKCS#8 形态，TLSSecureOptions 兼容）。 */
  export interface IssuedPemPair {
    readonly certPem: string;
    readonly keyPem: string;
  }

  /**
   * 签发产物形态校验：证书头尾（BEGIN/END CERTIFICATE）与私钥头尾
   * （BEGIN/END PRIVATE KEY）成对在位、双串非空非纯空白——任一不满足抛错
   * （FFI 输出损坏显式拦截，防静默入 asset 持久化为坏身份）。
   */
  export function validateIssuedPemPair(pair: IssuedPemPair): void
  ```
- Consumes: `core/identity/IdentitySource.ets:7-11`（三元组契约——本层为
  其签发侧上游）；`netstack/IdentityVault.ets:26-28`（CertIssuer 契约——
  任务 5 编排件对接目标）；`Fingerprint.test.ets:8-21`（注入假件+describe/
  it/expect 形态先例）；`List.test.ets:1-97`（注册链——import 区 :1-47+
  testsuite() 调用链 :49-97，97 行文件；import+调用双追加末位，49 文件）。

TDD 步骤:
1. [ ] 红：`IdentityIssuance.test.ets` 新建 `describe('IdentityIssuanceTest')`
   断言组（it 拆分粒度可并组施工、断言全集不可裁）：
   - `validateIssuedPemPair_acceptsWellFormedPair`：合法头尾+非空双串→零抛错
   - `validateIssuedPemPair_rejectsMissingMarkers`：缺 BEGIN CERTIFICATE/缺
     END CERTIFICATE/缺 BEGIN PRIVATE KEY/缺 END PRIVATE KEY 四分支各抛错
   - `validateIssuedPemPair_rejectsEmptyAndBlank`：空串/纯空白/头尾间零内容
     各抛错
   - `validateIssuedPemPair_rejectsCrossedPair`：cert 槽装私钥头/keystore 槽
     装证书头（头尾不配对）各抛错
2. [ ] 跑验 A 失败（红——符号未定义编译红即失败态；List 注册后跑）。
3. [ ] 绿：`IdentityIssuance.ets` 实现（头尾常量+indexOf 校验+trim 空白判定
   ——形态最小，深度合法性归 certFramework 解析链路既有闸）。
4. [ ] 跑验 A 过（392+新增全绿）+构建闸 B 0 错误。
5. [ ] 白名单 add（三文件）+commit `feat(hmos): 签发供给契约与 PEM 形态校验纯函数——FFI 产物损坏显式拦截 host 断言钉死`

### 任务 5：ProductionCertIssuer 编排件与 FFI 壳 + host 断言组扩展（netstack 域，TDD 红绿法）

目标：生产签发编排件（implements CertIssuer——signer/别名供给/指纹计算三注入，
错误显式上抛零静默）+FFI 壳（全仓唯一 `.so` import 落点）+CertDigest 便捷导出。

Files:
- New: `harmonyos/entry/src/main/ets/netstack/ProductionCertIssuer.ets`
- New: `harmonyos/entry/src/main/ets/netstack/CertSignerFFI.ets`
- Modify: `harmonyos/entry/src/main/ets/netstack/CertDigest.ets`
- Modify: `harmonyos/entry/src/test/IdentityIssuance.test.ets`（任务 4 件内
  扩展断言组）

Interfaces:
- Produces:
  - `ProductionCertIssuer.ets`（imports：CertIssuer from './IdentityVault'/
    IdentitySource/CertSigner+validateIssuedPemPair from core——**零 `.so`
    import**，host import 图安全）:
    ```ts
    export class ProductionCertIssuer implements CertIssuer {
      constructor(signer: CertSigner,
        aliasProvider: () => string,
        fingerprintOf: (certPem: string) => Promise<string>) { … }

      async issue(alias: string): Promise<IdentitySource> {
        // vault 槽位名参数不用于 CN——CN=aliasProvider() 设备别名（P10）
        const pair: IssuedPemPair = await this.signer.issueRaw(this.aliasProvider());
        validateIssuedPemPair(pair);           // 损坏显式抛错
        const fingerprintHex: string = await this.fingerprintOf(pair.certPem);
        return { certPem: pair.certPem, keyPem: pair.keyPem, fingerprintHex };
      }
    }
    ```
    （错误语义：signer reject/validate 抛错/fingerprintOf reject 一律原样
    上抛——AppHost.ets:564-567 既有容错日志面消费「身份加载失败」，无夹具
    回退；指纹恒经注入的 fingerprintOf 以证书实际 DER 复算——与
    IdentityVault.ets:79 复算口径双层一致。）
  - `CertSignerFFI.ets`：`import airlanecert from 'libairlanecert.so'`（全仓
    唯一落点，Constraint 9）；`export class CertSignerFFI implements
    CertSigner`——`issueRaw(alias)` 调 `airlanecert.issueIdentity(alias)`，
    BusinessError/异常映射 `Error('证书签发失败（NDK）: <message>')` 透传上抛。
  - `CertDigest.ets` 增导出：`export async function fingerprintOfPem(certPem:
    string): Promise<string>`——encodeUtf8→EncodingBlob(FORMAT_PEM)→既有
    `fingerprintOfEncodingBlob(blob, new CryptoDigestSource())` 一行编排
    （PEM 设备指纹单源，装配层免 kit import——TlsOutboundClient.ets:22 同
    CertDigest 消费先例；CryptoDigestSource/fingerprintOfEncodingBlob 既有面
    零改动）。
- Consumes: `netstack/IdentityVault.ets:26-28`（CertIssuer 契约）+`:63-80`
  （issue 调用形态——vault 以 IDENTITY_ASSET_ALIAS 调 issue，参数语义=asset
  槽位名，CN 走注入供给——P10）；`core/identity/IdentityIssuance.ets`（任务 4
  产物）；`netstack/CertDigest.ets:11-29`；`TlsOutboundClient.ets`（构造注入
  先例——IdentitySource/DigestSource/readFileChunk 注入面）；AppHost.ets:65
  （CryptoDigestSource import 先例）。

TDD 步骤:
1. [ ] 红：`IdentityIssuance.test.ets` 追加断言组（fake signer 记录入参/可
   编程返回+fake fingerprintOf 记录入参/定值——RecordingDigestSource
   Fingerprint.test.ets:8-21 同族形态）：
   - `productionCertIssuer_issueReturnsTripleFromSigner`：fake signer 合法对+
     fake fingerprintOf 定值→三元组=signer 原文零变换+指纹定值
   - `productionCertIssuer_issueComputesFingerprintFromCert`：fake
     fingerprintOf 恰调一次且入参=certPem 原文（指纹与证书绑定，不与 key
     绑定）
   - `productionCertIssuer_issuePassesDeviceAliasToSigner`：fake signer 记录
     收到的 alias=aliasProvider 注入值（vault 槽位名不透传 CN——P10 语义
     钉死）
   - `productionCertIssuer_issueRejectsSignerFailure`：fake signer reject→
     原样上抛零吞
   - `productionCertIssuer_issueRejectsMalformedPair`：fake signer 返回缺头
     尾对→validate 抛错上抛（零静默）
   - `productionCertIssuer_issueRejectsFingerprintFailure`：fake
     fingerprintOf reject→上抛
2. [ ] 跑验 A 失败（红）。
3. [ ] 绿：ProductionCertIssuer/CertSignerFFI/CertDigest 增导出落地
   （ProductionCertIssuer 与断言组互验——CertSignerFFI 不入 host import 图，
   其正确性验收=任务 6 模拟器冒烟+真机挂起项 3；fingerprintOfPem（CertDigest
   新增导出，含 kit 调用 host 不可测）同 CertSignerFFI 归任务 6 模拟器冒烟
   实证（指纹与夹具互异即工作实证）+真机挂起项 2/3）。ProductionCertIssuer
   import 图引入 @kit.AssetStoreKit/DeviceCertificateKit 等编译面为新增
   （现有 AnnounceTiming.test/NotifyGateway.test 已有 netstack 纯函数
   import 先例，但 kit 面首次）——首个红步即编译可行性闸点，编译红即停下
   不进绿步。
4. [ ] 跑验 A 过（392+新增全绿——预期新增 10 it：任务 4 四项+任务 5 六项，
   回执实测数）+构建闸 B 0 错误（CertSignerFFI 编译过=.so 链接通，任务 2
   产物生效）。
5. [ ] 白名单 add（四文件）+commit `feat(hmos): 生产证书签发编排件——napi 签发供给注入编排与错误显式上抛（FFI 壳 .so import 单点隔离）`

（编译可行性闸点受阻时备选：CertIssuer 契约定义上移 core/identity/
IdentityIssuance.ets（T4 文件，纯逻辑零 kit），IdentityVault/PocCertIssuer
改从 core import（IdentityVault 一行 import 变更，控制在约束 2 接受面）；
受阻呈报协调席裁定后执行。）

### 任务 6：AppHost 装配切换 + 模拟器冒烟（ui 装配域）

目标：生产身份装配落位——AppHost 构造期 issuer 切换；自检台 vault 诊断
issuer 按 P11 裁定甲处置（PocDiscovery.ets:773 切 ProductionCertIssuer，
PoC 直读诊断块零触碰）；模拟器冒烟验证新身份签发（指纹非夹具值）。

Files:
- Modify: `harmonyos/entry/src/main/ets/ui/AppHost.ets`
- Modify: `harmonyos/entry/src/main/ets/pages/PocDiscovery.ets`
  （P11 甲：:773 issuer 切换+import 面两行同步）

Interfaces:
- Produces:
  - AppHost.ets:61 import 替换：`PocCertIssuer`（:61）→`ProductionCertIssuer`+
    `CertSignerFFI`（netstack 双 import；`PocIdentity` 零关联）；:65 CertDigest
    import 扩 `fingerprintOfPem`（`CryptoDigestSource` 既有消费 :578 保留）；:56
    `core/Text` import 零改动（fingerprintOfPem 归 CertDigest 导出，AppHost 免增
    kit import）。
  - AppHost.ets:350 装配切换：
    ```ts
    this.identityVault = new IdentityVault(new ProductionCertIssuer(
      new CertSignerFFI(),
      (): string => this.currentAlias(),      // P10：CN=首签发时设备别名
      fingerprintOfPem));                       // CertDigest 设备指纹单源
    ```
  - AppHost.ets:3-4 头注同步：identity 就绪行 `（IdentityVault+PocCertIssuer…）`
    →`（IdentityVault+ProductionCertIssuer——NDK OpenSSL 签发，加载失败容错
    …）`（其余零触碰）。
  - **P11 甲（已裁定）**：:773 `new PocCertIssuer(context)`→
    `new ProductionCertIssuer(new CertSignerFFI(), (): string => POC_ALIAS,
    fingerprintOfPem)` 同形态切换（import 面两行同步——PocCertIssuer import
    换 ProductionCertIssuer/CertSignerFFI、CertDigest import 扩
    fingerprintOfPem；自检台 PoC 直读诊断块 :654/:762 零触碰——夹具诊断
    保留面不动）。设计理由：自检台 vault 诊断块（:770-779）与生产共
    `airlane-identity` asset 槽位（IdentityVault.ets:18），bootstrap 先行
    （EntryAbility.ets:48）→asset 命中读生产身份，PocCertIssuer 注入仅在
    生产签发前置失败的窄路径可达——该窄路径下夹具身份会回填生产槽位；与
    生产同 issuer 即消除此窄路径。
- Consumes: 任务 5 产物（ProductionCertIssuer/CertSignerFFI/fingerprintOfPem）；
  AppHost.ets:348-350（构造装配点）/:564-567（bootstrap 容错——零改动，
  「身份加载失败」日志面即生产签发失败的呈现位）/:1469-1477（currentAlias——
  engine 未装配时回退 defaultSettings().alias「我的鸿蒙设备」P10 时序语义）；
  EntryAbility.ets:41-48（bootstrap 先于页面装载时序——生产身份优先生效
  顺序锚）；PocDiscovery.ets:16-17/:654/:770-779（P11 语义面）。

步骤:
1. [ ] 实现（import+装配+头注；P11 已裁定甲：:773 切 ProductionCertIssuer+
   import ProductionCertIssuer+import fingerprintOfPem（若 T5 导出））。
2. [ ] 构建闸 0 错误+host 单测全绿（392+新增零回退）。
3. [ ] 模拟器冒烟（验证命令 C）：装机（x86_64）→首启 bootstrap→日志
   「身份保险库就绪」类打点或 S01 引擎态正常；**指纹核验**：自检台 vault
   诊断块 fp（asset 身份=生产身份）与夹具 fp `9c554bfec1ab5576…`（PocIdentity
   直读块）**互异**（生产身份唯一性实证——直读块仍显示夹具 fp 为预期形态）；
   重启 App→fp 恒定
   （asset 持久化实证——模拟器 asset 可用性以实测为准，受阻如实标注挂真机）。
   模拟器 netstack 平台缺陷（承袭阶段 4 Constraint 14 口径）阻塞 TLS 面时，
   冒烟范围收缩为「签发+指纹」两项并如实回执。
4. [ ] 白名单 add（AppHost+PocDiscovery 双文件）+commit `feat(hmos): 生产证书身份装配切换——AppHost 签发器换 ProductionCertIssuer（NDK OpenSSL 运行时签发每设备唯一指纹）`

### 任务 7：NOTICE + vendored README + NAMING 入宪（docs 域）

目标：OpenSSL Apache-2.0 义务三件归位（THIRD_PARTY_NOTICES 节+vendored
README 已任务 2 落+许可全文归档）+本批新命名入宪。

Files:
- Modify: `THIRD_PARTY_NOTICES.md`
- Modify: `docs/NAMING.md`

Interfaces:
- Produces:
  - THIRD_PARTY_NOTICES.md：仓内许可归档索引前新增「OpenSSL（`harmonyos/`
    NDK 签发单点来源）」节——来源 openssl-library.org 源码包（版本+sha256
    锚 README）；许可证 Apache-2.0（全文原样归档 `harmonyos/entry/src/main/
    cpp/third_party/openssl/LICENSE`）；取入形态=libcrypto.a 静态链入
    libairlanecert.so+头文件随仓（Configure 裁剪构建参数属构建配置非源码
    修改——零源码修改声明如实）；义务口径：Apache-2.0 §4 随附许可全文
    （§4(a)）+NOTICE 归属（§4(d)——上游 NOTICE 文件若随源码包含则原样
    归档）+零修改标注（无 §4(b) 义务）；分发物形态=HAP 内静态链，许可全文
    随 THIRD_PARTY_NOTICES 分发（开源声明弹窗既有承载面零改动——SettingsPage
    开源声明行文案零触碰，i18n 375×3 零回退锚）。
  - NAMING.md：「鸿蒙域彩蛋入口命名」节（:832-853）后、「## 使用规则」
    （:854）前新增「鸿蒙域证书签发命名（NDK OpenSSL 身份签发）」节（照
    深色批节形态——导语+名称/类别/语义三列表）：
    `airlanecert`（napi 模块名，libairlanecert.so）、`issueIdentity`（napi
    导出面）、`CertSigner`（core 接口）、`IssuedPemPair`（core 接口）、
    `validateIssuedPemPair`（core 纯函数）、`ProductionCertIssuer`
    （netstack 类）、`CertSignerFFI`（netstack 类）、`fingerprintOfPem`
    （netstack 异步函数）、`cert_issuer.cpp/.h`+`napi_init.cpp`（cpp 源件）
    +`third_party/openssl/`（vendored 归档目录）。
- Consumes: 任务 2 vendored 产物（LICENSE/README——NOTICE 节引用锚）；
  NAMING.md :801-853（鸿蒙域节连续形态——彩蛋批节为最近先例）；
  THIRD_PARTY_NOTICES.md 既有三节结构（AirSend/Tonarink/归档索引——OpenSSL
  节为第四方源，插入归档索引节之前）。

步骤:
1. [ ] 实现（NOTICE 节+NAMING 节）。
2. [ ] 构建闸 0 错误+host 单测全绿（回归——纯 docs 零代码影响）。
3. [ ] 白名单 add（两文件）+commit `docs(hmos): OpenSSL 3.5 许可义务入 NOTICE 与证书签发批命名入宪`

### 任务 8：收口验证与销项（构建闸+host+i18n+grep 对账）

目标：全批验证面闭环——A/B/D/E/F 全绿+基线对账+销项 grep 清零。

Files:
- Modify: 按走查发现的缺口（Files 明列——预期零改动）

步骤:
1. [ ] 验证命令 A（host 全绿——392+新增全数，Tests run 总数回执对账词边界
   计数 E）+B（构建闸 0 错误）+D（i18n 三目录键名集合一致 375+`$r` 零悬空
   ——纯回归）+F（`.so` 双 abi 产出）。
2. [ ] grep 销项核验（仓库根执行）：`.so` import 隔离（`grep -rn
   "libairlanecert" harmonyos/entry/src/test/` 零命中+全仓唯一落点
   CertSignerFFI.ets）；过程词族（批次/原为/改为/曾/临时/占位待补）全仓
   ets/cpp/资源/commit 清零；双端零碰（`git diff main --stat -- macos
   windows` 空）；`git diff main --stat` 文件清单对照 File Structure 白名单
   （计划外零改动）；IdentityVault/HttpServerSubset/TlsOutboundClient/poc/
   零改动核验（PocDiscovery 改动仅限 P11 甲切换面——:773 一行+import 两行，
   其余零触碰）；NOTICE+NAMING 在位。
3. [ ] 模拟器终态复核（任务 6 冒烟三项重跑——fp 唯一性/恒定性/夹具互异）。
4. [ ] 走查全过即收口回执（预期零代码改动零 commit）；揭出缺口按白名单修复
   后 commit `fix(hmos): <缺口与根因>` 并复跑步骤 1-3。

### 任务 9：真机验证清单落档与全批收口回执（挂起维护）

目标：本批真机挂起项 6 条落档（真机挂起项专节维护——挂起≠完成）；全批
完成态回执（含 P11 裁定执行记录）。

Files:
- Modify: 无（挂起清单以本计划专节为单源；回执为交付物不入库）

步骤:
1. [ ] 真机验收清单核对落档（专节 6 项逐项挂起标注——与阶段 4 挂起 11 项
   的关系更新：其中「NDK FFI 证书签发（真机互传验收前置）」随本批落地转
   入本批挂起项 1-5 验收面）。
2. [ ] 全批收口回执：任务 1-8 完成态+验证证据（命令+结果）+遗留点+P11 裁定
   执行记录（甲——:773 切换与 import 面落点）。

## 验证命令（每任务通用闸——执行席 DevEco 环境跑，承袭彩蛋批口径）

- **A host 单测**（逻辑任务当前可验验收面）：
  ```bash
  cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' test --mode module -p product=default
  ```
  （`entry/src/test/` LocalUnit 形态；DEVECO_SDK_HOME 显式注入；存量基线
  392 it/48 文件全绿零回退+本批新增全数通过——基线系 main@b4358cb 实态词
  边界口径，任务 4/5 新增后总数回执实测）
- **B 构建闸**：
  ```bash
  cd harmonyos && DEVECO_SDK_HOME='<DevEco>/sdk' node '<DevEco>/tools/hvigor/bin/hvigorw.js' assembleHap --mode module -p product=default
  ```
  （SignHap 无签名配置跳过属预期——模拟器装机免签名）
- **C 模拟器装机冒烟**（装配任务验收面）：构建闸产物 HAP 经 DevEco Device
  Manager 模拟器装机→首启 bootstrap 身份打点/S01 引擎态→fp 唯一性+恒定性+
  夹具互异三项核验（任务 6/8 步骤明细）；走查结论不含协议面判断（模拟器
  netstack 平台缺陷承袭阶段 4 Constraint 14 口径）。
- **D i18n 键名集合一致性+键引用扫描**（任务 8 收口；仓库根执行；脚本承袭
  彩蛋批）：
  ```bash
  node -e 'const fs=require("fs");const keys=p=>new Set(JSON.parse(fs.readFileSync(p,"utf8")).string.map(s=>s.name));const b=keys("harmonyos/entry/src/main/resources/base/element/string.json"),z=keys("harmonyos/entry/src/main/resources/zh_CN/element/string.json"),e=keys("harmonyos/entry/src/main/resources/en_US/element/string.json");const same=(x,y)=>x.size===y.size&&[...x].every(k=>y.has(k));console.log(same(b,z)&&same(b,e)?"三目录键名集合一致 "+b.size:"键名集合不一致");process.exit(same(b,z)&&same(b,e)?0:1)'
  node -e 'const fs=require("fs"),path=require("path");const keys=new Set(JSON.parse(fs.readFileSync("harmonyos/entry/src/main/resources/base/element/string.json","utf8")).string.map(s=>s.name));const bad=[];const walk=d=>{for(const f of fs.readdirSync(d)){const p=path.join(d,f);if(fs.statSync(p).isDirectory()){walk(p);}else if(p.endsWith(".ets")){const t=fs.readFileSync(p,"utf8");for(const m of t.matchAll(/\$r\((.)app\.string\.([A-Za-z0-9_]+)\1\)/g)){if(!keys.has(m[2])){bad.push(p+":"+m[2]);}}}}};walk("harmonyos/entry/src/main/ets");console.log(bad.length===0?"页面 $r 键引用全部存在":"悬空引用 "+bad.join(", "));process.exit(bad.length===0?0:1)'
  ```
  （期望输出「三目录键名集合一致 375」+「页面 $r 键引用全部存在」——本批
  零 i18n 改动纯回归）
- **E host 基线词边界计数**（任务 4/5/8）：
  ```bash
  cd harmonyos && for f in entry/src/test/*.test.ets; do grep -cE "\bit\(" "$f"; done | awk '{s+=$1} END {print s}'
  ```
  （392 基线+新增对账——=hvigorw Tests run 数口径）
- **F NDK `.so` 产出核验**（任务 2/3/8）：
  ```bash
  unzip -l harmonyos/entry/build/default/outputs/default/*.hap | grep libairlanecert
  ```
  （期望 `libs/arm64-v8a/libairlanecert.so`+`libs/x86_64/libairlanecert.so`
  双份在位——产物路径形态以构建闸实测记录）

## 决策点

### BOSS 已裁定（不再开放）

| # | 议题 | 裁定 | 落点 |
|---|---|---|---|
| D-A | 签发路径 | 甲：NDK OpenSSL NAPI 单点（phase2 D1 甲，commit 1395861） | 任务 2/3 |
| D-B | 密钥算法 | RSA-2048（三端母本全 RSA-2048；12-11 稿 §11:1001 留裁决已消） | 任务 3 参数表 |
| D-C | 持久化 | asset（IdentityVault 已实现，B 稿 §10 定档——零重写仅换注入） | 任务 6 |
| D-D | 证书参数 | CN=设备别名/EKU serverAuth+clientAuth 双值/keyUsage digitalSignature+keyEncipherment/SHA-256 签名/3650 天/SAN 不填（E2 指纹校验不消费 SAN，从简） | 任务 3 参数表 |
| D-E | materializeKeyFile | 保留挂真机验证（http clientCert 通道启用时用） | 真机挂起 4 |
| — | PoC 夹具处置 | 保留供自检台诊断（PocDiscovery 消费），生产 AppHost 切 ProductionCertIssuer；夹具非生产身份 | 任务 6/P11 |

### 小M 工程定档（P 点——本计划定档，回执呈报知悉）

| # | 议题 | 定档 | 理由 |
|---|---|---|---|
| P1 | OpenSSL 版本与来源 | 3.5 LTS（openssl-library.org 官方源码包，Apache-2.0；3.0 LTS 已 EOL 2026-09，3.5 支持至 2030-04——计划时点最新补丁 3.5.10，任务 1 以当日可取最新 3.5.x 为准并记 sha256） | 当前唯一在支持长周期线；任务书 3.x Apache-2.0 口径内取最长支持线 |
| P2 | 链接方式 | libcrypto.a 静态链入 libairlanecert.so | .so 自包含——HAP 分发零运行时 .so 依赖、零动态库版本漂移面；Apache-2.0 义务静态链同等适用 |
| P3 | 裁剪面 | 仅 libcrypto（X509/RSA/EVP/PEM/BIO 全在 libcrypto；libssl TLS 协议栈零需求——TLS 承载归系统 TLSSocket）；Configure 基线 `no-shared no-tests no-apps no-docs no-comp no-zlib` | 签发单点能力面最小化；任务 1 试跑定稿记录实际参数集（超基线裁剪需上报） |
| P4 | napi 模块名 | `airlanecert`（libairlanecert.so） | 品牌前缀+能力词直白（命名纪律技术语义直白）；与 ohos 模块名 entry 解耦——napi 模块名独立单源 |
| P5 | CMake 最低版本 | DevEco Studio 26 Native 模板 `cmake_minimum_required` 实测值（任务 1 记录定稿；预计 3.16+） | 跟随工具链模板——自造版本号无依据 |
| P6 | DevEco native 接线 | entry/build-profile.json5 module `buildOption.externalNativeOptions`（path+abiFilters） | hvigor 原生构建标准通道（app 级 build-profile 除 tsImportSoCheck 校验开关外零改动） |
| P7 | `.so` 架构 | arm64-v8a（真机）+x86_64（模拟器）双 abi | 任务书建议；HarmonyOS 7 模拟器 x86_64+真机 arm64 覆盖 |
| P8 | vendored 形态 | 预编译静态库+头文件入仓（`third_party/openssl/{include,lib/<abi>,LICENSE,README}`——README 记来源 pin+sha256+Configure 命令行可复现）；预估双 abi libcrypto.a+头文件 15-25MB（T1 实跑后记实际字节数入 README）；审计口径：sha256 锚上游官方发布对照核验，README 记录来源 pin+Configure 命令可复现 | 构建机免 perl/网络依赖、hvigor 构建确定性；二进制入仓为 vendored 三方标准形态（来源可复现归档保 provenance） |
| P9 | 证书参数工程细化 | serial=128bit 随机正整数（三端母本随机 serial 惯例）；notBefore=now-1d（Windows 母本 DeviceIdentity.cs:60 形态，防设备时钟偏差）；keyUsage 标 critical（macOS 母本 CertificateManager.swift:129 形态）；私钥输出 PKCS#8（夹具同形态，TLSSecureOptions 兼容实证——rawfile/poc-identity-key.pem BEGIN PRIVATE KEY）；BasicConstraints CA:false 非关键（Windows 母本 :57 形态）；SubjectKeyIdentifier 不设（macOS 母本同无，win 有但非必须，从简）；有效期 3650d 对齐 macOS 母本（win AddYears(20) 为 .NET 默认，不继承） | D-D 之下的工程细节逐项对齐三端母本先例 |
| P10 | CN 取值时序与别名冻结 | `aliasProvider` 注入 `(): string => this.currentAlias()`（AppHost.ets:1469）；bootstrap 时序（vault load 先于引擎装配）下首签发通常取默认名「我的鸿蒙设备」；别名后续变更不重签（身份恒定防指纹漂移——CN 信息性字段，指纹才是身份单源） | CertIssuer.issue 参数语义=asset 槽位名（IdentityVault.ets:70 传 IDENTITY_ASSET_ALIAS），CN 走注入供给不改 IdentityVault；三端母本 CN 均常量、LocalSend 指纹为身份单源佐证 CN 信息性 |

### 计划层呈报（P11 协调席已裁定甲——2026-12-24；P12 工程定档呈报知悉）

| # | 议题 | 呈报 | 推荐 |
|---|---|---|---|
| P11 | 自检台 vault 诊断块 issuer 形态 | **协调席已裁定甲**（2026-12-24）：PocDiscovery:773 切 ProductionCertIssuer（一行+import），PoC 直读诊断块 :654/:762 零触碰。裁定依据：:773 `new IdentityVault(new PocCertIssuer(context))` 与生产共 `airlane-identity` asset 槽位，bootstrap 先行（EntryAbility.ets:48）使 PoC issuer 正常流程不可达（asset 命中即读生产身份），但生产签发前置失败窄路径（bootstrap 签发失败+用户进自检台）下夹具身份会回填生产槽位——下次重启生产 vault 载入夹具身份（每包同指纹），与「夹具非生产身份」原则相抵，甲消除该窄路径 | **甲（已裁定）** |
| P12 | host 测试面与 EKU 参数验收分工 | 任务书建议 host 测「EKU 参数校验」——经勘察 host 面不可达（EKU 常量单源在 C++，host 无证书解析面，cert.createX509Cert 为设备 API）：host 钉契约形态（参数透传/指纹绑定/错误面），证书参数内容级核验=任务 3 参数表代码评审+模拟器签发产物指纹形态合法（系统 cert 解析链路过=形态合法）+真机互传 TLS 握手对端接受（EKU/keyUsage 合法性行为实证） | 已按工程实际分工定档——如实呈报，非静默降级（验收面总量不减） |

## 降级预案（C 稿 PoC 任务书 :106-107 同源——NDK 链路受阻时）

- **触发条件**（任务 1/2/3 任一卡点且两次校准仍不通）：NDK 工具链缺失/
  clang triple 不达；perl 不可安装或 OpenSSL Configure 交叉编译失败；
  hvigor externalNativeOptions 构建不通；napi 装机 import 失败。
- **降级稳态**：现状 PoC 预置夹具形态延续（预置证书跑通握手链路，签发单点
  后置——证书生成是工程问题不是能力问题，C 稿口径）。降级期间
  IdentityVault/PocCertIssuer/AppHost 现状零改动即稳态；任务 4/5（纯逻辑件
  与断言组）与 NDK 阻塞解耦可先行（host 面独立价值：FFI 契约+形态校验钉面）。
- **呈报纪律**：降级显式呈报协调席→BOSS（安全模型影响=每设备唯一指纹缺失、
  每包同指纹模型延续——挂起项 2 不闭环），禁静默；呈报含卡点命令全文+报错
  原文+已试校准路径。恢复条件（卡点解除）后本批任务按序恢复执行。

## 真机挂起项专节（本批运行时验收的显式边界）

**host 单测+构建闸+模拟器冒烟为当前可验验收面；以下验收明确挂起真机
（HarmonyOS 7 设备到位后回执；挂起≠完成）：**

1. **asset 实际行为**：首启动签发入 asset/重启恒定加载/查询错误显式上抛不
   静默重建语义（IdentityVault.ets:63-80 既有链路的真机验收——含
   ACCESSIBILITY DEVICE_FIRST_UNLOCKED 形态）。
   **状态**：模拟器已实证存储/重组/指纹恒定——首启 query NotFound→add 成功
   零 out-of-range（四标签分片承载），重启 query res count:1 重组零重签，
   证书 PEM 与指纹逐字节恒定；查询错误显式上抛语义 host 断言钉死。
   真机复验仍挂起。
2. **签发唯一性**：两台真机指纹互异；同机清 asset 后重签指纹变化；指纹=
   证书 DER SHA-256 可离线 openssl 复算（`openssl x509 -fingerprint -sha256`
   对照——证书提取经互传握手对端或调试 Profile 导出，路径回执如实）。
   **状态**：模拟器已实证清 asset（卸包重装）后重签指纹互异（两次独立签发
   指纹不同且均非夹具值），指纹离线 openssl 复算已实证（s_client 提取
   server cert DER SHA-256=vault 指纹口径）；两台真机互异仍挂起。
3. **TLS 握手新证书**：鸿蒙↔Mac 端 AirLane、鸿蒙↔官方 LocalSend 手机版双向
   mTLS 握手（入端 HttpServerSubset.ets:250-259 双向认证+出端
   TlsOutboundClient.ets:356-364 出示+E2 指纹自比）——生产证书替换夹具后
   全链路（对端接受=EKU/keyUsage/参数行为实证，P12 验收分工落点）。
   **状态**：模拟器已实证签发产物承载 TLS 服务（listen/bind 53317 双向认证
   形态）+证书内容级参数核验（CN/有效期 -1d/+3650d/serial 128bit 正整数/
   keyUsage critical 双值/EKU 双值/CA:FALSE/SAN 不设，逐项吻合参数表）；
   握手对端接受归真机（P12 分工）。
4. **materializeKeyFile 链路**（D-E）：asset 取出明文 key 落沙箱临时文件+用后
   即删（IdentityVault.ets:86-110 保留面——http clientCert 通道启用时消费）。
5. **指纹漂移重建呈报**：asset 损坏→加载失败显式上抛→AppHost error 态如实
   呈现+对端重录信任口径（12-11 稿 §7.3:623-624 生命周期语义——非静默重建）。
6. **窄路径观察**：P11 甲已消除（自检台 vault 诊断与生产同 issuer，窄路径
   夹具回填风险不再存在）——本项如实标注消除态，无真机验收面。

**与既有挂起清单的关系**：阶段 4 挂起 11 项中第 1 项（阶段 3 承袭 8 项）内
「NDK FFI 证书签发（真机互传验收前置）」随本批落地转入本节 1-5 项验收面
（互传硬闸等其余承袭项维持原挂起）；深色批挂起 8 项零交集零影响。本批挂起
项 1-5 收口依赖真机互传验收批（统一验证模式回执；第 6 项已随 P11 甲消除）。
模拟器组播平台缺陷（addMembership 224.0.0.167 code=2301022，Constraint 14）
归阶段 4 承袭挂起面，与身份签发面隔离——模拟器冒烟三项（fp 唯一/恒定/
夹具互异）不受其阻塞，TLS TCP listen/bind 正常。

## 全批验收（完成判据）

- 任务 1-8 步骤 checkbox 全销项（TDD 红/绿顺序证据留任务 4/5 回执）。
- host 单测全绿：存量 392 it/48 文件基线零回退+本批新增全数通过（Tests run
  总数+词边界计数 E 对账回执）。
- 构建闸 0 错误；`.so` 双 abi 产出（验证命令 F）；模拟器冒烟三项（fp 唯一/
  恒定/夹具互异）回执（模拟器平台受阻项如实标注挂真机）。
- i18n 三目录键名集合一致 375×3+`$r` 零悬空（验证命令 D——纯回归）。
- 销项清单过：过程词零残留+双端零碰+`.so` import 单点隔离+计划外零改动
  （`git diff main --stat` 对照 File Structure）+NOTICE/NAMING 在位+白名单
  add 零 `-A`。
- 真机挂起 6 项如实标注（挂起≠完成，第 6 项已随 P11 甲消除）；P11 裁定
  执行记录与 P12 呈报结论入回执。

## 红线（实施中任何时点违反即停下上报）

- 双端零碰：`macos/`、`windows/` 任何文件改动即停下上报。
- IdentityVault 零重写：load/queryAsset/storeAsset/materializeKeyFile/
  cleanupKeyFile/asset 标签集/CertIssuer 签名任何改动即停下上报。
- 安全钉面零碰：E2 出端自比/入端双向认证/403 判序/PIN 链/门卫/TransferMachine
  任何语义改动即停下上报；**任何夹具回退静默路径**（签发失败转 PoC 身份不
  上抛）即停下上报——显式上抛是本批核心纪律。
- PoC 夹具与自检台 PoC 诊断面零删（rawfile 两 pem/PocIdentity/PocCertIssuer/
  PocHttpCompare/PocDiscovery 直读块）；P11 已裁定甲——处置仅限 :773 切换
  行+import 面两行，直读诊断块零触碰。
- host 基线回退（392 存量任一失败）或 i18n 键集漂移（≠375×3）即停下上报。
- `.so` import 渗入 `entry/src/test/` import 图即停下上报（host 测试崩塌面）。
- 证书参数偏离 D-D+P9 参数表（算法/位长/EKU/keyUsage/有效期/SAN/serial/
  输出形态任一项）即停下上报——参数表为唯一单源。
- OpenSSL 义务面：NOTICE 节+许可全文归档未落位前禁发版闸通过销项；vendored
  来源不可复现（README 缺 pin/sha256/命令行）即停下上报。
- 过程词零残留；新增命名先入 NAMING 宪章（任务 7）；零新 ohpm 依赖（需引新
  库停下上报协调席）。
- 施工入口闸：开工前查验 main@b4358cb 基线在位（host 392/48 文件+i18n
  375×3+rawfile 夹具双 pem）；基线漂移先停下上报修正再施工。NDK 链路卡点
  两次校准不通即停下上报进降级预案（禁静默绕行）。
