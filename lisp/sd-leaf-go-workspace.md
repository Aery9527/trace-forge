# Go 模組目錄檢查

- `parts`:
- `depends`:
    - [Go 編輯](sd-leaf-go.md): 辨識已進入 Go 編輯模式的來源檔案。
    - [語言工作區檢查](sd-leaf-workspace.md): 核對信任範圍、查詢 Windows 路徑及交付結果。
- `tags`:

## 職責與邊界

從相同目錄載入尚未載入的共用工作區檢查模組。提供 Go 文件條件、工具檢查及拒絕原因的說明。透過共用檢查在已信任的工作台中，為目前 Go 程式檔查詢可使用的模組目錄、gopls 和 Go 執行檔位置。只檢查檔案位置與使用者的選擇，不讀取 Go 程式內容、不執行專案工具、不啟動語言服務、不改寫信任記錄。

## 資料流

```mermaid
flowchart LR
    Source[目前 Go 文件] --> Scope[核對專案範圍與工作台信任]
    Records[本機信任記錄] --> Scope
    Scope -->|通過| Probe[非同步查詢 Windows 路徑、模組及工具位置]
    Scope -->|未通過| Error[回報原因]
    Probe --> Fresh[核對文件、信任與請求是否仍有效]
    Records --> Fresh
    Fresh -->|已失效| Drop[捨棄結果]
    Fresh -->|仍有效| Match[核對路徑、模組與安全預覽範圍]
    Match -->|通過| Ready[回報模組目錄與工具路徑]
    Match -->|未通過| Error
```

## 介面與資料

- [工作區檢查](traceforge-go-workspace.el) 提供 `traceforge-go-workspace-check`，接受一個回呼，檢查目前緩衝區。只處理專案內的 `go-mode` 和本機 `.go` 檔案。回呼至多一次，兩個參數依序為結果與失敗原因，只有一個非 nil。結果為三個字串的串列，依序是帶尾端斜線的模組目錄、gopls 與 Go 執行檔的完整路徑。工具路徑使用正斜線。前置條件不符時可立即回報。路徑查詢期間不阻塞操作，不重用前次檢查結果。
- 每份文件只保留最新要求，取代時結束舊檢查行程。`traceforge-go-workspace-cancel` 取消目前文件的檢查，不通知回呼。沒有檢查時呼叫也不會報錯。返回時若請求已被取代、文件已關閉、檔名、模式、目前專案根、信任識別子或信任記錄已改變，捨棄結果，不呼叫回呼。重新讀取記錄失敗時亦捨棄。
- [路徑查詢](../scripts/check-go-workspace.ps1) 由安裝端以 `traceforge-go-workspace-script` 指定完整路徑，未指定則無法檢查。腳本從自己的目錄載入 `workspace-paths.ps1`，缺檔時以失敗結束。僅以啟動器提供的 `TRACEFORGE_SHELL` 啟動 PowerShell 7.6 以上版本，使用 `-NoProfile -NonInteractive -File` 及工作目錄 `user-emacs-directory`。透過 `TRACEFORGE_GO_PATHS` 傳遞專案根與檔名組成的 JSON 陣列。使用 UTF-8 和 Base64 編碼，上限為 30,000 字元。回報 ASCII JSON 陣列，上限為 128 KiB。成功時依序含 `ok`、模組相對於專案根的目錄深度、專案根各段的短名稱清單、gopls 及 Go 完整路徑。沒有短名的區段以空字串表示。拒絕時只含原因代碼。專案路徑不作為指令或參數。
- `traceforge-go-workspace-coding` 接受非空字串清單，傳回可供所有項目往返的 Windows 系統字碼頁編碼。沒有對應編碼時僅接受純 ASCII 並回傳 `us-ascii`。任一項無法表示時回傳 nil。輸入格式錯誤時回報錯誤，不顯示內容。
- PowerShell、檢查腳本及工作目錄的完整路徑須能以 Windows 系統字碼頁原樣往返。無對應編碼時只允許 ASCII。不符時回報原因，且不建立行程。腳本參數使用系統字碼頁，回報以二進位讀取。專案與來源檔路徑透過環境變數傳送，不受這項限制。

- 僅接受磁碟代號直接對應 `\Device\HarddiskVolume` 加編號的本機固定磁碟與完整長檔名。路徑不分大小寫。核對從磁碟根到來源檔的全部區段，拒絕接合點、符號連結與其他重新指定名稱的重解析點。只採用專案內最近的 `go.mod`，模組檔也須通過檢查。來源目錄至專案根之間有 `go.work` 時不提供模組目錄。
- 專案根在原始記錄及比對安全預覽的短檔名後，都須為已信任。任何專案內的安全預覽記錄都會阻止整個專案通過。比對時只使用專案根各區段的長短名稱，不存取記錄指定的位置。短名稱衝突或換算後記錄重複時拒絕。

### 工具來源

- 兩項工具各自檢查磁碟、長檔名和路徑區段。只接受專案外的本機一般檔案，拒絕含分號、相對區段、短名或轉向的工具路徑。檔名比對不分大小寫。不從 PATH 搜尋。環境變數為空時使用預設值，有值但不合規時直接回報錯誤。
- `TRACEFORGE_GOPLS` 指定 `gopls.exe`，預設位置為 `%USERPROFILE%/go/bin/gopls.exe`。
- `TRACEFORGE_GO` 指定發行目錄下的 `bin/go.exe`，預設位置為 `%ProgramFiles%/Go/bin/go.exe`。僅當預設檔案或其上層目錄不存在時，改查 `%USERPROFILE%/scoop/apps/go/current`。只接受該位置的目錄接合點，目標必須是同層以小數點分隔數字的版本目錄。回報實際版本路徑，不使用接合點作為執行路徑。
- 僅支援 Windows x64 發行配置。Go 發行目錄內必須有 `src` 目錄與 `pkg/tool/windows_amd64/compile.exe` 一般檔案。若直接開啟 Go 發行目錄作為專案，不能使用其中的工具。
- 位置檢查不驗證程式內容、簽章、架構或來源。使用者須自行確認工具可信。工具位置錯誤時提示工具名稱、原因與可指定的環境變數。

## 限制與錯誤

- 檢查行程逾時 10 秒會結束。缺少檢查工具、路徑不合規、查詢失敗、沒有模組檔、回報格式不符或超出大小限制時，不提供目錄。可繼續以原有編輯模式工作。
- 腳本使用 PowerShell 的 `Add-Type` 呼叫 Windows API。以 [QueryDosDeviceW](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-querydosdevicew) 取得磁碟代號對應值。以 [FindFirstFileW](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-findfirstfilew) 查詢各區段的[長短檔名與重解析標記](https://learn.microsoft.com/en-us/windows/win32/api/minwinbase/ns-minwinbase-win32_find_dataw)。無法使用這些功能時不提供目錄。
- 不解析透過接合點、符號連結、替代磁碟機或其他磁碟別名記錄的安全預覽位置。若預覽是透過這類別名指定，從實際位置開啟的專案可能不會套用該預覽記錄。
- 檢查只涵蓋當下的受檢路徑，無法防止之後替換檔案或連結。未檢查其他原始檔、模組的 `replace` 指令或外部相依套件。後續工具仍可能讀取專案外的內容。信任檢查不提供沙箱隔離。
