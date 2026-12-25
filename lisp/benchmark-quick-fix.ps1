#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-quick-fix.md
<#
.SYNOPSIS
在獨立 Windows Emacs 工作台量測快速修正清單，另用 JDT LS 確認一次解析及套用。
.PARAMETER Jdk
受信任的 JDK 21 安裝目錄完整路徑。
#>
param([Parameter(Mandatory)][string]$Jdk)

$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$tools = "$env:LOCALAPPDATA/TraceForge"
$emacs = "$tools/emacs-31.1/bin/emacs.exe"
$limit = 150
$lab = [IO.Directory]::CreateTempSubdirectory('TF-QuickFix-').FullName
"量測目錄 $lab"

# 量測腳本本身可尚未提交，受測的產品則須與版本一致。
function Get-QuickFixRevision {
    $commit = git -C $root rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得版本' }
    $changes = git -C $root status --porcelain --untracked-files=all -- 'lisp/traceforge-*.el' `
        scripts/bootstrap.el scripts/check-edit-paths.ps1 scripts/check-java-workspace.ps1 `
        scripts/workspace-paths.ps1 native/traceforge-shift.el
    if ($LASTEXITCODE -or $changes) { throw "產品程式與版本不符 $changes" }
    return $commit
}

# 每個程序使用自己的偏好、編譯快取與單檔 Java 專案。
function New-QuickFixProject([string]$Directory, [bool]$Real) {
    $project = [IO.Directory]::CreateDirectory("$Directory/sample").FullName
    $userDir = [IO.Directory]::CreateDirectory("$Directory/profile/TraceForge").FullName
    [void][IO.Directory]::CreateDirectory("$Directory/tmp")
    if ($Real) {
        [void][IO.Directory]::CreateDirectory("$userDir/tools")
        Copy-Item -LiteralPath "$tools/tools/jdtls-1.61.0" -Destination "$userDir/tools" -Recurse
    }
    $lines = @('public class Main {', '    List<String> missing;', '}')
    [IO.File]::WriteAllText("$project/Main.java", ($lines -join "`n") + "`n")
    $trust = @(1, @(,@(($project.Replace('\','/') + '/'), 'trusted')))
    [IO.File]::WriteAllText("$userDir/trust.json", (ConvertTo-Json -InputObject $trust -Depth 5 -Compress))
    return $project
}

# 以安裝端的初始化檔載入核心，使用獨立的設定、工具快取與測試專案。
function Invoke-QuickFixSample([string]$Directory, [bool]$Real, [bool]$Line = $false) {
    $project = New-QuickFixProject $Directory $Real
    $info = [Diagnostics.ProcessStartInfo]::new($emacs)
    $info.CreateNoWindow = $true
    $info.WorkingDirectory = "$root/scripts"
    $vars = $info.Environment
    $vars.Clear()
    foreach ($key in 'SystemRoot', 'WINDIR', 'SystemDrive', 'ComSpec') {
        $vars[$key] = [Environment]::GetEnvironmentVariable($key)
    }
    foreach ($key in 'HOME', 'USERPROFILE', 'APPDATA', 'LOCALAPPDATA') { $vars[$key] = "$Directory/profile" }
    foreach ($key in 'TMP', 'TEMP') { $vars[$key] = "$Directory/tmp" }
    $vars['PATH'] = "$Jdk/bin;$env:WINDIR/System32"
    $vars['JAVA_HOME'] = $Jdk.Replace('\','/')
    $vars['TRACEFORGE_JAVA_HOME'] = $vars['JAVA_HOME']
    $vars['TRACEFORGE_SHELL'] = "$PSHOME/pwsh.exe"
    $vars['TRACEFORGE_ROOT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($project))
    $vars['TRACEFORGE_FILE'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$project/Main.java"))
    $vars['TRACEFORGE_NO_PLUGINS'] = '1'
    $vars['TRACEFORGE_NO_LSP'] = if ($Real) { '0' } else { '1' }
    $vars['TF_FIX_REAL'] = if ($Real) { '1' } else { '0' }
    $vars['TF_FIX_LINE'] = if ($Line) { '1' } else { '0' }
    $vars['TF_FIX_LAB'] = $Directory.Replace('\','/')
    foreach ($arg in '-Q', '--init-directory', "$Directory/profile/TraceForge",
             '-l', "$PSScriptRoot/benchmark-quick-fix.el", '-l', "$root/scripts/bootstrap.el") {
        $info.ArgumentList.Add($arg)
    }
    $proc = [Diagnostics.Process]::Start($info)
    if (!$proc.WaitForExit(360000)) { throw "逾時，請檢查專用行程 $($proc.Id) 與 $Directory" }
    $result = Get-Content -LiteralPath "$Directory/samples.json" -Raw | ConvertFrom-Json
    $expected = if ($Real) { 1 } else { 5 }
    if ($proc.ExitCode -or $result.error -or $result.rows.Count -ne $expected) {
        throw "量測失敗 $($result.error) $Directory"
    }
    return $result.rows
}

# 每輪各階段取最大值，再分別統計冷、熱樣本，百分位取最接近的上順位。
function Get-QuickFixStats([array]$Rows) {
    $stats = [ordered]@{}
    foreach ($key in $Rows[0].maxima.PSObject.Properties.Name) {
        $values = @($Rows | ForEach-Object { $_.maxima.$key } | Sort-Object)
        $stats[$key] = [ordered]@{
            P95 = $values[[Math]::Ceiling(0.95 * $values.Count) - 1]
            Max = $values[-1]
        }
    }
    return $stats
}

if (![IO.Path]::IsPathFullyQualified($Jdk) -or ![IO.File]::Exists("$Jdk/bin/java.exe")) {
    throw '請指定 JDK 完整路徑'
}
$revision = Get-QuickFixRevision
function Measure-QuickFixGroup([string]$Prefix, [bool]$Line) {
    $cold = @()
    $warm = @()
    foreach ($n in 1..5) {
        $rows = @(Invoke-QuickFixSample "$lab/$Prefix$n" $false $Line)
        if ((Get-QuickFixRevision) -ne $revision) { throw '量測期間受測版本變動' }
        $cold += $rows[0]
        $warm += $rows[1..4]
        $worst = ($rows | ForEach-Object { $_.maxima.pause } | Measure-Object -Maximum).Maximum
        Write-Host "第 $Prefix$n 組完成，最大停頓 $worst 毫秒"
    }
    return @{Cold = Get-QuickFixStats $cold; Warm = Get-QuickFixStats $warm}
}

$normal = Measure-QuickFixGroup '' $false
$line = Measure-QuickFixGroup 'line' $true
$real = @(Invoke-QuickFixSample "$lab/real" $true)
if ((Get-QuickFixRevision) -ne $revision) { throw '量測期間受測版本變動' }
$report = [ordered]@{
    Commit = $revision
    Limit = $limit
    Cold = $normal.Cold
    Warm = $normal.Warm
    LineCold = $line.Cold
    LineWarm = $line.Warm
    Java = Get-QuickFixStats $real
}
$report.Passed = $report.Cold.pause.Max -le $limit -and $report.Warm.pause.Max -le $limit -and
                 $report.LineCold.pause.Max -le $limit -and $report.LineWarm.pause.Max -le $limit -and
                 $report.Java.pause.Max -le $limit
$json = ConvertTo-Json -InputObject $report -Depth 6
[IO.File]::WriteAllText("$lab/report.json", $json)
$json
if (!$report.Passed) { throw '單次停頓超過上限' }
