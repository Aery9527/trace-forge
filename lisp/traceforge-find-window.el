;;; traceforge-find-window.el --- Find 工具窗 -*- lexical-binding: t; -*-
(require 'button)
(require 'traceforge-actions)
(require 'traceforge-workbench)

(defconst traceforge-find-window--id "ActivateFindToolWindow" "Find 工具窗的全域動作。")
(defconst traceforge-find-window--name "Find" "標題與工具清單共用的名稱。")
(defvar traceforge-find-window--installed nil "本模組是否已成功登記動作。")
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
    (nil "Find Usages" "Usages of code elements across the project."))
  "空白頁各列的動作識別碼、固定標籤與說明。")

(defvar-local traceforge-find-window--state nil "目前顯示的動作、鍵位與窗格大小。")

(defun traceforge-find-window--bindings ()
  "傳回已登記動作的第一組鍵位，未綁定時使用空字串。"
  (let ((catalog (traceforge-actions-catalog)))
    (cl-loop for (id) in traceforge-find-window--links
             when (eq 'global (cdr (assoc id catalog)))
             collect (cons id (or (car (traceforge-actions-keys id)) "")))))

(defun traceforge-find-window--execute (id)
  "聚焦 Find，再執行已登記的動作 ID。"
  (when-let* ((window (get-buffer-window traceforge-find-window--page)))
    (select-window window)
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

(defun traceforge-find-window--before-display (_windows)
  "即使焦點在其他窗格或視窗，仍更新可見的 Find 內容。"
  (with-demoted-errors "Find 更新失敗 %S"
    (when-let* (((buffer-live-p traceforge-find-window--page))
                (window (get-buffer-window traceforge-find-window--page t)))
      (traceforge-find-window--refresh window))))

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

(defun traceforge-find-window-toggle ()
  "切換 Find 工具窗。"
  (interactive)
  (unless (and traceforge-find-window--installed (traceforge-workbench-editor-window))
    (user-error "請先啟用工作台與 Find 工具窗"))
  (let ((known (rassoc traceforge-find-window--id (traceforge-workbench-tools))) complete)
    (traceforge-workbench-register-bottom traceforge-find-window--id traceforge-find-window--name "\ue721")
    (unwind-protect
        (prog1 (traceforge-workbench-toggle-bottom traceforge-find-window--id (traceforge-find-window--buffer))
          (setq complete t))
      (unless (or complete known) (traceforge-find-window-close)))))

(defun traceforge-find-window--release ()
  "釋放本模組建立的工具內容。"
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
  (traceforge-actions-register traceforge-find-window--id #'traceforge-find-window-toggle '(:keys ("M-3")))
  (setq traceforge-find-window--installed t))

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
    (traceforge-actions-unregister traceforge-find-window--id)
    (setq traceforge-find-window--installed nil)
    (traceforge-find-window--release))))

(provide 'traceforge-find-window)
;;; traceforge-find-window.el ends here
