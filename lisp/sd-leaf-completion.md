# 程式碼補全

- `parts`:
- `depends`:
    - [補全套件安裝](../scripts/sd-leaf-completion-install.md): 取得專用的 Company 與 Posframe 套件組。
    - [工作台](sd-leaf-workbench.md): 辨識編輯區及分頁，接收停用通知。
    - [語言服務自動啟動](sd-leaf-lsp.md): 取得目前分頁已就緒的服務或原因。
    - [專案信任提示](sd-leaf-trust-ui.md): 辨識連續信任期間與撤銷。
    - [外觀](sd-leaf-appearance.md): 依介面主題與編輯器配色顯示候選。
- `tags`:

## 職責與邊界

在受信任且由 Eglot 接管的 Go 編輯分頁提供基本補全。Company 負責候選管理與子視窗，Eglot 負責查詢、排序資料、插入與附帶編輯。只使用目前文件已核准的語言服務。

## 資料流

```mermaid
flowchart LR
    Auto[收到自動補全要求] -->|無既有清單| Check
    Check -->|自動要求無法完成| Silent[安靜結束]
    Basic[基本補全] --> Check[核對分頁、信任及服務]
    Check -->|可用| Load[啟用套件組]
    Check -->|手動要求不可用| Hint[提示原因]
    Load --> Query[向 Eglot 取得候選]
    Query --> Match[核對查詢時的文件與游標]
    Match -->|有效| List[顯示候選清單]
    List -->|繼續輸入| Query
    List -->|選定| Validate[再次核對]
    Validate -->|有效| Apply[一起套用文字與附帶編輯]
    Match -->|過期| Stop[取消並隱藏]
    Validate -->|過期| Stop
    List -->|取消或失去使用資格| Stop
```

## 介面與資料

- [補全模組](traceforge-completion.el) 由程式開發模組延後載入。`traceforge-completion-basic` 在編輯區發起要求，`traceforge-completion-stop` 收回本模組啟用的功能。
- `traceforge-completion-auto` 在輸入停頓後透過 Company 的閒置補全流程查詢並顯示候選。不重開已顯示的清單。自動要求缺少套件、服務失效、沒有候選或等候逾時皆不打斷編輯。
- 啟用前排除套件組的背景原生編譯。保留 `package-user-dir`，依序讀入專用子目錄的兩個套件描述檔，再啟用 Company。用 package.el 與 use-package 載入，不掃描其他套件。只在符合條件的分頁啟用本地模式。既有其他補全設定不作為查詢來源。
- 在語言服務等待回覆前先顯示已輸入的文字。有新輸入時取消舊請求。確認文件版本、游標、視窗與服務仍有效才顯示或套用。失焦、切換分頁、斷線、撤銷信任或停止時清除候選。點擊候選子視窗時保留原編輯情境。
- 上下鍵和翻頁鍵移動選取，Esc 或 Ctrl+G 取消。單擊選取，雙擊或 Enter 插入，Tab 取代。其他工作台快捷鍵維持原用途。
- 插入時，若同時收到插入和取代範圍，將候選副本的插入範圍交給 Eglot。取代或缺少任一範圍時沿用原編輯。文字與同檔案的附帶編輯一起復原，失敗時撤回整次變更並還原原游標位置。

## 限制與錯誤

- 手動操作缺少套件時提示安裝方法。服務不可用、沒有候選或查詢逾時時提示原因。輸入取消舊請求時不顯示空結果提示。查詢等待上限為三秒。
- 已排定的計時器在等待期間遇到輸入法開始組字，仍可能顯示先前的候選。工作台無法據輸入法的開啟狀態區分注音組字和英數輸入。
- Windows 版 Emacs 31.1 的候選子視窗在編輯區保留焦點時，現有設定無法同時接收點擊與滾輪。保留點擊，滾輪暫不支援。
- 插入範圍依賴 GNU Emacs 31.1 內建 Eglot 的 `eglot--lsp-item` 屬性。變更版本須重新驗證。不提供型別比對補全、參數提示或片段展開。
