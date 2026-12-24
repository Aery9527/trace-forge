#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-completion-install.md
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../scripts/install-completion.ps1')
$fixture = [IO.Directory]::CreateTempSubdirectory('TF-補全 [A] ').FullName
$emacs = Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1/bin/emacs.exe'
$group = 'completion-1.3.1-1.5.4'
$first = 'posframe-1.5.4'
$second = 'company-1.3.1'
$origin = 'https://elpa.gnu.org/packages/'
$archives = @{}
$failures = [Collections.Generic.List[string]]::new()

# 所有測試只提供記憶體中的本機封裝。
function Get-CompletionBytes([string]$Url, [long]$Limit) {
    if (!$archives.ContainsKey($Url)) { throw "禁止下載 $Url" }
    if ($archives[$Url].Length -gt $Limit) { throw '超過大小限制' }
    return ,$archives[$Url]
}

# 建立供 package.el 實際編譯的套件。
function New-FixtureArchive([string]$Directory, [hashtable]$Files) {
    $memory = [IO.MemoryStream]::new()
    $writer = [System.Formats.Tar.TarWriter]::new($memory, $true)
    try {
        foreach ($name in $Files.Keys) {
            $entry = [System.Formats.Tar.UstarTarEntry]::new('RegularFile', "$Directory/$name")
            $entry.DataStream = [IO.MemoryStream]::new($Files[$name])
            $writer.WriteEntry($entry)
            $entry.DataStream.Dispose()
        }
    } finally { $writer.Dispose() }
    try { return ,$memory.ToArray() } finally { $memory.Dispose() }
}

# 與正式安裝無關的測試摘要。
function Get-FixtureDigest([byte[]]$Bytes) {
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes))
}

# 兩包有實際的安裝順序相依性。
function New-FixturePlan {
    $packages = @()
    foreach ($directory in $first,$second) {
        $name,$version = $directory.Split('-')
        $requires = if ($directory -eq $second) { '((posframe "1.5.1"))' } else { 'nil' }
        $pkg = "(define-package ""$name"" ""$version"" ""test"" '$requires)`n"
        $files = @{"$name-pkg.el" = [Text.Encoding]::UTF8.GetBytes($pkg)}
        $sources = @{}
        $names = if ($directory -eq $second) { $name,'company-capf','company-childframe' } else { $name }
        foreach ($id in $names) {
            $code = ";;; $id.el --- Test -*- lexical-binding: t; -*-`n(provide '$id)`n;;; $id.el ends here`n"
            $files["$id.el"] = [Text.Encoding]::UTF8.GetBytes($code)
            $sources["$id.el"] = Get-FixtureDigest $files["$id.el"]
        }
        $url = "$origin$directory.tar"
        $archives[$url] = New-FixtureArchive $directory $files
        $packages += @{Name=$name; Directory=$directory; Url=$url; Limit=102400
                       Hash=(Get-FixtureDigest $archives[$url]); Sources=$sources}
    }
    $packages
}

# 每個案例使用各自的套件組與本機來源。
function Test-CompletionInstall([string]$Title, [scriptblock]$Case) {
    $runtime = Join-Path $fixture ([guid]::NewGuid())
    $target = Join-Path $runtime "packages/$group"
    [void][IO.Directory]::CreateDirectory($runtime)
    $archives.Clear()
    $plan = New-FixturePlan
    try {
        & $Case
        "PASS $Title"
    } catch {
        $failures.Add($Title)
        "FAIL $Title $($_.Exception.Message) $($_.ScriptStackTrace)"
    }
}

# 拒絕安裝時須對應預期原因。
function Assert-CompletionFailure([string]$Pattern) {
    try { Install-CompletionGroup $runtime $emacs $plan } catch {
        if ($_.Exception.Message -notmatch $Pattern) { throw }
        return
    }
    throw '應拒絕安裝'
}

Test-CompletionInstall '固定 GNU ELPA 順序、下載上限及封裝摘要' {
    $actual = @(Get-CompletionPlan)
    if ($actual.Count -ne 2) { throw '封裝數量' }
    if ($actual[0].Url -cne "$origin$first.tar" -or $actual[1].Url -cne "$origin$second.tar") { throw '順序或來源' }
    if ($actual[0].Limit -ne 153600 -or $actual[1].Limit -ne 2560000) { throw '大小' }
    if ($actual[0].Hash -cne '9FAF005AFE58C0F32E3A36FA26EB1611B5A4B1CF93A47D5EE5F65F0B50958B30' -or
        $actual[1].Hash -cne '7ED669461827F9EB4657A17112007243BCB67A0742BA6B5645C1CF8A02612BDF') { throw '摘要' }
}
Test-CompletionInstall '離線編譯兩包後同時發布，再次安裝免下載' {
    Install-CompletionGroup $runtime $emacs $plan
    foreach ($file in "$first/posframe.elc","$second/company-capf.elc","$second/company-childframe.elc") {
        if (![IO.File]::Exists("$target/$file")) { throw "缺少 $file" }
    }
    $archives.Clear()
    Install-CompletionGroup $runtime $emacs $plan
}
Test-CompletionInstall '第二包封裝損壞時不發布第一包' {
    $archives["$origin$second.tar"][0] = 0
    Assert-CompletionFailure '封裝摘要'
    if ([IO.Path]::Exists($target)) { throw '目標不應存在' }
}
Test-CompletionInstall '第二包安裝後的子視窗來源摘要錯誤不發布' {
    $plan[1].Sources['company-childframe.el'] = '不符'
    Assert-CompletionFailure 'company-childframe.el'
    if ([IO.Directory]::GetDirectories($runtime, '.completion-*').Length) { throw '殘留暫存目錄' }
    if ([IO.Path]::Exists($target)) { throw '目標不應存在' }
}
Test-CompletionInstall '已有單包不修補' {
    [void][IO.Directory]::CreateDirectory("$target/$first")
    $archives.Clear()
    Assert-CompletionFailure '套件內容'
    if (![IO.Directory]::Exists("$target/$first") -or [IO.Path]::Exists("$target/$second")) { throw '覆蓋' }
}
Test-CompletionInstall '既有原始檔變更不覆寫' {
    Install-CompletionGroup $runtime $emacs $plan
    $file = "$target/$second/company.el"
    [IO.File]::WriteAllText($file, '保留')
    $archives.Clear()
    Assert-CompletionFailure 'company.el'
    if ([IO.File]::ReadAllText($file) -cne '保留') { throw '已覆寫' }
}
Test-CompletionInstall '拒絕目標目錄接合點' {
    $sink = Join-Path $runtime '保留'
    [void][IO.Directory]::CreateDirectory($sink)
    [void][IO.Directory]::CreateDirectory((Split-Path $target))
    [void](New-Item -ItemType Junction -Path $target -Target $sink)
    $archives.Clear()
    Assert-CompletionFailure '連結'
    if ([IO.Directory]::GetFileSystemEntries($sink).Length) { throw '不應寫入' }
}
if ($failures.Count) { throw "失敗 $($failures.Count) 項" }
