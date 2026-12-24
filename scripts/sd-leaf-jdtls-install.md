# Java 語言服務安裝

- `parts`:
- `depends`:
    - [語言服務安裝流程](sd-leaf-tool-install.md): 下載並核對封裝，走訪安裝內容與發布新目錄。
- `tags`:

## 職責與邊界

[安裝命令](install-jdtls.ps1) 只安裝 TraceForge 使用的 Eclipse JDT LS。保留封裝內的所有檔案。不安裝 JDK，不啟動 Java，不修改 PATH 或 JAVA_HOME。

## 資料流

```mermaid
flowchart LR
    Start[安裝命令] --> Plan[指定版本與摘要]
    Plan --> Install[共用安裝流程]
    Install -->|新安裝且封裝相符| Expand[展開官方 tar.gz]
    Expand --> Check[核對完整目錄摘要]
    Install -->|已有目錄| Check
    Check -->|符合| Ready[回報已安裝或已核對]
    Check -->|不符| Fail[停止並區分新舊安裝]
```

## 介面與資料

- 在 Windows 用 PowerShell 7.6 以上的 `pwsh` 執行，不接收安裝選項。安裝位置為 `%LOCALAPPDATA%\TraceForge\tools\jdtls-1.61.0`。此版本的[執行環境](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/README.md)要求 Java 21 以上，與專案的編譯目標分開。已在 JDK 21.0.13.1 完成初始化與跨檔查詢。1.62.0 與 1.63.0 封裝中的必要套件 `org.eclipse.core.filesystem` 要求 Java 25。
- 使用 [Eclipse 1.61.0 固定封裝](https://download.eclipse.org/jdtls/milestones/1.61.0/jdt-language-server-1.61.0-202609031315.tar.gz) 與[官方 SHA-256](https://download.eclipse.org/jdtls/milestones/1.61.0/jdt-language-server-1.61.0-202609031315.tar.gz.sha256)。下載上限 64 MiB，逾時 180 秒。以 .NET 內建的 GZipStream 和 TarFile 展開，不覆寫檔案。超出暫存目錄範圍時拒絕安裝。
- 另固定目錄摘要。對全部相對路徑按 Ordinal 排序，目錄包含結尾斜線，含空目錄，不含根本身。每項依序寫入大寫 SHA-256 十六進位文字或目錄用的減號、一個空格、路徑、LF。例如目錄 `plugins/` 產生 `- plugins/` 後接 LF。以 UTF-8 無 BOM 計算整份文字的 SHA-256。
- 新安裝和離線重跑採用同一份目錄摘要。拒絕缺檔、額外項目與內容不符。

## 限制與錯誤

- 失敗以非零結束碼退出。新安裝摘要不符時只回報內容不符，並清除本次暫存。既有目錄摘要不符時提示「安裝內容不符」、目錄位置和移走後重裝方式，不指出個別檔案，不自動修補或刪除。
- 封裝與公布的摘要來自同一站台，摘要比對只核對與固定版本一致。此版官方封裝只有一般檔案與目錄。安裝目錄不得存放工作區或執行時產生的資料。
