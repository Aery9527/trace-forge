# Go 執行設定

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

[執行設定](traceforge-run-go.el)為專案內的 Go 來源檔提供工具環境，另為主程式建立套件建置與啟動資料。呼叫端先確認使用者手動執行及工作台信任，儲存檔案後再取得一次設定。建立設定不執行 Go、不啟動語言服務、不讀取 IDE 組態。

```mermaid
flowchart TD
    File[核對專案與 Go 來源檔] -->|主程式| Package[排除測試檔並確認主套件]
    File -->|只取工具環境| Module[由套件目錄向上確認模組]
    Package --> Module
    Module --> SDK[選取本機 Go 發行目錄]
    SDK -->|只取工具環境| Context[回傳工具、套件目錄與環境]
    SDK -->|主程式| Output[指定本次專用的執行檔]
    Output --> Configuration[回傳建置和執行設定]
    Configuration -->|呼叫端結束使用| Remove[清理本次產物]
```

## 介面與資料

兩個介面都接受工作台根目錄和來源檔的本機完整路徑。無法建立時以 `user-error` 指出原因。

`traceforge-run-go-context` 回傳工具路徑 `:program`、來源檔所在目錄 `:directory` 和建置環境 `:environment`。每次都建立新的屬性清單及環境清單。接受一般來源檔與 `_test.go`，不讀檔頭、不配發產物、不改變清理狀態。

`traceforge-run-go-configuration` 依序檢查來源路徑、排除 `_test.go`、確認主套件、檢查模組和工具，再回傳主程式設定。

- `:name` 使用 `go build <套件目錄名稱>`。例如開啟 `cmd/server/main.go` 時顯示 `go build server`。
- `:before` 在來源檔所在目錄執行 `go build -o <產物完整路徑> .`。建置目標為整個套件。引數分開傳送，不經殼層。
- `:program` 為本次專用的本機 `.exe` 路徑，`:directory` 為工作台根目錄。主程式不加引數，不添加建置專用的環境變數。
- `:cleanup` 為無參數函式。呼叫端在使用結束後呼叫，包含停止、關閉及建置或啟動失敗。只清理本次產物，重複呼叫不影響其他執行。

## 來源檔與模組

- 檔案須在工作台根目錄內且已存在。只接受小寫 `.go` 副檔名。拒絕以點或底線開頭的檔案。路徑以正規化後的本機磁碟機路徑比對，不分大小寫，拒絕 UNC 及遠端檔案。
- 主程式檢查會讀取已開啟文件的前段文字，即使有尚未儲存的修改或已縮小編輯範圍。保留原本範圍、游標、選取及修改狀態。未開啟時只讀取磁碟上 UTF-8 原文前 64 KiB。允許開頭的 BOM、換行、空白及 Go 註解，必須確認套件宣告為 `package main`。是否有可執行的主函式由建置判定。
- 主程式檔頭有 `//go:build` 時只接受單一 `windows` 條件。拒絕 `ignore`、`linux` 和複合條件，避免來源檔被排除卻執行其他檔案。不完整解析 Go 語法、舊式建置條件或平台檔名，例如 `_linux.go` 仍可能被建置工具排除。
- 模組根目錄以下到執行套件的子目錄名稱會成為匯入路徑，須符合 Go 的字元限制。例如本機 Go 1.27.3 拒絕匯入路徑中的中文。模組根目錄本身及其上層可使用中文。
- 從套件目錄往上查到工作台根目錄，須有一般檔案 `go.mod`，以最近的模組為準。沿途只要有 `go.work` 就拒絕。根目錄以上的 `go.work` 由建置環境停用。

## 工具與環境

- 先取 `TRACEFORGE_GO`。未設定或為空時取 `%ProgramFiles%/Go/bin/go.exe`，只有預設位置不存在時才改查 `%USERPROFILE%/scoop/apps/go/current`，使用同層指向同一目錄的數字版本路徑。明確指定的工具無效時不再嘗試其他來源，不搜尋 PATH。
- 要求專案外的本機完整路徑，結尾為 `bin/go.exe`，發行目錄須有 `src` 目錄與 `pkg/tool/windows_amd64/compile.exe`。拒絕含分號的工具路徑。不驗證版本、簽章或位元組內容，不提供語言服務路徑檢查的完整轉向與短檔名防護。請只信任已確認來源的專案及工具，執行不受沙箱隔離。
- 建置指定選定發行目錄的 `GOROOT`、`GOOS=windows`、`GOARCH=amd64`、`GO111MODULE=on`、`GOTOOLCHAIN=local`、`GOENV=off`、`GOWORK=off`、`GOFLAGS=-buildvcs=false`。不採用個人 GOFLAGS 的 `-tags` 等參數，不強制關閉 cgo。由 Go 選擇是否使用 vendor。
- 指定 `GOPROXY=off`、`GONOPROXY=none`、`GOSUMDB=off`、`GOVCS=*:off`，不自動下載相依模組或工具鏈。沒有相依內容時回報建置錯誤。這些選項不限制專案工具或主程式的網路存取。

## 暫存產物

主程式設定通過所有檢查後才建立本次工作階段的專用暫存目錄，目錄消失後重新建立。每次設定使用不同且尚不存在的產物路徑。事先檢查不會建立執行檔。清理時檔案若被占用，記下該路徑，在下次成功取得設定及工作台結束時重試。退出清理排在停止執行之後，最多額外重試半秒，仍失敗就保留。只移除自己的空目錄。不同路徑對需要開啟網路連接埠的程式是否會重複觸發 Windows 防火牆詢問，尚未驗收。

## 與 GoLand 的差異

本機 GoLand 2026.3.2 的 GoApplicationRunConfigurationProducer 依情境選擇套件、目錄或檔案。可取得匯入路徑時，主函式與套件情境可建立套件組態。GoRunConfigurationBase 建構時以模組的第一個內容根目錄作為預設工作目錄，否則使用專案根目錄。這裡統一建置檔案所在套件，以工作台根目錄執行，不模擬多模組的內容根目錄或游標情境。尚未實機核對選單和分頁。
