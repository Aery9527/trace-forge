#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-rename.md
<#
.SYNOPSIS
在五個獨立的 Windows Emacs 工作台量測 32 檔 Go 符號重新命名。
.PARAMETER Go
受信任的 go.exe 完整路徑。
.PARAMETER Gopls
受信任的 gopls.exe 完整路徑。
#>
param(
    [Parameter(Mandatory)][string]$Go,
    [Parameter(Mandatory)][string]$Gopls
)

$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$tools = "$env:LOCALAPPDATA/TraceForge"
$emacs = "$tools/emacs-31.1/bin/emacs.exe"
$limit = 150
$lab = [IO.Directory]::CreateTempSubdirectory('TF-Rename-').FullName
"量測目錄 $lab"

# 量測腳本本身可尚未提交，受測的產品則須與版本一致。
function Get-RenameRevision {
    $commit = git -C $root rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得版本' }
    $changes = git -C $root status --porcelain --untracked-files=all -- 'lisp/traceforge-*.el' `
        scripts/bootstrap.el scripts/check-edit-paths.ps1 scripts/check-go-workspace.ps1 `
        scripts/workspace-paths.ps1 native/traceforge-shift.el
    if ($LASTEXITCODE -or $changes) { throw "產品程式與版本不符 $changes" }
    return $commit
}

# 每份 300 行、三處修改，第一份同時含宣告與呼叫。
function New-RenameProject([string]$Directory) {
    $project = [IO.Directory]::CreateDirectory("$Directory/sample").FullName
    $userDir = [IO.Directory]::CreateDirectory("$Directory/profile/TraceForge").FullName
    [void][IO.Directory]::CreateDirectory("$Directory/tmp")
    [void][IO.Directory]::CreateDirectory("$userDir/packages")
    Copy-Item -LiteralPath "$tools/packages/go-mode-1.6.0" -Destination "$userDir/packages" -Recurse
    [IO.File]::WriteAllLines("$project/go.mod", @('module example.invalid/rename', '', 'go 1.23'))
    foreach ($n in 0..31) {
        $first = if ($n) { "func part$n() int { return Greet() }" } else { 'func Greet() int { return 42 }' }
        $lines = @('package sample', '', $first)
        $lines += 4..298 | ForEach-Object { "// sample $n line $_" }
        $lines += "func next$n() int { return Greet() }", "func last$n() int { return Greet() }"
        [IO.File]::WriteAllText(("$project/file{0:D2}.go" -f $n), ($lines -join "`n") + "`n")
    }
    $trust = @(1, @(,@(($project.Replace('\','/') + '/'), 'trusted')))
    [IO.File]::WriteAllText("$userDir/trust.json", (ConvertTo-Json -InputObject $trust -Depth 5 -Compress))
    return $project
}

# 以安裝端的初始化檔載入核心，使用獨立的設定、工具快取與測試專案。
function Invoke-RenameSample([string]$Directory) {
    $project = New-RenameProject $Directory
    $info = [Diagnostics.ProcessStartInfo]::new($emacs)
    $info.CreateNoWindow = $true
    $info.WorkingDirectory = "$root/scripts"
    $vars = $info.Environment
    $vars.Clear()
    foreach ($key in 'SystemRoot', 'WINDIR', 'SystemDrive', 'ComSpec') {
        $vars[$key] = [Environment]::GetEnvironmentVariable($key)
    }
    foreach ($key in 'HOME', 'USERPROFILE', 'APPDATA', 'LOCALAPPDATA') { $vars[$key] = "$Directory/profile" }
    foreach ($key in 'TMP', 'TEMP') { $vars[$key] = "$Directory/tmp" }
    $vars['PATH'] = "$([IO.Path]::GetDirectoryName($Go));$env:WINDIR/System32"
    $vars['TRACEFORGE_GO'] = $Go
    $vars['TRACEFORGE_GOPLS'] = $Gopls
    $vars['TRACEFORGE_SHELL'] = "$PSHOME/pwsh.exe"
    $vars['TRACEFORGE_ROOT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($project))
    $vars['TRACEFORGE_FILE'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$project/file00.go"))
    $vars['TRACEFORGE_NO_PLUGINS'] = '1'
    $vars['TRACEFORGE_NO_LSP'] = '0'
    $vars['TF_RENAME_LAB'] = $Directory.Replace('\','/')
    foreach ($arg in '-Q', '--init-directory', "$Directory/profile/TraceForge",
             '-l', "$PSScriptRoot/benchmark-rename.el", '-l', "$root/scripts/bootstrap.el") {
        $info.ArgumentList.Add($arg)
    }
    $proc = [Diagnostics.Process]::Start($info)
    if (!$proc.WaitForExit(360000)) { throw "逾時，請檢查專用行程 $($proc.Id) 與 $Directory" }
    $result = Get-Content -LiteralPath "$Directory/samples.json" -Raw | ConvertFrom-Json
    if ($proc.ExitCode -or $result.error -or $result.rows.Count -ne 5) {
        throw "量測失敗 $($result.error) $Directory"
    }
    return $result.rows
}

# 每輪各階段取最大值，再分別統計冷、熱樣本，百分位取最接近的上順位。
function Get-RenameStats([array]$Rows) {
    $stats = [ordered]@{}
    foreach ($key in $Rows[0].maxima.PSObject.Properties.Name) {
        $values = @($Rows | ForEach-Object { $_.maxima.$key } | Sort-Object)
        $stats[$key] = [ordered]@{
            P95 = $values[[Math]::Ceiling(0.95 * $values.Count) - 1]
            Max = $values[-1]
        }
    }
    return $stats
}

foreach ($exe in $Go, $Gopls) {
    if (![IO.Path]::IsPathFullyQualified($exe) -or ![IO.File]::Exists($exe)) { throw "請指定完整路徑 $exe" }
}
$revision = Get-RenameRevision
$cold = @()
$warm = @()
foreach ($n in 1..5) {
    $rows = @(Invoke-RenameSample "$lab/$n")
    if ((Get-RenameRevision) -ne $revision) { throw '量測期間受測版本變動' }
    $cold += $rows[0]
    $warm += $rows[1..4]
    "第 $n 組完成，最大停頓 $((($rows | ForEach-Object { $_.maxima.pause }) | Measure-Object -Maximum).Maximum) 毫秒"
}
$report = [ordered]@{
    Commit = $revision
    Limit = $limit
    Cold = Get-RenameStats $cold
    Warm = Get-RenameStats $warm
}
$report.Passed = $report.Cold.pause.Max -le $limit -and $report.Warm.pause.Max -le $limit
$json = ConvertTo-Json -InputObject $report -Depth 6
[IO.File]::WriteAllText("$lab/report.json", $json)
$json
if (!$report.Passed) { throw '單次停頓超過上限' }
