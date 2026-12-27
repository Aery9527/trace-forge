# 語言服務與專案匯入

- `parts`:
    - [Go 編輯套件安裝](../../scripts/sd-leaf-go-install.md): 在 TraceForge 的套件目錄安裝指定版本的 go-mode。
    - [語言服務安裝流程](../../scripts/sd-leaf-tool-install.md): 從指定來源下載並核對封裝，只發布完整的工具目錄。
    - [Python 語言服務安裝](../../scripts/sd-leaf-basedpyright-install.md): 安裝與核對 TraceForge 專用的 basedpyright。
    - [Java 語言服務安裝](../../scripts/sd-leaf-jdtls-install.md): 安裝與核對 TraceForge 專用的 Eclipse JDT LS。
    - [Go 編輯](../../lisp/sd-leaf-go.md): 為 Go 程式與模組定義提供本機編輯模式。
    - [Eglot 連線](../../lisp/sd-leaf-service.md): 依語言和工作區管理已核准的文件、連線與診斷。
    - [Go 模組目錄檢查](../../lisp/sd-leaf-go-workspace.md): 在信任範圍內核對 Go 檔案與模組目錄。
    - [Go 語言服務](../../lisp/sd-leaf-go-lsp.md): 在已核對的模組中共用 Eglot 連線與接收診斷。
    - [Python 工作區檢查](../../lisp/sd-leaf-python-workspace.md): 在信任範圍內選取 Python 工作區，核對語言服務、直譯器及套件目錄。
    - [Python 語言服務](../../lisp/sd-leaf-python-lsp.md): 設定並啟動 basedpyright，讓同一工作區的 Python 文件共用 Eglot 連線。
    - [Java 工作區檢查](../../lisp/sd-leaf-java-workspace.md): 辨認純 Java、Maven 與 Gradle 工作區，核對工具、相依來源與本次許可。
    - [Java 語言服務](../../lisp/sd-leaf-java-lsp.md): 按工作區和匯入設定隔離 JDT LS，處理 Java 連線、Maven 和 Gradle 匯入與重新載入。
    - [Java 建置專案操作](../../lisp/sd-leaf-maven.md): 提示可載入的專案，確認許可並從動作表同步 Maven 或 Gradle。
    - [Java 類別原始碼](../../lisp/sd-leaf-java-source.md): 向目前的 Java 服務取得類別內容，提供唯讀跳轉。
    - [語言服務自動啟動](../../lisp/sd-leaf-lsp.md): 隨分頁和信任變化啟動或停止語言服務。
    - [語言服務查詢](../../lisp/sd-leaf-lsp-query.md): 查詢目前文件的位置、說明、參數、改名範圍與建議、快速修正、整理匯入與解析結果、格式化修改，以及 Java 來源目錄與類別內容。撤銷過期查詢。
- `depends`:
    - [工作台與信任](bd-tree-workbench.md): 取得工作區、共用路徑驗證、信任期間、通知與使用者確認。
- `tags`:

## Table of Contents

- [開啟與查詢](#開啟與查詢)
- [建置專案匯入](#建置專案匯入)
- [IDEA 操作對照](#idea-操作對照)
- [組合與資料流](#組合與資料流)

---

## 開啟與查詢

- 開啟 Go、Python 或 Java 文件時，先按語言核對工具和工作區，再由 Eglot 管理連線。工具安裝與連線分開，開啟檔案不代表使用者已同意執行建置。
- 查詢須對應目前文件與服務。Java 可依服務提供的類別位置查看來源。匯入期間分開回報建置問題、文件歸屬與同步狀態，不能以單一文件已可查詢推斷整個專案已同步。

[回到目錄](#table-of-contents)

---

## 建置專案匯入

- 在受信任工作台，以根目錄的 `pom.xml` 匯入單一或多模組專案。載入時可能執行外掛並寫入專案與本機儲存庫。先提供可略過的載入入口，使用者明確確認後才啟用。許可只適用於本視窗持續信任的這段期間。沿用 IDEA 的 Ctrl+Shift+O 與動作名稱，首次只支援離線，須已開啟 Java 原始檔。與 IDEA 自動匯入、下載、工具視窗及動作情境的差異須逐項驗收。
- 受信任的工作台開啟 Java 檔案後，依根目錄的 `settings.gradle` 或 `settings.gradle.kts` 提示 Load Gradle Project，允許略過。只有建置檔時不開放，以免意外採用工作台上層的設定。支援以 Groovy 或 Kotlin DSL 描述的 Java 專案。根目錄同時有 Maven 與 Gradle 標記時停止匯入，提示另開明確的專案根。
- 匯入會執行建置腳本並啟動背景行程。採用明確指定的本機 Gradle 8.5，在專用快取離線匯入。載入前另行確認執行範圍及風險。本視窗持續信任且設定相同時，重新載入與服務重啟可執行修改後的腳本。停止服務後，已開始的工作仍可能繼續。
- Maven 與 Gradle 共用 Ctrl+Shift+O 與個人改鍵。動作搜尋依工作區顯示 Sync Maven Changes 或 Sync Gradle Changes，類型未知時顯示 Sync Changes。缺少相依套件時，保留已納入專案且可查詢的模組。驗證範圍見[小型專案量測](../../lisp/sd-leaf-maven-perf.md)。

[回到目錄](#table-of-contents)

---

## IDEA 操作對照

- 依本機 IntelliJ IDEA 2026.3.2（IU-263.9005.84）的 `ExternalSystemActions.xml`、`ExternalSystemBundle.properties`、`ProjectRefreshAction` 與 Windows 鍵位，以及 JetBrains 文件比對。下表的「一致」只涵蓋已核對的項目，沒有在兩個應用程式中並排操作。

| 操作 | 一致 | 有差異 | 未實測 |
| --- | --- | --- | --- |
| 辨認專案 | 本機資源的建置系統名稱、專案名稱、Load Gradle Project、Skip | TraceForge 要求先開啟 Java 來源檔，略過後可用共用同步動作重新開窗 | IDEA 略過後的操作、提示位置及窄視窗 |
| 同步 | 本機動作 ID、預設 Ctrl+Shift+O、Sync Gradle Changes，見[官方同步說明](https://www.jetbrains.com/help/idea/work-with-gradle-projects.html) | IDEA 依待同步通知啟用此動作。TraceForge 沒有變更通知，也不因沒有通知而停用手動入口。顯示文件已納入時，可能還查不到新設定 | Windows 實體按鍵、輸入法與其他熱鍵衝突 |
| 分發目錄與許可 | [IDEA 設定](https://www.jetbrains.com/help/idea/gradle-settings.html)也可指定本機 Gradle | IDEA 預設建議使用 Wrapper。TraceForge 限定本機 8.5，另有本視窗的執行許可 | IDEA 的載入確認步驟和焦點順序 |
| 重新載入 | 儲存建置檔後能手動同步 | TraceForge 尚無[Gradle 工具視窗](https://www.jetbrains.com/help/idea/jetgradle-tool-window.html)、Sync All Gradle Projects 或自動同步設定 | IDEA 同步失敗後的狀態與改動還原後的通知 |

- 建置檔變更通知、根目錄及子模組追蹤、工具窗和自動匯入仍待驗收。保留手動同步入口。

[回到目錄](#table-of-contents)

---

## 組合與資料流

```mermaid
flowchart TB
    accTitle: 語言服務與專案匯入的資料流
    accDescr: 各語言從工作區與工具取得連線，建置專案另核對許可。
    File["editor.#lt;document#gt;"] -->|語言與根目錄| Check["workspace.#lt;language#gt;"]
    Tool["tool.#lt;installation#gt;"] -->|可用工具| Check
    Check -->|一般來源| Service["service.#lt;connection#gt;"]
    Check -->|建置專案| Model["import.#lt;project#gt;"]
    Model -->|核准的設定| Service
    Service -->|文件與能力| Query["query.#lt;operation#gt;"]
```

[回到目錄](#table-of-contents)

---
