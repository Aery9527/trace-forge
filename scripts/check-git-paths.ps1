#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-git-paths.md
# 核對待加入 Git 的檔案，不開啟檔案內容。
$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$PSHOME\Modules"
. "$PSScriptRoot/workspace-paths.ps1"

function Get-AddInput {
    $value = $env:TRACEFORGE_GIT_FILE
    if (!$value -or $value.Length -gt 30000) { Stop-PathCheck path }
    $json = [Text.UTF8Encoding]::new($false, $true).GetString([Convert]::FromBase64String($value))
    $items = [Text.Json.JsonSerializer]::Deserialize[string[]]($json, [Text.Json.JsonSerializerOptions]::Default)
    if ($items.Length -ne 2 -or !$items[0].EndsWith('/') -or !(Test-LocalFileName ($items[0] + 'x')) -or
        !(Test-LocalFileName $items[1])) { Stop-PathCheck path }
    $cache = [IO.Path]::Combine([Environment]::CurrentDirectory,'cache','commit').Replace('\','/') + '/'
    if (!$items[1].StartsWith($cache, [StringComparison]::OrdinalIgnoreCase) -or
        $items[1].Substring($cache.Length) -cnotmatch '^submit-[^/]+/paths$') { Stop-PathCheck path }
    return ,$items
}

# 排除規格不會新增檔案。正向規格只接受本次產生的字面相對路徑。
function Get-AddNames([string]$Base, [byte[]]$Bytes) {
    $text = [Text.UTF8Encoding]::new($false, $true).GetString($Bytes)
    if (!$text.EndsWith([char]0)) { Stop-PathCheck path }
    $prefix = ':(top,literal)'
    $names = [Collections.Generic.List[string]]::new()
    foreach ($spec in $text.Substring(0, $text.Length - 1).Split([char]0)) {
        if ($spec.StartsWith(':(top,exclude,literal)', [StringComparison]::Ordinal)) { continue }
        if (!$spec.StartsWith($prefix, [StringComparison]::Ordinal)) { Stop-PathCheck path }
        $name = $spec.Substring($prefix.Length)
        if (!(Test-LocalFileName ($Base + $name)) -or $name -match '(^|/)\.git(/|$)') { Stop-PathCheck path }
        $names.Add($name)
    }
    if (!$names.Count) { Stop-PathCheck path }
    return ,$names
}

function Get-AddProblem([string]$Base, [string]$Name, $Directories) {
    $path = $Base.TrimEnd('/').Replace('/','\')
    $parts = $Name.Split('/')
    for ($i = 0; $i -lt $parts.Length; $i++) {
        $path += '\' + $parts[$i]
        $directory = $i -lt $parts.Length - 1
        if ($directory -and $Directories.Contains($path)) { continue }
        $entry = [WorkspacePath]::Read($path)
        $problem = Get-EntryProblem $entry $parts[$i]
        if ($problem) { return $problem }
        if ([bool]($entry.flags -band [IO.FileAttributes]::Directory) -ne $directory) { return 'type' }
        if ($directory) { [void]$Directories.Add($path) }
    }
}

function Get-AddResult([string]$Base, $Names) {
    Initialize-WorkspacePath
    if (!(Test-LocalVolume $Base.Substring(0,2))) { Stop-PathCheck path }
    $checked = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($name in $Names) {
        $issue = Get-AddProblem $Base $name $checked
        if ($issue) {
            return [Text.Json.JsonSerializer]::Serialize([object[]]@($issue, $name), [Text.Json.JsonSerializerOptions]::Default)
        }
    }
    return '["ok",' + $Names.Count + ']'
}

try { $items = Get-AddInput } catch { Stop-PathCheck path }
try { $bytes = [IO.File]::ReadAllBytes($items[1]) } catch { Stop-PathCheck read }
try { $names = Get-AddNames $items[0] $bytes } catch { Stop-PathCheck path }
try { [Console]::Write((Get-AddResult $items[0] $names)) } catch { Stop-PathCheck read }
