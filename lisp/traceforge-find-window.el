;;; traceforge-find-window.el --- Find 工具窗 -*- lexical-binding: t; -*-
(require 'button)
(require 'outline)
(require 'hl-line)
(require 'traceforge-actions)
(require 'traceforge-text-search)
(require 'traceforge-text-preview)
(require 'traceforge-workbench)

(defconst traceforge-find-window--id "ActivateFindToolWindow" "Find 工具窗的全域動作。")
(defconst traceforge-find-window--name "Find" "標題與工具清單共用的名稱。")
(defconst traceforge-find-window--prev-id "PreviousOccurence" "跳至前一筆的動作。")
(defconst traceforge-find-window--next-id "NextOccurence" "跳至下一筆的動作。")
(defvar traceforge-find-window-occurrence-function nil
  "全域巡覽時先詢問的函式。傳入上一筆 -1 或下一筆 1，回傳非 nil 表示已處理。")
(defvar traceforge-find-window--installed nil "本次成功登記的動作識別碼，停用時依序撤回。")
(defvar traceforge-find-window--page nil "本次開啟的工具內容。")

(defvar-local traceforge-find-window--scale 1.0 "每個邏輯像素使用的實體像素數。")

(defun traceforge-find-window--px (distance)
  "將邏輯距離 DISTANCE 轉為實體像素。"
  (round (* distance traceforge-find-window--scale)))

(defun traceforge-find-window--space (width height)
  "建立寬 WIDTH、高 HEIGHT 邏輯像素的留白。"
  (propertize " " 'display `(space :width (,(traceforge-find-window--px width))
                              :height (,(traceforge-find-window--px height)) :ascent 65)))

(defun traceforge-find-window--hide ()
  "收合 Find，保留左下入口。"
  (interactive)
  (traceforge-workbench-hide-bottom traceforge-find-window--id))

(defvar traceforge-find-window--hide-map
  (define-keymap "<tab-line> <down-mouse-1>" #'ignore
                 "<tab-line> <mouse-1>" #'traceforge-find-window--hide)
  "Find 標題減號的滑鼠操作。")

(defun traceforge-find-window--title ()
  "提供工具窗標題及靠右的收合按鈕。"
  (list (traceforge-find-window--space 12 42)
        (propertize traceforge-find-window--name 'face 'traceforge-workbench-panel)
        (propertize " " 'display `(space :align-to (- right (,(traceforge-find-window--px 35)))))
        (propertize "  −  " 'face 'traceforge-workbench-panel 'mouse-face 'highlight 'pointer 'hand
                    'keymap traceforge-find-window--hide-map 'help-echo "Hide")))

(defconst traceforge-find-window--links
  '(("SearchEverywhere" "Search Everywhere" "Classes, files, symbols, and actions.")
    ("FindInPath" "Find in Files" "Text strings across the project.")
    ("FindUsages" "Find Usages" "Usages of code elements across the project."))
  "空白頁各列的動作識別碼、固定標籤與說明。")

(defvar-local traceforge-find-window--state nil "目前顯示的動作、鍵位與窗格大小。")

(defun traceforge-find-window--bindings ()
  "傳回已登記動作的第一組鍵位，未綁定時使用空字串。"
  (let ((catalog (traceforge-actions-catalog)))
    (cl-loop for (id) in traceforge-find-window--links
             when (eq (if (equal id "FindUsages") 'editor 'global) (cdr (assoc id catalog)))
             collect (cons id (or (car (traceforge-actions-keys id)) "")))))

(defun traceforge-find-window--execute (id)
  "依動作 ID 聚焦編輯區或 Find，再執行動作。"
  (when-let* ((window (get-buffer-window traceforge-find-window--page)))
    (if (equal id "FindUsages") (traceforge-workbench-focus) (select-window window))
    (traceforge-actions-execute id)))

(defun traceforge-find-window--link-face ()
  "依工具面板的實際底色選擇可辨讀的連結色。"
  (let ((base (face-background 'traceforge-workbench-panel nil t)))
    (if (< (color-distance base "black") (color-distance base "white"))
        '(:foreground "#6ea0f8")
      '(:foreground "#2561ce"))))

(defun traceforge-find-window--label (entry key)
  "顯示 ENTRY 名稱，KEY 為 nil 時停用。"
  (let ((id (car entry)) (name (cadr entry)))
    (if key
        (insert-text-button name 'face (traceforge-find-window--link-face) 'mouse-face '(:underline t)
                            'action (lambda (_) (traceforge-find-window--execute id)))
      (insert (propertize name 'face 'minibuffer-prompt)))))

(defconst traceforge-find-window--full 536 "三欄內容置中時的邏輯寬度。")
(defconst traceforge-find-window--keys 208 "名稱與鍵位兩欄的邏輯寬度。")
(defconst traceforge-find-window--names 121 "動作名稱欄的邏輯寬度。")
(defconst traceforge-find-window--height 41 "空白頁每列的標準邏輯高度。")

(defun traceforge-find-window--key-space (bindings)
  "依目前 BINDINGS 可見的最長鍵位決定前兩欄的共用寬度。"
  (let ((width traceforge-find-window--keys))
    (pcase-dolist (`(,_ . ,key) bindings)
      (unless (equal key "")
        (let* ((label (traceforge-actions-key-name key))
               (pixels (if (equal (cdr (func-arity #'string-pixel-width)) 1)
                           (string-pixel-width (propertize label 'face 'traceforge-workbench-panel))
                         (funcall #'string-pixel-width label (current-buffer)))))
          (setq width (max width (+ traceforge-find-window--names 8 (ceiling pixels traceforge-find-window--scale)))))))
    width))

(defun traceforge-find-window--align (x)
  "將後續內容水平對齊到邏輯位置 X。"
  (propertize " " 'display `(space :align-to (,(traceforge-find-window--px x)))))

(defun traceforge-find-window--row (entry key layout)
  "依 LAYOUT 排列 ENTRY、KEY 與說明，未登記時為灰字。"
  (pcase-let ((`(,left ,columns ,height ,keys) layout))
    (insert (traceforge-find-window--space left height))
    (traceforge-find-window--label entry key)
    (when (and (>= columns 2) key (not (equal key "")))
      (insert (traceforge-find-window--align (+ left traceforge-find-window--names))
              (propertize (traceforge-actions-key-name key) 'face 'minibuffer-prompt)))
    (when (= columns 3)
      (insert (traceforge-find-window--align (+ left keys))
              (propertize (nth 2 entry) 'face (unless key 'minibuffer-prompt))))))

(defun traceforge-find-window--draw (window bindings)
  "依 WINDOW 與 BINDINGS 排列空白頁，寬度不足時依序省略說明與鍵位。"
  (let* ((w (/ (window-body-width window t) traceforge-find-window--scale))
         (h (/ (window-body-height window t) traceforge-find-window--scale))
         (keys (traceforge-find-window--key-space bindings))
         (full (+ keys (- traceforge-find-window--full traceforge-find-window--keys)))
         (columns (cond ((>= w full) 3) ((>= w keys) 2) (t 1)))
         (width (pcase columns (3 full) (2 keys) (_ traceforge-find-window--names)))
         (height (min traceforge-find-window--height (floor h (length traceforge-find-window--links))))
         (top (max 0 (- (floor (- h (* height (length traceforge-find-window--links))) 2) 30)))
         (layout (list (max 1 (round (- w width) 2)) columns height keys))
         (inhibit-read-only t))
    (erase-buffer)
    (when (> top 0) (insert (traceforge-find-window--space 1 top) (propertize "\n" 'line-height t)))
    (dolist (entry traceforge-find-window--links)
      (unless (bolp) (insert "\n"))
      (traceforge-find-window--row entry (cdr (assoc (car entry) bindings)) layout))
    (goto-char (point-min))
    (set-window-point window (point))))

(defun traceforge-find-window--refresh (window)
  "在 WINDOW 重繪前檢查空白頁內容。"
  (when (and (window-live-p window) (eq traceforge-find-window--page (window-buffer window)))
    (with-current-buffer traceforge-find-window--page
      (let* ((bindings (traceforge-find-window--bindings))
             (state (list bindings (window-body-width window t) (window-body-height window t)
                          (face-background 'traceforge-workbench-panel (window-frame window) t))))
        (unless (equal traceforge-find-window--state state)
          (traceforge-find-window--draw window bindings)
          (setq traceforge-find-window--state state))))))

(defvar traceforge-find-window--tree nil "目前結果樹的緩衝區。")

(defun traceforge-find-window--selection-face (window)
  "依樹所在 WINDOW 的焦點與目前主題設定選取底色。"
  (with-current-buffer (window-buffer window)
    (when (overlayp hl-line-overlay)
      (let* ((base (if (eq window (selected-window)) 'highlight 'mode-line))
             (frame (window-frame window))
             (style (list :background (face-background base frame t)
                          :foreground (face-foreground 'traceforge-workbench-panel frame t) :extend t)))
        (unless (equal (overlay-get hl-line-overlay 'face) style)
          (overlay-put hl-line-overlay 'face style))))))

(defun traceforge-find-window--before-display (_windows)
  "即使焦點在其他窗格或視窗，仍更新可見的 Find 內容。"
  (with-demoted-errors "Find 更新失敗 %S"
    (when-let* (((buffer-live-p traceforge-find-window--page))
                (window (get-buffer-window traceforge-find-window--page t)))
      (traceforge-find-window--refresh window))
    (when-let* (((buffer-live-p traceforge-find-window--tree))
                (window (get-buffer-window traceforge-find-window--tree t)))
      (traceforge-find-window--selection-face window))))

(defun traceforge-find-window--buffer ()
  "取得專用的工具窗內容，首次開啟或緩衝區已刪除時建立。"
  (unless (buffer-live-p traceforge-find-window--page)
    (setq traceforge-find-window--page (generate-new-buffer " *TraceForge Find*"))
    (with-current-buffer traceforge-find-window--page
      (special-mode)
      (use-local-map (copy-keymap (current-local-map)))
      (local-set-key [escape] #'traceforge-workbench-focus)
      (local-set-key (kbd "q") #'ignore)
      (face-remap-add-relative 'default 'traceforge-workbench-panel)
      (add-function :before pre-redisplay-function #'traceforge-find-window--before-display)
      (setq-local traceforge-find-window--scale (/ (aref (font-info "Segoe UI-12") 2) 16.0)
                  cursor-type nil truncate-lines t mode-line-format nil
                  tab-line-format (traceforge-find-window--title))))
  traceforge-find-window--page)

(defvar traceforge-find-window--preview nil "目前結果的唯讀預覽區。")

(defvar traceforge-find-window--job nil "仍接受回覆的搜尋工作。")
(defvar traceforge-find-window--pending nil "其他視窗或小緩衝區輸入期間收到、尚未開啟的結果。")
(cl-defstruct traceforge-find-source
  "外部結果的標題、範圍名稱、開啟命中和重查函式。"
  title scope visit rerun)

(cl-defstruct (traceforge-find-row (:include traceforge-text-row))
  "外部來源保留的原始位置、從一開始的欄號及無法預覽的原因。"
  position column reason)

(cl-defstruct traceforge-find-build
  "從接收外部工作至顯示前的來源、焦點、取消函式和暫存資源。"
  source context cancel timer tree preview)

(defconst traceforge-find-window-limit 10000 "每次查詢最多保留的命中處數。")
(defconst traceforge-find-window-byte-limit (* 16 1024 1024) "每次查詢保留原文與路徑的位元組上限。")

(defun traceforge-find-window--check ()
  "要求工作台與本模組均可接受操作。"
  (unless (and traceforge-find-window--installed (traceforge-workbench-editor-window))
    (user-error "請先啟用工作台與 Find 工具窗")))

(defun traceforge-find-window--request (request scope)
  "檢查 SCOPE，複製 REQUEST 並套用工具窗上限。"
  (unless (and (traceforge-text-request-p request) (memq scope '(project directory)))
    (user-error "請指定文字搜尋條件及專案或目錄範圍"))
  (let ((dir (traceforge-text-request-directory request))
        (query (traceforge-text-request-query request))
        (mask (traceforge-text-request-mask request)))
    (unless (and (stringp dir) (stringp query) (or (null mask) (stringp mask)))
      (user-error "請使用文字指定目錄、查詢和檔名條件"))
    (when (and (eq scope 'project)
               (not (equal (file-name-as-directory dir) (traceforge-workbench-root))))
      (user-error "專案範圍必須使用工作台的專案根目錄"))
    (let ((copy (copy-traceforge-text-request request)))
      (setf (traceforge-text-request-directory copy) (substring-no-properties dir)
            (traceforge-text-request-query copy) (substring-no-properties query)
            (traceforge-text-request-mask copy) (and mask (substring-no-properties mask))
            (traceforge-text-request-limit copy) traceforge-find-window-limit
            (traceforge-text-request-byte-limit copy) traceforge-find-window-byte-limit)
      copy)))

(defun traceforge-find-window--context ()
  "保存目前選取窗格及編輯區的文件與輸入位置，供查詢完成時比較。"
  (mapcar (lambda (window)
            (let ((buffer (window-buffer window)))
              (list (window-frame window) window buffer (window-point window)
                    (with-current-buffer buffer (buffer-chars-modified-tick)))))
          (list (selected-window) (traceforge-workbench-editor-window))))

(defconst traceforge-find-window--waiting "Find  Searching…" "等待搜尋結果的提示。")

(defun traceforge-find-window--clear-waiting ()
  "移除搜尋中的提示，保留後來的其他訊息。"
  (when (equal (current-message) traceforge-find-window--waiting) (message nil)))

(defun traceforge-find-window--discard (build)
  "釋放 BUILD 尚未顯示的樹、預覽和計時器。"
  (when-let* ((timer (traceforge-find-build-timer build))) (cancel-timer timer))
  (traceforge-find-window--dispose (traceforge-find-build-tree build) (traceforge-find-build-preview build)))

(defun traceforge-find-window-external-p ()
  "是否有外部結果正在準備或建樹。"
  (traceforge-find-build-p traceforge-find-window--job))

(defun traceforge-find-window-cancel-external ()
  "取消目前的外部工作，保留已完成的結果與文字搜尋。"
  (when (traceforge-find-window-external-p)
    (let ((job traceforge-find-window--job))
      (setq traceforge-find-window--job nil)
      (traceforge-find-window--clear-waiting)
      (traceforge-find-window--discard job)
      (condition-case failure
          (funcall (traceforge-find-build-cancel job))
        ((error quit) (message "Find  %s" (error-message-string failure)))))))

(defun traceforge-find-window--drop-pending ()
  "釋放尚未顯示的結果。"
  (when (traceforge-find-build-p traceforge-find-window--pending)
    (traceforge-find-window--discard traceforge-find-window--pending))
  (setq traceforge-find-window--pending nil))

(defvar traceforge-find-window-reset-hook nil "替換工作或關閉工具時通知尚在等待回覆的來源。")

(defun traceforge-find-window--reset (function)
  "通知 FUNCTION 取消尚未開始的外部工作，失敗時仍通知其他來源。"
  (condition-case failure
      (funcall function)
    ((error quit) (message "Find  %s" (error-message-string failure))))
  nil)

(defun traceforge-find-window--cancel ()
  "不再接受前次搜尋的回覆與待開啟的結果。"
  (run-hook-wrapped 'traceforge-find-window-reset-hook #'traceforge-find-window--reset)
  (traceforge-find-window--drop-pending)
  (if (traceforge-find-window-external-p)
      (traceforge-find-window-cancel-external)
    (when-let* ((old traceforge-find-window--job))
      (setq traceforge-find-window--job nil)
      (traceforge-text-search-cancel old)
      (traceforge-find-window--clear-waiting))))

(defun traceforge-find-window--label-p (text)
  "確認 TEXT 可用於單行標題。"
  (and (stringp text) (not (string-blank-p text)) (not (string-match-p "[\n\r\t]" text))))

(defun traceforge-find-window-begin (source cancel)
  "接收外部 SOURCE，回傳本次工作識別。工作取消時呼叫 CANCEL。"
  (traceforge-find-window--check)
  (unless (and (traceforge-find-source-p source)
               (traceforge-find-window--label-p (traceforge-find-source-title source))
               (traceforge-find-window--label-p (traceforge-find-source-scope source))
               (functionp (traceforge-find-source-visit source))
               (or (not (traceforge-find-source-rerun source)) (functionp (traceforge-find-source-rerun source)))
               (functionp cancel))
    (user-error "無效的 Find 結果來源"))
  (let ((job (make-traceforge-find-build :source source :cancel cancel
                                         :context (traceforge-find-window--context))))
    (traceforge-find-window--cancel)
    (setq traceforge-find-window--job job)
    (message "%s" traceforge-find-window--waiting)
    job))

(defun traceforge-find-window--reason (data)
  "整理未能取得 DATA 完整結果的原因，正常時為空字串。"
  (string-join
   (delq nil
         (list (when (plist-get data :truncated) "結果已截斷")
               (when (> (or (plist-get data :skipped) 0) 0)
                 (format "略過 %d 筆無法讀取的內容" (plist-get data :skipped)))
               (when (plist-get data :problem)
                 (let ((detail (plist-get data :message)))
                   (if (string-blank-p (or detail "")) "搜尋失敗" (string-trim detail))))))
   "  "))

(defun traceforge-find-window--finish (job context result)
  "只處理有效 JOB 的 RESULT。依 CONTEXT 判斷是否可移動焦點。"
  (when (and job (eq job traceforge-find-window--job))
    (setq traceforge-find-window--job nil)
    (traceforge-find-window--clear-waiting)
    (condition-case failure
        (let* ((data (nth 2 result)) (reason (traceforge-find-window--reason data)))
          (if (or (plist-get data :rows) (and (nth 3 result) (string-empty-p reason)))
              (traceforge-find-window--receive result context)
            (message "Find  %s" (if (string-empty-p reason) "Nothing found" reason))))
      ((error quit) (message "Find  %s" (error-message-string failure))))))

(defun traceforge-find-window-search (request scope)
  "以 REQUEST 搜尋文字。SCOPE 為 project 或 directory。"
  (traceforge-find-window--search request scope nil))

(defun traceforge-find-window--search (request scope rerun)
  "以 REQUEST 查詢 SCOPE，RERUN 表示需要更新至零筆的重查。"
  (traceforge-find-window--check)
  (let* ((copy (traceforge-find-window--request request scope))
         (context (traceforge-find-window--context)) job)
    (setq job (traceforge-text-search-start copy (lambda (data)
                                (traceforge-find-window--finish job context (list copy scope data rerun)))))
    (traceforge-find-window--cancel)
    (setq traceforge-find-window--job job)
    (message "%s" traceforge-find-window--waiting)))

(defvar-local traceforge-find-window--source nil "結果分頁的請求與範圍。")

(defun traceforge-find-window--window ()
  "只取得目前仍存在且可見的結果樹窗格。"
  (and (buffer-live-p traceforge-find-window--tree) (get-buffer-window traceforge-find-window--tree)))

(defun traceforge-find-window--rerun ()
  "重新執行目前分頁的查詢。"
  (interactive)
  (when (traceforge-find-window--window)
    (let ((source (buffer-local-value 'traceforge-find-window--source traceforge-find-window--tree)))
      (if (traceforge-find-source-p source)
          (when-let* ((run (traceforge-find-source-rerun source))) (funcall run))
        (traceforge-find-window--search (car source) (cdr source) t)))))

(defun traceforge-find-window-rerun-here ()
  "若目前緩衝區屬於 Find，處理重查並回傳 t，即使沒有可重查的來源。"
  (cond
   ((eq (current-buffer) traceforge-find-window--page) t)
   ((memq (current-buffer) (list traceforge-find-window--tree traceforge-find-window--preview))
    (traceforge-find-window--rerun)
    t)))

(defvar traceforge-find-window--preview-timer nil "等待選取穩定後更新預覽的計時器。")

(defun traceforge-find-window--cancel-preview ()
  "取消前一次尚未執行的預覽。"
  (when traceforge-find-window--preview-timer
    (cancel-timer traceforge-find-window--preview-timer)
    (setq traceforge-find-window--preview-timer nil)))

(defun traceforge-find-window--dispose (tree preview)
  "清除本模組的 TREE 與 PREVIEW，避開正在刪除的緩衝區。"
  (dolist (buffer (list tree preview))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (remove-hook 'kill-buffer-hook #'traceforge-find-window--killed t)
        (kill-buffer buffer)))))

(defun traceforge-find-window--release-results (&optional deleting)
  "釋放現在顯示的結果，DELETING 已在刪除時略過。"
  (traceforge-find-window--cancel-preview)
  (let ((tree traceforge-find-window--tree) (preview traceforge-find-window--preview))
    (setq traceforge-find-window--tree nil traceforge-find-window--preview nil)
    (traceforge-find-window--dispose (unless (eq tree deleting) tree)
                  (unless (eq preview deleting) preview))))

(defun traceforge-find-window--external-source ()
  "回傳作用中結果樹的外部來源。"
  (when (buffer-live-p traceforge-find-window--tree)
    (let ((source (buffer-local-value 'traceforge-find-window--source traceforge-find-window--tree)))
      (and (traceforge-find-source-p source) source))))

(defun traceforge-find-window-clear-external ()
  "清除外部工作與結果，保留文字工作和文字結果。"
  (traceforge-find-window-cancel-external)
  (when (traceforge-find-build-p traceforge-find-window--pending)
    (traceforge-find-window--drop-pending))
  (when (traceforge-find-window--external-source)
    (traceforge-workbench-hide-bottom traceforge-find-window--id)
    (traceforge-find-window--release-results)))

(defun traceforge-find-window--killed ()
  "任一窗格的緩衝區被外部刪除時，一併移除舊結果。"
  (when (memq (current-buffer) (list traceforge-find-window--tree traceforge-find-window--preview))
    (let ((deleted (current-buffer)))
      (traceforge-workbench-hide-bottom traceforge-find-window--id)
      (traceforge-find-window--release-results deleted))))

(defconst traceforge-find-window--build-budget (* 32 1024 1024) "建樹時垃圾回收門檻的下限，單位為位元組。")
(defconst traceforge-find-window--match '(:background "#447441" :foreground "#ffffff")
  "預覽與摘要中的文字命中樣式。")
(defconst traceforge-find-window--summary-match (append traceforge-find-window--match '(:weight bold))
  "選取底色蓋住命中配色時，仍能用字重辨認命中。")
(defconst traceforge-find-window--branch "▾" "展開的節點標記。")
(defconst traceforge-find-window--row-height 24 "樹節點的邏輯高度。")
(defvar-local traceforge-find-window--first nil "第一個命中列的起點。")
(defvar-local traceforge-find-window--last nil "最後一個命中列的起點。")
(defvar-local traceforge-find-window--group nil "全部收合後要選取的分類。")

(defun traceforge-find-window--groups (rows key)
  "依 KEY 穩定分組 ROWS，保留組別及組內的原始順序。"
  (let ((table (make-hash-table :test #'equal)) order)
    (dolist (row rows)
      (let ((key-value (funcall key row)))
        (unless (gethash key-value table) (push key-value order))
        (push row (gethash key-value table))))
    (mapcar (lambda (key-value) (cons key-value (nreverse (gethash key-value table))))
            (nreverse order))))

(defun traceforge-find-window--node (level label &optional data)
  "加入 LEVEL 層的 LABEL。DATA 可為 target、檔案路徑或命中列，預設只切換展開狀態。"
  (unless (bobp) (insert "\n"))
  (let ((start (point)) (branch (not (or (traceforge-text-row-p data) (eq data 'target)))))
    (insert (traceforge-find-window--space (+ 10 (* 16 (1- level))) traceforge-find-window--row-height))
    (if branch
        (insert (propertize traceforge-find-window--branch 'pointer 'hand 'traceforge-find-window-arrow t 'face 'minibuffer-prompt
                            'display '(when (traceforge-find-window--collapsed position) . "▸")))
      (insert " "))
    (insert " " label)
    (add-text-properties start (point) (list 'traceforge-find-window-level level 'traceforge-find-window-data data 'traceforge-find-window-branch branch))
    (when (traceforge-text-row-p data)
      (setq traceforge-find-window--first (or traceforge-find-window--first start)
            traceforge-find-window--last start))))

(defun traceforge-find-window--count (name count &optional truncated)
  "以 NAME、COUNT 及可選的 TRUNCATED 標記組成節點名稱。"
  (concat name (propertize (format "  %d%s %s" count (if truncated "+" "")
                                   (if (and (= count 1) (not truncated)) "result" "results"))
                           'face 'minibuffer-prompt)))

(defvar-local traceforge-find-window--directories nil "尚未加入結果樹的目錄群組。")
(defvar-local traceforge-find-window--files nil "目前目錄尚未加入的檔案群組。")
(defvar-local traceforge-find-window--rows nil "目前檔案尚未加入的命中列。")

(defun traceforge-find-window--insert-row (row)
  "加入 ROW 的行號及摘要，沒有原文時改列欄號和原因。"
  (let* ((reason (and (traceforge-find-row-p row) (traceforge-find-row-reason row)))
         (line (number-to-string (traceforge-text-row-line row)))
         (where (if reason (format "%s:%d" line (traceforge-find-row-column row)) line))
         (summary (or reason (traceforge-text-preview-excerpt row 100 traceforge-find-window--summary-match))))
    (traceforge-find-window--node 5 (concat (propertize where 'face 'minibuffer-prompt) "  " summary) row)))

(defun traceforge-find-window--insert-next ()
  "依目錄、檔案和命中列的順序加入下一個節點。"
  (cond
   (traceforge-find-window--rows
    (traceforge-find-window--insert-row (pop traceforge-find-window--rows)))
   (traceforge-find-window--files
    (pcase-let ((`(,path . ,rows) (pop traceforge-find-window--files)))
      (traceforge-find-window--node 4 (traceforge-find-window--count (file-name-nondirectory path) (length rows)) path)
      (setq traceforge-find-window--rows rows)))
   (traceforge-find-window--directories
    (pcase-let ((`(,dir . ,members) (pop traceforge-find-window--directories)))
      (traceforge-find-window--node 3 (traceforge-find-window--count dir (length members)))
      (setq traceforge-find-window--files (traceforge-find-window--groups members #'traceforge-text-row-file))))))

(defun traceforge-find-window--fill (&optional deadline)
  "加入節點直到 DEADLINE 或完成，未指定期限時一次完成。回傳是否完成。"
  (let ((inhibit-read-only t)
        (gc-cons-threshold (max gc-cons-threshold traceforge-find-window--build-budget)))
    (while (and (or traceforge-find-window--rows traceforge-find-window--files traceforge-find-window--directories)
                (or (not deadline) (< (float-time) deadline)))
      (traceforge-find-window--insert-next))
    (not (or traceforge-find-window--rows traceforge-find-window--files traceforge-find-window--directories))))

(defun traceforge-find-window--directory (row)
  "回傳 ROW 所在的目錄。"
  (file-name-directory (traceforge-text-row-file row)))

(defun traceforge-find-window--scope-name (request scope)
  "取得 REQUEST 的 SCOPE 顯示文字。"
  (cond ((traceforge-find-source-p request) scope)
        ((eq scope 'project) "Project")
        (t (file-name-as-directory (traceforge-text-request-directory request)))))

(defun traceforge-find-window--build (result title)
  "將 RESULT 與 TITLE 依目錄及檔案顯示為大綱。"
  (pcase-let* ((`(,request ,scope ,data ,_) result)
               (rows (plist-get data :rows)) (count (length rows))
               (truncated (plist-get data :truncated))
               (reason (traceforge-find-window--reason data))
               (suffix (concat " in " (traceforge-find-window--scope-name request scope)))
               (inhibit-read-only t)
               (gc-cons-threshold (max gc-cons-threshold traceforge-find-window--build-budget)))
    (setq traceforge-find-window--source (if (traceforge-find-source-p request) request (cons request scope)))
    (traceforge-find-window--node 1 "Targets")
    (traceforge-find-window--node 2 (concat title suffix) 'target)
    (traceforge-find-window--node 1 (concat (traceforge-find-window--count (concat "Found occurrences" suffix) count truncated)
                         (unless (string-empty-p reason)
                           (concat "  不完整  " (replace-regexp-in-string "[\n\r\t]+" " " reason))))
              (unless rows 'target))
    (when rows
      (traceforge-find-window--node 2 (traceforge-find-window--count "Unclassified" count truncated))
      (setq traceforge-find-window--group (pos-bol)))
    (setq traceforge-find-window--directories (traceforge-find-window--groups rows #'traceforge-find-window--directory))))

(defvar traceforge-find-window--close-map
  (define-keymap "<tab-line> <down-mouse-1>" #'ignore
                 "<tab-line> <mouse-1>" #'traceforge-find-window-close)
  "查詢分頁關閉按鈕的滑鼠操作。")

(defun traceforge-find-window--result-title (title)
  "顯示帶有關閉鈕的 TITLE，百分號一律當成文字。"
  (list (traceforge-find-window--space 12 42)
        (propertize traceforge-find-window--name 'face 'traceforge-workbench-panel)
        (traceforge-find-window--space 12 42)
        (propertize (concat "  " (replace-regexp-in-string "%" "%%" (truncate-string-to-width title 52 nil nil "…")))
                    'face 'highlight)
        (propertize "  ×  " 'face 'highlight 'keymap traceforge-find-window--close-map
                    'mouse-face 'mode-line-highlight 'pointer 'hand 'help-echo "Close")))

(defun traceforge-find-window--level ()
  "依節點屬性回報目前大綱層級。"
  (get-text-property (pos-bol) 'traceforge-find-window-level))

(defun traceforge-find-window--panel ()
  "設定樹與預覽共用的工具窗操作。"
  (special-mode)
  (use-local-map (copy-keymap (current-local-map)))
  (local-set-key [C-f5] #'traceforge-find-window--rerun)
  (local-set-key [escape] #'traceforge-workbench-focus)
  (local-set-key (kbd "q") #'ignore)
  (setq-local traceforge-find-window--scale (/ (aref (font-info "Segoe UI-12") 2) 16.0)
              cursor-type nil truncate-lines t mode-line-format nil))

(defconst traceforge-find-window--preview-delay 0.06 "選取穩定至更新預覽的等待秒數。")

(defun traceforge-find-window--data ()
  "取得本列的命中、檔案或其他節點資料。"
  (get-text-property (pos-bol) 'traceforge-find-window-data))

(defvar-local traceforge-find-window--choice nil "樹的選取列起點，捲動畫面時保留。")

(defun traceforge-find-window--control (glyph label command)
  "顯示帶有 LABEL 提示的 GLYPH，沒有 COMMAND 時停用。"
  (let* ((font (if (> (aref glyph 0) #xe000) "Segoe Fluent Icons" "Segoe UI Symbol"))
         (face (list :inherit (if command 'traceforge-workbench-panel 'minibuffer-prompt)
                     :family font :height 110)))
    (propertize (concat "  " glyph "  ") 'face face 'help-echo label
                'keymap (when command
                          (define-keymap "<header-line> <down-mouse-1>" #'ignore
                                         "<header-line> <mouse-1>" command))
                'mouse-face (when command 'highlight) 'pointer (when command 'hand))))

(defun traceforge-find-window--hint (id)
  "為 ID 建立按鈕提示函式，滑鼠停留時才查目前的第一組按鍵。"
  (lambda (_window _object _position)
    (let ((name (traceforge-actions-name id)) (key (car (traceforge-actions-keys id))))
      (if key (format "%s (%s)" name (traceforge-actions-key-name key)) name))))

(defconst traceforge-find-window--prev-hint (traceforge-find-window--hint traceforge-find-window--prev-id) "上一筆的按鈕提示。")
(defconst traceforge-find-window--next-hint (traceforge-find-window--hint traceforge-find-window--next-id) "下一筆的按鈕提示。")

(defun traceforge-find-window--toolbar ()
  "依選取列與命中邊界更新結果樹上方的工具列。"
  (let ((prev (and traceforge-find-window--first (> traceforge-find-window--choice traceforge-find-window--first)))
        (next (and traceforge-find-window--last (< traceforge-find-window--choice traceforge-find-window--last))))
    (setq-local header-line-format
                (list (traceforge-find-window--space 4 24)
                      (traceforge-find-window--control
                       "\ue72c" "Rerun"
                       (when (or (not (traceforge-find-source-p traceforge-find-window--source))
                                 (traceforge-find-source-rerun traceforge-find-window--source))
                         #'traceforge-find-window--rerun))
                      (traceforge-find-window--control "\ue74a" traceforge-find-window--prev-hint (and prev #'traceforge-find-window--previous))
                      (traceforge-find-window--control "\ue74b" traceforge-find-window--next-hint (and next #'traceforge-find-window--next))
                      (traceforge-find-window--control "⊞" "Expand All" (and traceforge-find-window--first #'traceforge-find-window--expand-all))
                      (traceforge-find-window--control "⊟" "Collapse All" (and traceforge-find-window--first #'traceforge-find-window--collapse-all))))))

(defun traceforge-find-window--expand-all ()
  "展開所有結果，不改變選取和焦點。"
  (interactive)
  (when-let* ((window (traceforge-find-window--window)))
    (with-selected-window window
      (outline-show-all))))

(defun traceforge-find-window--collapse-all ()
  "保留兩個根節點展開，收合並選取分類，保留原焦點。"
  (interactive)
  (when-let* ((window (traceforge-find-window--window)))
    (with-selected-window window
      (when traceforge-find-window--group
        (outline-show-all)
        (goto-char traceforge-find-window--group)
        (outline-hide-subtree)
        (traceforge-find-window--select)))))

(defun traceforge-find-window--previous ()
  "跳到前一個命中列。"
  (interactive)
  (traceforge-find-window--jump -1))

(defun traceforge-find-window--next ()
  "跳到下一個命中列。"
  (interactive)
  (traceforge-find-window--jump 1))

(defun traceforge-find-window--occurrence (direction)
  "依 DIRECTION 詢問其他工具，未處理時才跳轉 Find 結果。"
  (when traceforge-find-window--installed
    (unless (and traceforge-find-window-occurrence-function
                 (funcall traceforge-find-window-occurrence-function direction))
      (traceforge-find-window--jump direction))))

(defun traceforge-find-window--previous-occurrence ()
  "巡覽目前工具的上一筆。"
  (interactive)
  (traceforge-find-window--occurrence -1))

(defun traceforge-find-window--next-occurrence ()
  "巡覽目前工具的下一筆。"
  (interactive)
  (traceforge-find-window--occurrence 1))

(defun traceforge-find-window--neighbor (direction)
  "沿 DIRECTION 搜尋離選取最近的命中，包含收合的列。"
  (save-excursion
    (goto-char traceforge-find-window--choice)
    (catch 'found
      (while (and (zerop (forward-line direction)) (not (eobp)))
        (when (traceforge-text-row-p (traceforge-find-window--data)) (throw 'found (point)))))))

(defun traceforge-find-window--reveal (target)
  "展開 TARGET 的上層節點，保持其他分支收合。"
  (goto-char target)
  (let (parent)
    (while (invisible-p target)
      (outline-back-to-heading)
      (when (eq parent (point)) (user-error "無法展開目標節點"))
      (setq parent (point))
      (traceforge-find-window--expand)
      (goto-char target))))

(defun traceforge-find-window--advance (direction)
  "沿 DIRECTION 更新樹和預覽，回傳新的命中，不改變工作台焦點。"
  (when-let* ((target (traceforge-find-window--neighbor direction)))
    (traceforge-find-window--reveal target)
    (traceforge-find-window--select)
    (when-let* ((window (traceforge-find-window--window)))
      (set-window-point window target))
    (traceforge-find-window--data)))

(defun traceforge-find-window--jump (direction)
  "沿 DIRECTION 選取並跳轉。來源過期時保留新選取，仍可繼續操作。"
  (when-let* (((buffer-live-p traceforge-find-window--tree))
              (row (with-current-buffer traceforge-find-window--tree (traceforge-find-window--advance direction))))
    (traceforge-find-window--visit row)))

(defun traceforge-find-window--visit (row)
  "依目前分頁的來源開啟 ROW。"
  (if-let* ((source (traceforge-find-window--external-source)))
      (funcall (traceforge-find-source-visit source) row)
    (traceforge-text-preview-verify row)
    (traceforge-text-preview-visit row)))

(defun traceforge-find-window--highlight-range ()
  "回傳選取列範圍，讓捲動時移動的游標不影響底色。"
  (save-excursion
    (goto-char traceforge-find-window--choice)
    (cons (point) (pos-bol 2))))

(defun traceforge-find-window--select ()
  "立即更新選取。快速移動只讀取最後一筆的預覽。"
  (beginning-of-line)
  (setq traceforge-find-window--choice (point))
  (traceforge-find-window--toolbar)
  (hl-line-highlight)
  (traceforge-find-window--cancel-preview)
  (let ((row (traceforge-find-window--data)))
    (if (traceforge-text-row-p row)
        (setq traceforge-find-window--preview-timer
              (run-at-time traceforge-find-window--preview-delay nil
                           (lambda ()
                             (setq traceforge-find-window--preview-timer nil)
                             (traceforge-find-window--preview-row row))))
      (traceforge-find-window--preview-row nil))))

(defun traceforge-find-window--step (direction)
  "依 DIRECTION 的正負和數量移動可見列數，超出時停在邊界。"
  (goto-char traceforge-find-window--choice)
  (outline-next-visible-heading direction)
  (when (eobp) (outline-back-to-heading))
  (traceforge-find-window--select))

(defun traceforge-find-window--page-step (direction)
  "沿 DIRECTION 移動一頁，依可見列高預留三列重疊。"
  (let* ((height (or (car (window-line-height 1)) (traceforge-find-window--px traceforge-find-window--row-height)))
         (lines (/ (window-body-height nil t) (max height 1))))
    (traceforge-find-window--step (* direction (max 1 (- lines 3))))))

(defun traceforge-find-window--start ()
  "選取首列。"
  (interactive)
  (goto-char (point-min))
  (traceforge-find-window--select))

(defun traceforge-find-window--end ()
  "選取末端的可見列。"
  (interactive)
  (goto-char (point-max))
  (outline-back-to-heading)
  (traceforge-find-window--select))

(defun traceforge-find-window--collapsed (pos)
  "判斷 POS 所在節點的子項目前是否隱藏。"
  (save-excursion
    (goto-char pos)
    (invisible-p (pos-eol))))

(defun traceforge-find-window--branch-p ()
  "判斷目前列能否展開。"
  (get-text-property (pos-bol) 'traceforge-find-window-branch))

(defun traceforge-find-window--expand ()
  "展開直接子項目，若子項目只有一個則連同展開。"
  (let ((level (traceforge-find-window--level)))
    (outline-show-children 1)
    (save-excursion
      (forward-line 1)
      (when (and (traceforge-find-window--branch-p)
                 (save-excursion
                   (outline-end-of-subtree)
                   (or (not (zerop (forward-line 1))) (<= (traceforge-find-window--level) level))))
        (traceforge-find-window--expand)))))

(defun traceforge-find-window--fold ()
  "切換目前節點的展開狀態。"
  (if (traceforge-find-window--collapsed (point))
      (traceforge-find-window--expand)
    (outline-hide-subtree)))

(defun traceforge-find-window--left ()
  "收合節點，否則移到父節點。"
  (interactive)
  (goto-char traceforge-find-window--choice)
  (cond ((and (traceforge-find-window--branch-p) (not (traceforge-find-window--collapsed (point)))) (traceforge-find-window--fold))
        ((> (traceforge-find-window--level) 1) (outline-up-heading 1)))
  (traceforge-find-window--select))

(defun traceforge-find-window--right ()
  "展開節點，否則移到首個子節點。"
  (interactive)
  (goto-char traceforge-find-window--choice)
  (when (traceforge-find-window--branch-p)
    (if (traceforge-find-window--collapsed (point)) (traceforge-find-window--fold) (forward-line 1))
    (traceforge-find-window--select)))

(defun traceforge-find-window--edit-source ()
  "跳到選取的命中列或聚焦檔案，其他節點沒有來源。"
  (let ((data (get-text-property traceforge-find-window--choice 'traceforge-find-window-data)))
    (cond
     ((traceforge-text-row-p data) (traceforge-find-window--visit data) t)
     ((stringp data) (traceforge-workbench-open data) t))))

(defun traceforge-find-window--open ()
  "跳到命中列、聚焦檔案或切換節點。"
  (interactive)
  (when (and (not (traceforge-find-window--edit-source))
             (get-text-property traceforge-find-window--choice 'traceforge-find-window-branch))
    (goto-char traceforge-find-window--choice)
    (traceforge-find-window--fold)
    (traceforge-find-window--select)))

(defvar-local traceforge-find-window--clicked nil "同一棵樹內可構成雙擊的第一擊列首。")

(defun traceforge-find-window--below-p (where)
  "判斷 WHERE 是否在最後一列下方，排除同列右側的空白。"
  (and (= (posn-point where) (point-max))
       (>= (cdr (posn-x-y where))
           (cdr (window-text-pixel-size nil (window-start) (point-max))))))

(defun traceforge-find-window--mouse-row (pos kind first)
  "依 POS 與 KIND 選取可見節點。只有兩擊都在 FIRST 時才啟動雙擊操作。"
  (let ((origin (point)) (arrow (get-text-property pos 'traceforge-find-window-arrow)))
    (goto-char pos)
    (outline-back-to-heading)
    (let ((double (and (eq kind 'double) (not arrow) (eq first (point))))
          (partial (cddr (pos-visible-in-window-p (point) nil t))))
      (deactivate-mark)
      (when (and (eq kind 'click) (not arrow)) (setq traceforge-find-window--clicked (point)))
      (when (or (and (eq kind 'click) arrow) (and double (traceforge-find-window--branch-p)))
        (traceforge-find-window--fold))
      (traceforge-find-window--select)
      ;; 部分可見列若成為原生游標所在列，重繪會把另一筆捲到第二擊下方。
      (when partial (goto-char origin))
      (when (and double (traceforge-text-row-p (get-text-property traceforge-find-window--choice 'traceforge-find-window-data)))
        (traceforge-find-window--open)))))

(defun traceforge-find-window--click (event)
  "在 EVENT 所屬結果樹處理單擊、雙擊或拖曳，空白只聚焦。"
  (interactive "e")
  (let* ((where (event-start event)) (window (posn-window where)))
    (when (and (window-live-p window) (eq (window-buffer window) traceforge-find-window--tree))
      (select-window window)
      (let ((first traceforge-find-window--clicked) (kind (car (event-modifiers (car event)))))
        (setq traceforge-find-window--clicked nil)
        (when (and (integer-or-marker-p (posn-point where)) (not (traceforge-find-window--below-p where)))
          (traceforge-find-window--mouse-row (posn-point where) kind first))))))

(defun traceforge-find-window--bind-tree ()
  "為結果樹設定巡覽、開檔與滑鼠操作。"
  (setq-local traceforge-actions-edit-source-function #'traceforge-find-window--edit-source)
  (local-set-key [header-line down-mouse-1] #'ignore)
  (local-set-key [header-line mouse-1] #'ignore)
  (local-set-key [up] (lambda () (interactive) (traceforge-find-window--step -1)))
  (local-set-key [down] (lambda () (interactive) (traceforge-find-window--step 1)))
  (local-set-key [prior] (lambda () (interactive) (traceforge-find-window--page-step -1)))
  (local-set-key [next] (lambda () (interactive) (traceforge-find-window--page-step 1)))
  (local-set-key [home] #'traceforge-find-window--start)
  (local-set-key [end] #'traceforge-find-window--end)
  (local-set-key [left] #'traceforge-find-window--left)
  (local-set-key [right] #'traceforge-find-window--right)
  (local-set-key [return] #'traceforge-find-window--open)
  (local-set-key (kbd "RET") #'traceforge-find-window--open)
  (local-set-key [down-mouse-1] #'ignore)
  (local-set-key [mouse-1] #'traceforge-find-window--click)
  (local-set-key [drag-mouse-1] #'traceforge-find-window--click)
  (local-set-key [double-mouse-1] #'traceforge-find-window--click))

(defun traceforge-find-window--prepare (result tree preview)
  "在 TREE 建立 RESULT 的結果樹，另備 PREVIEW 顯示內容。"
  (with-current-buffer preview
    (traceforge-find-window--panel)
    (setq-local tab-line-format (cons (traceforge-find-window--space 1 42) (nthcdr 2 (traceforge-find-window--title)))
                line-spacing (traceforge-find-window--px 6) display-line-numbers t))
  (with-current-buffer tree
    (traceforge-find-window--panel)
    (face-remap-add-relative 'default 'traceforge-workbench-panel)
    (let ((title (if (traceforge-find-source-p (car result))
                     (traceforge-find-source-title (car result))
                   (format "Occurrences of '%s'" (traceforge-text-request-query (car result))))))
      (setq-local outline-regexp (concat " [ " traceforge-find-window--branch "]") outline-level #'traceforge-find-window--level
                  hl-line-sticky-flag t tab-line-format (traceforge-find-window--result-title title))
      (outline-minor-mode 1)
      (remove-from-invisibility-spec '(outline . t))
      (add-to-invisibility-spec 'outline)
      (traceforge-find-window--bind-tree)
      (traceforge-find-window--build result title))))

(defun traceforge-find-window--ready ()
  "完成建樹後選取首筆命中，無結果時選取命中總數。"
  (goto-char (or traceforge-find-window--first (pos-bol)))
  (setq-local traceforge-find-window--choice (point)
              hl-line-range-function #'traceforge-find-window--highlight-range)
  (traceforge-find-window--toolbar)
  (hl-line-mode 1))

(defun traceforge-find-window--preview-note (text)
  "清除原有預覽及快取，顯示 TEXT。"
  (traceforge-text-preview-clear)
  (setq-local display-line-numbers nil)
  (let ((inhibit-read-only t))
    (insert "  " text)
    (goto-char (point-min))))

(defun traceforge-find-window--preview-row (row)
  "在預覽窗格顯示 ROW。選到其他節點時改顯示提示。"
  (when (buffer-live-p traceforge-find-window--preview)
    (with-current-buffer traceforge-find-window--preview
      (let ((window (get-buffer-window (current-buffer) t)))
        (when window (set-window-hscroll window 0))
        (if (not (traceforge-text-row-p row))
            (traceforge-find-window--preview-note "Select item to preview")
          (setq-local display-line-numbers t)
          (condition-case failure
              (cond
               ((not (traceforge-find-row-p row))
                (traceforge-text-preview-render row window traceforge-find-window--match))
               ((traceforge-find-row-reason row)
                (traceforge-find-window--preview-note (traceforge-find-row-reason row)))
               (t (traceforge-text-preview-render-live row window traceforge-find-window--match)))
            (error (traceforge-find-window--preview-note (error-message-string failure)))))))))

(defun traceforge-find-window--register ()
  "確保工作台有 Find 入口。"
  (traceforge-workbench-register-bottom traceforge-find-window--id traceforge-find-window--name "\ue721"))

(defun traceforge-find-window--activate (tree preview)
  "成功顯示新的 TREE 與 PREVIEW 後，才釋放先前的結果。"
  (traceforge-find-window--release-results)
  (setq traceforge-find-window--tree tree traceforge-find-window--preview preview)
  (add-function :before pre-redisplay-function #'traceforge-find-window--before-display)
  (dolist (buffer (list tree preview))
    (with-current-buffer buffer (add-hook 'kill-buffer-hook #'traceforge-find-window--killed nil t)))
  (with-current-buffer tree
    (hl-line-highlight)
    (traceforge-find-window--preview-row (get-text-property traceforge-find-window--choice 'traceforge-find-window-data))))

(defun traceforge-find-window--present (result focus)
  "顯示 RESULT，FOCUS 為非空時聚焦結果樹。外部結果已先建樹。"
  (let* ((built (traceforge-find-build-p result))
         (tree (if built (traceforge-find-build-tree result) (generate-new-buffer " *TraceForge Find Results*")))
         (preview (if built (traceforge-find-build-preview result) (generate-new-buffer " *TraceForge Find Preview*")))
         (known (rassoc traceforge-find-window--id (traceforge-workbench-tools)))
         (origin (selected-window)) shown)
    (unwind-protect
        (progn
          (unless built
            (traceforge-find-window--prepare result tree preview)
            (with-current-buffer tree
              (traceforge-find-window--fill)
              (traceforge-find-window--ready)))
          (traceforge-find-window--register)
          (setq shown (traceforge-workbench-show-bottom traceforge-find-window--id tree preview))
          (traceforge-find-window--activate tree preview)
          shown)
      (unless shown
        (traceforge-find-window--dispose tree preview)
        (unless known (traceforge-workbench-unregister-bottom traceforge-find-window--id)))
      (when (and (not focus) (window-live-p origin)) (select-window origin)))))

(defun traceforge-find-window--receive (result context)
  "接收 RESULT，依 CONTEXT 決定聚焦、保留輸入位置或延後開啟。"
  (if (or (active-minibuffer-window)
          (not (eq (window-frame (traceforge-workbench-editor-window)) (selected-frame))))
      (progn
        (traceforge-find-window--register)
        (setq traceforge-find-window--pending result)
        (message "Find  搜尋結果已就緒"))
    (traceforge-find-window--present result (equal context (traceforge-find-window--context)))))

(defconst traceforge-find-window--slice 0.008 "每批建樹目標秒數。")

(defun traceforge-find-window--complete (job)
  "結束 JOB 的外部處理。"
  (when (eq traceforge-find-window--job job)
    (setq traceforge-find-window--job nil)
    (setf (traceforge-find-build-timer job) nil
          (traceforge-find-build-cancel job) nil)
    (traceforge-find-window--clear-waiting)
    t))

(defun traceforge-find-window--continue (job)
  "建立 JOB 的下一批節點，全部完成後交給工作台。"
  (when (eq job traceforge-find-window--job)
    (condition-case failure
        (if (with-current-buffer (traceforge-find-build-tree job)
              (traceforge-find-window--fill (+ (float-time) traceforge-find-window--slice)))
            (progn
              (with-current-buffer (traceforge-find-build-tree job) (traceforge-find-window--ready))
              (when (traceforge-find-window--complete job)
                (traceforge-find-window--receive job (traceforge-find-build-context job))))
          (traceforge-find-window--schedule job))
      ((error quit)
       (traceforge-find-window--complete job)
       (traceforge-find-window--discard job)
       (message "Find  %s" (error-message-string failure))))))

(defun traceforge-find-window--schedule (job)
  "稍後繼續建立 JOB 的結果樹，讓命令迴圈先處理輸入。"
  (setf (traceforge-find-build-timer job) (run-at-time 0.001 nil #'traceforge-find-window--continue job)))

(defun traceforge-find-window-deliver (job data)
  "只接受目前外部 JOB 的第一份 DATA，在未顯示的緩衝區建立結果。"
  (when (and (traceforge-find-build-p job) (eq job traceforge-find-window--job)
             (not (traceforge-find-build-tree job)))
    (condition-case failure
        (let ((reason (traceforge-find-window--reason data)))
          (if (or (plist-get data :rows) (and (plist-get data :rerun) (string-empty-p reason)))
              (traceforge-find-window--start-build job data)
            (traceforge-find-window--complete job)
            (message "Find  %s" (if (string-empty-p reason) (or (plist-get data :empty) "Nothing found") reason))))
      ((error quit)
       (traceforge-find-window--complete job)
       (traceforge-find-window--discard job)
       (message "Find  %s" (error-message-string failure))))))

(defun traceforge-find-window--start-build (job data)
  "為 JOB 的 DATA 建立結果標頭，再安排逐批插入節點。"
  (let ((source (traceforge-find-build-source job)))
    (setf (traceforge-find-build-tree job) (generate-new-buffer " *TraceForge Find Results*")
          (traceforge-find-build-preview job) (generate-new-buffer " *TraceForge Find Preview*"))
    (traceforge-find-window--prepare (list source (traceforge-find-source-scope source) data nil)
                                      (traceforge-find-build-tree job) (traceforge-find-build-preview job))
    (traceforge-find-window--schedule job)))

(defun traceforge-find-window--toggle-empty ()
  "切換空白頁，首次顯示失敗時還原入口。"
  (let ((known (rassoc traceforge-find-window--id (traceforge-workbench-tools))) complete)
    (traceforge-find-window--register)
    (unwind-protect
        (prog1 (traceforge-workbench-toggle-bottom traceforge-find-window--id (traceforge-find-window--buffer))
          (setq complete t))
      (unless (or complete known) (traceforge-find-window-close)))))

(defun traceforge-find-window-toggle ()
  "開啟待顯示的結果，否則切換 Find 工具窗。"
  (interactive)
  (traceforge-find-window--check)
  (cond
   (traceforge-find-window--pending
    (let ((result traceforge-find-window--pending))
      (setq traceforge-find-window--pending nil)
      (traceforge-find-window--present result t)))
   (traceforge-find-window--tree (traceforge-workbench-toggle-bottom traceforge-find-window--id traceforge-find-window--tree traceforge-find-window--preview))
   (t (traceforge-find-window--toggle-empty))))

(defun traceforge-find-window--release ()
  "釋放本模組建立的工具內容。"
  (traceforge-find-window--cancel)
  (traceforge-find-window--release-results)
  (remove-function pre-redisplay-function #'traceforge-find-window--before-display)
  (when (buffer-live-p traceforge-find-window--page) (kill-buffer traceforge-find-window--page))
  (setq traceforge-find-window--page nil))

(defun traceforge-find-window-close ()
  "移除 Find 入口與內容，保留已登記的動作。"
  (interactive)
  (when traceforge-find-window--installed
    (traceforge-workbench-unregister-bottom traceforge-find-window--id)
    (traceforge-find-window--release)))

(defun traceforge-find-window--enable ()
  "登記全域動作，直到首次開啟才加入工具清單。"
  (unless (traceforge-workbench-editor-window) (user-error "請先啟用工作台"))
  (let (ids)
    (unwind-protect
        (progn
          (pcase-dolist (`(,id ,command ,key)
                         `((,traceforge-find-window--id traceforge-find-window-toggle "M-3")
                           (,traceforge-find-window--prev-id traceforge-find-window--previous-occurrence "C-M-<up>")
                           (,traceforge-find-window--next-id traceforge-find-window--next-occurrence "C-M-<down>")))
            (traceforge-actions-register id command (list :keys (list key)))
            (push id ids))
          (add-hook 'traceforge-workbench-stop-hook #'traceforge-find-window-close)
          (setq traceforge-find-window--installed ids))
      (unless traceforge-find-window--installed (mapc #'traceforge-actions-unregister ids)))))

(define-minor-mode traceforge-find-window-mode
  "啟用工作台的 Find 工具窗。"
  :global t :group 'editing
  (cond
   ((and traceforge-find-window-mode (not traceforge-find-window--installed))
    (unwind-protect
        (traceforge-find-window--enable)
      (unless traceforge-find-window--installed (setq traceforge-find-window-mode nil))))
   ((and (not traceforge-find-window-mode) traceforge-find-window--installed)
    (traceforge-workbench-unregister-bottom traceforge-find-window--id)
    (mapc #'traceforge-actions-unregister traceforge-find-window--installed)
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-find-window-close)
    (setq traceforge-find-window--installed nil)
    (traceforge-find-window--release))))

(provide 'traceforge-find-window)
;;; traceforge-find-window.el ends here
