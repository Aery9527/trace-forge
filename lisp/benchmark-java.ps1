#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-java-lsp.md
<#
.SYNOPSIS
在隔離的 Windows 工作台量測 Java 服務啟動、跳轉及補全。
.PARAMETER Jdk
含 lib/src.zip 的 JDK 21 安裝目錄。
.PARAMETER Suite
預設 All 依序量測導覽及補全。可選 Navigation 或 Completion 單獨執行。Mixed 另測混合實作清單。
.PARAMETER EmacsHome
含 bin/emacs.exe 的 Windows 版 GNU Emacs 安裝目錄。
#>
param(
    [Parameter(Mandatory)][string]$Jdk,
    [ValidateSet('All','Navigation','Completion','Mixed')][string]$Suite = 'All',
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1')
)

$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$Jdk = [IO.Path]::GetFullPath($Jdk, $PWD.ProviderPath)
$EmacsHome = [IO.Path]::GetFullPath($EmacsHome, $PWD.ProviderPath)
$runtime = Join-Path $env:LOCALAPPDATA 'TraceForge'
$classes = @(
    'String','Runnable','Boolean','Integer','Double','Object','Thread','System','StringBuilder','Throwable',
    'Math','Character','Number','Long','Short','Byte','Float','StringBuffer','ClassLoader','Exception'
)
$rounds = $classes.Count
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

# 失敗時只核對收到報告當下的前景視窗是否屬於本輪 Emacs。
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class JavaBenchmarkFocus {
    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);

    // 無法取得前景視窗時回傳空值。
    public static bool? IsForeground(uint expected) {
        uint found;
        if (GetWindowThreadProcessId(GetForegroundWindow(), out found) == 0) return null;
        return found == expected;
    }
}
'@

# 核對量測工具與受測產品的版本。
function Get-JavaRevision {
    $rev = git -C $repo rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得受測版本' }
    $changes = git -C $repo status --porcelain --untracked-files=all -- scripts/start.ps1 scripts/bootstrap.el `
        scripts/check-java-workspace.ps1 scripts/workspace-paths.ps1 'lisp/traceforge-*.el' native/traceforge-shift.el `
        'lisp/benchmark-java.*' lisp/benchmark-java-mixed.el lisp/benchmark-completion-input.el
    if ($LASTEXITCODE -or $changes) { throw "受測程式已修改或版本不明 $changes" }
    return $rev
}

# 只複製必要的產品模組及已安裝的 Java 和補全套件。
function New-JavaLab {
    $scripts = "$temp/scripts"
    $tools = "$data/TraceForge/tools"
    $packages = "$data/TraceForge/packages"
    foreach ($dir in $scripts, "$temp/lisp", "$temp/native", $packages, $tools) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    Copy-Item -LiteralPath "$repo/scripts/start.ps1","$repo/scripts/check-java-workspace.ps1",`
        "$repo/scripts/workspace-paths.ps1" -Destination $scripts
    Get-ChildItem -LiteralPath "$repo/lisp" -File -Filter 'traceforge-*.el' | Copy-Item -Destination "$temp/lisp"
    Copy-Item -LiteralPath "$runtime/tools/jdtls-1.61.0" -Recurse -Destination $tools
    Copy-Item -LiteralPath "$runtime/packages/completion-1.3.1-1.5.4" -Recurse -Destination $packages
    Copy-Item -LiteralPath "$repo/native/traceforge-shift.el" -Destination "$temp/native"
    $boot = [IO.File]::ReadAllText("$repo/scripts/bootstrap.el")
    $inputProbe = [IO.File]::ReadAllText("$PSScriptRoot/benchmark-completion-input.el")
    $probe = [IO.File]::ReadAllText("$PSScriptRoot/benchmark-java.el")
    if ($Suite -eq 'Mixed') {
        $probe += "`n" + [IO.File]::ReadAllText("$PSScriptRoot/benchmark-java-mixed.el")
    }
    [IO.File]::WriteAllText("$scripts/bootstrap.el", "$boot`n$inputProbe`n$probe")
}

# 每個專案只建立一次。單次信任僅涵蓋本輪專案。
function New-JavaSample([string]$Folder) {
    $src = [IO.Directory]::CreateDirectory("$Folder/src/demo").FullName
    $fields = ($classes | ForEach-Object { "    $_ field$_;" }) -join "`n"
    $files = @("$src/Main.java", "$src/Helper.java")
    if ($Suite -eq 'Mixed') {
        $fields += "`n    Comparable<Job> job = new Job();"
        $files += "$src/Job.java"
        [IO.File]::WriteAllText("$src/Job.java", @'
package demo;
class Job implements Comparable<Job> {
    public int compareTo(Job rhs) { return 0; }
}
'@.ReplaceLineEndings("`n"))
    }
    [IO.File]::WriteAllText("$src/Main.java", @"
package demo;
class Main {
    Helper x = new Helper();
    Runtime runtime;
    int wrong = "bad";
$fields
    void test() {
        x.gr
            ();
    }
}
"@.ReplaceLineEndings("`n"))
    [IO.File]::WriteAllText("$src/Helper.java", @'
package demo;
class Helper {
    void growOne() {}
    void growTwo() {}
    void growThree() {}
}
'@.ReplaceLineEndings("`n"))
    # 腳本的簽出格式不得影響游標所在行或分行方式。
    foreach ($file in $files) {
        $bytes = [IO.File]::ReadAllBytes($file)
        if ($bytes -contains 0x0D -or $bytes -notcontains 0x0A) { throw "量測檔須以 LF 分行 $file" }
    }
    $record = @(1, @(,@(($Folder.Replace('\','/') + '/'), 'trusted')))
    [IO.File]::WriteAllText("$data/TraceForge/trust.json", (ConvertTo-Json -InputObject $record -Depth 4 -Compress))
}

# 每次由正式啟動器建立獨立工作台，僅閒置基準停用服務。
function Start-JavaSession($Report, $Kind, $ClassName) {
    $info = [Diagnostics.ProcessStartInfo]::new("$PSHOME/pwsh.exe")
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.WorkingDirectory = $temp
    $info.Environment['LOCALAPPDATA'] = $data
    $info.Environment['TRACEFORGE_JAVA_HOME'] = $Jdk
    $info.Environment['TF_BJ_KIND'] = $Kind
    $info.Environment['TF_BJ_CLASS'] = $ClassName
    $info.Environment['TF_BJ_REPORT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Report))
    foreach ($arg in @('-NoProfile','-File',"$temp/scripts/start.ps1",'-EmacsHome',$EmacsHome,
                       '-Project',$project,'-File','src/demo/Main.java','-NoPlugins')) {
        $info.ArgumentList.Add($arg)
    }
    if ($Kind -eq 'idle') { $info.ArgumentList.Add('-NoLsp') }
    $launch = [Diagnostics.Process]::Start($info)
    try {
        if (!$launch.WaitForExit(30000) -or $launch.ExitCode) { throw '啟動工作台失敗' }
    } finally {
        $launch.Dispose()
    }
}

# 等待探針原子發布的檔案。僅對 Windows 共用或鎖定衝突短暫重試。
function Wait-JavaReport([string]$Path, [int]$Seconds) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while (![IO.File]::Exists($Path)) {
        if ($timer.Elapsed.TotalSeconds -gt $Seconds) { throw "等待量測資料逾時 $Path" }
        Start-Sleep -Milliseconds 25
    }
    $limit = [Math]::Min($Seconds * 1000.0, $timer.Elapsed.TotalMilliseconds + 1000)
    do {
        $text = Read-JavaReport $Path $timer $limit
    } until ($null -ne $text)
    return $text
}

# 已發布的檔案可能仍被占用。只有能在期限內再讀一次時才回傳空值。
function Read-JavaReport([string]$Path, $Timer, [double]$Limit) {
    try { return [IO.File]::ReadAllText($Path) } catch {
        $cause = $_.Exception.GetBaseException()
        if ($cause -isnot [IO.IOException] -or ($cause.HResult -band 65535) -notin 32,33) { throw }
        if ($Timer.Elapsed.TotalMilliseconds + 25 -gt $Limit) { throw }
        Start-Sleep -Milliseconds 25
        if ($Timer.Elapsed.TotalMilliseconds -ge $Limit) { throw }
        return $null
    }
}

# 完整性與數值檢查失敗時中止整組，不從剩餘樣本計算百分位。
function Assert-JavaData($View, $Kind) {
    Assert-JavaNumber $View.startGapMs 'startGapMs'
    Assert-JavaNumber $View.startupCollections 'startupCollections'
    Assert-JavaNumber $View.startupGcMs 'startupGcMs'
    if ($Kind -eq 'idle') { return }
    Assert-JavaNumber $View.readyMs 'readyMs'
    Assert-JavaNumber $View.diagMs 'diagMs'
    $names = switch ($Kind) {
        'navigation' { 'definition,fresh,reuse' }
        'mixed' { 'mixed' }
        'manual' { 'firstManual,manual,down,up,pageDown,pageUp,type,cancel' }
        'auto' { 'firstAuto,auto' }
    }
    if (($View.samples.group -join ',') -cne $names) { throw "情境不完整 $Kind" }
    if ($Kind -ceq 'navigation') { Assert-JavaNumber $View.crossMs 'crossMs' }
    foreach ($item in $View.samples) {
        Assert-JavaNumber $item.waitMs 'waitMs'
        Assert-JavaNumber $item.collections 'collections'
        Assert-JavaNumber $item.gcMs 'gcMs'
        if ($Kind -ceq 'mixed') { Assert-JavaMixed $item }
        if ($Kind -cin 'navigation','mixed') {
            Assert-JavaNumber $item.keyMs 'keyMs'
            Assert-JavaNumber $item.responseMs 'responseMs'
            Assert-JavaNumber $item.gapMs 'gapMs'
        } else {
            Set-JavaLocalTime $item
        }
    }
}

# 清單只保留 Job，一筆以上的類別庫位置須全部列入略過提示。
function Assert-JavaMixed($Item) {
    Assert-JavaNumber $Item.libraries 'libraries'
    Assert-JavaNumber $Item.total 'total'
    if ($Item.libraries -lt 1 -or $Item.libraries % 1 -ne 0 -or $Item.total -ne (1 + $Item.libraries)) {
        throw '實作清單筆數不符'
    }
}

# 每筆補全先扣除該次服務時間，保留結果供排序。
function Set-JavaLocalTime($Item) {
    $expected = $Item.group -eq 'cancel' ? 0 : 3
    if ($Item.candidates -ne $expected) { throw '補全候選筆數不符' }
    Assert-JavaNumber $Item.elapsedMs 'elapsedMs'
    Assert-JavaNumber $Item.requests 'requests'
    if ($Item.elapsedMs -lt $Item.waitMs) { throw '服務時間超過總時間' }
    $Item | Add-Member -NotePropertyName localMs -NotePropertyValue ($Item.elapsedMs - $Item.waitMs)
}

# 時間與次數必須是非負有限數。
function Assert-JavaNumber($Value, $Field) {
    if ($Value -isnot [ValueType] -or $Value -is [bool] -or ![double]::IsFinite($Value) -or $Value -lt 0) {
        throw "量測資料錯誤 $Field"
    }
}

# 確認兩個行程身分，取得工作集並等候全部退出。
function Get-JavaMemory($View, $Session, $Report) {
    $server = Get-Process -Id $View.java
    try {
        [void]$server.Handle
        if ($server.ProcessName -ne 'java' -or $server.StartTime -lt $Session.StartTime -or
            $server.Path -ne [IO.Path]::GetFullPath("$Jdk/bin/java.exe")) {
            throw '語言服務行程不符'
        }
        $Session.Refresh()
        $server.Refresh()
        $emacs = $Session.PeakWorkingSet64 / 1MB
        $jvm = $server.PeakWorkingSet64 / 1MB
        if ($emacs -le 0 -or $jvm -le 0) { throw '無法取得工作集' }
        Complete-JavaSession $Session $Report
        if (!$server.WaitForExit(60000)) { throw "Java 未退出 $Report" }
        $View | Add-Member -NotePropertyMembers @{ EmacsMiB = $emacs; JavaMiB = $jvm }
    } finally {
        $server.Dispose()
    }
}

# 通知探針已讀取資料，等待工作台退出。
function Complete-JavaSession($Session, $Report) {
    [IO.File]::WriteAllText("$Report.ack", '')
    if (!$Session.WaitForExit(60000) -or $Session.ExitCode) { throw "Emacs 未正常結束 $Report" }
}

# 保存失敗當下的探針資料，不取代原始報告。
function Stop-JavaMeasurement($View, $Session, $Report) {
    $active = [JavaBenchmarkFocus]::IsForeground($Session.Id)
    $View | Add-Member -NotePropertyName ForegroundAtReceipt -NotePropertyValue $active
    [IO.File]::WriteAllText("$Report.failure", ($View | ConvertTo-Json -Depth 5))
    [IO.File]::WriteAllText("$Report.ack", '')
    if (!$Session.WaitForExit(60000)) { throw "失敗後 Emacs 未退出 $Report" }
    throw "量測失敗 $Report $($View.stage) $($View.failure) $($View.state) 前景=$($active ?? '無法確認')"
}

# 新啟動一個工作台，保留單輪分段時間和資源數據。
function Measure-JavaSession($Index, $Kind, $ClassName) {
    $report = "$temp/$Kind-$Index.json"
    Start-JavaSession $report $Kind $ClassName
    $id = [int](Wait-JavaReport "$report.pid" 30)
    $session = Get-Process -Id $id
    try {
        [void]$session.Handle
        if ($session.ProcessName -ne 'emacs') { throw 'Emacs 行程不符' }
        $view = Wait-JavaReport $report 135 | ConvertFrom-Json
        if ($view.failure) { Stop-JavaMeasurement $view $session $report }
        Assert-JavaData $view $Kind
        if ($Kind -eq 'idle') {
            Complete-JavaSession $session $report
        } else {
            Get-JavaMemory $view $session $report
        }
        $view | Add-Member -NotePropertyMembers @{ Kind = $Kind; Index = $Index }
        [IO.File]::WriteAllText("$report.full", ($view | ConvertTo-Json -Depth 6))
        return $view
    } finally {
        $session.Dispose()
    }
}

# 所有欄位各自排序取第十九筆。
function Get-JavaP95($Values) {
    if ($Values.Count -ne $rounds) { throw '量測筆數不符' }
    return ($Values | Sort-Object)[18]
}

# 首次補全同時檢查總耗時與逐筆扣除查詢時間的結果。
function Get-JavaTiming($Rows, $Group) {
    $items = @($Rows.samples | Where-Object group -CEQ $Group)
    $stats = [ordered]@{ WaitP95Ms = Get-JavaP95 $items.waitMs }
    if ($Group -cin 'definition','fresh','reuse','mixed') {
        $stats.KeyP95Ms = Get-JavaP95 $items.keyMs
        $stats.ResponseP95Ms = Get-JavaP95 $items.responseMs
        $stats.MaxGapMs = ($items.gapMs | Measure-Object -Maximum).Maximum
        $stats.Passed = $stats.KeyP95Ms -le 50 -and $stats.ResponseP95Ms -le 150 -and $stats.MaxGapMs -le 150
        return $stats
    }
    $stats.P95Ms = Get-JavaP95 $items.elapsedMs
    $stats.LocalP95Ms = Get-JavaP95 $items.localMs
    $stats.Passed = $stats.P95Ms -le $limits[$Group]
    if ($Group -cin 'firstManual','firstAuto') {
        $bound = $Group -ceq 'firstManual' ? 350 : 500
        $stats.Passed = $stats.Passed -and $stats.LocalP95Ms -le $bound
    }
    return $stats
}

# 分開列出首次與重用的最差值，兩組各十筆的 P95 即最大值。
function Get-JavaStartup($Rows) {
    if ($Rows.Count -ne 10) { throw '啟動筆數不符' }
    return [ordered]@{
        ReadyMs = ($Rows.readyMs | Measure-Object -Maximum).Maximum
        DiagMs = ($Rows.diagMs | Measure-Object -Maximum).Maximum
        CrossMs = ($Rows.crossMs | Measure-Object -Maximum).Maximum
        GapMs = ($Rows.startGapMs | Measure-Object -Maximum).Maximum
        EmacsMiB = ($Rows.EmacsMiB | Measure-Object -Maximum).Maximum
        JavaMiB = ($Rows.JavaMiB | Measure-Object -Maximum).Maximum
    }
}

# 各組最高工作集及啟動停頓，與二十筆的 P95 分開列出。
function Get-JavaResources($Rows, $Kind) {
    $items = @($Rows | Where-Object Kind -CEQ $Kind)
    $peak = ($items.EmacsMiB | Measure-Object -Maximum).Maximum
    $gap = ($items.startGapMs | Measure-Object -Maximum).Maximum
    return [ordered]@{
        ReadyP95Ms = Get-JavaP95 $items.readyMs
        DiagP95Ms = Get-JavaP95 $items.diagMs
        PeakEmacsMiB = $peak
        PeakJavaMiB = ($items.JavaMiB | Measure-Object -Maximum).Maximum
        MaxGapMs = $gap
        Passed = $peak -le 400 -and $gap -le 150
    }
}

$commit = Get-JavaRevision
if (![IO.File]::Exists("$Jdk/lib/src.zip")) { throw '需要含 src.zip 的 JDK' }
$base = [IO.Directory]::CreateDirectory("$runtime/benchmark").FullName
$temp = Join-Path $base "java-$([guid]::NewGuid())"
if (Test-Path -LiteralPath $temp) { throw '量測目錄已存在' }
Write-Verbose "量測資料 $temp"
$data = "$temp/data"
New-JavaLab
$project = Join-Path $temp '暖機 專案'
New-JavaSample $project
$idle = Measure-JavaSession 0 idle ''
$summary = [ordered]@{
    Commit = $commit
    Jdk = [Diagnostics.FileVersionInfo]::GetVersionInfo("$Jdk/bin/java.exe").ProductVersion
    Workspace = $temp
    IdleGapMs = $idle.startGapMs
}
$rows = @()
if ($Suite -in 'All','Navigation') {
    $warmup = Measure-JavaSession 0 navigation 'Runtime'
    $seen = @($warmup.cache)
    $navigation = foreach ($pair in 1..10) {
        $project = Join-Path $temp "導覽 專案 $pair"
        New-JavaSample $project
        $first = 2 * $pair - 1
        $cold = Measure-JavaSession $first navigation $classes[$first - 1]
        if (!$cold.cache -or $cold.cache -in $seen) { throw '新專案沒有獨立的服務快取' }
        $seen += $cold.cache
        $warm = Measure-JavaSession ($first + 1) navigation $classes[$first]
        if ($warm.cache -ne $cold.cache) { throw '沒有重用同一個服務快取' }
        $cold
        $warm
    }
    $rows += $navigation
    $summary.Cold = Get-JavaStartup @($navigation | Where-Object { $_.Index % 2 })
    $summary.Warm = Get-JavaStartup @($navigation | Where-Object { !($_.Index % 2) })
    $summary.CrossP95Ms = Get-JavaP95 $navigation.crossMs
    $summary.navigationResources = Get-JavaResources $navigation navigation
    foreach ($group in 'definition','fresh','reuse') {
        $summary[$group] = Get-JavaTiming $navigation $group
    }
}
if ($Suite -in 'All','Completion') {
    $project = Join-Path $temp '補全 專案'
    New-JavaSample $project
    $completion = foreach ($index in 0..$rounds) {
        Measure-JavaSession $index manual ''
        Measure-JavaSession $index auto ''
    }
    $items = @($completion | Where-Object Index -GT 0)
    $rows += $items
    foreach ($kind in 'manual','auto') {
        $summary["${kind}Resources"] = Get-JavaResources $items $kind
    }
    foreach ($group in $limits.Keys) {
        $summary[$group] = Get-JavaTiming $items $group
    }
}
if ($Suite -eq 'Mixed') {
    $summary.MixedWarmup = Measure-JavaSession 0 mixed 'Comparable'
    $rows = @(foreach ($index in 1..$rounds) {
        Measure-JavaSession $index mixed 'Comparable'
    })
    $summary.mixedResources = Get-JavaResources $rows mixed
    $summary.mixed = Get-JavaTiming $rows mixed
}
if ($commit -ne (Get-JavaRevision)) { throw '受測版本有變動' }
$summary.Samples = $rows
$output = $summary | ConvertTo-Json -Depth 7
[IO.File]::WriteAllText("$temp/summary.json", $output)
$output
