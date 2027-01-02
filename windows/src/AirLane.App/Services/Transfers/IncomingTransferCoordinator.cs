using AirLane.Utilities;
using LocalSendDotNet;
using Microsoft.Extensions.Logging;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Transfers;

sealed class IncomingTransferCoordinator(
    Func<IntlAccessor> getIntl,
    Func<LocalSendNode?> getNode,
    Func<AppRuntimeState> getRuntime,
    Action<AppRuntimeAction> dispatchRuntime)
{
    public void Dismiss(Guid requestId) =>
        dispatchRuntime(new AppRuntimeAction.IncomingDismissed(requestId));

    public async Task WatchAsync(LocalSendNode node, CancellationToken cancellationToken)
    {
        // Web 上传 auto-accept 直收会话不经请求流发布（无裁决卡片）：终态走事件面，
        // 在此订阅补 Web 专属完成通知；剪贴板形态负载经专用事件写回系统剪贴板
        // 并发剪贴板专用通知（先于完成事件）。会话结束随节点取消一并退订。
        node.AutoAcceptedTransferCompleted += OnAutoAcceptedTransferCompleted;
        node.AutoAcceptedClipboardDelivered += OnAutoAcceptedClipboardDelivered;
        node.IncomingRequestRemoved += OnIncomingRequestRemoved;
        try
        {
            await WatchRequestsCoreAsync(node, cancellationToken).ConfigureAwait(false);
        }
        finally
        {
            node.AutoAcceptedTransferCompleted -= OnAutoAcceptedTransferCompleted;
            node.AutoAcceptedClipboardDelivered -= OnAutoAcceptedClipboardDelivered;
            node.IncomingRequestRemoved -= OnIncomingRequestRemoved;
        }
    }

    /// <summary>
    /// 待决请求未经裁决即终结（决策超时/发送方断连/节点停止）的确认卡收回：
    /// 派发 IncomingDismissed 自渲染快照剔除该请求，确认卡不再滞留已失效请求。
    /// Accept/Decline 的收回由裁决路径自行派发（IncomingDismissed 幂等，重入无副作用）。
    /// </summary>
    internal void OnIncomingRequestRemoved(Guid requestId) =>
        dispatchRuntime(new AppRuntimeAction.IncomingDismissed(requestId));

    private async Task WatchRequestsCoreAsync(LocalSendNode node, CancellationToken cancellationToken)
    {
        await foreach (var request in node.WatchIncomingTransfersAsync(cancellationToken).ConfigureAwait(false))
        {
            // 逐请求故障隔离：单条请求的裁决/通知异常只拒掉该请求并留痕，绝不终止
            // 订阅循环——否则一次异常即令入向 watch 永久死亡，节点仍 Running 却对
            // 后续所有来传失聪（发布入虚空、决策永悬、发送方超时假败）。
            try
            {
                HandleRequest(node, request, cancellationToken);
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                AppDiagnostics.Report("Could not process an incoming transfer request", exception);
                // 故障请求按拒收收口（fail-closed）：发送方拿到即时 403 而非持留超时。
                // 非策略裁决的拒收不带原因头（Unspecified 语义）。
                _ = DeclineSilentlyAsync(node, request, TransferDeclineReason.Unspecified, cancellationToken);
            }
        }
    }

    private void HandleRequest(LocalSendNode node, IncomingTransferRequest request, CancellationToken cancellationToken)
    {
        var t = getIntl();
        var settings = AppSettingsStore.Load();
        var access = ReceiveAccessPolicy.Decide(
            settings.ReceiveAccess,
            TrustedDeviceStore.Contains(request.Sender.Fingerprint));
        if (access == ReceiveAccessDecision.Reject)
        {
            // 策略自动拒收（trusted_only 非信任 / off 全关）：原因经 DeclineAsync
            // 带到 403 扩展头（对端 AirLane 发送端专用引导文案）；本机提示对两档
            // 统一发出（ReceivePolicyRejectionNotifier 内每（指纹, 原因）10 分钟窗
            // 节流与 Transfers 分类门控——off 档同提示是双端统一口径）。
            var declineReason = ReceiveAccessPolicy.DeclineReason(settings.ReceiveAccess);
            if (ReceivePolicyRejectionNotifier.IsPolicyRejection(access, settings.ReceiveAccess))
                ReceivePolicyRejectionNotifier.NotifyOnce(
                    getIntl, settings, request.Sender.Fingerprint, request.Sender.Alias, declineReason);
            _ = DeclineSilentlyAsync(node, request, declineReason, cancellationToken);
            return;
        }

        // Allow 即直接接收（对齐 macOS admission 裁决：信任/开放档没有二次存盘门，
        // 也不入确认卡片——卡片会触发收到请求的自动开窗，与「直接接收不弹确认」相悖）。
        // 文本与剪贴板图片在此静默完成接收并写回剪贴板（单文件剪贴板形态写回
        // ＋删源零入史）；完成态由通知与接收历史表达。
        if (access == ReceiveAccessDecision.Allow)
        {
            if (TransferPresentation.IsTextTransfer(request.Items))
            {
                _ = AcceptTextInBackgroundAsync(node, request, settings, cancellationToken);
                return;
            }

            if (TransferPresentation.IsClipboardImageTransfer(request.Items))
            {
                _ = AcceptClipboardImageInBackgroundAsync(node, request, settings, cancellationToken);
                return;
            }

            _ = AcceptAsync(
                node,
                request,
                settings.DownloadDirectory,
                settings.VerifyChecksumsOnReceive,
                publishReceptionBanner: true,
                cancellationToken);
            return;
        }

        dispatchRuntime(new AppRuntimeAction.IncomingAdded(request));
        // 分类依据：请求提示（ask 档裁决卡前置面）属接收请求分类。
        if (NotificationGate.CanShow(settings, NotificationCategory.Incoming))
            AppNotificationService.ShowIncomingRequest(
                t.Message(new("App", "NotificationIncomingTitle"), ("device", request.Sender.Alias)),
                TransferPresentation.IncomingSummary(t, request.Items),
                request.RequestId,
                t.Message(new("App", "Accept")),
                t.Message(new("App", "Decline")));
    }

    /// <summary>
    /// Web 上传 auto-accept 直收的终态面：剪贴板形态单文件经 ClipboardCapture
    /// 内存短路（LocalSendNode 侧 files.Count==1 门），写回与专用单发由负载
    /// 事件承载（<see cref="OnAutoAcceptedClipboardDelivered"/>），此处旁路防
    /// 双写回；单文件剪贴板文本带 preview 形态经 prepare 剪贴板文本短路完成
    /// （内容仅存 Preview、无落盘副本——ClipboardCapture 门位于文本短路之后
    /// 恒不达，零负载事件），旁路处经 <see cref="DeliverWebPreviewClipboardTextAsync"/>
    /// 补读 Preview 写回（构造上恒无双写回）；多文件会话不设
    /// ClipboardCapture（无负载事件），完成面经 <see cref="CompleteWebSessionAsync"/>
    /// 以与设备间入口同源的逐文件剪贴板判据分派。失败/取消已在浏览器页有
    /// 终态文案，不再打扰。非自动接受的终态不经此事件，协议接收路径零影响。
    /// </summary>
    private void OnAutoAcceptedTransferCompleted(IncomingTransferRequest request, LocalSendDotNet.ReceiveOutcome outcome)
    {
        if (request.Sender.DeviceType != LocalSendDeviceType.Web
            || CoreTransferOutcomeMapper.Map(outcome) is not IncomingTransferResult.Completed completed)
            return;
        if (TransferPresentation.IsClipboardForm(request.Items))
        {
            // 单文件剪贴板文本带 preview：prepare 短路完成形态（零负载事件），
            // 旁路处补读写回；图片与无 preview 文本形态由负载事件承载，零动作。
            _ = DeliverWebPreviewClipboardTextAsync(request.Items, request.Sender.Alias, getIntl);
            return;
        }

        // 完成面即发即忘：落盘视图返回值生产面零消费（历史入账与通用完成面
        // 在方法内收口），仅供测试断言——勿误读为必有消费方。
        _ = CompleteWebSessionAsync(request, completed, getIntl);
    }

    /// <summary>
    /// Web 上传 auto-accept 单文件剪贴板文本带 preview 的完成面：prepare 剪贴
    /// 板文本短路完成（内容仅存 Preview，无落盘副本；剪贴板负载门位于文本
    /// 短路之后恒不达——零负载事件），此处补读 Preview 写回＋剪贴板同步分类
    /// 单发（与负载事件路径同门同文案——单文件剪贴板文本两载体形态同一
    /// 用户可见终态，与设备间剪贴板同步单发同源）；无落盘副本无路径可载，
    /// 不入史零计数（macOS 同形短路同口径）。写回以委托注入（测试 fake），
    /// 通知门控取裁决时刻最新设置。
    /// </summary>
    internal static async Task DeliverWebPreviewClipboardTextAsync(
        IReadOnlyList<IncomingItem> items,
        string senderAlias,
        Func<IntlAccessor> getIntl,
        Func<string, Task>? writeText = null)
    {
        // 单文件文本三元组且 Preview 非空：正文唯一载体（其余剪贴板形态零
        // 动作——图片与无 preview 文本由负载事件承载）。
        if (!TransferPresentation.IsClipboardTextTransfer(items))
            return;
        var text = items[0].Preview;
        if (string.IsNullOrEmpty(text))
            return;
        await ClipboardTextReceiveFlow.DeliverAsync(
            text,
            senderAlias,
            getIntl,
            NotificationGate.ShowOrIgnore(AppSettingsStore.Load(), NotificationCategory.ClipboardSync),
            writeText).ConfigureAwait(false);
    }

    /// <summary>
    /// Web 上传 auto-accept 直收多文件会话的完成面（与设备间入口同源的逐文件
    /// 剪贴板判据）：命中项写回＋剪贴板同步单发恰一条（写回经
    /// <see cref="MultiFileClipboardReceiveFlow"/> 同源编排）；落盘视图承载
    /// 历史入账与通用完成面（全判据会话零项抑制）。Web 入口无改名面（浏览器
    /// 上传不经 overlay 改名）。返回落盘视图（通用完成面计数口径）。
    /// </summary>
    internal static async Task<IReadOnlyList<TransferredContentItem>> CompleteWebSessionAsync(
        IncomingTransferRequest request,
        IncomingTransferResult.Completed completed,
        Func<IntlAccessor> getIntl,
        Func<string, Task>? writeText = null)
    {
        try
        {
            var clipboardMatches = MultiFileClipboardReceiveFlow.MatchForms(request.Items, completed.Items);
            if (clipboardMatches.Count > 0)
                await MultiFileClipboardReceiveFlow.DeliverAsync(
                    clipboardMatches,
                    request.Sender.Alias,
                    getIntl,
                    NotificationGate.ShowOrIgnore(AppSettingsStore.Load(), NotificationCategory.ClipboardSync),
                    writeText).ConfigureAwait(false);
            var persistedItems = MultiFileClipboardReceiveFlow.PersistedView(completed.Items, clipboardMatches);

            var settings = AppSettingsStore.Load();
            RecordWebCompletion(request, new(completed.TransferId, persistedItems), settings);
            // 分类依据：Web 上传完成通知（auto-accept 直收路径）属 Web 分享分类
            // （Web 上传完成+Web 剪贴板形态）；全判据会话无落盘项（剪贴板同步
            // 单发承载），不出现零项完成面。
            if (persistedItems.Count == 0
                || !NotificationGate.CanShow(settings, NotificationCategory.WebShare))
                return persistedItems;
            var t = getIntl();
            var (title, body, kind) = CompletedNotification(
                t, fromWeb: true, request.Sender.Alias, persistedItems.Count, TotalBytes(persistedItems));
            AppNotificationService.ShowTransferComplete(
                title,
                body,
                kind,
                persistedItems.Select(static item => item.SavedPath ?? string.Empty),
                settings.NotificationDefaultAction,
                t.Message(new("App", "NotificationOpenFile")),
                t.Message(new("App", "NotificationShowInFolder")));
            return persistedItems;
        }
        catch (Exception exception) when (exception is not OperationCanceledException)
        {
            AppDiagnostics.Report("Could not complete an auto-accepted web upload session", exception);
            return [];
        }
    }

    /// <summary>
    /// 接收完成通知的路由分派（对齐 macOS 三路分派：剪贴板负载会话级短路
    /// 无来源判别＋确认管线无 Web 分流，HTTPTransferServer.finalizeReceiver
    /// Session 与 setOnTransferRequest 均不区分来源）：剪贴板形态（文本/图片，
    /// 含 Web 来源的确认管线）归剪贴板同步分类且抑制通用 receive-complete
    /// ——写回编排单发专用一条；非剪贴板形态的 Web 走 Web 分享分类的通用
    /// 完成面（Web 剪贴板形态的 auto-accept 主路径由负载事件经剪贴板同步
    /// 单发承载，不经此路由）；其余走传输结果分类。
    /// </summary>
    internal static (NotificationCategory Category, bool SuppressGenericComplete) RouteReceiveComplete(
        bool fromWeb,
        bool clipboardForm) => (fromWeb, clipboardForm) switch
    {
        (_, true) => (NotificationCategory.ClipboardSync, SuppressGenericComplete: true),
        (true, false) => (NotificationCategory.WebShare, SuppressGenericComplete: false),
        _ => (NotificationCategory.Transfers, SuppressGenericComplete: false),
    };

    /// <summary>
    /// Web 剪贴板形态负载交付：写回系统剪贴板（带抑制）+ 剪贴板专用通知。
    /// 分类依据：送达通知归剪贴板同步分类且文案与设备间剪贴板同步单发同源
    /// （剪贴板写回通知≠Web 文件完成通知——WebShare 语义域限 Web 文件完成
    /// 面，对齐 Mac finalize 短路无来源判别）；写回不受门控影响，未命中分类
    /// 时注入无操作通知出口。
    /// </summary>
    private void OnAutoAcceptedClipboardDelivered(IncomingTransferRequest request, ClipboardDelivery delivery) =>
        _ = WebClipboardReceiveFlow.DeliverAsync(
            delivery,
            request.Sender.Alias,
            getIntl,
            notify: NotificationGate.ShowOrIgnore(AppSettingsStore.Load(), NotificationCategory.ClipboardSync));

    /// <summary>
    /// Web 上传 auto-accept 直收入的接收历史入账（Mac 全量入账口径）：开关
    /// 门控下与 AcceptAsync 同映射同预览口径，Web 直收完成后接收历史页可见；
    /// 多文件会话的剪贴板判据项经调用方落盘视图剔除后入账；单文件剪贴板
    /// 形态不落盘无路径可载（负载事件或 prepare 短路 Preview 写回承载，
    /// macOS 同形不入账），排除。
    /// </summary>
    internal static void RecordWebCompletion(
        IncomingTransferRequest request,
        IncomingTransferResult.Completed completed,
        AppSettings settings)
    {
        if (!settings.SaveReceiveHistory)
            return;
        if (TransferPresentation.IsClipboardForm(request.Items))
            return;
        ReceiveHistoryStore.TryRecord(request.Sender.Alias, completed, TransferPresentation.TextPreview(request.Items));
    }

    /// <summary>
    /// 接收完成通知三参（标题/正文/kind）：Web 上传（auto-accept 直收与确认
    /// 管线两条子路径）走 Web 专属口径，其余走标准接收完成口径——完成面
    /// 共用一份，不出现第三种口径。
    /// </summary>
    internal static (string Title, string Body, string Kind) CompletedNotification(
        Microsoft.UI.Reactor.Localization.IntlAccessor t,
        bool fromWeb,
        string senderAlias,
        int count,
        long totalBytes) =>
        fromWeb
            ? (
                t.Message(new("App", "WebReceiveCompleteTitle")),
                WebReceiveMessage(t, count, totalBytes),
                "web-receive-complete")
            : (
                t.Message(new("App", "NotificationReceiveCompleteTitle")),
                t.Message(new("App", "NotificationReceiveComplete"), ("count", count), ("device", senderAlias)),
                "receive-complete");

    /// <summary>
    /// Web 上传完成正文：项数+总大小（Mac「网页上传 · N 项 · 大小」模板；
    /// 保存位置经通知动作打开文件夹呈现，正文不携带路径）。
    /// </summary>
    internal static string WebReceiveMessage(
        Microsoft.UI.Reactor.Localization.IntlAccessor t,
        int count,
        long totalBytes) =>
        t.Message(
            new("App", "WebReceiveComplete"),
            ("count", count),
            ("size", ByteSize.FormatBytes(totalBytes)));

    private static long TotalBytes(IReadOnlyList<TransferredContentItem> items) =>
        items.Sum(static item => item.BytesTransferred);

    /// <summary>
    /// Allow 档文本的后台接收：完成传输、写回剪贴板（带序列号抑制，双向同步不回环）、
    /// 普通文本记接收历史并提示完成。剪贴板文本形态（单文件判据，有无 preview
    /// 同判）不入史不落盘（写回后删源，macOS finalizeReceiverSession 短路项同
    /// 口径），完成通知归剪贴板同步分类单发（写回编排承载，抑制通用
    /// receive-complete）；其余文本走传输结果分类。全部动作不依赖窗口/渲染树存活。
    /// </summary>
    private async Task AcceptTextInBackgroundAsync(
        LocalSendNode node,
        IncomingTransferRequest request,
        AppSettings settings,
        CancellationToken cancellationToken)
    {
        try
        {
            var result = CoreTransferOutcomeMapper.Map(await node.AcceptAsync(
                request.RequestId,
                new AcceptTransferOptions
                {
                    DestinationDirectory = settings.DownloadDirectory,
                    VerifySha256 = settings.VerifyChecksumsOnReceive,
                },
                progress: null,
                cancellationToken: cancellationToken).ConfigureAwait(false));
            if (result is not IncomingTransferResult.Completed completed)
                return;

            // 剪贴板文本形态（单文件判据，有无 preview 同判）：不入史（macOS
            // finalizeReceiverSession 短路项无 savedPath 同口径）。
            var clipboardForm = TransferPresentation.IsClipboardForm(request.Items);
            if (!clipboardForm && settings.SaveReceiveHistory)
                ReceiveHistoryStore.TryRecord(request.Sender.Alias, completed, TransferPresentation.TextPreview(request.Items));
            var t = getIntl();
            // 后台接收的可见通道：完成浮层（短窗）与完成通知并行，缺一仍有另一路。
            // 剪贴板形态零落盘项：计数取落盘视图（完成标签走剪贴板口径）。
            IncomingReceptionStore.PublishCompleted(request.RequestId, request.Sender.Alias, clipboardForm ? 0 : completed.Items.Count);
            // 设备间剪贴板文本形态（Web 剪贴板形态不经请求流，此处恒设备来源；
            // 防御性按路由分派取分类）。
            var (category, suppressGeneric) = RouteReceiveComplete(
                request.Sender.DeviceType == LocalSendDeviceType.Web,
                TransferPresentation.IsClipboardForm(request.Items));
            // 分类依据：Allow 档直收的完成通知——设备间剪贴板形态归剪贴板同步
            // 分类（单发专用一条，见下方写回编排），其余属传输结果分类（完成）。
            // 门控取裁决时刻最新设置（与 Mac 实时读对齐）。
            var notificationSettings = AppSettingsStore.Load();
            if (!suppressGeneric && NotificationGate.CanShow(notificationSettings, category))
                AppNotificationService.ShowTransferComplete(
                    t.Message(new("App", "NotificationReceiveCompleteTitle")),
                    t.Message(
                        new("App", "NotificationReceiveComplete"),
                        ("count", completed.Items.Count),
                        ("device", request.Sender.Alias)),
                    "receive-complete",
                    completed.Items.Select(static item => item.SavedPath ?? string.Empty),
                    notificationSettings.NotificationDefaultAction,
                    t.Message(new("App", "NotificationOpenFile")),
                    t.Message(new("App", "NotificationShowInFolder")));

            // 剪贴板文本短路形态无落盘副本：内容在 Preview；其余文本经上传
            // 落盘，Preview 为随行摘要、读落盘副本兜底。
            var text = request.Items.FirstOrDefault(static item => !string.IsNullOrEmpty(item.Preview))?.Preview
                       ?? await ReadSavedTextAsync(completed).ConfigureAwait(false);
            if (string.IsNullOrEmpty(text))
                return;

            if (suppressGeneric)
            {
                // 剪贴板文本形态：写回＋剪贴板专用完成通知（macOS
                // postClipboardTextReceived 单发口径）；门控取裁决时刻最新设置。
                await ClipboardTextReceiveFlow.DeliverAsync(
                    text,
                    request.Sender.Alias,
                    getIntl,
                    NotificationGate.ShowOrIgnore(AppSettingsStore.Load(), NotificationCategory.ClipboardSync)).ConfigureAwait(false);
                // 剪贴板文本形态不落盘：删源文件与写回成败解耦（无 preview 的
                // 上传落盘路径；preview 短路无源文件为空操作）。
                if (clipboardForm)
                    foreach (var item in completed.Items)
                        MultiFileClipboardReceiveFlow.TryDeleteSource(item.SavedPath);
            }
            else
                await Services.Automation.AutoClipboardSync.WriteBackReceivedTextAsync(text).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            // Expected when the node session is replaced or the app shuts down.
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not accept an allowed text transfer in the background", exception);
        }
    }

    /// <summary>
    /// Allow 档剪贴板图片的后台接收（单文件剪贴板形态终态：写回＋删源＋零
    /// 落盘零入史零计数，与文本形态同口径）：落盘接收后经
    /// <see cref="CompleteClipboardImageSessionAsync"/> 收口（读文件归一 PNG
    /// 写回剪贴板＋图片专用通知单发＋删源）。全部动作不依赖窗口/渲染树存活。
    /// </summary>
    private async Task AcceptClipboardImageInBackgroundAsync(
        LocalSendNode node,
        IncomingTransferRequest request,
        AppSettings settings,
        CancellationToken cancellationToken)
    {
        try
        {
            var result = CoreTransferOutcomeMapper.Map(await node.AcceptAsync(
                request.RequestId,
                new AcceptTransferOptions
                {
                    DestinationDirectory = settings.DownloadDirectory,
                    VerifySha256 = settings.VerifyChecksumsOnReceive,
                },
                progress: null,
                cancellationToken: cancellationToken).ConfigureAwait(false));
            if (result is not IncomingTransferResult.Completed completed)
                return;

            await CompleteClipboardImageSessionAsync(
                request.RequestId,
                request.Sender.Alias,
                completed.Items,
                getIntl).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            // Expected when the node session is replaced or the app shuts down.
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not accept an allowed clipboard image transfer in the background", exception);
        }
    }

    /// <summary>
    /// 单文件剪贴板图片会话收口（Allow 档后台入口）：写回＋删源＋零落盘零
    /// 入史（落盘副本仅为写回读取的暂存，删除与写回成败解耦）；完成浮层
    /// 计数取落盘口径零项（完成正文走剪贴板口径文案，文本形态同形）。
    /// </summary>
    internal static async Task CompleteClipboardImageSessionAsync(
        Guid requestId,
        string senderAlias,
        IReadOnlyList<TransferredContentItem> items,
        Func<IntlAccessor> getIntl,
        Func<byte[], Task<bool>>? writeImage = null)
    {
        // 完成浮层计数取落盘口径：剪贴板图片零落盘项（文本形态同形）。
        IncomingReceptionStore.PublishCompleted(requestId, senderAlias, 0);
        await DeliverClipboardImageAsync(items, senderAlias, getIntl, writeImage).ConfigureAwait(false);
    }

    /// <summary>
    /// 单文件剪贴板图片交付（Allow 档后台与 ask 档 overlay 两入口同源）：
    /// 读文件归一 PNG 写回剪贴板（带序列号抑制）＋图片专用通知/写回失败通知
    /// （剪贴板同步分类单发，无通用 receive-complete；写回本身不受门控影响，
    /// 未命中分类注入无操作通知出口，门控取裁决时刻最新设置）＋删源（与
    /// 写回成败解耦——零落盘）。
    /// </summary>
    internal static async Task DeliverClipboardImageAsync(
        IReadOnlyList<TransferredContentItem> items,
        string senderAlias,
        Func<IntlAccessor> getIntl,
        Func<byte[], Task<bool>>? writeImage = null)
    {
        await ClipboardImageReceiveFlow.WriteBackAsync(
            items.FirstOrDefault()?.SavedPath,
            senderAlias,
            getIntl,
            NotificationGate.ShowOrIgnore(AppSettingsStore.Load(), NotificationCategory.ClipboardSync),
            writeImage).ConfigureAwait(false);
        // 删源与写回成败解耦（文本形态同口径）：零落盘。
        foreach (var item in items)
            MultiFileClipboardReceiveFlow.TryDeleteSource(item.SavedPath);
    }

    private static async Task<string?> ReadSavedTextAsync(IncomingTransferResult.Completed completed)
    {
        var texts = new List<string>();
        foreach (var item in completed.Items)
        {
            if (item.SavedPath is not { } path || !File.Exists(path))
                continue;
            texts.Add(await File.ReadAllTextAsync(path).ConfigureAwait(false));
        }

        return texts.Count == 0 ? null : string.Join(Environment.NewLine, texts);
    }

    private static async Task DeclineSilentlyAsync(
        LocalSendNode node,
        IncomingTransferRequest request,
        TransferDeclineReason declineReason,
        CancellationToken cancellationToken)
    {
        try
        {
            await node.DeclineAsync(request.RequestId, cancellationToken, declineReason).ConfigureAwait(false);
            // 接收裁决留痕（操作日志面，字段口径不含发送方设备名；原因走
            // DeclineShortCode 短码，非秘密）。
            AppDiagnostics.LogOperation(
                $"Incoming transfer declined by receive access policy (reason: {TransferPresentation.DeclineShortCode(declineReason)}).");
        }
        catch (Exception exception) when (exception is not OperationCanceledException)
        {
            AppDiagnostics.Report("Could not decline an incoming transfer blocked by access policy", exception);
        }
    }

    /// <summary>
    /// 通知动作钮 Accept 的 overlay 分派判据：文本（含剪贴板文本形态）需
    /// overlay 接受并保留正文展示，剪贴板图片形态的写回+剪贴板同步单发
    /// 编排与确认卡同源——两个入口（通知动作钮与确认卡 Accept 钮）走同一
    /// 统一路由，通知 Accept 不再绕开剪贴板新路由；普通文件无写回语义，
    /// 维持后台 AcceptAsync。
    /// </summary>
    internal static bool RoutesAcceptThroughOverlay(IReadOnlyList<IncomingItem> items) =>
        TransferPresentation.IsTextTransfer(items)
        || TransferPresentation.IsClipboardImageTransfer(items);

    public async Task<bool> HandleActivationAsync(string action, Guid requestId)
    {
        if (getNode() is not { } node
            || getRuntime().IncomingTransfers.FirstOrDefault(request => request.RequestId == requestId) is not
                { } request)
            return false;

        if (action == "incoming-accept" && RoutesAcceptThroughOverlay(request.Items))
        {
            // The overlay accepts and retains the received text for reading, and
            // runs the clipboard write-back orchestration for clipboard forms.
            // Returning false asks the activation host to restore the window.
            dispatchRuntime(new AppRuntimeAction.IncomingOverlayAccepted(requestId));
            return false;
        }

        Dismiss(requestId);
        if (action == "incoming-accept")
        {
            // 接收裁决留痕（操作日志面：动作名+时间戳）。
            AppDiagnostics.LogOperation("Incoming transfer accepted");
            var settings = AppSettingsStore.Load();
            await AcceptAsync(
                node,
                request,
                settings.DownloadDirectory,
                settings.VerifyChecksumsOnReceive,
                publishReceptionBanner: false,
                CancellationToken.None).ConfigureAwait(false);
        }
        else
        {
            try
            {
                await node.DeclineAsync(requestId).ConfigureAwait(false);
                AppDiagnostics.LogOperation("Incoming transfer declined");
            }
            catch (Exception exception)
            {
                dispatchRuntime(new AppRuntimeAction.ErrorReported(exception.Message));
            }
        }

        return true;
    }

    private async Task AcceptAsync(
        LocalSendNode node,
        IncomingTransferRequest request,
        string downloadDirectory,
        bool verifyChecksums,
        bool publishReceptionBanner,
        CancellationToken cancellationToken)
    {
        var t = getIntl();
        var totalBytes = request.Items.Sum(static item => item.Size);
        var progressTitle = TransferPresentation.IncomingSummary(t, request.Items);
        // 分类依据：接收进度卡与完成/失败通知同面（完成通知替换同 tag 进度卡
        // 收口），归传输结果分类。
        var progressNotification = NotificationGate.CanShow(
            AppSettingsStore.Load(),
            NotificationCategory.Transfers)
            ? AppNotificationService.StartTransferProgress(
                request.RequestId,
                t.Message(new("App", "NotificationReceiveProgressTitle"), ("device", request.Sender.Alias)),
                progressTitle,
                t.Message(new("App", "ReceivingContent")),
                0,
                totalBytes,
                TransferPresentation.TransferProgressText(0, totalBytes),
                "receive-progress")
            : null;
        try
        {
            var progress = new Progress<TransferProgress>(value =>
            {
                progressNotification?.Report(
                    progressTitle,
                    t.Message(new("App", "ReceivingContent")),
                    value.BytesTransferred,
                    value.TotalBytes,
                    TransferPresentation.TransferProgressText(value.BytesTransferred, value.TotalBytes));
                // 后台接收的浮层进度（Allow 档无确认卡片承载进度时的可见通道）。
                if (publishReceptionBanner)
                    IncomingReceptionStore.PublishProgress(
                        request.RequestId,
                        request.Sender.Alias,
                        request.Items.Count,
                        value.BytesTransferred,
                        value.TotalBytes);
            });
            var result = CoreTransferOutcomeMapper.Map(await node.AcceptAsync(
                    request.RequestId,
                    new AcceptTransferOptions
                    {
                        DestinationDirectory = downloadDirectory,
                        VerifySha256 = verifyChecksums,
                    },
                    progress,
                    cancellationToken: cancellationToken)
                .ConfigureAwait(false));
            if (result is not IncomingTransferResult.Completed completed)
            {
                var message = result switch
                {
                    IncomingTransferResult.Cancelled => t.Message(new("App", "ReceiveCancelled")),
                    IncomingTransferResult.Failed failed => failed.Failure.Message,
                    IncomingTransferResult.Completed =>
                        throw new InvalidOperationException("Completed transfers cannot enter the failure branch."),
                };
                // 分类依据：接收失败通知属传输结果分类（失败）。
                if (NotificationGate.CanShow(AppSettingsStore.Load(), NotificationCategory.Transfers))
                    AppNotificationService.Show(t.Message(new("App", "ReceiveFailed")), message, "receive-failed");
                dispatchRuntime(new AppRuntimeAction.ErrorReported(message));
                if (publishReceptionBanner)
                    IncomingReceptionStore.Clear(request.RequestId);
                return;
            }

            // 多文件会话逐文件剪贴板判据（对齐 macOS finalizeReceiverSession
            // 逐文件短路：判据按文件命中而非整会话单文件约束）：命中项写回
            // ＋剪贴板同步单发恰一条，判据项不落盘（落盘视图剔除，下方历史
            // 与通用完成面共用）；纯普通文件会话零命中零动作。门与 overlay
            // 对称（Count>1）：单文件剪贴板形态进入本路径前已分派至单文件
            // 编排（Allow 档文本/图片旁路与通知钮/确认卡 overlay 路由），门
            // 固化路由不变式——本路径恒多文件，判据不与单文件写回编排双写。
            // 本路径无改名面（后台接受不经 overlay 改名）。
            var clipboardMatches = request.Items.Count > 1
                ? MultiFileClipboardReceiveFlow.MatchForms(request.Items, completed.Items)
                : [];
            if (clipboardMatches.Count > 0)
                await MultiFileClipboardReceiveFlow.DeliverAsync(
                    clipboardMatches,
                    request.Sender.Alias,
                    getIntl,
                    NotificationGate.ShowOrIgnore(
                        AppSettingsStore.Load(),
                        NotificationCategory.ClipboardSync)).ConfigureAwait(false);
            var persistedItems = MultiFileClipboardReceiveFlow.PersistedView(completed.Items, clipboardMatches);

            if (AppSettingsStore.Load().SaveReceiveHistory)
                ReceiveHistoryStore.TryRecord(
                    request.Sender.Alias,
                    new IncomingTransferResult.Completed(completed.TransferId, persistedItems),
                    TransferPresentation.TextPreview(request.Items));
            if (publishReceptionBanner)
                IncomingReceptionStore.PublishCompleted(request.RequestId, request.Sender.Alias, persistedItems.Count);
            var fromWeb = request.Sender.DeviceType == LocalSendDeviceType.Web;
            var notificationSettings = AppSettingsStore.Load();
            // 分类依据：确认管线完成通知——Web 上传走 Web 分享分类（与
            // auto-accept 直收同口径），其余走传输结果分类（完成）；全剪贴板
            // 判据会话无落盘项（剪贴板同步单发承载），不出现零项完成面。
            if (persistedItems.Count > 0
                && NotificationGate.CanShow(
                    notificationSettings,
                    fromWeb ? NotificationCategory.WebShare : NotificationCategory.Transfers))
            {
                var (title, body, kind) = CompletedNotification(
                    t,
                    fromWeb,
                    request.Sender.Alias,
                    persistedItems.Count,
                    persistedItems.Sum(static item => item.BytesTransferred));
                AppNotificationService.ShowTransferComplete(
                    title,
                    body,
                    kind,
                    persistedItems.Select(static item => item.SavedPath ?? string.Empty),
                    notificationSettings.NotificationDefaultAction,
                    t.Message(new("App", "NotificationOpenFile")),
                    t.Message(new("App", "NotificationShowInFolder")));
            }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            // Expected when automatic receiving is cancelled with the node session.
            if (publishReceptionBanner)
                IncomingReceptionStore.Clear(request.RequestId);
        }
        catch (Exception exception)
        {
            // 分类依据：接收异常失败通知属传输结果分类（失败）。
            if (NotificationGate.CanShow(AppSettingsStore.Load(), NotificationCategory.Transfers))
                AppNotificationService.Show(
                    t.Message(new("App", "ReceiveFailed")),
                    exception.Message,
                    "receive-failed");
            dispatchRuntime(new AppRuntimeAction.ErrorReported(exception.Message));
            if (publishReceptionBanner)
                IncomingReceptionStore.Clear(request.RequestId);
        }
        finally
        {
            if (progressNotification is not null)
                await progressNotification.RemoveAsync().ConfigureAwait(false);
        }
    }

}
