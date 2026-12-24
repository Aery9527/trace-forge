# Maven 操作

- `parts`:
- `depends`:
    - [動作與快捷鍵](sd-leaf-actions.md): 登記同步與重新載入，查詢目前方案的按鍵。
    - [工作台](sd-leaf-workbench.md): 取得工作台根、已開啟的文件、編輯區及停止通知。
    - [專案信任提示](sd-leaf-trust-ui.md): 核對本次信任期間並撤銷過期的提示。
    - [共用彈窗](sd-leaf-popup.md): 管理確認視窗的焦點、取消與關閉。
    - [語言服務自動啟動](sd-leaf-lsp.md): 按需載入 Java 模組、重新檢查分頁及接收狀態更新。
    - [Java 工作區檢查](sd-leaf-java-workspace.md): 取得待確認的匯入選項，確認本次許可。
    - [Java 語言服務](sd-leaf-java-lsp.md): 要求重新載入與取得匯入狀態。
- `tags`:

## 職責與邊界

提供 Maven 離線載入、同步與重新載入的工作台操作。啟用時只登記入口和監聽，不讀取專案、不載入 Java、不直接操作 Eglot 或外部行程。

## 資料流

```mermaid
flowchart LR
    Detect[收到待確認選項] --> Banner[顯示可略過的 Load 提示]
    Banner -->|按下 Load| Check[檢查工作台及檔案]
    Action[同步或重新載入動作] --> Check
    Check -->|不適用| Hint[提示原因]
    Check -->|尚未許可| Confirm[顯示實際選項與執行風險]
    Confirm -->|取消| Editor[回到編輯區]
    Confirm -->|確認仍有效| Start[記錄許可並重查 Java 分頁]
    Check -->|已許可| Reload[要求服務重新載入]
    Start --> State[顯示匯入狀態]
    Reload --> State
    Revoke[撤銷信任或停用] --> Clear[收起提示和確認視窗]
```

## 操作目標

- 已信任且語言服務開啟時，第一次由 Java 分頁辨認根 POM 後提供可點擊的 Load 提示，不搶走編輯焦點。每個信任期間相同選項只提示一次。忽略後仍可用動作搜尋或快捷鍵載入。
- 依本機 IDEA 2026.3.2 的 `ExternalSystemActions.xml`，`ExternalSystem.ProjectRefreshAction` 使用 Ctrl+Shift+O，`Windows copy` 沿用預設。提供 Sync Maven Changes、Sync All Maven Projects 與 Reload All Maven Projects。三個入口共用動作表。下拉選單待 Maven 工具窗接入，不新增主選單位置。
- 操作前確認信任、語言服務與專案內 Java 分頁。沒有 Java 分頁時提示先開啟一份。工作台內有未儲存的 `pom.xml` 時提示先儲存，不自行寫檔。初次操作核對工作區選項，不因選取搜尋結果直接啟動服務。
- 確認視窗列出專案、實際儲存庫路徑及鏡像識別，沒有鏡像時顯示「未設定」。明示離線匯入仍可能執行專案外掛、建立 `target` 並寫入儲存庫，不能當作沙箱。提供載入與取消，Esc 等同取消。取消或上下文失效不授權、不啟動。
- 確認後透過協調器重查 Java 分頁。已載入時三個動作都通知服務更新根 POM，尚未區分 IDEA 的增量同步與完整重新載入。顯示匯入、未納入、缺件或無法確認等狀態。不跳至錯誤檔或更換分頁。
- 撤銷信任、變更工作台或停用時移除過期提示與確認視窗。停用時解除監聽及動作，關閉 Maven 辨認，撤銷許可，停止 Maven 服務及相關檢查。恢復拒絕 `pom.xml` 的行為，不停止純 Java、Go 或 Python。

## 範圍與驗收

- 首次僅支援已有本機儲存庫、開啟 Java 來源檔、根 POM 的工作台。重開視窗需重新確認，完整工具窗、連網下載、公司鏡像和認證均另行驗收。
- 在 Windows 原生 GUI 核對鍵位、動作搜尋、滑鼠、取消、焦點與信任撤銷。按鍵處理、收到回覆至重繪的 P95 上限各為 50、150 毫秒，單次停頓上限 150 毫秒。另列匯入與服務等待時間。
