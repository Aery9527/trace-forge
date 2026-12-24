#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-python-lsp.md
<#
.SYNOPSIS
在隔離的 Windows 原生工作台量測 Python 宣告跳轉、補全及清單操作。
.PARAMETER EmacsHome
含 bin/emacs.exe 的 Windows 版 GNU Emacs 安裝目錄。
.PARAMETER ProductCommit
選用的完整提交識別碼。從目前儲存庫匯出該版產品程式，仍用目前的量測工具。
只指定本機已信任的版本。限 229ba75 起且與目前啟動結構相容的提交。
.PARAMETER CompletionOnly
只測補全和清單操作。
#>
param(
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'),
    [ValidatePattern('^[a-fA-F0-9]{40}\z')][string]$ProductCommit,
    [switch]$CompletionOnly
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'benchmark-product.ps1')
$repo = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$EmacsHome = [IO.Path]::GetFullPath($EmacsHome, $PWD.ProviderPath)
$runtime = Join-Path $env:LOCALAPPDATA 'TraceForge'
$node = $env:TRACEFORGE_NODE ? $env:TRACEFORGE_NODE : "$env:ProgramFiles/nodejs/node.exe"
$python = $env:TRACEFORGE_PYTHON ? $env:TRACEFORGE_PYTHON : "$env:LOCALAPPDATA/Programs/Python/Python312/python.exe"
$rounds = 20
$kinds = $CompletionOnly ? @('manual','auto') : @('definition','manual','auto')
$limits = [ordered]@{
    firstManual = 900
    manual = 150
    firstAuto = 1050
    auto = 300
    down = 50
    up = 50
    pageDown = 50
    pageUp = 50
    type = 50
    cancel = 50
}

# 拒絕量測未提交的受測程式。
function Get-PythonRevision {
    $rev = git -C $repo rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得受測版本' }
    $changes = git -C $repo status --porcelain --untracked-files=all -- scripts/start.ps1 scripts/bootstrap.el `
        scripts/check-python-workspace.ps1 scripts/workspace-paths.ps1 'lisp/traceforge-*.el' native/traceforge-shift.el 'lisp/benchmark-python.*' lisp/benchmark-completion-input.el lisp/benchmark-product.ps1
    if ($LASTEXITCODE -or $changes) { throw "受測程式已修改或版本不明 $changes" }
    return $rev
}

# 複製已安裝的語言服務與套件，信任範圍只包含本次專案。
function New-PythonWorkspace {
    $scripts = "$temp/scripts"
    $tools = "$data/TraceForge/tools"
    $packages = "$data/TraceForge/packages"
    foreach ($dir in $scripts, "$temp/lisp", "$temp/native", $project, $packages, $tools) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    Copy-Item -LiteralPath "$product/scripts/start.ps1","$product/scripts/check-python-workspace.ps1",`
        "$product/scripts/workspace-paths.ps1","$product/scripts/check-go-workspace.ps1" -Destination $scripts
    Get-ChildItem -LiteralPath "$product/lisp" -File -Filter 'traceforge-*.el' | Copy-Item -Destination "$temp/lisp"
    Copy-Item -LiteralPath "$runtime/tools/basedpyright-1.40.3" -Recurse -Destination $tools
    Copy-Item -LiteralPath "$runtime/packages/completion-1.3.1-1.5.4" -Recurse -Destination $packages
    Copy-Item -LiteralPath "$product/native/traceforge-shift.el" -Destination "$temp/native"
    $boot = [IO.File]::ReadAllText("$product/scripts/bootstrap.el")
    $inputProbe = [IO.File]::ReadAllText("$PSScriptRoot/benchmark-completion-input.el")
    $probe = [IO.File]::ReadAllText("$PSScriptRoot/benchmark-python.el")
    [IO.File]::WriteAllText("$scripts/bootstrap.el", "$boot`n$inputProbe`n$probe")
    [IO.File]::WriteAllText("$project/main.py", "import helper`nx = helper.Sample()`nx.gr`n")
    [IO.File]::WriteAllText("$project/helper.py", @'
class Sample:
    def grow_one(self) -> int: return 1
    def grow_two(self) -> int: return 2
    def grow_three(self) -> int: return 3
'@)
    $name = $project.Replace('\','/') + '/'
    $record = @(1, @(,@($name, 'trusted')))
    [IO.File]::WriteAllText("$data/TraceForge/trust.json", (ConvertTo-Json -InputObject $record -Depth 4 -Compress))
}

# 使用明確指定的工具位置，避免資料目錄改變後選錯直譯器。
function Start-PythonSession([string]$Report, [string]$Kind) {
    $info = [Diagnostics.ProcessStartInfo]::new("$PSHOME/pwsh.exe")
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.WorkingDirectory = $temp
    $info.Environment['LOCALAPPDATA'] = $data
    $info.Environment['TRACEFORGE_PYTHON'] = $python
    $info.Environment['TRACEFORGE_NODE'] = $node
    $info.Environment['TF_PY_KIND'] = $Kind
    $info.Environment['TF_PY_REPORT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Report))
    foreach ($arg in @('-NoProfile','-File',"$temp/scripts/start.ps1",'-EmacsHome',$EmacsHome,
                       '-Project',$project,'-File','main.py','-NoPlugins')) {
        $info.ArgumentList.Add($arg)
    }
    $launch = [Diagnostics.Process]::Start($info)
    try {
        if (!$launch.WaitForExit(30000) -or $launch.ExitCode) { throw '啟動工作台失敗' }
    } finally {
        $launch.Dispose()
    }
}

# 等待探針原子發布的檔案。僅對 Windows 共用或鎖定衝突短暫重試。
function Wait-PythonReport([string]$Path, [int]$Seconds) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while (![IO.File]::Exists($Path)) {
        if ($timer.Elapsed.TotalSeconds -gt $Seconds) { throw "等待量測資料逾時 $Path" }
        Start-Sleep -Milliseconds 25
    }
    $limit = [Math]::Min($Seconds * 1000.0, $timer.Elapsed.TotalMilliseconds + 1000)
    do {
        $text = Read-PythonReport $Path $timer $limit
    } until ($null -ne $text)
    return $text
}

# 已發布的檔案可能仍被占用。只有能在期限內再讀一次時才回傳空值。
function Read-PythonReport([string]$Path, $Timer, [double]$Limit) {
    try { return [IO.File]::ReadAllText($Path) } catch {
        $cause = $_.Exception.GetBaseException()
        if ($cause -isnot [IO.IOException] -or ($cause.HResult -band 65535) -notin 32,33) { throw }
        if ($Timer.Elapsed.TotalMilliseconds + 25 -gt $Limit) { throw }
        Start-Sleep -Milliseconds 25
        if ($Timer.Elapsed.TotalMilliseconds -ge $Limit) { throw }
        return $null
    }
}

# 明確核對分組及數值，避免欄位遺漏時以零通過。
function Assert-PythonData($View, $Kind) {
    if ($View.failure) { throw "量測失敗 $($View.failure)" }
    $names = switch ($Kind) {
        'definition' { 'definition' }
        'manual' { 'firstManual,manual,down,up,pageDown,pageUp,type,cancel' }
        'auto' { 'firstAuto,auto' }
    }
    if (($View.samples.group -join ',') -cne $names) { throw "情境不完整 $Kind" }
    Assert-PythonNumber $View.readyMs 'readyMs'
    foreach ($item in $View.samples) {
        Assert-PythonNumber $item.waitMs 'waitMs'
        if ($Kind -ceq 'definition') {
            Assert-PythonNumber $item.keyMs 'keyMs'
            Assert-PythonNumber $item.responseMs 'responseMs'
        } else {
            Set-PythonLocalTime $item
        }
    }
}

# 每筆補全先扣除該次服務時間，保留結果供排序。
function Set-PythonLocalTime($Item) {
    Assert-PythonNumber $Item.collections 'collections'
    Assert-PythonNumber $Item.gcMs 'gcMs'
    Assert-PythonNumber $Item.elapsedMs 'elapsedMs'
    Assert-PythonNumber $Item.requests 'requests'
    if ($Item.elapsedMs -lt $Item.waitMs) { throw '服務時間超過總時間' }
    $Item | Add-Member -NotePropertyName localMs -NotePropertyValue ($Item.elapsedMs - $Item.waitMs)
}

# 時間與次數必須是非負有限數。
function Assert-PythonNumber($Value, $Field) {
    if ($Value -isnot [ValueType] -or $Value -is [bool] -or ![double]::IsFinite($Value) -or $Value -lt 0) {
        throw "量測資料錯誤 $Field"
    }
}

# 兩個行程都還在時讀取尖峰工作集，回覆探針後等候 Emacs 正常退出。
function Get-PythonMemory($View, $Session, $Report) {
    $server = Get-Process -Id $View.node
    try {
        if ($server.ProcessName -ne 'node' -or $server.StartTime -lt $Session.StartTime) {
            throw '語言服務行程不符'
        }
        $Session.Refresh()
        $server.Refresh()
        $memory = [ordered]@{
            EmacsMiB = $Session.PeakWorkingSet64 / 1MB
            NodeMiB = $server.PeakWorkingSet64 / 1MB
        }
        if ($memory.EmacsMiB -le 0 -or $memory.NodeMiB -le 0) { throw '無法讀取工作集' }
        [IO.File]::WriteAllText("$Report.ack", '')
        if (!$Session.WaitForExit(10000) -or $Session.ExitCode) { throw "Emacs 未正常結束 $Report" }
        return $memory
    } finally {
        $server.Dispose()
    }
}

# 每輪開啟新的工作台及服務。
function Measure-PythonSession($Index, $Kind) {
    $report = "$temp/$Kind-$Index.json"
    Start-PythonSession $report $Kind
    $id = [int](Wait-PythonReport "$report.pid" 30)
    $session = Get-Process -Id $id
    try {
        [void]$session.Handle
        if ($session.ProcessName -ne 'emacs') { throw 'Emacs 行程不符' }
        $view = Wait-PythonReport $report 70 | ConvertFrom-Json
        Assert-PythonData $view $Kind
        $memory = Get-PythonMemory $view $session $report
        return [pscustomobject]@{
            Group = $Kind
            Index = $Index
            ReadyMs = $view.readyMs
            EmacsMiB = $memory.EmacsMiB
            NodeMiB = $memory.NodeMiB
            Timings = $view.samples
        }
    } finally {
        $session.Dispose()
    }
}

# 所有欄位各自排序取第十九筆。
function Get-PythonP95($Values) {
    if ($Values.Count -ne $rounds) { throw '量測筆數不符' }
    return ($Values | Sort-Object)[18]
}

# 首次補全同時檢查總耗時與逐筆扣除查詢時間的結果。
function Get-PythonTiming($Rows, $Group) {
    $items = @($Rows.Timings | Where-Object group -CEQ $Group)
    $stats = [ordered]@{ WaitP95Ms = Get-PythonP95 $items.waitMs }
    if ($Group -ceq 'definition') {
        $stats.KeyP95Ms = Get-PythonP95 $items.keyMs
        $stats.ResponseP95Ms = Get-PythonP95 $items.responseMs
        $stats.Passed = $stats.KeyP95Ms -le 50 -and $stats.ResponseP95Ms -le 150
        return $stats
    }
    $stats.P95Ms = Get-PythonP95 $items.elapsedMs
    $stats.LocalP95Ms = Get-PythonP95 $items.localMs
    $stats.Passed = $stats.P95Ms -le $limits[$Group]
    if ($Group -cin 'firstManual','firstAuto') {
        $bound = $Group -ceq 'firstManual' ? 350 : 500
        $stats.Passed = $stats.Passed -and $stats.LocalP95Ms -le $bound
    }
    return $stats
}

# Emacs 工作集以全部實測行程中的最高值判定，Node.js 及就緒時間只記錄。
function Get-PythonResources($Rows, $Kind) {
    $items = @($Rows | Where-Object Group -CEQ $Kind)
    $peak = ($items.EmacsMiB | Measure-Object -Maximum).Maximum
    return [ordered]@{
        ReadyP95Ms = Get-PythonP95 $items.ReadyMs
        PeakEmacsMiB = $peak
        PeakNodeMiB = ($items.NodeMiB | Measure-Object -Maximum).Maximum
        Passed = $peak -le 400
    }
}

$commit = Get-PythonRevision
$base = [IO.Directory]::CreateDirectory("$runtime/benchmark").FullName
$temp = Join-Path $base "python-$([guid]::NewGuid())"
if (Test-Path -LiteralPath $temp) { throw '量測目錄已存在' }
$product = Get-BenchmarkProduct $repo $temp $ProductCommit
$data = "$temp/data"
$project = Join-Path $temp '測試 專案'
New-PythonWorkspace
foreach ($kind in $kinds) { [void](Measure-PythonSession 0 $kind) }
$rows = foreach ($index in 1..$rounds) {
    foreach ($kind in $kinds) { Measure-PythonSession $index $kind }
}
if ($commit -ne (Get-PythonRevision)) { throw '受測版本有變動' }
$summary = [ordered]@{
    Commit = $ProductCommit ? $ProductCommit : $commit
    ProbeCommit = $commit
    Python = [Diagnostics.FileVersionInfo]::GetVersionInfo($python).ProductVersion
    Node = [Diagnostics.FileVersionInfo]::GetVersionInfo($node).ProductVersion
    Workspace = $temp
    Samples = $rows
}
foreach ($kind in $kinds) {
    $summary["${kind}Resources"] = Get-PythonResources $rows $kind
}
$groups = $CompletionOnly ? @($limits.Keys) : (@('definition') + @($limits.Keys))
foreach ($group in $groups) {
    $summary[$group] = Get-PythonTiming $rows $group
}
$summary | ConvertTo-Json -Depth 6
