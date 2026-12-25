;;; traceforge-editing.el --- 文字編輯 -*- lexical-binding: t; -*-
(require 'traceforge-actions)
(require 'delsel)

(defun traceforge-editing-temporary-selection ()
  "讓目前選取在一般移動後解除。呼叫前須已啟用標記。"
  ;; 比照滑鼠反白，讓一般移動解除選取，Shift 移動則保留原起點。
  (unless (eq (car-safe transient-mark-mode) 'only)
    (setq-local transient-mark-mode
                (cons 'only (unless (eq transient-mark-mode 'lambda) transient-mark-mode))))
  (setq deactivate-mark nil))

(defun traceforge-editing--select (start end)
  "選取 START 至 END，延續到下一個命令。"
  (goto-char start)
  (push-mark (point) t t)
  (goto-char end)
  (traceforge-editing-temporary-selection))

(defun traceforge-editing-copy ()
  "複製選取，無選取時選取整行並保留整行貼上語意。"
  (interactive)
  (if (use-region-p)
      (kill-new (buffer-substring-no-properties (region-beginning) (region-end)))
    (let* ((begin (line-beginning-position))
           (end (line-beginning-position 2))
           (text (buffer-substring-no-properties begin end)))
      (unless (string-suffix-p "\n" text) (setq text (concat text "\n")))
      (kill-new (propertize text 'traceforge-whole-line t))
      (traceforge-editing--select begin end))))

(defun traceforge-editing-cut ()
  "剪下選取或目前行，游標移到範圍開頭。"
  (interactive "*")
  (traceforge-editing-copy)
  (delete-region (region-beginning) (region-end))
  (deactivate-mark))

(defun traceforge-editing--paste-line ()
  "貼上純文字，移除尾端換行，若仍有多行則保留選取並提示。"
  (interactive "*")
  (let ((text (replace-regexp-in-string "[\r\n]+\\'" ""
                                        (substring-no-properties (current-kill 0)))))
    (when (string-match-p "[\r\n]" text) (user-error "此欄位只接受單行文字"))
    (atomic-change-group
      (when (use-region-p) (delete-region (region-beginning) (region-end)))
      (insert text))
    (deactivate-mark)))

(defun traceforge-editing-single-line-map ()
  "建立獨立的單行輸入欄鍵位表。"
  (define-keymap
    "<remap> <traceforge-editing-paste>" #'traceforge-editing--paste-line
    "<remap> <traceforge-editing-duplicate>" #'ignore
    "<remap> <traceforge-editing-delete-line>" #'ignore
    "<remap> <traceforge-editing-newline>" #'ignore
    "<remap> <traceforge-editing-before>" #'ignore
    "<remap> <traceforge-editing-join>" #'ignore
    "<remap> <traceforge-editing-comment>" #'ignore
    "<remap> <newline>" #'ignore
    "<remap> <open-line>" #'ignore
    "<remap> <electric-newline-and-maybe-indent>" #'ignore
    "<remap> <default-indent-new-line>" #'ignore))

(defun traceforge-editing-paste ()
  "以最新剪貼文字取代選取，整行內容插在目前行之前。"
  (interactive "*")
  (let* ((text (current-kill 0))
         (whole (get-text-property 0 'traceforge-whole-line text)))
    (atomic-change-group
      (cond
       ((use-region-p) (delete-region (region-beginning) (region-end)))
       (whole (beginning-of-line)))
      (insert (substring-no-properties text)))
    (deactivate-mark)))

(defun traceforge-editing-select-all ()
  "選取整份文件，游標放在最後。"
  (interactive)
  (traceforge-editing--select (point-min) (point-max)))

(declare-function traceforge-edit-batch-replay "traceforge-edit-batch" (direction))

(defun traceforge-editing--batch (direction)
  "只在已載入整批編輯時檢查 DIRECTION 對應的紀錄，受阻時保留原錯誤。"
  (and (featurep 'traceforge-edit-batch)
       (traceforge-edit-batch-replay direction)))

(declare-function traceforge-edit-batch-notify "traceforge-edit-batch" (action))

(defun traceforge-editing--native (command)
  "執行單檔復原或重做 COMMAND，歷史更新完畢後才回報掛鉤錯誤。"
  (let ((undo-limit most-positive-fixnum)
        (undo-strong-limit most-positive-fixnum)
        (undo-outer-limit nil)
        (inhibit-quit t))
    (if (not (featurep 'traceforge-edit-batch))
        (funcall command 1)
      (when-let* ((err (traceforge-edit-batch-notify (lambda () (funcall command 1)))))
        (signal (car err) (cdr err))))))

(defvar traceforge-editing-after-replay-hook nil "在成功復原或重做的發起文件中執行，不傳參數。")

(defun traceforge-editing-undo ()
  "復原最近一次編輯，忽略目前選取範圍。"
  (interactive "*")
  (deactivate-mark)
  (unless (traceforge-editing--batch 'undo)
    (traceforge-editing--native #'undo-only))
  (run-hooks 'traceforge-editing-after-replay-hook))

(defun traceforge-editing-redo ()
  "重做一筆一般編輯或整批修改。"
  (interactive "*")
  (unless (traceforge-editing--batch 'redo)
    (traceforge-editing--native #'undo-redo))
  (run-hooks 'traceforge-editing-after-replay-hook))

(defun traceforge-editing-duplicate ()
  "複製並選取副本，沒有選取就複製目前行並移到相同位置。"
  (interactive "*")
  (if (use-region-p)
      (let ((end (region-end))
            (text (buffer-substring-no-properties (region-beginning) (region-end))))
        (goto-char end)
        (insert text)
        (traceforge-editing--select end (point)))
    (let* ((start (line-beginning-position))
           (offset (- (point) start))
           (text (buffer-substring-no-properties start (line-end-position))))
      (end-of-line)
      (insert "\n" text)
      (goto-char (+ (line-beginning-position) offset)))))

(defun traceforge-editing--lines ()
  "取得所選各行的起點和末行的行尾，不計入只碰到行首的下一行。"
  (let ((first (if (use-region-p) (region-beginning) (point)))
        (last (if (use-region-p) (1- (region-end)) (point))))
    (cons (save-excursion (goto-char first) (line-beginning-position))
          (save-excursion (goto-char last) (line-end-position)))))

(defun traceforge-editing-delete-line ()
  "刪除選取範圍觸及的行，不影響剪貼簿。"
  (interactive "*")
  (let* ((bounds (traceforge-editing--lines))
         (start (car bounds)) (end (cdr bounds)))
    (if (< end (point-max))
        (delete-region start (1+ end))
      (delete-region (max (point-min) (1- start)) end))
    (deactivate-mark)))

(defun traceforge-editing-newline ()
  "在本行後建立新行並依主模式縮排。"
  (interactive "*")
  (end-of-line)
  (newline-and-indent))

(defun traceforge-editing-before ()
  "在本行之前加入空行。"
  (interactive "*")
  (beginning-of-line)
  (open-line 1)
  (indent-according-to-mode))

(defun traceforge-editing-join ()
  "合併目前行與下一行。"
  (interactive "*")
  (unless (save-excursion (end-of-line) (eobp)) (delete-indentation t)))

(defun traceforge-editing--java-comment (begin end)
  "在 BEGIN 至 END 的各行第一欄增加或移除一層 Java 註解。"
  (let ((prefix "//") starts)
    (save-excursion
      (goto-char begin)
      (push begin starts)
      (while (< (line-end-position) end)
        (forward-line 1)
        (push (point) starts))
      (let* ((nonblank (seq-remove (lambda (start)
                                     (goto-char start)
                                     (back-to-indentation)
                                     (eolp))
                                   starts))
             (remove (and nonblank
                          (seq-every-p (lambda (start)
                                         (goto-char start)
                                         (back-to-indentation)
                                         (looking-at-p prefix))
                                       nonblank))))
        ;; 由下往上修改，避免先前的編輯改變下一個位置。
        (dolist (start (if remove nonblank starts))
          (goto-char start)
          (if remove
              (progn (back-to-indentation) (delete-char (length prefix)))
            (insert prefix)))))))

(defun traceforge-editing-comment ()
  "切換行註解。保留既有選取，沒有選取時移動至下一行。"
  (interactive "*")
  (unless (and comment-start (not (string-blank-p comment-start)))
    (user-error "目前的語言模式未提供註解語法"))
  (let* ((bounds (traceforge-editing--lines))
         (begin (car bounds)) (end (cdr bounds)) (selected (use-region-p))
         (caret (point-marker)))
    (atomic-change-group
      (if (derived-mode-p 'java-mode 'java-ts-mode)
          (traceforge-editing--java-comment begin end)
        (comment-or-uncomment-region begin end)))
    (goto-char caret)
    (set-marker caret nil)
    (if selected (setq deactivate-mark nil)
      (let ((column (current-column)))
        (unless (save-excursion (end-of-line) (eobp))
          (forward-line 1)
          (move-to-column column))))))

(defun traceforge-editing--save ()
  "儲存目前的檔案。失敗時回傳檔名與原因，成功或無變更時回傳 nil。"
  (when (and buffer-file-name (buffer-modified-p))
    (condition-case failure
        (progn
          (save-buffer)
          (when (buffer-modified-p) buffer-file-name))
      (error (format "%s (%s)" buffer-file-name (error-message-string failure))))))

(defun traceforge-editing-save-all ()
  "儲存已修改的檔案，最後彙報所有錯誤。"
  (interactive)
  (let (failed)
    (dolist (buffer (buffer-list))
      (when-let* ((_ (buffer-live-p buffer))
                  (failure (with-current-buffer buffer (traceforge-editing--save))))
        (push failure failed)))
    (when failed (user-error "以下檔案未能儲存：%s" (string-join (nreverse failed) "、")))))

(defconst traceforge-editing--commands
  '(("$Copy" traceforge-editing-copy "C-c" "C-<insert>")
    ("$Cut" traceforge-editing-cut "C-x" "S-<delete>")
    ("$Paste" traceforge-editing-paste "C-v" "S-<insert>")
    ("$SelectAll" traceforge-editing-select-all "C-a")
    ("$Undo" traceforge-editing-undo "C-z" "M-<backspace>")
    ("$Redo" traceforge-editing-redo "C-S-z" "M-S-<backspace>")
    ("EditorDuplicate" traceforge-editing-duplicate "C-d")
    ("EditorDeleteLine" traceforge-editing-delete-line "C-y")
    ("EditorStartNewLine" traceforge-editing-newline "S-<return>")
    ("EditorStartNewLineBefore" traceforge-editing-before "C-M-<return>")
    ("EditorJoinLines" traceforge-editing-join "C-S-j")
    ("CommentByLineComment" traceforge-editing-comment "C-/" "C-<kp-divide>"))
  "編輯區命令與 Windows 預設快捷鍵。")

(defvar traceforge-editing--installed nil "由此模組註冊的動作。")
(defvar traceforge-editing--selection nil "啟用之前的選取替換設定。")

(defconst traceforge-editing--replacers
  '(self-insert-command newline c-electric-pound c-electric-brace c-electric-slash
    c-electric-star c-electric-semi&comma c-electric-colon c-electric-paren)
  "取代反白時要與刪除一起復原的命令。")

(defun traceforge-editing--delete-selection ()
  "確認選取起點可以插入後再刪除。拒絕編輯或取消時直接中止。"
  (when (and (not inhibit-read-only) (get-pos-property (region-beginning) 'read-only))
    (signal 'text-read-only nil))
  ;; 磁碟變更提示會讀取另一個按鍵，返回時須還原原本的輸入。
  (let ((this-command this-command) (real-this-command real-this-command)
        (last-command-event last-command-event) (current-prefix-arg current-prefix-arg))
    (delete-active-region)))

(defun traceforge-editing--replace ()
  "在同一命令內取代反白，讓刪除和輸入可以一次復原。"
  (interactive)
  (when (memq real-this-command traceforge-editing--replacers)
    (setq this-command real-this-command)
    (let ((replace (or (eq t (get this-command 'delete-selection))
                       (delete-selection-uses-region-p))))
      (when replace (traceforge-editing--delete-selection))
      (let ((overwrite-mode (and (not replace) overwrite-mode)))
        (call-interactively this-command)))))

(defun traceforge-editing--edge ()
  "依原移動命令前往選取開頭或結尾，並解除反白。"
  (interactive)
  (goto-char (if (eq real-this-command 'left-char) (region-beginning) (region-end)))
  (deactivate-mark))

(defun traceforge-editing--prepare ()
  "依目前選取調整左右移動與輸入取代的行為。"
  (when (and (memq this-command '(left-char right-char))
             (eq this-command real-this-command)
             (not this-command-keys-shift-translated)
             (use-region-p)
             (traceforge-actions-available-p "$SelectAll"))
    (setq this-command #'traceforge-editing--edge))
  ;; Emacs 在命令前掛鉤執行完畢後才加入復原分界，將刪除延到命令內。
  (when (and (memq this-command traceforge-editing--replacers)
             (eq this-command real-this-command)
             delete-selection-mode (not buffer-read-only) (use-region-p)
             (null delete-selection-temporary-region)
             (memq (get this-command 'delete-selection) '(t delete-selection-uses-region-p)))
    (setq this-command #'traceforge-editing--replace)))

(defun traceforge-editing--disable ()
  "僅移除自己安裝的鍵位和選取替換設定。"
  (when traceforge-editing--installed
    (dolist (id traceforge-editing--installed)
      (traceforge-actions-unregister id))
    (setq traceforge-editing--installed nil)
    (remove-hook 'pre-command-hook #'traceforge-editing--prepare)
    (delete-selection-mode (if traceforge-editing--selection 1 -1))))

(defun traceforge-editing--enable ()
  "註冊編輯動作，途中失敗時恢復原狀。"
  (unless traceforge-editing--installed
    (setq traceforge-editing--selection delete-selection-mode)
    (let (complete)
      (unwind-protect
          (progn
            (traceforge-actions-register "SaveAll" #'traceforge-editing-save-all '(:keys ("C-s")))
            (push "SaveAll" traceforge-editing--installed)
            (dolist (entry traceforge-editing--commands)
              (traceforge-actions-register (car entry) (cadr entry)
                                           (list :context 'editor :keys (cddr entry)))
              (push (car entry) traceforge-editing--installed))
            (delete-selection-mode 1)
            (add-hook 'pre-command-hook #'traceforge-editing--prepare -50)
            (setq complete t))
        (unless complete (traceforge-editing--disable))))))

(defun traceforge-editing--switch-frame (event)
  "依 EVENT 切換視窗，保留原有反白。"
  ;; 原命令的互動宣告 ^ 會將切換視窗視為游標移動。
  (interactive "e")
  (handle-switch-frame event))

(define-minor-mode traceforge-editing-mode
  "開關這個工作階段的文字編輯動作。"
  :global t :group 'editing
  :keymap (define-keymap "<remap> <handle-switch-frame>" #'traceforge-editing--switch-frame)
  (if traceforge-editing-mode
      (condition-case failure
          (traceforge-editing--enable)
        (error
         (setq traceforge-editing-mode nil)
         (signal (car failure) (cdr failure))))
    (traceforge-editing--disable)))

(provide 'traceforge-editing)
;;; traceforge-editing.el ends here
