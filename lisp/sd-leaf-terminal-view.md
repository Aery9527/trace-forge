# 終端操作介面

- `parts`:
- `depends`:
    - [外觀](sd-leaf-appearance.md): 依工作台主題顯示標題及分頁。
    - [終端工作階段](sd-leaf-terminal-session.md): 開啟專屬終端，轉送按鍵、文字和尺寸，取得純文字與結束通知。
    - [動作與快捷鍵](sd-leaf-actions.md): 讓出鍵位，取得目前方案並執行保留的全域動作。
    - [共用彈窗](sd-leaf-popup.md): 以共用的兩按鈕確認窗詢問是否結束工作階段。
- `tags`:

## 職責與邊界

在一個專用緩衝區提供互動終端的標題、輸入、選取、捲動、尺寸與關閉確認。呼叫端負責授權、顯示或收合窗格、啟停整個工具及釋放緩衝區。只在使用者要求開啟後載入。

## 資料流

```mermaid
flowchart LR
    Show[已授權的空白窗格] --> View[標題與按鍵]
    View --> Session[終端工作階段]
    Focus[重新聚焦] --> Keys[重讀動作鍵位]
    Keys --> View
    Size[顯示或尺寸改變] --> Session
    View --> Clipboard[複製與貼上]
    View --> Action[保留的工作台動作]
    View --> Ask[確認關閉]
    Ask -->|取消| View
    Ask -->|確定| Stop[停止]
    Session -->|自行退出| Notify[通知呼叫端]
    Stop --> Notify
    View -->|收合| Notify
```

## 介面與資料

[操作介面](traceforge-terminal-view.el) 公開下列函式，名稱均以 `traceforge-terminal-view-` 為前綴，使用目前緩衝區。

- `open` 接受專案根目錄、原始碼目錄與通知函式。先進入專用模式並啟用標題，再依顯示尺寸開啟工作階段。只接受已顯示的空白專用緩衝區。啟動失敗時釋放本次資源並保留原錯誤，不送通知。
- 標題左側依序顯示 Terminal、作用中的 Local 分頁和關閉按鈕，右側可收合。標題按鈕作用於被點擊的終端，不要求先取得焦點。收合按鈕通知 `hide`，不停止工作階段。通知函式接受事件與原因，於原緩衝區呼叫。結束時先釋放資源，最後通知一次 `close`，呼叫端可立即刪除緩衝區。正常或確認結束的原因為 nil，連線出錯時提供診斷文字。
- `refresh` 依目前方案重建鍵位，依可見窗格同步尺寸。重新顯示、焦點回到終端時更新。尺寸變動時同步欄列，相同尺寸或未顯示時不送封包。
- `stop` 不要求確認，不通知呼叫端。關閉尚未完成的確認、移除監聽、釋放本次鍵位及終端工作階段。關閉緩衝區時也清理，可重複執行。

## 按鍵

在專用模式內使用 `traceforge-actions-suspend` 的 `keys` 狀態。僅在此緩衝區用優先於一般次要模式的鍵位表，依下列順序合併。其他緩衝區不受影響。

1. Ctrl+C 有選取範圍時複製純文字，否則送中斷。Ctrl+Insert 只複製，沒有選取時不動作。Ctrl+V 和 Shift+Insert 貼上剪貼簿文字，沒有文字時不動作。複製後、送出按鍵或貼上前取消選取。此四鍵固定，個人方案用作單鍵或前綴時在終端內無效。滑鼠可選取文字，滾輪可回看歷史。中鍵和右鍵不動作，未提供右鍵選單。
2. `CloseContent` 的鍵位要求關閉目前終端。預設 Ctrl+F4。只有此處的按鍵改變用途，選單及動作搜尋的 Close Tab 仍操作中央檔案。
3. 保留已註冊的 Terminal、Project、Find、Run 和 Problems 切換、Hide Active Tool Window、Find in Files、Go to Class、Go to File、Go to Symbol、Find Action 及 Settings。以動作識別碼取得目前鍵位，含多鍵組合，解除綁定後不沿用舊鍵。Run、RunClass、Stop、Rerun 本身不保留，除非鍵位另有保留用途，否則送入終端。Alt+F4 保留系統關窗功能。
4. 使用 eat 的鍵位介面轉送文字、方向、導覽及功能鍵。Tab、Enter、Esc、Backspace 和 Ctrl+E 送至 shell。忽略連按 Shift 的專用事件。Esc、連按 Shift、複製後取消選取與實際 IDE 的操作差異待驗收。

## 關閉確認

按下關閉鍵或點擊分頁關閉按鈕時，顯示 `Process 'Local' Is Running` 和 `Do you want to terminate the process 'Local'?`。預設選取 Terminate，另一個按鈕為 Cancel。左右鍵與 Tab 切換，Shift+Tab 反向切換。Enter 和空白鍵執行所選按鈕，Esc 和 Alt+F4 取消。未回應即關閉視為取消。兩個按鈕都可直接點擊。取消後返回來源窗格。確認時只允許停止發出要求的同一工作階段。工作階段自行退出或外部停止時撤回確認，不留下期間失效的操作。

本階段不判斷 shell 是否另有命令執行中，只要連線仍在就先確認。對照本機四款 IDE 的 `TerminalTabCloseListener`、`TerminateRemoteProcessDialog` 和英文文字資源，採用要求確認且無法中斷連線並保留程序時的按鈕與順序。未比對個人確認偏好及實際彈窗畫面。
