#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-launch.md
<#
.SYNOPSIS
量測三種設定各 20 次 Windows GUI 啟動，逐次檢查工作台並輸出統計。
.PARAMETER EmacsHome
含 bin/emacs.exe 的安裝目錄。
.PARAMETER FreshCache
每次啟動前移開量測副本的位元組碼快取，量測首次編譯。
#>
param([string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'), [switch]$FreshCache)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'install-go-mode.ps1')
$repo = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$EmacsHome = [IO.Path]::GetFullPath($EmacsHome, $PWD.ProviderPath)

# 拒絕用與受測版本不符的原始碼量測。
function Get-LaunchRevision {
    $rev = git -C $repo rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得受測版本' }
    $changes = git -C $repo status --porcelain --untracked-files=all -- scripts/start.ps1 scripts/bootstrap.el native/traceforge-shift.el 'lisp/*.el'
    if ($LASTEXITCODE -or $changes) { throw "受測版本不明或程式已修改 $changes" }
    return $rev
}

# 以十組個人鍵位與另一套配色驗證設定載入成本。
function New-LaunchPreferences {
    $edits = @(
        @('EditorDuplicate', 'C-k C-d'),
        @('EditorDeleteLine', 'C-k C-y'),
        @('EditorJoinLines', 'C-k C-j'),
        @('EditorStartNewLine', 'C-k C-n'),
        @('EditorStartNewLineBefore', 'C-k C-p')
    )
    $copies = foreach ($index in 1..10) { ,@("Profile $index", @(), $edits) }
    return @{
        version=1
        appearance=@{theme='Islands Light'; scheme='Light'; font='Consolas'; size=10}
        keymap=@('Profile 10', $copies)
    } | ConvertTo-Json -Compress -Depth 15
}

# 以相同個人設定加上一個有動作、欄位和入口的本機外掛。
function Initialize-LaunchPlugin {
    $dir = [IO.Directory]::CreateDirectory("$temp/plugin/TraceForge/plugins").FullName
    $path = Join-Path $dir 'probe.el'
    [IO.File]::WriteAllText($path, @'
;;; probe.el --- 暖啟動範例
;; Version: 1.0
;;; Code:
(defun tf-benchmark-output ()
  "顯示量測用的工具窗。"
  (interactive)
  (traceforge-workbench-toggle-tool "Output" (get-buffer-create "*Output*")))
(traceforge-plugins-register
 '(:actions (("Probe.Output" tf-benchmark-output (:keys ("C-k C-h"))))
   :menu (("Show Output" "Probe.Output"))
   :tools (("Output" right "Probe.Output"))
   :fields (("title" string "Default"))))
;;; probe.el ends here
'@)
    $hash = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    $data = New-LaunchPreferences | ConvertFrom-Json -AsHashtable
    $data.version = 2
    $data.plugins = @(,@('probe', $hash, @(,@('title', '測試'))))
    [IO.File]::WriteAllText("$temp/plugin/TraceForge/settings.json", ($data | ConvertTo-Json -Depth 15 -Compress))
}

# 每種設定均使用已安裝的指定版本，無需下載。
function Copy-BenchmarkGoMode([string]$Group) {
    $source = Join-Path $env:LOCALAPPDATA 'TraceForge/packages/go-mode-1.6.0'
    Assert-GoModeFiles $source
    $dest = [IO.Directory]::CreateDirectory("$temp/$Group/TraceForge/packages/go-mode-1.6.0").FullName
    foreach ($name in 'go-mode.el','go-mode-autoloads.el','go-mode-pkg.el','go-mode.elc') {
        Copy-Item -LiteralPath "$source/$name" -Destination $dest
    }
}

# 只在獨立副本附加探針，不更動真實的啟動器及個人設定。
function Initialize-LaunchBenchmark {
    foreach ($dir in @('project', 'scripts', 'lisp', 'native', 'default/TraceForge', 'custom/TraceForge')) {
        [void][IO.Directory]::CreateDirectory("$temp/$dir")
    }
    [IO.File]::WriteAllText($sample, "TraceForge`n")
    [IO.File]::WriteAllText("$temp/custom/TraceForge/settings.json", (New-LaunchPreferences))
    Initialize-LaunchPlugin
    foreach ($group in 'default','custom','plugin') {
        Copy-BenchmarkGoMode $group
        $previewRoot = [IO.Path]::GetFullPath("$temp/project").Replace('\','/').TrimEnd('/') + '/'
        $record = @(1, @(,@($previewRoot, 'preview')))
        [IO.File]::WriteAllText("$temp/$group/TraceForge/trust.json", (ConvertTo-Json -InputObject $record -Depth 4 -Compress))
    }
    Copy-Item -LiteralPath "$repo/native/traceforge-shift.el" -Destination "$temp/native"
    Copy-Item -LiteralPath "$PSScriptRoot/start.ps1" -Destination "$temp/scripts"
    Get-ChildItem -LiteralPath "$repo/lisp" -File -Filter '*.el' | Copy-Item -Destination "$temp/lisp"
    $bootstrap = [IO.File]::ReadAllText("$PSScriptRoot/bootstrap.el")
    $probe = [IO.File]::ReadAllText("$PSScriptRoot/benchmark-launch.el")
    [IO.File]::WriteAllText("$temp/scripts/bootstrap.el", $bootstrap + "`n" + $probe)
}

# 每次使用新行程，各組有獨立的快取及使用者目錄。
function New-LaunchProcessInfo([string]$Group, [string]$Report) {
    $info = [Diagnostics.ProcessStartInfo]::new("$PSHOME/pwsh.exe")
    $info.WorkingDirectory = "$temp/project"
    $info.CreateNoWindow = $true
    $info.UseShellExecute = $false
    $info.Environment['LOCALAPPDATA'] = Join-Path $temp $Group
    $info.Environment['HOME'] = Join-Path $temp $Group
    $info.Environment['TF_BENCH'] = $Report
    foreach ($arg in @('-NoProfile', '-File', "$temp/scripts/start.ps1", '-Project', "$temp/project",
                       '-File', 'sample.txt', '-EmacsHome', $EmacsHome)) {
        $info.ArgumentList.Add($arg)
    }
    return $info
}

# 初始檔案、介面、快捷鍵或設定不符時整輪失敗。
function Assert-LaunchView($View, [string]$Group) {
    if (!$View.preview -or !$View.terminal -or !$View.run -or !$View.git -or $View.core.Count -ne 26) { throw "未載入全部核心或安全預覽 $Group" }
    if (!$View.go) { throw "Go 模式登記或語言服務載入狀態不符 $Group" }
    if ($View.problems -or [bool]$View.plugin -ne ($Group -eq 'plugin')) {
        throw "外掛狀態不符 $Group $View"
    }
    if ($View.gui -ne 'w32' -or $View.windows -ne 4 -or !$View.settings -or $View.issue -or
        !$View.file -or [IO.Path]::GetFullPath($View.file) -ne $sample) {
        throw "工作區初始化錯誤 $View"
    }
    if ($Group -eq 'default') {
        if ($View.profile -cne 'IDEA · Windows copy' -or $View.copies -ne 0 -or
            $View.style.theme -cne 'Islands Dark' -or $View.style.scheme -cne 'Darcula-Aery') {
            throw "預設值不符 $View"
        }
    } elseif ($View.profile -cne 'Profile 10' -or $View.copies -ne 10 -or !$View.chord -or
              $View.style.theme -cne 'Islands Light' -or $View.style.scheme -cne 'Light' -or
              $View.style.font -cne 'Consolas' -or $View.style.size -ne 10) {
        throw "個人設定不符 $View"
    }
}

. (Join-Path $PSScriptRoot 'read-launch-report.ps1')

# 量測副本應僅有一個完整的鍵目錄，不留編譯暫存。
function Get-LaunchCacheStamp([string]$Cache) {
    $entries = @(Get-ChildItem -LiteralPath $Cache -Force)
    if ($entries.Count -ne 1 -or !$entries[0].PSIsContainer -or $entries[0].Name -cnotmatch '^[a-f0-9]{64}$') {
        throw "快取目錄不完整 $Cache"
    }
    $key = $entries[0].FullName
    $path = Join-Path $key 'receipt'
    $receipt = [IO.File]::ReadAllText($path)
    if ($receipt -cnotmatch '^[a-f0-9]{64}$') { throw "摘要檔不符 $path" }
    return @{ Key=$key; Receipt=$receipt; Time=[IO.File]::GetLastWriteTimeUtc($path) }
}

# 只移開本輪建立的量測快取，計時不含移動與核對。
function Get-LaunchCacheBefore([string]$Cache, [bool]$Warmup) {
    if (!$Warmup -and !$FreshCache) { return Get-LaunchCacheStamp $Cache }
    if ($FreshCache -and !$Warmup) {
        $path = [IO.Path]::GetFullPath($Cache)
        $base = [IO.Path]::TrimEndingDirectorySeparator($temp) + '\'
        if (!$path.StartsWith($base, 'OrdinalIgnoreCase')) { throw "量測目錄不符 $path" }
        [IO.Directory]::Move($path, (Join-Path $temp ([guid]::NewGuid().ToString())))
    }
    if (Test-Path -LiteralPath $Cache) { throw "非空快取 $Cache" }
}

# 核對完整清單是否來自同一鍵，重用時不得重寫摘要。
function Assert-LaunchCache([string]$Cache, $Before, $Files) {
    $after = Get-LaunchCacheStamp $Cache
    if ($Before -and ($after.Key -ne $Before.Key -or $after.Receipt -cne $Before.Receipt -or
        $after.Time -ne $Before.Time)) { throw "快取曾變更 $Cache" }
    $compiled = @(Get-ChildItem -LiteralPath $after.Key -File -Filter '*.elc')
    $extra = 'traceforge-test-go-events.elc','traceforge-tests.elc','traceforge-git-query.elc',
             'traceforge-git-marks.elc','traceforge-git-content.elc','traceforge-git-command.elc','traceforge-git-submit.elc'
    if (!$Files -or $compiled.Count -ne ($Files.Count + $extra.Count)) { throw "位元組碼數量不符 $Cache" }
    foreach ($name in $extra) {
        if ($name -cnotin $compiled.Name) { throw "缺少核心以外的位元組碼 $name" }
    }
    foreach ($file in $Files) {
        if ([IO.Path]::GetFullPath($file) -notin $compiled.FullName) { throw "位元組碼來源不符 $file" }
    }
}

# 以報告原子改名為就緒訊號，取樣記憶體後才讓 Emacs 自行離開。
function Measure-LaunchSample([string]$Group, [bool]$Warmup = $false) {
    $cache = Join-Path $temp "$Group/TraceForge/cache/byte-code"
    $before = Get-LaunchCacheBefore $cache $Warmup
    $report = Join-Path $temp ([guid]::NewGuid().ToString() + '.json')
    $info = New-LaunchProcessInfo $Group $report
    $session = $null
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $launcher = [Diagnostics.Process]::Start($info)
    try {
        while (![IO.File]::Exists($report)) {
            if ($timer.Elapsed.TotalSeconds -gt 25) { throw "等待 GUI 逾時 $report" }
            if ($launcher.HasExited -and $launcher.ExitCode) { throw "啟動器失敗 $($launcher.ExitCode)" }
            [Threading.Thread]::Sleep(2)
        }
        $ready = $timer.Elapsed.TotalMilliseconds
        $view = Read-LaunchReport $report | ConvertFrom-Json
        $session = [Diagnostics.Process]::GetProcessById($view.pid)
        $peak = $session.PeakWorkingSet64
        [IO.File]::WriteAllText("$report.ack", '')
        if (!$launcher.WaitForExit(5000) -or $launcher.ExitCode) { throw '啟動器未正常退出' }
        if (!$session.WaitForExit(5000) -or $session.ExitCode) { throw 'Emacs 未正常退出' }
        $timer.Stop()
        Assert-LaunchView $view $Group
        Assert-LaunchCache $cache $before $view.core
        return [pscustomobject]@{Group=$Group; ReadyMs=$ready; CycleMs=$timer.Elapsed.TotalMilliseconds; PeakBytes=$peak}
    } finally {
        $launcher.Dispose()
        if ($session) { $session.Dispose() }
    }
}

# 每組固定二十筆，P95 依最接近的上界順位取第十九筆。
function Get-LaunchSummary($Samples) {
    $times = $Samples.ReadyMs | Sort-Object
    $peak = ($Samples.PeakBytes | Measure-Object -Maximum).Maximum
    $cycle = ($Samples.CycleMs | Measure-Object -Sum).Sum
    if ($times.Count -ne 20 -or !$peak -or !$cycle) { throw '量測資料不完整' }
    $rate = 60000 * $times.Count / $cycle
    return [ordered]@{
        MedianMs=($times[9] + $times[10])/2
        P95Ms=$times[18]
        MaxMs=$times[-1]
        PerMinute=$rate
        PeakMiB=$peak / 1MB
        Passed=($times[18] -le 3000 -and ($FreshCache -or $rate -ge 20) -and $peak -le 400MB)
    }
}

$commit = Get-LaunchRevision
$temp = [IO.Directory]::CreateTempSubdirectory('TraceForge-benchmark-').FullName
$sample = Join-Path $temp 'project/sample.txt'
Initialize-LaunchBenchmark
$groups = @('default', 'custom', 'plugin')
foreach ($group in $groups) { $null = Measure-LaunchSample $group $true }
$all = foreach ($index in 1..20) {
    foreach ($group in $groups) { Measure-LaunchSample $group }
}
if ($commit -ne (Get-LaunchRevision)) { throw '受測版本有變動' }
$summary = [ordered]@{Commit=$commit; Mode=($FreshCache ? 'first-build' : 'cached'); Samples=$all}
foreach ($group in $groups) {
    $summary[$group] = Get-LaunchSummary ($all | Where-Object Group -EQ $group)
}
$summary | ConvertTo-Json -Depth 6

if ([IO.Path]::GetDirectoryName($temp) -ne [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath())) {
    throw "暫存目錄不符 $temp"
}
Remove-Item -LiteralPath $temp -Recurse -Force
