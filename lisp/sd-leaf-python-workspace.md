# Python 工作區檢查

- `parts`:
- `depends`:
    - [語言工作區檢查](sd-leaf-workspace.md): 核對信任與路徑、啟動查詢、取消並交付有效回報。
    - [Python 語言服務安裝](../scripts/sd-leaf-basedpyright-install.md): 依安裝位置辨認指定版本的服務入口。
- `tags`:

## 職責與邊界

[Python 工作區模組](traceforge-python-workspace.el) 只接受工作台專案內使用 `python-mode` 的 `.py` 或 `.pyi`，副檔名不分大小寫。只查詢路徑及版本，不執行 Node.js、Python 或專案程式，不安裝套件。

## 資料流

```mermaid
flowchart LR
    File[Python 來源檔] --> Check[共用工作區檢查]
    Check --> Paths[Windows 路徑查詢]
    Paths --> Root[選取最近的設定檔目錄或工作台根]
    Root --> Venv[尋找可用的額外套件目錄]
    Venv --> Tools[核對 Node、直譯器與服務入口]
    Tools --> Verify[核對回報和信任快照]
    Verify -->|有效| Result[交付工作區與工具或原因]
    Verify -->|過期| Discard[捨棄]
    Cancel[取消] --> Discard
```

## 介面與資料

- `traceforge-python-workspace-check` 接受一個回呼。回呼依序接收結果和失敗原因，只有一項非 nil。成功結果依序為工作區目錄、Node.js、basedpyright 入口、Python 直譯器及額外套件目錄，最後一項可為 nil。路徑使用正斜線，工作區目錄包含尾端斜線。`traceforge-python-workspace-cancel` 取消目前文件的查詢，不通知回呼。
- 安裝端以 `traceforge-python-workspace-script` 指定 [查詢腳本](../scripts/check-python-workspace.ps1) 的完整路徑。沿用共用查詢的編碼和大小限制，以 `TRACEFORGE_PYTHON_PATHS` 傳遞工作台根和檔名。成功時於共用的狀態、深度與短名稱之後回報上述三個工具路徑及套件目錄，沒有套件目錄時回報空字串。拒絕時只回報原因代碼。
- 從來源檔目錄逐層往上，到工作台根為止。以最近含一般檔案 `pyrightconfig.json` 或 `pyproject.toml` 的目錄為工作區，沒有就用工作台根。兩者同層時先檢查 JSON。遇到用作設定檔的連結或目錄時拒絕，不讀取內容。不採用 `setup.py`。
- 從工作區根逐層往上，到工作台根為止，取第一個可用的 `.venv/Lib/site-packages`。缺少、不是目錄或含改指其他位置的連結時略過該候選。只傳遞目錄，不使用該環境的直譯器。回報的套件位置必須符合上述祖先範圍與固定的相對目錄。

### 工具來源

- Node.js 預設為 `%ProgramFiles%/nodejs/node.exe`，可用 `TRACEFORGE_NODE` 指定。從檔案版本資訊核對至少 20.13.1，無法讀取版本與版本過舊分別提示。
- Python 預設為 `%LOCALAPPDATA%/Programs/Python/Python312/python.exe`，可用 `TRACEFORGE_PYTHON` 指定。只選取使用者明確指定或此預設位置的 `python.exe`。
- 固定選取 `%LOCALAPPDATA%/TraceForge/tools/basedpyright-1.40.3/basedpyright/langserver.index.js`。缺少時提示執行 `scripts/install-basedpyright.ps1`。
- 工具必須是專案外的完整本機長檔名，不含分號、接合點或符號連結。接受正反斜線，不搜尋 PATH，不接受命令轉接檔。覆寫位置不符時提示工具、原因和對應的變數，不改用其他位置。

## 限制與錯誤

- 只檢查當下的路徑與 Node.js 檔案版本，不核對工具真偽、不逐檔檢查已安裝的服務，不保證查詢後的目錄內容不變。工具由使用者管理。工作區只決定連線範圍，服務讀取其他目錄的行為見 Python 語言服務說明。
- 不支援 `.pyw`、其他主模式、以 `.pth` 推導額外目錄或自動處理可編輯安裝。未取得工具時保留編輯與其他語言的功能。
