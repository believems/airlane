using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Hosting;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Automation.Provider;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;
using AirLane.Pages.History;
using AirLane.Services.History;
using AirLane.TestSupport;
using static Microsoft.UI.Reactor.Factories;
using XamlMenuFlyout = Microsoft.UI.Xaml.Controls.MenuFlyout;

namespace AirLane.App.WinUI.Tests;

[TestClass]
[TestCategory("UI")]
public sealed class HistoryPageTests
{
    [UITestMethod]
    public async Task TextEntriesShowTheirPreviewAndSkipPathActions()
    {
        await using var directory = new TemporaryDirectory();
        var text = TextEntry("hello from macOS 🌏");
        var store = new MemoryHistoryStore(text);
        await using var page = new PageFixture(directory.Path, store);
        await UntilAsync(() => page.RowButtons.Count == 1);
        Assert.Contains("hello from macOS 🌏", page.Texts);
        Assert.IsFalse(page.Texts.Contains("message.txt"),
            "Text rows show the received preview, not the protocol filename.");
        await WithMenuAsync(page.RowButton(text), items =>
        {
            Assert.IsFalse(items.Single(item => item.Text == "Open file").IsEnabled,
                "Text entries have no saved file to open.");
            Assert.IsFalse(items.Single(item => item.Text == "Show in folder").IsEnabled);
            Assert.IsTrue(items.Single(item => item.Text == "Info").IsEnabled);
            Invoke(items.Single(item => item.Text == "Info"));
        });
        await UntilAsync(() => page.OpenDialog is not null
            && Descendants<TextBlock>(page.OpenDialog).Any(block => block.Text == "hello from macOS 🌏"));
        var texts = Descendants<TextBlock>(page.OpenDialog!).Select(block => block.Text).ToList();
        Assert.Contains("hello from macOS 🌏", texts);
        Assert.IsFalse(texts.Contains("Path"), "The info dialog omits the path row for text entries.");
    }

    [UITestMethod]
    public async Task StoreUpdatesEmptyRowsAdditionRemovalAndClearingWithoutLeakingSubscriptions()
    {
        await using var directory = new TemporaryDirectory();
        var store = new MemoryHistoryStore();
        var page = new PageFixture(directory.Path, store);
        try
        {
            await UntilAsync(() => page.Texts.Contains("No receive history yet; received files are listed here automatically") && store.SubscriberCount == 1);
            Assert.IsFalse(page.ClearButton.IsEnabled);
            var first = Entry(directory.Path, "first.txt");
            var second = Entry(directory.Path, "second.txt");
            store.Replace(first, second);
            await UntilAsync(() => page.RowButtons.Count == 2);
            Assert.IsTrue(page.ClearButton.IsEnabled);
            Assert.IsFalse(page.Texts.Contains("No receive history yet; received files are listed here automatically"));
            var secondButton = page.RowButton(second);
            Assert.IsTrue(secondButton.Focus(FocusState.Programmatic));
            store.Replace(second);
            await UntilAsync(() => page.RowButtons.Count == 1);
            Assert.AreNotEqual(FocusState.Unfocused, page.RowButton(second).FocusState,
                "Removing a different record must not discard keyboard focus on the retained row.");
            Assert.IsFalse(page.Texts.Contains(first.FileName));
            store.Replace();
            await UntilAsync(() => page.Texts.Contains("No receive history yet; received files are listed here automatically") && !page.ClearButton.IsEnabled);
            Assert.AreEqual(1, store.SubscriberCount);
            Assert.IsEmpty(store.Removed);
            Assert.AreEqual(0, store.ClearCount, "External notifications aren't user clear commands.");
        }
        finally { await page.DisposeAsync(); }
        Assert.AreEqual(0, store.SubscriberCount);
    }

    [UITestMethod]
    [DataRow("file")]
    [DataRow("directory")]
    [DataRow("missing")]
    public async Task NativeMenuGatesMissingPathsAndDeletesOnlyTheSelectedRecord(string pathKind)
    {
        await using var directory = new TemporaryDirectory();
        var target = Entry(directory.Path, "target.txt");
        var retained = Entry(directory.Path, "retained.txt");
        if (pathKind == "file") File.WriteAllText(target.Path, "Owned file must remain");
        if (pathKind == "directory") Directory.CreateDirectory(target.Path);
        File.WriteAllText(retained.Path, "Retained bytes");
        var store = new MemoryHistoryStore(target, retained);
        await using var page = new PageFixture(directory.Path, store);
        await UntilAsync(() => page.RowButtons.Count == 2);
        await WithMenuAsync(page.RowButton(target), items =>
        {
            Assert.AreEqual(pathKind != "missing", items.Single(item => item.Text == "Open file").IsEnabled);
            Assert.AreEqual(pathKind != "missing", items.Single(item => item.Text == "Show in folder").IsEnabled);
            Assert.IsTrue(items.Single(item => item.Text == "Info").IsEnabled);
            var delete = items.Single(item => item.Text == "Remove from history");
            Assert.IsTrue(delete.IsEnabled);
            Invoke(delete);
        });
        await UntilAsync(() => page.RowButtons.Count == 1);
        Assert.AreSequenceEqual(new[] { target.Id }, store.Removed);
        Assert.AreSequenceEqual(new[] { retained.Id }, store.Entries.Select(entry => entry.Id));
        Assert.AreEqual("Retained bytes", File.ReadAllText(retained.Path));
        Assert.AreEqual(pathKind == "file", File.Exists(target.Path));
        Assert.AreEqual(pathKind == "directory", Directory.Exists(target.Path));
    }

    [UITestMethod]
    [DataRow(false)]
    [DataRow(true)]
    public async Task ClearRequiresConfirmationAndNeverDeletesReceivedFiles(bool confirm)
    {
        await using var directory = new TemporaryDirectory();
        var entry = Entry(directory.Path, "owned.txt");
        File.WriteAllText(entry.Path, "Owned received bytes");
        var store = new MemoryHistoryStore(entry);
        await using var page = new PageFixture(directory.Path, store);
        await UntilAsync(() => page.RowButtons.Count == 1);
        Invoke(page.ClearButton);
        // 存在≠已布局：对话框在场且标题已渲染才可断言文案（防全量负载下偶败）。
        await UntilAsync(() => page.OpenDialog is { } dialog && dialog.Title is string { Length: > 0 });
        var dialog = page.OpenDialog!;
        Assert.AreEqual("Delete receive history?", dialog.Title);
        Assert.AreEqual(0, store.ClearCount);
        await ClickDialogButtonAsync(dialog, confirm ? "PrimaryButton" : "SecondaryButton");
        await UntilAsync(() => page.OpenDialog is null && store.ClearCount == (confirm ? 1 : 0));
        Assert.AreEqual(confirm ? 0 : 1, store.Entries.Count);
        Assert.AreEqual("Owned received bytes", File.ReadAllText(entry.Path));
        if (confirm)
            await UntilAsync(() => page.Texts.Contains("No receive history yet; received files are listed here automatically") && !page.ClearButton.IsEnabled);
        else
            Assert.IsTrue(page.ClearButton.IsEnabled);
    }

    [UITestMethod]
    public async Task NavigationShowsActualEntryInfoAndConsumesTheRequestOnClose()
    {
        await using var directory = new TemporaryDirectory();
        var entry = Entry(directory.Path, "报告 🌏.txt");
        var store = new MemoryHistoryStore(entry);
        await using var page = new PageFixture(directory.Path, store, entry.Id);
        await UntilAsync(() => page.OpenDialog is not null
            && Descendants<TextBlock>(page.OpenDialog).Any(block => block.Text == entry.FileName));
        var dialog = page.OpenDialog!;
        Assert.AreEqual("File info", dialog.Title);
        var texts = Descendants<TextBlock>(dialog).Select(block => block.Text).ToList();
        Assert.Contains(entry.FileName, texts);
        Assert.Contains(entry.Path, texts);
        Assert.Contains(entry.SenderAlias, texts);
        Assert.Contains("123 B", texts);
        Assert.Contains(entry.ReceivedAt.ToLocalTime().ToString("F"), texts);
        Assert.IsEmpty(page.Consumed);
        await ClickDialogButtonAsync(dialog, "PrimaryButton");
        await UntilAsync(() => page.OpenDialog is null && page.Consumed.Count == 1);
        Assert.AreEqual(entry.Id, page.Consumed.Single());
        Assert.AreSequenceEqual(new[] { entry }, store.Entries);
        Assert.IsEmpty(store.Removed);
        Assert.AreEqual(0, store.ClearCount);
    }

    [UITestMethod]
    public async Task MissingNavigationRequestIsConsumedWithoutOpeningAnEmptyDialog()
    {
        await using var directory = new TemporaryDirectory();
        var store = new MemoryHistoryStore();
        var missing = Guid.NewGuid();
        await using var page = new PageFixture(directory.Path, store, missing);
        await UntilAsync(() => page.Consumed.Count == 1 && page.Texts.Contains("No receive history yet; received files are listed here automatically"));
        Assert.AreEqual(missing, page.Consumed.Single());
        Assert.IsNull(page.OpenDialog);
        Assert.IsEmpty(store.Removed);
        Assert.AreEqual(0, store.ClearCount);
    }

    [UITestMethod]
    public async Task ReplacingTheStoreUnsubscribesOldSourceAndUsesTheLatestDeleteCommand()
    {
        await using var directory = new TemporaryDirectory();
        var oldEntry = Entry(directory.Path, "old.txt");
        var newEntry = Entry(directory.Path, "new.txt");
        var oldStore = new MemoryHistoryStore(oldEntry);
        var newStore = new MemoryHistoryStore(newEntry);
        var page = new PageFixture(directory.Path, oldStore);
        try
        {
            await UntilAsync(() => page.RowButtons.Count == 1 && oldStore.SubscriberCount == 1);
            page.ReplaceStore(newStore);
            await UntilAsync(() => page.Texts.Contains(newEntry.FileName) && newStore.SubscriberCount == 1
                && oldStore.SubscriberCount == 0);
            Assert.IsFalse(page.Texts.Contains(oldEntry.FileName));
            await WithMenuAsync(page.RowButton(newEntry), items => Invoke(items.Single(item => item.Text == "Remove from history")));
            await UntilAsync(() => page.Texts.Contains("No receive history yet; received files are listed here automatically"));
            Assert.AreSequenceEqual(new[] { newEntry.Id }, newStore.Removed);
            Assert.IsEmpty(oldStore.Removed);
            Assert.AreSequenceEqual(new[] { oldEntry }, oldStore.Entries);
        }
        finally { await page.DisposeAsync(); }
        Assert.AreEqual(0, oldStore.SubscriberCount);
        Assert.AreEqual(0, newStore.SubscriberCount);
    }

    [UITestMethod]
    public async Task DirectionTabsShowBothSidesAndDispatchSentRowCommands()
    {
        await using var directory = new TemporaryDirectory();
        var received = Entry(directory.Path, "received.txt");
        var receiveStore = new MemoryHistoryStore(received);
        var source = Path.Combine(directory.Path, "sent-file.txt");
        File.WriteAllText(source, "sent bytes");
        var sentFile = SentEntry("sent-file.txt", source);
        var sentText = SentTextEntry("sent text preview");
        var sentStore = new MemoryOutgoingHistoryStore(sentFile, sentText);
        await using var page = new PageFixture(directory.Path, receiveStore, outgoingStore: sentStore);
        try
        {
            // 默认接收 tab：接收行可见，发送条目不出现。
            await UntilAsync(() => page.RowButtons.Count == 1);
            Assert.IsTrue(page.Texts.Contains("received.txt"));
            Assert.IsFalse(page.Texts.Contains("sent-file.txt"));

            // 切发送 tab：会话级条目（文件+文本）同列呈现，接收行退出。
            await page.SelectDirectionAsync(HistoryDirection.Sent);
            await UntilAsync(() => page.RowButtons.Count == 2);
            Assert.IsTrue(page.Texts.Contains("sent-file.txt"));
            Assert.IsTrue(page.Texts.Contains("sent text preview"));
            Assert.IsFalse(page.Texts.Contains("received.txt"));

            // 发送行命令面按 tab 分派：显示位置（源存在=可用）+删除；无 Open/Info。
            await WithMenuAsync(page.RowButton(sentFile.DisplayTitle), items =>
            {
                Assert.IsFalse(items.Any(item => item.Text is "Open file" or "Info"),
                    "发送行不挂接收专属命令。");
                Assert.IsTrue(items.Single(item => item.Text == "Show in folder").IsEnabled);
                var delete = items.Single(item => item.Text == "Remove from history");
                Assert.IsTrue(delete.IsEnabled);
                Invoke(delete);
            });
            await UntilAsync(() => page.RowButtons.Count == 1);
            Assert.AreSequenceEqual(new[] { sentFile.Id }, sentStore.Removed);
            Assert.AreEqual(0, receiveStore.Removed.Count, "发送 tab 的删除不触接收 store。");

            // 文本发送会话无源路径：显示位置禁用（可辨认不可重发面）。
            await WithMenuAsync(page.RowButton(sentText.DisplayTitle), items =>
                Assert.IsFalse(items.Single(item => item.Text == "Show in folder").IsEnabled));
        }
        finally { await page.DisposeAsync(); }
    }

    [UITestMethod]
    public async Task SentTabShowsItsOwnEmptyStateAndClearsOnlyTheSentStore()
    {
        await using var directory = new TemporaryDirectory();
        var received = Entry(directory.Path, "received.txt");
        var receiveStore = new MemoryHistoryStore(received);
        var sentStore = new MemoryOutgoingHistoryStore();
        await using var page = new PageFixture(directory.Path, receiveStore, outgoingStore: sentStore);
        try
        {
            await page.SelectDirectionAsync(HistoryDirection.Sent);
            await UntilAsync(() => page.Texts.Contains("No send history yet; send sessions are listed here automatically")
                && !page.ClearButton.IsEnabled);

            sentStore.Replace(SentEntry("later.txt", Path.Combine(directory.Path, "later.txt")));
            await UntilAsync(() => page.RowButtons.Count == 1 && page.ClearButton.IsEnabled);
            Invoke(page.ClearButton);
            await UntilAsync(() => page.OpenDialog is { } dialog && dialog.Title is string { Length: > 0 });
            await ClickDialogButtonAsync(page.OpenDialog!, "PrimaryButton");
            await UntilAsync(() => sentStore.ClearCount == 1 && page.RowButtons.Count == 0);
            Assert.AreEqual(0, receiveStore.ClearCount, "清空动作按 tab 分派，不触接收 store。");
            Assert.AreEqual(1, receiveStore.Entries.Count);
        }
        finally { await page.DisposeAsync(); }
    }

    // Only the store boundary is substituted. Rendering, keyed list reconciliation,
    // commands, menus and dialogs come from the production HistoryPage. UIA Invoke
    // exercises native control wiring, not OS mouse/keyboard or shell launching.
    private sealed class PageFixture : IAsyncDisposable
    {
        private Action<IReceiveHistoryStore>? _replaceStore;
        public ReactorHostControl Host { get; } = new() { Width = 1000, Height = 640 };
        public List<Guid> Consumed { get; } = [];
        public List<string> Texts => Descendants<TextBlock>(Host).Where(IsRealized).Select(block => block.Text).ToList();
        public List<Button> RowButtons => Descendants<ItemsRepeater>(Host)
            .SelectMany(repeater => Enumerable.Range(0, repeater.ItemsSourceView?.Count ?? 0)
                .Select(repeater.TryGetElement).OfType<UIElement>())
            .SelectMany(Descendants<Button>)
            .Where(button => AutomationProperties.GetName(button).StartsWith("Actions for ", StringComparison.Ordinal)).ToList();
        public Button ClearButton => Descendants<Button>(Host).Single(button => AutomationProperties.GetName(button) == "Delete history");
        public ContentDialog? OpenDialog => Host.XamlRoot is not { } root ? null
            : VisualTreeHelper.GetOpenPopupsForXamlRoot(root)
                .SelectMany(popup => Descendants<ContentDialog>(popup.Child)).SingleOrDefault();
        public Button RowButton(ReceiveHistoryEntry entry) => RowButton(entry.DisplayTitle);
        public Button RowButton(string title) => RowButtons.Single(button => AutomationProperties.GetName(button) == "Actions for " + title);

        public PageFixture(string directory, IReceiveHistoryStore store, Guid? navigationId = null, IOutgoingHistoryStore? outgoingStore = null)
        {
            TestApplication.TestWindow.Content = Host;
            Host.Mount(context =>
            {
                var (currentStore, setStore) = context.UseState(store);
                var (currentNavigationId, setNavigationId) = context.UseState(navigationId);
                _replaceStore = setStore;
                return LocaleProvider("en-US", Component<HistoryPage, HistoryPageProps>(new(
                    directory, currentNavigationId, id =>
                    {
                        Consumed.Add(id);
                        setNavigationId(null);
                    }, currentStore, outgoingStore)), global::AirLane.AppShell.Resources, defaultLocale: "en-US");
            });
        }

        /// <summary>切方向 tab：真 Segmented 控件编程式选档（SelectionChanged 事件管线与用户点击同链）。</summary>
        public async Task SelectDirectionAsync(HistoryDirection direction)
        {
            await UntilAsync(() => Descendants<CommunityToolkit.WinUI.Controls.SegmentedItem>(Host).Count() >= 2);
            var segmented = Descendants<CommunityToolkit.WinUI.Controls.Segmented>(Host).Single();
            segmented.SelectedIndex = (int)direction;
            await Task.Yield();
        }

        public void ReplaceStore(IReceiveHistoryStore store)
        {
            Assert.IsNotNull(_replaceStore);
            _replaceStore(store);
        }

        public async ValueTask DisposeAsync()
        {
            try
            {
                if (OpenDialog is { } dialog)
                {
                    dialog.Hide();
                    await UntilAsync(() => OpenDialog is null);
                }
            }
            finally
            {
                Host.Dispose();
                TestApplication.TestWindow.Content = new Grid();
            }
            await Task.Yield();
        }
    }

    private sealed class MemoryHistoryStore(params ReceiveHistoryEntry[] entries) : IReceiveHistoryStore
    {
        private Action? _changed;
        public IReadOnlyList<ReceiveHistoryEntry> Entries { get; private set; } = entries;
        public int SubscriberCount => _changed?.GetInvocationList().Length ?? 0;
        public List<Guid> Removed { get; } = [];
        public int ClearCount { get; private set; }
        public event Action? Changed { add => _changed += value; remove => _changed -= value; }
        public void Replace(params ReceiveHistoryEntry[] next) { Entries = next; _changed?.Invoke(); }
        public void Remove(Guid id) { Removed.Add(id); Replace(Entries.Where(entry => entry.Id != id).ToArray()); }
        public void Clear() { ClearCount++; Replace(); }
    }

    private sealed class MemoryOutgoingHistoryStore(params OutgoingHistoryEntry[] entries) : IOutgoingHistoryStore
    {
        private Action? _changed;
        public IReadOnlyList<OutgoingHistoryEntry> Entries { get; private set; } = entries;
        public int SubscriberCount => _changed?.GetInvocationList().Length ?? 0;
        public List<Guid> Removed { get; } = [];
        public int ClearCount { get; private set; }
        public event Action? Changed { add => _changed += value; remove => _changed -= value; }
        public void Replace(params OutgoingHistoryEntry[] next) { Entries = next; _changed?.Invoke(); }
        public void Remove(Guid id) { Removed.Add(id); Replace(Entries.Where(entry => entry.Id != id).ToArray()); }
        public void Clear() { ClearCount++; Replace(); }
    }

    private static OutgoingHistoryEntry SentEntry(string name, string sourcePath, string? failureCode = null) =>
        new(Guid.NewGuid(), "Owned peer", "FP-PEER", (OutgoingHistoryFile[])[new(name, sourcePath)], 123,
            new DateTimeOffset(2026, 10, 11, 10, 30, 0, TimeSpan.Zero))
        {
            FailureCode = failureCode,
        };

    private static OutgoingHistoryEntry SentTextEntry(string preview) =>
        new(Guid.NewGuid(), "Owned peer", "FP-PEER", [], preview.Length,
            new DateTimeOffset(2026, 10, 11, 10, 30, 0, TimeSpan.Zero))
        {
            PreviewText = preview,
        };

    private static ReceiveHistoryEntry Entry(string directory, string name) =>
        new(Guid.NewGuid(), name, Path.Combine(directory, name), 123, "Owned sender", new DateTimeOffset(2026, 10, 11, 10, 30, 0, TimeSpan.Zero));

    private static ReceiveHistoryEntry TextEntry(string preview) =>
        new(Guid.NewGuid(), string.Empty, string.Empty, 123, "Owned sender", new DateTimeOffset(2026, 10, 11, 10, 30, 0, TimeSpan.Zero))
        {
            PreviewText = preview,
        };

    private static async Task WithMenuAsync(Button owner, Action<MenuFlyoutItem[]> action)
    {
        Assert.IsInstanceOfType<XamlMenuFlyout>(owner.Flyout);
        var menu = (XamlMenuFlyout)owner.Flyout;
        var opened = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var closed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        void OnOpened(object? sender, object args) => opened.TrySetResult();
        void OnClosed(object? sender, object args) => closed.TrySetResult();
        menu.Opened += OnOpened;
        menu.Closed += OnClosed;
        try
        {
            menu.ShowAt(owner);
            await opened.Task.WaitAsync(TimeSpan.FromSeconds(10));
            action(menu.Items.OfType<MenuFlyoutItem>().ToArray());
        }
        finally
        {
            menu.Hide();
            if (opened.Task.IsCompletedSuccessfully)
                await closed.Task.WaitAsync(TimeSpan.FromSeconds(10));
            menu.Opened -= OnOpened;
            menu.Closed -= OnClosed;
        }
    }

    private static async Task ClickDialogButtonAsync(ContentDialog dialog, string name)
    {
        await UntilAsync(() => Descendants<Button>(dialog).Any(button => button.Name == name));
        Invoke(Descendants<Button>(dialog).Single(button => button.Name == name));
    }

    private static void Invoke(Button button)
    {
        var provider = new ButtonAutomationPeer(button).GetPattern(PatternInterface.Invoke) as IInvokeProvider;
        Assert.IsNotNull(provider);
        provider.Invoke();
    }

    private static void Invoke(MenuFlyoutItem item)
    {
        var provider = new MenuFlyoutItemAutomationPeer(item).GetPattern(PatternInterface.Invoke) as IInvokeProvider;
        Assert.IsNotNull(provider);
        provider.Invoke();
    }

    private static IEnumerable<T> Descendants<T>(DependencyObject root) where T : DependencyObject
    {
        if (root is T match) yield return match;
        for (var index = 0; index < VisualTreeHelper.GetChildrenCount(root); index++)
            foreach (var child in Descendants<T>(VisualTreeHelper.GetChild(root, index))) yield return child;
    }

    private static bool IsRealized(DependencyObject control)
    {
        for (var current = control; VisualTreeHelper.GetParent(current) is { } parent; current = parent)
            if (parent is ItemsRepeater repeater)
                return current is UIElement element && repeater.GetElementIndex(element) >= 0;
        return true;
    }

    private static async Task UntilAsync(Func<bool> condition, Func<string>? diagnostic = null)
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline) Assert.Fail("Timed out waiting for the real history page. " + diagnostic?.Invoke());
            await Task.Delay(25);
        }
    }
}
