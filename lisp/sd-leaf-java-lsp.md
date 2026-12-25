# Java 語言服務

- `parts`:
- `depends`:
    - [Java 工作區檢查](sd-leaf-java-workspace.md): 檢查 Java 工作區、Maven 與 Gradle 許可、JDK 與 JDT LS，取消待處理的檢查。
    - [Eglot 連線](sd-leaf-service.md): 建立和停止服務，取得已核准的工作區與工具，接管文件與診斷。
- `tags`:

## 職責與邊界

[Java 服務模組](traceforge-java-lsp.el) 只為已核准的 `java-mode` 來源檔啟動 Eclipse JDT LS 1.61.0。收到已許可的 Maven 或 Gradle 選項才啟動離線匯入。連線、狀態和診斷沿用工作台的 Eglot 服務，載入時不啟動行程。

## 資料流

```mermaid
flowchart LR
    File[Java 文件] --> Service[要求共用連線]
    Service --> Check[工作區檢查]
    Check -->|已有同一工作區連線| Manage[交由 Eglot 接管]
    Check -->|新工作區| Cache[準備專用快取並取得鎖]
    Cache -->|首次取得鎖| Verify[核對先前行程記錄]
    Verify -->|仍占用或失敗| Release[釋放新鎖] --> Fail
    Verify -->|可用| Hosts
    Cache -->|已持有鎖| Hosts[寫入本機名稱解析檔]
    Hosts -->|失敗| Fail
    Hosts -->|成功| Java[以 JDK 啟動 JDT LS]
    Java --> Save[記錄行程編號和建立時間]
    Save -->|失敗| End
    Save -->|成功| Init[依核准結果送出設定與觸發檔]
    Init -->|純 Java| Manage
    Init -->|Maven 或 Gradle| Import[匯入根建置設定]
    Import --> Manage
    Manage -->|Maven 或 Gradle| Source[核對目前檔案的來源根]
    Source --> Event
    Reload[要求同步已儲存的建置設定] -->|許可仍有效| Update[更新專案設定]
    Update -->|收到狀態或診斷| Source
    Update -->|送出要求| Await[等待更新訊息]
    Await -->|更新中| Sync[等待專案狀態]
    Sync -->|OK 或 WARNING| Done[同步完成]
    Manage --> Context[查詢 Gradle 建置資料]
    Done --> Context
    Context -->|重查通過且選項不變| Token[取得建置令牌]
    Token -->|拒絕新 Gradle 服務或重新載入| Fail
    Token -->|交接或結束| Free[釋放令牌]
    Await -->|逾時| Expired[無法確認同步結果]
    Sync -->|逾時| Expired
    Manage --> Event[狀態通知與診斷]
    Cache -->|占用或錯誤| Fail[顯示原因並保留編輯]
    Stop[停止或撤銷信任] --> End[取消查詢並停止服務]
    Quit[退出工作台行程] --> End
    End -->|退出行程時| Unlock[解除此行程持有的鎖]
```

## 介面與資料

- `traceforge-java-lsp-start` 對目前文件要求服務。`traceforge-java-lsp-status` 回報 `starting`、`ready`、錯誤說明或 nil。`traceforge-java-lsp-server` 只查詢已接管目前文件的服務或原因。`traceforge-java-lsp-state-hook` 不帶參數，供協調器通知工作台重新查詢。
- 首份通過檢查的文件觸發啟動。以下為純 Java 的行為。以工作台根作為工作區，該文件的 URI 為 `triggerFiles` 唯一一項，由 [JDT LS](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/managers/InvisibleProjectImporter.java) 推斷套件與來源根。同一信任期間、同一工作區共用行程。握手與文件接管完成即可查詢，不保證背景索引已完成。
- 透過標準輸入輸出使用 `java` 語言識別碼。依[固定版本啟動器](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.product/scripts/jdtls.py) 設定 Eclipse 應用程式與產品、啟動層級、模組與開放套件。指定 `-Xms128m -Xmx1G`。使用已核准的 Java 執行檔和 Equinox 啟動 jar。共用 `config_win` 設為唯讀，`-configuration` 與 `-data` 分別指向獨立目錄。握手逾時 60 秒。
- 純 Java 初始化明確送出空陣列 `projectConfigurations`、`java.project.referencedLibraries`。停用 Maven、Gradle 匯入和 Gradle wrapper，指定兩者離線。明確啟用 [`java.signatureHelp.enabled`](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/preferences/Preferences.java#L984)。此版本預設停用，實測未啟用時參數提示為空。提供 `classFileContentsSupport` 讓 JDT LS 回報類別位置。關閉遙測與動態檔案監看，不要求 Eglot 掃描工作區。工作區設定查詢沿用相同選項，不載入外部設定。
- 純 Java、Maven、Gradle 共用 JDT LS 的匯入設定。初始化和查詢 `java` 設定區段時，`java.completion.importOrder` 為 `["", "javax", "java", "#"]`，依序排列其他一般匯入、javax、java 與靜態匯入。`java.sources.organizeImports.starThreshold` 為 5，`staticStarThreshold` 為 3。這些選項交給 JDT LS 判斷，不自行重排或展開匯入。與本機 IDEA 的預設配置相比，JDT LS 在 javax 與 java 組之間另加一行空白，未指定 java.awt 與 javax.swing 的萬用匯入例外。
- 只提供 Windows 系統、已核准 JDK 和專用資料目錄所需的環境變數。使用獨立的使用者目錄與暫存位置。PATH 僅含 JDK 的 `bin` 與系統目錄。不繼承父行程的 `JAVA_TOOL_OPTIONS`、`JDK_JAVA_OPTIONS`、`_JAVA_OPTIONS`、`CLASSPATH` 或搜尋路徑。只有 Gradle 模式另行產生 `JAVA_TOOL_OPTIONS`。

### Maven 匯入

- 只依工作區核准結果選擇模式。純 Java 快取鍵不變。Maven 在同一計算中另區分匯入模式、已核對的儲存庫路徑與區分大小寫的鏡像識別。取得鎖後，於快取產生獨立的離線全域與使用者設定，正確轉義 XML。設定或名稱解析檔寫入失敗不得啟動。只用已確認的儲存庫。若指定鏡像，以該識別對應所有來源，離線網址固定為 `https://maven.invalid/`，不改寫來源識別檔。為免設定中的路徑發生變數替換，儲存庫名稱含 `${` 時在寫入快取或啟動前拒絕，提示實際路徑及如何用 `TRACEFORGE_MAVEN_REPOSITORY` 改用其他儲存庫。
- 沿用純 Java 的觸發檔、名稱解析限制及查詢能力。另設 `-Djava.import.generatesMetadataFilesAtProjectRoot=false`，在 `projectConfigurations` 只列根 POM 的 URI。啟用內附的 Maven 匯入器，指向兩份獨立設定，停用自動建置、自動同步、來源下載和快照更新。兩種建置系統都離線，Gradle 匯入及 wrapper 保持停用。初始化與後續設定回覆一致，不呼叫 `mvn` 或 `mvnw`。
- 每次服務收到工作區檢查結果都核對舊服務。原許可失效或核准結果在純 Java 與 Maven 間切換時停止舊連線，受影響的分頁提示原因及重試方法。不自動反覆重查。只有個人設定檔存在狀態改變不使許可失效。只有 JDK 位置改變時沿用現有行程，重啟後才切換。
- `traceforge-java-lsp-maven-status` 只讀目前 Java 分頁的匯入狀態字串，無 Maven 連線時回傳 nil。`traceforge-java-lsp-status` 回報匯入進度，匯入中為 `starting`，來源核對通過且無阻擋問題時為 `ready`，失敗時提供原因。`traceforge-java-lsp-maven-stop` 只在有 Maven 連線時停止 Java，含握手期間。停止後本次匯入的狀態與等待失效。變更只透過狀態通知讓操作介面更新，不載入或呼叫操作模組。
- 初始化期間回報「正在匯入 Maven」。收到 `ServiceReady` 後用 [`java.project.getSettings`](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/commands/ProjectCommand.java#L111-L135) 非同步核對已接管文件的專案性質與來源根。後加入的文件也須核對。只把已確認納入的檔案交給查詢。回覆證明不在 Maven 來源範圍時顯示不屬於已匯入專案。單憑查詢失敗或 `does not exist` 無法判定，顯示無法確認並提示檢查該檔是否屬於根 POM 列入的模組。
- 持續接收專案內 POM 的錯誤及清除通知，不能因為服務就緒而忽略。每次查詢來源根時，按已核准的 Java 檔案所在目錄向上查到專案根，以最近的 `pom.xml` 歸屬模組，只查存在性。優先提示本模組的問題，其次為最近的上層 POM。尚未確認模組時只顯示根 POM 的問題。只有該模組可辨認的建置計畫或外掛失敗會阻擋該模組的查詢，優先顯示原因、外掛座標與版本。辨認到 `Missing artifact` 或離線無法解析父 POM 時顯示缺件，但保留仍可用的專案導覽。該模組缺件或外掛無法解析且偵測到個人設定檔時提示儲存庫和鏡像兩個環境變數。先辨認完整訊息，顯示時只取前 480 個字元，以純文字處理，不依回報的 URI 開檔。
- 正在匯入時不附加前一輪的問題。無法確認、逾時或不屬於已匯入專案時，仍在狀態及查詢受阻的原因中先列出已收到的 POM 問題，再說明來源核對結果。清除問題後恢復原提示。
- `traceforge-java-lsp-maven-reload` 由已接管的 Java 分頁要求同步。呼叫端須先核對有無未儲存的 POM。服務非同步重查許可及路徑，發起分頁關閉或模式改變時解除等待。若許可仍有效但檢查暫時失敗，保留原有服務及狀態，提示失敗原因。向有效連線送出 `java/projectConfigurationsUpdate`，在 `identifiers` 只提供根 POM 的 URI，由服務決定更新範圍。[多模組隔離試驗](../docs/java-maven-trial.md#補充對照)中只修改 `app/pom.xml` 加入相依套件，通知根 POM 後約 0.85 秒收到已排除缺件錯誤的診斷，重查可取得相依 JAR 的定義及補全。未確認能增刪模組。匯入期間提示正在匯入，拒絕同時再次載入。收到對應的專案狀態或診斷再核對文件。服務、檔名、信任期間或載入序號改變即捨棄過期結果，不把送出通知當作成功。
- 重查期間拒絕重複操作，另設 15 秒時限。握手完成後，初次等待 `ServiceReady` 或重新載入後等待 `ProjectStatus`、專案內 POM 診斷的上限各為 60 秒。每檔只保留一筆有效的設定查詢，限 10 秒。匯入或檔案查詢逾時提示無法確認及重試方法。不輪詢。
- 同一服務的狀態與 POM 診斷沒有同步要求識別子，無法完全分辨上一輪遲到的通知。只用來更新問題或觸發本輪檔案核對。一般 POM 診斷不逐筆要求設定。逾時後仍有效的狀態或診斷可解除等待，已逾時或過期的檔案查詢回覆無效。逾時重試時，前一輪的通知可能使匯入提示提早結束，之後的專案狀態仍會觸發核對。來源根只能證明檔案已納入，無法證明最新的 POM 變更已生效。
- 設定查詢尚未回覆時再收到專案狀態，將這段期間的更新合併。該筆查詢成功、失敗或逾時時皆捨棄結果，在同一文件仍有效時再查一次。確認前維持匯入中。
- [隔離試驗](../docs/java-maven-trial.md)中，關閉自動建置仍會執行生命週期外掛並寫入 `target` 和本機儲存庫。缺少原始碼時，服務還可能嘗試向 `search.maven.org` 查詢 JAR 的 SHA-1。保留名稱解析限制，不提供連網下載。

### Maven 建置前查詢

- `traceforge-java-lsp-maven-context` 只讀目前 Java 文件。沒有相符的 Maven 連線回傳 nil。有連線但許可、接管、來源歸屬或同步尚未通過則回傳原因字串。初次須等 `ServiceReady` 和本輪歸屬。重查期間或一般查詢受阻時也不提供建置資料。
- 成功時回傳新屬性表，含 `:server`、`:round`、`:root`、`:option`、`:java`，根目錄、唯讀選項和 Java 執行檔均取自現有連線。取得資料不啟動服務、不重查檔案。使用端須在建置前、取得執行路徑後與啟動前重新取得，以 `eq` 各自核對服務與輪次。
- 初次同步前狀態為 nil。送出更新時轉為 `awaiting`，同一服務依序收到 `Message` 的完整文字 `Updating project configurations...` 後轉為 `updating`，再收到 `ProjectStatus` 的 `OK` 或 `WARNING` 才轉為 `done`。先更新狀態再通知工作台。這只表示收到同步訊號，仍須確認本輪歸屬且建置成功才能執行。先收到 POM 診斷可恢復一般查詢，不能解除建置等待。
- 通知送出失敗為 `failed`，可重新同步。更新尚未完成便再次同步，或初次匯入逾時、尚未收到 `ServiceReady` 就送出同步要求，皆為 `ambiguous`。更新後另設 60 秒的計時器，逾時為 `expired`，再次同步轉為 `ambiguous`。兩者皆須關閉並重開工作台。計時器屬於服務和同步輪次，分頁切換模式不取消。初次匯入逾時後，若尚未送出同步要求，仍可接受遲到的 `ServiceReady` 和本輪歸屬。手動同步在重查、匯入或等待更新時拒絕重入，逾時後仍可嘗試，補全與導覽維持原有判斷。只適用於[試驗](../docs/java-maven-trial.md)所用的 JDT LS 1.61.0，升級須重驗文字與順序。協定無要求識別子，無法排除其他工作產生相同訊息。
- `traceforge-java-lsp-maven-sync` 接受許可函式及回呼，回傳可取消的工作。須有可用的 Maven 文件或同一服務送出失敗後重試。先依手動流程重查，送出前及後續狀態變更時核對原文件、服務與許可，送出後只接受同一新輪次。許可函式在原文件執行，報錯視為拒絕。
- 同一服務只接受一份工作。更新中提示「Maven 同步中」。`expired` 和 `ambiguous` 拒絕新工作。等到同步完成且本輪已納入來源才回呼新建置資料與 nil，失敗時回呼 nil 與原因，含關閉、另存、換模式、重查失敗、停止服務及逾時。送出後等待上限為同步時限加 15 秒。回呼可能立即發生，最多一次，接收端錯誤不影響服務。
- `traceforge-java-lsp-maven-cancel` 送出前撤回重查，送出後只解除等待。兩者均不回呼。已送出的更新仍須完成，期間拒絕再次同步。

### Gradle 匯入

- 只接受工作區已許可的 Gradle 8.5 與 JDK 21。重查時若舊許可失效或在純 Java、Maven、Gradle 之間切換，停止舊連線並提示重新載入。環境、初始化與重新載入使用核准的選項。每次重啟都可能再次執行建置腳本與外掛。信任與匯入許可都不限制它們的權限。
- `traceforge-java-lsp-import-status`、`traceforge-java-lsp-import-reload` 和 `traceforge-java-lsp-import-stop` 對 Maven、Gradle 提供查詢目前分頁、重新載入與停止操作，純 Java 沒有匯入狀態，也不因停用匯入而停止。保留三個 Maven 專用介面，只適用 Maven。呼叫端在同步前確認建置設定已儲存，核對許可與等待期間的處理沿用 Maven。
- 專用快取鍵在工作區與 JDK 後依序附加 `gradle`、正規化的分發目錄及相依快取路徑、根設定檔名、根建置檔名。以換行分隔，未指定的欄位用空字串。鎖定快取後建立獨立的 `gu`，每次啟動重寫其中的 `gradle.properties`，將 daemon 閒置時限設為 15 秒、工作執行緒上限設為 2，停用 Java 工具鏈自動偵測與下載。加入 `org.gradle.jvmargs=-Xmx1G` 取代專案的同名設定，不限制 `systemProp.*`、腳本或外掛在執行中改寫屬性。準備失敗不啟動。與其他快取一樣，使用者須保護此目錄，重啟會重用其中的檔案。
- 另指定 `GRADLE_HOME`、`GRADLE_USER_HOME`，有核准相依快取才傳 `GRADLE_RO_DEP_CACHE`。不繼承父行程的 Gradle 選項或位置。以 `JAVA_TOOL_OPTIONS` 依序傳入專用的 `-Duser.home`、`-Djava.io.tmpdir`、`-Djdk.net.hosts.file`。每項用雙引號包住完整參數，以空格分隔，路徑保留長名。腳本啟動的 Java 行程也會繼承，不能當作沙箱。`jvmArguments` 只指定 `-Xmx1G`。路徑無法以系統字碼頁傳遞時拒絕啟動。
- [同步試驗](../docs/java-gradle-trial.md#工作台語言服務試驗)中，服務產生的初始化腳本路徑會在空白處被拆開。JDT LS 命令列仍指定上述三個路徑，只有 Gradle 模式的暫存目錄含空白時，建立目錄後以 `w32-short-file-name` 查詢該目錄的短名。必須沒有空白且經 `file-equal-p` 核對為同一目錄。無法確認時拒絕啟動，提示原路徑與缺少可用短檔名。其他快取路徑與鎖不變。
- 沿用 Maven 的觸發檔、類別查詢、停用自動建置與自動同步的設定，以及避免在根目錄產生中繼資料的 JVM 參數。初始化與後續回覆都停用 Maven 匯入、Gradle Wrapper、Gradle 註解處理及額外的 Android、Protobuf、AspectJ、Kotlin、Groovy、Scala 支援。啟用 Gradle 匯入，指定分發目錄、使用者目錄與 JDK，不指定版本。開啟離線設定並傳入 `--offline`。初始化的 `projectConfigurations` 與更新的 `identifiers` 都只用根建置檔，沒有時用根設定檔。
- [隔離試驗](../docs/java-gradle-trial.md)的 Java 專案含 Groovy DSL 與 Kotlin DSL。握手仍限 60 秒，握手後等初次就緒或同步通知各限 180 秒，單檔查詢與工作區重查仍各限 10、15 秒。逾時提示無法確認，不停止服務。核對來源根時要求 `org.eclipse.buildship.core.gradleprojectnature`。查不到時提示檢查根設定檔是否列入該模組。匯入中、已納入、範圍外、錯誤與重試提示均依實際建置系統顯示。
- 在篩除未開啟文件前接收專案內根目錄、根設定檔與各層 `build.gradle`、`build.gradle.kts` 的本機診斷。只處理正規的專案內路徑，不開檔。依完整路徑分別記錄與清除，重新載入期間收到這些診斷也觸發來源核對。通知可能晚到，來源核對與 Maven 有相同限制。
- 只顯示目前 Java 文件所在目錄至根之間的錯誤。優先顯示以 `The supplied phased action failed with an exception.` 開頭的匯入失敗，其次為以 `Unresolved dependency:` 開頭的缺件，再其次為其他錯誤，同類取最近一層。沿用純文字與 480 字上限，腳本編譯失敗若含 `startup failed:`，優先顯示該段以保留錯誤位置。其他已辨認的匯入失敗移除固定開頭句後再截取，若沒有其他內容則保留原句。只有辨認出的匯入失敗會阻擋已納入文件的查詢，並標記文件待補送。缺件提示檢查 `TRACEFORGE_GRADLE_DEPENDENCY_CACHE`，仍可查詢。

### 判斷同步完成

- [通知試驗](../docs/java-gradle-trial.md#gradle-匯入完成通知)顯示，根目錄空診斷可使文件歸屬比同步完成早四秒以上。Gradle 與 Maven 分別追蹤文件歸屬與同步進度，共用以下判斷。初次等 `ServiceReady`，重新載入只認同一服務依序送達的完整訊息。診斷與歸屬回覆只影響一般查詢。同步完成不代表建置成功。同步中及無法建置的原因依服務顯示 Maven 或 Gradle，Maven 既有文字不變。
- Gradle 的同步計時器獨立於文件查詢，上限 180 秒，Maven 仍為 60 秒。計時器只處理原服務、原輪次且仍在等候的要求。初次逾時後仍可接受遲到的就緒通知。未就緒就送出重新載入，或更新逾時後再送出，結果均無法區分。過期或無法區分時，重新同步可恢復一般查詢，仍須重開工作台才能重新判斷建置資格。
- 停止 Gradle 服務時，只要仍在等初次就緒、重新載入通知，或同步進度為 `awaiting`、`updating`、`expired`、`ambiguous`，就提示「Gradle 工作可能仍在進行」。不主動停止 daemon。

| 重新載入事件 | 進度與操作 |
| --- | --- |
| 正常送出更新 | `awaiting`，拒絕再次同步 |
| 等待中收到 `Message` 的 `Updating project configurations...` | `updating`，仍拒絕再次同步 |
| 更新中收到 `ProjectStatus` 的 `OK` 或 `WARNING` | `done`，可再同步 |
| 送出失敗 | `failed`，可重新同步 |
| 超過同步時限 | `expired`，遲到的通知不改變進度 |
| 新舊要求無法區分 | `ambiguous`，後續通知不改變進度 |

### Gradle 建置前查詢與互斥

`traceforge-java-lsp-gradle-context` 只查目前分頁，不啟動服務、不讀寫建置設定、不要求更新或另取快取鎖。依表列順序決定回傳值。建置由 Gradle 核對模組與來源集，因此不等待 JDT LS 的來源歸屬，也不因來源在匯入範圍外或建置診斷錯誤而拒絕。

| 條件 | 回傳值 |
| --- | --- |
| 非 `java-mode`、檔名不符或沒有本次信任期間的 Gradle 連線 | nil |
| 匯入許可失效 | 重新載入的提示 |
| 正在建置 | 「Gradle 建置中」 |
| 重查中 | 「正在核對 Gradle 工作區」 |
| 初次匯入尚未就緒 | 匯入中或逾時提示 |
| 正在更新、送出失敗、同步逾時或要求無法區分 | 同步中或失敗原因及恢復方式 |
| 共用服務尚未接管 | 服務原因 |
| 其餘 | 新的屬性表，含根目錄 `:root`、Java 執行檔 `:java`、唯讀選項 `:option` 和 Java 快取根目錄 `:cache` |

- 建置前以查詢結果呼叫 `traceforge-java-lsp-gradle-acquire`。在目前分頁重新查詢，成功且兩次選項是同一物件才回傳令牌。否則以 `user-error` 拒絕。同步輪次不影響令牌取得。服務以同一選項重建後必須等初次就緒。工作台執行期間不支援變更資料目錄。
- 每個工作台同時只接受一次建置。`traceforge-java-lsp-gradle-building-p` 查詢是否已有令牌。`traceforge-java-lsp-gradle-held-p` 只接受目前持有的非空令牌。令牌只用於互斥，不能代替信任或執行許可。
- 持有令牌時，拒絕 Gradle 重新載入與新服務啟動，提示「Gradle 建置中，請在完成後重新同步」。在重查工作區或為新行程準備快取前分別攔下，不排隊或自動重試。新分頁仍可接上既有服務。純 Java 與 Maven 不受此限制。
- 關閉分頁或停止服務不釋放令牌。建置端在交接、失敗、停止、關閉、撤權或退出時呼叫 `traceforge-java-lsp-gradle-release`。空令牌、舊令牌或重複釋放無作用。互斥不涵蓋其他工作台、IDEA、命令列或脫離控制的背景工作。

### 匯入失敗後恢復文件同步

- [外掛與父 POM 試驗](../docs/java-maven-trial.md#修正外掛版本後的文件同步)顯示，來源根已恢復不代表服務已同步編輯內容。Maven 僅為本模組發生建置計畫失敗、外掛解析失敗或離線無法解析父 POM 的文件記錄補送需求。[Gradle 腳本修正試驗](../docs/java-gradle-trial.md#建置腳本修正後的文件同步)中，根目錄錯誤清除約 6.5 秒後，定義與補全已恢復，Flymake 仍無診斷，補送後恢復。該輪未測繼續等待或未儲存修改的結果。兩種匯入在收到問題、接管文件和開始核對來源時都須考慮已有的問題。標記綁定服務及檔名，跨重新載入保留，失效後不再使用。
- 當問題已清除且本輪來源核對通過，不再等待重查時，透過 Eglot 依序送出文件關閉和開啟通知。兩個條件任一較晚成立皆能觸發。只在同一服務與信任期間內，每份文件每次恢復補送一次。直接送出緩衝區的最新內容，不關閉分頁，不儲存，不重設主模式。補送期間維持匯入中，完成後才開放查詢。
- 送出前後都核對連線。若可觀察到傳送失敗，顯示無法確認，須手動重新載入才能重試。Emacs 31.1 的 `eglot--signal-textDocument/didClose` 會自行將傳送錯誤轉為訊息，無法可靠辨認只有這一步失敗的情況。更換 Emacs 版本時須重驗此內部函式與 `eglot--signal-textDocument/didOpen`。

### 隔離驗收

- 在 Windows 原生 Emacs 31.1 測試視窗直接開放辨認。確認待載入期間沒有連線，核對測試選項後給予許可，再由本模組啟動 JDT LS。測試使用獨立資料目錄和既有離線樣本副本，未透過載入視窗或快捷鍵發起同步。
- 缺少 `lab:probe:jar:1.0` 時取得含座標的提示，仍能查到專案內的定義與用法。缺少 `maven-compiler-plugin:3.15.0` 時回報建置計畫錯誤，查詢受阻。修改根 POM 指定已有的 3.14.1 並重新載入後，恢復跨檔定義。模擬鏡像樣本使用 `lab-mirror` 和離線網址，可查到專案內的定義。
- 多模組樣本同時開啟 `app` 和 `core` 的 Java 文件。只修改 `app/pom.xml` 加入自製套件，重新載入後，從 `app` 查到原先找不到的 `Tools.greet` 定義與補全。選取 `core` 分頁查詢 `hello` 的用法，結果包含 `app` 的呼叫。兩輪多模組試驗的 JVM 各錄製 25 秒 JFR，各有一筆讀取及一筆寫入，均為 `127.0.0.1` 的 16 位元組記錄，未見 TLS 交握。服務日誌各有 `MavenCentralIdentifier.find` 連線失敗記錄。
- 根 POM 未列入 `app` 時，對該模組的檔案查詢設定得到 `-32001` 與 `sample does not exist`。按 Ctrl+B，工作台送出「無法確認 Maven 匯入狀態，請檢查檔案是否屬於根 POM 列入的模組，再重新載入」。以 Emacs 訊息記錄核對，未量測提示的可見時間。

### 名稱解析

- 停用 Gradle 匯入及指定離線模式仍無法阻止 Buildship 啟動時檢查版本。隨 JDT LS 發行的 Buildship 3.1.12 會排程[讀取版本清單](https://github.com/eclipse-buildship/buildship/blob/master/org.eclipse.buildship.core/src/main/java/org/eclipse/buildship/core/internal/util/gradle/PublishedGradleVersionsWrapper.java)。沒有可用快取時，[下載程式](https://github.com/eclipse-buildship/buildship/blob/master/org.eclipse.buildship.core/src/main/java/org/eclipse/buildship/core/internal/util/gradle/PublishedGradleVersions.java)會向 `services.gradle.org` 要求版本資料。修正前，Maven 隔離試驗的 25 秒 JFR 記錄有該主機的 TLS 交握與讀寫事件，未確認請求內容。版本 `44cc264` 純 Java 量測的 12 個工作區都找到 Buildship 的 `versions.json`，當時未記錄連線。
- 每次取得快取鎖後、建立 JVM 前，寫入 `offline.hosts`，兩行依序是 `127.0.0.1 localhost`、`::1 localhost`，均以 LF 結尾。與行程記錄共用同目錄暫存、改名與清理流程。名稱解析檔失敗時不啟動。重啟時重新產生內容，不刪除既有版本清單。
- JVM 參數 `-Djdk.net.hosts.file` 指向該檔案的絕對路徑。[OpenJDK 21 的內建名稱解析](https://github.com/openjdk/jdk21u/blob/master/src/java.base/share/classes/java/net/InetAddress.java#L1377-L1397)改用此檔案。這項限制不涵蓋直接 IP、原生網路或其他行程，不能當作沙箱。

- 使用 JDK 21.0.13.1，測試純 Java 及另行啟用 Maven 匯入的隔離樣本。每種各用全新快取及重用快取啟動一次。四次均使用含中文與空白的快取路徑。每次從 JVM 啟動階段錄製 25 秒 JFR，涵蓋工作區初始化後至少 10 秒。`jdk.SocketRead` 和 `jdk.SocketWrite` 的門檻為 0。四次的讀寫與 `jdk.TLSHandshake` 事件均為零，未產生 `versions.json`。只核對這四段記錄，未監測其他行程。
- 四次均能收到型別診斷、查到跨檔定義與補全候選、開啟唯讀的 `String.java` 並返回。兩種用法清單各列出純 Java 兩筆、Maven 三筆。當時 Maven 僅用於試驗。每次服務日誌各有一次 Buildship 版本查詢失敗警告，原因為 `UnknownHostException: services.gradle.org`。重用時各有一次 Eclipse 工作區復原警告，修正前的純 Java 量測日誌也有此警告。

### 快取與互斥

- 在工作台資料目錄的 `cache/java/1.61.0/` 下，以工作區和 JDK 目錄的完整路徑區分快取。將路徑轉為小寫與正斜線，去除尾端分隔符，兩個路徑以換行分隔。Maven 另以換行依序附加 `maven`、同樣正規化的儲存庫路徑與鏡像識別（未指定為空字串）。取 UTF-8 的 SHA-256 前 24 個十六進位字元。使用短子目錄 `c`、`d`、`home` 和 `tmp`。快取由使用者管理，不檢查連結。拒絕位於工作區路徑下的快取。不自動清除快取。
- 啟動前以 Emacs 檔案鎖保護此快取，在 `-data` 之外鎖定。即使個人設定停用鎖或改寫位置，也使用此專用位置。無法確認持有時不啟動。不搶鎖，不跳出詢問。占用時提示「此專案的 Java 服務仍在使用中。請關閉另一個 TraceForge。若剛才異常結束，請稍候一分鐘，再重新載入文件。」
- 新取得鎖時讀取同目錄的 `jdt-process`。無記錄、舊 PID 已消失或建立時間不同時允許啟動。PID 與建立時間都相符時顯示占用提示。記錄損壞、讀取失敗、PID 仍存在但無法取得建立時間時，提示路徑與確認 Java 已結束後的處理方式。上述拒絕均先釋放新鎖。已持有鎖的同一 Emacs 可立即重連，不重查舊記錄。
- 在 Eglot 取得初始化選項時，以同目錄暫存檔改名更新記錄。內容為行程編號、空格、建立時間（從 Unix 紀元起算的奈秒整數），以換行結尾。無法記錄時停止該行程並顯示原因。退出後保留記錄。建立 Java 行程與發布記錄之間，若 Emacs 異常結束，這次的行程可能沒有記錄。
- 同一 Emacs 可重用自己的鎖。停止、握手失敗及撤銷信任後仍保留鎖，直到 `kill-emacs-hook` 先停止本行程的 Java 服務再解鎖。解鎖失敗不阻擋退出。

## 限制與錯誤

- `traceforge-java-lsp-stop` 只取消 Java 檢查並立即停止工作台管理的 Java 服務。異常退出時鎖可能暫時無法取得。服務或快取失敗不影響其他語言及一般編輯。
- 純 Java 不載入 `lib` 中的 jar 或解析建置工具的相依套件。三種模式都不支援 Lombok。服務可能回報找不到這些類別。不保證外部程式改動檔案後立即更新。信任檢查與匯入設定不提供沙箱。

### 用法查詢的範圍

- 指定 [`java.search.scope`](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/preferences/Preferences.java#L588-L597) 為 `projectOnly`。[JDT LS 查詢用法](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/handlers/ReferencesHandler.java#L62-L73)時納入主程式、測試來源及引用專案，排除系統與應用程式類別庫。只關閉 `java.references.includeDecompiledSources` 仍會回報[有原始碼的類別位置](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/handlers/ReferencesHandler.java#L202-L208)。
- 啟用類別內容能力後，沿用預設範圍查 `String`，在 JDK 21.0.13.1 實測耗時 25.206 秒，回傳 10 筆專案位置與 81,221 筆類別庫位置。移除測試副本的 `src.zip` 後查 `String` 和 `Object` 都收到 `-32603` 錯誤。以 `projectOnly` 重試，兩種環境查 `String` 都只收到 10 筆專案位置，查 `Object` 都只收到 1 筆。

- `src/main/java` 與 `src/test/java` 並存時，Find Usages 和 Show Usages 實測只涵蓋已開過檔案的來源根，漏列時沒有提示。只開主程式，等收到診斷後再等 10 秒仍只列 3 處。開啟測試檔後會列出含測試呼叫的 4 處。重用同一快取重啟兩次，每次都要先在每個來源根各開一份檔案再查詢。
- 在[來源根推斷](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/org.eclipse.jdt.ls.core/src/org/eclipse/jdt/ls/core/internal/managers/InvisibleProjectImporter.java#L149-L165)中，`java.project.sourcePaths` 會取代自動推斷。試設前述兩個目錄時首次查詢即列出 4 處，但再開 `src/extra/java` 下的檔案只能檢查語法，失去原有型別診斷，因此未採用。

### 停止方式的依據

- 使用 Windows Emacs 31.1 批次 Eglot、JDK 21.0.13.1 與 JDT LS 1.61.0，重複開啟兩個 Java 檔案的同一工作區。每組略過首次啟動，10 筆重連取最大值為 P95。各組都查到跨檔定義和預期診斷。部分樣本與其他 Java 試驗同時執行。這是選擇停止方式的試驗，不代表工作台效能。

| 上一次服務的停止方式 | 握手完成 | 服務回報 Started | 定義和診斷皆已收到 |
| --- | --- | --- | --- |
| 立即停止 | 3.961 秒 | 4.281 秒 | 5.572 秒 |
| 等 3 秒後立即停止 | 4.065 秒 | 4.217 秒 | 5.469 秒 |
| 等 3 秒後要求正常關閉 | 2.675 秒 | 3.447 秒 | 4.708 秒 |

- 立即停止的兩組握手慢 1.286 至 1.390 秒，定義與診斷均收到慢 0.761 至 0.864 秒。另兩次在收到診斷後立即要求正常關閉，等候 10 秒仍未退出。沿用共用停止方式，不讓介面等待。
- 兩次強制結束測試 Emacs，舊 Java 行程約 37 秒後退出。第二個 Emacs 立即取鎖時均遭拒，稍後舊行程退出後可取得。鎖仍視為占用的原因未確認，不能假設它會等候所有舊行程退出。另一次工作台 GUI 測試在第 36.7 秒取得鎖，當下行程清單仍有舊 PID，稍後查詢已退出。無法確認實際重疊時間，因此加入行程核對。

- 加入行程記錄後，使用同一套工具在隔離的原生 GUI 工作台重測 5 次。第一個 Emacs 收到診斷後，第二個先確認拒絕，再每隔約 20 毫秒重試取鎖。強制結束第一個 Emacs。第二個確認持鎖後重新載入文件。五次都查到定義與診斷。下表的等待時間自開始重試起算，包含強制結束前的檢查。行程間隔依 Windows 記錄的舊 JVM 退出和新 JVM 建立時間計算。這些結果不能證明所有異常退出情況都不會重疊。

| 次序 | 等待取得鎖（秒） | 舊 JVM 退出至新 JVM 建立（秒） |
| --- | --- | --- |
| 1 | 34.711 | 1.106 |
| 2 | 35.395 | 1.086 |
| 3 | 34.592 | 1.014 |
| 4 | 35.396 | 1.056 |
| 5 | 34.682 | 1.334 |

## 效能要求

- 在 Windows 原生 GUI 量測按鍵處理與收到回覆至重繪，P95 分別不超過 50 與 150 毫秒。另列語言服務等待時間。
- 啟動 Java 服務期間 Emacs 單次停頓不得超過 150 毫秒。另列首次和重用快取的就緒時間與 JVM 記憶體，不另設上限。
