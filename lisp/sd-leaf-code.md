# 程式開發

- `parts`:
- `depends`:
    - [動作與快捷鍵](sd-leaf-actions.md): 註冊位置查詢、返回與前進動作，套用目前的鍵位方案。
    - [工作台](sd-leaf-workbench.md): 取得中央編輯區，接收停用通知。
    - [語言服務自動啟動](sd-leaf-lsp.md): 查詢目前分頁的服務或未就緒原因。
    - [語言服務查詢](sd-leaf-lsp-query.md): 非同步查詢位置、判斷等待狀態與取消要求。
    - [位置清單](sd-leaf-locations.md): 整理候選位置、顯示摘要與交付選取結果。
    - [文件跳轉](sd-leaf-navigation.md): 開啟指定位置與管理前後位置紀錄。
- `tags`:

## 職責與邊界

[程式開發模組](traceforge-code.el) 提供宣告、用法、實作、型別宣告、返回與前進入口。沿用目前分頁的語言服務，查詢命令不啟動服務。現階段只有 Go 能提供服務。啟動時在還原個人鍵位之前啟用本模組。

## 資料流

```mermaid
flowchart LR
    Input[選單、動作搜尋與快捷鍵] --> Action[動作表]
    Action -->|返回與前進| History[導覽紀錄]
    Action -->|查詢位置| Source[游標或點擊處]
    Source --> Request[要求語言服務查詢]
    Request -->|有效回覆| Parse[整理候選位置]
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
- `GotoDeclaration` 執行 `traceforge-code-declaration`，編輯區預設 Ctrl+B、Ctrl+Click 或 Middle-Click。
- `ShowUsages` 預設 Ctrl+Alt+F7。`GotoImplementation` 預設 Ctrl+Alt+B 或 Ctrl+Alt+Click。`GotoTypeDeclaration` 預設 Ctrl+Shift+B 或 Ctrl+Shift+Click。
- 四種查詢都使用編輯區情境。鍵盤、動作搜尋與主選單使用目前游標。直接點擊只接受中央正文，放開時先聚焦並移動到點擊處，再送出查詢。返回時回到點擊處。忽略拖曳與連點的後續點擊。正文中鍵取代貼上。
- `Back` 預設 Ctrl+Alt+Left 或 Button 4 Click，`Forward` 預設 Ctrl+Alt+Right 或 Button 5 Click。兩者皆為全域動作，沒有紀錄時無動作。
- 等待時在中央編輯區按 Esc 只取消查詢。若檔內尋找仍開啟，再按一次才關閉。尋找欄與其他視窗的 Esc 維持原行為。

## 回覆與限制

- 原始回覆向量多於一筆時，處理該回覆期間暫時將記憶體回收門檻提高至至少 8 MiB。離開回覆處理時還原，後續在清單按 Enter 不沿用這項調整。
- 僅用法查詢依工作台根目錄過濾。位置清單模組限制處理筆數、略過無效位置、依範圍去重。全部無效時顯示解析錯誤。
- 經截斷或含無效位置的回覆視為不完整。保留零筆時顯示 `Results are incomplete`，其餘顯示清單並說明限制。不會自動跳轉或改查用法。
- 完整回覆沒有目標時，宣告及型別宣告顯示 `Cannot find declaration to go to`，實作顯示 `No implementations found`，用法顯示 `No usages found in Project Files`。
- 完整且唯一的定義與目前檔案路徑相同（忽略大小寫），且起點、終點與游標在同一行時，依查詢時的欄位編碼換算。游標落在起點到終點之間（含兩端）視為宣告本身，原地改查用法。其餘完整且唯一的位置依起點直接跳轉，若為用法，跳轉後提示 `It's the only usage in Project Files`。
- 多筆候選顯示清單。清單關閉後如信任期間與專案仍相同，依選定位置跳轉。選到自身不再發起查詢。取消不新增歷史。
- 宣告清單標題為 `Choose Declaration`，型別宣告為 `Choose Type Declaration`。實作為 `Choose Implementation of Reader (2 found)`，用法為 `Square    2 usages    Project Files`。符號依查詢處的文字取得，沒有符號時實作略去 `of Reader`，用法以 `Usages` 代替名稱。結果不完整時兩者改列保留筆數，例如 `2 shown`。
- 浮動提示最多顯示五秒，下一個命令前隱藏。座標取自正文邊界與游標相對位置。無法定位或顯示時改用訊息區。
- 訊息區顯示服務與定位失敗原因。服務回傳的文字或錯誤物件中的訊息依原文顯示，沒有可用原因則提示查詢失敗。
- 尚未提供懸停底線或 Find Options。用法清單省略符號種類與套件路徑。型別宣告提示和清單、實作清單及 gopls 雙向實作結果與 GoLand 的差異待比對。組合點擊、中鍵、側鍵與不同顯示縮放比例尚待實機驗收。
