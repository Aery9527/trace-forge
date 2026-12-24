#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-maven.md
<#
.SYNOPSIS
在 Windows 原生工作台量測確認、取消、匯入及重新載入 Maven 或 Gradle 的時間。
.PARAMETER JavaHome
可信任的 JDK 21 安裝目錄。
.PARAMETER Repository
受信任的離線測試庫，與 manifest.txt 同層。只使用全新副本，不可指定個人儲存庫。
.PARAMETER GradleHome
可信的 Gradle 8.5 分發目錄，使用專用副本執行產生的離線建置腳本。
#>
param(
    [Parameter(Mandatory)][string]$JavaHome,
    [Parameter(Mandatory, ParameterSetName='Maven')][string]$Repository,
    [Parameter(Mandatory, ParameterSetName='Gradle')][string]$GradleHome
)

$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath("$PSScriptRoot/..")
$jdk = [IO.Path]::GetFullPath($JavaHome, $PWD.ProviderPath)
$gradle = $PSCmdlet.ParameterSetName -eq 'Gradle'
$install = if ($gradle) { $GradleHome } else { $Repository }
$seed = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($install, $PWD.ProviderPath))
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

# 先排除連結，再列出每個檔案的摘要及相對路徑。這項檢查不能證明來源可信。
function Get-GradleManifest([string]$Directory) {
    $top = Get-Item -LiteralPath $Directory -Force
    if (!$top.PSIsContainer -or ($top.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw '請指定可信的本機 Gradle 8.5 分發目錄，不接受連結'
    }
    $items = Get-ChildItem -LiteralPath $Directory -Recurse -Force
    if ($items | Where-Object Attributes -Match 'ReparsePoint') { throw 'Gradle 分發目錄內有連結' }
    foreach ($item in $items | Where-Object { !$_.PSIsContainer } | Sort-Object FullName) {
        $relative = [IO.Path]::GetRelativePath($Directory, $item.FullName)
        (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash + ' ' + $relative
    }
}

# 量測只使用副本，避免建置時碰觸指定的原始目錄。
function Copy-GradleFixture {
    $manifest = @(Get-GradleManifest $seed)
    if (!(Test-Path -LiteralPath "$seed/lib/gradle-launcher-8.5.jar" -PathType Leaf)) {
        throw '請指定 Gradle 8.5 分發目錄'
    }
    Copy-Item -LiteralPath $seed -Destination $copy -Recurse -Force
    if (Compare-Object $manifest @(Get-GradleManifest $copy) -CaseSensitive) { throw 'Gradle 副本摘要不符' }
    [IO.File]::WriteAllLines("$lab/manifest.txt", [string[]]$manifest)
    return (Get-FileHash -LiteralPath "$lab/manifest.txt" -Algorithm SHA256).Hash
}

# 每輪切換 app 的第二個來源目錄。由根建置檔記下執行輪次及 daemon 身分。
function New-GradleSample {
    foreach ($label in 'A', 'B') {
        $path = [IO.Directory]::CreateDirectory("$project/app/src/round$label/demo").FullName
        [IO.File]::WriteAllText("$path/Round$label.java", "package demo; class Round$label {}")
    }
    [IO.File]::WriteAllText("$project/settings.gradle", "rootProject.name = 'sample'`ninclude 'core', 'app'`n")
    [IO.File]::WriteAllText("$project/build.gradle", @'
def round = 0
def label = round % 2 == 0 ? 'A' : 'B'
def pid = ProcessHandle.current().pid()
def started = java.lang.management.ManagementFactory.runtimeMXBean.startTime
def offline = gradle.startParameter.offline
assert offline && gradle.gradleVersion == '8.5'
assert gradle.gradleHomeDir.canonicalFile == new File(rootDir.parentFile, 'gradle-8.5').canonicalFile
subprojects {
    apply plugin: 'java'
    tasks.withType(JavaCompile).configureEach { options.encoding = 'UTF-8' }
}
project(':app') {
    sourceSets.main.java.srcDir("src/round${label}")
    dependencies { implementation project(':core') }
}
new File(rootDir.parentFile, 'rounds.txt').append("${round} ${label} ${pid} ${started} ${offline}\n", 'UTF-8')
'@)
}

# 兩種建置共用 Java 主程式、輔助類別與工作台信任記錄。
function New-BuildSample {
    $src = [IO.Directory]::CreateDirectory("$project/app/src/main/java/demo").FullName
    $core = [IO.Directory]::CreateDirectory("$project/core/src/main/java/demo").FullName
    [IO.File]::WriteAllText("$src/Main.java", 'package demo; class Main { String value = Helper.hello(); }')
    [IO.File]::WriteAllText("$core/Helper.java", @'
package demo;
public class Helper {
    public static String hello() { return "哈囉"; }
}
'@)
    if ($gradle) { New-GradleSample } else { New-MavenSample }
    $fullroot = $project.Replace('\','/') + '/'
    $trust = @(1, @(,@($fullroot, 'trusted')))
    [IO.File]::WriteAllText("$userDir/trust.json", (ConvertTo-Json -InputObject $trust -Depth 5 -Compress))
}

# 產生固定的父 POM 與兩個子模組。
function New-MavenSample {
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
    if ($gradle) {
        $envs['TRACEFORGE_GRADLE_HOME'] = $copy.Replace('\','/')
    } else {
        $envs['TRACEFORGE_MAVEN_REPOSITORY'] = $copy.Replace('\','/')
    }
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
$prefix = if ($gradle) { 'TF-Gradle-' } else { 'TF-Maven-' }
$lab = [IO.Directory]::CreateTempSubdirectory($prefix).FullName
Write-Host "量測目錄 $lab"
$userDir = [IO.Directory]::CreateDirectory("$lab/資料 data").FullName
$copy = if ($gradle) { "$lab/gradle-8.5" } else { [IO.Directory]::CreateDirectory("$lab/repo").FullName }
$project = [IO.Directory]::CreateDirectory("$lab/專案").FullName
foreach ($folder in "$lab/home", "$lab/tmp") { [void][IO.Directory]::CreateDirectory($folder) }
$manifestHash = if ($gradle) { Copy-GradleFixture } else { Copy-MavenFixture }
New-BuildSample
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
if ($gradle) {
    $gaps += @($data.idleGap, $data.cold.gap, $data.finalGap)
    $stats.Workspace = Get-MavenStats $data.reloads.workspace 0
    $stats.Effective = Get-MavenStats $data.reloads.effective 0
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
if ($gradle) {
    $report.IdleGap = $data.idleGap
    $report.AfterIdle = $data.cold
    $report.FinalGap = $data.finalGap
}
$json = ConvertTo-Json -InputObject $report -Depth 5
[IO.File]::WriteAllText("$lab/report.json", $json)
$json
if (!$passed) {
    if ($gradle) { throw '未達 Gradle 操作效能目標' }
    throw '未達 Maven 操作效能目標'
}
