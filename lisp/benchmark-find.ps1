#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-find.md
<#
.SYNOPSIS
在同一個原生工作台量測十萬行文件尋找、全部取代與復原。
.PARAMETER EmacsHome
含 bin/emacs.exe 的 Windows 版 GNU Emacs 安裝目錄。
#>
param([string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'))
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$EmacsHome = [IO.Path]::GetFullPath($EmacsHome, $PWD.ProviderPath)
$groups = @('dense', 'final', 'absent')

# 僅量測已提交的工作台與尋找程式。
function Get-FindRevision {
    $rev = git -C $repo rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得受測版本' }
    $changes = git -C $repo status --porcelain --untracked-files=all -- scripts/bootstrap.el 'lisp/traceforge-*.el'
    if ($LASTEXITCODE -or $changes) { throw "受測版本不明或程式已修改 $changes" }
    return $rev
}

# 每行六十個 ASCII 字元加一個換行。每十行與最後一行可各自搜尋。
function New-FindDocument([string]$Path) {
    $filler = 'q' * 48 + "`n"
    $block = ("plain other " + $filler) * 9 + "dense other " + $filler
    $tail = $block.Replace("dense other ", "dense final ")
    [IO.File]::WriteAllText($Path, $block * 9999 + $tail)
}

# 使用隔離的設定與原始碼載入順序，不使用舊的編譯檔或個人外掛。
function New-FindProcessInfo([string]$Root, [string]$File) {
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
                       '--load', "$PSScriptRoot/benchmark-find.el")) {
        $info.ArgumentList.Add($arg)
    }
    return $info
}

# 讓受測行程留在原生桌面直到讀取尖峰工作集，退出後才讀取報告。
function Measure-FindSession($Info) {
    $report = Join-Path $runtime 'find.json'
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $session = [Diagnostics.Process]::Start($Info)
    try {
        while (![IO.File]::Exists($report)) {
            if ($session.HasExited -or $watch.Elapsed.TotalSeconds -gt 240) { throw "未取得報告 $report" }
            [Threading.Thread]::Sleep(10)
        }
        $peak = $session.PeakWorkingSet64
        [IO.File]::WriteAllText("$report.ack", '')
        if (!$session.WaitForExit(10000) -or $session.ExitCode) { throw 'Emacs 未正常退出' }
        $view = [IO.File]::ReadAllText($report) | ConvertFrom-Json
        if ($view.failure) { throw $view.failure }
        if (!$peak -or $view.samples.Count -ne 60 -or !$view.edit) { throw '量測資料不完整' }
        return [ordered]@{Commit=$commit; PeakMiB=$peak / 1MB; Samples=$view.samples; Edit=$view.edit}
    } finally {
        $session.Dispose()
    }
}

# 二十次的 P95 為第十九筆，吞吐量另包含清空欄位與結果核對。
function Get-FindSummary($Samples) {
    if ($Samples.Count -ne 20) { throw '情境樣本數錯誤' }
    $first = $Samples.firstMs | Sort-Object
    $complete = $Samples.completeMs | Sort-Object
    $rate = 60000 * $Samples.Count / ($Samples.cycleMs | Measure-Object -Sum).Sum
    return [ordered]@{
        FirstP95Ms=$first[18]
        FirstMaxMs=$first[-1]
        CompleteP95Ms=$complete[18]
        CompleteMaxMs=$complete[-1]
        PerMinute=$rate
        Passed=($first[18] -le 150 -and $complete[18] -le 2000 -and $rate -ge 30 -and $summary.PeakMiB -le 400)
    }
}

$commit = Get-FindRevision
$temp = [IO.Directory]::CreateTempSubdirectory('TraceForge-find-').FullName
$runtime = [IO.Directory]::CreateDirectory("$temp/runtime").FullName
$project = [IO.Directory]::CreateDirectory("$temp/project").FullName
$sample = Join-Path $project 'sample.txt'
New-FindDocument $sample
$summary = Measure-FindSession (New-FindProcessInfo $project $sample)
if ($commit -ne (Get-FindRevision)) { throw '受測版本有變動' }
foreach ($group in $groups) {
    $summary[$group] = Get-FindSummary ($summary.Samples | Where-Object group -EQ $group)
}
$summary | ConvertTo-Json -Depth 6

if ([IO.Path]::GetDirectoryName($temp) -ne [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath())) {
    throw "暫存目錄不符 $temp"
}
Remove-Item -LiteralPath $temp -Recurse -Force
