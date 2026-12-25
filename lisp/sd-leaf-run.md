# Run 工具窗

- `parts`:
- `depends`:
    - [動作與快捷鍵](sd-leaf-actions.md): 登記執行、重跑、停止與切換工具窗的動作。
    - [Find 工具窗](sd-leaf-find-window.md): 若已載入，先判斷 Rerun 是否由目前的 Find 窗格處理。
    - [工作台](sd-leaf-workbench.md): 取得專案和中央檔案，切換下方窗格並監聽停用。
    - [專案信任提示](sd-leaf-trust-ui.md): 取得本次信任識別子並接收變更通知。
    - [專案信任選擇](sd-leaf-trust.md): 重新讀取適用於目前專案的信任選擇。
    - [文字編輯](sd-leaf-editing.md): 執行前儲存所有已修改的檔案。
    - [共用彈窗](sd-leaf-popup.md): 詢問是否替換或結束程序。
    - [Python 執行設定](sd-leaf-run-python.md): 依專案與檔案路徑建立執行設定。
    - [執行主控台](sd-leaf-run-console.md): 準備、啟動、停止，接收結束通知。
    - [Run 操作介面](sd-leaf-run-view.md): 顯示操作提示或執行分頁，接收按鈕和鍵盤操作。
- `tags`:

## 職責與邊界

[工具窗](traceforge-run.el) 管理一個工作台的單一執行分頁。只接受手動操作。啟動、取得信任、還原設定或回到工作台都不自動執行專案內容。第一版只支援專案內已存在的本機 Python 腳本。沒有持久化組態、並行執行、偵錯或沙箱。

## 資料流

```mermaid
flowchart TD
    Action[執行或重跑] --> Check[核對專案、信任與設定]
    Check -->|需替換執行中的項目| Ask[詢問是否停止並執行]
    Check -->|無須詢問| Save[儲存全部並重新驗證]
    Ask -->|取消| Keep[保留舊執行]
    Ask -->|同意或舊程序自行結束| Save
    Save -->|失敗| Keep
    Save --> Prepare[準備主控台請求]
    Prepare -->|失敗| Keep
    Prepare -->|成功| Start[停止舊程序並啟動新程序]
    Start -->|成功| Tab[顯示分頁並記住檔案]
    Tab -->|自行結束或停止| Result[保留結果]
    Tab -->|關閉| Close[確認後停止與關閉]
    Revoke[撤權或退出] --> Clear[撤回確認、停止、釋放並清除記憶]
```

## 介面與資料

公開名稱均以 `traceforge-run-` 為前綴。工作台提供 `directory` 指定 Lisp 來源目錄的絕對路徑。`mode` 在工作台已啟動時登記動作與底部 Run 入口，停用時移除本模式的登記。首次使用時才從指定目錄載入所需模組並核對來源。預覽專案可看空窗，不因此載入執行主控台或 Python 設定。

| 動作 | 預設鍵 | 命令與結果 |
| --- | --- | --- |
| Run | Shift+F10 | `start` 使用上次成功啟動的檔案，沒有紀錄時取中央編輯區檔案。 |
| RunClass | Ctrl+Shift+F10 | `current` 只在編輯區使用，執行目前檔案。 |
| Rerun | Ctrl+F5 | `rerun` 在 Find 內交由 Find 處理。其他位置只重跑現有執行分頁，無分頁時不可重跑。 |
| Stop | Ctrl+F2 | `stop` 直接停止正在執行的程序，保留輸出。 |
| ActivateRunToolWindow | Alt+4 | `toggle` 顯示並聚焦，已聚焦則收合。沒有結果時顯示操作提示。 |

Rerun 依目前緩衝區分派，包含改鍵和動作搜尋。只在 *Find 工具窗* 已提供 `traceforge-find-window-rerun-here` 時呼叫，不主動載入。結果樹或預覽重查，空白頁或來源不支援重查時不動作。重查失敗直接回報，不改為執行程式。

除 RunClass 外均為全域動作。沿用工作台的 Shift+Esc 收合工具窗，收合不停止程序。PyCharm 的 RunContentDescriptor 預設不要求自動聚焦，RunContentManagerImpl 仍會考慮當時是否有焦點。此處執行後保留原窗格的焦點，從 Run 分頁重跑時仍停留在 Run。若原窗格已被移除，改回編輯區。分頁的關閉、收合與回編輯區操作只影響自己的窗格。關閉分頁保留上次執行的檔案，檔案已刪除時提示錯誤，不退回目前檔案。離開信任期間或停用模式時清除紀錄。

## 授權與生命週期

- 每次執行都要求工作台、專案根目錄、本次有效信任識別子和重新讀取的受信任選擇一致。只在設定可用時詢問替換。確認後儲存全部，重新核對授權和設定，準備完成後才可停止舊程序。確認期間忽略重複的執行要求。
- 首次執行或替換時另建主控台。成功啟動、接上介面並顯示後才更新記憶及釋放舊內容。停止前的取消、儲存失敗或設定錯誤保留舊程序與輸出。停止後若啟動失敗，清理新程序及其緩衝區，恢復顯示舊結果並提示錯誤。首次啟動失敗回到空窗，執行記憶不變。執行器在啟動後回報的錯誤顯示在新分頁。
- 自行結束只更新所屬分頁，不改變焦點。確認期間自行結束時撤回確認，保留原操作，以一次性零延遲計時器在結束通知外繼續執行或關閉。執行前重新核對授權與設定，失敗時提示錯誤。使用者取消或外部刪除執行緩衝區時則放棄操作，保留記憶。撤權、停用或退出須取消續行。忽略已被替換的程序通知。撤權、工作台停用或退出時不詢問，直接清理。其他工作階段修改信任記錄時，於下一次重新核對時生效。

## 確認與差異

本機 IDEA、GoLand、PyCharm、DataGrip 2026.3.2 提供上述預設鍵和共用提示資源。依 PyCharm 的 ExecutionManagerImpl，重用的分頁與唯一同組態執行中的分頁識別子相同時跳過重跑詢問。這裡的 Ctrl+F5 和分頁重跑按鈕直接重跑，仍須通過儲存及授權檢查。以下按鍵與對話框流程尚未和四款 IDE 實機逐項比對。

- 以完整檔案路徑比對項目，不分大小寫。顯示名稱預設不含副檔名。若兩個不同檔案同名，以專案相對路徑區分。確認窗使用縮短的長名稱，若縮短後仍相同則保留相異段，標題為 `Process 'X' Is Running`。
- Run 或 RunClass 再次啟動同一檔案時顯示 `'X' is not allowed to run in parallel.` 和 `Would you like to stop the running one?`。預選 Stop and Rerun，可取消。
- 切換至其他檔案時，因單一分頁限制而另問 `Stop the current process and run 'Y'?`。按鈕為 Stop and Run 與 Cancel，預選 Cancel。
- 關閉執行中分頁時詢問 `Do you want to terminate the process 'X'?`。預選 Terminate，可取消。不支援 Disconnect 或不再詢問。已結束的分頁直接關閉。
