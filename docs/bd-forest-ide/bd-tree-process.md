# 本機程序與主控台

- `parts`:
    - [執行主控台](../../lisp/sd-leaf-run-console.md): 顯示輸出、接受輸入並管理執行器。
    - [本機程式執行器](../../native/sd-leaf-runner.md): 啟動採用一般管線的程式並管理其程序樹。
- `depends`:
- `tags`:

## Table of Contents

- [程序邊界](#程序邊界)
- [組合與資料流](#組合與資料流)

---

## 程序邊界

- 呼叫端核准作業後交付程式、工作目錄、引數與環境。執行器透過管線交換輸入、輸出與程序結果，主控台將回報交還發起者。
- 例如測試程式輸出部分結果後被停止，呼叫端必須能區分已收到的輸出和最後的結束原因。主控台不解讀語言或版本控制事件，也不模擬互動終端。

[回到目錄](#table-of-contents)

---

## 組合與資料流

```mermaid
flowchart TB
    accTitle: 本機程序與主控台的資料流
    accDescr: 程序要求與標準輸入向下傳遞，輸出與結束回報分開交付。
    Console["console.#lt;session#gt;"] -->|啟動要求與輸入| Runner["runner.#lt;process#gt;"]
    Runner -->|建立與停止| Job["job.#lt;program#gt;"]
    Job -->|輸出與結束碼| Runner
    Runner -->|位元組與結果| Console
```

[回到目錄](#table-of-contents)

---
