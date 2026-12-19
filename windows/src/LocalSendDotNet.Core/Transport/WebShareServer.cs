using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Serialization.Metadata;
using LocalSendDotNet.Protocol.V2;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Server.Kestrel.Core;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace LocalSendDotNet;

/// <summary>
/// 浏览器 Web 分享的独立明文 HTTP 宿主（协议约定端口 53319，与加密主服务分离）：
/// 浏览器访问免自签证书警告，主服务的 register/prepare-upload/upload 不受影响。
/// 页面与接口实现沿用 WebShare 状态机，语义（PIN、访问控制、自动接受、回环抑制）不变。
/// </summary>
internal sealed class WebShareServer(
    LocalSendOptions options,
    Func<DeviceInfoDto> localInfo,
    Func<PrepareUploadRequestDto, IPAddress, string?, bool, bool, CancellationToken, Task<PrepareOutcome>> onPrepare,
    Func<string, string, string, IPAddress, Stream, long?, CancellationToken, Task<HttpStatusCode>> onUpload,
    WebShareService webShare,
    Microsoft.Extensions.Logging.ILogger logger) : IAsyncDisposable
{
    private WebApplication? _application;

    public int Port => options.WebSharePort;

    public async Task StartAsync(CancellationToken cancellationToken)
    {
        var builder = WebApplication.CreateSlimBuilder(new WebApplicationOptions
        {
            ApplicationName = typeof(WebShareServer).Assembly.FullName,
            EnvironmentName = Environments.Production
        });
        builder.Logging.ClearProviders();
        builder.WebHost.ConfigureKestrel(server =>
        {
            server.Limits.MaxRequestBodySize = null;
            // 明文约定：与主服务的 TLS 监听互不掺和。
            server.ListenAnyIP(options.WebSharePort, listen =>
            {
                listen.Protocols = HttpProtocols.Http1;
            });
        });

        var app = builder.Build();
        app.MapGet("/", WebIndexAsync);
        // 路径令牌路由（分享链接形态 http://<ip>:53319/t/<token>）：token 与
        // 表单口令同一计数门（TryAuthorizeToken）——API 端点 ?pin= 输入形态
        // 保守不动（仅链接生成改路径形态，访客页 JS 负责把口令装回 API 请求）。
        app.MapGet("/t/{token}", TokenIndexAsync);
        app.MapPost(V2Constants.BasePath + "/prepare-download", PrepareDownloadAsync);
        app.MapGet(V2Constants.BasePath + "/download", DownloadAsync);
        app.MapPost(V2Constants.BasePath + "/prepare-web-upload", PrepareWebUploadAsync);
        // 浏览器同源相对上传打的就是这条路由（页面 JS 硬编码 /upload）：
        // 承接后直接交给主接收管线（流式暂存/校验/历史/token 全复用），
        // 语义与 V2Server 的 upload 一致——token 即凭证，PIN 已在 prepare 档校验。
        app.MapPost(V2Constants.BasePath + "/upload", UploadAsync);
        _application = app;
        try { await app.StartAsync(cancellationToken).ConfigureAwait(false); }
        catch (Exception exception) when (exception is not OperationCanceledException)
        {
            // 绑定失败（占用/权限/IO 等）一律转端口不可用：附属监听失败不得抛穿
            // 分享开启路径，由调用方如实进 ListenError。已知失败家族之外的异常
            // 有编程错误嫌疑：先升 Error 留痕，再走同一路径（不掩盖也不中断）。
            if (exception is not (IOException or System.Net.Sockets.SocketException or InvalidOperationException))
                logger.LogError(exception,
                    "Unexpected failure while starting the plain-HTTP web share listener on port {Port}",
                    options.WebSharePort);
            await DisposeAsync().ConfigureAwait(false);
            throw new PortUnavailableException(options.WebSharePort, exception);
        }
    }

    private async Task WebIndexAsync(HttpContext context)
    {
        var state = webShare.Snapshot();
        if (!state.Active)
        {
            context.Response.StatusCode = StatusCodes.Status404NotFound;
            return;
        }

        await WriteIndexAsync(context, pinKnown: null).ConfigureAwait(false);
    }

    /// <summary>
    /// /t/{token} 门：分享未开启 404（与根路径同形）；口令未启用视同根路径
    /// （旧 token 语义）；命中 token 出带口令页（JS 装回 API 请求）；错 token
    /// 与表单错口令同计数（计数在 TryAuthorizeToken 内完成）——以表单形态
    /// 出页供当场改输；锁定窗口内 429。
    /// </summary>
    private async Task TokenIndexAsync(HttpContext context)
    {
        var state = webShare.Snapshot();
        if (!state.Active)
        {
            context.Response.StatusCode = StatusCodes.Status404NotFound;
            return;
        }

        if (string.IsNullOrWhiteSpace((string?)context.Request.RouteValues["token"]))
        {
            context.Response.StatusCode = StatusCodes.Status404NotFound;
            return;
        }

        var token = Uri.UnescapeDataString((string)context.Request.RouteValues["token"]!);
        if (webShare.TryAuthorizeToken(RemoteAddress(context), token, out var rateLimited))
        {
            await WriteIndexAsync(context, pinKnown: token).ConfigureAwait(false);
            return;
        }

        if (rateLimited)
        {
            context.Response.StatusCode = StatusCodes.Status429TooManyRequests;
            return;
        }

        await WriteIndexAsync(context, pinKnown: null).ConfigureAwait(false);
    }

    private async Task WriteIndexAsync(HttpContext context, string? pinKnown)
    {
        var state = webShare.Snapshot();
        var html = WebShareHtml.Render(localInfo().Alias, state.Pin is not null, state.Mode, state.UiCulture, pinKnown);
        context.Response.ContentType = "text/html; charset=utf-8";
        await context.Response.WriteAsync(html, context.RequestAborted).ConfigureAwait(false);
    }

    private async Task PrepareDownloadAsync(HttpContext context)
    {
        try
        {
            var result = await webShare.PrepareAsync(
                RemoteAddress(context),
                context.Request.Headers.UserAgent.ToString(),
                context.Request.Query["pin"].ToString(),
                context.RequestAborted).ConfigureAwait(false);
            if (result is null)
            {
                context.Response.StatusCode = StatusCodes.Status403Forbidden;
                return;
            }

            await context.Response.WriteAsJsonAsync(result, V2JsonContext.Default.PrepareDownloadResponseDto, contentType: null, context.RequestAborted).ConfigureAwait(false);
        }
        catch (WebSharePinException)
        {
            context.Response.StatusCode = StatusCodes.Status401Unauthorized;
        }
        catch (WebSharePinRateLimitedException)
        {
            context.Response.StatusCode = StatusCodes.Status429TooManyRequests;
        }
        catch (TimeoutException)
        {
            context.Response.StatusCode = StatusCodes.Status408RequestTimeout;
        }
    }

    private async Task DownloadAsync(HttpContext context)
    {
        var sessionId = context.Request.Query["sessionId"].ToString();
        var fileId = context.Request.Query["fileId"].ToString();
        if (string.IsNullOrWhiteSpace(sessionId) || string.IsNullOrWhiteSpace(fileId))
        {
            context.Response.StatusCode = StatusCodes.Status400BadRequest;
            return;
        }

        try
        {
            var offered = await webShare.OpenFileAsync(
                sessionId,
                fileId,
                RemoteAddress(context),
                context.Request.Query["pin"].ToString(),
                context.RequestAborted).ConfigureAwait(false);
            if (offered is null)
            {
                context.Response.StatusCode = StatusCodes.Status404NotFound;
                return;
            }

            var (file, item) = offered.Value;
            context.Response.ContentType = string.IsNullOrWhiteSpace(file.ContentType)
                ? "application/octet-stream"
                : file.ContentType;
            context.Response.ContentLength = file.Size;
            var encoded = Uri.EscapeDataString(file.FileName);
            context.Response.Headers.ContentDisposition = $"attachment; filename=\"{file.FileName.Replace("\"", "%22")}\"; filename*=UTF-8''{encoded}";
            await using var source = await item.OpenReadAsync(context.RequestAborted).ConfigureAwait(false);
            await source.CopyToAsync(context.Response.Body, context.RequestAborted).ConfigureAwait(false);
        }
        catch (WebSharePinException)
        {
            context.Response.StatusCode = StatusCodes.Status401Unauthorized;
        }
        catch (WebSharePinRateLimitedException)
        {
            context.Response.StatusCode = StatusCodes.Status429TooManyRequests;
        }
    }

    private async Task PrepareWebUploadAsync(HttpContext context)
    {
        var remote = RemoteAddress(context);
        if (!ConfigureRequestLimit(context, options.MaxPrepareRequestBytes))
            return;
        var payload = await ReadJsonAsync(context, V2JsonContext.Default.WebUploadPrepareRequestDto).ConfigureAwait(false);
        if (payload is null)
            return;
        if (payload.Files.Length == 0 || payload.Files.GroupBy(static file => file.Id, StringComparer.Ordinal).Any(static group => group.Count() != 1) ||
            payload.Files.Any(static file => file.Size < 0 || string.IsNullOrWhiteSpace(file.Id) || string.IsNullOrWhiteSpace(file.FileName) || string.IsNullOrWhiteSpace(file.FileType)))
        {
            await WriteErrorAsync(context, HttpStatusCode.BadRequest, CoreText.InvalidFileMetadata).ConfigureAwait(false);
            return;
        }
        if (payload.Files.Length > options.MaxIncomingItemsPerTransfer || ExceedsTransferLimit(payload.Files, options.MaxIncomingTransferBytes))
        {
            await WriteErrorAsync(context, HttpStatusCode.RequestEntityTooLarge, CoreText.TransferLimitExceeded).ConfigureAwait(false);
            return;
        }

        try
        {
            if (!webShare.TryAuthorizeReceive(remote, context.Request.Query["pin"].ToString(), out var autoAccept))
            {
                context.Response.StatusCode = StatusCodes.Status404NotFound;
                return;
            }
            var userAgent = context.Request.Headers.UserAgent.ToString();
            var fingerprint = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes($"{remote}|{userAgent}")));
            var request = new PrepareUploadRequestDto
            {
                Info = new DeviceInfoDto
                {
                    Alias = CoreText.WebBrowser,
                    Version = V2Constants.Version,
                    DeviceModel = WebShareUserAgent.Describe(userAgent),
                    DeviceType = "web",
                    Fingerprint = fingerprint,
                    Port = 1,
                    Protocol = "http",
                    Download = false
                },
                Files = payload.Files.ToDictionary(static file => file.Id, StringComparer.Ordinal)
            };
            var outcome = await onPrepare(request, remote, fingerprint, autoAccept, false, context.RequestAborted).ConfigureAwait(false);
            context.Response.StatusCode = (int)outcome.StatusCode;
            if (outcome.Response is not null)
                await context.Response.WriteAsJsonAsync(outcome.Response, V2JsonContext.Default.PrepareUploadResponseDto, contentType: null, context.RequestAborted).ConfigureAwait(false);
            else if (outcome.Message is not null)
                await context.Response.WriteAsJsonAsync(new ErrorResponseDto { Message = outcome.Message }, V2JsonContext.Default.ErrorResponseDto, contentType: null, context.RequestAborted).ConfigureAwait(false);
        }
        catch (WebSharePinException)
        {
            context.Response.StatusCode = StatusCodes.Status401Unauthorized;
        }
        catch (WebSharePinRateLimitedException)
        {
            context.Response.StatusCode = StatusCodes.Status429TooManyRequests;
        }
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
        context.Response.StatusCode = (int)status;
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
        var feature = context.Features.Get<Microsoft.AspNetCore.Http.Features.IHttpMaxRequestBodySizeFeature>();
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

    public async ValueTask DisposeAsync()
    {
        if (_application is null)
            return;
        await _application.StopAsync().ConfigureAwait(false);
        await _application.DisposeAsync().ConfigureAwait(false);
        _application = null;
    }
}
