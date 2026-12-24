#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-problems.md
<#
.SYNOPSIS
以 Windows 原生 GUI 量測含五百筆 Flymake 診斷的問題清單。
.PARAMETER EmacsHome
含 bin/emacs.exe 的安裝目錄。
#>
param([string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'))
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$emacs = [IO.Path]::GetFullPath("$EmacsHome/bin/emacs.exe", $PWD.ProviderPath)
$probe = Join-Path $PSScriptRoot 'benchmark-problems.el'
$limits = [ordered]@{ open=150; update=50; switch=50; down=50; up=50; pageDown=50; pageUp=50 }

# 受測產品和量測程式都須已提交。
function Get-ProblemsRevision {
    $rev = git -C $repo rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得受測版本' }
    $changes = git -C $repo status --porcelain --untracked-files=all -- scripts/bootstrap.el `
        'lisp/traceforge-*.el' native/traceforge-shift.el lisp/benchmark-problems.*
    if ($LASTEXITCODE -or $changes) { throw "受測程式已修改或版本不明 $changes" }
    return $rev
}

# 每個行程共用同一個隔離的編譯快取和安全預覽專案。
function Initialize-ProblemsProject {
    [void][IO.Directory]::CreateDirectory($project)
    [void][IO.Directory]::CreateDirectory($state)
    foreach ($name in 'main.txt','peer.txt') {
        [IO.File]::WriteAllText("$project/$name", ("aa`n" * 500))
    }
    $record = @(1, @(,@(($project.Replace('\','/') + '/'), 'preview')))
    [IO.File]::WriteAllText("$state/trust.json", (ConvertTo-Json -InputObject $record -Depth 4 -Compress))
}

# 使用正式初始化介面，停用語言服務與外掛。
function Start-ProblemsSession {
    $info = [Diagnostics.ProcessStartInfo]::new($emacs)
    $info.WorkingDirectory = $repo
    $info.CreateNoWindow = $true
    $info.UseShellExecute = $false
    $info.Environment['HOME'] = $state
    $info.Environment['LOCALAPPDATA'] = $temp
    $info.Environment['TRACEFORGE_ROOT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($project))
    $info.Environment['TRACEFORGE_FILE'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$project/main.txt"))
    $info.Environment['TRACEFORGE_SHELL'] = Join-Path $PSHOME 'pwsh.exe'
    $info.Environment['TRACEFORGE_NO_PLUGINS'] = '1'
    $info.Environment['TRACEFORGE_NO_LSP'] = '1'
    foreach ($arg in @('-Q','--init-directory',$state,'--load',"$repo/scripts/bootstrap.el",'--load',$probe)) {
        $info.ArgumentList.Add($arg)
    }
    return [Diagnostics.Process]::Start($info)
}

# 驗證每次都有完整的獨立觀測值。
function Measure-ProblemsSession([int]$Index) {
    $report = "$state/report.json"
    if ([IO.File]::Exists($report)) { throw "發現前次報告 $report" }
    $session = Start-ProblemsSession
    try {
        if (!$session.WaitForExit(45000)) { throw "工作台逾時，PID $($session.Id)" }
        if ($session.ExitCode) { throw "工作台未正常結束 $Index" }
    } finally {
        $session.Dispose()
    }
    $sample = [IO.File]::ReadAllText($report) | ConvertFrom-Json
    [IO.File]::Move($report, "$temp/$Index.json")
    if ($sample.failure) { throw "量測失敗 $Index $($sample.failure)" }
    if (!$sample.version) { throw '未取得 Emacs 版本' }
    foreach ($field in $limits.Keys) {
        $value = $sample.$field
        if ($value -isnot [ValueType] -or $value -is [bool] -or ![double]::IsFinite($value) -or $value -le 0) {
            throw "量測資料錯誤 $Index $field"
        }
    }
    return $sample
}

$commit = Get-ProblemsRevision
$temp = Join-Path $env:LOCALAPPDATA "TraceForge/benchmark/problems-$([guid]::NewGuid())"
if (Test-Path -LiteralPath $temp) { throw '量測目錄已存在' }
$state = Join-Path $temp 'TraceForge'
$project = Join-Path $temp '測試 專案'
Initialize-ProblemsProject
$warm = Measure-ProblemsSession 0
$rows = foreach ($index in 1..20) { Measure-ProblemsSession $index }
if ($commit -ne (Get-ProblemsRevision)) { throw '受測版本有變動' }
if ($rows.Count -ne 20 -or ($rows.version -cne $warm.version)) { throw '樣本數或版本不符' }
$summary = [ordered]@{ Commit=$commit; Emacs=$warm.version; Workspace=$temp; Samples=$rows }
foreach ($field in $limits.Keys) {
    $times = $rows.$field | Sort-Object
    $summary[$field] = [ordered]@{
        P95Ms=$times[18]
        MaxMs=$times[-1]
        LimitMs=$limits[$field]
        Passed=($times[18] -le $limits[$field])
    }
}
$summary | ConvertTo-Json -Depth 5
