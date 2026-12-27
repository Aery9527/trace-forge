# Maven 建置請求

- `parts`:
- `depends`:
    - [Java 語言服務](sd-leaf-java-lsp.md): 取得已接管文件的 Maven 服務、同步輪次與狀態通知。
    - [Java 工作區檢查](sd-leaf-java-workspace.md): 取得核准選項中的儲存庫位置。
    - [Maven 執行路徑](sd-leaf-maven-paths.md): 依來源檔與查詢結果核對模組、輸出與執行類別路徑。
- `tags`:

## 職責與邊界

[Maven 建置請求](traceforge-maven-requests.el) 只在已載入 Maven 的 Java 分頁，透過現有的 Eglot 連線讀取模型與要求增量建置。不主動連線、儲存、同步 POM 或執行主程式。呼叫端須先取得建置許可，負責磁碟、來源變更、主類別與啟動前核對。

```mermaid
flowchart TD
    Read[要求模型] --> Check[核對文件與服務]
    Check --> Query[模組清單、設定、執行路徑]
    Query --> Paths[核對模組與相依範圍]
    Paths --> Snapshot[交付唯讀模型]
    Build[要求增量建置] --> Permit[核對許可與原模型歸屬]
    Permit --> Compile[建置主模組與相依模組]
    Compile -->|回覆 1| Again[重查三項資料及核對路徑]
    Again -->|與原模型一致| Snapshot
    Cancel[取消] --> Drop[解除監聽並撤回請求]
```

## 介面與資料

- `traceforge-maven-requests-read` 接受回呼。`traceforge-maven-requests-build` 依序接受模型、許可函式及回呼。`traceforge-maven-requests-cancel` 接受工作物件。
- 讀取和建置各回傳獨立的工作物件。回呼至多一次，成功時傳入模型及 nil，失敗時傳入 nil 及中文原因。入口返回前可能已回呼。主動取消不回呼。完成或取消後解除本工作的監聽，不影響其他工作。
- 讀取不要求建置許可。在目前分頁依序以 `workspace/executeCommand` 查詢 `java.project.getAll`（空參數）、`java.project.getSettings`（檔案 URI、類別路徑項目與輸出位置兩鍵）、`java.project.getClasspaths`（檔案 URI、範圍為 `runtime` 的 JSON 字串）。每筆時限 15 秒。通過執行路徑檢查後才交付模型。
- `traceforge-maven-model` 的 `buffer`、`file`、`context`、`paths`、`projects` 分別為原緩衝區、檔名、建置前查詢結果、執行路徑資料及服務回報的模組 URI。原始 URI 包含未引用的專案，使用端不能直接視為獲准讀寫的路徑。
- 建置只接受本葉讀得的模型。從已核對的模組目錄產生 URI，送出一次 `java/buildProjects`，`isFullBuild` 為 false，時限 600 秒。只有整數 1 才重讀模型。模組 URI 集合與執行路徑資料（含順序）必須相同。回覆 2 時提示錯誤可能來自測試來源，其他狀態一律失敗。
- 建置及其後續查詢在送出前和處理成功回覆前，在原分頁核對無參數的許可函式。回傳 nil 或出錯即停止。呼叫端若要在等待期間立即撤回許可，須同時取消工作。

## 限制與錯誤

- 建置要求必須列出全部已核對的模組。JDT LS 1.61.0 會連帶建置相依模組，但只檢查指定專案的錯誤標記。在雙模組樣本中，相依模組有編譯錯誤時，只指定主程式來源會回覆 1，同時指定兩個模組的來源才回覆 2。既有類別檔即使損壞，增量建置仍可能保留該檔，不能以檔案存在或成功回覆保證輸出完整。

- 開始時要求可用的 Maven 連線。關閉、改名、切換主模式、失去連線或服務與輪次改變時失效。編輯、移動游標和切換分頁不取消工作。
- 建置期間收到專案狀態可能觸發文件歸屬重查。等待回覆時若服務只回傳原因字串，先保留工作。準備繼續時若仍有原因字串，另等狀態通知最多 15 秒，恢復時須為同服務與同輪次。
- 取消、逾時或失效時，若有待回覆的要求且連線可用，只對該次識別碼發送 `$/cancelRequest`。通知不保證服務已停止工作，不清除建置輸出。遲到或重複的回覆不再生效。隔離雙模組試驗已確認送出取消通知、取消後沒有交付結果，且重試後類別檔包含修改內容。未驗證外掛已停止。
