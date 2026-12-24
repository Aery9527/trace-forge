# Go 語言服務

- `parts`:
- `depends`:
    - [Eglot 連線](sd-leaf-service.md): 管理連線生命週期、文件接管和診斷。
    - [Go 模組目錄檢查](sd-leaf-go-workspace.md): 取得可用的模組位置和兩個工具，取消未完成的檢查。
- `tags`:

## 職責與邊界

以 Go 來源條件、模組檢查、行程環境和 gopls 初始化選項設定共用 Eglot 連線，提供工作台的 Go 操作入口。首次載入時從同一目錄載入共用連線模組，已載入時略過。只啟動本機的 gopls，不安裝工具、不調整系統設定。呼叫端決定何時要求連線及何時撤銷。模組不負責詢問是否信任專案。

## 資料流

```mermaid
flowchart LR
    Source[Go 分頁] --> Check[檢查工作區與工具]
    Check -->|拒絕| Explain[保留原因]
    Check -->|通過| Bind[核對分頁及信任]
    Bind -->|同一模組已有連線| Share[等候或加入連線]
    Bind -->|需要新連線| Start[以專用環境啟動 gopls]
    Start --> Share
    Share --> Eglot[由 Eglot 管理文件]
    Eglot --> Diag[將診斷送到對應文件]
    Cancel[停止要求] --> Clear[取消檢查、停止服務並清除診斷]
    Eglot -->|意外結束| Explain
```

## 介面與資料

- [Go 語言服務](traceforge-go-lsp.el) 提供目前分頁的連線與狀態查詢，也能一次停止所有自有的 Go 服務。
- `traceforge-go-lsp-start` 對目前工作台中的 Go 分頁請求工作區檢查。在非同步結果有效且分頁與信任識別子仍相符時才加入服務。不呼叫互動式連線或延後到下一次操作才決定範圍。
- `traceforge-go-lsp-status` 回傳目前文件的狀態。沒有結果時為 nil，包含檢查尚未回報的期間。握手期間為 `starting`，完成連線後為 `ready`，拒絕或連線失敗時為原因字串。完成握手不保證模組可成功載入。
- `traceforge-go-lsp-server` 供查詢端取得目前分頁已接管的服務。只接受同一信任期間、同名且仍屬於工作台的 Go 文件，連線必須已就緒且仍在運行。未接管時不查詢版本控制專案。無法取得時回傳原因字串，不發起連線。
- 工作區檢查完成、連線就緒、失敗或意外中斷時，更新狀態後執行無參數的 `traceforge-go-lsp-state-hook`。接收端須重新查詢關注的文件。接收端的錯誤或取消不影響其他接收端與連線清理。
- `traceforge-go-lsp-stop` 取消所有由此模組管理的檢查並停止所有自有服務。可以重複呼叫。信任變動與工作台切換由呼叫端通知。
- 同一信任期間、同一模組目錄的文件共用一個行程。每份文件都要個別檢查，只有核准的文件可以在 Eglot 查詢時取得該 project 身份。關閉最後一份文件仍保留行程。重新載入同一 Go 文件保留歸屬，切換到其他主模式後失去歸屬。已歸屬的文件改名時先停止該模組的服務，避免直接送出新檔名。
- 加入服務前，若 Eglot 已替目前文件選定服務，保留原服務並拒絕加入。僅有其他自有 Go 模組連線、沒有服務或只剩空登記時，未核准的分頁無法取得自有模組身分。此時若無文件快取、也未啟用跳轉檔案接管，不查詢版本控制專案。這項判斷依賴 Emacs 31.1 的 `eglot--cached-server`、`eglot--servers-by-project` 與 `eglot-current-server` 的查詢來源，升級時須重驗。
- 使用 Emacs 內建 Eglot 的公開連線介面與一次性啟動參數。只以 `go-mode` 接管，不修改預設的語言對應。另開文件加入已建立的連線時需使用內部函式 `eglot--maybe-activate-editing-mode`。重設或切換主模式時，使用 `eglot--signal-textDocument/didClose` 通知伺服器關閉原文件，避免其他分頁沿用舊內容。重新載入及關閉分頁沿用 Eglot 原有的關閉通知。更換 Emacs 版本須重驗這兩個內部函式。呼叫啟動介面後在本工作台停用 Eglot 自動重連、同步等候連線、自動關閉和對跳轉檔案的擴展接管。
- 保留基本補全、診斷與定義、用法、實作和型別宣告查詢能力。後四種位置查詢均須由呼叫端明確要求，開檔、移動游標或閒置不自動查詢。只轉交屬於本服務文件的診斷，比對 Windows 路徑時忽略大小寫。停用 Eglot 用戶端動態檔案監看，拒絕伺服器要求套用編輯、開啟文件或顯示互動式詢問。關閉本服務的 JSON 事件內容記錄。使用 gopls 的實驗性 `fsnotify` 監看外部異動。

## 執行環境

- 在建立專用資料前，由連線模組呼叫 `traceforge-workspace-coding` 核對模組目錄、兩個工具的完整路徑、專用資料目錄和要沿用的 Windows 路徑變數。讀取 Windows 路徑變數和傳送子行程環境時使用系統字碼頁，沒有對應編碼時只接受 ASCII。無法表示時指出項目，不顯示環境變數值，保留編輯且不建立服務行程。資料進入 Emacs 前已被替換的字元無法還原。
- 啟動 gopls 時使用模組目錄和工作區檢查提供的完整路徑，PATH 只包含 Go 的 bin 目錄。僅保留必要的 Windows 目錄與使用者位置，設定 `PATHEXT=.EXE` 及 `NoDefaultCurrentDirectoryInExePath=1`，避免 Go 從工作目錄選取同名程式。Windows 及 Emacs 可另行補入變數。
- 將子行程的 APPDATA 及 LOCALAPPDATA 指向工作台資料目錄下的 `cache/go/`。啟動前在該處的 `go/telemetry/mode` 建立 [off 設定](https://go.dev/doc/telemetry)。已有檔案時只接受去除前後空白後完全等於 `off` 的內容。無法確認時不啟動。
- 使用 [Go 環境設定](https://pkg.go.dev/cmd/go#hdr-Environment_variables) `GOENV=off`、`GOFLAGS=-buildvcs=false`、`CGO_ENABLED=0` 與 `GOPACKAGESDRIVER=off`。不沿用使用者的 `go env -w` 設定。預設 GOPATH 由使用者目錄決定。依賴 cgo 或自訂快取位置的專案可能無法完整分析。
- 設定 [GOTOOLCHAIN=local](https://go.dev/doc/toolchain)，不自動切換工具鏈。需要較新版本的模組可能無法載入。使用 [Go 模組設定](https://go.dev/ref/mod#environment-variables) `GOWORK=off`、`GOPROXY=off`、`GOSUMDB=off` 與 `GOVCS=*:off`，只處理單一模組，阻止自動下載相依模組及查詢遠端校驗資料庫。

## 限制與錯誤

- Eglot 完成握手及開啟其他文件時仍會查詢專案。當上層目錄有數萬個項目時，逐層列舉可能造成停頓。測試環境的暫存目錄曾量得 67,218 項。另在該目錄下以一個 Go 分頁和五個不同目錄的文字分頁測試，連線完成時事件迴圈最長取樣間隔為 501 至 659 ms。在各層最多 105 項的對照目錄，送出檢查後最長間隔為 56 至 62 ms。這些結果來自修正後的暫存副本，各取五次。
- 驗證目標為 Windows x64、Emacs 31.1 內建 Eglot、Go 1.27.3 及 gopls v0.22.0。工具缺失、啟動失敗、逾時或異常離開不妨礙編輯。沒有自動重試。
- 在系統字碼頁 950 下，以中文工具、模組與資料目錄實測，gopls 正確回報未宣告的中文名稱。專用目錄內有 `go-build` 與 `gopls` 快取，`mode` 維持 `off`，未產生本機計數檔。另用兩個全新暫存目錄執行 `gopls version`，只有 `local` 組產生計數檔。`off` 組與工作台的行為符合已讀取停用設定，未直接追蹤檔案讀取。其他系統字碼頁尚未實機驗證。
- 停止時撤回歸屬，直接結束此服務的行程，清除連線緩衝區及診斷，保留已編輯文字。同步查詢中服務意外離開，仍會保留失敗原因並清理。主動停止多個模組時，即使其中一個連線跳回查詢端，仍會停止其他連線。未控制 gopls 建立的所有後代行程。
- 這些限制不提供沙箱或網路隔離。信任專案即允許工具讀取其他原始檔、連結指向的內容、專案外的 `replace` 相依套件與本機快取。工具與專案檔案在檢查後仍可被更動。
