#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-find-in-path.md
<#
.SYNOPSIS
在原生工作台中量測跨檔搜尋、移動選取與大檔預覽。
.PARAMETER KeepProject
保留本次建立的測試目錄，用於同一專案的手動桌面操作。
.PARAMETER EmacsHome
含 bin/emacs.exe 的 Windows 版 GNU Emacs 安裝目錄。
#>
param(
    [switch]$KeepProject,
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1')
)
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$EmacsHome = [IO.Path]::GetFullPath($EmacsHome, $PWD.ProviderPath)
$groups = @('common', 'unique', 'switch', 'same', 'long')
$rounds = 20

# 僅量測已提交的工作台與跨檔搜尋程式。
function Get-PathSearchRevision {
    $rev = git -C $repo rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得受測版本' }
    $changes = git -C $repo status --porcelain --untracked-files=all -- scripts/bootstrap.el 'lisp/traceforge-*.el'
    if ($LASTEXITCODE -or $changes) { throw "受測版本不明或程式已修改 $changes" }
    return $rev
}

# 建立五萬個有相同前綴與唯一編號的文字檔。
function New-PathSearchProject([string]$Root) {
    $perDirectory = 500
    for ($index = 0; $index -lt 100; $index++) {
        $folder = [IO.Directory]::CreateDirectory(('{0}/dir-{1:D2}' -f $Root, $index)).FullName
        for ($offset = 0; $offset -lt $perDirectory; $offset++) {
            $path = '{0}/unit-{1:D5}.txt' -f $folder, ($index * $perDirectory + $offset)
            $text = 'common unit-{0:D5}' -f ($index * $perDirectory + $offset)
            [IO.File]::WriteAllText($path, $text, [Text.Encoding]::ASCII)
        }
    }
    return Join-Path $Root 'dir-00/unit-00000.txt'
}

# 在專案外建立三組各有兩筆命中的資料，每個檔案為 4 MiB。
function New-PreviewSamples([string]$Root) {
    $lines = 65536
    $filler = 'x' * 63 + [char]10
    $tail = 257
    foreach ($group in 'switch', 'same', 'long') {
        $null = [IO.Directory]::CreateDirectory((Join-Path $Root $group))
    }
    foreach ($item in 'a', 'b') {
        $text = ("switch $item").PadRight(63) + [char]10 + $filler * ($lines - 1)
        [IO.File]::WriteAllText((Join-Path $Root "switch/$item.txt"), $text, [Text.Encoding]::ASCII)
    }
    $text = 'same first'.PadRight(63) + [char]10 + $filler * ($lines - 2) + 'same last'.PadRight(63) + [char]10
    [IO.File]::WriteAllText((Join-Path $Root 'same/c.txt'), $text, [Text.Encoding]::ASCII)
    $text = 'long first'.PadRight(63) + [char]10 + 'long second'.PadRight(63) + [char]10 +
            $filler * ($lines - $tail - 2) + 'x' * ($tail * 64 - 1) + [char]10
    [IO.File]::WriteAllText((Join-Path $Root 'long/d.txt'), $text, [Text.Encoding]::ASCII)
}

# 使用隔離的設定與原始碼載入順序，不使用舊的編譯檔或個人外掛。
function New-PathSearchProcessInfo([string]$Root, [string]$File) {
    $info = [Diagnostics.ProcessStartInfo]::new("$EmacsHome/bin/emacs.exe")
    $info.WorkingDirectory = $repo
    $info.CreateNoWindow = $true
    $info.UseShellExecute = $false
    $previewRoot = [IO.Path]::GetFullPath($Root).Replace('\','/').TrimEnd('/') + '/'
    $record = @(1, @(,@($previewRoot, 'preview')))
    [IO.File]::WriteAllText("$runtime/trust.json", (ConvertTo-Json -InputObject $record -Depth 4 -Compress))
    $info.Environment['TRACEFORGE_ROOT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Root))
    $info.Environment['TRACEFORGE_FILE'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($File))
    $info.Environment['TRACEFORGE_SHELL'] = Join-Path $PSHOME 'pwsh.exe'
    $info.Environment['TRACEFORGE_NO_PLUGINS'] = '1'
    foreach ($arg in @('-Q', '--init-directory', $runtime, '--load', "$repo/scripts/bootstrap.el",
                       '--load', "$PSScriptRoot/benchmark-find-in-path.el")) {
        $info.ArgumentList.Add($arg)
    }
    return $info
}

# 讓受測行程留在原生桌面直到讀取尖峰工作集，退出後才讀取報告。
function Measure-PathSearchSession($Info) {
    $report = Join-Path $runtime 'find-in-path.json'
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $session = [Diagnostics.Process]::Start($Info)
    try {
        while (![IO.File]::Exists($report)) {
            if ($session.HasExited -or $watch.Elapsed.TotalSeconds -gt 900) { throw "未取得報告 $report" }
            [Threading.Thread]::Sleep(10)
        }
        $peak = $session.PeakWorkingSet64
        [IO.File]::WriteAllText("$report.ack", '')
        if (!$session.WaitForExit(10000) -or $session.ExitCode) { throw 'Emacs 未正常退出' }
        $view = [IO.File]::ReadAllText($report) | ConvertFrom-Json
        if ($view.failure) { throw $view.failure }
        if (!$peak -or $view.samples.Count -ne $rounds * $groups.Count -or $view.warmup.Count -ne $groups.Count) {
            throw '量測資料不完整'
        }
        return [ordered]@{
            Commit=$commit; PeakMiB=$peak / 1MB; Warmup=$view.warmup; Samples=$view.samples
            Sequence=$view.sequence; Project=$(if ($KeepProject) { $project })
        }
    } finally {
        $session.Dispose()
    }
}

# 各組計時包含空白開窗、查詢、預覽、核對及關閉。唯一命中不移動。
function Get-PathSearchSummary($Group, $Samples) {
    if ($Samples.Count -ne $rounds) { throw '情境樣本數錯誤' }
    $popup = $Samples.popupMs | Sort-Object
    $first = $Samples.firstMs | Sort-Object
    $rate = 60000 * $rounds / ($Samples.cycleMs | Measure-Object -Sum).Sum
    $limits = switch ($Group) {
        'common' { 1000, 30 }
        'unique' { 3000, 15 }
        default  { 500, 60 }
    }
    $p95 = 18
    $stats = [ordered]@{
        PopupP95Ms=$popup[$p95]; PopupMaxMs=$popup[-1]
        FirstP95Ms=$first[$p95]; FirstMaxMs=$first[-1]
        PerMinute=$rate
        Passed=($popup[$p95] -le 150 -and $first[$p95] -le $limits[0] -and
                $rate -ge $limits[1] -and $summary.PeakMiB -le 400)
    }
    if ($Group -ne 'unique') {
        $move = $Samples.moveMs | Sort-Object
        $preview = $Samples.previewMs | Sort-Object
        if ($move.Count -ne $rounds -or $preview.Count -ne $rounds) { throw '缺少移動或預覽時間' }
        $stats.MoveP95Ms = $move[$p95]
        $stats.MoveMaxMs = $move[-1]
        $stats.PreviewP95Ms = $preview[$p95]
        $stats.PreviewMaxMs = $preview[-1]
        $stats.Passed = $stats.Passed -and $move[$p95] -le 50 -and $preview[$p95] -le 250
    }
    return $stats
}

$commit = Get-PathSearchRevision
$temp = [IO.Directory]::CreateTempSubdirectory('TraceForge-path-').FullName
$runtime = [IO.Directory]::CreateDirectory((Join-Path $temp 'runtime')).FullName
$project = [IO.Directory]::CreateDirectory((Join-Path $temp 'project')).FullName
$sample = New-PathSearchProject $project
New-PreviewSamples $temp
$summary = Measure-PathSearchSession (New-PathSearchProcessInfo $project $sample)
if ($commit -ne (Get-PathSearchRevision)) { throw '受測版本有變動' }
foreach ($group in $groups) {
    $summary[$group] = Get-PathSearchSummary $group ($summary.Samples | Where-Object group -EQ $group)
}
$steps = $summary.Sequence.steps | Sort-Object
if ($steps.Count -ne 99 -or !$summary.Sequence.previewMs) { throw '連續移動量測不完整' }
$summary.Sequence | Add-Member P95Ms $steps[94]
$summary.Sequence | Add-Member MaxMs $steps[-1]
$summary.Sequence | Add-Member Passed ($steps[94] -le 33 -and $summary.Sequence.previewMs -le 250 -and $summary.PeakMiB -le 400)
$summary | ConvertTo-Json -Depth 6

if ($KeepProject) { return }
if ([IO.Path]::GetDirectoryName($temp) -ne [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath())) {
    throw "暫存目錄不符 $temp"
}
Remove-Item -LiteralPath $temp -Recurse -Force
