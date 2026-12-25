#requires -Version 7.6
<#
.SYNOPSIS
在 TraceForge 專用的 GNU Emacs 31.1 安裝指定版本的 eat。
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'

# 下載固定版本，不接受重新導向。
function Get-EatArchive {
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $client = [Net.Http.HttpClient]::new($handler)
    try {
        $client.Timeout = [TimeSpan]::FromSeconds(20)
        $client.MaxResponseContentBufferSize = 1048576
        $url = 'https://elpa.nongnu.org/nongnu/eat-0.9.4.tar'
        $bytes = $client.GetByteArrayAsync($url).GetAwaiter().GetResult()
    } catch {
        throw "eat 下載失敗。$($_.Exception.Message)"
    } finally { $client.Dispose() }
    $expected = '14971FC562F0820794EB6AF78BEEBC7DC3BA898221E785C2D272A9F0FCCFC54A'
    if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -ne $expected) {
        throw 'eat 封裝摘要不符，已停止安裝。'
    }
    return ,$bytes
}

# 不跟隨套件或安裝目錄的檔案系統連結。
function Assert-EatPath([string]$Path) {
    $entry = [IO.FileInfo]::new($Path)
    if ($null -ne $entry.LinkTarget -or
        ($entry.Attributes -ne -1 -and ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "不接受連結 $Path"
    }
}

# 在讀取內容前先拒絕受檢路徑中的連結。產生的檔案僅檢查是否存在且非空。
function Assert-EatFiles([string]$Directory) {
    $sources = @{
        'eat.el' = 'FB0F24EFB7E675E2B8BEED2B48B913AA02E98FAB2924C1F503EC17D4617882B6'
        'term/eat.el' = 'B224AA7F390E755F8B33F0B676804A6294891CF320E4B0EFD85BE3EBB06CCF93'
        'eat-pkg.el' = 'AAEB8EB085B6A9CFE5244959440BB6CA767E8BC517EFC5E3E1C2B8746ED005DF'
        '.dir-locals.el' = '10C2E3C1658217F5EE32F9BD6986A02E946E9292857C55A4B1D5BA125EBA5A26'
    }
    Assert-EatPath $Directory
    Assert-EatPath (Join-Path $Directory 'term')
    $files = @($sources.Keys) + @('eat-autoloads.el','eat.elc')
    foreach ($name in $files) { Assert-EatPath (Join-Path $Directory $name) }
    foreach ($name in $files) {
        $path = Join-Path $Directory $name
        $file = [IO.FileInfo]::new($path)
        if (!$file.Exists -or !$file.Length) { throw "套件內容不符 $path" }
        if ($sources.ContainsKey($name) -and
            (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -cne $sources[$name]) {
            throw "原始檔內容不符 $path"
        }
    }
}

# 只讓隔離的 Emacs 批次工作階段處理已驗證的封裝。
function Invoke-EatPackage([string]$Exe, [string]$Stage) {
    $form = @'
(progn
  (setq locale-coding-system 'utf-8-unix
        user-emacs-directory (file-name-as-directory default-directory)
        custom-file (expand-file-name "custom.el")
        package-user-dir (expand-file-name "packages")
        package-directory-list nil package-archives nil package-quickstart nil
        package-selected-packages '(eat)
        native-comp-jit-compilation nil package-native-compile nil)
  (startup-redirect-eln-cache (expand-file-name "eln-cache"))
  ;; ffap 預設會在載入時執行 C 與 C++ 編譯器以查詢標頭位置。
  (defvar ffap-c-path nil)
  (defvar ffap-c++-path nil)
  (require 'package)
  (package-install-file (expand-file-name "eat-0.9.4.tar")))
'@
    $info = [Diagnostics.ProcessStartInfo]::new($Exe)
    $info.WorkingDirectory = $Stage
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardError = $true
    $info.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    foreach ($key in 'HOME','APPDATA','LOCALAPPDATA','USERPROFILE','TEMP','TMP') {
        $info.Environment[$key] = $Stage
    }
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
        if ($process.ExitCode) { throw "eat 安裝失敗。Emacs 結束碼 $($process.ExitCode)" }
    } finally { $process.Dispose() }
}

# 限定發布與清理只使用本次建立的直接子目錄。
function Assert-EatStage([IO.DirectoryInfo]$Stage, [string]$Runtime) {
    Assert-EatPath $Runtime
    Assert-EatPath $Stage.FullName
    if ($Stage.Parent.FullName -ne $Runtime -or $Stage.Name -notmatch '^\.eat-[a-f0-9]{32}$') {
        throw "暫存目錄超出安裝範圍 $Stage"
    }
}

# 安裝後只發布完整的套件目錄。
function Install-TraceForgeEat {
    if (![IO.Path]::IsPathFullyQualified($env:LOCALAPPDATA)) { throw 'LOCALAPPDATA 須為完整路徑' }
    $runtime = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'TraceForge'))
    $packages = Join-Path $runtime 'packages'
    $target = Join-Path $packages 'eat-0.9.4'
    Assert-EatPath $runtime
    Assert-EatPath $packages
    Assert-EatPath $target
    if ([IO.Path]::Exists($target)) {
        Assert-EatFiles $target
        return "已安裝 eat 0.9.4  $target"
    }
    $exe = Join-Path $runtime 'emacs-31.1/bin/emacs.exe'
    if (![IO.File]::Exists($exe)) { throw "找不到專用的 GNU Emacs 31.1  $exe" }
    $archive = Get-EatArchive
    $name = '.eat-' + [guid]::NewGuid().ToString('N')
    $stage = [IO.DirectoryInfo]::new((Join-Path $runtime $name))
    Assert-EatStage $stage $runtime
    if ([IO.Path]::Exists($stage.FullName)) { throw "暫存目錄已存在 $stage" }
    $stage.Create()
    try {
        [IO.File]::WriteAllBytes((Join-Path $stage.FullName 'eat-0.9.4.tar'), $archive)
        Invoke-EatPackage $exe $stage.FullName
        Assert-EatStage $stage $runtime
        $stagedPackages = Join-Path $stage.FullName 'packages'
        Assert-EatPath $stagedPackages
        $source = Join-Path $stagedPackages 'eat-0.9.4'
        Assert-EatFiles $source
        Assert-EatPath $packages
        Assert-EatPath $target
        [void][IO.Directory]::CreateDirectory($packages)
        [IO.Directory]::Move($source, $target)
        "已安裝 eat 0.9.4  $target"
    } finally {
        Assert-EatStage $stage $runtime
        $stage.Delete($true)
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    Install-TraceForgeEat
}
