using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Animation;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Hooks;
using Microsoft.UI.Reactor.Navigation;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.Windows.Storage.Pickers;
using Windows.System;
using FadeTransition = Microsoft.UI.Reactor.Animation.FadeTransition;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Components.Devices.DeviceVisuals;
using static AirLane.Components.Transfers.TransferOverlayVisuals;
using static AirLane.Services.Transfers.TransferPresentation;
using static AirLane.Utilities.ByteSize;

namespace AirLane.Components.Transfers;

sealed record IncomingTransferOverlayProps(
    LocalSendNode Node,
    IncomingTransferRequest Request,
    string DownloadDirectory,
    bool SaveReceiveHistory,
    bool VerifyChecksums,
    bool AutoReturnAfterReceive,
    Action<Guid> Dismiss,
    bool AcceptRequested = false);

sealed class IncomingTransferOverlay : Component<IncomingTransferOverlayProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        // 全动画挂点统一判据：suppress（reduce-motion 或系统
        // ClientAreaAnimation 关）不挂 enter/exit 合成过渡。
        var suppressMotion = SystemAnimationPolicy.ShouldSuppressMotion(UseReducedMotion());
        var announce = this.UseAnnounce();
        var window = UseWindow();
        var highContrast = UseHighContrast();
        var (_, windowHeight) = UseWindowSize();
        var request = Props.Request;
        // 快照挂载时的信任态：本 overlay 存续期间的新增信任不改写勾选可见性。
        var (senderTrusted, _) = UseState(
            TrustedDeviceStore.Contains(request.Sender.Fingerprint));
        var (trustDevice, setTrustDevice) = UseState(false);
        var (view, dispatchView) = UseReducer<IncomingTransferViewState, IncomingTransferAction>(
            IncomingTransferReducer.Reduce,
            IncomingTransferViewState.Initial(request, IncomingSummary(t, request.Items)));
        var (copied, setCopied) = UseState(false);
        var alive = UseRef(true);
        var copyInProgress = UseRef(false);
        var (showVerification, setShowVerification) = UseState(false);
        var fileOptionsNavigation = UseNavigation(false);
        var showFileOptions = fileOptionsNavigation.CurrentRoute;
        var (destinationDirectory, setDestinationDirectory) = UseState(Props.DownloadDirectory);
        var (selectedItemIds, updateSelectedItemIds) = UseReducer(
            IncomingFileCard.AllItemIds(request.Items));
        var (renameState, updateRenameState) = UseReducer(
            IncomingFileCard.EmptyRenameState());
        var targetFileNames = renameState.TargetFileNames;
        var (renameItemId, setRenameItemId) = UseState<string?>(null);
        var (renameFileName, setRenameFileName) = UseState(string.Empty);
        var (showQuickActions, setShowQuickActions) = UseState(false);
        var (folderError, setFolderError) = UseState<string?>(null);
        var focusTrap = this.UseFocusTrap(
            !showVerification && !showQuickActions && renameItemId is null);
        var (acceptRef, requestAcceptFocus) = this.UseElementFocus();
        var (cancelRef, requestCancelFocus) = this.UseElementFocus();
        var (closeRef, requestCloseFocus) = this.UseElementFocus();
        var cancellationRef = UseRef<CancellationTokenSource?>();
        var accepting = UseRef(false);
        var taskbarProgress = new TaskbarTransferProgress(
            view.State,
            view.BytesTransferred,
            view.TotalBytes,
            view.Status);

        UseEffect(() => () => alive.Current = false);

        UseEffect(() => UpdateTaskbarProgress(window, taskbarProgress), taskbarProgress);
        UseEffect(() => () => ClearTaskbarProgress(window));
        var receiveBadgeCount = !IsTextTransfer(request.Items)
                                && view.State is TransferState.Preparing
                                    or TransferState.WaitingForAcceptance
                                    or TransferState.Transferring
            ? (uint)selectedItemIds.Count
            : 0;
        UseEffect(() => TaskbarReceiveBadge.SetCount(receiveBadgeCount), receiveBadgeCount);
        UseEffect(() => TaskbarReceiveBadge.Clear);
        UseEffect(() =>
        {
            IncomingTransferProgressStore.Publish(new IncomingTransferProgress(
                Title: request.Items.Count == 1
                    ? request.Items[0].FileName
                    : view.Status,
                Peer: request.Sender.Alias,
                Status: view.Status,
                BytesTransferred: view.BytesTransferred,
                TotalBytes: view.TotalBytes,
                Indeterminate: view.TotalBytes <= 0
                               || view.State is TransferState.Preparing or TransferState.WaitingForAcceptance));
        }, view.State, view.BytesTransferred, view.TotalBytes, view.Status, request.RequestId);
        UseEffect(() => () => IncomingTransferProgressStore.Publish(null));

        var acceptMutation =
            UseMutation<IncomingAcceptConfiguration, IncomingTransferResult>(async (configuration, mutationToken) =>
            {
                // 接收裁决留痕（操作日志面：动作名+时间戳；取消态由终态行表达）。
                AppDiagnostics.LogOperation("Incoming transfer accepted");
                using var linked = CancellationTokenSource.CreateLinkedTokenSource(
                    cancellationRef.Current?.Token ?? CancellationToken.None,
                    mutationToken);
                var acceptedItemIds = configuration.AcceptedItemIds.ToHashSet(StringComparer.Ordinal);
                var totalBytes = request.Items
                    .Where(item => acceptedItemIds.Contains(item.Id))
                    .Sum(static item => item.Size);
                var progressTitle = IncomingSummary(
                    t,
                    request.Items.Where(item => acceptedItemIds.Contains(item.Id)).ToArray());
                // 分类依据：接收进度卡与完成/失败通知同面（同 tag 收口替换），
                // 归传输结果分类；裁决时刻取最新设置。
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
                        TransferProgressText(0, totalBytes),
                        "receive-progress")
                    : null;
                var progress = new Progress<TransferProgress>(value =>
                {
                    dispatchView(new IncomingTransferAction.Progressed(
                        value,
                        t.Message(new("App", "ReceivingContent"))));
                    progressNotification?.Report(
                        progressTitle,
                        t.Message(new("App", "ReceivingContent")),
                        value.BytesTransferred,
                        value.TotalBytes,
                        TransferProgressText(value.BytesTransferred, value.TotalBytes));
                });
                try
                {
                    var outcome = await Props.Node.AcceptAsync(
                            request.RequestId,
                            new AcceptTransferOptions
                            {
                                DestinationDirectory = configuration.DestinationDirectory,
                                AcceptedItemIds = configuration.AcceptedItemIds,
                                TargetFileNames = configuration.TargetFileNames,
                                VerifySha256 = Props.VerifyChecksums,
                            },
                            progress,
                            linked.Token)
                        .ConfigureAwait(false);
                    return CoreTransferOutcomeMapper.Map(outcome);
                }
                finally
                {
                    if (progressNotification is not null)
                        await progressNotification.RemoveAsync().ConfigureAwait(false);
                }
            });

        var declineMutation = UseMutation<bool, bool>(async (_, token) =>
        {
            await Props.Node.DeclineAsync(request.RequestId, token).ConfigureAwait(false);
            // 接收裁决留痕（操作日志面：动作名+时间戳）。
            AppDiagnostics.LogOperation("Incoming transfer declined");
            return true;
        });

        var progressValue = view.TotalBytes <= 0
            ? 0
            : Math.Clamp(view.BytesTransferred * 100d / view.TotalBytes, 0, 100);
        var progressText = $"{FormatBytes(view.BytesTransferred)} / {FormatBytes(view.TotalBytes)}";
        var isPending = acceptMutation.IsPending || declineMutation.IsPending;
        var canEdit = !view.IsDecided && !isPending;
        var renameFileCommand = UseCommand(UseMemo(() => new Command<IncomingFileCommandTarget>
            {
                Label = t.Message(new("App", "Rename")),
                Icon = new FontIconData(AppIcons.Rename),
                Accelerator = Accelerator(VirtualKey.F2),
                CanExecute = canEdit,
                Execute = target => OpenRenameDialog(target.ItemId, target.DisplayName),
            },
            t.Locale,
            canEdit));
        var undoRenameCommand = UseCommand(UseMemo(() => new Command<IncomingFileCommandTarget>
            {
                Label = t.Message(new("App", "Undo")),
                Icon = new FontIconData(AppIcons.Undo),
                Accelerator = Accelerator(VirtualKey.Z, VirtualKeyModifiers.Control),
                CanExecute = canEdit,
                Execute = target => updateRenameState(current =>
                    IncomingFileCard.UndoRename(current, target.ItemId)),
            },
            t.Locale,
            canEdit));
        var redoRenameCommand = UseCommand(UseMemo(() => new Command<IncomingFileCommandTarget>
            {
                Label = t.Message(new("App", "Redo")),
                Icon = new FontIconData(AppIcons.Redo),
                Accelerator = Accelerator(VirtualKey.Y, VirtualKeyModifiers.Control),
                CanExecute = canEdit,
                Execute = target => updateRenameState(current =>
                    IncomingFileCard.RedoRename(current, target.ItemId)),
            },
            t.Locale,
            canEdit));
        var showText = IsTextTransfer(request.Items);
        UseEffect(() =>
        {
            if (Props.AcceptRequested && !view.IsDecided)
                _ = AcceptAsync();
        }, Props.AcceptRequested);

        var verificationButton = VerificationButton(
            t,
            () => setShowVerification(true),
            isEnabled: !isPending);
        var expandedFileCardHeight = windowHeight > 0
            ? Math.Clamp(
                windowHeight - AppLayout.OverlayExpandedHeightChrome,
                AppLayout.OverlayExpandedHeightMin,
                AppLayout.OverlayExpandedHeightMax)
            : AppLayout.OverlayExpandedHeightFallback;
        var fileCardAnimationKey = $"incoming-file-options:{request.RequestId:N}";
        Element BuildFileCard(bool expanded) => IncomingFileCard.Build(new(
            request,
            t,
            expanded,
            canEdit,
            expanded ? AppLayout.OverlayFileCardExpandedWidth : AppLayout.OverlayFileCardWidth,
            expanded ? expandedFileCardHeight : null,
            fileCardAnimationKey,
            destinationDirectory,
            selectedItemIds,
            targetFileNames,
            renameState.RedoFileNames,
            folderError,
            ToggleFileOptions,
            itemId => updateSelectedItemIds(current => IncomingFileCard.ToggleItem(current, itemId)),
            () => updateSelectedItemIds(current => IncomingFileCard.ToggleSelectAll(current, request.Items)),
            ResetFileOptions,
            () => setShowQuickActions(true),
            renameFileCommand,
            undoRenameCommand,
            redoRenameCommand,
            PickDestinationDirectoryAsync));

        var sender = VStack(16,
                DeviceAvatar(request.Sender.DeviceType, OverlayAvatarSize)
                    .HAlign(HorizontalAlignment.Center),
                Title(request.Sender.Alias)
                    .HeadingLevel(AutomationHeadingLevel.Level1)
                    .TextAlignment(TextAlignment.Center)
                    .HAlign(HorizontalAlignment.Center),
                HStack(8,
                        DeviceTag(RemoteDeviceNumber(request.Sender)),
                        DeviceTag(DeviceModel(t, request.Sender.DeviceModel, request.Sender.DeviceType)))
                    .HAlign(HorizontalAlignment.Center))
            .HAlign(HorizontalAlignment.Center);
        var senderElement = EnterFade(sender);

        var actions = (view.IsDecided, acceptMutation.IsPending) switch
        {
            (false, _) => UndecidedActions(),
            (true, true) => ReceivingActions(),
            (true, false) => FinishedActions(),
        };

        Element BuildScene(bool expanded) => Grid(
                columns: [GridSize.Star()],
                rows: [GridSize.Star(), GridSize.Auto],
                ScrollView(
                        VStack(28,
                                expanded && !showText ? null : senderElement,
                                expanded && !showText ? null : showText ? TextContent() : FileContent(BuildFileCard(false)))
                            .HAlign(HorizontalAlignment.Stretch))
                    // Keep the content as wide as its viewport: centering narrower
                    // content inside ScrollPresenter shifts the animation target
                    // after its first layout. Native constraints also resize in
                    // the same layout pass, without waiting for a hook render.
                    .MaxWidth(AppLayout.OverlayContentMaxWidth)
                    .HAlign(HorizontalAlignment.Stretch)
                    .Margin(horizontal: AppLayout.OverlayHorizontalChrome / 2, vertical: 0)
                    .Padding(horizontal: 0, vertical: 40)
                    .HorizontalContentAlignment(HorizontalAlignment.Stretch)
                    .IsHitTestVisible(!expanded)
                    .Grid(row: 0),
                Border(actions)
                    .Padding(horizontal: 40, vertical: 24)
                    .Grid(row: 1),
                expanded && !showText
                    ? Border(BuildFileCard(true))
                        .Padding(horizontal: AppLayout.OverlayHorizontalChrome / 2, vertical: 24)
                        .HAlign(HorizontalAlignment.Stretch)
                        .VAlign(VerticalAlignment.Stretch)
                        .Grid(row: 0)
                    : null);

        Element overlay = Grid(
                columns: [GridSize.Star()],
                rows: [GridSize.Star()],
                NavigationHost(fileOptionsNavigation, BuildScene),
                Component<DeviceVerificationDialog, DeviceVerificationDialogProps>(new(
                    request.Sender,
                    Props.Node.Identity?.Fingerprint,
                    showVerification,
                    () => setShowVerification(false))),
                showQuickActions
                    ? Component<IncomingQuickActionsDialog, IncomingQuickActionsDialogProps>(new(
                            request.Items
                                .Where(item => selectedItemIds.Contains(item.Id))
                                .Select(item => new IncomingQuickActionFile(
                                    item.Id,
                                    targetFileNames.TryGetValue(item.Id, out var renamed)
                                        ? renamed
                                        : item.FileName))
                                .ToArray(),
                            IsOpen: true,
                            () => setShowQuickActions(false),
                            names => updateRenameState(current =>
                                IncomingFileCard.ApplyQuickActionNames(current, request.Items, names))))
                        .WithKey($"incoming-quick-actions:{request.RequestId:N}")
                    : null,
                Component<RenameItemDialog, RenameItemDialogProps>(new(
                    renameItemId is not null,
                    renameFileName,
                    setRenameFileName,
                    fileName =>
                    {
                        if (renameItemId is not { } itemId)
                            return;

                        var originalName = request.Items.First(item => item.Id == itemId).FileName;
                        updateRenameState(current => IncomingFileCard.CommitRename(
                            current,
                            itemId,
                            fileName,
                            originalName));
                    },
                    () =>
                    {
                        setRenameItemId(null);
                        setRenameFileName(string.Empty);
                    })),
                announce.Region)
            .FocusTrap(focusTrap)
            .AutomationName(t.Message(new("App", "ReceiveTitle")))
            .Landmark(AutomationLandmarkType.Main);
        return EnterFade(overlay);

        Element TextContent() =>
            VStack(12,
                TextBlock(view.IsDecided
                        ? t.Message(new("App", "ReceivedMessage"))
                        : t.Message(new("App", "WantsToSendMessage")))
                    .TextAlignment(TextAlignment.Center)
                    .HAlign(HorizontalAlignment.Center),
                TextBox(view.Text ?? t.Message(new("App", "TextAvailableAfterAccept")), _ => { })
                    .IsReadOnly()
                    .AcceptsReturn()
                    .TextWrapping()
                    .MinHeight(120)
                    .MaxHeight(260)
                    .AutomationName(t.Message(new("App", "ReceivedTextContent"))),
                HStack(12,
                        verificationButton,
                        Button(
                                HStack(8,
                                    Icon(AppIcons.Copy).AccessibilityHidden(),
                                    TextBlock(copied
                                        ? t.Message(new("App", "Copied"))
                                        : t.Message(new("App", "Copy")))),
                                () => _ = CopyTextAsync())
                            .AutomationName(t.Message(new("App", "CopyReceivedText")))
                            .IsEnabled(!string.IsNullOrEmpty(view.Text))
                            .MinWidth(120))
                    .HAlign(HorizontalAlignment.Center));

        Element FileContent(Element fileCard) => VStack(12,
            EnterFade(BodyLarge(view.Status)
                    .TextAlignment(TextAlignment.Center)
                    .LiveRegion()
                    .HAlign(HorizontalAlignment.Center)),
            fileCard,
            EnterFade(verificationButton
                    .HAlign(HorizontalAlignment.Center)));

        // 全动画挂点统一判据的局部形态：suppress 时原样返回（不挂
        // enter/exit 合成过渡）。
        Element EnterFade(Element element) =>
            suppressMotion ? element : element.Transition(Transition.Enter(new FadeTransition()));

        Element UndecidedActions() =>
            VStack(12,
                    senderTrusted
                        ? null
                        : CheckBox(
                                (bool?)trustDevice,
                                value => setTrustDevice(value),
                                t.Message(new("App", "TrustDevicePrompt")))
                            .AutomationName(t.Message(new("App", "TrustDevicePrompt")))
                            .HAlign(HorizontalAlignment.Center),
                    HStack(12,
                            Button(
                                    HStack(8,
                                        Icon(AppIcons.Cancel).AccessibilityHidden(),
                                        TextBlock(t.Message(new("App", "Decline")))),
                                    () => _ = DeclineAsync())
                                .AutomationName(t.Message(new("App", "Decline")))
                                .IsEnabled(!isPending)
                                .MinWidth(120)
                                .CriticalButton(highContrast),
                            Button(
                                    HStack(8,
                                        Icon(AppIcons.Accept).AccessibilityHidden(),
                                        TextBlock(t.Message(new("App", "Accept")))),
                                    () => _ = AcceptAsync())
                                .AutomationName(t.Message(new("App", "Accept")))
                                .IsEnabled(!isPending && (showText || selectedItemIds.Count > 0))
                                .MinWidth(120)
                                .AccentButton()
                                .Ref(acceptRef)
                                // Style application replaces OnMount; append focus afterwards.
                                .OnMountAdd(_ => requestAcceptFocus()))
                        .HAlign(HorizontalAlignment.Center))
                .HAlign(HorizontalAlignment.Center);

        Element ReceivingActions() =>
            VStack(12,
                    view.State is TransferState.Preparing or TransferState.WaitingForAcceptance
                        ? ProgressIndeterminate().MaxWidth(AppLayout.OverlayProgressMaxWidth)
                            .AutomationName(view.Status)
                            .HAlign(HorizontalAlignment.Stretch)
                        : Progress(progressValue).MaxWidth(AppLayout.OverlayProgressMaxWidth)
                            .AutomationName(view.Status)
                            .HAlign(HorizontalAlignment.Stretch),
                    Caption(progressText)
                        .Foreground(Theme.SecondaryText)
                        .HAlign(HorizontalAlignment.Center),
                    Button(
                            HStack(8,
                                Icon(AppIcons.Cancel).AccessibilityHidden(),
                                TextBlock(t.Message(new("App", "Cancel")))),
                            CancelReceive)
                        .AutomationName(t.Message(new("App", "Cancel")))
                        .Ref(cancelRef)
                        .OnMountAdd(_ => requestCancelFocus())
                        .MinWidth(120)
                        .HAlign(HorizontalAlignment.Center))
                .MaxWidth(AppLayout.OverlayIncomingActionsMaxWidth)
                .HAlign(HorizontalAlignment.Stretch);

        Element FinishedActions() =>
            VStack(8,
                    TextBlock(view.Status)
                        .Foreground(view.IsError ? Theme.SystemCritical : Theme.SecondaryText)
                        .TextAlignment(TextAlignment.Center)
                        .LiveRegion(),
                    Button(
                            HStack(8,
                                Icon(AppIcons.Cancel).AccessibilityHidden(),
                                TextBlock(t.Message(new("App", "Close")))),
                            () => Props.Dismiss(request.RequestId))
                        .AutomationName(t.Message(new("App", "Close")))
                        .Ref(closeRef)
                        .OnMountAdd(_ => requestCloseFocus())
                        .MinWidth(120)
                        .HAlign(HorizontalAlignment.Center))
                .HAlign(HorizontalAlignment.Center);


        async Task AcceptAsync()
        {
            if (accepting.Current || view.IsDecided)
                return;
            accepting.Current = true;
            // 信任表达的是用户意图，落库不等传输成败。
            if (trustDevice && !senderTrusted)
                TrustedDeviceStore.Trust(new(
                    request.Sender.Fingerprint,
                    request.Sender.Alias,
                    request.Sender.DeviceType)
                {
                    TrustedAt = DateTimeOffset.Now,
                });
            cancellationRef.Current?.Dispose();
            cancellationRef.Current = new CancellationTokenSource();
            dispatchView(new IncomingTransferAction.Started(
                t.Message(new("App", "ReceivingPreparing"))));
            try
            {
                var result = await acceptMutation.RunAsync(new(
                    destinationDirectory,
                    selectedItemIds.ToArray(),
                    new Dictionary<string, string>(targetFileNames, StringComparer.Ordinal)));
                // 完成通知路由（与 Allow 档直收同源分派）：剪贴板形态（文本/
                // 图片，含 Web 来源——对齐 macOS 会话级短路无来源判别）归
                // 剪贴板同步分类且抑制通用 receive-complete（写回编排单发
                // 专用一条）；非剪贴板形态的 Web 走 Web 分享分类的通用完成
                // 面；其余走传输结果分类。单文件剪贴板形态按改名意图复核
                // （与多文件 MatchForms 同族判据）：改名项不属剪贴板形态，
                // 走按文件落盘保留的通用完成面＋入史（文本卡片无改名面，
                // 恒零涉）。
                var fromWeb = request.Sender.DeviceType == LocalSendDeviceType.Web;
                var clipboardForm = IsClipboardFormAfterRename(request.Items, targetFileNames);
                var (completeCategory, suppressGeneric) = Services.Transfers.IncomingTransferCoordinator.RouteReceiveComplete(
                    fromWeb,
                    clipboardForm);
                // 多文件会话逐文件剪贴板判据（对齐 macOS finalizeReceiverSession
                // 逐文件短路：判据按文件命中而非整会话单文件约束）。单文件剪贴
                // 板形态由下方文本/图片写回编排承载，判据不进此路径（零命中；
                // 单文件剪贴板形态落盘视图取空——见下方，多文件非判据会话历史
                // 与通用完成面取全量项）——门与协调器后台路径对称。改名项以
                // 最终文件名复核不入判据（改名=按文件落盘保留，与单文件改名
                // 行为一致）。
                var clipboardMatches = request.Items.Count > 1 && result is IncomingTransferResult.Completed matchSource
                    ? MultiFileClipboardReceiveFlow.MatchForms(request.Items, matchSource.Items, targetFileNames)
                    : [];
                IReadOnlyList<TransferredContentItem> persistedItems = [];
                if (result is IncomingTransferResult.Completed completed)
                {
                    // 单文件剪贴板形态（文本/图片，有无 preview 同判；改名项
                    // 复核后不属）不入史不落盘（写回＋删源终态，与 Allow 档
                    // 后台路径同口径）：落盘视图取空；改名项走落盘视图（按
                    // 文件落盘保留＋入史＋通用完成面）。
                    persistedItems = clipboardForm
                        ? []
                        : MultiFileClipboardReceiveFlow.PersistedView(completed.Items, clipboardMatches);
                    if (Props.SaveReceiveHistory)
                        ReceiveHistoryStore.TryRecord(
                            request.Sender.Alias,
                            new IncomingTransferResult.Completed(completed.TransferId, persistedItems),
                            TransferPresentation.TextPreview(request.Items));
                    var notificationSettings = AppSettingsStore.Load();
                    // 全剪贴板判据会话无落盘项（剪贴板同步单发承载），不出现零项
                    // 完成面。
                    if (!suppressGeneric
                        && persistedItems.Count > 0
                        && NotificationGate.CanShow(notificationSettings, completeCategory))
                    {
                        var (title, body, kind) = Services.Transfers.IncomingTransferCoordinator.CompletedNotification(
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

                var (state, bytesTransferred, status, receivedText, isError) = result switch
                {
                    IncomingTransferResult.Completed value => (
                        TransferState.Completed,
                        value.Items.Sum(static item => item.BytesTransferred),
                        // 完成标签（CompletedLabelKey 单源）：剪贴板图片同步会话
                        // （判定=剪贴板同步来源会话，与下方写回编排同判据——带落盘
                        // 副本也只是写回暂存）或零落盘项取剪贴板口径；文本会话
                        // TextReceived；其余通用落盘「已保存」。
                        t.Message(new("App", CompletedLabelKey(
                            showText,
                            clipboardForm && IsClipboardImageTransfer(request.Items),
                            persistedItems.Count))),
                        // 剪贴板文本短路形态无落盘副本：内容在 Preview；其余文本经
                        // 上传落盘，Preview 为随行摘要、读落盘副本兜底。
                        showText ? request.Items.FirstOrDefault(static item => !string.IsNullOrEmpty(item.Preview))?.Preview
                                  ?? await ReadReceivedTextAsync(value) : view.Text,
                        false),
                    IncomingTransferResult.Cancelled value => (
                        TransferState.Cancelled,
                        value.Items.Sum(static item => item.BytesTransferred),
                        t.Message(new("App", "ReceiveCancelled")),
                        view.Text,
                        false),
                    IncomingTransferResult.Failed value => (
                        TransferState.Failed,
                        value.Items.Sum(static item => item.BytesTransferred),
                        value.Failure.Message,
                        view.Text,
                        true),
                };
                dispatchView(new IncomingTransferAction.Completed(
                    state,
                    bytesTransferred,
                    status,
                    receivedText,
                    isError));
                // 接受的文本写回本机剪贴板（对齐 macOS setOnTextReceived 语义，
                // 会话级短路无来源判别）；写回侧带序列号抑制，A↔B 双向开同步
                // 不会互相放大。剪贴板文本形态（含 Web 来源确认管线）的完成
                // 通知由写回编排单发（剪贴板同步分类，上方通用 receive-complete
                // 已抑制）；其余文本静默写回。
                if (state == TransferState.Completed && !string.IsNullOrEmpty(receivedText))
                {
                    if (suppressGeneric)
                    {
                        await Services.Transfers.ClipboardTextReceiveFlow.DeliverAsync(
                            receivedText,
                            request.Sender.Alias,
                            () => t,
                            NotificationGate.ShowOrIgnore(
                                AppSettingsStore.Load(),
                                NotificationCategory.ClipboardSync)).ConfigureAwait(false);
                        // 单文件剪贴板文本形态不落盘：删源文件与写回成败解耦
                        // （无 preview 的上传落盘路径；preview 短路无源文件为空操作）。
                        if (showText && TransferPresentation.IsClipboardForm(request.Items)
                            && result is IncomingTransferResult.Completed textCompleted)
                            foreach (var item in textCompleted.Items)
                                Services.Transfers.MultiFileClipboardReceiveFlow.TryDeleteSource(item.SavedPath);
                    }
                    else
                        await AutoClipboardSync.WriteBackReceivedTextAsync(receivedText).ConfigureAwait(false);
                }
                // 剪贴板图片接受后写回＋删源（含 Web 来源——macOS finalizeReceiver
                // Session 会话级剪贴板短路无来源判别；图片专用通知由写回编排
                // 发出，上方通用 receive-complete 已抑制——单发专用一条；写回
                // 后删源与写回成败解耦、零落盘）。改名项经 clipboardForm 复核
                // 不入本门（改名=按文件落盘保留，与多文件改名复核同族）。Web
                // 剪贴板形态的 auto-accept 主路径不经确认管线，写回由负载事件
                // 承载。交付与 Allow 档后台路径同源（DeliverClipboardImageAsync）。
                if (state == TransferState.Completed
                    && clipboardForm
                    && IsClipboardImageTransfer(request.Items)
                    && result is IncomingTransferResult.Completed imageCompleted)
                {
                    await Services.Transfers.IncomingTransferCoordinator.DeliverClipboardImageAsync(
                        imageCompleted.Items,
                        request.Sender.Alias,
                        () => t).ConfigureAwait(false);
                }
                // 多文件会话剪贴板判据项写回（对齐 Mac finalizeReceiverSession 逐
                // 文件短路）：逐命中项写回（后写覆盖前写）＋剪贴板同步单发恰一条
                //（末次命中承载）；文本判据项不落盘（写回后删源文件，上方历史与
                // 通用完成面已按落盘视图剔除）。分类依据：剪贴板判据项送达通知属
                // 剪贴板同步分类，写回不受门控影响。
                if (state == TransferState.Completed && clipboardMatches.Count > 0)
                {
                    await MultiFileClipboardReceiveFlow.DeliverAsync(
                        clipboardMatches,
                        request.Sender.Alias,
                        () => t,
                        NotificationGate.ShowOrIgnore(
                            AppSettingsStore.Load(),
                            NotificationCategory.ClipboardSync)).ConfigureAwait(false);
                }
                // Keep received text visible for reading/copying, and retain failure/cancellation feedback.
                if (state == TransferState.Completed && !showText && Props.AutoReturnAfterReceive && alive.Current)
                    Props.Dismiss(request.RequestId);
            }
            catch (IncomingRequestMissingException)
            {
                // 决策超时或请求已被对侧处理：移除过期卡片，不报「请求已不存在」。
                Props.Dismiss(request.RequestId);
            }
            catch (Exception exception)
            {
                dispatchView(new IncomingTransferAction.Failed(exception.Message));
            }
            finally
            {
                accepting.Current = false;
                cancellationRef.Current?.Dispose();
                cancellationRef.Current = null;
            }
        }

        async Task DeclineAsync()
        {
            try
            {
                await declineMutation.RunAsync(true);
                Props.Dismiss(request.RequestId);
            }
            catch (IncomingRequestMissingException)
            {
                // 请求已过期或已被处理：卡片同样移除，拒绝无对象时报错无意义。
                Props.Dismiss(request.RequestId);
            }
            catch (Exception exception)
            {
                dispatchView(new IncomingTransferAction.Failed(exception.Message));
            }
        }

        void CancelReceive() => cancellationRef.Current?.Cancel();

        async Task CopyTextAsync()
        {
            if (string.IsNullOrEmpty(view.Text) || copyInProgress.Current)
                return;

            copyInProgress.Current = true;
            try
            {
                if (!await ClipboardTextService.TryCopyAsync(view.Text, "received text").ConfigureAwait(true)
                    || !alive.Current)
                {
                    return;
                }

                setCopied(true);
                announce.Announce(t.Message(new("App", "Copied")));
            }
            finally
            {
                copyInProgress.Current = false;
            }
        }

        void ToggleFileOptions()
        {
            if (fileOptionsNavigation.CurrentRoute)
            {
                fileOptionsNavigation.GoBack();
                return;
            }

            fileOptionsNavigation.Navigate(true, new NavigateOptions
            {
                Transition = NavigationTransition.None,
                ConnectedAnimationKey = fileCardAnimationKey,
            });
        }

        void OpenRenameDialog(string itemId, string currentName)
        {
            setRenameFileName(currentName);
            setRenameItemId(itemId);
        }

        void ResetFileOptions()
        {
            updateSelectedItemIds(_ => IncomingFileCard.AllItemIds(request.Items));
            updateRenameState(_ => IncomingFileCard.EmptyRenameState());
        }

        async Task PickDestinationDirectoryAsync()
        {
            try
            {
                var folder = await PickFolderAsync(new(
                    SuggestedStartLocation: PickerLocationId.Downloads,
                    CommitButtonText: t.Message(new("App", "Change"))));
                if (folder is null)
                    return;

                setDestinationDirectory(folder.Path);
                setFolderError(null);
            }
            catch (Exception exception)
            {
                setFolderError(t.Message(
                    new("App", "PickFolderFailed"),
                    ("error", exception.Message)));
            }
        }
    }

    private static async Task<string?> ReadReceivedTextAsync(IncomingTransferResult.Completed result)
    {
        var texts = new List<string>();
        foreach (var item in result.Items)
        {
            if (item.SavedPath is not { } path || !File.Exists(path))
                continue;
            texts.Add(await File.ReadAllTextAsync(path).ConfigureAwait(false));
        }

        return texts.Count == 0 ? null : string.Join(Environment.NewLine, texts);
    }
}

sealed record IncomingAcceptConfiguration(
    string DestinationDirectory,
    IReadOnlyCollection<string> AcceptedItemIds,
    IReadOnlyDictionary<string, string> TargetFileNames);
