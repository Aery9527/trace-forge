#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-git-disk.md
$ErrorActionPreference = 'Stop'
$reader = [IO.Path]::GetFullPath("$PSScriptRoot/../scripts/read-git-file.ps1")
. $reader

# 模擬呼叫端傳入的 Base64 字串。
function ConvertTo-GitInput($Items) {
    $json = ConvertTo-Json -InputObject $Items -Compress
    return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
}

# 使用正式入口，不透過命令列傳送路徑。
function Invoke-GitReader([string]$Value) {
    $info = [Diagnostics.ProcessStartInfo]::new("$PSHOME\pwsh.exe")
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.Environment['TRACEFORGE_GIT_FILE'] = $Value
    $info.RedirectStandardOutput = $info.RedirectStandardError = $true
    foreach ($arg in '-NoProfile', '-NonInteractive', '-File', $reader) { $info.ArgumentList.Add($arg) }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $output = $process.StandardOutput.ReadToEndAsync()
        $errors = $process.StandardError.ReadToEndAsync()
        if (!$process.WaitForExit(15000)) { throw "讀取逾時 $($process.Id)" }
        if ($process.ExitCode -or $errors.Result) { throw "讀取失敗 $($errors.Result)" }
        if ($output.Result.Length -gt 1400000 -or $output.Result -match '[^\x20-\x7e]') { throw '輸出格式錯誤' }
        return $output.Result
    } finally { $process.Dispose() }
}

# 核對成功時的完整內容，或失敗時唯一的原因。
function Test-GitResult([string]$Actual, [string]$Expected, [string]$Case) {
    if ($Actual -cne $Expected) {
        throw "$Case 不符，收到 $($Actual.Substring(0, [Math]::Min(30, $Actual.Length)))"
    }
    [Console]::WriteLine("通過 $Case")
}

# 使用實際檔案核對完整讀取與缺檔判斷。
function Test-GitDisk([string]$Name, [string]$Reason, [byte[]]$Bytes) {
    $expected = if ($Reason -eq 'ok') { @('ok', [Convert]::ToBase64String($Bytes)) } else { ,@($Reason) }
    $result = Invoke-GitReader (ConvertTo-GitInput @($project, $Name))
    Test-GitResult $result (ConvertTo-Json -InputObject $expected -Compress) "$Name $Reason"
}

# 無法建立符號連結時只略過實體驗證，仍核對合成屬性。
function Test-GitSymbolicLink {
    $sym = $project + 'sym'
    try {
        [void][IO.File]::CreateSymbolicLink($sym, "$lab/other/sibling")
    } catch {
        if (($_.Exception.GetBaseException().HResult -band 0xffff) -ne 1314) { throw }
        [Console]::WriteLine('無建立符號連結權限，只驗證合成標記。')
    }
    if ([IO.File]::Exists($sym)) {
        try {
            Test-GitDisk sym link
            Test-GitResult (Read-GitFile $sym.Replace('/', '\')) '["changed"]' '初檢後改為符號連結'
        } finally { [IO.File]::Delete($sym) }
    }
}

# 與 tests/git-query.el 的 tf-gq-disk-paths 使用相同的名稱。
foreach ($name in '中文 [1] 😀.py', 'sub/console.txt', 'a/com12', 'a/com1b', '.github/config') {
    if (!(Test-GitFileName 'C:/repo/' $name)) { throw "誤拒 $name" }
}
foreach ($name in 'NUL', 'con.py', '子目錄/Lpt².txt', 'CONOUT$.log', 'a/aux .txt', 'a/b:stream', 'a./b',
    'a ', 'sub/.GiT/config', '.git', 'a//b', '/a', 'a\b', 'a/..', 'a/', 'a?') {
    if (Test-GitFileName 'C:/repo/' $name) { throw "誤收 $name" }
}
foreach ($base in 'C:/repo', 'C:/repo//', 'C:/repo/.git/', 'C:\repo/', '//server/share/', 'C:/NUL/') {
    if (Test-GitFileName $base 'x') { throw "誤收 $base" }
}
foreach ($value in '', '???', '/w==', ('A' * 30004), (ConvertTo-GitInput @('C:/repo/', 1)),
    (ConvertTo-GitInput @('C:/repo/', 'a', 'b')), (ConvertTo-GitInput @('C:/repo/', '../a'))) {
    Test-GitResult (Invoke-GitReader $value) '["path"]' '拒絕無效輸入'
}

# 合成檔案屬性，不讀取任何離線檔案。
foreach ($sample in @(
    @(0x1000, 0, 'x', 'offline'), @(0x40000, 0, 'x', 'offline'), @(0x400000, 0, 'x', 'offline'),
    @(0x400, 0xA000000Cu, 'x', 'link'), @(0x400, 0x9000001Au, 'x', 'link'), @(0, 0, 'long.txt', 'short')
)) {
    $entry = [pscustomobject]@{ flags = $sample[0]; tag = $sample[1]; name = $sample[2] }
    Test-GitResult (Get-GitEntryProblem $entry 'x' file) $sample[3] "屬性 $($sample[0])"
}
$entry = [pscustomobject]@{ flags = 0x410; tag = 0x9000001Au; name = 'x' }
Test-GitResult (Get-GitEntryProblem $entry 'x' directory) '' '非改指目錄'

# 建立唯一測試目錄，檔案和連結目標都放在這個目錄內。
$lab = [IO.Directory]::CreateTempSubdirectory('TF-Disk-').FullName
$project = [IO.Directory]::CreateDirectory("$lab/試驗 [A]").FullName.Replace('\', '/') + '/'
try {
    $name = '中文 [1] 😀.py'
    $file = ($project + $name).Replace('/', '\')
    $bytes = [byte[]](239, 187, 191, 65, 13, 10, 0, 255)
    [IO.File]::WriteAllBytes($file, $bytes)
    Test-GitDisk $name ok $bytes
    Test-GitDisk '中文 [1] 😀.PY' ok $bytes
    [IO.File]::WriteAllBytes($project + 'empty', [byte[]]::new(0))
    Test-GitDisk empty ok @()
    $big = [byte[]]::new(1MB)
    $big[-1] = 255
    [IO.File]::WriteAllBytes($project + 'big', $big)
    Test-GitDisk big ok $big
    [IO.File]::WriteAllBytes($project + 'big', [byte[]]::new(1MB + 1))
    Test-GitDisk big large
    $deep = '長路徑/測試資料夾/' * 28
    [void][IO.Directory]::CreateDirectory($project + $deep)
    [IO.File]::WriteAllBytes($project + $deep + 'a', $bytes)
    Test-GitDisk ($deep + 'a') ok $bytes
    Test-GitDisk absent missing
    Test-GitDisk absent/child missing
    Test-GitDisk empty/child missing
    Test-GitDisk 長路徑 missing
    Test-GitResult (Invoke-GitReader (ConvertTo-GitInput @(($project + 'absent/'), 'x'))) '["root"]' 'x root'
    Test-GitResult (Invoke-GitReader (ConvertTo-GitInput @(($project + 'empty/'), 'x'))) '["type"]' 'x type'

    [void][IO.Directory]::CreateDirectory("$lab/other")
    [IO.File]::WriteAllBytes("$lab/other/sibling", $bytes)
    Initialize-GitDisk
    foreach ($flags in 0x400, 0x10, 0x1000, 0x40000, 0x400000) {
        if (Test-GitHandleFlags $flags) { throw "開啟後屬性不符 $flags" }
    }
    if (!(Test-GitHandleFlags 0x20)) { throw '誤拒一般檔案' }
    $link = $project + 'junction'
    [void](New-Item -ItemType Junction -Path $link -Target "$lab/other")
    try {
        Test-GitDisk junction/sibling link
        Test-GitDisk junction link
        Test-GitResult (Read-GitFile "$link/sibling".Replace('/', '\')) '["changed"]' '初檢後改為接合點'
    } finally { [IO.Directory]::Delete($link) }
    Test-GitSymbolicLink

    $alias = [WorkspacePath]::Read($file).alt
    if ($alias) { Test-GitDisk $alias short }
    else { [Console]::WriteLine('檔案沒有短名，只驗證合成短名。') }
    [void](New-Item -ItemType HardLink -Path ($project + 'second') -Target $file)
    Test-GitDisk second ok $bytes
    Test-GitDisk $name ok $bytes
    $stream = [IO.File]::Open($file, 'Open', 'ReadWrite', 'ReadWrite, Delete')
    try {
        Test-GitDisk $name ok $bytes
        $handle = $stream.SafeFileHandle
        Test-GitResult (Read-GitHandle $handle "$lab\other\sibling") '["changed"]' '控制代碼與路徑不符'
        # 使用實際快照，在前後核對之間分別改變時間與長度。
        $stamp = [IO.File]::GetLastWriteTimeUtc($handle)
        [IO.File]::SetLastWriteTimeUtc($handle, $stamp.AddMinutes(-1))
        Test-GitResult (Read-GitBytes $handle $bytes.Length $stamp) '["changed"]' '時間改變'
        $stream.SetLength(1)
        $now = [IO.File]::GetLastWriteTimeUtc($handle)
        Test-GitResult (Read-GitBytes $handle $bytes.Length $now) '["changed"]' '內容縮短'
        Test-GitResult (Read-GitBytes $handle 0 $now) '["changed"]' '內容增長'
    } finally { $stream.Dispose() }
    [IO.File]::Delete($file)
    Test-GitResult (Read-GitFile $file) '["read"]' '初檢後才消失'
} finally {
    $parent = [IO.Directory]::GetParent($lab).FullName
    if ($parent -ne [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -or
        [IO.Path]::GetFileName($lab) -notlike 'TF-Disk-*' -or
        ([IO.File]::GetAttributes($lab) -band [IO.FileAttributes]::ReparsePoint)) { throw '暫存目錄不符' }
    [IO.Directory]::Delete($lab, $true)
}
