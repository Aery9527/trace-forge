#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-eat-install.md
$ErrorActionPreference = 'Stop'
$installer = Join-Path $PSScriptRoot '../scripts/install-eat.ps1'
$original = [IO.File]::ReadAllText($installer)
$emacs = Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'
if (![IO.File]::Exists("$emacs/bin/emacs.exe")) { throw '測試需要專用的 GNU Emacs 31.1' }
$original = $original.Replace('Join-Path $runtime ''emacs-31.1/bin/emacs.exe''', "'$($emacs.Replace("'", "''"))/bin/emacs.exe'")
$fixture = [IO.Directory]::CreateTempSubdirectory('TF-Eat-').FullName
$package = 'eat-0.9.4'
$main = @'
;;; eat.el --- 測試模式 -*- lexical-binding: t; -*-
;;;###autoload
(defun eat () (interactive))
(provide 'eat)
;;; eat.el ends here
'@
$main = $main.ReplaceLineEndings("`n") + [char]10
$failures = [Collections.Generic.List[string]]::new()
$archiveHash = '14971FC562F0820794EB6AF78BEEBC7DC3BA898221E785C2D272A9F0FCCFC54A'
$digests = @{
    'eat.el' = 'FB0F24EFB7E675E2B8BEED2B48B913AA02E98FAB2924C1F503EC17D4617882B6'
    'term/eat.el' = 'B224AA7F390E755F8B33F0B676804A6294891CF320E4B0EFD85BE3EBB06CCF93'
    'eat-pkg.el' = 'AAEB8EB085B6A9CFE5244959440BB6CA767E8BC517EFC5E3E1C2B8746ED005DF'
    '.dir-locals.el' = '10C2E3C1658217F5EE32F9BD6986A02E946E9292857C55A4B1D5BA125EBA5A26'
}
$sources = @{
    'eat.el' = $main
    'term/eat.el' = ";;; eat.el --- 測試終端 -*- lexical-binding: t; -*-" + [char]10
    '.dir-locals.el' = '()' + [char]10
    'eat-pkg.el' = "(define-package ""eat"" ""0.9.4"" ""test"" '((emacs ""26.1"") (compat ""29.1"")))" + [char]10
}
$generated = @('eat-autoloads.el','eat.elc')
$sourceUrl = 'https://elpa.nongnu.org/nongnu/eat-0.9.4.tar'

# 不經外部命令，產生可供 package.el 安裝的本機替身。
function New-TestArchive([string]$Code) {
    $memory = [IO.MemoryStream]::new()
    $writer = [System.Formats.Tar.TarWriter]::new($memory, $true)
    $files = $sources.Clone()
    $files['eat.el'] = $Code
    try {
        foreach ($name in $files.Keys) {
            $entry = [System.Formats.Tar.UstarTarEntry]::new('RegularFile', "$package/$name")
            $entry.DataStream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($files[$name]))
            try { $writer.WriteEntry($entry) } finally { $entry.DataStream.Dispose() }
        }
    } finally { $writer.Dispose() }
    try { return ,$memory.ToArray() } finally { $memory.Dispose() }
}

# 計算測試替身的摘要。
function Get-TestDigest([byte[]]$Bytes) {
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes))
}

# 只以測試資料替換固定的來源摘要。
function Get-TestInstaller {
    $copy = $original
    foreach ($key in $sources.Keys) {
        $hash = Get-TestDigest ([Text.Encoding]::UTF8.GetBytes($sources[$key]))
        $copy = $copy.Replace($digests[$key], $hash)
    }
    return $copy
}

# 每項測試使用各自的目錄，只共用實際 Emacs 安裝。
function Invoke-EatCase([string]$Title, [scriptblock]$Check) {
    $env:LOCALAPPDATA = Join-Path $fixture ('測試 [A] & 😀 ' + [guid]::NewGuid())
    $base = Join-Path $env:LOCALAPPDATA 'TraceForge'
    $packages = Join-Path $base 'packages'
    $target = Join-Path $packages $package
    [void][IO.Directory]::CreateDirectory($packages)
    try {
        & $Check
        "PASS $Title"
    } catch {
        $failures.Add($Title)
        "FAIL $Title $($_.Exception.Message) $($_.ScriptStackTrace)"
    }
}

# 在回送位址提供單次 HTTP 回應，不接觸外部站台。
function Invoke-TestServer([string]$Case, [byte[]]$Data) {
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $url = "http://127.0.0.1:$($listener.LocalEndpoint.Port)/test"
    $job = Start-ThreadJob -ArgumentList $listener,$Case,$Data -ScriptBlock {
        param($Server, $Kind, $Body)
        $ErrorActionPreference = 'Stop'
        if (!$Server.Pending() -and !$Server.Server.Poll(5000000, 'SelectRead')) { return }
        $client = $Server.AcceptTcpClient()
        try {
            if ($Kind -eq 'offline') { return }
            $stream = $client.GetStream()
            $stream.ReadTimeout = 3000
            $reader = [IO.StreamReader]::new($stream)
            while ($reader.ReadLine()) {}
            if ($Kind -eq 'timeout') { Start-Sleep -Milliseconds 1500 }
            $status = if ($Kind -eq 'redirect') { "302 Found`r`nLocation: /other" } else { '200 OK' }
            $header = "HTTP/1.1 $status`r`nContent-Length: $($Body.Length)`r`nConnection: close`r`n`r`n"
            $stream.Write([Text.Encoding]::ASCII.GetBytes($header))
            $stream.Write($Body)
        } finally { $client.Dispose() }
    }
    try {
        $copy = (Get-TestInstaller).Replace($archiveHash, (Get-TestDigest $Data)).Replace($sourceUrl, $url)
        if ($Case -eq 'digest') { $copy = $copy.Replace((Get-TestDigest $Data), $archiveHash) }
        if ($Case -eq 'timeout') { $copy = $copy.Replace('FromSeconds(20)', 'FromMilliseconds(700)') }
        if ($copy.Contains('https://')) { throw '替身仍有外部網址' }
        $copy = $copy.Replace('FromSeconds(20)', 'FromSeconds(3)')
        . ([scriptblock]::Create($copy))
        Install-TraceForgeEat
    } finally {
        $retried = $listener.Pending()
        $listener.Stop()
        Remove-Job -Job $job -Force
        if ($retried -and $Case -eq 'redirect') { throw '出現第二個連線' }
    }
}

# 每個失敗都要對應指定原因，不能只檢查有無例外。
function Assert-InstallError([string]$Reason, [scriptblock]$Action) {
    try { & $Action } catch {
        if ($_.Exception.Message -notmatch $Reason) { throw }
        return
    }
    throw "應回報 $Reason"
}

# 檢查暫存區及 packages 下沒有殘留。
function Assert-NoStage {
    $extra = Get-ChildItem -LiteralPath $base -Force | Where-Object Name -NotIn 'emacs-31.1','packages'
    if ($extra) { throw "留下暫存檔案 $extra" }
    if (Get-ChildItem -LiteralPath $packages -Force) { throw '留下未完成的套件' }
}

# 重跑時拒絕任何下載嘗試，包括既有目錄衝突的情形。
function Invoke-Existing {
    $copy = Get-TestInstaller
    . ([scriptblock]::Create($copy))
    function Get-EatArchive { throw '意外連網' }
    Install-TraceForgeEat
}

# 準備結構完整的已安裝替身，檢查期間不得執行。
function New-Existing([string]$Directory, [string]$Omit) {
    [void][IO.Directory]::CreateDirectory($Directory)
    [void][IO.Directory]::CreateDirectory("$Directory/term")
    foreach ($key in $sources.Keys) {
        if ($key -ne $Omit) { [IO.File]::WriteAllText("$Directory/$key", $sources[$key]) }
    }
    foreach ($name in $generated) {
        if ($name -eq $Omit) { continue }
        [IO.File]::WriteAllText("$Directory/$name", '(error "不應載入")')
    }
}

# 用獨立的 Emacs 工作階段，只啟用指定的套件。
function Assert-EatActivation([string]$Folder) {
    $form = @'
(progn
  (setq package-user-dir (expand-file-name "..") package-directory-list nil
        package-archives nil package-quickstart nil native-comp-jit-compilation nil)
  (defvar ffap-c-path nil)
  (defvar ffap-c++-path nil)
  (require 'package)
  (package-load-descriptor default-directory)
  (unless (and (package-activate 'eat)
               (equal '(0 9 4) (package-desc-version (cadr (assq 'eat package-alist))))
               (require 'eat)
               (file-equal-p (locate-library "eat") (expand-file-name "eat.elc")))
    (error "eat 載入失敗")))
'@
    $info = [Diagnostics.ProcessStartInfo]::new("$emacs/bin/emacs.exe")
    $info.WorkingDirectory = $Folder
    $info.CreateNoWindow = $true
    $info.RedirectStandardError = $true
    $info.Environment['HOME'] = $fixture
    foreach ($key in 'EMACSLOADPATH','EMACSDATA','EMACSDOC','EMACSPATH','EMACSNATIVELOADPATH') {
        [void]$info.Environment.Remove($key)
    }
    foreach ($arg in '-Q','--batch','--init-directory',$fixture,'--eval',$form) { $info.ArgumentList.Add($arg) }
    $process = [Diagnostics.Process]::Start($info)
    $err = $process.StandardError.ReadToEndAsync()
    if (!$process.WaitForExit(20000) -or !$err.Wait(2000)) { throw '測試載入逾時' }
    if ($process.ExitCode) { throw "測試載入失敗 $($err.Result)" }
}

# 安裝的成功與失敗路徑都只使用本機資料。
function Test-FreshInstall {
    $data = New-TestArchive $main
    Invoke-EatCase '正確封裝交給 package.el 安裝' {
        Invoke-TestServer 'ok' $data
        foreach ($name in @($sources.Keys) + $generated) {
            if ((Get-Item -LiteralPath "$target/$name").Length -le 0) { throw "缺少 $name" }
        }
        Assert-EatActivation $target
        if ([IO.File]::ReadAllText("$target/eat.el") -cne $main) { throw '原始檔不符' }
        if (@(Get-ChildItem -LiteralPath $base -Force).Count -ne 1) { throw '留下暫存目錄' }
    }
    foreach ($kind in 'offline','timeout','redirect','large','digest','malformed','source') {
        Invoke-EatCase "不發布 $kind" {
            $bytes = $data
            $reason = '下載失敗'
            switch ($kind) {
                'digest' { $reason = '封裝摘要' }
                'large' { $bytes = [byte[]]::new(1048577) }
                'malformed' { $bytes = [byte[]]::new(20); $reason = '安裝失敗' }
                'source' { $bytes = New-TestArchive ($main + [char]10); $reason = '內容不符' }
            }
            Assert-InstallError $reason { Invoke-TestServer $kind $bytes }
            Assert-NoStage
        }
    }
    Invoke-EatCase '不載入其他套件且不更改個人設定' {
        $other = Join-Path $packages 'other-1.0'
        [void][IO.Directory]::CreateDirectory($other)
        [IO.File]::WriteAllText("$other/other-pkg.el", '(define-package "other" "1.0" "test")')
        $marker = $fixture.Replace('\', '/') + '/touched'
        $hook = '(with-temp-file "' + $marker + '" (insert "yes"))'
        [IO.File]::WriteAllText("$other/other-autoloads.el", $hook)
        Invoke-TestServer 'ok' $data
        if (![IO.File]::Exists("$target/eat.elc")) { throw '套件未安裝' }
        if ([IO.File]::Exists("$fixture/touched")) { throw '執行其他套件' }
        if ([IO.Path]::Exists("$fixture/.emacs.d")) { throw '建立個人設定目錄' }
        if ([IO.File]::ReadAllText("$fixture/.emacs") -cne '; personal') { throw '改寫個人設定' }
    }
}

# 已安裝的內容只檢查，不修補。
function Test-ExistingInstall {
    Invoke-EatCase '重跑略過、不連網' {
        New-Existing $target
        $before = (Get-Item -LiteralPath "$target/eat.el").LastWriteTimeUtc
        if ([string](Invoke-Existing) -notmatch '已安裝') { throw '未回報已安裝' }
        if ((Get-Item -LiteralPath "$target/eat.el").LastWriteTimeUtc -ne $before) { throw '重寫套件' }
    }
    foreach ($file in $sources.Keys) {
        Invoke-EatCase "不覆蓋 $file" {
            New-Existing $target
            [IO.File]::WriteAllText("$target/$file", 'other')
            Assert-InstallError '內容不符' { Invoke-Existing }
            if ([IO.File]::ReadAllText("$target/$file") -cne 'other') { throw '遭覆蓋' }
        }
    }
    foreach ($file in $generated) {
        Invoke-EatCase "空白檔案 $file" {
            New-Existing $target
            [IO.File]::WriteAllText("$target/$file", '')
            Assert-InstallError '內容不符' { Invoke-Existing }
            if ((Get-Item -LiteralPath "$target/$file").Length) { throw '遭修補' }
        }
    }
    foreach ($name in @($sources.Keys) + $generated) {
        Invoke-EatCase "缺少 $name" {
            New-Existing $target $name
            Assert-InstallError '內容不符' { Invoke-Existing }
            if ([IO.File]::Exists("$target/$name")) { throw '遭修補' }
        }
    }
    Invoke-EatCase '拒絕套件目錄接合點' {
        $outside = Join-Path $fixture 'outside'
        New-Existing $outside
        [void](New-Item -ItemType Junction -Path $target -Target $outside)
        Assert-InstallError '連結' { Invoke-Existing }
        if ([IO.File]::ReadAllText("$outside/eat.el") -cne $main) { throw '連結外原始檔變更' }
    }
}

# 不沿專用目錄及套件下的接合點寫入。
function Test-Links {
    Invoke-EatCase '拒絕 packages 接合點' {
        $env:LOCALAPPDATA = Join-Path $fixture ([guid]::NewGuid().ToString())
        $folder = [IO.Directory]::CreateDirectory("$env:LOCALAPPDATA/TraceForge")
        [void](New-Item -ItemType Junction -Path "$($folder.FullName)/packages" -Target $packages)
        Assert-InstallError '連結' { Invoke-Existing }
        if (Get-ChildItem -LiteralPath $packages -Force) { throw '修改外部目錄' }
    }
    Invoke-EatCase '拒絕 term 接合點' {
        [void][IO.Directory]::CreateDirectory($target)
        $outside = [IO.Directory]::CreateDirectory("$fixture/term")
        [void](New-Item -ItemType Junction -Path "$target/term" -Target $outside.FullName)
        Assert-InstallError '連結' { Invoke-Existing }
    }
}

$priorLocal = $env:LOCALAPPDATA
$priorHome = $env:HOME
try {
    $env:HOME = $fixture
    [IO.File]::WriteAllText("$fixture/.emacs", '; personal')
    Test-FreshInstall
    Test-ExistingInstall
    Test-Links
} finally {
    $env:LOCALAPPDATA = $priorLocal
    $env:HOME = $priorHome
}
$fixture
if ($failures.Count) { throw "$($failures.Count) 項測試失敗" }
