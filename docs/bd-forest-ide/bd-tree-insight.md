# 程式碼導覽與操作

- `parts`:
    - [補全套件安裝](../../scripts/sd-leaf-completion-install.md): 在專用套件目錄一起安裝指定版本的 Company 與 Posframe。
    - [文件跳轉](../../lisp/sd-leaf-navigation.md): 在工作台開啟目標文件，按指定編碼定位。
    - [位置清單](../../lisp/sd-leaf-locations.md): 整理候選位置，顯示可供選取的程式碼摘要。
    - [專案用法](../../lisp/sd-leaf-usages.md): 依專案範圍整理用法，分批交付 Find 工具窗。
    - [程式碼補全](../../lisp/sd-leaf-completion.md): 在受信任的編輯分頁取得、選擇及套用語言服務的候選項目。
    - [Problems 工具窗](../../lisp/sd-leaf-problems.md): 在下方列出目前編輯分頁的問題，支援定位和複製說明。
    - [程式開發](../../lisp/sd-leaf-code.md): 提供符號重新命名、快速修正、格式化、整理匯入、基本補全、快速文件、參數提示、宣告、用法、實作、型別宣告、錯誤導覽、Problems、返回與前進入口。完整的 Java、Go、Python 開發功能仍在規劃中。
- `depends`:
    - [工作台與信任](bd-tree-workbench.md): 取得動作、文件、位置、彈窗、工具窗及信任範圍。
    - [搜尋與預覽](bd-tree-search.md): 共用 Find 結果、預覽、檔內定位與跨檔候選。
    - [語言服務與專案匯入](bd-tree-languages.md): 查詢目前的服務、文件位置與 Java 類別來源。
    - [程式碼修改](bd-tree-edits.md): 由編輯動作要求重新命名、快速修正、格式化與整理匯入。
- `tags`:

## Table of Contents

- [從符號到操作](#從符號到操作)
- [組合與資料流](#組合與資料流)

---

## 從符號到操作

- 依編輯位置查詢補全、快速文件、參數提示、宣告、實作或型別。單一位置可直接定位，多個位置提供選擇，導覽後能返回先前位置。
- 專案用法將結果交給 Find 瀏覽，Problems 彙整診斷並提供定位。選取來源前核對檔案與位置，避免依過期結果跳轉。
- 編輯動作從同一份文件情境發起。只讀查詢不直接套用文字變更，修改由 *程式碼修改* 核對後交給工作台。

[回到目錄](#table-of-contents)

---

## 組合與資料流

```mermaid
flowchart TB
    accTitle: 程式碼導覽與操作的資料流
    accDescr: 開發操作取得目前文件的回覆，依用途選擇顯示、定位或修改。
    Action["action.#lt;editor#gt;"] -->|目前位置| Query["query.#lt;language#gt;"]
    Query -->|建議或說明| Popup["view.#lt;popup#gt;"]
    Query -->|位置或診斷| Result["view.#lt;results#gt;"]
    Result -->|開啟來源| Editor["editor.#lt;location#gt;"]
    Action -->|修改要求| Change["edit.#lt;operation#gt;"]
```

[回到目錄](#table-of-contents)

---
