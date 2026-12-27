# Gradle 執行設定

- `parts`:
- `depends`:
    - [純 Java 執行設定](sd-leaf-run-java.md): 判定主類別與來源根，核對字碼頁並組合 Java 引數。
    - [Java 工作區檢查](sd-leaf-java-workspace.md): 取得已核准的 Gradle 分發目錄、設定檔與相依快取。
- `tags`:

## 職責

[執行設定](traceforge-run-gradle.el)準備兩個階段的命令，不自行啟動程序。[初始化腳本](traceforge-run.gradle)只在建置階段交給 Gradle 8.5，使用 Gradle 的模型選取專案並產生類別路徑。不讀取專案的 Wrapper 或 IDE 設定來選擇工具。

```mermaid
flowchart TD
    Input[已核准的設定與 Java 檔] --> Prepare[核對工具與設定檔並寫入來源根]
    Prepare --> Config[回傳兩階段設定]
    Config --> Build[主控台啟動 Gradle]
    Build --> Root[執行設定腳本前核對工作台根]
    Root --> Select[找出唯一的主要來源集]
    Select --> Classes[建置類別、資源與執行相依]
    Classes --> Args[寫入類別路徑]
    Args --> Check[主控台檢查引數檔並詢問呼叫端]
    Check -->|通過| Java[主控台直接執行主類別]
    Config -->|不再使用| Clean[只清理本次請求]
```

## 介面

- 呼叫端先確認信任、儲存來源並取得執行許可。`traceforge-run-gradle-configuration` 接受目前的建置資料、Java 來源檔完整路徑及無參數檢查函式。建置資料含 `:root`、`:java`、`:option` 與 `:cache`，須來自仍持有快取鎖的 Java 服務。選項中的工作區和 Java 執行檔須與建置資料相符。準備失敗以 `user-error` 回報。
- 呼叫端負責取得建置令牌後才開始執行，並在交接檢查中核對信任、許可與令牌，通過時釋放令牌。檢查不得等待或停止程序。建置失敗、中止、關閉、撤權與退出時，呼叫端也須釋放令牌。
- 回傳 `:name`、建置設定 `:before`、主程式的 `:program`、`:arguments`、`:directory`、交接檢查 `:check-main` 和 `:cleanup`。兩階段均使用已核准的 JDK 21，以工作台根為工作目錄。主程式沿用一般環境。
- 主控台確認建置成功後，`:check-main` 先核對本次引數檔為非空一般檔。無效時回傳原因，有效才呼叫檢查函式一次並原樣回傳結果。只有 `t` 能啟動主程式。
- 取得設定後，不再使用時須呼叫 `:cleanup`，可重複呼叫。只移除本次的來源根檔、引數檔和空目錄，建立中途失敗也清理。占用、停止時背景工作尚未結束或異常退出時可能留下檔案。不清除其他請求或專案的建置產物。

## 建置環境

- 在 Java 快取下以 `gr` 隔開執行與匯入。沿用快取的信任假設，不檢查連結或防範同權限程式修改檔案。拒絕工作台內的快取、含分號的專案根與工具路徑、系統字碼頁無法無損傳遞的命令列路徑，以及缺少 Java、Gradle 啟動 JAR、初始化腳本或核准設定檔的情形。
- 依 `initial-environment` 不分大小寫列出要移除的變數，略過空名稱。只保留系統的 SystemRoot、WINDIR 和本次指定的變數。重設 PATH、PATHEXT、NoDefaultCurrentDirectoryInExePath、JAVA_HOME、GRADLE_HOME。只有核准相依快取時才設 GRADLE_RO_DEP_CACHE。
- 使用專用的個人目錄、暫存目錄、GRADLE_USER_HOME 和只列 localhost 的名稱解析檔。以 JAVA_TOOL_OPTIONS 傳遞 JVM 路徑，建置輸出可能包含 `Picked up JAVA_TOOL_OPTIONS`。快取路徑含非 ASCII 字元時，這行提示可能顯示亂碼。字碼頁 950 的實測中，建置與主程式輸出未受影響。每次重設使用者的 `gradle.properties`，停用設定快取、按需設定、JDK 自動偵測與下載，最多兩個工作執行緒。daemon 閒置時限為 10 分鐘，工作台關閉後仍可能存留。
- 以 Gradle 啟動 JAR 直接執行 GradleMain。Gradle 用戶端的標準輸出與標準錯誤使用 UTF-8。命令列明訂 daemon 的 JDK、離線模式、純文字輸出，停用檔案監看與建置掃描。每次以獨立目錄傳遞 UTF-8 來源根和接收 `main.args`。專案資料不寫入腳本。

## 初始化與交接

- 只在最外層建置核對設定目錄等於啟動目錄，避免採用上層專案。子建置不登記工作。根專案已有同名工作時失敗，否則登記並以完整路徑執行 `:traceForgePrepareMain`。
- 依來源根比對各專案 `main` 來源集的 Java 目錄，接受自訂目錄。分別回報僅屬於測試來源、無符合專案、多個符合專案或主要 Java 目錄含 `module-info.java`。不檢查個別檔案的包含與排除樣式。由 Java 判斷主類別及主方法能否執行。
- 工作依賴該專案的 `classes` 和 `runtimeClasspath`。拒絕路徑項目含分號。以正斜線和雙引號傳遞類別路徑，按 JVM 的 `native.encoding` 核對編碼往返後，將每個位元組 `0x5c` 寫兩次，避免被當作跳脫字元，再寫入引數檔，不重建請求目錄。主程式使用共用的 UTF-8 選項及 `-cp @引數檔 主類別`。
- 在 Gradle 8.5 的隔離樣本中，JDT LS 1.61.0 增量建置未產生指定來源，未套用資源轉換，執行路徑還包含 `compileOnly`。以 Gradle JavaExec 執行時，主程式回傳 7，主控台收到 1。因此由 Gradle 建置後直接啟動 Java，保留主程式結束碼。見[啟動與停止對照](sd-leaf-run-gradle-perf.md)。離線模式沒有沙箱，建置仍會執行專案腳本和外掛。停止後部分工作仍可能繼續。不同工作台、IDEA 和命令列之間不保證互斥。尚未與 IDEA 並排比對。

## Windows 引數檔驗證

2026-12-26 在系統字碼頁 950 與 Microsoft JDK 21.0.13.1，透過原生執行器以 `-cp @引數檔` 傳入四個目錄。目錄末段依序為 `功 能/a`、`功`、`功/b`、`許`，引數檔位於 `引數 功`。路徑已改用正斜線。直接寫入 MS950 位元組時找不到最後一個目錄的主類別，結束碼為 1。將編碼後的每個 `0x5c` 加倍後，主程式成功呼叫四個目錄的類別，結束碼為 0。同次直接以 `-D` 傳入末段為 `結尾 功` 的路徑，讀回與原值一致。其他字碼頁、使用者地區與系統字碼頁不同的情形尚未驗證。
