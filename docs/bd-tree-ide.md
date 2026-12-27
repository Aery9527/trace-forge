# Windows 整合開發環境

- `parts`:
    - [工作區啟動](../scripts/sd-leaf-launch.md): 在獨立的原生 Emacs 工作階段開啟指定專案。
    - [工作台](../lisp/sd-leaf-workbench.md): 組合專案樹、工具列、工具視窗、編輯分頁與狀態列。
    - [動作與快捷鍵](../lisp/sd-leaf-actions.md): 依操作情境提供鍵盤、滑鼠、選單和搜尋共用的動作。
    - [連按 Shift](../native/sd-leaf-shift.md): 將主視窗的兩次 Shift 按放交給目前的鍵位表。
    - [文字編輯](../lisp/sd-leaf-editing.md): 提供剪貼、選取、復原、行操作與儲存。
    - [外觀](../lisp/sd-leaf-appearance.md): 分開管理介面主題、編輯器配色與字型。
    - [設定](../lisp/sd-leaf-settings.md): 讓使用者搜尋、調整、套用和復原個人設定。
    - [擴充套件](../lisp/sd-leaf-plugins.md): 管理本機 Emacs 模組及套件的啟用與停用。
    - [檔內尋找](../lisp/sd-leaf-find.md): 在目前編輯器尋找、選取與取代文字。
    - [文件符號](../lisp/sd-leaf-symbols.md): 取得已開啟文件的符號並核對跳轉位置。
    - [文字搜尋](../lisp/sd-leaf-text-search.md): 定位 ripgrep，依搜尋條件取得磁碟檔案的文字命中與診斷。
    - [命中預覽](../lisp/sd-leaf-text-preview.md): 顯示文字搜尋的命中內容，核對原文並跳到對應位置。
    - [共用彈窗](../lisp/sd-leaf-popup.md): 管理暫時子視窗、位置、焦點與背景動作攔截。
    - [全域導覽](../lisp/sd-leaf-search.md): 依檔名、類別、符號、最近開啟紀錄與動作定位目標。
    - [Find 工具窗](../lisp/sd-leaf-find-window.md): 在工作台下方提供搜尋入口與可供瀏覽的結果。
    - [跨檔搜尋](../lisp/sd-leaf-find-in-path.md): 在指定範圍搜尋文字，預覽並選擇跨檔取代項目。
    - [專案信任選擇](../lisp/sd-leaf-trust.md): 記錄本機目錄的信任或安全預覽選擇，依目錄層級查詢。
    - [專案信任提示](../lisp/sd-leaf-trust-ui.md): 顯示安全模式，確認目前專案的信任選擇。
    - [補全套件安裝](../scripts/sd-leaf-completion-install.md): 在專用套件目錄一起安裝指定版本的 Company 與 Posframe。
    - [Go 編輯套件安裝](../scripts/sd-leaf-go-install.md): 在 TraceForge 的套件目錄安裝指定版本的 go-mode。
    - [語言服務安裝流程](../scripts/sd-leaf-tool-install.md): 從指定來源下載並核對封裝，只發布完整的工具目錄。
    - [Python 語言服務安裝](../scripts/sd-leaf-basedpyright-install.md): 安裝與核對 TraceForge 專用的 basedpyright。
    - [Java 語言服務安裝](../scripts/sd-leaf-jdtls-install.md): 安裝與核對 TraceForge 專用的 Eclipse JDT LS。
    - [終端畫面套件安裝](../scripts/sd-leaf-eat-install.md): 在工作台外安裝指定版本的 eat。
    - [Go 編輯](../lisp/sd-leaf-go.md): 為 Go 程式與模組定義提供本機編輯模式。
    - [語言工作區檢查](../lisp/sd-leaf-workspace.md): 核對信任範圍、Windows 路徑和各語言的工作區查詢結果。
    - [Eglot 連線](../lisp/sd-leaf-service.md): 依語言和工作區管理已核准的文件、連線與診斷。
    - [Go 模組目錄檢查](../lisp/sd-leaf-go-workspace.md): 在信任範圍內核對 Go 檔案與模組目錄。
    - [Go 語言服務](../lisp/sd-leaf-go-lsp.md): 在已核對的模組中共用 Eglot 連線與接收診斷。
    - [Python 工作區檢查](../lisp/sd-leaf-python-workspace.md): 在信任範圍內選取 Python 工作區，核對語言服務、直譯器及套件目錄。
    - [Python 語言服務](../lisp/sd-leaf-python-lsp.md): 設定並啟動 basedpyright，讓同一工作區的 Python 文件共用 Eglot 連線。
    - [Java 工作區檢查](../lisp/sd-leaf-java-workspace.md): 辨認純 Java、Maven 與 Gradle 工作區，核對工具、相依來源與本次許可。
    - [Java 語言服務](../lisp/sd-leaf-java-lsp.md): 按工作區和匯入設定隔離 JDT LS，處理 Java 連線、Maven 和 Gradle 匯入與重新載入。
    - [Java 建置專案操作](../lisp/sd-leaf-maven.md): 提示可載入的專案，確認許可並從動作表同步 Maven 或 Gradle。
    - [Java 類別原始碼](../lisp/sd-leaf-java-source.md): 向目前的 Java 服務取得類別內容，提供唯讀跳轉。
    - [語言服務自動啟動](../lisp/sd-leaf-lsp.md): 隨分頁和信任變化啟動或停止語言服務。
    - [語言服務查詢](../lisp/sd-leaf-lsp-query.md): 查詢目前文件的位置、說明、參數、改名範圍與建議、快速修正、整理匯入與解析結果、格式化修改，以及 Java 來源目錄與類別內容。撤銷過期查詢。
    - [文件跳轉](../lisp/sd-leaf-navigation.md): 在工作台開啟目標文件，按指定編碼定位。
    - [位置清單](../lisp/sd-leaf-locations.md): 整理候選位置，顯示可供選取的程式碼摘要。
    - [專案用法](../lisp/sd-leaf-usages.md): 依專案範圍整理用法，分批交付 Find 工具窗。
    - [程式碼補全](../lisp/sd-leaf-completion.md): 在受信任的編輯分頁取得、選擇及套用語言服務的候選項目。
    - [Problems 工具窗](../lisp/sd-leaf-problems.md): 在下方列出目前編輯分頁的問題，支援定位和複製說明。
    - [程式開發](../lisp/sd-leaf-code.md): 提供符號重新命名、快速修正、格式化、整理匯入、基本補全、快速文件、參數提示、宣告、用法、實作、型別宣告、錯誤導覽、Problems、返回與前進入口。完整的 Java、Go、Python 開發功能仍在規劃中。
    - [編輯路徑檢查](../lisp/sd-leaf-edit-paths.md): 一次檢查所有編輯目標的本機路徑及信任範圍，攔下不合格的文件。
    - [整批編輯](../lisp/sd-leaf-edit-batch.md): 核對各分頁原文，預覽單檔修改，整批套用或撤回文字修改。
    - [編輯回應驗證](../lisp/sd-leaf-edit-response.md): 解析文字建議，核對版本並換算全文範圍。
    - [背景目標準備](../lisp/sd-leaf-edit-targets.md): 核對目標路徑，等待背景分頁加入原服務，清理暫開分頁。
    - [語言服務編輯](../lisp/sd-leaf-workspace-edit.md): 核對分頁與快照，必要時重查建議和路徑，交付整批編輯。
    - [純 Java 來源目錄涵蓋](../lisp/sd-leaf-java-coverage.md): 核對可能含有舊名稱的 Java 檔案是否都在服務已知的來源目錄內。
    - [符號重新命名](../lisp/sd-leaf-rename.md): 在游標處更改名稱，更新服務辨識的用法。
    - [快速修正](../lisp/sd-leaf-quick-fix.md): 列出目前位置可用的修正，套用選取的文字修改。
    - [快速修正重查](../lisp/sd-leaf-fix-recheck.md): 準備未開啟的目標，重新取得並比對完整修改。
    - [程式碼格式化](../lisp/sd-leaf-reformat.md): 依選區要求全檔或選段格式化，核對並套用單檔修改。
    - [整理匯入](../lisp/sd-leaf-optimize-imports.md): 要求服務整理目前檔案的匯入。
    - [Java 匯入檢查](../lisp/sd-leaf-imports-java.md): 核對整理前後的匯入與正文，攔下可能仍在使用的匯入遭移除的建議。
    - [Go 匯入檢查](../lisp/sd-leaf-imports-go.md): 核對路徑、別名和同版診斷，找出尚未確認可移除的匯入。
    - [工具鏈與建置](../lisp/sd-leaf-toolchain.md) (planned): 管理工具鏈選擇與建置。
    - [Run 工具窗](../lisp/sd-leaf-run.md): 協調專案信任、執行組態、手動執行、重跑與停止。
    - [Run 操作介面](../lisp/sd-leaf-run-view.md): 顯示執行分頁、處理輸入編輯並轉送工具操作。
    - [純 Java 執行設定](../lisp/sd-leaf-run-java.md): 選取 JDK，準備編譯與主類別啟動資料。
    - [Gradle 執行設定](../lisp/sd-leaf-run-gradle.md): 讓 Gradle 建置主類別所在模組，產生啟動引數。
    - [Maven 執行準備](../lisp/sd-leaf-maven-prepare.md): 核對執行許可與 POM，協調同步、建置與啟動前檢查。
    - [Maven 建置請求](../lisp/sd-leaf-maven-requests.md): 讀取 Maven 執行模型、要求增量建置並重新核對模型。
    - [Maven 執行路徑](../lisp/sd-leaf-maven-paths.md): 核對建置模組、主要來源與執行類別路徑。
    - [Go 執行設定](../lisp/sd-leaf-run-go.md): 選擇 Go 工具，準備套件建置與啟動資料。
    - [Python 執行設定](../lisp/sd-leaf-run-python.md): 選擇直譯器並建立目前檔案的執行設定。
    - [執行主控台](../lisp/sd-leaf-run-console.md): 顯示輸出、接受輸入並管理執行器。
    - [本機程式執行器](../native/sd-leaf-runner.md): 啟動採用一般管線的程式並管理其程序樹。
    - [Go 測試事件](../lisp/sd-leaf-test-go-events.md): 解析合併輸出，記錄套件、測試與子測試的狀態及輸出。
    - [Go 測試設定](../lisp/sd-leaf-test-go.md): 依游標和檔案選取測試，準備執行引數及暫存位置。
    - [unittest 執行腳本](../scripts/sd-leaf-unittest.md): 執行 Python 標準庫測試並輸出相容的測試事件。
    - [Python 測試設定](../lisp/sd-leaf-test-python.md): 判斷檔案、類別與方法，準備執行設定並定位來源。
    - [測試執行分頁](../lisp/sd-leaf-test-tab.md): 管理測試程序、左右窗格、事件結算、畫面更新與清理。
    - [測試結果樹](../lisp/sd-leaf-tests.md): 顯示測試狀態與所選項目的輸出，提供導覽及操作入口。
    - [偵錯](../lisp/sd-leaf-debug.md) (planned): 管理偵錯工作階段、斷點與變數。
    - [終端工作階段](../lisp/sd-leaf-terminal-session.md): 將本機連線的輸出呈現在終端畫面，轉送輸入與尺寸。
    - [終端操作介面](../lisp/sd-leaf-terminal-view.md): 管理單一終端的按鍵、標題、顯示尺寸與關閉確認。
    - [終端機工具窗](../lisp/sd-leaf-terminal.md): 在受信任專案手動開啟互動式終端，切換工具窗並管理工作階段的存續。
    - [本機終端連線](../native/sd-leaf-conpty.md): 連接 Windows 虛擬主控台與 PowerShell，轉送輸入、輸出及尺寸變更。
    - [Git 比較與提交檔案](../lisp/sd-leaf-git-files.md): 準備唯讀檔案查詢，管理 Git 比較、加入與提交所需的暫存檔。
    - [Git 加入前的路徑檢查](../scripts/sd-leaf-git-paths.md): 攔截工作樹內改指其他位置的路徑。
    - [Git 差異的磁碟內容](../scripts/sd-leaf-git-disk.md): 逐段檢查路徑，從同一控制代碼核對並讀取目前檔案。
    - [Git 文字與差異區塊](../lisp/sd-leaf-git-patch.md): 辨認兩側文字與格式，逐行核對 Git 差異。
    - [Git 查詢](../lisp/sd-leaf-git-query.md): 非同步取得目前工作樹的變更、差異所需的原始版本、分支清單、分頁提交歷史、提交詳情、該次檔案變更與提交前後的檔案內容比較。
    - [Git 分支瀏覽](../lisp/sd-leaf-git-branches.md): 在唯讀彈窗篩選與選取本機及遠端追蹤分支。
    - [Git 歷史清單](../lisp/sd-leaf-git-log.md): 分頁呈現提交、保留選取並核對前後頁是否接續。
    - [Git 提交檢視](../lisp/sd-leaf-git-inspector.md): 依選取版本讀取並呈現變更清單與提交詳情。
    - [Git 差異檢視](../lisp/sd-leaf-git-diff.md): 在唯讀雙欄預覽對齊文字、同步捲動與巡覽差異區塊。
    - [Git 勾選](../lisp/sd-leaf-git-marks.md): 判斷可勾選的檔案，依路徑與變更種類保留勾選。
    - [Git 提交訊息](../lisp/sd-leaf-git-message.md): 在 Commit 清單下方編輯、還原及保存專案草稿。
    - [Git 提交內容](../lisp/sd-leaf-git-content.md): 依最新清單核對勾選，整理字面路徑與提交訊息。
    - [Git 提交命令](../lisp/sd-leaf-git-command.md): 準備提交各階段的命令，核對操作路徑與試跑結果。
    - [Git 提交流程](../lisp/sd-leaf-git-submit.md): 核對確認過的變更、執行本機提交並重查結果。
    - [版本控制](../lisp/sd-leaf-git.md): 在 Commit 工具窗列出變更、檢視差異、開啟來源與本機提交，在 Git 工具窗查看本機歷史、檔案變更、提交詳情與最新輸出，提供分支瀏覽入口。
    - [資料庫](../lisp/sd-leaf-database.md) (planned): 提供資料來源、結構樹、SQL 主控台、結果表格與交易操作。
    - [技術文件](../lisp/sd-leaf-preview.md) (planned): 提供 Markdown 與離線 Mermaid 預覽。
- `depends`:
- `tags`:

## 交付目標

在 Windows 原生 GNU Emacs GUI 內取代 IntelliJ IDEA、GoLand、PyCharm 與 DataGrip。
同一個專案內的鍵盤、滑鼠、選單和工具視窗共用動作與選取範圍。
切換產品設定時須保留對應的操作習慣。外掛可加入相同的操作流程，不提供外掛市集。

依各產品的實際操作逐項對照畫面、焦點、選取、命令效果與取消後的狀態。
沒有本機覆寫時，依該產品的 Windows 預設值驗證。缺少參照或功能的項目保留為未驗收。

各產品的自訂檔分開比對。PyCharm 未找到自訂鍵位與配色檔，先採同版 Windows 預設作為基準，實際畫面待核對。基準變更時須重驗受影響的項目。

| 產品 | 版本 | 快捷鍵 | 編輯器配色 | 介面主題 |
| --- | --- | --- | --- | --- |
| IntelliJ IDEA | 2026.3.2 | Windows copy | Darcula-Aery | Islands Dark |
| GoLand | 2026.3.2 | Windows copy | Darcula-Aery | Islands Dark |
| PyCharm | 2026.3.2 | 同版 Windows 預設 | 同版預設 | 未確認 |
| DataGrip | 2026.3.2 | IntelliJ (Windows) | Islands Dark | Islands Dark |

## 程式碼編輯目標

四款本機產品 2026.3.2 的 Windows 預設鍵位表 `keymaps/$default.xml` 對以下動作指定相同按鍵。IDEA 與 GoLand 的 Windows copy 沿用這四個綁定。這是編輯區的鍵位基準，未驗收實體鍵盤與畫面。DataGrip 的資料庫物件操作另行驗收。

| 動作 | Windows 鍵位 | JDT LS 1.61.0 | gopls 0.22.0 | basedpyright 1.40.3 |
| --- | --- | --- | --- | --- |
| RenameElement | Shift+F6 | 跨檔修改 | 跨檔修改 | 跨檔修改 |
| ShowIntentionActions | Alt+Enter | 宣告快速修正 | 宣告快速修正 | 回傳文字修正 |
| ReformatCode | Ctrl+Alt+L | 全檔與選段 | 全檔 | 未宣告 |
| OptimizeImports | Ctrl+Alt+O | 回傳待解析動作 | 回傳文字修改 | 宣告，範例未回傳動作 |

表中記錄原生 Emacs 的 Eglot 連線對小型雙檔範例的回應。三者均回傳重新命名範圍及兩份文件的修改。全檔格式化查過結果，選段只核對能力宣告。查詢快速修正及整理匯入時未附診斷。這些結果只代表當時的服務回覆。工作台已接入符號重新命名、快速修正、格式化及整理匯入。

預期由同一動作接收快捷鍵、搜尋與選單操作。依現有連線決定能否提供建議，缺少能力或沒有適用結果時提示原因。操作須保留未儲存內容，跨檔修改須整批成功，並提供一起復原的入口。拒絕服務主動要求改檔、執行命令或變更檔案結構。

*符號重新命名*以原地輸入為優先。一般符號按 Enter 後直接套用通過檢查的整批修改，Esc 取消。參考 [IDEA 的預覽選項](https://www.jetbrains.com/help/idea/rename-refactorings.html)、[GoLand 的原地改名](https://www.jetbrains.com/help/go/rename-refactorings.html)及 [PyCharm 的套用與確認](https://www.jetbrains.com/help/pycharm/rename-refactorings.html)。需要改檔名或目錄的操作先拒絕。下一項缺口為 Java 公開類別與檔名一起重新命名，另待補上預覽、其他選項及衝突處理。

*快速修正*的操作以 [IDEA](https://www.jetbrains.com/help/idea/intention-actions.html)、[GoLand](https://www.jetbrains.com/help/go/intention-actions.html)、[PyCharm](https://www.jetbrains.com/help/pycharm/intention-actions.html) 與 [DataGrip](https://www.jetbrains.com/help/datagrip/intention-actions.html) 的 Alt+Enter 清單為基準。以 Enter 或點擊確認。目前可從編輯器右鍵選單開啟，可套用同一服務已接管的工作台分頁文字修改。沒有選區且游標處無錯誤時，最多補查同一行的三個錯誤。需要解析的建議涉及未開啟的文件時，可在背景開檔重查，兩次完整修改相同才套用。直接附修改的建議仍須預先開啟所有目標。完整意圖動作、子選單及預覽仍有差異。

*程式碼格式化*以 [IDEA](https://www.jetbrains.com/help/idea/reformat-and-rearrange-code.html)、[GoLand](https://www.jetbrains.com/help/go/reformat-and-rearrange-code.html)、[PyCharm](https://www.jetbrains.com/help/pycharm/reformat-and-rearrange-code.html) 和 [DataGrip](https://www.jetbrains.com/help/datagrip/reformat-and-rearrange-code.html) 的 Code → Reformat Code 及 Ctrl+Alt+L 為基準。只對目前編輯分頁操作。有選區時要求選段格式化，服務不支援時提示原因，不改為全檔格式化。沒有選區時要求全檔格式化。專案樹、選項視窗與只格式化變更行仍待實作。

## 組合與資料流

下圖表示預期的執行期資料流。各功能透過共同動作入口接收工作區情境，結果回到發起操作的工作區。

```mermaid
flowchart LR
    Profile["profile.#lt;product#gt;"] -->|按鍵與外觀| UI["ui.#lt;surface#gt;"]
    Project["workspace.#lt;project#gt;"] -->|檔案、焦點與選取| UI
    UI -->|輸入| Action["action.#lt;context#gt;"]
    Extension["extension.#lt;provider#gt;"] -->|註冊動作| Action
    Action -->|受信任專案手動執行| Run[Run 工具窗]
    Run -->|要求套件執行設定| GoRun[Go 執行設定]
    GoRun -->|建置、執行與清理| Run
    Run -->|要求編譯設定| JavaRun[純 Java 執行設定]
    JavaRun -->|編譯、執行與清理| Run
    Run -->|查詢建置資料與互斥| Java
    Run -->|要求 Gradle 執行設定| GradleRun[Gradle 執行設定]
    GradleRun -->|建置、交接檢查與清理| Run
    Run -->|要求 Maven 執行設定| MavenPrepare[Maven 執行準備]
    MavenPrepare -->|確認同步狀態與文件歸屬| Java
    MavenPrepare -->|要求查詢或增量建置| MavenRequests[Maven 建置請求]
    MavenRequests -->|核對服務與輪次| Java
    MavenRequests -->|核對模組與相依範圍| MavenPaths[Maven 執行路徑]
    MavenPaths -->|模組與類別路徑| MavenRequests
    MavenRequests -->|交付模型或失敗原因| MavenPrepare
    MavenPrepare -->|建置結果與執行資料| Run
    Run -->|要求執行設定| PyRun[Python 執行設定]
    PyRun -->|工具與引數| Run
    Run -->|執行或停止| RunConsole[執行主控台]
    RunConsole -->|啟動與輸入| Runner[本機程式執行器]
    Runner -->|輸出與結束碼| RunConsole
    RunConsole -->|執行狀態| Run
    Run -->|測試設定、啟動與停止| TestTab[測試執行分頁]
    TestTab -->|窗格、操作與結束通知| Run
    TestTab -->|準備、啟動與停止| RunConsole
    RunConsole -->|已解碼的輸出與結束狀態| TestTab
    Run -->|提供失敗巡覽回呼| FindWindow[Find 工具窗]
    Run -->|要求測試設定| TestGo[Go 測試設定]
    TestGo -->|取得套件目錄、Go 工具與建置環境| GoRun
    TestGo -->|測試名稱、來源位置、執行與清理資料| Run
    TestTab -->|轉送輸出、結算| Events[Go 測試事件]
    Events -->|變動與結算結果| TestTab
    TestTab -->|窗格、事件狀態與更新通知| Tests[測試結果樹]
    Tests -->|查詢摘要、子項及輸出| Events
    Tests -->|重跑、停止或跳轉| TestTab
    Run -->|程式名稱及執行狀態| RunView[Run 操作介面]
    RunView -->|重跑、停止、關閉、收合或切換焦點| Run
    RunView -->|送出輸入及檔案結尾| RunConsole
    Run -->|顯示或收合| UI
    Run -->|測試執行名稱| UI
    Action -->|受信任專案手動開啟| Terminal[終端機工具窗]
    Terminal -->|開啟及聚焦| TerminalView[終端操作介面]
    TerminalView -->|開啟、按鍵及尺寸| Session[終端工作階段]
    Session -->|按需使用已安裝的套件| Display[終端畫面]
    Session -->|啟動、輸入與調整尺寸| Console[本機終端連線]
    Console -->|輸出與結束通知| Session
    Session -->|畫面與結束通知| TerminalView
    TerminalView -->|收合或結束| Terminal
    Terminal -->|顯示或收合| UI
    Action -->|要求| Service["service.#lt;capability#gt;"]
    Service -->|結果或診斷| UI
    Action -->|編輯區 Alt+Enter| Fix[快速修正]
    Fix -->|查詢與解析| Service
    Fix -->|修正清單| UI
    Fix -->|解析後的建議| Recheck[快速修正重查]
    Recheck -->|需要開檔| Targets
    Recheck -->|依原位置或診斷重查與解析| Service
    Recheck -->|原建議或重新確認的修改與快照| Fix
    Fix -->|選定的文字修改與分頁快照| Edit
    Action -->|編輯區 Ctrl+Alt+O| Imports[整理匯入]
    Imports -->|全文與必要的解析要求| Service
    Imports -->|單檔預覽| Guard[Java 或 Go 匯入檢查]
    Guard -->|通過| Imports
    Imports -->|原建議與來源快照| Edit
    Imports -->|還原位置與顯示結果| UI
    Action -->|編輯區 Ctrl+Alt+L| Format[程式碼格式化]
    Format -->|全檔或選段| Service
    Format -->|單檔修改與來源快照| Edit
    Format -->|還原位置與顯示結果| UI
    Action -->|編輯區 Shift+F6| Rename[符號重新命名]
    Rename -->|查詢改名範圍| Service
    Rename -->|換算原文位置| Review
    Rename -->|原地輸入| UI
    Rename -->|純 Java| Coverage[純 Java 來源目錄涵蓋]
    Rename -->|其餘語言及已匯入的建置專案| Edit
    Coverage -->|查詢來源目錄| Service
    Coverage -->|搜尋舊名稱| TextSearch[文字搜尋]
    Coverage -->|補入缺少的來源目錄| Targets[背景目標準備]
    Coverage -->|已涵蓋| Edit[語言服務編輯]
    Service -->|回傳文字建議| Edit
    Edit -->|解析與換算| Review[編輯回應驗證]
    Review -->|目標或已核對的修改| Edit
    Edit -->|改名第一輪全部目標| Targets
    Targets -->|開檔前| Paths["workspace.#lt;paths#gt;"]
    Targets -->|要求原服務核准| Service
    Edit -->|改名缺少快照時核准後重查一次| Service
    Edit -->|改名重查後或跨檔修正套用前| Paths
    Edit -->|全部通過| Batch["edit.#lt;batch#gt;"]
    Batch -->|整批結果| UI
    Action -->|依工作區分派| Build[Java 建置專案操作]
    Build -->|核對或授權 Maven 或 Gradle| Check[Java 工作區檢查]
    Build -->|啟用或重新載入| Java[Java 語言服務]
    Java -->|取得已核准的工具與相依來源| Check
    Java -->|匯入狀態| Build
```

## Go 測試執行目標

依[本機試驗](go-test-trial.md)，先支援在受信任的工作台手動執行一個 Go 套件內的測試。開啟 `_test.go` 後按 Ctrl+Shift+F10，游標在支援的測試函式內時執行該函式，其他位置執行該檔案的測試。沒有可用測試時提示原因，不退回執行整個套件。手動重跑須重新執行，不重播快取。

Go 測試設定已共用 Go 執行設定的工具環境，測試結果樹直接查詢 Go 測試事件。Run 依游標向工作台提供右鍵選單名稱，測試沿用 Run 的信任檢查、儲存、單一分頁、停止和重跑。重跑保留原檔案與單項或整檔的選擇。執行主控台向測試執行分頁交付已解碼、未經顯示處理的輸出片段，結束時由測試執行分頁依執行器回報結算。測試結果樹須能區分通過、失敗、略過、無測試、停止及結果不完整，保留可讀診斷。未驗收 GoLand 並排操作。

## Python 測試執行目標

- 依[本機試驗](python-test-trial.md)，先支援受信任專案內的 unittest。Run 沿用既有的 *執行主控台*、*測試執行分頁* 和 *測試結果樹*。
- 在可辨認的測試方法中按 Ctrl+Shift+F10 執行該方法，在類別其他位置執行該類別，在類別外執行整份測試檔。右鍵選單沿用相同判定。沒有辨認到測試類別的檔案保留一般腳本操作。
- 重跑保留原檔案與原來的執行方式，包含一般腳本、整檔測試、類別或方法。選取的類別或方法已不存在時提示原因。結果樹依類別與方法分層，同一方法的子測試和多次錯誤保留在該方法的輸出。

```mermaid
flowchart TB
    accTitle: Python 測試執行流程
    accDescr: Run 取得測試設定，沿用執行主控台接收 unittest 事件。
    Run["Run 工具窗"] -->|選取與執行設定| Tests["Python 測試設定"]
    Tests -->|要求直譯器與環境| Python["Python 執行設定"]
    Tests -->|指定腳本與引數| Bridge["unittest 腳本"]
    Bridge -->|經本機執行器傳遞事件| Console["執行主控台"]
```

## Git 變更檢視目標

在受信任的本機專案手動開啟 Commit 工具窗。第一階段只讀取狀態及比較內容，不儲存編輯、不加入暫存區、不提交。為配合 IDE 的清單與差異操作，工具窗直接查詢 Windows 原生 Git。分支瀏覽使用原生 Git。歷史清單也使用原生 Git。保留 [README](../README.md) 規劃的 Magit 入口，供進階歷史、差異與逐行追查使用。只有工作台根目錄本身是工作樹根時才列出變更，避免列出專案外的變更。

- **變更清單**　列出新增、修改、刪除、更名、未追蹤及衝突。區分暫存區與磁碟的狀態。重新整理盡量保留所選檔案，撤銷信任時取消查詢並清除結果。
- **檢視差異**　以所選檔案的 HEAD 版本及磁碟內容左右對照。更名時使用原名稱的版本。衝突時左側改用索引第 2 階段的版本，標為 ours，缺少時留白。缺少 HEAD 版本或磁碟檔案時，對應側留白。須明示比較不含未儲存的編輯及一般暫存區內容。兩側相同但仍有暫存變更時須提示。二進位檔、過大檔案、子模組、Git LFS 指標檔、符號連結及其他重新分析點只顯示狀態。
- **動作**　開啟來源時切回編輯區。區分找不到 Git、沒有儲存庫、工作台根與工作樹根不同、無變更及查詢失敗。根目錄不同時提示改開工作樹根。查詢停用選用的索引更新、延後抓取和檔案系統監看。儲存庫的內容過濾器仍可能執行程式，需有專案信任。

本機四款產品的 Windows 預設鍵位表 `keymaps/$default.xml` 包含下列綁定。IDEA 和 GoLand 的 Windows copy 沒有覆寫表中這些動作。此處只記錄靜態鍵位，工具窗位置、焦點和情境優先順序尚未並排驗收。

| 動作 | Windows 預設鍵 |
| --- | --- |
| ActivateCommitToolWindow | Alt+0 |
| ActivateVersionControlToolWindow | Alt+9 |
| Diff.ShowDiff | Ctrl+D |
| EditSource | F4 |
| Refresh | Ctrl+F5 |
| NextDiff、PreviousDiff | F7、Shift+F7 |
| Diff.NextChange、Diff.PrevChange | Alt+Shift+→、Alt+Shift+← |

## Git 工具窗

本機四款產品 2026.3.2 的 `platform-vcs-plugin.jar` 登記 `Vcs.Show.Log`。歷史模組的名稱範本為 `Show {0} Log`。工作台採用 Show Git Log，不設預設鍵。Alt+9 首次開啟 Log，之後記住本次工作階段手動選擇的分頁。首次分頁和分頁外觀仍待與四款產品並排驗收。

- 本機四款產品 2026.3.2 的 `platform-vcs-plugin.jar` 登記 `Vcs.ShowTabbedFileHistory`，`messages/ActionsBundle.properties` 的動作名稱為 Show History。四份 `keymaps/$default.xml` 與 IDEA、GoLand 的 Windows copy 均未替它指定快捷鍵。
- 從編輯區或 Project 對單一檔案執行 Show History，沿用 Log 分頁追溯檔案歷史。提交檢視保留其餘檔案，優先選取該版本對應的檔案。獨立分頁、版面、檔案選取及比較操作仍待並排驗收。
- 從 Log 讀取本機 HEAD 歷史。捲到底部接續，按 Refresh 更新首頁。未授權時提示原因，仍可切到 Output。
- 已顯示時，Alt+9 聚焦目前分頁，再按一次收合。加入或提交期間優先顯示 Output，不改分頁記憶。點已顯示的 Git 圖示直接收合。
- 本機四款產品的 `messages/VcsLogBundle.properties` 將 `Vcs.Log.ShowDetailsAction` 命名為 Show Details。四份 `keymaps/$default.xml` 及 IDEA、GoLand 的 Windows copy 均未列出此動作。工作台不設預設鍵。
- Log 左側列出歷史，右上顯示所選提交的檔案變更，右下顯示提交詳情。初次分割時，左欄與右上窗格分別以可用寬度與高度的 70% 為目標。Show Details 只切換右下。空間不足時依序只顯示歷史與變更、只顯示歷史。放大後再次開啟 Log 會重試。只顯示歷史與變更時，也可按 Show Details 顯示右下，空間仍不足則提示。
- 變更清單首列預選。按 Ctrl+D、雙擊同一檔案或執行 Show Diff 開啟唯讀雙欄比較。F7 與 Shift+F7 移動差異區塊，Alt+Shift+→ 與 Alt+Shift+← 切換檔案。預選、雙擊、快捷鍵情境與焦點仍待四款產品並排驗收。
- 三個窗格都能以 Refresh 更新歷史，以 Esc 回編輯區。任一窗格有焦點時按 Alt+9 收合，加入或提交期間優先顯示 Output。變更採平面清單。合併提交以第一父版本為比較對象。目錄分組、版面和鍵鼠操作仍待與四款產品並排驗收。

## Git 分支瀏覽目標

本機四款產品 2026.3.2 的 Git 外掛均在 `vcs-git.jar` 的 `META-INF/plugin.xml` 將 `Git.Branches` 綁定為 Ctrl+Shift+反引號，`Git.ShowBranches` 共用此快捷鍵。IDEA 與 GoLand 的 Windows copy 沒有覆寫。已在 Windows Emacs 31.1 的隔離測試視窗用桌面工具送鍵，收到 `C-~`。實體鍵盤、注音和各產品的畫面與操作仍待驗收。

```mermaid
flowchart LR
    accTitle: 唯讀分支瀏覽
    accDescr: 分支彈窗等候 Git 空閒後查詢本機資料，顯示可篩選的分支清單。
    Entry["Branches…"] --> Panel["分支彈窗"]
    Panel -->|受信任且 Git 空閒| Query["Git 查詢"]
    Query -->|本機與遠端追蹤分支| Panel
    Panel -->|確認分支| Check["關窗後核對授權"] -->|通過| History["Log 分支歷史"]
    Panel -->|Esc 或信任失效| Close["關閉並停止等候"]
```

- 從動作搜尋或快捷鍵開啟 Branches…，先顯示載入狀態。限受信任的工作樹根目錄。等候現有 Git 操作結束，不打斷 Commit 查詢或提交。
- 用 Local Branches 與 Remote Branches 分組。本機目前分支置頂，其餘依名稱排列。同名的本機與遠端追蹤分支各自保留。另標明未列出的目前分支或分離 HEAD。
- 輸入文字時以子字串篩選，忽略大小寫。可用上下鍵或滑鼠選取，顯示完整名稱、上游及短版本號。無符合項目時顯示提示。
- 單擊選取，按 Enter 或雙擊有效分支後關窗並查看該分支的歷史，不切換工作樹的分支。Esc 關閉並還原焦點。撤銷信任或切換工作階段時關閉並清除結果。若查詢遭取代，提示可重試。
- 只讀取本機已有的分支資料，不擷取遠端內容。按「顯示 HEAD」回到目前工作樹的歷史。

本機四款產品的 `intellij.vcs.git.shared.jar` 內，`messages/GitBundle.properties` 都有 Navigate Log to Selected Branch Head 和 Update Branch Filter in Log。資源檔只能確認動作名稱。彈窗 Enter 與雙擊的行為、頁尾提示和「顯示 HEAD」的位置與文字仍待並排驗收。加入分支切換等操作時再確認 Enter 的用途。

## Git 勾選與提交目標

本機四款產品 2026.3.2 的 `platform-vcs-plugin.jar` 在 `META-INF/plugin.xml` 將 `CheckinProject` 綁定 Ctrl+K。IDEA 與 GoLand 的 Windows copy 沒有覆寫它。非模態提交流程從 `CommonCheckinProjectAction` 進入 `CheckinActionUtil.performCheckInAfterUpdate`。有對應的提交處理器時，由 `ChangesViewCommitWorkflowHandler.activate` 進入 `ChangesViewCommitPanel.activate`。啟用回呼內的 `CommitMessage.requestFocusInMessage` 要求聚焦訊息欄並全選。依此讓 Ctrl+K 聚焦並全選草稿，Alt+0 仍可收合。焦點、全選後的游標位置、Tab 與滑鼠操作待並排驗收。

本機四款產品 2026.3.2 的 `ChangesViewCommitWorkflowHandler.projectClosingBeforeSave` 呼叫 `saveStateOnDispose`。啟用變更清單且訊息未被標記為可丟棄時，會把訊息寫入目前清單的說明。`ChangesViewCommitMessagePolicy.getNewCommitMessage` 透過父類別 `ChangeListCommitMessagePolicy.getCommitMessageForCurrentList` 優先採用提供者的結果，否則讀取清單說明。TraceForge 目前每個專案只保存一份草稿。實際重開專案的行為待並排驗收。

本機四款產品的 Windows 預設提交鍵為 Ctrl+Enter。靜態核對 `CommitActionsPanel` 及其預設提交動作，快捷鍵由 `ChangesViewCommitPanel` 登記在工具窗的根元件，涵蓋變更清單與提交區。左側上下分割時清單在上、提交區在下。按鍵是否生效仍取決於動作和按鈕狀態，實際焦點及按鍵優先順序尚未並排驗收。

- 勾選與目前反白列各自獨立。按空白鍵或點核取方塊切換檔案或整組。初次全部不勾。更新保留相同路徑、原名及變更種類的勾選。勾選本身不寫入 Git。
- 提交時只取勾選路徑的磁碟版本，更名包含新舊名稱。未勾選的暫存內容必須保留。送出前須重新核對專案信任、根目錄、變更與路徑範圍。例如暫存刪除後同名檔案又出現，或刪除 `a` 後暫存 `a/x`，須攔下並說明原因。不得以未核對的路徑直接執行提交。
- 可從 Commit 清單或草稿按 Ctrl+Enter，或按 Commit 進行本機提交。送出前儲存所有已修改的檔案，包含專案外。Show Output 開啟 Git 工具窗的 Output，顯示最近一次加入或提交的輸出。首版不推送、不改寫歷史。

## 加入版本控制的目標

本機四款產品 2026.3.2 的 `platform-vcs-plugin.jar` 在 `META-INF/plugin.xml` 的 `ChangesViewPopupMenu` 中將 `ChangesView.AddUnversioned` 綁定 Ctrl+Alt+A。四款產品的 `messages/ActionsBundle.properties` 都使用 Add to VCS 作為動作名稱。IDEA 與 GoLand 的 Windows copy 沒有覆寫這項設定。四款產品的預設鍵位表也把這個鍵指派給 `Diff.ApplyRightSide`。兩者須依焦點區分。

靜態核對四款產品的 `ScheduleForAdditionAction.Manager`，加入前呼叫 `saveAllDocuments`，非模態時在背景處理。`GitCheckinEnvironment.scheduleUnversionedFilesForAddition` 透過 `GitFileUtils.addFiles` 呼叫 Git。下列操作是 TraceForge 的目標，實際焦點、勾選及加入後的畫面待並排驗收。

- 在 Commit 清單反白未追蹤檔案或整組標題後，按 Ctrl+Alt+A 加入暫存區。只依反白列決定範圍，不採用核取方塊。個人鍵位與連續鍵優先。首版不支援多列選取或強制加入忽略的檔案。
- 先儲存所有已修改的檔案，包含專案外。重新核對信任、工作樹、分支、版本與清單。整組中只要有一筆受限或已失效，就停止並指出路徑。完成後重查暫存狀態，保留仍有效的勾選，顯示結果。
- 未追蹤檔案預設不勾選。勾選後提交時，先檢查提交訊息及全部勾選，再加入勾選的未追蹤檔案。重查確認成功後，與其餘勾選檔案一併提交。加入後提交失敗或取消時，保留草稿與已加入的內容，提示暫存區已變更。結果不明時要求檢查，不自動還原。

## Java 測試執行目標

在受信任且取得建置許可的 Maven 或 Gradle 專案中，依游標執行 JUnit 5 測試方法或類別。重跑應沿用原選擇。依[離線前置檢查](java-junit-trial.md)，已檢查的 `repo` 與 `modules-2` JAR 中未找到 Jupiter 引擎，現有主程式執行路徑也排除測試來源。尚未實作。

## Maven 匯入目標

在受信任工作台，以根目錄的 `pom.xml` 匯入單一或多模組專案。依[離線試驗](java-maven-trial.md)，載入時可能執行外掛並寫入專案與本機儲存庫。先提供可略過的載入入口，使用者明確確認後才啟用。許可只適用於本視窗持續信任的這段期間。沿用 IDEA 的 Ctrl+Shift+O 與動作名稱，首次只支援離線，須已開啟 Java 原始檔。與 IDEA 自動匯入、下載、工具視窗及動作情境的差異須逐項驗收。

已載入並由 Java 服務接管的 Maven 主類別可從 Run 工具窗執行。TraceForge 在同步與增量建置前另行確認執行許可，準備完成才替換舊程序。這是 TraceForge 的安全措施。已驗證雙模組專案的執行與取消，尚未與 IDEA 並排比對快捷鍵、確認視窗、進度、焦點及工具窗操作。

## Gradle 執行目標

使用者在已載入的 Gradle 專案手動執行 Java 主類別時，Run 另行確認許可，避免與同一工作台的匯入或同步重疊。依[離線試驗](java-gradle-trial.md)，由 Gradle 建置主要來源集並提供執行類別路徑，再由主控台直接啟動 Java，保留主程式的結束碼。離線模式沒有沙箱。停止後個別工作仍可能繼續，其他工作台、IDEA 或命令列也能同時建置。已接入 Run，尚未與 IDEA 並排比對。

## Gradle 匯入目標

工作台已接入建置專案辨認、載入確認與手動同步。已完成[小型專案量測](../lisp/sd-leaf-maven-perf.md)與[IDEA 資源和文件比對](java-gradle-trial.md#idea-操作對照)。實體按鍵與並排操作尚未驗收。

受信任的工作台開啟 Java 檔案後，依根目錄的 `settings.gradle` 或 `settings.gradle.kts` 提示 Load Gradle Project，允許略過。只有建置檔時不開放，以免意外採用工作台上層的設定。支援以 Groovy 或 Kotlin DSL 描述的 Java 專案。根目錄同時有 Maven 與 Gradle 標記時停止匯入，提示另開明確的專案根。

依[離線試驗](java-gradle-trial.md)，匯入會執行建置腳本並啟動背景行程。採用明確指定的本機 Gradle 8.5，在專用快取離線匯入。載入前另行確認執行範圍及風險。本視窗持續信任且設定相同時，重新載入與服務重啟可執行修改後的腳本。停止服務後，已開始的工作仍可能繼續。

比照 IDEA 2026.3.2 的 `ExternalSystem.ProjectRefreshAction`，Maven 和 Gradle 共用 Ctrl+Shift+O 與個人改鍵。動作搜尋依工作區顯示 Sync Maven Changes 或 Sync Gradle Changes，類型未知時顯示 Sync Changes。IDEA 依待同步通知啟用動作，TraceForge 目前保留手動入口。待工具視窗或專案樹提供獨立的載入與完整重新載入，且可追蹤根目錄及子模組的建置檔變更後，再比對啟用條件。由 Java 服務分別回報檔案歸屬及建置問題。缺少相依套件時，保留已納入專案且可查詢的模組。工具視窗、自動匯入及實際操作差異須另行驗收。
