#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-git-paths.md
param([switch]$Benchmark)
$ErrorActionPreference = 'Stop'
$reader = [IO.Path]::GetFullPath("$PSScriptRoot/../scripts/check-git-paths.ps1")

function ConvertTo-AddPaths([string[]]$Names) {
    $text = ($Names | ForEach-Object { ":(top,literal)$_`0:(top,exclude,literal)$_/`0" }) -join ''
    return ,([Text.Encoding]::UTF8.GetBytes($text))
}

function Invoke-AddCheck([string]$Base, [string]$File) {
    $info = [Diagnostics.ProcessStartInfo]::new("$PSHOME/pwsh.exe")
    $info.WorkingDirectory = $lab
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardError = $info.RedirectStandardOutput = $true
    $json = ConvertTo-Json -InputObject @($Base, $File) -Compress
    $info.Environment['TRACEFORGE_GIT_FILE'] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
    foreach ($arg in '-NoProfile','-NonInteractive','-File',$reader) { $info.ArgumentList.Add($arg) }
    $process = [Diagnostics.Process]::Start($info)
    try {
        $output = $process.StandardOutput.ReadToEndAsync()
        $errors = $process.StandardError.ReadToEndAsync()
        if (!$process.WaitForExit(60000)) { throw "核對逾時 $($process.Id)" }
        if ($process.ExitCode -or $errors.Result) { throw "核對失敗 $($errors.Result)" }
        return $output.Result
    } finally { $process.Dispose() }
}

function Test-AddCheck([byte[]]$Bytes, [string]$Expected, [string]$Base = $project) {
    [IO.File]::WriteAllBytes($paths, $Bytes)
    $out = Invoke-AddCheck $Base $paths
    $decoded = ConvertFrom-Json -InputObject $out -NoEnumerate
    $actual = ConvertTo-Json -InputObject $decoded -Compress
    if ($actual -cne $Expected) { throw "預期 $Expected，收到 $out" }
    "通過 $Expected"
}

function Test-AddLinks {
    $links = @('external','sub/nested','inside')
    foreach ($name in $links) {
        $target = if ($name -eq 'inside') { $project + 'sub' } else { "$lab/other" }
        $link = $project + $name
        [void](New-Item -ItemType Junction -Path $link -Target $target)
        try {
            Test-AddCheck (ConvertTo-AddPaths @('big',"$name/item")) ('["link","' + $name + '/item"]')
        } finally { [IO.Directory]::Delete($link) }
    }
    $alias = "$lab/alias"
    [void](New-Item -ItemType Junction -Path $alias -Target $project)
    try {
        Test-AddCheck (ConvertTo-AddPaths 'sub/item') '["ok",1]' ($alias.Replace('\','/') + '/')
    } finally { [IO.Directory]::Delete($alias) }
}

function Test-AddSymlinks {
    foreach ($kind in 'directory','file') {
        $link = $project + 'symlink'
        try {
            if ($kind -eq 'file') { [void][IO.File]::CreateSymbolicLink($link, "$lab/other/item") }
            else { [void][IO.Directory]::CreateSymbolicLink($link, "$lab/other") }
        } catch {
            if (($_.Exception.GetBaseException().HResult -band 0xffff) -ne 1314) { throw }
            "沒有建立符號連結權限，略過實體 $kind"
            continue
        }
        try {
            $name = if ($kind -eq 'file') { 'symlink' } else { 'symlink/item' }
            Test-AddCheck (ConvertTo-AddPaths $name) ('["link","' + $name + '"]')
        } finally {
            if ($kind -eq 'file') { [IO.File]::Delete($link) } else { [IO.Directory]::Delete($link) }
        }
    }
}

function Measure-AddCheck {
    $names = foreach ($i in 1..10000) {
        $name = "目錄 $($i % 100)/檔案 [$i].txt"
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($project + $name))
        [IO.File]::WriteAllText($project + $name, '')
        $name
    }
    foreach ($n in 1,10000) {
        [IO.File]::WriteAllBytes($paths, (ConvertTo-AddPaths $names[0..($n - 1)]))
        foreach ($i in 1..3) {
            $clock = [Diagnostics.Stopwatch]::StartNew()
            $out = Invoke-AddCheck $project $paths
            $clock.Stop()
            if ($out -cne ('["ok",' + $n + ']')) { throw "核對錯誤 $out" }
            "$n 筆第 $i 次 $($clock.Elapsed.TotalMilliseconds) ms"
        }
    }
}

function Test-AddBatch {
    [void][IO.Directory]::CreateDirectory($project + 'sub')
    [void][IO.Directory]::CreateDirectory("$lab/other")
    [IO.File]::WriteAllText("$lab/other/item", 'outside')
    $names = @('!中文 [1] 😀','--new','sub/item')
    foreach ($name in $names) { [IO.File]::WriteAllText($project + $name, 'inside') }
    [IO.File]::WriteAllBytes($project + 'big', [byte[]]::new(1MB + 1))
    [void](New-Item -ItemType HardLink -Path ($project + 'second') -Target ($project + 'sub/item'))
    Test-AddCheck (ConvertTo-AddPaths ($names + 'big' + 'second')) '["ok",5]'
    Test-AddCheck (ConvertTo-AddPaths @('big','未找到😀','sub')) '["missing","未找到😀"]'
    Test-AddCheck (ConvertTo-AddPaths 'sub') '["type","sub"]'
    Test-AddCheck (ConvertTo-AddPaths @('sub/item','sub')) '["type","sub"]'
    Test-AddCheck (ConvertTo-AddPaths 'big/kid') '["type","big/kid"]'
    Test-AddLinks
    Test-AddSymlinks
    . "$PSScriptRoot/../scripts/workspace-paths.ps1"
    Initialize-WorkspacePath
    foreach ($flags in 0x400,0x410) {
        $sym = [pscustomobject]@{ flags = $flags; tag = 0xA000000Cu; name = 'item' }
        if ((Get-EntryProblem $sym 'item') -ne 'link') { throw '符號連結判斷錯誤' }
    }
    $short = [WorkspacePath]::Read(($project + $names[0]).Replace('/','\')).alt
    if ($short) { Test-AddCheck (ConvertTo-AddPaths $short) ('["short","' + $short + '"]') }
    Test-AddCheck ([byte[]](0xff,0)) '["path"]'
    foreach ($text in '',":(top,literal)big",":(top,glob)*`0",":(top,exclude,literal)big/`0",
        ":(top,literal)big`0:(top,literal)../other/item`0",":(top,literal).GiT/x`0",":(top,literal)sub//item`0") {
        Test-AddCheck ([Text.Encoding]::UTF8.GetBytes($text)) '["path"]'
    }
    Test-AddCheck (ConvertTo-AddPaths 'big') '["path"]' 'C:/bad//'
    if ((Invoke-AddCheck $project ($project + 'sub/item')) -cne '["path"]') { throw '接受專用目錄外的路徑檔' }
}

$lab = [IO.Directory]::CreateTempSubdirectory('TF-AddCheck-').FullName
$project = [IO.Directory]::CreateDirectory("$lab/測試 [1]").FullName.Replace('\','/') + '/'
$paths = [IO.Directory]::CreateDirectory("$lab/cache/commit/submit-test").FullName.Replace('\','/') + '/paths'
try {
    if ($Benchmark) { Measure-AddCheck } else { Test-AddBatch }
} finally {
    $parent = [IO.Directory]::GetParent($lab).FullName
    if ($parent -ne [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath()) -or
        [IO.Path]::GetFileName($lab) -notlike 'TF-AddCheck-*' -or
        ([IO.File]::GetAttributes($lab) -band [IO.FileAttributes]::ReparsePoint)) { throw '暫存目錄不符' }
    [IO.Directory]::Delete($lab, $true)
}
