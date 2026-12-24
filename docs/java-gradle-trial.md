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
