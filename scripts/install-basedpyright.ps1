#requires -Version 7.6
<#
.SYNOPSIS
安裝 TraceForge 專用的 basedpyright 語言服務檔案。
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'tool-install.ps1')

# 固定 PyPI 封裝和其中的檔案清單，離線重跑也能核對。
function Get-BasedpyrightPlan {
    $name = 'basedpyright-1.40.3'
    $source = 'https://files.pythonhosted.org/packages/95/53/2dcb03b2e94448588a1df2c37538426b543478c195d9a6e5814bd03375da/'
    return @{
        Directory = $name
        Url = "$source$name-py3-none-any.whl"
        Hash = 'EAD5357F9B30F372479EF0F281D2CD386275A109D14F3ED1BFAFFF37DD5ED718'
        RecordHash = '26CDBFDCC83EEAB6D49332D3D24B0A1776D538A86EF25BDCD5FDD888D96FA5AE'
        Limit = 16MB
        Timeout = 30
    }
}

# 建立每次下載專用的傳輸層。
function New-BasedpyrightHandler { [Net.Http.HttpClientHandler]::new() }

# 以固定版本清單中的 URL 安全 Base64 比對原始位元組。
function Assert-BasedpyrightFile([IO.FileInfo]$File, [string]$Digest, [long]$Size) {
    if ($File.Length -ne $Size) { throw "檔案大小不符 $File" }
    $reader = $File.OpenRead()
    try { $hash = [Security.Cryptography.SHA256]::HashData($reader) }
    finally { $reader.Dispose() }
    $actual = [Convert]::ToBase64String($hash).TrimEnd('=').Replace('+','-').Replace('/','_')
    if ($actual -cne $Digest) { throw "檔案內容不符 $File" }
}

# 只解析已核對摘要的固定清單。清單自身的兩個欄位為空。
function Assert-BasedpyrightInstall([IO.DirectoryInfo]$Directory, [hashtable]$Plan) {
    $files = Get-TraceForgeToolFiles $Directory
    $record = "$($Plan.Directory).dist-info/RECORD"
    $index = $files[$record]
    if (!$index -or (Get-FileHash -LiteralPath $index.FullName).Hash -cne $Plan.RecordHash) {
        throw '缺少 RECORD 或清單摘要不符'
    }
    [void]$files.Remove($record)
    foreach ($line in [IO.File]::ReadLines($index.FullName)) {
        if ($line -ceq "$record,,") { continue }
        if ($line -cnotmatch '^([A-Za-z0-9_./-]+),sha256=([A-Za-z0-9_-]{43}),([0-9]+)$') {
            throw 'RECORD 欄位不符'
        }
        $name = $Matches[1]
        if (!$files.ContainsKey($name)) { throw "缺少檔案 $name" }
        Assert-BasedpyrightFile $files[$name] $Matches[2] $Matches[3]
        [void]$files.Remove($name)
    }
    if ($files.Count) { throw '安裝目錄包含額外檔案' }
}

# 使用 .NET 內建的目的地範圍檢查，拒絕越界與重複檔案。
function Expand-BasedpyrightWheel([byte[]]$Bytes, [string]$Directory) {
    $stream = [IO.MemoryStream]::new($Bytes, $false)
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory($stream, $Directory)
    } catch {
        throw "basedpyright 解壓失敗。$($_.Exception.Message)"
    } finally { $stream.Dispose() }
}

# 套用固定安裝計畫。呼叫時才選取下載、解壓和驗證函式。
function Install-Basedpyright([string]$Runtime, [hashtable]$Plan) {
    Install-TraceForgeTool $Runtime $Plan @{
        Name = 'basedpyright'
        Handler = ${function:New-BasedpyrightHandler}
        Expand = ${function:Expand-BasedpyrightWheel}
        Verify = ${function:Assert-BasedpyrightInstall}
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    if (![IO.Path]::IsPathFullyQualified($env:LOCALAPPDATA)) { throw 'LOCALAPPDATA 須為完整路徑' }
    $runtime = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'TraceForge'))
    Install-Basedpyright $runtime (Get-BasedpyrightPlan)
}
