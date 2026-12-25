#requires -Version 7.6
# code-mereology-leaf: native/sd-leaf-runner.md
[CmdletBinding()]
param(
    [string]$Gcc = (Join-Path $HOME 'scoop/apps/gcc/current/bin/gcc.exe'),
    [string]$Python = (Join-Path $env:LOCALAPPDATA 'Programs/Python/Python312/python.exe')
)
$ErrorActionPreference = 'Stop'
$native = [IO.Path]::GetFullPath("$PSScriptRoot/../native")
$base = [IO.Directory]::CreateTempSubdirectory('TF-Runner-').FullName
$dir = [IO.Directory]::CreateDirectory("$base/專案 [A] 😀").FullName
$scriptPath = Join-Path $dir '測試 😀.py'
$modern = Join-Path $PSHOME 'pwsh.exe'
$utf = [Text.UTF8Encoding]::new($false, $true)
$deadline = 10000
$failures = [Collections.Generic.List[string]]::new()
$base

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
    foreach ($a in '-NoProfile','-File',"$native/install-runner.ps1",'-Gcc',$Compiler) { $info.ArgumentList.Add($a) }
    $p = [Diagnostics.Process]::Start($info)
    $err = $p.StandardError.ReadToEndAsync()
    if (!$p.WaitForExit(30000)) { Stop-Fixture $p $Folder; throw '安裝逾時' }
    if (!$err.Wait($deadline)) { throw '安裝錯誤管線未關閉' }
    if ($Reason -and $p.ExitCode -and $err.Result.Contains($Reason)) { return }
    if ($Reason -or $p.ExitCode) { throw "安裝結果錯誤 $($err.Result)" }
}

# 建立隔離安裝，測試不可改寫異常檔案。
function Install-Runner {
    $folder = [IO.Directory]::CreateDirectory("$base/安裝 測試😀").FullName
    Test-Example '拒絕相對編譯器' { Invoke-Install $folder 'gcc.exe' '完整路徑' }
    Test-Example '拒絕空白編譯器' { Invoke-Install $folder '' '完整路徑' }
    Test-Example '缺少共用安裝腳本' {
        [IO.File]::Copy("$native/install-runner.ps1", "$folder/install-runner.ps1")
        $native = $folder
        Invoke-Install $folder 'gcc.exe' 'install-helper.ps1'
    }
    Invoke-Install $folder $Gcc ''
    $digest = [IO.File]::ReadAllText("$native/runner.sha256").Trim()
    if ($digest -cnotmatch '^[A-F0-9]{64}$') { throw '無效發行摘要' }
    $target = [IO.Path]::GetFullPath("$folder/TraceForge/native/$digest/traceforge-runner.exe")
    Test-Example '安裝及重跑' {
        Invoke-Install $folder $Gcc ''
        if ((Get-FileHash -LiteralPath $target).Hash -cne $digest) { throw '摘要不同' }
    }
    $bad = [IO.Directory]::CreateDirectory("$base/異常/TraceForge/native/$digest").FullName
    Test-Example '保留異常安裝' {
        $file = Join-Path $bad 'traceforge-runner.exe'
        [IO.File]::WriteAllText($file, '保留')
        Invoke-Install "$base/異常" $Gcc '摘要'
        if ([IO.File]::ReadAllText($file) -cne '保留') { throw '被改寫' }
    }
    $script:exe = $target
}

# 在暫存專案中啟動受測程序，輸入與輸出使用獨立管線。
function New-RunInfo([string]$Program) {
    $info = [Diagnostics.ProcessStartInfo]::new($Program)
    $info.WorkingDirectory = $dir
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $info.RedirectStandardOutput = $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $info.StandardErrorEncoding = $utf
    $e = $info.Environment
    $e.Clear()
    foreach ($key in 'SystemRoot','SystemDrive','WINDIR','ProgramData','ProgramFiles','ComSpec','OS',
             'USERNAME','PATHEXT','PROCESSOR_ARCHITECTURE') { $e[$key] = [Environment]::GetEnvironmentVariable($key) }
    foreach ($key in 'USERPROFILE','HOME','TEMP','TMP','APPDATA','LOCALAPPDATA') { $e[$key] = $dir }
    $e['PATH'] = "$env:SystemRoot\System32;$env:SystemRoot"
    $e['EM_PARENT_PROCESS_ID'] = '1234'
    $e['Keep_Test'] = 'same'
    $e['Mixed_Case'] = 'previous'
    return $info
}

$fixture = @'
import os, subprocess, sys, threading, time
from pathlib import Path

limit = threading.Timer(22, os._exit, [99])
limit.daemon = True
limit.start()
mode = sys.argv[1]
if mode == "exit":
    import ctypes
    ctypes.windll.kernel32.ExitProcess(ctypes.c_uint(int(sys.argv[2])))
if mode == "args":
    assert sys.argv[2:] == ["零 😀", "", '引"號', '尾端 \\', '\\"', 'a&b|c%X%']
    assert Path.cwd() == Path(__file__).parent == Path(os.environ["PYTHONPATH"])
    assert os.environ["KEEP_TEST"] == "same"
    assert os.environ["MIXED_CASE"] == "新=值😀"
    assert not os.getenv("EM_PARENT_PROCESS_ID")
    print("完成😀")
    print("標準錯誤", file=sys.stderr)
    sys.exit(17)
if mode == "echo":
    print("請輸入")
    for i in range(2):
        print(input())
    try:
        input()
    except EOFError:
        print("結束")
if mode in ("abort", "orphan"):
    child = None
    if mode == "orphan":
        child = subprocess.Popen([sys.executable, "-S", "-c", "import time;time.sleep(4)"],
                                 stdin=subprocess.DEVNULL)
    print(child.pid if child else 0)
    threading.Thread(target=os.write, args=(1, b'x' * 8000000), daemon=True).start()
    input()
    os._exit(23)
if mode == "large":
    sys.stdout.buffer.write(b'x' * 1500000 + b'END')
if mode == "idle":
    print("開始")
    time.sleep(11)
if mode in ("normal", "stop", "disconnect"):
    wait = 4 if mode == "normal" else 16
    child = subprocess.Popen([sys.executable, "-S", "-c", "import time;time.sleep(%s)" % wait],
                             stdin=subprocess.DEVNULL)
    print(os.getpid(), child.pid)
    input()
    if mode == "normal":
        print("正常")
        sys.exit(19)
    if mode == "disconnect":
        print("x" * 1000000)
    time.sleep(15)
'@

# 只使用已安裝的直譯器並停用套件安裝。
function New-RunProject {
    if (![IO.Path]::IsPathFullyQualified($Python) -or ![IO.File]::Exists($Python)) { throw '需要 Python 完整路徑' }
    $info = New-RunInfo $Python
    foreach ($a in '-I','-m','venv','--without-pip',"$dir/.venv") { $info.ArgumentList.Add($a) }
    $p = [Diagnostics.Process]::Start($info)
    $err = $p.StandardError.ReadToEndAsync()
    if (!$p.WaitForExit(30000)) { Stop-Fixture $p $dir; throw '建立虛擬環境逾時' }
    if ($p.ExitCode) { throw $err.Result }
    [IO.File]::WriteAllText($scriptPath, $fixture)
}


# 將長度和原始內容合併為一包。
function New-Bytes([byte[]]$Body) {
    return ,[byte[]]([BitConverter]::GetBytes([uint32]$Body.Length) + $Body)
}

# 每個欄位均含結尾的零位元組。
function New-Packet([string[]]$Fields) {
    New-Bytes ($utf.GetBytes(($Fields -join "`0") + "`0"))
}

# 程式與參數透過 UTF-8 傳入，執行器不依賴系統字碼頁。
function New-PythonPacket([string]$Mode, [string[]]$Extra = @()) {
    $program = [IO.Path]::GetFullPath("$dir/.venv/Scripts/python.exe")
    $fields = @($program,$dir,'PYTHONUNBUFFERED=1','PYTHONIOENCODING=utf-8',"PYTHONPATH=$dir",
                'MIXED_case=first','mixed_CASE=新=值😀','EM_PARENT_PROCESS_ID=555','',$scriptPath,$Mode)
    New-Packet ($fields + $Extra)
}

# 在不同程序測試，案例失敗時也須清理這次的工作物件。
function Test-Program([string]$Name, [scriptblock]$Check) {
    Test-Example $Name {
        $p = [Diagnostics.Process]::Start((New-RunInfo $exe))
        $inputStream = $p.StandardInput.BaseStream
        $err = $p.StandardError.ReadToEndAsync()
        try {
            & $Check
        } finally {
            if (!$p.HasExited) { Stop-Fixture $p $dir }
            $p.Dispose()
        }
    }
}

# 等待一行完整回應，超時不得卡住其他案例。
function Read-Reply {
    $reply = $p.StandardOutput.ReadLineAsync()
    if (!$reply.Wait($deadline)) { throw '讀取逾時' }
    return $reply.Result
}

# 檢查結束碼及執行器診斷。
function Assert-Result([uint32]$Code) {
    if (!$p.WaitForExit($deadline) -or !$err.Wait($deadline)) { throw '等候退出逾時' }
    $actual = [long]$p.ExitCode -band 4294967295L
    if ($actual -ne $Code -or $err.Result -cne "EXIT=$Code`n") { throw "預期 $Code，收到 $actual 及 [$($err.Result)]" }
}

# 任何不合法啟動資料皆不得交由主程式執行。
function Test-Reject([string]$Name, [byte[]]$Packet) {
    Test-Program $Name {
        $out = $p.StandardOutput.ReadToEndAsync()
        $inputStream.Write($Packet)
        $inputStream.Close()
        if (!$p.WaitForExit($deadline) -or !$err.Wait($deadline) -or !$out.Wait($deadline)) { throw '退出逾時' }
        if (!$p.ExitCode -or $out.Result -or $err.Result -notmatch '[一-龥]' -or $err.Result.Contains('EXIT=')) {
            throw "拒絕失敗 $($err.Result)"
        }
    }
}

# 驗證啟動資料邊界、檔案種類及系統啟動失敗。
function Test-Invalid {
    $broken = Join-Path $dir 'bad.exe'
    [IO.File]::WriteAllText($broken, '不是程式')
    Test-Reject '長度零' ([byte[]]@(0,0,0,0))
    Test-Reject '長度超限' ([byte[]]@(1,0,1,0))
    Test-Reject '長度截斷' ([byte[]]@(1,0,0))
    Test-Reject '內容截斷' ([byte[]]@(2,0,0,0,32))
    Test-Reject '編碼錯誤' (New-Bytes ([byte[]]@(0xff,0)))
    Test-Reject '缺少環境結尾' (New-Packet @($Python,$dir,'X=1'))
    Test-Reject '缺少引數結尾' (New-Bytes ($utf.GetBytes("$Python`0$dir`0`0x")))
    Test-Reject '變數名稱空白' (New-Packet @($Python,$dir,'=x',''))
    Test-Reject '變數缺等號' (New-Packet @($Python,$dir,'x',''))
    Test-Reject '相對執行檔' (New-Packet @('python.exe',$dir,''))
    Test-Reject '相對工作目錄' (New-Packet @($Python,'.',''))
    Test-Reject '拒絕 UNC 路徑' (New-Packet @('\\localhost\test\test.exe',$dir,''))
    Test-Reject '缺少程式' (New-Packet @("$dir\missing.exe",$dir,''))
    Test-Reject '目錄當執行檔' (New-Packet @($dir,$dir,''))
    Test-Reject '副檔名不符' (New-Packet @($scriptPath,$dir,''))
    Test-Reject '檔案當工作目錄' (New-Packet @($Python,$broken,''))
    Test-Reject '目錄不存在' (New-Packet @($Python,"$dir\missing",''))
    Test-Reject '命令列太長' (New-Packet @($Python,$dir,'',('a' * 32768)))
    Test-Reject '啟動失敗' (New-Packet @($broken,$dir,''))
}


# 固定三種結束情境的程序身分，避免以名稱判斷殘留程序。
function Get-Family([int[]]$Ids) {
    $parents = "ParentProcessId=$($p.Id) OR ParentProcessId=$($Ids[1])"
    $items = Get-CimInstance Win32_Process -Filter "Name='python.exe' AND ($parents)" -OperationTimeoutSec 4
    $allIds = @($Ids) + @($items.ProcessId)
    if ($allIds.Count -ne 4) { throw "虛擬環境程序數量不符 $allIds" }
    foreach ($number in $allIds) {
        $item = [Diagnostics.Process]::GetProcessById($number)
        [void]$item.Handle
        $item
    }
}

# 正常結束僅等主程式，主動中止則須清理所有程序。
function Test-Family([string]$Mode) {
    Test-Program "程序樹 $Mode" {
        $inputStream.Write((New-PythonPacket $Mode))
        $inputStream.Flush()
        $family = Get-Family ((Read-Reply) -split ' ')
        if ($Mode -eq 'stop') {
            Stop-Fixture $p $dir
        } elseif ($Mode -eq 'disconnect') {
            $p.StandardOutput.BaseStream.Close()
            $inputStream.WriteByte(10)
            $inputStream.Flush()
            if (!$p.WaitForExit($deadline) -or !$err.Wait($deadline) -or !$p.ExitCode -or
                $err.Result -notmatch '[一-龥]' -or $err.Result.Contains('EXIT=')) {
                throw '輸出中斷未報錯'
            }
        } else {
            $inputStream.WriteByte(10)
            $inputStream.Flush()
            if (!$p.WaitForExit(1000)) { throw '未及時退出' }
            Assert-Result 19
            if ((Read-Reply) -cne '正常' -or $family[1].HasExited) { throw '輸出缺失或後代程序提前退出' }
        }
        foreach ($item in $family) {
            if (!$item.WaitForExit(6000)) { throw "程序仍在執行 $($item.Id)" }
            $item.Dispose()
        }
    }
}

# 模擬輸出超過管線容量，主程式從另一個執行緒結束的情況。
function Test-InterruptedWrite([string]$Mode) {
    Test-Program "寫入中途退出 $Mode" {
        $inputStream.Write((New-PythonPacket $Mode))
        $inputStream.Flush()
        $number = [int](Read-Reply)
        if ($Mode -eq 'orphan') {
            $child = [Diagnostics.Process]::GetProcessById($number)
            [void]$child.Handle
        }
        $first = [char[]]::new(128)
        $read = $p.StandardOutput.ReadBlockAsync($first, 0, $first.Length)
        if (!$read.Wait($deadline) -or ($first -join '') -cne ('x' * 128)) { throw '沒有收到開頭' }
        $inputStream.WriteByte(10)
        $inputStream.Flush()
        Start-Sleep -Milliseconds 200
        $rest = $p.StandardOutput.ReadToEndAsync()
        if (!$p.WaitForExit(1000)) { throw '尚在等候管線' }
        Assert-Result 23
        if (!$rest.Wait($deadline)) { throw '未收到結尾' }
        if ($Mode -eq 'orphan' -and ($child.HasExited -or !$child.WaitForExit(6000))) {
            throw '後代程序提前退出或未結束'
        }
    }
}

# 檢查跨字碼頁引數、雙向傳輸及輪詢成本。
function Test-Communication {
    Test-Program '逐位元組傳入路徑、環境與特殊引數' {
        $packet = New-PythonPacket 'args' @('零 😀','','引"號','尾端 \','\"','a&b|c%X%')
        foreach ($b in $packet) {
            $inputStream.WriteByte($b)
            $inputStream.Flush()
        }
        Assert-Result 17
        if ((Read-Reply) -cne '完成😀' -or (Read-Reply) -cne '標準錯誤') { throw '合併輸出不符' }
    }
    Test-Program '封包與首行合併、互動輸入與 EOF' {
        $packet = New-PythonPacket 'echo'
        $inputStream.Write([byte[]]($packet + $utf.GetBytes("你好😀`n")))
        $inputStream.Flush()
        if ((Read-Reply) -cne '請輸入' -or (Read-Reply) -cne '你好😀') { throw '第一行不符' }
        $inputStream.Write($utf.GetBytes("第二行`n"))
        $inputStream.Flush()
        if ((Read-Reply) -cne '第二行') { throw '第二行不符' }
        $inputStream.Close()
        Assert-Result 0
        if ((Read-Reply) -cne '結束') { throw '未收到 EOF' }
    }
    Test-Program '大量輸出含結尾' {
        $out = $p.StandardOutput.ReadToEndAsync()
        $inputStream.Write((New-PythonPacket 'large'))
        $inputStream.Flush()
        Assert-Result 0
        if (!$out.Wait($deadline) -or $out.Result -cne ('x' * 1500000 + 'END')) { throw '輸出內容不同' }
    }
    Test-Program '閒置十秒' {
        $inputStream.Write((New-PythonPacket 'idle'))
        $inputStream.Flush()
        if ((Read-Reply) -cne '開始') { throw '未開始' }
        Start-Sleep -Seconds 10
        $p.Refresh()
        $cpu = $p.TotalProcessorTime.TotalMilliseconds
        if ($p.HasExited -or $cpu -gt 100) { throw "提前結束或耗用過高 $cpu ms" }
        "累計 CPU 時間 $cpu ms"
        Assert-Result 0
    }
}

Install-Runner
New-RunProject
Test-Invalid
foreach ($value in 0,1,255,256,3221225477L,4294967295L) {
    Test-Program "完整結束碼 $value" {
        $inputStream.Write((New-PythonPacket 'exit' @("$value")))
        $inputStream.Flush()
        Assert-Result $value
    }
}
foreach ($mode in 'abort','orphan') { Test-InterruptedWrite $mode }
Test-Communication
foreach ($mode in 'normal','stop','disconnect') { Test-Family $mode }
if ($failures.Count) { throw "失敗 $failures" }
