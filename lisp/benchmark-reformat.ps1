#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-reformat.md
<#
.SYNOPSIS
在獨立 Windows Emacs 工作台量測全檔與選段格式化，另以 JDT LS 及 gopls 量測全檔。
.PARAMETER Jdk
受信任的 JDK 21 安裝目錄完整路徑。
.PARAMETER Go
受信任的 go.exe 完整路徑。
.PARAMETER Gopls
受信任的 gopls.exe 完整路徑。
#>
param(
    [Parameter(Mandatory)][string]$Jdk,
    [Parameter(Mandatory)][string]$Go,
    [Parameter(Mandatory)][string]$Gopls
)

$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$tools = "$env:LOCALAPPDATA/TraceForge"
$emacs = "$tools/emacs-31.1/bin/emacs.exe"
$limit = 150
$lab = [IO.Directory]::CreateTempSubdirectory('TF-Reformat-').FullName
"量測目錄 $lab"

# 量測腳本本身可尚未提交，受測的產品則須與版本一致。
function Get-ReformatRevision {
    $commit = git -C $root rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得版本' }
    $changes = git -C $root status --porcelain --untracked-files=all -- 'lisp/traceforge-*.el' `
        scripts/bootstrap.el scripts/check-edit-paths.ps1 scripts/check-go-workspace.ps1 scripts/check-java-workspace.ps1 `
        scripts/workspace-paths.ps1 native/traceforge-shift.el
    if ($LASTEXITCODE -or $changes) { throw "產品程式與版本不符 $changes" }
    return $commit
}

# 每個程序使用獨立設定與一份兩千行的文件。
function New-ReformatProject([string]$Directory, [string]$Case) {
    $project = [IO.Directory]::CreateDirectory("$Directory/sample").FullName
    $userDir = [IO.Directory]::CreateDirectory("$Directory/profile/TraceForge").FullName
    [void][IO.Directory]::CreateDirectory("$Directory/tmp")
    if ($Case -eq 'go') {
        [void][IO.Directory]::CreateDirectory("$userDir/packages")
        Copy-Item -LiteralPath "$tools/packages/go-mode-1.6.0" -Destination "$userDir/packages" -Recurse
        [IO.File]::WriteAllText("$project/go.mod", "module example.invalid/format`n`ngo 1.23`n")
        $lines = @('package main', '', 'func main() {') + (@('println(1)') * 1996) + '}'
        [IO.File]::WriteAllText("$project/main.go", ($lines -join "`n") + "`n")
    } else {
        $lines = 1..2000 | ForEach-Object { "int f$_;" }
        if ($Case -eq 'java') {
            [void][IO.Directory]::CreateDirectory("$userDir/tools")
            Copy-Item -LiteralPath "$tools/tools/jdtls-1.61.0" -Destination "$userDir/tools" -Recurse
            $lines[0] = 'public class Main {'
            $lines[-1] = '}'
        }
        [IO.File]::WriteAllText("$project/Main.java", ($lines -join "`n") + "`n")
    }
    $trust = @(1, @(,@(($project.Replace('\','/') + '/'), 'trusted')))
    [IO.File]::WriteAllText("$userDir/trust.json", (ConvertTo-Json -InputObject $trust -Depth 5 -Compress))
    return $project
}

# 以安裝端的初始化檔載入核心，使用獨立的設定、工具快取與測試專案。
function Invoke-ReformatSample([string]$Directory, [string]$Case) {
    $project = New-ReformatProject $Directory $Case
    $name = if ($Case -eq 'go') { 'main.go' } else { 'Main.java' }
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
    $vars['PATH'] = "$Jdk/bin;$env:WINDIR/System32"
    $vars['JAVA_HOME'] = $Jdk.Replace('\','/')
    $vars['TRACEFORGE_JAVA_HOME'] = $vars['JAVA_HOME']
    $vars['TRACEFORGE_SHELL'] = "$PSHOME/pwsh.exe"
    $vars['TRACEFORGE_ROOT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($project))
    $vars['TRACEFORGE_FILE'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$project/$name"))
    $vars['TRACEFORGE_NO_PLUGINS'] = '1'
    $vars['TRACEFORGE_NO_LSP'] = if ($Case -ne 'mock') { '0' } else { '1' }
    $vars['TRACEFORGE_GO'] = $Go
    $vars['TRACEFORGE_GOPLS'] = $Gopls
    $vars['TF_FORMAT_CASE'] = $Case
    $vars['TF_FORMAT_LAB'] = $Directory.Replace('\','/')
    foreach ($arg in '-Q', '--init-directory', "$Directory/profile/TraceForge",
             '-l', "$PSScriptRoot/benchmark-reformat.el", '-l', "$root/scripts/bootstrap.el") {
        $info.ArgumentList.Add($arg)
    }
    $proc = [Diagnostics.Process]::Start($info)
    if (!$proc.WaitForExit(360000)) { throw "逾時，請檢查專用行程 $($proc.Id) 與 $Directory" }
    try {
        $result = Get-Content -LiteralPath "$Directory/samples.json" -Raw | ConvertFrom-Json
    } catch {
        return [pscustomobject]@{ error = $_.Exception.Message; rows = @() }
    }
    $expected = if ($Case -ne 'mock') { 1 } else { 10 }
    if ($proc.ExitCode -or $result.error -or $result.rows.Count -ne $expected) {
        if (!$result.error) { $result.error = "程序結束碼 $($proc.ExitCode)，預期 $expected 輪" }
    }
    return $result
}

# 用單次區間原值判定，保留等待與復原的紀錄但不設上限。
foreach ($file in "$Jdk/bin/java.exe", $Go, $Gopls) {
    if (![IO.Path]::IsPathFullyQualified($file) -or ![IO.File]::Exists($file)) { throw "請提供工具完整路徑 $file" }
}
$revision = Get-ReformatRevision
$report = [ordered]@{ Revision = $revision; LimitMs = $limit; Passed = $true; Cases = @() }
foreach ($name in 'mock1','mock2','mock3','mock4','mock5','go','java') {
    $kind = if ($name.StartsWith('mock')) { 'mock' } else { $name }
    $sample = Invoke-ReformatSample "$lab/$name" $kind
    if ((Get-ReformatRevision) -ne $revision) { throw '量測期間受測版本變動' }
    $report.Cases += [ordered]@{ Name = $name; Rows = $sample.rows; Paths = $sample.paths; Error = $sample.error }
    if ($sample.error) { $report.Passed = $false }
    foreach ($row in $sample.rows) {
        foreach ($event in $row.samples) {
            if ($event.name -in 'request','apply','filter','sync' -and $event.ms -gt $limit) {
                $report.Passed = $false
            }
        }
    }
    "已完成 $name"
}
$path = "$lab/report.json"
[IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $report -Depth 9))
"報告 $path"
if (!$report.Passed) { throw "格式化驗證失敗或同步區間超過 $limit 毫秒" }
