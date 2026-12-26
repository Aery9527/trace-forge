;;; traceforge-git-query.el --- 讀取 Git 狀態與原始版本 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-workbench)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)

(declare-function traceforge-run-console-prepare "traceforge-run-console" (config source))
(declare-function traceforge-run-console-start "traceforge-run-console" (request callback))
(declare-function traceforge-run-console-stop "traceforge-run-console" ())

(cl-defstruct traceforge-git-entry
  "工作樹中的一筆變更。"
  path                                  ; 工作樹相對路徑，只顯示狀態時不可用於檔案操作。
  original                              ; 更名前的路徑。
  xy                                    ; 暫存區和工作樹的狀態。
  oid                                   ; HEAD 或衝突第 2 階段的物件識別碼，缺少時為 nil。
  limited)                              ; 只能顯示狀態的原因，允許比較時為 nil。

(defconst traceforge-git-query--invalid "Git 變更清單格式錯誤")
(defvar traceforge-git-query--budget 0.012 "每批清單的目標處理秒數。")
(defconst traceforge-git-query--max-rows 10000)
;; rx 的最外層選擇式不一定有括號，嵌入紀錄時須把兩種長度視為同一欄。
(defconst traceforge-git-query--id
  (concat "\\(?:" (rx (or (= 40 (in "0-9a-f")) (= 64 (in "0-9a-f")))) "\\)"))
(defconst traceforge-git-query--raw (rx (not (in "\0-\U0010ffff"))))
(defconst traceforge-git-query--unsafe
  (rx (or (in "\0-\37\177\\:*?\"<>|")
          (seq (or string-start "/")
               (or (seq ".git" (or "/" string-end))
                   (seq (or "con" "aux" "prn" "nul" "conin$" "conout$"
                            (seq (or "com" "lpt") (in "0-9¹²³")))
                        (* " ") (or "." "/" string-end))))
          (seq (in ". ") (or "/" string-end))
          (seq string-start "/") "//"))
  "不能從變更清單開啟的 Windows 路徑。")

(defun traceforge-git-query--path (bytes)
  "解碼 BYTES，回傳可顯示的名稱和只允許顯示狀態的原因。"
  (when (string-empty-p bytes) (user-error "%s" traceforge-git-query--invalid))
  (let ((name (decode-coding-string bytes 'utf-8-unix))
        (case-fold-search t))
    (cond
     ((string-match-p traceforge-git-query--raw name)
      (cons (replace-regexp-in-string traceforge-git-query--raw "�" name t t) "檔名不是 UTF-8"))
     ((string-match-p traceforge-git-query--unsafe name) (cons name "不支援此 Windows 路徑"))
     ((string-suffix-p "/" name) (cons name "目錄"))
     (t (list name)))))

(defun traceforge-git-query--verify (oid bytes)
  "依完整 OID 核對未經任何轉換的 BYTES。"
  (let* ((algorithm (if (length= oid 40) 'sha1 'sha256))
         (header (encode-coding-string (format "blob %d\0" (length bytes)) 'us-ascii)))
    (unless (equal oid (secure-hash algorithm (concat header bytes)))
      (user-error "Git 物件內容與識別碼不符")))
  bytes)

;; 三種已追蹤紀錄固定擷取狀態、子模組、所有模式、基準物件和路徑。
(defun traceforge-git-query--pattern (kind xy objects)
  "依 KIND、XY 與 OBJECTS 建立單筆 porcelain v2 的格式。"
  (concat "\\`" kind " \\(" xy "\\) \\(N\\.\\.\\.\\|S[C.][M.][U.]\\) "
          "\\(\\(?:\\(?:000000\\|100644\\|100755\\|120000\\|160000\\) \\)\\{" (if (equal kind "u") "4" "3") "\\}\\)"
          objects "\\([^\0]+\\)\\'"))

(defconst traceforge-git-query--formats
  (let* ((oid traceforge-git-query--id)
         (pair (concat "\\(" oid "\\) " oid " ")))
    (list (cons ?1 (traceforge-git-query--pattern "1" "[.MTAD][.MTAD]" pair))
          (cons ?2 (traceforge-git-query--pattern
                    "2" "\\(?:[RC][.MTD]\\|[.MTAD][RC]\\)"
                    (concat pair "[RC]\\(?:100\\|[0-9][0-9]?\\) ")))
          (cons ?u (traceforge-git-query--pattern
                    "u" "\\(?:DD\\|AU\\|UD\\|UA\\|DU\\|AA\\|UU\\)"
                    (concat oid " " pair))))))

(defun traceforge-git-query--tracked (line old)
  "解析已追蹤紀錄 LINE，OLD 是更名或複製的原始路徑位元組。"
  (let ((pattern (alist-get (aref line 0) traceforge-git-query--formats)))
    (unless (and pattern (string-match pattern line))
      (user-error "%s" traceforge-git-query--invalid)))
  (let* ((xy (match-string 1 line))
         (sub (match-string 2 line))
         (modes (match-string 3 line))
         (oid (match-string 4 line))
         (name (traceforge-git-query--path (match-string 5 line)))
         (original (and old (traceforge-git-query--path old))))
    (when (equal xy "..") (user-error "%s" traceforge-git-query--invalid))
    (make-traceforge-git-entry
     :xy xy :path (car name) :original (car original)
     :oid (unless (string-match-p "\\`0+\\'" oid) oid)
     :limited (or (cdr name) (cdr original)
                  (and (or (equal (aref sub 0) ?S) (string-search "160000" modes)) "子模組")
                  (and (string-search "120000" modes) "符號連結")))))

(defun traceforge-git-query--line (line old)
  "解析一筆完整的 LINE 與可能的原路徑 OLD。"
  (if (string-prefix-p "? " line)
      (let ((name (traceforge-git-query--path (substring line 2))))
        (make-traceforge-git-entry :path (car name) :xy "??" :limited (cdr name)))
    (traceforge-git-query--tracked line old)))

(cl-defstruct traceforge-git-scan
  "尚未交付的變更清單。"
  bytes                                 ; 完整的原始輸出。
  (at 0) (count 0) rows)                ; 下一筆位置、已解析筆數與反向排列的紀錄。

(defun traceforge-git-query--batch (scan)
  "從 SCAN 的下一筆開始解析，完成時回傳 t。最後一批才還原 Git 的順序。"
  (let ((case-fold-search nil)
        (deadline (+ (float-time) traceforge-git-query--budget))
        (bytes (traceforge-git-scan-bytes scan))
        (at (traceforge-git-scan-at scan))
        (count (traceforge-git-scan-count scan))
        (rows (traceforge-git-scan-rows scan))
        (more t))
    (while (and more (< at (length bytes)))
      (when (> (cl-incf count) traceforge-git-query--max-rows)
        (user-error "Git 變更超過 %d 筆" traceforge-git-query--max-rows))
      (let* ((line (traceforge-git-query--field bytes at))
             (next (+ at 1 (length line)))
             (old (and (= (aref line 0) ?2) (traceforge-git-query--field bytes next))))
        (push (traceforge-git-query--line line old) rows)
        (setq at (if old (+ next 1 (length old)) next)))
      (setq more (< (float-time) deadline)))
    (let ((done (= at (length bytes))))
      (setf (traceforge-git-scan-at scan) at
            (traceforge-git-scan-count scan) count
            (traceforge-git-scan-rows scan) (if done (nreverse rows) rows))
      done)))

(defun traceforge-git-query--field (bytes at)
  "從 BYTES 的 AT 取得下一個非空欄位。"
  (let ((end (string-search "\0" bytes at)))
    (unless (and end (> end at)) (user-error "%s" traceforge-git-query--invalid))
    (substring bytes at end)))

(cl-defstruct traceforge-git-job
  "一次查詢的授權、程序與尚未交付的資料。"
  root token                            ; 提出要求時的工作台與信任識別子。
  source program oid                    ; 安裝目錄、Git 完整路徑、選用的版本。
  callback timer                        ; 交付前先解除回呼及期限。
  owner phase                           ; 目前階段的專用緩衝區與命令種類。
  scan resume                           ; 分批解析進度與下一批的計時器。
  (size 0) parts)                       ; 此階段已收到的位元組總數及片段，最新在前。

(defvar traceforge-git-query--current nil "唯一仍可交付的查詢。")
(defconst traceforge-git-query--wrong-root "請改開 Git 工作樹根目錄")
(defconst traceforge-git-query--no-repo "目前專案沒有 Git 儲存庫")
(defconst traceforge-git-query--trust "請先信任目前專案再查詢 Git")

(defun traceforge-git-query--authorize (job)
  "核對 JOB 的授權，含專案內明確標示為安全預覽的目錄。"
  (let* ((root (traceforge-git-job-root job))
         (token (traceforge-git-job-token job))
         (locations (traceforge-trust-locations)))
    (unless (and root token (eq token (traceforge-trust-ui-session))
                 (equal root (traceforge-workbench-root))
                 (eq 'trusted (car (traceforge-trust-match root locations))))
      (user-error "%s" traceforge-git-query--trust))
    (when (seq-some (lambda (entry)
                      (and (eq (cdr entry) 'preview)
                           (string-prefix-p (file-name-as-directory root) (car entry) t)))
                    locations)
      (user-error "專案內有安全預覽目錄，無法查詢整個工作樹"))))

(defun traceforge-git-query--repository (root)
  "拒絕缺少儲存庫的 ROOT，不從上層儲存庫查詢內容。"
  (unless (file-exists-p (expand-file-name ".git" root))
    (user-error "%s" (if (locate-dominating-file root ".git")
                         traceforge-git-query--wrong-root traceforge-git-query--no-repo))))

(defun traceforge-git-query--authorized-p (job)
  "只有 JOB 仍是目前工作且授權持續有效才允許後續操作。"
  (and job (eq job traceforge-git-query--current)
       (condition-case nil (progn (traceforge-git-query--authorize job) t)
         ((error quit) nil))))

(defun traceforge-git-query--program (root)
  "只允許明確的本機 Git，拒絕直接從工作樹 ROOT 啟動。"
  (let* ((base (getenv "ProgramFiles"))
         (exe (or (getenv "TRACEFORGE_GIT") (and base (expand-file-name "Git/cmd/git.exe" base)))))
    (unless (and exe (string-match-p "\\`[a-zA-Z]:[/\\\\]" exe)
                 (string-suffix-p ".exe" exe t) (file-regular-p exe)
                 (not (file-in-directory-p exe root)))
      (user-error "找不到可用的 Git，請用 TRACEFORGE_GIT 指定專案外的 Git for Windows 完整路徑"))
    (expand-file-name exe)))

(defun traceforge-git-query--environment (phase)
  "提供 PHASE 的唯讀設定，只有根目錄檢查保留診斷。"
  (append '("LC_ALL=C" "GIT_ALLOW_PROTOCOL=" "GIT_TERMINAL_PROMPT=0")
          (unless (eq phase 'root) '("GIT_REDIRECT_STDERR=NUL"))))

(defun traceforge-git-query--excluded (environment)
  "排除初始環境中的 Git 覆寫，保留由 ENVIRONMENT 直接取代的項目。"
  (let (names)
    (dolist (field initial-environment names)
      (when-let* (((string-prefix-p "GIT_" field t))
                  (end (string-search "=" field))
                  (prefix (substring field 0 (1+ end)))
                  ((not (seq-some (lambda (pair) (string-prefix-p prefix pair t)) environment))))
        (push (substring field 0 end) names)))))

(defun traceforge-git-query--arguments (job phase)
  "建立 JOB 在 PHASE 的完整引數，檔名不作為 Git 引數。"
  (append '("--no-pager" "--no-optional-locks" "--no-lazy-fetch" "--no-replace-objects"
            "-c" "core.fsmonitor=false")
          (pcase phase
            ('root '("rev-parse" "--show-prefix" "--show-toplevel"))
            ('status '("status" "--no-show-stash" "--porcelain=v2" "-z" "--untracked-files=all"
                       "--renames" "--ignore-submodules=dirty"))
            ('blob (list "cat-file" "blob" (traceforge-git-job-oid job))))))

(defun traceforge-git-query--root (job bytes)
  "比對 JOB 與 BYTES 回報的前綴和實際工作樹根，防止工作樹另指其他位置。"
  (let ((text (decode-coding-string bytes 'utf-8-unix)))
    (unless (and (string-match "\\`\n\\([a-zA-Z]:/[^\0\n\r]+\\)\n\\'" text)
                 (file-equal-p (match-string 1 text) (traceforge-git-job-root job)))
      (user-error "%s" traceforge-git-query--wrong-root))))

(defun traceforge-git-query--release (job)
  "解除 JOB 的目前階段，避免上一階段的結束通知影響新程序。"
  (let ((owner (traceforge-git-job-owner job)))
    (setf (traceforge-git-job-owner job) nil
          (traceforge-git-job-parts job) nil
          (traceforge-git-job-size job) 0)
    (when (buffer-live-p owner)
      (with-current-buffer owner
        (traceforge-run-console-stop)
        (kill-buffer owner)))))

(defun traceforge-git-query-active-p (job)
  "JOB 是否仍是尚未交付的查詢，只核對身分。"
  (and job (eq job traceforge-git-query--current)))

(defun traceforge-git-query-cancel (job)
  "只終止仍在執行的 JOB，成功回傳 t，不通知完成函式。"
  (when (traceforge-git-query-active-p job)
    (setq traceforge-git-query--current nil)
    (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-git-query--recheck)
    (when-let* ((timer (traceforge-git-job-timer job))) (cancel-timer timer))
    (when-let* ((resume (traceforge-git-job-resume job))) (cancel-timer resume))
    (setf (traceforge-git-job-timer job) nil (traceforge-git-job-callback job) nil
          (traceforge-git-job-scan job) nil (traceforge-git-job-resume job) nil)
    (traceforge-git-query--release job)
    t))

(defun traceforge-git-query--recheck ()
  "信任更新時立即停止失效的查詢。"
  (let ((job traceforge-git-query--current))
    (unless (traceforge-git-query--authorized-p job)
      (traceforge-git-query-cancel job))))

(defun traceforge-git-query--finish (job result reason)
  "有權交付才通知 JOB 的 RESULT 或 REASON。先釋放資源以允許回呼重入。"
  (let ((callback (and (traceforge-git-query--authorized-p job) (traceforge-git-job-callback job))))
    (when (and (traceforge-git-query-cancel job) callback)
      (condition-case err (funcall callback result reason)
        ((error quit) (message "Git 查詢回呼失敗。%s" (error-message-string err)))))))

(defun traceforge-git-query--timeout (job)
  "僅在 JOB 仍待交付時回報逾時。"
  (traceforge-git-query--finish job nil "Git 查詢逾時"))

(defconst traceforge-git-query--limits
  '((root 65536 "64 KiB") (status 4194304 "4 MiB") (blob 1048576 "1 MiB"))
  "各階段的位元組上限與顯示單位。")

(defun traceforge-git-query--receive (job bytes)
  "按階段累計 JOB 的 BYTES，超過上限立即停止。"
  (when (and (eq job traceforge-git-query--current)
             (eq (current-buffer) (traceforge-git-job-owner job)))
    (let ((limit (alist-get (traceforge-git-job-phase job) traceforge-git-query--limits)))
      (if (> (cl-incf (traceforge-git-job-size job) (length bytes)) (car limit))
          (traceforge-git-query--finish job nil (format "Git 輸出超過 %s" (cadr limit)))
        (push bytes (traceforge-git-job-parts job))))))

(defun traceforge-git-query--failure (phase bytes code)
  "將 PHASE 的診斷 BYTES 與結束碼 CODE 轉為可顯示的原因。"
  (cond
   ((eq phase 'blob) (format "無法取得 Git 物件，結束碼 %s" code))
   ((string-search "dubious ownership" bytes)
    "Git 無法確認儲存庫擁有者，請檢查擁有權與 safe.directory 設定")
   ((string-search "not a git repository" bytes) traceforge-git-query--no-repo)
   (t (format "Git 查詢失敗，結束碼 %s" code))))

(defun traceforge-git-query--request (job phase)
  "準備 JOB 在 PHASE 的單一階段執行請求。"
  (let ((env (traceforge-git-query--environment phase)))
    (traceforge-run-console-prepare
     (list :directory (traceforge-git-job-root job)
           :program (traceforge-git-job-program job)
           :arguments (traceforge-git-query--arguments job phase)
           :environment env :unset-environment (traceforge-git-query--excluded env)
           :binary t :consume (lambda (bytes) (traceforge-git-query--receive job bytes)))
     (traceforge-git-job-source job))))

(defun traceforge-git-query--launch (job phase)
  "在新的專用緩衝區啟動 JOB 的 PHASE。"
  (let ((request (traceforge-git-query--request job phase)))
    (traceforge-git-query--authorize job)
    (traceforge-git-query--repository (traceforge-git-job-root job))
    (when (eq job traceforge-git-query--current)
      (setf (traceforge-git-job-phase job) phase
            (traceforge-git-job-owner job) (generate-new-buffer " *Git query*"))
      (with-current-buffer (traceforge-git-job-owner job)
        (traceforge-run-console-start
         request (lambda (code reason) (traceforge-git-query--done job code reason)))))))

(defun traceforge-git-query--resume (job)
  "處理 JOB 的一批變更，若未完成則交回事件迴圈。"
  (when (eq job traceforge-git-query--current)
    (setf (traceforge-git-job-resume job) nil)
    (save-match-data
      (condition-case err
          (let ((scan (traceforge-git-job-scan job)))
            (if (traceforge-git-query--batch scan)
                (traceforge-git-query--finish job (traceforge-git-scan-rows scan) nil)
              (setf (traceforge-git-job-resume job)
                    (run-at-time 0.001 nil #'traceforge-git-query--resume job))))
        ((error quit) (traceforge-git-query--finish job nil (error-message-string err)))))))

(defun traceforge-git-query--advance (job bytes)
  "依 JOB 目前階段解讀完整的 BYTES，再啟動下一階段或交付結果。"
  (let ((oid (traceforge-git-job-oid job)))
    (pcase (traceforge-git-job-phase job)
      ('root
       (traceforge-git-query--root job bytes)
       (traceforge-git-query--release job)
       (traceforge-git-query--launch job (if oid 'blob 'status)))
      ('blob (traceforge-git-query--finish job (traceforge-git-query--verify oid bytes) nil))
      ('status
       (traceforge-git-query--release job)
       (when (eq job traceforge-git-query--current)
         (setf (traceforge-git-job-scan job) (make-traceforge-git-scan :bytes bytes))
         (traceforge-git-query--resume job))))))

(defun traceforge-git-query--done (job code reason)
  "只處理 JOB 目前程序的 CODE 和 REASON。"
  (when (and (eq job traceforge-git-query--current)
             (eq (current-buffer) (traceforge-git-job-owner job)))
    (condition-case err
        (traceforge-git-query--result job code reason)
      ((error quit) (traceforge-git-query--finish job nil (error-message-string err))))))

(defun traceforge-git-query--result (job code reason)
  "核對 JOB 的授權，依 CODE 和 REASON 區分執行器錯誤及 Git 錯誤。"
  (traceforge-git-query--authorize job)
  (let ((bytes (apply #'concat (nreverse (traceforge-git-job-parts job)))))
    (cond
     (reason (traceforge-git-query--finish job nil reason))
     ((not (eql code 0))
      (traceforge-git-query--finish
       job nil (traceforge-git-query--failure (traceforge-git-job-phase job) bytes code)))
     (t (traceforge-git-query--advance job bytes)))))

(defun traceforge-git-query--console (source)
  "從 SOURCE 按需載入執行主控台，核對已載入的模組來源。"
  (unless (and (stringp source) (file-name-absolute-p source))
    (user-error "未指定 Git 模組來源目錄"))
  (let* ((native-comp-jit-compilation nil)
         (file (expand-file-name "traceforge-run-console.el" source)))
    (unless (file-regular-p file) (user-error "找不到執行主控台 %s" file))
    (require 'traceforge-run-console file)
    (unless (file-equal-p file (symbol-file 'traceforge-run-console-prepare 'defun))
      (user-error "執行主控台來源不符 %s" file))))

(defun traceforge-git-query--start (source oid callback)
  "用 SOURCE 安裝目錄查詢清單或 OID，完成時呼叫 CALLBACK。"
  (unless (functionp callback) (user-error "Git 查詢需要完成函式"))
  (let* ((root (traceforge-workbench-root))
         (job (make-traceforge-git-job :root root :token (traceforge-trust-ui-session)
                                      :source (copy-sequence source) :oid oid :callback callback)))
    (traceforge-git-query--authorize job)
    (traceforge-git-query--repository root)
    (setf (traceforge-git-job-program job) (traceforge-git-query--program root))
    (traceforge-git-query--console source)
    (traceforge-git-query-cancel traceforge-git-query--current)
    (setq traceforge-git-query--current job)
    (condition-case err
        (progn
          (add-hook 'traceforge-trust-ui-session-hook #'traceforge-git-query--recheck)
          (setf (traceforge-git-job-timer job) (run-at-time 30 nil #'traceforge-git-query--timeout job))
          (traceforge-git-query--launch job 'root)
          job)
      ((error quit)
       (traceforge-git-query-cancel job)
       (signal (car err) (cdr err))))))

(defun traceforge-git-query-status (source callback)
  "用工作台 Lisp 目錄 SOURCE 查詢變更，將清單和失敗原因交給 CALLBACK。
回傳查詢物件。取消、取代或信任失效時不通知。"
  (traceforge-git-query--start source nil callback))

(defun traceforge-git-query-blob (source oid callback)
  "用工作台 Lisp 目錄 SOURCE 查詢完整 OID，將原始內容和失敗原因交給 CALLBACK。
回傳查詢物件。取消、取代或信任失效時不通知。"
  (let ((case-fold-search nil))
    (unless (and (stringp oid) (string-match-p (concat "\\`" traceforge-git-query--id "\\'") oid)
                 (not (string-match-p "\\`0+\\'" oid)))
      (user-error "Git 物件識別碼無效")))
  (traceforge-git-query--start source (substring-no-properties oid) callback))

(provide 'traceforge-git-query)
;;; traceforge-git-query.el ends here
