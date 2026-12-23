#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-go-install.md
$ErrorActionPreference = 'Stop'
$installer = Join-Path $PSScriptRoot '../scripts/install-go-mode.ps1'
$original = [IO.File]::ReadAllText($installer)
$emacs = Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'
if (![IO.File]::Exists("$emacs/bin/emacs.exe")) { throw '測試需要專用的 GNU Emacs 31.1' }
$original = $original.Replace('Join-Path $runtime ''emacs-31.1/bin/emacs.exe''', "'$($emacs.Replace("'", "''"))/bin/emacs.exe'")
$fixture = [IO.Directory]::CreateTempSubdirectory('TF-Go-').FullName
$package = 'go-mode-1.6.0'
$main = @'
;;; go-mode.el --- Test mode -*- lexical-binding: t; -*-
;;;###autoload
(defun go-mode () (interactive))
(provide 'go-mode)
;;; go-mode.el ends here
'@
$main = $main.ReplaceLineEndings("`n") + [char]10
$failures = [Collections.Generic.List[string]]::new()
$archiveHash = 'FEE5B3200E267EC1D4B4F7D0ABC5940E1826414F80F53AAA72FDB5837F88B752'
$sourceHash = '6FDF473D2D05EF0E1E968A9485A61A0700FDAD1E2AB6CF8A85506DD19496B716'
$sourceUrl = 'https://stable.melpa.org/packages/go-mode-1.6.0.tar'

# 不經外部命令，產生可供 package.el 安裝的本機替身。
function New-TestArchive([string]$Code) {
    $memory = [IO.MemoryStream]::new()
    $writer = [System.Formats.Tar.TarWriter]::new($memory, $true)
    $files = @{
        'go-mode.el' = $Code
        'go-mode-pkg.el' = "(define-package ""go-mode"" ""1.6.0"" ""test"" '((emacs ""26.1"")))" + [char]10
    }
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

# 每項測試使用各自的目錄，只共用實際 Emacs 安裝。
function Invoke-GoCase([string]$Title, [scriptblock]$Check) {
    $env:LOCALAPPDATA = Join-Path $fixture ('測試 [A] & ' + [guid]::NewGuid())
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
        $copy = $original.Replace($archiveHash, (Get-TestDigest $Data)).Replace($sourceUrl, $url)
        $copy = $copy.Replace($sourceHash, (Get-TestDigest ([Text.Encoding]::UTF8.GetBytes($main))))
        if ($Case -eq 'digest') { $copy = $copy.Replace((Get-TestDigest $Data), $archiveHash) }
        if ($Case -eq 'timeout') { $copy = $copy.Replace('FromSeconds(20)', 'FromMilliseconds(700)') }
        if ($copy.Contains('https://')) { throw '替身仍有外部網址' }
        $copy = $copy.Replace('FromSeconds(20)', 'FromSeconds(3)')
        . ([scriptblock]::Create($copy))
        Install-TraceForgeGoMode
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
    $copy = $original.Replace($sourceHash, (Get-TestDigest ([Text.Encoding]::UTF8.GetBytes($main))))
    . ([scriptblock]::Create($copy))
    function Get-GoModeArchive { throw '意外連網' }
    Install-TraceForgeGoMode
}

# 準備結構完整的已安裝替身，檢查期間不得執行。
function New-Existing([string]$Directory, [string]$Omit) {
    [void][IO.Directory]::CreateDirectory($Directory)
    if ($Omit -ne 'go-mode.el') { [IO.File]::WriteAllText("$Directory/go-mode.el", $main) }
    foreach ($name in 'go-mode-pkg.el','go-mode-autoloads.el','go-mode.elc') {
        if ($name -eq $Omit) { continue }
        [IO.File]::WriteAllText("$Directory/$name", '(error "Do not load")')
    }
}

# 安裝的成功與失敗路徑都只使用本機資料。
function Test-FreshInstall {
    $data = New-TestArchive $main
    Invoke-GoCase '正確封裝交給 package.el 安裝' {
        Invoke-TestServer 'ok' $data
        foreach ($name in 'go-mode.el','go-mode-pkg.el','go-mode-autoloads.el','go-mode.elc') {
            if ((Get-Item -LiteralPath "$target/$name").Length -le 0) { throw "缺少 $name" }
        }
        if ([IO.File]::ReadAllText("$target/go-mode.el") -cne $main) { throw '原始檔不符' }
        if (@(Get-ChildItem -LiteralPath $base -Force).Count -ne 1) { throw '留下暫存目錄' }
    }
    foreach ($kind in 'offline','timeout','redirect','large','digest','malformed','source') {
        Invoke-GoCase "不發布 $kind" {
            $bytes = $data
            $reason = '下載失敗'
            switch ($kind) {
                'digest' { $reason = '封裝摘要' }
                'large' { $bytes = [byte[]]::new(122881) }
                'malformed' { $bytes = [byte[]]::new(20); $reason = '安裝失敗' }
                'source' { $bytes = New-TestArchive ($main + [char]10); $reason = '內容不符' }
            }
            Assert-InstallError $reason { Invoke-TestServer $kind $bytes }
            Assert-NoStage
        }
    }
    Invoke-GoCase '不載入其他套件且不更改個人設定' {
        $other = Join-Path $packages 'other-1.0'
        [void][IO.Directory]::CreateDirectory($other)
        [IO.File]::WriteAllText("$other/other-pkg.el", '(define-package "other" "1.0" "test")')
        $marker = $fixture.Replace('\', '/') + '/touched'
        $hook = '(with-temp-file "' + $marker + '" (insert "yes"))'
        [IO.File]::WriteAllText("$other/other-autoloads.el", $hook)
        Invoke-TestServer 'ok' $data
        if (![IO.File]::Exists("$target/go-mode.elc")) { throw '套件未安裝' }
        if ([IO.File]::Exists("$fixture/touched")) { throw '執行其他套件' }
        if ([IO.Path]::Exists("$fixture/.emacs.d")) { throw '建立個人設定目錄' }
        if ([IO.File]::ReadAllText("$fixture/.emacs") -cne '; personal') { throw '改寫個人設定' }
    }
}

# 已安裝的內容只檢查，不修補。
function Test-ExistingInstall {
    Invoke-GoCase '重跑略過、不連網' {
        New-Existing $target
        if ([string](Invoke-Existing) -notmatch '已安裝') { throw '未回報已安裝' }
    }
    Invoke-GoCase '不覆蓋不同內容' {
        New-Existing $target
        [IO.File]::WriteAllText("$target/go-mode.el", 'other')
        Assert-InstallError '內容不符' { Invoke-Existing }
        if ([IO.File]::ReadAllText("$target/go-mode.el") -cne 'other') { throw '遭覆蓋' }
    }
    foreach ($name in 'go-mode.el','go-mode-pkg.el','go-mode-autoloads.el','go-mode.elc') {
        Invoke-GoCase "缺少 $name" {
            New-Existing $target $name
            Assert-InstallError '內容不符' { Invoke-Existing }
            if ([IO.File]::Exists("$target/$name")) { throw '遭修補' }
        }
    }
    Invoke-GoCase '拒絕套件目錄接合點' {
        $outside = Join-Path $fixture 'outside'
        New-Existing $outside
        [void](New-Item -ItemType Junction -Path $target -Target $outside)
        Assert-InstallError '連結' { Invoke-Existing }
        if ([IO.File]::ReadAllText("$outside/go-mode.el") -cne $main) { throw '連結外原始檔變更' }
    }
}

$priorLocal = $env:LOCALAPPDATA
$priorHome = $env:HOME
try {
    $env:HOME = $fixture
    [IO.File]::WriteAllText("$fixture/.emacs", '; personal')
    Test-FreshInstall
    Test-ExistingInstall
} finally {
    $env:LOCALAPPDATA = $priorLocal
    $env:HOME = $priorHome
}
$fixture
if ($failures.Count) { throw "$($failures.Count) 項測試失敗" }
