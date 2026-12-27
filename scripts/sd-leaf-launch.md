# 工作區啟動

- `parts`:
- `depends`:
    - [文字搜尋](../lisp/sd-leaf-text-search.md): 在全域導覽前載入 ripgrep 定位功能。
    - [文件符號](../lisp/sd-leaf-symbols.md): 在全域導覽前載入已開啟文件的符號查詢。
    - [共用彈窗](../lisp/sd-leaf-popup.md): 在信任選擇與設定模組之前載入子視窗管理功能。
    - [全域導覽](../lisp/sd-leaf-search.md): 將專案搜尋、動作與最近檔案加入核心動作。
    - [命中預覽](../lisp/sd-leaf-text-preview.md): 在跨檔搜尋前載入摘要、預覽和核對功能。
    - [Find 工具窗](../lisp/sd-leaf-find-window.md): 在跨檔搜尋前啟用結果樹與預覽入口。
    - [專案信任選擇](../lisp/sd-leaf-trust.md): 在設定模組之前載入本機選擇記錄服務。
    - [專案信任提示](../lisp/sd-leaf-trust-ui.md): 還原設定前顯示安全模式，工作台就緒後判斷是否首次詢問。
    - [跨檔搜尋](../lisp/sd-leaf-find-in-path.md): 將 Find in Files 加入核心動作。
    - [檔內尋找](../lisp/sd-leaf-find.md): 將尋找與取代加入核心動作。
    - [擴充套件](../lisp/sd-leaf-plugins.md): 依已還原的啟用選擇載入可信套件。
    - [Go 編輯](../lisp/sd-leaf-go.md): 開啟初始檔案前登記已安裝的 Go 編輯模式或純文字備援。
    - [語言服務自動啟動](../lisp/sd-leaf-lsp.md): 指定延後載入模組的位置，首次詢問流程開始後啟用協調器。
    - [語言服務查詢](../lisp/sd-leaf-lsp-query.md): 依序載入查詢介面，延後取得語言服務。
    - [文件跳轉](../lisp/sd-leaf-navigation.md): 載入開檔定位、返回與前進功能。
    - [位置清單](../lisp/sd-leaf-locations.md): 載入多個候選位置的選取介面。
    - [專案用法](../lisp/sd-leaf-usages.md): 載入工具窗使用的用法回覆處理。
    - [Git 查詢](../lisp/sd-leaf-git-query.md): 載入查詢介面，啟動時不執行 Git。
    - [版本控制](../lisp/sd-leaf-git.md): 在還原鍵位前登記 Commit 變更清單、Git 工具窗、歷史與分支瀏覽動作。
    - [Run 工具窗](../lisp/sd-leaf-run.md): 在還原鍵位前登記執行動作，提供原始碼及已驗證的快取目錄。
    - [終端機工具窗](../lisp/sd-leaf-terminal.md): 在還原鍵位前登記入口，指定延後載入的原始碼目錄。
    - [Java 建置專案操作](../lisp/sd-leaf-maven.md): 還原鍵位前登記載入與同步入口。
    - [程式開發](../lisp/sd-leaf-code.md): 還原鍵位前啟用程式導覽與歷史紀錄。
    - [Go 模組目錄檢查](../lisp/sd-leaf-go-workspace.md): 指定 Go 工作區檢查腳本的完整路徑。
    - [Python 工作區檢查](../lisp/sd-leaf-python-workspace.md): 指定 Python 工作區檢查腳本的完整路徑。
    - [編輯路徑檢查](../lisp/sd-leaf-edit-paths.md): 指定檢查跨檔編輯目標的腳本位置。
    - [Java 工作區檢查](../lisp/sd-leaf-java-workspace.md): 指定 Java 工作區檢查腳本的完整路徑。
    - [設定](../lisp/sd-leaf-settings.md): 註冊設定視窗入口並嘗試還原使用者偏好。
    - [工作台](../lisp/sd-leaf-workbench.md): 將專案與初始檔案交給主視窗，初始化失敗時撤回。
    - [動作與快捷鍵](../lisp/sd-leaf-actions.md): 啟用工作階段的鍵位方案。
    - [連按 Shift](../native/sd-leaf-shift.md): 依工作台主視窗啟用可選的手勢通知。
    - [文字編輯](../lisp/sd-leaf-editing.md): 安裝編輯動作。
    - [外觀](../lisp/sd-leaf-appearance.md): 為新工作階段套用初始介面主題和編輯器配色。
- `tags`:

## 職責與邊界

在 Windows 以 PowerShell 7.6 以上開啟新的 GNU Emacs 30 以上原生 GUI 行程。
每次啟動都保留指定的專案根目錄。未指定專案時使用目前的檔案系統目錄。
可開啟既有初始檔案。相對檔名以專案為基準，正規化後不得超出專案目錄。外部檔案須給完整絕對路徑。
拒絕磁碟機相對路徑及以單一分隔符開頭的路徑。路徑檢查不解析連結或 junction，無法提供沙箱隔離。
未指定檔案時聚焦專案樹，指定檔案時聚焦編輯區。工作台布局、鍵位和語言服務另行管理。

## 資料流

```mermaid
flowchart LR
    Request[目錄與可選檔案] --> Launcher[啟動器]
    Launcher -->|啟動前失敗| Error[診斷與非零結束碼]
    Launcher -->|建立行程| Session[獨立 GUI]
    Session --> Cache[選擇核心模組來源]
    Cache -->|整組位元組碼或原始碼| Base[載入基礎模組]
    Base -->|載入失敗| Alert
    Base --> Popup[載入共用彈窗]
    Popup -->|載入失敗| Alert
    Popup --> Records[載入信任選擇]
    Records -->|載入失敗| Alert
    Records --> Go[載入 Go 編輯模組]
    Go -->|模組載入失敗| Alert
    Go --> Appearance[載入設定模組並套用預設外觀]
    Appearance --> Keys[啟用快捷鍵與文字編輯]
    Keys --> Register[註冊 Go 編輯模式或純文字備援]
    Register --> Project[工作台與專案目錄或檔案]
    Project --> Find[啟用檔內尋找]
    Find -->|啟用失敗| Alert
    Find --> Symbols[載入文件符號]
    Symbols -->|載入失敗| Alert
    Symbols --> Text[載入文字搜尋]
    Text -->|載入失敗| Alert
    Text --> Search[啟用全域導覽]
    Search -->|啟用失敗| Alert
    Search --> Preview[載入命中預覽]
    Preview -->|載入失敗| Alert
    Preview --> Window[啟用 Find 工具窗]
    Window -->|載入或啟用失敗| Alert
    Window --> Trust[啟用信任提示]
    Trust -->|載入或啟用失敗| Alert
    Trust --> Path[啟用跨檔搜尋]
    Path -->|啟用失敗| Alert
    Path --> Auto[載入語言服務協調器]
    Auto -->|載入失敗| Alert
    Auto --> Query[載入查詢、跳轉、位置清單與專案用法]
    Query -->|載入失敗| Alert
    Query --> Code[啟用程式導覽]
    Code -->|載入或啟用失敗| Alert
    Code --> Maven[登記 Maven 與 Gradle 動作與提示]
    Maven -->|載入或啟用失敗| Alert
    Maven --> Terminal[啟用終端機工具窗]
    Terminal -->|載入或啟用失敗| Alert
    Terminal --> Run[啟用 Run 工具窗]
    Run -->|載入或啟用失敗| Alert
    Run -->|核心動作就緒| Git[登記版本控制]
    Git -->|成功或提示失敗原因| Settings[還原個人偏好]
    Settings -->|偏好有效且允許載入| Plugins[載入已啟用的本機擴充]
    Plugins -->|失敗| Notice
    Settings -->|偏好無效| Notice[提示原因並保留工作台]
    Settings -->|略過外掛| Ready[工作台就緒]
    Plugins --> Ready
    Notice --> Ready
    Ready --> Shift[嘗試啟用連按 Shift]
    Shift -->|未安裝或失敗也繼續| First[要求判定首次詢問]
    First -->|無法詢問| Safe[保留工作台並說明原因]
    First --> Enable[啟用語言服務協調器]
    Safe --> Enable
    Enable -->|失敗| Note[保留編輯並提示原因]
    Project -->|載入失敗| Alert
    Appearance -->|套用失敗| Alert
    Keys -->|啟用失敗| Alert
    Session -->|初始化失敗| Alert[顯示錯誤]
```

## 介面與資料

- [PowerShell 啟動入口](start.ps1) 接受字面路徑，含繁體中文、空白、方括號與目錄尾端分隔符。指定 Emacs 安裝目錄時只用該處的 `bin/emacs.exe`。未指定時依序尋找 TraceForge 專用的 `emacs-31.1` 與 PATH 中的 `emacs.exe`。
- [Emacs 初始化](bootstrap.el) 以使用者本機的 TraceForge 目錄隔離設定、套件、快取、備份與自動儲存。將啟動使用的 PowerShell 執行檔位置提供給工作台。顯示工作區名稱，使用 UTF-8 讀取繁體中文。
- 初始化只按固定清單與順序載入核心模組。`cache/byte-code/` 保存 26 個核心模組、兩個測試模組與五個 Git 模組的原始碼副本和位元組碼。核心之後依序編譯 `traceforge-test-go-events.el`、`traceforge-tests.el` 和 Git 的查詢、勾選、提交內容、命令、提交流程。快取鍵涵蓋格式版本、Emacs 版本、系統組態、清單順序、檔名與全部原始碼內容。整組位元組碼須完整，並符合保存的 SHA-256 總摘要。
- 新鍵由同一套 Emacs 在獨立的暫存目錄依序批次編譯全部 33 份副本，完成整組後才發布。同鍵同時啟動時可共用先完成且通過檢查的結果。核心快取不觸發背景原生編譯。

- 啟動器從 PATH 尋找 Emacs 時及 Emacs 初始 `exec-path` 只採用含磁碟機與根分隔符或完整 UNC 共用名稱的目錄，保留原順序。開啟初始檔案前就排除空白與相對項目。指定的完整目錄須自行信任，即使在專案內也不排除。這不改寫 PATH，也不改變子程式自行尋找工具的方式。

- 啟動工作台後，還原偏好之前先註冊信任動作並套用安全提示。信任選擇獨立於設定和外掛。設定無效或本次略過外掛時仍須套用。
- 工作台主視窗完成初始配置後，從啟動器隨附的固定位置載入連按 Shift 適配程式，於首次詢問前嘗試啟用。它不屬於核心快取模組，也不受 `-NoPlugins` 影響。缺少 DLL 時保留預設鍵，僅寫入訊息紀錄。啟用失敗時提示原因，繼續首次詢問與語言服務流程。
- 工作台完成初始尺寸配置、設定與外掛載入後，要求一次首次詢問。專案未有適用選擇且可記錄時才移入詢問窗。選擇安全預覽或信任後回到原窗格。已有選擇、禁止信任或記錄無法讀取時不詢問。若首次詢問無法顯示，保留工作台與安全提示，回報失敗原因。
- 跨檔搜尋之後載入輕量的自動啟動協調器。以安裝端的原始碼目錄和初始化檔旁的 [Go 檢查腳本](check-go-workspace.ps1)、[Python 檢查腳本](check-python-workspace.ps1) 與 [Java 檢查腳本](check-java-workspace.ps1) 設定完整路徑。同時指定初始化檔旁的[編輯路徑檢查腳本](check-edit-paths.ps1)，啟動時不載入改名與快速修正模組。Go、Python、Java 各自的工作區及服務模組、Java 類別原始碼模組與共用的工作區檢查、Eglot 連線模組不加入核心快取。首次詢問的啟動通知結束後啟用協調器，不等候使用者回答。詢問尚未決定時不自動連線。啟用過程出錯或中止只顯示原因，保留工作台。
- 協調器之後依序載入語言服務查詢、文件跳轉、位置清單、專案用法、程式開發、Java 建置專案操作、終端機工具窗與 Run 工具窗，合計 26 個核心模組。載入最後四個模組後各自啟用。啟用建置操作只登記動作、名稱提供者與監聽，不讀取建置檔或儲存庫，不載入 Java 服務。安全模式、`-NoPlugins` 或 `-NoLsp` 仍保留導覽、符號重新命名與快速修正鍵位。無法查詢時顯示原因，返回和前進不要求連線。
- 啟動器先將 `traceforge-run-directory` 設為 Lisp 原始碼目錄，將 `traceforge-run-cache-directory` 設為已驗證的快取目錄或 `nil`，再啟用 Run 工具窗。安全預覽、`-NoPlugins`、`-NoLsp` 都保留 Run、RunClass、Rerun、RerunTests、Stop 與 ActivateRunToolWindow。啟動時不載入 Run 操作介面、執行主控台、Go 測試模組、測試結果樹、測試分頁、Python、Go、純 Java 與 Gradle 執行設定，也不載入 Maven 執行路徑、建置請求及執行準備模組。只有在受信任的專案中手動要求執行，才可啟動程式。
- 核心啟用後、還原個人設定前，從與核心相同的目錄載入 Git 查詢。快取通過驗證時使用 `traceforge-git-query.elc`，否則使用安裝端 `traceforge-git-query.el`。再以安裝端絕對路徑載入 `traceforge-git.el`，指定 Lisp 來源目錄和已驗證的快取目錄，啟用 Commit、Git 工具窗、歷史與分支瀏覽動作。整組退回原始碼時，Git 不指定快取。啟動測試在 Commit 清單核對 Refresh 與 Add to VCS 的預設鍵及個人改鍵。Commit 面板不加入快取。兩個模組都不列入核心，載入期間停用背景原生編譯。安全預覽、`-NoPlugins` 與 `-NoLsp` 均保留入口，啟動時不查詢 Git，也不載入歷史清單、分支彈窗、勾選、提交訊息、提交內容、命令與提交流程。載入或啟用出錯、中止時提示原因，不留下本次登記的動作與入口，繼續還原設定並處理外掛。
- 終端機工具窗使用安裝端的 Lisp 原始碼目錄，與核心快取分開。工作台啟動時登記 Terminal 和預設 Alt+F12，可由個人方案改鍵。安全預覽、`-NoPlugins`、`-NoLsp` 都保留入口。啟動時不載入終端工作階段、操作介面或 eat，也不啟動終端連線。使用者要求開啟並通過專案信任檢查後才載入。
- `-NoLsp` 在本次啟用協調器前停用自動連線。啟動器每次都依本次參數指定 `TRACEFORGE_NO_LSP`，略過為 1，否則為 0。`-NoPlugins` 和設定檔損壞都不影響此選擇。
- 信任狀態適用於本次專案，開啟外部檔案不改變專案根。未信任前核心不啟動專案提供或由專案設定選擇的工具。啟用的本機外掛另行授權。內建檔案模式仍可能使用已安裝的外部工具。此機制不提供沙箱。

## 限制與錯誤

- 編譯超過 15 秒時結束本次啟動的編譯行程，整組改用原始碼。編譯失敗、逾時或同鍵已由其他行程發布時，清除本次的暫存目錄。若異常結束留下暫存目錄，可隨快取一併清除。
- 快取與安裝目錄均須可信。摘要只用來檢查內容是否改變。缺少延後載入的原始碼、既有位元組碼不完整、摘要不符或無法建立新快取時，在 `*Messages*` 說明原因，整組改用原始碼。損壞時須列明完整目錄路徑及清除方式。舊快取保留，關閉所有工作階段後可清除 `cache/byte-code/`。
- [隔離試驗](../lisp/sd-leaf-java-lsp-perf.md#32-mib-下限隔離試驗)中，32 MiB 下限讓 40 輪補全和 20 次跳轉的回收次數從 98 次降至 5 次，續打、移動與翻頁的 P95 均低於 30 毫秒，故採此值。在核心初始化前把本次 TraceForge 行程的記憶體回收門檻設為原值與 32 MiB 的較大值。核心載入期間仍暫設至少 8 MiB，離開時還原至本次行程設定。套用偏好與啟用本機外掛後不再強制設定門檻。
- 一旦開始載入模組，載入錯誤依原有初始化失敗方式顯示，不切換來源。
- TraceForge 安裝目錄與 LOCALAPPDATA 路徑須能以 Windows 系統字碼頁表示。Emacs 本身安裝在超出字碼頁的路徑尚未驗證，建議也遵循此限制。
- 選定執行檔缺少版本資訊或檔案主版本低於 30 時，啟動前報錯，不改用其他版本。
- 僅接受既有資料夾與一般檔案。無效路徑、找不到執行檔或無法建立行程時，啟動器回報錯誤，不會重試。成功僅表示行程已建立。
- 開啟檔案前停用 Emacs 內建版本控制後端的自動偵測，初始開檔與後續開檔都不自動查詢版本控制狀態。停用目錄與檔案區域設定，不載入或覆寫個人 Emacs 設定。初始化錯誤須顯示於 GUI。啟動尚未完成時若發生錯誤，透過工作台的啟動撤回入口清理已建立的版面，略過一般停用詢問。在設定模組之前依序載入共用彈窗、信任選擇和 Go 編輯模組。初始開檔之前登記 Go 編輯模式，略過使用者外掛時仍登記。工作台建立後，依序啟用檔內尋找、載入文件符號、載入文字搜尋、啟用全域導覽、載入命中預覽、啟用 Find 工具窗、啟用信任提示、啟用跨檔搜尋，不要求啟動時已安裝 ripgrep。嘗試登記 Commit 與 Git 後啟用設定入口並讀取個人設定。不同情境允許完整按鍵相同，編輯區優先採用編輯動作。套用版本控制的預設鍵相容規則後，仍有同一情境的鍵位衝突或跨情境的前綴衝突時會拒絕整份設定，提示衝突動作及按鍵，保留原設定檔與預設工作台。設定檔損壞不得阻斷啟動。
- 核心設定還原後載入已啟用的本機擴充，更新工具入口。單一外掛出錯仍保留工作台及其他可用外掛。啟動器的 `-NoPlugins` 只在本次略過外掛，不更動已保存的設定。
- 重複啟動建立不同工作階段，共用同一使用者的 TraceForge 儲存空間。不協調多個行程的同時編輯。

## 終端機接入驗證

2026-12-25 使用 Windows 原生 Emacs 31.1，在暫存目錄載入完整的 `bootstrap.el`，停用外掛與自動語言服務。專案已信任。首次開啟終端前確認工作階段、操作介面與 eat 均未載入。測試在傳送前將啟動旗標從 0 改為 1，並核對實送值，避免 Windows PowerShell 5.1 載入個人設定或寫入歷史。以下使用 Emacs 鍵盤巨集與命令呼叫，未測實體鍵盤與輸入法。

- Alt+F12 開啟後可輸入和讀回中文，Esc 可清除測試中的未送出文字。從終端以 Ctrl+Alt+S 開啟設定，呼叫配色及字級預覽、改鍵與確認命令。將配色改為 Light、字級改為 14、Terminal 改為 Ctrl+K、Ctrl+T。返回原終端後，PowerShell 回報的 183 欄、13 列與窗格一致，新輸出的亮黃色為 `#7b6c00`。新鍵可立即收合與重開，Ctrl+F4 後按 Enter 可結束。此輪在加入表情字型回退前執行，當時專案名稱中的 😀 顯示為框碼。
- 改鍵修正前另以三個獨立行程驗證持續輸出且 1 MiB 貼上仍有待送內容時的清理。分別確認關閉、撤銷信任與執行 `save-buffers-kill-emacs`，每次都先記下連線程式與 shell 的 PID 及啟動時間，外層在 GUI 結束後 10 秒內確認兩者都已退出。前兩例清理後可繼續編輯，含輸出處理、重繪及清理在內的最大取樣間隔分別為 65.720、43.562 毫秒，低於 150 毫秒。

## Run 接入驗證

2026-12-25 在暫存目錄以 Windows 原生 Emacs 31.1 啟動已信任的專案，使用 `-NoPlugins -NoLsp`。首次要求執行前，確認 Run 模式已啟用，操作介面、主控台和 Python 執行設定均未載入。專案路徑包含中文、方括號與表情字元。使用本機 Python 3.12 與已核對摘要的暫存執行器。

同日另以本機 Go 1.27.3 驗證含 `vendor` 的多檔套件。開啟 `cmd/test/main.go` 後首次手動執行前，Go 執行設定尚未載入。以下測試使用 Emacs 鍵盤巨集、查詢命令及選單回呼，未操作實體鍵鼠或核對原生選單外觀。

- 純 Java 以本機 JDK 21.0.13.1 開啟 `src/sample/Main.java`，執行前未載入 Java 執行設定。經由 Shift+F10、Ctrl+Shift+F10、Run → Run、編輯器右鍵 Run 'Main'、Find Action 搜尋 Run Current File、Ctrl+F5 各執行一次。每次均編譯相依來源，確認分頁名稱、工作目錄、Alt+4 切入分頁、送出輸入、中文輸出、結束碼 256 和 Esc 回編輯區。編譯失敗時錯誤訊息中的中文識別字可讀，修正後 Ctrl+F5 可重跑。在根目錄加入 `pom.xml` 後再選右鍵執行，提示包含該檔名，舊分頁與輸出保留。結束工作台後沒有留下專屬產物目錄。
- Go 經由 Shift+F10、Ctrl+Shift+F10、Run → Run、編輯器右鍵 Run 'go build test'、Find Action 搜尋 Run Current File、Ctrl+F5 各執行一次。每次確認分頁名稱、工作目錄、建置環境未覆寫主程式的個人 Go 設定、Alt+4 切入分頁、送出輸入、中文輸出、結束碼 256 和 Esc 回編輯區。改在非主套件檔案選取右鍵執行時，提示需要 `package main`，舊分頁與輸出保留。結束工作台後沒有留下專屬產物目錄。
- Python 透過 Emacs 鍵盤巨集、選單回呼和查詢命令依序操作 Shift+F10、Ctrl+Shift+F10、Run → Run、編輯器右鍵 Run 'a&b'c'、Find Action 搜尋 Run Current File、Ctrl+F5。每次都建立新的執行緩衝區，顯示中文輸出與結束碼 0，焦點仍在中央編輯區。
- Alt+F12 開啟 Windows PowerShell，送出前將終端啟動旗標設為 1，停用個人設定及歷史寫入。等待提示後，Alt+4 切回含有執行結果的 Run，Esc 回編輯區。
- 接入後複測 Rerun。修正前，在 Find 結果樹按 Ctrl+F5 會替換正在執行的 Python 分頁。修正後，讓 Python 等待輸入，在主控台輸入 `pending` 但不送出，另在編輯區保留未儲存修改。從 2 筆文字搜尋結果開始，依序修改搜尋目標，在樹、預覽用 Ctrl+F5，再從樹用 Find Action 執行 Rerun。結果依序更新為 3、4、5 筆。執行器程序、執行緩衝區、含 Python 程序識別碼的輸出和待送文字都不變，編輯區修改仍未寫入。回到編輯區按 Ctrl+F5，檔案儲存，原程序停止，新程序回報不同的識別碼。
- Maven 另以 Windows 原生 Emacs 31.1、JDT LS 1.61、JDK 21 與隔離的雙模組專案驗證。這一輪停用外掛，啟用語言服務。以 `bootstrap.el` 啟動，核對 Run 與 Maven 確認視窗的函式來自位元組快取。按鍵使用 Emacs 鍵盤巨集。狀態列使用實際像素位置查出命令後呼叫。兩者均未驗證實體輸入。
- 載入後按 Ctrl+Shift+F10，再按 Esc，未開始新的同步輪次或建置。按 Shift+F10，選 Build and Run，程式輸出跨模組的 `HelloTrace哈囉` 並等候輸入。Ctrl+F5 重跑不再詢問，改根 POM 後重跑重新詢問。從狀態列取消準備後保留原程序，接著可重跑。準備中按 Ctrl+F2 或儲存後發生編譯錯誤，都保留舊程序。沒有準備工作時按 Ctrl+F2 可停止程序。
- 另在專用信任檔模擬其他視窗撤權，不觸發本視窗的信任變更通知。首次建置失敗後再執行時發現撤權，以及送出建置請求後發現撤權，兩種情況都未啟動程式。恢復信任後，即使 Java 服務、信任識別子與 POM 均未改變，再次執行也須重新確認。
- 2026-12-26 在 `20c57a0` 以 Windows 原生 Emacs 31.1、JDT LS 1.61.0、JDK 21 和 Gradle 8.5 驗證隔離雙模組專案。停用外掛，從 `bootstrap.el` 啟動。核對 Run 和執行確認函式均來自位元組快取。以鍵盤巨集按 Ctrl+Shift+O 確認載入，等首次匯入結束後按 Ctrl+Shift+F10。核對風險、工具與專案資料，預選 Cancel。按 Esc 後未保留許可，未見執行建置開始。
- 按 Shift+F10、Tab、Enter 核准。核對相依模組、產生的類別、處理後的資源和四種相依範圍，焦點仍在原文件。按 Alt+4，在 Run 分頁插入「中文測試」並按 Enter，讀回相同內容和結束碼 7。Esc 回原文件。Ctrl+F5 可重跑，修改相依類別後再按一次，舊執行器已停止，新程序輸出更新後的文字。按 Ctrl+F2 可停止主程式。
- 刻意造成編譯錯誤後重跑，建置結束碼為 1，未啟動主程式。修正後重跑成功。在建置中修改專用信任記錄模擬其他視窗撤權，主控台在啟動前拒絕交接。恢復信任後按 Ctrl+F5，須再次確認。建置中呼叫重跑命令收到先停止的提示，按 Ctrl+F2 後主控台顯示已停止，工作台釋放建置令牌。這不保證 daemon 的工作立即結束。
- 除測試指定的修改外，前後比對來源、資源、本機相依和根建置檔均一致。未見新增 IDEA 或 Eclipse 專案設定。測試將執行 daemon 的閒置時限由 10 分鐘縮至 15 秒。兩個 daemon 的記錄均顯示因閒置退出。未測實體輸入、同時匯入與建置或 IDEA 並排操作。另見[工作台執行量測](../docs/java-gradle-trial.md#工作台執行量測)。
- 測試以 `x-popup-menu` 的選單資料選取命令。尚未驗收原生選單顯示的 `&`、實體 Shift+F10 與四款 IDE 的畫面及操作差異。

## Commit 接入驗證

2026-12-27 在 Windows 原生 Emacs 31.1 使用啟動器與隔離的 Git for Windows 2.56.0.windows.4 儲存庫。指定 `-NoPlugins -NoLsp`，專案已信任，使用符合發行摘要的本機執行器。各以 Islands Dark 與 Islands Light 開啟檔案，再用 Emacs 鍵盤巨集操作。未測實體鍵盤、滑鼠或與四款 IDE 並排操作。

- 啟動後主控台尚未載入，編輯區 Ctrl+F5 對應 Rerun。Alt+0 顯示 Changes 七筆與 Unversioned Files 兩筆，包含更名、衝突及含中文與表情符號的檔案。
- 定位更名檔案後，Ctrl+F5 更新清單並維持選取。F4 開啟新路徑，Alt+0 回到清單，Home、向左、向下移至下一組，Esc 回到該檔案。改為安全預覽後，清單不再顯示該檔名。每輪操作前後 Git 索引檔的 SHA-256 相同。
