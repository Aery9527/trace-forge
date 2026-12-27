# 搜尋與預覽

- `parts`:
    - [檔內尋找](../../lisp/sd-leaf-find.md): 在目前編輯器尋找、選取與取代文字。
    - [文件符號](../../lisp/sd-leaf-symbols.md): 取得已開啟文件的符號並核對跳轉位置。
    - [文字搜尋](../../lisp/sd-leaf-text-search.md): 定位 ripgrep，依搜尋條件取得磁碟檔案的文字命中與診斷。
    - [命中預覽](../../lisp/sd-leaf-text-preview.md): 顯示文字搜尋的命中內容，核對原文並跳到對應位置。
    - [全域導覽](../../lisp/sd-leaf-search.md): 依檔名、類別、符號、最近開啟紀錄與動作定位目標。
    - [Find 工具窗](../../lisp/sd-leaf-find-window.md): 在工作台下方提供搜尋入口與可供瀏覽的結果。
    - [跨檔搜尋](../../lisp/sd-leaf-find-in-path.md): 在指定範圍搜尋文字，篩選、預覽並開啟命中位置。
- `depends`:
    - [工作台與信任](bd-tree-workbench.md): 取得檔案、選取位置、動作情境與工具窗，核對來源預覽權限。
- `tags`:

## Table of Contents

- [查詢與定位](#查詢與定位)
- [組合與資料流](#組合與資料流)

---

## 查詢與定位

- 從編輯區尋找或取代文字時，以目前文件為範圍。全域導覽可搜尋檔案、文件符號、動作和最近開啟項目。動作依目前鍵位與情境執行。
- 跨檔搜尋可在彈窗核對命中內容，也可交給 Find 工具窗瀏覽。預覽與開啟來源共用位置判定，來源變更時重新核對。跨檔取代尚未提供。Find 的重跑與前後命中巡覽只在對應情境接手。

[回到目錄](#table-of-contents)

---

## 組合與資料流

```mermaid
flowchart TB
    accTitle: 搜尋與預覽的資料流
    accDescr: 每個查詢依範圍產生動作或位置，位置經核對後預覽及開啟。
    Input["input.#lt;query#gt;"] -->|範圍| Provider["search.#lt;provider#gt;"]
    Provider -->|可用命令| Action["action.#lt;context#gt;"]
    Provider -->|命中位置| Hit["result.#lt;location#gt;"]
    Hit -->|核對內容| Preview["preview.#lt;source#gt;"]
    Hit -->|開啟| Editor["editor.#lt;file#gt;"]
```

[回到目錄](#table-of-contents)

---
