#requires -Version 7.6
<#
.SYNOPSIS
在 TraceForge 專用的 GNU Emacs 31.1 安裝指定版本的 go-mode。
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'

# 下載固定版本，不接受重新導向。
function Get-GoModeArchive {
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $client = [Net.Http.HttpClient]::new($handler)
    try {
        $client.Timeout = [TimeSpan]::FromSeconds(20)
        $client.MaxResponseContentBufferSize = 122880
        $url = 'https://stable.melpa.org/packages/go-mode-1.6.0.tar'
        $bytes = $client.GetByteArrayAsync($url).GetAwaiter().GetResult()
    } catch {
        throw "go-mode 下載失敗。$($_.Exception.Message)"
    } finally { $client.Dispose() }
    $expected = 'FEE5B3200E267EC1D4B4F7D0ABC5940E1826414F80F53AAA72FDB5837F88B752'
    if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -ne $expected) {
        throw 'go-mode 封裝摘要不符，已停止安裝。'
    }
    return ,$bytes
}

# 不跟隨套件或安裝目錄的檔案系統連結。
function Assert-GoModePath([string]$Path) {
    $entry = [IO.FileInfo]::new($Path)
    if ($null -ne $entry.LinkTarget -or
        ($entry.Attributes -ne -1 -and ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "不接受連結 $Path"
    }
}

# 只讀取主原始檔，不載入既有程式碼。
function Assert-GoModeFiles([string]$Directory) {
    Assert-GoModePath $Directory
    foreach ($file in 'go-mode.el','go-mode-pkg.el','go-mode-autoloads.el','go-mode.elc') {
        $path = Join-Path $Directory $file
        Assert-GoModePath $path
        $item = [IO.FileInfo]::new($path)
        if (!$item.Exists -or !$item.Length) { throw "套件內容不符 $path" }
    }
    $source = Join-Path $Directory 'go-mode.el'
    $expected = '6FDF473D2D05EF0E1E968A9485A61A0700FDAD1E2AB6CF8A85506DD19496B716'
    if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ne $expected) {
        throw "原始檔內容不符 $source"
    }
}

# 只讓隔離的 Emacs 批次工作階段處理已驗證的封裝。
function Invoke-GoModePackage([string]$Exe, [string]$Stage) {
    $form = @'
(progn
  (setq locale-coding-system 'utf-8-unix
        user-emacs-directory (file-name-as-directory default-directory)
        custom-file (expand-file-name "custom.el")
        package-user-dir (expand-file-name "packages")
        package-directory-list nil package-archives nil package-quickstart nil
        package-selected-packages '(go-mode)
        native-comp-jit-compilation nil package-native-compile nil)
  (startup-redirect-eln-cache (expand-file-name "eln-cache"))
  ;; ffap 預設會在載入時執行 C 與 C++ 編譯器以查詢標頭位置。
  (defvar ffap-c-path nil)
  (defvar ffap-c++-path nil)
  (require 'package)
  (package-install-file (expand-file-name "go-mode-1.6.0.tar")))
'@
    $info = [Diagnostics.ProcessStartInfo]::new($Exe)
    $info.WorkingDirectory = $Stage
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardError = $true
    $info.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    $info.Environment['HOME'] = $Stage
    foreach ($key in 'EMACSLOADPATH','EMACSDATA','EMACSDOC','EMACSPATH','EMACSNATIVELOADPATH') {
        [void]$info.Environment.Remove($key)
    }
    foreach ($arg in '-Q','--batch','--init-directory','.','--eval',$form) {
        $info.ArgumentList.Add($arg)
    }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $process.StandardInput.Close()
        $log = $process.StandardError.ReadToEnd()
        $process.WaitForExit()
        if ($log) { Write-Host $log }
        if ($process.ExitCode) { throw "go-mode 安裝失敗。Emacs 結束碼 $($process.ExitCode)" }
    } finally { $process.Dispose() }
}

# 限定發布與清理只使用本次建立的直接子目錄。
function Assert-GoModeStage([IO.DirectoryInfo]$Stage, [string]$Runtime) {
    Assert-GoModePath $Runtime
    Assert-GoModePath $Stage.FullName
    if ($Stage.Parent.FullName -ne $Runtime -or $Stage.Name -notmatch '^\.go-[a-f0-9]{32}$') {
        throw "暫存目錄超出安裝範圍 $Stage"
    }
}

# 安裝後只發布完整的套件目錄。
function Install-TraceForgeGoMode {
    if (![IO.Path]::IsPathFullyQualified($env:LOCALAPPDATA)) { throw 'LOCALAPPDATA 須為完整路徑' }
    $runtime = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'TraceForge'))
    $packages = Join-Path $runtime 'packages'
    $target = Join-Path $packages 'go-mode-1.6.0'
    Assert-GoModePath $runtime
    Assert-GoModePath $packages
    Assert-GoModePath $target
    if ([IO.Path]::Exists($target)) {
        Assert-GoModeFiles $target
        return "已安裝 go-mode 1.6.0  $target"
    }
    $exe = Join-Path $runtime 'emacs-31.1/bin/emacs.exe'
    if (![IO.File]::Exists($exe)) { throw "找不到專用的 GNU Emacs 31.1  $exe" }
    $archive = Get-GoModeArchive
    $name = '.go-' + [guid]::NewGuid().ToString('N')
    $stage = [IO.DirectoryInfo]::new((Join-Path $runtime $name))
    Assert-GoModeStage $stage $runtime
    if ([IO.Path]::Exists($stage.FullName)) { throw "暫存目錄已存在 $stage" }
    $stage.Create()
    try {
        [IO.File]::WriteAllBytes((Join-Path $stage.FullName 'go-mode-1.6.0.tar'), $archive)
        Invoke-GoModePackage $exe $stage.FullName
        Assert-GoModeStage $stage $runtime
        $stagedPackages = Join-Path $stage.FullName 'packages'
        Assert-GoModePath $stagedPackages
        $source = Join-Path $stagedPackages 'go-mode-1.6.0'
        Assert-GoModeFiles $source
        Assert-GoModePath $packages
        Assert-GoModePath $target
        [void][IO.Directory]::CreateDirectory($packages)
        [IO.Directory]::Move($source, $target)
        "已安裝 go-mode 1.6.0  $target"
    } finally {
        Assert-GoModeStage $stage $runtime
        $stage.Delete($true)
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    Install-TraceForgeGoMode
}
