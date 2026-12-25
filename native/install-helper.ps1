#requires -Version 7.6
# 只接受隨附的輔助程式，來源與安裝檔名由此腳本決定。
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('conpty','runner')][string]$Tool,
    [Parameter(Mandatory)][AllowEmptyString()][string]$Gcc
)
$ErrorActionPreference = 'Stop'

# 不沿著專用目錄內的連結或掛接點安裝。
function Assert-InstallLocation([string]$Path) {
    $file = [IO.FileInfo]::new($Path)
    if ($null -ne $file.LinkTarget -or
        ($file.Attributes -ne -1 -and ($file.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "不接受連結 $Path"
    }
}

# 只在獨立工作目錄啟動指定的編譯器。
function Invoke-Compiler([string]$Folder, [string[]]$Options) {
    $info = [Diagnostics.ProcessStartInfo]::new($Gcc)
    $info.WorkingDirectory = $Folder
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.Environment['PATH'] = [IO.Path]::GetDirectoryName($Gcc) + ';' + [Environment]::SystemDirectory
    foreach ($key in 'GCC_EXEC_PREFIX','COMPILER_PATH','LIBRARY_PATH','C_INCLUDE_PATH','CPATH') {
        [void]$info.Environment.Remove($key)
    }
    foreach ($arg in $Options) { $info.ArgumentList.Add($arg) }
    $p = [Diagnostics.Process]::Start($info)
    $text = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    if ($p.ExitCode) { throw "GCC 失敗 $($p.ExitCode)" }
    return $text.Trim()
}

# 使用固定的檔名與組建參數，避免路徑或時間戳改變摘要。
function New-NativeHelper {
    $folder = [IO.Directory]::CreateTempSubdirectory("TF-$Tool-Build-").FullName
    if ((Invoke-Compiler $folder '-dumpfullversion') -cne '15.2.0' -or
        (Invoke-Compiler $folder '-dumpmachine') -cne 'x86_64-w64-mingw32') {
        throw '需要 x86_64-w64-mingw32 GCC 15.2.0。'
    }
    $source = "traceforge-$Tool.c"
    [IO.File]::Copy((Join-Path $PSScriptRoot $source), (Join-Path $folder $source))
    $options = @('-std=c11','-O2','-Wall','-Wextra','-Werror','-static-libgcc','-s',
        '-Wl,--no-insert-timestamp',$source,'-o',$name)
    [void](Invoke-Compiler $folder $options)
    return Join-Path $folder $name
}

# 僅接受與發行摘要相同的建置結果及安裝副本。
function Assert-Release([string]$File) {
    if ((Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash -cne $digest) {
        throw "${label}摘要不符 $File"
    }
}

if (![IO.Path]::IsPathFullyQualified($Gcc) -or ![IO.Path]::IsPathFullyQualified($env:LOCALAPPDATA)) {
    throw 'GCC 與 LOCALAPPDATA 必須使用完整路徑。'
}
$Tool = $Tool.ToLowerInvariant()
$label = if ($Tool -eq 'runner') { '本機程式執行器' } else { '終端連線程式' }
$digest = [IO.File]::ReadAllText((Join-Path $PSScriptRoot "$Tool.sha256")).Trim()
if ($digest -cnotmatch '^[0-9A-F]{64}$') { throw '發行摘要格式錯誤。' }
$name = "traceforge-$Tool.exe"
$directory = $env:LOCALAPPDATA
foreach ($part in 'TraceForge','native',$digest) {
    $directory = Join-Path $directory $part
    Assert-InstallLocation $directory
}
$target = Join-Path $directory $name
Assert-InstallLocation $target
if (![IO.File]::Exists($target)) {
    $built = New-NativeHelper
    Assert-Release $built
    [void][IO.Directory]::CreateDirectory($directory)
    [IO.File]::Copy($built, $target, $false)
}
Assert-Release $target
Write-Output "已驗證 $target"
