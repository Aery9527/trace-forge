#requires -Version 7.6
# 從 TRACEFORGE_GO_PATHS 讀取專案根與檔名。只查詢路徑，不執行專案工具。
$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$PSHOME\Modules"
$utf8 = [Text.UTF8Encoding]::new($false, $true)

# 以單一錯誤代碼回報可預期的拒絕，其餘例外由呼叫端依結束碼處理。
function Stop-PathCheck([string]$Reason) {
    [Console]::Write((ConvertTo-Json -InputObject @($Reason) -Compress))
    exit 0
}

# 拒絕裝置路徑、空區段、相對路徑及 FindFirstFileW 的搜尋字元。
function Test-LocalName([string]$Name) {
    return $Name -cmatch '^[A-Za-z]:/[^/]+(/[^/]+)*$' -and
        $Name.Substring(3) -notmatch '[\\:*?"<>|\x00-\x1f\x7f]|[. ](/|$)'
}

# 磁碟代號須直接對應本機固定磁碟，排除替代磁碟機與網路映射。
function Test-LocalVolume([string]$Drive) {
    $device = [Text.StringBuilder]::new(32768)
    $length = [GoPath]::QueryDosDeviceW($Drive, $device, $device.Capacity)
    return $length -gt 0 -and $device.ToString() -match '^\\Device\\HarddiskVolume[0-9]+$' -and
        [IO.DriveInfo]::new($Drive).DriveType -eq [IO.DriveType]::Fixed
}

# 只在已檢查的父目錄中查詢一個名稱，遇到改指其他位置的重解析點就停止。
function Read-PathEntry([string]$Parent, [string]$Name, [string]$Prefix = '') {
    $entry = [GoPath]::Read("$Parent\$Name")
    if ($null -eq $entry) { return $null }
    if (($entry.flags -band [IO.FileAttributes]::ReparsePoint) -and ($entry.tag -band 0x20000000)) {
        Stop-PathCheck "${Prefix}link"
    }
    if (!$entry.name.Equals($Name, [StringComparison]::OrdinalIgnoreCase)) { Stop-PathCheck "${Prefix}short" }
    return $entry
}

# 核對完整路徑，收集專案根各段的備用短名。
function Get-ProjectAliases([string[]]$Parts, [int]$RootLength) {
    $parent = $Parts[0]
    for ($i = 1; $i -lt $Parts.Length; $i++) {
        $entry = Read-PathEntry $parent $Parts[$i]
        if ($null -eq $entry) { Stop-PathCheck missing }
        $directory = [bool]($entry.flags -band [IO.FileAttributes]::Directory)
        if ($directory -ne ($i -lt $Parts.Length - 1)) { Stop-PathCheck type }
        if ($i -lt $RootLength) { [string]$entry.alt }
        $parent = "$parent\$($Parts[$i])"
    }
}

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

# 核對工具的完整路徑。只有不存在可回傳 false，其他不合規情形立即停止。
function Test-ToolPath([string]$Name, [string]$Kind, [string]$Tool) {
    if (!(Test-LocalName $Name) -or $Name.Contains(';')) { Stop-PathCheck "$Tool-path" }
    if ($Name.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { Stop-PathCheck "$Tool-project" }
    $segments = $Name.Split('/')
    if (!(Test-LocalVolume $segments[0])) { Stop-PathCheck "$Tool-drive" }
    $parent = $segments[0]
    for ($i = 1; $i -lt $segments.Length; $i++) {
        $entry = Read-PathEntry $parent $segments[$i] "$Tool-"
        if ($null -eq $entry) { return $false }
        $directory = [bool]($entry.flags -band [IO.FileAttributes]::Directory)
        $expected = $i -lt $segments.Length - 1 -or $Kind -eq 'directory'
        if ($directory -ne $expected) { Stop-PathCheck "$Tool-type" }
        $parent = "$parent\$($segments[$i])"
    }
    return $true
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
    $entry = [GoPath]::Read($link)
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

Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class GoPath {
    // WIN32_FIND_DATAW 的原生欄位順序及固定字元數。
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct Entry {
        public uint flags;
        public System.Runtime.InteropServices.ComTypes.FILETIME creation, access, write;
        public uint high, low, tag, reserved;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
        public string name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)]
        public string alt;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
    public static extern uint QueryDosDeviceW(string drive, StringBuilder device, uint length);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
    private static extern IntPtr FindFirstFileW(string path, out Entry data);
    [DllImport("kernel32.dll", SetLastError = true, ExactSpelling = true)]
    private static extern bool FindClose(IntPtr handle);
    // 只有檔名不存在可當成沒有模組檔，其他錯誤一律終止查詢。
    public static Entry? Read(string path) {
        Entry data;
        var handle = FindFirstFileW(@"\\?\" + path, out data);
        if (handle == new IntPtr(-1)) {
            int code = Marshal.GetLastWin32Error();
            if (code == 2) return null;
            throw new System.ComponentModel.Win32Exception(code);
        }
        FindClose(handle);
        return data;
    }
}
'@

$parts = $file.Split('/')
if (!(Test-LocalVolume $parts[0])) { Stop-PathCheck drive }
$rootLength = $root.Split('/').Length - 1
$aliases = @(Get-ProjectAliases $parts $rootLength)
$depth = Get-ModuleDepth $parts $rootLength
try { $server = Get-GoplsPath } catch { Stop-PathCheck gopls-query }
try { $driver = Get-GoPath } catch { Stop-PathCheck go-query }
$result = @('ok', $depth, $aliases, $server, $driver)
[Console]::Write((ConvertTo-Json -InputObject $result -Compress -EscapeHandling EscapeNonAscii))
