# 工作區啟動

- `parts`:
- `depends`:
    - [文字搜尋](../lisp/sd-leaf-text-search.md): 在全域導覽前載入 ripgrep 定位功能。
    - [文件符號](../lisp/sd-leaf-symbols.md): 在全域導覽前載入已開啟文件的符號查詢。
    - [共用彈窗](../lisp/sd-leaf-popup.md): 在全域導覽前載入子視窗管理功能。
    - [全域導覽](../lisp/sd-leaf-search.md): 將專案搜尋、動作與最近檔案加入核心動作。
    - [命中預覽](../lisp/sd-leaf-text-preview.md): 在跨檔搜尋前載入摘要、預覽和核對功能。
    - [Find 工具窗](../lisp/sd-leaf-find-window.md): 在跨檔搜尋前啟用結果樹與預覽入口。
    - [跨檔搜尋](../lisp/sd-leaf-find-in-path.md): 將 Find in Files 加入核心動作。
    - [檔內尋找](../lisp/sd-leaf-find.md): 將尋找與取代加入核心動作。
    - [擴充套件](../lisp/sd-leaf-plugins.md): 依已還原的啟用選擇載入可信套件。
    - [設定](../lisp/sd-leaf-settings.md): 註冊設定視窗入口並嘗試還原使用者偏好。
    - [工作台](../lisp/sd-leaf-workbench.md): 將專案與初始檔案交給主視窗。
    - [動作與快捷鍵](../lisp/sd-leaf-actions.md): 啟用工作階段的鍵位方案。
    - [文字編輯](../lisp/sd-leaf-editing.md): 安裝編輯動作。
    - [外觀](../lisp/sd-leaf-appearance.md): 為新工作階段套用初始介面主題和編輯器配色。
- `tags`:

## 職責與邊界

在 Windows 以 PowerShell 7.6 以上開啟新的 GNU Emacs 30 以上原生 GUI 行程。
每次啟動都保留指定的專案根目錄。未指定專案時使用目前的檔案系統目錄。
可開啟既有初始檔案。相對檔名以專案為基準，正規化後不得超出專案目錄。外部檔案須給完整絕對路徑。
拒絕磁碟機相對路徑及以單一分隔符開頭的路徑。路徑檢查不解析連結或 junction，無法提供沙箱隔離。
未指定檔案時聚焦專案樹，指定檔案時聚焦編輯區。工作台布局、鍵位和語言服務另行管理。

## 資料流

```mermaid
flowchart LR
    Request[目錄與可選檔案] --> Launcher[啟動器]
    Launcher -->|啟動前失敗| Error[診斷與非零結束碼]
    Launcher -->|建立行程| Session[獨立 GUI]
    Session --> Cache[選擇核心模組來源]
    Cache -->|整組位元組碼或原始碼| Appearance[外觀]
    Appearance --> Keys[啟用快捷鍵與文字編輯]
    Keys -->|初始化成功| Project[工作台與專案目錄或檔案]
    Project --> Find[啟用檔內尋找]
    Find -->|啟用失敗| Alert
    Find --> Symbols[載入文件符號]
    Symbols -->|載入失敗| Alert
    Symbols --> Text[載入文字搜尋]
    Text -->|載入失敗| Alert
    Text --> Popup[載入共用彈窗]
    Popup -->|載入失敗| Alert
    Popup --> Search[啟用全域導覽]
    Search -->|啟用失敗| Alert
    Search --> Preview[載入命中預覽]
    Preview -->|載入失敗| Alert
    Preview --> Window[啟用 Find 工具窗]
    Window -->|載入或啟用失敗| Alert
    Window --> Path[啟用跨檔搜尋]
    Path -->|啟用失敗| Alert
    Path -->|核心動作就緒| Settings[還原個人偏好]
    Settings -->|偏好有效且允許載入| Plugins[載入已啟用的本機擴充]
    Plugins -->|失敗| Notice
    Settings -->|偏好無效| Notice[提示原因並保留工作台]
    Project -->|載入失敗| Alert
    Appearance -->|套用失敗| Alert
    Keys -->|啟用失敗| Alert
    Session -->|初始化失敗| Alert[顯示錯誤]
```

## 介面與資料

- [PowerShell 啟動入口](start.ps1) 接受字面路徑，含繁體中文、空白、方括號與目錄尾端分隔符。指定 Emacs 安裝目錄時只用該處的 `bin/emacs.exe`。未指定時依序尋找 TraceForge 專用的 `emacs-31.1` 與 PATH 中的 `emacs.exe`。
- [Emacs 初始化](bootstrap.el) 以使用者本機的 TraceForge 目錄隔離設定、套件、快取、備份與自動儲存。將啟動使用的 PowerShell 執行檔位置提供給工作台。顯示工作區名稱，使用 UTF-8 讀取繁體中文。
- 初始化只按固定清單與順序載入核心模組。位元組碼保存在 `cache/byte-code/`。快取鍵涵蓋格式版本、Emacs 版本、系統組態、清單順序、檔名與全部原始碼內容。整組位元組碼須完整，並符合保存的 SHA-256 總摘要。
- 新鍵由同一套 Emacs 在獨立的暫存目錄批次編譯核心副本，完成整組後才發布。同鍵同時啟動時可共用先完成且通過檢查的結果。核心快取不觸發背景原生編譯。

- 啟動器從 PATH 尋找 Emacs 時及 Emacs 初始 `exec-path` 只採用含磁碟機與根分隔符或完整 UNC 共用名稱的目錄，保留原順序。開啟初始檔案前就排除空白與相對項目。指定的完整目錄須自行信任，即使在專案內也不排除。這不改寫 PATH，也不改變子程式自行尋找工具的方式。

## 限制與錯誤

- 編譯超過 15 秒時結束本次啟動的編譯行程，整組改用原始碼。編譯失敗、逾時或同鍵已由其他行程發布時，清除本次的暫存目錄。若異常結束留下暫存目錄，可隨快取一併清除。
- 快取與安裝目錄均須可信。摘要只用來檢查內容是否改變。既有快取不完整、損壞或無法建立新快取時，在 `*Messages*` 說明原因，整組改用原始碼。損壞時須列明完整目錄路徑及清除方式。舊快取保留，關閉所有工作階段後可清除 `cache/byte-code/`。
- 一旦開始載入模組，載入錯誤依原有初始化失敗方式顯示，不切換來源。
- TraceForge 安裝目錄與 LOCALAPPDATA 路徑須能以 Windows 系統字碼頁表示。Emacs 本身安裝在超出字碼頁的路徑尚未驗證，建議也遵循此限制。
- 選定執行檔缺少版本資訊或檔案主版本低於 30 時，啟動前報錯，不改用其他版本。
- 僅接受既有資料夾與一般檔案。無效路徑、找不到執行檔或無法建立行程時，啟動器回報錯誤，不會重試。成功僅表示行程已建立。
- 開啟檔案前停用 Emacs 內建版本控制後端的自動偵測，初始開檔與後續開檔都不自動查詢版本控制狀態。停用目錄與檔案區域設定，不載入或覆寫個人 Emacs 設定。初始化錯誤須顯示於 GUI。工作台建立後，依序啟用檔內尋找、載入文件符號、載入文字搜尋、載入共用彈窗、啟用全域導覽、載入命中預覽、啟用 Find 工具窗、啟用跨檔搜尋，不要求啟動時已安裝 ripgrep。核心動作就緒後啟用設定入口並讀取個人設定。不同情境允許完整按鍵相同，編輯區優先採用編輯動作。同一情境的鍵位衝突或跨情境的前綴衝突會拒絕整份設定，提示衝突動作及按鍵，保留原設定檔與預設工作台。設定檔損壞不得阻斷啟動。
- 核心設定還原後載入已啟用的本機擴充，更新工具入口。單一外掛出錯仍保留工作台及其他可用外掛。啟動器的 `-NoPlugins` 只在本次略過外掛，不更動已保存的設定。
- 重複啟動建立不同工作階段，共用同一使用者的 TraceForge 儲存空間。不協調多個行程的同時編輯。
