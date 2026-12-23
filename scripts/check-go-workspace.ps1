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
function Read-PathEntry([string]$Parent, [string]$Name) {
    $entry = [GoPath]::Read("$Parent\$Name")
    if ($null -eq $entry) { return $null }
    if (($entry.flags -band [IO.FileAttributes]::ReparsePoint) -and ($entry.tag -band 0x20000000)) {
        Stop-PathCheck link
    }
    if (!$entry.name.Equals($Name, [StringComparison]::OrdinalIgnoreCase)) { Stop-PathCheck short }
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
[Console]::Write((ConvertTo-Json -InputObject @('ok', $depth, $aliases) -Compress -EscapeHandling EscapeNonAscii))
