#requires -Version 7.6
# 從 TRACEFORGE_PYTHON_PATHS 取得工作台根與檔名。只查詢路徑與版本資訊。
$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$PSHOME\Modules"
. (Join-Path $PSScriptRoot 'workspace-paths.ps1')

# 設定檔必須是一般檔案，檔案內容由語言服務解讀。
function Test-PythonConfig([string]$Folder, [string]$File) {
    $entry = Read-PathEntry $Folder $File
    if ($null -eq $entry) { return $false }
    if ($entry.flags -band [IO.FileAttributes]::Directory) { Stop-PathCheck config }
    return $true
}

# 找到第一份設定檔就停止，不跨出工作台。
function Get-PythonDepth([string[]]$Parts, [int]$RootLength) {
    for ($i = $Parts.Length - 1; $i -ge $RootLength; $i--) {
        $folder = [string]::Join('\', $Parts, 0, $i)
        if ((Test-PythonConfig $folder 'pyrightconfig.json') -or
            (Test-PythonConfig $folder 'pyproject.toml')) { return $i - $RootLength }
    }
    return 0
}

# 只檢查額外套件目錄。遇到連結不走入，改找其他上層目錄。
function Get-PythonPackages([string]$Folder) {
    $path = $Folder
    foreach ($name in '.venv', 'Lib', 'site-packages') {
        $entry = [WorkspacePath]::Read("$path\$name")
        if ($null -eq $entry -or !($entry.flags -band [IO.FileAttributes]::Directory) -or
            ($entry.flags -band [IO.FileAttributes]::ReparsePoint) -or
            !$entry.name.Equals($name, [StringComparison]::OrdinalIgnoreCase)) { return '' }
        $path = "$path\$($entry.name)"
    }
    return $path.Replace('\', '/')
}

# 巢狀工作區可以共用上層的 .venv，不搜尋工作台外的目錄。
function Find-PythonPackages([string[]]$Parts, [int]$RootLength, [int]$Depth) {
    for ($i = $RootLength + $Depth; $i -ge $RootLength; $i--) {
        $packages = Get-PythonPackages ([string]::Join('\', $Parts, 0, $i))
        if ($packages) { return $packages }
    }
    return ''
}

# 工具只允許完整路徑，覆寫不符時不改用其他來源。
function Get-PythonTool([string]$Tool, [string]$Path, [string]$Suffix) {
    $name = $Path.Replace('\', '/')
    if (!$name.EndsWith($Suffix, [StringComparison]::OrdinalIgnoreCase)) { Stop-PathCheck "$Tool-path" }
    try {
        if (!(Test-ToolPath $name file $Tool)) { Stop-PathCheck "$Tool-missing" }
    } catch { Stop-PathCheck "$Tool-query" }
    return $name
}

# 讀取數字版本，不呼叫任何候選工具。
function Assert-NodeVersion([string]$Path) {
    try {
        $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
        if (!$info.FileVersion) { Stop-PathCheck node-version }
        $version = [version]::new($info.FileMajorPart, $info.FileMinorPart, $info.FileBuildPart)
    } catch { Stop-PathCheck node-version }
    if ($version -lt [version]'20.13.1') { Stop-PathCheck node-old }
}

$utf8 = [Text.UTF8Encoding]::new($false, $true)
$bytes = [Convert]::FromBase64String($env:TRACEFORGE_PYTHON_PATHS)
$data = ConvertFrom-Json -InputObject $utf8.GetString($bytes) -NoEnumerate -DateKind String
if ($data -isnot [array] -or $data.Length -ne 2 -or
    $data[0] -isnot [string] -or $data[1] -isnot [string]) { Stop-PathCheck path }
$root, $file = $data
if (!$root.EndsWith('/') -or !(Test-LocalName $root.Substring(0, $root.Length - 1)) -or
    !(Test-LocalName $file) -or $file -notmatch '\.pyi?\z' -or
    !$file.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { Stop-PathCheck path }

Initialize-WorkspacePath
$parts = $file.Split('/')
if (!(Test-LocalVolume $parts[0])) { Stop-PathCheck drive }
$rootLength = $root.Split('/').Length - 1
$aliases = @(Get-ProjectAliases $parts $rootLength)
$depth = Get-PythonDepth $parts $rootLength
$packages = Find-PythonPackages $parts $rootLength $depth
$js = '/TraceForge/tools/basedpyright-1.40.3/basedpyright/langserver.index.js'
$nodePath = $env:TRACEFORGE_NODE
if (!$nodePath) { $nodePath = "$env:ProgramFiles/nodejs/node.exe" }
$node = Get-PythonTool node $nodePath '/node.exe'
Assert-NodeVersion $node
$pythonPath = $env:TRACEFORGE_PYTHON
if (!$pythonPath) { $pythonPath = "$env:LOCALAPPDATA/Programs/Python/Python312/python.exe" }
$python = Get-PythonTool python $pythonPath '/python.exe'
$server = Get-PythonTool basedpyright "$env:LOCALAPPDATA$js" $js
$result = @('ok', $depth, $aliases, $node, $server, $python, $packages)
[Console]::Write((ConvertTo-Json -InputObject $result -Compress -EscapeHandling EscapeNonAscii))
