# 程式碼修改

- `parts`:
    - [編輯路徑檢查](../../lisp/sd-leaf-edit-paths.md): 一次檢查所有編輯目標的本機路徑及信任範圍，攔下不合格的文件。
    - [編輯回應驗證](../../lisp/sd-leaf-edit-response.md): 解析文字建議，核對版本並換算全文範圍。
    - [背景目標準備](../../lisp/sd-leaf-edit-targets.md): 核對目標路徑，等待背景分頁加入原服務，清理暫開分頁。
    - [語言服務編輯](../../lisp/sd-leaf-workspace-edit.md): 核對分頁與快照，必要時重查建議和路徑，交付整批編輯。
    - [純 Java 來源目錄涵蓋](../../lisp/sd-leaf-java-coverage.md): 核對可能含有舊名稱的 Java 檔案是否都在服務已知的來源目錄內。
    - [符號重新命名](../../lisp/sd-leaf-rename.md): 在游標處更改名稱，更新服務辨識的用法。
    - [快速修正](../../lisp/sd-leaf-quick-fix.md): 列出目前位置可用的修正，套用選取的文字修改。
    - [快速修正重查](../../lisp/sd-leaf-fix-recheck.md): 準備未開啟的目標，重新取得並比對完整修改。
    - [程式碼格式化](../../lisp/sd-leaf-reformat.md): 依選區要求全檔或選段格式化，核對並套用單檔修改。
    - [整理匯入](../../lisp/sd-leaf-optimize-imports.md): 要求服務整理目前檔案的匯入。
    - [Java 匯入檢查](../../lisp/sd-leaf-imports-java.md): 核對整理前後的匯入與正文，攔下可能仍在使用的匯入遭移除的建議。
    - [Go 匯入檢查](../../lisp/sd-leaf-imports-go.md): 核對路徑、別名和同版診斷，找出尚未確認可移除的匯入。
- `depends`:
    - [工作台與信任](bd-tree-workbench.md): 取得編輯分頁、選取、專案信任、彈窗與整批文字套用能力。
    - [搜尋與預覽](bd-tree-search.md): 使用文字搜尋檢查純 Java 來源目錄的涵蓋範圍。
    - [語言服務與專案匯入](bd-tree-languages.md): 取得有效連線、服務回覆與失效通知，重查時確認仍由原服務接管。
- `tags`:

## Table of Contents

- [鍵位與服務能力](#鍵位與服務能力)
- [編輯流程](#編輯流程)
- [組合與資料流](#組合與資料流)

---

## 鍵位與服務能力

- 四款本機產品 2026.3.2 的 Windows 預設鍵位表 `keymaps/$default.xml` 對以下動作指定相同按鍵。IDEA 與 GoLand 的 Windows copy 沿用這四個綁定。這是編輯區的鍵位基準，未驗收實體鍵盤與畫面。DataGrip 的資料庫物件操作另行驗收。

| 動作 | Windows 鍵位 | JDT LS 1.61.0 | gopls 0.22.0 | basedpyright 1.40.3 |
| --- | --- | --- | --- | --- |
| RenameElement | Shift+F6 | 跨檔修改 | 跨檔修改 | 跨檔修改 |
| ShowIntentionActions | Alt+Enter | 宣告快速修正 | 宣告快速修正 | 回傳文字修正 |
| ReformatCode | Ctrl+Alt+L | 全檔與選段 | 全檔 | 未宣告 |
| OptimizeImports | Ctrl+Alt+O | 回傳待解析動作 | 回傳文字修改 | 宣告，範例未回傳動作 |

- 表中記錄原生 Emacs 的 Eglot 連線對小型雙檔範例的回應。三者均回傳重新命名範圍及兩份文件的修改。全檔格式化查過結果，選段只核對能力宣告。查詢快速修正及整理匯入時未附診斷。這些結果只代表當時的服務回覆。工作台已接入符號重新命名、快速修正、格式化及整理匯入。

- 預期由同一動作接收快捷鍵、搜尋與選單操作。依現有連線決定能否提供建議，缺少能力或沒有適用結果時提示原因。操作須保留未儲存內容，跨檔修改須整批成功，並提供一起復原的入口。拒絕服務主動要求改檔、執行命令或變更檔案結構。

[回到目錄](#table-of-contents)

---

## 編輯流程

- *符號重新命名*以原地輸入為優先。一般符號按 Enter 後直接套用通過檢查的整批修改，Esc 取消。參考 [IDEA 的預覽選項](https://www.jetbrains.com/help/idea/rename-refactorings.html)、[GoLand 的原地改名](https://www.jetbrains.com/help/go/rename-refactorings.html)及 [PyCharm 的套用與確認](https://www.jetbrains.com/help/pycharm/rename-refactorings.html)。需要改檔名或目錄的操作先拒絕。下一項缺口為 Java 公開類別與檔名一起重新命名，另待補上預覽、其他選項及衝突處理。

- *快速修正*的操作以 [IDEA](https://www.jetbrains.com/help/idea/intention-actions.html)、[GoLand](https://www.jetbrains.com/help/go/intention-actions.html)、[PyCharm](https://www.jetbrains.com/help/pycharm/intention-actions.html) 與 [DataGrip](https://www.jetbrains.com/help/datagrip/intention-actions.html) 的 Alt+Enter 清單為基準。以 Enter 或點擊確認。目前可從編輯器右鍵選單開啟，可套用同一服務已接管的工作台分頁文字修改。沒有選區且游標處無錯誤時，最多補查同一行的三個錯誤。需要解析的建議涉及未開啟的文件時，可在背景開檔重查，兩次完整修改相同才套用。直接附修改的建議仍須預先開啟所有目標。完整意圖動作、子選單及預覽仍有差異。

- *程式碼格式化*以 [IDEA](https://www.jetbrains.com/help/idea/reformat-and-rearrange-code.html)、[GoLand](https://www.jetbrains.com/help/go/reformat-and-rearrange-code.html)、[PyCharm](https://www.jetbrains.com/help/pycharm/reformat-and-rearrange-code.html) 和 [DataGrip](https://www.jetbrains.com/help/datagrip/reformat-and-rearrange-code.html) 的 Code → Reformat Code 及 Ctrl+Alt+L 為基準。只對目前編輯分頁操作。有選區時要求選段格式化，服務不支援時提示原因，不改為全檔格式化。沒有選區時要求全檔格式化。專案樹、選項視窗與只格式化變更行仍待實作。

[回到目錄](#table-of-contents)

---

## 組合與資料流

```mermaid
flowchart TB
    accTitle: 程式碼修改的資料流
    accDescr: 依語言服務能力取得文字建議，核對所有目標後才交給編輯器。
    Intent["command.#lt;intent#gt;"] -->|文件與範圍| Service["service.#lt;capability#gt;"]
    Service -->|候選文字修改| Check["validation.#lt;response#gt;"]
    Check -->|核准範圍| Target["target.#lt;document#gt;"]
    Target -->|重查快照| Check
    Check -->|全部核對通過| Batch["edit.#lt;batch#gt;"]
```

[回到目錄](#table-of-contents)

---
