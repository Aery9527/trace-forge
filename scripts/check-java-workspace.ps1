#requires -Version 7.6
# 從 TRACEFORGE_JAVA_PATHS 取得工作台根與檔名。只查詢路徑與 JDK 版本。
$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$PSHOME\Modules"
. (Join-Path $PSScriptRoot 'workspace-paths.ps1')

# 沒有啟用辨認時維持原來的標記順序，遇到 POM 就停止。
function Test-JavaFolder([string]$Folder) {
    $entry = [WorkspacePath]::Read("$Folder\pom.xml")
    if ($null -ne $entry) {
        if ($env:TRACEFORGE_JAVA_MAVEN -cne '1') { Stop-PathCheck marker-pom.xml }
        $problem = Get-EntryProblem $entry 'pom.xml'
        if ($problem) { Stop-PathCheck "pom-$problem" }
        if ($entry.flags -band [IO.FileAttributes]::Directory) { Stop-PathCheck pom-type }
    }
    foreach ($marker in 'build.gradle', 'build.gradle.kts', 'settings.gradle', 'settings.gradle.kts',
                       '.project', '.classpath', '.factorypath') {
        if ($null -ne [WorkspacePath]::Read("$Folder\$marker")) { Stop-PathCheck "marker-$marker" }
    }
    return $null -ne $entry
}

# 只檢查目前文件到工作台根這條路徑。子模組歸屬交由服務確認。
function Test-JavaMavenRoot([string[]]$Parts, [int]$Depth) {
    $nested = $false
    for ($i = $Parts.Length - 1; $i -gt $Depth; $i--) {
        if (Test-JavaFolder ([string]::Join('\', $Parts, 0, $i))) { $nested = $true }
    }
    if (Test-JavaFolder ([string]::Join('\', $Parts, 0, $Depth))) { return $true }
    if ($nested) { Stop-PathCheck pom-root }
    return $false
}

# 個人設定只供提示。父目錄不存在、不可查或含連結時不讀取下層。
function Test-MavenSettings([string]$HomePath) {
    try {
        return $null -eq (Get-ToolPathProblem "$HomePath/.m2/settings.xml" file)
    } catch { return $false }
}

# 直接採用外部既有儲存庫，不建立目錄或執行 Maven。
function Get-MavenOptions {
    $user = $env:USERPROFILE.Replace('\', '/').TrimEnd('/')
    $repository = ($env:TRACEFORGE_MAVEN_REPOSITORY ?? "$user/.m2/repository").Replace('\', '/').TrimEnd('/')
    if ("$repository/".Equals($root, [StringComparison]::OrdinalIgnoreCase)) { Stop-PathCheck repo-project }
    $problem = Get-ToolPathProblem $repository directory
    if ($problem) { Stop-PathCheck "repo-$problem" }
    $mirror = $env:TRACEFORGE_MAVEN_MIRROR_ID
    if ($null -ne $mirror -and $mirror -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9._-]{0,127}\z') {
        Stop-PathCheck mirror-id
    }
    return ,@('maven', $repository, $mirror, (Test-MavenSettings $user))
}

# 限定安裝器發布的位置。啟動器與共用設定必須齊全。
function Get-JdtlsFile([string]$Relative) {
    $base = "$env:LOCALAPPDATA/TraceForge/tools/jdtls-1.61.0".Replace('\', '/')
    $name = "$base/$Relative"
    try {
        if (!(Test-ToolPath $name file jdtls)) { Stop-PathCheck jdtls-missing }
    } catch { Stop-PathCheck jdtls-query }
    return $name
}

# 僅採用正式的純數字版本。不執行候選工具來辨認版本。
function Read-JdkVersion([string]$File) {
    foreach ($line in [IO.File]::ReadLines($File)) {
        if ($line -cmatch '\AJAVA_VERSION="([0-9]+(?:\.[0-9]+)*)"\z') {
            return ,([Numerics.BigInteger[]]$Matches[1].Split('.'))
        }
    }
    return $null
}

# 回傳一份可用的 JDK 或拒絕原因，不中止其他候選的搜尋。
function Get-JdkCandidate([string]$Folder) {
    $base = $Folder.Replace('\', '/').TrimEnd('/')
    if (!(Test-LocalName $base)) { return @{ Problem = 'path' } }
    $java = 'bin/java.exe'
    try {
        foreach ($relative in $java, 'bin/javac.exe', 'lib/modules', 'release') {
            $problem = Get-ToolPathProblem "$base/$relative" file
            if ($problem) { return @{ Problem = $problem } }
        }
        $version = Read-JdkVersion "$base/release"
    } catch { return @{ Problem = 'query' } }
    if ($null -eq $version) { return @{ Problem = 'version' } }
    if ($version[0] -lt 21) { return @{ Problem = 'old' } }
    return @{ Version = $version; Java = "$base/$java" }
}

# 逐段比較數字，省略的段落視為零。相同版本保留較早的目錄。
function Test-NewerJdk($Candidate, $Best) {
    if ($null -eq $Best) { return $true }
    $left = $Candidate.Version
    $right = $Best.Version
    for ($i = 0; $i -lt [Math]::Max($left.Length, $right.Length); $i++) {
        $a = $left[$i] ?? [Numerics.BigInteger]::Zero
        $b = $right[$i] ?? [Numerics.BigInteger]::Zero
        if ($a -ne $b) { return $a -gt $b }
    }
    return $false
}

# 限定個人 JDK 目錄的第一層。跨出可查詢範圍或無法讀取時不採用。
function Find-JavaPath {
    $folder = "$env:USERPROFILE/.jdks".Replace('\', '/')
    if ("$folder/".Equals($root, [StringComparison]::OrdinalIgnoreCase)) { return $null }
    try {
        if (Get-ToolPathProblem $folder directory) { return $null }
        $dirs = [IO.Directory]::GetDirectories($folder)
    } catch { return $null }
    [Array]::Sort($dirs, [StringComparer]::Ordinal)
    $best = $null
    foreach ($dir in $dirs) {
        $candidate = Get-JdkCandidate $dir
        if ($candidate.Problem -or $candidate.Version[0] -ne 21) { continue }
        if (Test-NewerJdk $candidate $best) { $best = $candidate }
    }
    return $best.Java
}

# 工作台明確指定的 JDK 若不合格，不能改用其他來源。
function Get-JavaPath {
    if ($env:TRACEFORGE_JAVA_HOME) {
        $jdk = Get-JdkCandidate $env:TRACEFORGE_JAVA_HOME
        if ($jdk.Problem) { Stop-PathCheck "jdk-$($jdk.Problem)" }
        return $jdk.Java
    }
    if ($env:JAVA_HOME) {
        $jdk = Get-JdkCandidate $env:JAVA_HOME
        if (!$jdk.Problem) { return $jdk.Java }
    }
    $path = Find-JavaPath
    if (!$path) { Stop-PathCheck jdk-none }
    return $path
}

$utf8 = [Text.UTF8Encoding]::new($false, $true)
$bytes = [Convert]::FromBase64String($env:TRACEFORGE_JAVA_PATHS)
$data = ConvertFrom-Json -InputObject $utf8.GetString($bytes) -NoEnumerate -DateKind String
if ($data -isnot [array] -or $data.Length -ne 2 -or
    $data[0] -isnot [string] -or $data[1] -isnot [string]) { Stop-PathCheck path }
$root, $file = $data
if (!$root.EndsWith('/') -or !(Test-LocalName $root.Substring(0, $root.Length - 1)) -or
    !(Test-LocalName $file) -or $file -notmatch '\.java\z' -or
    !$file.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { Stop-PathCheck path }

Initialize-WorkspacePath
$parts = $file.Split('/')
if (!(Test-LocalVolume $parts[0])) { Stop-PathCheck drive }
$rootLength = $root.Split('/').Length - 1
$aliases = @(Get-ProjectAliases $parts $rootLength)
$options = @()
if (Test-JavaMavenRoot $parts $rootLength) { $options = Get-MavenOptions }
$jar = Get-JdtlsFile 'plugins/org.eclipse.equinox.launcher_1.8.0.v20260804-1928.jar'
$config = Get-JdtlsFile 'config_win/config.ini'
$java = Get-JavaPath
$result = @('ok', 0, $aliases, $java, $jar, $config) + $options
[Console]::Write((ConvertTo-Json -InputObject $result -Compress -EscapeHandling EscapeNonAscii))
