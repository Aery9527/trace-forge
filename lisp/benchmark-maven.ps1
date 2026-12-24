#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-maven.md
<#
.SYNOPSIS
在 Windows 原生工作台量測確認、取消、匯入及重新載入 Maven 的時間。
.PARAMETER JavaHome
可信任的 JDK 21 安裝目錄。
.PARAMETER Repository
受信任的離線測試庫，與 manifest.txt 同層。只使用全新副本，不可指定個人儲存庫。
#>
param(
    [Parameter(Mandatory)][string]$JavaHome,
    [Parameter(Mandatory)][string]$Repository
)

$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$jdk = [IO.Path]::GetFullPath($JavaHome, $PWD.ProviderPath)
$seed = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Repository, $PWD.ProviderPath))
$emacs = Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1/bin/emacs.exe'
$rounds = 20

# 只量測已提交的產品。允許先在工作區驗證這組量測工具。
function Get-MavenRevision {
    $rev = git -C $root rev-parse HEAD
    if ($LASTEXITCODE) { throw '無法取得受測版本' }
    $changes = git -C $root status --porcelain --untracked-files=all -- scripts/bootstrap.el `
        scripts/check-java-workspace.ps1 scripts/workspace-paths.ps1 native/traceforge-shift.el `
        'lisp/*.el' ':(exclude)lisp/benchmark-maven.el'
    if ($LASTEXITCODE -or $changes) { throw "受測程式已修改或版本不明 $changes" }
    return $rev
}

# 不複製清單外的檔案。清單本身須來自可信任的離線試驗。
function Copy-MavenFixture {
    $manifest = Join-Path ([IO.Path]::GetDirectoryName($seed)) 'manifest.txt'
    $entries = [IO.File]::ReadAllLines($manifest)
    if ($entries.Count -ne 229) { throw '測試庫必須使用 229 筆的外掛樣本' }
    $total = 0
    foreach ($entry in $entries) {
        if ($entry -cnotmatch '^([A-Fa-f0-9]{64}) ([A-Za-z0-9_][A-Za-z0-9_.-]*(?:\\[A-Za-z0-9_][A-Za-z0-9_.-]*)+)$') {
            throw '離線樣本的清單格式不符'
        }
        $hash, $relative = $Matches[1], $Matches[2]
        $source = [IO.FileInfo]::new("$seed/$relative")
        $total += $source.Length
        if ($total -gt 16MB) { throw '超出離線外掛樣本的容量限制' }
        $target = "$copy/$relative"
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
        [IO.File]::Copy($source.FullName, $target)
        if ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ne $hash) {
            throw "離線外掛摘要不符 $relative"
        }
    }
    return (Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash
}

# 只在全新目錄建立固定的父 POM 與兩個子模組。
function New-MavenSample {
    $src = [IO.Directory]::CreateDirectory("$project/app/src/main/java/demo").FullName
    $core = [IO.Directory]::CreateDirectory("$project/core/src/main/java/demo").FullName
    [IO.File]::WriteAllText("$src/Main.java", 'package demo; class Main { String value = Helper.hello(); }')
    [IO.File]::WriteAllText("$core/Helper.java", @'
package demo;
public class Helper {
    public static String hello() { return "哈囉"; }
}
'@)
    [IO.File]::WriteAllText("$project/pom.xml", @'
<project xmlns="http://maven.apache.org/POM/4.0.0">
  <modelVersion>4.0.0</modelVersion>
  <groupId>lab</groupId>
  <artifactId>sample</artifactId>
  <version>1.0</version>
  <name>A</name>
  <packaging>pom</packaging>
  <modules><module>core</module><module>app</module></modules>
  <properties>
    <maven.compiler.source>8</maven.compiler.source>
    <maven.compiler.target>8</maven.compiler.target>
    <project.build.sourceEncoding>UTF-8</project.build.sourceEncoding>
  </properties>
</project>
'@)
    $child = @'
<project xmlns="http://maven.apache.org/POM/4.0.0">
  <modelVersion>4.0.0</modelVersion>
  <parent><groupId>lab</groupId><artifactId>sample</artifactId><version>1.0</version></parent>
'@
    [IO.File]::WriteAllText("$project/core/pom.xml", "$child<artifactId>core</artifactId></project>")
    [IO.File]::WriteAllText("$project/app/pom.xml", "$child`n" + @'
  <artifactId>app</artifactId>
  <dependencies>
    <dependency><groupId>lab</groupId><artifactId>core</artifactId><version>1.0</version></dependency>
  </dependencies>
</project>
'@)
    $fullroot = $project.Replace('\','/') + '/'
    $trust = @(1, @(,@($fullroot, 'trusted')))
    [IO.File]::WriteAllText("$userDir/trust.json", (ConvertTo-Json -InputObject $trust -Depth 5 -Compress))
}

# 不繼承個人 Maven、Java 與 Emacs 選項，保留已安裝工具的根目錄。
function Invoke-MavenLab {
    $info = [Diagnostics.ProcessStartInfo]::new($emacs)
    $info.CreateNoWindow = $true
    $info.WorkingDirectory = $lab
    $envs = $info.Environment
    $envs.Clear()
    foreach ($key in 'SystemRoot', 'WINDIR', 'SystemDrive', 'ComSpec', 'LOCALAPPDATA') {
        $envs[$key] = [Environment]::GetEnvironmentVariable($key)
    }
    foreach ($key in 'HOME', 'USERPROFILE', 'APPDATA') { $envs[$key] = "$lab/home" }
    foreach ($key in 'TMP', 'TEMP') { $envs[$key] = "$lab/tmp" }
    $envs['PATH'] = "$jdk/bin;$env:WINDIR/System32"
    $envs['TRACEFORGE_SHELL'] = "$PSHOME/pwsh.exe"
    $envs['TRACEFORGE_MAVEN_REPOSITORY'] = $copy.Replace('\','/')
    $envs['TRACEFORGE_JAVA_HOME'] = $jdk.Replace('\','/')
    $envs['TRACEFORGE_ROOT'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($project))
    $file = "$project/app/src/main/java/demo/Main.java"
    $envs['TRACEFORGE_FILE'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($file))
    $envs['TRACEFORGE_NO_PLUGINS'] = '1'
    $envs['TRACEFORGE_NO_LSP'] = '0'
    $envs['TF_MAVEN_LAB'] = $lab.Replace('\','/')
    foreach ($arg in '-Q', '--init-directory', $userDir, '-l', "$PSScriptRoot/benchmark-maven.el",
             '-l', "$root/scripts/bootstrap.el") {
        $info.ArgumentList.Add($arg)
    }
    $proc = [Diagnostics.Process]::Start($info)
    if (!$proc.WaitForExit(300000)) { throw "量測逾時，請檢查專用行程 $($proc.Id) 與 $lab" }
    $result = Get-Content -LiteralPath "$lab/samples.json" -Raw | ConvertFrom-Json
    if ($proc.ExitCode -or $result.error) { throw "量測失敗 $($result.error) $lab" }
    return $result
}

# 固定二十筆，P95 取第十九筆。等待時間不設門檻。
function Get-MavenStats([double[]]$Values, [double]$Limit) {
    if ($Values.Count -ne $rounds) { throw '樣本不足' }
    $sorted = @($Values | Sort-Object)
    return [ordered]@{
        Median = ($sorted[9] + $sorted[10]) / 2
        P95 = $sorted[18]
        Maximum = $sorted[-1]
        Passed = !$Limit -or $sorted[18] -le $Limit
    }
}

$commit = Get-MavenRevision
$lab = [IO.Directory]::CreateTempSubdirectory('TF-Maven-').FullName
Write-Host "量測目錄 $lab"
$userDir = [IO.Directory]::CreateDirectory("$lab/資料 data").FullName
$copy = [IO.Directory]::CreateDirectory("$lab/repo").FullName
$project = [IO.Directory]::CreateDirectory("$lab/專案").FullName
foreach ($folder in "$lab/home", "$lab/tmp") { [void][IO.Directory]::CreateDirectory($folder) }
$manifestHash = Copy-MavenFixture
New-MavenSample
$data = Invoke-MavenLab
if ($commit -ne (Get-MavenRevision)) { throw '量測期間受測版本改變' }
$gaps = @($data.first.gap, $data.initial.gap) + $data.dialogs.gap + $data.reloads.gap
$stats = [ordered]@{
    DialogKey = Get-MavenStats $data.dialogs.key 50
    DialogOpen = Get-MavenStats $data.dialogs.open 150
    Cancel = Get-MavenStats $data.dialogs.cancel 50
    ReloadKey = Get-MavenStats $data.reloads.key 50
    Response = Get-MavenStats $data.reloads.paint 150
    Wait = Get-MavenStats $data.reloads.wait 0
}
$maxGap = ($gaps | Measure-Object -Maximum).Maximum
$passed = $maxGap -le 150 -and $stats.Values.Passed -notcontains $false
$report = [ordered]@{
    Commit = $commit
    ManifestSHA256 = $manifestHash
    First = $data.first
    Initial = $data.initial
    Summary = $stats
    MaxGap = $maxGap
    Passed = $passed
}
$json = ConvertTo-Json -InputObject $report -Depth 5
[IO.File]::WriteAllText("$lab/report.json", $json)
$json
if (!$passed) { throw '未達 Maven 操作效能目標' }
