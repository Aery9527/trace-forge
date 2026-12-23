;;; traceforge-go-workspace.el --- 查詢 Go 模組目錄 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'json)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(defvar traceforge-go-workspace-script nil "可信任的 Windows 路徑查詢腳本完整路徑。")
(defvar traceforge-go-workspace--timeout 10 "單次路徑查詢的秒數上限。")

(cl-defstruct traceforge-go-check
  "一次查詢的文件、信任狀態、回呼與行程。"
  buffer file root session records callback process timer (output ""))

(defvar-local traceforge-go-workspace--current nil "這份文件最後送出且尚未完成的要求。")

(defun traceforge-go-workspace--trusted (root records)
  "確認 RECORDS 信任 ROOT，且專案內沒有安全預覽。"
  (when (seq-some (lambda (item)
                    (and (eq (cdr item) 'preview) (string-prefix-p root (car item) t)))
                  records)
    (user-error "專案內含安全預覽位置"))
  (unless (eq (car (traceforge-trust-match root records)) 'trusted)
    (user-error "未信任此專案，請檢查安全預覽位置")))

(defun traceforge-go-workspace--request (callback)
  "為目前文件和 CALLBACK 取得專案與信任快照。"
  (unless (eq major-mode 'go-mode) (user-error "需要 Go 編輯模式"))
  (unless (and buffer-file-name (string-suffix-p ".go" buffer-file-name t))
    (user-error "需要 .go 來源檔"))
  (let ((session (traceforge-trust-ui-session)))
    (unless session (user-error "工作台尚未信任此專案"))
    (let* ((root (traceforge-trust-directory (traceforge-workbench-root)))
           (file (substring-no-properties buffer-file-name))
           (records (traceforge-trust-locations)))
      (unless (string-prefix-p root (traceforge-trust-directory file) t)
        (user-error "來源檔不在目前專案內"))
      (traceforge-go-workspace--trusted root records)
      (make-traceforge-go-check :buffer (current-buffer) :root root :file file
                          :session session :records records :callback callback))))

(defun traceforge-go-workspace--command ()
  "只接受啟動器提供的完整命令與安裝端指定的腳本。"
  (let ((shell (getenv "TRACEFORGE_SHELL"))
        (script traceforge-go-workspace-script))
    (unless (and shell (string-match-p (rx (any "/\\") "pwsh.exe" eos) shell)
                 (traceforge-trust-directory shell) (file-regular-p shell))
      (user-error "請以啟動器提供完整的 TRACEFORGE_SHELL"))
    (unless (and script (traceforge-trust-directory script) (string-suffix-p ".ps1" script t)
                 (file-regular-p script))
      (user-error "未指定有效的路徑查詢腳本"))
    (list shell "-NoProfile" "-NonInteractive" "-File" script)))

(defun traceforge-go-workspace--expand (path parts aliases)
  "依專案根各段 PARTS 與短名 ALIASES 還原預覽 PATH 的共同前綴。"
  (let ((names (split-string path "/" t)) result)
    (while (and names parts
                (or (string-equal-ignore-case (car names) (car parts))
                    (string-equal-ignore-case (car names) (car aliases))))
      (push (pop parts) result)
      (pop aliases)
      (pop names))
    (concat (string-join (append (nreverse result) names) "/") "/")))

(defconst traceforge-go-workspace--format-error "路徑查詢回報格式錯誤" "查詢資料不合約定的提示。")

(defun traceforge-go-workspace--preview (job aliases)
  "套用 ALIASES 再核對 JOB 的預覽選擇，不放寬任何已信任位置。"
  (let* ((root (traceforge-go-check-root job))
         (parts (split-string root "/" t))
         (short (cons "" (append aliases nil))) records)
    (unless (and (= (length parts) (length short))
                 (seq-every-p (lambda (name)
                                (and (stringp name) (not (string-match-p "[/\\\\]" name))))
                              aliases))
      (user-error "%s" traceforge-go-workspace--format-error))
    (pcase-dolist (`(,path . ,choice) (traceforge-go-check-records job))
      (when (eq choice 'preview)
        (setq path (traceforge-go-workspace--expand path parts short)))
      (push (cons path choice) records))
    (condition-case err
        (traceforge-go-workspace--trusted root records)
      (user-error (user-error "安全預覽範圍檢查失敗。%s" (error-message-string err))))))

(defun traceforge-go-workspace--module (job depth aliases)
  "核對 JOB 的短名 ALIASES，從來源檔取得 DEPTH 指定的祖先目錄。"
  (let* ((root (traceforge-go-check-root job))
         (file (subst-char-in-string ?\\ ?/ (traceforge-go-check-file job)))
         (parts (split-string (substring file (length root)) "/" t)))
    (unless (< depth (length parts)) (user-error "%s" traceforge-go-workspace--format-error))
    (traceforge-go-workspace--preview job aliases)
    (if (zerop depth) root
      (concat root (string-join (seq-take parts depth) "/") "/"))))

(defconst traceforge-go-workspace--failures
  '(("drive" . "需要直接對應本機固定磁碟的路徑")
    ("link" . "請使用不含接合點或符號連結的路徑")
    ("short" . "請使用完整長檔名重新開啟專案與檔案")
    ("missing" . "查詢的目錄或來源檔已不存在")
    ("type" . "請確認路徑指向正確的目錄與一般檔案")
    ("work" . "尚未支援 go.work")
    ("module" . "專案內沒有適用的 go.mod")
    ("path" . "無效的專案或來源檔路徑"))
  "Windows 路徑檢查回報的拒絕原因。")

(defconst traceforge-go-workspace--tool-errors
  '(("path" . "路徑或檔名不符")
    ("project" . "工具不可位於開啟的專案內")
    ("missing" . "找不到工具")
    ("type" . "檔案類型或發行目錄結構不符")
    ("drive" . "需要直接對應本機固定磁碟的路徑")
    ("link" . "工具路徑含接合點或符號連結")
    ("short" . "請使用完整長檔名")
    ("layout" . "缺少 Windows x64 發行目錄的原始碼或編譯器")
    ("scoop" . "Scoop 的 current 未指向同目錄下的版本接合目標")
    ("query" . "查詢工具位置失敗"))
  "工具選取錯誤的原因。")

(defun traceforge-go-workspace--reason (code)
  "將已知的拒絕 CODE 譯成操作提示。"
  (or (cdr (assoc code traceforge-go-workspace--failures))
      (when (stringp code)
        (pcase-let* ((`(,tool ,kind . ,more) (split-string code "-"))
                     (hint (cdr (assoc kind traceforge-go-workspace--tool-errors))))
          (when (and (null more) hint (member tool '("go" "gopls")))
            (format "%s.exe 無法使用。%s。請以 TRACEFORGE_%s 指定完整路徑"
                    tool hint (upcase tool)))))))

(defun traceforge-go-workspace--tool-p (root name suffix)
  "核對回報的 NAME 是位於 ROOT 外符合 SUFFIX 的完整本機路徑。"
  (and (stringp name) (string-suffix-p suffix name t)
       (not (string-match-p "[;\\\\]" name))
       (not (string-prefix-p root name t))
       (condition-case nil (traceforge-trust-directory name) (user-error nil))))

(defun traceforge-go-workspace--decode (job)
  "解析 JOB 的唯一一筆回報。"
  (let* ((report (condition-case nil
                     (json-parse-string (traceforge-go-check-output job) :array-type 'array)
                   (error nil)))
         (reason (and (vectorp report) (= (length report) 1)
                      (traceforge-go-workspace--reason (aref report 0)))))
    (when reason (user-error "%s" reason))
    (unless (and (vectorp report) (= (length report) 5) (equal (aref report 0) "ok")
                 (natnump (aref report 1)) (vectorp (aref report 2))
                 (> (length (aref report 2)) 0)
                 (traceforge-go-workspace--tool-p (traceforge-go-check-root job) (aref report 3) "/gopls.exe")
                 (traceforge-go-workspace--tool-p (traceforge-go-check-root job) (aref report 4) "/bin/go.exe"))
      (user-error "%s" traceforge-go-workspace--format-error))
    (list (traceforge-go-workspace--module job (aref report 1) (aref report 2))
          (aref report 3) (aref report 4))))

(defconst traceforge-go-workspace--payload-limit 30000 "環境變數中編碼後的長度上限。")
(defconst traceforge-go-workspace--limit (* 128 1024) "查詢回報的位元組上限。")

(defun traceforge-go-workspace--valid-p (job)
  "確認 JOB 的來源文件與信任選擇都未改變。"
  (and (eq major-mode 'go-mode)
       (equal buffer-file-name (traceforge-go-check-file job))
       (eq (traceforge-trust-ui-session) (traceforge-go-check-session job))
       (equal (traceforge-workbench-root) (traceforge-go-check-root job))
       (condition-case err
           (equal (traceforge-trust-locations) (traceforge-go-check-records job))
         (user-error (message "%s" (error-message-string err)) nil))))

(defun traceforge-go-workspace--stop (job)
  "移除 JOB 的計時器與行程，避免重複回報。"
  (when-let* ((timer (traceforge-go-check-timer job))) (cancel-timer timer))
  (when-let* ((child (traceforge-go-check-process job)))
    (set-process-sentinel child #'ignore)
    (when (process-live-p child) (delete-process child))))

(defun traceforge-go-workspace-cancel ()
  "取消目前文件的檢查，不送出回呼。沒有進行中的檢查時不做任何事。"
  (when-let* ((job traceforge-go-workspace--current))
    (setq traceforge-go-workspace--current nil)
    (traceforge-go-workspace--stop job)))

(defun traceforge-go-workspace--finish (job failure)
  "只為目前有效的 JOB 交付結果或 FAILURE。"
  (let ((buffer (traceforge-go-check-buffer job)))
    (traceforge-go-workspace--stop job)
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (traceforge-go-workspace--deliver job failure)))))

(defun traceforge-go-workspace--result (job failure)
  "取得 JOB 的回呼參數。若有 FAILURE 則不解析回報。"
  (if failure (list nil failure)
    (condition-case err
        (list (traceforge-go-workspace--decode job) nil)
      (error (list nil (error-message-string err))))))

(defun traceforge-go-workspace--deliver (job failure)
  "先清除目前的 JOB 再交付結果或 FAILURE，允許回呼提出新要求。"
  (when (eq job traceforge-go-workspace--current)
    (setq traceforge-go-workspace--current nil)
    (when (traceforge-go-workspace--valid-p job)
      (apply (traceforge-go-check-callback job) (traceforge-go-workspace--result job failure)))))

(defun traceforge-go-workspace--receive (job text)
  "累積 JOB 的二進位輸出 TEXT，超出上限就結束。"
  (let ((output (traceforge-go-check-output job)))
    (if (> (+ (length output) (length text)) traceforge-go-workspace--limit)
        (traceforge-go-workspace--finish job "路徑查詢回報超出大小上限")
      (setf (traceforge-go-check-output job) (concat output text)))))

(defun traceforge-go-workspace--exit (job child)
  "查詢行程 CHILD 結束後完成 JOB。"
  (unless (process-live-p child)
    (traceforge-go-workspace--finish
     job (unless (and (eq (process-status child) 'exit) (zerop (process-exit-status child)))
           "Windows 路徑查詢失敗"))))

(defun traceforge-go-workspace-coding (strings)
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

(defun traceforge-go-workspace--coding (command directory)
  "核對 COMMAND 和工作目錄 DIRECTORY，選取不改變路徑的 Windows 參數編碼。"
  (let ((coding (traceforge-go-workspace-coding (cons directory command))))
    (unless coding (user-error "Windows 系統字碼頁無法表示查詢路徑"))
    (cons 'binary coding)))

(defun traceforge-go-workspace--start (job command)
  "以固定 COMMAND 和隔離的路徑參數啟動 JOB。"
  (let* ((default-directory user-emacs-directory)
         (coding (traceforge-go-workspace--coding command default-directory))
         (process-environment (copy-sequence process-environment))
         (file (subst-char-in-string ?\\ ?/ (traceforge-go-check-file job)))
         (data (json-serialize (vector (traceforge-go-check-root job) file)))
         (payload (base64-encode-string (encode-coding-string data 'utf-8-unix) t)))
    (when (> (length payload) traceforge-go-workspace--payload-limit) (user-error "查詢路徑超出長度上限"))
    (setenv "TRACEFORGE_GO_PATHS" payload)
    (setf (traceforge-go-check-process job)
          (make-process :name "TraceForge Go workspace" :command command :noquery t
                        :connection-type 'pipe :coding coding :buffer nil
                        :filter (lambda (_ text) (traceforge-go-workspace--receive job text))
                        :sentinel (lambda (child _) (traceforge-go-workspace--exit job child))))
    (let (started)
      (unwind-protect
          (progn
            (setf (traceforge-go-check-timer job)
                  (run-at-time traceforge-go-workspace--timeout nil
                               #'traceforge-go-workspace--finish job "Windows 路徑查詢逾時"))
            (add-hook 'kill-buffer-hook #'traceforge-go-workspace-cancel nil t)
            (add-hook 'change-major-mode-hook #'traceforge-go-workspace-cancel nil t)
            (setq traceforge-go-workspace--current job started t))
        (unless started (traceforge-go-workspace--stop job))))))

(defun traceforge-go-workspace-check (callback)
  "檢查目前 Go 來源檔，用結果和失敗原因呼叫 CALLBACK。
結果依序包含模組目錄、gopls 與 Go 完整路徑。
兩者僅有一項非 nil。有效要求至多回呼一次，失效的要求不通知。"
  (unless (functionp callback) (user-error "請提供接收查詢結果的函式"))
  (traceforge-go-workspace-cancel)
  (let ((failure (condition-case err
                     (progn
                       (traceforge-go-workspace--start
                        (traceforge-go-workspace--request callback)
                        (traceforge-go-workspace--command))
                       nil)
                   (error (error-message-string err)))))
    (when failure (funcall callback nil failure)))
  nil)

(provide 'traceforge-go-workspace)
;;; traceforge-go-workspace.el ends here
