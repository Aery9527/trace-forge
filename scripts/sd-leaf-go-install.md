# Go 編輯套件安裝

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

由使用者明確執行安裝。只處理 TraceForge 專用目錄內的 go-mode 1.6.0。不修改個人 Emacs 設定，不安裝語言伺服器，不在專案啟動時下載。

## 資料流

```mermaid
flowchart LR
    Request[安裝要求] --> Existing[檢查現有安裝]
    Existing -->|符合| Ready[可使用套件]
    Existing -->|衝突| Error[顯示錯誤]
    Existing -->|不存在| Package[取得指定版本並驗證摘要]
    Package -->|符合| Prepare[在獨立目錄交給 package.el 安裝]
    Package -->|失敗| Error
    Prepare -->|檢查通過後發布| Ready
    Prepare -->|失敗| Error
```

## 介面與資料

- [安裝命令](install-go-mode.ps1) 不接受自訂參數。使用 PowerShell 7.6 以上與專用的 GNU Emacs 31.1。安裝至 `%LOCALAPPDATA%\TraceForge\packages\go-mode-1.6.0`。
- 來源固定為 [MELPA Stable 套件](https://stable.melpa.org/packages/go-mode-1.6.0.tar)。下載上限為 122,880 位元組，逾時為 20 秒。只接受指定 SHA-256 的封裝。安裝時 package.el 會啟用並編譯套件。編譯前略過 `ffap` 的 C、C++ 標頭路徑偵測，避免執行 `gcc` 和 `g++`。
- 已有安裝須符合指定的主原始檔摘要，並具備描述檔、自動載入檔與位元組碼。符合時不連網。檢查不載入已安裝的套件，也不驗證編譯產物的內容。

## 限制與錯誤

- 不跟隨下載重新導向。網路失敗、逾時、資料過大、驗證失敗或安裝失敗時不發布，命令回傳非零結束碼。
- 目標已有其他內容、缺檔或為連結時拒絕覆寫。專用執行環境須由使用者管理。安裝檢查無法防止其他程式同時改動檔案。
