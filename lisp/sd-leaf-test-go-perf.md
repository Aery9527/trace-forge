# Go 測試選取與設定效能

## 目前目標

每組選取與完整設定總耗時的 P95 不超過 100 毫秒，單次最長不超過 150 毫秒。各組首次呼叫單列，納入單次上限。另列工具環境檢查的分項耗時與記憶體回收次數，不設門檻。

## 量測方式

由儲存庫根目錄在 PowerShell 執行下列指令。使用獨立的 Windows 圖形工作階段，載入 [go-mode](sd-leaf-go.md)、[量測程式](benchmark-test-go.el)、[Go 測試設定](sd-leaf-test-go.md)與 [Go 執行設定](sd-leaf-run-go.md)。請依安裝位置調整路徑。

```powershell
$ErrorActionPreference='Stop'
$tf="$env:LOCALAPPDATA/TraceForge"
$emacs="$tf/emacs-31.1/bin/emacs.exe"
$go="$HOME/scoop/apps/go/1.27.3/bin/go.exe"
$lab=[IO.Directory]::CreateTempSubdirectory('TF-GoTestBench-GUI-').FullName
$lab
$info=[Diagnostics.ProcessStartInfo]::new($emacs)
$info.WorkingDirectory=$lab
$info.UseShellExecute=$false
$info.Environment['TF_BENCH_TEST_GO']=$go.Replace('\','/')
foreach ($key in 'TEMP','TMP','HOME','APPDATA','USERPROFILE','LOCALAPPDATA') { $info.Environment[$key]=$lab }
foreach ($arg in '-Q','--init-directory',$lab,'-L',"$tf/packages/go-mode-1.6.0",
         '-L',"$PWD/lisp",'-l',"$PWD/lisp/benchmark-test-go.el") { $info.ArgumentList.Add($arg) }
$process=[Diagnostics.Process]::Start($info)
if (!$process.WaitForExit(90000)) { throw "量測逾時 $($process.Id)" }
Get-Content -LiteralPath "$lab/go-test.json" -Encoding utf8
if ($process.ExitCode) { throw '量測失敗' }
```

- 建立兩個暫存模組，分別有 20 與 1,000 個測試，每項包含中文、註解及子測試。在同一個 Emacs 程序內先測小檔再測大檔，各檔先選取最後一項，再將游標移到檔頭選取整檔。保留暫存模組與結果。
- 每組連續量測 31 次，首筆單列。整檔組沿用已掃描的分頁，該組首次呼叫不代表冷啟動。其餘 30 筆排序後取第 15 筆與第 29 筆作為 P50 和 P95。
- 總耗時從呼叫 `traceforge-test-go-select` 前到 `traceforge-test-go-configuration` 回傳後。分項以暫時包裝 `traceforge-run-go-context` 的方式量測，包含在總耗時中。每次量測後檢查單項名稱樣式或整檔項目數量，並要求清理。
- 不計開檔、定位游標、核對樣式、清理、畫面更新或 Go 編譯與執行。本次不啟動 Go。記憶體回收門檻至少為 32 MiB。GC 欄為該組含首次呼叫、檢查及清理期間的 `gcs-done` 差值。

## 2026-12-26 首次量測

版本 `c2a1c93`，Windows x64、Emacs 31.1、go-mode 1.6.0、Go 1.27.3。使用專案原始碼。小檔 2,312 字元，大檔 114,032 字元。目標為各組總耗時 P95 不超過 100 毫秒且單次不超過 150 毫秒。時間以毫秒計，最長欄只統計首次以外的 30 筆。

| 測試數 | 選取 | 首次 | P50 | P95 | 最長 | 工具首次 | 工具 P50 | 工具 P95 | 工具最長 | GC |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 20 | 末項 | 1.764 | 1.525 | 1.785 | 2.004 | 0.260 | 0.205 | 0.237 | 0.266 | 0 |
| 20 | 整檔 | 1.539 | 1.506 | 1.558 | 1.644 | 0.226 | 0.202 | 0.212 | 0.217 | 0 |
| 1000 | 末項 | 66.390 | 65.960 | 69.781 | 81.473 | 0.371 | 0.324 | 0.431 | 0.434 | 1 |
| 1000 | 整檔 | 66.111 | 65.783 | 81.190 | 82.969 | 0.278 | 0.308 | 0.420 | 0.437 | 2 |

四組均達標。1,000 項整檔選取的 P95 最高，為 81.190 毫秒。全部 124 筆總耗時的最大值為 82.969 毫秒。Run 操作與測試結果樹的顯示時間仍須另行量測。
