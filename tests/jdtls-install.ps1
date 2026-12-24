#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-jdtls-install.md
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../scripts/install-jdtls.ps1')
$fixture = [IO.Directory]::CreateTempSubdirectory('TF-Java 安裝 [A] ').FullName
$version = 'jdtls-1.63.0'
$url = 'https://download.eclipse.org/jdtls/milestones/1.63.0/jdt-language-server-1.63.0-202610191322.tar.gz'
$failures = [Collections.Generic.List[string]]::new()

# 模擬回應與逾時，保留 HttpClient 的限制檢查。
Add-Type -TypeDefinition @'
using System;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
// 只回應記憶體內的封裝，記錄每次要求。
public sealed class JdtlsFixture : HttpClientHandler {
    // 合成封裝內容。
    public byte[] Data;
    // 模擬的 HTTP 狀態碼。
    public int Code = 200;
    // 是否等到逾時取消。
    public bool Stall;
    // 收到的要求總數。
    public int Calls;
    // 最後一次要求的完整網址。
    public string Url;
    // 拒絕跟隨重新導向，不建立網路連線。
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken token) {
        Calls++;
        Url = r.RequestUri.AbsoluteUri;
        if (AllowAutoRedirect) throw new InvalidOperationException("未停用重新導向");
        if (Stall) await Task.Delay(Timeout.Infinite, token);
        var reply = new HttpResponseMessage((HttpStatusCode)Code);
        reply.Content = new ByteArrayContent(Data);
        if (Code == 302) reply.Headers.Location = new Uri("https://example.invalid/new");
        return reply;
    }
}
'@

# 以本次模擬回應取代實際連線。
function New-JdtlsHandler { return $handler }

# 計算合成資料的 SHA-256。
function Get-FixtureHash([byte[]]$Bytes) {
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes))
}

# 在記憶體中寫入一個檔案項目。
function Write-FixtureFile($Writer, [string]$Name, [string]$Content) {
    $entry = [System.Formats.Tar.PaxTarEntry]::new('RegularFile', $Name)
    $entry.DataStream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($Content), $false)
    try { $Writer.WriteEntry($entry) }
    finally { $entry.DataStream.Dispose() }
}

# 產生含空目錄、大小寫排序差異及選用失敗條件的封裝。
function New-JdtlsArchive([string]$Fault) {
    $bytes = [IO.MemoryStream]::new()
    $gzip = [IO.Compression.GZipStream]::new($bytes, [IO.Compression.CompressionMode]::Compress, $true)
    $tar = [System.Formats.Tar.TarWriter]::new($gzip)
    try {
        $tar.WriteEntry([System.Formats.Tar.PaxTarEntry]::new('Directory', 'empty/sub/'))
        Write-FixtureFile $tar 'plugins/a.jar' '甲'
        Write-FixtureFile $tar 'plugins/Z.jar' '乙'
        if ($Fault -eq 'escape') { Write-FixtureFile $tar '../outside' '丙' }
        if ($Fault -eq 'link') {
            $link = [System.Formats.Tar.PaxTarEntry]::new('SymbolicLink', 'alias')
            $link.LinkName = 'plugins/a.jar'
            $tar.WriteEntry($link)
        }
    } finally { $tar.Dispose() }
    try { return ,$bytes.ToArray() } finally { $bytes.Dispose() }
}

# 固定預期順序與空目錄，獨立組出目錄摘要。
function New-JdtlsFixturePlan {
    $a = Get-FixtureHash ([Text.Encoding]::UTF8.GetBytes('甲'))
    $z = Get-FixtureHash ([Text.Encoding]::UTF8.GetBytes('乙'))
    $entries = "- empty/`n- empty/sub/`n- plugins/`n$z plugins/Z.jar`n$a plugins/a.jar`n"
    $handler.Data = New-JdtlsArchive
    return @{
        Directory = $version
        Url = $url
        Hash = Get-FixtureHash $handler.Data
        TreeHash = Get-FixtureHash ([Text.Encoding]::UTF8.GetBytes($entries))
        Limit = 64MB
        Timeout = 3
    }
}

# 每個案例獨立使用新的目錄與傳輸層。
function Test-Jdtls([string]$Title, [scriptblock]$Case) {
    $runtime = Join-Path $fixture ([guid]::NewGuid())
    $tools = Join-Path $runtime 'tools'
    $target = Join-Path $tools $version
    $handler = [JdtlsFixture]::new()
    $plan = New-JdtlsFixturePlan
    try {
        & $Case
        "PASS $Title"
    } catch {
        $failures.Add($Title)
        "FAIL $Title $($_.Exception.Message) $($_.ScriptStackTrace)"
    } finally { $handler.Dispose() }
}

# 核對失敗原因，既有安裝不可觸發下載，新安裝不可發布或留下暫存。
function Assert-JdtlsFailure([string]$Pattern, [switch]$Existing) {
    $message = $null
    try { $null = Install-Jdtls $runtime $plan } catch {
        if ($_.Exception.Message -notmatch $Pattern) { throw }
        $message = $_.Exception.Message
    }
    if (!$message) { throw '未拒絕安裝' }
    if ($Existing) {
        if ($handler.Calls -ne 1 -or !$message.Contains($target)) { throw '下載或未指明位置' }
        if ($message -notmatch '移走.*重.*安裝') { throw '缺少修復方式' }
        return
    }
    if ($message.Contains('移走')) { throw '提示移走暫存' }
    if ([IO.Path]::Exists($target)) { throw '發布未核對的內容' }
    if ([IO.Directory]::Exists($runtime) -and [IO.Directory]::GetDirectories($runtime, '.jdtls-*').Length) {
        throw '留下暫存'
    }
}

Test-Jdtls '官方版本、兩個摘要與限制' {
    $actual = Get-JdtlsPlan
    if ($actual.Directory -cne $version -or $actual.Url -cne $url) { throw '版本或網址不符' }
    if ($actual.Hash -cne 'B1F2ABE0B3CCCB462CF64FB4A5587C7D09DF60CF8BE7748B152CBD89D018BDC4' -or
        $actual.TreeHash -cne '75BD6E76F29CAB118FEB6E8823C3454E0DA21A58952615C67DE86E3C031EBA87') { throw '摘要不符' }
    if ($actual.Limit -ne 64MB -or $actual.Timeout -ne 180) { throw '下載限制不符' }
}
Test-Jdtls '中文目錄安裝，離線重跑保留原檔與空目錄' {
    $installed = Install-Jdtls $runtime $plan
    $time = [datetime]::new(2020,1,1,0,0,0,[DateTimeKind]::Utc)
    [IO.File]::SetLastWriteTimeUtc("$target/plugins/Z.jar", $time)
    $verified = Install-Jdtls $runtime $plan
    if ($installed -cne "已安裝 jdtls  $target" -or $verified -cne "已核對 jdtls  $target") { throw '結果不符' }
    if ($handler.Calls -ne 1 -or $handler.Url -cne $url) { throw '下載次數或位置錯誤' }
    if ([IO.File]::GetLastWriteTimeUtc("$target/plugins/Z.jar") -ne $time) { throw '覆寫' }
    if (![IO.Directory]::Exists("$target/empty/sub")) { throw '遺漏空目錄' }
}
Test-Jdtls '拒絕封裝摘要不符' {
    $handler.Data[0] = 0
    Assert-JdtlsFailure '封裝摘要不符'
}
Test-Jdtls '拒絕重新導向' {
    $handler.Code = 302
    Assert-JdtlsFailure '302'
}
Test-Jdtls '下載達到逾時限制' {
    $handler.Stall = $true
    $plan.Timeout = 1
    Assert-JdtlsFailure '下載失敗.*(1000|1 |逾時|timeout)'
}
Test-Jdtls '超過大小限制' {
    $plan.Limit = 16
    Assert-JdtlsFailure '下載失敗'
}
Test-Jdtls '已通過摘要但不是有效的 gzip' {
    $handler.Data = [byte[]](65,66,67,68)
    $plan.Hash = Get-FixtureHash $handler.Data
    Assert-JdtlsFailure '解壓'
}
Test-Jdtls '拒絕越界路徑' {
    $handler.Data = New-JdtlsArchive 'escape'
    $plan.Hash = Get-FixtureHash $handler.Data
    Assert-JdtlsFailure '解壓'
    if ([IO.Path]::Exists("$runtime/outside")) { throw '寫入上層' }
}
Test-Jdtls '連結無法展開或展開後拒絕' {
    $handler.Data = New-JdtlsArchive 'link'
    $plan.Hash = Get-FixtureHash $handler.Data
    Assert-JdtlsFailure '連結|解壓'
}
Test-Jdtls '首次安裝目錄摘要不符，只清除暫存' {
    [void][IO.Directory]::CreateDirectory($runtime)
    [IO.File]::WriteAllText("$runtime/keep", '留')
    $plan.TreeHash = '0' * 64
    Assert-JdtlsFailure '安裝內容不符'
    if ([IO.File]::ReadAllText("$runtime/keep") -cne '留') { throw '誤清理' }
}
Test-Jdtls '既有安裝缺檔不修補' {
    $null = Install-Jdtls $runtime $plan
    [IO.File]::Move("$target/plugins/a.jar", "$runtime/saved")
    Assert-JdtlsFailure '安裝內容不符' -Existing
    if ([IO.Path]::Exists("$target/plugins/a.jar")) { throw '自動補檔' }
}
Test-Jdtls '既有檔案等長替換不覆寫' {
    $null = Install-Jdtls $runtime $plan
    [IO.File]::WriteAllText("$target/plugins/a.jar", '改')
    Assert-JdtlsFailure '安裝內容不符' -Existing
    if ([IO.File]::ReadAllText("$target/plugins/a.jar") -cne '改') { throw '覆寫' }
}
Test-Jdtls '保留額外檔案並拒絕安裝' {
    $null = Install-Jdtls $runtime $plan
    [IO.File]::WriteAllText("$target/extra", '留')
    Assert-JdtlsFailure '安裝內容不符' -Existing
    if ([IO.File]::ReadAllText("$target/extra") -cne '留') { throw '刪除檔案' }
}
Test-Jdtls '保留額外空目錄並拒絕安裝' {
    $null = Install-Jdtls $runtime $plan
    [void][IO.Directory]::CreateDirectory("$target/extra")
    Assert-JdtlsFailure '安裝內容不符' -Existing
    if (![IO.Directory]::Exists("$target/extra")) { throw '刪除目錄' }
}
foreach ($where in 'runtime','tools','target','inside') {
    Test-Jdtls "拒絕目錄接合點 $where" {
        $sink = Join-Path $fixture ([guid]::NewGuid())
        [void][IO.Directory]::CreateDirectory($sink)
        $path = switch ($where) {
            'runtime' { $runtime }
            'tools' { $tools }
            'target' { $target }
            'inside' { "$target/plugins" }
        }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [void](New-Item -ItemType Junction -Path $path -Target $sink)
        $message = $null
        try { $null = Install-Jdtls $runtime $plan } catch { $message = $_.Exception.Message }
        if ($message -notmatch '連結') { throw "未拒絕連結 $message" }
        if ($handler.Calls -or [IO.Directory]::GetFileSystemEntries($sink).Length) { throw '下載或寫入' }
    }
}
if ($failures.Count) { throw "失敗 $($failures.Count) 項" }
