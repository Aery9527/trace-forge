#requires -Version 7.6
<#
.SYNOPSIS
安裝 TraceForge 專用的 basedpyright 語言服務檔案。
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'

# 固定 PyPI 封裝和其中的檔案清單，離線重跑也能核對。
function Get-BasedpyrightPlan {
    $name = 'basedpyright-1.40.3'
    $source = 'https://files.pythonhosted.org/packages/95/53/2dcb03b2e94448588a1df2c37538426b543478c195d9a6e5814bd03375da/'
    return @{
        Directory = $name
        Url = "$source$name-py3-none-any.whl"
        Hash = 'EAD5357F9B30F372479EF0F281D2CD386275A109D14F3ED1BFAFFF37DD5ED718'
        RecordHash = '26CDBFDCC83EEAB6D49332D3D24B0A1776D538A86EF25BDCD5FDD888D96FA5AE'
        Limit = 16MB
        Timeout = 30
    }
}

# 建立每次下載專用的傳輸層。
function New-BasedpyrightHandler { [Net.Http.HttpClientHandler]::new() }

# 不接受重新導向，不解壓未通過摘要檢查的封裝。
function Get-BasedpyrightWheel([hashtable]$Plan) {
    $transport = New-BasedpyrightHandler
    $transport.AllowAutoRedirect = $false
    $client = [Net.Http.HttpClient]::new($transport)
    try {
        $client.MaxResponseContentBufferSize = $Plan.Limit
        $client.Timeout = [TimeSpan]::FromSeconds($Plan.Timeout)
        $bytes = $client.GetByteArrayAsync($Plan.Url).GetAwaiter().GetResult()
    } catch {
        throw "basedpyright 下載失敗。$($_.Exception.Message)"
    } finally { $client.Dispose() }
    if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -cne $Plan.Hash) {
        throw 'basedpyright 封裝摘要不符'
    }
    return ,$bytes
}

# 不進入接合點，也拒絕目標已消失的連結。
function Assert-BasedpyrightPath([IO.FileSystemInfo]$Item) {
    $Item.Refresh()
    if ($null -ne $Item.LinkTarget -or
        ($Item.Attributes -ne -1 -and ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "不接受連結 $($Item.FullName)"
    }
}

# 先逐層查明每個項目的類型，完成後才讀取清單與檔案內容。
function Get-BasedpyrightFiles([IO.DirectoryInfo]$Root) {
    $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
    $files = [Collections.Generic.Dictionary[string,IO.FileInfo]]::new([StringComparer]::Ordinal)
    $pending.Push($Root)
    while ($pending.Count) {
        $folder = $pending.Pop()
        foreach ($child in $folder.EnumerateDirectories()) {
            Assert-BasedpyrightPath $child
            $pending.Push($child)
        }
        foreach ($file in $folder.EnumerateFiles()) {
            Assert-BasedpyrightPath $file
            $files.Add([IO.Path]::GetRelativePath($Root.FullName, $file.FullName).Replace('\','/'), $file)
        }
    }
    return $files
}

# 以固定版本清單中的 URL 安全 Base64 比對原始位元組。
function Assert-BasedpyrightFile([IO.FileInfo]$File, [string]$Digest, [long]$Size) {
    if ($File.Length -ne $Size) { throw "檔案大小不符 $File" }
    $reader = $File.OpenRead()
    try { $hash = [Security.Cryptography.SHA256]::HashData($reader) }
    finally { $reader.Dispose() }
    $actual = [Convert]::ToBase64String($hash).TrimEnd('=').Replace('+','-').Replace('/','_')
    if ($actual -cne $Digest) { throw "檔案內容不符 $File" }
}

# 只解析已核對摘要的固定清單。清單自身的兩個欄位為空。
function Assert-BasedpyrightInstall([IO.DirectoryInfo]$Directory, [hashtable]$Plan) {
    Assert-BasedpyrightPath $Directory
    $files = Get-BasedpyrightFiles $Directory
    $record = "$($Plan.Directory).dist-info/RECORD"
    $index = $files[$record]
    if (!$index -or (Get-FileHash -LiteralPath $index.FullName).Hash -cne $Plan.RecordHash) {
        throw '缺少 RECORD 或清單摘要不符'
    }
    [void]$files.Remove($record)
    foreach ($line in [IO.File]::ReadLines($index.FullName)) {
        if ($line -ceq "$record,,") { continue }
        if ($line -cnotmatch '^([A-Za-z0-9_./-]+),sha256=([A-Za-z0-9_-]{43}),([0-9]+)$') {
            throw 'RECORD 欄位不符'
        }
        $name = $Matches[1]
        if (!$files.ContainsKey($name)) { throw "缺少檔案 $name" }
        Assert-BasedpyrightFile $files[$name] $Matches[2] $Matches[3]
        [void]$files.Remove($name)
    }
    if ($files.Count) { throw '安裝目錄包含額外檔案' }
}

# 使用 .NET 內建的目的地範圍檢查，拒絕越界與重複檔案。
function Expand-BasedpyrightWheel([byte[]]$Bytes, [string]$Directory) {
    $stream = [IO.MemoryStream]::new($Bytes, $false)
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory($stream, $Directory)
    } catch {
        throw "basedpyright 解壓失敗。$($_.Exception.Message)"
    } finally { $stream.Dispose() }
}

# 只允許操作本輪在資料目錄下建立的暫存目錄。
function Assert-BasedpyrightStage([IO.DirectoryInfo]$Stage, [IO.DirectoryInfo]$Root, [string]$Name) {
    Assert-BasedpyrightPath $Root
    Assert-BasedpyrightPath $Stage
    if ($Stage.Parent.FullName -ne $Root.FullName -or $Stage.Name -cne $Name -or
        $Name -cnotmatch '^\.basedpyright-[a-f0-9]{32}$') { throw "暫存目錄超出範圍 $Stage" }
}

# 既有安裝只讀取。新安裝整組通過後，以一次移動發布。
function Install-Basedpyright([string]$Runtime, [hashtable]$Plan) {
    $root = [IO.DirectoryInfo]::new($Runtime)
    $tools = [IO.DirectoryInfo]::new((Join-Path $Runtime 'tools'))
    $target = [IO.DirectoryInfo]::new((Join-Path $tools.FullName $Plan.Directory))
    foreach ($item in $root,$tools,$target) { Assert-BasedpyrightPath $item }
    if ([IO.Path]::Exists($target.FullName)) {
        Assert-BasedpyrightInstall $target $Plan
        return "已核對 basedpyright  $target"
    }
    $wheel = Get-BasedpyrightWheel $Plan
    $name = '.basedpyright-' + [guid]::NewGuid().ToString('N')
    $stage = [IO.DirectoryInfo]::new((Join-Path $Runtime $name))
    Assert-BasedpyrightStage $stage $root $name
    if ([IO.Path]::Exists($stage.FullName)) { throw "暫存目錄已存在 $stage" }
    $stage.Create()
    $published = $false
    try {
        Expand-BasedpyrightWheel $wheel $stage.FullName
        Assert-BasedpyrightStage $stage $root $name
        Assert-BasedpyrightInstall $stage $Plan
        Assert-BasedpyrightPath $tools
        Assert-BasedpyrightPath $target
        $tools.Create()
        [IO.Directory]::Move($stage.FullName, $target.FullName)
        $published = $true
        "已安裝 basedpyright  $target"
    } finally {
        if (!$published) {
            Assert-BasedpyrightStage $stage $root $name
            $stage.Delete($true)
        }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    if (![IO.Path]::IsPathFullyQualified($env:LOCALAPPDATA)) { throw 'LOCALAPPDATA 須為完整路徑' }
    $runtime = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'TraceForge'))
    Install-Basedpyright $runtime (Get-BasedpyrightPlan)
}
