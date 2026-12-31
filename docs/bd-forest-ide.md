# Windows 整合開發環境

- `parts`:
    - [工作區啟動](bd-forest-ide/bd-tree-startup.md): 從啟動參數建立獨立工作階段，組合核心功能並回報初始化錯誤。
    - [工作台與信任](bd-forest-ide/bd-tree-workbench.md): 提供視窗、動作、偏好、專案信任、共用路徑檢查與整批復原。
    - [搜尋與預覽](bd-forest-ide/bd-tree-search.md): 將檔內尋找、全域導覽和跨檔查詢連到可核對的來源位置。
    - [語言服務與專案匯入](bd-forest-ide/bd-tree-languages.md): 核對工作區、啟動語言服務，管理 Java 建置模型與同步。
    - [程式碼導覽與操作](bd-forest-ide/bd-tree-insight.md): 將開發動作連到補全、宣告、用法、診斷及程式碼修改。
    - [程式碼修改](bd-forest-ide/bd-tree-edits.md): 將服務提供的文字建議轉為可驗證、可復原的編輯。
    - [本機程序與主控台](bd-forest-ide/bd-tree-process.md): 提供不經終端模擬的執行、輸入輸出、停止與結束回報。
    - [執行與測試](bd-forest-ide/bd-tree-run.md): 從編輯位置決定執行目標，準備建置、重跑並顯示測試結果。規劃納入框架啟動設定。
    - [互動終端機](bd-forest-ide/bd-tree-terminal.md): 將工作台的終端分頁接到 Windows 虛擬主控台。
    - [Git 版本控制](bd-forest-ide/bd-tree-git.md): 在本機工作樹檢視變更、追溯歷史、比較、加入及提交。
    - [環境診斷](bd-forest-ide/bd-tree-doctor.md): 從命令列或編輯器檢查核心依賴與語言服務，提供修復建議。
    - [部署](bd-forest-ide/bd-tree-deploy.md): 核對產物、目標與部署許可，回報外部環境的更新結果。
- `depends`:
- `tags`:

## Table of Contents

- [產品與版本基準](#產品與版本基準)
- [從程式找到主題](#從程式找到主題)
- [跨主題操作](#跨主題操作)
- [組合與資料流](#組合與資料流)

---

## 產品與版本基準

- 在 Windows 原生 GNU Emacs GUI 提供 IntelliJ IDEA、GoLand、PyCharm 與 DataGrip 的操作流程。同一專案的鍵盤、滑鼠、選單與工具窗共用動作和選取範圍。切換產品設定時須保留對應的操作習慣。外掛也能登記動作，不提供外掛市集。
- 依產品分開比對畫面、焦點、選取、命令效果及取消後的狀態。沒有個人覆寫時採用該版 Windows 預設值。PyCharm 未找到自訂鍵位與配色檔，實際畫面待核對。缺少參照或功能時保留為未驗收。基準改變時重驗受影響的操作。

| 產品 | 版本 | 快捷鍵 | 編輯器配色 | 介面主題 |
| --- | --- | --- | --- | --- |
| IntelliJ IDEA | 2026.3.2 | Windows copy | Darcula-Aery | Islands Dark |
| GoLand | 2026.3.2 | Windows copy | Darcula-Aery | Islands Dark |
| PyCharm | 2026.3.2 | 同版 Windows 預設 | 同版預設 | 未確認 |
| DataGrip | 2026.3.2 | IntelliJ (Windows) | Islands Dark | Islands Dark |

[回到目錄](#table-of-contents)

---

## 從程式找到主題

- [啟動腳本](../scripts/start.ps1)與[初始化入口](../scripts/bootstrap.el)由 *工作區啟動* 串接。以下以 [Lisp 模組](../lisp/)去掉 `traceforge-` 的名稱辨認功能。各主題的組成清單連到詳細設計。
- *工作台與信任* 涵蓋視窗、動作、編輯、整批復原（`edit-batch`）、外觀、設定、外掛、彈窗與信任，也提供共用的 `workspace` 檢查、[Windows 路徑函式](../scripts/workspace-paths.ps1)和連按 Shift 手勢。
- *搜尋與預覽* 涵蓋 `find`、`search`、`symbols` 與 `text-` 系列。*語言服務與專案匯入* 涵蓋各語言的工作區檢查（`go-workspace`、`python-workspace`、`java-workspace`）、語言套件、連線、查詢與 Java 建置專案同步（`maven`）。
- *程式碼導覽與操作* 涵蓋 `code`、補全、位置、導覽、用法與問題清單。*程式碼修改* 涵蓋其餘 `edit-` 系列與 `workspace-edit`，負責建議的接收、目標核對、重新命名、快速修正、格式化及匯入整理。
- *本機程序與主控台* 涵蓋 `run-console` 與原生執行器。*執行與測試* 涵蓋其餘 Run 操作、Maven 執行準備（`maven-prepare`、`maven-requests`、`maven-paths`）、Gradle 腳本及測試。*互動終端機* 涵蓋 `terminal` 系列與 ConPTY。*Git 版本控制* 涵蓋 `git` 系列和 Git 專用的路徑及讀檔腳本。
- [安裝與檢查腳本](../scripts/)及[原生元件](../native/)依其支援的功能歸組。共用的[原生安裝程序](../native/install-helper.ps1)沒有獨立設計，修改前要同讀 *本機程序與主控台* 和 *互動終端機*。
- [測試](../tests/)、各模組的量測程式與[啟動報告讀取器](../scripts/read-launch-report.ps1)沒有獨立主題。修改前先讀受測主題、對應模組的行為與效能紀錄。尚未實作的工具鏈、偵錯、資料庫和技術文件預覽見[開發階段](../README.md#roadmap)。

[回到目錄](#table-of-contents)

---

## 跨主題操作

- 啟動時先建立工作階段與可用的動作環境。功能按情境取得焦點所在的分頁、檔案或工具窗。全域操作與右鍵選單對同一份選取採用同一判定。
- 語言服務、執行、終端與版本控制共用專案信任。需要建置許可時另行詢問。切換工作階段或撤銷信任時，舊請求的回覆不得寫回新工作區。
- 搜尋與語意導覽共用來源定位。程式碼修改核對服務與文件版本後，交給工作台整批套用和復原。預覽不更動來源，驗證失敗時不套用。套用中出錯或取消時嘗試還原整批文字。外部掛鉤的副作用與 Emacs 無法取消的變更群組不保證還原。
- Run 和 Git 共用本機執行通道，各自決定命令、許可及結果判定。互動終端需要終端機協定，使用另一條連線。
- 規劃中的 *環境診斷* 讓命令列與編輯器共用同一套安裝檢查。在編輯器內另由 *語言服務與專案匯入* 提供目前連線與工作區狀態。診斷不代替使用者啟動專案。
- 規劃由 *執行與測試* 辨認框架啟動設定，沿用本機執行流程。*部署* 取得建置產物後，須另行確認目標與產物，專案信任和本機建置許可均不授權部署。結果回到原工作區，無法確認外部狀態時須明示。

[回到目錄](#table-of-contents)

---

## 組合與資料流

```mermaid
flowchart TB
    accTitle: Windows 整合開發環境的資料流
    accDescr: 工作階段依情境分派動作。規劃由命令列與編輯器各自呈現診斷，框架設定交給本機執行，部署另行授權並回報結果。
    Session["session.#lt;project#gt;"] -->|建立與設定| Surface["ui.#lt;surface#gt;"]
    Profile["profile.#lt;product#gt;"] -->|鍵位與外觀| Surface
    Surface -->|焦點與選取| Action["action.#lt;context#gt;"]
    Extension["extension.#lt;provider#gt;"] -->|登記動作| Action
    Action -->|一般操作| Feature["feature.#lt;workflow#gt;"]
    Action -->|需要許可| Gate["policy.#lt;scope#gt;"]
    Gate -->|核准範圍| Feature
    Feature -->|查詢或執行| Backend["backend.#lt;provider#gt;"]
    Backend -->|結果與狀態| Feature
    Feature -->|核對原工作階段| Surface
    CLI["cli.#lt;check#gt;"] -.->|規劃：檢查安裝| Report["report.#lt;environment#gt;"]
    Report -.->|規劃：命令列報告| CLI
    Feature -.->|規劃：連線與工作區狀態| Report
    Report -.->|規劃：編輯器報告| Surface
    Framework["config.#lt;framework#gt;"] -.->|規劃：本機啟動設定| Feature
    Surface -.->|規劃：選取產物與部署目標| Confirm["policy.#lt;deployment#gt;"]
    Confirm -.->|規劃：另行核准產物與目標| Deploy["deploy.#lt;target#gt;"]
    Deploy -.->|規劃：核對原工作階段並回報| Surface
```

[回到目錄](#table-of-contents)

---
