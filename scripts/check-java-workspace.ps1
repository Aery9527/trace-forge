#requires -Version 7.6
# 從 TRACEFORGE_JAVA_PATHS 取得工作台根與檔名。只查詢路徑與 JDK 版本。
$ErrorActionPreference = 'Stop'
$env:PSModulePath = "$PSHOME\Modules"
. (Join-Path $PSScriptRoot 'workspace-paths.ps1')

# 只接受一般檔案。Scope 區分根標記和僅阻擋目前文件的子標記。
function Test-BuildFile([string]$Folder, [string]$Name, [string]$Scope) {
    $entry = [WorkspacePath]::Read("$Folder\$Name")
    if ($null -eq $entry) { return $false }
    if ($Name -eq 'pom.xml' -and $env:TRACEFORGE_JAVA_MAVEN -cne '1' -and $Scope -eq 'pom') {
        if ($env:TRACEFORGE_JAVA_GRADLE -ceq '1') { Stop-PathCheck unmarked-pom.xml }
        Stop-PathCheck marker-pom.xml
    }
    $problem = Get-EntryProblem $entry $Name
    if ($problem) { Stop-PathCheck "$Scope-$problem" }
    if ($entry.flags -band [IO.FileAttributes]::Directory) { Stop-PathCheck "$Scope-type" }
    return $true
}

# 每一層同種腳本只能選擇一種 DSL。
function Get-GradleMarker([string]$Folder, [string]$Name, [string]$Scope) {
    $first = Test-BuildFile $Folder $Name "$Scope-$Name"
    if (Test-BuildFile $Folder "$Name.kts" "$Scope-$Name.kts") {
        if ($first) { Stop-PathCheck "$Scope-$Name-both" }
        return "$Name.kts"
    }
    if ($first) { return $Name }
    return $null
}

# Eclipse 標記與未啟用的建置標記均只檢查有無。
function Assert-NoMarker([string]$Folder, [string[]]$Names, [string]$Reason = 'marker') {
    foreach ($marker in $Names) {
        if ($null -ne [WorkspacePath]::Read("$Folder\$marker")) { Stop-PathCheck "$Reason-$marker" }
    }
}

# 未開放 Gradle 時維持由近至遠、POM 優先的既有拒絕次序。
function Test-JavaMavenRoot([string[]]$Parts, [int]$Depth) {
    $nested = $false
    for ($i = $Parts.Length - 1; $i -ge $Depth; $i--) {
        $folder = [string]::Join('\', $Parts, 0, $i)
        $pom = Test-BuildFile $folder 'pom.xml' 'pom'
        Assert-NoMarker $folder $gradleMarkers
        Assert-NoMarker $folder $eclipseMarkers
        if ($pom -and $i -eq $Depth) { return $true }
        if ($pom) { $nested = $true }
    }
    if ($nested) { Stop-PathCheck pom-root }
    return $false
}

# 根層錯誤會撤銷整個工作台的許可，不能被較近的子專案遮蔽。
function Get-JavaRootOptions([string]$Folder) {
    $build = Get-GradleMarker $Folder $buildFile 'groot'
    $settings = Get-GradleMarker $Folder $settingsFile 'groot'
    if ($settings -or $build) {
        if ($null -ne [WorkspacePath]::Read("$Folder\pom.xml")) { Stop-PathCheck groot-mixed }
        if (!$settings) { Stop-PathCheck groot-settings }
        return Get-GradleOptions $settings $build
    }
    if (Test-BuildFile $Folder 'pom.xml' 'pom') { return Get-MavenOptions }
    return ,@()
}

# 只沿來源檔至工作台根這條路徑辨識子模組。實際歸屬由語言服務確認。
function Get-BuildOptions([string[]]$Parts, [int]$Depth) {
    if ($env:TRACEFORGE_JAVA_GRADLE -cne '1') {
        if (Test-JavaMavenRoot $Parts $Depth) { return Get-MavenOptions }
        return ,@()
    }
    $folder = [string]::Join('\', $Parts, 0, $Depth)
    $options = Get-JavaRootOptions $folder
    $reason = if ($options.Count) { 'marker' } else { 'unmarked' }
    Assert-NoMarker $folder $eclipseMarkers $reason
    for ($i = $Parts.Length - 1; $i -gt $Depth; $i--) {
        $child = [string]::Join('\', $Parts, 0, $i)
        $scope = if ($options.Count) { 'gchild' } else { 'groot' }
        $pomScope = if ($options[0] -eq 'gradle') { 'gchild-pom.xml' } else { 'pom' }
        $pom = Test-BuildFile $child 'pom.xml' $pomScope
        if ($pom -and !$options.Count) { Stop-PathCheck pom-root }
        if ($pom -and $options[0] -eq 'gradle') { Stop-PathCheck gchild-pom }
        $build = Get-GradleMarker $child $buildFile $scope
        $settings = Get-GradleMarker $child $settingsFile $scope
        if ($settings -or ($build -and $options[0] -ne 'gradle')) { Stop-PathCheck "$scope-sub" }
        Assert-NoMarker $child $eclipseMarkers $reason
    }
    return ,$options
}

# 指定來源要在工作台外，沿用共用長檔名與本機磁碟檢查。
function Get-GradleDirectory([string]$Value, [string]$Kind) {
    $path = $Value.Replace('\', '/').TrimEnd('/')
    if ("$path/".Equals($root, [StringComparison]::OrdinalIgnoreCase)) { Stop-PathCheck "$Kind-project" }
    $problem = Get-ToolPathProblem $path directory
    if ($problem) { Stop-PathCheck "$Kind-$problem" }
    return $path
}

# 只確認指定版本的結構與初始化入口，不執行工具或檢驗分發版來源。
function Get-GradleHome {
    $folder = Get-GradleDirectory $env:TRACEFORGE_GRADLE_HOME gdist
    $version = '8.5'
    $jars = @("launcher", "bootstrap", "core") | ForEach-Object { "lib/gradle-$_-$version.jar" }
    $jars += "lib/agents/gradle-instrumentation-agent-$version.jar"
    foreach ($file in $jars + 'init.d/readme.txt') {
        $problem = Get-ToolPathProblem "$folder/$file" file
        if ($problem) { Stop-PathCheck "gdist-$problem" }
    }
    if ([IO.Directory]::GetFileSystemEntries("$folder/init.d").Length -ne 1) { Stop-PathCheck gdist-init }
    if ($null -ne [WorkspacePath]::Read("$folder/gradle.properties".Replace('/', '\'))) { Stop-PathCheck gdist-properties }
    return $folder
}

# 唯讀副本不得保留產生端的鎖檔和清理記錄。
function Get-GradleDependencies {
    if ($null -eq $env:TRACEFORGE_GRADLE_DEPENDENCY_CACHE) { return $null }
    $cache = Get-GradleDirectory $env:TRACEFORGE_GRADLE_DEPENDENCY_CACHE gcache
    foreach ($name in 'files-2.1', 'metadata-2.106') {
        $problem = Get-ToolPathProblem "$cache/modules-2/$name" directory
        if ($problem) { Stop-PathCheck "gcache-$problem" }
    }
    foreach ($name in 'modules-2.lock', 'gc.properties') {
        if ($null -ne [WorkspacePath]::Read("$cache/modules-2/$name".Replace('/', '\'))) { Stop-PathCheck gcache-busy }
    }
    return $cache
}

# 未指定快取或根建置檔時，各自回報 JSON null。
function Get-GradleOptions([string]$Settings, $Build) {
    $folder = Get-GradleHome
    $cache = Get-GradleDependencies
    return ,@('gradle', $folder, $cache, $Settings, $Build)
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
function Get-JavaPath([bool]$Gradle) {
    if ($env:TRACEFORGE_JAVA_HOME) {
        $jdk = Get-JdkCandidate $env:TRACEFORGE_JAVA_HOME
        if ($jdk.Problem) { Stop-PathCheck "jdk-$($jdk.Problem)" }
        if ($Gradle -and $jdk.Version[0] -ne 21) { Stop-PathCheck jdk-gradle }
        return $jdk.Java
    }
    if ($env:JAVA_HOME) {
        $jdk = Get-JdkCandidate $env:JAVA_HOME
        if (!$jdk.Problem -and (!$Gradle -or $jdk.Version[0] -eq 21)) { return $jdk.Java }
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
$buildFile = 'build.gradle'
$settingsFile = 'settings.gradle'
$gradleMarkers = @($buildFile, "$buildFile.kts", $settingsFile, "$settingsFile.kts")
$eclipseMarkers = @('.project', '.classpath', '.factorypath')
$options = Get-BuildOptions $parts $rootLength
$jar = Get-JdtlsFile 'plugins/org.eclipse.equinox.launcher_1.8.0.v20260804-1928.jar'
$config = Get-JdtlsFile 'config_win/config.ini'
$java = Get-JavaPath ($options[0] -eq 'gradle')
$result = @('ok', 0, $aliases, $java, $jar, $config) + $options
[Console]::Write((ConvertTo-Json -InputObject $result -Compress -EscapeHandling EscapeNonAscii))
