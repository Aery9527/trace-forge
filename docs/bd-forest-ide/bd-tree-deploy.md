# 部署

- `parts`:
    - [部署作業](../../lisp/sd-leaf-deploy.md): 核對部署內容與許可，執行一次作業並呈現可確認的結果。
- `depends`:
    - [工作台與信任](bd-tree-workbench.md): 取得工作階段、專案範圍與確認介面。
    - [本機程序與主控台](bd-tree-process.md): 啟動核准的本機部署工具並交回輸出和終止原因。
- `tags`:

## Table of Contents

- [從產物到目標環境](#從產物到目標環境)
- [組合與資料流](#組合與資料流)

---

## 從產物到目標環境

本主題尚未實作。預計由使用者選取已建置的本機產物及部署目標。產物可由專案外部的建置流程提供，無須為部署重跑本機應用程式。

- 在受信任專案中先呈現這次要送出的內容和目標，取得本次許可後才執行。更換目標或產物須重新確認。
- 報告須區分本機工具的執行結果和外部環境的實際狀態。例如傳送後連線中斷時，應提示先核對目標，避免重複送出。
- 各產品的部署方式、工具與回報能力須逐一比對。驗收使用隔離目標，涵蓋取消、明確拒絕、確認成功與結果不明。

[回到目錄](#table-of-contents)

---

## 組合與資料流

以下虛線表示規劃中的資料流。

```mermaid
flowchart TB
    accTitle: 部署授權與回報
    accDescr: 使用者選取建置產物與目標，確認後交給本機工具。工作區收到工具結果和可核實的外部狀態。
    Build["build.#lt;artifact#gt;"] -.->|手動選取| Request["deploy.#lt;request#gt;"]
    Session["ui.#lt;workspace#gt;"] -.->|專案與目標| Request
    Request -.->|確認本次內容| Permit["policy.#lt;deployment#gt;"]
    Permit -.->|核准| Tool["process.#lt;client#gt;"]
    Tool -.->|傳送| Target["remote.#lt;target#gt;"]
    Target -.->|可取得的回覆| Tool
    Tool -.->|輸出與終止原因| Result["deploy.#lt;result#gt;"]
    Result -.->|核對工作階段並回報| Session
```

[回到目錄](#table-of-contents)

---
