# Go 測試事件處理效能

## 目前目標

每輪分別計算 `feed` 的耗時，P95 不超過 50 毫秒，最長不超過 150 毫秒。另列結算耗時、記憶體回收次數與片段大小，不設門檻。

## 量測方式

在 Windows 原生 Emacs 31.1 的獨立圖形工作階段，載入[量測程式](benchmark-test-go-events.el)。使用 [Go 測試事件](sd-leaf-test-go-events.md)和[執行主控台](sd-leaf-run-console.md)的原始碼。準備可信任的 Go 1.27.3 與通過發行摘要檢查的本機執行器。由儲存庫根目錄執行下列 PowerShell 指令。請依安裝位置調整路徑。

```powershell
$emacs = "$env:LOCALAPPDATA/TraceForge/emacs-31.1/bin/emacs.exe"
$go = "$HOME/scoop/apps/go/1.27.3/bin/go.exe"
$hash = [IO.File]::ReadAllText("$PWD/native/runner.sha256").Trim()
$runner = "$env:LOCALAPPDATA/TraceForge/native/$hash/traceforge-runner.exe"
$lab = [IO.Directory]::CreateTempSubdirectory('TF-GoEvents-GUI-').FullName
$dir = [IO.Directory]::CreateDirectory("$lab/native/$hash").FullName
Copy-Item -LiteralPath $runner -Destination $dir
$info = [Diagnostics.ProcessStartInfo]::new($emacs)
$info.WorkingDirectory = $lab
$info.UseShellExecute = $false
$info.Environment['TF_BENCH_GO'] = $go.Replace('\', '/')
foreach ($key in 'TEMP','TMP','HOME','APPDATA','USERPROFILE') { $info.Environment[$key] = $lab }
foreach ($arg in '-Q','--init-directory',$lab,'-L',"$PWD/lisp",'-l',"$PWD/lisp/benchmark-test-go-events.el") {
    $info.ArgumentList.Add($arg)
}
$process = [Diagnostics.Process]::Start($info)
$process.WaitForExit()
Get-Content -LiteralPath "$lab/go-events.json" -Encoding utf8
```

- 使用獨立的暫存模組、使用者目錄與 Go 快取，不下載相依或工具鏈。以 `go test -json -count=1` 選取一個測試，短事件與長輸出交替各跑三次，每次建立新狀態。保留暫存目錄及結果。
- 短事件由 `TestMany` 產生 1,000 個子測試，各寫一筆簡短記錄。驗證 1,000 個末端項目都通過，輸出未淘汰。長輸出由 `TestLong` 寫出一百萬組 `漢😀`，共兩百萬字元，不換行。驗證只有一項通過且有淘汰。每輪均須整體通過且未遺失事件。
- 只在量測期間替換主控台的接收函式，直接把執行器交付、經 Emacs 解碼的片段送進解析器。記錄每次呼叫的耗時，按該輪片段數乘以百分位後向上取整的順位統計。收到結束回報後，另計一次 `finish`。不計 Go 建置、等候輸出、主控台顯示或結果樹繪製。
- 記憶體回收門檻至少為 32 MiB。GC 欄從啟動該輪前到核對結果後取 `gcs-done` 差值，包含等待期間及工作台其他活動。

## 2026-12-26 首次量測

版本 `1057c60`，Windows x64、Emacs 31.1、Go 1.27.3。以上述方式量測，執行器取自符合相同發行摘要的暫存安裝副本。各輪 `feed` P95 上限 50 毫秒，單次上限 150 毫秒。片段大小以字元計，時間以毫秒計。

| 樣本 | 片段數 | 大小 P50 | 大小 P95 | 最大 | 耗時 P50 | 耗時 P95 | 最長 | 結算 | GC |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 短事件 1 | 24 | 201 | 64848 | 64848 | 3.045 | 6.437 | 6.462 | 1.349 | 0 |
| 長輸出 1 | 230 | 23773 | 23859 | 23966 | 1.284 | 1.844 | 16.421 | 0.089 | 5 |
| 短事件 2 | 24 | 201 | 64848 | 64848 | 0.095 | 6.115 | 6.211 | 1.309 | 0 |
| 長輸出 2 | 228 | 23773 | 23859 | 23859 | 1.268 | 1.836 | 17.179 | 0.078 | 5 |
| 短事件 3 | 23 | 33942 | 64848 | 64848 | 2.892 | 6.163 | 21.277 | 1.233 | 1 |
| 長輸出 3 | 235 | 23773 | 23859 | 23859 | 1.292 | 1.819 | 16.230 | 0.073 | 4 |

六輪均達標。短事件的單次最長耗時為 21.277 毫秒，長輸出為 17.179 毫秒。主控台和測試樹接入後的畫面回應仍須另行驗證。
