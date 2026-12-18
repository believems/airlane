using LocalSendDotNet;
using Microsoft.UI.Reactor.Input;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;

namespace AirLane.Services.Transfers;

static class SelectedSendItemReader
{
    public static async Task<SelectedSendItem> FromClipboardBitmapAsync(
        DataPackageView data,
        CancellationToken cancellationToken)
    {
        var reference = await data.GetBitmapAsync().AsTask(cancellationToken).ConfigureAwait(false);
        using var probe = await reference.OpenReadAsync().AsTask(cancellationToken).ConfigureAwait(false);
        var length = checked((long)probe.Size);
        var contentType = string.IsNullOrWhiteSpace(probe.ContentType) ? "image/png" : probe.ContentType;
        var extension = contentType switch
        {
            "image/jpeg" => ".jpg",
            "image/bmp" => ".bmp",
            "image/gif" => ".gif",
            _ => ".png",
        };
        var fileName = $"clipboard-image{extension}";
        var item = new SendStreamItem(
            fileName,
            length,
            async token =>
            {
                var stream = await reference.OpenReadAsync().AsTask(token).ConfigureAwait(false);
                return stream.AsStreamForRead();
            },
            contentType);
        return new(Guid.NewGuid(), item, fileName, length, SelectedSendItemKind.Clipboard);
    }

    public static async Task<IReadOnlyList<SelectedSendItem>> ReadDroppedAsync(
        DragData data,
        CancellationToken cancellationToken = default)
    {
        var storageItems = await data.GetFilesAsync(cancellationToken);
        var selected = new List<SelectedSendItem>();
        foreach (var storageItem in storageItems)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (!IsSafeLocalStorageItem(storageItem))
                continue;

            switch (storageItem)
            {
                case StorageFile file:
                    selected.Add(await FromStorageFileAsync(file, file.Name, cancellationToken));
                    break;
                case StorageFolder folder:
                    selected.AddRange(await FromFolderAsync(folder, cancellationToken));
                    break;
            }
        }

        return selected;
    }

    /// <summary>
    /// WM_DROPFILES 原生兜底的路径入口：拖拽 shell 直接给的本地路径列表
    /// （不可信输入——按 IsSafeLocalPath 同规消毒后导入），与 XAML 拖拽面
    /// 的 ReadDroppedAsync 汇入同一种 SelectedSendItem 列表。
    /// </summary>
    public static async Task<IReadOnlyList<SelectedSendItem>> FromDroppedPathsAsync(
        IReadOnlyList<string> paths,
        CancellationToken cancellationToken = default)
    {
        var selected = new List<SelectedSendItem>();
        foreach (var path in paths)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (!IsSafeLocalPath(path))
                continue;

            if (Directory.Exists(path))
            {
                selected.AddRange(await FromFolderPathAsync(path, cancellationToken));
            }
            else
            {
                var file = ImportFile(path);
                if (file is not null)
                    selected.Add(file);
            }
        }

        return selected;
    }

    /// <summary>
    /// 路径消毒（不可信输入防线）：非空、非 UNC、全限定、非重解析点；
    /// 与 XAML 面的 IsSafeLocalStorageItem 同规（那条走 IStorageItem.Path）。
    /// </summary>
    internal static bool IsSafeLocalPath(string path)
    {
        try
        {
            if (string.IsNullOrWhiteSpace(path)
                || path.StartsWith(@"\\", StringComparison.Ordinal)
                || !Path.IsPathFullyQualified(path))
            {
                return false;
            }

            return (File.GetAttributes(path) & System.IO.FileAttributes.ReparsePoint) == 0;
        }
        catch (Exception exception) when (exception is ArgumentException
                                          or IOException
                                          or UnauthorizedAccessException
                                          or NotSupportedException)
        {
            AppDiagnostics.Report("Could not inspect a dropped path", exception);
            return false;
        }
    }

    private static SelectedSendItem? ImportFile(string path)
    {
        var fileInfo = new FileInfo(path);
        if (!fileInfo.Exists)
            return null;

        return new(
            Guid.NewGuid(),
            new SendFileItem(fileInfo.FullName, fileInfo.Name),
            fileInfo.Name,
            fileInfo.Length,
            SelectedSendItemKind.File,
            fileInfo.FullName);
    }

    public static async Task<SelectedSendItem> FromStorageFileAsync(
        StorageFile file,
        string protocolName,
        CancellationToken cancellationToken)
    {
        var properties = await file.GetBasicPropertiesAsync().AsTask(cancellationToken).ConfigureAwait(false);
        var length = checked((long)properties.Size);
        var item = new SendStreamItem(
            protocolName.Replace('\\', '/'),
            length,
            async token =>
            {
                token.ThrowIfCancellationRequested();
                return await file.OpenStreamForReadAsync().ConfigureAwait(false);
            });
        return new(Guid.NewGuid(), item, protocolName, length, SelectedSendItemKind.File, file.Path);
    }

    public static Task<IReadOnlyList<SelectedSendItem>> FromFolderAsync(
        StorageFolder folder,
        CancellationToken cancellationToken) => FromFolderPathAsync(folder.Path, cancellationToken);

    public static Task<IReadOnlyList<SelectedSendItem>> FromFolderPathAsync(
        string folderPath,
        CancellationToken cancellationToken) => Task.Run<IReadOnlyList<SelectedSendItem>>(() =>
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (string.IsNullOrWhiteSpace(folderPath))
            throw new IOException("The selected folder has no accessible local path.");

        var folder = new DirectoryInfo(folderPath);
        if (!folder.Exists)
            throw new DirectoryNotFoundException($"The shared folder is no longer available: {folderPath}");

        return (SelectedSendItem[])
        [
            .. Directory.EnumerateFiles(folder.FullName, "*", SearchOption.AllDirectories)
                .Select(path =>
                {
                    cancellationToken.ThrowIfCancellationRequested();
                    var relativeName = Path.GetRelativePath(folder.FullName, path).Replace('\\', '/');
                    var protocolName = $"{folder.Name}/{relativeName}";
                    return new SelectedSendItem(
                        Guid.NewGuid(),
                        new SendFileItem(path, protocolName),
                        protocolName,
                        new FileInfo(path).Length,
                        SelectedSendItemKind.File,
                        path);
                })
        ];
    }, cancellationToken);

    private static bool IsSafeLocalStorageItem(IStorageItem storageItem)
    {
        try
        {
            return IsSafeLocalPath(storageItem.Path);
        }
        catch (Exception exception) when (exception is ArgumentException
                                          or IOException
                                          or UnauthorizedAccessException
                                          or NotSupportedException)
        {
            AppDiagnostics.Report("Could not inspect a dropped storage item", exception);
            return false;
        }
    }
}
