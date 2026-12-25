;;; traceforge-run-console.el --- 執行主控台 -*- lexical-binding: t; -*-

(require 'comint)
(require 'ansi-color)
(require 'subr-x)

(defconst traceforge-run-console--input-limit 1048576 "一次執行可送出的 UTF-8 位元組數。")
(defconst traceforge-run-console--packet-limit 65536 "啟動封包內容的位元組上限。")
(defconst traceforge-run-console--history 1048576 "保留的輸出及已送出文字字元數。")
(defvar-local traceforge-run-console--process nil "目前執行器。")
(defvar-local traceforge-run-console--errors nil "專用的執行結果管線。")
(defvar-local traceforge-run-console--callback nil "自行結束時通知呼叫端。")
(defvar-local traceforge-run-console--sent 0 "已送出的輸入位元組數。")
(defvar-local traceforge-run-console--closed nil "是否已送出檔案結尾。")

(defun traceforge-run-console--local-p (path)
  "PATH 是否為磁碟機開頭的本機路徑。"
  (and (stringp path) (string-match-p "\\`[a-zA-Z]:[/\\\\]" path)
       (not (string-search "\0" path))))

(defun traceforge-run-console--helper (source)
  "依 SOURCE 相鄰目錄的發行摘要檢查安裝位置與內容。"
  (condition-case err
      (let* ((file (expand-file-name "../native/runner.sha256" (file-name-as-directory source)))
             (hash (with-temp-buffer (insert-file-contents-literally file) (string-trim (buffer-string)))))
        (unless (and (traceforge-run-console--local-p user-emacs-directory)
                     (string-match-p "\\`[0-9A-F]\\{64\\}\\'" hash))
          (error "目錄或發行摘要不符"))
        (let ((exe (expand-file-name (concat "native/" hash "/traceforge-runner.exe") user-emacs-directory)))
          (with-temp-buffer
            (set-buffer-multibyte nil)
            (insert-file-contents-literally exe)
            (unless (equal hash (upcase (secure-hash 'sha256 (current-buffer))))
              (error "執行器摘要不符")))
          exe))
    (error (user-error "%s。請執行 native/install-runner.ps1" (error-message-string err)))))

(defun traceforge-run-console--path (path directory)
  "檢查 PATH 是否為可用的本機目錄或程式。DIRECTORY 非空時檢查目錄。"
  (unless (and (traceforge-run-console--local-p path)
               (if directory (file-directory-p path)
                 (and (string-suffix-p ".exe" path t) (file-regular-p path))))
    (user-error "執行路徑無效 %s" path))
  (subst-char-in-string ?/ ?\\ (expand-file-name path)))

(defun traceforge-run-console--packet (paths env args)
  "依序編碼 PATHS、ENV 及 ARGS，保留空引數。"
  (dolist (field (append env args))
    (unless (and (stringp field) (not (string-search "\0" field)))
      (user-error "執行設定含無效欄位")))
  (dolist (pair env)
    (unless (string-match-p "\\`[^=]+=" pair)
      (user-error "環境變數缺少名稱或等號")))
  (let* ((fields (append paths env '("") args '("")))
         (bytes (encode-coding-string (string-join fields "\0") 'utf-8-unix))
         (n (length bytes)))
    (when (> n traceforge-run-console--packet-limit) (user-error "執行設定超過 64 KiB"))
    (concat (unibyte-string (logand n 255) (logand (ash n -8) 255) (ash n -16) 0) bytes)))

(defun traceforge-run-console--display-argument (arg)
  "為畫面標示 ARG 的邊界，不參與程序啟動。"
  (if (or (string-empty-p arg) (string-match-p "[ \t\"]" arg))
      (concat "\"" (string-replace "\"" "\\\"" arg) "\"")
    arg))

(defun traceforge-run-console-prepare (config source)
  "依 CONFIG 和工作台 Lisp 目錄 SOURCE 準備一次執行，不改變目前程序。"
  (let* ((program (traceforge-run-console--path (plist-get config :program) nil))
         (directory (traceforge-run-console--path (plist-get config :directory) t))
         (args (plist-get config :arguments))
         (packet (traceforge-run-console--packet (list program directory) (plist-get config :environment) args))
         (line (mapconcat #'traceforge-run-console--display-argument (cons program args) " ")))
    (list :helper (traceforge-run-console--helper source) :packet packet :line line)))

(defun traceforge-run-console--environment ()
  "沿用初始環境，排除啟動器參數和 Emacs 新增的顯示位置。"
  (let ((env (copy-sequence initial-environment)))
    (dolist (key '("TRACEFORGE_ROOT" "TRACEFORGE_FILE" "TRACEFORGE_SHELL"
                   "TRACEFORGE_NO_LSP" "TRACEFORGE_NO_PLUGINS"))
      (setq env (setenv-internal env key nil t)))
    (if (getenv-internal "DISPLAY" env) env (cons "DISPLAY" env))))

(defun traceforge-run-console--code (report)
  "解析完整的 REPORT，將 Windows 結束碼轉為有號整數。"
  (let ((case-fold-search nil))
    (when (and report (string-match "\\`EXIT=\\([0-9]\\{1,10\\}\\)\n\\'" report))
      (let ((n (string-to-number (match-string 1 report))))
        (when (< n #x100000000)
          (if (< n #x80000000) n (- n #x100000000)))))))

(defun traceforge-run-console--status (code)
  "依 Windows IDE 的格式呈現 CODE。"
  (let ((unsigned (logand code #xffffffff)))
    (concat (format "Process finished with exit code %d" code)
            (when (<= #xc0000000 unsigned #xcfffffff)
              (format " (0x%X%s)" unsigned
                      (if (= unsigned #xc000013a) ": interrupted by Ctrl+C" ""))))))

(defun traceforge-run-console--protect (start end)
  "保護 START 到 END 的已提交文字，僅從這部分淘汰過舊內容。"
  (let ((inhibit-read-only t))
    (when (< start end)
      (add-text-properties start end '(read-only t front-sticky (read-only) rear-nonsticky t)))
    (when (> (- end (point-min)) traceforge-run-console--history)
      (delete-region (point-min) (- end traceforge-run-console--history)))))

(defun traceforge-run-console--output (proc text)
  "在 PROC 的輸入區前方插入 TEXT，保留待送文字和游標位置。"
  (let ((inhibit-read-only t)
        (inhibit-field-text-motion t))
    (comint-output-filter proc text)
    (traceforge-run-console--protect comint-last-output-start (process-mark proc))))

(defun traceforge-run-console--receive (proc text)
  "只將 PROC 的 TEXT 顯示在仍屬於該次執行的緩衝區。"
  (when-let* ((buffer (process-buffer proc)) ((buffer-live-p buffer)))
    (with-current-buffer buffer
      (when (eq proc traceforge-run-console--process)
        (traceforge-run-console--output proc text)))))

(defun traceforge-run-console--release ()
  "先解除通知，再關閉執行器與結果管線，保留緩衝區內容。"
  (let ((processes (list traceforge-run-console--process traceforge-run-console--errors)))
    (setq traceforge-run-console--process nil traceforge-run-console--errors nil
          traceforge-run-console--callback nil)
    (remove-hook 'kill-buffer-hook #'traceforge-run-console--release t)
    (dolist (proc processes)
      (when proc
        (set-process-buffer proc nil)
        (set-process-sentinel proc #'ignore)
        (delete-process proc)))))

(defun traceforge-run-console--finish (message)
  "在最後一筆輸出後顯示 MESSAGE，結束本次執行。"
  (unwind-protect
      (traceforge-run-console--output traceforge-run-console--process (concat "\n" message "\n"))
    (traceforge-run-console--release)
    (setq buffer-read-only t)))

(defun traceforge-run-console--notify ()
  "處理執行器唯一的最後回報，輸出與資源處理完成後才通知。"
  (let* ((callback traceforge-run-console--callback)
         (report (process-get traceforge-run-console--errors 'report))
         (code (traceforge-run-console--code report))
         (reason (unless code
                   (if (or (not report) (string-blank-p report) (string-search "EXIT=" report))
                       "執行器沒有傳回有效的結束碼" (string-trim report)))))
    (traceforge-run-console--finish (or reason (traceforge-run-console--status code)))
    (funcall callback code reason)))

(defun traceforge-run-console--sentinel (proc _event)
  "等 PROC 及相對應的另一條管線都關閉後再收尾。"
  (when-let* ((buffer (process-get proc 'owner)) ((buffer-live-p buffer)))
    (with-current-buffer buffer
      (let ((program traceforge-run-console--process)
            (errors traceforge-run-console--errors))
        (when (and program errors (memq proc (list program errors))
                   (not (process-live-p program)) (not (process-live-p errors)))
          (traceforge-run-console--notify))))))

(defun traceforge-run-console-live-p ()
  "目前是否仍有未完成的執行。"
  (and traceforge-run-console--process t))

(defun traceforge-run-console-stop ()
  "直接停止目前的執行，不送出自行結束的通知。"
  (when (traceforge-run-console-live-p)
    (traceforge-run-console--finish "Process stopped")))

(defun traceforge-run-console--input ()
  "取得目前仍可接收輸入的程序。"
  (unless (and (not traceforge-run-console--closed)
               (traceforge-run-console-live-p)
               (process-live-p traceforge-run-console--process))
    (user-error "輸入已關閉"))
  traceforge-run-console--process)

(defun traceforge-run-console-send ()
  "送出編輯區內的文字與一次換行，超量時保留全部輸入。"
  (interactive)
  (let* ((proc (traceforge-run-console--input))
         (start (marker-position (process-mark proc)))
         (input (buffer-substring-no-properties start (point-max)))
         (bytes (encode-coding-string (concat input "\n") 'utf-8-unix))
         (total (+ traceforge-run-console--sent (length bytes))))
    (when (< (point) start) (user-error "請回到主控台輸入區"))
    (when (> total traceforge-run-console--input-limit)
      (user-error "一次執行的輸入超過 1 MiB，請改由檔案讀取資料"))
    (goto-char (point-max))
    (let ((comint-input-sender (lambda (p _text) (process-send-string p bytes))))
      (comint-send-input))
    (setq traceforge-run-console--sent total)
    (traceforge-run-console--protect start (process-mark proc))))

(defun traceforge-run-console-eof ()
  "關閉輸入，保留執行器與輸出。"
  (interactive)
  (process-send-eof (traceforge-run-console--input))
  (setq traceforge-run-console--closed t))

(defun traceforge-run-console--scroll (window)
  "避免 WINDOW 追蹤超長行末端時，反覆計算整行的像素寬度。"
  (let ((inhibit-field-text-motion t))
    (save-excursion
      (goto-char (window-point window))
      (setq-local auto-hscroll-mode
                  (when (or (null long-line-threshold)
                            (<= (- (point) (line-beginning-position)) long-line-threshold))
                    (default-value 'auto-hscroll-mode))))))

(defun traceforge-run-console--initialize ()
  "啟用內建互動輸入與歷史，停用外部提示及自動處理。"
  (comint-mode)
  (setq-local buffer-read-only nil truncate-lines t
              comint-preoutput-filter-functions '(ansi-color-filter-apply)
              comint-output-filter-functions nil comint-input-filter-functions nil
              comint-input-autoexpand nil comint-eol-on-send nil
              comint-input-ring-file-name nil comint-process-echoes nil
              comint-prompt-read-only nil comint-use-prompt-regexp nil
              comint-inhibit-carriage-motion nil)
  (buffer-disable-undo)
  (add-hook 'pre-redisplay-functions #'traceforge-run-console--scroll nil t)
  (add-hook 'kill-buffer-hook #'traceforge-run-console--release nil t))

(defun traceforge-run-console--result (pipe text)
  "只在 PIPE 保存回報的 TEXT，等候完整結果。"
  (process-put pipe 'report (concat (process-get pipe 'report) text)))

(defun traceforge-run-console--connect (helper)
  "從 HELPER 所在目錄開啟管線，為啟動封包和全部輸入預留空間。"
  (let ((default-directory (file-name-directory helper))
        (process-environment (traceforge-run-console--environment)))
    (setq traceforge-run-console--errors
          (make-pipe-process :name "執行回報" :buffer nil :coding 'utf-8-unix :noquery t
                             :filter #'traceforge-run-console--result
                             :sentinel #'traceforge-run-console--sentinel))
    (let ((w32-pipe-buffer-size (+ 4 traceforge-run-console--packet-limit traceforge-run-console--input-limit)))
      (setq traceforge-run-console--process
            (make-process :name "程式執行" :command (list helper) :buffer (current-buffer)
                          :connection-type 'pipe :coding '(utf-8-dos . binary) :noquery t
                          :filter #'traceforge-run-console--receive
                          :stderr traceforge-run-console--errors
                          :sentinel #'traceforge-run-console--sentinel)))
    (dolist (proc (list traceforge-run-console--process traceforge-run-console--errors))
      (process-put proc 'owner (current-buffer)))))

(defun traceforge-run-console-start (request callback)
  "在空白緩衝區啟動已準備的 REQUEST，自行結束時以結束碼和診斷呼叫 CALLBACK。"
  (when (or (traceforge-run-console-live-p) (> (buffer-size) 0))
    (user-error "執行主控台正在使用中"))
  (traceforge-run-console--initialize)
  (setq traceforge-run-console--callback callback)
  (condition-case err
      (progn
        (traceforge-run-console--connect (plist-get request :helper))
        (traceforge-run-console--output traceforge-run-console--process (concat (plist-get request :line) "\n"))
        (process-send-string traceforge-run-console--process (plist-get request :packet)))
    ((error quit)
     (traceforge-run-console--release)
     (signal (car err) (cdr err)))))

(provide 'traceforge-run-console)
;;; traceforge-run-console.el ends here
