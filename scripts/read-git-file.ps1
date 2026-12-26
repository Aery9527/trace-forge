#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-git-disk.md
# 唯讀取得 Git 差異右側的磁碟內容。
$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$PSHOME\Modules"
. "$PSScriptRoot/workspace-paths.ps1"

# 在查詢任何目錄之前，先整體檢查專案根與 Git 相對路徑。
function Test-GitFileName([string]$Base, [string]$Name) {
    $path = $Base + $Name
    return $Base.EndsWith('/') -and $Name.Length -gt 0 -and
        (Test-LocalFileName $path) -and $path -notmatch '/\.git(/|$)'
}

# 專案內的一般檔案與目錄互換時，原檔案已不存在。根目錄本身須另行報錯。
function Get-GitEntryProblem($Entry, [string]$Name, [ValidateSet('root', 'directory', 'file')][string]$Kind) {
    $problem = Get-EntryProblem $Entry $Name
    if ($problem -eq 'missing' -and $Kind -eq 'root') { return 'root' }
    if ($problem) { return $problem }
    if ($Kind -eq 'file' -and ($Entry.flags -band [IO.FileAttributes]::ReparsePoint)) { return 'link' }
    if (Test-EntryOffline $Entry.flags) { return 'offline' }
    if ([bool]($Entry.flags -band [IO.FileAttributes]::Directory) -eq ($Kind -eq 'file')) {
        if ($Kind -eq 'root') { return 'type' }
        return 'missing'
    }
    return $null
}

# 回傳讀取介面的原始碼，與路徑查詢一併編譯。
function Get-GitDiskSource {
@'

namespace TraceForge {
using System.IO;
using Microsoft.Win32.SafeHandles;

public static class GitDisk {
    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern SafeFileHandle CreateFileW(string name, uint access, uint share,
        IntPtr security, uint creation, uint flags, IntPtr template);
    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern uint GetFileType(SafeFileHandle file);
    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern uint GetFinalPathNameByHandleW(SafeFileHandle file, StringBuilder name,
        uint size, uint flags);

    // 允許其他程式繼續儲存或改名，不跟隨最後一段連結，也不要求取回遠端資料。
    public static SafeFileHandle Open(string path) {
        const uint read = 0x80000000, shareAll = 7, existing = 3;
        const uint openReparsePoint = 0x200000, noRecall = 0x100000;
        return CreateFileW(@"\\?\" + path, read, shareAll, IntPtr.Zero, existing,
            openReparsePoint | noRecall, IntPtr.Zero);
    }

    // 以磁碟機代號表示的完整路徑核對，無法確定名稱時拒絕。
    public static bool Matches(SafeFileHandle file, string path) {
        const uint disk = 1;
        if (GetFileType(file) != disk) return false;
        var name = new StringBuilder(32768);
        uint length = GetFinalPathNameByHandleW(file, name, (uint)name.Capacity, 0);
        return length > 0 && length < name.Capacity &&
            name.ToString().Equals(@"\\?\" + path, StringComparison.OrdinalIgnoreCase);
    }

    // 讀取預期數量的位元組，若過早到達檔尾就丟棄部分內容。
    public static byte[] Read(SafeFileHandle file, int length) {
        var data = new byte[length];
        int offset = 0;
        while (offset < length) {
            int count = RandomAccess.Read(file, data.AsSpan(offset), offset);
            if (count == 0) return null;
            offset += count;
        }
        return data;
    }
}
}
'@
}

# 指定模組以縮短命令查找時間。
function Initialize-GitDisk {
    $source = (Get-WorkspacePathSource) + (Get-GitDiskSource)
    Microsoft.PowerShell.Utility\Add-Type -TypeDefinition $source
}

# 初檢與開啟之間可能發生替換，必須核對實際開啟的檔案。
function Test-GitHandleFlags([uint32]$Flags) {
    return !($Flags -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Directory)) -and
        !(Test-EntryOffline $Flags)
}

# 只交付讀取前後快照一致的完整內容。
function Read-GitBytes($Handle, [long]$Length, [datetime]$Stamp) {
    $bytes = [TraceForge.GitDisk]::Read($Handle, $Length)
    if ($null -eq $bytes -or [IO.RandomAccess]::GetLength($Handle) -ne $Length -or
        [IO.File]::GetLastWriteTimeUtc($Handle) -ne $Stamp) { return '["changed"]' }
    return '["ok","' + [Convert]::ToBase64String($bytes) + '"]'
}

# 核對控制代碼的檔案類別、最終位置與屬性，再決定是否讀取。
function Read-GitHandle($Handle, [string]$Path) {
    if (![TraceForge.GitDisk]::Matches($Handle, $Path) -or
        !(Test-GitHandleFlags ([IO.File]::GetAttributes($Handle)))) { return '["changed"]' }
    $size = [IO.RandomAccess]::GetLength($Handle)
    if ($size -gt 1MB) { return '["large"]' }
    return Read-GitBytes $Handle $size ([IO.File]::GetLastWriteTimeUtc($Handle))
}

# 只在逐段初檢通過後呼叫。此時即使找不到檔案也不能當成已刪除。
function Read-GitFile([string]$Path) {
    $handle = [TraceForge.GitDisk]::Open($Path)
    try {
        if ($handle.IsInvalid) { return '["read"]' }
        return Read-GitHandle $handle $Path
    } finally { $handle.Dispose() }
}

# 從已確認的本機磁碟逐段檢查，直到最後一段才允許一般檔案。
function Get-GitDiskResult([string]$Base, [string]$Name) {
    $parts = ($Base + $Name).Split('/')
    $rootLength = $Base.TrimEnd('/').Split('/').Length
    $path = $parts[0]
    if (!(Test-LocalVolume $path)) { return '["drive"]' }
    for ($i = 1; $i -lt $parts.Length; $i++) {
        $path += '\' + $parts[$i]
        $entry = [WorkspacePath]::Read($path)
        $kind = if ($i -lt $rootLength) { 'root' } elseif ($i -eq $parts.Length - 1) { 'file' } else { 'directory' }
        $issue = Get-GitEntryProblem $entry $parts[$i] $kind
        if ($issue) { return '["' + $issue + '"]' }
    }
    return Read-GitFile $path
}

if ($MyInvocation.InvocationName -ne '.') {
    try {
        $value = $env:TRACEFORGE_GIT_FILE
        if (!$value -or $value.Length -gt 30000) { Stop-PathCheck path }
        $json = [Text.UTF8Encoding]::new($false, $true).GetString([Convert]::FromBase64String($value))
        $items = [Text.Json.JsonSerializer]::Deserialize[string[]]($json, [Text.Json.JsonSerializerOptions]::Default)
        if ($items.Length -ne 2 -or !(Test-GitFileName $items[0] $items[1])) { Stop-PathCheck path }
    } catch { Stop-PathCheck path }
    try {
        Initialize-GitDisk
        $result = Get-GitDiskResult $items[0] $items[1]
    } catch { Stop-PathCheck read }
    [Console]::Write($result)
}
