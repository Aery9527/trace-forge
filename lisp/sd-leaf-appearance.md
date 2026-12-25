# 介面與編輯器外觀

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

在同一個 Emacs 工作階段分別套用介面主題、編輯器配色、編輯字型與點數。
介面主題提供主視窗、工具視窗、分頁、選取、警告提示與狀態列色彩。編輯器管理文字、游標、目前行、行號、選取與語法色。
目前行只套用編輯器配色的背景，保留一般文字和各語法類別的前景色。切換或預覽介面主題時，編輯器目前行與工具視窗的選取色互不影響。
保留繁中字型回退。介面控制項的配置、產品選擇及設定保存由其他模組負責。

## 資料流

```mermaid
stateDiagram-v2
    [*] --> Applied: 載入預設
    Applied --> Applied: 直接套用
    Applied --> Preview: 預覽
    Preview --> Preview: 調整預覽
    Preview --> Applied: 確認目前效果
    Preview --> Applied: 取消並還原原始外觀
```

## 介面與資料

[外觀控制](traceforge-appearance.el) 提供目前外觀、可用方案、套用、預覽、確認與取消。
目前外觀包含預覽中可見的值。初始採用 IntelliJ IDEA 及 GoLand 的 Islands Dark 介面和 Darcula-Aery 配色。
頂端工具列和狀態列採用同一視窗底色。介面可切換 Islands Dark 與 Islands Light。編輯器另提供 Islands Dark 與 Light。
`traceforge-appearance-warning-banner` 與 `traceforge-appearance-warning-link` 分別提供警告文字及連結的配色。兩者共用底色，跟隨介面主題預覽與復原，前景與底色的對比均至少為 4.5 比 1。
`traceforge-appearance-warning-icon` 只提供介面主題的警告圖示前景色，不覆蓋所在區域的底色。
初始字型依序選用已安裝的 JetBrains Mono、Consolas，缺少兩者時沿用 Emacs 預設字型。
使用者可獨立指定本機已安裝的編輯字型和正整數點數。省略的項目維持原值。

在 Windows 原生視窗首次套用外觀時，若已安裝 Segoe UI Emoji，就把它加在既有表情字元候選字型之後。縮放只套用到該字型，倍率為 0.81。未縮放時，含表情字元的行高會增加，使終端末行偏離底部。此設定只在目前的 Emacs 行程生效，不隨預覽取消或外觀還原撤回。缺少字型時沿用原有顯示方式。設定失敗時恢復原有縮放、提示原因並繼續套用外觀。每個行程只嘗試一次。

本機在 200% 縮放下以 Consolas 9、10、14 點驗證。其他字型與螢幕縮放比例尚未驗證。組合字元不保證完整顯示，連續多個表情字元時，欄位不保證完全對齊。

### 終端色盤

`traceforge-appearance-ansi-0` 至 `traceforge-appearance-ansi-15` 提供八個普通色與八個高亮色的前景色，隨編輯器配色套用、預覽及還原。單改介面主題不改變色盤。

以本機四款 IDE 2026.3.2 的 `DefaultColorSchemesManager.xml` 中 `BLOCK_TERMINAL_*` 為準。Light 沿用 Default，Islands Dark 沿用 Darcula，Darcula-Aery 採 Darcula 原色搭配黑底。依 `TerminalUiUtils` 的一般文字對比規則預先計算，對比不足 4.5 比 1 時，每次將各色分量往黑或白移動剩餘距離的 10%，向上取整。深色配色的索引 0 例外，保留純黑供黑底白字與白底黑字共用。

例如在 Light 白底上，亮黃從 `#d4bb00` 調成 `#7b6c00`，青色為 `#007a80`。兩個深色配色的亮黃與青色分別為 `#ffec1a` 和 `#47ccbd`。這些值依內建設定推算，未比對個人終端覆寫或實際 IDE 畫面。

## 限制與錯誤

- 所有視窗共用單一外觀，在 Emacs 主執行緒依序處理。重複套用相同值不改變結果。
- 連續預覽以目前效果為基礎，取消時回到第一次預覽前。預覽中不得直接套用。沒有預覽時確認或取消均維持原狀。
- 未知方案、無效欄位、找不到字型或套用錯誤須回報原因。失敗時維持操作前的已套用值、預覽及可見外觀。
- 內建方案只提供對應的 Emacs 色彩與字型設定。語言特有的語意標色與完整 IDE 外觀仍需分別驗收。
