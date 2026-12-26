#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-run-console.md
[CmdletBinding()]
param(
    [string]$Runtime = (Join-Path $env:LOCALAPPDATA 'TraceForge'),
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'),
    [string]$Python = (Join-Path $env:LOCALAPPDATA 'Programs/Python/Python312/python.exe'),
    [string]$Go = $env:TRACEFORGE_GO,
    [switch]$ToolWindow,
    [switch]$Benchmark,
    [switch]$PythonBenchmark,
    [switch]$Empty,
    [switch]$View,
    [switch]$Compile,
    [string]$JavaHome = $env:TRACEFORGE_JAVA_HOME,
    [string]$GoMode = (Join-Path $env:LOCALAPPDATA 'TraceForge/packages/go-mode-1.6.0/go-mode.el')
)
$ErrorActionPreference = 'Stop'
if ($PythonBenchmark) { $Benchmark = $true }
if ($Benchmark) {
    if ($Compile) { throw 'Run 量測只使用原始碼' }
    $ToolWindow = $true
}
if ([int]$View.IsPresent + [int]$Empty.IsPresent + [int]$ToolWindow.IsPresent -gt 1) {
    throw '請只指定 -View、-Empty 或 -ToolWindow 其中之一'
}
$root = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$lab = [IO.Directory]::CreateTempSubdirectory('TF-Console-').FullName
$lab
$project = [IO.Directory]::CreateDirectory("$lab/專案 [A] 😀").FullName
$init = [IO.Directory]::CreateDirectory("$lab/init").FullName
$lib = [IO.Directory]::CreateDirectory("$lab/lisp").FullName
$emacs = Join-Path $EmacsHome 'bin/emacs.exe'
$suite = 'run-console'
$units = @()
# 測試依預設安裝位置或 Scoop 接合點選取本機 Go，不從 PATH 搜尋。
function Get-TestGo {
    $standard = "$env:ProgramFiles/Go/bin/go.exe"
    if ($Go) { return $Go }
    if (Test-Path -LiteralPath $standard) { return $standard }
    $current = Get-Item -LiteralPath "$env:USERPROFILE/scoop/apps/go/current"
    return Join-Path $current.ResolveLinkTarget($true).FullName 'bin/go.exe'
}

# 只讀取發行檔，不執行候選工具。版本段數可超過四段。
function Get-TestJdk([string]$Folder) {
    if ($Folder -notmatch '^[a-z]:[\\/]' -or $Folder.Contains(';')) { return }
    foreach ($name in 'bin/java.exe','bin/javac.exe','lib/modules','release') {
        if (![IO.File]::Exists("$Folder/$name")) { return }
    }
    try {
        $line = [IO.File]::ReadLines("$Folder/release") |
            Where-Object { $_ -cmatch '^JAVA_VERSION="[0-9]+(?:\.[0-9]+)*"$' } | Select-Object -First 1
        if (!$line) { return }
        $version = [Numerics.BigInteger[]]$line.Split('"')[1].Split('.')
        if ($version[0] -ge 21) { return @{ Home = $Folder; Version = $version } }
    } catch [IO.IOException], [UnauthorizedAccessException] { return }
}

# 逐段比較數字，缺少的段落視為零。
function Test-NewerJdk($Left, $Right) {
    if (!$Right) { return $true }
    for ($i = 0; $i -lt [Math]::Max($Left.Length, $Right.Length); $i++) {
        $a = $Left[$i] ?? [Numerics.BigInteger]::Zero
        $b = $Right[$i] ?? [Numerics.BigInteger]::Zero
        if ($a -ne $b) { return $a -gt $b }
    }
    return $false
}

# 明確指定時不另尋替代品。自動搜尋只用個人目錄下的 JDK 21。
function Get-TestJavaHome {
    $errorText = '需要 JDK 21 以上，請用 -JavaHome 指定完整目錄路徑'
    if ($JavaHome) {
        if (!(Get-TestJdk $JavaHome)) { throw $errorText }
        return $JavaHome
    }
    $best = Get-TestJdk $env:JAVA_HOME
    if ($best) { return $best.Home }
    $dirs = Get-ChildItem -LiteralPath "$env:USERPROFILE/.jdks" -Directory -ErrorAction SilentlyContinue
    foreach ($dir in $dirs) {
        $item = Get-TestJdk $dir.FullName
        if (!$item -or $item.Version[0] -ne 21) { continue }
        if (Test-NewerJdk $item.Version $best.Version) { $best = $item }
    }
    if (!$best) { throw $errorText }
    return $best.Home
}

if ($ToolWindow) {
    $JavaHome = Get-TestJavaHome
    $Go = Get-TestGo
    if (![IO.Path]::IsPathFullyQualified($Go) -or ![IO.File]::Exists($Go)) { throw '需要 Go 完整路徑' }
    $expected = '6FDF473D2D05EF0E1E968A9485A61A0700FDAD1E2AB6CF8A85506DD19496B716'
    if (![IO.Path]::IsPathFullyQualified($GoMode) -or ![IO.File]::Exists($GoMode) -or
        (Get-FileHash -LiteralPath $GoMode -Algorithm SHA256).Hash -ne $expected) {
        throw "需要已驗證的 go-mode.el 完整路徑 $GoMode"
    }
    $suite = 'run'
    [void][IO.Directory]::CreateDirectory("$lab/scripts")
    [IO.File]::Copy("$root/scripts/traceforge-unittest.py", "$lab/scripts/traceforge-unittest.py")
    $units = 'actions','appearance','popup','editing','plugins','workbench','trust','trust-ui','run-view','run-python','run-go','run-java','run-console',
             'test-python','test-go','test-go-events','tests','test-tab','text-search','text-preview','find-window'
} elseif ($Empty -or $View) {
    $suite = if ($Empty) { 'run-empty' } else { 'run-view' }
    $units = 'actions','appearance','run-console'
}
$source = if ($Empty) { 'traceforge-run-view.el' } else { "traceforge-$suite.el" }
foreach ($unit in $units) {
    [IO.File]::Copy("$root/lisp/traceforge-$unit.el", "$lib/traceforge-$unit.el")
}
[IO.File]::Copy("$root/lisp/$source", "$lib/$source")
if (!$Empty) {
    $digest = [IO.File]::ReadAllText("$root/native/runner.sha256").Trim()
    if ($digest -cnotmatch '^[A-F0-9]{64}$') { throw '摘要格式不符' }
    $helper = "native/$digest/traceforge-runner.exe"
    if ((Get-FileHash -LiteralPath "$Runtime/$helper").Hash -cne $digest) { throw '執行器不符' }
    [void][IO.Directory]::CreateDirectory("$init/native/$digest")
    [void][IO.Directory]::CreateDirectory("$lab/native")
    [IO.File]::Copy("$Runtime/$helper", "$init/$helper")
    [IO.File]::Copy("$root/native/runner.sha256", "$lab/native/runner.sha256")
    if (![IO.Path]::IsPathFullyQualified($Python) -or ![IO.File]::Exists($Python)) { throw '需要 Python 完整路徑' }
}

# 只傳遞測試環境，避免從使用者目錄載入設定。
function New-TestEmacs {
    $info = [Diagnostics.ProcessStartInfo]::new($emacs)
    $info.WorkingDirectory = $lab
    $info.CreateNoWindow = $true
    $envs = $info.Environment
    $envs.Clear()
    foreach ($key in 'WINDIR','SystemRoot','SystemDrive','ComSpec','ProgramFiles','ProgramData',
             'PROCESSOR_ARCHITECTURE','PATHEXT','OS','USERNAME') { $envs[$key] = [Environment]::GetEnvironmentVariable($key) }
    foreach ($key in 'USERPROFILE','HOME','APPDATA','LOCALAPPDATA','TEMP','TMP') { $envs[$key] = $init }
    $envs['PATH'] = "$PSHOME;$env:SystemRoot\System32;$env:SystemRoot"
    if ($ToolWindow) {
        $envs['TRACEFORGE_GO'] = $Go
        $envs['TF_GO_MODE'] = $GoMode
        $envs['TRACEFORGE_JAVA_HOME'] = $JavaHome
        $envs['GOCACHE'] = "$lab/go-cache"
        $envs['GOPATH'] = "$lab/go-path"
        $envs['GOMODCACHE'] = "$lab/go-modules"
        $envs['GOTMPDIR'] = [IO.Directory]::CreateDirectory("$lab/go-temp").FullName
    }
    $envs['TF_PYTHON'] = $Python
    $envs['PYTHONNOUSERSITE'] = '1'
    foreach ($key in 'ROOT','FILE','NO_PLUGINS','NO_LSP') { $envs["TRACEFORGE_$key"] = '測試' }
    $envs['TRACEFORGE_SHELL'] = Join-Path $PSHOME 'pwsh.exe'
    foreach ($arg in '-Q','--init-directory',$init,'-L',$lib) { $info.ArgumentList.Add($arg) }
    return $info
}

if (!$Empty -and !$ToolWindow) {
    [IO.File]::WriteAllText("$lab/建置.py", @'
import os, sys, time
from pathlib import Path

assert Path.cwd() == Path(__file__).parent
assert os.environ["TF_BUILD_ONLY"] == "yes"
assert sys.stdin.buffer.read() == b""
print("建置就緒")
if sys.argv[1] == "hold":
    gate = Path(sys.argv[2])
    deadline = time.monotonic() + 12
    while not gate.exists():
        if time.monotonic() >= deadline:
            sys.exit(99)
        time.sleep(.01)
if sys.argv[1] == "large":
    sys.stdout.buffer.write((b'b' * 99 + b'\n') * 12000)
print("建置完成")
sys.exit(int(sys.argv[1]) if sys.argv[1].isdigit() else 0)
'@)
    [IO.File]::WriteAllText("$project/主程式 😀.py", @'
import ctypes, os, sys, threading, time
from pathlib import Path
limit = threading.Timer(20, os._exit, [98])
limit.daemon = True
limit.start()
mode = sys.argv[1]
if mode.isdigit():
    print("完成", mode)
    ctypes.windll.kernel32.ExitProcess(ctypes.c_uint(int(mode)))
if mode == "check":
    assert Path.cwd() == Path(__file__).parent == Path(os.environ["PYTHONPATH"])
    for name in ("ROOT", "FILE", "SHELL", "NO_LSP", "NO_PLUGINS"):
        assert "TRACEFORGE_" + name not in os.environ
    assert "EM_PARENT_PROCESS_ID" not in os.environ
    assert sys.argv[2:] == ["", '引"號', '尾端 \\', 'a&b']
    print("標準錯誤", file=sys.stderr)
    print("EXIT=9")
if mode == "error":
    raise ValueError("失敗示例")
if mode == "format":
    for b in '10%\r20%\r\n\x1b[31m紅色😀\x1b[0m\r\n'.encode():
        os.write(1, bytes([b]))
        time.sleep(.022)
if mode == "after-build":
    assert Path.cwd() == Path(__file__).parent and "TF_BUILD_ONLY" not in os.environ
    print("主程式就緒")
    lines = sys.stdin.readlines()
    assert lines == ["甲乙\n"]
    print("已收到", lines[0].strip())
if mode == "echo":
    for line in sys.stdin:
        print("回覆", line.strip())
    print("結束輸入")
if mode == "line":
    sys.stdout.buffer.write(b'x' * 1000000)
    print("尾")
if mode in ("sleep", "eof", "both"):
    print("就緒")
    if mode == "both":
        sys.stdout.buffer.write(b'y' * 1500000)
    else:
        time.sleep(2)
    data = sys.stdin.buffer.read()
    assert data == b'x' * (16383 if mode == "sleep" else 1048575) + b'\n'
    print("完整輸入")
if mode == "busy":
    time.sleep(.2)
    while True:
        sys.stdout.buffer.write((b'Q' * 99 + b'\n') * 100)
        time.sleep(.002)
if mode in ("closed-output", "closed-stop"):
    os.close(0)
    print("主程式識別碼", os.getpid())
    print("未接收")
    time.sleep(1 if mode == "closed-output" else 7)
    print("仍有輸出")
    sys.exit(41)
if mode == "idle":
    print("就緒")
    time.sleep(12)
'@)
}
if ($Compile) {
    $compileInfo = New-TestEmacs
    $compileInfo.RedirectStandardError = $true
    foreach ($arg in '--batch','--eval','(setq byte-compile-error-on-warn t)','-f','batch-byte-compile',"$lib/$source") {
        $compileInfo.ArgumentList.Add($arg)
    }
    $compiler = [Diagnostics.Process]::Start($compileInfo)
    $log = $compiler.StandardError.ReadToEndAsync()
    if (!$compiler.WaitForExit(30000) -or !$log.Wait(2000)) { throw '編譯逾時' }
    if ($compiler.ExitCode -or ![IO.File]::Exists("$lib/${source}c")) { throw "編譯失敗 $($log.Result)" }
}
$failed = $false
$entry = if ($Benchmark) { "$root/lisp/benchmark-run.el" } else { "$PSScriptRoot/$suite.el" }
$timeout = if ($Benchmark) { 300000 } else { 180000 }
$rounds = if ($PythonBenchmark) {
    'python-head','python-tail','python-run','python-load','python-stop'
} elseif ($ToolWindow -and !$Benchmark) { 'test-cold','test-preview','test-python','test-cache','console' } else { 'console' }
foreach ($round in $rounds) {
    $info = New-TestEmacs
    $logPath = "$lab/$round.log"
    $info.Environment['TF_ERT_LOG'] = $logPath
    if ($PythonBenchmark) { $info.Environment['TF_RUN_BENCH'] = $round }
    elseif ($round -ne 'console') { $info.Environment['TF_RUN_TEST_COLD'] = $round }
    foreach ($arg in '-l',$entry) { $info.ArgumentList.Add($arg) }
    $gui = [Diagnostics.Process]::Start($info)
    if (!$gui.WaitForExit($timeout)) { throw "測試逾時 Emacs PID $($gui.Id)" }
    Get-Content -LiteralPath $logPath -Encoding utf8
    if ($gui.ExitCode) { $failed = $true }
}
if ($failed) { exit 1 }
exit 0
