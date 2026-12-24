#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-code.md
<#
.SYNOPSIS
在隔離的 Windows 原生工作台以實際 gopls 量測 Ctrl+B、Ctrl+Alt+F7、Alt+F7 或快速文件和參數提示。
.PARAMETER EmacsHome
含 bin/emacs.exe 的 Windows 版 GNU Emacs 安裝目錄。
.PARAMETER FindUsages
只量測 Alt+F7，在 Find 工具窗顯示 5,000 筆用法。
.PARAMETER QuickInfo
只量測 Ctrl+Q、Ctrl+P 及分別關閉提示的 Esc。不能和 FindUsages 一起使用。
#>
param(
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'),
    [switch]$FindUsages,
    [switch]$QuickInfo
)
$ErrorActionPreference = 'Stop'
if ($FindUsages -and $QuickInfo) { throw 'FindUsages 與 QuickInfo 不能同時使用' }
$repo = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$EmacsHome = [IO.Path]::GetFullPath($EmacsHome, $PWD.ProviderPath)
$runtime = Join-Path $env:LOCALAPPDATA 'TraceForge'
$rounds = 20
$groups = $FindUsages ? @('find') : @('cross','again','sdk','usages')

if ($QuickInfo) { $groups = @('documentation','parameters') }

# 核對受測的啟動與導覽程式，避免沿用未提交的變更。
function Get-CodeRevision {
    $rev = git -C $repo rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得受測版本' }
    $changes = git -C $repo status --porcelain --untracked-files=all -- scripts/start.ps1 scripts/bootstrap.el `
        scripts/check-go-workspace.ps1 scripts/workspace-paths.ps1 'lisp/traceforge-*.el'
    if ($LASTEXITCODE -or $changes) { throw "受測程式已修改或版本不明 $changes" }
    return $rev
}

# 沿用工作台的啟動順序，探針只加到副本。
function New-CodeWorkspace {
    $scripts = "$temp/scripts"
    $packages = "$data/TraceForge/packages"
    foreach ($dir in $scripts, "$temp/lisp", $project, $packages) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    Copy-Item -LiteralPath "$repo/scripts/start.ps1","$repo/scripts/check-go-workspace.ps1","$repo/scripts/workspace-paths.ps1" -Destination $scripts
    Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter 'traceforge-*.el' | Copy-Item -Destination "$temp/lisp"
    Copy-Item -LiteralPath "$runtime/packages/go-mode-1.6.0" -Recurse -Destination $packages
    $boot = [IO.File]::ReadAllText("$repo/scripts/bootstrap.el")
    $probe = [IO.File]::ReadAllText("$PSScriptRoot/benchmark-code.el")
    if ($FindUsages) { $probe += "`n" + [IO.File]::ReadAllText("$PSScriptRoot/benchmark-usages.el") }
    if ($QuickInfo) { $probe += "`n" + [IO.File]::ReadAllText("$PSScriptRoot/benchmark-info.el") }
    [IO.File]::WriteAllText("$scripts/bootstrap.el", "$boot`n$probe")
    [IO.File]::WriteAllText("$project/go.mod", "module demo.invalid/work`n`ngo 1.23`n")
    $main = "package main`nfunc main() {`n    println(Good())`n    Mystery()`n}`n"
    if ($QuickInfo) {
        $main = @'
package main

// Add returns the sum of two numbers.
func Add(left int, right int) int { return left + right }

func main() {
    _ = Add(1, 2)
    Mystery()
}
'@
    }
    [IO.File]::WriteAllText("$project/main.go", $main)
    [IO.File]::WriteAllText("$project/second.go", "package main`nfunc Good() int {return 1}`n")
    $calls = "    Good()`n" * ($FindUsages ? 4999 : 550)
    [IO.File]::WriteAllText("$project/many.go", "package main`nfunc many() {`n$calls}`n")
    $name = $project.Replace('\','/') + '/'
    $record = @(1, @(,@($name, 'trusted')))
    [IO.File]::WriteAllText("$data/TraceForge/trust.json", (ConvertTo-Json -InputObject $record -Depth 4 -Compress))
}

# 記錄各級祖先目錄的規模，報告不含路徑。
function Get-CodeCounts {
    $dir = [IO.DirectoryInfo]::new($project)
    while ($dir) {
        $dir.GetFileSystemInfos().Length
        $dir = $dir.Parent
    }
}

# 在子行程指定獨立資料目錄，保留使用者對 Go 工具的明確指定。
function Start-CodeSession([string]$Report) {
    $info = [Diagnostics.ProcessStartInfo]::new("$PSHOME/pwsh.exe")
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.WorkingDirectory = $temp
    $info.Environment['LOCALAPPDATA'] = $data
    $info.Environment['TF_CODE_REPORT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Report))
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

# 等待核對完成的訊號，先取樣再允許受測視窗退出。提前退出時由呼叫端檢查錯誤報告。
function Get-CodePeak($Session, $Report) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while (![IO.File]::Exists("$Report.ready")) {
        if ($Session.WaitForExit(20)) { return 0 }
        if ($timer.Elapsed.TotalSeconds -gt 70) { throw '等待 Find 用法結果逾時' }
    }
    $Session.Refresh()
    $peak = $Session.PeakWorkingSet64 / 1MB
    [IO.File]::WriteAllText("$Report.ack", '')
    return $peak
}

# 各情境皆含按鍵、等待、回應時間及回收資訊，再按操作檢查其餘欄位。
function Assert-CodeSample($Sample) {
    $fields = @('keyMs','waitMs','responseMs','collections','gcMs')
    if ($Sample.group -ceq 'usages') { $fields += 'downMs','pageMs' }
    if ($Sample.group -ceq 'find') { $fields += 'downMs','batchMs','batches','totalMs','peakMiB' }
    if ($QuickInfo) { $fields += 'escapeMs','escapeCollections','escapeGcMs' }
    foreach ($field in $fields) {
        $value = $Sample.$field
        if ($value -isnot [ValueType] -or $value -is [bool] -or ![double]::IsFinite($value) -or $value -lt 0) {
            throw "量測資料錯誤 $field"
        }
    }
}

# 先等待原生視窗回報行程編號，再等待退出後讀取完整報告。
function Measure-CodeSession([int]$Index) {
    $report = "$temp/round-$Index.json"
    Start-CodeSession $report
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while (![IO.File]::Exists("$report.pid")) {
        if ($timer.Elapsed.TotalSeconds -gt 30) { throw '等待 Emacs 視窗逾時' }
        Start-Sleep -Milliseconds 25
    }
    $id = [int][IO.File]::ReadAllText("$report.pid")
    $code = $null
    $peak = 0
    $session = Get-Process -Id $id -ErrorAction SilentlyContinue
    if ($session) {
        try {
            [void]$session.Handle
            if ($session.ProcessName -ne 'emacs') { throw 'Emacs 行程不符' }
            if ($FindUsages) { $peak = Get-CodePeak $session $report }
            if (!$session.WaitForExit(70000)) { throw 'Emacs 行程執行逾時' }
            $code = $session.ExitCode
        } finally {
            $session.Dispose()
        }
    }
    $view = [IO.File]::ReadAllText($report) | ConvertFrom-Json
    if ($view.failure) { throw $view.failure }
    if ($code -or $view.samples.Count -ne $groups.Count -or ($view.samples.group -join ',') -cne ($groups -join ',')) {
        throw '量測失敗或情境不完整'
    }
    if ($FindUsages) {
        if (!$peak -or $view.samples[0].batches -lt 3) { throw '工作集或分批資料不完整' }
        $view.samples[0] | Add-Member -NotePropertyName peakMiB -NotePropertyValue $peak
    }
    foreach ($sample in $view.samples) { Assert-CodeSample $sample }
    return $view
}

# 各段分別計算第十九筆，等待服務不設門檻。
function Get-CodeSummary($Samples) {
    if ($Samples.Count -ne $rounds) { throw '樣本數錯誤' }
    $key = ($Samples.keyMs | Sort-Object)[18]
    $response = ($Samples.responseMs | Sort-Object)[18]
    $stats = [ordered]@{
        KeyP95Ms = $key
        WaitP95Ms = ($Samples.waitMs | Sort-Object)[18]
        ResponseP95Ms = $response
        Passed = ($key -le 50 -and $response -le 150)
    }
    if ($Samples[0].group -ceq 'usages') {
        $stats.DownP95Ms = ($Samples.downMs | Sort-Object)[18]
        $stats.PageP95Ms = ($Samples.pageMs | Sort-Object)[18]
        $stats.Passed = $stats.Passed -and $stats.DownP95Ms -le 50 -and $stats.PageP95Ms -le 50
    }
    if ($Samples[0].group -ceq 'find') {
        $stats.DownP95Ms = ($Samples.downMs | Sort-Object)[18]
        $stats.BatchP95Ms = ($Samples.batchMs | Sort-Object)[18]
        $stats.TotalP95Ms = ($Samples.totalMs | Sort-Object)[18]
        $stats.PeakMiB = ($Samples.peakMiB | Measure-Object -Maximum).Maximum
        $stats.Passed = $stats.Passed -and $stats.DownP95Ms -le 50 -and $stats.BatchP95Ms -le 50
    }
    if ($QuickInfo) {
        $stats.EscapeP95Ms = ($Samples.escapeMs | Sort-Object)[18]
        $stats.Passed = $stats.Passed -and $stats.EscapeP95Ms -le 50
    }
    return $stats
}

$commit = Get-CodeRevision
$base = [IO.Directory]::CreateDirectory("$runtime/benchmark").FullName
$leaf = "code-$([guid]::NewGuid())"
$temp = Join-Path $base $leaf
if (Test-Path -LiteralPath $temp) { throw '量測目錄已存在' }
[void][IO.Directory]::CreateDirectory($temp)
$data = "$temp/data"
$project = Join-Path $temp '測試 專案'
New-CodeWorkspace
$warm = Measure-CodeSession 0
$counts = @(Get-CodeCounts)
$rows = foreach ($index in 1..$rounds) { (Measure-CodeSession $index).samples }
if ($commit -ne (Get-CodeRevision)) { throw '受測版本有變動' }
$summary = [ordered]@{
    Commit = $commit
    Go = $warm.go
    Gopls = $warm.gopls
    DirectoryCounts = $counts
    Samples = $rows
}
if ($QuickInfo) { $summary.Warmup = $warm.samples }
foreach ($group in $groups) {
    $summary[$group] = Get-CodeSummary ($rows | Where-Object group -EQ $group)
}
$summary | ConvertTo-Json -Depth 6

# 只清除本次成功完成且通過路徑核對的副本，失敗時留供查驗。
$target = Get-Item -LiteralPath $temp
if ($target.Parent.FullName -ne $base -or $target.Name -cne $leaf -or
    ($target.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw '量測目錄不符' }
Remove-Item -LiteralPath $target.FullName -Recurse -Force
