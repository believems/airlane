// airlanecert napi 模块：证书身份签发导出面。
// issueIdentity(alias: string): Promise<{certPem: string; keyPem: string}>
// 签发在 async_work worker 线程执行（RSA keygen 不阻塞 ArkTS 线程）；
// 私钥 PEM 仅经 Promise 结果交付 ArkTS 调用方（asset 持久化链路消费），
// C++ 侧零日志零 UI；失败显式 reject，零静默降级。
#include "cert_issuer.h"
#include "napi/native_api.h"

#include <openssl/crypto.h>

#include <string>

namespace {

// async_work 上下文：入参/产物/错误随 work 生命周期，Complete 内释放。
struct IssueWorkContext {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string alias;
    std::string certPem;
    std::string keyPem;
    std::string err;
    bool ok = false;
};

std::string ReadStdString(napi_env env, napi_value value)
{
    size_t len = 0;
    napi_get_value_string_utf8(env, value, nullptr, 0, &len);
    std::string result(len + 1, '\0');
    napi_get_value_string_utf8(env, value, &result[0], len + 1, &len);
    result.resize(len);
    return result;
}

// worker 线程：OpenSSL 签发（不触碰 napi env）。
void ExecuteIssue(napi_env env, void* data)
{
    auto* ctx = static_cast<IssueWorkContext*>(data);
    ctx->ok = airlane::IssueIdentity(ctx->alias, ctx->certPem, ctx->keyPem,
                                     ctx->err);
}

void ReleaseContext(napi_env env, IssueWorkContext* ctx)
{
    if (ctx->work != nullptr) {
        napi_delete_async_work(env, ctx->work);
    }
    if (!ctx->keyPem.empty()) {
        OPENSSL_cleanse(&ctx->keyPem[0], ctx->keyPem.size());
    }
    delete ctx;
}

napi_value RejectWithError(napi_env env, napi_deferred deferred,
                           napi_value promise, const std::string& message)
{
    napi_value messageValue = nullptr;
    napi_create_string_utf8(env, message.c_str(), message.size(), &messageValue);
    napi_value error = nullptr;
    napi_create_error(env, nullptr, messageValue, &error);
    napi_reject_deferred(env, deferred, error);
    return promise;
}

// ArkTS 线程：resolve {certPem, keyPem} 或 reject Error(err)。
void CompleteIssue(napi_env env, napi_status status, void* data)
{
    auto* ctx = static_cast<IssueWorkContext*>(data);
    if (status == napi_ok && ctx->ok) {
        napi_value certPem = nullptr;
        napi_value keyPem = nullptr;
        napi_create_string_utf8(env, ctx->certPem.c_str(), ctx->certPem.size(),
                                &certPem);
        napi_create_string_utf8(env, ctx->keyPem.c_str(), ctx->keyPem.size(),
                                &keyPem);
        napi_value result = nullptr;
        napi_create_object(env, &result);
        napi_set_named_property(env, result, "certPem", certPem);
        napi_set_named_property(env, result, "keyPem", keyPem);
        napi_resolve_deferred(env, ctx->deferred, result);
    } else {
        std::string message = (status != napi_ok)
                                  ? "签发任务执行失败（napi async_work）"
                                  : ctx->err;
        napi_value messageValue = nullptr;
        napi_create_string_utf8(env, message.c_str(), message.size(),
                                &messageValue);
        napi_value error = nullptr;
        napi_create_error(env, nullptr, messageValue, &error);
        napi_reject_deferred(env, ctx->deferred, error);
    }
    ReleaseContext(env, ctx);
}

napi_value RejectWithTypeError(napi_env env, napi_deferred deferred,
                               napi_value promise, const char* message)
{
    napi_value messageValue = nullptr;
    napi_create_string_utf8(env, message, NAPI_AUTO_LENGTH, &messageValue);
    napi_value error = nullptr;
    napi_create_type_error(env, nullptr, messageValue, &error);
    napi_reject_deferred(env, deferred, error);
    return promise;
}

napi_value IssueIdentityBinding(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    napi_deferred deferred = nullptr;
    napi_value promise = nullptr;
    napi_create_promise(env, &deferred, &promise);

    napi_valuetype type = napi_undefined;
    if (argc < 1 || napi_typeof(env, args[0], &type) != napi_ok ||
        type != napi_string) {
        return RejectWithTypeError(env, deferred, promise,
                                   "alias 必须为非空字符串");
    }
    std::string alias = ReadStdString(env, args[0]);
    if (alias.empty()) {
        return RejectWithTypeError(env, deferred, promise,
                                   "alias 必须为非空字符串");
    }

    auto* ctx = new IssueWorkContext();
    ctx->deferred = deferred;
    ctx->alias = alias;

    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "airlanecert:issueIdentity", NAPI_AUTO_LENGTH,
                            &resourceName);
    if (napi_create_async_work(env, nullptr, resourceName, ExecuteIssue,
                               CompleteIssue, ctx, &ctx->work) != napi_ok) {
        delete ctx;
        return RejectWithError(env, deferred, promise,
                               "签发任务创建失败（napi async_work）");
    }
    if (napi_queue_async_work(env, ctx->work) != napi_ok) {
        ReleaseContext(env, ctx);
        return RejectWithError(env, deferred, promise,
                               "签发任务入队失败（napi async_work）");
    }
    return promise;
}

} // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor desc[] = {
        { "issueIdentity", nullptr, IssueIdentityBinding, nullptr, nullptr,
          nullptr, napi_default, nullptr }
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
EXTERN_C_END

static napi_module airlanecertModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "airlanecert",
    .nm_priv = ((void*)0),
    .reserved = { 0 },
};

extern "C" __attribute__((constructor)) void RegisterAirlanecertModule(void)
{
    napi_module_register(&airlanecertModule);
}
