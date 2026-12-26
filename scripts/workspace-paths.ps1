#requires -Version 7.6
# 查詢腳本先核對輸入，設定專案根 $root，再呼叫 Initialize-WorkspacePath。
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

# 檢查本機路徑格式，另拒絕各區段的 Windows 裝置名稱。
function Test-LocalFileName([string]$Name) {
    return (Test-LocalName $Name) -and
        $Name -notmatch '/(CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|(?:COM|LPT)[0-9¹²³]) *(?:\.|/|$)'
}

# 離線、開啟或讀取時須取回內容的任一標記。
function Test-EntryOffline([uint32]$Flags) {
    return [bool]($Flags -band (0x1000 -bor 0x40000 -bor 0x400000))
}

# 磁碟代號須直接對應本機固定磁碟，排除替代磁碟機與網路映射。
function Test-LocalVolume([string]$Drive) {
    $device = [Text.StringBuilder]::new(32768)
    $length = [WorkspacePath]::QueryDosDeviceW($Drive, $device, $device.Capacity)
    return $length -gt 0 -and $device.ToString() -match '^\\Device\\HarddiskVolume[0-9]+$' -and
        [IO.DriveInfo]::new($Drive).DriveType -eq [IO.DriveType]::Fixed
}

# 重解析點同時帶有改指標記時，才會將路徑導向其他位置。
function Test-PathRedirect($Entry) {
    return ($Entry.flags -band [IO.FileAttributes]::ReparsePoint) -and ($Entry.tag -band 0x20000000)
}

# 核對原生查詢結果，不跟隨連結或接受短檔名。
function Get-EntryProblem($Entry, [string]$Name) {
    if ($null -eq $Entry) { return 'missing' }
    if (Test-PathRedirect $Entry) { return 'link' }
    if (!$Entry.name.Equals($Name, [StringComparison]::OrdinalIgnoreCase)) { return 'short' }
    return $null
}

# 只在已檢查的父目錄中查詢一個名稱，遇到改指其他位置的重解析點就停止。
function Read-PathEntry([string]$Parent, [string]$Name) {
    $entry = [WorkspacePath]::Read("$Parent\$Name")
    $problem = Get-EntryProblem $entry $Name
    if ($problem -and $problem -ne 'missing') { Stop-PathCheck $problem }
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

# 核對一個工具候選，交由呼叫端決定是否繼續查詢。
function Get-ToolPathProblem([string]$Name, [string]$Kind) {
    if (!(Test-LocalName $Name) -or $Name.Contains(';')) { return 'path' }
    if ($Name.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { return 'project' }
    $segments = $Name.Split('/')
    if (!(Test-LocalVolume $segments[0])) { return 'drive' }
    $parent = $segments[0]
    for ($i = 1; $i -lt $segments.Length; $i++) {
        $entry = [WorkspacePath]::Read("$parent\$($segments[$i])")
        $problem = Get-EntryProblem $entry $segments[$i]
        if ($problem) { return $problem }
        $directory = [bool]($entry.flags -band [IO.FileAttributes]::Directory)
        $expected = $i -lt $segments.Length - 1 -or $Kind -eq 'directory'
        if ($directory -ne $expected) { return 'type' }
        $parent = "$parent\$($segments[$i])"
    }
    return $null
}

# 只有項目不存在時回傳假，其他不合規情形立即停止。
function Test-ToolPath([string]$Name, [string]$Kind, [string]$Tool) {
    $problem = Get-ToolPathProblem $Name $Kind
    if ($problem -eq 'missing') { return $false }
    if ($problem) { Stop-PathCheck "$Tool-$problem" }
    return $true
}

# 回傳共用查詢的原始碼，讓需要額外介面的腳本可一次編譯。
function Get-WorkspacePathSource {
@'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class WorkspacePath {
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
}

# 載入 Windows 原生路徑查詢介面。
function Initialize-WorkspacePath {
    Add-Type -TypeDefinition (Get-WorkspacePathSource)
}
