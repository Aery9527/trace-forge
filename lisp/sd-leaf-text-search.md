# 文字搜尋

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

定位 Windows 版 ripgrep，檢查啟動行程的工作目錄。不依賴工作台、不管理視窗或檔案清單。磁碟文字查詢尚待實作。

## 資料流

```mermaid
flowchart LR
    Path[可執行檔搜尋路徑] --> Program[定位 ripgrep]
    Shim[Scoop 路徑設定] --> Program
    Program --> Result[執行檔路徑或未找到]
    Root[原始目錄] --> Encoding[系統字碼頁檢查]
    Short[Windows 短路徑] --> Encoding
    Encoding --> Directory[可用工作目錄或無法表示]
```

## 介面與資料

[文字搜尋](traceforge-text-search.el) 提供 `traceforge-text-search-program`。透過 `executable-find` 定位 rg。同一目錄若有 `rg.shim`，只採用指向既有 rg.exe 的磁碟機絕對路徑，讓呼叫端能直接啟動與取消該程式。

`traceforge-text-search-directory` 接受既有目錄的完整磁碟機路徑或網路共用路徑，支援正斜線與反斜線，不接受 TRAMP 路徑。原路徑能以 Windows 系統 ANSI 字碼頁編碼再解碼而維持相同時，原樣回傳。否則只接受能通過同一檢查的 Windows 短路徑。短路徑只供啟動行程，不取代原始目錄。

## 限制與錯誤

- 路徑無效或目錄不存在時拋出 `file-error`。路徑有效但原路徑與短路徑均無法以字碼頁表示，或需用短路徑卻無法取得時，回傳 `nil`。無可用的字碼頁轉換時只接受 ASCII 路徑。此檢查不保證執行檔路徑、命令列參數或連結目標可用。
- 找不到 rg 時回傳 `nil`。未提供可讀設定、無法辨識或目標不存在時使用原執行檔。其他包裝工具在取消後是否保留子行程尚未驗證。
- 每次呼叫都重新定位，不保留上一次的路徑。啟動程式與錯誤提示由呼叫端負責。
