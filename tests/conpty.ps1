#requires -Version 7.6
# code-mereology-leaf: native/sd-leaf-conpty.md
[CmdletBinding()]
param([string]$Gcc = (Join-Path $HOME 'scoop/apps/gcc/current/bin/gcc.exe'))
$ErrorActionPreference = 'Stop'
$native = [IO.Path]::GetFullPath("$PSScriptRoot/../native")
$base = [IO.Directory]::CreateTempSubdirectory('TF-ConPTY-').FullName
$legacy = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell/v1.0/powershell.exe'
$modern = [IO.Path]::Combine($PSHOME, 'pwsh.exe')
$flags = @('-std=c11','-O2','-Wall','-Wextra','-Werror','-static-libgcc','-s','-Wl,--no-insert-timestamp')
$exe = Join-Path $base 'traceforge-conpty.exe'
$utf = [Text.UTF8Encoding]::new($false, $true)
$deadline = 10000
$failures = [Collections.Generic.List[string]]::new()
$base

# 只核對個人歷史檔的大小及日期。
function Get-HistoryStamp {
    foreach ($folder in 'PowerShell','WindowsPowerShell') {
        $file = [IO.FileInfo]::new("$env:APPDATA/Microsoft/$folder/PSReadLine/ConsoleHost_history.txt")
        if ($file.Exists) { "$folder $($file.Length) $($file.LastWriteTimeUtc.Ticks)" }
    }
}

# 個別列出測試結果，使單一失敗不影響其他案例。
function Test-Example([string]$Name, [scriptblock]$Run) {
    try {
        & $Run
        "通過 $Name"
    } catch {
        $failures.Add($Name)
        "失敗 $Name $($_.InvocationInfo.ScriptLineNumber) $($_.Exception.Message)"
    }
}

# 只處理專屬案例啟動的程序，核對 PID、時間、命令列和啟動目錄。
function Stop-Fixture($Process, [string]$Folder) {
    if ($Process.HasExited) { return }
    $record = Get-CimInstance Win32_Process -Filter "ProcessId=$($Process.Id)" -OperationTimeoutSec 4
    if (!$record -or $Process.HasExited) { return }
    if ($Process.StartInfo.WorkingDirectory -cne $Folder -or !$Folder.StartsWith("$base\") -or
        $record.ExecutablePath -ine $Process.StartInfo.FileName -or
        !$record.CommandLine.Contains($Process.StartInfo.FileName) -or
        [Math]::Abs(($record.CreationDate - $Process.StartTime).TotalMilliseconds) -gt 2) {
        throw '測試程序身分不符'
    }
    $Process.Kill()
    if (!$Process.WaitForExit($deadline)) { throw '測試程序未退出' }
}

# 讓安裝命令只寫入專屬位置。
function Invoke-Install([string]$Folder, [string]$Compiler, [string]$Reason) {
    $info = [Diagnostics.ProcessStartInfo]::new($modern)
    $info.WorkingDirectory = $Folder
    $info.Environment['LOCALAPPDATA'] = $Folder
    $info.RedirectStandardError = $true
    $info.RedirectStandardOutput = $true
    foreach ($a in '-NoProfile','-File',"$native/install-conpty.ps1",'-Gcc',$Compiler) { $info.ArgumentList.Add($a) }
    $p = [Diagnostics.Process]::Start($info)
    $err = $p.StandardError.ReadToEndAsync()
    if (!$p.WaitForExit(30000)) { Stop-Fixture $p $Folder; throw '安裝逾時' }
    if (!$err.Wait($deadline)) { throw '安裝錯誤管線未關閉' }
    if ($Reason -and $p.ExitCode -and $err.Result.Contains($Reason)) { return }
    if ($Reason -or $p.ExitCode) { throw "安裝結果錯誤 $($err.Result)" }
}

# 驗證定址、重跑與拒絕覆蓋。
function Test-Install {
    $digest = [IO.File]::ReadAllText("$native/conpty.sha256").Trim()
    $folder = [IO.Directory]::CreateDirectory("$base/測試 安裝😀").FullName
    $file = "$folder/TraceForge/native/$digest/traceforge-conpty.exe"
    Test-Example '拒絕相對編譯器' { Invoke-Install $folder 'gcc.exe' '完整路徑' }
    Test-Example '拒絕空白編譯器' { Invoke-Install $folder '' '完整路徑' }
    Test-Example '缺少共用安裝腳本' {
        [IO.File]::Copy("$native/install-conpty.ps1", "$folder/install-conpty.ps1")
        $native = $folder
        Invoke-Install $folder 'gcc.exe' 'install-helper.ps1'
    }
    Test-Example '獨立組建與發行摘要' {
        Invoke-Install $folder $Gcc ''
        if ((Get-FileHash $file).Hash -cne $digest -or (Get-FileHash $exe).Hash -cne $digest) { throw '版本不符' }
        Invoke-Install $folder $Gcc ''
    }
    Test-Example '保留異常安裝' {
        if ($digest -cnotmatch '^[A-F0-9]{64}$') { throw '摘要格式' }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
        [IO.File]::WriteAllText($file, '保留')
        Invoke-Install $folder $Gcc '摘要'
        if ([IO.File]::ReadAllText($file) -cne '保留') { throw '覆蓋既有副本' }
    }
}

# 每個工作階段使用獨立的合成專案與環境。
function New-Session {
    $dir = [IO.Directory]::CreateDirectory("$base\$([IO.Path]::GetRandomFileName()) 專案😀").FullName
    foreach ($file in 'child.exe','window.exe','pwsh.exe') { [IO.File]::Copy("$base/$file", "$dir/$file") }
    $info = [Diagnostics.ProcessStartInfo]::new($exe)
    $info.WorkingDirectory = $dir
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $info.RedirectStandardOutput = $info.RedirectStandardError = $true
    $info.StandardErrorEncoding = $utf
    $envs = $info.Environment
    $envs.Clear()
    foreach ($key in 'WINDIR','SystemRoot','SystemDrive','ComSpec','ProgramFiles','ProgramData',
             'PROCESSOR_ARCHITECTURE','PATHEXT','OS','USERNAME') { $envs[$key] = [Environment]::GetEnvironmentVariable($key) }
    foreach ($key in 'USERPROFILE','HOME','APPDATA','LOCALAPPDATA','TEMP','TMP','TF_PROBE') { $envs[$key] = $dir }
    $envs['EM_PARENT_PROCESS_ID'] = '999999'
    $envs['PATH'] = "$PSHOME;$env:SystemRoot\System32;$env:SystemRoot"
    $envs['POWERSHELL_TELEMETRY_OPTOUT'] = '1'
    $envs['POWERSHELL_UPDATECHECK'] = 'Off'
    $p = [Diagnostics.Process]::Start($info)
    return @{ P=$p; Dir=$dir; In=$p.StandardInput.BaseStream; Out=$p.StandardOutput.BaseStream
              Err=$p.StandardError.ReadToEndAsync(); Bytes=[IO.MemoryStream]::new() }
}

# 失敗時也給子程式自行退出的機會。
function Test-Session([string]$Name, [scriptblock]$Check) {
    Test-Example $Name {
        $s = New-Session
        try {
            if ($s.P.WaitForExit(80) -and $s.Err.Wait($deadline)) { throw "尚未收取封包即退出 $($s.Err.Result)" }
            & $Check
        } finally {
            [IO.File]::WriteAllText("$($s.Dir)/release", 'ok')
            $s.In.Dispose()
            $s.Out.Dispose()
            if (!$s.P.WaitForExit(1500)) { Stop-Fixture $s.P $s.Dir }
            $s.P.Dispose()
        }
    }
}

# 立即送出，不能等待下一次寫入或標準輸入關閉。
function Send-Bytes([byte[]]$Bytes) {
    $s.In.Write($Bytes)
    $s.In.Flush()
}

# 封包以獨立的位元組陣列組裝。
function New-Packet([char]$Tag, [byte[]]$Body) {
    return ,([byte[]](@([byte]$Tag) + [BitConverter]::GetBytes([int]$Body.Length) + $Body))
}

# 正式啟動只對測試替身使用。
function New-Startup([string]$Shell, [string]$Dir, [byte]$Mode = 1) {
    return New-Packet S ([byte[]]@(110,0,24,0,$Mode) + $utf.GetBytes($Shell) + @(0) + $utf.GetBytes($Dir))
}

# 指令輸入以 Enter 確認。
function New-Line([string]$Text) {
    return New-Packet D ($utf.GetBytes($Text + [char]13))
}

# 等待實際輸出，空字串表示等到管線關閉。
function Wait-Output([string]$Expected) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $data = [byte[]]::new(8192)
    while ($timer.ElapsedMilliseconds -lt $deadline) {
        $read = $s.Out.ReadAsync($data, 0, $data.Length)
        if (!$read.Wait([int][Math]::Max(1, $deadline - $timer.ElapsedMilliseconds))) { break }
        if (!$read.Result) { break }
        $s.Bytes.Write($data, 0, $read.Result)
        if (!$Expected) { continue }
        $tail = [Math]::Min(8192 + 128, $s.Bytes.Length)
        $raw = [Text.Encoding]::UTF8.GetString($s.Bytes.GetBuffer(), $s.Bytes.Length - $tail, $tail)
        # ConPTY 可能以游標右移表示提示字元後的空白。
        if ($raw.Replace(">`e[1C", "> ").Contains($Expected)) { return }
    }
    if ($Expected -or $timer.ElapsedMilliseconds -ge $deadline) {
        if ($s.Err.IsCompleted) { throw "等不到 $Expected $($s.Err.Result)" }
        throw "輸出逾時 $Expected"
    }
}

# 檢查正常結束或單行錯誤，必要時要求輸出已完整送達。
function Assert-Exit([string]$Reason, [string]$Last = '') {
    if (!$s.P.WaitForExit($deadline) -or !$s.Err.Wait($deadline)) { throw '結束逾時' }
    $errorLine = $s.Err.Result
    if ($Reason) {
        if (!$s.P.ExitCode -or $errorLine -cnotmatch "^[^\r\n]*$Reason[^\r\n]*\r?\n\z") { throw "預期 $Reason，收到 $errorLine" }
    } elseif ($s.P.ExitCode -or $errorLine) { throw "非正常退出 $errorLine" }
    if ($Last -and !$utf.GetString($s.Bytes.ToArray()).Contains($Last)) { throw "缺少輸出 $Last" }
}

# 拒絕案例須由小幫手指出正確原因，不能只有非零狀態。
function Test-Reject([string]$Name, [byte[]]$Packet, [string]$Reason) {
    Test-Session $Name {
        if ($Packet.Length) { Send-Bytes ($Packet) }
        $s.In.Close()
        Wait-Output ''
        Assert-Exit $Reason
        if ($s.Bytes.Length) { throw '非法啟動不應有終端輸出' }
    }
}

# 初始封包和路徑的錯誤。
function Test-InvalidStart {
    $ok = New-Startup $modern $base
    Test-Reject '無啟動封包' @() '啟動'
    Test-Reject '先傳資料' (New-Line 'exit') '啟動'
    Test-Reject '截斷標頭' @(83,1,0) '截斷'
    Test-Reject '截斷內容' $ok[0..11] '截斷'
    Test-Reject '空白內容' @(83,0,0,0,0) '長度'
    Test-Reject '長度超限' @(83,1,0,1,0) '長度'
    Test-Reject '缺少分隔' (New-Packet S @(80,0,24,0,1,65,66,67)) '路徑'
    Test-Reject '多餘零位元組' (New-Startup $modern ($base + [char]0)) '路徑'
    Test-Reject '無效編碼' (New-Packet S @(80,0,24,0,1,255,0,65)) 'UTF-8'
    Test-Reject '未知旗標' (New-Startup $modern $base 2) '旗標'
    Test-Reject '執行檔非完整路徑' (New-Startup 'pwsh.exe' $base) '執行檔'
    Test-Reject '其他執行檔' (New-Startup $env:ComSpec $base) '執行檔'
    Test-Reject '缺少工具' (New-Startup "$base/none/pwsh.exe" $base) '執行檔'
    Test-Reject '工作目錄非完整路徑' (New-Startup $modern '.') '目錄'
    Test-Reject '目錄不存在' (New-Startup $modern "$base/no") '目錄'
    Test-Reject '目錄是檔案' (New-Startup $modern $exe) '目錄'
    $ok[5] = 0
    Test-Reject '零欄' $ok '尺寸'
}

# 啟動使用替身，不會載入個人設定。
function Start-Stub {
    Send-Bytes ((New-Startup "$($s.Dir)\pwsh.exe" $s.Dir 0))
    Wait-Output 'SHELL-READY'
}

# 管線連接後仍須檢查每個封包。
function Test-BadPacket([string]$Name, [byte[]]$Packet, [string]$Reason) {
    Test-Session $Name {
        Start-Stub
        Send-Bytes ($Packet)
        $s.In.Close()
        Wait-Output ''
        Assert-Exit $Reason
    }
}

# 拆分、合併和不透明資料。
function Test-Transport {
    Test-BadPacket '再次啟動' (New-Startup $modern $base) '重複'
    Test-BadPacket '未知種類' (New-Packet X @(1)) '種類'
    Test-BadPacket '調整尺寸短少' (New-Packet R @(80,0,24)) '尺寸'
    Test-BadPacket '列數超限' (New-Packet R @(80,0,0,128)) '尺寸'
    Test-BadPacket '資料截斷' @(68,2,0,0,0,65) '截斷'
    Test-Session '逐位元組分段及正式參數' {
        $start = New-Startup "$($s.Dir)\pwsh.exe" $s.Dir 0
        foreach ($b in $start) { Send-Bytes @($b) }
        Wait-Output 'SHELL-READY'
        Send-Bytes ((New-Line 'exit'))
        Wait-Output ''
        Assert-Exit '' 'SHELL-DONE'
    }
    Test-Session '二進位資料不檢查 UTF-8' {
        Start-Stub
        Send-Bytes ((New-Packet D @(255,65,13)))
        Wait-Output ''
        Assert-Exit '' 'SHELL-DONE'
    }
    Test-Session '輸出端關閉' {
        Start-Stub
        $shell = Get-ChildProcess 'shell'
        $s.Out.Close()
        Send-Bytes ((New-Packet D @(65)))
        Assert-Exit '輸出'
        if (!$shell.WaitForExit($deadline)) { throw '輸出端關閉後仍有 shell' }
    }
}

# 按識別檔查詢測試程式，不使用程序名稱結束程序。
function Get-ChildProcess([string]$Name) {
    $file = Join-Path $s.Dir $Name
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($timer.ElapsedMilliseconds -lt $deadline) {
        if ([IO.File]::Exists($file) -and [IO.FileInfo]::new($file).Length) { return Get-Process -Id ([int][IO.File]::ReadAllText($file)) }
        Start-Sleep -Milliseconds 30
    }
    throw "沒有啟動 $Name"
}

# 即使仍有獨立視窗，輸出也要結束。
function Test-Close([string]$Mode) {
    Test-Session "結束 $Mode" {
        Start-Stub
        Send-Bytes ((New-Line 'children'))
        $shell = Get-ChildProcess 'shell'
        $attached = Get-ChildProcess 'attached'
        $window = Get-ChildProcess 'detached'
        $timer = [Diagnostics.Stopwatch]::StartNew()
        switch ($Mode) {
            'exit' { Send-Bytes ((New-Line 'exit')) }
            'EOF' { $s.In.Close() }
            '強制' { Stop-Fixture $s.P $s.Dir }
        }
        Wait-Output ''
        if ($Mode -ne '強制') { Assert-Exit '' }
        if (!$shell.WaitForExit($deadline) -or !$attached.WaitForExit($deadline) -or
            $timer.ElapsedMilliseconds -gt $deadline) { throw '主控台程序未及時結束' }
        if ($window.WaitForExit(200)) { throw '誤關獨立程式' }
        [IO.File]::WriteAllText("$($s.Dir)/release", 'ok')
        if (!$window.WaitForExit($deadline)) { throw '獨立程式未自行結束' }
    }
}

# 在兩個版本中核對目錄、原始環境、輸入和退出時的尾端輸出。
function Test-Shell([string]$Shell, [int]$Code) {
    Test-Session "$([IO.Path]::GetFileName($Shell)) exit $Code" {
        Send-Bytes ((New-Startup $Shell $s.Dir))
        Wait-Output '> '
        $query = 'if(!$env:EM_PARENT_PROCESS_ID -and $pwd.Path -ceq $env:TF_PROBE){"中文"+"成功"}'
        Send-Bytes ([byte[]]((New-Line $query) + (New-Line ('"結束"+"完成";exit ' + $Code))))
        Wait-Output ''
        Assert-Exit '' '結束完成'
        if (!$utf.GetString($s.Bytes.ToArray()).Contains('中文成功')) { throw '目錄、環境或輸入不符' }
    }
}

# 目錄名即使可匹配同層的另一個目錄，也只能進入指定的專案。
function Test-LiteralDirectory([string]$Shell, [string]$Leaf) {
    Test-Session "$([IO.Path]::GetFileName($Shell)) 專案 $Leaf" {
        $dir = [IO.Directory]::CreateDirectory("$($s.Dir)/$Leaf").FullName
        [void][IO.Directory]::CreateDirectory("$($s.Dir)/A")
        [void][IO.Directory]::CreateDirectory(($s.Dir + '/x`a'))
        [IO.File]::WriteAllText("$dir/expected", 'ok')
        Send-Bytes ((New-Startup $Shell $dir))
        Wait-Output '> '
        Send-Bytes ((New-Line 'if([IO.File]::Exists((Join-Path $pwd.Path expected))){"LITERAL"+"-PASS"};exit'))
        Wait-Output ''
        Assert-Exit '' 'LITERAL-PASS'
    }
}

# 用替身檢查完整的正式命令列，不載入個人設定。
function Test-Arguments([string]$Program, [string]$Leaf, [bool]$Fix) {
    Test-Session "$Program 參數 $Leaf" {
        $dir = [IO.Directory]::CreateDirectory("$($s.Dir)/$Leaf").FullName
        $stub = "$dir\$Program"
        [IO.File]::Copy("$base/child.exe", $stub)
        [IO.File]::WriteAllText("$dir/report-args", 'ok')
        Send-Bytes ((New-Startup $stub $dir 0))
        Wait-Output ''
        $expected = $Program
        if ($Fix) {
            $expected += ' -NoExit -Command "Microsoft.PowerShell.Management\Set-Location -LiteralPath ([Environment]::CurrentDirectory) -ErrorAction Stop"'
        }
        Assert-Exit '' 'ARGS-DONE'
        if ([IO.File]::ReadAllText("$dir/args") -cne $expected) { throw '正式參數不符' }
    }
}

# 持續輸出時中止命令並在同一個終端查詢新尺寸。
function Test-Interrupt {
    Test-Session '大量輸出、縮放和中斷' {
        Send-Bytes ((New-Startup $modern $s.Dir))
        Wait-Output '> '
        Send-Bytes ((New-Line '1..50000|%{"COUNT-{0:D5}" -f $_}; Start-Sleep 40'))
        Wait-Output 'COUNT-00100'
        $s.Bytes.SetLength(0)
        Send-Bytes ([byte[]]((New-Packet R @(72,0,18,0)) + (New-Packet D @(3))))
        Wait-Output '> '
        Send-Bytes ((New-Line '$Host.UI.RawUI.WindowSize.ToString();exit'))
        Wait-Output ''
        Assert-Exit '' '72,18'
    }
}

# 編譯測試用程式，避免安裝結果左右通訊測試。
function Build-Fixture {
    [IO.File]::Copy("$native/traceforge-conpty.c", "$base/traceforge-conpty.c")
    [IO.File]::Copy("$PSScriptRoot/conpty-child.c", "$base/child.c")
    Push-Location -LiteralPath $base
    try {
        & $Gcc @flags traceforge-conpty.c -o traceforge-conpty.exe
        if ($LASTEXITCODE) { throw '連線程式編譯失敗' }
        & $Gcc @flags child.c -o child.exe
        if ($LASTEXITCODE) { throw '主控台測試編譯失敗' }
        & $Gcc @flags -mwindows child.c -o window.exe
        if ($LASTEXITCODE) { throw '視窗測試編譯失敗' }
        [IO.File]::Copy("$base/child.exe", "$base/pwsh.exe")
    } finally { Pop-Location }
}

$before = @(Get-HistoryStamp)
Build-Fixture
Test-Install
Test-InvalidStart
Test-Transport
foreach ($mode in 'exit','EOF','強制') { Test-Close $mode }
Test-Shell $legacy 0
Test-Shell $modern 7
Test-LiteralDirectory $legacy '[A]'
Test-LiteralDirectory $legacy 'x``a'
Test-LiteralDirectory $modern '[A]'
Test-Arguments powershell.exe normal $false
Test-Arguments powershell.exe '[A]' $true
Test-Arguments powershell.exe 'x``a' $true
Test-Arguments powershell.exe 'only]' $true
Test-Arguments pwsh.exe '[A]' $false
Test-Interrupt
if (($before -join '|') -cne (@(Get-HistoryStamp) -join '|')) { throw '個人歷史檔資訊變動' }
if ($failures.Count) { throw "共 $($failures.Count) 例失敗" }
