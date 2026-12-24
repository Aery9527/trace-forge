# Java 類別原始碼

- `parts`:
- `depends`:
    - [工作台](sd-leaf-workbench.md): 核對類別快取位置不位於目前的工作台根目錄內。
    - [語言服務查詢](sd-leaf-lsp-query.md): 在同一分頁發起第二次非同步要求，撤銷失效的查詢。
- `tags`:

## 職責與邊界

[類別原始碼模組](traceforge-java-source.el) 處理 JDT LS 回傳的單一類別位置及混合回覆中的類別庫位置。沿用原有的分頁、唯讀開檔、行欄定位與歷史。模組本身不顯示介面，不啟動 Java，不直接從 JDK 或網路取檔。

## 資料流

```mermaid
flowchart LR
    Reply[定義、型別宣告或實作位置] --> Count[辨認單一類別位置]
    Count -->|一般單筆| Original[交回原查詢流程]
    Count -->|其他多筆| Filter[依原順序排除類別庫位置]
    Filter --> Original
    Count -->|多筆均為類別| Reason
    Count -->|單一類別| Query[向同一服務要求類別內容]
    Query -->|仍有效| Check[檢查回傳文字與大小]
    Query -->|失效| Drop[捨棄]
    Check -->|可顯示| Cache[以內容摘要快取 UTF-8 原始碼]
    Cache --> Target[交回本機檔案位置與原行欄]
    Check -->|無法顯示| Reason[回報原因]
```

## 介面與資料

- `traceforge-java-source-request` 接受位置回覆、取得目前服務的函式及接收者。一般回覆交由原流程處理，回傳 nil。處理類別位置時回傳 t，最多交付一次，查詢撤銷時不交付。
- `traceforge-java-source-filter` 接受位置向量，回傳其餘位置向量與排除筆數組成的點對。保留順序，不修改輸入。依 `targetUri`（若有）或 `uri` 辨認 `jdt://contents/`，前綴區分大小寫且其後須有內容。
- 只接受目前分頁的 JDT LS 回覆中以 `jdt://contents/` 開頭的 URI。例如在 `String` 按 Ctrl+B，收到 `jdt://contents/java.base/java.lang/String.java?…`，用原始 URI 向同一服務要求 `java/classFileContents`。第二次查詢沿用原接收端與取消規則。若情境已變，不再寫入或交付。
- 取得文字後以 UTF-8 編碼，最多 2 MiB。以內容的 SHA-256 作為 `cache/java-source` 下的子目錄名，只從 URI 路徑取末段當分頁檔名。類別名限 1 至 120 個 ASCII 字元，首字只接受英文字母、底線或 `$`，後續可加數字。副檔名限 `.java`，避開 Windows 保留名稱，其他情形改用 `Class.java`。不把 URI 當作磁碟路徑。
- 只在專用快取建立原始碼，拒絕位於工作台根目錄內的快取，不檢查快取目錄的連結。先寫入同一目錄的暫存檔，再改名發布。不覆寫既有不同內容，提示其路徑與刪除後重試的方式。交付對應的本機 URI 和原本的定位範圍。快取由使用者管理，關閉工作台後可刪除。

## 限制與錯誤

- 空內容、格式不符、超過大小、取用逾時或快取失敗時顯示原因，保留原分頁。服務回傳的內容可能是反編譯結果。
- 多筆位置不批次要求類別內容。混合結果先排除類別庫位置，再由清單限制處理筆數。全為類別時提示「類別庫內的多筆結果尚未支援」。專案用法只列專案內的位置。若服務未遵守 `projectOnly` 仍回傳類別庫位置，會占用即時清單 500 筆或 Find 10,000 筆的處理上限，處理範圍內的類別位置計入略過筆數，可能漏列後面的專案用法。
- 類別快取分頁不加入 Java 服務，不提供再次查詢、快速文件與補全。
