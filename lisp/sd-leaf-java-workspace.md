# Java 工作區檢查

- `parts`:
- `depends`:
    - [工作台](sd-leaf-workbench.md): 核對回報的工作區等於工作台根。
    - [專案信任提示](sd-leaf-trust-ui.md): 辨認本次持續信任的期間，拒絕舊許可。
    - [語言工作區檢查](sd-leaf-workspace.md): 核對信任與 Windows 路徑、啟動查詢、取消並交付有效回報。
    - [Java 語言服務安裝](../scripts/sd-leaf-jdtls-install.md): 依版本與安裝位置辨認 JDT LS 的啟動檔及共用設定。
- `tags`:

## 職責與邊界

[Java 工作區模組](traceforge-java-workspace.el) 只接受工作台內以 `java-mode` 編輯的 `.java` 檔案，副檔名不分大小寫。以工作台根作為工作區。查詢不執行 Java、建置工具或專案程式。

## 資料流

```mermaid
flowchart LR
    File[Java 文件] --> Check[共用工作區檢查]
    Check --> Paths[核對 Windows 路徑]
    Paths --> Type[從目前文件往上辨認專案類型]
    Type -->|純 Java| Tool[核對 JDT LS 與 JDK]
    Type -->|根 POM 且開放辨認| Repo[核對本機儲存庫及鏡像]
    Repo -->|合格| Tool
    Repo -->|不合格| Verify
    Type -->|根設定檔且開放辨認| Gradle[核對 Gradle 與可選的快取]
    Gradle -->|合格| Tool
    Gradle -->|不合格| Verify
    Type -->|其他標記| Refuse[回報未支援的標記]
    Refuse --> Verify[核對回報與信任快照]
    Tool --> Verify
    Verify -->|有效但檢查失敗| Result
    Verify -->|有效且檢查通過| Allowed{純 Java 或已有相符許可}
    Allowed -->|是| Result[交付工具或原因]
    Allowed -->|否| Offer[保留待確認選項並回報原因]
    Verify -->|失效| Drop[捨棄]
    Cancel[取消] --> Drop
```

## 介面與資料

- `traceforge-java-workspace-check` 接受一個回呼。回呼依序接收結果和原因，只有一項非 nil。純 Java 成功結果依序為工作區根、`java.exe`、Equinox 啟動 jar 和 `config_win/config.ini` 的完整路徑。使用正斜線，根目錄含尾端斜線。工具路徑的磁碟代號統一為小寫。`traceforge-java-workspace-cancel` 取消目前文件的查詢，不通知回呼。
- 安裝端以 `traceforge-java-workspace-script` 指定[檢查腳本](../scripts/check-java-workspace.ps1) 的完整路徑。以 `TRACEFORGE_JAVA_PATHS` 傳遞工作台根與檔名。沿用共用查詢的編碼與上限。純 Java 成功回報狀態、深度零、根目錄各段的短檔名及三個工具路徑，失敗只回報原因代碼。
- 只檢查目前檔案到工作台根的路徑，不掃描其他子目錄。未開放 Gradle 時由近至遠，逐層依序檢查 `pom.xml`、`build.gradle`、`build.gradle.kts`、`settings.gradle`、`settings.gradle.kts`、`.project`、`.classpath`、`.factorypath`。未開放任一建置系統辨認時，遇到第一個同名項目就提示「尚未支援匯入」及該名稱，不讀取內容。開放 Gradle 時優先核對根目錄，避免子目錄的錯誤掩蓋應撤銷許可的情況。

### Maven 辨認與許可目標

- 啟動器接入 Maven 操作後才開放辨認。只開放 Maven 時仍拒絕上述 Gradle 與 Eclipse 標記，無論同層是否有 POM。只接受工作台根有一般檔案 `pom.xml` 的 Maven 專案。允許這條路徑上的子 POM，不接受目錄、短名別名或改指其他位置的 POM。只有子 POM 時提示另開其專案根。不解析 POM 或追蹤模組。無任何標記時仍走純 Java。
- 有根 POM 時，取 `TRACEFORGE_MAVEN_REPOSITORY`，未設定才取 `%USERPROFILE%/.m2/repository`。接受正反斜線。須為既有、專案外的本機固定磁碟目錄，使用完整長檔名。拒絕空值、分號、接合點和符號連結。無效時停止並提示指定目錄，不建立、不回退。只檢查預設位置的 `settings.xml` 是否存在，不讀取內容。
- `TRACEFORGE_MAVEN_MIRROR_ID` 未設定時不配置鏡像。指定時限 1 至 128 個 ASCII 字元，首字為英數，後續可含英數、點、底線與連字號。空值或不合法時提示修正。識別區分大小寫。
- 核對通過但尚未許可時，提供待確認的工作台根、儲存庫路徑、鏡像識別及是否有個人設定檔，對服務只交付需載入的原因。同一信任期間重查，若根目錄、儲存庫、鏡像識別與個人設定檔狀態不變，沿用同一選項物件。使用者明確確認目前選項才給予本次許可，不寫入信任記錄。重新檢查通過且許可相符，才在原成功結果後附加 Maven 設定。
- 許可綁定本視窗的信任識別子、工作台根、已檢查的儲存庫完整路徑及鏡像識別。撤銷信任、切換專案、重新檢查發現儲存庫或鏡像不同時，舊選項不能授權，舊許可不能復用。確認後啟動與手動同步前皆要重查，不監看環境變數或檔案變化。

#### 介面

- [工作區模組](traceforge-java-workspace.el) 的 `traceforge-java-workspace-maven-enable` 控制辨認開關。不沿用父行程的同名選擇。停用清除許可，仍在途的 Maven 回報只通知一次已停用。取消文件檢查或撤銷信任的舊回報仍不交付。
- `traceforge-java-workspace-maven-option` 只提供目前有效的 `traceforge-maven-option`，包含根目錄、儲存庫路徑、鏡像識別、個人設定檔存在狀態與信任期間。選項在回呼前就緒。較早送出而較晚完成的檢查不可改變新選項或許可。較舊結果與目前狀態一致時照常交付，衝突時拒絕並回報原因。
- `traceforge-java-workspace-maven-allow` 只接受目前選項物件，可重複確認。`traceforge-java-workspace-maven-allowed-p` 依信任期間、根、儲存庫和鏡像判斷許可。路徑不分大小寫。個人設定檔存在狀態變更會更換選項，不會單獨撤銷許可。獲准後的成功回報以第五項交付選項。
- 依收到的結果判定。根 POM 消失、目前文件到根之間任一 POM 類型不符、為連結或短名別名，或儲存庫、鏡像不合格時，撤銷整個工作台的 Maven 許可。未開放 Gradle 時遇到 Gradle 標記，或遇到 Eclipse 標記，只拒絕該分頁。查詢逾時、暫時失敗或缺少 Java 工具不交付工具，不因此撤銷許可。若根 POM 消失且沒有子 POM，或改用其他合格儲存庫、鏡像，同時缺少 Java 工具時只回報工具問題。等下次取得完整結果再判定是否撤銷。

### Gradle 辨認與許可目標

- `traceforge-java-workspace-gradle-enable` 單獨控制辨認，預設關閉。未啟用時不沿用父行程的 `TRACEFORGE_JAVA_GRADLE`，維持原先的拒絕順序與文字。單獨啟用 Maven 不會開放 Gradle。
- 只接受工作台根有一個 `settings.gradle` 或 `settings.gradle.kts`。可另有一個 `build.gradle` 或 `build.gradle.kts`。只有建置檔時，提示建立根設定檔或另開含設定檔的專案。根有 POM 和 Gradle 標記時拒絕混用。全程不解析腳本、不讀取 Wrapper、不往工作台根以上查詢。
- 同層兩個設定檔或兩個建置檔並存時拒絕。沿路允許子建置檔。Gradle 工作區的中間目錄遇到另一個設定檔或 POM 時，只拒絕該文件，提示另開對應的專案根。Maven 工作區遇到子 Gradle 標記也只拒絕該文件。保留對 Eclipse 標記的拒絕。所有採用的標記都須為一般檔案，拒絕目錄、短名別名及改指其他位置的連結。
- 使用者須以 `TRACEFORGE_GRADLE_HOME` 指定可信的 Gradle 8.5。核對 `lib` 內 8.5 的 launcher、bootstrap、core 與 `agents` 下的 instrumentation agent JAR。`init.d` 只接受隨附的 `readme.txt`。分發目錄頂層不可有 `gradle.properties`。缺少或無效時說明原因與指定方式，不提供 Load，不改採其他來源。這些結構檢查不驗證其餘檔案或來源。
- 允許以 `TRACEFORGE_GRADLE_DEPENDENCY_CACHE` 指定另備的 8.5 唯讀快取。其下須有 `modules-2/files-2.1` 與 `modules-2/metadata-2.106` 目錄，拒絕帶有 `modules-2/modules-2.lock` 或 `modules-2/gc.properties` 的副本。未設定時不附加快取，不沿用 `GRADLE_RO_DEP_CACHE`。不複製、不改存取權限，也不逐檔核對套件。
- 兩個指定目錄及上述必要項目皆使用專案外既有的本機固定磁碟長路徑，接受正反斜線，不接受空值、分號、接合點或符號連結。Gradle 只接受 JDK 21。明確指定的工作台 JDK 版本不符時提示改用 21，系統 JDK 不符時沿用自動搜尋。

#### 共用許可介面

- `traceforge-java-workspace-option` 取得本視窗、工作台根與目前信任期間內唯一的有效選項。`traceforge-java-workspace-allow` 只接受該物件，`traceforge-java-workspace-allowed-p` 依授權範圍判斷。三者適用於 Maven 和 Gradle。原有 Maven 介面只適用於 Maven。
- 檢查腳本在三個工具路徑後，依序回報 `gradle`、分發目錄、快取目錄或 null、根設定檔名、根建置檔名或 null。核對欄位、路徑及檔名後提供 `traceforge-gradle-option`，包含根目錄、信任期間、Java 執行檔、分發目錄、快取目錄、兩個根檔名。沒有快取或建置檔時對應值為 nil。路徑不分大小寫，根檔名統一小寫。
- 已核對但待確認時只提示 Load Gradle Project。確認後仍須重查，才在原成功結果的第五項交付選項。與 Maven 共用先後順序規則。授權範圍包含 Gradle 選項的全部欄位，任一欄位改變就須重新確認。修改原檔內容不改變範圍。
- 停用一種辨認時只撤銷該種選項及許可。兩種開關的任一變動都會使在途的建置專案回報失效，不得改變目前選項。只通知一次。若該類型已停用，即使再開也回報「Maven 辨認已停用」或「Gradle 辨認已停用」。其他變動回報「辨認設定已變更，請重新檢查」。純 Java 成功照常交付。
- 重新檢查時，根設定檔消失、重複、類型不符、根建置檔重複或類型不符、根 POM 與 Gradle 並存、Gradle 分發目錄或指定快取不合格、專案改為其他類型或撤銷信任，皆使原許可失效。子目錄另有設定檔、POM 或不合格的子建置檔，以及任何位置的 Eclipse 標記，只拒絕該文件。開放 Gradle 且根目錄已沒有可用的建置標記時，即使同時遇到 Eclipse 或未開放的 POM 標記，也撤銷原許可，提示文字不變。缺少 Java 工具、逾時或暫時失敗不單獨撤銷許可。若根設定檔消失後沿路已無任何標記，且同時缺少 Java 工具，只回報工具問題，等下次取得完整結果再判定是否撤銷。

### 工具來源

- 使用 `%LOCALAPPDATA%/TraceForge/tools/jdtls-1.61.0/` 下的 `plugins/org.eclipse.equinox.launcher_1.8.0.v20260804-1928.jar` 與 `config_win/config.ini`。不符時提示執行 `scripts/install-jdtls.ps1`。
- JDK 供語言服務執行。先取 `TRACEFORGE_JAVA_HOME`，指定但不合格時停止並指出原因。未指定時取 `JAVA_HOME`。純 Java 和 Maven 均接受 21 以上。後者不存在或無效時，才在 `%USERPROFILE%/.jdks` 的第一層目錄選一份 21 版 JDK。不查詢 PATH 或 IDE 安裝目錄。
- 以 `release` 中的 `JAVA_VERSION` 核對版本。只接受一段或多段以點分隔的十進位整數。沒有此欄或無法解析時不採用，例如 `1.8.0_402` 與 `25-ea`。逐段按數值比較，缺段視為零。同版以目錄名的 Ordinal 順序取第一個。例如 `21.0.13.1` 優先於 `21.0.13.0.2`。須同時具備 `bin/java.exe`、`bin/javac.exe` 及 `lib/modules`。
- 工具與候選目錄須位於專案外，使用本機完整長檔名。不接受分號、接合點與符號連結。接受正反斜線。自動選取時略過不合格的候選。找不到時提示另備 JDK 21 及指定 `TRACEFORGE_JAVA_HOME` 的方式。

## 限制與錯誤

- 只核對當下的檔名、類型與版本資訊，不認證檔案來源、不逐檔重新驗證服務。使用者管理本機工具與快取。查詢失敗時仍可編輯。
- 不推斷專案的編譯目標，不負責執行匯入。只開啟單一子目錄時，不查找工作台根以上的建置標記。

## 工具位置驗證

在 Windows 原生 Emacs 31.1 GUI 以實際 Gradle 8.5、JDK 21 和 JDT LS 1.61.0 檔案核對未開放辨認時拒絕、開放後提示載入、確認並重查後交付同一選項，換成 Gradle 9.3.0 建立的快取後撤銷許可。此輪未啟動 Java 或 Eglot，匯入由語言服務另行驗證。

- 在另一組 Gradle 8.5 離線匯入對照中，使用 8.5 的 `metadata-2.106` 副本可找到範例套件。改用 9.3.0 的 `metadata-2.107` 副本時，即使背景程序收到快取路徑，仍與未提供快取時一樣無法解析該套件。此結果只涵蓋這兩版與單一套件。
