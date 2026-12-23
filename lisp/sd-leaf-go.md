# Go 編輯

- `parts`:
- `depends`:
    - [Go 編輯套件安裝](../scripts/sd-leaf-go-install.md): 取得指定版本的套件目錄與檔案。
- `tags`:

## 職責與邊界

在本機編輯 Go 程式碼與模組定義。提供語法標色、縮排、行註解及文件符號來源。移除套件的 Go 選單和快捷鍵，保留 Index 選單，沿用工作台鍵位。註冊時不連網安裝，不啟動語言服務或專案工具。

## 資料流

```mermaid
flowchart LR
    Start[註冊] --> Package[啟用指定套件的自動載入規則]
    Package -->|成功| Ready[等候開啟檔案]
    Package -->|套件缺失或無法啟用| Plain[登記純文字備援]
    Ready -->|Go 程式碼| Source[Go 編輯模式]
    Ready -->|模組定義| Mod[Go Mod 模式]
    Plain -->|開啟 Go 程式碼| Notice[保留原文並提示一次]
```

## 介面與資料

- [Go 模組](traceforge-go.el) 提供 `traceforge-go-register`。每個工作階段在開啟初始檔案前呼叫一次。無參數，呼叫端不依賴回傳值。
- 從 `package-user-dir` 下的 `go-mode-1.6.0` 啟用自動載入規則，不掃描其他套件。第一次需要對應模式時才載入主程式。排除該目錄的背景原生編譯。
- `.go` 使用 `go-mode`，`go.mod` 使用 `go-dot-mod-mode`。安全預覽和略過使用者外掛時都可用。`.go` 的鍵位表繼承 `prog-mode`。

## 限制與錯誤

- 未安裝、描述檔損壞或無法註冊 `go-mode` 自動載入函式時，`.go` 和 `go.mod` 可用純文字開啟。只有首次開啟 `.go` 會說明原因及安裝方式。主程式載入錯誤由 Emacs 回報。安裝或修復後須重新啟動工作台。
- 套件目錄必須可信。開檔時不驗證安裝摘要。檢查 1.6.0 版原始碼，模式直接加入 `electric-indent-functions` 與 `before-change-functions` 掛鉤，並透過 imenu 在 `menu-bar-update-hook` 登記 Index 選單更新函式，不自動呼叫 `godef` 或 `gofmt`。使用者仍可自行呼叫套件命令。
- `go-mode` 會載入 `ffap`。工作台預先將尚未設定的 C 與 C++ 標頭目錄清單設為空，避免首次開檔時偵測 `gcc`、`g++`。
- 沿用上游檔名規則，名稱以 `go.mod` 結尾的其他檔案也可能進入 Go Mod 模式。`go.work` 維持純文字。不處理建置、補全、重構或跨檔語意分析。
