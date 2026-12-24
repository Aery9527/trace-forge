# 程式開發

- `parts`:
- `depends`:
    - [動作與快捷鍵](sd-leaf-actions.md): 註冊基本補全、位置查詢、錯誤導覽、返回與前進動作，套用目前的鍵位方案。
    - [工作台](sd-leaf-workbench.md): 取得中央編輯區，通知定位並接收停用通知。
    - [語言服務自動啟動](sd-leaf-lsp.md): 查詢目前分頁的服務或未就緒原因。
    - [程式碼補全](sd-leaf-completion.md): 在可用分頁啟動基本補全，停用時收回功能。
    - [語言服務查詢](sd-leaf-lsp-query.md): 非同步查詢位置、判斷等待狀態與取消要求。
    - [位置清單](sd-leaf-locations.md): 整理候選位置、顯示摘要與交付選取結果。
    - [專案用法](sd-leaf-usages.md): 分批整理原始用法回覆與交付結果。
    - [Find 工具窗](sd-leaf-find-window.md): 核對可用狀態、停止外部查詢並接收工具關閉與工作替換通知。
    - [專案信任提示](sd-leaf-trust-ui.md): 信任期間改變時撤銷用法查詢與結果。
    - [Problems 工具窗](sd-leaf-problems.md): 切換目前編輯分頁的問題清單，停用時移除內容。
    - [文件跳轉](sd-leaf-navigation.md): 開啟指定位置與管理前後位置紀錄。
- `tags`:

## 職責與邊界

[程式開發模組](traceforge-code.el) 提供基本補全、宣告、用法、實作、型別宣告、錯誤導覽、返回與前進入口。沿用目前分頁的語言服務，查詢命令不啟動服務。目前支援 Go 與 Python。啟動時在還原個人鍵位之前啟用本模組。

## 資料流

```mermaid
flowchart LR
    Input[選單、動作搜尋與快捷鍵] --> Action[動作表]
    Type[輸入點號或識別字] -->|受管的來源編輯區| Auto[等候輸入停頓]
    Auto -->|狀態未變| Complete
    Auto -->|下一個命令或停用| Cancel[取消排程]
    Action -->|基本補全| Complete[核對服務後交給補全模組]
    Action -->|返回與前進| History[導覽紀錄]
    Action -->|Problems| Problems[交付檢查狀態函式並切換清單]
    Action -->|錯誤導覽| Local[目前文件的 Flymake 診斷]
    Local -->|尚未啟用或沒有回報| Message
    Local -->|切換錯誤位置| Move[移至同級的前後一處]
    Move -->|位置改變| History
    Move --> Explain[顯示說明]
    Local -->|查看游標處| Explain
    Action -->|查詢位置| Source[游標或點擊處]
    Source --> Request[要求語言服務查詢]
    Request -->|Find Usages| Usages[分批整理並顯示在工具窗]
    Request -->|其他有效回覆| Parse[整理候選位置]
    Request -->|失敗| Message[顯示原因]
    Request -->|取消或失效| Drop[不交付]
    Parse -->|無候選| Tip[游標上方提示]
    Parse -->|完整且唯一的宣告在游標處| Refs[改查用法]
    Refs --> Request
    Parse -->|其他完整且唯一的結果| Jump[開啟目標位置]
    Parse -->|多筆或不完整且有候選| List[位置清單]
    List -->|確認選取| Jump
    Jump --> History
```

## 操作

- `traceforge-code-mode` 為全域模式。重複啟用不重複註冊。註冊失敗時只撤回本次已註冊的動作。啟用時若尚未啟用導覽模式，則一併啟用。停用或工作台關閉時取消查詢、關閉位置清單、隱藏提示、移除自己的快捷鍵與動作。由本模式啟用的導覽模式也會停用。
- 啟用時登記左下 Problems 入口與全域動作 `ActivateProblemsViewToolWindow`，預設 Alt+6。首次執行才從指定目錄載入清單模組。與錯誤導覽共用檢查狀態，啟用 Flymake 時才判斷後端已回報或等待中。其餘情況回傳服務不可用的原因或檢查狀態說明，不會啟動連線或交付服務物件。停用時移除入口及已載入的清單。
- `CodeCompletion` 只適用於編輯區，預設 Ctrl+Space，IDEA 與 GoLand 個人方案為 Alt+,。沿用目前分頁的服務。不可用時提示原因，可用時才從指定目錄載入補全模組。
- 受管的 Go 或 Python 編輯分頁直接鍵入英文字母、數字、底線或點號後，等候 120 毫秒。註解、字串和數字開頭的詞不排程。下一個命令或停用模式時撤銷。只有原視窗仍有焦點且分頁、版本、游標、信任、服務未變，才載入補全模組並要求自動展開。貼上、復原、搜尋欄與 minibuffer 不發起要求。為避免中文輸入法組字觸發，自動入口不處理非 ASCII 文字。非 ASCII 識別字可用手動補全。
- `GotoDeclaration` 執行 `traceforge-code-declaration`，編輯區預設 Ctrl+B、Ctrl+Click 或 Middle-Click。
- `FindUsages` 預設 Alt+F7。由 `traceforge-code-find-usages` 查詢專案用法，送出與 Show Usages 相同的要求，收到回覆後交給專案用法模組。
- `ShowUsages` 預設 Ctrl+Alt+F7。`GotoImplementation` 預設 Ctrl+Alt+B 或 Ctrl+Alt+Click。`GotoTypeDeclaration` 預設 Ctrl+Shift+B 或 Ctrl+Shift+Click。
- 各種位置查詢都使用編輯區情境。鍵盤、動作搜尋與主選單使用目前游標。直接點擊只接受中央正文，放開時先聚焦並移動到點擊處，再送出查詢。返回時回到點擊處。忽略拖曳與連點的後續點擊。正文中鍵取代貼上。
- `Back` 預設 Ctrl+Alt+Left 或 Button 4 Click，`Forward` 預設 Ctrl+Alt+Right 或 Button 5 Click。兩者皆為全域動作，沒有紀錄時無動作。
- 等待時在中央編輯區按 Esc 只取消查詢。若檔內尋找仍開啟，再按一次才關閉。尋找欄與其他視窗的 Esc 維持原行為。

## 錯誤導覽

- 編輯區的 `GotoNextError` 預設 F2，`GotoPreviousError` 預設 Shift+F2，`ShowErrorDescription` 預設 Ctrl+F1。可用動作搜尋和鍵位設定。前兩者也可從 Navigate 進入，說明可從 View → Error Description 進入。
- 直接使用 Flymake 已回報的診斷，不啟動檢查或語言服務。未啟用 Flymake 時顯示語言服務的不可用原因，若服務可用則提示未啟用錯誤檢查。檢查重新開始或後端停用時，仍可查看現有診斷。
- 找不到目標時，只採信目前登記、執行中且已回報的後端。這時巡覽顯示 `No errors found in this file`，原地查看則顯示「游標位置沒有問題」。若只有尚未回報的可用後端，顯示 `Error analysis is in progress`。其餘情況顯示服務不可用的原因，沒有原因時顯示「沒有可用的錯誤檢查結果」。後端回報不代表伺服器已完成最新一輪分析。
- 只巡覽目前文件可存取範圍內最高等級的問題。優先順序為錯誤、警告、提示。依起點前後移動，到邊界時環繞。問題範圍跨過縮限起點時，以縮限起點為可抵達的位置。例如第 2 行警告，第 4、8 行錯誤，從文件開頭依序按三次 F2、一次 Shift+F2，會到第 4、8、4、8 行。兩處錯誤都清除後才跳至第 2 行。
- 到達時顯示說明。位置改變才取消選取並記錄導覽歷史。Ctrl+F1 顯示游標所在問題的說明，包含範圍終點，不移動游標或取消選取。重疊診斷按嚴重程度排列，相同訊息只顯示一次。只取訊息本文，每行約 100 欄，最多 10 行，省略處標記為 `…`。
- 說明優先放在游標上方，空間不足時改放下方，最多保留 30 秒，下一個命令前隱藏。無法定位或顯示時改用訊息區。
- 環繞、同級排序、導覽歷史及提示行為尚未與各產品實機比對。尚無按位置巡覽設定、Alt+Enter 修正與右上角問題統計。

## Find Usages

- 等待期間只有語言服務查詢。查詢失敗、逾時、移動游標或取消時不影響文字搜尋。收到有效回覆後才由外部工作取代文字工作和待開啟結果。關閉工具或以其他查詢替換工作時也撤回尚在等待的 Find Usages。
- 收到回覆後允許繼續編輯和移動游標，顯示時依工具窗規則保留焦點。重新發起 Find Usages、啟動文字搜尋、關閉工具或停用都會取消分批工作。其他位置查詢不會停止分批工作。在編輯區按 Esc 同時取消尚未完成的位置查詢和分批工作。信任期間改變或停用時另清除工具窗的外部結果。
- 首次查詢只要有一筆可用位置就建立結果樹。零筆、錯誤及截斷按專案用法和工具窗規則處理。Rerun 或 Ctrl+F5 追蹤原符號的標記。只有原分頁仍在、檔名不變且標記處符號名稱相同時，才切回原頁並移動游標重送查詢。否則保留焦點與游標並提示。無法取得名稱則停用重查。
- 查詢點若在符號尾端，標記留在後續插入的文字之前，例如加上 `(x)` 後仍在原符號尾端重查。其他位置的標記跟著原字元移動。重查定位後以 `traceforge-workbench-move-hook` 通知導覽模組。即使後續查詢失敗也記錄實際位移，未移動則不新增紀錄。
- 單筆仍顯示結果樹及重查時切回原頁的行為尚待比對。

## 浮動位置清單的回覆與限制

- 原始回覆向量多於一筆時，處理該回覆期間暫時將記憶體回收門檻提高至至少 8 MiB。離開回覆處理時還原，後續在清單按 Enter 不沿用這項調整。
- 僅用法查詢依工作台根目錄過濾。位置清單模組限制處理筆數、略過無效位置、依範圍去重。全部無效時顯示解析錯誤。
- 經截斷或含無效位置的回覆視為不完整。保留零筆時顯示 `Results are incomplete`，其餘顯示清單並說明限制。不會自動跳轉或改查用法。
- 完整回覆沒有目標時，宣告及型別宣告顯示 `Cannot find declaration to go to`，實作顯示 `No implementations found`，用法顯示 `No usages found in Project Files`。
- 完整且唯一的定義與目前檔案路徑相同（忽略大小寫），且起點、終點與游標在同一行時，依查詢時的欄位編碼換算。游標落在起點到終點之間（含兩端）視為宣告本身，原地改查用法。Python 只在這次改查時排除游標所在的宣告，再依剩餘位置數決定跳轉或顯示清單。直接查用法和在 Find 查詢時保留服務回傳的宣告。其餘完整且唯一的位置依起點直接跳轉，若為用法，跳轉後提示 `It's the only usage in Project Files`。
- 多筆候選顯示清單。清單關閉後如信任期間與專案仍相同，依選定位置跳轉。選到自身不再發起查詢。取消不新增歷史。
- 宣告清單標題為 `Choose Declaration`，型別宣告為 `Choose Type Declaration`。實作為 `Choose Implementation of Reader (2 found)`，用法為 `Square    2 usages    Project Files`。符號依查詢處的文字取得，沒有符號時實作略去 `of Reader`，用法以 `Usages` 代替名稱。結果不完整時兩者改列保留筆數，例如 `2 shown`。
- 位置查詢的浮動提示最多顯示五秒，下一個命令前隱藏。座標取自正文邊界與游標相對位置。無法定位或顯示時改用訊息區。
- 訊息區顯示服務與定位失敗原因。服務回傳的文字或錯誤物件中的訊息依原文顯示，沒有可用原因則提示查詢失敗。
- 尚未提供懸停底線或 Find Options。用法清單省略符號種類與套件路徑。型別宣告提示和清單、實作清單及 gopls 雙向實作結果與 GoLand 的差異待比對。組合點擊、中鍵、側鍵與不同顯示縮放比例尚待實機驗收。
