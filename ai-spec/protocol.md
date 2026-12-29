# LocalSend v2.2 协议核实要点

实现任何协议面前必读。规范源：https://github.com/localsend/protocol（v2.2）。
本文件是核实后的实施要点，与规范冲突时以规范为准并回写本文件。

## 网络常量

| 项 | 值 |
|---|---|
| 发现（UDP 组播） | `224.0.0.167:53317`（组播组 224.0.0.0/24） |
| 传输（TCP HTTP） | `53317`（TCP/UDP 同端口，均可配置） |
| 备用发现（Legacy） | 向所有本地 IP 逐个 `POST /register` |
| 传输加密 | HTTPS 自签证书（每设备即时生成） |
| Web 分享（浏览器） | 独立明文 HTTP 服务，端口 `53319`（双端一致，不与 53317 主服务混挂） |

注意：发现走 UDP 组播，**不是 mDNS/DNS-SD**，无服务名与 TXT 记录。

## 设备信息对象（register/announce 通用）

```
alias（设备别名）、version（协议版本 "2.0"）、deviceModel（可空）、
deviceType（可空）、fingerprint、port、protocol、download（可选，默认 false）、
announce（仅组播 announce 携带，true 才触发对端回应）
```

- fingerprint = HTTPS 证书的 **SHA-256 哈希**；HTTP 模式下为随机字符串
  （避免自我发现）
- deviceType 枚举含 mobile/desktop/headless/web/server

## API 端点（`/api/localsend/v2/`）

| 端点 | 方法 | 作用 |
|---|---|---|
| `/register` | POST | 发现注册（双向） |
| `/prepare-upload` | POST | 上传前元数据协商（可带 `?pin=`） |
| `/upload?sessionId=&fileId=&token=` | POST | 发送二进制文件体，可并行 |
| `/cancel?sessionId=` | POST | 取消会话 |
| `/prepare-download` | POST | 反向传输：请求文件元数据（可带 `?sessionId=`、`?pin=`） |
| `/download?sessionId=&fileId=` | GET | 反向传输：获取二进制数据（浏览器下载场景） |
| `/info` | GET | 调试（旧发现路由，已被 register 取代） |

文件传输为纯二进制 body，无 multipart。

`/register` 响应形态（双向）：接收方回 **200 + 本机 DeviceInfo JSON**（与请求体
同构的设备信息对象，回应方亦出示自身信息），非 204 空体；请求体不可解析回 400。
官方 LocalSend 与 macOS 母本 `HTTPTransferServer` register（200+RegisterDto）同形态。

## prepare-upload 结构

- 请求：`info`（设备信息）+ `files` 映射：`id`、`fileName`、`size`、`fileType`、
  `sha256`（可空）、`preview`（可空）、`metadata`（可空，含 modified/accessed——
  均为可空 **ISO 8601 日期时间字符串**，如 `"2021-01-01T12:34:56Z"`，非数值时间戳；
  官方规范 localsend/protocol 钉值，Windows 母本 `FileMetadataDto` 以 `ToString("O")` 同形态）
- 响应：`sessionId` + 文件 ID→token 映射
- 接收方可全收/部分收/拒绝（只回接受的文件 token）

## 客户端证书（事实标准）

- 官方 LocalSend main（网络层已迁 Rust，`packages/core`）：发送方在所有出站
  HTTPS 请求中出示客户端证书；接收方在 Web 分享关闭（默认）时于 TLS 握手层
  **强制**要求客户端证书。`/prepare-upload` 请求体指纹与所出示证书不一致时
  返回 403。
- LocalSendDotNet（本仓 Windows 端协议库，上游 `kusutori/Tonarink`）行为一致：
  `Transport/V2Server.cs` 的 `RegisterAsync` 与 `PrepareUploadAsync` 在
  `EnableHttps`（默认 true）下要求客户端证书且指纹匹配，校验先于 PIN 与访问
  策略；没有「HTTPS 但容忍匿名」的配置档。
- 对本项目的含义：macOS 发送侧必须在被要求时出示与监听端同一张证书的身份，
  `info.fingerprint` = 该证书 DER 的 SHA-256；身份须持久化，否则重启后指纹
  漂移会被对端当作伪装。
- HarmonyOS 服务端二档约束（netstack `TLSSocketServer` 平台限制，接收侧偏离
  上述「TLS 握手层强制客户端证书」事实标准）：`isBidirectionalAuthentication`
  仅二档——TWO_WAY 按系统预置 CA 验客户端证书链，自签对端必遭 `unknown_ca`
  拒；NONE（false）不索取客户端证书。无「强制呈现＋免链校验」中间档
  （`skipRemoteValidation` 服务端 TLS 1.2 路径不消费，真机＋模拟器实证），
  `ca` 仅预置信任锚、首触对端证书不可知。故 HarmonyOS 接收侧取 NONE 档
  （macOS 母本 `peer_authentication_required(false)` 同语义），身份钉扎退应用层
  payload 自述指纹（`register`/`prepare-upload` 空指纹 fail-closed 403，非空放行），
  不做证书指纹比对。出向经 `TLSSocket` `skipRemoteValidation`＋握手后
  `getRemoteCertificate` DER SHA-256 指纹自比钉扎（零 CA＝macOS SessionDelegate
  语义），`message`/`close`/`error` 事件订阅于 `bind` 成功后注册（d.ts 契约）。
  不取 `@ohos.net.http`：自定义 `remoteValidation` 回调与 `CURLOPT_SSL_VERIFYHOST=2`
  并存（netstack `http_exec.cpp` `SetServerSSLCertOption` 非 skip 档强制主机名校验），
  无 SAN 自签证书主机名必败、无分离控制选项。
  发送侧出示证书义务不变；接收侧证书强制为平台约束下的显式偏离（BOSS 2026-12-26 采纳）。

出处（核实日期 2026-12-09）：官方仓库 `localsend/localsend` main 的
`packages/core/src/http/client/mod.rs`、`packages/core/src/http/server/mod.rs`、
`packages/core/src/http/server/v2.rs`；LocalSendDotNet 的 `Transport/V2Server.cs`、
`Transport/V2HttpClient.cs`、`Security/DeviceIdentity.cs`。

## PIN 验证

- 通过查询参数 `?pin=123456` 传入；错误/缺失返回 **401**
- 接收方开启 PIN 后，发送方 prepare-upload 必须带 pin

## 错误码

204（成功无内容）/ 400 / 401（PIN 错误）/ 403 / 409 / 422（sha256 校验失败）/
429 / 500

## 会话时序

**Upload 流**：
1. 启动时发组播 announce（announce=true 才触发响应）
2. 对端回 POST /register（或组播回退）
3. 发送方 POST /prepare-upload（元数据）
4. 接收方返回 sessionId + 每文件 token
5. 并行 POST /upload 传各文件（sha256 校验失败返回 422）
6. POST /cancel 可中止

**Download 流**（接收方无 LocalSend 时）：
发送方开独立明文 HTTP 服务器（端口 53319）→ 浏览器访问
`http://<ip>:53319` → POST /prepare-download 获取列表（可带 sessionId
刷新恢复）→ GET /download 并行取文件。

**关键约束**：Download API（浏览器下载）必须走**未加密 HTTP**——浏览器拒绝
自签证书。Web 分享监听生命周期为**分享开启期间**（双端一致）：分享开→
监听 53319，分享关→停止监听且端口释放，随下次开启重绑；53319 固定
不做配置。

## 兼容性

- 现有 LocalSend 客户端（含移动端）均在 v2.2；v3 仍在草案阶段，AirLane
  首版对齐 v2.2
- 兼容验证方式：手机 LocalSend ↔ AirLane 双向发/收实测
