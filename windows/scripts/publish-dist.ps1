# publish-dist.ps1 — AirLane Windows 分发总装脚本
#
# 职责（零业务逻辑，纯构建/组装/打包）：
#   1. dotnet publish（Native AOT 便携形态，PublishProfile=win-x64-aot）
#   2. publish 产物许可文本自检索（义务面实查口径：产物自带与否的记录）
#   3. 组装分发合规件（LICENSE / NOTICE / DISTRIBUTION-NOTICE.txt / 第三方许可）
#   4. Compress-Archive 打 zip 至 windows/dist/AirLane-<rid>-<版本>.zip
#
# 用法：
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\publish-dist.ps1 -Rid win-x64
#
# 环境要求：DOTNET_ROOT 指向 .NET SDK 安装目录（其下须有 dotnet.exe 与
# LICENSE.txt / ThirdPartyNotices.txt）；未设时退回 PATH 上的 dotnet。

param(
    # 目标 RID：win-x64（发布面收敛 x64 only，Windows on ARM 不在支持面）
    [ValidateSet('win-x64')]
    [string]$Rid = 'win-x64'
)

$ErrorActionPreference = 'Stop'

# ---------- 路径定位（脚本位于 windows/scripts/，向上推导根） ----------
$windowsRoot   = Split-Path -Parent $PSScriptRoot
$repoRoot      = Split-Path -Parent $windowsRoot
$appProject    = Join-Path $windowsRoot 'src\AirLane.App\AirLane.App.csproj'
$packagesProps = Join-Path $windowsRoot 'Directory.Packages.props'
$distRoot      = Join-Path $windowsRoot 'dist'
$projectLicense = Join-Path $windowsRoot 'LICENSE'
$projectNotice  = Join-Path $windowsRoot 'NOTICE'

# ---------- dotnet 命令定位（优先 DOTNET_ROOT，退回 PATH） ----------
$dotnet = 'dotnet'
$dotnetRoot = $null
if ($env:DOTNET_ROOT -and (Test-Path -LiteralPath (Join-Path $env:DOTNET_ROOT 'dotnet.exe'))) {
    $dotnetRoot = $env:DOTNET_ROOT
    $dotnet = Join-Path $dotnetRoot 'dotnet.exe'
} else {
    $dotnetRoot = Split-Path -Parent (Get-Command dotnet).Source
}

# .NET 许可文本与第三方声明（随 SDK 目录携带）
$dotnetLicense    = Join-Path $dotnetRoot 'LICENSE.txt'
$dotnetThirdParty = Join-Path $dotnetRoot 'ThirdPartyNotices.txt'

# ---------- 版本号读取（自 csproj <Version>，禁手工传） ----------
$versionLines = & $dotnet msbuild $appProject -getProperty:Version
if ($LASTEXITCODE -ne 0) {
    throw "版本读取失败：msbuild -getProperty:Version 退出码 $LASTEXITCODE"
}
$version = @($versionLines | Where-Object { $_ -and $_.Trim() })[-1].Trim()
if (-not $version) { throw '版本读取失败：未取得 csproj <Version> 值' }

# ---------- WinAppSDK 版本读取（自 Directory.Packages.props） ----------
[xml]$props = Get-Content -LiteralPath $packagesProps
$pkgNodes = foreach ($group in @($props.Project.ItemGroup)) { foreach ($pv in @($group.PackageVersion)) { $pv } }
$winAppSdkNode = @($pkgNodes | Where-Object { $_.Include -eq 'Microsoft.WindowsAppSDK' })[0]
if (-not $winAppSdkNode) { throw '未在 Directory.Packages.props 找到 Microsoft.WindowsAppSDK 版本' }
$winAppSdkVersion = $winAppSdkNode.Version
$winAppSdkPkg   = Join-Path $env:USERPROFILE ".nuget\packages\microsoft.windowsappsdk\$winAppSdkVersion"
$winAppSdkLicense = Join-Path $winAppSdkPkg 'license.txt'
$winAppSdkNotice  = Join-Path $winAppSdkPkg 'NOTICE.txt'

# ---------- 快照 commit 锚定（分发时源码状态） ----------
$commitHash = (& git -C $repoRoot rev-parse HEAD | Select-Object -Last 1).Trim()
if ($LASTEXITCODE -ne 0 -or -not $commitHash) { throw 'git rev-parse HEAD 失败，无法锚定快照 commit' }

# ---------- 开工校验（缺件 fail fast） ----------
$required = [ordered]@{
    '应用工程文件'        = $appProject
    '包版本清单'          = $packagesProps
    '项目 LICENSE'        = $projectLicense
    '项目 NOTICE'         = $projectNotice
    '.NET 许可全文'       = $dotnetLicense
    '.NET 第三方声明'     = $dotnetThirdParty
    'WinAppSDK 许可条款'  = $winAppSdkLicense
    'WinAppSDK 第三方声明' = $winAppSdkNotice
}
foreach ($name in $required.Keys) {
    if (-not (Test-Path -LiteralPath $required[$name])) {
        throw "开工校验失败：找不到$name（$($required[$name])）"
    }
}

# ---------- 工具函数：外部命令退出码实证 ----------
function Invoke-Checked {
    param([string]$FilePath, [string[]]$Arguments)
    & $FilePath @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "命令退出码非 0（$LASTEXITCODE）：$FilePath $($Arguments -join ' ')"
    }
}

# ---------- 工具函数：分发 zip 的 pri 完整性校验 ----------
# PRI（资源索引）生成仅发生在 build 链；陈旧空壳 pri 曾因 up-to-date 原样拷入
# zip、运行时直接崩溃。完整 pri 约 2,444,456 字节，此处取 1,000,000 字节下限
# （留余量，不锁具体字节数），低于即视为空壳 fail。
function Assert-PriIntact {
    param([string]$ZipPath)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zipRead = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $priEntry = @($zipRead.Entries | Where-Object { $_.FullName -eq 'AirLane.pri' })[0]
        if (-not $priEntry) {
            throw "pri 缺失：zip 内无 AirLane.pri（PRI 生成未发生，检查前置 Release build）"
        }
        if ($priEntry.Length -lt 1000000) {
            throw "pri 空壳：$($priEntry.Length) 字节（低于 1,000,000 下限）"
        }
        return $priEntry.Length
    } finally {
        $zipRead.Dispose()
    }
}

# ---------- 前置 Release 构建 ----------
# 回滚 PRI 生成时序补丁（567da95，即原 234474e 的回滚笔）后，PRI 生成仅在
# build 链发生：publish 冷跑时中间目录无 pri，Publish.targets 直接 MSB3030。
# 先对解决方案做一次 Release build 保证 pri 在场，publish 才能全程通过
# （398 实证组合路径）。
$buildSlnx = Join-Path $windowsRoot 'AirLane.slnx'
Write-Host '========== dotnet build（Release，PRI 生成前置）=========='
Invoke-Checked $dotnet @('build', $buildSlnx, '-c', 'Release')


# ---------- 主循环：逐 RID 发布 → 实查 → 组装 → 打包 ----------
$rids = @($Rid)
$summary = @()
foreach ($rid in $rids) {
    $publishDir = Join-Path $windowsRoot "artifacts\publish\native-aot\$rid"

    # 清场：删旧产物防脏残留（obj 增量缓存保留，不影响编译速度）
    if (Test-Path -LiteralPath $publishDir) { Remove-Item -LiteralPath $publishDir -Recurse -Force }

    Write-Host "========== [$rid] dotnet publish（Native AOT 便携形态）=========="
    Invoke-Checked $dotnet @('publish', $appProject, "-p:PublishProfile=$rid-aot", '-p:AirLanePackaged=false')

    # ---- publish 产物许可文本自检索（组装前做，保证查的是 publish 原始产物） ----
    # -Include 与 -LiteralPath 组合在 Windows PowerShell 5.1 下静默失效，返回
    # 全部子项（计数虚高为产物全文件数），故用管道通配过滤只数真文件名命中
    # （-like 大小写不敏感，单 pattern 覆盖 LICENSE/license 形态）。
    $bundled = @(Get-ChildItem -LiteralPath $publishDir -Recurse -File |
        Where-Object { $_.Name -like '*LICENSE*' })
    if ($bundled.Count -eq 0) {
        Write-Host "[$rid] 产物许可文本检索：零命中（产物不自带，走手工随附通道）"
    } else {
        Write-Host "[$rid] 产物许可文本检索：$($bundled.Count) 件命中（须人工改口径）："
        foreach ($f in $bundled) { Write-Host "  $($f.FullName)" }
    }

    # ---- 合规件组装 ----
    Copy-Item -LiteralPath $projectLicense -Destination $publishDir
    Copy-Item -LiteralPath $projectNotice -Destination $publishDir

    $noticeText = @"
AirLane for Windows（$rid）v$version 分发包

本包由 AirLane 源码快照 commit $commitHash 构建；完整修改与演进历史
见仓库 git 历史：https://gitee.com/folowind/airlane

第三方组件（.NET / Windows App SDK）的许可条款与声明随包附于
third-party-notices/ 目录。
"@
    [System.IO.File]::WriteAllText((Join-Path $publishDir 'DISTRIBUTION-NOTICE.txt'), $noticeText, [System.Text.UTF8Encoding]::new($true))

    $tpn = Join-Path $publishDir 'third-party-notices'
    New-Item -ItemType Directory -Force -Path $tpn | Out-Null
    Copy-Item -LiteralPath $dotnetLicense    -Destination (Join-Path $tpn 'dotnet-LICENSE.txt')
    Copy-Item -LiteralPath $dotnetThirdParty -Destination (Join-Path $tpn 'dotnet-ThirdPartyNotices.txt')
    Copy-Item -LiteralPath $winAppSdkLicense -Destination (Join-Path $tpn 'windows-app-sdk-LICENSE.txt')
    Copy-Item -LiteralPath $winAppSdkNotice  -Destination (Join-Path $tpn 'windows-app-sdk-NOTICE.txt')

    # ---- 打 zip ----
    New-Item -ItemType Directory -Force -Path $distRoot | Out-Null
    $zip = Join-Path $distRoot "AirLane-$rid-$version.zip"
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
    Compress-Archive -Path (Join-Path $publishDir '*') -DestinationPath $zip

    # ---- 产物完整性校验：zip 内 AirLane.pri 须为完整资源索引 ----
    $priBytes = Assert-PriIntact $zip
    Write-Host "[$rid] pri 校验通过：$priBytes 字节"

    $zipItem = Get-Item -LiteralPath $zip
    $fileCount = (Get-ChildItem -LiteralPath $publishDir -Recurse -File).Count
    Write-Host "[$rid] 分发包就绪：$zip"
    $summary += "[$rid] $zip（{0:N0} KB，产物 {1} 个文件，pri {2:N0} 字节）" -f ($zipItem.Length / 1KB), $fileCount, $priBytes
}

# ---------- 汇总回显 ----------
Write-Host ''
Write-Host '========== 分发总装完成 =========='
$summary | ForEach-Object { Write-Host $_ }
Write-Host "合规件：LICENSE / NOTICE / DISTRIBUTION-NOTICE.txt / third-party-notices×4（dotnet×2 + windows-app-sdk×2）"
Write-Host "版本：$version（csproj 读取）｜ 快照 commit：$commitHash ｜ RID：$($rids -join ', ')"
exit 0
