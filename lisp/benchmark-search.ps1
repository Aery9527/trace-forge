#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-search.md
<#
.SYNOPSIS
在原生工作台中量測五萬個檔案或一萬個符號的查詢。
.PARAMETER Scope
選擇 Files、All 或 Symbols 分頁，每次執行只量測一個分頁。
.PARAMETER KeepProject
保留本次建立的測試目錄，用於同一專案的手動桌面操作。
.PARAMETER EmacsHome
含 bin/emacs.exe 的 Windows 版 GNU Emacs 安裝目錄。
#>
param(
    [switch]$KeepProject,
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'),
    [ValidateSet('Files', 'All', 'Symbols')][string]$Scope = 'Files'
)
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$EmacsHome = [IO.Path]::GetFullPath($EmacsHome, $PWD.ProviderPath)
$groups = @(switch ($Scope) {
    'Files' { 'u', 'unit-49999', 'zzzzz' }
    'All' { 'u' }
    'Symbols' { 'Item' }
})

# 僅量測已提交的工作台與導覽程式。
function Get-SearchRevision {
    $rev = git -C $repo rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得受測版本' }
    $changes = git -C $repo status --porcelain --untracked-files=all -- scripts/bootstrap.el 'lisp/traceforge-*.el'
    if ($LASTEXITCODE -or $changes) { throw "受測版本不明或程式已修改 $changes" }
    return $rev
}

# 以固定寬度目錄與檔名建立可核對完整數量和排序的專案。
function New-SearchProject([string]$Root) {
    $perDirectory = 500
    for ($index = 0; $index -lt 100; $index++) {
        $folder = [IO.Directory]::CreateDirectory(('{0}/dir-{1:D2}' -f $Root, $index)).FullName
        for ($offset = 0; $offset -lt $perDirectory; $offset++) {
            $path = '{0}/unit-{1:D5}.txt' -f $folder, ($index * $perDirectory + $offset)
            [IO.File]::WriteAllText($path, '')
        }
    }
    return Join-Path $Root 'dir-00/unit-00000.txt'
}

# 每份文件恰好 2,000 行，名稱跨檔唯一，每檔 200 個可搜尋的定義。
function New-SymbolProject([string]$Root) {
    for ($index = 0; $index -lt 25; $index++) {
        $javaName = 'ItemJ{0:D2}' -f $index
        $pythonName = 'ItemP{0:D2}' -f $index
        $java = [string[]]::new(2000)
        $python = [string[]]::new(2000)
        $java[0] = "public class $javaName {"
        for ($number = 1; $number -lt 200; $number++) {
            $java[$number * 10] = '    public int {0}m{1:D3}() {{ return 1; }}' -f $javaName, $number
        }
        $java[-1] = '}'
        for ($number = 0; $number -lt 100; $number++) {
            $line = $number * 20
            $python[$line] = 'class {0}c{1:D3}:' -f $pythonName, $number
            $python[$line + 1] = '    def {0}f{1:D3}(self):' -f $pythonName, $number
            $python[$line + 2] = '        pass'
        }
        [IO.File]::WriteAllLines((Join-Path $Root "$javaName.java"), $java)
        [IO.File]::WriteAllLines((Join-Path $Root "$pythonName.py"), $python)
    }
    return Join-Path $Root 'ItemJ00.java'
}

# 使用隔離的設定與原始碼載入順序，不使用舊的編譯檔或個人外掛。
function New-SearchProcessInfo([string]$Root, [string]$File) {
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
    $info.Environment['TF_NAV_SCOPE'] = $Scope
    foreach ($arg in @('-Q', '--init-directory', $runtime, '--load', "$repo/scripts/bootstrap.el",
                       '--load', "$PSScriptRoot/benchmark-search.el")) {
        $info.ArgumentList.Add($arg)
    }
    return $info
}

# 讓受測行程留在原生桌面直到讀取尖峰工作集，退出後才讀取報告。
function Measure-SearchSession($Info) {
    $report = Join-Path $runtime 'search.json'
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
        if (!$peak -or $view.samples.Count -ne 20 * $groups.Count -or $view.warmup.Count -ne $groups.Count) {
            throw '量測資料不完整'
        }
        $result = [ordered]@{Commit=$commit; PeakMiB=$peak / 1MB; Samples=$view.samples; Project=$(if ($KeepProject) { $project })}
        if ($Scope -ne 'Files') { $result.Warmup = $view.warmup }
        return $result
    } finally {
        $session.Dispose()
    }
}

# 二十次的 P95 為第十九筆，吞吐量另包含開啟、兩次查詢、結果核對與關閉。
function Get-SearchSummary($Samples) {
    if ($Samples.Count -ne 20) { throw '情境樣本數錯誤' }
    $popup = $Samples.popupMs | Sort-Object
    $first = $Samples.firstMs | Sort-Object
    $repeat = $Samples.repeatMs | Sort-Object
    $rate = 60000 * $Samples.Count / ($Samples.cycleMs | Measure-Object -Sum).Sum
    $responseLimit = 150
    $firstLimit = if ($Scope -eq 'Symbols') { 1000 } else { 2000 }
    $p95 = 18
    return [ordered]@{
        PopupP95Ms=$popup[$p95]
        PopupMaxMs=$popup[-1]
        FirstP95Ms=$first[$p95]
        FirstMaxMs=$first[-1]
        RepeatP95Ms=$repeat[$p95]
        RepeatMaxMs=$repeat[-1]
        PerMinute=$rate
        Passed=($popup[$p95] -le $responseLimit -and $first[$p95] -le $firstLimit -and
                $repeat[$p95] -le $responseLimit -and $rate -ge 30 -and $summary.PeakMiB -le 400)
    }
}

$commit = Get-SearchRevision
$temp = [IO.Directory]::CreateTempSubdirectory('TraceForge-search-').FullName
$runtime = [IO.Directory]::CreateDirectory("$temp/runtime").FullName
$project = [IO.Directory]::CreateDirectory("$temp/project").FullName
$sample = if ($Scope -eq 'Symbols') { New-SymbolProject $project } else { New-SearchProject $project }
$summary = Measure-SearchSession (New-SearchProcessInfo $project $sample)
if ($commit -ne (Get-SearchRevision)) { throw '受測版本有變動' }
foreach ($group in $groups) {
    $summary[$group] = Get-SearchSummary ($summary.Samples | Where-Object group -EQ $group)
}
$summary | ConvertTo-Json -Depth 6

if ($KeepProject) { return }
if ([IO.Path]::GetDirectoryName($temp) -ne [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath())) {
    throw "暫存目錄不符 $temp"
}
Remove-Item -LiteralPath $temp -Recurse -Force
