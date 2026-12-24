# Python 語言服務安裝

- `parts`:
- `depends`:
    - [語言服務安裝流程](sd-leaf-tool-install.md): 下載並核對封裝，走訪安裝內容與發布新目錄。
- `tags`:

## 職責與邊界

[安裝命令](install-basedpyright.ps1) 只安裝 TraceForge 使用的 basedpyright 服務檔案。載入相鄰的 `tool-install.ps1` 處理共用流程。安裝期間不執行封裝內的程式，不安裝 Python 或 Node.js，不修改使用者環境及其他專案的套件。

## 資料流

```mermaid
flowchart LR
    Start[使用者要求安裝] --> Check[核對專用目錄]
    Check -->|已有安裝| Verify[核對清單與完整內容]
    Check -->|尚未安裝| Fetch[從 PyPI 取得指定封裝]
    Fetch --> Hash[核對封裝摘要]
    Hash --> Stage[解壓至同一磁碟區的暫存目錄]
    Stage --> Verify
    Verify -->|既有內容符合| Ready[可供啟動]
    Verify -->|新內容符合| Publish[一次發布整個目錄]
    Publish --> Ready
    Verify -->|不符合| Fail[停止且保留既有安裝]
```

## 介面與資料

- 在 Windows 使用 PowerShell 7.6 以上的 `pwsh` 執行，不接收安裝選項。目標為 `%LOCALAPPDATA%\TraceForge\tools\basedpyright-1.40.3`。由語言服務另以 Node.js 執行目標內的 `basedpyright/langserver.index.js`。執行環境要求 Node.js 20.13.1 以上，已用 26.13.0 實測。安裝命令不檢查 Node.js。
- 從 [PyPI 1.40.3](https://pypi.org/project/basedpyright/1.40.3/) 的固定網址取得通用 wheel，停用重新導向，限制 16 MiB 與 30 秒。核對固定 SHA-256 後才解壓，拒絕越出暫存目錄的項目。
- 安裝及重跑時，先核對封裝內 `RECORD` 的固定 SHA-256，再逐檔檢查名稱、大小及 SHA-256。已有安裝時不連網，不載入其程式，不接受遺漏或額外的檔案。此版本的清單採無引號的三欄格式，清單自身不含摘要與長度。

## 限制與錯誤

- 拒絕 TraceForge 目錄、工具目錄、安裝目錄與內容中的檔案系統連結。出錯以非零結束碼退出，不覆寫或修補既有安裝。發布前失敗只清理本次建立的暫存目錄。
- 使用者管理本機資料目錄。檢查無法防止其他程式同時替換檔案，亦不驗證後續啟動時的內容。
