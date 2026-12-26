#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-git-patch.md
[CmdletBinding()]
param(
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'),
    [string]$Git = (Join-Path $env:ProgramFiles 'Git/cmd/git.exe'),
    [switch]$Compile,
    [switch]$Benchmark
)
$ErrorActionPreference = 'Stop'
if ($Benchmark -and $Compile) { throw '效能量測只使用原始碼' }
$emacs = "$EmacsHome/bin/emacs.exe"
if (![IO.Path]::IsPathFullyQualified($emacs) -or ![IO.File]::Exists($emacs)) { throw '請指定 Emacs 安裝目錄' }
if ($Benchmark -and (![IO.Path]::IsPathFullyQualified($Git) -or ![IO.File]::Exists($Git))) { throw '請指定 Git' }
$lab = [IO.Directory]::CreateTempSubdirectory('TF-Patch-').FullName
$lab
$init = [IO.Directory]::CreateDirectory("$lab/init").FullName
$source = "$lab/traceforge-git-patch.el"
[IO.File]::Copy("$PSScriptRoot/../lisp/traceforge-git-patch.el", $source)

# GUI 行程存續時定期讀取歷來峰值。
function Write-PatchPeak([Diagnostics.Process]$Process) {
    $end = [datetime]::UtcNow.AddSeconds(120)
    $peak = 0L
    while (!$Process.WaitForExit(50)) {
        if ([datetime]::UtcNow -gt $end) { throw "量測逾時 $($Process.Id)" }
        $Process.Refresh()
        if (!$Process.HasExited) { $peak = [Math]::Max($peak, $Process.PeakWorkingSet64) }
    }
    'Emacs 峰值工作集 {0:F3} MiB' -f ($peak / 1MB)
}

# 隔離使用者設定與 Git 環境，從獨立目錄啟動原生視窗。
function Invoke-PatchEmacs([string[]]$Options) {
    $info = [Diagnostics.ProcessStartInfo]::new($emacs)
    $info.WorkingDirectory = $lab
    $info.UseShellExecute = $false
    $info.RedirectStandardError = $true
    foreach ($key in @($info.Environment.Keys)) {
        if ($key -match '^(GIT_|XDG_|EMACS)') { [void]$info.Environment.Remove($key) }
    }
    foreach ($key in 'HOME','APPDATA','USERPROFILE','LOCALAPPDATA','TEMP','TMP') { $info.Environment[$key] = $init }
    $info.Environment['TF_ERT_LOG'] = "$lab/result.log"
    $info.Environment['TRACEFORGE_GIT'] = $Git
    $info.Environment['GIT_CONFIG_NOSYSTEM'] = '1'
    $info.Environment['GIT_CONFIG_GLOBAL'] = 'NUL'
    $info.Environment['GIT_CEILING_DIRECTORIES'] = $lab
    $info.Environment['LC_ALL'] = 'C'
    foreach ($arg in @('-Q','--init-directory',$init,'-L',$lab,'--eval','(setq native-comp-jit-compilation nil)') + $Options) {
        $info.ArgumentList.Add($arg)
    }
    $proc = [Diagnostics.Process]::Start($info)
    $log = $proc.StandardError.ReadToEndAsync()
    if ($Benchmark) { Write-PatchPeak $proc }
    if (!$proc.WaitForExit(120000)) { throw "測試逾時 $($proc.Id)" }
    if ([IO.File]::Exists("$lab/result.log")) { Get-Content -LiteralPath "$lab/result.log" -Encoding utf8 }
    if ($proc.ExitCode) { throw "執行失敗 $($log.Result)" }
}

if ($Compile) {
    Invoke-PatchEmacs @('--batch','--eval','(setq byte-compile-error-on-warn t)','-f','batch-byte-compile',$source)
    if (![IO.File]::Exists($source + 'c')) { throw '未產生編譯結果' }
}
$entry = if ($Benchmark) { "$PSScriptRoot/../lisp/benchmark-git-patch.el" } else { "$PSScriptRoot/git-patch.el" }
Invoke-PatchEmacs @('-l', $entry)
