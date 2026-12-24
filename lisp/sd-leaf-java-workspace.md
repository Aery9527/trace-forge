# Java 工作區檢查

- `parts`:
- `depends`:
    - [工作台](sd-leaf-workbench.md): 核對回報的工作區等於工作台根。
    - [語言工作區檢查](sd-leaf-workspace.md): 核對信任與 Windows 路徑、啟動查詢、取消並交付有效回報。
    - [Java 語言服務安裝](../scripts/sd-leaf-jdtls-install.md): 依版本與安裝位置辨認 JDT LS 的啟動檔及共用設定。
- `tags`:

## 職責與邊界

[Java 工作區模組](traceforge-java-workspace.el) 只接受工作台內以 `java-mode` 編輯的 `.java` 檔案，副檔名不分大小寫。以工作台根作為純 Java 工作區。查詢不執行 Java、建置工具或專案程式。

## 資料流

```mermaid
flowchart LR
    File[Java 文件] --> Check[共用工作區檢查]
    Check --> Paths[核對 Windows 路徑]
    Paths --> Type[從目前文件往上辨認專案類型]
    Type -->|純 Java| Tool[核對 JDT LS 與 JDK]
    Type -->|發現專案標記| Refuse[回報未支援的標記]
    Refuse --> Verify[核對回報與信任快照]
    Tool --> Verify
    Verify -->|有效| Result[交付工具或原因]
    Verify -->|失效| Drop[捨棄]
    Cancel[取消] --> Drop
```

## 介面與資料

- `traceforge-java-workspace-check` 接受一個回呼。回呼依序接收結果和原因，只有一項非 nil。成功結果依序為工作區根、`java.exe`、Equinox 啟動 jar 和 `config_win/config.ini` 的完整路徑。使用正斜線，根目錄含尾端斜線。工具路徑的磁碟代號統一為小寫。`traceforge-java-workspace-cancel` 取消目前文件的查詢，不通知回呼。
- 安裝端以 `traceforge-java-workspace-script` 指定[檢查腳本](../scripts/check-java-workspace.ps1) 的完整路徑。以 `TRACEFORGE_JAVA_PATHS` 傳遞工作台根與檔名。沿用共用查詢的編碼與上限。成功回報狀態、深度零、根目錄各段的短檔名及三個工具路徑，失敗只回報原因代碼。
- 從目前檔案的目錄往上查到工作台根。逐層依序檢查 `pom.xml`、`build.gradle`、`build.gradle.kts`、`settings.gradle`、`settings.gradle.kts`、`.project`、`.classpath`、`.factorypath`。遇到第一個同名項目就提示「尚未支援匯入」及該名稱，不讀取內容。只檢查這條路徑，不掃描其他子目錄。

### 工具來源

- 使用 `%LOCALAPPDATA%/TraceForge/tools/jdtls-1.61.0/` 下的 `plugins/org.eclipse.equinox.launcher_1.8.0.v20260804-1928.jar` 與 `config_win/config.ini`。不符時提示執行 `scripts/install-jdtls.ps1`。
- JDK 供語言服務執行。先取 `TRACEFORGE_JAVA_HOME`，指定但不合格時停止並指出原因。未指定時取 `JAVA_HOME`。兩者均接受 21 以上。後者不存在或無效時，才在 `%USERPROFILE%/.jdks` 的第一層目錄選一份 21 版 JDK。不查詢 PATH 或 IDE 安裝目錄。
- 以 `release` 中的 `JAVA_VERSION` 核對版本。只接受一段或多段以點分隔的十進位整數。沒有此欄或無法解析時不採用，例如 `1.8.0_402` 與 `25-ea`。逐段按數值比較，缺段視為零。同版以目錄名的 Ordinal 順序取第一個。例如 `21.0.13.1` 優先於 `21.0.13.0.2`。須同時具備 `bin/java.exe`、`bin/javac.exe` 及 `lib/modules`。
- 工具與候選目錄須位於專案外，使用本機完整長檔名。不接受分號、接合點與符號連結。接受正反斜線。自動選取時略過不合格的候選。找不到時提示另備 JDK 21 及指定 `TRACEFORGE_JAVA_HOME` 的方式。

## 限制與錯誤

- 只核對當下的檔名、類型與版本資訊，不認證檔案來源、不逐檔重新驗證服務。使用者管理本機工具與快取。查詢失敗時仍可編輯。
- 不推斷專案的編譯目標，不匯入 Maven、Gradle 或 Eclipse 專案。只開啟單一子目錄時，不查找工作台根以上的建置標記。
