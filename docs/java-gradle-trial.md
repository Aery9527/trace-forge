# Gradle 離線匯入試驗

在 Windows 原生 Emacs 31.1 GUI 使用內建 Eglot、Microsoft JDK 21.0.13.1、JDT LS 1.61.0 及內附的 Buildship 3.1.12。**只做專案匯入就會執行建置腳本、寫入檔案及啟動 Gradle 背景行程。** 試驗以 `b355f78` 的安裝檢查核對 JDT LS，使用獨立的 Emacs 測試程式。未經過工作台、信任流程、動作或產品鍵位。

## 來源與隔離

- Gradle 8.5 來源為本機既有 Wrapper 快取，未做官方校驗。逐輪檢查原目錄及副本的重解析點、`init.d`（僅有 `readme.txt`）與 262 個檔案的相對路徑和 SHA-256。清單另存在各輪暫存目錄的 `manifest.txt`。基本案例的清單 SHA-256 為 `E35ECF69348356484E25818C4873A0BA8CF5046CE6975A94BD71D18E80B45427`。副本一致不能證明來源可信。
- 每輪在新的暫存目錄建立中文名稱的專案、JDT LS 副本與設定、工作區、使用者目錄、Gradle 使用者目錄與暫存區。兩個 JVM 都指定只列 localhost 的 `jdk.net.hosts.file`。以 `-Djava.import.generatesMetadataFilesAtProjectRoot=false` 避免將 IDE 中繼資料寫入專案根。
- 在 `java.import.gradle` 指定本機分發版的 `home`、`user.home`、`java.home` 及 JVM 參數，不設版本，關閉 Wrapper 和註解處理。設 `offline.enabled=true` 及 `arguments=["--offline"]`。停用 Maven、自動建置、建置配置自動更新及額外的 Android、Protobuf、AspectJ、Kotlin、Groovy、Scala 支援。
- `GRADLE_USER_HOME` 指向本輪專用目錄，內建 `gradle.properties` 設定閒置時限 15 秒、最多兩個工作執行緒及關閉 Java 工具鏈自動偵測和下載。初始化的 `projectConfigurations` 只列根建置檔，沒有根建置檔時列根設定檔。以 `Main.java` 作為 `triggerFiles`。
- 合成腳本主動在專案外的本輪目錄寫出標記。核對實際分發版、離線狀態、JVM 參數與目錄、初始化腳本、PID 和時間。再比對行程命令列、啟動時間及 daemon 日誌中的工作目錄、時限與退出原因。預留 60 秒等待自然退出。

## 結果

根專案含 `app` 與 `core`，前者引用後者。以 Java 8 為目標，在主程式把字串指定給整數並使用 `var`。除另述外使用 Groovy DSL。各列為獨立試驗。

| 案例 | 觀測結果 |
| --- | --- |
| 根 `settings.gradle` 和 `build.gradle` | 兩模組的編譯器來源與相容等級均為 1.8。收到型別不符及 `var` 無法解析兩項診斷。從 `app` 查得 `core` 的 `Helper.java` 定義與 `hello()`、`help()` 補全。 |
| 另加 `app/src/test/java/demo/Usage.java` | 開啟測試檔前後，查詢 `Helper.hello` 用法均回傳主程式與測試檔各一筆。`java.project.getSettings` 在兩檔都回傳 `org.eclipse.buildship.core.gradleprojectnature` 和兩個來源目錄。 |
| 加入 Wrapper 設定，第一次 | 只有 `gradle-wrapper.properties`，網址指向 `https://gradle.invalid/distributions/gradle-8.0-bin.zip`。腳本標記為 8.5。服務有回應，但第 96 秒測試程式仍未確認 Eglot 接管主程式，失敗退出。 |
| 新增本機 JAR 相依 | 以 `javac -proc:none --release 8` 及 `jar` 製作專案外的 `tools.jar`。初始無法解析 `lib` 與 `Tools`。改根建置檔，替 `app` 加上 `implementation files(rootProject.file('../tools.jar'))`，以根建置檔 URI 發送 `java/projectConfigurationsUpdate`。標記時間更新，約 0.98 秒後這兩項診斷消失，原有兩項仍在。約六秒後重查，定義指向 `jdt://contents/tools.jar/` 內的類別，補全含 `greet()`、`green()`。 |
| 根只有 `settings.gradle` | 兩個子目錄各有 `build.gradle`。主程式兩項診斷、跨模組定義和補全均符合基本案例。 |
| 根 `settings.gradle.kts` 和 `build.gradle.kts` | 同樣取得兩項診斷、定義及補全。測試的是 Kotlin DSL 所描述的 Java 專案，未查詢 Kotlin 原始碼。 |
| 空的本機套件庫 | 未開啟的 `build.gradle` 收到 `Unresolved dependency: lab:empty:0.0.1`。主程式另有匯入錯誤，仍有 Gradle 專案性質，跨模組定義和補全仍可用。 |
| 專案嘗試改寫設定 | 專案的 `gradle.properties` 將閒置時限改為 25 秒，並以 `org.gradle.jvmargs` 指定另一暫存區與 `-Dtraceforge.override=test`。實際仍是 15 秒與原指定暫存區，未見該自訂參數。 |
| 相同 Wrapper 設定，重測 | 限定測試專案的偵測範圍並明確選取主程式，這次未用到重綁。取得 Gradle 專案性質、兩項診斷、定義與補全。第一次接管失敗的原因未確認。 |

基本案例開啟檔案監看時出現 Windows `FIND` 參數錯誤，第二輪停用動態監看註冊後未見。兩輪都收到服務診斷，但查詢 Flymake 時沒有結果。後續比照工作台將服務回傳的本機 URI 轉為開啟文件的 URI，例如磁碟機和中文分別從 `C:`、`專案` 變為 `c%3A`、`%E5%B0%88%E6%A1%88`。本機 JAR 案例及後續各輪均能從 Flymake 讀到診斷。未單獨驗證因果關係。

## 行程、寫入與網路

九輪的標記都是本輪副本、版本 8.5、離線為真。未見 `wrapper/dists`。兩個注入的腳本分別為 JDT LS 設定下的 `gradle/init/init.gradle` 和工作區 Buildship 的 `init.d/eclipsePlugin.gradle`。每輪 daemon 均因閒置退出，沒有強制停止。基本案例從完成工作到記錄停止約 16.5 秒。除主動修改建置檔外，專案內新增的檔案都在 `.gradle`，Kotlin DSL 為 11 檔，其餘各 10 檔。未見 IDE 設定檔或編譯產物。

以 Java Flight Recorder 分別記錄兩個 JVM。下表是記錄時長（秒）及 SocketRead、SocketWrite 事件數，依序以斜線分隔。各份記錄的 TLSHandshake 都是零。

| 案例 | JDT LS | Gradle daemon |
| --- | --- | --- |
| 基本 | 21 / 765 / 4 | 21 / 10 / 1304 |
| 測試來源 | 21 / 790 / 4 | 21 / 10 / 1304 |
| Wrapper 第一次 | 96 / 789 / 4 | 21 / 10 / 1304 |
| 本機 JAR | 23 / 1319 / 8 | 31 / 19 / 2585 |
| 根只有設定檔 | 18 / 769 / 4 | 21 / 10 / 1306 |
| Kotlin DSL | 28 / 970 / 4 | 41 / 10 / 1574 |
| 缺件 | 18 / 759 / 4 | 21 / 10 / 1285 |
| 專案改寫設定 | 18 / 785 / 4 | 21 / 10 / 1304 |
| Wrapper 重測 | 18 / 747 / 4 | 21 / 10 / 1304 |

可辨認的 IP 只有 `127.0.0.1`，另有 `[]` 和本機通訊端路徑。FileWrite 事件可辨認的檔案路徑都在各輪暫存目錄內，另有無法判讀的 `N\A`。九輪服務日誌都出現 `UnknownHostException: services.gradle.org`。觀測期間未見對外連線，無法排除未記錄的活動。兩個 JVM 的名稱解析設定無法約束任意腳本、直接 IP、原生程式或其他行程。

Gradle 的 [Tooling API](https://docs.gradle.org/current/userguide/tooling_api.html) 使用 daemon，[閒置時限](https://docs.gradle.org/current/userguide/project_properties.html)控制它在無工作時的存留時間。[離線模式](https://docs.gradle.org/current/userguide/dependency_caching.html)限制相依解析，不能隔離建置腳本。以上為現行版文件，8.5 行為以本機實測為準。

## 補充試驗

以 `d6c5f95` 的安裝檢查，沿用上述獨立測試方式。另用 `javap` 檢視本機 Gradle 8.5 的 `BuildLayoutFactory.getLayoutFor`。啟用向上搜尋且目前目錄沒有設定檔時，程式會檢查上層。未實測 Buildship 在缺少根設定檔時會選用哪一份設定。

### 建置腳本修正後的文件同步

把記錄執行環境的程式移到根設定檔，讓 `build.gradle` 只有 `subprojects { def broken = }`，保持主程式分頁開啟。

- 第 11.072 秒收到 `ProjectStatus` 的 `WARNING`，11.087 秒收到 `ServiceReady`，11.120 秒收到指向**專案根目錄**的診斷。訊息含建置檔、第一行第 13 欄及語法錯誤。查詢文件歸屬回覆 `專案 does not exist`，定義、補全和 Flymake 診斷都沒有結果。
- 第 15.160 秒換回正確建置檔並發送 `java/projectConfigurationsUpdate`，16.721 秒根目錄診斷清空，16.944 秒收到 `ProjectStatus` 的 `OK`。23.189 秒查得 Gradle 專案性質，已能查到跨模組定義及補全，但 Flymake 仍沒有結果。
- 第 23.542 秒以 Eglot 在同一分頁依序送出 `didClose`、`didOpen`，24.697 秒收到兩項原有的 Java 診斷。28.579 秒 Flymake 也列出兩項，定義及補全仍正常。此輪未測未儲存的修改，也未測不補送而繼續等待的結果。

### 唯讀相依快取

依 [Gradle 現行版的相依快取說明](https://docs.gradle.org/current/userguide/dependency_caching.html) 製作兩份 `modules-2` 副本。只把 `GRADLE_RO_DEP_CACHE` 指向副本的上層目錄，未更動 Windows 存取權限。

1. 使用本機既有 Wrapper 快取中的 Gradle 8.5 與 9.3.0，均未做官方校驗。另核對 9.3.0 副本的 314 檔，清單 SHA-256 為 `DD5C3DE0E6E854C82EF8FE8BBAB606312A6D0C0AF858264F4B76EF1A9AF4E705`。9.3.0 只用於準備快取。
2. 每版各建一個臨時專案與使用者目錄，用 JDK 21 製作自訂 Java 8 JAR。以 `java.exe` 啟動該版 CLI，執行 `--no-daemon --no-watch-fs --console=plain help`。準備階段沒有加 `--offline`。建置腳本只在 `127.0.0.1` 的動態連接埠提供 `lab:tools:1.0`。每輪各收到一次 POM 和 JAR 的 GET，均回覆 200。核對取得的 JAR 與原檔相同，結束 HTTP 服務，確認一次性 daemon 已退出。
3. 排除 `*.lock` 和 `gc.properties` 後，複製到含中文與空白的路徑。以全新工作區及 Gradle 8.5 離線匯入，套件庫網址與建立該快取時相同。未設定快取的對照組沿用 8.5 準備時的網址。核對 daemon 的環境變數與 `app` 編譯用的相依路徑。

| 提供的快取 | 結果 |
| --- | --- |
| 8.5，`metadata-2.106` | 路徑指向副本的 `tools-1.0.jar`。可取得 `Tools.greet` 定義及 `greet()`、`green()` 補全。 |
| 未設定 | 建置檔回報 `Unresolved dependency: lab:tools:1.0`。查不到套件內的定義與補全。 |
| 9.3.0，`metadata-2.107` | daemon 收到副本路徑。建置檔、定義及補全的結果與未設定時相同。 |

三輪皆可查到 `core` 的定義與補全。兩份來源及各六個檔案的副本，前後檔案清單、大小及 SHA-256 均相同，副本未新增鎖檔。這組試驗只確認這兩個版本與一個套件的結果。

兩次準備各記錄 CLI 與一次性 daemon，腳本修正及三輪快取試驗各記錄 JDT LS 和 Gradle daemon。共十二份 JFR 的 TLSHandshake 皆為零，觀測期間可辨認的 IP 只有 `127.0.0.1`。四輪 JDT LS 日誌仍有 `UnknownHostException: services.gradle.org`，四個匯入用的 daemon 皆因閒置退出。

## 工作台語言服務試驗

在 `2e4da08` 加上開發中的 Java 語言服務，以 Windows 原生 Emacs 31.1 GUI 啟用 Gradle 辨認，通過工作區檢查後由測試程式確認選項。未使用操作介面。沿用前述 JDK、JDT LS 及 Gradle 8.5，Java 快取路徑含中文與空白。只在測試副本加入 JFR 參數。下列各輪另以測試程式改變啟動設定，核對 JVM 參數、腳本讀值和實際匯入結果。

| 啟動設定 | 觀察結果 |
| --- | --- |
| 只以 `jvmArguments` 指定三個路徑與最大堆積 | Gradle daemon 的啟動參數含專用暫存目錄與 `-Xmx1G`，未見 `user.home` 和 `jdk.net.hosts.file`。腳本確認使用者目錄不是專用目錄後中止。未核對名稱解析檔的執行期值，無法判定是否讀寫個人設定。 |
| 以 `JAVA_TOOL_OPTIONS` 另傳使用者目錄及名稱解析檔，每項用雙引號包住 | 初次匯入成功。重新同步時命令列將 `jvmArguments` 的三個路徑從空白處拆開，第一個後半段被當成類別名稱，出現 `ClassNotFoundException`。新 daemon 未能啟動，未確認拆分發生在哪個元件。 |
| 三個路徑改由 `JAVA_TOOL_OPTIONS` 傳遞，`jvmArguments` 只留堆積與測試錄製參數 | 專案的 `org.gradle.jvmargs` 另給暫存目錄，daemon 啟動參數有兩個 `java.io.tmpdir`，後者是專案指定的目錄。腳本讀到後者後中止。 |
| 另在專用 `gu/gradle.properties` 加入 `org.gradle.jvmargs=-Xmx1G` | 初次匯入時沒有套用專案的同名設定。同步時仍因找不到初始化腳本失敗。Buildship 保存的 `arguments` 包含 `--init-script` 和帶空白的暫存路徑。錯誤指向第一個空白之前的路徑。 |
| 另將 JDT LS 命令列的 `java.io.tmpdir` 改為同一目錄的 Windows 短名 | 初次匯入、同一 daemon 同步、daemon 閒置退出後同步、重用快取重啟 JDT LS 後同步皆成功。保存的 `--init-script` 路徑不含空白，未見第二份腳本路徑寫入 `arguments`。 |

以 `javap` 檢查本機 JDT LS 1.61.0。每次 `GradleProjectImporter.getGradleInitScriptArgs` 都會先取得 `/gradle/init/init.gradle`，再判斷額外支援選項。`GradleUtils.getGradleInitScript` 在資源檔路徑含空白時改用 `java.io.tmpdir` 下的副本。`addInitScriptToArgs` 將 `--init-script` 與腳本絕對路徑分別加入參數。

最後一輪使用含空白的分發目錄，JDK 目錄未含空白。兩個 JDT LS 行程、兩個 daemon，兩個 daemon 都因閒置退出。四次查詢都能取得 `Tools.greet` 的套件定義和補全。腳本共執行六次，皆確認離線、指定的分發目錄、Gradle 使用者目錄、三個專用路徑及 1 GiB 最大堆積。專案的 `org.gradle.jvmargs` 嘗試改寫三個路徑和堆積上限，另加自訂屬性，均未在 daemon 啟動參數中生效。三個長路徑仍以 `JAVA_TOOL_OPTIONS` 傳入，兩個 daemon 的實際暫存目錄屬性為同一目錄的短名。腳本另啟動的 Java 行程也取得三個專用路徑，不可據此推論其他腳本或外掛無法改寫設定。

第一輪兩份 JFR 都是空檔，無法判定連線。後四輪另指定錄製暫存目錄。核對 `jdk.InitialSystemProperty` 時，`jfr print` 顯示的中文無法辨讀，改以 CP950 比對記錄中屬性名稱後的路徑位元組及執行時讀值。最後一輪四份記錄中的三個啟動屬性都符合預期。後四輪共十份記錄的 TLSHandshake 皆為零，可辨認的通訊 IP 只有 `127.0.0.1`。這些記錄不涵蓋所有子行程或整段操作時間。

### 語言服務模組驗收

改由[產品程式](../lisp/traceforge-java-lsp.el)產生設定，只在啟動選項加入錄製參數。另做五輪 Windows 原生 GUI 驗證，辨認開關與匯入確認仍由測試程式操作。第一輪重做前述短名試驗。其餘四輪使用新的專案與快取。

- 初次匯入、沿用 daemon 同步、閒置退出後同步、重用同一快取重啟 JDT LS 後同步，都可查到 `Tools.greet` 的定義及補全。兩個 JDT LS 與兩個 daemon 的三個啟動屬性都指向專用位置，腳本六次執行均通過專案設定改寫檢查。
- 根目錄只有 `settings.gradle`，子模組各有自己的建置檔。只在 `app/build.gradle` 加入預置套件的來源和相依，通知根設定檔後，Java 的四項診斷減為兩項。`lib` 與 `Tools` 無法解析的訊息消失，套件定義與補全從無結果變為可用。
- Groovy 建置檔語法錯誤的診斷網址為 `file:///C:/…/專案/`，含尾斜線。主程式分頁保持開啟，在記憶體修正字串指派的錯誤，另加入將布林值指派給整數的錯誤。修正磁碟上的建置檔並同步後，原分頁仍有未儲存修改，磁碟上的 Java 檔案未變。Flymake 自動列出 `var` 和新增的型別錯誤，跨模組定義查詢恢復。
- Kotlin DSL 的根建置檔含 `val broken: Int = false`，提示包含檔名、第一行與布林值不符 `Int` 的原因。另一輪使用不存在的 Gradle 外掛，提示包含 `lab.nonexistent`、版本 `0.0.1` 及找不到外掛的說明。兩輪都收到根建置檔及根目錄的通知。

前兩輪的 daemon 都收到指定的唯讀相依快取。後三輪未指定，建置腳本確認 `GRADLE_RO_DEP_CACHE` 不存在。六個 daemon 都因閒置退出。十二份 JVM 記錄的 TLSHandshake 皆為零，可辨認的 IP 只有 `127.0.0.1`。各輪服務日誌均有 `UnknownHostException: services.gradle.org`。

### 工作台載入與同步

Windows 原生 Emacs 31.1 使用同一組工具版本與雙模組樣本。工作台有獨立的信任記錄、Gradle 分發目錄與相依快取副本。試驗程式信任本輪產生的專案，透過提示列的滑鼠命令與 Emacs 鍵盤巨集操作[載入視窗](../lisp/sd-leaf-maven.md)，未直接呼叫匯入授權介面。定義與補全透過 Eglot 查詢。這次沒有測試實體滑鼠或 Windows 傳遞快捷鍵。

- 開啟 `Main.java` 後顯示 **Load Gradle Project** 和 **Skip**。點載入再按 Esc，回到原分頁，沒有許可、服務連線或建置腳本執行記錄。重新開窗後按 Tab，等候超過一秒才按 Enter，服務確認檔案屬於 Gradle 專案。可查到另一個模組的 `Helper`，查不到外部套件的 `Tools.greet`。
- 在工作台的 `app/build.gradle` 加入套件來源與 `lab:tools:1.0`，按 Ctrl+S，再按 Ctrl+Shift+O。兩個按鍵分別執行儲存與共用同步，焦點仍在建置檔。切回原 Java 分頁後，四項診斷中與相依有關的兩項消失。定義指向唯讀副本中的 `tools-1.0.jar`，補全列出 `greet()` 和 `green()`。
- 停用建置操作後觀察三秒，選項、匯入狀態與共用鍵位均已撤除，沒有新增腳本執行記錄。兩次建置使用同一個 daemon，之後因閒置退出。相依副本六份檔案內容未變，沒有新增鎖檔。兩份 JFR 的 TLSHandshake 均為零，記錄到的通訊 IP 只有 `127.0.0.1`。服務日誌仍有 `UnknownHostException: services.gradle.org`。

上述結果取自完整跑完的第三輪。第一輪錄製探針在 Java 模組載入前展開欄位寫入，初始化失敗，沒有啟動 Java。第二輪改在產生命令後附加錄製參數，已驗證首次匯入，但探針誤讀空的定義陣列而提前結束。該輪 JDT LS 的 JFR 為空，不能據此判定連線。第三輪先檢查陣列是否為空，並等候錄製結束。

### 撤銷信任與 Kotlin DSL

在 `7c08229` 以相同的工作台操作方式執行兩輪。確認後由試驗程式將本輪合成專案的信任狀態改為預覽，再要求執行共用同步動作。兩輪均提示先信任專案。再觀察 21 秒，沒有新增啟動命令或同步要求，原有安全提示仍在，沒有恢復匯入選項或已納入狀態。未刻意注入遲到的服務回覆。

- Groovy 設定檔先寫入執行標記，再等待六秒。在首次匯入開始但尚未完成時撤銷信任，收到「Gradle 工作可能仍在進行」。撤銷前後都只有一筆執行標記，未送出重新載入。
- 使用含空白的 `JDK 21` 目錄副本、`settings.gradle.kts` 和 `build.gradle.kts`。首次匯入後只在根建置檔為子模組加入先前的相依，再儲存並同步。可查到套件定義和補全後撤銷信任。撤銷前後都只有兩筆執行標記，共送出一次重新載入。JDK 副本檔案摘要與原始目錄一致。這輪使用 Kotlin DSL 描述 Java 專案，未測試 Kotlin 原始碼。

各輪只觀察到一個 JDT LS 行程及一個 Gradle daemon，daemon 均因閒置退出。未產生 Wrapper 分發目錄，唯讀快取副本的六份檔案內容不變。Emacs 訊息、標準錯誤、JDT LS 及 daemon 日誌沒有出現 `FIND`，JDT LS 仍記錄 `UnknownHostException: services.gradle.org`。四份 JFR 的 TLSHandshake 皆為零，可辨認的通訊 IP 只有 `127.0.0.1`。Groovy 輪的 JDT LS 只錄製前六秒，Kotlin DSL 輪只錄製前 35 秒。

### IDEA 操作對照

依本機 IntelliJ IDEA 2026.3.2（IU-263.9005.84）的 `ExternalSystemActions.xml`、`ExternalSystemBundle.properties`、`ProjectRefreshAction` 與 Windows 鍵位，以及 JetBrains 文件比對。下表的「一致」只涵蓋已核對的項目，沒有在兩個應用程式中並排操作。

| 操作 | 一致 | 有差異 | 未實測 |
| --- | --- | --- | --- |
| 辨認專案 | 本機資源的建置系統名稱、專案名稱、Load Gradle Project、Skip | TraceForge 要求先開啟 Java 來源檔，略過後可用共用同步動作重新開窗 | IDEA 略過後的操作、提示位置及窄視窗 |
| 同步 | 本機動作 ID、預設 Ctrl+Shift+O、Sync Gradle Changes，見[官方同步說明](https://www.jetbrains.com/help/idea/work-with-gradle-projects.html) | IDEA 依待同步通知啟用此動作。TraceForge 沒有變更通知，也不因沒有通知而停用手動入口。顯示文件已納入時，可能還查不到新設定 | Windows 實體按鍵、輸入法與其他熱鍵衝突 |
| 分發目錄與許可 | [IDEA 設定](https://www.jetbrains.com/help/idea/gradle-settings.html)也可指定本機 Gradle | IDEA 預設建議使用 Wrapper。TraceForge 限定本機 8.5，另有本視窗的執行許可 | IDEA 的載入確認步驟和焦點順序 |
| 重新載入 | 儲存建置檔後能手動同步 | TraceForge 尚無[Gradle 工具視窗](https://www.jetbrains.com/help/idea/jetgradle-tool-window.html)、Sync All Gradle Projects 或自動同步設定 | IDEA 同步失敗後的狀態與改動還原後的通知 |

## Java 主類別執行試驗

在 `ca36500` 比較三種啟動方式。這是合成專案的試驗，工作台尚未提供 Gradle 執行入口。

### IDEA 的預設行為

[Gradle 設定](https://www.jetbrains.com/help/idea/gradle-settings.html)將 **Build and run using** 預設為 Gradle，Gradle JVM 預設使用專案 JDK。[Application 設定](https://www.jetbrains.com/help/idea/run-debug-configuration-java-application.html)的預設工作目錄為專案根目錄，應用程式使用模組相依中可用的最新 JDK。兩個 JVM 的選擇規則不同。

靜態檢查本機 IDEA 2026.3.2 的安裝檔，未啟動 IDEA 或讀取使用者專案設定。

- `GradleProjectSettings` 預設啟用委派建置。`GradleApplicationEnvironmentProvider` 載入的 `ApplicationTaskInitScript.gradle` 建立 `JavaExec` 工作，使用指定來源集的 `runtimeClasspath` 和標準輸入，並套用傳入的 Java 執行檔與工作目錄。
- `GradleBaseApplicationEnvironmentProvider` 透過 `ProgramParametersUtil.getWorkingDir` 取得工作目錄，解析 JDK 時傳入專案與替代 JRE 路徑。轉交執行前工作時排除 `CompileStepBeforeRun`。範本沒有明寫依賴 `classes`。官方文件提到的 `classes` 對應 **Build Project**。未實測 IDEA 執行主類別時的工作清單、實際目錄或 JDK。

### 樣本與結果

沿用上述 Emacs、JDK、JDT LS 及 Gradle 版本，核對 Gradle 副本清單符合基本案例摘要。各組使用專用的暫存區、使用者目錄、Gradle 快取和含中文與空白的專案路徑。固定離線模式，停用工具鏈自動偵測與下載，JVM 主機檔只列 localhost。這些措施無法隔離任意建置腳本。本節沒有錄製網路活動，無法判定對外連線。

基本樣本使用 Java 外掛，`app` 引用 `core`，另有一份資源、一個測試類別和四個各帶識別資源的本機 JAR。判別樣本另在編譯前產生 `Generated.java`，並由 `processResources` 把 `RAW` 改為 `DONE`。主程式以反射檢查產生的類別，讀取資源、接收一行中文後回傳 7。

| 方式 | 實測 | 判定 |
| --- | --- | --- |
| A．JDT LS 增量建置 | 兩組都輸出到 `bin`，均含測試類別。執行路徑列出 `compileOnly`。判別樣本未產生來源或對應類別，資源仍為 `RAW` | 排除 |
| B．Gradle 建置後由 TraceForge 執行 | 基本樣本讀到 `RAW`，判別樣本讀到 `DONE` 和產生的類別。兩組都只讀到四個 JAR 中的 `implementation` 與 `runtimeOnly`，工作目錄為根目錄，中文輸入輸出正確，結束碼為 7 | 採為設計方向 |
| C．Gradle 直接執行 `JavaExec` | 判別樣本可收發中文。主程式回傳 7，Gradle 顯示工作失敗，主控台收到 1 | 無法直接保留程式結束碼 |

A 使用 Windows 原生 GUI。試驗程式只信任本輪合成專案，核對分發目錄及 Java 後以鍵盤巨集確認匯入。兩組各送一次 `java/buildProjects`，指定兩個來源檔並關閉完整建置，均回傳 1。未啟動主程式。

- `java.project.getAll` 列出根專案、`app` 與 `core`。`getSettings` 顯示 Java 21、Buildship、`app/bin/default`，來源含主程式、資源與測試目錄。實際類別位於 `app/bin/main`、`app/bin/test` 與 `core/bin/main`。
- `getClasspaths` 的 `runtime` 除了主程式、測試與另一模組的輸出，還列出 `\core\bin\default`、`implementation`、`runtimeOnly` 和 `compileOnly`。改查 `test` 才列出 `testImplementation`。此處只核對回傳清單與磁碟產物。

B、C 在批次 Emacs 直接使用[執行主控台](../lisp/traceforge-run-console.el)與發行摘要相符的原生執行器。以 `java.exe` 啟動 `GradleMain`，加上 `--no-watch-fs` 關閉檔案監看，透過外部初始化腳本加入工作，未使用 Wrapper。B 的工作依賴 `:app:classes` 和主來源集的執行期檔案集合，實際建出 `core.jar`。試驗在合成專案根寫入 `main.args`，依 `native.encoding` 使用 `x-windows-950`，類別路徑轉為正斜線並加雙引號。第二階段執行 `java @main.args`。未驗證該編碼無法表示的路徑。

兩組 B 都在工作台外只改寫 `core` 的回傳值，重跑後由「初版」變為「新版」。再故意寫壞測試來源，主程式仍可執行。接著寫壞主程式，編譯回傳 1，未啟動第二階段。每組 14 次請求，主程式各啟動 13 次。

### 耗時與停止

從 B 呼叫主控台啟動到收到「等待輸入」計時，單位為秒，含建置及 Java 啟動。首次各一次，其餘各五次，依序列出最小值、中位數與最大值。核對首次及緊接的五次均使用同一個 daemon，`--no-daemon` 每次使用不同 PID。表內無失敗或剔除，未計入 GUI 操作。

| 樣本 | 首次 | 無變更，沿用 daemon | 無變更，`--no-daemon` |
| --- | ---: | ---: | ---: |
| 基本 | 6.569 | 0.915 / 0.978 / 1.031 | 3.278 / 3.344 / 4.061 |
| 判別 | 4.901 | 0.655 / 0.677 / 0.746 | 3.387 / 3.480 / 3.886 |

停止試驗使用判別樣本。以測試程式允許主控台呼叫停止的時間為起點，記錄輪詢確認程序消失的時間。未測試實體按鍵。

- B 首次建置中停止，約 0.124 秒內確認執行器、用戶端與 daemon 均已結束，沒有啟動主程式。C 在主程式等待輸入時停止，約 0.082 秒內確認上述程序和主程式均已結束。
- B 先正常執行一次，第二次在建置工作加入約 20 秒的等待。開始等待後停止，約 0.105 秒內確認執行器與用戶端結束。daemon 記錄用戶端斷線並取消建置，工作沒有寫出完成標記，主程式啟動次數仍為一次。立即重跑，0.690 秒後可輸入，結束碼為 7。三次均為同一個 daemon，約 25.6 秒後確認因閒置退出。

未驗證同一專案匯入與建置重疊，也不能由這些樣本推論所有 Gradle 工作都會立即停止。

## Gradle 匯入完成通知

於 `9d681a6` 使用 Windows 原生 Emacs 31.1 GUI、JDT LS 1.61.0、Microsoft JDK 21.0.13.1 與 Gradle 8.5。沿用主類別試驗的基本樣本與離線設定，每個工作台有獨立的專案、使用者目錄、快取與分發副本。試驗程式只信任當輪合成專案。以鍵盤巨集開窗並確認首次匯入，之後以共用同步鍵重新載入。沒有同時發起建置或執行主程式。

在根設定檔記下開始時間，以 `gradle.buildFinished` 記下結束時間與成敗。工作台記錄送出 `java/projectConfigurationsUpdate`、收到 `language/status`、建置診斷及來源歸屬回覆的時間。下表列出每次操作從最後一筆結束記錄到收到完成通知的毫秒數，以同機系統時間計算。首次以 `ServiceReady` 為準，重新載入則看 `ProjectStatus`。

| 操作 | 次數 | 完成通知內容 | 相隔毫秒 |
| --- | ---: | --- | --- |
| 首次匯入 | 5 | `ServiceReady` | 314、307、312、322、310 |
| 無變更同步 | 5 | `OK` | 115、124、104、112、126 |
| 修改相依 | 5 | `OK` | 84、93、94、85、86 |
| 延遲並注入診斷 | 2 | `OK` | 78、62 |
| 設定階段出錯 | 2 | `WARNING` | 75、88 |
| 修正腳本 | 2 | `OK` | 83、94 |

五個工作台共 21 次操作、23 組開始與結束記錄。16 次重新載入都在送出要求後先收到 `Message` 的完整文字 `Updating project configurations...`，再出現開始記錄。所有完成通知都晚於最後一筆結束記錄。各次通知後繼續觀察至少 10 秒，未見新的開始記錄。

- 修改相依時，將原本只用於測試的本機 JAR 加入 `implementation`。延遲案例讓設定階段等待五秒，等待期間由試驗程式注入一次專案根目錄的空診斷，經 Eglot 原有入口處理。兩次都在 Gradle 結束前看到「已納入 Gradle 專案」，觀察當下距結束仍有 4,541 與 4,558 毫秒。**文件已納入不能用來判定同步結束。**
- 在根建置檔主動拋出 `GradleException`，兩次都先收到 `WARNING`，之後收到建置檔錯誤診斷。修正後，每次同步都有兩組開始與結束記錄。收到完成通知只表示本次試驗觀察到更新流程結束，不能據此判斷建置是否成功。
- 這些通知沒有可與要求一一配對的識別子。未測試多個要求重疊，也無法由設定檔標記判斷其他背景工作是否結束。更換 JDT LS 或 Gradle 版本須重驗。

## 工作台執行量測

2026-12-26 在 `20c57a0` 以 Windows 原生 Emacs 31.1、JDT LS 1.61.0、Microsoft JDK 21.0.13.1、Gradle 8.5 與系統字碼頁 950 量測。使用獨立的暫存專案、使用者目錄、快取、執行器及 Gradle 副本。停用外掛，從 `bootstrap.el` 啟動。執行用的 daemon 閒置時限從 10 分鐘縮至 15 秒。另一次工作台的[功能驗證](../scripts/sd-leaf-launch.md#run-接入驗證)不納入計時。

- 樣本含 `app` 與 `core`，另有四個本機 JAR、產生的 Java 類別和處理後的資源。等匯入完成，先取消一次執行確認，再按 Shift+F10 開窗。首次從按 Enter 核准起算，後續在主程式仍等候輸入時按 Ctrl+F5 重跑，不修改原始碼。每次都檢查跨模組輸出、資源、產生的類別以及四種相依範圍。
- 用 Emacs 鍵盤巨集送鍵。分別記錄巨集返回、Run 緩衝區出現「等待輸入」的時間，並以 10 毫秒週期的計時器記錄這段期間內最大的回呼間隔，含兩端。這些時間不含實體輸入和螢幕顯示延遲。
- 重跑 20 次，目標為等候輸入的中位數不超過 1,500 毫秒、P95 不超過 3,000 毫秒。首次等候輸入只記錄時間。按鍵返回和計時器間隔均以 150 毫秒為上限。下表單位為毫秒，中位數取排序後第 10、11 筆的平均，P95 取第 19 筆。

| 指標 | 首次 | 重跑中位數 | 重跑 P95 | 重跑最大值 |
| --- | ---: | ---: | ---: | ---: |
| 等待輸入 | 4991.115 | 707.2495 | 736.600 | 755.006 |
| 按鍵返回 | 45.822 | 29.754 | 30.970 | 31.588 |
| 最大回呼間隔 | 42.784 | 29.7845 | 31.024 | 31.618 |

各項均達標。依程序編號和 JVM 啟動時間確認，21 次建置沿用同一個執行 daemon，與匯入使用的 daemon 不同。設定腳本記錄 21 組執行建置的開始與成功結束，主程式記錄 21 次啟動。這組數據限於已完成匯入的小型專案，未量測大型專案、相依下載、修改後重建或與 IDEA 並排操作。
