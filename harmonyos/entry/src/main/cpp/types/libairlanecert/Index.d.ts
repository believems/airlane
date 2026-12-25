/**
 * libairlanecert.so napi 导出面类型声明（与 cpp/napi_init.cpp 注册面一致）：
 * issueIdentity 在 async_work worker 线程执行 OpenSSL 签发，ArkTS 线程
 * resolve {certPem, keyPem} / reject Error（错误串零 PEM 内容）。
 */
export function issueIdentity(alias: string): Promise<{ certPem: string; keyPem: string }>;
