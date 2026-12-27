# Git 提交訊息

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

[提交訊息模組](traceforge-git-message.el)提供多行純文字草稿。呼叫端管理焦點、顯示位置、保留與釋放時機。編輯草稿不會呼叫 Git，也不會變更檔案勾選。

```mermaid
flowchart TB
    Start["開啟 Commit"] --> Draft["建立多行草稿"]
    Draft --> Edit["編輯草稿"]
    Edit --> Read["取得純文字"]
    Read --> Blank["檢查是否空白"]
    Edit --> Reset["清空並重設復原"]
    Reset --> Edit
    Edit --> Hide["隱藏或重新整理"]
    Hide --> Edit
    Edit --> Stop["停用時釋放草稿"]
```

## 草稿操作

- `traceforge-git-message-create` 建立獨立的文字緩衝區。保留文字模式掛鉤，啟用復原和長行折行，停用自動儲存與備份。上緣的分隔線跟隨目前主題配色。沒有文字時顯示輸入提示，提示不屬於草稿內容。
- `traceforge-git-message-text` 讀取整份草稿，移除顯示屬性，保留換行和空白。即使只顯示部分範圍也讀取全部。
- `traceforge-git-message-blank-p` 判斷草稿是否為空或只有空白，範圍與提交內容核對一致，包含全形空白與不換行空白。以 `#` 開頭的文字仍是有效內容。訊息長度、編碼與提交前的換行整理交由提交流程處理。
- `traceforge-git-message-clear` 清除文字、反白與復原紀錄。重複清除結果相同。以上三項操作只接受仍存在、使用提交訊息模式且未關聯檔案的緩衝區本體，避免誤改檔案或其他工具內容。
