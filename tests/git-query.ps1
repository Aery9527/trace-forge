#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-git-query.md
[CmdletBinding()]
param(
    [string]$Runtime = (Join-Path $env:LOCALAPPDATA 'TraceForge'),
    [string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'),
    [string]$Git = (Join-Path $env:ProgramFiles 'Git/cmd/git.exe'),
    [string]$Python = (Join-Path $env:LOCALAPPDATA 'Programs/Python/Python312/python.exe'),
    [switch]$Benchmark,
    [switch]$BranchesBenchmark,
    [switch]$LogBenchmark,
    [switch]$LogWindowBenchmark,
    [switch]$LogBranchBenchmark,
    [switch]$InspectorBenchmark,
    [switch]$HistoryDiffBenchmark,
    [switch]$FileHistoryBenchmark,
    [switch]$PanelBenchmark,
    [switch]$DiffBenchmark,
    [switch]$Submit,
    [switch]$SubmitBenchmark,
    [switch]$AddBenchmark,
    [switch]$MixedBenchmark,
    [switch]$Compile
)
$ErrorActionPreference = 'Stop'
if (([int]$FileHistoryBenchmark.IsPresent + [int]$HistoryDiffBenchmark.IsPresent + [int]$InspectorBenchmark.IsPresent + [int]$LogBranchBenchmark.IsPresent + [int]$LogWindowBenchmark.IsPresent + [int]$LogBenchmark.IsPresent + [int]$BranchesBenchmark.IsPresent + [int]$PanelBenchmark.IsPresent + [int]$Benchmark.IsPresent + [int]$DiffBenchmark.IsPresent + [int]$SubmitBenchmark.IsPresent + [int]$AddBenchmark.IsPresent + [int]$MixedBenchmark.IsPresent) -gt 1) { throw '請只指定一種量測' }
if ($LogBranchBenchmark -or $InspectorBenchmark -or $HistoryDiffBenchmark -or $FileHistoryBenchmark) { $LogWindowBenchmark = $true }
$bulk = $AddBenchmark -or $MixedBenchmark
if ($bulk) { $SubmitBenchmark = $true }
if ($LogWindowBenchmark -or $BranchesBenchmark -or $PanelBenchmark -or $DiffBenchmark -or $SubmitBenchmark) { $Benchmark = $true }
if ($Submit -and ($Benchmark -or $LogBenchmark)) { throw '提交測試不可搭配其他量測' }
$cachedMix = $MixedBenchmark -and $Compile
if ($Benchmark -and $Compile -and !$cachedMix) { throw '只有混合提交量測可指定編譯快取' }
$root = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$emacs = "$EmacsHome/bin/emacs.exe"
$tools = @($Git,$emacs)
if (!$InspectorBenchmark -and !$HistoryDiffBenchmark -and !$FileHistoryBenchmark) { $tools += $Python }
foreach ($tool in $tools) {
    if (![IO.Path]::IsPathFullyQualified($tool) -or ![IO.File]::Exists($tool)) {
        throw "找不到測試工具 $tool"
    }
}
$lab = [IO.Directory]::CreateTempSubdirectory('TF-Git-').FullName
$lab
$lib = [IO.Directory]::CreateDirectory("$lab/lisp").FullName
$init = [IO.Directory]::CreateDirectory("$lab/init").FullName
$digest = [IO.File]::ReadAllText("$root/native/runner.sha256").Trim()
if ($digest -cnotmatch '^[A-F0-9]{64}$') { throw '執行器摘要不符' }
$runner = "native/$digest/traceforge-runner.exe"
if ((Get-FileHash -LiteralPath "$Runtime/$runner").Hash -cne $digest) { throw '執行器不符' }
[void][IO.Directory]::CreateDirectory("$init/native/$digest")
[void][IO.Directory]::CreateDirectory("$lab/native")
[IO.File]::Copy("$Runtime/$runner", "$init/$runner")
[IO.File]::Copy("$root/native/runner.sha256", "$lab/native/runner.sha256")
foreach ($unit in 'actions','appearance','plugins','workbench','popup','trust','trust-ui','run-console','git-query','git-patch','git-files') {
    [IO.File]::Copy("$root/lisp/traceforge-$unit.el", "$lib/traceforge-$unit.el")
}

[void][IO.Directory]::CreateDirectory("$lab/scripts")
foreach ($file in 'read-git-file.ps1', 'workspace-paths.ps1') { [IO.File]::Copy("$root/scripts/$file", "$lab/scripts/$file") }
if ($PanelBenchmark -or $DiffBenchmark) {
    foreach ($unit in 'editing','git','git-message','git-marks') {
        [IO.File]::Copy("$root/lisp/traceforge-$unit.el", "$lib/traceforge-$unit.el")
    }
}
if ($DiffBenchmark) {
    [IO.File]::Copy("$root/lisp/traceforge-git-diff.el", "$lib/traceforge-git-diff.el")
}

function New-QueryProcess([string]$Tool, [string]$Folder) {
    $info = [Diagnostics.ProcessStartInfo]::new($Tool)
    $info.WorkingDirectory = $Folder
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardError = $true
    $info.Environment.Clear()
    foreach ($key in 'SystemRoot','SystemDrive','WINDIR','ComSpec','PATHEXT','ProgramFiles','OS','USERNAME') {
        $info.Environment[$key] = [Environment]::GetEnvironmentVariable($key)
    }
    foreach ($key in 'HOME','APPDATA','LOCALAPPDATA','USERPROFILE','TEMP','TMP') { $info.Environment[$key] = $init }
    $info.Environment['PATH'] = "$env:SystemRoot\System32;$env:SystemRoot"
    return $info
}

function Invoke-QueryGit([string[]]$Options, [int]$Exit = 0) {
    $info = New-QueryProcess $Git $repo
    $info.RedirectStandardOutput = $true
    $info.Environment['GIT_CONFIG_NOSYSTEM'] = '1'
    foreach ($arg in @('-c','user.name=TraceForge','-c','user.email=test@example.invalid','-c','core.autocrlf=false') + $Options) {
        $info.ArgumentList.Add($arg)
    }
    $proc = [Diagnostics.Process]::Start($info)
    $log = $proc.StandardError.ReadToEndAsync()
    $output = $proc.StandardOutput.ReadToEndAsync()
    if (!$proc.WaitForExit(15000) -or $proc.ExitCode -ne $Exit) { throw "Git $Options 失敗 $($log.Result)" }
    return $output.Result.Trim()
}

function New-QueryRepo([string]$Name, [string]$Format = 'sha1') {
    $repo = [IO.Directory]::CreateDirectory("$lab/$Name").FullName
    $null = Invoke-QueryGit @('init','-q','-b','main',"--object-format=$Format")
    $null = Invoke-QueryGit @('config','core.autocrlf','false')
    return $repo
}

function Invoke-QueryEmacs([string[]]$Options) {
    $info = New-QueryProcess $emacs $lab
    $info.Environment['TF_ERT_LOG'] = "$lab/result.log"
    $info.Environment.Remove('TF_BULK_ADD') | Out-Null
    if ($bulk) { $info.Environment['TF_BULK_ADD'] = $(if ($MixedBenchmark) { 'commit' } else { '1' }) }
    if ($cachedMix -or $BranchesBenchmark -or $LogWindowBenchmark) {
        $info.Environment['TRACEFORGE_ROOT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($repo))
        $info.Environment['TRACEFORGE_FILE'] = ''
        $info.Environment['TRACEFORGE_NO_PLUGINS'] = '1'
        $info.Environment['TRACEFORGE_NO_LSP'] = '1'
    }
    $info.Environment['TRACEFORGE_GIT'] = $Git
    $info.Environment['TRACEFORGE_SHELL'] = "$PSHOME/pwsh.exe"
    $info.Environment['GIT_DIR'] = "$lab/wrong/.git"
    $info.Environment['GIT_INDEX_FILE'] = "$lab/wrong/.git/index"
    $info.Environment['GIT_CONFIG_COUNT'] = '1'
    $info.Environment['GIT_CONFIG_KEY_0'] = 'core.worktree'
    $info.Environment['GIT_CONFIG_VALUE_0'] = $init
    foreach ($name in $oids.Keys) { $info.Environment["TF_OID_$name"] = $oids[$name] }
    foreach ($arg in @('-Q','--init-directory',$init,'-L',$lib,'--eval','(setq native-comp-jit-compilation nil)') + $Options) {
        $info.ArgumentList.Add($arg)
    }
    $proc = [Diagnostics.Process]::Start($info)
    $log = $proc.StandardError.ReadToEndAsync()
    if ($Benchmark -or ($LogBenchmark -and '--batch' -notin $Options)) { Write-QueryPeak $proc }
    if (!$proc.WaitForExit(120000)) { throw "Emacs 測試逾時 $($proc.Id)" }
    if ($BranchesBenchmark -and ![IO.File]::Exists("$lab/result.log")) { throw '缺少分支量測結果' }
    if ([IO.File]::Exists("$lab/result.log")) { Get-Content -LiteralPath "$lab/result.log" -Encoding utf8 }
    if ($proc.ExitCode) { throw "Emacs 執行失敗 $($log.Result)" }
}

function Write-QueryPeak([Diagnostics.Process]$Process) {
    $end = [datetime]::UtcNow.AddSeconds(120)
    $peak = 0L
    while (!$Process.WaitForExit(50)) {
        if ([datetime]::UtcNow -gt $end) { throw "量測逾時 $($Process.Id)" }
        $Process.Refresh()
        if (!$Process.HasExited) { $peak = [Math]::Max($peak,$Process.PeakWorkingSet64) }
    }
    'Emacs 峰值工作集 {0:F3} MiB' -f ($peak / 1MB)
}

function Build-QueryModule {
    Invoke-QueryEmacs @('--batch','--eval','(setq byte-compile-error-on-warn t)','-f','batch-byte-compile',"$lib/traceforge-git-query.el")
    if (![IO.File]::Exists("$lib/traceforge-git-query.elc")) { throw '未產生編譯結果' }
}

function Initialize-QueryWorkbench {
    Get-ChildItem -LiteralPath "$root/lisp" -File -Filter 'traceforge-*.el' | Copy-Item -Destination $lib -Force
    [IO.File]::Copy("$root/native/traceforge-shift.el","$lab/native/traceforge-shift.el")
    [IO.File]::Copy("$root/scripts/bootstrap.el","$lab/scripts/bootstrap.el")
    $trust = @(1, @(,@(($repo.Replace('\','/').TrimEnd('/') + '/'),'trusted')))
    [IO.File]::WriteAllText("$init/trust.json", (ConvertTo-Json -InputObject $trust -Depth 5 -Compress))
}

function Invoke-LogImport([string[]]$Options, [string]$Data) {
    $info = New-QueryProcess $Git $repo
    $info.Environment['GIT_CONFIG_NOSYSTEM'] = '1'
    $info.RedirectStandardInput = $true
    $info.StandardInputEncoding = [Text.Encoding]::ASCII
    foreach ($arg in $Options) { $info.ArgumentList.Add($arg) }
    $proc = [Diagnostics.Process]::Start($info)
    $errors = $proc.StandardError.ReadToEndAsync()
    $proc.StandardInput.Write($Data)
    $proc.StandardInput.Close()
    if (!$proc.WaitForExit(30000)) { throw "匯入歷史逾時 $($proc.Id)" }
    if ($proc.ExitCode) { throw "匯入歷史失敗 $($errors.Result)" }
}

function New-LogBenchmarkRepo {
    $repo = New-QueryRepo 'logbench'
    $inputData = [Text.StringBuilder]::new()
    for ($i = 1; $i -le 10000; $i++) {
        $stamp = 1700000000 + $i
        $null = $inputData.Append("commit refs/heads/main`ncommitter TraceForge <test@example.invalid> $stamp +0000`ndata 7`nmessage`n`n")
    }
    Invoke-LogImport @('fast-import','--quiet','--date-format=raw') $inputData.ToString()
    if ((Invoke-QueryGit @('rev-list','--count','HEAD')) -ne '10000') { throw '提交筆數有誤' }
    return $repo
}

function Write-DiffFixture([switch]$Changed) {
    $lines = [string[]](1..10000 | ForEach-Object { '第{0:D5}行 測試資料 {1}' -f $_,('a' * 64) })
    if ($Changed) {
        foreach ($n in 99,9899) { $lines[$n] = $lines[$n].Replace('測試資料','變更資料') }
    }
    [IO.File]::WriteAllText("$repo/edit", ($lines -join "`n") + "`n")
}

if ($FileHistoryBenchmark) {
    $repo = New-QueryRepo 'file-bench'
    $data = [Text.StringBuilder]::new("blob`nmark :1`ndata 1`nx`n")
    for ($i = 1; $i -le 10000; $i++) {
        $stamp = 1700000000 + $i
        $length = $i.ToString().Length
        $null = $data.Append("commit refs/heads/main`ncommitter TraceForge <test@example.invalid> $stamp +0000`ndata $length`n$i`n")
        if ($i -eq 1) {
            $null = $data.Append("M 100644 :1 src/app/lib/sparse`n")
            for ($j = 0; $j -lt 1000; $j++) {
                $null = $data.Append(("M 100644 :1 src/app/{0:D2}/{1:D4}.txt`n" -f ($j % 50),$j))
            }
        }
        if ($i -eq 5001) {
            $null = $data.Append("R src/app/lib/old src/app/lib/frequent`n")
        } else {
            $name = if ($i % 10 -ne 1) { 'other' } elseif ($i -lt 5001) { 'old' } else { 'frequent' }
            $null = $data.Append("M 100644 inline src/app/lib/$name`ndata $length`n$i`n")
        }
        $null = $data.Append("`n")
    }
    Invoke-LogImport @('fast-import','--quiet','--date-format=raw') $data.ToString()
    if ((Invoke-QueryGit @('rev-list','--count','HEAD')) -ne '10000') { throw '提交筆數有誤' }
    $oids = @{}
    foreach ($n in 1,991,8991,9001,9991,10000) {
        $oids["step$n"] = Invoke-QueryGit @('rev-parse',"HEAD~$(10000 - $n)")
    }
    Initialize-QueryWorkbench
    [IO.File]::Copy("$root/lisp/benchmark-git-file-history.el","$lib/benchmark-git-file-history.el")
    Invoke-QueryEmacs @('-l',"$lab/scripts/bootstrap.el",'-l',"$lib/benchmark-git-file-history.el")
    if (![IO.File]::Exists("$lab/result.log")) { throw '缺少檔案歷史量測結果' }
    return
}

if ($HistoryDiffBenchmark) {
    $repo = New-QueryRepo 'history-diff'
    $oids = @{}
    foreach ($version in 'first','second') {
        Write-DiffFixture -Changed:($version -eq 'second')
        $null = Invoke-QueryGit @('add','edit')
        $null = Invoke-QueryGit @('commit','-qm',$version)
        $oids[$version] = Invoke-QueryGit @('rev-parse','HEAD')
    }
    [IO.File]::WriteAllText("$repo/edit",'uncommitted')
    Initialize-QueryWorkbench
    [IO.File]::Copy("$root/lisp/benchmark-git-history-diff.el","$lib/benchmark-git-history-diff.el")
    Invoke-QueryEmacs @('-l',"$lab/scripts/bootstrap.el",'-l',"$lib/benchmark-git-history-diff.el")
    if (![IO.File]::Exists("$lab/result.log")) { throw '缺少歷史差異量測結果' }
    return
}

if ($InspectorBenchmark) {
    $repo = New-QueryRepo 'inspector'
    $data = [Text.StringBuilder]::new()
    for ($i = 0; $i -le 21; $i++) {
        $stamp = 1700000000 + $i
        $mark = $i + 1
        $text = "v$i"
        $null = $data.Append("blob`nmark :$mark`ndata $($text.Length)`n$text`n")
        $null = $data.Append("commit refs/heads/main`ncommitter TraceForge <test@example.invalid> $stamp +0000`ndata 7`nmessage`n")
        for ($n = 1; $n -le 200; $n++) { $null = $data.Append("M 100644 :$mark file$n.txt`n") }
        $null = $data.Append("`n")
    }
    Invoke-LogImport @('fast-import','--quiet','--date-format=raw') $data.ToString()
    $ids = (Invoke-QueryGit @('rev-list','HEAD')) -split '\r?\n'
    if ($ids.Count -ne 22) { throw '提交筆數有誤' }
    $oids = @{ inspector = $ids -join ',' }
    Initialize-QueryWorkbench
    [IO.File]::Copy("$root/lisp/benchmark-git-inspector.el","$lib/benchmark-git-inspector.el")
    Invoke-QueryEmacs @('-l',"$lab/scripts/bootstrap.el",'-l',"$lib/benchmark-git-inspector.el")
    if (![IO.File]::Exists("$lab/result.log")) { throw '缺少提交檢視量測結果' }
    return
}

if ($LogWindowBenchmark) {
    $repo = New-LogBenchmarkRepo
    $oids = @{
        logbench = Invoke-QueryGit @('rev-parse','HEAD')
        logsecond = Invoke-QueryGit @('rev-parse','HEAD~1')
    }
    if ($LogBranchBenchmark) {
        $oids.logthird = Invoke-QueryGit @('rev-parse','HEAD~2')
        $oids.logfourth = Invoke-QueryGit @('rev-parse','HEAD~3')
        $rows = 1..999 | ForEach-Object {
            $id = if ($_ -eq 998) { $oids.logthird } else { $oids.logsecond }
            "create refs/heads/feature/{0:D5} $id" -f $_
        }
        Invoke-LogImport @('update-ref','--stdin') (($rows -join "`n") + "`n")
        $null = Invoke-QueryGit @('pack-refs','--all')
        $refs = Invoke-QueryGit @('for-each-ref','--format=%(objectname) %(refname)','refs/heads')
        $packed = [IO.File]::ReadAllLines("$repo/.git/packed-refs") -cmatch ' refs/heads/'
        if ($packed.Length -ne 1000 -or ($packed -join "`n") -cne $refs.Replace("`r`n","`n") -or
            (Invoke-QueryGit @('symbolic-ref','HEAD')) -cne 'refs/heads/main' -or
            (Invoke-QueryGit @('rev-parse','HEAD')) -cne $oids.logbench) { throw '分支量測資料有誤' }
    }
    Initialize-QueryWorkbench
    [IO.File]::Copy("$root/lisp/benchmark-git-window.el","$lib/benchmark-git-window.el")
    Invoke-QueryEmacs @('-l',"$lab/scripts/bootstrap.el",'-l',"$lib/benchmark-git-window.el")
    if (![IO.File]::Exists("$lab/result.log")) { throw '缺少 Git 工具窗量測結果' }
    return
}

if ($BranchesBenchmark) {
    $oids = @{}
    $repo = New-QueryRepo '專案 [A] 😀'
    $null = Invoke-QueryGit @('commit','--allow-empty','-qm','initial')
    $null = Invoke-QueryGit @('branch','修正/%b')
    $null = Invoke-QueryGit @('symbolic-ref','HEAD','refs/heads/修正/%b')
    $id = Invoke-QueryGit @('rev-parse','HEAD')
    $rows = 1..998 | ForEach-Object { "$id refs/heads/feature/{0:D5}" -f $_ }
    [IO.File]::WriteAllText("$repo/.git/packed-refs", ($rows -join "`n") + "`n")
    $refs = Invoke-QueryGit @('for-each-ref','--format=%(refname)','refs/heads')
    if ($refs.Split("`n").Length -ne 1000) { throw '分支筆數不符' }
    Initialize-QueryWorkbench
    [IO.File]::Copy("$root/lisp/benchmark-git-branches.el","$lib/benchmark-git-branches.el")
    Invoke-QueryEmacs @('-l',"$lab/scripts/bootstrap.el",'-l',"$lib/benchmark-git-branches.el")
    return
}

$repo = New-QueryRepo '專案 [A] 😀'
$old = "舊 '名稱.txt"
foreach ($name in 'both','edit','index','delete','conflict',$old) { [IO.File]::WriteAllText("$repo/$name",$name) }
if ($DiffBenchmark) {
    Write-DiffFixture
    "左側 $((Get-Item -LiteralPath "$repo/edit").Length) 位元組"
}
[IO.File]::WriteAllBytes("$repo/all",[byte[]](0..255))
[IO.File]::WriteAllBytes("$repo/limit",[byte[]]::new(1048576))
[IO.File]::WriteAllBytes("$repo/large",[byte[]]::new(1048577))
[IO.File]::WriteAllBytes("$repo/empty",[byte[]]::new(0))
$null = Invoke-QueryGit @('add','.')
$null = Invoke-QueryGit @('commit','-qm','initial')
$null = Invoke-QueryGit @('worktree','add','--detach','-q',"$lab/linked",'HEAD')
$null = Invoke-QueryGit @('switch','-qc','other')
[IO.File]::WriteAllText("$repo/conflict",'theirs')
$null = Invoke-QueryGit @('commit','-qam','other')
$null = Invoke-QueryGit @('switch','-q','main')
[IO.File]::WriteAllText("$repo/conflict",'ours')
$null = Invoke-QueryGit @('commit','-qam','main')
$null = Invoke-QueryGit @('merge','other') 1
$null = Invoke-QueryGit @('mv',$old,'新 [A] 😀.txt')
$null = Invoke-QueryGit @('rm','--','delete')
foreach ($name in 'both','index','new') { [IO.File]::WriteAllText("$repo/$name",'staged') }
$null = Invoke-QueryGit @('add','both','index','new')
foreach ($name in 'both','edit','--空 白😀') { [IO.File]::WriteAllText("$repo/$name",'disk') }
if ($DiffBenchmark) {
    Write-DiffFixture -Changed
    "右側 $((Get-Item -LiteralPath "$repo/edit").Length) 位元組"
}
$null = Invoke-QueryGit @('init','-q','nested')
$null = [IO.Directory]::CreateDirectory("$repo/sub")
$oids = @{ linked = Invoke-QueryGit @('rev-parse','HEAD~1') }
foreach ($name in 'all','limit','large','empty') { $oids[$name] = Invoke-QueryGit @('rev-parse',"HEAD:$name") }
$oids['commit'] = Invoke-QueryGit @('rev-parse','HEAD')

if ($LogBenchmark) {
    $repo = New-LogBenchmarkRepo
    $oids['logbench'] = Invoke-QueryGit @('rev-parse','HEAD')
    $oids['logsecond'] = Invoke-QueryGit @('rev-parse','HEAD~1')
    $oids['lognext'] = Invoke-QueryGit @('rev-parse','HEAD~100')
    $oids['loglast'] = Invoke-QueryGit @('rev-parse','HEAD~9900')
    $oids['logcompiled'] = [int]$Compile.IsPresent
    $repo = New-QueryRepo 'changebench'
    $data = [Text.StringBuilder]::new()
    $null = $data.Append("blob`nmark :1`ndata 1`nx`n")
    $null = $data.Append("commit refs/heads/main`ncommitter TraceForge <test@example.invalid> 1700000001 +0000`ndata 4`nbase`n")
    $null = $data.Append("M 100644 inline deleted`ndata 3`nold`nM 100644 :1 edit`n`n")
    $null = $data.Append("commit refs/heads/main`ncommitter TraceForge <test@example.invalid> 1700000002 +0000`ndata 4`nedit`n")
    $null = $data.Append("D deleted`nM 100644 :1 added`nM 100644 inline edit`ndata 5`nafter`n`n")
    $null = $data.Append("commit refs/heads/main`ncommitter TraceForge <test@example.invalid> 1700000003 +0000`ndata 4`nbulk`n")
    for ($i = 0; $i -lt 10000; $i++) {
        $null = $data.Append(("M 100644 :1 src/{0:D4}.txt`n" -f $i))
    }
    Invoke-LogImport @('fast-import','--quiet','--date-format=raw') $data.Append("`n").ToString()
    $oids['base'] = Invoke-QueryGit @('rev-parse','HEAD~2')
    $oids['edit'] = Invoke-QueryGit @('rev-parse','HEAD~1')
    $oids['bulk'] = Invoke-QueryGit @('rev-parse','HEAD')
    if ($Compile) { Build-QueryModule }
    Invoke-QueryEmacs @('-l',"$PSScriptRoot/git-query.el",'-l',"$PSScriptRoot/git-log-query.el",
                        '-l',"$root/lisp/benchmark-git-log.el")
    if (![IO.File]::Exists("$lab/result.log")) { throw '缺少歷史量測結果' }
    return
}

if (!$Benchmark -and !$Submit) {
    $repo = New-QueryRepo 'file-history'
    $records = [Text.StringBuilder]::new()
    for ($i = 1; $i -le 1001; $i++) {
        $stamp = 1700000000 + $i
        $change = if ($i -eq 10) { 'R early before' }
                  elseif ($i -eq 951) { 'R before live' }
                  else {
                      $path = if ($i -lt 10) { 'early' } elseif ($i -lt 951) { 'before' } else { 'live' }
                      "M 100644 inline $path`ndata $($i.ToString().Length)`n$i"
                  }
        $null = $records.Append("commit refs/heads/main`ncommitter TraceForge <test@example.invalid> $stamp +0000`ndata $($i.ToString().Length)`n$i`n$change`n`n")
        if ($i -in 100,101,1000) { $null = $records.Append("reset refs/heads/step$i`nfrom refs/heads/main`n`n") }
        if ($i % 37 -eq 0 -or $i -eq 1001) {
            $null = $records.Append("commit refs/heads/main`ncommitter TraceForge <test@example.invalid> $stamp +0000`ndata 5`nother`nM 100644 inline other`ndata $($i.ToString().Length)`n$i`n`n")
        }
    }
    Invoke-LogImport @('fast-import','--quiet','--date-format=raw') $records.ToString()
    foreach ($n in 100,101,1000) { $oids["step$n"] = Invoke-QueryGit @('rev-parse',"step$n") }
    $oids.fileTip = Invoke-QueryGit @('rev-parse','HEAD')
    $null = Invoke-QueryGit @('config','diff.orderFile','missing')
    $null = Invoke-QueryGit @('config','diff.renames','false')
    $repo = New-QueryRepo 'file-names'
    [void][IO.Directory]::CreateDirectory("$repo/folder")
    [IO.File]::WriteAllText("$repo/--名 [x] 😀.txt",'one')
    [IO.File]::WriteAllText("$repo/folder/file",'two')
    $null = Invoke-QueryGit @('add','.')
    $null = Invoke-QueryGit @('commit','-qm','selected')
    [IO.File]::WriteAllText("$repo/--名 x 😀.txt",'three')
    $null = Invoke-QueryGit @('add','.')
    $null = Invoke-QueryGit @('commit','-qm','unrelated')
    [IO.File]::WriteAllText("$repo/untracked",'four')
    $repo = New-QueryRepo 'changes'
    foreach ($file in 'delete','edit','mode','type','old','exact','link','same') {
        [IO.File]::WriteAllText("$repo/$file",$file)
    }
    [IO.File]::WriteAllText("$repo/old",((1..12) -join "`n"))
    $null = Invoke-QueryGit @('add','.')
    $null = Invoke-QueryGit @('commit','-qm',"start`n`nparent 123")
    $base = $oids['initialFiles'] = Invoke-QueryGit @('rev-parse','HEAD')
    $blob = Invoke-QueryGit @('rev-parse','HEAD:link')
    $null = Invoke-QueryGit @('update-index','--add','--cacheinfo',"160000,$base,module")
    $null = Invoke-QueryGit @('commit','-qm','submodule')
    $parent = $oids['withModule'] = Invoke-QueryGit @('rev-parse','HEAD')
    $null = Invoke-QueryGit @('mv','old','新 名')
    $null = Invoke-QueryGit @('mv','exact','renamed')
    $null = Invoke-QueryGit @('rm','-q','delete')
    [IO.File]::AppendAllText("$repo/新 名","`nextra")
    [IO.File]::WriteAllBytes("$repo/edit",[byte[]](0,255))
    [IO.File]::WriteAllText("$repo/add",'added')
    [IO.File]::WriteAllText("$repo/copy",'same')
    [IO.File]::WriteAllText("$repo/same",'changed')
    $null = Invoke-QueryGit @('add','add','copy','same','edit','新 名')
    $null = Invoke-QueryGit @('update-index','--add','--cacheinfo',"120000,$blob,type")
    $null = Invoke-QueryGit @('update-index','--add','--cacheinfo',"160000,$parent,module")
    $null = Invoke-QueryGit @('update-index','--chmod=+x','mode','renamed')
    $null = Invoke-QueryGit @('commit','-qm','changes')
    $second = $oids['changes'] = Invoke-QueryGit @('rev-parse','HEAD')
    $tree = Invoke-QueryGit @('rev-parse','HEAD^{tree}')
    $oids['mergeFiles'] = Invoke-QueryGit @('commit-tree',$tree,'-p',$parent,'-p',$second,'-m','merge')
    $oids['emptyFiles'] = Invoke-QueryGit @('commit-tree',$tree,'-p',$second,'-m','empty')
    foreach ($setting in 'diff.orderFile=nonexistent','diff.renames=copies','diff.renameLimit=1','diff.relative=true',
              'diff.external=not-a-program','diff.ignoreSubmodules=all') {
        $null = Invoke-QueryGit (@('config') + $setting.Split('='))
    }
    $repo = New-QueryRepo 'edge' 'sha256'
    [IO.File]::WriteAllText("$repo/start",'data')
    $null = Invoke-QueryGit @('add','start')
    $null = Invoke-QueryGit @('commit','-qm','base')
    $oids['edgeBase'] = Invoke-QueryGit @('rev-parse','HEAD')
    $null = Invoke-QueryGit @('mv','start','end')
    $null = Invoke-QueryGit @('commit','-qm','rename')
    $oids['edge'] = Invoke-QueryGit @('rev-parse','HEAD')
    [IO.File]::WriteAllText("$repo/.git/shallow","$($oids['edge'])`n")
    $repo = New-QueryRepo 'history'
    $null = Invoke-QueryGit @('commit','--allow-empty','--allow-empty-message','-qm','')
    $oids['root'] = Invoke-QueryGit @('rev-parse','HEAD')
    $tree = Invoke-QueryGit @('rev-parse','HEAD^{tree}')
    $cursor = $oids['root']
    foreach ($i in 2..101) {
        $cursor = Invoke-QueryGit @('commit-tree',$tree,'-p',$cursor,'-m',"變更 $i 😀 %b")
        if ($i -eq 100) { $oids['hundred'] = $cursor }
    }
    $oids['history'] = $cursor
    $null = Invoke-QueryGit @('update-ref','refs/heads/main',$cursor)
    $side = Invoke-QueryGit @('commit-tree',$tree,'-p',$oids['root'],'-m','side')
    $oids['merged'] = Invoke-QueryGit @('commit-tree',$tree,'-p',$cursor,'-p',$side,'-m','merge')
    $null = Invoke-QueryGit @('update-ref','refs/heads/merged',$oids['merged'])
    $oids['tree'] = $tree
    $oids['side'] = $side
    $null = Invoke-QueryGit @('tag','-a','sample','-m','tag',$cursor)
    $oids['tag'] = Invoke-QueryGit @('rev-parse','refs/tags/sample')
    $null = Invoke-QueryGit @('notes','add','-m','private note',$cursor)
    $null = Invoke-QueryGit @('config','notes.displayRef','refs/notes/commits')
    [IO.File]::WriteAllText("$repo/.mailmap","Other Name <other@example.invalid> <test@example.invalid>`n")
    $null = Invoke-QueryGit @('config','log.mailmap','true')
    $null = Invoke-QueryGit @('config','log.decorate','full')
    $null = Invoke-QueryGit @('config','log.showSignature','true')
    $null = Invoke-QueryGit @('config','format.pretty','fuller')
    $null = Invoke-QueryGit @('config','i18n.logOutputEncoding','ISO-8859-1')
    $repo = New-QueryRepo 'details'
    $null = Invoke-QueryGit @('commit','--allow-empty','--author=作者 <author@example.invalid>','--date=1700000000 +0000','-qm',"主旨 %x00 😀`n`n`t內文")
    $oids['details'] = Invoke-QueryGit @('rev-parse','HEAD')
    $repo = New-QueryRepo 'latin'
    [IO.File]::WriteAllBytes("$repo/msg",[byte[]](99,97,102,233,10))
    $null = Invoke-QueryGit @('-c','i18n.commitEncoding=ISO-8859-1','commit','--allow-empty','-q','-F','msg')
    $repo = New-QueryRepo 'case-name'
    $null = Invoke-QueryGit @('commit','--allow-empty','-qm','initial')
    $oids['case'] = Invoke-QueryGit @('rev-parse','HEAD')
    $null = Invoke-QueryGit @('symbolic-ref','HEAD','refs/heads/Main')
    if ([IO.File]::Exists("$repo/.git/refs/heads/Main") -and
        (Invoke-QueryGit @('rev-parse','--verify','HEAD')) -cne $oids['case']) {
        throw '大小寫不同的 HEAD 未解析到原提交'
    }
    $repo = New-QueryRepo 'orphan'
    $null = Invoke-QueryGit @('commit','--allow-empty','-qm','initial')
    $null = Invoke-QueryGit @('symbolic-ref','HEAD','refs/heads/draft')
    $repo = New-QueryRepo 'refs'
    [IO.File]::WriteAllText("$repo/file",'initial')
    $null = Invoke-QueryGit @('add','file')
    $null = Invoke-QueryGit @('commit','-qm','initial')
    [IO.File]::WriteAllText("$repo/file",'working')
    $null = Invoke-QueryGit @('branch','origin/main')
    $null = Invoke-QueryGit @('symbolic-ref','refs/heads/alias','refs/heads/main')
    $null = Invoke-QueryGit @('symbolic-ref','HEAD','refs/heads/alias')
    foreach ($name in 'origin/main','origin/HEAD','team/a/main') {
        $null = Invoke-QueryGit @('update-ref',"refs/remotes/$name",'HEAD')
    }
    $null = Invoke-QueryGit @('symbolic-ref','refs/remotes/team/a/HEAD','refs/remotes/team/a/main')
    $null = Invoke-QueryGit @('symbolic-ref','refs/remotes/origin/alias','refs/remotes/origin/main')
    $null = Invoke-QueryGit @('tag','hidden')
    $oids['refs'] = Invoke-QueryGit @('rev-parse','HEAD')
    $refsBefore = Invoke-QueryGit @('for-each-ref','--format=%(refname) %(objectname) %(symref)')
    $indexBefore = (Get-FileHash -LiteralPath "$repo/.git/index").Hash
}
$repo = New-QueryRepo 'named'
$null = Invoke-QueryGit @('branch','-m','(detached)')
$null = Invoke-QueryGit @('commit','--allow-empty','-qm','initial')
$oids['named'] = Invoke-QueryGit @('rev-parse','HEAD')
$repo = New-QueryRepo 'initial'
$null = Invoke-QueryGit @('branch','-m','(detached)')
$repo = New-QueryRepo 'null-name'
$null = Invoke-QueryGit @('branch','-m','(NULL)')
$repo = New-QueryRepo 'unknown-name'
$null = Invoke-QueryGit @('branch','-m','(unknown)')
$null = Invoke-QueryGit @('commit','--allow-empty','-qm','initial')
$oids['unknown'] = Invoke-QueryGit @('rev-parse','HEAD')
$repo = New-QueryRepo 'tag-head'
$null = Invoke-QueryGit @('commit','--allow-empty','-qm','initial')
$null = Invoke-QueryGit @('update-ref','refs/tags/demo','HEAD')
$null = Invoke-QueryGit @('symbolic-ref','HEAD','refs/tags/demo')
$repo = New-QueryRepo 'broken-head'
[IO.File]::WriteAllText("$repo/.git/refs/heads/main","bad`n")
$repo = New-QueryRepo 'topic' 'sha256'
$null = Invoke-QueryGit @('commit','--allow-empty','-qm','initial')
$null = Invoke-QueryGit @('switch','-qc','功能/中文😀','--track','main')
$oids['topic'] = Invoke-QueryGit @('rev-parse','HEAD')
$repo = New-QueryRepo 'unborn' 'sha256'
[IO.File]::WriteAllBytes("$repo/bytes",[byte[]](13,10,0,255))
$null = Invoke-QueryGit @('add','bytes')
$oids['wide'] = Invoke-QueryGit @('rev-parse',':bytes')
$repo = New-QueryRepo 'stash'
[IO.File]::WriteAllText("$repo/file",'original')
$null = Invoke-QueryGit @('add','file')
$null = Invoke-QueryGit @('commit','-qm','initial')
[IO.File]::WriteAllText("$repo/file",'saved')
$null = Invoke-QueryGit @('stash','push','--quiet')
$null = Invoke-QueryGit @('config','status.showStash','true')
[IO.File]::WriteAllText("$repo/file",'modified')
$repo = New-QueryRepo 'wrong'
$null = Invoke-QueryGit @('config','core.worktree',"$lab/init")
$repo = New-QueryRepo 'slow'
[IO.File]::WriteAllText("$repo/file",'ONE')
$null = Invoke-QueryGit @('add','file')
# 同長度、不同修改時間，讓 Git 實際呼叫 clean 過濾器判斷內容。
[IO.File]::WriteAllText("$repo/file",'TWO')
[IO.File]::SetLastWriteTimeUtc("$repo/file",[datetime]::UtcNow.AddMinutes(-10))
[IO.File]::WriteAllText("$repo/.gitattributes",'file filter=wait')
if ($Python.Contains("'")) { throw '試驗用 Python 路徑不能含單引號' }
$null = Invoke-QueryGit @('config','filter.wait.clean',("'{0}' -I -S hold.py" -f $Python.Replace('\','/')))
[IO.File]::WriteAllText("$repo/hold.py",@'
import os, pathlib, sys, time
assert pathlib.Path.cwd().resolve() == pathlib.Path(__file__).resolve().parent
assert sys.argv == ['hold.py']
print('FILTER-NOTICE', file=sys.stderr)
if pathlib.Path('../hold').exists():
    pathlib.Path('../pending').write_text(f'{os.getpid()} {os.getppid()} {int(time.time())}')
    os.replace('../pending', '../marker')
    time.sleep(15)
sys.stdout.buffer.write(sys.stdin.buffer.read())
'@)

if ($bulk) {
    $repo = New-QueryRepo 'bulk'
    if ($MixedBenchmark) {
        $null = Invoke-QueryGit @('config','user.name','TraceForge')
        $null = Invoke-QueryGit @('config','user.email','test@example.invalid')
        $null = Invoke-QueryGit @('config','commit.gpgSign','false')
    }
    foreach ($i in 1..10000) {
        $folder = [IO.Directory]::CreateDirectory("$repo/目錄 $($i % 100)").FullName
        [IO.File]::WriteAllText("$folder/檔案 [$i].txt","$i")
    }
} elseif ($SubmitBenchmark) {
    $repo = New-QueryRepo 'single'
    $null = Invoke-QueryGit @('config','user.name','TraceForge')
    $null = Invoke-QueryGit @('config','user.email','test@example.invalid')
    $null = Invoke-QueryGit @('config','commit.gpgSign','false')
    [IO.File]::WriteAllText("$repo/edit",'initial')
    $null = Invoke-QueryGit @('add','edit')
    $null = Invoke-QueryGit @('commit','-qm','initial')
}
if ($Submit -or $bulk) {
    [IO.File]::Copy("$root/scripts/check-git-paths.ps1", "$lab/scripts/check-git-paths.ps1")
}
if ($Submit) {
    . "$PSScriptRoot/git-submit.ps1"
    New-SubmitFixtures
    foreach ($unit in 'editing','git','git-message') {
        [IO.File]::Copy("$root/lisp/traceforge-$unit.el", "$lib/traceforge-$unit.el")
    }
}
if ($Submit -or $SubmitBenchmark) {
    foreach ($unit in 'git-marks','git-content','git-command','git-submit') {
        $file = "traceforge-$unit.el"
        [IO.File]::Copy("$root/lisp/$file", "$lib/$file")
    }
}
if ($cachedMix) {
    Initialize-QueryWorkbench
} elseif ($Compile) {
    Build-QueryModule
    if ($Submit) {
        Invoke-QueryEmacs @('--batch','--eval','(setq byte-compile-error-on-warn t)','-f','batch-byte-compile',"$lib/traceforge-git-submit.el","$lib/traceforge-git.el")
        if (![IO.File]::Exists("$lib/traceforge-git.elc")) { throw '未編譯 Commit 工具窗' }
        if (![IO.File]::Exists("$lib/traceforge-git-submit.elc")) { throw '未編譯提交流程' }
        $cache = [IO.Directory]::CreateDirectory("$lab/快取 [A]").FullName
        $sources = foreach ($unit in 'query','marks','content','command','submit') {
            $file = "traceforge-git-$unit.el"
            [IO.File]::Copy("$lib/$file", "$cache/$file")
            "$cache/$file"
        }
        Invoke-QueryEmacs (@('--batch','-L',$cache,'--eval','(setq byte-compile-error-on-warn t)','-f','batch-byte-compile') + $sources)
        $checks = @('-l',"$cache/traceforge-git-query.elc",'-l',"$PSScriptRoot/git-query.el",
                    '-l',"$PSScriptRoot/git-panel-submit.el",'-l',"$PSScriptRoot/git-cache.el")
        Invoke-QueryEmacs ($checks + @('--eval','(setq tf-gq-selector "^tf-cold-")'))
        Invoke-QueryEmacs $checks
    }
}
$options = @()
if ($cachedMix) { $options += @('-l',"$lab/scripts/bootstrap.el",'-l',"$PSScriptRoot/git-benchmark-cache.el") }
$options += @('-l',"$PSScriptRoot/git-query.el")
if ($Submit -or $SubmitBenchmark) { $options += @('-l',"$PSScriptRoot/git-submit.el") }
elseif (!$Benchmark) { $options += @('-l',"$PSScriptRoot/git-compare.el",'-l',"$PSScriptRoot/git-branches-query.el",'-l',"$PSScriptRoot/git-log-query.el",'-l',"$PSScriptRoot/git-changes-query.el") }
if ($SubmitBenchmark) { $options += @('-l',"$root/lisp/benchmark-git-submit.el") }
elseif ($Benchmark) { $options += @('-l',"$root/lisp/benchmark-git-query.el") }
if ($PanelBenchmark) { $options += @('-l',"$PSScriptRoot/git.el",'-l',"$root/lisp/benchmark-git.el") }
if ($DiffBenchmark) { $options += @('-l',"$root/lisp/benchmark-git-diff.el") }
Invoke-QueryEmacs $options
if (!$Benchmark -and !$Submit) {
    $repo = "$lab/refs"
    if ((Invoke-QueryGit @('for-each-ref','--format=%(refname) %(objectname) %(symref)')) -cne $refsBefore -or
        (Invoke-QueryGit @('symbolic-ref','--no-recurse','HEAD')) -cne 'refs/heads/alias' -or
        (Get-FileHash -LiteralPath "$repo/.git/index").Hash -cne $indexBefore -or
        [IO.File]::ReadAllText("$repo/file") -cne 'working' -or
        (Invoke-QueryGit @('status','--porcelain')) -cne 'M file') { throw '分支查詢改變了測試儲存庫' }
}
if ($Submit) {
    Invoke-QueryEmacs @('-l',"$PSScriptRoot/git-query.el",'-l',"$PSScriptRoot/git-panel-submit.el")
    Test-SubmitFixtures
}
if ($bulk) {
    $added = Invoke-QueryGit @('ls-files')
    if ($added.Split("`n").Length -ne 10000) { throw '加入總數不符' }
    if ($MixedBenchmark) {
        $tree = Invoke-QueryGit @('ls-tree','-r','--name-only','HEAD')
        if ((Invoke-QueryGit @('rev-list','--count','HEAD')) -cne '1' -or
            $tree.Split("`n").Length -ne 10000 -or (Invoke-QueryGit @('status','--porcelain'))) {
            throw '混合提交結果不符'
        }
    } else {
        $null = Invoke-QueryGit @('rev-parse','--verify','HEAD') 128
    }
} elseif ($SubmitBenchmark) {
    $head = Invoke-QueryGit @('rev-parse','HEAD~22')
    foreach ($i in 1..22) {
        $rev = "HEAD~$(22 - $i)"
        $details = (Invoke-QueryGit @('show','--format=%H%n%P%n%B','--name-only',$rev)).Replace("`r","").Split("`n")
        if ($details.Count -ne 6 -or $details[1] -cne $head -or $details[2] -cne "change $i" -or
            $details[3] -or $details[4] -or $details[5] -cne 'edit') { throw "提交紀錄不符 $i" }
        $head = $details[0]
    }
    if ((Invoke-QueryGit @('rev-list','--count','HEAD')) -cne '23' -or
        (Invoke-QueryGit @('show','HEAD:edit')) -cne 'v22' -or
        (Invoke-QueryGit @('status','--porcelain'))) { throw '單檔提交量測結果不符' }
}
