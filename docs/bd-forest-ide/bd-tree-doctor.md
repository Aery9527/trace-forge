# 環境診斷

- `parts`:
    - [安裝檢查](../../scripts/sd-leaf-doctor-check.md): 核對本機依賴與語言伺服器，提供命令列報告及可供編輯器讀取的結果。
    - [編輯器診斷](../../lisp/sd-leaf-doctor.md): 整合安裝檢查與目前文件的語言服務狀態，提示下一步。
- `depends`:
    - [語言服務與專案匯入](bd-tree-languages.md): 讀取現有連線、工作區和失敗資訊。
    - [工作台與信任](bd-tree-workbench.md): 識別診斷所屬的分頁、專案及信任範圍。
- `tags`:

## Table of Contents

- [診斷範圍](#診斷範圍)
- [組合與資料流](#組合與資料流)

---

## 診斷範圍

本主題尚未實作。兩個入口預計共用 *安裝檢查*，讓使用者能判斷該補裝工具、檢查連線，或排查工作區初始化。

- 在 Windows 命令列執行 `scripts/doctor.ps1`，即使編輯器無法啟動，也能查看本機依賴。沒有編輯器現場資訊時，連線和工作區列為未檢查。
- 在 Emacs 執行 `M-x traceforge-doctor`，由 *編輯器診斷* 補充目前文件的狀態。未授予信任時不啟動語言伺服器，未觀察到失敗時不推定原因。
- 例如 Python 語言伺服器未安裝時，報告應指出缺少的工具及安裝方式。已安裝但工作區初始化失敗時，應保留該階段的證據。

[回到目錄](#table-of-contents)

---

## 組合與資料流

以下虛線表示規劃中的資料流。

```mermaid
flowchart TB
    accTitle: 環境診斷的兩個入口
    accDescr: 命令列僅回報安裝檢查，編輯器另核對工作區與現有連線。
    CLI["cli.#lt;check#gt;"] -.->|檢查安裝| Check["check.#lt;dependency#gt;"]
    Check -.->|安裝結果| CLI
    Editor["ui.#lt;diagnosis#gt;"] -.->|相同檢查| Check
    Check -.->|安裝結果| Editor
    Context["session.#lt;project#gt;"] -.->|文件與信任| Editor
    State["service.#lt;status#gt;"] -.->|連線與工作區| Editor
```

[回到目錄](#table-of-contents)

---
