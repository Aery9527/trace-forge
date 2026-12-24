# 補全套件安裝

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

由使用者明確執行安裝。只處理 TraceForge 專用的補全套件組，不修改個人 Emacs 設定。工作台啟動與補全時都不下載套件。

## 資料流

```mermaid
flowchart LR
    Request[安裝要求] --> Existing[檢查套件組]
    Existing -->|兩包皆符合| Ready[可供啟用]
    Existing -->|衝突| Fail[回報錯誤]
    Existing -->|不存在| Fetch[下載並核對兩個封裝]
    Fetch -->|符合| Stage[在專用暫存目錄依序安裝]
    Stage --> Verify[核對兩個套件]
    Verify -->|符合| Move[一次移動上層目錄]
    Move --> Ready
    Fetch -->|失敗| Fail
    Stage -->|失敗| Fail
    Verify -->|失敗| Fail
```

## 介面與資料

- [安裝命令](install-completion.ps1) 使用 PowerShell 7.6 以上及專用的 GNU Emacs 31.1，不接受自訂參數。
- 從 GNU ELPA 取得 [Posframe 1.5.4](https://elpa.gnu.org/packages/posframe-1.5.4.tar) 與 [Company 1.3.1](https://elpa.gnu.org/packages/company-1.3.1.tar)。限制大小與等待時間，拒絕重新導向，逐包比對固定的 SHA-256。
- 在 `%LOCALAPPDATA%\TraceForge` 下建立同磁碟區的暫存目錄，以同一個隔離的 Emacs 批次工作階段交給 package.el 離線安裝。先安裝 Posframe，再安裝 Company。兩包均通過檢查才一起發布至 `packages/completion-1.3.1-1.5.4/`。
- 目的目錄已存在時，只檢查兩包的描述檔、自動載入檔、主要位元組碼及原始檔。核對主原始檔與 Company 用於補全及子視窗的原始檔摘要。符合時不連網，不執行既有套件。

## 限制與錯誤

- 既有安裝不完整、內容不符或檢查的路徑為連結時停止，不修補或覆蓋。取得封裝、安裝、檢查或發布失敗時回傳非零結束碼，清除本次建立的暫存目錄。
- 不驗證編譯結果的內容。執行環境由使用者管理，檢查無法防止其他程式同時變更檔案。
