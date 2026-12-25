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

## 修正外掛版本後的文件同步

以 `b86afae` 為基底，測試開發中的 [Java 語言服務](../lisp/sd-leaf-java-lsp.md)（自動補送文件之前）。使用工作區檢查取得待確認選項，核對隔離位置及尚未連線後授權。每輪重新建立暫存專案與快取，只備有 compiler 3.14.1。讓根 POM 先省略版本，觸發缺少 3.15.0 的建置計畫錯誤，再改為指定 3.14.1 並重新載入。

- 兩次都從查詢受阻變為已納入專案，能查到原有的跨檔定義。第一次確認納入後約 2 秒，Flymake 沒有列出原有的型別錯誤。第二次約 10 秒仍未列出，插入空白、送出文件變更後再等 3 秒也沒有。
- 另做三次對照。確認納入後，在第 71 行插入未儲存的 `boolean memoryOnly = 42;`，送出變更。約 1 秒後，對照組不再送出文件通知，另外兩組透過 Eglot 向同一服務依序送出 `didClose` 與 `didOpen`。編輯器分頁始終開啟。再等約 3.5 秒後檢查診斷。
- 將該行替換為 `String memoryOnly = Helper.hello(9);`，送出變更，約 2 秒後再檢查診斷、定義及補全。用工作台和服務的原生通知記錄核對。

| 對照 | 第一次檢查 | 改正第 71 行後 | 新增呼叫處的定義與補全 |
| --- | --- | --- | --- |
| 不補送 | 未收到主程式診斷 | 仍未收到 | 皆空 |
| 補送，兩輪結果一致 | 第 5、6、71 行各一筆 | 第 5、6 行各一筆 | 查到 `Helper.java`，補全含 `hello(int count)` |

兩輪補送前後，緩衝區、檔名、主模式、修改標記、游標、視窗起點、水平與垂直捲動位置、內容摘要與復原紀錄均保持不變。三輪對照的原始檔摘要均未改變。這些觀察證明該樣本的同步效果，不能據此判定服務內部原因。

另以多模組樣本先從根 POM 略去 `app`。開啟其主程式查詢設定，得到 `sample does not exist`。把 `app` 加回後要求重新載入，約 7 秒後仍顯示「無法確認」，未進行補送。這項試驗未能確認新增模組的支援。

## 父 POM 無法解析

另在根 POM 指定測試庫中不存在的父 POM `lab:unknown-parent:pom:1.0`，停用父檔相對路徑查找。服務傳回以 `Project build error: Non-resolvable parent POM` 開頭的錯誤，包含父 POM 座標與 `in offline mode`。另外查詢檔案設定得到 `-32001` 和 `sample does not exist`。

第二輪移除測試用父 POM 宣告後重新載入，服務清除 POM 錯誤。約 7 秒後檔案已納入且可查到原有跨檔定義，仍未收到主程式診斷。沿用第 71 行未儲存修改的試驗，補送文件後收到三筆診斷，修正後剩兩筆，新增呼叫的定義及補全均可用。編輯器狀態、復原紀錄和磁碟內容保持不變。

## 自動補送驗收

在工作台的 Java 語言服務加入自動補送後，重新建立隔離專案與快取。沿用前述工作區檢查與許可流程，記錄交給 Eglot 底層 `jsonrpc-notify` 的文件開關通知。觀察至工作台開始停止服務前。

| 情境 | 首次開啟後的通知 | 驗收結果 |
| --- | --- | --- |
| 修正編譯外掛版本 | 主程式先關閉再開啟一次 | 收到第 71 行未儲存的型別錯誤 |
| 移除無法解析的父 POM | 主程式先關閉再開啟一次 | 修正前同時顯示父 POM 座標與無法確認的原因，修正後收到第 71 行錯誤 |
| 修改 `app/pom.xml` 加入相依 JAR | 兩份文件都沒有額外通知 | 可查到 `Tools.greet` 定義及補全，從 `core` 查到 `app` 的用法 |
| 純 Java | 主程式沒有額外通知 | 定義與用法查詢均有結果，沒有 Maven 狀態 |

前兩項在要求重新載入前就加入第 71 行的修改。約 7 秒後核對，緩衝區內容、修改標記、主模式、游標、捲動位置與復原紀錄都保持不變。接著改為 `String memoryOnly = Helper.hello(9);`，只剩第 5、6 行的診斷。從新增呼叫能查到 `Helper.java`，補全含 `hello(int count)`，原始檔摘要未變。

## 查詢 Maven 執行期類別路徑

2026-12-25 在 `63c8191` 以 Windows Emacs 31.1、Microsoft JDK 21.0.13.1 和 JDT LS 1.61.0 做兩輪試驗。使用[量測腳本](../lisp/benchmark-maven.ps1)及其 [Emacs 測試程式](../lisp/benchmark-maven.el)的暫存副本，改為從工作台確認載入後查詢，不執行效能量測。每輪都使用新的合成專案與隔離目錄，路徑含中文和空白。離線儲存庫依清單逐一核對 229 筆 SHA-256，清單摘要見[量測記錄](../lisp/sd-leaf-maven-perf.md)。保持自動建置關閉，未要求建置或執行主程式。

根 POM 列出 `core` 和 `app`。後者相依前者，另直接相依 commons-io 2.11.0（compile）、slf4j-api 1.7.36（runtime）、javax.inject 1（test）與 commons-lang3 3.20.0（provided）。在 `app/src/main/java/demo/Main.java` 等候工作台完成匯入。匯入中向工作台取得服務時，得到「正在匯入 Maven」。匯入完成後，服務宣告支援 `java.project.getClasspaths`。

### 查詢格式與結果

透過 `workspace/executeCommand` 送出 `java.project.getClasspaths`。第一個引數是 Java 文件的 URI。第一輪將第二個引數直接傳成 JSON 物件，收到 `-32001`，訊息指出 `options` 為空，無法讀取 `scope`。第二輪以 `json-serialize` 把選項編成字串後成功。例如查詢一般執行範圍時，Emacs Lisp 建立引數的方式如下。

```elisp
(vector (eglot-path-to-uri buffer-file-name)
        (json-serialize '(:scope "runtime")))
```

下表依第二輪首次匯入後的回傳順序列出 `classpaths`。目錄相對於工作台根目錄，JAR 省略儲存庫路徑及版本。

| 模組 | scope | 路徑順序 |
| --- | --- | --- |
| app | runtime | `app/target/classes`、commons-io、slf4j-api、commons-lang3、`core/target/classes` |
| app | test | `app/target/test-classes`、`app/target/classes`、commons-io、slf4j-api、javax.inject、commons-lang3、`core/target/classes` |
| core | runtime | `core/target/classes` |
| core | test | `core/target/test-classes`、`core/target/classes` |

- `projectRoot` 是各模組的檔案 URI，`modulepaths` 都是空陣列。類別路徑為 Windows 完整路徑，保留中文與空白。各清單內無重複，試驗結束後核對所有項目均存在。查詢兩個子模組以外的 `other/Outside.java` 時收到 `-32001`，提示啟動設定引用不存在的專案 `sample`。
- **runtime 仍包含 provided 的 commons-lang3**。[Maven 相依範圍說明](https://maven.apache.org/guides/introduction/introduction-to-dependency-mechanism.html#dependency-scope)將 provided 排除在執行期類別路徑之外。不能把這次回傳的清單直接視為 Maven 的執行期範圍。
- `java.project.getSettings` 回報各模組的 `target/classes`、本次 JDK 目錄，以及來源、目標和相容版本 1.8。`release` 為 `disabled`。來源清單包含尚未建立的生成來源目錄。

### 空目錄與舊路徑

- 匯入前後比對，專案只多出各模組的 `target` 及其下空的 `classes` 與 `test-classes`。匯入完成後、查詢前取得的目錄與檔案清單及檔案內容 SHA-256，和查詢結束再等 1.5 秒的結果相同。沒有類別檔。
- 在磁碟上的 `app/pom.xml` 加入 ASM 9.9.1，等 1.5 秒再查。工作台仍顯示「已納入 Maven 專案」，兩種範圍都回傳舊清單。從工作台重新同步後，兩者才在 commons-io 前列出 ASM。**「已納入」不能證明類別路徑已反映最新的 POM。**
- 兩輪日誌均出現既有的 `services.gradle.org` 名稱解析失敗。本次未做 JFR，不能據此判斷有無其他連線。結果只適用於本次 Maven 樣本。

## 手動建置的範圍與副作用

2026-12-25 在 `ece91fd` 沿用上述查詢試驗的工具版本、工作台匯入流程、離線儲存庫和雙模組結構。三輪各用新建的暫存專案。`app` 模組的主類別 `demo.Main` 引用 `core` 的 `demo.Helper`，另有 `app` 的 `AppTest` 及 `src/main/resources/message.txt`。透過 Eglot 向已載入的 JDT LS 手動要求建置，記錄專案目錄、檔案內容 SHA-256 與回覆。沒有執行主程式或測試。

### 相依範圍

第一輪另向 `java.project.getSettings` 查詢 `org.eclipse.jdt.ls.core.classpathEntries`。四個 JAR 的 `kind` 都是 1，以完整路徑比對前述 `runtime` 回覆。`attributes` 內的 `maven.scope` 能區分本例的四種範圍。

| JAR | maven.scope | test 屬性 | 出現在 runtime |
| --- | --- | --- | --- |
| commons-io | compile | 無 | 是 |
| slf4j-api | runtime | `"true"` | 是 |
| javax.inject | test | `"true"` | 否 |
| commons-lang3 | provided | 無 | 是 |

只依 `test` 屬性排除相依項目會漏掉 slf4j-api。相依模組 `core` 的項目為 `kind=2`、路徑 `\core`、範圍 compile，路徑與回傳的類別目錄不同。未驗證間接相依或同名模組。

### 建置要求與回覆

`java/buildProjects` 的 `identifiers` 傳入來源文件的 URI 物件陣列，`isFullBuild` 為假時增量建置，為真時先清理再完整建置。核對本機 JDT LS 1.61.0 的 `BuildWorkspaceHandler`，呼叫 [IWorkspace.build](https://help.eclipse.org/latest/topic/org.eclipse.platform.doc.isv/reference/api/org/eclipse/core/resources/IWorkspace.html) 時開啟 `buildReferences`，會連帶建置參照圖可達的建置組態。建置後檢查錯誤標記時只走訪從要求解析出的專案。下表記錄收到的數值。依本機 `BuildWorkspaceStatus` 列舉順序，1 對應 `SUCCEED`，2 對應 `WITH_ERROR`。

第一輪依序進行。除另註外，只指定 `Main.java`，使用增量建置。

| 操作 | 回覆 | 檔案結果 |
| --- | --- | --- |
| 首次建置 | 1 | 產生 Main、Helper 及 AppTest 的類別檔。主程式輸出目錄中的 message.txt 與來源摘要相同。 |
| 在工作台編輯並儲存 Helper | 1 | Helper.class 含新字串 `EDIT_A`。 |
| 在 Helper 方法中引用未宣告的欄位 | 1 | Helper.class 已改變，含 `Unresolved compilation problem`。 |
| 保留相同錯誤，同時指定 Main 與 Helper 的來源檔，再另送 `java/buildWorkspace`，參數為假 | 各 2 | 兩次的 Helper.class 都和前一步摘要相同。 |
| 修正 Helper，同時指定兩個模組 | 1 | Helper.class 含修正後的 `OK_C`。 |
| 只在 AppTest 引用不存在的變數，再修正 | 2、1 | 出錯時 AppTest.class 仍存在且摘要改變，Main.class 摘要未變。 |
| 以 `damaged` 覆寫 Helper.class，依序增量、完整建置 | 各 1 | 增量保留損壞內容。完整建置恢復修正後的摘要。 |
| 在工作台外直接改寫 Helper.java，未主動通知服務，依序增量、完整建置 | 各 1 | 增量仍是舊的 `OK_C`。完整建置才含 `EXTERNAL_B`。 |

**只查主模組的成功回覆及類別檔是否存在，無法排除相依模組有編譯錯誤、輸出損壞或來源已變更。**

### 處理器、外掛及取消

第二輪在 `app` 加入自製註解處理器 JAR，以服務提供者檔登記，向編譯器指定的類別輸出位置寫入含時間的 `annotation-marker.txt`。另以 m2e 生命週期對應啟用 resources 3.4.0 的 `copy-resources`，設 `runOnConfiguration=false`、`runOnIncremental=true`，將 `test-marker/input.txt` 複製到 `target/test-marker`。

- 匯入後未見兩者的輸出。首次增量建置後，主程式與測試類別目錄各有處理器標記，外掛也複製了輸入檔。
- 修改 Main 和外掛輸入再增量建置，主程式標記與複製內容都更新，測試標記摘要不變。再次修改外掛輸入後完整建置，兩個標記的摘要都改變，複製內容也更新。
- 在 Main 引用不存在的變數後，增量建置回覆 2，仍產生含 `Unresolved compilation problem` 的 Main.class。修正後回覆 1，類別檔含新字串。

第三輪讓處理器在寫出標記後等待 1.3 秒。三組操作都在完整建置出現新的主程式標記後執行。

- 再要求一次完整建置，兩次都回覆 1。從各自送出到收到回覆，分別為 2.74 秒和 5.30 秒。
- 以建置要求的識別碼傳送 `$/cancelRequest`，收到錯誤碼 -32800。回覆後再等 4 秒，仍有 Helper.class 和部分標記，沒有 Main.class。
- 另一次停用工作台語言服務，收到錯誤碼 -1 和 `Server died`。5 秒後服務程序已結束，仍有 Helper.class 和部分標記，沒有 Main.class。工作台退出後核對本輪 Emacs 及 Java 的行程編號，兩者均已退出，未見兩者的直接子程序。

三輪的日誌都出現 `services.gradle.org` 名稱解析失敗。未做 JFR，不能判斷有無其他連線。建置會寫入專案，取消不會還原先前的輸出。以上結果不涵蓋 Gradle。

## 外部變更與增量建置

2026-12-25 在 `fd8a4d1` 沿用上述 Maven 雙模組樣本與工具版本。關閉自動建置。工作台在 [Eglot 服務](../lisp/traceforge-service.el)宣告不支援動態註冊檔案監看，並忽略服務額外要求的監看登記。以下用暫存試驗程式主動傳送 `workspace/didChangeWatchedFiles`，不經工作台儲存來源檔。以下檔案事件與重新同步兩組試驗的增量建置均指定 Main 與 Helper 兩份來源的 URI。

### 檔案事件

先從磁碟在 `core` 新增一份 Java 來源，在 `app` 新增一份資源。以同一通知傳送兩個事件，Java 在前，立即送出建置要求。收到回覆後等 0.6 秒才核對輸出。接著以同樣流程修改再刪除兩份檔案。三次都回覆 1，類別檔的內容或刪除結果也都正確。資源檔在新增時沒有複製，修改時出現正確內容，刪除時輸出卻仍保留。

為分辨順序和事件種類的影響，每組使用新專案，先建置一次，再依序使用五個不同檔名。Java 變更在 `core/src/main/java/demo`，資源變更在 `app/src/main/resources`。新增與修改檢查類別檔內的字串及資源內容，刪除檢查原有輸出是否消失。下表列出輸出正確的次數，每格滿分 5。第二次建置沒有重送通知。

| 變更 | 新增 | 修改 | 刪除 |
| --- | --- | --- | --- |
| 只通知 Java，立即建置 | 5 | 5 | 5 |
| 只通知資源，立即建置 | 5 | 5 | 5 |
| Java 在前，立即建置，兩者皆正確 | 4 | 4 | 1 |
| 資源在前，立即建置，兩者皆正確 | 4 | 4 | 0 |
| 以上各組再建置一次 | 各 5 | 各 5 | 各 5 |
| 只通知 Java，等 1.5 秒再建置 | 5 | 5 | 5 |
| 只通知資源，等 1.5 秒再建置 | 5 | 5 | 5 |

檔案事件組的建置都回覆 1，輸出核對失敗的都是同一通知中的第二份檔案。兩種順序都曾發生，不能歸因於資源格式。每次只通知一份檔案時，立即建置就已全部正確，延遲組無法證明多份檔案都能在 1.5 秒內處理完成。

本機 JDT LS 1.61.0 的 `WorkspaceEventsHandler` 將事件排入佇列，由另一條執行緒取出處理。通知沒有處理完成的回覆。在 `JDTLanguageServer.buildProjects` 與 `BuildWorkspaceHandler.buildProjects` 未找到等候這批事件完成的步驟。`BuildWorkspaceHandler.buildWorkspace` 未見建置前主動重新整理全部專案檔案的步驟。這與觀察到的時序差異相符，但沒有量到服務實際取出每個事件的時間。固定等待與重複建置都不能保證下一次的結果。

### 重新同步後建置

另一輪不送檔案通知，改由工作台觸發 `java/projectConfigurationsUpdate`。每次只操作一個 Java 或資源檔，分別新增、修改、刪除，各重複 5 次。另以一批新增 100 份 Java 和 100 份資源。每次等候本輪匯入狀態及文件歸屬核對完成後立即建置。確認仍是原來的服務、工作台的同步輪次已更換，並記錄送出的通知和收到的 `language/status`。

- 31 次都回覆 1，收到回覆時和再等半秒後核對的 230 個輸出變更都正確。從觸發同步到收到建置回覆，30 次單檔操作的中位數為 1.026 秒，範圍為 0.986 至 1.149 秒。200 檔那次為 1.620 秒。此處是個別試驗記錄，並非工作台效能驗收。
- 每次都依序觀察到同步通知、`Updating project configurations...` 和 `ProjectStatus:OK`。其中 2 次文件歸屬先於 `ProjectStatus` 確認，另 29 次順序相反。`ProjectStatus` 沒有附帶本次同步要求的識別碼。這次依序發出的要求都取得新內容，不能由此推論重疊通知時也能判斷狀態屬於哪一次同步。
- 這輪另用 `copy-resources` 檢查外掛副作用，設 `runOnConfiguration=true`、`runOnIncremental=false`。每次同步前另寫入不同的標記，31 次輸出都與當次標記相同。這證明每次都發生複製，無法由檔案摘要判定外掛被呼叫的確切次數。

### 間接相依與啟動路徑

另加第三個模組，讓 `app` 引用 `core`，`core` 再引用 `lib`。

- `java.project.getAll` 回傳三個模組的目錄 URI。以目錄 URI 查詢 `getClasspaths`，`app` 的清單包括另外兩個模組的類別目錄，`core` 包含 `lib`，`lib` 只有自己。以三個模組目錄的 URI 指定增量建置，首次回覆 1。只在 `lib` 的方法內引入編譯錯誤時回覆 2，修正後回覆 1。
- 將修正後三份主程式類別檔複製到新目錄，逐檔核對摘要。從該處以相對類別路徑 `app\target\classes;core\target\classes;lib\target\classes` 直接執行合成的 `demo.Main`，沒有透過工作台或加入範例未使用的 JAR。Microsoft JDK 21.0.13.1 和 IDEA 隨附的 JetBrains Runtime 25.0.5.1 在 `ascii` 和 `模組 專案` 都印出 `HelloTraceOK_C` 並以 0 結束。
- 改用 `folder 😀` 或 `模組 專案 😀`，兩者都以 1 結束。JDK 21 回報 `Error decoding percent encoded characters`，JetBrains Runtime 25 回報 `ClassNotFoundException: demo.Main`。本例不能藉由相對路徑避開目錄中的表情符號。這項測試未在含表情符號的路徑啟動 JDT LS。

### 未變更與中斷後重試

用前述延時處理器和外掛的雙模組樣本，增量建置時同時指定兩個模組的來源檔 URI，中斷完整建置時只指定 Main.java 的 URI。初次建置後不修改檔案，連續三次增量建置都回覆 1，從要求到回覆約為 11、7、7 毫秒。主程式與測試的處理器標記摘要均不變，監看 `app/target/test-marker` 未收到寫入事件。只能確認沒觀察到新的輸出，無法判定外掛是否重新執行。

- 中途取消完整建置收到 -32800。當時缺少 Main.class，再做增量建置回覆 1，約 2.66 秒，補回的 Main.class 與初次建置摘要一致。
- 另一輪在完整建置途中停用語言服務，收到 -1。結束該工作台後，在同一份隔離專案開新工作台並確認載入。匯入後仍缺少 Main.class 及 AppTest.class。再做增量建置回覆 1，兩份檔案都恢復到中斷前的摘要。

這些試驗只核對合成專案的特定輸出。沒有做 JFR，不能據此判斷是否有其他連線。

## 執行前檔案檢查成本

2026-12-25，在 Windows 原生 GUI Emacs 31.1 以 `-Q` 執行暫存量測程式，不啟動語言服務或建置。樣本按 10 個模組的目錄結構配置，每個模組有 1,000 份 Java 來源、100 份資源，單檔約 1 KiB。根目錄和每個模組各有一份內容為 `<project/>` 的 POM，每份 10 位元組。只測試檔案存取，未驗證這些檔案能否建置。

每輪依下表順序在同一行程同步執行。每項開始前先回收記憶體，該次回收時間不計入。量測期間將 `gc-cons-threshold` 設為 32 MiB，期間若發生回收則計入。時間單位為毫秒。

| 檢查 | 第 1 輪 | 第 2 輪 | 第 3 輪 | 第 4 輪 |
| --- | ---: | ---: | ---: | ---: |
| 直接讀取 11 份 POM 並計算 SHA-256 | 8.86 | 1.07 | 0.71 | 0.71 |
| 列舉並記錄 11,011 份檔案的大小與修改時間 | 350.67 | 341.95 | 341.80 | 346.63 |
| 列舉並逐檔讀取 11,011 份檔案、計算 SHA-256 | 10,624.56 | 840.86 | 864.73 | 830.47 |

列舉使用 `directory-files-and-attributes`。讀取內容時使用 `insert-file-contents-literally`，再以 `secure-hash` 計算摘要。全部檔案的雜湊組先將暫存緩衝區設為單位元組，POM 組未另外設定。各輪均未修改檔案。未查明首次讀取全部內容較慢的原因。只列檔案屬性也超過 150 毫秒，不適合在按鍵處理中同步完成。只比較大小與修改時間也無法識別內容不同但這兩項相同的檔案。這些數字不代表真實專案的同步、建置或啟動時間。

## 執行前同步耗時

在 Windows 原生 Emacs 31.1、JDT LS 1.61.0 與 Microsoft JDK 21 的隔離工作台，初次匯入後連續要求同步。從呼叫 [Maven 同步介面](../lisp/sd-leaf-java-lsp.md) 到收到可用的建置資料計時，不含初次匯入、建置與啟動。雙模組專案有 4 份 Java 檔。十模組專案有 10,000 份 Java 檔及 1,000 份資源。各組內不修改專案內容。

比較修正停止服務時可能遺失回呼之前與之後的兩版。每組 6 次，首次另列，單位為毫秒。24 次都收到同一組內原服務的新輪次資料，狀態為 `done`，沒有排除樣本。

| 版本 | 模組數 | 首次 | 後五次最小值 | 後五次中位數 | 後五次最大值 |
|---|---:|---:|---:|---:|---:|
| 修正前 | 2 | 1148.814 | 962.427 | 1011.097 | 1046.366 |
| 修正前 | 10 | 2616.592 | 2394.794 | 2400.756 | 2471.403 |
| 修正後 | 2 | 1467.268 | 1259.689 | 1305.846 | 1347.172 |
| 修正後 | 10 | 3769.033 | 2497.322 | 2625.291 | 3428.96 |

十模組修正後的後五次中位數為 2.625 秒，低於評估每次執行前是否都要重新同步所用的 3 秒門檻。首次為 3.769 秒，後五次中有兩次也超過 3 秒，最長 3.429 秒。量測期間另有隔離的 GUI 測試執行，無法從這些樣本判定兩版耗時不同的原因。

## 連線與寫入限制

- 十組主要對照自 JVM 啟動記錄 JFR 各 25 秒，重新載入案例為 36 秒。Socket 讀寫門檻均為 0，另記錄 TLS 交握。這些時段未見對外連線。開啟缺少原始碼的相依 JAR 和重新載入後查詢同一類別的兩輪，各記錄一次對 `127.0.0.1` 的讀取與寫入，每次 16 位元組。其他八輪未見 Socket 讀寫。十輪皆無 TLS 交握。
- 前述兩輪日誌各有一次 `MavenCentralIdentifier.find` 的連線例外。核對本機服務套件及 [JDT LS 1.61.0 的來源查找順序](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/managers/MavenSourceDownloader.java#L67-L77)，JAR 內的 Maven 資訊不足時會嘗試[用 SHA-1 查詢 Maven Central](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/managers/MavenCentralIdentifier.java#L44-L108)。此處的 `downloadSources=false` 沒有阻止查詢嘗試。
- 十輪的 Buildship 日誌各記錄一次 `UnknownHostException: services.gradle.org`，快取內未見 `versions.json`。[名稱解析限制](../lisp/sd-leaf-java-lsp.md#名稱解析)不涵蓋直接 IP、原生網路與子行程。JFR 只觀察受測 JVM，不能據此保證沒有其他連線。

## 早期試驗與執行審核

早期以空的離線儲存庫測試，握手後等待主程式診斷 30 秒逾時。未調整中繼資料位置時，在專案發現 `.project`、`.settings` 和 `target`。改以 JVM 參數調整位置後，只新增 `target`，缺少外掛的問題仍在。修正名稱解析前，JFR 曾錄到對 `services.gradle.org` 的連線，未查明傳送內容。早期另有 JFR 空檔，不列為網路證據。

環境的自動審核兩次回報 `blocked by policy`，未說明細項。第一次是合併建立範例 JAR、啟動工作台及查詢測試 JVM 的 TCP 連線，第二次是準備自製 JAR 的命令。未查詢 TCP 連線表。重新送審前已另行建立無相依套件的範例、啟動工作台和 Java 服務、以 JFR 記錄受測行程。其後把 Maven 下載、校驗、啟動 Maven 與 Java、製作自建 JAR 及 JFR 觀察列在同一命令，通過後才據此準備外掛庫。第二份儲存庫沿用重新核對的壓縮檔，另以完整命令執行。
