# Python 語言服務

- `parts`:
- `depends`:
    - [Eglot 連線](sd-leaf-service.md): 建立自有連線、取得該連線核准的工具、接管文件及診斷。
    - [Python 工作區檢查](sd-leaf-python-workspace.md): 選取工作區、工具與額外套件目錄，取消未完成的檢查。
- `tags`:

## 職責與邊界

[Python 語言服務](traceforge-python-lsp.el) 讓已通過檢查的 Python 來源檔使用 basedpyright。沿用 GNU Emacs 內建的 `python-mode`、Eglot 與 Flymake，不啟動互動式 Python，不修改專案設定。

## 資料流

```mermaid
flowchart LR
    Start[受信任的 Python 分頁] --> Verify[核對工作區]
    Verify -->|拒絕| Error[顯示原因並保留編輯]
    Verify -->|通過| Join[加入現有連線或建立連線]
    Join -->|首次| Server[Node.js 執行 basedpyright]
    Server --> Config[回覆此連線的 Python 設定]
    Config --> Active[Eglot 接管]
    Join -->|已就緒| Active
    Active --> Features[診斷、位置查詢和補全]
    Stop[停止 Python] --> Cleanup[取消 Python 檢查與連線]
```

## 介面與資料

- `traceforge-python-lsp-start` 為目前文件要求服務。`traceforge-python-lsp-status` 在未有結果時回傳 nil，握手中為 `starting`，完成後為 `ready`，失敗時為原因字串。`traceforge-python-lsp-server` 回傳目前接管文件的服務或原因字串。查詢不發起連線。
- `traceforge-python-lsp-state-hook` 不帶參數，供協調器轉發重新查詢狀態的通知。`traceforge-python-lsp-stop` 取消檢查並停止自有的 Python 服務，不影響 Go。同一信任期間、同一 Python 工作區的分頁共用行程。
- 在工作區根以已核准的 Node.js 執行服務入口，使用 `--stdio`。語言識別碼為 `python`。不從 PATH 挑選工具。傳入子行程前核對 Windows 參數與環境字串可用系統字碼頁表示。
- 子行程的 PATH 只含直譯器和 Node.js 所在目錄。沿用系統目錄、暫存位置及 `USERPROFILE`，將 `APPDATA` 和 `LOCALAPPDATA` 指向專用的 `cache/python`。設定 `PATHEXT=.EXE` 和 `NoDefaultCurrentDirectoryInExePath=1`。將 `PYTHONSAFEPATH`、`PYTHONDONTWRITEBYTECODE` 和 `PYTHONNOUSERSITE` 設為 1，不繼承 `NODE_OPTIONS`、`NODE_PATH` 或 `PYTHONPATH`。
- 只用該服務已核准的資料回應 `workspace/configuration`。明確提供 `python.pythonPath`，以 `basedpyright.analysis` 指定 `openFilesOnly`、`standard` 和自動匯入，找到可用的套件目錄時以 `extraPaths` 傳遞。未知區段回傳空值。由服務提供的額外匯入與識別字在同一次接受候選時套用，一次復原應同時撤回兩者。
- 沿用工作台的手動與自動補全、定義、用法、實作、型別宣告、Problems、錯誤導覽與提示。連線完成不等同首份診斷已送達。
- 核准的文件歸屬連線後，排除主模式登記的本地 `python-flymake`。服務停止後不會自動改用它。若沒有其他後端或診斷，撤銷信任或服務意外結束後，Problems 與 F2 顯示原因。

## 限制與錯誤

- 服務可執行指定的直譯器、讀取上層設定及工作台以外的相依套件與原始碼。信任的工作區沒有檔案系統隔離。設定檔由服務解讀，有有效設定檔時其規則優先，沒有才採用工作台的 `standard`。空的 JSON 設定可使 1.40.3 採用服務的 `recommended`。專案自訂 `extraPaths` 時可能取代工作台提供的套件目錄。
- 工作區的 `pyproject.toml` 缺少工具設定時，服務可能繼續往上尋找設定。以 1.40.3 在暫存目錄直接測試，上層 JSON 未設定 `include` 時找到 4 個工作區檔案。明列工作區與相鄰目錄時找到 13 個檔案，符號查詢也找到相鄰目錄的 9 個符號。只指定工作區時恢復為 4 個檔案。
- 以 1.40.3 在隔離的使用者目錄測試，JSON 設定內的 `venvPath` 使用 `~/.venvs` 時，服務將 `~` 視為專案下的目錄名稱。指定完整路徑後才能找到該環境中的套件。
- `PYTHONNOUSERSITE=1` 會停用 Python 的使用者套件目錄。只透過 `pip install --user` 安裝的套件無法由這個搜尋路徑解析。
- 未啟用用戶端檔案監看。工作台內編輯後儲存並關閉文件時應保留新定義。其他程式改檔後服務可能繼續使用舊內容，可重啟工作台。檢查結果與 PyCharm 的一致性待比對。

## 效能目標

- Windows 原生 GUI 每組取 20 個新行程，以第 19 筆排序值判定 P95。導覽按鍵處理不超過 50 毫秒，處理回覆到重繪不超過 150 毫秒，服務等待另列。
- 首次手動與自動補全總時間分別不超過 900 與 1,050 毫秒，逐筆扣除該次服務等待再取 P95 時分別不超過 350 與 500 毫秒。再次補全總時間分別不超過 150 與 300 毫秒。自動補全包含 120 毫秒輸入停頓。移動、翻頁、續打、取消各不超過 50 毫秒。
- Emacs 主行程尖峰工作集不超過 400 MiB。另記錄服務就緒時間和 Node.js 記憶體。工作台啟動就緒 P95 不超過 3 秒。Go 導覽與補全沿用原門檻重測。
