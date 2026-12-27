# Git 版本控制

- `parts`:
    - [Git 比較與提交檔案](../../lisp/sd-leaf-git-files.md): 準備唯讀檔案查詢，管理 Git 比較、加入與提交所需的暫存檔。
    - [Git 加入前的路徑檢查](../../scripts/sd-leaf-git-paths.md): 攔截工作樹內改指其他位置的路徑。
    - [Git 差異的磁碟內容](../../scripts/sd-leaf-git-disk.md): 逐段檢查路徑，從同一控制代碼核對並讀取目前檔案。
    - [Git 文字與差異區塊](../../lisp/sd-leaf-git-patch.md): 辨認兩側文字與格式，逐行核對 Git 差異。
    - [Git 查詢](../../lisp/sd-leaf-git-query.md): 非同步取得目前工作樹的變更、差異所需的原始版本、分支清單、分頁提交歷史、提交詳情、該次檔案變更與提交前後的檔案內容比較。
    - [Git 分支瀏覽](../../lisp/sd-leaf-git-branches.md): 在唯讀彈窗篩選與選取本機及遠端追蹤分支。
    - [Git 歷史清單](../../lisp/sd-leaf-git-log.md): 分頁呈現提交、保留選取並核對前後頁是否接續。
    - [Git 提交檢視](../../lisp/sd-leaf-git-inspector.md): 依選取版本讀取並呈現變更清單與提交詳情。
    - [Git 差異檢視](../../lisp/sd-leaf-git-diff.md): 在唯讀雙欄預覽對齊文字、同步捲動與巡覽差異區塊。
    - [Git 勾選](../../lisp/sd-leaf-git-marks.md): 判斷可勾選的檔案，依路徑與變更種類保留勾選。
    - [Git 提交訊息](../../lisp/sd-leaf-git-message.md): 在 Commit 清單下方編輯、還原及保存專案草稿。
    - [Git 提交內容](../../lisp/sd-leaf-git-content.md): 依最新清單核對勾選，整理字面路徑與提交訊息。
    - [Git 提交命令](../../lisp/sd-leaf-git-command.md): 準備提交各階段的命令，核對操作路徑與試跑結果。
    - [Git 提交流程](../../lisp/sd-leaf-git-submit.md): 核對確認過的變更、執行本機提交並重查結果。
    - [版本控制](../../lisp/sd-leaf-git.md): 在 Commit 工具窗列出變更、檢視差異、開啟來源與本機提交，在 Git 工具窗查看本機歷史、檔案變更、提交詳情與最新輸出，提供分支瀏覽入口。
- `depends`:
    - [工作台與信任](bd-tree-workbench.md): 取得專案與編輯區選取、信任、工具窗、儲存動作及路徑檢查。
    - [本機程序與主控台](bd-tree-process.md): 透過主控台執行 Git，接收原始輸出與程序結果。
- `tags`:

## Table of Contents

- [工作樹與差異](#工作樹與差異)
- [提交歷史](#提交歷史)
- [分支瀏覽](#分支瀏覽)
- [勾選與提交](#勾選與提交)
- [加入版本控制](#加入版本控制)
- [組合與資料流](#組合與資料流)

---

## 工作樹與差異

- 在受信任的本機專案手動開啟 Commit 工具窗。查詢和比較只讀取資料。加入暫存區和本機提交由使用者明確發起，寫入前重新核對。為配合 IDE 的清單與差異操作，工具窗直接查詢 Windows 原生 Git。分支瀏覽使用原生 Git。歷史清單也使用原生 Git。保留 [README](../../README.md) 規劃的 Magit 入口，供進階歷史、差異與逐行追查使用。只有工作台根目錄本身是工作樹根時才列出變更，避免列出專案外的變更。

- **變更清單**　列出新增、修改、刪除、更名、未追蹤及衝突。區分暫存區與磁碟的狀態。重新整理盡量保留所選檔案，撤銷信任時取消查詢並清除結果。
- **檢視差異**　以所選檔案的 HEAD 版本及磁碟內容左右對照。更名時使用原名稱的版本。衝突時左側改用索引第 2 階段的版本，標為 ours，缺少時留白。缺少 HEAD 版本或磁碟檔案時，對應側留白。須明示比較不含未儲存的編輯及一般暫存區內容。兩側相同但仍有暫存變更時須提示。二進位檔、過大檔案、子模組、Git LFS 指標檔、符號連結及其他重新分析點只顯示狀態。
- **動作**　開啟來源時切回編輯區。區分找不到 Git、沒有儲存庫、工作台根與工作樹根不同、無變更及查詢失敗。根目錄不同時提示改開工作樹根。查詢停用選用的索引更新、延後抓取和檔案系統監看。儲存庫的內容過濾器仍可能執行程式，需有專案信任。

- 本機四款產品的 Windows 預設鍵位表 `keymaps/$default.xml` 包含下列綁定。IDEA 和 GoLand 的 Windows copy 沒有覆寫表中這些動作。此處只記錄靜態鍵位，工具窗位置、焦點和情境優先順序尚未並排驗收。

| 動作 | Windows 預設鍵 |
| --- | --- |
| ActivateCommitToolWindow | Alt+0 |
| ActivateVersionControlToolWindow | Alt+9 |
| Diff.ShowDiff | Ctrl+D |
| EditSource | F4 |
| Refresh | Ctrl+F5 |
| NextDiff、PreviousDiff | F7、Shift+F7 |
| Diff.NextChange、Diff.PrevChange | Alt+Shift+→、Alt+Shift+← |

[回到目錄](#table-of-contents)

---

## 提交歷史

- 本機四款產品 2026.3.2 的 `platform-vcs-plugin.jar` 登記 `Vcs.Show.Log`。歷史模組的名稱範本為 `Show {0} Log`。工作台採用 Show Git Log，不設預設鍵。Alt+9 首次開啟 Log，之後記住本次工作階段手動選擇的分頁。首次分頁和分頁外觀仍待與四款產品並排驗收。

- 本機四款產品 2026.3.2 的 `platform-vcs-plugin.jar` 登記 `Vcs.ShowTabbedFileHistory`，`messages/ActionsBundle.properties` 的動作名稱為 Show History。四份 `keymaps/$default.xml` 與 IDEA、GoLand 的 Windows copy 均未替它指定快捷鍵。
- 從編輯區或 Project 對單一檔案執行 Show History，沿用 Log 分頁追溯檔案歷史。提交檢視保留其餘檔案，優先選取該版本對應的檔案。獨立分頁、版面、檔案選取及比較操作仍待並排驗收。
- 從 Log 讀取本機 HEAD 歷史。捲到底部接續，按 Refresh 更新首頁。未授權時提示原因，仍可切到 Output。
- 已顯示時，Alt+9 聚焦目前分頁，再按一次收合。加入或提交期間優先顯示 Output，不改分頁記憶。點已顯示的 Git 圖示直接收合。
- 本機四款產品的 `messages/VcsLogBundle.properties` 將 `Vcs.Log.ShowDetailsAction` 命名為 Show Details。四份 `keymaps/$default.xml` 及 IDEA、GoLand 的 Windows copy 均未列出此動作。工作台不設預設鍵。
- Log 左側列出歷史，右上顯示所選提交的檔案變更，右下顯示提交詳情。初次分割時，左欄與右上窗格分別以可用寬度與高度的 70% 為目標。Show Details 只切換右下。空間不足時依序只顯示歷史與變更、只顯示歷史。放大後再次開啟 Log 會重試。只顯示歷史與變更時，也可按 Show Details 顯示右下，空間仍不足則提示。
- 變更清單首列預選。按 Ctrl+D、雙擊同一檔案或執行 Show Diff 開啟唯讀雙欄比較。F7 與 Shift+F7 移動差異區塊，Alt+Shift+→ 與 Alt+Shift+← 切換檔案。預選、雙擊、快捷鍵情境與焦點仍待四款產品並排驗收。
- 三個窗格都能以 Refresh 更新歷史，以 Esc 回編輯區。任一窗格有焦點時按 Alt+9 收合，加入或提交期間優先顯示 Output。變更採平面清單。合併提交以第一父版本為比較對象。目錄分組、版面和鍵鼠操作仍待與四款產品並排驗收。

[回到目錄](#table-of-contents)

---

## 分支瀏覽

- 本機四款產品 2026.3.2 的 Git 外掛均在 `vcs-git.jar` 的 `META-INF/plugin.xml` 將 `Git.Branches` 綁定為 Ctrl+Shift+反引號，`Git.ShowBranches` 共用此快捷鍵。IDEA 與 GoLand 的 Windows copy 沒有覆寫。已在 Windows Emacs 31.1 的隔離測試視窗用桌面工具送鍵，收到 `C-~`。實體鍵盤、注音和各產品的畫面與操作仍待驗收。

- 從動作搜尋或快捷鍵開啟 Branches…，先顯示載入狀態。限受信任的工作樹根目錄。等候現有 Git 操作結束，不打斷 Commit 查詢或提交。
- 用 Local Branches 與 Remote Branches 分組。本機目前分支置頂，其餘依名稱排列。同名的本機與遠端追蹤分支各自保留。另標明未列出的目前分支或分離 HEAD。
- 輸入文字時以子字串篩選，忽略大小寫。可用上下鍵或滑鼠選取，顯示完整名稱、上游及短版本號。無符合項目時顯示提示。
- 單擊選取，按 Enter 或雙擊有效分支後關窗並查看該分支的歷史，不切換工作樹的分支。Esc 關閉並還原焦點。撤銷信任或切換工作階段時關閉並清除結果。若查詢遭取代，提示可重試。
- 只讀取本機已有的分支資料，不擷取遠端內容。按「顯示 HEAD」回到目前工作樹的歷史。

- 本機四款產品的 `intellij.vcs.git.shared.jar` 內，`messages/GitBundle.properties` 都有 Navigate Log to Selected Branch Head 和 Update Branch Filter in Log。資源檔只能確認動作名稱。彈窗 Enter 與雙擊的行為、頁尾提示和「顯示 HEAD」的位置與文字仍待並排驗收。加入分支切換等操作時再確認 Enter 的用途。

[回到目錄](#table-of-contents)

---

## 勾選與提交

- 本機四款產品 2026.3.2 的 `platform-vcs-plugin.jar` 在 `META-INF/plugin.xml` 將 `CheckinProject` 綁定 Ctrl+K。IDEA 與 GoLand 的 Windows copy 沒有覆寫它。非模態提交流程從 `CommonCheckinProjectAction` 進入 `CheckinActionUtil.performCheckInAfterUpdate`。有對應的提交處理器時，由 `ChangesViewCommitWorkflowHandler.activate` 進入 `ChangesViewCommitPanel.activate`。啟用回呼內的 `CommitMessage.requestFocusInMessage` 要求聚焦訊息欄並全選。依此讓 Ctrl+K 聚焦並全選草稿，Alt+0 仍可收合。焦點、全選後的游標位置、Tab 與滑鼠操作待並排驗收。

- 本機四款產品 2026.3.2 的 `ChangesViewCommitWorkflowHandler.projectClosingBeforeSave` 呼叫 `saveStateOnDispose`。啟用變更清單且訊息未被標記為可丟棄時，會把訊息寫入目前清單的說明。`ChangesViewCommitMessagePolicy.getNewCommitMessage` 透過父類別 `ChangeListCommitMessagePolicy.getCommitMessageForCurrentList` 優先採用提供者的結果，否則讀取清單說明。TraceForge 目前每個專案只保存一份草稿。實際重開專案的行為待並排驗收。

- 本機四款產品的 Windows 預設提交鍵為 Ctrl+Enter。靜態核對 `CommitActionsPanel` 及其預設提交動作，快捷鍵由 `ChangesViewCommitPanel` 登記在工具窗的根元件，涵蓋變更清單與提交區。左側上下分割時清單在上、提交區在下。按鍵是否生效仍取決於動作和按鈕狀態，實際焦點及按鍵優先順序尚未並排驗收。

- 勾選與目前反白列各自獨立。按空白鍵或點核取方塊切換檔案或整組。初次全部不勾。更新保留相同路徑、原名及變更種類的勾選。勾選本身不寫入 Git。
- 提交時只取勾選路徑的磁碟版本，更名包含新舊名稱。未勾選的暫存內容必須保留。送出前須重新核對專案信任、根目錄、變更與路徑範圍。例如暫存刪除後同名檔案又出現，或刪除 `a` 後暫存 `a/x`，須攔下並說明原因。不得以未核對的路徑直接執行提交。
- 可從 Commit 清單或草稿按 Ctrl+Enter，或按 Commit 進行本機提交。送出前儲存所有已修改的檔案，包含專案外。Show Output 開啟 Git 工具窗的 Output，顯示最近一次加入或提交的輸出。首版不推送、不改寫歷史。

[回到目錄](#table-of-contents)

---

## 加入版本控制

- 本機四款產品 2026.3.2 的 `platform-vcs-plugin.jar` 在 `META-INF/plugin.xml` 的 `ChangesViewPopupMenu` 中將 `ChangesView.AddUnversioned` 綁定 Ctrl+Alt+A。四款產品的 `messages/ActionsBundle.properties` 都使用 Add to VCS 作為動作名稱。IDEA 與 GoLand 的 Windows copy 沒有覆寫這項設定。四款產品的預設鍵位表也把這個鍵指派給 `Diff.ApplyRightSide`。兩者須依焦點區分。

- 靜態核對四款產品的 `ScheduleForAdditionAction.Manager`，加入前呼叫 `saveAllDocuments`，非模態時在背景處理。`GitCheckinEnvironment.scheduleUnversionedFilesForAddition` 透過 `GitFileUtils.addFiles` 呼叫 Git。下列操作是 TraceForge 的目標，實際焦點、勾選及加入後的畫面待並排驗收。

- 在 Commit 清單反白未追蹤檔案或整組標題後，按 Ctrl+Alt+A 加入暫存區。只依反白列決定範圍，不採用核取方塊。個人鍵位與連續鍵優先。首版不支援多列選取或強制加入忽略的檔案。
- 先儲存所有已修改的檔案，包含專案外。重新核對信任、工作樹、分支、版本與清單。整組中只要有一筆受限或已失效，就停止並指出路徑。完成後重查暫存狀態，保留仍有效的勾選，顯示結果。
- 未追蹤檔案預設不勾選。勾選後提交時，先檢查提交訊息及全部勾選，再加入勾選的未追蹤檔案。重查確認成功後，與其餘勾選檔案一併提交。加入後提交失敗或取消時，保留草稿與已加入的內容，提示暫存區已變更。結果不明時要求檢查，不自動還原。

[回到目錄](#table-of-contents)

---

## 組合與資料流

```mermaid
flowchart TB
    accTitle: Git 版本控制的資料流
    accDescr: 工作樹與歷史各自提供差異來源，寫入前另核對許可與選取。
    Project["workspace.#lt;root#gt;"] -->|工作樹狀態| State["change.#lt;selection#gt;"]
    Project -->|版本、分支或路徑| History["history.#lt;selection#gt;"]
    History -->|提交與父版本| Diff["diff.#lt;pair#gt;"]
    State -->|版本與磁碟| Diff
    State -->|明確要求寫入| Check["policy.#lt;write#gt;"]
    Check -->|核准範圍| Job["command.#lt;mutation#gt;"]
    Job -->|重查| State
```

[回到目錄](#table-of-contents)

---
