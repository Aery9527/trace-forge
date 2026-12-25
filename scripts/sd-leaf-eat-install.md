# 終端畫面套件安裝

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

在工作台外手動安裝 eat 0.9.4，供 Emacs 顯示終端畫面。只安裝到專用目錄，不讀取個人 Emacs 設定，也不安裝 PowerShell 或原生連線程式。

## 資料流

```mermaid
flowchart LR
    Request[安裝要求] --> Check[檢查專用目錄]
    Check -->|已有完整版本| Ready[可使用套件]
    Check -->|異常| Stop[保留原檔並回報原因]
    Check -->|尚未安裝| Download[取得固定封裝並核對摘要]
    Download -->|驗證通過| Stage[在專屬暫存目錄安裝與編譯]
    Download -->|失敗| Stop
    Stage -->|核對通過後發布| Ready
    Stage -->|失敗| Stop
```

## 介面與資料

- [安裝命令](install-eat.ps1) 無自訂參數。使用 PowerShell 7.6 以上與專用的 GNU Emacs 31.1。安裝位置為 `%LOCALAPPDATA%\TraceForge\packages\eat-0.9.4`。
- 從 [NonGNU ELPA](https://elpa.nongnu.org/nongnu/eat-0.9.4.tar) 下載，限制 1 MiB、20 秒，不跟隨重新導向。核對整包 SHA-256 後才交給隔離的 `package.el` 安裝。Emacs 31.1 已提供相依的 `compat`，不另行連線取得套件。
- 發布前和再次執行時都核對 `eat.el`、`term/eat.el`、`eat-pkg.el` 及 `.dir-locals.el` 的 SHA-256。另檢查 `eat-autoloads.el` 和 `eat.elc` 存在且非空，不驗證產生的自動載入檔與編譯產物內容。已有安裝時不連網、不載入也不修改現有套件。

## 限制與錯誤

安裝失敗以非零狀態結束。遇到內容不符或專用目錄內受檢路徑是連結，停止且不覆寫。請由使用者保護專用目錄，檢查無法防止其他程式同時改動檔案。
