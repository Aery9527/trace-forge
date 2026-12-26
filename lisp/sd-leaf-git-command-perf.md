# Git 提交命令效能

## 目前目標

一萬筆勾選、兩成更名。從呼叫 `traceforge-git-command-verify` 到回傳 t，P95 不超過 50 毫秒，最大值不超過 150 毫秒。Emacs 峰值工作集上限為 400 MiB。

## 量測方式

從儲存庫根目錄執行[隔離啟動器](../tests/git-content.ps1)。省略 `-Benchmark` 改跑命令測試。省略 `-Unit git-command` 則回到原有的提交內容模組。

```powershell
pwsh -NoProfile -File tests/git-content.ps1 -Unit git-command -Benchmark
pwsh -NoProfile -File tests/git-content.ps1 -Unit git-command -Benchmark -Compile
```

- [量測程式](benchmark-git-command.el)使用獨立的 Windows 原生 Emacs 批次行程。編譯版對查詢、勾選與命令三個模組做位元組編譯，警告視同錯誤。兩版各自核對三個模組實際載入的函式類型。
- 清單包含 8,000 筆修改與 2,000 筆更名。更名各拆成兩筆，另穿插 1,000 筆未勾選的修改。反序組成 13,000 筆試跑紀錄，共 428,000 位元組。名稱含中文、空格及五位數字。
- 暖機兩次，首次另列。接著量測 20 次，由小到大排列取第 19 筆為 P95。每輪都確認回傳 t。垃圾回收門檻 32 MiB，計入執行期間的垃圾回收。每 50 毫秒查詢行程歷來峰值。未計入建立案例、核對回傳值、實際執行 Git、讀寫檔案或視窗更新。

## 2026-12-27 提交路徑改為逐項指定字面比對後的量測

產品版本 `51dfdca`。Windows 11 26300、Ryzen 9 9950X3D、PowerShell 7.6.11、Emacs 31.1。目標同上。時間單位為毫秒。

| 版本 | 首次 | 最小 | P95 | 最大 | 峰值工作集 MiB |
| --- | ---: | ---: | ---: | ---: | ---: |
| 原始碼 | 39.918 | 38.345 | 61.561 | 67.660 | 86.418 |
| 編譯版 | 8.012 | 7.887 | 25.873 | 26.677 | 87.199 |

**原始碼未達標**　P95 超出目標 11.561 毫秒。兩版的最大值與峰值工作集均達標。編譯版成績只供比較。此時尚未接入提交流程，與[提交內容](sd-leaf-git-content-perf.md)一同列入整體最終驗收前處理。
