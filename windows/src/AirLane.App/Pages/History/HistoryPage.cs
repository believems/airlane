using CommunityToolkit.WinUI.Controls;
using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Reactor.Layout;
using Microsoft.UI.Reactor.Localization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Windows.System;
using static Microsoft.UI.Reactor.Factories;
using static AirLane.Utilities.ByteSize;
using static AirLane.Services.Transfers.TransferPresentation;
using static AirLane.Controls.SegmentedElement;
using MenuFlyoutItemBase = Microsoft.UI.Reactor.Core.MenuFlyoutItemBase;

namespace AirLane.Pages.History;

sealed record HistoryEntryCommands(
    Command<ReceiveHistoryEntry> Open,
    Command<ReceiveHistoryEntry> Reveal,
    Command<ReceiveHistoryEntry> ShowInfo,
    Command<ReceiveHistoryEntry> Delete);

sealed record SentEntryCommands(
    Command<OutgoingHistoryEntry> Reveal,
    Command<OutgoingHistoryEntry> Retry,
    Command<OutgoingHistoryEntry> Delete);

/// <summary>历史页方向 tab 索引：0=接收（文件级存量 store），1=发送（会话级 store）。</summary>
internal enum HistoryDirection
{
    Received = 0,
    Sent = 1,
}

sealed class HistoryPage : Component<HistoryPageProps>
{
    public override Element Render() => RenderEachTime(context =>
    {
        var t = context.UseIntl();
        var history = Props.HistoryStore ?? ReceiveHistoryStore.Source;
        var outgoingHistory = Props.OutgoingHistoryStore ?? Services.History.OutgoingHistoryStore.Source;
        var entries = context.UseExternalStore(
            listener =>
            {
                history.Changed += listener;
                return () => history.Changed -= listener;
            },
            () => history.Entries);
        var sentEntries = context.UseExternalStore(
            listener =>
            {
                outgoingHistory.Changed += listener;
                return () => outgoingHistory.Changed -= listener;
            },
            () => outgoingHistory.Entries);
        var (direction, setDirection) = context.UseState(HistoryDirection.Received);
        var (infoEntry, setInfoEntry) = context.UseState<ReceiveHistoryEntry?>(null);
        var (confirmClear, setConfirmClear) = context.UseState(false);
        var (deleteShakeVersion, setDeleteShakeVersion) = context.UseState(0);
        var (filter, setFilter) = context.UseState(HistoryFilter.Default);
        // 发送历史行重试链：页内挂 UseSendTransfer（空待发集合——重试会话经
        // StartItemsAsync 显式提交），PIN 门走 overlay 契约（AppShell 级
        // outgoingTransfer 状态承载弹窗），重试终态回写发送历史同链。
        Action<OutgoingTransferViewState?> setOverlay = Props.SetTransferOverlay ?? (static _ => { });
        var transfer = context.UseSendTransfer(
            Props.Node,
            Props.Runtime ?? AppRuntimeState.Initial,
            [],
            _ => Array.Empty<SelectedSendItem>(),
            keepItemsForMultipleReceivers: true,
            verifyChecksums: Props.VerifyChecksumsOnSend,
            setOverlay,
            _ => { },
            _ => { },
            t);
        var today = DateOnly.FromDateTime(DateTime.Today);
        // 过滤输入泛化（IHistoryEntry 双向同构）：命令面按 tab 分派。
        // 协变转换（IReadOnlyList<out T>）零拷贝切方向。
        var activeEntries = direction == HistoryDirection.Received
            ? (IReadOnlyList<IHistoryEntry>)entries
            : sentEntries;
        var result = context.UseMemo(
            () => filter.Apply(activeEntries, today),
            direction, entries, sentEntries, filter, today);
        var visibleEntries = result.Entries;
        var entryCommands = new HistoryEntryCommands(
            context.UseCommand(context.UseMemo(() => new Command<ReceiveHistoryEntry>
                {
                    Label = t.Message(new("App", "HistoryOpenFile")),
                    Icon = new FontIconData(AppIcons.OpenFile),
                    Accelerator = Accelerator(VirtualKey.Enter),
                    Execute = entry =>
                    {
                        if (PathExists(entry.Path))
                            ShellLauncher.Open(entry.Path);
                    },
                },
                t.Locale)),
            context.UseCommand(context.UseMemo(() => new Command<ReceiveHistoryEntry>
                {
                    Label = t.Message(new("App", "HistoryShowInFolder")),
                    Icon = new FontIconData(AppIcons.Folder),
                    Execute = entry =>
                    {
                        if (PathExists(entry.Path))
                            ShellLauncher.Reveal(entry.Path);
                    },
                },
                t.Locale)),
            context.UseCommand(context.UseMemo(() => new Command<ReceiveHistoryEntry>
                {
                    Label = t.Message(new("App", "HistoryInfo")),
                    Icon = new FontIconData(AppIcons.Details),
                    Execute = entry => setInfoEntry(entry),
                },
                t.Locale)),
            context.UseCommand(context.UseMemo(() => new Command<ReceiveHistoryEntry>
                {
                    Label = t.Message(new("App", "HistoryDeleteItem")),
                    Icon = new FontIconData(AppIcons.Delete),
                    Accelerator = Accelerator(VirtualKey.Delete),
                    Execute = entry => history.Remove(entry.Id),
                },
                t.Locale, history)));
        var sentCommands = new SentEntryCommands(
            context.UseCommand(context.UseMemo(() => new Command<OutgoingHistoryEntry>
                {
                    Label = t.Message(new("App", "HistoryShowInFolder")),
                    Icon = new FontIconData(AppIcons.Folder),
                    Execute = entry => RevealSentSource(entry),
                },
                t.Locale)),
            context.UseCommand(context.UseMemo(() => new Command<OutgoingHistoryEntry>
                {
                    Label = t.Message(new("App", "Retry")),
                    Icon = new FontIconData(AppIcons.Send),
                    Execute = entry => _ = RetrySentEntryAsync(entry),
                },
                t.Locale)),
            context.UseCommand(context.UseMemo(() => new Command<OutgoingHistoryEntry>
                {
                    Label = t.Message(new("App", "HistoryDeleteItem")),
                    Icon = new FontIconData(AppIcons.Delete),
                    Accelerator = Accelerator(VirtualKey.Delete),
                    Execute = entry => outgoingHistory.Remove(entry.Id),
                },
                t.Locale, outgoingHistory)));

        var previousNavigationHistory = context.UseRef<Guid?>();
        context.UseEffect(() =>
        {
            if (Props.NavigationHistoryId is not { } historyId)
            {
                if (previousNavigationHistory.Current is not null) setInfoEntry(null);
                previousNavigationHistory.Current = null;
                return;
            }

            previousNavigationHistory.Current = historyId;

            var entry = entries.FirstOrDefault(candidate => candidate.Id == historyId);
            if (entry is null)
                Props.ConsumeNavigationHistory(historyId);
            else
                setInfoEntry(entry);
        }, Props.NavigationHistoryId, entries);

        // 方向 tab（Segmented 与托盘 flyout 同族控件）：命令面与清空动作按
        // tab 分派；深链（NavigationHistoryId）属接收条目，不在发送 tab 消费。
        var receivedTab = t.Message(new("App", "HistoryReceivedTab"));
        var sentTab = t.Message(new("App", "HistorySentTab"));
        var tabItems = context.UseMemo(
            () => new object[]
            {
                new SegmentedItem { Content = receivedTab },
                new SegmentedItem { Content = sentTab },
            },
            receivedTab,
            sentTab);

        var fileActions = FlexRow(
                AnimatedButtons.OpenFolder(
                    t.Message(new("App", "HistoryOpenDirectory")),
                    OpenDownloadDirectory,
                    label: t.Message(new("App", "HistoryOpenDirectory")),
                    iconSize: 20),
                AnimatedButtons.Delete(
                    t.Message(new("App", "HistoryDeleteAll")),
                    () => setConfirmClear(true),
                    label: t.Message(new("App", "HistoryDeleteAll")),
                    isEnabled: activeEntries.Count > 0,
                    critical: true,
                    shakeVersion: deleteShakeVersion,
                    iconSize: 20))
            with
            {
                ColumnGap = 8,
                Wrap = FlexWrap.Wrap
            };

        var filterActions = Component<HistoryFilterButton, HistoryFilterButtonProps>(new(filter, setFilter));

        var actions = Grid(
            columns: [GridSize.Star(), GridSize.Auto],
            rows: [GridSize.Auto],
            // 打开下载目录属接收面：发送 tab 不渲染（发送源目录无单一落点）。
            FlexRow(
                    direction == HistoryDirection.Received
                        ? fileActions
                        : FlexRow(
                            AnimatedButtons.Delete(
                                t.Message(new("App", "HistoryDeleteAll")),
                                () => setConfirmClear(true),
                                label: t.Message(new("App", "HistoryDeleteAll")),
                                isEnabled: activeEntries.Count > 0,
                                critical: true,
                                shakeVersion: deleteShakeVersion,
                                iconSize: 20)))
                .VAlign(VerticalAlignment.Center)
                .Margin(right: 12)
                .Grid(column: 0),
            filterActions.VAlign(VerticalAlignment.Center).Grid(column: 1));

        Element list = visibleEntries switch
        {
            [] => ScrollView(
                    Caption(t.Message(new("App", result.Error switch
                        {
                            HistorySearchError.InvalidPattern => "HistoryFilterInvalidRegex",
                            HistorySearchError.Timeout => "HistoryFilterRegexTimeout",
                            HistorySearchError.None => activeEntries.Count == 0
                                ? direction == HistoryDirection.Received ? "HistoryEmpty" : "HistorySendEmpty"
                                : "HistoryNoMatches",
                        })))
                        .Foreground(result.Error == HistorySearchError.None ? Theme.SecondaryText : Theme.SystemCritical)
                        .TextWrapping(TextWrapping.WrapWholeWords)
                        .LiveRegion())
                .HorizontalContentAlignment(HorizontalAlignment.Stretch),
            _ => (LazyVStack(
                        visibleEntries,
                        static entry => entry.Id.ToString("N"),
                        (entry, index) =>
                            HistoryRow(entry, t, entryCommands, sentCommands)
                                .PositionInSet(index + 1, visibleEntries.Count)) with
                    {
                        Spacing = 8,
                    })
                .HAlign(HorizontalAlignment.Stretch)
                .VAlign(VerticalAlignment.Stretch),
        };

        return Border(
                FlexColumn(
                        Segmented(
                                selectedIndex: (int)direction,
                                onSelectedIndexChanged: index => setDirection((HistoryDirection)index),
                                items: tabItems)
                            .HAlign(HorizontalAlignment.Left)
                            .WithKey("history-direction"),
                        actions,
                        filter.IsActive
                            ? Caption(t.Message(new("App", "HistoryFilterResults"),
                                    ("visible", visibleEntries.Count), ("total", activeEntries.Count)))
                                .Foreground(Theme.SecondaryText)
                                .LiveRegion()
                            : null,
                        list.Flex(grow: 1, basis: 0),
                        Component<ClearHistoryDialog, ClearHistoryDialogProps>(new(
                            confirmClear,
                            () =>
                            {
                                if (direction == HistoryDirection.Received)
                                    history.Clear();
                                else
                                    outgoingHistory.Clear();
                                setDeleteShakeVersion(deleteShakeVersion + 1);
                            },
                            () => setConfirmClear(false))),
                        Component<HistoryInfoDialog, HistoryInfoDialogProps>(new(
                            infoEntry,
                            () =>
                            {
                                setInfoEntry(null);
                                if (Props.NavigationHistoryId is { } historyId)
                                    Props.ConsumeNavigationHistory(historyId);
                            }))) with
                    {
                        RowGap = 20
                    })
            .Padding(AppLayout.PagePadding)
            .AutomationName(t.Message(new("App", "HistoryTitle")))
            .Landmark(AutomationLandmarkType.Main);

        void OpenDownloadDirectory()
        {
            var directory = Props.DownloadDirectory;
            if (string.IsNullOrWhiteSpace(directory))
                return;

            Directory.CreateDirectory(directory);
            ShellLauncher.Open(directory);
        }

        // 发送行「显示位置」：源路径是本机既有文件（接收侧落盘路径的对偶）；
        // 无源路径（文本/流内容会话）按不可用处理（调用侧禁用）。
        static void RevealSentSource(OutgoingHistoryEntry entry)
        {
            if (entry.Files is [var first, ..] && first.SourcePath is { } path && PathExists(path))
                ShellLauncher.Reveal(path);
        }

        // 发送历史行共享重发（与发送页批次失败行同链）：解析（设备在线+文件
        // 存在守卫）→标准发送链提交；失败回执（离线/缺失）走单台失败通知。
        async Task RetrySentEntryAsync(OutgoingHistoryEntry entry)
        {
            if (Props.Node is null)
                return;
            var runtime = Props.Runtime ?? AppRuntimeState.Initial;
            var sourcePaths = (string[])[
                .. entry.Files.Where(static file => file.SourcePath is not null)
                    .Select(static file => file.SourcePath!)];
            var resolution = RetryOutgoingTransfer.Resolve(runtime.Devices, entry.PeerFingerprint, sourcePaths, t);
            if (resolution is OutgoingRetryResolution.Ready ready)
                await transfer.StartItemsAsync(ready.Device, null, null, ready.Items).ConfigureAwait(true);
            else if (resolution is OutgoingRetryResolution.Failed { Reason: { } reason }
                     && NotificationGate.CanShow(AppSettingsStore.Load(), NotificationCategory.Transfers))
                AppNotificationService.Show(t.Message(new("App", "SendTitle")), reason, "send-failed");
        }
    });

    private static Element HistoryRow(
        IHistoryEntry entry,
        IntlAccessor t,
        HistoryEntryCommands commands,
        SentEntryCommands sentCommands)
    {
        var exists = PathExists(entry.Path);
        var when = entry.Time.ToLocalTime();
        // 接收/发送行同构：图标+标题+副题（时间·大小·对端），发送会话加失败线
        // （caution 色，成功会话无线）；多文件会话标题取「N 个项目」本地化形态。
        var isSent = entry is OutgoingHistoryEntry;
        var title = entry is OutgoingHistoryEntry { IsText: false, Files.Count: > 1 } sent
            ? t.Message(new("App", "HistorySentItems"), ("count", sent.Files.Count))
            : entry.DisplayTitle;
        var subtitle = t.Message(
            new("App", isSent ? "HistoryOutgoingSubtitle" : "HistorySubtitle"),
            ("date", when.ToString("g")),
            ("size", FormatBytes(entry.Size)),
            ("sender", entry.PeerOrSenderAlias));
        var sentEntry = entry as OutgoingHistoryEntry;
        var failureText = sentEntry is null ? null : OutgoingFailureText(t, sentEntry);

        MenuFlyoutItemBase[] EntryMenuItems() => isSent
            ?
            [
                MenuItem(sentCommands.Reveal, sentEntry!) with { IsEnabled = SentSourceExists(sentEntry!) },
                // 共享重发：持久化源路径+对端指纹为输入（文件缺失守卫在解析层）；
                // 无源路径会话（文本/流内容）不可重发。
                MenuItem(sentCommands.Retry, sentEntry!) with { IsEnabled = SentSourceExists(sentEntry!) },
                MenuItem(sentCommands.Delete, sentEntry!),
            ]
            :
            [
                MenuItem(commands.Open, (ReceiveHistoryEntry)entry) with { IsEnabled = exists },
                MenuItem(commands.Reveal, (ReceiveHistoryEntry)entry) with { IsEnabled = exists },
                MenuItem(commands.ShowInfo, (ReceiveHistoryEntry)entry),
                MenuItem(commands.Delete, (ReceiveHistoryEntry)entry),
            ];

        var body = VStack(4,
                TextBlock(title)
                    .TextTrimming(TextTrimming.CharacterEllipsis)
                    .ToolTip(title),
                Caption(subtitle)
                    .Foreground(Theme.SecondaryText)
                    .TextTrimming(TextTrimming.CharacterEllipsis)
                    .ToolTip(subtitle),
                failureText is null
                    ? null
                    : Caption(failureText)
                        .Foreground(Theme.SystemCaution)
                        .TextTrimming(TextTrimming.CharacterEllipsis)
                        .ToolTip(failureText));

        return Border(
                Grid(
                    columns: [GridSize.Auto, GridSize.Star(), GridSize.Auto],
                    rows: [GridSize.Auto],
                    Border(Icon(FileTypeGlyphs.ForKind(entry.GlyphKind)).AccessibilityHidden())
                        .Size(40, 40)
                        .CornerRadius(20)
                        .Background(Theme.SubtleFill)
                        .HAlign(HorizontalAlignment.Center)
                        .VAlign(VerticalAlignment.Center)
                        .Grid(column: 0),
                    body
                        .Margin(horizontal: 12, vertical: 0)
                        .VAlign(VerticalAlignment.Center)
                        .Grid(column: 1),
                    AnimatedButtons.More(
                            t.Message(new("App", "HistoryEntryActions"), ("file", title)),
                            MenuItems(
                                FlyoutPlacementMode.BottomEdgeAlignedRight,
                                EntryMenuItems()))
                        .VAlign(VerticalAlignment.Center)
                        .Grid(column: 2)))
            .Padding(12)
            .CornerRadius(8)
            .Background(Theme.CardBackground)
            .WithBorder(Theme.CardStroke)
            .WithContextFlyout(MenuItems(EntryMenuItems()));

        static bool SentSourceExists(OutgoingHistoryEntry entry) =>
            entry.Files is [var first, ..] && first.SourcePath is { } path && PathExists(path);
    }

    private static bool PathExists(string path) =>
        !string.IsNullOrWhiteSpace(path) && (File.Exists(path) || Directory.Exists(path));
}
