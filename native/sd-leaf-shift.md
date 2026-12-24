# 連按 Shift

- `parts`:
- `depends`:
    - [工作台](../lisp/sd-leaf-workbench.md): 確認主視窗及停用時間。
- `tags`:

## 職責與邊界

讓 Windows 原生工作台辨識兩次獨立按放 Shift，交由 Emacs 目前的鍵位表執行命令。限本行程主視窗所屬的 GUI 執行緒。不得修改訊息、攔截系統輸入、記錄按鍵內容或讀取組字文字。安裝須由使用者明確執行。

## 資料流

```mermaid
flowchart LR
    Build[本機編譯] --> Verify[核對摘要] --> Runtime[專用目錄]
    Runtime --> Start[啟用時核對版本和摘要]
    Start --> Window[前景工作台]
    Window -->|兩次按放完成| Signal[單次通知]
    Signal --> Context[核對操作情境]
    Context -->|有綁定| Input[Emacs 輸入佇列]
    Stop[停用或結束] --> Release[解除監看與關閉管道]
```

## 介面與資料

- [安裝命令](install-shift.ps1) 使用 PowerShell 7.6、指定的 GCC 15.2.0 x86_64-w64-mingw32 與 GNU Emacs 31.1 標頭。只接受完整路徑。暫存建置結果及安裝副本都須符合指定 SHA-256。位置為 `%LOCALAPPDATA%\TraceForge\native\<摘要>\traceforge-shift.dll`，不覆蓋異常內容。
- [手勢適配](traceforge-shift.el) 的 `traceforge-shift-start` 與 `traceforge-shift-stop` 啟用及停用通知。啟用時從 `user-emacs-directory` 取得專用目錄。缺檔僅寫入訊息紀錄，已安裝但無法使用時顯示原因。僅限 64 位元 Windows GNU Emacs 31.1、支援動態模組且管道使用 msvcrt.dll 的版本。
- [視窗通知](traceforge-shift.c) 只觀察已從本執行緒取出的訊息。各次按放及兩次之間的間隔上限都是 300 毫秒。第一次按放已完成後，若等候超時，下一次有效按下會成為新手勢的起點。其他鍵後須等至少 100 毫秒，Esc 與 Tab 例外。時限參考 [JetBrains 公開的修飾鍵處理](https://github.com/JetBrains/intellij-community/blob/master/platform/platform-impl/src/com/intellij/openapi/keymap/impl/ModifierKeyDoubleClickHandler.kt#L418-L519)，未比對本機各產品的實際時間邊界。
- 長按重複、左右 Shift 重疊、其他修飾鍵、插入其他鍵、滑鼠按鍵或滾輪會取消辨識。每次按放時都要求前景和焦點在工作台主視窗，排除原生選單、視窗移動或縮放和輸入法組字。只檢查當下狀態，無法識別兩次事件間離開又返回的焦點。
- 通知只傳固定訊號，前次未消費時不再發送。只在原工作台仍被選取、無小緩衝區輸入、無待處理輸入或未完成的連續鍵，且有可用命令時排入單獨的 `<traceforge-double-shift>`。

[手勢量測](sd-leaf-shift-perf.md)記錄按放完成至開窗的延遲及安裝前後的啟動差異。

## 組建核對

使用 Scoop 的 GCC 15.2.0 和官方 Emacs 31.1 標頭，在兩個獨立目錄建置的 SHA-256 相同，均為 `8C6E46A07BE6D53FA5C9039FB2DDA57D37EF47B66C2502E8B7CBA9DDF295E8A9`。以 `objdump.exe -p` 核對相依程式庫為 IMM32.dll、KERNEL32.dll、msvcrt.dll 及 USER32.dll。更新模組或工具鏈時應重做核對，連同[適配程式](traceforge-shift.el)的摘要一起更新。

## 限制

- 專用目錄由使用者管理。摘要檢查無法防止其他程式同時改寫檔案。卸下監看後，Emacs 已載入的模組仍保留到行程結束。
- 無法在 Settings 的按鍵擷取欄直接連按 Shift。搜尋已開啟時再連按的行為、實體鍵盤、Shift 加滑鼠點擊及其他輸入法待比對。
