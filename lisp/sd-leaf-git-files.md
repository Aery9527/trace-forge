# Git 比較檔案

- `parts`:
- `depends`:
    - [Git 差異的磁碟內容](../scripts/sd-leaf-git-disk.md): 準備腳本請求並解讀原始位元組或拒絕原因。
    - [Git 文字與差異區塊](sd-leaf-git-patch.md): 使用待比較的正規化文字。
- `tags`:

## 職責與邊界

[檔案模組](traceforge-git-files.el)準備兩種程序的設定，核對讀取回報，管理一次比對的兩份暫存檔。呼叫端負責確認專案信任、工作樹根、清單項目及 Git 程式，啟動與停止程序、移除繼承的 Git 環境覆寫、檢查結束碼與輸出上限，並安排清理與重試。

```mermaid
flowchart TB
    Name["安裝位置、專案根、相對路徑"] --> Request["核對並準備讀取請求"]
    Request --> Runner["呼叫端執行程序"]
    Runner --> Reply["檢查讀取回報"]
    Reply -->|成功或缺檔| Pair["呼叫端準備兩側文字"]
    Reply -->|拒絕| Error["回報原因"]
    Pair -->|待比較| Create["建立專用暫存目錄"]
    Create --> Write["核對授權並獨佔寫入兩側"]
    Write --> Command["提供隔離的 Git 比較參數"]
    Command --> Run["呼叫端比對"]
    Write -->|失敗| Close["呼叫端要求清理"]
    Run --> Close
    Close --> Delete["只刪除本次建立的檔案與空目錄"]
    Delete -->|失敗| Retry["由呼叫端重試或提示"]
```

## 讀取磁碟

- `traceforge-git-files-disk` 接受安裝端 Lisp 目錄、已確認的本機專案根與清單提供的相對路徑。回傳程序、參數、目錄及環境變數設定。以 `TRACEFORGE_SHELL` 指定的專案外本機 pwsh.exe 執行安裝位置的 `../scripts/read-git-file.ps1`，工作目錄為 TraceForge 資料目錄。開發 TraceForge 時，安裝腳本可以位於專案內。
- 使用 *Git 差異的磁碟內容* 約定的兩項輸入，超過 30,000 個 Base64 字元時不啟動。只有腳本位置會成為命令列參數。專案根及相對路徑只透過環境變數傳送。
- `traceforge-git-files-decode` 只接受腳本約定的緊湊 ASCII 回報，包含外框最多 1,400,000 位元組。成功時須能還原為標準 Base64 表示的原始位元組，最多 1 MiB。空檔回傳長度零的字串。只有 `["missing"]` 回傳 nil。其他已知原因分別提示右側問題，未知原因、其餘格式與額外輸出皆拒絕。

## 暫存與比較

- 呼叫端只在 *Git 文字與差異區塊* 回傳 pending 後建立暫存資料。`traceforge-git-files-create` 接受工作樹根，於可信的 TraceForge 資料目錄 `cache/diff/` 下建立唯一目錄。拒絕已知位於工作樹中的位置。呼叫端立刻保留回傳的識別物件，直到完成清理。
- `traceforge-git-files-diff` 接受識別物件、等候比較的結果和授權核對函式。核對函式不允許時發出錯誤。在寫入每個檔案前呼叫它。先獨佔建立空檔並記下識別碼，再將正規化文字寫成 UTF-8 位元組，保留末行狀態，停用寫入註記與鎖定檔。已存在的檔案不得覆蓋。檔名固定為 `base` 和 `current`。
- 成功後回傳暫存工作目錄、參數及環境設定。使用 `git diff --no-index`，固定 Myers 演算法、零背景行與區塊間背景行、檔名前綴和文字比較。關閉換行轉換、外部差異程式、文字轉換、著色與更名判斷。停用系統及使用者 Git 設定、系統屬性檔，隔離使用者目錄，以上層目錄為 Git 搜尋上限。使用 `GIT_REDIRECT_STDERR=NUL` 避免警告混入差異，詳細診斷也會被略過。
- `traceforge-git-files-remove` 只移除本次建立的檔案及已空的目錄，不遞迴刪除。核對目錄和檔案的識別碼，遇到不符時不刪除替代物。完成後回傳 t，清理不完整時回傳 nil，呼叫端可用同一物件重試。重複清理已完成的目錄不影響其他查詢。
- 本機資料目錄與安裝位置必須可信。Windows 上 Emacs 不能辨認所有接合點。上層目錄若被改指，暫存檔仍可能出現在工作樹內。識別碼核對無法防止核對後立即替換。建立空檔後、記錄識別碼前中斷可留下空檔。行程異常結束或清理失敗可能留下原始碼副本。
