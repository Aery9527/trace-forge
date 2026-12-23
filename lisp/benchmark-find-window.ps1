#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-find-window.md
<#
.SYNOPSIS
在獨立 Windows Emacs GUI 量測 Find 空白頁、單檔、多檔及長行搜尋。
.PARAMETER EmacsHome
含 bin/emacs.exe 的安裝目錄。PATH 需提供 rg.exe。
#>
param([string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'))
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$emacs = [IO.Path]::GetFullPath("$EmacsHome/bin/emacs.exe", $PWD.ProviderPath)
$probe = Join-Path $PSScriptRoot 'benchmark-find-window.el'

# 作業開始及結束時檢查產品來源，另列出量測腳本本身的摘要。
function Get-FindRevision {
    $revision = git -C $repo rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得受測版本' }
    $changes = git -C $repo status --porcelain --untracked-files=all -- scripts/bootstrap.el 'lisp/*.el' ':(exclude)lisp/benchmark-find-window.el'
    if ($LASTEXITCODE -or $changes) { throw "受測來源有變動 $changes" }
    return [ordered]@{ Commit=$revision; Script=(Get-FileHash -LiteralPath $PSCommandPath).Hash
                       Probe=(Get-FileHash -LiteralPath $probe).Hash }
}

# 不在專案根目錄展開一萬個檔案。長行組十個檔案各 256 列，每列 8192 個 ASCII 字元。
function Initialize-FindProject([string]$Project, [string]$Group) {
    $data = [IO.Directory]::CreateDirectory("$Project/data").FullName
    [IO.File]::WriteAllText("$Project/index.txt", "index")
    if ($Group -eq 'one') {
        $rows = 1..10000 | ForEach-Object { "needle row $_" }
        [IO.File]::WriteAllLines("$data/sample.txt", [string[]]$rows)
    }
    if ($Group -eq 'many') {
        foreach ($number in 1..10000) {
            [IO.File]::WriteAllText("$data/file-$number.txt", "needle file $number")
        }
    }
    if ($Group -eq 'long') {
        foreach ($number in 1..10) {
            $rows = 1..256 | ForEach-Object { "needle file $number row $_ ".PadRight(8192, 'x') }
            [IO.File]::WriteAllLines("$data/file-$number.txt", [string[]]$rows)
        }
    }
}

# 依正式初始化介面載入已提交的核心，僅在其後載入探針。
function Start-FindMeasurement([string]$HomePath, [string]$Project, [string]$Group) {
    $info = [Diagnostics.ProcessStartInfo]::new($emacs)
    $info.WorkingDirectory = $repo
    $info.CreateNoWindow = $true
    $info.UseShellExecute = $false
    $info.Environment['HOME'] = $HomePath
    $info.Environment['LOCALAPPDATA'] = $HomePath
    $previewRoot = [IO.Path]::GetFullPath($Project).Replace('\','/').TrimEnd('/') + '/'
    $record = @(1, @(,@($previewRoot, 'preview')))
    [IO.File]::WriteAllText("$HomePath/trust.json", (ConvertTo-Json -InputObject $record -Depth 4 -Compress))
    $info.Environment['TRACEFORGE_ROOT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Project))
    $info.Environment['TRACEFORGE_FILE'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$Project/index.txt"))
    $info.Environment['TRACEFORGE_SHELL'] = Join-Path $PSHOME 'pwsh.exe'
    $info.Environment['TRACEFORGE_NO_PLUGINS'] = '1'
    $info.Environment['TF_FIND_GROUP'] = $Group
    foreach ($arg in @('-Q','--init-directory',$HomePath,'--load',"$repo/scripts/bootstrap.el",'--load',$probe)) {
        $info.ArgumentList.Add($arg)
    }
    return [Diagnostics.Process]::Start($info)
}

# 報告完成時取得主行程自啟動起的工作集峰值，不計入子行程。
function Measure-FindGroup([string]$Group) {
    $dir = [IO.Directory]::CreateDirectory("$temp/$Group").FullName
    $state = [IO.Directory]::CreateDirectory("$dir/TraceForge").FullName
    $report = Join-Path $state 'report.json'
    Initialize-FindProject "$dir/project" $Group
    $session = Start-FindMeasurement $state "$dir/project" $Group
    $time = [Diagnostics.Stopwatch]::StartNew()
    try {
        while (![IO.File]::Exists($report)) {
            if ($session.WaitForExit(20)) { throw "量測行程提前結束 $Group" }
            if ($time.Elapsed.TotalSeconds -gt 300) { throw "等候 $Group 逾時，PID $($session.Id)" }
        }
        $session.Refresh()
        $peak = $session.PeakWorkingSet64
        [IO.File]::WriteAllText("$report.ack", '')
        $result = [IO.File]::ReadAllText($report) | ConvertFrom-Json
        if (!$session.WaitForExit(10000)) { throw "量測行程尚未退出 $Group" }
        if ($session.ExitCode -or $result.issue -or $result.group -cne $Group) {
            throw "量測失敗 $Group $($result.issue) $($result.log)"
        }
        if (!$peak -or $result.samples.Count -ne ($Group -eq 'long' ? 1 : 20)) {
            throw "量測樣本不完整 $Group"
        }
        $result | Add-Member -NotePropertyName peakMiB -NotePropertyValue ($peak/1MB)
        return $result
    } finally {
        $session.Dispose()
    }
}

# 依上界順位計算 P95，連續移動取所有步數的分布。
function Get-FindTiming([double[]]$Values, [int]$Target) {
    [Array]::Sort($Values)
    $size = $Values.Count
    if ($size -notin 20,1980 -or $Values[0] -le 0) { throw "計時樣本不完整 $size" }
    $p95 = $Values[[int][Math]::Ceiling(0.95 * $size) - 1]
    return [ordered]@{
        MedianMs=($Values[$size/2-1] + $Values[$size/2])/2
        P95Ms=$p95
        MaxMs=$Values[-1]
        Count=$size
        TargetMs=$Target
        Passed=($p95 -le $Target)
    }
}

# 長行組僅要求正確截斷及工作集達標，時間留在原始樣本。
function Get-FindSummary($Report) {
    $summary = [ordered]@{ Passed=($Report.peakMiB -le 400) }
    $samples = $Report.samples
    if ($Report.group -eq 'long') { return $summary }
    $targets = [ordered]@{ open=150 }
    if ($Report.group -ne 'empty') {
        $targets = [ordered]@{
            submit=($Report.group -eq 'one' ? 1000 : 2000)
            down=50; preview=250; last=250; collapse=200; expand=200
        }
        $steps = foreach ($sample in $samples) {
            if ($sample.steps.Count -ne 99) { throw '連續移動步數不符' }
            $sample.steps
        }
        $summary.steps = Get-FindTiming $steps 33
        $summary.Passed = $summary.Passed -and $summary.steps.Passed
    }
    foreach ($key in $targets.Keys) {
        $summary[$key] = Get-FindTiming $samples.$key $targets[$key]
        $summary.Passed = $summary.Passed -and $summary[$key].Passed
    }
    return $summary
}

$revision = Get-FindRevision
if (![IO.File]::Exists($emacs)) { throw "找不到 GNU Emacs $emacs" }
$rg = Get-Command rg.exe -CommandType Application | Select-Object -First 1
$version = & $rg.Source --version
if ($LASTEXITCODE) { throw '無法讀取 ripgrep 版本' }
$temp = [IO.Directory]::CreateTempSubdirectory('TraceForge-Find-').FullName
$groups = foreach ($group in 'empty','one','many','long') {
    $report = Measure-FindGroup $group
    $report | Add-Member -NotePropertyName summary -NotePropertyValue (Get-FindSummary $report)
    $report
}
if (($revision | ConvertTo-Json) -cne ((Get-FindRevision) | ConvertTo-Json)) { throw '量測期間版本變更' }
[ordered]@{ Revision=$revision; Rg=$version[0]; Groups=$groups } | ConvertTo-Json -Depth 8 -Compress

if ([IO.Path]::GetDirectoryName($temp) -ne [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath())) {
    throw "量測目錄不符 $temp"
}
Remove-Item -LiteralPath $temp -Recurse -Force
