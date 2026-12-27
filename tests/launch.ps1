#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-launch.md
param([string]$EmacsHome = (Join-Path $env:LOCALAPPDATA 'TraceForge/emacs-31.1'))

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../scripts/read-launch-report.ps1')
. (Join-Path $PSScriptRoot '../scripts/install-go-mode.ps1')
$engine = Join-Path $PSHOME 'pwsh.exe'
$bin = Join-Path $EmacsHome 'bin'
$exe = Join-Path $bin 'emacs.exe'
if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw "測試需要 GNU Emacs，找不到 $exe" }
$temp = [IO.Directory]::CreateTempSubdirectory('TraceForge-').FullName
$workspace = Join-Path $temp '範例 [A] & B'
$inputName = '檔案 [1].txt'
$inputFile = Join-Path $workspace $inputName
$outside = Join-Path "$workspace-old" $inputName
$suite = Join-Path $temp '啟動 [A]'
$local = Join-Path $temp 'local'
$privateDir = Join-Path $local 'TraceForge/emacs-31.1/bin'
$privateExe = Join-Path $privateDir 'emacs.exe'
$init = Join-Path $temp '.emacs'
$failed = [Collections.Generic.List[string]]::new()
$lazyModules = 'traceforge-test-go-events.el','traceforge-tests.el'
$gitCacheModules = 'traceforge-git-query.el','traceforge-git-marks.el','traceforge-git-content.el','traceforge-git-command.el','traceforge-git-submit.el'

# 建立與真實使用者設定分開的測試工作區。
function Initialize-LaunchFixture {
    foreach ($dir in @("$workspace/src", "$workspace-old", $suite, $privateDir)) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../scripts/start.ps1') -Destination $suite
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../scripts/check-edit-paths.ps1') -Destination $suite
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../scripts/check-go-workspace.ps1') -Destination $suite
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../scripts/check-python-workspace.ps1') -Destination $suite
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../scripts/check-java-workspace.ps1') -Destination $suite
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../scripts/workspace-paths.ps1') -Destination $suite
    [void][IO.Directory]::CreateDirectory("$temp/native")
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../native/traceforge-shift.el') -Destination "$temp/native"
    [void][IO.Directory]::CreateDirectory("$temp/lisp")
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-appearance.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-actions.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-editing.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-workbench.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-find.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-symbols.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-text-search.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-popup.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-search.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-text-preview.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-find-window.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-trust.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-trust-ui.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-find-in-path.el') -Destination "$temp/lisp"

    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-plugins.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-go.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-settings.el') -Destination "$temp/lisp"
    foreach ($module in 'traceforge-lsp.el','traceforge-workspace.el','traceforge-service.el',
                          'traceforge-go-workspace.el','traceforge-go-lsp.el',
                          'traceforge-python-workspace.el','traceforge-python-lsp.el',
                          'traceforge-java-workspace.el','traceforge-java-lsp.el','traceforge-java-source.el',
                          'traceforge-lsp-query.el','traceforge-navigation.el','traceforge-locations.el','traceforge-usages.el',
                          'traceforge-code.el','traceforge-maven.el','traceforge-terminal.el','traceforge-run.el',
                          'traceforge-git-message.el','traceforge-git.el','traceforge-run-console.el') {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot "../lisp/$module") -Destination "$temp/lisp"
    }
    foreach ($module in ($lazyModules + $gitCacheModules)) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot "../lisp/$module") -Destination "$temp/lisp"
    }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-run-go.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-run-java.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-run-gradle.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-run.gradle') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-maven-paths.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-maven-requests.el') -Destination "$temp/lisp"
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../lisp/traceforge-maven-prepare.el') -Destination "$temp/lisp"
    $bootstrap = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../scripts/bootstrap.el') -Encoding utf8 -Raw
    $probe = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'launch-probe.el') -Encoding utf8 -Raw
    [IO.File]::WriteAllText("$suite/bootstrap.el", $probe + [Environment]::NewLine + $bootstrap)
    [IO.File]::WriteAllText($init, '(setq tf-personal t)')
    [IO.File]::WriteAllText("$workspace/.dir-locals.el", '((nil . ((eval . (setq tf-local t)))))')
    [IO.File]::WriteAllLines($inputFile, @('繁體中文', 'Local Variables:', 'eval: (setq tf-local t)', 'End:'))
    [IO.File]::WriteAllText($outside, '外部')
}

# 以獨立 PowerShell 執行 CLI。預設只在 PATH 提供測試指定的 Emacs。
function Invoke-LaunchFixture([string[]]$Options, [string]$SearchPath = $bin) {
    $report = Join-Path $temp ([guid]::NewGuid().ToString() + '.json')
    $info = [Diagnostics.ProcessStartInfo]::new($engine)
    $info.WorkingDirectory = $workspace
    $info.CreateNoWindow = $true
    $info.UseShellExecute = $false
    $info.RedirectStandardError = $true
    $info.StandardErrorEncoding = [Text.Encoding]::GetEncoding([cultureinfo]::CurrentCulture.TextInfo.OEMCodePage)
    $info.Environment['LOCALAPPDATA'] = $local
    $info.Environment['HOME'] = $temp
    $info.Environment['TF_PROBE'] = $report
    $info.Environment['TF_TRUST'] = $script:trustCase
    $info.Environment['TF_LSP_CASE'] = $script:lspCase
    $info.Environment['TRACEFORGE_GOPLS'] = Join-Path $temp 'missing/gopls.exe'
    $info.Environment['TRACEFORGE_NODE'] = Join-Path $temp 'missing/node.exe'
    $info.Environment['TRACEFORGE_NO_LSP'] = if ($script:lspCase -eq 'check') { '1' } else { '0' }
    $info.Environment['TF_CHECK_FIND'] = $script:checkFind
    $info.Environment['TF_APPLY'] = $script:applyInProbe
    $info.Environment['TF_VC_SECOND'] = $script:vcSecond
    $info.Environment['TF_GIT_CASE'] = $script:gitCase
    # 用無法執行的檔案通過路徑檢查，測試目錄沒有執行器。
    $info.Environment['TRACEFORGE_GIT'] = if ($script:gitCase -in 'first','second','console') {
        Join-Path $temp 'git.exe'
    } else { Join-Path $temp 'missing/git.exe' }
    $info.Environment['TF_CHECK_TOOLS'] = $script:checkTools
    $info.Environment['PATH'] = $SearchPath
    foreach ($arg in @('-NoProfile', '-File', "$suite/start.ps1") + $Options) {
        $info.ArgumentList.Add($arg)
    }
    $proc = [Diagnostics.Process]::Start($info)
    try {
        if (!$proc.WaitForExit(15000)) { throw '啟動器未返回' }
    } finally {
        [IO.File]::WriteAllText("$report.go", '')
    }
    $code = $proc.ExitCode
    $errorText = if ($code) { $proc.StandardError.ReadToEnd() }
    $proc.Dispose()
    return @{ Code=$code; Message=$errorText; Report=$report }
}

# 每個錯誤案例都必須回報對應原因及失敗結束碼。
function Assert-LaunchRejected([string[]]$Options, [string]$Reason, [string]$SearchPath = $bin) {
    $result = Invoke-LaunchFixture $Options $SearchPath
    if ($result.Code -ne 1 -or $result.Message -notmatch $Reason) {
        throw "預期拒絕 $Reason，收到 $($result.Code) $($result.Message)"
    }
}

# 等待已離開父行程的原生視窗完成初始化。
function Read-LaunchWindow([string[]]$Options) {
    return Receive-LaunchWindow (Invoke-LaunchFixture $Options)
}

# 允許先後送出兩份啟動請求，再分別取得報告。
function Receive-LaunchWindow($result) {
    if ($result.Code) { throw $result.Message }
    $limit = [datetime]::UtcNow.AddSeconds(20)
    while (![IO.File]::Exists($result.Report)) {
        if ([datetime]::UtcNow -gt $limit) { throw 'GUI 未產生驗收結果' }
        Start-Sleep -Milliseconds 100
    }
    $view = Read-LaunchReport $result.Report | ConvertFrom-Json
    # 報告寫完時行程仍可能占用測試目錄，須等它自行退出再清理。
    $session = Get-Process -Id $view.pid -ErrorAction SilentlyContinue
    if ($session -and !$session.WaitForExit(5000)) { throw "測試用 Emacs 未自行離開 $($view.pid)" }
    if ($view.gui -ne 'w32') { throw "非原生 GUI $($view.gui)" }
    return $view
}

# 比對 Windows 路徑，忽略大小寫及目錄尾端分隔符。
function Assert-SamePath([string]$Actual, [string]$Expected) {
    if (!$Actual -or [IO.Path]::GetFullPath($Actual).TrimEnd('\') -ne $Expected.TrimEnd('\')) {
        throw "$Actual 與 $Expected 不符"
    }
}

# 個別執行所有案例並彙整失敗。
function Test-LaunchCase([string]$Name, [scriptblock]$Body) {
    try {
        & $Body
        Write-Output "PASS $Name"
    } catch {
        $failed.Add($Name)
        Write-Output "FAIL $Name $($_.Exception.Message)"
    }
}

# 只在測試工作階段的資料目錄建立選擇，目錄一律採用正斜線。
function Set-LaunchChoice([string]$Directory, [string]$Choice) {
    $homeDir = [IO.Directory]::CreateDirectory("$local/TraceForge").FullName
    $path = [IO.Path]::GetFullPath($Directory).Replace('\','/').TrimEnd('/') + '/'
    $record = @(1, @(,@($path, $Choice)))
    [IO.File]::WriteAllText("$homeDir/trust.json", (ConvertTo-Json -InputObject $record -Depth 4 -Compress))
}

# 在首次詢問之前與回應後，專案檔案應完全不變。
function Get-LaunchProjectSnapshot([string]$Directory) {
    $files = Get-ChildItem -LiteralPath $Directory -Recurse -File -Force | Sort-Object FullName
    return ($files | ForEach-Object { $_.FullName + ' ' + (Get-FileHash -LiteralPath $_.FullName).Hash }) -join "`n"
}

# 每個正常啟動都只應在核心、外掛及最大化完成後要求判斷一次。
function Assert-TrustReady($View, [string]$Choice, [switch]$Tree) {
    $state = $View.trust
    if (!$state.active -or !$state.action -or !$state.ready -or $state.count -ne 1 -or !$state.free -or
        [string]$state.choice -cne $Choice -or $View.windows -ne 4 -or !$View.settings) {
        throw "信任啟動順序或結果不符 $state $($View.text)"
    }
    if ($Choice -eq 'trusted') {
        if ($state.tag -or $state.banner) { throw "信任仍顯示安全提示 $state" }
    } elseif ($Tree) {
        if ($View.file -or $state.banner -or !$state.tag) { throw "歡迎頁安全提示錯誤 $state" }
    } elseif (!$state.tag -or $state.banner -notlike '*Safe mode*') { throw "缺少安全提示 $state" }
}

# 回應前核對實際畫面，選擇預覽後核對記錄、原窗格及解除攔截。
function Assert-TrustAnswer($View, [string]$Directory, [switch]$Tree) {
    Assert-TrustReady $View 'preview' -Tree:$Tree
    $state = $View.trust
    if (!$state.intercepted -or !$state.returned -or $state.body -notlike '*Trust and Open Project*' -or
        $state.body -notlike '*Preview in Safe Mode*' -or $state.body -notlike "*Don't Open*") {
        throw "首次詢問或回應不符 $state"
    }
    $stored = [IO.File]::ReadAllText("$local/TraceForge/trust.json") | ConvertFrom-Json
    if ($stored[0] -ne 1 -or $stored[1].Count -ne 1 -or $stored[1][0][1] -cne 'preview') {
        throw '預覽記錄不符'
    }
    Assert-SamePath $stored[1][0][0] $Directory
}

Initialize-LaunchFixture
Set-LaunchChoice $workspace 'preview'
$fromFile = @('-File', $inputName)
$missingVersion = '版本'
Test-LaunchCase '錯誤的指定目錄不可回退到 PATH' { Assert-LaunchRejected @('-EmacsHome', $temp) 'emacs.exe' }
Test-LaunchCase '缺少所有安裝來源' { Assert-LaunchRejected @() 'emacs.exe' $temp }
[IO.File]::WriteAllText($privateExe, '無版本')
Test-LaunchCase '專用版本缺少版本資訊，不改用 PATH' { Assert-LaunchRejected @() $missingVersion }
Copy-Item -LiteralPath $engine -Destination $privateExe -Force
Test-LaunchCase '檔案主版本低於 30 不回退' { Assert-LaunchRejected @() $missingVersion }
Test-LaunchCase '明確指定優先於專用版本' {
    $view = Read-LaunchWindow @('-EmacsHome', $EmacsHome)
    Assert-SamePath $view.root $workspace
}
Remove-Item -LiteralPath $privateExe
Test-LaunchCase '找不到專案' { Assert-LaunchRejected @('-Project', '不存在') '專案' }
Test-LaunchCase '以檔案當目錄' { Assert-LaunchRejected @('-Project', $inputFile) '專案' }
Test-LaunchCase '以目錄當檔案' { Assert-LaunchRejected @('-File', 'src') '檔案' }
Test-LaunchCase '找不到初始檔' { Assert-LaunchRejected @('-File', 'missing') '檔案' }
Test-LaunchCase '相對路徑超出同名前綴目錄' {
    Assert-LaunchRejected @('-File', [IO.Path]::GetRelativePath($workspace, $outside)) '超出專案'
}
foreach ($incomplete in @('C:foo', '\foo', '/foo')) {
    Test-LaunchCase "拒絕不完整路徑 $incomplete" { Assert-LaunchRejected @('-File', $incomplete) '不完整' }
}
Test-LaunchCase '工作台就緒後回收門檻至少為 32 MiB' {
    $view = Read-LaunchWindow $fromFile
    Assert-SamePath $view.file $inputFile
    $expected = [Math]::Max([long]$view.initialGc, [long]32MB)
    if ($view.gcThreshold -ne $expected) { throw "預期 $expected，實際 $($view.gcThreshold)" }
}
Test-LaunchCase '工作台就緒後保留較高的回收門檻' {
    $boot = Join-Path $suite 'bootstrap.el'
    $source = [IO.File]::ReadAllText($boot)
    try {
        $mock = '(setq gc-cons-threshold (* 64 1024 1024))'
        [IO.File]::WriteAllText($boot, $source.Insert($source.IndexOf("`n") + 1, $mock + [Environment]::NewLine))
        $view = Read-LaunchWindow $fromFile
        Assert-SamePath $view.file $inputFile
        if ($view.initialGc -ne 64MB -or $view.gcThreshold -ne 64MB) { throw "實際 $($view.gcThreshold)" }
    } finally {
        [IO.File]::WriteAllText($boot, $source)
    }
}
Test-LaunchCase '目前目錄與獨立行程' {
    $first = Read-LaunchWindow @()
    $second = Read-LaunchWindow @()
    if ($first.pid -eq $second.pid -or $first.mode -ne 'traceforge-workbench-project-mode') {
        throw '工作階段或專案樹錯誤'
    }
    Assert-TrustReady $first 'preview' -Tree
    if ($first.trust.body) { throw '不應再次詢問' }
    Assert-SamePath $first.dir $workspace
    if (!$first.text.Contains('src')) { throw '未顯示專案的 src 目錄' }
    Assert-SamePath $second.root $workspace
}
Test-LaunchCase '相對專案、尾端分隔符、大小寫與特殊字元' {
    $view = Read-LaunchWindow @('-Project', '..\範例 [a] & B\', '-File', "src\..\$inputName")
    Assert-SamePath $view.root $workspace
    Assert-SamePath $view.file $inputFile
    if (!$view.text.StartsWith('繁體中文') -or !$view.name.Contains('範例')) { throw '編碼或視窗標題錯誤' }
}
Test-LaunchCase '專案名稱與檔名的百分號原樣顯示' {
    $folder = Join-Path $workspace '100%'
    [void][IO.Directory]::CreateDirectory($folder)
    [IO.File]::WriteAllText((Join-Path $folder 'a%b.md'), '資料')
    $view = Read-LaunchWindow @('-Project', $folder, '-File', 'a%b.md')
    if (!$view.name.Contains('100% — a%b.md')) { throw $view.name }
}
Test-LaunchCase '專案及檔案含本機字碼頁以外的字元' {
    $folder = Join-Path $workspace '開發 🧩'
    $name = '比較 𠮷.txt'
    [void][IO.Directory]::CreateDirectory($folder)
    $target = Join-Path $folder $name
    [IO.File]::WriteAllText($target, '資料')
    $view = Read-LaunchWindow @('-Project', $folder, '-File', $name)
    Assert-SamePath $view.root $folder
    Assert-SamePath $view.file $target
    if ($view.text -ne '資料') { throw '讀取內容錯誤' }
}
Test-LaunchCase '絕對外部檔案不改變根目錄' {
    $view = Read-LaunchWindow @('-Project', $workspace, '-File', $outside)
    Assert-SamePath $view.file $outside
    Assert-SamePath $view.root $workspace
}
Test-LaunchCase '隔離個人設定及專案區域變數' {
    $before = (Get-FileHash -LiteralPath $init).Hash
    $view = Read-LaunchWindow $fromFile
    if ($view.personal -or $view.local -or (Get-FileHash -LiteralPath $init).Hash -ne $before) {
        throw '設定被載入或修改'
    }
    $prefix = (Join-Path $local 'TraceForge') + '\'
    foreach ($path in $view.paths) {
        if (!$path -or ![IO.Path]::GetFullPath($path).StartsWith($prefix, 'OrdinalIgnoreCase')) {
            throw "設定未隔離 $path"
        }
    }
}

Test-LaunchCase '初始檔及後續開檔均停用內建版本控制後端' {
    $script:vcSecond = 'vc-second.txt'
    $second = Join-Path $workspace $script:vcSecond
    [IO.File]::WriteAllText($second, '第二份文件')
    try {
        $view = Read-LaunchWindow $fromFile
        Assert-SamePath $view.vc.initial.file $inputFile
        Assert-SamePath $view.vc.second.file $second
        foreach ($state in @($view.vc.initial, $view.vc.second)) {
            if (!$state.off -or !$state.defaultOff) { throw "開檔時仍啟用 VC $state" }
        }
    } finally {
        $script:vcSecond = $null
    }
}

# 只檢查空白檔案的搜尋結果，不啟動這些檔案。
$pathProject = [IO.Directory]::CreateDirectory("$workspace/查找工具").FullName
$toolsFirst = [IO.Directory]::CreateDirectory("$temp/工具 A").FullName
$toolsNext = [IO.Directory]::CreateDirectory("$temp/工具 B").FullName
foreach ($dir in @($pathProject, "$pathProject/sub", $toolsFirst, $toolsNext)) {
    [void][IO.Directory]::CreateDirectory($dir)
    [IO.File]::WriteAllText("$dir/rg.exe", '')
}
[IO.File]::WriteAllText("$pathProject/emacs.exe", '')
[IO.File]::WriteAllText("$pathProject/$inputName", '測試')
$relativeTools = '.;;sub;.\sub;\tools;C:sub;~'

Test-LaunchCase '啟動器不從相對項目找 Emacs' {
    $workspace = $pathProject
    Assert-LaunchRejected @() '找不到.*emacs.exe' '.'
}
Test-LaunchCase '啟動器略過專案內的相對候選並選用絕對目錄' {
    $workspace = $pathProject
    $script:checkTools = 'yes'
    try {
        $view = Receive-LaunchWindow (Invoke-LaunchFixture $fromFile ".;$bin")
        Assert-SamePath $view.tools.emacs ([IO.Path]::GetFullPath($exe))
    } finally {
        $script:checkTools = $null
    }
}

# 檢查初始讀檔與工作台就緒時的實際搜尋結果及環境。
function Assert-ToolPaths($State, [string]$SearchPath, [string]$Expected) {
    if (!$State.dirs -or $State.path -cne "$PSHOME;$SearchPath") { throw "搜尋路徑變更 $($State.path)" }
    foreach ($dir in $State.dirs) {
        if (!$dir -or ![IO.Path]::IsPathFullyQualified($dir)) {
            throw "保留相對項目 [$dir]，找到 $($State.rg)"
        }
    }
    if ($Expected) {
        Assert-SamePath $State.rg $Expected
    } elseif ($State.rg) {
        throw "不應找到工具 $($State.rg)"
    }
}

foreach ($absolute in @($false, $true)) {
    Test-LaunchCase "工具搜尋排除相對項目且保留優先順序，提供完整目錄 $absolute" {
        $workspace = $pathProject
        $path = $absolute ? "$relativeTools;$toolsFirst;$toolsNext" : $relativeTools
        $target = $absolute ? (Join-Path $toolsFirst 'rg.exe') : ''
        $script:checkTools = 'yes'
        try {
            $view = Receive-LaunchWindow (Invoke-LaunchFixture ($fromFile + @('-EmacsHome', $EmacsHome)) $path)
            Assert-SamePath $view.file (Join-Path $workspace $inputName)
            Assert-ToolPaths $view.tools.initial $path $target
            Assert-ToolPaths $view.tools.ready $path $target
            if (!$view.tools.unc -or !$view.navigation -or $view.tools.ready.program -ne $view.tools.ready.rg) {
                throw "路徑判斷或工具解析錯誤 $($view.tools.ready.program)"
            }
        } finally {
            $script:checkTools = $null
        }
    }
}

Test-LaunchCase '新視窗自動套用參照外觀' {
    $view = Read-LaunchWindow $fromFile
    if ($view.appearance.theme -ne 'Islands Dark' -or $view.appearance.scheme -ne 'Darcula-Aery' -or
        $view.paper -ne '#000000' -or $view.status -ne '#26282c' -or
        $view.font.height -ne $view.font.reference -or $view.font.preset -ne 100 -or
        $view.appearance.size -ne 10 -or $view.font.family -ne $view.appearance.font) {
        throw '啟動時未套用參照外觀'
    }
}
Test-LaunchCase '編輯區和專案目錄採用不同快捷鍵' {
    $editor = Read-LaunchWindow $fromFile
    $tree = Read-LaunchWindow @()
    if (!$editor.duplicate -or !$editor.save -or $tree.duplicate -or !$tree.save) {
        throw '編輯區與目錄的快捷鍵不符'
    }
}
$settings = Join-Path $local 'TraceForge/settings.json'
# 啟動時登記 Commit 與 Git。需要查詢時才載入共用的主控台。
function Assert-CommitEntry($View, [switch]$Custom) {
    $state = $View.git
    if (!$state.mode -or !$state.entry -or !$state.action -or !$state.refresh -or !$state.late -or
        !$state.'show-log' -or !$state.branches -or !$state.'branch-key' -or
        !$state.output -or !$state.alt9 -or !$state.'git-action' -or
        !$View.run.keys -or [bool]$state.default -eq [bool]$Custom -or [bool]$state.custom -ne [bool]$Custom) {
        throw "Commit 入口、載入時機或編輯區按鍵不符 $state"
    }
    Assert-SamePath $state.source (Join-Path $temp 'lisp/traceforge-git.el')
    if (!$state.cache) { throw '未使用 Git 快取' }
    $expectedCache = [IO.Path]::GetFullPath($View.run.cache)
    Assert-SamePath $state.cache $expectedCache
    Assert-SamePath $state.query (Join-Path $expectedCache 'traceforge-git-query.elc')
    if ($script:gitCase) { Assert-SamePath $state.draft (Join-Path $temp 'lisp/traceforge-git-message.el') }
    if ($script:gitCase -and (!$state.panel -or !$state.submit -or !$state.'add-key' -or
        [bool]$state.'old-add' -eq [bool]$Custom -or !$state.key -or [bool]$state.old -eq [bool]$Custom)) {
        throw "Commit 切換或按鍵不符 $state"
    }
}

Test-LaunchCase '預覽可開啟 Commit，不載入執行主控台' {
    try {
        $script:gitCase = 'preview'
        foreach ($option in '', '-NoPlugins', '-NoLsp') {
            $argsList = if ($option) { $fromFile + $option } else { $fromFile }
            $view = Read-LaunchWindow $argsList
            Assert-CommitEntry $view
            if ($view.git.console -or $view.git.notice -notmatch '信任') { throw $view.git }
        }
    } finally { $script:gitCase = $null }
}
Test-LaunchCase '信任後沒有 Git 仍可開啟 Commit 並還原個人鍵位' {
    $data = '{"version":1,"appearance":{"theme":"Islands Dark","scheme":"Darcula-Aery","font":"Consolas","size":10},"keymap":["個人",[["個人",[],[["ActivateCommitToolWindow","C-k C-y"],["Refresh","C-k C-u"],["ChangesView.AddUnversioned","C-k C-a"]]]]]}'
    try {
        Set-LaunchChoice $workspace 'trusted'
        [void][IO.Directory]::CreateDirectory("$workspace/.git")
        foreach ($scenario in 'missing','custom') {
            $script:gitCase = $scenario
            $custom = $scenario -eq 'custom'
            if ($custom) { [IO.File]::WriteAllText($settings, $data) }
            $view = Read-LaunchWindow ($fromFile + '-NoPlugins' + '-NoLsp')
            if ($view.diagnostic) { throw $view.diagnostic }
            Assert-CommitEntry $view -Custom:$custom
            if ($view.git.console -or $view.git.notice -notmatch 'TRACEFORGE_GIT') { throw $view.git }
        }
    } finally {
        $script:gitCase = $null
        [IO.File]::Delete($settings)
        [IO.Directory]::Delete("$workspace/.git")
        Set-LaunchChoice $workspace 'preview'
    }
}
Test-LaunchCase 'Commit 和 Run 可依任一順序載入主控台，缺檔時顯示原因' {
    [IO.File]::WriteAllText("$temp/git.exe", '測試用空殼')
    $console = "$temp/lisp/traceforge-run-console.el"
    try {
        Set-LaunchChoice $workspace 'trusted'
        [void][IO.Directory]::CreateDirectory("$workspace/.git")
        foreach ($scenario in 'first','second','console') {
            $script:gitCase = $scenario
            if ($scenario -eq 'console') { [IO.File]::Move($console, "$console.bak") }
            $view = Read-LaunchWindow $fromFile
            Assert-CommitEntry $view
            if ($scenario -eq 'console') {
                if ($view.git.console -or $view.git.notice -notmatch 'traceforge-run-console.el') { throw $view.git }
            } elseif (!$view.git.console -or $view.git.notice -notmatch 'install-runner.ps1') { throw $view.git }
        }
    } finally {
        if ([IO.File]::Exists("$console.bak")) { [IO.File]::Move("$console.bak", $console) }
        $script:gitCase = $null
        [IO.Directory]::Delete("$workspace/.git")
        Set-LaunchChoice $workspace 'preview'
    }
}
Test-LaunchCase 'Git 模組缺失或載入中止不留下入口，不阻斷其他工具及設定' {
    foreach ($module in 'git-query','git') {
        $file = "$temp/lisp/traceforge-$module.el"
        [IO.File]::Move($file, "$file.bak")
        try {
            foreach ($body in '', '(signal ''quit nil)') {
                if ($body) { [IO.File]::WriteAllText($file, $body) }
                $view = Read-LaunchWindow $fromFile
                if ($view.git.mode -or $view.git.action -or $view.git.refresh -or $view.git.entry -or
                    $view.git.'show-log' -or $view.git.branches -or $view.git.'branch-key' -or
                    $view.git.output -or $view.git.'git-action' -or
                    !$view.settings -or !$view.run.keys -or !$view.terminal.entry -or $view.core.log -notmatch 'Commit') {
                    throw "Git 載入失敗未隔離 $module $($view.git)"
                }
            }
        } finally { [IO.File]::Move("$file.bak", $file, $true) }
    }
}
# 確認三種啟動方式都能使用 Run，且不提前載入執行模組。
function Assert-RunEntry($View, [bool]$Custom) {
    $run = $View.run
    if (!$run.entry -or !$run.keys -or !$run.current -or !$run.late -or
        [bool]$run.default -eq $Custom -or [bool]$run.custom -ne $Custom) {
        throw "Run 入口、鍵位或載入狀態不符 $run"
    }
    Assert-SamePath $run.source (Join-Path $temp 'lisp')
}

Test-LaunchCase '安全預覽保留 Run 預設鍵，延後載入介面、主控台、Python、Go、純 Java、Maven 與 Gradle 模組' {
    Assert-RunEntry (Read-LaunchWindow $fromFile) $false
    Assert-RunEntry (Read-LaunchWindow ($fromFile + '-NoPlugins')) $false
    Assert-RunEntry (Read-LaunchWindow ($fromFile + '-NoLsp')) $false
}
Test-LaunchCase '信任專案後還原 Run 工具窗個人鍵位，延後載入執行模組' {
    $data = '{"version":1,"appearance":{"theme":"Islands Dark","scheme":"Darcula-Aery","font":"Consolas","size":10},"keymap":["個人",[["個人",[],[["ActivateRunToolWindow","C-k C-r"]]]]]}'
    try {
        Set-LaunchChoice $workspace 'trusted'
        Assert-RunEntry (Read-LaunchWindow $fromFile) $false
        [IO.File]::WriteAllText($settings, $data)
        $view = Read-LaunchWindow ($fromFile + '-NoPlugins' + '-NoLsp')
        if ($view.diagnostic) { throw $view.diagnostic }
        Assert-RunEntry $view $true
    } finally {
        [IO.File]::Delete($settings)
        Set-LaunchChoice $workspace 'preview'
    }
}
# 核對工作台保留終端入口，但啟動不建立工作階段。
function Assert-TerminalEntry($View, [bool]$Custom) {
    $terminal = $View.terminal
    if (!$terminal.entry -or !$terminal.late -or [bool]$terminal.default -eq $Custom -or
        [bool]$terminal.custom -ne $Custom) { throw "終端入口或載入狀態不符 $terminal" }
    Assert-SamePath $terminal.source (Join-Path $temp 'lisp')
}

Test-LaunchCase '安全預覽保留終端機預設鍵，但延後載入操作介面和工作階段' {
    Assert-TerminalEntry (Read-LaunchWindow $fromFile) $false
    Assert-TerminalEntry (Read-LaunchWindow @('-NoPlugins')) $false
    Assert-TerminalEntry (Read-LaunchWindow ($fromFile + '-NoLsp')) $false
}
Test-LaunchCase '信任專案後還原終端機的個人鍵位，不自動開啟' {
    $data = '{"version":1,"appearance":{"theme":"Islands Dark","scheme":"Darcula-Aery","font":"Consolas","size":10},"keymap":["個人",[["個人",[],[["ActivateTerminalToolWindow","C-k C-t"]]]]]}'
    try {
        Set-LaunchChoice $workspace 'trusted'
        Assert-TerminalEntry (Read-LaunchWindow $fromFile) $false
        [IO.File]::WriteAllText($settings, $data)
        $view = Read-LaunchWindow ($fromFile + '-NoPlugins' + '-NoLsp')
        if ($view.diagnostic) { throw $view.diagnostic }
        Assert-TerminalEntry $view $true
    } finally {
        [IO.File]::Delete($settings)
        Set-LaunchChoice $workspace 'preview'
    }
}
Test-LaunchCase '程式導覽在停用外掛和自動連線時仍依窗格提供鍵位' {
    $flags = @('-NoPlugins','-NoLsp')
    $editor = Read-LaunchWindow ($flags + $fromFile)
    $tree = Read-LaunchWindow $flags
    foreach ($item in 'nextError','previousError','describe') {
        if (!$editor.code.$item -or $tree.code.$item) { throw "錯誤導覽鍵位 $item 應只在編輯區生效" }
    }
    if (!$editor.navigation.shift -or !$tree.navigation.shift) {
        throw '未安裝模組時應保留 Double Shift 預設鍵，且只留下未安裝訊息'
    }
    if ($editor.code.flymake -or $tree.code.flymake) { throw '啟動時不應載入 Flymake' }
    Assert-SamePath $editor.code.editScript (Join-Path $suite 'check-edit-paths.ps1')
    if ($editor.code.quickFixLoaded -or $tree.code.quickFixLoaded) { throw '啟動時不應載入快速修正模組' }
    if ($editor.code.reformatLoaded -or $tree.code.reformatLoaded) { throw '啟動時不應載入格式化模組' }
    if ($editor.code.importsLoaded -or $tree.code.importsLoaded) { throw '啟動時不應載入整理匯入或語言檢查模組' }
    if (!$editor.code.quickFix -or $tree.code.quickFix) { throw 'Alt+Enter 應只在編輯區生效' }
    if ($editor.code.renameLoaded -or $tree.code.renameLoaded) { throw '啟動時不應載入改名模組' }
    if (!$editor.code.rename -or $tree.code.rename) { throw 'Shift+F6 應只在編輯區生效' }
    if (!$editor.code.usages -or $tree.code.usages) { throw 'Alt+F7 應只在編輯區生效' }
    if (!$editor.code.locations -or $tree.code.locations) { throw '用法、實作與型別宣告鍵位或適用範圍錯誤' }
    if (!$editor.code.declaration -or !$editor.code.history -or
        $tree.code.declaration -or !$tree.code.history) {
        throw '程式導覽預設鍵位或適用範圍錯誤'
    }
}
Test-LaunchCase '還原宣告的自訂快捷鍵並解除前進鍵' {
    $data = '{"version":1,"appearance":{"theme":"Islands Dark","scheme":"Darcula-Aery","font":"Consolas","size":10},"keymap":["個人",[["個人",[],[["GotoDeclaration","C-k C-b"],["Forward"]]]]]}'
    try {
        [IO.File]::WriteAllText($settings, $data)
        $view = Read-LaunchWindow $fromFile
        if (!$view.code.custom -or $view.diagnostic) { throw "程式導覽鍵位未還原 $($view.diagnostic)" }
    } finally {
        [IO.File]::Delete($settings)
    }
}
Test-LaunchCase '舊設定占用 Ctrl+B 時保留原檔與預設工作台' {
    $data = '{"version":1,"appearance":{"theme":"Islands Light","scheme":"Light","font":"Consolas","size":12},"keymap":["個人",[["個人",[],[["EditorDuplicate","C-b"]]]]]}'
    try {
        [IO.File]::WriteAllText($settings, $data)
        $before = [IO.File]::ReadAllBytes($settings)
        $view = Read-LaunchWindow $fromFile
        $bytes = [IO.File]::ReadAllBytes($settings)
        if (!$view.code.declaration -or !$view.code.history -or !$view.duplicate -or !$view.skip -or
            $view.appearance.theme -ne 'Islands Dark' -or ![Linq.Enumerable]::SequenceEqual($before, $bytes) -or
            $view.diagnostic -notmatch 'GotoDeclaration' -or $view.diagnostic -notmatch 'EditorDuplicate' -or
            $view.diagnostic -notmatch 'C-b') { throw "程式導覽衝突處理失敗 $($view.diagnostic)" }
    } finally {
        [IO.File]::Delete($settings)
    }
}
Test-LaunchCase '未曾保存時保留原始鍵位和設定入口' {
    $view = Read-LaunchWindow $fromFile
    if (!$view.settings -or !$view.duplicate -or [IO.File]::Exists($settings)) { throw '初始鍵位或入口錯誤' }
}
Test-LaunchCase '啟動時還原個人鍵位與外觀' {
    $data = '{"version":1,"appearance":{"theme":"Islands Light","scheme":"Light","font":"Consolas","size":12},"keymap":["個人",[["個人",[],[["EditorDuplicate","C-k C-d"]]]]]}'
    try {
        [IO.File]::WriteAllText($settings, $data)
        $view = Read-LaunchWindow $fromFile
        if (!$view.settings -or !$view.remap -or $view.duplicate -or $view.appearance.theme -ne 'Islands Light') {
            throw '未正確還原鍵位與外觀'
        }
    } finally {
        [IO.File]::Delete($settings)
    }
}
Test-LaunchCase '缺少 rg 時檔案與專案樹都能使用導覽快捷鍵' {
    foreach ($options in @(@{ args = $fromFile }, @{ args = @() })) {
        $view = Read-LaunchWindow $options.args
        if (!$view.navigation.defaults -or !$view.navigation.symbols -or $view.navigation.hasRg -or $view.diagnostic) {
            throw '無 rg 的預設導覽動作錯誤'
        }
    }
}
Test-LaunchCase '缺少 rg 時檔案與專案樹都能使用跨檔搜尋快捷鍵' {
    foreach ($options in @(@{ args = $fromFile }, @{ args = @() })) {
        $view = Read-LaunchWindow $options.args
        if (!$view.path.defaults -or !$view.navigation -or $view.navigation.hasRg -or $view.diagnostic) {
            throw '無 rg 的預設跨檔搜尋鍵位錯誤'
        }
    }
}
Test-LaunchCase '還原個人跨檔搜尋快捷鍵與解除綁定' {
    $template = '{"version":1,"appearance":{"theme":"Islands Dark","scheme":"Darcula-Aery","font":"Consolas","size":10},"keymap":["個人",[["個人",[],[["FindInPath"KEY]]]]]}'
    try {
        [IO.File]::WriteAllText($settings, $template.Replace('KEY', ',"C-k C-f"'))
        $mapped = Read-LaunchWindow $fromFile
        [IO.File]::WriteAllText($settings, $template.Replace('KEY', ''))
        $cleared = Read-LaunchWindow $fromFile
        if (!$mapped.path.custom -or $mapped.diagnostic -or !$cleared.path.unbound -or $cleared.diagnostic) {
            throw '跨檔搜尋改鍵或解除綁定未還原'
        }
    } finally {
        [IO.File]::Delete($settings)
    }
}

Test-LaunchCase '還原個人導覽快捷鍵與解除綁定' {
    $data = '{"version":1,"appearance":{"theme":"Islands Dark","scheme":"Darcula-Aery","font":"Consolas","size":10},"keymap":["個人",[["個人",[],[["GotoFile","C-k C-u"],["RecentFiles"],["GotoClass","C-k C-l"],["GotoSymbol"]]]]]}'
    try {
        [IO.File]::WriteAllText($settings, $data)
        $view = Read-LaunchWindow $fromFile
        if (!$view.navigation.custom -or $view.navigation.defaults -or $view.navigation.symbols -or $view.diagnostic) {
            throw '導覽鍵位未還原'
        }
    } finally {
        [IO.File]::Delete($settings)
    }
}
# 在指定工作階段核對工具窗操作，其他案例保留原先的觀察方式。
function Assert-LaunchFindWindow($View, [string]$Mapping) {
    $dock = $View.dock
    if (!$dock.$Mapping -or !$dock.hidden -or !$dock.button -or !$dock.opened -or
        !$View.navigation -or $View.navigation.hasRg -or $View.diagnostic) {
        throw "工具窗操作或鍵位錯誤 $Mapping $dock $($View.diagnostic)"
    }
}

Test-LaunchCase '缺少 rg 時編輯區仍可用 Alt+3 開啟 Find' {
    $script:checkFind = 'yes'
    try {
        $view = Read-LaunchWindow $fromFile
        Assert-SamePath $view.file $inputFile
        Assert-LaunchFindWindow $view 'defaults'
    } finally {
        $script:checkFind = $null
    }
}
Test-LaunchCase '缺少 rg 且停用外掛時 Project 仍可用 Alt+3 開啟 Find' {
    $script:checkFind = 'yes'
    try {
        $view = Read-LaunchWindow @('-NoPlugins')
        if (!$view.skip -or $view.mode -ne 'traceforge-workbench-project-mode') { throw "未停用外掛或未聚焦 Project $($view.mode)" }
        Assert-LaunchFindWindow $view 'defaults'
    } finally {
        $script:checkFind = $null
    }
}
Test-LaunchCase '還原個人 Find 工具窗快捷鍵與解除綁定' {
    $template = '{"version":1,"appearance":{"theme":"Islands Dark","scheme":"Darcula-Aery","font":"Consolas","size":10},"keymap":["個人",[["個人",[],[["ActivateFindToolWindow"KEY]]]]]}'
    $script:checkFind = 'yes'
    try {
        [IO.File]::WriteAllText($settings, $template.Replace('KEY', ',"C-k C-u"'))
        Assert-LaunchFindWindow (Read-LaunchWindow $fromFile) 'custom'
        [IO.File]::WriteAllText($settings, $template.Replace('KEY', ''))
        Assert-LaunchFindWindow (Read-LaunchWindow $fromFile) 'unbound'
    } finally {
        $script:checkFind = $null
        [IO.File]::Delete($settings)
    }
}

$navigationKeys = [ordered]@{ GotoClass='C-n'; GotoSymbol='C-M-S-n'; GotoFile='C-S-n'; GotoAction='C-S-a'; RecentFiles='C-e'; FindInPath='C-S-f'; ActivateFindToolWindow='M-3'; ActivateCommitToolWindow='M-0' }
foreach ($entry in $navigationKeys.GetEnumerator()) {
    Test-LaunchCase "舊設定占用 $($entry.Key) 鍵位時提示衝突並保留原檔" {
        $data = '{"version":1,"appearance":{"theme":"Islands Light","scheme":"Light","font":"Consolas","size":12},"keymap":["個人",[["個人",[],[["ShowSettings","KEY"]]]]]}'.Replace('KEY', $entry.Value)
        try {
            [IO.File]::WriteAllText($settings, $data)
            $view = Read-LaunchWindow $fromFile
            if (!$view.settings -or !$view.navigation.defaults -or !$view.skip -or $view.windows -ne 4 -or
                ($entry.Key -in 'GotoClass', 'GotoSymbol' -and !$view.navigation.symbols) -or
                ($entry.Key -eq 'FindInPath' -and !$view.path.defaults) -or
                ($entry.Key -eq 'ActivateFindToolWindow' -and !$view.dock.defaults) -or
                ($entry.Key -eq 'ActivateCommitToolWindow' -and !$view.git.default) -or
                $view.appearance.theme -ne 'Islands Dark' -or [IO.File]::ReadAllText($settings) -cne $data -or
                $view.diagnostic -notmatch $entry.Key -or $view.diagnostic -notmatch 'ShowSettings' -or
                $view.diagnostic -notmatch $entry.Value) { throw "導覽衝突處理失敗 $($view.diagnostic)" }
            Assert-SamePath $view.file $inputFile
        } finally {
            [IO.File]::Delete($settings)
        }
    }
}
foreach ($stage in '載入', '啟用') {
    Test-LaunchCase "跨檔搜尋${stage}失敗時顯示原因" {
        $module = Join-Path $temp 'lisp/traceforge-find-in-path.el'
        $source = [IO.File]::ReadAllText($module)
        $reason = "跨檔搜尋${stage}失敗"
        $fault = '(error "' + $reason + '")'
        if ($stage -eq '啟用') { $fault = '(defun traceforge-find-in-path-mode (_) ' + $fault + ')' }
        try {
            [IO.File]::AppendAllText($module, [Environment]::NewLine + $fault)
            $view = Read-LaunchWindow $fromFile
            if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch $reason -or $view.windows -ne 1) {
                throw "主視窗未顯示 $reason"
            }
        } finally {
            [IO.File]::WriteAllText($module, $source)
        }
    }
}

foreach ($stage in '載入', '啟用') {
    Test-LaunchCase "Find 工具窗${stage}失敗時顯示原因" {
        $module = Join-Path $temp 'lisp/traceforge-find-window.el'
        $source = [IO.File]::ReadAllText($module)
        $reason = "Find 工具窗${stage}失敗"
        $fault = '(error "' + $reason + '")'
        if ($stage -eq '啟用') { $fault = '(defun traceforge-find-window-mode (_) ' + $fault + ')' }
        try {
            [IO.File]::AppendAllText($module, [Environment]::NewLine + $fault)
            $view = Read-LaunchWindow $fromFile
            if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch $reason -or $view.windows -ne 1) {
                throw "主視窗未顯示 $reason"
            }
        } finally {
            [IO.File]::WriteAllText($module, $source)
        }
    }
}

Test-LaunchCase '文件符號載入失敗時顯示原因' {
    $module = Join-Path $temp 'lisp/traceforge-symbols.el'
    $source = [IO.File]::ReadAllText($module)
    try {
        [IO.File]::AppendAllText($module, [Environment]::NewLine + '(error "文件符號載入失敗")')
        $view = Read-LaunchWindow $fromFile
        if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch '文件符號載入失敗' -or $view.windows -ne 1) {
            throw "主視窗未顯示符號載入錯誤，視窗數 $($view.windows)，文字 $($view.text)"
        }
    } finally {
        [IO.File]::WriteAllText($module, $source)
    }
}
Test-LaunchCase '文字搜尋載入失敗時顯示原因' {
    $module = Join-Path $temp 'lisp/traceforge-text-search.el'
    $source = [IO.File]::ReadAllText($module)
    try {
        [IO.File]::AppendAllText($module, [Environment]::NewLine + '(error "文字搜尋載入失敗")')
        $view = Read-LaunchWindow $fromFile
        if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch '文字搜尋載入失敗' -or $view.windows -ne 1) {
            throw "主視窗未顯示文字搜尋載入錯誤，視窗數 $($view.windows)，文字 $($view.text)"
        }
    } finally {
        [IO.File]::WriteAllText($module, $source)
    }
}
Test-LaunchCase '共用彈窗載入失敗時顯示原因' {
    $module = Join-Path $temp 'lisp/traceforge-popup.el'
    $source = [IO.File]::ReadAllText($module)
    try {
        [IO.File]::AppendAllText($module, [Environment]::NewLine + '(error "共用彈窗載入失敗")')
        $view = Read-LaunchWindow $fromFile
        if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch '共用彈窗載入失敗' -or $view.windows -ne 1) {
            throw '主視窗未顯示共用彈窗載入錯誤'
        }
    } finally {
        [IO.File]::WriteAllText($module, $source)
    }
}
Test-LaunchCase '命中預覽載入失敗時顯示原因' {
    $module = Join-Path $temp 'lisp/traceforge-text-preview.el'
    $source = [IO.File]::ReadAllText($module)
    try {
        [IO.File]::AppendAllText($module, [Environment]::NewLine + '(error "命中預覽載入失敗")')
        $view = Read-LaunchWindow $fromFile
        if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch '命中預覽載入失敗' -or $view.windows -ne 1) {
            throw "主視窗未顯示命中預覽載入錯誤，視窗數 $($view.windows)，文字 $($view.text)"
        }
    } finally {
        [IO.File]::WriteAllText($module, $source)
    }
}
Test-LaunchCase '全域導覽啟用失敗時顯示原因' {
    $module = Join-Path $temp 'lisp/traceforge-search.el'
    $source = [IO.File]::ReadAllText($module)
    try {
        [IO.File]::AppendAllText($module, [Environment]::NewLine + '(defun traceforge-search-mode (_) (error "導覽啟用失敗"))')
        $view = Read-LaunchWindow $fromFile
        if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch '導覽啟用失敗' -or $view.windows -ne 1) {
            throw '主視窗未顯示導覽啟用錯誤'
        }
    } finally {
        [IO.File]::WriteAllText($module, $source)
    }
}

Test-LaunchCase '啟動時套用自訂的下一筆尋找鍵位' {
    $data = '{"version":1,"appearance":{"theme":"Islands Dark","scheme":"Darcula-Aery","font":"Consolas","size":10},"keymap":["個人",[["個人",[],[["FindNext","C-k C-n"]]]]]}'
    try {
        [IO.File]::WriteAllText($settings, $data)
        $view = Read-LaunchWindow $fromFile
        if (!$view.find -or !$view.customNext -or $view.next -or $view.diagnostic) { throw '尋找改鍵未生效' }
    } finally {
        [IO.File]::Delete($settings)
    }
}
Test-LaunchCase '舊設定占用尋找鍵時保留原檔並提示衝突' {
    $data = '{"version":1,"appearance":{"theme":"Islands Light","scheme":"Light","font":"Consolas","size":12},"keymap":["個人",[["個人",[],[["EditorDuplicate","C-f"]]]]]}'
    try {
        [IO.File]::WriteAllText($settings, $data)
        $view = Read-LaunchWindow $fromFile
        if (!$view.find -or !$view.duplicate -or !$view.skip -or $view.windows -ne 4 -or
            $view.appearance.theme -ne 'Islands Dark' -or [IO.File]::ReadAllText($settings) -cne $data -or
            $view.diagnostic -notmatch 'Find' -or $view.diagnostic -notmatch 'EditorDuplicate' -or
            $view.diagnostic -notmatch 'C-f') { throw "尋找衝突處理失敗 $($view.diagnostic)" }
        Assert-SamePath $view.file $inputFile
    } finally {
        [IO.File]::Delete($settings)
    }
}
Test-LaunchCase '與工作台動作衝突時拒絕整份設定' {
    $data = '{"version":1,"appearance":{"theme":"Islands Light","scheme":"Light","font":"Consolas","size":12},"keymap":["個人",[["個人",[],[["ShowSettings","M-1"]]]]]}'
    try {
        [IO.File]::WriteAllText($settings, $data)
        $view = Read-LaunchWindow $fromFile
        if (!$view.settings -or $view.diagnostic -notmatch 'ActivateProjectToolWindow' -or
            $view.appearance.theme -ne 'Islands Dark' -or $view.windows -ne 4) { throw '未保留預設工作台' }
    } finally {
        [IO.File]::Delete($settings)
    }
}
Test-LaunchCase '損壞設定仍保留工作台及原始檔案' {
    try {
        [IO.File]::WriteAllText($settings, '{broken')
        $view = Read-LaunchWindow $fromFile
        if (!$view.settings -or !$view.diagnostic -or !$view.duplicate -or $view.windows -ne 4 -or
            [IO.File]::ReadAllText($settings) -ne '{broken') { throw '缺少設定診斷或原工作台' }
        Assert-SamePath $view.file $inputFile
    } finally {
        [IO.File]::Delete($settings)
    }
}
# 將信任記錄綁定測試套件的原始內容，驗證載入流程及復原入口。
function New-LaunchPlugin([string]$Name, [string]$Body) {
    $dir = [IO.Directory]::CreateDirectory("$local/TraceForge/plugins").FullName
    $path = Join-Path $dir "$Name.el"
    [IO.File]::WriteAllText($path, ";;; $Name.el --- Test`n;; Version: 1.0`n;;; Code:`n$Body`n;;; $Name.el ends here`n")
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
}

$badDigest = New-LaunchPlugin 'broken' '(setq tf-attempted t) (select-window (split-window-below)) (error "測試錯誤")'
$goodDigest = New-LaunchPlugin 'sample' @'
(setq tf-ran t)
(select-window (split-window-below))
(defun tf-sample () (interactive))
(traceforge-plugins-register
 '(:actions (("Sample" tf-sample (:keys ("C-k C-h"))))
   :tools (("Sample Tool" right "Sample"))
   :fields (("title" string "Default"))))
'@
$enabled = @(
    @('broken', $badDigest, @()),
    @('sample', $goodDigest, @(,@('title','測試偏好')))
)
$data = @{
    version=2
    appearance=@{theme='Islands Dark'; scheme='Darcula-Aery'; font='Consolas'; size=10}
    keymap=@('IntelliJ (Windows)', @())
    plugins=$enabled
}
$expected = ConvertTo-Json -InputObject $enabled -Depth 10 -Compress
[IO.File]::WriteAllText($settings, ($data | ConvertTo-Json -Depth 10 -Compress))
Test-LaunchCase '載入外掛時保留檔案、工具窗與原始焦點' {
    $view = Read-LaunchWindow $fromFile
    Assert-SamePath $view.file $inputFile
    if (!$view.ran -or !$view.attempted -or !$view.tool -or !$view.sample -or $view.windows -ne 4) {
        throw "載入失敗或工作區變動 $($view.text) $($view.diagnostic)"
    }
    if ($view.message -notmatch 'broken' -or $view.message -notmatch '測試錯誤') {
        throw "未提示外掛失敗原因 $($view.message)"
    }
}
Test-LaunchCase '外掛載入後仍聚焦專案樹' {
    $view = Read-LaunchWindow @()
    if (!$view.ran -or !$view.attempted -or !$view.tool -or $view.mode -ne 'traceforge-workbench-project-mode' -or
        $view.windows -ne 4) { throw '未執行外掛或改變初始布局' }
}
Test-LaunchCase '略過外掛並保存設定，啟用項目和欄位不變' {
    $script:applyInProbe = 'yes'
    try {
        $earlier = [datetime]::UtcNow.AddDays(-1)
        [IO.File]::SetLastWriteTimeUtc($settings, $earlier)
        $view = Read-LaunchWindow ($fromFile + '-NoPlugins')
        if ([IO.File]::GetLastWriteTimeUtc($settings) -le $earlier) { throw '未寫入設定' }
        Assert-SamePath $view.file $inputFile
        if (!$view.skip -or $view.attempted -or $view.ran -or $view.tool -or $view.sample -or
            !$view.settings -or $view.windows -ne 4) { throw '未略過外掛或無法操作設定' }
        $saved = [IO.File]::ReadAllText($settings) | ConvertFrom-Json
        if ((ConvertTo-Json -InputObject $saved.plugins -Depth 10 -Compress) -cne $expected) {
            throw '啟用記錄或偏好已變更'
        }
    } finally {
        $script:applyInProbe = 'no'
    }
}
[IO.File]::Delete($settings)
# 測試未知、繼承與例外狀態，每次驗證後恢復原本的安全預覽。
$trustFile = Join-Path $local 'TraceForge/trust.json'
$child = [IO.Directory]::CreateDirectory("$workspace/子專案").FullName
[IO.File]::WriteAllText("$child/$inputName", '只供驗證')

foreach ($tree in @($false, $true)) {
    Test-LaunchCase "尚無選擇時只詢問一次，回到原窗格，專案樹 $tree" {
        $before = Get-LaunchProjectSnapshot $workspace
        $script:trustCase = 'answer'
        try {
            [IO.File]::Delete($trustFile)
            $options = @('-Project', $child, '-NoPlugins')
            if (!$tree) { $options += $fromFile }
            $view = Read-LaunchWindow $options
            Assert-TrustAnswer $view $child -Tree:$tree
            if (!$view.skip -or $view.trust.body -notlike '*Trust all projects*' -or $view.local) {
                throw '詢問前的信任範圍或外掛狀態錯誤'
            }
            if ($tree) {
                if ($view.mode -ne 'traceforge-workbench-project-mode') { throw '焦點未返回 Project' }
            } else { Assert-SamePath $view.file (Join-Path $child $inputName) }
            if ((Get-LaunchProjectSnapshot $workspace) -cne $before) { throw '專案被修改' }
        } finally {
            $script:trustCase = $null
            Set-LaunchChoice $workspace 'preview'
        }
    }
}

foreach ($dir in @($workspace,$child)) {
    foreach ($choice in @('trusted','preview')) {
        Test-LaunchCase "沿用 $choice 不開窗，來源 $([IO.Path]::GetFileName($dir))" {
            try {
                Set-LaunchChoice $dir $choice
                $hash = (Get-FileHash -LiteralPath $trustFile).Hash
                $view = Read-LaunchWindow (@('-Project',$child) + $fromFile)
                Assert-TrustReady $view $choice
                if ($view.trust.body -or (Get-FileHash -LiteralPath $trustFile).Hash -ne $hash) {
                    throw '再次詢問或改寫選擇'
                }
                Assert-SamePath $view.file (Join-Path $child $inputName)
            } finally { Set-LaunchChoice $workspace 'preview' }
        }
    }
}
Test-LaunchCase '損壞的信任記錄保留原檔，顯示錯誤且不詢問' {
    try {
        [IO.File]::WriteAllText($trustFile,'[bad')
        $view = Read-LaunchWindow $fromFile
        Assert-TrustReady $view 'preview'
        if ($view.trust.body -or $view.trust.banner -notlike '*could not be read*' -or
            [IO.File]::ReadAllText($trustFile) -cne '[bad') { throw '未保留記錄或缺少原因' }
    } finally { Set-LaunchChoice $workspace 'preview' }
}
Test-LaunchCase '家目錄只顯示安全預覽，不詢問也不提供信任入口' {
    $hash = (Get-FileHash -LiteralPath $trustFile).Hash
    $view = Read-LaunchWindow @('-Project',$temp,'-File',$inputFile)
    Assert-SamePath $view.root $temp
    Assert-SamePath $view.file $inputFile
    Assert-TrustReady $view ''
    if ((Get-FileHash -LiteralPath $trustFile).Hash -ne $hash) { throw '不應改寫信任記錄' }
    if ($view.trust.body -or $view.trust.banner -like '*Trust project…*') { throw '家目錄不應可信任' }
}

foreach ($kind in 'custom','invalid','error','quit') {
    Test-LaunchCase "首次詢問、設定與外掛診斷 $kind" {
        $script:trustCase = $kind -in 'error','quit' ? $kind : 'answer'
        try {
            [IO.File]::Delete($trustFile)
            $prefs = $data.Clone()
            $prefs.appearance = @{theme='Islands Light'; scheme='Light'; font='Consolas'; size=10}
            $keys = @(,@('ShowTrustProjectDialog', 'C-k C-t'))
            $prefs.keymap = @('首次', @(,@('首次', @(), $keys)))
            $json = $kind -eq 'invalid' ? '[bad' : ($prefs | ConvertTo-Json -Depth 10 -Compress)
            [IO.File]::WriteAllText($settings,$json)
            $view = Read-LaunchWindow $fromFile
            Assert-SamePath $view.file $inputFile
            if ($script:trustCase -eq 'answer') {
                Assert-TrustAnswer $view $workspace
                if ($view.trust.body -like '*Trust all projects*') { throw '上層為家目錄' }
            } else {
                Assert-TrustReady $view ''
                $reported = $kind -eq 'error' ? $view.trust.failure : $view.trust.stopped
                if (!$reported -or [IO.File]::Exists($trustFile)) {
                    throw "顯示失敗時未保留原因或寫入選擇 $($view.trust)"
                }
            }
            if ($kind -eq 'invalid') {
                if (!$view.diagnostic -or !$view.skip) { throw '損壞設定缺少診斷' }
            } elseif (!$view.trust.custom -or $view.appearance.theme -ne 'Islands Light' -or
                !$view.ran -or !$view.trust.diagnostics -or $view.diagnostic) {
                throw "未載入鍵位、外觀、外掛或缺少外掛診斷 $($view.trust)"
            }
        } finally {
            $script:trustCase = $null
            [IO.File]::Delete($settings)
            Set-LaunchChoice $workspace 'preview'
        }
    }
}

foreach ($step in 'trust','trust-ui','enable') {
    Test-LaunchCase "信任模組失敗時停止初始化並保留原因 $step" {
        $name = $step -eq 'trust' ? 'trust' : 'trust-ui'
        $module = Join-Path $temp "lisp/traceforge-$name.el"
        $source = [IO.File]::ReadAllText($module)
        try {
            $fault = '(error "信任測試失敗")'
            if ($step -eq 'enable') { $fault = '(defun traceforge-trust-ui-mode (_) ' + $fault + ')' }
            [IO.File]::AppendAllText($module, [Environment]::NewLine + $fault)
            $view = Read-LaunchWindow $fromFile
            if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch '信任測試失敗' -or
                $view.windows -ne 1 -or $view.trust.count -ne 0 -or $view.trust.action -or
                $view.trust.active -or !$view.trust.free) { throw "未顯示錯誤或未清理 $($view.text)" }
        } finally {
            [IO.File]::WriteAllText($module,$source)
        }
    }
}

Test-LaunchCase '工作台建立到一半失敗時在主視窗顯示原因' {
    $module = Join-Path $temp 'lisp/traceforge-workbench.el'
    $source = [IO.File]::ReadAllText($module)
    try {
        $fail = '(defun traceforge-workbench-start (&rest _) (select-window (split-window-right)) (error "版面失敗"))'
        [IO.File]::AppendAllText($module, [Environment]::NewLine + $fail)
        $view = Read-LaunchWindow $fromFile
        if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch '版面失敗' -or $view.windows -ne 1) {
            throw '未在主視窗顯示工作台錯誤'
        }
    } finally {
        [IO.File]::WriteAllText($module, $source)
    }
}
Test-LaunchCase '啟動中斷時略過停用詢問並移除已登記的檢查' {
    $module = Join-Path $temp 'lisp/traceforge-find.el'
    $source = [IO.File]::ReadAllText($module)
    try {
        $fail = @'
(defvar traceforge-test-rollback nil)
(defun traceforge-test-veto ()
  (setq traceforge-test-rollback 'asked)
  nil)
(defun traceforge-test-cleanup ()
  (when (eq traceforge-test-rollback 'ready)
    (setq traceforge-test-rollback 'cleaned))
  ;; 區域值為 nil 時，remove-hook 會改動區域值。從沒有區域綁定的緩衝區移除全域檢查。
  (with-temp-buffer
    (remove-hook 'traceforge-workbench-stop-query-functions #'traceforge-test-veto)))
(defun traceforge-find-mode (_)
  (setq traceforge-test-rollback 'ready)
  (add-hook 'traceforge-workbench-stop-query-functions #'traceforge-test-veto)
  (add-hook 'traceforge-workbench-stop-hook #'traceforge-test-cleanup)
  (setq-local traceforge-workbench-stop-query-functions nil)
  (error "測試啟動撤回"))
'@
        [IO.File]::AppendAllText($module, [Environment]::NewLine + $fail)
        $view = Read-LaunchWindow $fromFile
        if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch '測試啟動撤回' -or
            $view.windows -ne 1 -or !$view.rolledBack) {
            throw "工作台未正確撤回 $($view.text)"
        }
    } finally {
        [IO.File]::WriteAllText($module, $source)
    }
}
Test-LaunchCase '檔內尋找啟用失敗時顯示原因' {
    $module = Join-Path $temp 'lisp/traceforge-find.el'
    $source = [IO.File]::ReadAllText($module)
    try {
        [IO.File]::AppendAllText($module, [Environment]::NewLine + '(defun traceforge-find-mode (_) (error "尋找啟用失敗"))')
        $view = Read-LaunchWindow $fromFile
        if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch '尋找啟用失敗' -or $view.windows -ne 1) {
            throw '主視窗未顯示尋找啟用錯誤'
        }
    } finally {
        [IO.File]::WriteAllText($module, $source)
    }
}
Test-LaunchCase '文字編輯模組失敗時顯示原因' {
    $module = Join-Path $temp 'lisp/traceforge-editing.el'
    $source = [IO.File]::ReadAllText($module)
    try {
        [IO.File]::WriteAllText($module, '(error "編輯測試失敗")')
        $view = Read-LaunchWindow $fromFile
        if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch '編輯測試失敗') { throw $view.text }
    } finally {
        [IO.File]::WriteAllText($module, $source)
    }
}
Test-LaunchCase '外觀模組失敗時顯示原因' {
    $module = Join-Path $temp 'lisp/traceforge-appearance.el'
    $source = [IO.File]::ReadAllText($module)
    try {
        [IO.File]::WriteAllText($module, '(error "外觀測試失敗")')
        $view = Read-LaunchWindow $fromFile
        if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch '外觀測試失敗') { throw $view.text }
    } finally {
        [IO.File]::WriteAllText($module, $source)
    }
}

# 核對獨立模組清單與載入順序。不可從受測啟動器取得預期的檔名。
$coreNames = @('appearance','actions','editing','plugins','workbench','popup','trust','go','settings','find','symbols',
               'text-search','search','text-preview','find-window','trust-ui','find-in-path','lsp',
               'lsp-query','navigation','locations','usages','code','maven','terminal','run')
$sourceDir = Join-Path $temp 'lisp'
$firstCore = Join-Path $sourceDir 'traceforge-appearance.el'
$lastCore = Join-Path $sourceDir 'traceforge-run.el'

# 每一個案例都有獨立的資料目錄，避免沿用其他案例的快取。
function Test-LaunchCache([string]$Name, [scriptblock]$Body) {
    $local = Join-Path $temp ('快取 [A] ' + [IO.Path]::GetRandomFileName())
    Set-LaunchChoice $workspace 'preview'
    $cache = Join-Path $local 'TraceForge/cache/byte-code'
    Test-LaunchCase $Name $Body
}

# 回傳唯一的載入目錄。逐一核對來源與抽查的執行形式。
function Assert-LaunchCore($View, [bool]$Compiled) {
    Assert-SamePath $View.file $inputFile
    $core = $View.core
    $expected = $Compiled ? $coreNames.Count : 0
    if ($core.files.Count -ne $coreNames.Count -or $core.compiled -ne $expected -or $core.excerpt -ne 'hello') {
        throw "模組數 $($core.files.Count)，已編譯 $($core.compiled)，摘要 $($core.excerpt)，$($core.log)"
    }
    $dir = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($core.files[0]))
    $suffix = $Compiled ? '.elc' : '.el'
    for ($i = 0; $i -lt $coreNames.Count; $i++) {
        Assert-SamePath $core.files[$i] (Join-Path $dir "traceforge-$($coreNames[$i])$suffix")
    }
    if ($Compiled) {
        Assert-SamePath ([IO.Path]::GetDirectoryName($dir)) $cache
        if ([IO.Path]::GetFileName($dir) -cnotmatch '^[a-f0-9]{64}$') { throw "非正式快取 $dir" }
    } else {
        Assert-SamePath $dir $sourceDir
        if ($core.log -notmatch '快取.*原始碼') { throw "缺少退回原始碼診斷 $($core.log)" }
    }
    return $dir
}

# 核對競爭、逾時或中斷之後的目錄數與暫存清理。
function Assert-CacheCount([int]$Expected) {
    $items = @(Get-ChildItem -LiteralPath $cache -Force)
    if ($items.Count -ne $Expected -or ($items | Where-Object Name -CNotMatch '^[a-f0-9]{64}$')) {
        throw "快取項目錯誤 $($items.Name)"
    }
}

# 把固定版本的真套件複製到單一案例的隔離目錄。
function Copy-LaunchGoMode {
    $source = Join-Path $env:LOCALAPPDATA 'TraceForge/packages/go-mode-1.6.0'
    Assert-GoModeFiles $source
    $destination = Join-Path $local 'TraceForge/packages/go-mode-1.6.0'
    [void][IO.Directory]::CreateDirectory($destination)
    foreach ($name in 'go-mode.el','go-mode-autoloads.el','go-mode-pkg.el','go-mode.elc') {
        Copy-Item -LiteralPath "$source/$name" -Destination $destination
    }
    return $destination
}

# 使用測試專用檔名，探針會在同一工作階段再開第二份 Go 程式。
$goFile = Join-Path $workspace 'tf-first.go'
$goText = "package main`nfunc main() {}`n"
[IO.File]::WriteAllText($goFile, $goText)
[IO.File]::WriteAllText("$workspace/tf-second.go", $goText)
[IO.File]::WriteAllText("$workspace/go.mod", "module demo.invalid/test`n")
$javaFile = Join-Path $workspace 'Main.java'
[IO.File]::WriteAllText($javaFile, "class Main {}`n")
$pythonFile = Join-Path $workspace 'demo.py'
[IO.File]::WriteAllText($pythonFile, "pass`n")

# 只在新案例延後收集狀態，讓真正的計時器與腳本有機會執行。
function Read-LaunchLsp([string]$Case, [string[]]$Options = @('-File', $goFile)) {
    $script:lspCase = $Case
    try {
        return Read-LaunchWindow $Options
    } finally {
        $script:lspCase = $null
    }
}

# 核對初始檔案、啟用選擇和不受服務影響的編輯功能。
function Assert-LaunchLsp($View, [string]$Choice, [switch]$Off) {
    Assert-TrustReady $View $Choice
    Assert-SamePath $View.file $goFile
    $state = $View.lsp
    $flag = $Off ? '1' : '0'
    if (!$state.mode -or $state.disabled -cne $flag -or [bool]$state.auto -eq $Off.IsPresent -or
        !$View.duplicate -or !$View.save -or !$View.find -or $View.text -cne $goText) {
        throw "語言服務啟用或編輯器狀態錯誤 $state $($View.core.log)"
    }
    Assert-SamePath $state.script (Join-Path $suite 'check-go-workspace.ps1')
    Assert-SamePath $state.source $sourceDir
}

# 只有允許自動連線且有候選分頁時才可載入 Eglot。
function Assert-LaunchPassive($View) {
    $state = $View.lsp
    if ($state.eglot -or $state.server -or $state.workspace -or $state.checks.Count -or $state.problem) {
        throw "不應載入或檢查服務 $state"
    }
}

# 所有測試一律將 gopls 指向不存在的外部檔案。
function Assert-LaunchMissing($View) {
    Assert-LaunchLsp $View 'trusted'
    $state = $View.lsp
    if (!$state.eglot -or $state.problem -notlike '*gopls.exe*找不到工具*TRACEFORGE_GOPLS*' -or
        $state.checks.Count -ne 1 -or $View.mode -ne 'go-mode') {
        throw "未如預期拒絕不存在的 gopls $state $($View.core.log)"
    }
    Assert-SamePath $state.checks[0] (Join-Path $suite 'check-go-workspace.ps1')
    Assert-SamePath $state.workspace (Join-Path $sourceDir 'traceforge-go-workspace.el')
    Assert-SamePath $state.server (Join-Path $sourceDir 'traceforge-go-lsp.el')
}

Test-LaunchCache '停用自動連線時 Ctrl+B 提示原因且可繼續輸入' {
    $null = Copy-LaunchGoMode
    Set-LaunchChoice $workspace 'trusted'
    $view = Read-LaunchLsp 'code-off' @('-NoLsp','-File',$goFile)
    Assert-LaunchLsp $view 'trusted' -Off
    Assert-LaunchPassive $view
    if (!$view.positionOff) { throw '用法、實作、型別宣告或錯誤導覽未提示自動連線已停用' }
    if (!$view.code.declaration -or $view.codeOff -cne '語言服務自動啟動已停用') {
        throw "Ctrl+B 提示或編輯狀態錯誤 $($view.codeOff)"
    }
}

Test-LaunchCache '未信任時只進入安全預覽，不查詢 Go 服務' {
    $null = Copy-LaunchGoMode
    $view = Read-LaunchLsp 'passive'
    Assert-LaunchLsp $view 'preview'
    Assert-LaunchPassive $view
}

Test-LaunchCache '沒有 Go 模式時已信任的文件仍可閱讀，不載入服務' {
    Set-LaunchChoice $workspace 'trusted'
    $view = Read-LaunchLsp 'passive'
    Assert-LaunchLsp $view 'trusted'
    Assert-LaunchPassive $view
    if ($view.mode -eq 'go-mode') { throw '意外載入 Go 模式' }
}

Test-LaunchCache '已信任的文字檔不載入 Go 服務' {
    $null = Copy-LaunchGoMode
    Set-LaunchChoice $workspace 'trusted'
    $view = Read-LaunchLsp 'passive' $fromFile
    Assert-TrustReady $view 'trusted'
    Assert-LaunchPassive $view
    if (!$view.lsp.mode -or !$view.lsp.auto) { throw '未啟用協調器' }
}

Test-LaunchCache '首次詢問未作選擇之前不載入語言服務' {
    $null = Copy-LaunchGoMode
    Set-LaunchChoice "$workspace-old" 'preview'
    $view = Read-LaunchLsp 'pending'
    if (!$view.lsp.mode -or !$view.trust.intercepted -or $view.trust.body -notlike '*Trust and Open Project*') {
        throw "沒有在首次詢問期間驗證 $($view.trust)"
    }
    Assert-LaunchPassive $view
}

Test-LaunchCache '首次詢問選擇預覽後不查詢 Go 服務' {
    $null = Copy-LaunchGoMode
    Set-LaunchChoice "$workspace-old" 'preview'
    $view = Read-LaunchLsp 'preview'
    Assert-LaunchLsp $view 'preview'
    Assert-LaunchPassive $view
    if (!$view.lsp.answered) { throw '未在首次詢問選擇預覽' }
}

Test-LaunchCache '首次詢問選擇信任後查詢一次並保留編輯' {
    $null = Copy-LaunchGoMode
    Set-LaunchChoice "$workspace-old" 'preview'
    $view = Read-LaunchLsp 'accept'
    Assert-LaunchMissing $view
    if (!$view.lsp.answered) { throw '未在首次詢問選擇信任' }
}

# Java 採用延後載入，其他語言、未信任或停用時不應有載入或行程。
function Assert-NoJavaService($State) {
    if ($State.javaProcess -or $State.javaChecks.Count -or $State.javaServer -or $State.javaWorkspace -or $State.javaSource) {
        throw "不應載入或啟動 Java 服務 $State"
    }
}

Test-LaunchCache 'Maven 安全預覽保留預設鍵並提示先信任，不載入 Java' {
    $view = Read-LaunchLsp 'maven-off' @('-File',$javaFile)
    Assert-TrustReady $view 'preview'
    Assert-LaunchPassive $view
    Assert-NoJavaService $view.lsp
    if (!$view.maven.commands -or !$view.maven.defaults -or $view.maven.reason -notlike '*信任*') {
        throw "預覽時 Maven 入口或提示不符 $($view.maven)"
    }
}

Test-LaunchCache 'Maven 停用語言服務並略過外掛時保留預設鍵及提示' {
    Set-LaunchChoice $workspace 'trusted'
    $view = Read-LaunchLsp 'maven-off' @('-NoLsp','-NoPlugins','-File',$javaFile)
    Assert-TrustReady $view 'trusted'
    Assert-LaunchPassive $view
    Assert-NoJavaService $view.lsp
    if (!$view.skip -or $view.lsp.auto -or !$view.maven.commands -or !$view.maven.defaults -or
        $view.maven.reason -notlike '*語言服務*') { throw "停用時 Maven 入口或提示不符 $($view.maven)" }
}

# 個人鍵位由啟動器還原，收集結果前不在測試行程內修改。
function Read-LaunchMaven([string]$Binding) {
    $template = '{"version":1,"appearance":{"theme":"Islands Dark","scheme":"Darcula-Aery","font":"Consolas","size":10},"keymap":["個人",[["個人",[],[["ExternalSystem.ProjectRefreshAction"KEY]]]]]}'
    [IO.File]::WriteAllText("$local/TraceForge/settings.json", $template.Replace('KEY', $Binding))
    return Read-LaunchWindow $fromFile
}

Test-LaunchCache '還原個人 Maven 同步快捷鍵' {
    $view = Read-LaunchMaven ',"C-k C-o"'
    if (!$view.maven.custom -or $view.diagnostic) { throw "未還原 Maven 個人鍵位 $($view.diagnostic)" }
}

Test-LaunchCache '還原 Maven 同步解除綁定' {
    $view = Read-LaunchMaven ''
    if (!$view.maven.unbound -or $view.diagnostic) { throw "未解除 Maven 預設鍵 $($view.diagnostic)" }
}

Test-LaunchCache 'Java 未信任時設定腳本位置但不載入服務' {
    $view = Read-LaunchLsp 'passive' @('-File',$javaFile)
    Assert-LaunchPassive $view
    Assert-NoJavaService $view.lsp
    if ($view.mode -ne 'java-mode' -or !$view.save) { throw '未保留 Java 編輯' }
    Assert-SamePath $view.lsp.javaScript (Join-Path $suite 'check-java-workspace.ps1')
}

Test-LaunchCache 'Java 使用 NoLsp 時保留編輯和腳本設定' {
    Set-LaunchChoice $workspace 'trusted'
    $view = Read-LaunchLsp 'passive' @('-NoLsp','-File',$javaFile)
    Assert-LaunchPassive $view
    Assert-NoJavaService $view.lsp
    if ($view.mode -ne 'java-mode' -or !$view.save -or $view.lsp.auto) { throw '停用選項未生效' }
    Assert-SamePath $view.lsp.javaScript (Join-Path $suite 'check-java-workspace.ps1')
}

Test-LaunchCache 'Java 只載入專屬模組與共用模組，沒有安裝服務時保留編輯' {
    Set-LaunchChoice $workspace 'trusted'
    $view = Read-LaunchLsp 'java' @('-NoPlugins','-File',$javaFile)
    $state = $view.lsp
    if ($view.mode -ne 'java-mode' -or !$view.save -or !$state.eglot -or $state.checks.Count -or
        $state.workspace -or $state.server -or $state.node -or $state.pythonChecks.Count -or
        $state.pythonServer -or $state.pythonWorkspace -or $state.javaChecks.Count -ne 1 -or
        $state.javaProcess -or $state.javaProblem -notlike '*install-jdtls.ps1*' -or
        $view.core.files.Count -ne $coreNames.Count -or $view.core.compiled -ne $coreNames.Count) {
        throw "Java 自動檢查狀態錯誤 $state"
    }
    Assert-SamePath $state.javaChecks[0] (Join-Path $suite 'check-java-workspace.ps1')
    Assert-SamePath $state.javaServer (Join-Path $sourceDir 'traceforge-java-lsp.el')
    Assert-SamePath $state.javaWorkspace (Join-Path $sourceDir 'traceforge-java-workspace.el')
    Assert-SamePath $state.javaSource (Join-Path $sourceDir 'traceforge-java-source.el')
}

Test-LaunchCache '只開 Go 時不載入 Python 服務或啟動 Node' {
    $null = Copy-LaunchGoMode
    Set-LaunchChoice $workspace 'trusted'
    $view = Read-LaunchLsp 'check'
    Assert-LaunchMissing $view
    $state = $view.lsp
    Assert-NoJavaService $state
    if ($state.pythonServer -or $state.pythonWorkspace -or $state.pythonChecks.Count -or $state.node) {
        throw "開啟 Go 觸發 Python $state"
    }
}

Test-LaunchCache 'Python 未信任時保留編輯，設定腳本位置但不載入服務' {
    $view = Read-LaunchLsp 'passive' @('-File',$pythonFile)
    $state = $view.lsp
    Assert-LaunchPassive $view
    if ($view.mode -ne 'python-mode' -or !$view.save -or $state.pythonServer -or
        $state.pythonWorkspace -or $state.pythonChecks.Count -or $state.node) {
        throw "Python 安全模式狀態錯誤 $state"
    }
    Assert-SamePath $state.pythonScript (Join-Path $suite 'check-python-workspace.ps1')
}

Test-LaunchCache '載入 Python 及檢查腳本，不載入 Go 服務或增加核心快取' {
    Set-LaunchChoice $workspace 'trusted'
    $view = Read-LaunchLsp 'python' @('-NoPlugins','-File',$pythonFile)
    $state = $view.lsp
    if ($view.mode -ne 'python-mode' -or !$state.eglot -or $state.checks.Count -or
        $state.workspace -or $state.server -or $state.node -or $state.pythonChecks.Count -ne 1 -or
        $state.pythonProblem -notlike '*TRACEFORGE_NODE*' -or $view.core.files.Count -ne $coreNames.Count -or
        $view.core.compiled -ne $coreNames.Count) { throw "Python 自動檢查狀態錯誤 $state" }
    Assert-NoJavaService $state
    Assert-SamePath $state.pythonChecks[0] (Join-Path $suite 'check-python-workspace.ps1')
    Assert-SamePath $state.pythonServer (Join-Path $sourceDir 'traceforge-python-lsp.el')
    Assert-SamePath $state.pythonWorkspace (Join-Path $sourceDir 'traceforge-python-workspace.el')
}

Test-LaunchCache 'NoLsp 只略過本次，下一次啟動忽略父行程的停用值' {
    $null = Copy-LaunchGoMode
    Set-LaunchChoice $workspace 'trusted'
    $offView = Read-LaunchLsp 'passive' @('-NoLsp','-File',$goFile)
    Assert-LaunchLsp $offView 'trusted' -Off
    Assert-LaunchPassive $offView
    if ($offView.mode -ne 'go-mode') { throw '未保留 Go 編輯' }
    $view = Read-LaunchLsp 'check'
    Assert-LaunchMissing $view
    if ($view.core.compiled -ne $coreNames.Count -or $view.core.files.Count -ne $coreNames.Count) {
        throw "未依預期使用核心快取 $($view.core.files)"
    }
}

Test-LaunchCache 'NoPlugins 不略過已信任的 Go 語言服務' {
    $null = Copy-LaunchGoMode
    Set-LaunchChoice $workspace 'trusted'
    $view = Read-LaunchLsp 'check' @('-NoPlugins','-File',$goFile)
    Assert-LaunchMissing $view
    if (!$view.skip) { throw 'NoPlugins 未生效' }
}

Test-LaunchCache '設定檔損壞時沿用獨立的信任選擇' {
    $null = Copy-LaunchGoMode
    Set-LaunchChoice $workspace 'trusted'
    [IO.File]::WriteAllText("$local/TraceForge/settings.json", '{')
    $view = Read-LaunchLsp 'check'
    Assert-LaunchMissing $view
    if (!$view.diagnostic) { throw '未發現設定檔損壞' }
}

Test-LaunchCache '快取無法建立時以原始碼載入協調器並檢查服務' {
    $null = Copy-LaunchGoMode
    Set-LaunchChoice $workspace 'trusted'
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($cache))
    [IO.File]::WriteAllText($cache, '原有檔案')
    $view = Read-LaunchLsp 'check'
    Assert-LaunchMissing $view
    if ($view.core.compiled -ne 0 -or $view.core.files.Count -ne $coreNames.Count) {
        throw "未改用核心原始碼 $($view.core.files)"
    }
}

Test-LaunchCache '啟用自動連線失敗只提示原因，其他啟動流程不受影響' {
    $null = Copy-LaunchGoMode
    Set-LaunchChoice $workspace 'trusted'
    $view = Read-LaunchLsp 'enable-error'
    Assert-TrustReady $view 'trusted'
    Assert-LaunchPassive $view
    if ($view.core.log -notlike '*啟用語言服務測試失敗*' -or !$view.save -or $view.text -cne $goText) {
        throw "未顯示啟用錯誤或工作台受阻 $($view.core.log)"
    }
}

Test-LaunchCache '延後載入的 Go 模組損壞時仍可編輯且只提示一次' {
    $null = Copy-LaunchGoMode
    Set-LaunchChoice $workspace 'trusted'
    $module = Join-Path $sourceDir 'traceforge-go-lsp.el'
    $source = [IO.File]::ReadAllText($module)
    try {
        [IO.File]::WriteAllText($module, ";;; -*- lexical-binding: t; -*-`n" + '(error "服務模組載入測試失敗")')
        $view = Read-LaunchLsp 'broken'
        Assert-LaunchLsp $view 'trusted'
        if ([regex]::Matches($view.core.log, '服務模組載入測試失敗').Count -ne 1 -or $view.lsp.checks.Count) {
            throw "載入失敗未正確降級 $($view.core.log)"
        }
    } finally {
        [IO.File]::WriteAllText($module, $source)
    }
}

# 只暫時改名本次測試建立的副本，確認兩類缺檔顯示不同結果。
foreach ($moduleName in 'traceforge-go-workspace.el','traceforge-lsp.el','traceforge-locations.el','traceforge-usages.el','traceforge-code.el','traceforge-maven.el','traceforge-terminal.el','traceforge-run.el') {
    Test-LaunchCache "缺少 $moduleName 時依模組角色回報" {
        $null = Copy-LaunchGoMode
        Set-LaunchChoice $workspace 'trusted'
        $module = Join-Path $sourceDir $moduleName
        $aside = $module + '.unavailable'
        [IO.File]::Move($module, $aside)
        try {
            $view = Read-LaunchLsp 'missing'
            if ($moduleName -ne 'traceforge-go-workspace.el') {
                if ($view.text -notlike "*初始化失敗*$moduleName*" -or $view.windows -ne 1) {
                    throw "核心錯誤未顯示 $($view.text)"
                }
            } else {
                Assert-LaunchLsp $view 'trusted'
                if ($view.core.log -notlike '*無法載入*traceforge-go-workspace.el*' -or $view.lsp.checks.Count) {
                    throw "未提示缺少模組 $($view.core.log)"
                }
            }
        } finally {
            [IO.File]::Move($aside, $module)
        }
    }
}

Test-LaunchCache 'Go 未安裝時開啟文字檔不提示' {
    $view = Read-LaunchWindow $fromFile
    Assert-TrustReady $view 'preview'
    if ($view.core.log -match 'install-go-mode\.ps1') { throw '非 Go 檔出現安裝提示' }
}

Test-LaunchCache 'Go 已安裝時開啟文字檔只啟用指定套件的自動載入' {
    $null = Copy-LaunchGoMode
    $other = [IO.Directory]::CreateDirectory("$local/TraceForge/packages/other-1.0").FullName
    [IO.File]::WriteAllText("$other/other-pkg.el", '(define-package "other" "1.0" "test")')
    [IO.File]::WriteAllText("$other/other-autoloads.el", '(setq tf-other-loaded t)')
    $view = Read-LaunchWindow $fromFile
    Assert-TrustReady $view 'preview'
    if (!$view.go.autoload -or $view.go.loaded -or $view.go.other) { throw "套件載入狀態錯誤 $($view.go)" }
}

Test-LaunchCache '安全預覽與 NoPlugins 保留 Go 初始檔模式及工作台鍵位' {
    $null = Copy-LaunchGoMode
    $view = Read-LaunchWindow @('-File', $goFile, '-NoPlugins')
    Assert-TrustReady $view 'preview'
    Assert-SamePath $view.file $goFile
    if (!$view.skip -or !$view.go.loaded -or !$view.go.keyword -or $view.mode -ne 'go-mode' -or
        !$view.duplicate -or !$view.save -or !$view.find -or $view.text -cne $goText) {
        throw "Go 初始檔狀態錯誤 $($view.mode) $($view.go) $($view.text)"
    }
}

foreach ($problem in '未安裝','描述檔損壞','缺少自動載入檔') {
    Test-LaunchCache "Go $problem 時連開兩份檔案只提示一次" {
        if ($problem -eq '描述檔損壞') {
            $dir = Copy-LaunchGoMode
            [IO.File]::WriteAllText("$dir/go-mode-pkg.el", '(')
        } elseif ($problem -eq '缺少自動載入檔') {
            $dir = Copy-LaunchGoMode
            Remove-Item -LiteralPath "$dir/go-mode-autoloads.el"
        }
        $view = Read-LaunchWindow @('-File', $goFile)
        Assert-TrustReady $view 'preview'
        Assert-SamePath $view.file $goFile
        if ($view.mode -ne 'fundamental-mode' -or $view.go.second -ne 'fundamental-mode' -or
            $view.text -cne $goText -or
            [regex]::Matches($view.core.log, 'install-go-mode\.ps1').Count -ne 1 -or
            $view.core.log -match 'install-go-mode\.ps1.*\[[2-9][0-9]* times\]') {
            throw "Go 備援錯誤 $($view.mode) $($view.core.log)"
        }
    }
}

Test-LaunchCache 'Go 位元組碼損壞時保留原文與錯誤原因' {
    $dir = Copy-LaunchGoMode
    [IO.File]::WriteAllText("$dir/go-mode.elc", '(error "Go bytecode error")')
    $view = Read-LaunchWindow @('-File', $goFile)
    Assert-TrustReady $view 'preview'
    Assert-SamePath $view.file $goFile
    if ($view.text -cne $goText -or $view.mode -eq 'go-mode' -or
        $view.core.log -notmatch 'Go bytecode error|go-mode\.elc') {
        throw "Go 損壞時未保留文字或診斷 $($view.core.log)"
    }
}

Test-LaunchCache 'Run 取得已驗證的快取，測試模組仍未載入' {
    $view = Read-LaunchWindow $fromFile
    $dir = Assert-LaunchCore $view $true
    Assert-SamePath $view.run.cache $dir
    Assert-RunEntry $view $false
}

foreach ($module in $gitCacheModules) {
    Test-LaunchCache "改變 $module 後整組重編，啟動時只載入 Git 查詢與面板" {
        $dir = Assert-LaunchCore (Read-LaunchWindow $fromFile) $true
        $file = Join-Path $sourceDir $module
        $source = [IO.File]::ReadAllBytes($file)
        try {
            [IO.File]::AppendAllText($file, "`n;; 測試副本`n")
            $view = Read-LaunchWindow $fromFile
            $next = Assert-LaunchCore $view $true
            if ($next -eq $dir -or ![IO.Directory]::Exists($dir)) { throw '沿用或移除舊鍵' }
            Assert-CommitEntry $view
            Assert-SamePath $view.git.cache $next
            Assert-CacheCount 2
        } finally {
            [IO.File]::WriteAllBytes($file, $source)
        }
    }
}

Test-LaunchCache '測試樹原始碼改變時整組重編，保留舊鍵' {
    $dir = Assert-LaunchCore (Read-LaunchWindow $fromFile) $true
    $file = Join-Path $sourceDir $lazyModules[1]
    $source = [IO.File]::ReadAllBytes($file)
    try {
        [IO.File]::AppendAllText($file, "`n;; 測試副本`n")
        $next = Assert-LaunchCore (Read-LaunchWindow $fromFile) $true
        if ($next -eq $dir -or ![IO.Directory]::Exists($dir)) { throw '沿用或移除舊鍵' }
        Assert-CacheCount 2
    } finally {
        [IO.File]::WriteAllBytes($file, $source)
    }
}

foreach ($fileName in $lazyModules[0],'traceforge-git-submit.el') {
    Test-LaunchCache "缺少 $fileName 仍可使用工作台，Run 與 Git 沒有快取" {
        $file = Join-Path $sourceDir $fileName
        [IO.File]::Move($file, "$file.old")
        try {
            $view = Read-LaunchWindow $fromFile
            $null = Assert-LaunchCore $view $false
            Assert-RunEntry $view $false
            if ($view.run.cache -or $view.git.cache -or !$view.git.mode -or !$view.git.entry -or !$view.git.late) {
                throw "缺檔仍指定快取或 Commit 入口錯誤 $($view.git)"
            }
            Assert-SamePath $view.git.query (Join-Path $sourceDir 'traceforge-git-query.el')
        } finally {
            [IO.File]::Move("$file.old", $file)
        }
    }
}

foreach ($module in ($lazyModules + $gitCacheModules)) {
    Test-LaunchCache "$module 位元組碼異常時不混載，Run 與 Git 沒有快取" {
        $dir = Assert-LaunchCore (Read-LaunchWindow $fromFile) $true
        $file = Join-Path $dir "${module}c"
        if (![IO.File]::Exists($file)) { throw "未編譯 $module" }
        if ($module -in $lazyModules[0],$gitCacheModules[1]) {
            [IO.File]::Move($file, "$file.old")
        } else {
            [IO.File]::AppendAllText($file, '損壞')
        }
        $view = Read-LaunchWindow $fromFile
        $null = Assert-LaunchCore $view $false
        if ($view.run.cache -or $view.git.cache -or !$view.git.late -or $view.core.log -notmatch '清除') {
            throw "快取退回狀態有誤 $($view.core.log)"
        }
        Assert-SamePath $view.git.query (Join-Path $sourceDir 'traceforge-git-query.el')
        Assert-CacheCount 1
    }
}

Test-LaunchCache '首編只處理核心、兩個測試模組及五個 Git 模組，忽略原始碼旁的舊位元組碼及未列入的檔案' {
    $other = Join-Path $sourceDir 'traceforge-other.el'
    try {
        [IO.File]::WriteAllText($other, '(error "不應載入")')
        [IO.File]::WriteAllText($firstCore + 'c', '舊檔')
        $dir = Assert-LaunchCore (Read-LaunchWindow $fromFile) $true
        Assert-CacheCount 1
        if ([IO.File]::ReadAllText($firstCore + 'c') -ne '舊檔' -or
            @(Get-ChildItem -LiteralPath $sourceDir -Filter '*.elc').Count -ne 1 -or
            @(Get-ChildItem -LiteralPath $dir -Filter '*.elc').Count -ne ($coreNames.Count + $lazyModules.Count + $gitCacheModules.Count)) {
            throw '編譯範圍錯誤'
        }
        foreach ($name in ($lazyModules + $gitCacheModules)) {
            if (![IO.File]::Exists("$dir/${name}c") -or
                (Get-FileHash -LiteralPath "$dir/$name").Hash -ne (Get-FileHash -LiteralPath "$sourceDir/$name").Hash) {
                throw "模組副本或位元組碼不符 $name"
            }
        }
    } finally {
        [IO.File]::Delete($other)
        [IO.File]::Delete($firstCore + 'c')
    }
}

Test-LaunchCache '核心不觸發背景原生編譯，外掛取得原本的設定' {
    $source = [IO.File]::ReadAllText($lastCore)
    try {
        $watch = '(setq tf-core-jit-off (not (bound-and-true-p native-comp-jit-compilation)))'
        [IO.File]::AppendAllText($lastCore, [Environment]::NewLine + $watch)
        $digest = New-LaunchPlugin 'jitprobe' @'
(setq tf-plugin-jit-restored
      (equal (bound-and-true-p native-comp-jit-compilation) traceforge-test-initial-jit))
(traceforge-plugins-register '(:fields (("name" string "Default"))))
'@
        $prefs = $data.Clone()
        $prefs.plugins = @(,@('jitprobe', $digest, @()))
        [IO.File]::WriteAllText("$local/TraceForge/settings.json", ($prefs | ConvertTo-Json -Depth 10 -Compress))
        $view = Read-LaunchWindow $fromFile
        $null = Assert-LaunchCore $view $true
        if (!$view.core.jitOff -or !$view.core.jitRestored) { throw '原生編譯的設定範圍錯誤' }
        $eln = Join-Path $local 'TraceForge/cache/eln-cache'
        if ([IO.Directory]::Exists($eln) -and (Get-ChildItem -LiteralPath $eln -Recurse -Filter 'traceforge-*.eln')) {
            throw '核心產生了原生編譯檔案'
        }
    } finally {
        [IO.File]::WriteAllText($lastCore, $source)
    }
}

Test-LaunchCache '第二次沿用完整快取，不再啟動編譯' {
    $dir = Assert-LaunchCore (Read-LaunchWindow $fromFile) $true
    $path = Join-Path $dir 'traceforge-actions.elc'
    $time = [datetime]::UtcNow.AddDays(-7)
    [IO.File]::SetLastWriteTimeUtc($path, $time)
    Assert-SamePath (Assert-LaunchCore (Read-LaunchWindow $fromFile) $true) $dir
    if ([IO.File]::GetLastWriteTimeUtc($path) -ne $time) { throw '重寫已命中的快取' }
    Assert-CacheCount 1
}

Test-LaunchCache '改變結構欄位順序且保留時間和檔案大小，整組重編' {
    $dir = Assert-LaunchCore (Read-LaunchWindow $fromFile) $true
    $file = Join-Path $sourceDir 'traceforge-text-search.el'
    $source = [IO.File]::ReadAllText($file)
    $time = [IO.File]::GetLastWriteTimeUtc($file)
    try {
        $modified = $source.Replace('file line text ranges)', 'text line file ranges)')
        if ($source -ceq $modified) { throw '找不到結構欄位' }
        [IO.File]::WriteAllText($file, $modified)
        [IO.File]::SetLastWriteTimeUtc($file, $time)
        $next = Assert-LaunchCore (Read-LaunchWindow $fromFile) $true
        if ($next -eq $dir -or ![IO.Directory]::Exists($dir)) { throw '沿用或移除舊鍵' }
        Assert-CacheCount 2
    } finally {
        [IO.File]::WriteAllText($file, $source)
        [IO.File]::SetLastWriteTimeUtc($file, $time)
    }
}

Test-LaunchCache 'Emacs 版本讀值變更時不用舊鍵' {
    $dir = Assert-LaunchCore (Read-LaunchWindow $fromFile) $true
    $boot = Join-Path $suite 'bootstrap.el'
    $source = [IO.File]::ReadAllText($boot)
    try {
        $mock = '(setq emacs-version (concat emacs-version ".999"))'
        [IO.File]::WriteAllText($boot, $mock + [Environment]::NewLine + $source)
        if ((Assert-LaunchCore (Read-LaunchWindow $fromFile) $true) -eq $dir) { throw '版本未區分' }
        Assert-CacheCount 2
    } finally {
        [IO.File]::WriteAllText($boot, $source)
    }
}

Test-LaunchCache '無法建立快取時整組使用原始碼' {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($cache))
    [IO.File]::WriteAllText($cache, '原有檔案')
    $null = Assert-LaunchCore (Read-LaunchWindow $fromFile) $false
    if ([IO.File]::ReadAllText($cache) -ne '原有檔案') { throw '覆寫既有檔案' }
}

Test-LaunchCache '有模組禁止編譯時不發布不完整的快取' {
    $source = [IO.File]::ReadAllText($lastCore)
    try {
        $marked = $source.Replace('lexical-binding: t;', 'lexical-binding: t; no-byte-compile: t;')
        if ($marked -ceq $source) { throw '標記失敗' }
        [IO.File]::WriteAllText($lastCore, $marked)
        $null = Assert-LaunchCore (Read-LaunchWindow $fromFile) $false
        Assert-CacheCount 0
    } finally {
        [IO.File]::WriteAllText($lastCore, $source)
    }
}

Test-LaunchCache '編譯逾時只終止本次編譯，保留 GUI 且清理暫存目錄' {
    $source = [IO.File]::ReadAllText($firstCore)
    $boot = Join-Path $suite 'bootstrap.el'
    $original = [IO.File]::ReadAllText($boot)
    try {
        $hook = "(prefer-coding-system 'utf-8)"
        $short = $hook + [Environment]::NewLine + '(setq traceforge-launch--timeout 2)'
        [IO.File]::WriteAllText($boot, $original.Replace($hook, $short))
        $delay = @'
(eval-when-compile
  (when noninteractive
    (with-temp-file (concat (getenv "TF_PROBE") ".child") (princ (emacs-pid) (current-buffer)))
    (sleep-for 10)))
'@
        [IO.File]::AppendAllText($firstCore, [Environment]::NewLine + $delay)
        $job = Invoke-LaunchFixture $fromFile
        $view = Receive-LaunchWindow $job
        $null = Assert-LaunchCore $view $false
        if ($view.core.log -notmatch '逾時') { throw '缺少逾時提示' }
        $child = [int][IO.File]::ReadAllText($job.Report + '.child')
        if (Get-Process -Id $child -ErrorAction SilentlyContinue) { throw "編譯行程仍存在 $child" }
        Assert-CacheCount 0
    } finally {
        [IO.File]::WriteAllText($firstCore, $source)
        [IO.File]::WriteAllText($boot, $original)
    }
}

foreach ($damage in '缺檔','檔案變更','缺摘要') {
    Test-LaunchCache "快取$damage 不混載，保留原目錄並提示清除方式" {
        $dir = Assert-LaunchCore (Read-LaunchWindow $fromFile) $true
        $path = Join-Path $dir 'traceforge-find-in-path.elc'
        if ($damage -eq '缺摘要') { $path = Join-Path $dir 'receipt' }
        if (![IO.File]::Exists($path)) { throw "找不到預期檔案 $path" }
        if ($damage -eq '檔案變更') {
            $bytes = [IO.File]::ReadAllBytes($path)
            $bytes[-1] = $bytes[-1] -bxor 1
            [IO.File]::WriteAllBytes($path, $bytes)
        } else { [IO.File]::Delete($path) }
        $before = (Get-ChildItem -LiteralPath $dir -File | Get-FileHash).Hash
        $view = Read-LaunchWindow $fromFile
        $null = Assert-LaunchCore $view $false
        $after = (Get-ChildItem -LiteralPath $dir -File | Get-FileHash).Hash
        if ((Compare-Object $before $after) -or $view.core.log -notmatch '清除' -or
            !$view.core.log.Replace('/', '\').Contains($dir, 'OrdinalIgnoreCase')) {
            throw "改動損壞目錄或缺少提示 $($view.core.log)"
        }
        Assert-CacheCount 1
    }
}

Test-LaunchCache '開始載入位元組碼後的錯誤留在主視窗，不改載原始碼' {
    $source = [IO.File]::ReadAllText($lastCore)
    try {
        $fault = '(when (string-suffix-p ".elc" load-file-name) (error "快取執行失敗"))'
        [IO.File]::AppendAllText($lastCore, [Environment]::NewLine + $fault)
        $view = Read-LaunchWindow $fromFile
        if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch '快取執行失敗' -or $view.windows -ne 1) {
            throw "沒有保留載入錯誤 $($view.text)"
        }
    } finally {
        [IO.File]::WriteAllText($lastCore, $source)
    }
}

Test-LaunchCache '同時編譯只發布一組快取，兩個工作階段都載入該組' {
    $source = [IO.File]::ReadAllText($firstCore)
    try {
        $wait = @'
(eval-when-compile
  (when noninteractive
    (let* ((marker (concat (getenv "TF_PROBE") ".compiling"))
           (directory (file-name-directory marker))
           (limit (+ (float-time) 6)))
      (with-temp-file marker (insert "ready"))
      (while (and (< (float-time) limit)
                  (< (length (directory-files directory nil "\\.compiling\\'")) 2))
        (sleep-for 0.05)))))
'@
        [IO.File]::AppendAllText($firstCore, [Environment]::NewLine + $wait)
        $one = Invoke-LaunchFixture $fromFile
        $two = Invoke-LaunchFixture $fromFile
        $a = Receive-LaunchWindow $one
        $b = Receive-LaunchWindow $two
        $dir = Assert-LaunchCore $a $true
        Assert-SamePath (Assert-LaunchCore $b $true) $dir
        if ($a.pid -eq $b.pid -or ![IO.File]::Exists($one.Report + '.compiling') -or
            ![IO.File]::Exists($two.Report + '.compiling')) { throw '未同時編譯' }
        Assert-CacheCount 1
    } finally {
        [IO.File]::WriteAllText($firstCore, $source)
    }
}

Test-LaunchCase '檔案在建立行程後消失，GUI 顯示初始化錯誤' {
    $lost = Join-Path $workspace 'lost.txt'
    [IO.File]::WriteAllText($lost, '暫存')
    $source = [IO.File]::ReadAllText("$suite/bootstrap.el")
    $beforeOpen = '(delete-file ' + ($lost | ConvertTo-Json -Compress) + ')'
    [IO.File]::WriteAllText("$suite/bootstrap.el", $beforeOpen + [Environment]::NewLine + $source)
    $view = Read-LaunchWindow @('-File', $lost)
    if ($view.text -notmatch '初始化失敗' -or $view.text -notmatch 'lost.txt') { throw $view.text }
}

if ($failed.Count) { throw "$($failed.Count) 個案例失敗，測試目錄 $temp" }
if ([IO.Path]::GetDirectoryName($temp) -ne [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetTempPath())) {
    throw "暫存目錄不符 $temp"
}
Remove-Item -LiteralPath $temp -Recurse -Force
