# 工作台與信任

- `parts`:
    - [工作台](../../lisp/sd-leaf-workbench.md): 組合專案樹、工具列、工具視窗、編輯分頁與狀態列。
    - [動作與快捷鍵](../../lisp/sd-leaf-actions.md): 依操作情境提供鍵盤、滑鼠、選單和搜尋共用的動作。
    - [連按 Shift](../../native/sd-leaf-shift.md): 將主視窗的兩次 Shift 按放交給目前的鍵位表。
    - [文字編輯](../../lisp/sd-leaf-editing.md): 提供剪貼、選取、復原、行操作與儲存。
    - [外觀](../../lisp/sd-leaf-appearance.md): 分開管理介面主題、編輯器配色與字型。
    - [設定](../../lisp/sd-leaf-settings.md): 讓使用者搜尋、調整、套用和復原個人設定。
    - [擴充套件](../../lisp/sd-leaf-plugins.md): 管理本機 Emacs 模組及套件的啟用與停用。
    - [共用彈窗](../../lisp/sd-leaf-popup.md): 管理暫時子視窗、位置、焦點與背景動作攔截。
    - [專案信任選擇](../../lisp/sd-leaf-trust.md): 記錄本機目錄的信任或安全預覽選擇，依目錄層級查詢。
    - [專案信任提示](../../lisp/sd-leaf-trust-ui.md): 顯示安全模式，確認目前專案的信任選擇。
    - [語言工作區檢查](../../lisp/sd-leaf-workspace.md): 核對信任範圍、Windows 路徑和各語言的工作區查詢結果。
    - [整批編輯](../../lisp/sd-leaf-edit-batch.md): 核對各分頁原文，預覽單檔修改，整批套用或撤回文字修改。
    - [資料庫](../../lisp/sd-leaf-database.md) (planned): 提供資料來源、結構樹、SQL 主控台、結果表格與交易操作。
    - [技術文件](../../lisp/sd-leaf-preview.md) (planned): 提供 Markdown 與離線 Mermaid 預覽。
- `depends`:
- `tags`:

## Table of Contents

- [操作與信任](#操作與信任)
- [組合與資料流](#組合與資料流)

---

## 操作與信任

- 專案樹、編輯分頁與工具窗共用焦點和動作情境。切換分頁時讓選取、導覽與編輯回到對應文件。使用者可從設定調整鍵位和外觀，外掛可擴充動作。
- 工作區檢查取得專案根和本次信任識別子。安全預覽與已信任目錄的範圍分開判定。改變選擇時通知使用該工作階段的功能。
- 一般編輯與整批文字修改共用復原入口。遇到後續修改、文件關閉或紀錄失效時提示受阻原因，不跳過該文件重播其他部分。
- 資料庫操作與技術文件預覽仍在規劃中。

[回到目錄](#table-of-contents)

---

## 組合與資料流

```mermaid
flowchart TB
    accTitle: 工作台與信任的資料流
    accDescr: 工作台依焦點分派操作，依偏好呈現，並提供工作區信任判定。
    Profile["profile.#lt;preference#gt;"] -->|鍵位與外觀| Surface["ui.#lt;surface#gt;"]
    Surface -->|焦點和選取| Action["action.#lt;context#gt;"]
    Action -->|套用或復原| Edit["edit.#lt;group#gt;"]
    Surface -->|專案根| Scope["workspace.#lt;scope#gt;"]
    Policy["trust.#lt;session#gt;"] -->|有效範圍| Scope
```

[回到目錄](#table-of-contents)

---
