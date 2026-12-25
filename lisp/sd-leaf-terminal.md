# 終端機工具窗

- `parts`:
- `depends`:
    - [動作與快捷鍵](sd-leaf-actions.md): 登記 Terminal 全域動作與預設快捷鍵。
    - [工作台](sd-leaf-workbench.md): 取得專案根目錄，登記及切換底部工具窗，監聽工作台停用。
    - [專案信任提示](sd-leaf-trust-ui.md): 取得信任期間識別子並接收變更通知。
    - [專案信任選擇](sd-leaf-trust.md): 重新核對專案根目錄適用的最新選擇。
    - [終端工作階段](sd-leaf-terminal-session.md): 在操作介面之前載入並核對來源。
    - [終端操作介面](sd-leaf-terminal-view.md): 顯示互動式終端並接收收合與結束通知。
- `tags`:

## 職責與邊界

[工具窗](traceforge-terminal.el) 登記底部 Terminal 入口，管理單一專案的終端緩衝區和信任期間。只依使用者要求手動開啟。啟動工作台、信任專案、恢復焦點或還原設定時都不自動開啟 shell。

## 資料流

```mermaid
flowchart LR
    Command[Terminal 動作] --> Check[核對工作台與專案信任]
    Check -->|拒絕| Hint[顯示原因]
    Check -->|允許| Toggle[切換底部工具窗]
    Toggle -->|首次顯示| Open[載入操作介面並開啟]
    Toggle -->|再次顯示| Focus[聚焦並更新鍵位與尺寸]
    Toggle -->|已聚焦| Hide[收合並保留連線]
    Open -->|失敗| Clear[清理工具內容]
    End[退出或確認結束] --> Clear
    Revoke[信任期間改變或停用] --> Clear
```

## 介面與資料

- `traceforge-terminal-directory` 指定工作台提供的 Lisp 原始碼目錄。啟用 `traceforge-terminal-mode` 時登記全域動作 `ActivateTerminalToolWindow`，名稱 Terminal，預設 Alt+F12。可由左側入口、View → Tool Windows、動作搜尋或目前方案的快捷鍵叫用 `traceforge-terminal-toggle`。停用時移除入口和動作，保留個人方案。
- 每次要求開啟時，工作台與專案根必須有效，`traceforge-trust-ui-session` 須有識別子，`traceforge-trust-choice` 須仍為 `trusted`。不符合時提示原因，不載入操作介面。重新核對信任遭拒時，若已有終端，須立即清理，不可留下背景 shell。只從指定的原始碼目錄按需載入工作階段及操作介面。
- 在底部單欄顯示專用緩衝區。Alt+F12 在已聚焦時收合，顯示但未聚焦時切回終端。點擊已顯示的左側入口一律收合。Shift+Esc 收合，其他工具窗可取代此窗格，保留背景工作階段及畫面。再次開啟時使用同一個工作階段。
- 動作鍵位表重建後立即更新終端內的按鍵，不要求切換窗格。收合時改鍵，重新開啟後也使用目前方案。
- 只處理目前緩衝區的通知。啟動失敗時收合新窗格、清理緩衝區並顯示原始診斷。結束時關閉該終端，其他工具目前顯示時不收合其他工具。信任識別子變更、停用、停止工作台與退出 Emacs 時清理終端，不另詢問。

## 限制

信任不是沙箱，PowerShell 可存取專案外的檔案。拒絕 UNC 路徑。沿用工作台的磁碟機路徑與信任規則，不核對接合點目標或映射磁碟的來源。離線磁碟可能造成等待。外部變更信任記錄時不主動監看檔案。暫不支援多分頁、分割及工作階段還原。
