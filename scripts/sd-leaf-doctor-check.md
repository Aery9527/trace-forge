# 安裝檢查

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

規劃在 Windows 本機檢查 TraceForge 的核心依賴、選用工具與語言伺服器。只讀取安裝證據，無須開啟專案或啟動 Emacs。檢查不安裝軟體、不執行專案腳本，也無法判斷編輯器裡的連線是否正常。

## 資料流

```mermaid
flowchart TD
    Local[本機安裝位置與工具設定] --> Probe[逐項核對可用證據]
    Probe -->|可判定| Item[分類並附修復建議]
    Probe -->|不可判定| Unknown[保留未檢查原因]
    Item --> Report[本次檢查結果]
    Unknown --> Report
    Report --> Text[命令列摘要]
    Report --> Data[結構化結果]
```

## 介面與資料

[環境檢查腳本](doctor.ps1) (planned) 以同一份檢查結果產生可讀摘要或供編輯器使用的結構化資料。每項結果包含檢查對象、判定、依據及可採取的下一步。

- 核心功能無法啟動時列為核心錯誤。缺少選用依賴時指出受影響的功能，不能只因缺少 Magit 或 Pandoc 就判定整個環境不可用。
- 語言伺服器缺少時，分別指出語言、工具名稱與[安裝方式](../README.md#安裝與啟動)。工具位置須與 [Go](check-go-workspace.ps1)、[Java](check-java-workspace.ps1) 和 [Python](check-python-workspace.ps1) 的實際搜尋規則一致。檔案存在只證明找到安裝檔案。
- 命令列摘要中的連線與工作區列為未檢查。不得把未取得的狀態算作通過。

## 限制與錯誤

各次檢查互相獨立，可同時執行，不寫入專案或共用快取。單項逾時、權限不足或路徑無法判讀時，保留其他結果並標明受影響的項目。報告不傾印完整環境變數、權杖或認證資料。
