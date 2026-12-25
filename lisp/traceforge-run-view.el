;;; traceforge-run-view.el --- Run 操作介面 -*- lexical-binding: t; -*-

(require 'traceforge-actions)
(declare-function traceforge-run-console-input-start "traceforge-run-console" ())
(declare-function traceforge-run-console-live-p "traceforge-run-console" ())
(declare-function traceforge-run-console-send "traceforge-run-console" ())
(declare-function traceforge-run-console-eof "traceforge-run-console" ())
(defvar comint-input-ring-index)

(defvar-local traceforge-run-view--notify nil "工具操作通知。")
(defvar-local traceforge-run-view--name nil "目前的執行名稱。")
(defvar-local traceforge-run-view--listener nil "鍵位變更時更新本緩衝區。")
(defvar-local traceforge-run-view--undo nil "由新到舊的待送區變更，每筆包含同一操作的反向編輯。")
(defvar-local traceforge-run-view--redo nil "待重做的編輯。")
(defvar-local traceforge-run-view--removed nil "這次編輯刪除的文字。")
(defvar-local traceforge-run-view--join nil "下一次編輯是否併入上一筆。")
(defconst traceforge-run-view--limit 100 "待送區保留的操作筆數。")

(defun traceforge-run-view--start ()
  "取得主控台保存的待送區起點，包含建置結束至交接之間的編輯。"
  (traceforge-run-console-input-start))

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
    (pcase-dolist (`(,key . ,command) '(([up] . comint-previous-input) ([down] . comint-next-input)
                                      ([delete] . delete-char) ([backspace] . backward-delete-char)))
      (unless (lookup-key map key) (define-key map key command)))
    (traceforge-run-view--use-map map 'close)))

(defun traceforge-run-view--use-map (map event)
  "安裝 MAP，將關閉分頁轉為 EVENT。"
  (define-key map [escape] (lambda () (interactive) (traceforge-run-view--request 'focus)))
  (define-key map [remap traceforge-workbench-close]
              (lambda () (interactive) (traceforge-run-view--request event)))
  (use-local-map map))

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

(defun traceforge-run-view--tab ()
  "依可用寬度顯示分頁、操作和目前狀態。"
  (let* ((live (traceforge-run-console-live-p))
         (width (max 6 (min 36 (- (window-width) 39))))
         (name (truncate-string-to-width traceforge-run-view--name width nil nil "…"))
         (style (list traceforge-run-view--font '(:inherit tab-line-tab-current :box nil)))
         (stop " ■ "))
    (concat (propertize "  ▶ " 'face (cons (if live 'success 'shadow) style))
            (propertize (string-replace "%" "%%" name) 'face style 'help-echo traceforge-run-view--name)
            (propertize (traceforge-run-view--button "  ×  " "Close Tab" 'close) 'face style)
            (propertize (traceforge-run-view--button "   ↻  " "Rerun" 'rerun) 'face 'success)
            (if live (propertize (traceforge-run-view--button stop "Stop" 'stop) 'face 'error)
              (propertize stop 'face 'shadow)))))

(defun traceforge-run-view--header ()
  "顯示 Run 標題、選用的分頁與收合按鈕。"
  (concat (propertize " " 'display '(space :height 1.75 :ascent 70 :width 0.5))
          (propertize "  Run    " 'face (list 'bold traceforge-run-view--font))
          (when traceforge-run-view--name (traceforge-run-view--tab))
          (propertize " " 'display '(space :align-to (- right 5)))
          (propertize (traceforge-run-view--button "  −  " "Hide" 'hide)
                      'face traceforge-run-view--font)))

(defun traceforge-run-view-refresh ()
  "要求更新目前分頁，不改變焦點。"
  (force-mode-line-update))

(defun traceforge-run-view--detach ()
  "解除鍵位監聽及標題按鈕通知。"
  (remove-hook 'traceforge-actions-keymap-hook traceforge-run-view--listener)
  (setq traceforge-run-view--listener nil traceforge-run-view--notify nil))

(defun traceforge-run-view--install (notify update)
  "安裝 NOTIFY，現在及每次鍵位變更時執行 UPDATE。"
  (funcall update)
  (let ((owner (current-buffer)))
    (setq traceforge-run-view--notify notify
          traceforge-run-view--listener (lambda () (with-current-buffer owner (funcall update)))))
  (setq-local header-line-format '(:eval (traceforge-run-view--header))
              tab-line-format nil mode-line-format nil display-line-numbers nil)
  (add-hook 'kill-buffer-hook #'traceforge-run-view--detach nil t)
  (add-hook 'change-major-mode-hook #'traceforge-run-view--detach nil t)
  (add-hook 'traceforge-actions-keymap-hook traceforge-run-view--listener))

(defun traceforge-run-view--hint (id label detail)
  "為已登記的 ID 顯示 LABEL、快捷鍵和說明 DETAIL。"
  (when (assoc id (traceforge-actions-catalog))
    (let ((keys (mapconcat #'traceforge-actions-key-name (traceforge-actions-keys id) " / ")))
      (insert (propertize label 'face 'bold))
      (unless (string-empty-p keys) (insert "   " (propertize keys 'face 'traceforge-appearance-warning-link)))
      (insert "\n" detail "\n"))))

(defun traceforge-run-view--center (window)
  "將操作提示置於 WINDOW 中央，窄窗依可用寬度換行。"
  (let* ((width (window-body-width window))
         (height (window-body-height window))
         (lines (count-screen-lines (point-min) (point-max) nil window)))
    (goto-char (point-min))
    (while (not (eobp))
      (let ((pad (/ (- width (string-width (buffer-substring (point) (line-end-position)))) 2)))
        (when (> pad 0) (insert (make-string pad ?\s))))
      (forward-line 1))
    (goto-char (point-min))
    (insert (make-string (max 0 (/ (- height lines) 2)) ?\n))
    (goto-char (point-min))))

(defun traceforge-run-view--draw (&optional window)
  "在 WINDOW 重排操作提示，或更新目前緩衝區的提示。"
  (let ((inhibit-read-only t) (target (or window (get-buffer-window))))
    (erase-buffer)
    (traceforge-run-view--hint "RunClass" "Run current file" "Use this shortcut in the editor")
    (when (and (> (buffer-size) 0) (assoc "Run" (traceforge-actions-catalog))) (insert "\n"))
    (traceforge-run-view--hint "Run" "Run" "Run the last file, or the current file if none")
    (when target (traceforge-run-view--center target))
    (set-buffer-modified-p nil)))

(defun traceforge-run-view-empty (notify)
  "在專用空白緩衝區顯示操作提示，以 NOTIFY 通知收合或回編輯區。"
  (unless (and (functionp notify) (not traceforge-run-view--notify) (zerop (buffer-size))
               (not buffer-file-name) (not (get-buffer-process (current-buffer))))
    (user-error "請提供空白專用緩衝區與通知函式"))
  (special-mode)
  (setq-local cursor-type nil truncate-lines nil)
  (traceforge-run-view--use-map (make-sparse-keymap) 'hide)
  (traceforge-run-view--install notify #'traceforge-run-view--draw)
  (add-hook 'window-size-change-functions #'traceforge-run-view--draw nil t))

(defun traceforge-run-view-attach (name notify)
  "在目前主控台顯示執行名稱 NAME，以 NOTIFY 通知單一操作事件。"
  (unless (and (featurep 'traceforge-run-console) (traceforge-run-console-live-p) (not traceforge-run-view--notify)
               (stringp name) (not (string-blank-p name)) (not (string-match-p "[\r\n]" name))
               (functionp notify))
    (user-error "需要尚未接上介面的執行主控台、單行名稱與通知函式"))
  (setq traceforge-run-view--name (substring-no-properties name))
  (traceforge-run-view--install notify #'traceforge-run-view--map)
  (add-hook 'pre-command-hook #'traceforge-run-view--begin -90 t)
  (add-hook 'before-change-functions #'traceforge-run-view--before nil t)
  (add-hook 'after-change-functions #'traceforge-run-view--after nil t)
  (traceforge-run-view-refresh))

(provide 'traceforge-run-view)
;;; traceforge-run-view.el ends here
