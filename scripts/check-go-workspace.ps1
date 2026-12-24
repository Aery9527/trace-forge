#requires -Version 7.6
# 從 TRACEFORGE_GO_PATHS 讀取專案根與檔名。只查詢路徑，不執行專案工具。
$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$PSHOME\Modules"
$utf8 = [Text.UTF8Encoding]::new($false, $true)

. (Join-Path $PSScriptRoot 'workspace-paths.ps1')

# 層數以專案根為零。即使先找到 go.mod，仍須確認上層沒有 go.work。
function Get-ModuleDepth([string[]]$Parts, [int]$RootLength) {
    $depth = -1
    for ($i = $Parts.Length - 1; $i -ge $RootLength; $i--) {
        $folder = [string]::Join('\', $Parts, 0, $i)
        if ($null -ne (Read-PathEntry $folder 'go.work')) { Stop-PathCheck work }
        if ($depth -ge 0) { continue }
        $entry = Read-PathEntry $folder 'go.mod'
        if ($null -eq $entry) { continue }
        if ($entry.flags -band [IO.FileAttributes]::Directory) { Stop-PathCheck type }
        $depth = $i - $RootLength
    }
    if ($depth -lt 0) { Stop-PathCheck module }
    return $depth
}

# 使用者指定的位置優先。只允許語言服務本身的檔名。
function Get-GoplsPath {
    $name = $env:TRACEFORGE_GOPLS
    if (!$name) { $name = "$env:USERPROFILE/go/bin/gopls.exe" }
    $name = $name.Replace('\', '/')
    if (!$name.EndsWith('/gopls.exe', [StringComparison]::OrdinalIgnoreCase)) { Stop-PathCheck gopls-path }
    if (!(Test-ToolPath $name file gopls)) { Stop-PathCheck gopls-missing }
    return $name
}

# 僅讀取 current 接合點的目標文字。先比對同層版本格式，再交回一般路徑檢查。
function Get-ScoopGo {
    $folder = "$env:USERPROFILE/scoop/apps/go".Replace('\', '/')
    if (!(Test-ToolPath $folder directory go)) { Stop-PathCheck go-missing }
    $link = "$folder/current".Replace('/', '\')
    $entry = [WorkspacePath]::Read($link)
    if ($null -eq $entry) { Stop-PathCheck go-missing }
    # IO_REPARSE_TAG_MOUNT_POINT 的無號值為 0xA0000003。
    if ($entry.tag -ne 2684354563 -or !($entry.flags -band [IO.FileAttributes]::Directory)) {
        Stop-PathCheck go-scoop
    }
    $target = [IO.DirectoryInfo]::new($link).LinkTarget
    if (!$target) { Stop-PathCheck go-scoop }
    $target = $target.Replace('\', '/')
    if (!$target.StartsWith("$folder/", [StringComparison]::OrdinalIgnoreCase) -or
        $target.Substring($folder.Length + 1) -cnotmatch '\A[0-9]+(\.[0-9]+)+\z') {
        Stop-PathCheck go-scoop
    }
    $version = $target.Substring($folder.Length + 1)
    return "$folder/$version/bin/go.exe"
}

# 驗證 Go 安裝位置與 Windows x64 發行配置，避免採用只有轉接程式的目錄。
function Get-GoPath {
    $name = $env:TRACEFORGE_GO
    if (!$name) { $name = "$env:ProgramFiles/Go/bin/go.exe" }
    $name = $name.Replace('\', '/')
    $suffix = '/bin/go.exe'
    if (!$name.EndsWith($suffix, [StringComparison]::OrdinalIgnoreCase)) { Stop-PathCheck go-path }
    if (!(Test-ToolPath $name file go)) {
        if ($env:TRACEFORGE_GO) { Stop-PathCheck go-missing }
        $name = Get-ScoopGo
        if (!(Test-ToolPath $name file go)) { Stop-PathCheck go-missing }
    }
    $base = $name.Substring(0, $name.Length - $suffix.Length)
    if (!(Test-ToolPath "$base/src" directory go) -or
        !(Test-ToolPath "$base/pkg/tool/windows_amd64/compile.exe" file go)) { Stop-PathCheck go-layout }
    return $name
}

$bytes = [Convert]::FromBase64String($env:TRACEFORGE_GO_PATHS)
$data = ConvertFrom-Json -InputObject $utf8.GetString($bytes) -NoEnumerate -DateKind String
if ($data -isnot [array] -or $data.Length -ne 2 -or
    $data[0] -isnot [string] -or $data[1] -isnot [string]) { Stop-PathCheck path }
$root, $file = $data
if (!$root.EndsWith('/') -or !(Test-LocalName $root.Substring(0, $root.Length - 1)) -or
    !(Test-LocalName $file) -or !$file.EndsWith('.go', [StringComparison]::OrdinalIgnoreCase) -or
    !$file.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { Stop-PathCheck path }

Initialize-WorkspacePath
$parts = $file.Split('/')
if (!(Test-LocalVolume $parts[0])) { Stop-PathCheck drive }
$rootLength = $root.Split('/').Length - 1
$aliases = @(Get-ProjectAliases $parts $rootLength)
$depth = Get-ModuleDepth $parts $rootLength
try { $server = Get-GoplsPath } catch { Stop-PathCheck gopls-query }
try { $driver = Get-GoPath } catch { Stop-PathCheck go-query }
$result = @('ok', $depth, $aliases, $server, $driver)
[Console]::Write((ConvertTo-Json -InputObject $result -Compress -EscapeHandling EscapeNonAscii))
