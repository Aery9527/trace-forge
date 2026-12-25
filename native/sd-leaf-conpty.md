# 本機終端連線

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

[連線程式](traceforge-conpty.c) 每次只管理一個 Windows 虛擬主控台（ConPTY）及其 PowerShell。啟動前確認系統提供建立、調整大小和關閉 ConPTY 的能力。只支援 64 位元 x86 Windows。信任與專案範圍由呼叫端判斷。連線程式不解析終端畫面、不記錄輸入，不接受自訂啟動命令。

```mermaid
flowchart LR
    Input[標準輸入] -->|首次啟動| Session[專屬主控台]
    Session --> Shell[PowerShell]
    Input -->|鍵盤資料及尺寸| Session
    Shell -->|終端輸出| Session
    Session -->|同步讀取| Output[標準輸出]
    Session -->|連線錯誤| Error[標準錯誤]
```

## 封包與程序

標準輸入為連續封包。首位元組為 ASCII 種類，接著是四位元組無號內容長度及 1 至 65536 位元組內容。所有整數皆低位元組在前。可分段或合併送達。尺寸依序為欄數和列數，各占兩位元組，範圍 1 至 32767。

| 種類 | 內容 |
| --- | --- |
| S | 第一包且只傳一次。尺寸、一位元組旗標、UTF-8 執行檔路徑、一個零位元組、UTF-8 工作目錄。 |
| D | 原樣轉送到主控台的輸入位元組。 |
| R | 新尺寸。 |

- 兩個路徑都須是含磁碟機代號的完整路徑。只接受存在的 `powershell.exe` 或 `pwsh.exe` 及存在的目錄。啟動前清除 Emacs 加入的 `EM_PARENT_PROCESS_ID`。清空連線程式的標準控制代碼，避免 shell 讀到封包或越過虛擬主控台輸出。建立 shell 時不繼承連線程式的任何控制代碼，確保連線結束時管線立即關閉。
- 旗標 0 沿用個人設定，通常不加啟動參數。旗標 1 僅供隔離測試，以固定的 `-NoLogo -NoProfile -NoExit -Command` 執行內建的停存歷史命令。
- Windows PowerShell 5.1 啟動時可能把目錄名視為萬用字元模式。例如同層有 `A` 和 `[A]` 時，指定後者會進入前者。因此只在 `powershell.exe` 的工作目錄含 `[`、`]` 或反引號時，以 `-NoExit -Command` 執行固定的 `Microsoft.PowerShell.Management\Set-Location -LiteralPath ([Environment]::CurrentDirectory) -ErrorAction Stop`。路徑不會串入命令。旗標 0 在載入個人設定後執行，會取代當中以 `Set-Location` 切換的位置。旗標 1 在停存歷史後執行。此修正不影響 `pwsh.exe`。
- Windows PowerShell 5.1 位於含方括號的目錄時，實測以相對路徑執行 `Test-Path -LiteralPath` 仍可能回傳 `False`。這是 shell 的行為，連線程式不處理。
- 拒絕順序、種類、長度、尺寸、旗標、路徑或 UTF-8 路徑編碼錯誤，包括多餘零位元組和截斷的封包。連線失敗以非零狀態退出，在可寫的標準錯誤輸出一行 UTF-8 原因。標準輸出只傳終端資料。

## 結束與限制

輸入和輸出並行。shell 結束時繼續讀取剩餘輸出並關閉主控台，正常完成時一律回傳 0，不傳遞 shell 的結束碼。收到完整啟動封包前或在封包中途關閉輸入視為失敗。啟動後在封包間關閉輸入則正常結束。

從讀到輸入結尾或 shell 結束起，須在 10 秒內完成關閉，包括仍有背景命令的情形。逾時即以非零狀態退出並回報原因。標準輸出寫入失敗即結束連線。

呼叫端須持續讀取標準輸出。放棄連線時，須同時關閉輸入與輸出，或直接終止連線程式。輸出堵塞時只關閉輸入，不保證結束。

以專屬工作物件（Job Object）管理 shell。即使連線程式被強制結束，也須結束 shell。仍附掛此主控台的其他命令隨主控台關閉而結束，不強制終止另開視窗或主控台且已獨立的程式。自行忽略關閉通知或脫離主控台的程式不保證結束。

## 安裝

[安裝命令](install-conpty.ps1) 使用 PowerShell 7.6 和完整路徑指定的 x86_64-w64-mingw32 GCC 15.2.0。從獨立目錄以 `-std=c11 -O2 -Wall -Wextra -Werror -static-libgcc -s -Wl,--no-insert-timestamp` 建置。原始碼指定 `_WIN32_WINNT=0x0A00` 及 `NTDDI_VERSION=0x0A000006`，讓工具鏈提供 ConPTY 宣告。

建置與安裝副本均須符合[發行摘要](conpty.sha256)。安裝至 `%LOCALAPPDATA%\TraceForge\native\<SHA-256>\traceforge-conpty.exe`。若目標內容異常則保留並報錯。使用者須保護專用目錄，摘要無法防止其他程式同時改寫檔案。
