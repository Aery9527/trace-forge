#requires -Version 7.6
<#
.SYNOPSIS
編譯並安裝 TraceForge 連按 Shift 的專用模組。
.PARAMETER Gcc
GCC 15.2.0 的 gcc.exe 完整路徑。
.PARAMETER EmacsHome
GNU Emacs 31.1 的完整安裝目錄。
#>
[CmdletBinding()]
param(
    [string]$Gcc = (Join-Path $HOME 'scoop/apps/gcc/current/bin/gcc.exe'),
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1')
)
$ErrorActionPreference = 'Stop'

# 從同一份適配程式取得發行摘要，避免建置與載入使用不同版本。
function Get-ShiftDigest {
    $source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'traceforge-shift.el'))
    $pattern = '\(defconst traceforge-shift--digest\s+"([A-F0-9]{64})"'
    if ($source -cnotmatch $pattern) { throw '找不到指定的模組摘要。' }
    return $Matches[1]
}

# 不向連結、掛接點或其他非預期的安裝位置寫入。
function Assert-ShiftLocation([string]$Path) {
    $item = [IO.FileInfo]::new($Path)
    if ($null -ne $item.LinkTarget -or
        ($item.Attributes -ne -1 -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "不接受連結 $Path"
    }
}

# 從專用暫存目錄執行指定的編譯器。
function Invoke-ShiftCompiler([string]$Folder, [string[]]$Options) {
    $info = [Diagnostics.ProcessStartInfo]::new($Gcc)
    $info.WorkingDirectory = $Folder
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.Environment['PATH'] = [IO.Path]::GetDirectoryName($Gcc) + ';' + [Environment]::SystemDirectory
    foreach ($key in 'GCC_EXEC_PREFIX','COMPILER_PATH','LIBRARY_PATH','C_INCLUDE_PATH','CPATH') {
        [void]$info.Environment.Remove($key)
    }
    foreach ($option in $Options) { $info.ArgumentList.Add($option) }
    $process = [Diagnostics.Process]::Start($info)
    $result = $process.StandardOutput.ReadToEnd()
    $process.WaitForExit()
    if ($process.ExitCode) { throw "編譯器失敗 $($process.ExitCode)" }
    return $result.Trim()
}

# 只編譯隨附原始碼，複製標頭避免編譯器重新解讀路徑。
function New-ShiftLibrary {
    $folder = [IO.Directory]::CreateTempSubdirectory('TraceForge-Shift-').FullName
    if ((Invoke-ShiftCompiler $folder '-dumpfullversion') -cne '15.2.0' -or
        (Invoke-ShiftCompiler $folder '-dumpmachine') -cne 'x86_64-w64-mingw32') {
        throw '需要 x86_64-w64-mingw32 GCC 15.2.0。'
    }
    foreach ($name in 'traceforge-shift.c','shift.h') {
        [IO.File]::Copy((Join-Path $PSScriptRoot $name), (Join-Path $folder $name))
    }
    [IO.File]::Copy((Join-Path $EmacsHome 'include/emacs-module.h'), (Join-Path $folder 'emacs-module.h'))
    $options = @('-std=c11','-O2','-Wall','-Wextra','-Werror','-shared','-static-libgcc','-s',
        '-Wl,--no-insert-timestamp','-I.','traceforge-shift.c','-o',$library,'-luser32','-limm32')
    [void](Invoke-ShiftCompiler $folder $options)
    return Join-Path $folder $library
}

# 摘要不符時保留既有檔案並明確告知失敗。
function Assert-ShiftDigest([string]$File) {
    if ((Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash -cne $expected) {
        throw "模組摘要不符 $File"
    }
}

foreach ($path in $Gcc,$EmacsHome,$env:LOCALAPPDATA) {
    if (![IO.Path]::IsPathFullyQualified($path)) { throw "需要完整路徑 $path" }
}
$library = 'traceforge-shift.dll'
$expected = Get-ShiftDigest
$directory = $env:LOCALAPPDATA
foreach ($part in 'TraceForge','native',$expected) {
    $directory = Join-Path $directory $part
    Assert-ShiftLocation $directory
}
$target = Join-Path $directory $library
Assert-ShiftLocation $target
if (![IO.File]::Exists($target)) {
    $built = New-ShiftLibrary
    Assert-ShiftDigest $built
    [void][IO.Directory]::CreateDirectory($directory)
    [IO.File]::Copy($built, $target, $false)
}
Assert-ShiftDigest $target
Write-Output "已驗證 $target"
