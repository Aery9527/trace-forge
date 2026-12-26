#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-git-content.md
# 另供 lisp/sd-leaf-git-command.md 的測試和量測共用隔離環境。
[CmdletBinding()]
param(
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'),
    [switch]$Compile,
    [switch]$Benchmark,
    [ValidateSet('git-content','git-command')]
    [string]$Unit = 'git-content'
)

$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$lab = [IO.Directory]::CreateTempSubdirectory('TF-GitContent-').FullName
$lib = [IO.Directory]::CreateDirectory("$lab/lib").FullName
$init = [IO.Directory]::CreateDirectory("$lab/init").FullName
$lab
Get-ChildItem -LiteralPath "$root/lisp" -File -Filter 'traceforge-*.el' | ForEach-Object {
    [IO.File]::Copy($_.FullName, "$lib/$($_.Name)")
}

function Invoke-ContentEmacs([string[]]$Options) {
    $info = [Diagnostics.ProcessStartInfo]::new("$EmacsHome/bin/emacs.exe")
    $info.WorkingDirectory = $lab
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($key in 'TEMP','TMP','HOME','APPDATA','USERPROFILE','LOCALAPPDATA') {
        $info.Environment[$key] = $init
    }
    $info.Environment['TF_GIT_BENCH_COMPILE'] = [int]$Compile.IsPresent
    foreach ($arg in @('-Q','--batch','--init-directory',$init,'-L',$lib,
                       '--eval','(setq native-comp-jit-compilation nil)') + $Options) {
        $info.ArgumentList.Add($arg)
    }
    $proc = [Diagnostics.Process]::Start($info)
    $log = $proc.StandardError.ReadToEndAsync()
    $result = $proc.StandardOutput.ReadToEndAsync()
    $peak = 0L
    $end = [datetime]::UtcNow.AddSeconds(120)
    while (!$proc.WaitForExit(50)) {
        if ([datetime]::UtcNow -gt $end) { throw "Emacs 逾時 $($proc.Id)" }
        $proc.Refresh()
        if (!$proc.HasExited) { $peak = [Math]::Max($peak, $proc.PeakWorkingSet64) }
    }
    if ($log.Result) { $log.Result }
    if ($result.Result) { $result.Result }
    if ($proc.ExitCode) { throw 'Emacs 執行失敗' }
    if ($Benchmark -and $Options -notcontains 'batch-byte-compile') {
        '峰值工作集 {0:F3} MiB' -f ($peak / 1MB)
    }
}

if ($Compile) {
    $units = @('git-query','git-marks',$Unit) | ForEach-Object { "$lib/traceforge-$_.el" }
    Invoke-ContentEmacs (@('--eval','(setq byte-compile-error-on-warn t)','-f','batch-byte-compile') + $units)
    foreach ($source in $units) {
        if (![IO.File]::Exists("${source}c")) { throw "缺少編譯結果 $source" }
    }
}
if ($Benchmark) {
    Invoke-ContentEmacs @('-l',"$root/lisp/benchmark-$Unit.el")
} else {
    Invoke-ContentEmacs @('-l',"$PSScriptRoot/$Unit.el",'-f','ert-run-tests-batch-and-exit')
}
