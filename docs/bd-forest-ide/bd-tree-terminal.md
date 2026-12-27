# 互動終端機

- `parts`:
    - [終端畫面套件安裝](../../scripts/sd-leaf-eat-install.md): 在工作台外安裝指定版本的 eat。
    - [終端工作階段](../../lisp/sd-leaf-terminal-session.md): 將本機連線的輸出呈現在終端畫面，轉送輸入與尺寸。
    - [終端操作介面](../../lisp/sd-leaf-terminal-view.md): 管理單一終端的按鍵、標題、顯示尺寸與關閉確認。
    - [終端機工具窗](../../lisp/sd-leaf-terminal.md): 在受信任專案手動開啟互動式終端，切換工具窗並管理工作階段的存續。
    - [本機終端連線](../../native/sd-leaf-conpty.md): 連接 Windows 虛擬主控台與 PowerShell，轉送輸入、輸出及尺寸變更。
- `depends`:
    - [工作台與信任](bd-tree-workbench.md): 取得專案根、信任與動作，管理底部工具窗和焦點。
- `tags`:

## Table of Contents

- [互動工作階段](#互動工作階段)
- [組合與資料流](#組合與資料流)

---

## 互動工作階段

- 在受信任專案啟動終端時，由工作階段連接 Windows ConPTY，將輸入、畫面輸出與尺寸變化交給單一終端畫面。目前不支援多分頁。
- 收合工具窗與結束工作階段分開處理。撤銷信任或停用時清理連線。終端畫面使用獨立安裝的套件，程序輸出不交給測試結果解析器。

[回到目錄](#table-of-contents)

---

## 組合與資料流

```mermaid
flowchart TB
    accTitle: 互動終端機的資料流
    accDescr: 終端分頁傳遞按鍵及尺寸，工作階段將終端輸出送回畫面。
    View["terminal.#lt;view#gt;"] -->|輸入與尺寸| Session["terminal.#lt;session#gt;"]
    Session -->|連線| Host["pty.#lt;host#gt;"]
    Host -->|輸出| Session
    Session -->|更新畫面| View
```

[回到目錄](#table-of-contents)

---
