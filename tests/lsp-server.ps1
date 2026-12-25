#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-go-lsp.md
# 只供隔離 GUI 測試，以標準輸入輸出模擬語言服務。
param(
    [Parameter(Mandatory)][string]$Log,
    [ValidateSet('normal', 'hold', 'refuse', 'die', 'crash', 'ask', 'definition', 'navigation')][string]$Behavior = 'normal'
)
$ErrorActionPreference = 'Stop'
$stream = [Console]::OpenStandardInput()
$output = [Console]::OpenStandardOutput()
$utf8 = [Text.UTF8Encoding]::new($false, $true)

# 以位元組計算長度。每筆收到的訊息在測試專用檔案留一行。
function Read-Message {
    $header = [Text.StringBuilder]::new()
    while ($header.Length -lt 1024) {
        $byte = $stream.ReadByte()
        if ($byte -lt 0) { return $null }
        [void]$header.Append([char]$byte)
        if ($header.ToString().EndsWith("`r`n`r`n")) { break }
    }
    if ($header.ToString() -notmatch 'Content-Length: (\d+)') { throw '缺少內容長度' }
    $size = [int]$Matches[1]
    if ($size -gt 1048576) { throw '測試訊息過長' }
    $body = [byte[]]::new($size)
    $stream.ReadExactly($body, 0, $size)
    $json = $utf8.GetString($body)
    [IO.File]::AppendAllText($Log, $json + [char]10, $utf8)
    return ConvertFrom-Json -InputObject $json -AsHashtable -DateKind String
}

# 送出完整的 JSON-RPC 回應或通知。
function Send-Reply([hashtable]$Response) {
    $Response.jsonrpc = '2.0'
    $json = $utf8.GetBytes((ConvertTo-Json -InputObject $Response -Compress -Depth 12))
    $header = [Text.Encoding]::ASCII.GetBytes("Content-Length: $($json.Length)`r`n`r`n")
    $output.Write($header)
    $output.Write($json)
    $output.Flush()
}

# 模擬磁碟代號大小寫不同的通知與要求跨檔案操作的伺服器。
function Send-Diagnostics([string]$Uri) {
    $name = $Uri.Replace('%3A', ':').Replace('%3a', ':')
    $name = $name.Substring(0, 8) + $name.Substring(8, 1).ToUpperInvariant() + $name.Substring(9)
    $range = @{ start=@{line=0;character=0}; end=@{line=0;character=4} }
    $item = @{ range=$range; message='型別不符'; severity=1 }
    foreach ($target in $name, "$name.unmanaged") {
        Send-Reply @{ method='textDocument/publishDiagnostics'; params=@{ uri=$target; diagnostics=@($item) } }
    }
}

# 測試用戶端拒絕外部編輯、跳轉與會中斷輸入的對話框。
function Send-Questions {
    Send-Reply @{ id=101; method='window/showMessageRequest'; params=@{ type=2; message='dialog'; actions=@() } }
    Send-Reply @{ id=102; method='window/showDocument'; params=@{ uri='file:///Z:/none'; external=$false } }
    Send-Reply @{ id=103; method='workspace/applyEdit'; params=@{ edit=@{ changes=@{} } } }
}

$request = Read-Message
if ($request.method -ne 'initialize') { throw '缺少初始化要求' }
if ($Behavior -eq 'die') { exit 4 }
if ($Behavior -eq 'hold') { Start-Sleep -Seconds 20 }
if ($Behavior -eq 'refuse') {
    Send-Reply @{ id=$request.id; error=@{ code=-32002; message='測試拒絕初始化' } }
    exit 0
}
$capabilities = @{ textDocumentSync=1 }
if ($Behavior -eq 'navigation') {
    $capabilities.referencesProvider = $true
    $capabilities.implementationProvider = @{}
    $capabilities.typeDefinitionProvider = $true
}
Send-Reply @{ id=$request.id; result=@{ capabilities=$capabilities } }
while ($null -ne ($message = Read-Message)) {
    if ($Behavior -eq 'definition' -and $message.method -eq 'textDocument/definition') { exit 3 }
    if ($message.method -eq 'textDocument/didOpen') {
        Send-Diagnostics $message.params.textDocument.uri
        if ($Behavior -eq 'ask') { Send-Questions }
        if ($Behavior -eq 'crash') { Start-Sleep -Milliseconds 300; exit 2 }
    }
    if ($message.method -eq 'textDocument/didChange') {
        Send-Reply @{ method='textDocument/publishDiagnostics'; params=@{
            uri=$message.params.textDocument.uri; version=$message.params.textDocument.version; diagnostics=@()
        } }
    }
}
