# 執行與測試

- `parts`:
    - [工具鏈與建置](../../lisp/sd-leaf-toolchain.md) (planned): 管理工具鏈選擇與建置。
    - [Run 工具窗](../../lisp/sd-leaf-run.md): 協調專案信任、執行組態、手動執行、重跑與停止。
    - [Run 操作介面](../../lisp/sd-leaf-run-view.md): 顯示執行分頁、處理輸入編輯並轉送工具操作。
    - [純 Java 執行設定](../../lisp/sd-leaf-run-java.md): 選取 JDK，準備編譯與主類別啟動資料。
    - [Gradle 執行設定](../../lisp/sd-leaf-run-gradle.md): 讓 Gradle 建置主類別所在模組，產生啟動引數。
    - [Maven 執行準備](../../lisp/sd-leaf-maven-prepare.md): 核對執行許可與 POM，協調同步、建置與啟動前檢查。
    - [Maven 建置請求](../../lisp/sd-leaf-maven-requests.md): 讀取 Maven 執行模型、要求增量建置並重新核對模型。
    - [Maven 執行路徑](../../lisp/sd-leaf-maven-paths.md): 核對建置模組、主要來源與執行類別路徑。
    - [Go 執行設定](../../lisp/sd-leaf-run-go.md): 選擇 Go 工具，準備套件建置與啟動資料。
    - [Python 執行設定](../../lisp/sd-leaf-run-python.md): 選擇直譯器並建立目前檔案的執行設定。
    - [框架啟動設定](../../lisp/sd-leaf-run-framework.md): 從專案設定辨認框架入口，提供可供選擇的本機啟動設定。
    - [Go 測試事件](../../lisp/sd-leaf-test-go-events.md): 解析合併輸出，記錄套件、測試與子測試的狀態及輸出。
    - [Go 測試設定](../../lisp/sd-leaf-test-go.md): 依游標和檔案選取測試，準備執行引數及暫存位置。
    - [unittest 執行腳本](../../scripts/sd-leaf-unittest.md): 執行 Python 標準庫測試並輸出相容的測試事件。
    - [Python 測試設定](../../lisp/sd-leaf-test-python.md): 判斷檔案、類別與方法，準備執行設定並定位來源。
    - [測試執行分頁](../../lisp/sd-leaf-test-tab.md): 管理測試程序、左右窗格、事件結算、畫面更新與清理。
    - [測試結果樹](../../lisp/sd-leaf-tests.md): 顯示測試狀態與所選項目的輸出，提供導覽及操作入口。
    - [偵錯](../../lisp/sd-leaf-debug.md) (planned): 管理偵錯工作階段、斷點與變數。
- `depends`:
    - [工作台與信任](bd-tree-workbench.md): 取得目前分頁、信任、儲存、確認視窗與動作。
    - [搜尋與預覽](bd-tree-search.md): 依 Find 的焦點分派重跑，提供失敗項目巡覽。
    - [語言服務與專案匯入](bd-tree-languages.md): 取得 Java 專案的建置許可、歸屬、同步與執行相依資料。
    - [本機程序與主控台](bd-tree-process.md): 將命令與輸入送到執行器，接收輸出和結束狀態。
- `tags`:

## Table of Contents

- [執行範圍與鍵位](#執行範圍與鍵位)
- [框架啟動](#框架啟動)
- [Java 主類別](#java-主類別)
- [Go 測試](#go-測試)
- [Python 測試](#python-測試)
- [測試結果](#測試結果)
- [Java 測試驗證條件](#java-測試驗證條件)
- [組合與資料流](#組合與資料流)

---

## 執行範圍與鍵位

- 從目前檔案和游標選擇 Go、Python 或 Java 執行設定。確認信任、儲存和所需的建置許可後才啟動。重跑沿用先前的選擇，停止只針對這次執行。工具鏈管理與偵錯仍在規劃中。
- 下表來自四款 IDE 2026.3.2 的 Windows 預設鍵位。只代表動作綁定，各產品的可用情境與實際操作仍待核對。

| 動作 | 預設按鍵 |
| --- | --- |
| RunClass | Ctrl+Shift+F10 |
| Run | Shift+F10 |
| Rerun | Ctrl+F5 |
| RerunTests | Alt+Shift+R |
| Stop | Ctrl+F2 |
| ActivateRunToolWindow | Alt+4 |
| PreviousOccurence、NextOccurence | Ctrl+Alt+↑、Ctrl+Alt+↓ |
| EditSource | F4 |

- GoLand 的 `intellij.platform.execution.impl.actions.xml` 登記 RerunTests。測試外掛另登記 RerunFailedTests，英文動作名稱為 Rerun Failed Tests。上述預設鍵表中沒有這個識別子的直接綁定。

[回到目錄](#table-of-contents)

---

## 框架啟動

規劃由 *框架啟動設定* 辨認 Java、Go、Python 專案中的本機啟動入口，交給 *Run 工具窗* 選擇。若同一專案有兩個可啟動服務，使用者應能辨識並選擇其中一個。未辨認到框架時保留原有的語言執行選項。

框架設定沿用既有信任、儲存與建置許可流程。哪些框架可用、如何判定入口及對應的產品操作，須依具體專案分別核對。

[回到目錄](#table-of-contents)

---

## Java 主類別

- 純 Java 專案依來源設定編譯及執行。已載入並由 Java 服務接管的 Maven 主類別可從 Run 工具窗執行。TraceForge 在同步與增量建置前另行確認執行許可，準備完成才替換舊程序。這是 TraceForge 的安全措施。已驗證雙模組專案的執行與取消，尚未與 IDEA 並排比對快捷鍵、確認視窗、進度、焦點及工具窗操作。
- 使用者在已載入的 Gradle 專案手動執行 Java 主類別時，Run 另行確認許可，避免與同一工作台的匯入或同步重疊。由 Gradle 建置主要來源集並提供執行類別路徑，再由主控台直接啟動 Java，保留主程式的結束碼。離線模式沒有沙箱。停止後個別工作仍可能繼續，其他工作台、IDEA 或命令列也能同時建置。已接入 Run，尚未與 IDEA 並排比對。
- 本機 IDEA 2026.3.2 的委派建置範本使用 JavaExec。依 [Gradle 設定](https://www.jetbrains.com/help/idea/gradle-settings.html)與 [Application 設定](https://www.jetbrains.com/help/idea/run-debug-configuration-java-application.html)，建置與應用程式可使用不同的 JVM。實際工作清單、工作目錄與 JDK 選擇仍待比對。

[回到目錄](#table-of-contents)

---

## Go 測試

- 先支援在受信任的工作台手動執行一個 Go 套件內的測試。開啟 `_test.go` 後按 Ctrl+Shift+F10，游標在支援的測試函式內時執行該函式，其他位置執行該檔案的測試。沒有可用測試時提示原因，不退回執行整個套件。手動重跑須重新執行，不重播快取。
- GoLand 2026.3.2 的測試組態會依函式或檔案建立篩選條件，建議名稱例如 `TestBasic in example.org/sample` 或原檔名。這是安裝檔的靜態比對，無法據此推論完整命令、快取策略或分頁文字。表格測試與內層子測試的選取仍待比對。

[回到目錄](#table-of-contents)

---

## Python 測試

- 受信任專案支援 unittest。PyCharm 2026.3.2（`PY-263.9005.85`）的自動偵測依安裝的框架決定，以下以已選用 unittest、可辨認的 TestCase 為準。
- 在可辨認的測試方法中按 Ctrl+Shift+F10 執行該方法，在類別其他位置執行該類別，在類別外執行整份測試檔。右鍵選單沿用相同判定。沒有辨認到測試類別的檔案保留一般腳本操作。
- 重跑保留原檔案與原來的執行方式，包含一般腳本、整檔測試、類別或方法。選取的類別或方法已不存在時提示原因。結果樹依類別與方法分層，同一方法的子測試和多次錯誤保留在該方法的輸出。

| 游標所在位置 | 從安裝檔推得的選擇 |
| --- | --- |
| `Ledger(unittest.TestCase)` 的 `test_deposit` 內 | 該方法 |
| 同一類別的 `setUp` 內 | 整個類別 |
| 類別外的匯入行，檔內有頂層的 `Ledger` | 整個測試檔，檔名不必以 `test_` 開頭 |
| 只有頂層 `def test_deposit()`，沒有測試類別 | 即使檔名以 `test_` 開頭，僅憑這些條件仍不會成為 unittest 目標 |

[回到目錄](#table-of-contents)

---

## 測試結果

- Go 與 Python 共用 Run 的信任、儲存、分頁、停止與重跑。*測試執行分頁* 接收主控台解碼後的輸出，交給 *測試結果樹* 顯示。以執行器回報、事件及停止狀態合併判定結果。
- Go 的套件狀態與逐項測試分開結算，零筆符合不能顯示成通過。Python 沒有測試和方法內呼叫 `os._exit(0)` 都可能回傳 0，後者若只有開始事件而沒有結束摘要，須能辨識結果不完整。
- GoLand 的結果樹預設隱藏通過、顯示略過、追蹤執行中項目。自動追蹤不開啟來源，主動巡覽失敗、Enter 或雙擊則可要求開啟。按鍵優先順序、分隔窗格、工具列、圖示及停止後的焦點仍待並排驗收。

[回到目錄](#table-of-contents)

---

## Java 測試驗證條件

- JUnit 5 尚未實作。驗證時使用受信任且取得建置許可的 Maven 和 Gradle 離線樣本。分別核對測試來源、編譯輸出與測試類別路徑。Maven 主程式排除測試來源，Gradle 主程式使用 main 來源集，不能用這些清單推定測試相依已齊全。
- 在 `e583c0d` 檢查的隔離樣本中，Maven 的 `repo` 與 Gradle 的 `modules-2` 未找到 Jupiter API、引擎及 Platform 啟動器。此結果不涵蓋個人儲存庫。Gradle 隨附工具或 IDEA 外掛不代表專案已解析這些相依。
- 以下是待驗證案例。IDEA 的內建 JUnit 組態只做過靜態檢查，未確認委派給 Gradle 的操作。

1. 在 `LedgerTest.testFee` 內預期選取 `testFee()`，類別其他位置選取 `LedgerTest`。另核對單一類別和多類別檔案在空白處的可用操作，不預設能執行全部類別。
2. 比對通過、斷言失敗、例外、略過、中文輸出及來源定位。建置失敗或中斷後必須辨認結果不完整。
3. 執行單一方法後移動游標再重跑，核對是否仍執行原方法。刪除原方法後驗證失效提示。

[回到目錄](#table-of-contents)

---

## 組合與資料流

```mermaid
flowchart TB
    accTitle: 執行與測試的資料流
    accDescr: 依選取建立執行設定，經必要建置啟動程序，再把結果送回主控台或測試樹。
    Context["editor.#lt;selection#gt;"] -->|判斷目標| Config["run.#lt;configuration#gt;"]
    Framework["project.#lt;framework#gt;"] -.->|規劃：可選啟動入口| Config
    Config -->|需要建置| Build["build.#lt;project#gt;"]
    Build -->|可執行的產物| Job["process.#lt;session#gt;"]
    Config -->|直接執行| Job
    Job -->|輸出與結束原因| View["view.#lt;console#gt;"]
    Job -->|事件與結束原因| Tree["test.#lt;result#gt;"]
```

[回到目錄](#table-of-contents)

---
