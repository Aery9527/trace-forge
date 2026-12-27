# 動作與快捷鍵

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

管理工作階段內的動作、情境與鍵位方案。鍵盤、滑鼠、選單和搜尋以相同動作識別碼叫用已註冊命令。
以 IntelliJ (Windows) 為基底，分開保留 IDEA 和 GoLand 的 Windows copy 覆寫。
未選擇時使用 IDEA 的方案。使用者可以複製方案、切換、依動作或鍵位查詢、改綁、移除和還原。
各功能負責註冊其命令與預設鍵。設定視窗和持久化另行處理。

## 資料流

```mermaid
flowchart LR
    Provider[功能模組] -->|動作識別碼、情境、預設鍵| Registry[動作表]
    Provider -->|記憶中的建置系統| Labels
    Request[動作識別碼或按鍵] --> Labels[顯示名稱與按鍵標籤]
    Registry --> Profile[目前鍵位方案]
    Override[個人覆寫] --> Profile
    Profile -->|依鍵盤或滑鼠事件| Context[情境判斷]
    Menu[選單或搜尋] -->|動作識別碼| Context
    Context -->|只查詢可用性| Menu
    Context -->|可用| Command[執行命令]
    Context -->|不可用| Hint[提示原因]
```

## 介面與資料

[動作控制](traceforge-actions.el) 提供註冊、解除註冊、查詢、執行、方案管理與 Emacs 鍵位整合。
可為同一動作指定多組單鍵、連續按鍵或滑鼠組合。保留 Windows copy 的覆寫與明確解除綁定，僅為已註冊的功能安裝鍵位。
提供已註冊的動作清單與情境，讓設定視窗可列出與搜尋可用動作。允許重新命名、整份還原或刪除目前的個人方案，刪除後回到 IDEA 的內建方案。
可匯出與原狀態分離的鍵位快照，包含選用的方案、每份複製品在建立時的覆寫及之後的修改。明確解除按鍵與沒有覆寫必須能區分。再次複製個人方案時，每個動作只保留當時實際生效的覆寫。
匯入時不可覆寫內建方案、註冊命令或執行程式碼。檢查整份資料、重複的方案與動作、按鍵格式及所有已註冊動作的衝突。保留尚未註冊的動作設定，註冊時再檢查衝突。失敗時維持所有方案和目前按鍵不變。
一般檔案編輯區、Commit 工具視窗和差異檢視分別使用自己的動作與全域動作。同一完整按鍵優先執行該情境的動作。例如 Ctrl+F5 在 Commit 可重新整理清單，切回編輯區則執行全域的重跑。這兩個動作由各功能登記。差異檢視再借用編輯區的 `$Copy` 與 `$SelectAll` 快捷鍵。差異和全域動作都未使用的按鍵才可借用，最後才封鎖已解除的鍵位。借用只影響鍵位表，動作仍屬編輯區。小緩衝區保留原有輸入方式。

工具視窗在設定主模式後呼叫 `traceforge-actions-set-tool`，傳入 `commit`、`diff` 或 `git-changes` 限定目前緩衝區的情境，傳入 nil 恢復依主模式與檔案自動判斷。其他值報錯且不改變情境。切換主模式會清除標記。依按鍵反查時，依序列出編輯區、Commit、差異檢視及全域的動作，不限目前情境。

`git-changes` 供 Git Log 變更清單使用。除全域動作外，僅借用 Commit 的 `Diff.ShowDiff`。可依識別碼執行，包含解除按鍵後透過 Find Action 執行。快捷鍵跟隨目前方案，預設 Ctrl+D。同鍵的全域動作優先，解除或改鍵時封鎖已讓出的預設鍵，避免觸發原生刪除命令。暫停時不借用。此工具不新增設定分類或可登記的情境。

`EditSource` 顯示為 `Jump to Source`。`traceforge-actions-edit-source-function` 是各緩衝區獨立的無參數函式，預設為 nil。提供者依該緩衝區的選取開啟來源，已處理時回傳非 nil，沒有目標時回傳 nil。定位錯誤直接傳出。

`traceforge-actions-suspend` 只影響目前緩衝區。傳入 `t` 暫停所有動作和鍵位，`nil` 恢復原情境。`keys` 讓出全部動作鍵位給緩衝區，選單與動作搜尋仍可按識別碼查詢與執行全域動作，編輯、Commit 與差異檢視動作不可用。例如終端可自行處理 Ctrl+C，同時經由動作搜尋開啟其他工具窗。小緩衝區一律不開放動作。切換快捷鍵模式不改變上述狀態，仍保留啟用時的 Windows 關窗鍵。其他值報錯並保留原狀態。

提供動作名稱與 Windows 快捷鍵標籤。以動作識別碼查詢顯示名稱，尚無對照時沿用識別碼。`Diff.ShowDiff` 顯示為 `Show Diff`，`NextDiff`、`PreviousDiff` 顯示為 `Next Difference`、`Previous Difference`，`Diff.NextChange`、`Diff.PrevChange` 顯示為 `Compare Next File`、`Compare Previous File`，`Diff.FocusOppositePane` 顯示為 `Select Opposite Diff Pane`。`ActivateCommitToolWindow` 顯示為 `Commit`，`ActivateProblemsViewToolWindow` 顯示為 `Problems`，`ActivateTerminalToolWindow` 顯示為 `Terminal`，`RunClass` 顯示為 `Run Current File`，`RerunTests` 顯示為 `Rerun Tests`。為區分執行與切換窗格，`ActivateRunToolWindow` 在搜尋及鍵位設定顯示為 `Run Tool Window`，與 IDE 的 `Run` 不同。`CodeCompletion` 顯示為 `Basic`，`RenameElement` 顯示為 `Rename…`，`ShowIntentionActions` 顯示為 `Show Context Actions`，`ReformatCode` 顯示為 `Reformat Code`，`OptimizeImports` 顯示為 `Optimize Imports`。`QuickJavaDoc` 與 `ParameterInfo` 分別顯示為 `Quick Documentation` 與 `Parameter Info`。`GotoDeclaration` 顯示為 `Go to Declaration or Usages`，`GotoImplementation` 顯示為 `Go to Implementation(s)`，`GotoTypeDeclaration` 顯示為 `Go to Type Declaration`，`ShowUsages` 顯示為 `Show Usages`，`FindUsages` 顯示為 `Find Usages`。`GotoNextError`、`GotoPreviousError` 和 `ShowErrorDescription` 分別顯示為 `Next Highlighted Error`、`Previous Highlighted Error` 和 `Error Description`。`Back` 和 `Forward` 沿用識別碼。`Maven.SyncIncrementally` 顯示為 `Sync All Maven Projects`，`Maven.Reimport` 顯示為 `Reload All Maven Projects`。可顯示組合鍵、連續鍵、滑鼠按鍵及單一標點。大寫英文字母依 Emacs 實際事件補上 Shift，已標示時不重複。標點不推測鍵盤位置。Insert、Delete、Backspace、Escape、方向鍵及數字鍵盤除號等常用鍵沿用 IDEA Windows 名稱。回傳文字可獨立修改。格式化不要求已註冊或已綁定，拒絕空白識別碼及不符合 Emacs 鍵位語法的輸入。
`ExternalSystem.ProjectRefreshAction` 預設顯示 `Sync Changes`。建置模組可用 `traceforge-actions-build-system-function` 提供無參數函式，只讀取記憶體中的專案類型。僅查詢此動作名稱時呼叫已設定的函式，每次查詢一次。傳回 `maven` 或 `gradle` 時分別顯示 `Sync Maven Changes` 或 `Sync Gradle Changes`，其餘值沿用預設名稱。名稱變動不改變識別碼、鍵位與個人覆寫。

依 GoLand 的 Windows 鍵位頁，左鍵、中鍵與兩個側鍵分別顯示 `Click`、`Middle-Click`、`Button 4 Click`、`Button 5 Click`。沿用加號連接修飾鍵，例如 `Ctrl+Click`。右鍵保留 `Right Click`，尚未在該頁核對。

提供目前緩衝區的動作情境查詢。已註冊動作可在此情境執行時回傳 t，不適用時回傳 nil。查詢不呼叫動作，與執行共用情境判斷。未知識別碼與執行時相同，提示找不到動作。這項查詢不檢查個別命令的前置條件，例如檔案是否唯讀。

Windows 關窗鍵隨快捷鍵層啟停，不修改 Emacs 全域鍵位表，也不列入動作目錄或 Settings 的 Keymap。主視窗和設定視窗的 Alt+F4 預設執行 `traceforge-actions-close-window`，只向目前選取的 Windows 頂層視窗送出一次與標題列 X 相同的系統關閉要求。由該視窗既有流程處理儲存與取消。其他平台、子視窗及小緩衝區不送出關閉要求。小緩衝區維持原按鍵。生效中的動作綁定、連續鍵前綴及明確停用的原始鍵優先。暫停動作的設定視窗仍保留系統關窗鍵，錄製快捷鍵時只擷取輸入。

`traceforge-actions-keymap-hook` 在登記、卸下、修改、還原或切換方案成功並重建鍵位表後通知。監聽函式不接收參數，個別錯誤或中斷會顯示訊息，不影響其他監聽。單純複製方案不改變鍵位，不通知。

## 版本控制預設鍵的相容規則

`CheckinProject` 顯示為 Commit…，`ActivateVersionControlToolWindow` 顯示為 Git，`ChangesView.AddUnversioned` 顯示為 Add to VCS，`Git.Branches` 顯示為 Branches…。`Vcs.Show.Log` 顯示為 Show Git Log，`Vcs.ShowTabbedFileHistory` 顯示為 Show History，兩者均無預設鍵。`Vcs.Log.ShowDetailsAction` 顯示為 Show Details，沒有預設鍵。登記時若提供 Ctrl+K、Alt+9、Ctrl+Alt+A 或 Ctrl+Shift+反引號等預設鍵，在每個方案中先依其他已登記動作的實際按鍵決定哪些預設鍵仍可用。按鍵以事件序列比較。每次重建鍵位表時，同一鍵位字串只解析一次，完成後不保留這份對照表。若與同情境或全域的其他動作同鍵，或與任何情境的動作互為嚴格前綴，僅讓出有衝突的預設鍵。例如 Commit 的 Add to VCS 會讓出其他全域動作使用的 Ctrl+Alt+A。編輯區或差異檢視使用相同完整鍵時，仍可分情境共存。尚未登記的動作不占鍵。對方改鍵或解除登記後重新判定。

例如 Ctrl+K 接 Ctrl+D 已占用 Ctrl+K 前綴，Commit… 的 Ctrl+K 就不列入反查與 Settings。目前情境可用該連續鍵時，Ctrl+K 等候下一鍵。只有其他情境使用這個前綴時，Ctrl+K 不執行命令，避免觸發 Emacs 刪除至行尾。若是另一個全域動作獨占 Ctrl+K，就執行該動作。

在本機 Windows 鍵盤配置，Ctrl+Shift+反引號送到 Emacs 時是 `C-~`。這個按鍵在動作搜尋與設定顯示為 Ctrl+Shift+反引號，末尾使用反引號字元。方案仍以 `C-~` 辨識與儲存。單獨輸入 `~` 及 `M-~`、`C-M-~` 等其他組合維持原顯示，不推測實體按鍵。

例如全域動作已使用 Alt+9，還原個人方案時仍由該動作使用。編輯區動作若使用 Alt+9 接 Ctrl+P，也會使 Git 讓出預設鍵。

只要有上述任一動作的明確覆寫，包含增加、移除、清空或複製而來的鍵位，便按一般規則檢查衝突，不自動讓出或恢復。重設回沒有覆寫的狀態後才重新套用上述規則。讓出不改寫方案或快照。

## 限制與錯誤

- 在 Emacs 主執行緒依序處理。啟停可重複，停用時完整卸下自己的鍵位層。
- 內建方案唯讀，複製品繼承來源在複製時的覆寫。重設動作恢復至複製時的值。切換不會清除各方案的編輯。
- 不接受重複識別碼、不可互動的命令、空白名稱、重複方案、未知情境或無效按鍵。未知動作與方案須提示原因。
- 編輯區、Commit 與差異檢視只攔截已註冊的動作。明確移除的原始鍵若無其他有效動作就不執行任何命令，有全域動作時交給全域動作。未註冊時沿用 Emacs 原行為。
- GUI 需保留實體 Tab、Enter 及 Escape，避免 Ctrl+I、Ctrl+M、Ctrl+[ 的控制字元別名攔截。實體 Tab 與 Enter 優先沿用主模式的實體鍵命令，其次使用對應控制字元的原生命令。無法區分的輸入須拒絕綁定並保留原行為。
- 目前區分編輯區、Commit、差異檢視與全域。範本、補全及其他工具視窗等細部情境仍需擴充。註冊與重新註冊須檢查所有方案。同一情境的鍵位衝突或跨情境的前綴衝突須指出方案與衝突動作並維持原狀。不同情境的相同完整按鍵允許共存。
- 解除註冊會移除命令與生效鍵位，保留方案覆寫供重新註冊。沒有命令的動作不可執行。
- 此處處理 Emacs 收到的輸入事件。`<traceforge-double-shift>` 顯示為 `Double Shift`，僅接受獨立使用，禁止加修飾鍵或與其他按鍵串接。事件來源由工作台另行接入。不同鍵盤配置及輸入法須以 Windows 實機另行比對。
