;;; traceforge-run-console.el --- 執行主控台 -*- lexical-binding: t; -*-

(require 'comint)
(require 'seq)
(require 'ansi-color)
(require 'subr-x)

(defconst traceforge-run-console--input-limit 1048576 "一次執行可送出的 UTF-8 位元組數。")
(defconst traceforge-run-console--packet-limit 65536 "啟動封包內容的位元組上限。")
(defconst traceforge-run-console--history 1048576 "保留的輸出及已送出文字字元數。")
(defvar-local traceforge-run-console--process nil "目前執行器。")
(defvar-local traceforge-run-console--errors nil "專用的執行結果管線。")
(defvar-local traceforge-run-console--callback nil "自行結束時通知呼叫端。")
(defvar-local traceforge-run-console--next nil "建置成功後才啟動的主程式請求。")
(defvar-local traceforge-run-console--sent 0 "已送出的輸入位元組數。")
(defvar-local traceforge-run-console--closed nil "是否已送出檔案結尾。")
(defvar-local traceforge-run-console--consume nil "直接接收輸出的函式，解除後以 t 標示緩衝區已使用。")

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

(defun traceforge-run-console--path (path directory &optional pending)
  "檢查本機 PATH。DIRECTORY 表示目錄，PENDING 表示延後核對主程式檔案。"
  (unless (and (traceforge-run-console--local-p path)
               (if directory (file-directory-p path)
                 (and (string-suffix-p ".exe" path t) (or pending (file-regular-p path)))))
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

(defun traceforge-run-console--excluded-p (field names)
  "以 Windows 不分大小寫的規則確認 FIELD 的變數名稱是否列於 NAMES。"
  (assoc-string (substring field 0 (string-search "=" field)) names t))

(defun traceforge-run-console--exclusions (config)
  "核對 CONFIG 的環境變數移除清單，保留獨立副本。"
  (when-let* ((names (plist-get config :unset-environment)))
    (unless (proper-list-p names) (user-error "環境變數移除設定須為清單"))
    (dolist (name names)
      (unless (and (stringp name) (not (string-empty-p name)) (not (string-match-p "[=\0]" name)))
        (user-error "移除的環境變數名稱無效")))
    (dolist (field (plist-get config :environment))
      (when (traceforge-run-console--excluded-p field names)
        (user-error "同一階段不能同時設定與移除同名環境變數")))
    (mapcar #'copy-sequence names)))

(defun traceforge-run-console--stage (config helper pending)
  "用 CONFIG 和 HELPER 準備一個階段。PENDING 表示主程式須等建置後才檢查是否存在。"
  (let* ((program (traceforge-run-console--path (plist-get config :program) nil pending))
         (directory (traceforge-run-console--path (plist-get config :directory) t))
         (args (plist-get config :arguments))
         (packet (traceforge-run-console--packet (list program directory) (plist-get config :environment) args))
         (line (mapconcat #'traceforge-run-console--display-argument (cons program args) " ")))
    (when-let* ((check (plist-get config :check-main)))
      (unless (and pending (functionp check))
        (user-error ":check-main 只接受有建置時指定的主程式檢查函式")))
    (list :helper helper :program program :packet packet :line line
          :check-main (plist-get config :check-main)
          :unset-environment (traceforge-run-console--exclusions config))))

(defun traceforge-run-console-prepare (config source)
  "依 CONFIG 和工作台 Lisp 目錄 SOURCE 準備一次執行，不改變目前程序。"
  (let* ((before (plist-get config :before))
         (consume (plist-get config :consume))
         (binary (plist-get config :binary))
         (helper (traceforge-run-console--helper source))
         (main (traceforge-run-console--stage config helper before)))
    (when (or (plist-get before :binary)
              (and binary (not (and (eq binary t) consume (not before)))))
      (user-error ":binary 只接受 nil 或搭配單一階段 :consume 的 t"))
    (when (or (plist-get before :consume) (and consume (or before (not (functionp consume)))))
      (user-error ":consume 只接受不含建置階段的主程式接收函式"))
    (when binary (setq main (plist-put main :binary t)))
    (when consume (setq main (plist-put main :consume consume)))
    (when (plist-get before :before) (user-error "不支援巢狀建置"))
    (if before
        (plist-put (traceforge-run-console--stage before helper nil) :next main)
      main)))

(defun traceforge-run-console--environment (excluded)
  "沿用初始環境，排除啟動參數、EXCLUDED 列出的變數和 Emacs 新增的顯示位置。"
  (let ((env (copy-sequence initial-environment)))
    (dolist (key '("TRACEFORGE_ROOT" "TRACEFORGE_FILE" "TRACEFORGE_SHELL"
                   "TRACEFORGE_NO_LSP" "TRACEFORGE_NO_PLUGINS"))
      (setq env (setenv-internal env key nil t)))
    (when excluded
      (setq env (seq-remove (lambda (field) (traceforge-run-console--excluded-p field excluded)) env)))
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

(defun traceforge-run-console--deliver (proc text)
  "交付 PROC 的 TEXT，接收失敗時只停止仍屬於原緩衝區的程序。"
  (let ((owner (current-buffer)))
    (condition-case err
        (save-current-buffer (funcall traceforge-run-console--consume text))
      ((error quit)
       (when (and (buffer-live-p owner) (eq owner (current-buffer))
                  (eq proc traceforge-run-console--process))
         (traceforge-run-console--complete nil (error-message-string err)))))))

(defun traceforge-run-console--receive (proc text)
  "僅在 PROC 仍屬於這次執行時顯示或交付 TEXT。"
  (when-let* ((buffer (process-buffer proc)) ((buffer-live-p buffer)))
    (with-current-buffer buffer
      (when (eq proc traceforge-run-console--process)
        (if traceforge-run-console--consume
            (traceforge-run-console--deliver proc text)
          (traceforge-run-console--output proc text))))))

(defun traceforge-run-console--disconnect (processes)
  "關閉 PROCESSES 中的舊管線，忽略之後的結束通知。"
  (dolist (proc processes)
    (when proc
      (set-process-sentinel proc #'ignore)
      (set-process-buffer proc nil)
      (delete-process proc))))

(defun traceforge-run-console--release ()
  "取消後續執行與通知，關閉管線並保留緩衝區內容。"
  (let ((previous (list traceforge-run-console--process traceforge-run-console--errors)))
    (when traceforge-run-console--consume (setq traceforge-run-console--consume t))
    (setq traceforge-run-console--callback nil traceforge-run-console--next nil
          traceforge-run-console--process nil traceforge-run-console--errors nil)
    (remove-hook 'kill-buffer-hook #'traceforge-run-console--release t)
    (traceforge-run-console--disconnect previous)))

(defun traceforge-run-console--finish (message)
  "在最後一筆輸出後顯示 MESSAGE，結束本次執行。"
  (unwind-protect
      (unless traceforge-run-console--consume
        (traceforge-run-console--output traceforge-run-console--process (concat "\n" message "\n")))
    (traceforge-run-console--release)
    (setq buffer-read-only t)))

(defun traceforge-run-console--complete (code reason)
  "顯示最後的 CODE 或 REASON，清理後再通知一次。"
  (let ((callback traceforge-run-console--callback))
    (traceforge-run-console--finish
     (cond (reason reason)
           (traceforge-run-console--next (format "Compilation finished with exit code %d" code))
           (t (traceforge-run-console--status code))))
    (funcall callback code reason)))

(defun traceforge-run-console--check-main (request)
  "核對 REQUEST 的執行檔和選用檢查，回傳診斷或 nil。"
  (let ((program (plist-get request :program))
        (check (plist-get request :check-main)))
    (cond
     ((not (file-regular-p program)) (concat "Compiled binary cannot be executed\n" program))
     (check
      (let ((result (funcall check)))
        (cond ((eq result t) nil)
              ((and (stringp result) (not (string-blank-p result))) result)
              (t "無法確認主程式可以啟動，請重新執行")))))))

(defun traceforge-run-console--handoff (request)
  "啟動 REQUEST，換上新管線後失敗也須清理並回報。"
  (condition-case err
      (traceforge-run-console--launch request)
    ((error quit) (traceforge-run-console--complete nil (error-message-string err)))))

(defun traceforge-run-console--advance ()
  "建置成功後檢查並交接，忽略檢查期間已停止或關閉的執行。"
  (let* ((owner (current-buffer))
         (proc traceforge-run-console--process)
         (request traceforge-run-console--next)
         (reason (condition-case err
                     (save-current-buffer (traceforge-run-console--check-main request))
                   ((error quit) (error-message-string err)))))
    (when (and (buffer-live-p owner) (eq owner (current-buffer))
               (eq proc traceforge-run-console--process) (eq request traceforge-run-console--next))
      (if reason (traceforge-run-console--complete nil reason)
        (traceforge-run-console--handoff request)))))

(defun traceforge-run-console--notify ()
  "兩條管線都已結束時，依本階段的回報決定是否繼續。"
  (let* ((report (process-get traceforge-run-console--errors 'report))
         (code (traceforge-run-console--code report))
         (reason (unless code
                   (if (or (not report) (string-blank-p report) (string-search "EXIT=" report))
                       "執行器沒有傳回有效的結束碼" (string-trim report)))))
    (if (and traceforge-run-console--next (eql code 0))
        (traceforge-run-console--advance)
      (traceforge-run-console--complete code reason))))

(defun traceforge-run-console--sentinel (proc _event)
  "等 PROC 及相對應的另一條管線都關閉後再收尾。"
  (when-let* ((buffer (process-get proc 'owner)) ((buffer-live-p buffer)))
    (with-current-buffer buffer
      (let ((program traceforge-run-console--process)
            (errors traceforge-run-console--errors))
        (when (and program errors (memq proc (list program errors))
                   (not (process-live-p program)) (not (process-live-p errors)))
          (traceforge-run-console--notify))))))

(defun traceforge-run-console-input-start ()
  "取得尚未收尾的待送區起點，不表示現在可以送出輸入。"
  (when (and traceforge-run-console--process (not traceforge-run-console--consume))
    (marker-position (process-mark traceforge-run-console--process))))

(defun traceforge-run-console-live-p ()
  "目前是否仍有未完成的執行。"
  (and traceforge-run-console--process t))

(defun traceforge-run-console-stop ()
  "直接停止目前的執行，不送出自行結束的通知。"
  (when (traceforge-run-console-live-p)
    (traceforge-run-console--finish "Process stopped")))

(defun traceforge-run-console--input ()
  "取得目前仍可接收輸入的程序。"
  (when traceforge-run-console--next (user-error "建置中，請等主程式啟動後再送出輸入"))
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

(defun traceforge-run-console--runner (helper pipe binary)
  "以 PIPE 接收 HELPER 的報告。BINARY 只控制程式輸出的解碼。"
  (let ((w32-pipe-buffer-size (+ 4 traceforge-run-console--packet-limit traceforge-run-console--input-limit)))
    (make-process :name "程式執行" :command (list helper) :buffer nil
                  :connection-type 'pipe :coding (if binary 'binary '(utf-8-dos . binary)) :noquery t
                  :filter #'traceforge-run-console--receive
                  :stderr pipe :sentinel #'traceforge-run-console--sentinel)))

(defun traceforge-run-console--connect (request)
  "為 REQUEST 建立兩條新管線，成功後才取代舊管線。"
  (let* ((helper (plist-get request :helper))
         (excluded (plist-get request :unset-environment))
         (default-directory (file-name-directory helper))
         (process-environment (traceforge-run-console--environment excluded))
         (start (or (traceforge-run-console-input-start) (point-min)))
         (previous (list traceforge-run-console--process traceforge-run-console--errors))
         (pipe (make-pipe-process :name "執行回報" :buffer nil :coding 'utf-8-unix :noquery t
                                  :filter #'traceforge-run-console--result
                                  :sentinel #'traceforge-run-console--sentinel))
         proc)
    (unwind-protect
        (setq proc (traceforge-run-console--runner helper pipe (plist-get request :binary)))
      (unless proc (delete-process pipe)))
    (setq traceforge-run-console--errors pipe traceforge-run-console--process proc)
    (set-process-buffer proc (current-buffer))
    (set-marker (process-mark proc) start)
    (traceforge-run-console--disconnect previous)
    (process-put proc 'owner (current-buffer))
    (process-put pipe 'owner (current-buffer))))

(defun traceforge-run-console--launch (request)
  "顯示本階段命令，送出 REQUEST。建置不接收使用者輸入。"
  (traceforge-run-console--connect request)
  (let ((prefix (if traceforge-run-console--next "\n" "")))
    (setq traceforge-run-console--next (plist-get request :next))
    (unless traceforge-run-console--consume
      (traceforge-run-console--output traceforge-run-console--process (concat prefix (plist-get request :line) "\n"))))
  (process-send-string traceforge-run-console--process (plist-get request :packet))
  (when (or traceforge-run-console--next traceforge-run-console--consume)
    (process-send-eof traceforge-run-console--process)))

(defun traceforge-run-console-start (request callback)
  "在空白緩衝區啟動已準備的 REQUEST，自行結束時以結束碼和診斷呼叫 CALLBACK。"
  (when (or traceforge-run-console--consume (traceforge-run-console-live-p) (> (buffer-size) 0))
    (user-error "執行主控台正在使用中"))
  (if-let* ((consume (plist-get request :consume)))
      (progn
        (setq-local traceforge-run-console--consume consume
                    traceforge-run-console--closed t buffer-read-only t)
        (add-hook 'kill-buffer-hook #'traceforge-run-console--release nil t))
    (traceforge-run-console--initialize))
  (setq traceforge-run-console--callback callback)
  (condition-case err
      (traceforge-run-console--launch request)
    ((error quit)
     (traceforge-run-console--release)
     (signal (car err) (cdr err)))))

(provide 'traceforge-run-console)
;;; traceforge-run-console.el ends here
