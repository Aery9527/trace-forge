;;; traceforge-problems.el --- 目前檔案的 Problems 工具窗 -*- lexical-binding: t; -*-
(require 'traceforge-workbench)
(require 'traceforge-actions)
(require 'traceforge-trust-ui)
(require 'traceforge-lsp)
(require 'flymake)
(require 'hl-line)

(defvar traceforge-problems--panel nil "下方問題清單。")
(defvar traceforge-problems--id nil "工作台的 Problems 入口識別碼。")
(defvar traceforge-problems--state nil "在來源分頁查詢無結果原因的函式。")
(defvar traceforge-problems--timer nil "合併診斷回報、分頁及服務狀態變更的計時器。")
(defvar-local traceforge-problems--keys nil "工具窗目前採用的複製快捷鍵。")
(defvar-local traceforge-problems--tracked nil "目前追蹤的選取列所屬診斷。")
(defvar-local traceforge-problems--marker nil "用於比對新回報的選取位置，不供定位或複製。")

(defun traceforge-problems--window ()
  "只在工具窗可見時回傳其窗格。"
  (and (buffer-live-p traceforge-problems--panel)
       (get-buffer-window traceforge-problems--panel t)))

(defun traceforge-problems--source ()
  "取得編輯區目前顯示的檔案分頁，排除歡迎頁。"
  (when-let* ((editor (traceforge-workbench-editor-window))
              (buffer (window-buffer editor)))
    (and (memq buffer (traceforge-workbench-tabs)) buffer)))

(defun traceforge-problems--hide ()
  "收合清單，保留入口。"
  (interactive)
  (traceforge-workbench-hide-bottom traceforge-problems--id))

(defvar traceforge-problems--hide-map
  (define-keymap "<tab-line> <down-mouse-1>" #'ignore
                 "<tab-line> <mouse-1>" #'traceforge-problems--hide)
  "標題右側收合按鈕。")

(defun traceforge-problems--title (count)
  "標題含目前檔案的診斷數 COUNT 和收合按鈕。"
  (let ((height (round (* 42 (/ (aref (font-info "Segoe UI-12") 2) 16.0)))))
    (list (propertize " " 'display `(space :width 2 :height (,height) :ascent 65))
          (propertize "Problems    " 'face 'traceforge-workbench-panel)
          (propertize " File " 'face 'tab-line-tab-current)
          (propertize (format "%d " count) 'face 'tab-line-tab-current)
          (propertize " " 'display '(space :align-to (- right 6)))
          (propertize "  −  " 'face 'traceforge-workbench-panel 'mouse-face 'highlight 'pointer 'hand
                      'keymap traceforge-problems--hide-map 'help-echo "Hide"))))

(defun traceforge-problems--empty ()
  "沒有可顯示的診斷時，在來源分頁核對檢查狀態。"
  (let ((name (file-name-nondirectory buffer-file-name)))
    (pcase (funcall traceforge-problems--state)
      ('reported (format "No problems in %s" name))
      ('waiting (format "Analyzing %s" name))
      ((and text (pred stringp)) text)
      (_ (error "無法辨識檢查狀態")))))

(defun traceforge-problems--before (a b)
  "判斷 A 是否在 B 前面。同一位置先列出較嚴重的問題。"
  (if (= (overlay-start a) (overlay-start b))
      (> (overlay-get a 'severity) (overlay-get b 'severity))
    (< (overlay-start a) (overlay-start b))))

(defun traceforge-problems--key (overlay)
  "以標記 OVERLAY 的位置、等級與原始訊息辨認相同診斷。"
  (list (overlay-start overlay) (overlay-get overlay 'category)
        (flymake-diagnostic-message (overlay-get overlay 'flymake-diagnostic))))

(defun traceforge-problems--icon (category)
  "為診斷類別 CATEGORY 選擇圖示與顏色。"
  (pcase category
    ('flymake-warning (propertize "▲" 'face 'warning))
    ('flymake-note (propertize "ⓘ" 'face 'font-lock-comment-face))
    (_ (propertize "●" 'face 'error))))

(defun traceforge-problems--label (raw)
  "將 RAW 轉為單行，只有超寬訊息才需要截斷。"
  (let ((text (substring-no-properties raw)))
    (when (string-match-p "[[:cntrl:]]" text)
      (setq text (replace-regexp-in-string "[[:cntrl:]]+" " " text)))
    (if (<= (string-width text) 240) text (truncate-string-to-width text 240 nil nil "…"))))

(defun traceforge-problems--row (overlay line column)
  "建立 OVERLAY 在 LINE 行 COLUMN 欄的顯示，保留原始資訊供定位與複製。"
  (let* ((key (traceforge-problems--key overlay))
         (label (traceforge-problems--label (nth 2 key)))
         (suffix (propertize (format "  %d:%d" line column) 'face 'shadow))
         (row (concat "  " (traceforge-problems--icon (cadr key)) "  " label suffix)))
    (add-text-properties 0 (length row)
                         (list 'tf-problem overlay 'tf-key key 'mouse-face 'highlight 'pointer 'hand) row)
    row))

(defun traceforge-problems--ordered (items)
  "按位置走訪 ITEMS，只計算前後兩筆之間的行數。"
  (let ((line 1) (previous (point-min)) rows)
    (dolist (overlay (sort items #'traceforge-problems--before))
      (goto-char (overlay-start overlay))
      (let ((start (line-beginning-position)))
        (cl-incf line (count-lines previous start))
        (setq previous start)
        (push (traceforge-problems--row overlay line (1+ (- (point) start))) rows)))
    (nreverse rows)))

(defun traceforge-problems--visible-p (overlay)
  "只保留起點在文件可見範圍內的診斷標記 OVERLAY。"
  (and (overlay-get overlay 'flymake-diagnostic)
       (<= (point-min) (overlay-start overlay) (point-max))))

(defun traceforge-problems--rows (source)
  "讀取 SOURCE 可見範圍內的實際診斷標記。無結果時回傳原因字串。"
  (if (not source) "Open file in editor to see problems"
    (with-current-buffer source
      (save-excursion
        (let ((items (and flymake-mode
                          (seq-filter #'traceforge-problems--visible-p
                                      (overlays-in (point-min) (point-max))))))
          (save-restriction
            (widen)
            (or (traceforge-problems--ordered items)
                (traceforge-problems--empty))))))))

(defun traceforge-problems--untrack ()
  "解除選取列的位置追蹤。"
  (when traceforge-problems--marker (set-marker traceforge-problems--marker nil))
  (setq traceforge-problems--tracked nil traceforge-problems--marker nil))

(defun traceforge-problems--track ()
  "依命令或更新後的實際選取列，追蹤原診斷隨編輯移動的位置。"
  (let ((overlay (get-text-property (line-beginning-position) 'tf-problem)))
    (unless (eq overlay traceforge-problems--tracked)
      (traceforge-problems--untrack)
      (when (and overlay (overlay-buffer overlay))
        (setq traceforge-problems--tracked overlay
              traceforge-problems--marker (make-marker))
        (set-marker-insertion-type traceforge-problems--marker t)
        (set-marker traceforge-problems--marker (overlay-start overlay) (overlay-buffer overlay))))))

(defun traceforge-problems--selection ()
  "診斷已由新回報取代時，用追蹤位置比對同一筆選取。"
  (let* ((position (line-beginning-position))
         (overlay (get-text-property position 'tf-problem))
         (key (get-text-property position 'tf-key)))
    (cond ((and overlay (overlay-buffer overlay)) (traceforge-problems--key overlay))
          ((and overlay (eq overlay traceforge-problems--tracked)
                (eq (marker-buffer traceforge-problems--marker) flymake--diagnostics-buffer-source))
           (cons (marker-position traceforge-problems--marker) (cdr key)))
          (t key))))

(defun traceforge-problems--index (rows)
  "在更新後的 ROWS 找回相同診斷，否則保留最接近的選取列。"
  (let ((key (traceforge-problems--selection)))
    (or (cl-position key rows :key (lambda (row) (get-text-property 0 'tf-key row)) :test #'equal)
        (min (1- (line-number-at-pos)) (1- (length rows))))))

(defun traceforge-problems--render (window)
  "重建 WINDOW 的問題清單，不移動編輯區或取得焦點。"
  (with-current-buffer traceforge-problems--panel
    (goto-char (window-point window))
    (let* ((source (traceforge-problems--source))
           (rows (traceforge-problems--rows source))
           (same (eq source flymake--diagnostics-buffer-source))
           (count (if (stringp rows) 0 (length rows)))
           (index (if (and same (> count 0)) (traceforge-problems--index rows) 0))
           (inhibit-read-only t))
      (setq flymake--diagnostics-buffer-source source
            tab-line-format (traceforge-problems--title count))
      (erase-buffer)
      (insert (if (stringp rows) (concat "   " rows) (string-join rows "\n")))
      (goto-char (point-min))
      (forward-line index)
      (set-window-point window (point))
      (traceforge-problems--track)
      (unless same (set-window-start window (point-min)))
      (hl-line-highlight)
      (set-buffer-modified-p nil))))

(defun traceforge-problems--cancel ()
  "撤回尚未交付的更新。"
  (when traceforge-problems--timer
    (cancel-timer traceforge-problems--timer)
    (setq traceforge-problems--timer nil)))

(defun traceforge-problems--update ()
  "只重建仍可見的內容。"
  (traceforge-problems--cancel)
  (when-let* ((window (traceforge-problems--window)))
    (let ((gc-cons-threshold (max gc-cons-threshold (* 8 1024 1024))))
      (traceforge-problems--render window))))

(defun traceforge-problems--schedule (&rest _)
  "合併 Flymake 通知、信任變更與編輯區檔案的狀態更新。"
  (when (and (not traceforge-problems--timer) (traceforge-problems--window))
    (setq traceforge-problems--timer (run-at-time 0.025 nil #'traceforge-problems--update))))

(defun traceforge-problems--window-change (_frame)
  "切換分頁時更新，其他窗格改變不重建清單。"
  (when (and (traceforge-problems--window)
             (not (eq (traceforge-problems--source)
                      (buffer-local-value 'flymake--diagnostics-buffer-source traceforge-problems--panel))))
    (traceforge-problems--cancel)
    (setq traceforge-problems--timer (run-at-time 0 nil #'traceforge-problems--update))))

(defun traceforge-problems--selected ()
  "只交付目前可見來源仍有效的標記，失效時更新內容。"
  (let* ((overlay (get-text-property (line-beginning-position) 'tf-problem))
         (source (traceforge-problems--source)))
    (unless overlay (user-error "尚未選取問題"))
    (unless (and source (eq source (overlay-buffer overlay))
                 (with-current-buffer source
                   (and flymake-mode (<= (point-min) (overlay-start overlay) (point-max)))))
      (traceforge-problems--update)
      (user-error "問題已變更，請重新選擇"))
    overlay))

(defun traceforge-problems-copy ()
  "依目前複製鍵位取得完整訊息，保留換行。"
  (interactive)
  (let ((overlay (traceforge-problems--selected)))
    (kill-new (substring-no-properties (flymake-diagnostic-message (overlay-get overlay 'flymake-diagnostic))))))

(defun traceforge-problems--jump ()
  "在編輯區跳到所選問題的當前位置。"
  (interactive)
  (let ((target (overlay-start (traceforge-problems--selected))))
    (traceforge-workbench-focus)
    (unless (= target (point))
      (goto-char target)
      (deactivate-mark)
      (run-hooks 'traceforge-workbench-move-hook))))

(defun traceforge-problems--edit-source ()
  "只在選取診斷列時定位，過期診斷仍由跳轉命令提示。"
  (when (get-text-property (line-beginning-position) 'tf-problem)
    (traceforge-problems--jump)
    t))

(defun traceforge-problems--click (event)
  "只接受清單內的 EVENT，空白處不定位。"
  (interactive "e")
  (let* ((start (event-start event)) (window (posn-window start)) (pos (posn-point start)))
    (when (and (eq window (traceforge-problems--window)) (integerp pos)
               (get-text-property pos 'tf-problem traceforge-problems--panel))
      (select-window window)
      (goto-char pos)
      (beginning-of-line)
      t)))

(defun traceforge-problems--double (event)
  "雙擊 EVENT 選取並跳到問題。"
  (interactive "e")
  (when (traceforge-problems--click event) (traceforge-problems--jump)))

(defun traceforge-problems--move (step)
  "在問題清單移動 STEP 列，不超過首末列。"
  (forward-line step)
  (beginning-of-line))

(defun traceforge-problems--page ()
  "翻頁保留一列供對照。"
  (max 1 (1- (window-body-height))))

(defun traceforge-problems--map (keys)
  "依複製按鍵 KEYS 建立本地清單操作。"
  (let ((map (define-keymap
               "<escape>" #'traceforge-workbench-focus
               "<return>" #'traceforge-problems--jump
               "<down>" (lambda () (interactive) (traceforge-problems--move 1))
               "<up>" (lambda () (interactive) (traceforge-problems--move -1))
               "<next>" (lambda () (interactive) (traceforge-problems--move (traceforge-problems--page)))
               "<prior>" (lambda () (interactive) (traceforge-problems--move (- (traceforge-problems--page))))
               "<down-mouse-1>" #'ignore "<double-down-mouse-1>" #'ignore
               "<mouse-1>" #'traceforge-problems--click "<double-mouse-1>" #'traceforge-problems--double)))
    (dolist (key keys) (keymap-set map key #'traceforge-problems-copy))
    map))

(defun traceforge-problems--bindings (_windows)
  "按目前方案同步可見工具窗的複製鍵，不變更其他緩衝區。"
  (when (traceforge-problems--window)
    (with-current-buffer traceforge-problems--panel
      (let ((keys (and (assoc "$Copy" (traceforge-actions-catalog)) (traceforge-actions-keys "$Copy"))))
        (unless (equal keys traceforge-problems--keys)
          (use-local-map (traceforge-problems--map keys))
          (setq traceforge-problems--keys keys))))))

(defun traceforge-problems--release ()
  "移除通知並停止未完成的更新。"
  (traceforge-problems--cancel)
  (traceforge-problems--untrack)
  (remove-hook 'traceforge-lsp-state-hook #'traceforge-problems--schedule)
  (remove-hook 'flymake-mode-hook #'traceforge-problems--schedule)
  (remove-hook 'eglot-managed-mode-hook #'traceforge-problems--schedule)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-problems--schedule)
  (remove-hook 'window-buffer-change-functions #'traceforge-problems--window-change)
  (remove-function pre-redisplay-function #'traceforge-problems--bindings)
  (setq traceforge-problems--panel nil traceforge-problems--state nil traceforge-problems--id nil))

(defun traceforge-problems--create ()
  "沿用 Flymake 清單回報通知，交由工作台管理顯示與操作。"
  (setq traceforge-problems--panel (generate-new-buffer " *TraceForge Problems*"))
  (with-current-buffer traceforge-problems--panel
    (flymake-diagnostics-buffer-mode)
    (setq-local revert-buffer-function #'traceforge-problems--schedule
                traceforge-actions-edit-source-function #'traceforge-problems--edit-source
                traceforge-problems--keys 'initial
                hl-line-sticky-flag t truncate-lines t cursor-type nil
                header-line-format nil mode-line-format nil)
    (face-remap-add-relative 'default 'traceforge-workbench-panel)
    (hl-line-mode 1)
    (add-hook 'post-command-hook #'traceforge-problems--track nil t)
    (add-hook 'kill-buffer-hook #'traceforge-problems--release nil t))
  (add-hook 'traceforge-lsp-state-hook #'traceforge-problems--schedule)
  (add-hook 'flymake-mode-hook #'traceforge-problems--schedule)
  (add-hook 'eglot-managed-mode-hook #'traceforge-problems--schedule)
  (add-hook 'traceforge-trust-ui-session-hook #'traceforge-problems--schedule)
  (add-hook 'window-buffer-change-functions #'traceforge-problems--window-change)
  (add-function :before pre-redisplay-function #'traceforge-problems--bindings))

(defun traceforge-problems-toggle (id state)
  "切換 ID 的工具窗，以 STATE 取得目前文件的檢查狀態。"
  (unless (boundp 'flymake--diagnostics-buffer-source)
    (user-error "目前 Flymake 不支援問題清單，請使用 GNU Emacs 31.1"))
  (unless (functionp state) (user-error "缺少檢查狀態函式"))
  (unless (buffer-live-p traceforge-problems--panel) (traceforge-problems--create))
  (setq traceforge-problems--id id traceforge-problems--state state)
  (traceforge-workbench-toggle-bottom id traceforge-problems--panel)
  (traceforge-problems--bindings nil)
  (traceforge-problems--update))

(defun traceforge-problems-stop ()
  "移除本工具的內容與通知。"
  (when (buffer-live-p traceforge-problems--panel)
    (traceforge-problems--hide)
    (kill-buffer traceforge-problems--panel)))

(provide 'traceforge-problems)
;;; traceforge-problems.el ends here
