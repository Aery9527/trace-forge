# 文字搜尋

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

定位 Windows 版 ripgrep，檢查工作目錄，非同步搜尋磁碟檔案，提供行文、命中位置與診斷。不依賴工作台，不管理視窗、跳轉、取代或檔案清單。

## 資料流

```mermaid
flowchart LR
    Path[可執行檔搜尋路徑] --> Program[定位 ripgrep]
    Shim[Scoop 路徑設定] --> Program
    Program --> Result[執行檔路徑或未找到]
    Root[原始目錄] --> Encoding[系統字碼頁檢查]
    Short[Windows 短路徑] --> Encoding
    Encoding --> Directory[可用工作目錄或無法表示]
    Result --> Task[啟動檢查]
    Directory --> Task
    Query[查詢條件] --> Task
    Task -->|通過| Rg[ripgrep]
    Task -->|拒絕| Error[同步錯誤]
    Rg -->|命中與診斷| Rows[整理結果]
    Rows -->|超過上限| Stop[停止搜尋]
    Cancel[取消] --> Stop
    Rows -->|結束且未取消| Callback[通知完成]
```

## 介面與資料

[文字搜尋](traceforge-text-search.el) 提供 `traceforge-text-search-program`。透過 `executable-find` 定位 rg。同一目錄若有 `rg.shim`，只採用指向既有 rg.exe 的磁碟機絕對路徑，讓呼叫端能直接啟動與取消該程式。

`traceforge-text-search-directory` 接受既有目錄的完整磁碟機路徑或網路共用路徑，支援正斜線與反斜線，不接受 TRAMP 路徑。原路徑能以 Windows 系統 ANSI 字碼頁編碼再解碼而維持相同時，原樣回傳。否則只接受能通過同一檢查的 Windows 短路徑。短路徑只供啟動行程，不取代原始目錄。

### 磁碟文字查詢

`traceforge-text-search-start` 接受一份 `traceforge-text-request` 和完成函式，傳回本次查詢的識別物件。輸入條件如下。

| 欄位 | 契約 |
| --- | --- |
| `directory` | 必填，以原始完整目錄為範圍。子行程使用通過字碼頁檢查的工作目錄。 |
| `query` | 必填，非空單行字串，不含換行、歸位或 NUL。空白有意義。 |
| `limit` | 必填，正整數，按個別命中計。 |
| `case-sensitive`、`word`、`regexp` | 布林值，預設均為 nil。分別啟用區分大小寫、完整單字、ripgrep 的 Rust 正規表示式。預設按純文字搜尋。 |
| `top-only` | 布林值，預設 nil。啟用時只搜尋指定目錄這一層。 |
| `mask` | 預設 nil，搜尋全部檔名。指定時為逗號分隔的檔名樣式，不分大小寫，忽略各項前後空格。`*` 對應任意長度的文字，`?` 對應一個 Unicode 碼位，開頭的 `!` 表示排除。只比對檔名，不以目錄名篩選。多項包含取聯集，再套用排除。只指定排除時不限制其他檔名。 |

- 每個查詢獨立執行，不使用 shell。條件與結果分開傳遞。查詢文字經 UTF-8 標準輸入交給 ripgrep，不列入命令列。包含隱藏檔、排除 `.git`，遵循忽略規則，即使沒有版本庫亦讀取 `.gitignore`。不要求追蹤符號連結，不載入個人 ripgrep 設定。
- 完成函式接受一份屬性清單。主行程結束且兩個輸出串流均結束後才通知一次，不早於啟動函式傳回。各查詢可並行，無完成順序保證。`traceforge-text-search-cancel` 接受本模組傳回的識別物件，取消後不再通知。重複取消或完成後取消無影響。
- `:rows` 依收到的順序列出 `traceforge-text-row`。每列包含以原目錄組成的完整路徑 `file`、從 1 起算的行號 `line`、不含行尾換行的原文 `text`、每個命中的 `ranges`。每段以一對從 0 起算的字元位移表示，包含起點，不含終點。零寬命中保留相同的起訖位移。位於字元內部的零寬命中不列入結果，也不計入上限或略過數。
- `:count` 是實際保留的命中數。收到超過上限的首筆才停止搜尋，標記 `:truncated`，同一行僅保留上限內的範圍。剛好等於上限時不標記。平行搜尋不保證截斷時留下相同的檔案。
- `:skipped` 計入超過 1 MiB 的 JSON 輸出行，以及無法用文字表示的命中行，超長行不繼續累積。命中數、略過數與截斷只計入符合檔名條件的檔案。路徑無法以文字表示時無法套用檔名條件，仍計入略過數。略過與截斷本身不算執行錯誤。
- `:problem` 正常時為 nil。行程失敗為 `failed`，輸出格式無效為 `invalid-output`。兩者同時發生時採用 `failed`。因截斷而停止時，不把未收完的 JSON 視為格式無效。`:message` 提供診斷，標準錯誤最多保留前 16 KiB，不含 Emacs 行程結束通知。失敗前取得的有效結果仍可讀。若查詢文字或輸入結束訊號傳送失敗，則不交付任何結果列，命中與略過數均為零，不標記截斷。

## 限制與錯誤

- `traceforge-text-search-directory` 在路徑無效或目錄不存在時拋出 `file-error`。路徑有效但原路徑與短路徑均無法以字碼頁表示，或需用短路徑卻無法取得時，回傳 `nil`。無可用的字碼頁轉換時只接受 ASCII 路徑。此檢查不保證執行檔路徑、命令列參數或連結目標可用。
- `traceforge-text-search-program` 找不到 rg 時回傳 `nil`。未提供可讀設定、無法辨識或目標不存在時使用原執行檔。其他包裝工具在取消後是否保留子行程尚未驗證。
- 每次呼叫都重新定位，不保留上一次的路徑。錯誤提示由呼叫端負責。
- `traceforge-text-search-start` 在查詢條件錯誤、回呼無效、找不到 rg 或目錄無法表示時拋出 `user-error`。`traceforge-text-search-cancel` 遇到無效物件時也拋出 `user-error`。遮罩只接受可列印 ASCII，不接受空項、單獨的 `!`、路徑分隔符、冒號、方括號或大括號。行程建立失敗保留 `file-error`。
- 啟動後的錯誤經完成函式回報。結束碼 0 與 1 都是正常完成。正規式錯誤等診斷以標準錯誤與結束狀態為準，不以標準輸入寫入失敗覆蓋原始錯誤。
- 僅查磁碟內容，不讀未儲存分頁。支援 UTF-8、UTF-8 BOM、LF 與 CRLF。其他編碼依 ripgrep 解析結果，Big5 中文可能找不到。含 NUL 的檔案視為二進位檔，可能沒有結果或只保留 NUL 之前的命中，不另行提示。正規式可命中無結尾換行的末行行尾。該行若另有命中，ripgrep 可能不回報行尾的零寬命中。不支援多行查詢或 Java 專用的正規式語法。
