# Maven 離線匯入試驗

在 Windows 原生 Emacs 31.1 工作台，以 JDK 21.0.13.1、JDT LS 1.61.0 和內附的 m2e 進行。目的在確認建置專案的匯入條件及副作用。**即使離線且關閉自動建置，匯入仍可執行專案指定的外掛。**

## 方法

版本 `b255ba7` 的十組對照各開一個新工作台，使用獨立的合成專案、使用者目錄、離線儲存庫副本和含中文及空白的服務快取。臨時程式取代純 Java 工作區的標記檢查，核對工具位置後，調整服務參數與初始化。這些測試沒有經過產品的 Maven 入口或匯入確認提示。

- 僅啟用 Maven 匯入，`projectConfigurations` 只列根 `pom.xml` 的 URI。兩種建置系統均設離線。指定獨立的 Maven 全域與使用者設定檔，不使用個人設定。停用 Gradle wrapper、來源下載、快照更新和自動同步。除指定案例外，關閉自動建置。
- 設定 `-Djava.import.generatesMetadataFilesAtProjectRoot=false`，以服務原有的 `offline.hosts` 限制 JVM 名稱解析。比較專案起訖檔案、目錄與內容摘要，檢查服務日誌並在結束後核對 JDT LS 安裝。
- 主程式有兩處呼叫 `Helper.hello`，另有一處位於未開啟的 `src/test/java/demo/SampleTest.java`。兩個檔案各把字串指定給整數，主程式另有 `var` 宣告。POM 指定 Java 8。檢查服務回報、定義及補全查詢，並以合成按鍵測試 Ctrl+Alt+F7 和 Alt+F7。
- 兩份測試用儲存庫都用 [Apache Maven 3.9.16](https://maven.apache.org/download.cgi) 建立。核對官方 [SHA-512](https://downloads.apache.org/maven/maven-3/3.9.16/binaries/apache-maven-3.9.16-bin.zip.sha512)，壓縮檔 SHA-256 為 `5AF3B743DD8B876B5C45DA33B676251E5F1687712644ABB4EE519CA56E1D89CE`。準備這兩份儲存庫時以 HTTPS 存取 Maven Central，採嚴格校驗，在自建無相依範例執行到 `test-compile`，另以 JDK 打包測試 JAR。resources 外掛固定 3.4.0，compiler 分別為 3.14.1、3.15.0，複製後各核對 217、229 筆 SHA-256。前者不含 3.15.0。

## 匯入結果

| 案例 | 實際結果 |
| --- | --- |
| 只備 3.14.1，POM 指定 3.14.1 | 主程式收到型別錯誤與 `var` 無法辨認的診斷，定義、補全及兩種用法清單皆可用。兩份清單各有三筆。 |
| 只備 3.14.1，POM 未指定版本 | 服務要求 3.15.0，POM 回報離線缺少外掛。觀測期間未收到主程式診斷，定義、補全和用法查詢都沒有結果。 |
| 備有 3.15.0 與自製的 `lab:probe:1.0` | `Tools.gre` 查得 `green` 和 `greet`。Ctrl+B 開啟唯讀的反編譯內容，游標在 `greet` 宣告行的 `public`，Ctrl+Alt+Left 返回。 |
| 同上，缺少自製相依套件 | POM 回報 `Offline / Missing artifact lab:probe:jar:1.0`。主程式回報匯入和類別錯誤，無法查得 `Tools.greet`。專案內的 `Helper` 仍可查得定義、補全和用法。 |
| 根 POM 宣告 `core`、`app`，後者依賴前者 | Ctrl+B 從 `app` 的主程式跳到 `core` 的 `Helper.java` 第 2 行，可返回。兩種用法清單各三筆。 |
| 執行中修改 POM 加入已備妥的自製相依套件 | 寫入兩秒後仍查不到定義。發出 [`java/projectConfigurationsUpdate`](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/lsp/JavaProtocolExtensions.java#L58-L77)，`identifiers` 陣列中只提供根 POM 的 `uri`。約 0.76 秒後收到排除匯入與類別錯誤的診斷。四秒後重查，定義與兩個候選都已恢復。 |
| [生命週期對應](https://eclipse.dev/m2e/documentation/m2e-execution-not-covered.html)，自動建置關、開各一輪 | 在 `generate-resources` 階段配置 [`copy-resources`](https://maven.apache.org/plugins/maven-resources-plugin/examples/copy-resources.html)，設 `runOnConfiguration=true`、`runOnIncremental=false`。兩輪皆把範例文字複製到 `target/test-marker/input.txt`。 |
| 自製註解處理器，自動建置關、開各一輪 | 以服務提供者檔宣告處理器，放入一般相依 JAR。先用獨立的 `javac -proc:only` 確認會寫出標記。關閉時有生成來源目錄，未見標記。開啟時 `target/classes` 與 `target/test-classes` 都產生 `annotation-marker.txt`。 |

後兩組在開啟自動建置時，皆產生類別檔，也收到未開啟的 `SampleTest.java` 型別錯誤。關閉時未見這兩項，兩種用法清單仍各列三筆。

十輪結束時，專案內都新增了 `target` 目錄，多模組案例分別位於 `app` 與 `core`，未見 `.project`、`.classpath`、`.settings` 或 `.factorypath`。前兩輪各在儲存庫副本新增八個 `m2e-lastUpdated.properties`。離線匯入仍會寫入儲存庫。

## 補充對照

- **多模組重新載入**。在 `d25f441` 的工作台沿用上述試驗方式，根 POM 宣告 `app`、`core`，前者引用後者。第 11.036 秒只改 `app/pom.xml` 加入本機已有的 `lab:probe:1.0`，第 13.083 秒仍查不到 `Tools.greet`，此時只通知服務更新根 POM。第 13.485 秒收到空的 `app/pom.xml` 診斷，13.520 秒收到 `ProjectStatus` 的 `OK`，13.935 秒主程式的匯入和類別錯誤消失。第 21.240 秒重查可定位 JAR 內的定義，21.252 秒取得 `green` 和 `greet` 兩筆補全。未驗證增刪模組。
- **鏡像識別**。依 [Maven Resolver 的來源限制](https://maven.apache.org/resolver/local-repository.html)設計三個離線樣本。只在 3.15.0 測試庫的新副本，把 63 份 `_remote.repositories` 的 83 筆 `central` 改為 `lab-mirror` 模擬不同來源。未配置鏡像時，已有的 compiler 仍被回報為缺件，主程式沒有診斷、定義、補全和用法。改以 `lab-mirror` 鏡像所有儲存庫，網址分別填 Maven Central 和 `https://maven.invalid/`，兩輪皆恢復。未實測公司鏡像或認證。
- **模組範圍**。分別在根 POM 列入和略去 `app`，都取得 `language/status` 的 `ServiceReady`。對同一相對路徑的主程式執行 [`java.project.getSettings`](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/JDTDelegateCommandHandler.java#L97-L98)，列入時回傳 Maven 專案性質和來源目錄，略去時回覆 `sample does not exist`。只看服務就緒狀態，無法判斷目前檔案是否已納入專案。
- **錯誤時序**。未配置鏡像的樣本在 5.903 秒收到 `ServiceReady`，5.973 秒才收到 POM 的外掛錯誤。須持續接收後續診斷。另一次重測重新載入時，13.270 秒送出通知，13.722 秒收到 `ProjectStatus` 的 `OK`，14.118 秒收到更新後的主程式診斷。

## 連線與寫入限制

- 十組主要對照自 JVM 啟動記錄 JFR 各 25 秒，重新載入案例為 36 秒。Socket 讀寫門檻均為 0，另記錄 TLS 交握。這些時段未見對外連線。開啟缺少原始碼的相依 JAR 和重新載入後查詢同一類別的兩輪，各記錄一次對 `127.0.0.1` 的讀取與寫入，每次 16 位元組。其他八輪未見 Socket 讀寫。十輪皆無 TLS 交握。
- 前述兩輪日誌各有一次 `MavenCentralIdentifier.find` 的連線例外。核對本機服務套件及 [JDT LS 1.61.0 的來源查找順序](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/managers/MavenSourceDownloader.java#L67-L77)，JAR 內的 Maven 資訊不足時會嘗試[用 SHA-1 查詢 Maven Central](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/managers/MavenCentralIdentifier.java#L44-L108)。此處的 `downloadSources=false` 沒有阻止查詢嘗試。
- 十輪的 Buildship 日誌各記錄一次 `UnknownHostException: services.gradle.org`，快取內未見 `versions.json`。[名稱解析限制](../lisp/sd-leaf-java-lsp.md#名稱解析)不涵蓋直接 IP、原生網路與子行程。JFR 只觀察受測 JVM，不能據此保證沒有其他連線。

## 早期試驗與執行審核

早期以空的離線儲存庫測試，握手後等待主程式診斷 30 秒逾時。未調整中繼資料位置時，在專案發現 `.project`、`.settings` 和 `target`。改以 JVM 參數調整位置後，只新增 `target`，缺少外掛的問題仍在。修正名稱解析前，JFR 曾錄到對 `services.gradle.org` 的連線，未查明傳送內容。早期另有 JFR 空檔，不列為網路證據。

環境的自動審核兩次回報 `blocked by policy`，未說明細項。第一次是合併建立範例 JAR、啟動工作台及查詢測試 JVM 的 TCP 連線，第二次是準備自製 JAR 的命令。未查詢 TCP 連線表。重新送審前已另行建立無相依套件的範例、啟動工作台和 Java 服務、以 JFR 記錄受測行程。其後把 Maven 下載、校驗、啟動 Maven 與 Java、製作自建 JAR 及 JFR 觀察列在同一命令，通過後才據此準備外掛庫。第二份儲存庫沿用重新核對的壓縮檔，另以完整命令執行。
