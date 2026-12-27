# Git 提交命令

- `parts`:
- `depends`:
    - [Git 查詢](sd-leaf-git-query.md): 共用 Git 環境變數排除規則與清單項目格式。
    - [Git 勾選](sd-leaf-git-marks.md): 取得已勾選項目與變更種類。
- `tags`:

## 職責與邊界

[提交命令模組](traceforge-git-command.el)準備命令與核對輸出，不讀寫檔案、不啟動程序。呼叫端核對信任、工作樹、分支、HEAD 與最新勾選，管理提交檔案、程序、結束碼、輸出上限及結果通知。

```mermaid
flowchart TB
    Phase["選定加入或提交階段"] --> Prepare["準備參數與環境"]
    Prepare --> Run["呼叫端執行 Git"]
    Run -->|預查成功| Paths["核對七個操作路徑"]
    Run -->|試跑成功| Verify["核對路徑與變更種類"]
    Marks["勾選的項目"] --> Verify
    Paths -->|格式相符| Check["呼叫端檢查鎖與操作"]
    Verify -->|完全相符| Next["呼叫端決定是否提交"]
    Run -->|加入| Add["呼叫端重查暫存結果"]
    Run -->|診斷或正式提交| Report["呼叫端呈現結果"]
    Paths -->|不符| Fail["停止並指出原因"]
    Verify -->|不符| Fail
```

## 命令設定

`traceforge-git-command-settings` 接受階段與該階段需要的檔案路徑。傳回參數、環境設定與移除清單。預查不需要檔案。加入只接受 `paths` 的絕對路徑。試跑、診斷及正式提交需要同目錄的 `paths`、`message` 路徑配對。呼叫端須確認專用目錄只有本次建立的檔案。所有階段均關閉分頁、檔案系統監看與終端提示。預查、加入與兩種試跑停用延後抓取。只有預查停用替換物件。

| 階段 | 用途 | 標準錯誤 |
| --- | --- | --- |
| `inspect` | 預查鎖與其他操作的路徑 | 導向 NUL |
| `add` | 將指定檔案加入暫存區 | 保留 |
| `trial` | 試跑並核對提交清單 | 導向 NUL |
| `diagnose` | 重跑一次試跑，只取診斷 | 保留 |
| `commit` | 正式提交 | 保留 |

- 排除初始環境的 Git 覆寫，保留作者與提交者的姓名、電子郵件及日期。預查與試跑的輸出不能混入警告。隔離試驗中，Git for Windows 2.56.0.windows.4 將標準錯誤導向普通檔案時，在路徑衝突與檔案鎖定案例異常結束，沒有診斷。
- 加入使用 `git add`、`--pathspec-from-file` 與 `--pathspec-file-nul`，明確停用 `add.ignoreErrors`，不強制加入忽略檔案。保留 Git 內容轉換與掛鉤。Git for Windows 2.56.0.windows.4 實測同時加入一般檔案與忽略檔案時，結束碼為 1，但一般檔案已加入暫存區。呼叫端須重查每個檔案，不能只看結束碼。
- 兩種試跑與正式提交均採 `commit --only`、逐項指定 `:(top,literal)` 且以 NUL 分隔的路徑檔及 UTF-8 訊息檔，停用自動維護。Git 以 `--cleanup=whitespace` 清除行尾空白、首尾空行並合併連續空行，保留以 `#` 起頭的行。例：`修正  \n\n#12\n\n` 提交為 `修正\n\n#12\n`。
- 兩種試跑使用 `--dry-run --porcelain -z --untracked-files=no`，關閉更名合併，掛鉤目錄改指本次專用目錄，避開原掛鉤目錄中的腳本。在 Git for Windows 2.56.0.windows.4，設定檔定義的 `post-index-change` 仍可執行。正式提交沿用使用者的掛鉤、簽章與協定設定，保留診斷。編碼、停用自動維護及檔案系統監看的命令列設定也會傳給掛鉤內的 Git。
- 試跑仍會按設定執行內容轉換程式，也可能寫入 Git 物件資料庫。重跑可能再次執行轉換和設定檔定義的掛鉤。Git 依自身規則處理上層接合點。試跑無法防止後續檔案變動，也不能保證掛鉤不會改動提交內容。

## 核對預查

`traceforge-git-command-paths` 接受成功預查的原始位元組。按 `rev-parse --path-format=absolute --git-path` 的要求順序傳回 `index.lock`、`MERGE_HEAD`、`CHERRY_PICK_HEAD`、`REVERT_HEAD`、`rebase-merge`、`rebase-apply`、`sequencer` 的七個絕對路徑。須為 UTF-8，以 LF 分行並結尾，全部位於同一本機磁碟機路徑下的同一目錄。支援 Git 連結工作樹的管理目錄，不假設它位於工作樹內。呼叫端核對是否存在，不自動移除鎖。

## 核對試跑

- `traceforge-git-command-verify` 接受已重新核對的勾選集合與結束碼為零的試跑位元組，完全相符時傳回 t，否則發出使用者錯誤。修改、新增、刪除對應 M、A、D，更名拆為舊名 D 與新名 A。
- 每筆為兩個狀態字元、一個空格、非空路徑與 NUL。第一欄是空格時只檢查格式，允許未勾選的變更。其餘逐一比對第一欄與 UTF-8 路徑位元組，不依賴順序。已納入項目的第二欄不影響核對，例如勾選修改 `a` 時接受 `MM a`。拒絕重複、額外、遺漏或種類不同的項目。例如刪除後同名檔案重現，試跑列 M 而預期 D，必須拒絕。
- 結束碼非零時不進行集合比對。呼叫端遇到 1 提示「勾選的檔案沒有可提交的內容，請重新整理」。其他非零可執行一次診斷試跑，不論診斷結果為何都不得接著提交。
