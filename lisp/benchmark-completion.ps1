#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-completion.md
<#
.SYNOPSIS
在隔離的 Windows 原生工作台以實際 gopls 量測 Go 基本補全與清單操作。
.PARAMETER EmacsHome
含 bin/emacs.exe 的 Windows 版 GNU Emacs 安裝目錄。
.PARAMETER Packages
含指定版本的補全套件組的目錄。量測不會下載或安裝套件。
.PARAMETER ProductCommit
選用的完整提交識別碼。從目前儲存庫匯出該版產品程式，仍用目前的量測工具。
只指定本機已信任的版本。限 229ba75 起且與目前啟動結構相容的提交。
.PARAMETER Kind
只測手動或自動補全，預設為兩者。
#>
param(
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'),
    [string]$Packages = (Join-Path $env:LOCALAPPDATA 'TraceForge/packages'),
    [ValidatePattern('^[a-fA-F0-9]{40}\z')][string]$ProductCommit,
    [ValidateSet('both','manual','auto')][string]$Kind = 'both'
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'benchmark-product.ps1')
. (Join-Path $PSScriptRoot 'benchmark-memory.ps1')
$repo = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$EmacsHome = [IO.Path]::GetFullPath($EmacsHome, $PWD.ProviderPath)
$runtime = Join-Path $env:LOCALAPPDATA 'TraceForge'
$rounds = 20
$source = [IO.Path]::GetFullPath($Packages, $PWD.ProviderPath)
$limits = [ordered]@{
    firstManual = 350
    manual = 150
    firstAuto = 500
    auto = 300
    down = 50
    up = 50
    pageDown = 50
    pageUp = 50
    type = 50
    cancel = 50
}

# 核對受測的啟動與補全程式，避免沿用未提交的變更。
function Get-CompletionRevision {
    $rev = git -C $repo rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得受測版本' }
    $changes = git -C $repo status --porcelain --untracked-files=all -- scripts/start.ps1 scripts/bootstrap.el `
        scripts/check-go-workspace.ps1 scripts/workspace-paths.ps1 'lisp/traceforge-*.el' native/traceforge-shift.el 'lisp/benchmark-completion.*' lisp/benchmark-completion-input.el lisp/benchmark-product.ps1 'lisp/benchmark-memory.*'
    if ($LASTEXITCODE -or $changes) { throw "受測程式已修改或版本不明 $changes" }
    return $rev
}

# 沿用工作台的啟動順序，探針只加到副本。
function New-CompletionWorkspace {
    $scripts = "$temp/scripts"
    $packages = "$data/TraceForge/packages"
    foreach ($dir in $scripts, "$temp/lisp", "$temp/native", $project, $packages) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    Copy-Item -LiteralPath "$product/scripts/start.ps1","$product/scripts/check-go-workspace.ps1","$product/scripts/workspace-paths.ps1" -Destination $scripts
    Get-ChildItem -LiteralPath "$product/lisp" -File -Filter 'traceforge-*.el' | Copy-Item -Destination "$temp/lisp"
    Copy-Item -LiteralPath "$runtime/packages/go-mode-1.6.0" -Recurse -Destination $packages
    Copy-Item -LiteralPath "$source/completion-1.3.1-1.5.4" -Recurse -Destination $packages
    Copy-Item -LiteralPath "$product/native/traceforge-shift.el" -Destination "$temp/native"
    $boot = [IO.File]::ReadAllText("$product/scripts/bootstrap.el")
    $inputProbe = [IO.File]::ReadAllText("$PSScriptRoot/benchmark-completion-input.el")
    $memory = [IO.File]::ReadAllText("$PSScriptRoot/benchmark-memory.el")
    $probe = [IO.File]::ReadAllText("$PSScriptRoot/benchmark-completion.el")
    [IO.File]::WriteAllText("$scripts/bootstrap.el", "$boot`n$memory`n$inputProbe`n$probe")
    [IO.File]::WriteAllText("$project/go.mod", "module demo.invalid/work`n`ngo 1.23`n")
    [IO.File]::WriteAllText("$project/main.go", @'
package main

import "fmt"

func main() {
    fmt.Pr
}
'@)
    $name = $project.Replace('\','/') + '/'
    $record = @(1, @(,@($name, 'trusted')))
    [IO.File]::WriteAllText("$data/TraceForge/trust.json", (ConvertTo-Json -InputObject $record -Depth 4 -Compress))
}

# 在子行程指定獨立資料目錄，保留使用者對 Go 工具的明確指定。
function Start-CompletionSession([string]$Report, [string]$Kind) {
    $info = [Diagnostics.ProcessStartInfo]::new("$PSHOME/pwsh.exe")
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.WorkingDirectory = $temp
    $info.Environment['LOCALAPPDATA'] = $data
    $info.Environment['TF_BENCH_KIND'] = $Kind
    $info.Environment['TF_COMPLETION_REPORT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Report))
    foreach ($arg in @('-NoProfile','-File',"$temp/scripts/start.ps1",'-EmacsHome',$EmacsHome,
                       '-Project',$project,'-File','main.go','-NoPlugins')) {
        $info.ArgumentList.Add($arg)
    }
    $launch = [Diagnostics.Process]::Start($info)
    try {
        if (!$launch.WaitForExit(30000) -or $launch.ExitCode) { throw '啟動工作台失敗' }
    } finally {
        $launch.Dispose()
    }
}

# 核對每個操作的時間和查詢次數，避免把遺漏欄位當成零。
function Assert-CompletionSample($Sample) {
    foreach ($field in 'elapsedMs','waitMs','requests','collections','gcMs') {
        $value = $Sample.$field
        if ($value -isnot [ValueType] -or $value -is [bool] -or ![double]::IsFinite($value) -or $value -lt 0) {
            throw "量測資料錯誤 $field"
        }
    }
}

# 每次從新的 Emacs 行程開始，另在同一行程量測已載入套件的結果。
function Measure-CompletionSession([int]$Index, [string]$Kind) {
    $report = "$temp/$Kind-$Index.json"
    Start-CompletionSession $report $Kind
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while (![IO.File]::Exists("$report.pid")) {
        if ($timer.Elapsed.TotalSeconds -gt 30) { throw "等待 Emacs 視窗逾時 $report" }
        Start-Sleep -Milliseconds 25
    }
    $id = [int][IO.File]::ReadAllText("$report.pid")
    $peak = Get-BenchmarkPeak $id $report
    $view = [IO.File]::ReadAllText($report) | ConvertFrom-Json
    if ($view.failure) { throw "量測失敗 $report $($view.failure)" }
    $expected = $Kind -ceq 'auto' ? 'firstAuto,auto' : 'firstManual,manual,down,up,pageDown,pageUp,type,cancel'
    if (($view.samples.group -join ',') -cne $expected) { throw "情境不完整 $report" }
    foreach ($sample in $view.samples) { Assert-CompletionSample $sample }
    $view | Add-Member -NotePropertyName EmacsMiB -NotePropertyValue $peak
    return $view
}

# 每組取第十九筆，服務等待已計入總時間。
function Get-CompletionSummary($Samples, $Limit) {
    if ($Samples.Count -ne $rounds) { throw '樣本數錯誤' }
    $times = $Samples.elapsedMs | Sort-Object
    $wait = $Samples.waitMs | Sort-Object
    return [ordered]@{
        P95Ms = $times[18]
        MaxMs = $times[-1]
        WaitP95Ms = $wait[18]
        WaitMaxMs = $wait[-1]
        LimitMs = $Limit
        Passed = ($times[18] -le $Limit)
    }
}

$commit = Get-CompletionRevision
$base = [IO.Directory]::CreateDirectory("$runtime/benchmark").FullName
$temp = Join-Path $base "completion-$([guid]::NewGuid())"
if (Test-Path -LiteralPath $temp) { throw '量測目錄已存在' }
$product = Get-BenchmarkProduct $repo $temp $ProductCommit
$data = "$temp/data"
$project = Join-Path $temp '測試 專案'
New-CompletionWorkspace
$kinds = $Kind -eq 'both' ? @('manual','auto') : @($Kind.ToLowerInvariant())
$warm = foreach ($mode in $kinds) { Measure-CompletionSession 0 $mode }
$sessions = @(foreach ($index in 1..$rounds) {
    foreach ($mode in $kinds) { Measure-CompletionSession $index $mode }
})
if ($commit -ne (Get-CompletionRevision)) { throw '受測版本有變動' }
$rows = @($sessions | ForEach-Object { $_.samples })
$peaks = @($warm.EmacsMiB) + @($sessions.EmacsMiB)
$highest = ($peaks | Measure-Object -Maximum).Maximum
$withinLimit = $highest -le $benchmarkPeakLimitMiB
$summary = [ordered]@{
    Memory = [ordered]@{ EmacsMiB = $peaks; PeakEmacsMiB = $highest; Passed = $withinLimit }
    Passed = $withinLimit
    Commit = $ProductCommit ? $ProductCommit : $commit
    ProbeCommit = $commit
    Go = $warm[0].go
    Gopls = $warm[0].gopls
    Workspace = $temp
    Samples = $rows
}
$groups = switch ($Kind) {
    'both' { $limits.Keys }
    'manual' { $limits.Keys | Where-Object { $_ -notin 'firstAuto','auto' } }
    'auto' { 'firstAuto','auto' }
}
foreach ($group in $groups) {
    $summary[$group] = Get-CompletionSummary ($rows | Where-Object group -CEQ $group) $limits[$group]
    $summary.Passed = $summary.Passed -and $summary[$group].Passed
}
$summary | ConvertTo-Json -Depth 6
if (!$summary.Passed) { exit 1 }
