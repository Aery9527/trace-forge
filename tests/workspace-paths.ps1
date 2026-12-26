#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-workspace.md
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../scripts/workspace-paths.ps1')
# 正式查詢以成功結束碼回報拒絕。測試必須辨認這種提前結束。
function Stop-PathCheck([string]$Reason) { throw "不應結束查詢 $Reason" }

Initialize-WorkspacePath
$root = "$PSScriptRoot/".Replace('\', '/')
$tools = [IO.Path]::GetFullPath("$PSScriptRoot/../scripts").Replace('\', '/')
$file = "$tools/workspace-paths.ps1"
$failures = [Collections.Generic.List[string]]::new()

# 每個候選均須回傳單一原因或空值，且不結束整批查詢。
function Test-PathProblem([string]$Path, [string]$Kind, $Expected) {
    try {
        $result = Get-ToolPathProblem $Path $Kind
        if (![object]::Equals($Expected, $result)) { throw "預期 [$Expected]，收到 [$result]" }
        Write-Output "通過 $Kind $Path"
    } catch {
        $failures.Add("$Kind $Path $_")
    }
}

Test-PathProblem 'relative/tool.exe' file path
Test-PathProblem "$tools/old;tool" directory path
Test-PathProblem "${root}tool.exe" file project
Test-PathProblem "$tools/$([guid]::NewGuid())" file missing
Test-PathProblem $file directory type
Test-PathProblem $tools file type
Test-PathProblem "$file/child" file type
Test-PathProblem $tools directory $null
Test-PathProblem $file file $null

# 核對共用的裝置名稱及離線規則。
foreach ($name in '中文 [1] 😀.py', 'sub/console.txt', 'a/com12', 'a/com1b') {
    if (!(Test-LocalFileName "C:/repo/$name")) { throw "誤拒檔名 $name" }
}
foreach ($name in 'NUL', 'con.py', '子目錄/Lpt².txt', 'CONOUT$.log', 'a/aux /b', 'a/aux .txt', 'a/b:stream', 'a./b') {
    if (Test-LocalFileName "C:/repo/$name") { throw "未拒絕檔名 $name" }
}
foreach ($flags in 0, 0x400, 0x1000, 0x40000, 0x400000, 0x401400) {
    if ((Test-EntryOffline $flags) -ne ($flags -ge 0x1000)) { throw "離線檢查錯誤 $flags" }
}

# 模擬磁碟代號對應到非本機磁碟，不改動磁碟機對應。
function Test-LocalVolume([string]$Drive) { return $false }
Test-PathProblem $file file drive

if ($failures.Count) { throw ($failures -join [Environment]::NewLine) }
Write-Output '路徑檢查完成'
