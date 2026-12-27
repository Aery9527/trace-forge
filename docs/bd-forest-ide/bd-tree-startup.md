# 工作區啟動

- `parts`:
    - [工作區啟動](../../scripts/sd-leaf-launch.md): 在獨立的原生 Emacs 工作階段開啟指定專案。
- `depends`:
    - [工作台與信任](bd-tree-workbench.md): 建立專案視窗，安裝動作和設定並恢復信任狀態。
    - [搜尋與預覽](bd-tree-search.md): 啟用尋找、全域導覽及結果工具窗。
    - [語言服務與專案匯入](bd-tree-languages.md): 指定各語言檢查腳本，接入語言服務與建置專案入口。
    - [程式碼修改](bd-tree-edits.md): 指定跨檔修改的路徑檢查程式。
    - [程式碼導覽與操作](bd-tree-insight.md): 啟用程式碼操作與導覽入口。
    - [執行與測試](bd-tree-run.md): 接入 Run 與測試功能，指定模組來源。
    - [互動終端機](bd-tree-terminal.md): 啟用終端工具窗入口。
    - [Git 版本控制](bd-tree-git.md): 指定 Git 模組與編譯快取來源，接入版本控制動作。
- `tags`:

## Table of Contents

- [從命令到工作階段](#從命令到工作階段)
- [組合與資料流](#組合與資料流)

---

## 從命令到工作階段

- 以 Windows 原生圖形程序啟動獨立的 Emacs 工作階段。啟動腳本核對專案、選用檔案及執行環境，初始化入口建立專用目錄、設定模組來源並套用偏好。
- 將已啟用的功能接到工作台。開啟指定的文件，或讓使用者從 Project 選取。安裝動作入口不代表已連線、開始建置或啟動終端。
- 初始化失敗時在視窗內顯示原因。編譯快取與原始碼的選用、部分初始化後的撤回及報告時序由 *工作區啟動* 定義。

[回到目錄](#table-of-contents)

---

## 組合與資料流

```mermaid
flowchart TB
    accTitle: 工作區啟動的資料流
    accDescr: 啟動腳本建立原生工作階段，再載入功能及顯示結果。
    Request["launch.#lt;request#gt;"] -->|參數與環境| Session["session.#lt;instance#gt;"]
    Session -->|來源與設定| Module["feature.#lt;entry#gt;"]
    Module -->|接入工作台| View["ui.#lt;workspace#gt;"]
    Session -->|初始化錯誤| Report["report.#lt;failure#gt;"]
```

[回到目錄](#table-of-contents)

---
