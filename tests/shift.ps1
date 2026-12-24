#requires -Version 7.6
# code-mereology-leaf: native/sd-leaf-shift.md
[CmdletBinding()]
param(
    [string]$Gcc = (Join-Path $HOME 'scoop/apps/gcc/current/bin/gcc.exe'),
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1')
)
$ErrorActionPreference = 'Stop'
$installer = Join-Path $PSScriptRoot '../native/install-shift.ps1'
$fixture = [IO.Directory]::CreateTempSubdirectory('TF-Shift-').FullName
$isolated = Join-Path $fixture '中文 資料'
$runtime = Join-Path $isolated 'TraceForge'
[void][IO.Directory]::CreateDirectory($runtime)
$fixture

# 只在暫存目錄測試安裝，不繼承正式的安裝目錄。
function Test-ShiftInstall([string]$Compiler, [string]$Installation, [string]$Expected) {
    $info = [Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh.exe'))
    $info.UseShellExecute = $false
    $info.Environment['LOCALAPPDATA'] = $isolated
    $info.RedirectStandardError = $true
    $info.WorkingDirectory = $fixture
    foreach ($item in '-NoProfile','-File',$installer,'-Gcc',$Compiler,'-EmacsHome',$Installation) {
        $info.ArgumentList.Add($item)
    }
    $process = [Diagnostics.Process]::Start($info)
    $reason = $process.StandardError.ReadToEnd()
    $process.WaitForExit()
    if ($Expected) {
        if (!$process.ExitCode -or !$reason.Contains($Expected)) { throw "應拒絕 $Expected，實際 $reason" }
    } elseif ($process.ExitCode) { throw "安裝失敗 $reason" }
    'OK'
}

$failures = @()
foreach ($case in @(@('gcc.exe',$EmacsHome,'完整路徑'), @($Gcc,'emacs','完整路徑'), @($Gcc,$EmacsHome,''))) {
    try { Test-ShiftInstall @case } catch { $failures += $_.Exception.Message }
}
if ($failures) { throw ($failures -join [Environment]::NewLine) }
$dll = @(Get-ChildItem -LiteralPath "$runtime/native" -Filter 'traceforge-shift.dll' -Recurse -File)
if ($dll.Count -ne 1 -or $dll[0].Directory.Name -cne (Get-FileHash $dll[0].FullName).Hash) {
    throw '安裝副本或路徑不符'
}
Test-ShiftInstall $Gcc $EmacsHome ''
[IO.File]::WriteAllText($dll[0].FullName, '保留')
Test-ShiftInstall $Gcc $EmacsHome '摘要'
if ([IO.File]::ReadAllText($dll[0].FullName) -ne '保留') { throw '不應覆蓋' }
