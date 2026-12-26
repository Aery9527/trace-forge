# Java JUnit 5 離線執行前置檢查

**已掃描的相依套件中未找到 Jupiter 引擎，尚無可用的 JUnit 5 離線驗證樣本。** 在版本 `e583c0d` 檢查相依套件與執行路徑，未匯入專案、啟動建置或執行 Java 測試。以下結論只適用於這批檔案。

## 離線相依套件

2026-12-27 在 Windows 檢查 213 個以 `TF-Maven` 或 `TF-Gradle` 開頭的暫存目錄，排除目錄本身為重解析點的項目。未讀取個人 Maven 儲存庫或 Gradle 快取。按路徑計算，包含重複副本。

- `repo` 目錄下 1,738 個 JAR，`modules-2` 目錄下 16 個 JAR，均能開啟 ZIP 目錄。
- 逐一查詢下列完整項目名稱，四項均為零筆。未展開內嵌封裝或搜尋改名的類別。這項檢查不涵蓋兩類目錄以外的 JAR，例如樣本直接引用的本機檔案。

```text
org/junit/jupiter/api/Test.class
org/junit/jupiter/engine/JupiterTestEngine.class
org/junit/platform/launcher/Launcher.class
META-INF/services/org.junit.platform.engine.TestEngine
```

另在 Gradle 8.5 分發副本的工具目錄看到 JUnit Platform 1.8.2 的 commons、engine 和 launcher。這些工具檔案無法證明專案的測試類別路徑包含 Jupiter 引擎。沒有將工具目錄或 IDEA 外掛的 JAR 加到專案中。

## 現有執行路徑

- [Maven 執行路徑](../lisp/traceforge-maven-paths.el)核對主要來源與輸出，來源標為測試時拒絕。保留的相依範圍只有 compile 和 runtime。不能用這份清單代表測試的相依套件。
- [Gradle 執行腳本](../lisp/traceforge-run.gradle)從 main 來源集取得 runtimeClasspath。來源根不屬於任何 main 來源集，但符合某個 test 來源集的 Java 目錄時，回報「無法執行測試來源」。不檢查個別檔案的包含與排除樣式。
- 兩種建置系統都須另行驗證測試來源、編譯結果及執行路徑。沿用現有信任與建置許可，不自行組合 JAR。

## 本機 IDEA 的操作線索

以 JDK 21 的 `javap` 靜態檢查 IntelliJ IDEA Ultimate `IU-263.9005.84`。以下只涵蓋內建 JUnit 組態的簡單情境，尚未比對原生選單或委派給 Gradle 的行為。

- **選取**　`TestInClassConfigurationProducer` 透過委派呼叫 `AbstractInClassConfigurationProducer.setupConfigurationFromContext`。找到合適類別時先設定類別組態，再向上查找測試方法，符合時設定方法組態。在檔案層級，`PsiClassOwner.getClasses()` 的結果恰好一個才取用該類別。不能據此推論在多類別檔案的空白處會執行全部類別。
- **名稱**　`JUnitConfiguration.getActionName` 交由測試物件提供名稱。一般具名類別由 `TestClass.suggestActionName` 取短名，例如 `LedgerTest`。一般無參數方法由 `TestMethod.suggestActionName` 縮短方法名稱後加括號，例如 `testFee()`。
- **重跑**　`ExecutionUtil.restart(ExecutionEnvironment)` 在同一環境未處於啟動中時，將傳入的執行環境交給 `ExecutionManager.restartRunProfile`。尚未確認各個 JUnit 入口如何取得該環境。

## 重新驗證條件

準備一份獲准讀取建置解析路徑的 JUnit 5 離線專案，或在取得許可後，為隔離試驗準備固定版本且核對 SHA-256 的相依套件。之後分別以 Maven 和 Gradle 驗證下列案例。

1. 在 `LedgerTest.testFee` 方法中、類別其他位置及檔案層級執行。另以同檔兩個測試類別核對可用入口及實際執行範圍。
2. 檢查通過、斷言失敗、例外錯誤和略過，核對中文輸出及來源定位。建置失敗或程序中斷時須能辨認結果不完整。
3. 執行單一方法後將游標移到其他類別，確認重跑是否沿用原方法。移除該方法後再重跑，核對失效提示。
