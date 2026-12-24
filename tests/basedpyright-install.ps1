#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-basedpyright-install.md
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../scripts/install-basedpyright.ps1')
$fixture = [IO.Directory]::CreateTempSubdirectory('TF-Python 安裝 [A] ').FullName
$version = 'basedpyright-1.40.3'
$record = "$version.dist-info/RECORD"
$entry = 'basedpyright/langserver.index.js'
$library = 'basedpyright/dist/pyright-langserver.js'
$url = 'https://files.pythonhosted.org/packages/95/53/2dcb03b2e94448588a1df2c37538426b543478c195d9a6e5814bd03375da/basedpyright-1.40.3-py3-none-any.whl'
$failures = [Collections.Generic.List[string]]::new()

# 保留 HttpClient 本身的狀態碼與長度處理，只替換傳輸層。
Add-Type -TypeDefinition @'
using System;
using System.Net.Http;
using System.Net;
using System.Threading;
using System.Threading.Tasks;
public sealed class BasedpyrightFixture : HttpClientHandler {
    public byte[] Data;
    public int Code = 200;
    public int Calls;
    public string Url;
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage r, CancellationToken token) {
        Calls++;
        Url = r.RequestUri.AbsoluteUri;
        if (AllowAutoRedirect) throw new InvalidOperationException("未停用重新導向");
        var reply = new HttpResponseMessage((HttpStatusCode)Code);
        reply.Content = new ByteArrayContent(Data);
        if (Code == 302) reply.Headers.Location = new Uri("https://example.invalid/new");
        return Task.FromResult(reply);
    }
}
'@

# 不建立網路連線。
function New-BasedpyrightHandler { return $handler }

# 產生測試封裝的 SHA-256。
function Get-WheelDigest([byte[]]$Data) {
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Data))
}

# 只以記憶體建立測試用 wheel。
function New-Wheel([hashtable]$Files) {
    $stream = [IO.MemoryStream]::new()
    $zip = [IO.Compression.ZipArchive]::new($stream, 'Create', $true)
    try {
        foreach ($path in $Files.Keys) {
            $file = $zip.CreateEntry($path).Open()
            $file.Write($Files[$path])
            $file.Dispose()
        }
    } finally { $zip.Dispose() }
    try { return ,$stream.ToArray() } finally { $stream.Dispose() }
}

# 從測試資料獨立建立未填補的 URL 安全摘要。
function New-WheelPlan {
    $files = @{}
    $lines = foreach ($name in $entry,$library) {
        $bytes = [Text.Encoding]::UTF8.GetBytes("throw new Error('$name')")
        $files[$name] = $bytes
        $hash = [Convert]::ToBase64String([Security.Cryptography.SHA256]::HashData($bytes))
        $digest = $hash.TrimEnd('=').Replace('+','-').Replace('/','_')
        "$name,sha256=$digest,$($bytes.Length)"
    }
    $files[$record] = [Text.Encoding]::UTF8.GetBytes((($lines + "$record,,") -join "`n") + "`n")
    $handler.Data = New-Wheel $files
    return @{Directory=$version; Url=$url; Hash=(Get-WheelDigest $handler.Data)
             RecordHash=(Get-WheelDigest $files[$record]); Limit=16MB; Timeout=30}
}

# 每個案例使用全新的目錄與 HTTP 回應。
function Test-Wheel([string]$Title, [scriptblock]$Case) {
    $runtime = Join-Path $fixture ([guid]::NewGuid())
    $tools = Join-Path $runtime 'tools'
    $target = Join-Path $tools $version
    $handler = [BasedpyrightFixture]::new()
    $plan = New-WheelPlan
    try {
        & $Case
        "PASS $Title"
    } catch {
        $failures.Add($Title)
        "FAIL $Title $($_.Exception.Message) $($_.ScriptStackTrace)"
    } finally { $handler.Dispose() }
}

# 必須因指定原因拒絕，且不得發布部分內容。
function Assert-WheelFailure([string]$Pattern, [switch]$Existing) {
    $rejected = $false
    try { Install-Basedpyright $runtime $plan } catch {
        if ($_.Exception.Message -notmatch $Pattern) { throw }
        $rejected = $true
    }
    if (!$rejected) { throw '未拒絕安裝' }
    if (!$Existing -and [IO.Path]::Exists($target)) { throw '意外發布目標' }
}

Test-Wheel '固定 PyPI wheel、兩份摘要、大小與逾時' {
    $actual = Get-BasedpyrightPlan
    if ($actual.Url -cne $url -or $actual.Directory -cne $version) { throw '來源或版本錯誤' }
    if ($actual.Hash -cne 'EAD5357F9B30F372479EF0F281D2CD386275A109D14F3ED1BFAFFF37DD5ED718' -or
        $actual.RecordHash -cne '26CDBFDCC83EEAB6D49332D3D24B0A1776D538A86EF25BDCD5FDD888D96FA5AE') { throw '摘要錯誤' }
    if ($actual.Limit -ne 16MB -or $actual.Timeout -ne 30) { throw '大小或時間限制錯誤' }
}

Test-Wheel '安裝並重跑，保留時間戳且只下載一次' {
    Install-Basedpyright $runtime $plan
    $time = [datetime]::new(2020,1,1,0,0,0,[DateTimeKind]::Utc)
    foreach ($name in $record,$entry,$library) { [IO.File]::SetLastWriteTimeUtc("$target/$name", $time) }
    Install-Basedpyright $runtime $plan
    if ($handler.Calls -ne 1 -or $handler.Url -cne $url) { throw '下載次數或位置錯誤' }
    foreach ($name in $record,$entry,$library) {
        if ([IO.File]::GetLastWriteTimeUtc("$target/$name") -ne $time) { throw "覆寫 $name" }
    }
}

Test-Wheel '拒絕重新導向' {
    $handler.Code = 302
    Assert-WheelFailure '302'
}
Test-Wheel '拒絕過大的下載' {
    $plan.Limit = 32
    Assert-WheelFailure '下載'
}
Test-Wheel '拒絕損壞的封裝' {
    $handler.Data[0] = 0
    Assert-WheelFailure '封裝摘要'
}
Test-Wheel '拒絕越界路徑' {
    $handler.Data = New-Wheel @{'../outside' = [byte[]](1,2)}
    $plan.Hash = Get-WheelDigest $handler.Data
    Assert-WheelFailure '解壓|路徑'
    if ([IO.Directory]::GetFiles($runtime, 'outside', 'AllDirectories').Length) { throw '越界寫入' }
}

Test-Wheel '解壓後核對失敗只清理自己的暫存目錄' {
    $other = Join-Path $runtime '.basedpyright-11111111111111111111111111111111'
    [void][IO.Directory]::CreateDirectory($other)
    [IO.File]::WriteAllText("$other/keep", '保留')
    $plan.RecordHash = '0' * 64
    Assert-WheelFailure 'RECORD'
    if ([IO.File]::ReadAllText("$other/keep") -cne '保留') { throw '誤清理' }
    $remains = [IO.Directory]::GetFiles($runtime, '*', 'AllDirectories')
    if ($remains.Length -ne 1) { throw '留下暫存檔' }
    if ([IO.Directory]::GetDirectories($runtime, '.basedpyright-*').Length -ne 1) { throw '留下暫存目錄' }
}
Test-Wheel '既有安裝缺檔不補裝' {
    Install-Basedpyright $runtime $plan
    [IO.File]::Move("$target/$library", "$runtime/held")
    Assert-WheelFailure '缺少' -Existing
    if ($handler.Calls -ne 1 -or [IO.File]::Exists("$target/$library")) { throw '補裝' }
}
Test-Wheel '既有檔案被等長替換' {
    Install-Basedpyright $runtime $plan
    $f = "$target/$library"
    $bytes = [IO.File]::ReadAllBytes($f)
    $bytes[0] = 65
    [IO.File]::WriteAllBytes($f, $bytes)
    Assert-WheelFailure '內容|摘要' -Existing
    if ($handler.Calls -ne 1 -or [IO.File]::ReadAllBytes($f)[0] -ne 65) { throw '覆寫' }
}
Test-Wheel '拒絕額外檔案' {
    Install-Basedpyright $runtime $plan
    [IO.File]::WriteAllText("$target/extra.js", '保留')
    Assert-WheelFailure '額外' -Existing
    if ([IO.File]::ReadAllText("$target/extra.js") -cne '保留') { throw '移除' }
}
Test-Wheel '既有清單遭修改' {
    Install-Basedpyright $runtime $plan
    [IO.File]::WriteAllText("$target/$record", '保留')
    Assert-WheelFailure 'RECORD' -Existing
    if ([IO.File]::ReadAllText("$target/$record") -cne '保留') { throw '覆寫' }
}
foreach ($where in 'runtime','tools','target','inside') {
    Test-Wheel "拒絕目錄接合點 $where" {
        $sink = Join-Path $fixture ([guid]::NewGuid())
        [void][IO.Directory]::CreateDirectory($sink)
        $path = switch ($where) {
            'runtime' { $runtime }
            'tools' { $tools }
            'target' { $target }
            'inside' { "$target/$version.dist-info" }
        }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [void](New-Item -ItemType Junction -Path $path -Target $sink)
        Assert-WheelFailure '連結' -Existing
        if ($handler.Calls -or [IO.Directory]::GetFileSystemEntries($sink).Length) { throw '下載或寫入' }
    }
}
if ($failures.Count) { throw "失敗 $($failures.Count) 項" }
