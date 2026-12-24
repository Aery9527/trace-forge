#requires -Version 7.6
<#
.SYNOPSIS
為 TraceForge 專用的 GNU Emacs 31.1 安裝補全套件。
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'

# 固定依賴順序，同時限制下載大小及接受的原始碼。
function Get-CompletionPlan {
    $origin = 'https://elpa.gnu.org/packages/'
    $plan = @(
        @{
            Name = 'posframe'
            Directory = 'posframe-1.5.4'
            Limit = 153600
            Hash = '9FAF005AFE58C0F32E3A36FA26EB1611B5A4B1CF93A47D5EE5F65F0B50958B30'
            Sources = @{
                'posframe.el' = '030C93EF379DB63D4878A447AFF70912FC1647073C6223A05AB64AB1B723B5BF'
            }
        }
        @{
            Name = 'company'
            Directory = 'company-1.3.1'
            Limit = 2560000
            Hash = '7ED669461827F9EB4657A17112007243BCB67A0742BA6B5645C1CF8A02612BDF'
            Sources = @{
                'company.el' = '6FB5C774DEC9A0363CE2D3A58A1DA4E1FBFE985B21A0E180A36F8FA68F7E23B9'
                'company-capf.el' = '2CD8980E7D051208A108A05E286D1E6F2085DC9F313B6072767A76A4363217AD'
                'company-childframe.el' = '911DED4E92EA4388F5FFFBDE13E1A1F6ACD79E54F263542BEE5EE08A2DCDB2C0'
            }
        }
    )
    foreach ($item in $plan) {
        $item.Url = $origin + $item.Directory + '.tar'
        $item
    }
}

# 不接受重新導向。
function Get-CompletionBytes([string]$Url, [long]$Limit) {
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $client = [Net.Http.HttpClient]::new($handler)
    try {
        $client.Timeout = [TimeSpan]::FromSeconds(20)
        $client.MaxResponseContentBufferSize = $Limit
        return ,$client.GetByteArrayAsync($Url).GetAwaiter().GetResult()
    } catch {
        throw "補全套件下載失敗。$($_.Exception.Message)"
    } finally { $client.Dispose() }
}

# 只將指定的封裝交給 Emacs。
function Save-CompletionArchive([hashtable]$Package, [string]$Stage) {
    $bytes = Get-CompletionBytes $Package.Url $Package.Limit
    if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -cne $Package.Hash) {
        throw "$($Package.Name) 封裝摘要不符，已停止安裝。"
    }
    [IO.File]::WriteAllBytes((Join-Path $Stage ($Package.Name + '.tar')), $bytes)
}

# 不跟隨套件或安裝目錄的檔案系統連結。
function Assert-CompletionPath([string]$Path) {
    $entry = [IO.FileInfo]::new($Path)
    if ($null -ne $entry.LinkTarget -or
        ($entry.Attributes -ne -1 -and ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "不接受連結 $Path"
    }
}

# 核對安裝結果，不載入套件內容。
function Assert-CompletionPackage([hashtable]$Package, [string]$Group) {
    $directory = Join-Path $Group $Package.Directory
    Assert-CompletionPath $directory
    $files = @("$($Package.Name)-pkg.el","$($Package.Name)-autoloads.el")
    foreach ($source in $Package.Sources.Keys) { $files += $source,($source + 'c') }
    foreach ($file in $files) {
        $path = Join-Path $directory $file
        Assert-CompletionPath $path
        $item = [IO.FileInfo]::new($path)
        if (!$item.Exists -or !$item.Length) { throw "套件內容不符 $path" }
        if ($Package.Sources[$file] -and (Get-FileHash -LiteralPath $path).Hash -cne $Package.Sources[$file]) {
            throw "原始檔內容不符 $path"
        }
    }
}

# 只讓隔離的 Emacs 批次工作階段處理已驗證的封裝。
function Invoke-CompletionPackage([string]$Exe, [string]$Stage) {
    $form = @'
(progn
  (setq locale-coding-system 'utf-8-unix
        user-emacs-directory (file-name-as-directory default-directory)
        custom-file (expand-file-name "custom.el")
        package-user-dir (expand-file-name "packages")
        package-directory-list nil package-archives nil package-quickstart nil
        package-selected-packages '(posframe company)
        native-comp-jit-compilation nil package-native-compile nil)
  (startup-redirect-eln-cache (expand-file-name "eln-cache"))
  ;; ffap 預設會在載入時執行 C 與 C++ 編譯器以查詢標頭位置。
  (defvar ffap-c-path nil)
  (defvar ffap-c++-path nil)
  (require 'package)
  (package-install-file (expand-file-name "posframe.tar"))
  (package-install-file (expand-file-name "company.tar")))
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
        if ($process.ExitCode) { throw "補全套件安裝失敗。Emacs 結束碼 $($process.ExitCode)" }
    } finally { $process.Dispose() }
}

# 限定發布與清理只使用本次建立的直接子目錄。
function Assert-CompletionStage([IO.DirectoryInfo]$Stage, [string]$Runtime) {
    Assert-CompletionPath $Runtime
    Assert-CompletionPath $Stage.FullName
    if ($Stage.Parent.FullName -ne $Runtime -or $Stage.Name -notmatch '^\.completion-[a-f0-9]{32}$') {
        throw "暫存目錄超出安裝範圍 $Stage"
    }
}

# 兩個套件均通過檢查才發布至同一個上層目錄。
function Install-CompletionGroup([string]$Runtime, [string]$Exe, [array]$Plan) {
    $packages = Join-Path $Runtime 'packages'
    $target = Join-Path $packages 'completion-1.3.1-1.5.4'
    Assert-CompletionPath $Runtime
    Assert-CompletionPath $packages
    Assert-CompletionPath $target
    if ([IO.Path]::Exists($target)) {
        foreach ($item in $Plan) { Assert-CompletionPackage $item $target }
        return "已安裝補全套件  $target"
    }
    if (![IO.File]::Exists($Exe)) { throw "找不到專用的 GNU Emacs 31.1  $Exe" }
    $name = '.completion-' + [guid]::NewGuid().ToString('N')
    $stage = [IO.DirectoryInfo]::new((Join-Path $Runtime $name))
    Assert-CompletionStage $stage $Runtime
    if ([IO.Path]::Exists($stage.FullName)) { throw "暫存目錄已存在 $stage" }
    $stage.Create()
    try {
        foreach ($item in $Plan) { Save-CompletionArchive $item $stage.FullName }
        Invoke-CompletionPackage $Exe $stage.FullName
        Assert-CompletionStage $stage $Runtime
        $source = Join-Path $stage.FullName 'packages'
        Assert-CompletionPath $source
        foreach ($item in $Plan) { Assert-CompletionPackage $item $source }
        Assert-CompletionPath $packages
        Assert-CompletionPath $target
        [void][IO.Directory]::CreateDirectory($packages)
        [IO.Directory]::Move($source, $target)
        "已安裝補全套件  $target"
    } finally {
        Assert-CompletionStage $stage $Runtime
        $stage.Delete($true)
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    if (![IO.Path]::IsPathFullyQualified($env:LOCALAPPDATA)) { throw 'LOCALAPPDATA 須為完整路徑' }
    $runtime = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'TraceForge'))
    $exe = Join-Path $runtime 'emacs-31.1/bin/emacs.exe'
    Install-CompletionGroup $runtime $exe (Get-CompletionPlan)
}
