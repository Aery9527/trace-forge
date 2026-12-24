;;; traceforge-workspace.el --- 語言工作區檢查 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'json)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(cl-defstruct traceforge-workspace-plan
  "語言檢查規格。各欄必填，腳本和逾時保留變數名稱，於提出要求時讀取。"
  label validate script timeout variable tools reason)

(cl-defstruct traceforge-check
  "一次查詢的文件、信任狀態、回呼與行程。"
  plan mode buffer file root session records callback process timer (output ""))

(defvar-local traceforge-workspace--current nil "這份文件最後送出且尚未完成的要求。")

(defun traceforge-workspace--trusted (root records)
  "確認 RECORDS 信任 ROOT，且專案內沒有安全預覽。"
  (when (seq-some (lambda (item)
                    (and (eq (cdr item) 'preview) (string-prefix-p root (car item) t)))
                  records)
    (user-error "專案內含安全預覽位置"))
  (unless (eq (car (traceforge-trust-match root records)) 'trusted)
    (user-error "未信任此專案，請檢查安全預覽位置")))

(defun traceforge-workspace--request (plan callback)
  "為 PLAN、目前文件和 CALLBACK 取得專案與信任快照。"
  (funcall (traceforge-workspace-plan-validate plan))
  (let ((session (traceforge-trust-ui-session)))
    (unless session (user-error "工作台尚未信任此專案"))
    (let* ((root (traceforge-trust-directory (traceforge-workbench-root)))
           (file (substring-no-properties buffer-file-name))
           (records (traceforge-trust-locations)))
      (unless (string-prefix-p root (traceforge-trust-directory file) t)
        (user-error "來源檔不在目前專案內"))
      (traceforge-workspace--trusted root records)
      (make-traceforge-check :plan plan :mode major-mode :buffer (current-buffer) :root root :file file
                          :session session :records records :callback callback))))

(defun traceforge-workspace--command (plan)
  "只接受啟動器提供的完整命令與 PLAN 指定的腳本。"
  (let ((shell (getenv "TRACEFORGE_SHELL"))
        (script (symbol-value (traceforge-workspace-plan-script plan))))
    (unless (and shell (string-match-p (rx (any "/\\") "pwsh.exe" eos) shell)
                 (traceforge-trust-directory shell) (file-regular-p shell))
      (user-error "請以啟動器提供完整的 TRACEFORGE_SHELL"))
    (unless (and script (traceforge-trust-directory script) (string-suffix-p ".ps1" script t)
                 (file-regular-p script))
      (user-error "未指定有效的路徑查詢腳本"))
    (list shell "-NoProfile" "-NonInteractive" "-File" script)))

(defun traceforge-workspace--expand (path parts aliases)
  "依專案根各段 PARTS 與短名 ALIASES 還原預覽 PATH 的共同前綴。"
  (let ((names (split-string path "/" t)) result)
    (while (and names parts
                (or (string-equal-ignore-case (car names) (car parts))
                    (string-equal-ignore-case (car names) (car aliases))))
      (push (pop parts) result)
      (pop aliases)
      (pop names))
    (concat (string-join (append (nreverse result) names) "/") "/")))

(defconst traceforge-workspace--format-error "路徑查詢回報格式錯誤" "查詢資料不合約定的提示。")

(defun traceforge-workspace--preview (job aliases)
  "套用 ALIASES 再核對 JOB 的預覽選擇，不放寬任何已信任位置。"
  (let* ((root (traceforge-check-root job))
         (parts (split-string root "/" t))
         (short (cons "" (append aliases nil))) records)
    (unless (and (= (length parts) (length short))
                 (seq-every-p (lambda (name)
                                (and (stringp name) (not (string-match-p "[/\\\\]" name))))
                              aliases))
      (user-error "%s" traceforge-workspace--format-error))
    (pcase-dolist (`(,path . ,choice) (traceforge-check-records job))
      (when (eq choice 'preview)
        (setq path (traceforge-workspace--expand path parts short)))
      (push (cons path choice) records))
    (condition-case err
        (traceforge-workspace--trusted root records)
      (user-error (user-error "安全預覽範圍檢查失敗。%s" (error-message-string err))))))

(defun traceforge-workspace--module (job depth aliases)
  "核對 JOB 的短名 ALIASES，從來源檔取得 DEPTH 指定的祖先目錄。"
  (let* ((root (traceforge-check-root job))
         (file (subst-char-in-string ?\\ ?/ (traceforge-check-file job)))
         (parts (split-string (substring file (length root)) "/" t)))
    (unless (< depth (length parts)) (user-error "%s" traceforge-workspace--format-error))
    (traceforge-workspace--preview job aliases)
    (if (zerop depth) root
      (concat root (string-join (seq-take parts depth) "/") "/"))))

(defun traceforge-workspace-tool-p (root name suffix)
  "核對回報的 NAME 是位於 ROOT 外符合 SUFFIX 的完整本機路徑。"
  (and (stringp name) (string-suffix-p suffix name t)
       (not (string-match-p "[;\\\\]" name))
       (not (string-prefix-p root name t))
       (condition-case nil (traceforge-trust-directory name) (user-error nil))))

(defun traceforge-workspace--decode (job)
  "先核對 JOB 的共同回報，再交由語言模組檢查工具欄位。"
  (let* ((plan (traceforge-check-plan job))
         (root (traceforge-check-root job))
         (report (condition-case nil
                     (json-parse-string (traceforge-check-output job) :array-type 'array)
                   (error nil)))
         (reason (and (vectorp report) (= (length report) 1)
                      (funcall (traceforge-workspace-plan-reason plan) (aref report 0)))))
    (when reason (user-error "%s" reason))
    (unless (and (vectorp report) (>= (length report) 3) (equal (aref report 0) "ok")
                 (natnump (aref report 1)) (vectorp (aref report 2))
                 (> (length (aref report 2)) 0))
      (user-error "%s" traceforge-workspace--format-error))
    (let ((tools (funcall (traceforge-workspace-plan-tools plan) root (substring report 3))))
      (unless tools (user-error "%s" traceforge-workspace--format-error))
      (cons (traceforge-workspace--module job (aref report 1) (aref report 2)) tools))))

(defconst traceforge-workspace--payload-limit 30000 "環境變數中編碼後的長度上限。")
(defconst traceforge-workspace--limit (* 128 1024) "查詢回報的位元組上限。")

(defun traceforge-workspace--valid-p (job)
  "確認 JOB 的來源文件與信任選擇都未改變。"
  (and (eq major-mode (traceforge-check-mode job))
       (equal buffer-file-name (traceforge-check-file job))
       (eq (traceforge-trust-ui-session) (traceforge-check-session job))
       (equal (traceforge-workbench-root) (traceforge-check-root job))
       (condition-case err
           (equal (traceforge-trust-locations) (traceforge-check-records job))
         (user-error (message "%s" (error-message-string err)) nil))))

(defun traceforge-workspace--stop (job)
  "移除 JOB 的計時器與行程，避免重複回報。"
  (when-let* ((timer (traceforge-check-timer job))) (cancel-timer timer))
  (when-let* ((child (traceforge-check-process job)))
    (set-process-sentinel child #'ignore)
    (when (process-live-p child) (delete-process child))))

(defun traceforge-workspace-cancel ()
  "取消目前文件的檢查，不送出回呼。沒有進行中的檢查時不做任何事。"
  (when-let* ((job traceforge-workspace--current))
    (setq traceforge-workspace--current nil)
    (traceforge-workspace--stop job)))

(defun traceforge-workspace--finish (job failure)
  "只為目前有效的 JOB 交付結果或 FAILURE。"
  (let ((buffer (traceforge-check-buffer job)))
    (traceforge-workspace--stop job)
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (traceforge-workspace--deliver job failure)))))

(defun traceforge-workspace--result (job failure)
  "取得 JOB 的回呼參數。若有 FAILURE 則不解析回報。"
  (if failure (list nil failure)
    (condition-case err
        (list (traceforge-workspace--decode job) nil)
      (error (list nil (error-message-string err))))))

(defun traceforge-workspace--deliver (job failure)
  "先清除目前的 JOB 再交付結果或 FAILURE，允許回呼提出新要求。"
  (when (eq job traceforge-workspace--current)
    (setq traceforge-workspace--current nil)
    (when (traceforge-workspace--valid-p job)
      (apply (traceforge-check-callback job) (traceforge-workspace--result job failure)))))

(defun traceforge-workspace--receive (job text)
  "累積 JOB 的二進位輸出 TEXT，超出上限就結束。"
  (let ((output (traceforge-check-output job)))
    (if (> (+ (length output) (length text)) traceforge-workspace--limit)
        (traceforge-workspace--finish job "路徑查詢回報超出大小上限")
      (setf (traceforge-check-output job) (concat output text)))))

(defun traceforge-workspace--exit (job child)
  "查詢行程 CHILD 結束後完成 JOB。"
  (unless (process-live-p child)
    (traceforge-workspace--finish
     job (unless (and (eq (process-status child) 'exit) (zerop (process-exit-status child)))
           "Windows 路徑查詢失敗"))))

(defun traceforge-workspace-coding (strings)
  "回傳能原樣表示 STRINGS 的系統字碼頁編碼，無法表示時回傳 nil。"
  (unless (and (consp strings) (proper-list-p strings) (seq-every-p #'stringp strings))
    (user-error "請提供非空的字串清單"))
  (let ((coding (intern (format "cp%d" w32-ansi-code-page))))
    (if (coding-system-p coding)
        (and (seq-every-p (lambda (text)
                            (equal text (decode-coding-string (encode-coding-string text coding) coding)))
                          strings)
             coding)
      (and (seq-every-p (lambda (text) (string-match-p (rx bos (* ascii) eos) text)) strings)
           'us-ascii))))

(defun traceforge-workspace--coding (command directory)
  "核對 COMMAND 和工作目錄 DIRECTORY，選取不改變路徑的 Windows 參數編碼。"
  (let ((coding (traceforge-workspace-coding (cons directory command))))
    (unless coding (user-error "Windows 系統字碼頁無法表示查詢路徑"))
    (cons 'binary coding)))

(defun traceforge-workspace--start (job command)
  "以固定 COMMAND 和隔離的路徑參數啟動 JOB。"
  (let* ((plan (traceforge-check-plan job))
         (default-directory user-emacs-directory)
         (coding (traceforge-workspace--coding command default-directory))
         (process-environment (copy-sequence process-environment))
         (file (subst-char-in-string ?\\ ?/ (traceforge-check-file job)))
         (data (json-serialize (vector (traceforge-check-root job) file)))
         (payload (base64-encode-string (encode-coding-string data 'utf-8-unix) t)))
    (when (> (length payload) traceforge-workspace--payload-limit) (user-error "查詢路徑超出長度上限"))
    (setenv (traceforge-workspace-plan-variable plan) payload)
    (setf (traceforge-check-process job)
          (make-process :name (format "TraceForge %s workspace" (traceforge-workspace-plan-label plan)) :command command :noquery t
                        :connection-type 'pipe :coding coding :buffer nil
                        :filter (lambda (_ text) (traceforge-workspace--receive job text))
                        :sentinel (lambda (child _) (traceforge-workspace--exit job child))))
    (let (started)
      (unwind-protect
          (progn
            (setf (traceforge-check-timer job)
                  (run-at-time (symbol-value (traceforge-workspace-plan-timeout plan)) nil
                               #'traceforge-workspace--finish job "Windows 路徑查詢逾時"))
            (add-hook 'kill-buffer-hook #'traceforge-workspace-cancel nil t)
            (add-hook 'change-major-mode-hook #'traceforge-workspace-cancel nil t)
            (setq traceforge-workspace--current job started t))
        (unless started (traceforge-workspace--stop job))))))

(defun traceforge-workspace--begin (plan callback)
  "以 PLAN 及 CALLBACK 啟動已取得檢查機會的要求，失敗時回報原因。"
  (condition-case err
      (let ((job (traceforge-workspace--request plan callback)))
        (traceforge-workspace--start job (traceforge-workspace--command plan))
        job)
    (error
     (funcall callback nil (error-message-string err))
     nil)))

(defun traceforge-workspace-check (plan callback)
  "以 PLAN 的檢查規格查詢目前文件，透過 CALLBACK 交付結果或原因。"
  (unless (functionp callback) (user-error "請提供接收查詢結果的函式"))
  (traceforge-workspace-cancel)
  (traceforge-workspace--begin plan callback)
  nil)

(defun traceforge-workspace-try-check (plan callback)
  "若目前文件空閒，依 PLAN 啟動檢查並回傳專用識別物件。
由 CALLBACK 接收結果或原因。忙碌或啟動失敗時立即回報並回傳 nil。"
  (unless (functionp callback) (user-error "請提供接收查詢結果的函式"))
  (if traceforge-workspace--current
      (progn (funcall callback nil "文件檢查忙碌，請稍後再試") nil)
    (traceforge-workspace--begin plan callback)))

(defun traceforge-workspace-cancel-request (request)
  "只在 REQUEST 仍是原文件的待辦要求時取消並回傳 t，其他情況回傳 nil。"
  (when-let* (((traceforge-check-p request))
              (buffer (traceforge-check-buffer request))
              ((buffer-live-p buffer)))
    (with-current-buffer buffer
      (when (eq request traceforge-workspace--current)
        (traceforge-workspace-cancel)
        t))))

(provide 'traceforge-workspace)
;;; traceforge-workspace.el ends here
