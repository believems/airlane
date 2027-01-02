using System.Diagnostics;
using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json.Serialization.Metadata;
using LocalSendDotNet.Protocol.V2;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Connections;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.AspNetCore.Server.Kestrel.Core;
using Microsoft.AspNetCore.Server.Kestrel.Https;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace LocalSendDotNet;

/// <summary>prepare 裁决结果；DeclineReason 仅在策略自动拒绝（403）时非 Unspecified（写出原因头）。</summary>
internal sealed record PrepareOutcome(
    HttpStatusCode StatusCode,
    PrepareUploadResponseDto? Response = null,
    string? Message = null,
    TransferDeclineReason DeclineReason = TransferDeclineReason.Unspecified);

internal sealed class V2Server(
    LocalSendOptions options,
    DeviceIdentity identity,
    Func<DeviceInfoDto> localInfo,
    Func<DeviceInfoDto, IPAddress, string?, Task> onRegister,
    Func<PrepareUploadRequestDto, IPAddress, string?, bool, bool, CancellationToken, Task<PrepareOutcome>> onPrepare,
    Func<string, string, string, IPAddress, Stream, long?, CancellationToken, Task<HttpStatusCode>> onUpload,
    Func<string, IPAddress, CancellationToken, Task<bool>> onCancel,
    ILogger logger) : IAsyncDisposable
{
    private readonly object _pinGate = new();
    private readonly Dictionary<IPAddress, (int Count, DateTimeOffset LockedUntil)> _pinAttempts = new();
    private WebApplication? _application;

    /// <summary>运行时实际监听 TCP 端口（StartAsync 成功即定值；意图口 options.Port 的运行时对偶）。</summary>
    internal int? EffectivePort { get; private set; }

    public async Task StartAsync(CancellationToken cancellationToken)
    {
        // 默认口按备选链逐候选尝试（占用即弃、重建实例重试）；显式改口仅单候选
        // （尊重用户意图，占用即终态）。全链耗尽抛 PortUnavailableException（终态载体，
        // 候选链清单见 Candidates）。非占用异常（证书/参数/IO 类）换口不可解，不进备选直接上抛。
        var candidates = CandidateListenPorts(options);
        Exception? lastBindFailure = null;
        foreach (var candidate in candidates)
        {
            var app = BuildCandidate(candidate);
            try { await app.StartAsync(cancellationToken).ConfigureAwait(false); }
            catch (Exception exception) when (ContainsAddressInUse(exception))
            {
                lastBindFailure = exception;
                // 失败候选即弃：Kestrel 绑定失败后实例不可复用，完整重建是启动路径一次性毫秒级成本。
                await app.DisposeAsync().ConfigureAwait(false);
                continue;
            }
            catch
            {
                await app.DisposeAsync().ConfigureAwait(false);
                throw;
            }

            EffectivePort = candidate;
            // 簿记：仅成功候选落入字段——DisposeAsync 对 null 短路，字段恒指唯一活实例，
            // 备选循环不产生半启动实例泄漏。
            _application = app;
            return;
        }

        Debug.Assert(lastBindFailure is not null); // 候选链恒非空：全链耗尽必经至少一次占用失败
        throw new PortUnavailableException(candidates[0], candidates, lastBindFailure!);
    }

    private WebApplication BuildCandidate(int port)
    {
        var builder = WebApplication.CreateSlimBuilder(new WebApplicationOptions
        {
            ApplicationName = typeof(V2Server).Assembly.FullName,
            EnvironmentName = Environments.Production
        });
        builder.Logging.ClearProviders();
        builder.WebHost.ConfigureKestrel(server =>
        {
            server.Limits.MaxRequestBodySize = null;
            server.ListenAnyIP(port, listen =>
            {
                listen.Protocols = HttpProtocols.Http1;
                if (options.EnableHttps)
                {
                    listen.UseHttps(https =>
                    {
                        https.ServerCertificate = identity.Certificate;
                        https.ClientCertificateMode = ClientCertificateMode.AllowCertificate;
                        https.ClientCertificateValidation = static (_, _, _) => true;
                    });
                }
            });
        });

        var app = builder.Build();
        app.MapPost(V2Constants.BasePath + "/register", RegisterAsync);
        app.MapGet(V2Constants.BasePath + "/info", InfoAsync);
        app.MapPost(V2Constants.BasePath + "/prepare-upload", PrepareUploadAsync);
        app.MapPost(V2Constants.BasePath + "/upload", UploadAsync);
        app.MapPost(V2Constants.BasePath + "/cancel", CancelAsync);
        return app;
    }

    /// <summary>
    /// TCP 监听备选候选序列：默认口（未显式改口）走四段链，显式口仅单候选。
    /// 随机高位口生产随机取值一次（避免扫描变端口风暴）；
    /// <see cref="LocalSendOptions.RandomHighPort"/> internal 仅供测试注入定值。
    /// </summary>
    internal static IReadOnlyList<int> CandidateListenPorts(LocalSendOptions options)
    {
        if (options.Port != LocalSendOptions.DefaultPort)
            return [options.Port];

        return
        [
            LocalSendOptions.DefaultPort,         // 首选：自选偏离口，避让官方客户端默认口
            LocalSendOptions.DefaultWebSharePort, // WebShare 明文口：互抢先绑先得，零特判
            V2Constants.DiscoveryPort,            // 官方客户端默认口兜底
            (options.RandomHighPort is null or 0) ? Random.Shared.Next(49152, 65536) : options.RandomHighPort.Value,
        ];
    }

    private async Task RegisterAsync(HttpContext context)
    {
        if (!ConfigureRequestLimit(context, 64 * 1024))
            return;
        var payload = await ReadJsonAsync(context, V2JsonContext.Default.DeviceInfoDto).ConfigureAwait(false);
        if (payload is null)
            return;
        var certificate = await context.Connection.GetClientCertificateAsync(context.RequestAborted).ConfigureAwait(false);
        var certificateFingerprint = certificate is null ? null : DeviceIdentityStore.Fingerprint(certificate);
        if (options.EnableHttps && (certificate is null || !DeviceIdentityStore.ValidatePeerCertificate(certificate, payload.Fingerprint)))
        {
            LogRegisterCertificateRejectionDiagnostic(context, certificate, payload.Fingerprint);
            logger.LogWarning("Ignoring spoofed register fingerprint from {Address}", context.Connection.RemoteIpAddress);
            await WriteErrorAsync(context, HttpStatusCode.Forbidden, CoreText.ClientFingerprintMismatch).ConfigureAwait(false);
            return;
        }
        else
        {
            await onRegister(payload, RemoteAddress(context), certificateFingerprint).ConfigureAwait(false);
        }

        var info = localInfo();
        await context.Response.WriteAsJsonAsync(new RegisterResponseDto
        {
            Alias = info.Alias,
            Version = info.Version,
            DeviceModel = info.DeviceModel,
            DeviceType = info.DeviceType,
            Fingerprint = info.Fingerprint,
            Download = false
        }, V2JsonContext.Default.RegisterResponseDto, contentType: null, context.RequestAborted).ConfigureAwait(false);
    }

    /// <summary>
    /// mTLS 协查诊断（纯日志、零行为影响）：仅在 register 403 拒绝已判定后调用，
    /// 按 <see cref="DeviceIdentityStore.ValidatePeerCertificate"/> 同一策略复算，
    /// 区分拒绝分支（证书缺失 / 链校验失败 / 指纹不等），并同笔对照「TLS 客户端
    /// 证书 SHA256(RawData)」与「register 宣告指纹」两值。指纹非秘密可落日志；
    /// PIN 是秘密，任何分支均不落。复算仅在拒绝路径执行，判定表达式与响应行为不变。
    /// 本诊断保留为低频安全事件日志——403 本身即异常事件（证书缺失/不符的
    /// register 尝试值得留痕），非日志噪声；PIN 恒不落。
    /// </summary>
    private void LogRegisterCertificateRejectionDiagnostic(HttpContext context, X509Certificate2? certificate, string? announcedFingerprint)
    {
        var remote = context.Connection.RemoteIpAddress;
        var announced = TruncateForLog(announcedFingerprint);
        if (certificate is null)
        {
            logger.LogWarning(
                "mTLS register 403 diagnostic: client certificate missing (remote {Remote}, announced fingerprint {AnnouncedFingerprint})",
                remote, announced);
            return;
        }

        // 与 ValidatePeerCertificate 第一步一致：有效期 + 自签前置检查
        var now = DateTimeOffset.UtcNow;
        string? precheck = null;
        if (now < certificate.NotBefore)
            precheck = "notBefore";
        else if (now > certificate.NotAfter)
            precheck = "notAfter";
        else if (!StringComparer.Ordinal.Equals(certificate.Subject, certificate.Issuer))
            precheck = "subject-issuer-mismatch";

        // 与 ValidatePeerCertificate 第二步一致：CustomRootTrust + 证书自身入信任库 + 免吊销
        using var chain = new X509Chain();
        chain.ChainPolicy.TrustMode = X509ChainTrustMode.CustomRootTrust;
        chain.ChainPolicy.CustomTrustStore.Add(certificate);
        chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
        var chainBuilt = chain.Build(certificate);
        var chainStatus = TruncateForLog(string.Join("; ", chain.ChainStatus.Select(static status => $"{status.Status}: {status.StatusInformation.Trim()}")));

        var certificateFingerprint = DeviceIdentityStore.Fingerprint(certificate);
        if (precheck is not null || !chainBuilt)
        {
            logger.LogWarning(
                "mTLS register 403 diagnostic: chain validation failed (remote {Remote}; precheck {Precheck}, chainBuilt {ChainBuilt}, X509ChainStatus [{ChainStatus}]; certificate SHA256/RawData {CertificateFingerprint}, announced fingerprint {AnnouncedFingerprint})",
                remote, precheck, chainBuilt, chainStatus, certificateFingerprint, announced);
            return;
        }

        if (announcedFingerprint is not null && !StringComparer.OrdinalIgnoreCase.Equals(certificateFingerprint, announcedFingerprint))
        {
            logger.LogWarning(
                "mTLS register 403 diagnostic: fingerprint mismatch (remote {Remote}; certificate SHA256/RawData {CertificateFingerprint}, announced fingerprint {AnnouncedFingerprint})",
                remote, certificateFingerprint, announced);
            return;
        }

        // 判定已拒绝而复算通过：策略内条件无法解释拒绝（理论不可达，防诊断误导才落出）
        logger.LogWarning(
            "mTLS register 403 diagnostic: re-evaluation passed — rejection unexplained by chain/fingerprint policy (remote {Remote}; certificate SHA256/RawData {CertificateFingerprint}, announced fingerprint {AnnouncedFingerprint})",
            remote, certificateFingerprint, announced);
    }

    /// <summary>诊断日志防洪泛截断：恶意对端可宣告超长指纹或堆叠链状态，超长值截到诊断可读长度。</summary>
    private static string? TruncateForLog(string? value) =>
        value is null || value.Length <= 512 ? value : value[..512] + $"... (truncated from {value.Length} chars)";

    private Task InfoAsync(HttpContext context)
    {
        var info = localInfo();
        return context.Response.WriteAsJsonAsync(new RegisterResponseDto
        {
            Alias = info.Alias,
            Version = info.Version,
            DeviceModel = info.DeviceModel,
            DeviceType = info.DeviceType,
            Fingerprint = info.Fingerprint,
            Download = false
        }, V2JsonContext.Default.RegisterResponseDto, contentType: null, context.RequestAborted);
    }

    private async Task PrepareUploadAsync(HttpContext context)
    {
        var remote = RemoteAddress(context);
        if (!ConfigureRequestLimit(context, options.MaxPrepareRequestBytes))
            return;
        var payload = await ReadJsonAsync(context, V2JsonContext.Default.PrepareUploadRequestDto).ConfigureAwait(false);
        if (payload is null)
            return;
        if (payload.Files.Count == 0)
        {
            await WriteErrorAsync(context, HttpStatusCode.BadRequest, CoreText.AtLeastOneItem).ConfigureAwait(false);
            return;
        }
        if (payload.Info.Port is < 1 or > ushort.MaxValue || string.IsNullOrWhiteSpace(payload.Info.Alias) ||
            !IsFingerprint(payload.Info.Fingerprint) ||
            (!StringComparer.OrdinalIgnoreCase.Equals(payload.Info.Protocol, "http") && !StringComparer.OrdinalIgnoreCase.Equals(payload.Info.Protocol, "https")))
        {
            await WriteErrorAsync(context, HttpStatusCode.BadRequest, CoreText.InvalidSenderMetadata).ConfigureAwait(false);
            return;
        }
        if (payload.Files.Any(static pair => pair.Value.Size < 0 || string.IsNullOrWhiteSpace(pair.Value.FileName) ||
            string.IsNullOrWhiteSpace(pair.Value.FileType) || !StringComparer.Ordinal.Equals(pair.Key, pair.Value.Id)))
        {
            await WriteErrorAsync(context, HttpStatusCode.BadRequest, CoreText.InvalidFileMetadata).ConfigureAwait(false);
            return;
        }
        if (payload.Files.Count > options.MaxIncomingItemsPerTransfer || ExceedsTransferLimit(payload.Files.Values, options.MaxIncomingTransferBytes))
        {
            await WriteErrorAsync(context, HttpStatusCode.RequestEntityTooLarge, CoreText.TransferLimitExceeded).ConfigureAwait(false);
            return;
        }

        var certificate = await context.Connection.GetClientCertificateAsync(context.RequestAborted).ConfigureAwait(false);
        var certFingerprint = certificate is null ? null : DeviceIdentityStore.Fingerprint(certificate);
        if (options.EnableHttps && (certificate is null || !DeviceIdentityStore.ValidatePeerCertificate(certificate, payload.Info.Fingerprint)))
        {
            await WriteErrorAsync(context, HttpStatusCode.Forbidden, CoreText.ClientFingerprintMismatch).ConfigureAwait(false);
            return;
        }
        if (!CheckPin(context, remote))
            return;

        var outcome = await onPrepare(payload, remote, certFingerprint, false, true, context.RequestAborted).ConfigureAwait(false);
        context.Response.StatusCode = (int)outcome.StatusCode;
        // 策略自动拒绝的原因头（AirLane 扩展，官方对端按 HTTP 语义忽略未知头）：
        // 只在 prepare 拒绝终态且原因非 Unspecified 时写出；指纹不匹配 403、PIN 401、
        // 决策超时 408 与手点拒绝均不带（对应路径不经 onPrepare 或携带 Unspecified）。
        if (outcome.DeclineReason != TransferDeclineReason.Unspecified)
            context.Response.Headers[TransferDeclineReasons.HeaderName] = TransferDeclineReasons.ToWireValue(outcome.DeclineReason);
        if (outcome.Response is not null)
            await context.Response.WriteAsJsonAsync(outcome.Response, V2JsonContext.Default.PrepareUploadResponseDto, contentType: null, context.RequestAborted).ConfigureAwait(false);
        else if (outcome.Message is not null)
            await context.Response.WriteAsJsonAsync(new ErrorResponseDto { Message = outcome.Message }, V2JsonContext.Default.ErrorResponseDto, contentType: null, context.RequestAborted).ConfigureAwait(false);
    }

    private async Task UploadAsync(HttpContext context)
    {
        var query = context.Request.Query;
        if (!query.TryGetValue("sessionId", out var sessionId) || !query.TryGetValue("fileId", out var fileId) || !query.TryGetValue("token", out var token))
        {
            await WriteErrorAsync(context, HttpStatusCode.BadRequest, CoreText.UploadCredentialsMissing).ConfigureAwait(false);
            return;
        }
        var status = await onUpload(sessionId.ToString(), fileId.ToString(), token.ToString(), RemoteAddress(context), context.Request.Body, context.Request.ContentLength, context.RequestAborted).ConfigureAwait(false);
        // 上传令牌 403 结构性不携带 X-AirLane-Decline-Reason：原因头只在
        // PrepareUploadAsync 的 PrepareOutcome 写出（策略拒绝只发生在 prepare
        // 裁决；上传阶段的 403 是凭证校验，无策略语义）。
        context.Response.StatusCode = (int)status;
    }

    private async Task CancelAsync(HttpContext context)
    {
        if (!context.Request.Query.TryGetValue("sessionId", out var sessionId))
        {
            await WriteErrorAsync(context, HttpStatusCode.BadRequest, CoreText.SessionIdMissing).ConfigureAwait(false);
            return;
        }
        context.Response.StatusCode = await onCancel(sessionId.ToString(), RemoteAddress(context), context.RequestAborted).ConfigureAwait(false)
            ? StatusCodes.Status200OK
            : StatusCodes.Status404NotFound;
    }

    private bool CheckPin(HttpContext context, IPAddress remote)
    {
        if (options.ReceivePin is null)
            return true;
        // ConcurrentDictionary protects individual operations, not the
        // read/check/increment or successful-reset sequence. Serialize this
        // small in-memory decision so parallel wrong PINs cannot lose counts
        // or overwrite the lock established by another request.
        lock (_pinGate)
        {
            var now = DateTimeOffset.UtcNow;
            _pinAttempts.TryGetValue(remote, out var attempts);
            if (attempts.Count >= 3 && attempts.LockedUntil > now)
            {
                context.Response.StatusCode = StatusCodes.Status429TooManyRequests;
                return false;
            }
            if (attempts.Count >= 3)
                attempts = (0, DateTimeOffset.MinValue);
            var supplied = context.Request.Query["pin"].ToString();
            if (StringComparer.Ordinal.Equals(supplied, options.ReceivePin))
            {
                _pinAttempts.Remove(remote);
                return true;
            }
            if (supplied.Length > 0)
            {
                var count = attempts.Count + 1;
                _pinAttempts[remote] = (count, count >= 3 ? now + options.PinLockoutDuration : DateTimeOffset.MinValue);
            }
            context.Response.StatusCode = StatusCodes.Status401Unauthorized;
            return false;
        }
    }

    private static bool ExceedsTransferLimit(IEnumerable<FileDto> files, long limit)
    {
        long total = 0;
        foreach (var file in files)
        {
            if (file.Size > limit - total)
                return true;
            total += file.Size;
        }
        return false;
    }

    private static bool IsFingerprint(string value) => value.Length == 64 && value.All(Uri.IsHexDigit);

    private static async Task<T?> ReadJsonAsync<T>(HttpContext context, JsonTypeInfo<T> jsonTypeInfo)
    {
        try
        {
            return await context.Request.ReadFromJsonAsync(jsonTypeInfo, context.RequestAborted).ConfigureAwait(false);
        }
        catch (Microsoft.AspNetCore.Http.BadHttpRequestException exception) when (exception.StatusCode == StatusCodes.Status413PayloadTooLarge)
        {
            await WriteErrorAsync(context, HttpStatusCode.RequestEntityTooLarge, CoreText.RequestTooLarge).ConfigureAwait(false);
            return default;
        }
        catch (Exception exception) when (exception is System.Text.Json.JsonException or Microsoft.AspNetCore.Http.BadHttpRequestException)
        {
            await WriteErrorAsync(context, HttpStatusCode.BadRequest, CoreText.InvalidJson).ConfigureAwait(false);
            return default;
        }
    }

    private static bool ConfigureRequestLimit(HttpContext context, long limit)
    {
        if (context.Request.ContentLength > limit)
        {
            context.Response.StatusCode = StatusCodes.Status413PayloadTooLarge;
            return false;
        }
        var feature = context.Features.Get<IHttpMaxRequestBodySizeFeature>();
        if (feature is { IsReadOnly: false })
            feature.MaxRequestBodySize = limit;
        return true;
    }

    private static Task WriteErrorAsync(HttpContext context, HttpStatusCode status, string message)
    {
        context.Response.StatusCode = (int)status;
        return context.Response.WriteAsJsonAsync(new ErrorResponseDto { Message = message }, V2JsonContext.Default.ErrorResponseDto, contentType: null, context.RequestAborted);
    }

    private static IPAddress RemoteAddress(HttpContext context)
    {
        var address = context.Connection.RemoteIpAddress ?? IPAddress.None;
        return address.IsIPv4MappedToIPv6 ? address.MapToIPv4() : address;
    }

    private static bool ContainsAddressInUse(Exception exception)
    {
        for (Exception? current = exception; current is not null; current = current.InnerException)
        {
            if (current is AddressInUseException || current is System.Net.Sockets.SocketException { SocketErrorCode: System.Net.Sockets.SocketError.AddressAlreadyInUse })
                return true;
        }
        return false;
    }

    public async ValueTask DisposeAsync()
    {
        if (_application is null)
            return;
        await _application.StopAsync().ConfigureAwait(false);
        await _application.DisposeAsync().ConfigureAwait(false);
        _application = null;
    }
}
