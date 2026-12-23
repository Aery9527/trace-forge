#requires -Version 7.6
# code-mereology-leaf: scripts/sd-leaf-launch.md

# Windows 回報分享違規時，短暫等候同一份已就緒的報告，不重啟或丟棄樣本。
function Read-LaunchReport([string]$Path) {
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        try {
            return [IO.File]::ReadAllText($Path)
        } catch [IO.IOException] {
            if (($_.Exception.HResult -band 65535) -ne 32 -or $wait.ElapsedMilliseconds -ge 1000) { throw }
            [Threading.Thread]::Sleep(5)
        }
    }
}
