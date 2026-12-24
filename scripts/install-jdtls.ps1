#requires -Version 7.6
<#
.SYNOPSIS
安裝 TraceForge 專用的 Eclipse JDT LS 語言服務檔案。
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'tool-install.ps1')

# 取得指定版本與摘要。
function Get-JdtlsPlan {
    return @{
        Directory = 'jdtls-1.61.0'
        Url = 'https://download.eclipse.org/jdtls/milestones/1.61.0/jdt-language-server-1.61.0-202609031315.tar.gz'
        Hash = '338E7E73D61836651BA2453919A0D34FA763EB4E7C03342092309BFFB8934C64'
        TreeHash = '4CD295141EF1E512215B4258EF16BFE20A6D67E74CFCCE5F412514113BFD6168'
        Limit = 64MB
        Timeout = 180
    }
}

# 建立下載專用的傳輸層。
function New-JdtlsHandler { [Net.Http.HttpClientHandler]::new() }

# 只展開已通過封裝摘要檢查的內容，使用 .NET 限制寫入範圍。
function Expand-JdtlsArchive([byte[]]$Bytes, [string]$Directory) {
    $stream = [IO.MemoryStream]::new($Bytes, $false)
    $gzip = [IO.Compression.GZipStream]::new($stream, [IO.Compression.CompressionMode]::Decompress)
    try {
        [System.Formats.Tar.TarFile]::ExtractToDirectory($gzip, $Directory, $false)
    } catch {
        throw "jdtls 解壓失敗。$($_.Exception.Message)"
    } finally { $gzip.Dispose() }
}

# 依完整相對路徑排序，連同空目錄核對全部項目。
function Get-JdtlsTreeHash([IO.DirectoryInfo]$Directory) {
    $files = Get-TraceForgeToolFiles $Directory -IncludeDirectories
    [string[]]$names = @($files.Keys)
    [array]::Sort($names, [StringComparer]::Ordinal)
    $entries = [Text.StringBuilder]::new()
    foreach ($name in $names) {
        $digest = '-'
        if (!$name.EndsWith('/')) {
            $digest = (Get-FileHash -LiteralPath $files[$name].FullName -ErrorAction Stop).Hash
        }
        [void]$entries.Append("$digest $name`n")
    }
    $bytes = [Text.Encoding]::UTF8.GetBytes($entries.ToString())
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
}

# 驗證版本目錄或本次暫存。只有既有安裝需要使用者移走。
function Assert-JdtlsInstall([IO.DirectoryInfo]$Directory, [hashtable]$Plan) {
    if ((Get-JdtlsTreeHash $Directory) -ceq $Plan.TreeHash) { return }
    if ($Directory.Name -eq $Plan.Directory) {
        throw "jdtls 安裝內容不符 $Directory。請移走該目錄後重新安裝。"
    }
    throw 'jdtls 安裝內容不符'
}

# 在專用目錄安裝 JDT LS。
function Install-Jdtls([string]$Runtime, [hashtable]$Plan) {
    Install-TraceForgeTool $Runtime $Plan @{
        Name = 'jdtls'
        Handler = ${function:New-JdtlsHandler}
        Expand = ${function:Expand-JdtlsArchive}
        Verify = ${function:Assert-JdtlsInstall}
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    if (![IO.Path]::IsPathFullyQualified($env:LOCALAPPDATA)) { throw 'LOCALAPPDATA 須為完整路徑' }
    $runtime = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'TraceForge'))
    Install-Jdtls $runtime (Get-JdtlsPlan)
}
