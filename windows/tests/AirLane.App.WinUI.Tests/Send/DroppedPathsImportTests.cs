using System.Text;
using AirLane.Services.Transfers;
using AirLane.TestSupport;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// WM_DROPFILES 原生兜底的路径导入契约：拖拽 shell 给的本地路径按不可信
/// 输入消毒（UNC/相对/空/不存在/reparse 拒收），文件与文件夹（递归）与
/// XAML 拖拽面汇入同一种 SelectedSendItem 列表。
/// </summary>
[TestClass]
public sealed class DroppedPathsImportTests
{
    [TestMethod]
    [TestCategory("Unit")]
    public async Task DroppedPathsImportFilesAndFoldersIntoTheSendList()
    {
        using var directory = new TemporaryDirectory();
        var filePath = Path.Combine(directory.Path, "file.txt");
        // 无 BOM 写入：长度断言只数内容字节（Encoding.UTF8 自带 3 字节 BOM）。
        await File.WriteAllTextAsync(filePath, "内容 🦊", new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
        var subfolder = Path.Combine(directory.Path, "子目录");
        Directory.CreateDirectory(subfolder);
        var nested = Path.Combine(subfolder, "nested.bin");
        await File.WriteAllBytesAsync(nested, [1, 2, 3]);

        var selected = await SelectedSendItemReader.FromDroppedPathsAsync((string[])[filePath, subfolder]);

        Assert.AreEqual(2, selected.Count, "一个文件＋一个文件夹（递归单文件）。");
        Assert.AreEqual("file.txt", selected[0].DisplayName);
        Assert.AreEqual(filePath, selected[0].LocalPath);
        Assert.AreEqual(11, selected[0].Length); // UTF-8 字节数：内3+容3+空1+🦊4
        Assert.AreEqual("子目录/nested.bin", selected[1].DisplayName, "文件夹条目走 protocolName 相对路径。");
        Assert.AreEqual(nested, selected[1].LocalPath);
    }

    [TestMethod]
    [TestCategory("Unit")]
    public async Task DroppedPathsRejectUnsafeAndMissingEntries()
    {
        using var directory = new TemporaryDirectory();
        var existing = Path.Combine(directory.Path, "exists.txt");
        await File.WriteAllTextAsync(existing, "x");

        var selected = await SelectedSendItemReader.FromDroppedPathsAsync((string[])
        [
            @"\\server\share\file.txt",
            "relative.txt",
            "",
            Path.Combine(directory.Path, "missing.txt"),
            existing,
        ]);

        Assert.AreEqual(1, selected.Count, "UNC/相对/空串/不存在全部拒收。");
        Assert.AreEqual("exists.txt", selected[0].DisplayName);
    }

    [TestMethod]
    [TestCategory("Unit")]
    public void DroppedPathsSanitizeSharesRulesWithTheXamlSurface()
    {
        Assert.IsFalse(SelectedSendItemReader.IsSafeLocalPath(@"\\server\share\f"), "UNC 拒。");
        Assert.IsFalse(SelectedSendItemReader.IsSafeLocalPath("relative.txt"), "相对路径拒。");
        Assert.IsFalse(SelectedSendItemReader.IsSafeLocalPath(""), "空串拒。");
        Assert.IsFalse(SelectedSendItemReader.IsSafeLocalPath(" "), "空白串拒。");
        Assert.IsFalse(SelectedSendItemReader.IsSafeLocalPath(@"C:\no-such-dir\missing.txt"), "不存在拒。");
        Assert.IsTrue(
            SelectedSendItemReader.IsSafeLocalPath(
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "notepad.exe")),
            "存在的普通文件放行。");
    }
}
