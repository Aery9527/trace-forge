#requires -Version 7.6
<#
.SYNOPSIS
在新的原生 Emacs 視窗開啟 TraceForge。
.PARAMETER Project
專案資料夾，預設為目前目錄。
.PARAMETER File
選用的初始檔案，相對路徑以專案為基準。
.PARAMETER EmacsHome
含 bin/emacs.exe 的安裝目錄。省略時依序尋找專用版本與 PATH。
.PARAMETER NoPlugins
只在本次啟動略過所有本機外掛，保留已保存的啟用選擇與偏好。
.PARAMETER NoLsp
只在本次啟動停用語言服務的自動連線，保留專案信任與編輯功能。
#>
param(
    [ValidateNotNullOrWhiteSpace()][string]$Project = '.',
    [ValidateNotNullOrWhiteSpace()][string]$File,
    [ValidateNotNullOrWhiteSpace()][string]$EmacsHome,
    [switch]$NoPlugins,
    [switch]$NoLsp
)
$ErrorActionPreference = 'Stop'

# 以檔案系統路徑為準，拒絕依賴磁碟機隱含狀態的名稱。
function Resolve-WorkspacePath([string]$Name, [string]$Base) {
    if ([IO.Path]::IsPathRooted($Name) -and ![IO.Path]::IsPathFullyQualified($Name)) {
        throw "路徑不完整 $Name"
    }
    return [IO.Path]::GetFullPath($Name, $Base)
}

# 只依序檢查完整路徑，避免相對目錄指向目前開啟的專案。
function Find-EmacsOnPath {
    foreach ($item in ([string]$env:PATH).Split(';')) {
        $dir = $item.Trim('"').Replace('\', '/')
        if (![IO.Path]::IsPathFullyQualified($dir)) { continue }
        if ($dir -notmatch '^(?:[A-Za-z]:/|//(?!\./)[^/?:]+/[^/:]+)') { continue }
        $file = [IO.Path]::Combine($dir, 'emacs.exe')
        if ([IO.File]::Exists($file)) { return $file }
    }
}

# 找出指定的 Emacs 或第一個可用候選，避免誤用不同版本。
function Find-TraceForgeEmacs([string]$Installation, [string]$Runtime) {
    $relative = 'bin/emacs.exe'
    $private = Join-Path $Runtime 'emacs-31.1' $relative
    if ($Installation) {
        $homePath = Resolve-WorkspacePath $Installation $PWD.ProviderPath
        $candidate = Join-Path $homePath $relative
    } elseif ([IO.File]::Exists($private)) {
        $candidate = $private
    } else {
        $candidate = Find-EmacsOnPath
    }
    if (!$candidate -or ![IO.File]::Exists($candidate)) {
        throw "找不到 emacs.exe，請用 -EmacsHome 指定 GNU Emacs 安裝目錄。$candidate"
    }
    $version = [Diagnostics.FileVersionInfo]::GetVersionInfo($candidate)
    if ($version.FileMajorPart -lt 30) {
        throw "需要有版本資訊的 GNU Emacs 30 以上版本。$candidate"
    }
    return $candidate
}

# 初始檔名可相對於專案，跨專案時須提供完整路徑。
function Resolve-InitialFile([string]$Name, [string]$Root) {
    $full = Resolve-WorkspacePath $Name $Root
    $relative = [IO.Path]::GetRelativePath($Root, $full)
    if (![IO.Path]::IsPathFullyQualified($Name) -and $relative -match '^\.\.(\\|$)') {
        throw "相對路徑超出專案範圍 $Name"
    }
    if (![IO.File]::Exists($full)) { throw "找不到一般檔案 $full" }
    return $full
}

if ($PWD.Provider.Name -ne 'FileSystem') { throw '請從檔案系統目錄啟動。' }
$root = Resolve-WorkspacePath $Project $PWD.ProviderPath
if (![IO.Directory]::Exists($root)) { throw "找不到專案目錄 $root" }
$initial = if ($File) { Resolve-InitialFile $File $root }
$runtime = Join-Path $env:LOCALAPPDATA 'TraceForge'
$executable = Find-TraceForgeEmacs $EmacsHome $runtime
$bootstrap = Join-Path $PSScriptRoot 'bootstrap.el'
if (![IO.File]::Exists($bootstrap)) { throw "缺少初始化檔 $bootstrap" }

# 以 ASCII 傳遞 UTF-8 路徑，避免原生 Emacs 依系統字碼頁讀取時遺失字元。
function ConvertTo-EmacsPath([string]$Path) {
    return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Path))
}

# 僅向子行程傳遞專案資料，避免把檔名當作 Emacs 參數或 Lisp 程式。
$info = [Diagnostics.ProcessStartInfo]::new($executable)
$info.WorkingDirectory = $PSScriptRoot
$info.UseShellExecute = $false
$info.CreateNoWindow = $true
$info.Environment['TRACEFORGE_ROOT'] = ConvertTo-EmacsPath $root
$info.Environment['TRACEFORGE_FILE'] = ConvertTo-EmacsPath $initial
$info.Environment['TRACEFORGE_SHELL'] = Join-Path $PSHOME 'pwsh.exe'
$info.Environment['TRACEFORGE_NO_PLUGINS'] = if ($NoPlugins) { '1' } else { '0' }
$info.Environment['TRACEFORGE_NO_LSP'] = if ($NoLsp) { '1' } else { '0' }
foreach ($argument in @('-Q', '--init-directory', $runtime, '--load', $bootstrap)) {
    $info.ArgumentList.Add($argument)
}
$session = [Diagnostics.Process]::Start($info)
$session.Dispose()
