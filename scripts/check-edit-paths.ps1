#requires -Version 7.6
# 核對專案內整批編輯的路徑。
$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$PSHOME\Modules"
. (Join-Path $PSScriptRoot 'workspace-paths.ps1')

# 判斷單一目錄項目的狀態。
function Get-EditEntryStatus($Entry, [string]$Name, [bool]$Directory) {
    $problem = Get-EntryProblem $Entry $Name
    if ($problem) { return $problem }
    if ([bool]($Entry.flags -band [IO.FileAttributes]::Directory) -ne $Directory) { return 'type' }
    # 離線、開啟或讀取時須取回內容的項目不適合在編輯器內同步開啟。
    $remote = 0x1000 -bor 0x40000 -bor 0x400000
    if ($Entry.flags -band $remote) { return 'offline' }
    return 'ok'
}

# 用屬性讀取權限取得 FILE_STANDARD_INFO，不讀取檔案內容。
function Initialize-EditFile {
Add-Type -TypeDefinition @'
using System;
using Microsoft.Win32.SafeHandles;
using System.Runtime.InteropServices;

// 在目錄項目通過檢查後核對硬連結數。
public static class EditFile {
    // Windows FILE_STANDARD_INFO 的欄位順序與大小。
    [StructLayout(LayoutKind.Sequential)]
    private struct StandardInfo {
        public long allocation, length;    // 配置與內容長度。
        public uint links;                 // 指向同一檔案的硬連結數。
        public byte deleting, directory;   // 待刪除及目錄標記。
    }
    // 使用完整長路徑開啟既有項目。
    [DllImport("kernel32.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, uint share,
        IntPtr security, uint creation, uint flags, IntPtr template);
    // 由已開啟的控制代碼查詢檔案資訊。
    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern bool GetFileInformationByHandleEx(SafeFileHandle file, int kind,
        out StandardInfo info, int size);
    // 零表示無法證實連結數或項目已不適用。
    public static uint LinkCount(string path) {
        const uint readAttributes = 0x80, shareAll = 7, existing = 3, openReparsePoint = 0x200000;
        const int standard = 1;
        using (var file = CreateFileW(@"\\?\" + path, readAttributes, shareAll,
                IntPtr.Zero, existing, openReparsePoint, IntPtr.Zero)) {
            if (file.IsInvalid || !GetFileInformationByHandleEx(file, standard,
                    out var info, Marshal.SizeOf<StandardInfo>())) return 0;
            return info.deleting == 0 && info.directory == 0 ? info.links : 0;
        }
    }
}
'@
}

# 核對磁碟絕對路徑與裝置名稱，不解析或展開外部輸入。
function Test-EditName([string]$Name) {
    return (Test-LocalName $Name) -and
        $Name.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) -and
        $Name -notmatch '/(CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|(?:COM|LPT)[0-9¹²³]) *(?:\.|/|$)'
}

# 檢查一個編輯目標。只在父目錄已通過檢查時查詢下一段。
function Get-EditProblem([string]$Name) {
    if (!(Test-EditName $Name)) { return 'path' }
    $segments = $Name.Split('/')
    $path = $segments[0]
    for ($i = 1; $i -lt $segments.Length; $i++) {
        $path = "$path\$($segments[$i])"
        $entry = [WorkspacePath]::Read($path)
        $state = Get-EditEntryStatus $entry $segments[$i] ($i -lt $segments.Length - 1)
        if ($state -ne 'ok') { return $state }
    }
    $count = [EditFile]::LinkCount($path)
    if ($count -eq 0) { return 'query' }
    if ($count -ne 1) { return 'hardlink' }
    return $null
}

# 只解碼來源和目標兩份環境資料，保留單元素陣列。
function Read-EditInput([string]$Payload) {
    if ($Payload.Length -gt 30000) { Stop-PathCheck path }
    $utf8 = [Text.UTF8Encoding]::new($false, $true)
    $json = $utf8.GetString([Convert]::FromBase64String($Payload))
    $data = ConvertFrom-Json -InputObject $json -NoEnumerate -DateKind String
    if ($data -isnot [array]) { Stop-PathCheck path }
    return ,$data
}

# 同一次查詢收集所有目標問題，序號從零開始。
function Get-EditReport([array]$Targets) {
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $issues = [Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $Targets.Length; $i++) {
        $name = $Targets[$i]
        if ($name -isnot [string] -or !$seen.Add($name)) { Stop-PathCheck path }
        $problem = Get-EditProblem $name
        if ($problem) { $issues.Add(@($i, $problem)) }
    }
    return ,$issues.ToArray()
}

# 從專案根和來源檔開始查詢。腳本被測試載入時不執行。
function Invoke-EditCheck {
    $source = Read-EditInput $env:TRACEFORGE_EDIT_PATHS
    $targets = Read-EditInput $env:TRACEFORGE_EDIT_TARGETS
    if ($source.Length -ne 2 -or $source[0] -isnot [string] -or $source[1] -isnot [string] -or
        $targets.Length -lt 1 -or $targets.Length -gt 32) { Stop-PathCheck path }
    $root, $file = $source
    if (!$root.EndsWith('/') -or !(Test-LocalName $root.Substring(0, $root.Length - 1)) -or
        !(Test-EditName $file)) { Stop-PathCheck path }

    Initialize-WorkspacePath
    $parts = $file.Split('/')
    if (!(Test-LocalVolume $parts[0])) { Stop-PathCheck drive }
    Initialize-EditFile
    $problem = Get-EditProblem $file
    if ($problem) { Stop-PathCheck $problem }
    $aliases = @(Get-ProjectAliases $parts ($root.Split('/').Length - 1))
    $issues = Get-EditReport $targets
    $report = @('ok', 0, $aliases, $issues)
    [Console]::Write((ConvertTo-Json -InputObject $report -Compress -Depth 4 -EscapeHandling EscapeNonAscii))
}

if ($MyInvocation.InvocationName -ne '.') { Invoke-EditCheck }
