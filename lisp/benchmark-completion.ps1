#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-completion.md
<#
.SYNOPSIS
在隔離的 Windows 原生工作台以實際 gopls 量測 Go 基本補全與清單操作。
.PARAMETER EmacsHome
含 bin/emacs.exe 的 Windows 版 GNU Emacs 安裝目錄。
.PARAMETER Packages
含指定版本的補全套件組的目錄。量測不會下載或安裝套件。
#>
param(
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'),
    [string]$Packages = (Join-Path $env:LOCALAPPDATA 'TraceForge/packages')
)
$ErrorActionPreference = 'Stop'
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
        scripts/check-go-workspace.ps1 scripts/workspace-paths.ps1 'lisp/traceforge-*.el' native/traceforge-shift.el lisp/benchmark-completion.*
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
    Copy-Item -LiteralPath "$repo/scripts/start.ps1","$repo/scripts/check-go-workspace.ps1","$repo/scripts/workspace-paths.ps1" -Destination $scripts
    Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter 'traceforge-*.el' | Copy-Item -Destination "$temp/lisp"
    Copy-Item -LiteralPath "$runtime/packages/go-mode-1.6.0" -Recurse -Destination $packages
    Copy-Item -LiteralPath "$source/completion-1.3.1-1.5.4" -Recurse -Destination $packages
    Copy-Item -LiteralPath "$repo/native/traceforge-shift.el" -Destination "$temp/native"
    $boot = [IO.File]::ReadAllText("$repo/scripts/bootstrap.el")
    $probe = [IO.File]::ReadAllText("$PSScriptRoot/benchmark-completion.el")
    [IO.File]::WriteAllText("$scripts/bootstrap.el", "$boot`n$probe")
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
    $session = Get-Process -Id $id -ErrorAction SilentlyContinue
    if ($session) { Wait-CompletionExit $session }
    $view = [IO.File]::ReadAllText($report) | ConvertFrom-Json
    if ($view.failure) { throw "量測失敗 $report $($view.failure)" }
    $expected = $Kind -ceq 'auto' ? 'firstAuto,auto' : 'firstManual,manual,down,up,pageDown,pageUp,type,cancel'
    if (($view.samples.group -join ',') -cne $expected) { throw "情境不完整 $report" }
    foreach ($sample in $view.samples) { Assert-CompletionSample $sample }
    return $view
}

# 等受測行程寫完結果後正常結束。
function Wait-CompletionExit($Session) {
    try {
        [void]$Session.Handle
        if ($Session.ProcessName -ne 'emacs') { throw 'Emacs 行程不符' }
        if (!$Session.WaitForExit(70000)) { throw 'Emacs 行程執行逾時' }
    } finally {
        $Session.Dispose()
    }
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
$data = "$temp/data"
$project = Join-Path $temp '測試 專案'
New-CompletionWorkspace
$warm = Measure-CompletionSession 0 manual
[void](Measure-CompletionSession 0 auto)
$rows = foreach ($index in 1..$rounds) {
    (Measure-CompletionSession $index manual).samples
    (Measure-CompletionSession $index auto).samples
}
if ($commit -ne (Get-CompletionRevision)) { throw '受測版本有變動' }
$summary = [ordered]@{
    Commit = $commit
    Go = $warm.go
    Gopls = $warm.gopls
    Workspace = $temp
    Samples = $rows
}
foreach ($group in $limits.Keys) {
    $summary[$group] = Get-CompletionSummary ($rows | Where-Object group -CEQ $group) $limits[$group]
}
$summary | ConvertTo-Json -Depth 6
