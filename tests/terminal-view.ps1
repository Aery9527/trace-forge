#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-terminal-view.md
[CmdletBinding()]
param(
    [string]$Runtime = (Join-Path $env:LOCALAPPDATA 'TraceForge'),
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'),
    [switch]$ToolWindow,
    [switch]$Compile
)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$lab = [IO.Directory]::CreateTempSubdirectory('TF-TerminalView-').FullName
$lab
$project = [IO.Directory]::CreateDirectory("$lab/專案 [A] 😀").FullName
$init = [IO.Directory]::CreateDirectory("$lab/init").FullName
$lib = [IO.Directory]::CreateDirectory("$lab/lisp").FullName
$emacs = Join-Path $EmacsHome 'bin/emacs.exe'
$suite = if ($ToolWindow) { 'terminal' } else { 'terminal-view' }
$source = "traceforge-$suite.el"
$units = @('actions','popup','appearance','terminal-session')
if ($ToolWindow) { $units += 'plugins','workbench','trust','trust-ui','terminal-view','editing','settings' }
foreach ($unit in $units) {
    [IO.File]::Copy("$root/lisp/traceforge-$unit.el", "$lib/traceforge-$unit.el")
}
$digest = [IO.File]::ReadAllText("$root/native/conpty.sha256").Trim()
if ($digest -cnotmatch '^[A-F0-9]{64}$') { throw '摘要格式不符' }
$helper = "native/$digest/traceforge-conpty.exe"
if ((Get-FileHash -LiteralPath "$Runtime/$helper").Hash -cne $digest) { throw '連線程式不符' }
[void][IO.Directory]::CreateDirectory("$init/native/$digest")
[void][IO.Directory]::CreateDirectory("$lab/native")
[IO.File]::Copy("$Runtime/$helper", "$init/$helper")
[IO.File]::Copy("$root/native/conpty.sha256", "$lab/native/conpty.sha256")
[IO.File]::Copy("$root/lisp/$source", "$lib/$source")
$package = 'packages/eat-0.9.4'
[void][IO.Directory]::CreateDirectory("$init/$package")
foreach ($file in 'eat.el','eat.elc','eat-pkg.el','eat-autoloads.el') {
    [IO.File]::Copy("$Runtime/$package/$file", "$init/$package/$file")
}

# 不記錄個人歷史內容。
function Get-HistoryStamp {
    foreach ($folder in 'PowerShell','WindowsPowerShell') {
        $file = [IO.FileInfo]::new("$env:APPDATA/Microsoft/$folder/PSReadLine/ConsoleHost_history.txt")
        if ($file.Exists) { "$folder $($file.Length) $($file.LastWriteTimeUtc.Ticks)" }
    }
}

# 只傳遞測試環境，避免從使用者目錄載入設定。
function New-TestEmacs {
    $info = [Diagnostics.ProcessStartInfo]::new($emacs)
    $info.WorkingDirectory = $lab
    $info.CreateNoWindow = $true
    $envs = $info.Environment
    $envs.Clear()
    foreach ($key in 'WINDIR','SystemRoot','SystemDrive','ComSpec','ProgramFiles','ProgramData',
             'PROCESSOR_ARCHITECTURE','PATHEXT','OS','USERNAME') { $envs[$key] = [Environment]::GetEnvironmentVariable($key) }
    foreach ($key in 'USERPROFILE','HOME','APPDATA','LOCALAPPDATA','TEMP','TMP') { $envs[$key] = $init }
    $envs['PATH'] = "$PSHOME;$env:SystemRoot\System32;$env:SystemRoot"
    $envs['POWERSHELL_TELEMETRY_OPTOUT'] = '1'
    $envs['POWERSHELL_UPDATECHECK'] = 'Off'
    foreach ($key in 'ROOT','FILE','NO_PLUGINS','NO_LSP') { $envs["TRACEFORGE_$key"] = '測試' }
    $envs['TRACEFORGE_SHELL'] = Join-Path $PSHOME 'pwsh.exe'
    $envs['TF_ERT_LOG'] = "$lab/view.log"
    foreach ($arg in '-Q','--init-directory',$init,'-L',$lib) { $info.ArgumentList.Add($arg) }
    return $info
}

# 專案內的全螢幕測試只接受兩個字元後還原。
$screen = @'
[Console]::Write("$([char]27)[?1049h$([char]27)[2J$([char]27)[HSCREEN-READY")
try {
    $key = [Console]::ReadKey($true)
    [Console]::Write("$([char]27)[3;8HKEY-" + $key.KeyChar)
    [void][Console]::ReadKey($true)
} finally {
    [Console]::Write("$([char]27)[?1049l")
}
'@
[IO.File]::WriteAllText("$project/screen.ps1", $screen)
$before = @(Get-HistoryStamp)
if ($Compile) {
    $compileInfo = New-TestEmacs
    $compileInfo.RedirectStandardError = $true
    foreach ($arg in '--batch','--eval','(setq byte-compile-error-on-warn t)','-f','batch-byte-compile',"$lib/$source") {
        $compileInfo.ArgumentList.Add($arg)
    }
    $compiler = [Diagnostics.Process]::Start($compileInfo)
    $log = $compiler.StandardError.ReadToEndAsync()
    if (!$compiler.WaitForExit(30000) -or !$log.Wait(2000)) { throw '編譯逾時' }
    if ($compiler.ExitCode -or ![IO.File]::Exists("$lib/${source}c")) { throw "編譯失敗 $($log.Result)" }
}
$info = New-TestEmacs
foreach ($arg in '-l',"$PSScriptRoot/$suite.el") { $info.ArgumentList.Add($arg) }
$gui = [Diagnostics.Process]::Start($info)
if (!$gui.WaitForExit(180000)) { throw "測試逾時 Emacs PID $($gui.Id)" }
if (($before -join '|') -cne (@(Get-HistoryStamp) -join '|')) { throw '個人歷史檔資訊變動' }
Get-Content -LiteralPath "$lab/view.log" -Encoding utf8
exit $gui.ExitCode
