# Maven 執行路徑

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

[Maven 執行路徑](traceforge-maven-paths.el) 將已核准的本機路徑和同一輪 JDT LS 回覆轉成增量建置的模組清單與執行類別路徑。不讀檔、不啟動程序、不向服務發送要求。呼叫端負責許可、同步、磁碟與主類別核對。

```mermaid
flowchart TD
    Input[專案根、儲存庫、Java 來源檔] --> Main[核對主模組與主要來源]
    Projects[模組清單] --> Outputs[比對各模組輸出目錄]
    Settings[專案設定] --> Main
    Settings --> Scope[核對相依範圍]
    Runtime[執行類別路徑] --> Outputs
    Runtime --> Scope
    Scope --> Result[依原順序交付建置模組與執行路徑]
    Outputs --> Result
    Main --> Result
```

## 介面與資料

- `traceforge-maven-paths-resolve` 接受兩個屬性表。第一個以 `:root`、`:repository`、`:file` 指定路徑，第二個以 `:projects`、`:runtime`、`:settings` 提供服務回覆。
- 輸入為專案根、儲存庫根與 Java 檔案的完整路徑，以及 `java.project.getAll` 的模組根 URI 陣列、該檔案的 `java.project.getClasspaths`（`runtime`）與 `java.project.getSettings`（`org.eclipse.jdt.ls.core.classpathEntries`、`org.eclipse.jdt.ls.core.outputPath`）回覆。
- 主模組由 `projectRoot` 指定。從包含此檔案的所有 `kind=3` 目錄中取最深者。最深處有多筆、標記為測試、缺少 `output` 或輸出與主模組輸出不同時拒絕，不退回外層來源。省略 `attributes` 視為沒有測試標記。選出的 `:source` 必須是主模組的 `src/main/java`，不支援自訂來源目錄。
- 執行清單中每個目錄都須是專案內一個已列出模組的 `target/classes`。排除 `provided` 後的第一項必須是主模組的輸出，避免其他類別優先載入。依這些目錄反推要建置的模組，包括間接相依。未引用的模組不列入。不得用 `kind=2` 的 Eclipse 專案名稱猜測磁碟路徑。
- `kind=2` 的 `maven.scope` 為 `compile` 或 `runtime` 的項數須等於主模組以外的輸出目錄數。`test` 不計，其他或缺少範圍時拒絕。這只能確認數量，無法證明名稱與目錄逐一對應。
- 執行清單中每個 JAR 都須在核准儲存庫內，並依完整路徑對應至 `kind=1`。`compile`、`runtime` 保留，`provided` 排除。拒絕其他範圍、缺少範圍或同一路徑有不同範圍。[隔離試驗](../docs/java-maven-trial.md)中的 `slf4j-api` 同時帶有 `test=true` 與 `maven.scope=runtime`，仍需保留。
- 輸出屬性表的 `:modules`、`:classpath` 為模組根目錄清單與執行類別路徑清單，`:source`、`:output` 為主要來源目錄及主輸出目錄，均為以正斜線分隔的完整路徑。模組和類別路徑沿用執行清單順序。失敗以 `user-error` 指出原因。

## 限制與錯誤

- 支援 Windows 本機磁碟機路徑及 UTF-8 百分比編碼的 `file:/C:/`、`file:///C:/` 模組 URI。比對不區分大小寫與斜線方向。拒絕相對路徑、上層跳轉、分號、萬用字元與重複的執行路徑。JAR 和來源檔不得以斜線或反斜線結尾。只核對字串，無法辨認連接點、別名或磁碟機映射。
- 只接受標準來源位置可排除 `src/main/resources` 的同名檔案，但無法辨認 POM 編譯設定排除的檔案。呼叫端仍須核對預期類別檔，若輸出殘留同名舊類別，無法藉此確認內容已更新。
- 不支援非空的 `modulepaths`、測試來源、自訂輸出位置或由專案內模組提供的 `provided` 相依。資料不足以判斷時不產生部分結果。執行時的編碼、命令列長度和檔案可用性由呼叫端處理。
