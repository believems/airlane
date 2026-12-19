using AirLane.Pages.History;
using AirLane.Services.History;
using AirLane.Utilities;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// HistoryFilter 条目泛化（IHistoryEntry 接收/发送双向同构）：搜索面
/// （标题/对端/路径）、类型过滤、时间范围与排序在两方向条目混排下同语义。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class HistoryFilterGenericTests
{
    private static readonly DateOnly Today = new(2026, 12, 19);

    [TestMethod]
    public void SearchMatchesTitlePeerAndPathAcrossBothDirections()
    {
        var entries = new IHistoryEntry[]
        {
            Received("notes.txt", "Mac peer", @"C:\Downloads\notes.txt", Today.AddDays(-1)),
            Sent("photo.png", "Mac peer", @"C:\Users\me\Pictures\photo.png", Today),
            SentText("hello world", "Phone peer", Today),
        };

        var byTitle = new HistoryFilter(Search: "hello").Apply(entries, Today);
        Assert.AreSequenceEqual(
            new[] { "hello world" },
            byTitle.Entries.Select(entry => entry.DisplayTitle));

        var byPeer = new HistoryFilter(Search: "phone").Apply(entries, Today);
        Assert.AreEqual(1, byPeer.Entries.Count);
        Assert.AreEqual("Phone peer", byPeer.Entries[0].PeerOrSenderAlias);

        var byPath = new HistoryFilter(Search: "pictures").Apply(entries, Today);
        Assert.AreEqual(1, byPath.Entries.Count);
        Assert.AreEqual("photo.png", byPath.Entries[0].DisplayTitle);
    }

    [TestMethod]
    public void TypeAndTimeFiltersApplyToSessionLevelEntries()
    {
        var entries = new IHistoryEntry[]
        {
            Received("movie.mp4", "A", @"C:\D\movie.mp4", Today.AddDays(-10)),
            Sent("song.mp3", "B", @"C:\S\song.mp3", Today),
            SentText("text-only", "C", Today),
        };

        var audioOnly = new HistoryFilter { FileTypes = [FileTypeGlyphKind.Audio] }.Apply(entries, Today);
        Assert.AreEqual(1, audioOnly.Entries.Count);
        Assert.AreEqual("song.mp3", audioOnly.Entries[0].DisplayTitle);

        var lastSevenDays = new HistoryFilter(TimeRange: HistoryTimeRange.LastSevenDays).Apply(entries, Today);
        Assert.AreEqual(2, lastSevenDays.Entries.Count);
        Assert.IsFalse(lastSevenDays.Entries.Any(entry => entry.DisplayTitle == "movie.mp4"));
    }

    [TestMethod]
    public void SortOrdersUseGenericTimeAndSizeFields()
    {
        var entries = new IHistoryEntry[]
        {
            Sent("a.png", "A", @"C:\a.png", Today, size: 100),
            Received("b.txt", "B", @"C:\b.txt", Today.AddDays(-2), size: 900),
            Sent("c.jpg", "C", @"C:\c.jpg", Today.AddDays(-1), size: 500),
        };

        var newest = new HistoryFilter(SortOrder: HistorySortOrder.Newest).Apply(entries, Today);
        CollectionAssert.AreEqual(
            new[] { "a.png", "c.jpg", "b.txt" },
            newest.Entries.Select(entry => entry.DisplayTitle).ToArray());

        var largest = new HistoryFilter(SortOrder: HistorySortOrder.SizeDescending).Apply(entries, Today);
        CollectionAssert.AreEqual(
            new[] { "b.txt", "c.jpg", "a.png" },
            largest.Entries.Select(entry => entry.DisplayTitle).ToArray());
    }

    private static ReceiveHistoryEntry Received(string name, string sender, string path, DateOnly date, long size = 10) =>
        new(Guid.NewGuid(), name, path, size, sender, date.ToDateTime(TimeOnly.MinValue, DateTimeKind.Local));

    private static OutgoingHistoryEntry Sent(string name, string peer, string path, DateOnly date, long size = 10) =>
        new(Guid.NewGuid(), peer, "FP-" + peer, (OutgoingHistoryFile[])[new(name, path)], size, date.ToDateTime(TimeOnly.MinValue, DateTimeKind.Local))
        {
            FailureCode = "failed",
        };

    private static OutgoingHistoryEntry SentText(string preview, string peer, DateOnly date) =>
        new(Guid.NewGuid(), peer, "FP-" + peer, [], preview.Length, date.ToDateTime(TimeOnly.MinValue, DateTimeKind.Local))
        {
            PreviewText = preview,
        };
}
