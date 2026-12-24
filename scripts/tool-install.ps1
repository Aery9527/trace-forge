#requires -Version 7.6

# 不接受重新導向，不解壓未通過摘要檢查的封裝。
function Get-TraceForgeToolArchive([hashtable]$Plan, [hashtable]$Tool) {
    $transport = & $Tool.Handler
    $transport.AllowAutoRedirect = $false
    $client = [Net.Http.HttpClient]::new($transport)
    try {
        $client.MaxResponseContentBufferSize = $Plan.Limit
        $client.Timeout = [TimeSpan]::FromSeconds($Plan.Timeout)
        $bytes = $client.GetByteArrayAsync($Plan.Url).GetAwaiter().GetResult()
    } catch {
        throw "$($Tool.Name) 下載失敗。$($_.Exception.Message)"
    } finally { $client.Dispose() }
    if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -cne $Plan.Hash) {
        throw "$($Tool.Name) 封裝摘要不符"
    }
    return ,$bytes
}

# 不進入接合點，也拒絕目標已消失的連結。
function Assert-TraceForgeToolPath([IO.FileSystemInfo]$Item) {
    $Item.Refresh()
    if ($null -ne $Item.LinkTarget -or
        ($Item.Attributes -ne -1 -and ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "不接受連結 $($Item.FullName)"
    }
}

# 先核對連結再列出項目。可選擇以斜線結尾的鍵一併列出目錄。
function Get-TraceForgeToolFiles([IO.DirectoryInfo]$Root, [switch]$IncludeDirectories) {
    Assert-TraceForgeToolPath $Root
    $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
    $files = [Collections.Generic.Dictionary[string,IO.FileSystemInfo]]::new([StringComparer]::Ordinal)
    $pending.Push($Root)
    while ($pending.Count) {
        $folder = $pending.Pop()
        foreach ($child in $folder.EnumerateDirectories()) {
            Assert-TraceForgeToolPath $child
            $pending.Push($child)
        }
        if ($IncludeDirectories -and $folder.FullName -cne $Root.FullName) {
            $relative = [IO.Path]::GetRelativePath($Root.FullName, $folder.FullName).Replace('\','/')
            $files.Add("$relative/", $folder)
        }
        foreach ($file in $folder.EnumerateFiles()) {
            Assert-TraceForgeToolPath $file
            $files.Add([IO.Path]::GetRelativePath($Root.FullName, $file.FullName).Replace('\','/'), $file)
        }
    }
    return $files
}

# 只允許操作本輪在資料目錄下建立的暫存目錄。
function Assert-TraceForgeToolStage([IO.DirectoryInfo]$Stage, [IO.DirectoryInfo]$Root, [string]$Name) {
    Assert-TraceForgeToolPath $Root
    Assert-TraceForgeToolPath $Stage
    if ($Stage.Parent.FullName -ne $Root.FullName -or $Stage.Name -cne $Name -or
        $Name -cnotmatch '^\.[a-z]+-[a-f0-9]{32}$') { throw "暫存目錄超出範圍 $Stage" }
}

<#
.SYNOPSIS
既有安裝只讀取。新安裝整組通過後，以一次移動發布。
.PARAMETER Runtime
TraceForge 資料目錄的完整路徑。
.PARAMETER Plan
安裝命令提供的固定計畫，含版本目錄、下載網址、SHA-256、位元組上限與逾時秒數。
.PARAMETER Tool
安裝命令提供的名稱、傳輸層工廠、展開和驗證函式。驗證失敗須拋出例外。
#>
function Install-TraceForgeTool([string]$Runtime, [hashtable]$Plan, [hashtable]$Tool) {
    if ($Tool.Name -cnotmatch '^[a-z]+$' -or $Plan.Directory -cnotmatch "^$($Tool.Name)-[0-9]+\.[0-9]+\.[0-9]+$") {
        throw '工具名稱或版本目錄不符'
    }
    $root = [IO.DirectoryInfo]::new($Runtime)
    $tools = [IO.DirectoryInfo]::new((Join-Path $Runtime 'tools'))
    $target = [IO.DirectoryInfo]::new((Join-Path $tools.FullName $Plan.Directory))
    foreach ($item in $root,$tools,$target) { Assert-TraceForgeToolPath $item }
    if ([IO.Path]::Exists($target.FullName)) {
        & $Tool.Verify $target $Plan
        return "已核對 $($Tool.Name)  $target"
    }
    $archive = Get-TraceForgeToolArchive $Plan $Tool
    $name = ".$($Tool.Name)-" + [guid]::NewGuid().ToString('N')
    $stage = [IO.DirectoryInfo]::new((Join-Path $Runtime $name))
    Assert-TraceForgeToolStage $stage $root $name
    if ([IO.Path]::Exists($stage.FullName)) { throw "暫存目錄已存在 $stage" }
    $stage.Create()
    $published = $false
    try {
        & $Tool.Expand $archive $stage.FullName
        Assert-TraceForgeToolStage $stage $root $name
        & $Tool.Verify $stage $Plan
        Assert-TraceForgeToolPath $tools
        Assert-TraceForgeToolPath $target
        $tools.Create()
        [IO.Directory]::Move($stage.FullName, $target.FullName)
        $published = $true
        "已安裝 $($Tool.Name)  $target"
    } finally {
        if (!$published) {
            Assert-TraceForgeToolStage $stage $root $name
            $stage.Delete($true)
        }
    }
}
