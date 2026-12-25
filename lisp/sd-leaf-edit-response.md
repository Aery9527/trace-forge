# 編輯回應驗證

- `parts`:
- `depends`:
    - [語言服務查詢](sd-leaf-lsp-query.md): 解析本機檔案 URI 和行欄範圍，保留協商的欄位換算函式。
    - [整批編輯](sd-leaf-edit-batch.md): 使用按文件分組的編輯輸入格式。
- `tags`:

## 職責與邊界

將語言服務回覆轉成目標清單，再依同一輪的分頁快照換算編輯範圍。只處理記憶體內的資料，不開檔、不啟動或查詢服務、不修改文件。呼叫端負責核對信任、路徑、服務歸屬、文件數量與查詢輪次。

## 資料流

```mermaid
flowchart LR
    Reply[文字修改回覆] --> Shape[核對格式與操作]
    Shape --> Decode[語言服務查詢]
    Decode --> Files[依序列出目標]
    Tabs[已接管的分頁] --> Snapshot[記錄檔名、版本與文字序號]
    Files --> Match[逐檔核對快照與現況]
    Snapshot --> Match
    Match --> Range[按來源編碼換算全文行欄並反算]
    Range --> Batch[整批編輯的文件清單]
    Shape -->|不支援的操作| Refuse[拒絕整份回覆]
    Decode -->|略過任何一筆| Refuse
    Match -->|失效或不明| Refuse
    Range -->|不精確| Refuse
```

## 介面與資料

- [回應驗證模組](traceforge-edit-response.el) (planned) 提供 `traceforge-edit-response-snapshot`，接收一個分頁。呼叫端在每輪查詢成功送出後、接收結果前，為已接管的分頁記錄緩衝區、完整檔名、文字修改序號及 Eglot 文件版本。版本變數未繫結或值為 nil 時記為 nil。Emacs 31.1 的 Eglot 以 -1 表示尚未開啟或已關閉文件，遇到負數版本時拒絕建立快照。
- `traceforge-edit-response-parse` 接受原始回覆、來源文件 URI 和查詢交付的欄位移動函式。回傳依原順序排列的修改文件清單。以 `traceforge-edit-response-files` 取得其中的完整檔名。沒有修改時回傳空清單。
- 接受 `WorkspaceEdit` 的 `changes` 或 `documentChanges`。前者是 URI 對修改向量的對照，後者是帶有 `textDocument` 和 `edits` 的文件修改向量。兩者不可同時有內容。最外層也可直接提供來源文件的 `TextEdit` 向量。只接受 `range` 與字串 `newText`。保留同一文件內修改的輸入順序。
- 空回覆或空物件代表沒有修改。`changes`、`documentChanges` 與 `changeAnnotations` 的 nil 值視為沒有內容。拒絕非空註解、附帶命令、未知欄位、遺漏必要欄位、可見的重複鍵或錯誤型別。建立、改名、搬移及刪除檔案須另行指出目前只支援文字修改，不能只取回覆中的文字部分。
- 依*語言服務查詢*的本機檔名與範圍規則解析，任何一筆不合格即拒絕。檔名解碼後忽略大小寫比對，每份文件限出現一次。修改向量為空時仍須核對文件識別和重複項目，但不列為目標。移除新文字的屬性，將 CRLF 換為 LF，拒絕單獨的 CR 和 NUL。
- `traceforge-edit-response-documents` 接受解析後的清單與本輪快照清單。各目標須對應唯一快照。忽略無關快照。緩衝區須仍存活，完整檔名、文字修改序號和文件版本須與快照相同。回覆的版本可缺省或為 nil。提供整數時須在 0 至 2,147,483,647 之間且等於快照版本。
- 暫時使用全文，忽略文字欄位對移動的限制，換算後還原游標與顯示範圍。目標欄位移動函式須與來源一致。用目標的計數函式反算，拒絕不存在的行、行尾外或字元中間的欄位。最後一個換行之後的空行接受第零欄。允許跨行與零長插入。若目標全文含單獨的 CR，拒絕整份回覆。原文中的 CRLF 保留，但位置不可落在兩者之間。
- 輸出*整批編輯*所需的 `traceforge-batch-document` 清單，使用快照的檔名與序號。每筆包含全文字元起訖、原文與新文字。重疊、可寫性、磁碟狀態與實際套用由*整批編輯*核對。

## 限制與失敗

- 失敗以 `user-error` 說明原因，已知目標時指出檔名。任何一筆失敗都不回傳部分結果。
- 若分頁內混用 LF 和 CRLF，新文字一律採用 LF，被取代的 CRLF 不會自動保留。一般由 Emacs 讀入時已轉為 LF 的文件仍依原檔案編碼儲存。
- 只能檢查 JSON 解碼後保留的資訊。若重複鍵在上游已合併就無法辨識。文件版本使用 Eglot 的內部變數 `eglot--docver`，更換 Emacs 時須重驗。
