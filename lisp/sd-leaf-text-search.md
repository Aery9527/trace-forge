# 文字搜尋

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

定位 Windows 版 ripgrep。不依賴工作台、不管理視窗或檔案清單。磁碟文字查詢尚待實作。

## 資料流

```mermaid
flowchart LR
    Path[可執行檔搜尋路徑] --> Program[定位 ripgrep]
    Shim[Scoop 路徑設定] --> Program
    Program --> Result[執行檔路徑或未找到]
```

## 介面與資料

[文字搜尋](traceforge-text-search.el) 提供 `traceforge-text-search-program`。透過 `executable-find` 定位 rg。同一目錄若有 `rg.shim`，只採用指向既有 rg.exe 的磁碟機絕對路徑，讓呼叫端能直接啟動與取消該程式。

## 限制與錯誤

- 找不到 rg 時回傳 `nil`。未提供可讀設定、無法辨識或目標不存在時使用原執行檔。其他包裝工具在取消後是否保留子行程尚未驗證。
- 每次呼叫都重新定位，不保留上一次的路徑。啟動程式與錯誤提示由呼叫端負責。
