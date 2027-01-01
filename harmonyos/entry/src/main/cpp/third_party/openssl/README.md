# vendored OpenSSL（libcrypto/libssl 静态库，NDK 签发＋传输底座依赖）

本目录归档 OpenSSL 官方源码包交叉编译产物：`libairlanecert.so` 静态链
libcrypto.a（X509/RSA/EVP/PEM/BIO 签发能力面），`libairlanetrans.so`
静态链 libcrypto.a＋libssl.a（TLS 会话承载——SSL_CTX/SSL_accept/
SSL_connect）。构建机免 perl/网络依赖，hvigor 构建确定性由预编译
静态库保证。

## 来源 pin

| 项 | 值 |
|---|---|
| 上游 | OpenSSL 官方源码包（openssl-library.org/source/） |
| 版本 | 3.5.10（3.5 LTS 线，2026-12-01 发布，支持至 2030-04-08） |
| 下载 URL | https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz |
| 源码包 sha256 | `809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03`（与官方发布随附 `.sha256` 核验一致） |
| 许可证 | Apache-2.0（全文见本目录 `LICENSE`，与源码包 `LICENSE.txt` 原样一致） |

## 归档产物

| 路径 | 字节数 | sha256 |
|---|---|---|
| `lib/arm64-v8a/libcrypto.a`（ELF AArch64，真机） | 10,348,662 | `ea636438d7249d26076fa366fde90e9effdf50d633c2f3c6ffb6f988abbae3f8` |
| `lib/x86_64/libcrypto.a`（ELF X86-64，模拟器） | 10,540,026 | `d78e5ad30c9570ba5c9b848d1b50f7aee93f14120881b7b5cef93ee7f4f03849` |
| `lib/arm64-v8a/libssl.a`（ELF AArch64，真机） | 1,874,910 | `777eceabc851dee9d3e4b5a423ac8cbe0cb44818b3072a88b09456171a64e47a` |
| `lib/x86_64/libssl.a`（ELF X86-64，模拟器） | 1,918,942 | `147c97c2e3d93e2d6a761fed6a873a55bec1e56af53d3e9e44186cb77018e254` |
| `include/openssl/*.h` | 142 枚头文件 | Configure 安装产物（`make install_sw`，含 ssl.h/sslerr.h TLS 面） |

只取 libcrypto.a/libssl.a 与头文件；引擎与 provider 模块不在归档面
（静态归档能力面最小化）。libssl 与 libcrypto 同源同 Configure 基线
产物（`no-shared` 基线构建本就双产 libcrypto.a＋libssl.a）。

`include/openssl/configuration.h` 为 Configure 生成的构建产物（非上游
源码文件）：双 abi 生成结果仅 `RC4_INT` 定义一处相异（linux-aarch64
为 `unsigned char`，linux-x86_64 为 `unsigned int`），以目标宏条件式
表达，使单一 include 树对双 abi 均正确；其余 141 枚头文件双 abi 逐字节
一致。上游源码零修改。

## 复现命令（交叉编译）

工具链：DevEco Studio 26 自带 OpenHarmony NDK（llvm clang 15.0.4，
`<NDK>` = `<DevEco>/sdk/default/openharmony/native`）。构建环境：
MSYS 环境 perl（Unix 路径形态；Strawberry Perl 不适用——Configure 拒
非 Unix 路径 perl）＋ GNU Make 4.4.1。MSYS perl 需以 `PERL5LIB` 注入
ExtUtils::MakeMaker 族纯 Perl 模块补齐（并设
`MSYS2_ENV_CONV_EXCL=PERL5LIB` 防路径转换）。Windows 下 NDK 路径含
空格时以 8.3 短路径形态传入（如
`C:/PROGRA~1/Huawei/DEVECO~1/sdk/default/OPENHA~1/native`）。

双 abi 各自独立源码树（解包两份 openssl-3.5.10），Configure 裁剪基线
`no-shared no-tests no-apps no-docs no-comp no-zlib`（仅静态 libcrypto
能力面，零超裁）。

arm64-v8a：

```bash
perl Configure linux-aarch64 no-shared no-tests no-apps no-docs no-comp no-zlib \
  --prefix=<out-arm64> \
  --cross-compile-prefix=<NDK>/llvm/bin/ \
  CC=clang CXX=clang++ AR=llvm-ar RANLIB=llvm-ranlib \
  CFLAGS="-O3 -Wall --target=aarch64-unknown-linux-ohos --sysroot=<NDK>/sysroot"
make -j8 && make install_sw
```

x86_64：

```bash
perl Configure linux-x86_64 no-shared no-tests no-apps no-docs no-comp no-zlib \
  --prefix=<out-x64> \
  --cross-compile-prefix=<NDK>/llvm/bin/ \
  CC=clang CXX=clang++ AR=llvm-ar RANLIB=llvm-ranlib \
  CFLAGS="-O3 -Wall --target=x86_64-unknown-linux-ohos --sysroot=<NDK>/sysroot"
make -j8 && make install_sw
```

产物映射：arm64 安装树 `lib/libcrypto.a`＋`lib/libssl.a` →
`lib/arm64-v8a/`；x86_64 安装树 `lib64/libcrypto.a`＋`lib64/libssl.a`
（Configure 对 linux-x86_64 目标的 libdir 形态）→ `lib/x86_64/`；头
文件取安装树 `include/openssl/` 全集。

上游无 ohos 官方 Configure 目标（NOTES-ANDROID.md 仅 android 族），
`linux-aarch64`/`linux-x86_64` 目标＋OHOS clang triple/sysroot 为
OpenHarmony third_party_openssl 同族推荐形态。
