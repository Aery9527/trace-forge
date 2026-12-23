# Find 工具窗

- `parts`:
- `depends`:
    - [工作台](sd-leaf-workbench.md): 管理下方工具窗、左下入口與焦點。
    - [動作與快捷鍵](sd-leaf-actions.md): 登記 Find，查詢目前鍵位與執行已登記的搜尋動作。
- `tags`:

## 職責與邊界

在原生工作台的下方提供 Find 工具窗，讓使用者從空白頁前往搜尋。此模組管理工具內容及入口生命週期，不管理工作台分割或搜尋彈窗。

## 資料流

```mermaid
flowchart LR
    Mode[啟用模組] --> Action[登記 Find 動作]
    Action -->|首次執行| Rail[加入下方工具入口]
    Rail --> Window[顯示並聚焦工具窗]
    Window --> Page[空白頁]
    Keys[目前方案與已登記動作] --> Page
    Page -->|點擊可用連結| Execute[執行對應動作]
    Window -->|收合| Hidden[保留入口]
    Hidden -->|再次開啟| Window
    Window -->|關閉| Remove[移除入口與內容]
    Hidden -->|關閉| Remove
    Remove -->|再次執行| Rail
```

## 介面與資料

[Find 工具窗](traceforge-find-window.el) 提供下列命令。

- `traceforge-find-window-mode` 在工作台啟動後登記全域動作 `ActivateFindToolWindow`，Windows 預設鍵為 Alt+3。啟用時不加入下方入口。停用時關閉工具、移除本模組登記的動作。重複啟用或停用不改變結果。
- `traceforge-find-window-toggle` 是 Find 動作的入口。首次執行時在工作台左下方及工具清單加入 Find。顯示時聚焦主窗格。焦點已在 Find 時再次執行會收合。點擊左下入口依工作台規則切換可見狀態。
- Escape 回到編輯區，保留工具窗。Shift+Escape 或標題列的減號收合工具窗，保留入口。
- `traceforge-find-window-close` 關閉工具窗，移除入口並釋放內容，保留 Find 動作。可重複呼叫。下次執行仍可重新開啟。不保存到下一個工作階段。工作台停用後不保留入口。工作台再次啟動後執行 Find，會重新加入入口並顯示空白頁。

### 空白頁

- 顯示 Find 標題及三列操作，依序為 Search Everywhere、Find in Files、Find Usages。三欄分別為動作、快捷鍵和說明。寬度足夠時整組水平置中。中間一列的中心約在標題列下方內容區中心上方 30 個邏輯像素。高度不足時從頂端排列。
- 鍵位較長時加寬三列共用的鍵位欄，鍵位與說明至少相距 8 個邏輯像素。依工具窗大小重新排列，空間不足時先省略說明，再省略鍵位，保留動作名稱。
- Search Everywhere 與 Find in Files 對應 `SearchEverywhere` 與 `FindInPath`，單擊可用連結時經由動作系統執行。未登記時停用。Find Usages 目前停用。停用的項目不啟動其他動作。
- 快捷鍵採用目前方案的第一組 Windows 顯示名稱，沒有鍵位時留白。顯示期間，方案或已登記動作改變後更新內容。

| 動作 | 說明 |
| --- | --- |
| Search Everywhere | Classes, files, symbols, and actions. |
| Find in Files | Text strings across the project. |
| Find Usages | Usages of code elements across the project. |

## 限制與錯誤

- 工作台未啟動時無法啟用。無法登記動作時保留原有動作與鍵位，不留下半啟用狀態。模組未啟用或工作台不可用時切換工具會提示錯誤。
- 第一次開啟失敗時釋放本次新增的入口和內容，保留原有版面。收合後重開失敗保留既有入口。
