#requires -Version 7.6
# code-mereology-leaf: lisp/sd-leaf-completion.md
$benchmarkPeakLimitMiB = 400

# 在探針寫完報告後取樣，回覆確認並等到正常退出。失敗時優先保留探針的診斷。
function Get-BenchmarkPeak([int]$ProcessId, [string]$Report) {
    $session = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    try {
        if (!$session) { throw '未取得 Emacs 行程' }
        [void]$session.Handle
        if ($session.ProcessName -ne 'emacs') { throw 'Emacs 行程不符' }
        $timer = [Diagnostics.Stopwatch]::StartNew()
        while (![IO.File]::Exists("$Report.ready")) {
            if ($session.WaitForExit(20)) { throw 'Emacs 在工作集取樣前退出' }
            if ($timer.Elapsed.TotalSeconds -gt 70) { throw '等待工作集取樣逾時' }
        }
        $session.Refresh()
        $peak = $session.PeakWorkingSet64 / 1MB
        [IO.File]::WriteAllText("$Report.ack", '')
        if (!$session.WaitForExit(10000) -or $session.ExitCode) { throw 'Emacs 未正常退出' }
        if ($peak -le 0 -or ![double]::IsFinite($peak)) { throw '工作集讀值無效' }
        return $peak
    } catch {
        $reason = $_.Exception.Message
        if ([IO.File]::Exists($Report)) {
            $failure = ([IO.File]::ReadAllText($Report) | ConvertFrom-Json).failure
            if ($failure) { $reason = $failure }
        }
        throw "量測失敗 $Report $reason"
    } finally {
        if ($session) { $session.Dispose() }
    }
}
