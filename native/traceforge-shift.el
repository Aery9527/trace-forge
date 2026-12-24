;;; traceforge-shift.el --- 連按 Shift -*- lexical-binding: t; -*-
(require 'traceforge-workbench)

(declare-function traceforge-shift--attach "traceforge-shift.dll" (window pipe))
(declare-function traceforge-shift--take "traceforge-shift.dll" ())
(declare-function traceforge-shift--detach "traceforge-shift.dll" ())

(defconst traceforge-shift--digest
  "D95EC6AD2C192549F7DD017E958E954AB06883D54DEDA7565D2CBB5FA73CDAC0"
  "指定組建的 SHA-256。")
(defvar traceforge-shift--loaded nil "本行程已載入經核對的模組。")
(defvar traceforge-shift--pipe nil "目前的通知管道。")
(defvar traceforge-shift--frame nil "啟用時的工作台主視窗。")

(defun traceforge-shift--file ()
  "從工作階段的專用目錄取得指定的完整路徑。"
  (unless (and (file-name-absolute-p user-emacs-directory)
               (not (file-remote-p user-emacs-directory)))
    (error "需要本機專用目錄"))
  (expand-file-name (concat "native/" traceforge-shift--digest "/traceforge-shift.dll")
                    user-emacs-directory))

(defun traceforge-shift--load (file)
  "核對執行環境與 FILE，整個行程只載入一次。"
  (unless (and (eq window-system 'w32) (equal emacs-version "31.1")
               (equal system-configuration "x86_64-w64-mingw32")
               (fboundp 'module-load))
    (error "需要支援模組的 Windows x64 GNU Emacs 31.1"))
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (unless (equal (upcase (secure-hash 'sha256 (current-buffer))) traceforge-shift--digest)
      (error "模組摘要不符")))
  (unless traceforge-shift--loaded
    (module-load file)
    (setq traceforge-shift--loaded t)))

(defun traceforge-shift--ready-p ()
  "確認通知仍屬於原工作台且可開始新的快捷鍵。"
  (let ((editor (traceforge-workbench-editor-window)))
    (and editor (eq (window-frame editor) traceforge-shift--frame)
         (eq (selected-frame) traceforge-shift--frame)
         (not (active-minibuffer-window))
         (not unread-command-events)
         (not (input-pending-p))
         (zerop (length (this-command-keys-vector)))
         (let ((binding (key-binding [traceforge-double-shift])))
           (and (commandp binding) (not (memq binding '(ignore undefined))))))))

(defun traceforge-shift--receive (pipe _bytes)
  "消費目前 PIPE 的通知，讓正常按鍵派送決定命令。"
  (when (and pipe (eq pipe traceforge-shift--pipe)
             (traceforge-shift--take) (traceforge-shift--ready-p))
    (setq unread-command-events '(traceforge-double-shift))))

(defun traceforge-shift-stop ()
  "停止監看，重複呼叫不會關閉其他管道。"
  (interactive)
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-shift-stop)
  (remove-hook 'kill-emacs-hook #'traceforge-shift-stop)
  (when-let* ((pipe traceforge-shift--pipe))
    (setq traceforge-shift--pipe nil traceforge-shift--frame nil)
    (unwind-protect
        (unless (traceforge-shift--detach)
          (message "連按 Shift 已停止接收，Windows 未確認解除掛接"))
      (delete-process pipe))))

(defun traceforge-shift--connect ()
  "在工作台主視窗連接專用管道，啟用失敗時一併清理。"
  (let* ((editor (or (traceforge-workbench-editor-window) (error "工作台尚未啟用")))
         (frame (window-frame editor))
         (handle (frame-parameter frame 'window-id))
         (id (if (string-prefix-p "0x" handle)
                 (string-to-number (substring handle 2) 16)
               (string-to-number handle)))
         (inhibit-quit t))
    (setq traceforge-shift--frame frame
          traceforge-shift--pipe
          (make-pipe-process :name "TraceForge Shift" :buffer nil :coding 'binary
                             :noquery t :filter #'traceforge-shift--receive))
    (unless (traceforge-shift--attach id traceforge-shift--pipe)
      (error "無法監看主視窗"))
    (add-hook 'traceforge-workbench-stop-hook #'traceforge-shift-stop)
    (add-hook 'kill-emacs-hook #'traceforge-shift-stop)
    t))

(defun traceforge-shift-start ()
  "啟用連按 Shift，成功回傳 t，未安裝或啟用失敗回傳 nil。"
  (interactive)
  (condition-case failure
      (let ((file (traceforge-shift--file)))
        (cond
         (traceforge-shift--pipe t)
         ((not (file-exists-p file))
          (let ((inhibit-message t)) (message "未安裝連按 Shift 模組"))
          nil)
         (t (traceforge-shift--load file) (traceforge-shift--connect))))
    ((error quit)
     (traceforge-shift-stop)
     (message "連按 Shift 啟用失敗。%s" (error-message-string failure))
     nil)))

(provide 'traceforge-shift)
;;; traceforge-shift.el ends here
