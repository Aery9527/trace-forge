# Python 執行設定

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

[執行設定](traceforge-run-python.el)只根據本機工作台根目錄、Python 檔案及目前環境建立執行資料。呼叫端負責確認專案信任、使用者要求與檔案儲存。準備設定不啟動程式、不搜尋 PATH，也不修改目前的環境變數。

```mermaid
flowchart TD
    Request[工作台根目錄與檔案] --> Validate[核對路徑、檔案與副檔名]
    Validate --> Search[從檔案所在目錄往上找 .venv]
    Search -->|找到| Local[取用 Scripts/python.exe]
    Search -->|到達根目錄仍未找到| Config[讀取 TRACEFORGE_PYTHON 或預設位置]
    Local --> Check[檢查直譯器路徑]
    Config --> Check
    Check -->|有效| Result[回傳執行資料]
    Check -->|無效| Error[指出來源與路徑]
```

## 介面與資料

`traceforge-run-python-configuration` 接受工作台根目錄和目前檔案的完整路徑，回傳屬性清單。路徑須為本機磁碟機路徑，檔案須在根目錄內、存在且為一般檔案，副檔名為 `.py`，不分大小寫。拒絕遠端與 UNC 路徑。

- `:program` 為直譯器的完整路徑。從檔案所在目錄向上逐層檢查到工作台根目錄，使用第一個 `.venv` 目錄的 `Scripts/python.exe`，略過名為 `.venv` 的一般檔案。若找到的環境不完整，列出應有的直譯器路徑並停止。
- 沒有 `.venv` 時使用 `TRACEFORGE_PYTHON`，未設定或為空時使用 `%LOCALAPPDATA%\Programs\Python\Python312\python.exe`。須為既有的本機 `.exe` 檔案。明確指定的路徑無效時不再嘗試其他選項。
- `:directory` 為腳本所在目錄。此欄位和 `:program` 使用 Emacs 路徑格式。`:arguments` 只含腳本完整路徑。腳本引數和加入 `PYTHONPATH` 的根目錄使用 Windows 反斜線。
- `:environment` 為字串清單，指定 `PYTHONUNBUFFERED=1`、`PYTHONIOENCODING=utf-8` 和以工作台根目錄開頭的 `PYTHONPATH`。根目錄含分號時拒絕執行，避免 Python 將一個目錄拆成兩個搜尋位置。若已有非空的 `PYTHONPATH`，以分號接在後方。保留 Python 對一般檔案的預設編碼。
- `:source` 為直譯器來源的顯示文字，分別為 `.venv`、`TRACEFORGE_PYTHON` 或 `Python 3.12`。

`TRACEFORGE_PYTHON`、`PYTHONPATH` 和 `LOCALAPPDATA` 的內容須能由系統字碼頁表示，否則字元可能變成問號。專案內的 `.venv` 和腳本路徑直接由檔案系統取得。

每次執行或重跑都重新檢查。執行專案內的直譯器和程式碼可存取專案外的資料。專案範圍以正規化後的路徑前綴判定，不解析接合點，不檢查映射磁碟的來源，也不提供沙箱。第一版只加入工作台根目錄，不讀取 IDE 模組、來源目錄標記或既有執行組態。
