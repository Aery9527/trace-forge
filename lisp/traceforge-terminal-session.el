;;; traceforge-terminal-session.el --- 終端工作階段 -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'package)
(require 'traceforge-appearance)
(eval-when-compile (require 'use-package))
(use-package eat :ensure nil :no-require t :defer t)

(defvar eat-term-scrollback-size)
(defvar eat-sixel-render-formats)
(defvar native-comp-jit-compilation-deny-list nil)
(declare-function eat-term-make "eat" (buffer position))
(declare-function eat-term-delete "eat" (terminal))
(declare-function eat-term-set-parameter "eat" (terminal parameter value))
(declare-function eat-term-process-output "eat" (terminal output))
(declare-function eat-term-redisplay "eat" (terminal))
(declare-function eat-term-resize "eat" (terminal width height))
(declare-function eat-term-input-event "eat" (terminal n event &optional ref-pos))
(declare-function eat-term-send-string-as-yank "eat" (terminal args))
(declare-function eat-term-display-beginning "eat" (terminal))
(declare-function eat-term-display-cursor "eat" (terminal))
(declare-function eat-term-in-alternative-display-p "eat" (terminal))
(declare-function eat-term-filter-string "eat" (string))

(defvar traceforge-terminal-session-shell 'powershell
  "選擇系統 Windows PowerShell 或以 pwsh 使用啟動器的 PowerShell 7。")

(defvar-local traceforge-terminal-session--process nil "目前連線的專屬程序。")
(defvar-local traceforge-terminal-session--screen nil "目前的終端畫面。")
(defvar-local traceforge-terminal-session--callback nil "工作階段結束時的通知函式。")
(defconst traceforge-terminal-session--history 5000 "可見畫面之前最多保留的行數。")

(defun traceforge-terminal-session--local-p (path)
  "PATH 是否為本機磁碟機的完整路徑。"
  (and (stringp path) (string-match-p "\\`[a-zA-Z]:[/\\\\]" path)
       (not (string-search "\0" path))))

(defun traceforge-terminal-session--helper (source)
  "從 SOURCE 旁的原生模組目錄讀取摘要，驗證安裝的程式。"
  (condition-case err
      (let* ((file (expand-file-name "../native/conpty.sha256" (file-name-as-directory source)))
             (hash (with-temp-buffer (insert-file-contents-literally file) (string-trim (buffer-string)))))
        (unless (and (traceforge-terminal-session--local-p user-emacs-directory)
                     (string-match-p "\\`[0-9A-F]\\{64\\}\\'" hash))
          (error "目錄或發行摘要不符"))
        (let ((exe (expand-file-name (concat "native/" hash "/traceforge-conpty.exe") user-emacs-directory)))
          (with-temp-buffer
            (set-buffer-multibyte nil)
            (insert-file-contents-literally exe)
            (unless (equal hash (upcase (secure-hash 'sha256 (current-buffer))))
              (error "連線程式摘要不符")))
          exe))
    (error (user-error "%s。請執行 native/install-conpty.ps1" (error-message-string err)))))

(defun traceforge-terminal-session--activate ()
  "只啟用指定版本的 eat。"
  (condition-case err
      (let* ((package-alist nil)
             (dir (expand-file-name "eat-0.9.4" package-user-dir))
             (file (expand-file-name "eat.elc" dir)))
        (unless (and (traceforge-terminal-session--local-p dir) (file-regular-p file))
          (error "缺少 eat 0.9.4"))
        (add-to-list 'native-comp-jit-compilation-deny-list (regexp-quote (file-name-as-directory dir)))
        (unless (and (package-load-descriptor dir)
                     (equal '(0 9 4) (package-desc-version (cadr (assq 'eat package-alist))))
                     (package-activate 'eat)
                     (file-equal-p file (locate-library "eat"))
                     (require 'eat)
                     (file-equal-p file (symbol-file 'eat-term-make 'defun)))
          (error "無法使用指定的 eat")))
    (error (user-error "%s。請執行 scripts/install-eat.ps1 後重啟工作台" (error-message-string err)))))

(defun traceforge-terminal-session--shell ()
  "取得指定的 PowerShell 完整路徑，不搜尋專案或 PATH。"
  (let ((path (pcase traceforge-terminal-session-shell
                ('pwsh (getenv "TRACEFORGE_SHELL"))
                ('powershell (expand-file-name "System32/WindowsPowerShell/v1.0/powershell.exe"
                                               (getenv "SystemRoot"))))))
    (unless (and (traceforge-terminal-session--local-p path) (file-regular-p path)
                 (equal (downcase (file-name-nondirectory path))
                        (if (eq traceforge-terminal-session-shell 'pwsh) "pwsh.exe" "powershell.exe")))
      (user-error "找不到指定的 PowerShell"))
    path))

(defun traceforge-terminal-session--environment ()
  "沿用初始環境，排除工作台啟動參數和 Emacs 額外加入的顯示位置。"
  (let* ((case-fold-search t)
         (env (cl-remove-if (lambda (s) (string-match-p
                                          "\\`TRACEFORGE_\\(?:ROOT\\|FILE\\|SHELL\\|NO_PLUGINS\\|NO_LSP\\)=" s))
                            initial-environment)))
    (append '("TRACEFORGE_ROOT" "TRACEFORGE_FILE" "TRACEFORGE_SHELL"
              "TRACEFORGE_NO_LSP" "TRACEFORGE_NO_PLUGINS")
            (if (getenv-internal "DISPLAY" env) env (cons "DISPLAY" env)))))

(defun traceforge-terminal-session--size (width height)
  "將 WIDTH 和 HEIGHT 編成正數 COORD。"
  (unless (and (integerp width) (<= 1 width 32767) (integerp height) (<= 1 height 32767))
    (user-error "終端尺寸無效"))
  (unibyte-string (logand width 255) (ash width -8) (logand height 255) (ash height -8)))

(defun traceforge-terminal-session--write (type bytes)
  "傳送 TYPE 的完整二進位封包 BYTES。"
  (let ((n (length bytes)))
    (unless (and (not (multibyte-string-p bytes)) (<= 1 n 65536))
      (error "終端封包內容無效"))
    (process-send-string traceforge-terminal-session--process
                         (concat (unibyte-string type (logand n 255) (logand (ash n -8) 255)
                                                 (ash n -16) 0)
                                 bytes))))

(defvar-local traceforge-terminal-session--stderr nil "僅接收本次連線的診斷。")
(defvar-local traceforge-terminal-session--timer nil "分段送出的單次計時器。")
(defvar-local traceforge-terminal-session--queue nil "依次待送的文字。")
(defvar-local traceforge-terminal-session--offset 0 "首段待送文字的字元偏移量。")
(defvar-local traceforge-terminal-session--bracket nil "是否已送出括號貼上的開始標記。")

(defun traceforge-terminal-session-live-p ()
  "目前是否有執行中的終端連線。"
  (and traceforge-terminal-session--process (process-live-p traceforge-terminal-session--process)))

(defun traceforge-terminal-session--cancel ()
  "停止分段送出並清除所有尚未送出的內容。"
  (when traceforge-terminal-session--timer (cancel-timer traceforge-terminal-session--timer))
  (setq traceforge-terminal-session--queue nil traceforge-terminal-session--offset 0
        traceforge-terminal-session--timer nil traceforge-terminal-session--bracket nil))

(defun traceforge-terminal-session-stop ()
  "停止目前終端，不送出結束通知，保留已呈現的畫面。"
  (let ((proc traceforge-terminal-session--process)
        (err traceforge-terminal-session--stderr)
        (screen traceforge-terminal-session--screen)
        (inhibit-read-only t))
    (setq traceforge-terminal-session--process nil traceforge-terminal-session--stderr nil
          traceforge-terminal-session--screen nil traceforge-terminal-session--callback nil)
    (remove-hook 'kill-buffer-hook #'traceforge-terminal-session-stop t)
    (traceforge-terminal-session--cancel)
    (dolist (p (list proc err))
      (when p
        (set-process-buffer p nil)
        (when (process-live-p p) (delete-process p))))
    (when screen (eat-term-delete screen))))

(defun traceforge-terminal-session--end (reason)
  "釋放本次狀態，最後才將 REASON 交給結束回呼。"
  (let ((callback traceforge-terminal-session--callback))
    (traceforge-terminal-session-stop)
    (when callback (funcall callback reason))))

(defun traceforge-terminal-session--diagnostic (pipe text)
  "收集 PIPE 的診斷 TEXT，不把它寫入主畫面。"
  (process-put pipe 'reason (concat (process-get pipe 'reason) text)))

(defun traceforge-terminal-session--sentinel (process _event)
  "等 PROCESS 所屬的輸出及診斷兩條管線結束，忽略過期的事件。"
  (when-let* ((buffer (process-buffer process)) ((buffer-live-p buffer)))
    (with-current-buffer buffer
      (let ((p traceforge-terminal-session--process)
            (err traceforge-terminal-session--stderr))
        (when (and p err (memq process (list p err))
                   (not (process-live-p p)) (not (process-live-p err)))
          (traceforge-terminal-session--end
           (unless (and (eq (process-status p) 'exit) (zerop (process-exit-status p)))
             (or (when-let* ((text (process-get err 'reason))) (string-trim text))
                 (format "終端連線程式異常結束，狀態碼 %s" (process-exit-status p))))))))))

(defun traceforge-terminal-session--follow ()
  "回到主控台目前的游標與可見區。"
  (let ((screen traceforge-terminal-session--screen))
    (goto-char (eat-term-display-cursor screen))
    (when-let* ((window (get-buffer-window (current-buffer) t)))
      (set-window-start window (eat-term-display-beginning screen) t)
      (set-window-point window (point)))))

(defun traceforge-terminal-session--display (data)
  "處理 DATA，維持手動上捲的位置並淘汰過舊的歷史行。"
  (let* ((screen traceforge-terminal-session--screen)
         (window (get-buffer-window (current-buffer) t))
         (follow (or (not window)
                     (and (>= (window-start window) (eat-term-display-beginning screen))
                          (not (region-active-p)))))
         (inhibit-read-only t)
         (inhibit-modification-hooks t))
    (save-excursion
      (eat-term-process-output screen data)
      (eat-term-redisplay screen)
      (unless (eat-term-in-alternative-display-p screen)
        (goto-char (eat-term-display-beginning screen))
        (forward-line (- traceforge-terminal-session--history))
        (delete-region (point-min) (point))))
    (when follow (traceforge-terminal-session--follow))))

(defun traceforge-terminal-session--receive (process text)
  "只將 PROCESS 的已解碼 TEXT 更新到對應畫面。"
  (when-let* ((buffer (process-buffer process)) ((buffer-live-p buffer)))
    (with-current-buffer buffer
      (when (eq traceforge-terminal-session--process process)
        (condition-case err
            (traceforge-terminal-session--display text)
          (error (traceforge-terminal-session--end (error-message-string err))))))))

(defun traceforge-terminal-session--connect (helper)
  "在 HELPER 所在目錄開啟連線，標準錯誤使用獨立管線。"
  (let ((default-directory (file-name-directory helper))
        (process-environment (traceforge-terminal-session--environment)))
    (setq traceforge-terminal-session--stderr
          (make-pipe-process :name "終端診斷" :buffer (current-buffer) :coding 'utf-8-unix :noquery t
                             :filter #'traceforge-terminal-session--diagnostic
                             :sentinel #'traceforge-terminal-session--sentinel))
    (setq traceforge-terminal-session--process
          (make-process :name "終端連線" :command (list helper) :buffer (current-buffer)
                        :coding '(utf-8-unix . binary) :connection-type 'pipe :noquery t
                        :stderr traceforge-terminal-session--stderr
                        :filter #'traceforge-terminal-session--receive
                        :sentinel #'traceforge-terminal-session--sentinel))))

(defun traceforge-terminal-session--prepare (window)
  "依 WINDOW 尺寸建立專用終端畫面，忽略剪貼簿與介面操作。"
  (setq-local eat-term-scrollback-size nil eat-sixel-render-formats '(none)
              buffer-read-only t truncate-lines t window-adjust-process-window-size-function #'ignore)
  (buffer-disable-undo)
  (let ((screen (eat-term-make (current-buffer) (point-min)))
        (width (window-max-chars-per-line window)) (height (window-body-height window))
        (inhibit-read-only t))
    (setq traceforge-terminal-session--screen screen)
    (dotimes (index 16)
      (eat-term-set-parameter screen (intern (format "color-%d-face" index))
                              (intern (format "traceforge-appearance-ansi-%d" index))))
    (eat-term-set-parameter screen 'input-function #'traceforge-terminal-session--input)
    (eat-term-resize screen width height)
    (traceforge-terminal-session--size width height)))

(defun traceforge-terminal-session-start (root source callback)
  "以已授信的專案 ROOT、Lisp 原始碼目錄 SOURCE 開啟終端，自行結束時通知 CALLBACK。"
  (unless (and (traceforge-terminal-session--local-p root) (file-directory-p root))
    (user-error "請使用存在的本機專案目錄"))
  (unless (and (traceforge-terminal-session--local-p source) (functionp callback))
    (user-error "需要工作台原始碼目錄及結束回呼"))
  (unless (and (zerop (buffer-size)) (get-buffer-window) (not (get-buffer-process (current-buffer)))
               (not traceforge-terminal-session--process))
    (user-error "請使用可見的空白終端緩衝區"))
  (let ((helper (traceforge-terminal-session--helper source))
        (paths (encode-coding-string (concat (traceforge-terminal-session--shell) "\0" root) 'utf-8-unix))
        ready)
    (traceforge-terminal-session--activate)
    (unwind-protect
        (let ((size (traceforge-terminal-session--prepare (get-buffer-window))))
          (traceforge-terminal-session--connect helper)
          (add-hook 'kill-buffer-hook #'traceforge-terminal-session-stop nil t)
          (traceforge-terminal-session--write ?S (concat size (unibyte-string 0) paths))
          (setq traceforge-terminal-session--callback callback ready t))
      (unless ready (traceforge-terminal-session-stop)))))

(defun traceforge-terminal-session-resize (width height)
  "同步將連線和畫面調整為 WIDTH 欄與 HEIGHT 列。"
  (let ((size (traceforge-terminal-session--size width height))
        (screen traceforge-terminal-session--screen)
        (inhibit-read-only t))
    (eat-term-resize screen width height)
    (eat-term-redisplay screen)
    (traceforge-terminal-session--follow)
    (traceforge-terminal-session--write ?R size)))

(defun traceforge-terminal-session-copy-text (start end)
  "取出 START 到 END 的純文字，去掉補位與自動換行。"
  (substring-no-properties (eat-term-filter-string (buffer-substring start end))))

(defconst traceforge-terminal-session--end-paste "\e[201~" "括號貼上的結尾。")
(defconst traceforge-terminal-session--chunk 2048 "每次讓出控制前傳送的字元上限。")

(defun traceforge-terminal-session--next ()
  "取出一段待送文字。最後一段須包含完整的括號貼上結尾。"
  (pcase-let* ((`(,text . ,wrapped) (car traceforge-terminal-session--queue))
               (start traceforge-terminal-session--offset)
               (end (min (+ start traceforge-terminal-session--chunk) (length text)))
               (closing (- (length text) (length traceforge-terminal-session--end-paste))))
    (when (and wrapped (< closing end (length text))) (setq end closing))
    (if (= end (length text))
        (progn
          (pop traceforge-terminal-session--queue)
          (setq traceforge-terminal-session--offset 0 traceforge-terminal-session--bracket nil))
      (setq traceforge-terminal-session--offset end traceforge-terminal-session--bracket wrapped))
    (substring text start end)))

(defun traceforge-terminal-session--flush ()
  "送出一段，讓 Emacs 有時間讀取輸出，再繼續下一段。"
  (let ((p traceforge-terminal-session--process))
    (traceforge-terminal-session--write
     ?D (encode-coding-string (traceforge-terminal-session--next) 'utf-8-unix))
    (when (and (eq p traceforge-terminal-session--process) traceforge-terminal-session--queue)
      (setq traceforge-terminal-session--timer
            (run-at-time 0.002 nil #'traceforge-terminal-session--tick p)))))

(defun traceforge-terminal-session--tick (process)
  "只繼續處理 PROCESS 的待送內容。"
  (when-let* ((buffer (process-buffer process)) ((buffer-live-p buffer)))
    (with-current-buffer buffer
      (when (eq traceforge-terminal-session--process process)
        (setq traceforge-terminal-session--timer nil)
        (condition-case err
            (traceforge-terminal-session--flush)
          (error (traceforge-terminal-session--end (error-message-string err))))))))

(defun traceforge-terminal-session--enqueue (text wrapped)
  "將 TEXT 接在待送輸入後，WRAPPED 表示含有括號貼上標記。"
  (unless (string-empty-p text)
    (let ((entry (list (cons text wrapped))))
      (if traceforge-terminal-session--queue
          (nconc traceforge-terminal-session--queue entry)
        (setq traceforge-terminal-session--queue entry)
        (traceforge-terminal-session--flush)))))

(defun traceforge-terminal-session--input (_screen text)
  "轉送終端產生的輸入 TEXT。"
  (traceforge-terminal-session--enqueue text nil))

(defun traceforge-terminal-session-send-event (event)
  "傳送按鍵 EVENT，Ctrl+C 可取消待送的輸入。"
  (traceforge-terminal-session--follow)
  (if (eq event ?\C-c)
      (let ((end (if traceforge-terminal-session--bracket traceforge-terminal-session--end-paste "")))
        (traceforge-terminal-session--cancel)
        (traceforge-terminal-session--input nil (concat end "\C-c")))
    (eat-term-input-event traceforge-terminal-session--screen 1 event)))

(defun traceforge-terminal-session--strip-end (text)
  "移除 TEXT 中的結尾標記，也移除刪除後拼成的新標記。"
  (let* ((end traceforge-terminal-session--end-paste)
         (back (- (length end)))
         (inhibit-modification-hooks t))
    (if (not (string-search end text))
        text
      (with-temp-buffer
        (insert text)
        (goto-char (point-min))
        (while (search-forward end nil t)
          (delete-char back)
          (goto-char (max (point-min) (+ (point) back 1))))
        (buffer-string)))))

(defun traceforge-terminal-session--wrap (text)
  "依終端目前的貼上模式包裝 TEXT，避免內容自行結束括號貼上。"
  (let ((screen traceforge-terminal-session--screen) output)
    (unwind-protect
        (progn
          (eat-term-set-parameter screen 'input-function (lambda (_ data) (setq output data)))
          (eat-term-send-string-as-yank screen (list text)))
      (eat-term-set-parameter screen 'input-function #'traceforge-terminal-session--input))
    (if (equal text output)
        (traceforge-terminal-session--enqueue text nil)
      (let ((end traceforge-terminal-session--end-paste))
        (traceforge-terminal-session--enqueue
         (concat "\e[200~" (traceforge-terminal-session--strip-end text) end) t)))))

(defun traceforge-terminal-session-paste (text)
  "將 TEXT 的各種換行正規化為 Enter 後分段貼上。"
  (traceforge-terminal-session--follow)
  (traceforge-terminal-session--wrap
   (string-replace "\n" "\r" (string-replace "\r\n" "\r" (substring-no-properties text)))))

(provide 'traceforge-terminal-session)
;;; traceforge-terminal-session.el ends here
