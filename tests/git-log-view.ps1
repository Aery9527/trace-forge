#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-git-log.md
[CmdletBinding()]
param(
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'),
    [switch]$Compile
)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$emacs = "$EmacsHome/bin/emacs.exe"
if (![IO.Path]::IsPathFullyQualified($emacs) -or ![IO.File]::Exists($emacs)) { throw '找不到原生 Emacs' }

$lab = [IO.Directory]::CreateTempSubdirectory('TF-LeafGUI-').FullName
$lib = [IO.Directory]::CreateDirectory("$lab/lib").FullName
$init = [IO.Directory]::CreateDirectory("$lab/init").FullName
Get-ChildItem -LiteralPath "$root/lisp" -File -Filter 'traceforge-*.el' | Copy-Item -Destination $lib
[IO.File]::Copy("$PSScriptRoot/git-log.el","$lab/git-log.el")

function Invoke-LogView([string[]]$Options) {
    $info = [Diagnostics.ProcessStartInfo]::new($emacs)
    $info.WorkingDirectory = $lab
    $info.UseShellExecute = $false
    $info.RedirectStandardError = $true
    $info.Environment['TF_ERT_LOG'] = "$lab/result.log"
    foreach ($key in 'TEMP','TMP','HOME','APPDATA','USERPROFILE','LOCALAPPDATA') {
        $info.Environment[$key] = $init
    }
    foreach ($arg in @('-Q','--init-directory',$init,'-L',$lib,'--eval','(setq native-comp-jit-compilation nil)') + $Options) {
        $info.ArgumentList.Add($arg)
    }
    $proc = [Diagnostics.Process]::Start($info)
    $errors = $proc.StandardError.ReadToEndAsync()
    if (!$proc.WaitForExit(180000)) { throw "量測逾時 $($proc.Id)" }
    if ($proc.ExitCode) { throw "執行失敗，請查看 $lab/result.log $($errors.Result)" }
}

if ($Compile) {
    Invoke-LogView @('--batch','--eval','(setq byte-compile-error-on-warn t)','-f','batch-byte-compile',"$lib/traceforge-git-log.el")
    if (![IO.File]::Exists("$lib/traceforge-git-log.elc")) { throw '未產生編譯結果' }
}
Invoke-LogView @('-l',"$lab/git-log.el",'-l',"$root/lisp/benchmark-git-log-view.el")
$lines = @(Get-Content -LiteralPath "$lab/result.log" -Encoding utf8 | Where-Object { $_.StartsWith('LOG-VIEW ') })
if ($lines.Count -ne 1) { throw "缺少唯一的量測結果 $lab" }
$json = $lines[0].Substring(9)
$data = $json | ConvertFrom-Json
if ($data.compiled -ne $Compile.IsPresent -or $data.normal.Count -ne 99 -or
    $data.move.Count -ne 100 -or $data.extreme.Count -ne 21 -or
    $data.widths.Count -ne 126 -or $null -eq $data.detach) { throw "版本或樣本數錯誤 $lab" }
$json
