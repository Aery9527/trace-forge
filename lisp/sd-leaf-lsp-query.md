# 語言服務查詢

- `parts`:
- `depends`:
    - [工作台](sd-leaf-workbench.md): 核對發起查詢的文件分頁和編輯視窗。
    - [專案信任提示](sd-leaf-trust-ui.md): 核對發起查詢的信任期間。
    - [專案信任選擇](sd-leaf-trust.md): 檢查本機磁碟路徑的文字格式。
- `tags`:

## 職責與邊界

向目前分頁所屬的 Eglot 服務非同步查詢定義、用法、實作、型別宣告、快速文件、參數提示、重新命名範圍與修改建議、快速修正、整理匯入與所選建議的詳細內容、格式化修改、Java 來源目錄或類別內容。呼叫端提供取得服務的函式與結果接收者。本模組不啟動服務、不切換分頁、不顯示位置清單，也不套用任何修改。

## 資料流

```mermaid
flowchart LR
    Source[目前編輯分頁] --> Check[核對信任及標準查詢所需能力]
    Check -->|可用| Change[送出同服務待同步的修改]
    Change --> Request[依種類查詢位置、說明、編輯建議或 Java 資料]
    Request -->|仍在原情境| Result[交付結果或原因]
    Check -->|不可用| Result
    Result -->|呼叫端要求解析| Parse[檢查檔名與位置範圍]
    Parse --> Locations[有效目標與略過筆數]
    Request -->|主動取消或情境改變| Cancel[撤銷並忽略遲到回應]
    Cancel -->|仍有觀察者| Lost[下一次事件處理時通知失效]
```

## 介面與資料

- [查詢模組](traceforge-lsp-query.el) 提供 `traceforge-lsp-query-request`，依序接受查詢種類和兩個函式。種類限於 `definition`、`references`、`implementation`、`typeDefinition`、`hover`、`signatureHelp`、`prepareRename`、`quickfix` 和 `organizeImports`。原有的 `traceforge-lsp-query-definition` 以 `definition` 呼叫此介面。
- 第一個函式無參數，回傳目前文件可用的服務或原因字串。第二個接收原始結果、欄位換算函式和失敗原因。成功時原因為 nil，換算函式採用發出請求時來源文件的 `eglot-move-to-linepos-function`。失敗時前兩項為 nil，原因為文字或伺服器傳回的錯誤物件。空結果與失敗分開處理。
- 只有編輯視窗被選取時才能查詢。送出後回傳 t，之後最多交付一次。初始條件不符或送出失敗時，在回傳 nil 前交付原因。同步期間若情境失效或查詢被取代，回傳 nil，不交付結果或原因。結果接收者在來源緩衝區執行。未知種類或函式參數型別不符時直接報錯，不交付結果，也不取消既有要求。
- 標準查詢依種類檢查相應的 Eglot 能力，未提供、位置查詢已被忽略或明確回報不支援時，提示「語言服務不支援用法查詢」等對應原因。逾時與接收者失敗時也指明查詢種類。
- 快速文件、參數提示、重新命名、快速修正、整理匯入、格式化與 Java 來源目錄只接受明確要求。檢查能力時暫時從 Eglot 的忽略清單排除本次要求的那一項，保留其他限制。回傳原始回覆，不解析為位置。這不會啟用自動提示。
- `traceforge-lsp-query-class` 接受單一 `jdt://contents/` URI、目前服務查詢函式和接收者。以 `java/classFileContents` 要求類別內容，只傳入原始 URI，不套用標準位置查詢的能力判斷。沿用相同的來源、信任、取消、逾時與交付規則。位置解析本身仍只接受本機檔案。
- `prepareRename` 只在服務明示 `renameProvider.prepareProvider` 為真時要求可改名範圍。`traceforge-lsp-query-rename` 接受新名稱、目前服務查詢函式和接收者。新名稱須為非空字串，不含空白或控制字元，格式不符直接報錯，不取消既有要求。語言的命名規則另由呼叫端及服務判斷。只傳送文件、游標位置和去除文字屬性的新名稱 `newName`。
- `quickfix` 在同步後傳送文件及有效選區，沒有選區時起訖皆為游標。只要求 `context.only` 的 `quickfix` 類別，`triggerKind` 為 1。用 Eglot 的 `eglot--flymake-sniff-diagnostics` 取得目前文件在選區內相交或游標處的診斷，原樣傳送其中的 `eglot-lsp-diag`。無選區且游標處沒有合格診斷時，若非行首，再查前一個字元以包含緊接診斷終點的情況。要求範圍仍在游標處。沒有診斷就傳空陣列。只接受 Eglot 後端且版本相符或未附版本的診斷。Flymake 的資料沒有連線識別，無法獨立證明診斷來自哪一次連線。
- `organizeImports` 在同步後要求整理全文。即使有選區或暫時縮限，也從文件起點算到真正的檔尾，包含末尾換行。空文件的起訖均為第 0 行第 0 欄。保留原縮限、游標與選區。`context.only` 只含 `source.organizeImports`，`triggerKind` 為 1，`diagnostics` 固定為空陣列。即使服務列出支援的類別，也只依 `codeActionProvider` 能力決定是否查詢。回覆原樣交付，需要時由呼叫端要求解析。
- `traceforge-lsp-query-line-errors` 供第一次快速修正回覆後呼叫。若有有效選區，或依同樣的游標與左鄰規則取得的診斷中已有錯誤，回傳 nil。警告不阻擋補查。只將嚴重度為 1 或未附嚴重度的診斷當作錯誤。
- 搜尋本行至行尾的有效 Eglot 診斷。空白末行的零長度診斷可能由 Flymake 標在前一行，因此末行從前一行開始搜尋。以整份文件的行號判斷，僅保留原始範圍起點在本行的錯誤。範圍須符合位置解析的行欄界限與順序，允許零長度及跨行。依原始起始欄排序，相同診斷只取一次，回傳最多三筆原始診斷組成的清單。
- `traceforge-lsp-query-fix-error` 接受上述一筆診斷、目前服務查詢函式和接收者。沿用 `quickfix`，以診斷的原始範圍與僅含該筆診斷的陣列補查，不移動游標。診斷不是錯誤或範圍無效時直接報錯，不取消已有要求。補查不重新列舉診斷，由呼叫端在每次補查前後核對首次查詢的文件快照。
- `traceforge-lsp-query-can-resolve-p` 在已核對的來源分頁檢查服務是否明示 `codeActionProvider.resolveProvider` 為真。只有此時才能以 `traceforge-lsp-query-resolve-action` 送出所選項目、目前服務查詢函式和接收者。要求參數就是解碼後的原項目，須為非空屬性清單，否則直接報錯，不取消既有要求。查詢與解析均不執行回傳命令。呼叫端負責篩選建議、驗證解析結果和修改內容。
- `traceforge-lsp-query-format` 接受縮排選項、目前服務查詢函式和接收者。縮排選項只含 `tabSize`（1 至 2147483647 的整數）與 `insertSpaces`（t 或 `:json-false`），各一項。未提供、重複、額外或格式錯誤的欄位在開始前直接拒絕，不取代原查詢。由呼叫端依語言決定縮排，不指定檔尾換行選項。
- 無有效選區時要求全檔格式化。有有效選區時只要求選段格式化，不支援時提示原因，不改查全檔。同步後以 Eglot 的文件識別與選項組成要求。選段另以 `eglot-region-range` 按協商的編碼換算由小至大的範圍。起點不變，終點恰在行首時退到前一行行尾，不讓服務改到下一行的縮排。只有一個換行的選區不送出要求，向接收者提示原因。保留原選區與游標。
- 快速修正、補查、整理匯入、解析與格式化在同步與交付前及命令後另核對來源的有效選區。選區改變、出現或消失皆失效。由呼叫端核對兩次要求之間的來源和選區。
- `traceforge-lsp-query-java-roots` 接受目前服務查詢函式和接收者。限 `java-mode` 且服務的 `executeCommandProvider.commands` 含 `java.project.getSettings`。只以 `workspace/executeCommand` 要求該命令，參數固定為目前文件的 URI 和只含 `org.eclipse.jdt.ls.core.sourcePaths` 的陣列。不接受外部指定的命令或設定鍵。
- 這些要求共用相同的信任、同步、撤銷及交付規則。查詢模組不管理原地輸入。呼叫端若曾暫改文件，必須先還原原文、修改狀態和游標，再要求改名建議。
- 除快速修正與整理匯入外，標準查詢均傳送文件和游標位置。只有用法查詢附加 `context.includeDeclaration`，不修改原始位置參數。預設為 `false`，要求排除宣告。Python 使用 `true`，因為實測 basedpyright 1.40.3 在 `false` 時會漏掉游標所在的呼叫。

| 種類 | 顯示名稱 | 能力 | 要求 |
| --- | --- | --- | --- |
| `definition` | 定義 | `definitionProvider` | `textDocument/definition` |
| `references` | 用法 | `referencesProvider` | `textDocument/references` |
| `implementation` | 實作 | `implementationProvider` | `textDocument/implementation` |
| `typeDefinition` | 型別宣告 | `typeDefinitionProvider` | `textDocument/typeDefinition` |
| `hover` | 快速文件 | `hoverProvider` | `textDocument/hover` |
| `signatureHelp` | 參數提示 | `signatureHelpProvider` | `textDocument/signatureHelp` |
| `prepareRename` | 重新命名範圍 | `renameProvider.prepareProvider` | `textDocument/prepareRename` |
| `quickfix` | 快速修正 | `codeActionProvider` | `textDocument/codeAction` |
| `organizeImports` | 整理匯入 | `codeActionProvider` | `textDocument/codeAction` |
| `formatting`（專用介面） | 全檔格式化 | `documentFormattingProvider` | `textDocument/formatting` |
| `rangeFormatting`（專用介面） | 選取範圍格式化 | `documentRangeFormattingProvider` | `textDocument/rangeFormatting` |
| `resolveAction`（專用介面） | 解析修正 | `codeActionProvider.resolveProvider` | `codeAction/resolve` |
| `rename`（專用介面） | 重新命名 | `renameProvider` | `textDocument/rename` |

- 同一工作台的所有種類一次只保留一項查詢。新要求取代前一項。`traceforge-lsp-query-cancel` 撤銷現有要求時回傳 t，沒有要求時回傳 nil。取消後不通知結果接收者。`traceforge-lsp-query-active-p` 在仍有待交付的查詢時回傳 t，其他時間回傳 nil。
- 多步驟操作可在成功送出後立刻呼叫 `traceforge-lsp-query-watch`，提供原本的結果接收者和無參數的失效通知函式。兩者都必須是函式。接收者必須是同一個物件，不能另外包裝。只有查詢仍在等候交付且未被觀察時才登記，成功回傳專用的無參數取消函式，其他情形回傳 nil。呼叫端若無法登記且未收到回覆，須立即結束等待。
- 查詢被全域取消、取代或因情境失效而無法交付時，在下一次事件處理時通知觀察者一次。正常結果、失敗原因與逾時原因若已交付，均不另行通知。通知發生錯誤或中止時只顯示訊息，不影響其他查詢。
- 專用取消函式只撤銷原查詢。若仍在等候就取消並回傳 t，否則回傳 nil。無論查詢是否已結束，一律停止本次觀察，已排程但尚未執行的失效通知也不再交付。
- 等待期間在 `post-command-hook` 執行時與交付前核對工作台、信任期間、編輯視窗、文件、檔名、主模式、內容修改次數、游標位置和服務。情境不符時捨棄回應。這是工作台避免過期跳轉的保護措施。非命令造成的變化可能到下一次操作、回應或逾時才被發現。

- `traceforge-lsp-query-locations` 接受原始結果與欄位換算函式，回傳 `(目標清單 . 略過筆數)`。支援單筆、向量及空值。保留有效項目的次序與重複項目。空結果回傳空清單和零。非空結果全部無效時，錯誤只說明位置無效與筆數。
- `traceforge-location` 保留本機檔名、起點、終點及換算函式。起訖皆為從零開始的 `(行 . 欄)`，各欄位限 0 到 2,147,483,647 的整數。終點可與起點相同。[LocationLink](https://raw.githubusercontent.com/microsoft/language-server-protocol/gh-pages/_specifications/lsp/3.17/types/locationLink.md) 採用 `targetSelectionRange`。本模組容許缺少 `targetRange`，不檢查兩者包含關係。一般位置使用 `range`。
- 同一次解析保留前一筆有效位置的 URI 和檔名。URI 完全相同時共用已解碼的檔名字串，仍分別核對範圍。略過的項目不更新這筆紀錄。檔名字串不可就地修改。下一次解析重新解碼。
- 只接受無主機名稱的 `file:///` 磁碟路徑，磁碟冒號也可寫為 `%3A`。按 UTF-8 解碼一次，拒絕反斜線、編碼後的斜線、查詢字串、片段、錯誤編碼與不合法的 Windows 路徑區段。只檢查字串，不查詢磁碟、裝置名稱、映射、連結或檔案內容。實際開啟才依[協商的欄位編碼](https://raw.githubusercontent.com/microsoft/language-server-protocol/gh-pages/_specifications/lsp/3.17/types/position.md)定位。

## 限制與錯誤

- 只使用已接管的文件。查詢前以 Eglot 的 `eglot--managed-buffers`、`eglot--signal-textDocument/didChange` 同步編輯，以 `eglot--TextDocumentPositionParams` 取得位置。快速修正、整理匯入與格式化使用 `eglot--TextDocumentIdentifier` 取得文件識別，以 `eglot-region-range` 換算所需範圍。快速修正另用 `eglot--flymake-sniff-diagnostics` 及 Flymake 診斷資料中的關聯清單，依賴 `eglot-lsp-diag` 對應原始診斷、`eglot--doc-version` 對應文件版本及 Eglot 對 `eglot--docver` 的比對。更換 Emacs 時須重驗這些內部介面與資料格式。
- 以 `jsonrpc-async-request` 送出請求，逾時上限為 30 秒。取消時嘗試通知仍在運行的伺服器。對方仍可能回覆，底層 JSON-RPC 會保留回應處理函式到回覆或逾時。
- 在交付前結束本次查詢。攔截接收者的錯誤與中止，避免中斷 JSON-RPC 對其他要求的處理。
