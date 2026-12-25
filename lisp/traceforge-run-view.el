;;; traceforge-run-view.el --- Run 操作介面 -*- lexical-binding: t; -*-

(require 'traceforge-actions)
(require 'traceforge-run-console)

(defvar-local traceforge-run-view--notify nil "工具操作通知。")
(defvar-local traceforge-run-view--name nil "目前的執行名稱。")
(defvar-local traceforge-run-view--listener nil "鍵位變更時更新本緩衝區。")
(defvar-local traceforge-run-view--undo nil "由新到舊的待送區變更，每筆包含同一操作的反向編輯。")
(defvar-local traceforge-run-view--redo nil "待重做的編輯。")
(defvar-local traceforge-run-view--removed nil "這次編輯刪除的文字。")
(defvar-local traceforge-run-view--join nil "下一次編輯是否併入上一筆。")
(defconst traceforge-run-view--limit 100 "待送區保留的操作筆數。")

(defun traceforge-run-view--start ()
  "取得待送區起點，無程序時回傳 nil。"
  (when-let* ((proc (get-buffer-process (current-buffer))))
    (marker-position (process-mark proc))))

(defun traceforge-run-view--check ()
  "要求游標及選取範圍都在可編輯區內，回傳該區起點。"
  (let ((base (traceforge-run-view--start)))
    (when (or buffer-read-only (not base) (< (if (use-region-p) (region-beginning) (point)) base))
      (user-error "請在主控台的待送區編輯"))
    base))

(defun traceforge-run-view--begin ()
  "以命令分隔紀錄，合併連續打字。"
  (setq traceforge-run-view--join
        (and (eq this-command 'self-insert-command) (eq last-command this-command)))
  ;; 在自動取代選取前攔截，避免刪除失敗後仍在待送區末端插入。
  (when (and (use-region-p) (symbolp this-command)
             (or (get this-command 'delete-selection)
                 (memq this-command '(self-insert-command delete-char backward-delete-char)))
             (< (region-beginning) (or (traceforge-run-view--start) (point-max))))
    (setq this-command #'ignore)))

(defun traceforge-run-view--before (start end)
  "記住 START 到 END 之間將被取代的文字。主控台寫入時會暫時解除唯讀限制。"
  (setq traceforge-run-view--removed
        (and (not inhibit-read-only) (not buffer-read-only)
             (>= start (or (traceforge-run-view--start) (1+ (point-max))))
             (cons start (buffer-substring-no-properties start end)))))

(defun traceforge-run-view--record (edit)
  "將 EDIT 放入本次操作，連續插入只累計長度。"
  (let* ((group (car traceforge-run-view--undo))
         (prev (car group)))
    (cond
     ((not (and group traceforge-run-view--join))
      (push (list edit) traceforge-run-view--undo)
      (when-let* ((tail (nthcdr (1- traceforge-run-view--limit) traceforge-run-view--undo)))
        (setcdr tail nil)))
     ((and (string-empty-p (nth 2 edit)) (string-empty-p (nth 2 prev))
           (= (car edit) (+ (car prev) (cadr prev))))
      (cl-incf (cadr prev) (cadr edit)))
     (t (push edit (car traceforge-run-view--undo))))
    (setq traceforge-run-view--join t traceforge-run-view--redo nil)))

(defun traceforge-run-view--after (start end old)
  "記錄 START 到 END 的變更，只還原實際被替換的 OLD 個字元。"
  (when-let* ((before traceforge-run-view--removed)
              (base (traceforge-run-view--start))
              ((>= start base)))
    (setq traceforge-run-view--removed nil)
    ;; 大小寫轉換可能預告整個單字，卻只修改其中一部分。
    (let ((offset (- start (car before))) (text (cdr before)))
      (if (and (>= offset 0) (<= (+ offset old) (length text)))
          (traceforge-run-view--record
           (list (- start base) (- end start) (substring text offset (+ offset old))))
        (setq traceforge-run-view--undo nil traceforge-run-view--redo nil)))))

(defun traceforge-run-view--reverse (group)
  "套用 GROUP 的反向編輯，回傳可還原本次操作的紀錄。"
  (let ((base (traceforge-run-view--check)) (inhibit-modification-hooks t) inverse)
    (deactivate-mark)
    (setq comint-input-ring-index nil)
    (pcase-dolist (`(,offset ,size ,text) group)
      (let ((start (+ base offset)))
        (goto-char start)
        (push (list offset (length text) (buffer-substring-no-properties start (+ start size))) inverse)
        (delete-region start (+ start size))
        (insert text)))
    inverse))

(defun traceforge-run-view--undo ()
  "復原一筆待送區編輯。"
  (interactive)
  (when traceforge-run-view--undo
    (push (traceforge-run-view--reverse (car traceforge-run-view--undo)) traceforge-run-view--redo)
    (pop traceforge-run-view--undo)))

(defun traceforge-run-view--redo ()
  "重做一筆待送區編輯。"
  (interactive)
  (when traceforge-run-view--redo
    (push (traceforge-run-view--reverse (car traceforge-run-view--redo)) traceforge-run-view--undo)
    (pop traceforge-run-view--redo)))

(defun traceforge-run-view--copy ()
  "只複製反白的純文字。"
  (interactive)
  (when (use-region-p)
    (kill-new (buffer-substring-no-properties (region-beginning) (region-end)))))

(defun traceforge-run-view--cut ()
  "只剪下完全落在待送區的選取。"
  (interactive)
  (when (use-region-p)
    (traceforge-run-view--check)
    (traceforge-run-view--copy)
    (delete-region (region-beginning) (region-end))
    (deactivate-mark)))

(defun traceforge-run-view--paste ()
  "將剪貼文字原樣插入待送區，不帶入屬性。"
  (interactive)
  (traceforge-run-view--check)
  (when-let* ((text (gui-get-selection 'CLIPBOARD)) ((stringp text)) ((not (string-empty-p text))))
    (when (use-region-p) (delete-region (region-beginning) (region-end)))
    (deactivate-mark)
    (insert (substring-no-properties text))))

(defun traceforge-run-view--send ()
  "送出成功後才清空待送區復原紀錄。"
  (interactive)
  (traceforge-run-console-send)
  (setq traceforge-run-view--undo nil traceforge-run-view--redo nil))

(defun traceforge-run-view--eof ()
  "結束輸入，保留輸出及複製。"
  (interactive)
  (traceforge-run-console-eof)
  (setq buffer-read-only t traceforge-run-view--undo nil traceforge-run-view--redo nil))

(defun traceforge-run-view--request (event)
  "將 EVENT 送給本次執行的呼叫端。"
  (when (and traceforge-run-view--notify
             (or (not (eq event 'stop)) (traceforge-run-console-live-p)))
    (funcall traceforge-run-view--notify event)))

(defconst traceforge-run-view--editing
  '(("$Copy" . traceforge-run-view--copy) ("$Cut" . traceforge-run-view--cut)
    ("$Paste" . traceforge-run-view--paste) ("$SelectAll" . mark-whole-buffer)
    ("$Undo" . traceforge-run-view--undo) ("$Redo" . traceforge-run-view--redo))
  "分頁支援的編輯動作。")

(defun traceforge-run-view--map ()
  "以目前的編輯方案取代原主控台按鍵，保留工具動作。"
  (let ((map (make-sparse-keymap)) (catalog (traceforge-actions-catalog)))
    (pcase-dolist (`(,id . ,command) traceforge-run-view--editing)
      (dolist (key (and (assoc id catalog) (traceforge-actions-keys id)))
        (define-key map (kbd key) command)))
    (dolist (key '([return] [13] [kp-enter])) (define-key map key #'traceforge-run-view--send))
    (define-key map [4] #'traceforge-run-view--eof)
    (define-key map [escape] (lambda () (interactive) (traceforge-run-view--request 'focus)))
    (define-key map [remap traceforge-workbench-close]
                (lambda () (interactive) (traceforge-run-view--request 'close)))
    (pcase-dolist (`(,key . ,command) '(([up] . comint-previous-input) ([down] . comint-next-input)
                                      ([delete] . delete-char) ([backspace] . backward-delete-char)))
      (unless (lookup-key map key) (define-key map key command)))
    (use-local-map map)))

(defconst traceforge-run-view--font '(:family "Segoe UI" :height 105) "工具標題字型。")

(defun traceforge-run-view--button (label hint event)
  "顯示 LABEL 和 HINT，在標題所屬緩衝區送出 EVENT。"
  (let* ((owner (current-buffer))
         (click (lambda ()
                  (interactive)
                  (when (buffer-live-p owner)
                    (let ((origin (selected-window)))
                      (with-current-buffer owner (traceforge-run-view--request event))
                      (unless (eq origin (selected-window)) (set-buffer (window-buffer))))))))
    (propertize label 'mouse-face 'highlight 'help-echo hint 'pointer 'hand
                'local-map (define-keymap "<header-line> <down-mouse-1>" #'ignore
                                          "<header-line> <mouse-1>" click))))

(defun traceforge-run-view--header ()
  "依可用寬度顯示分頁、操作和目前狀態。"
  (let* ((live (traceforge-run-console-live-p))
         (width (max 6 (min 36 (- (window-width) 39))))
         (name (truncate-string-to-width traceforge-run-view--name width nil nil "…"))
         (style (list traceforge-run-view--font '(:inherit tab-line-tab-current :box nil)))
         (stop " ■ "))
    (concat (propertize " " 'display '(space :height 1.75 :ascent 70 :width 0.5))
            (propertize "  Run    " 'face (list 'bold traceforge-run-view--font))
            (propertize "  ▶ " 'face (cons (if live 'success 'shadow) style))
            (propertize (string-replace "%" "%%" name) 'face style 'help-echo traceforge-run-view--name)
            (propertize (traceforge-run-view--button "  ×  " "Close Tab" 'close) 'face style)
            (propertize (traceforge-run-view--button "   ↻  " "Rerun" 'rerun) 'face 'success)
            (if live (propertize (traceforge-run-view--button stop "Stop" 'stop) 'face 'error)
              (propertize stop 'face 'shadow))
            (propertize " " 'display '(space :align-to (- right 5)))
            (propertize (traceforge-run-view--button "  −  " "Hide" 'hide)
                        'face traceforge-run-view--font))))

(defun traceforge-run-view-refresh ()
  "要求更新目前分頁，不改變焦點。"
  (force-mode-line-update))

(defun traceforge-run-view--detach ()
  "解除鍵位監聽及標題按鈕通知。"
  (remove-hook 'traceforge-actions-keymap-hook traceforge-run-view--listener)
  (setq traceforge-run-view--listener nil traceforge-run-view--notify nil))

(defun traceforge-run-view-attach (name notify)
  "在目前主控台顯示執行名稱 NAME，以 NOTIFY 通知單一操作事件。"
  (unless (and (traceforge-run-console-live-p) (not traceforge-run-view--notify)
               (stringp name) (not (string-blank-p name)) (not (string-match-p "[\r\n]" name))
               (functionp notify))
    (user-error "需要尚未接上介面的執行主控台、單行名稱與通知函式"))
  (traceforge-run-view--map)
  (let ((owner (current-buffer)))
    (setq traceforge-run-view--name (substring-no-properties name)
          traceforge-run-view--notify notify
          traceforge-run-view--listener (lambda () (with-current-buffer owner (traceforge-run-view--map)))))
  (setq-local header-line-format '(:eval (traceforge-run-view--header))
              tab-line-format nil mode-line-format nil display-line-numbers nil)
  (add-hook 'kill-buffer-hook #'traceforge-run-view--detach nil t)
  (add-hook 'change-major-mode-hook #'traceforge-run-view--detach nil t)
  (add-hook 'traceforge-actions-keymap-hook traceforge-run-view--listener)
  (add-hook 'pre-command-hook #'traceforge-run-view--begin -90 t)
  (add-hook 'before-change-functions #'traceforge-run-view--before nil t)
  (add-hook 'after-change-functions #'traceforge-run-view--after nil t)
  (traceforge-run-view-refresh))

(provide 'traceforge-run-view)
;;; traceforge-run-view.el ends here
