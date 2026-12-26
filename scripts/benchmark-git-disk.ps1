#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-git-disk.md
# 在隔離行程量測 Git 差異的唯讀檔案查詢。
param([switch]$Probe, [string]$BaselineReader)
$entry = [Diagnostics.Stopwatch]::GetTimestamp()
$ErrorActionPreference = 'Stop'
$reader = "$PSScriptRoot/read-git-file.ps1"
# 基準腳本也會在本機執行，只傳入已核對版本的完整路徑。
if ($BaselineReader -and (![IO.Path]::IsPathFullyQualified($BaselineReader) -or
    ![IO.File]::Exists($BaselineReader))) { throw '基準腳本路徑不符' }

# 拆測不改動正式腳本。用同一個高精度計時器回報各個時間點。
if ($Probe) {
    $start = [Diagnostics.Stopwatch]::GetTimestamp()
    . $reader
    $loaded = [Diagnostics.Stopwatch]::GetTimestamp()
    Initialize-GitDisk
    $disk = [Diagnostics.Stopwatch]::GetTimestamp()
    $json = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($env:TRACEFORGE_GIT_FILE))
    $items = [Text.Json.JsonSerializer]::Deserialize[string[]]($json, [Text.Json.JsonSerializerOptions]::Default)
    if ($items.Length -ne 2 -or !(Test-GitFileName $items[0] $items[1])) { throw '拆測輸入不符' }
    $ready = [Diagnostics.Stopwatch]::GetTimestamp()
    $result = Get-GitDiskResult $items[0] $items[1]
    $done = [Diagnostics.Stopwatch]::GetTimestamp()
    $peak = [Diagnostics.Process]::GetCurrentProcess().PeakWorkingSet64
    [Console]::WriteLine((@($entry, $start, $loaded, $disk, $ready, $done, $peak) -join ','))
    [Console]::Write($result)
    exit 0
}

# 產生與預期結果相同的固定資料，各種位元組值出現的次數相等。
function New-DiskCase([string]$Label, [string]$Name, [int]$Size) {
    $json = ConvertTo-Json -InputObject @($project, $Name) -Compress
    $expected = '["missing"]'
    if ($Size) {
        $bytes = [byte[]]((0..255) * ($Size / 256))
        [IO.File]::WriteAllBytes($project + $Name, $bytes)
        $expected = '["ok","' + [Convert]::ToBase64String($bytes) + '"]'
    }
    return [pscustomobject]@{
        label = $Label
        value = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
        expected = $expected
    }
}

# 正式與拆測行程各自啟動，輸出及結束碼在停止計時後核對。
function Invoke-DiskSample($Case, [bool]$Detail, [string]$Script = $reader) {
    $info = [Diagnostics.ProcessStartInfo]::new("$PSHOME\pwsh.exe")
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.Environment['TRACEFORGE_GIT_FILE'] = $Case.value
    $info.RedirectStandardOutput = $info.RedirectStandardError = $true
    foreach ($arg in '-NoProfile', '-NonInteractive', '-File') { $info.ArgumentList.Add($arg) }
    if ($Detail) {
        $info.ArgumentList.Add($PSCommandPath)
        $info.ArgumentList.Add('-Probe')
    } else {
        $info.ArgumentList.Add($Script)
    }
    $start = [Diagnostics.Stopwatch]::GetTimestamp()
    $process = [Diagnostics.Process]::Start($info)
    try {
        $output = $process.StandardOutput.ReadToEndAsync()
        $errors = $process.StandardError.ReadToEndAsync()
        if (!$process.WaitForExit(15000)) { throw "行程逾時 $($process.Id)" }
        $reply = $output.Result
        $failure = $errors.Result
        $total = [Diagnostics.Stopwatch]::GetElapsedTime($start).TotalMilliseconds
        if ($process.ExitCode -or $failure) { throw "讀取失敗 $failure" }
        if ($Detail) {
            $header, $reply = $reply -split '\r?\n', 2
            $ticks = [long[]]$header.Split(',')
        }
        if (!$Case.expected.Equals($reply, [StringComparison]::Ordinal)) { throw "輸出不符 $($Case.label)" }
        if (!$Detail) { return [pscustomobject]@{ total = $total } }
        if ($ticks.Length -ne 7) { throw '拆測欄位錯誤' }
        $ms = 1000.0 / [Diagnostics.Stopwatch]::Frequency
        return [pscustomobject]@{
            startup = ($ticks[0] - $start) * $ms
            load = ($ticks[2] - $ticks[1]) * $ms
            compile = ($ticks[3] - $ticks[2]) * $ms
            read = ($ticks[5] - $ticks[4]) * $ms
            peak = $ticks[6] / 1MB
        }
    } finally { $process.Dispose() }
}

# 同一案例交錯執行兩個版本，單獨量測時只收本版資料。
function Add-DiskPair($Group, [bool]$Detail, [bool]$OldFirst) {
    $case = $Group.case
    if ($Group.compare -and $OldFirst) { $Group.old += Invoke-DiskSample $case $false $BaselineReader }
    $Group.current += Invoke-DiskSample $case $Detail
    if ($Group.compare -and !$OldFirst) { $Group.old += Invoke-DiskSample $case $false $BaselineReader }
}

# 前兩次皆為暖機，正式二十次的第十九筆為 P95。
function Write-DiskRow([string]$Label, $Rows, [string]$Key) {
    $field = if ($Key -eq 'baseline') { 'total' } else { $Key }
    $sorted = $Rows[2..21].$field | Sort-Object
    '{0} {1} {2:F3} {3:F3} {4:F3} {5:F3}' -f $Label, $Key, $Rows[0].$field, $Rows[1].$field,
        $sorted[18], $sorted[19]
}

# 每輪交換案例與版本順序。
function Measure-DiskGroup($Cases, [bool]$Detail) {
    $groups = foreach ($case in $Cases) {
        [pscustomobject]@{ case = $case; compare = !$Detail -and $BaselineReader; old = @(); current = @() }
    }
    for ($round = 1; $round -le 22; ++$round) {
        $forward = [bool]($round % 2)
        $order = if ($forward) { 0..3 } else { 3..0 }
        foreach ($i in $order) { Add-DiskPair $groups[$i] $Detail $forward }
    }
    foreach ($group in $groups) {
        $label = $group.case.label
        if ($group.compare) { Write-DiskRow $label $group.old baseline }
        foreach ($key in $group.current[0].PSObject.Properties.Name) {
            Write-DiskRow $label $group.current $key
        }
    }
}

$lab = [IO.Directory]::CreateTempSubdirectory('TF-Disk-Bench-').FullName
try {
    $project = $lab.Replace('\', '/') + '/'
    $deep = '長路徑/測試資料夾/' * 28
    [void][IO.Directory]::CreateDirectory($project + $deep)
    $cases = @(
        New-DiskCase small '中文 [A].txt' 4096
        New-DiskCase big '完整內容.bin' 1MB
        New-DiskCase deep ($deep + '長路徑.txt') 4096
        New-DiskCase missing '缺檔.txt' 0
    )
    "Windows $([Environment]::OSVersion.Version) PowerShell $($PSVersionTable.PSVersion)"
    '組別 項目 首次 第二次 P95 最大'
    Measure-DiskGroup $cases $false
    Measure-DiskGroup $cases $true
} finally {
    $parent = [IO.Directory]::GetParent($lab).FullName
    if ($parent -ne [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -or
        [IO.Path]::GetFileName($lab) -notlike 'TF-Disk-Bench-*' -or
        ([IO.File]::GetAttributes($lab) -band [IO.FileAttributes]::ReparsePoint)) { throw '暫存目錄不符' }
    [IO.Directory]::Delete($lab, $true)
}
