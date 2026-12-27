;;; code-mereology-leaf: lisp/sd-leaf-git-submit.md -*- lexical-binding: t; -*-
(require 'traceforge-git-marks)
(require 'traceforge-git-submit)
(setq tf-gq-selector "^tf-gs-")

(defvar tf-gs-results nil)
(defvar tf-gs-rows nil)
(defvar tf-gs-head nil)
(defvar tf-gs-marks nil)
(defvar tf-gs-message nil)
(defvar tf-gs-stages nil)
(defvar tf-gs-action nil)

(defun tf-gs-bytes (text)
  "產生 TEXT 的 UTF-8 位元組。"
  (encode-coding-string text 'utf-8-unix))

(defun tf-gs-reply (result)
  "記錄唯一的 RESULT。"
  (push result tf-gs-results))

(defmacro tf-gs-with (folder &rest body)
  "在真實儲存庫 FOLDER 取得畫面輸入，確認 BODY 完成後已清理。"
  (declare (indent 1))
  `(tf-gq-with ,folder
     (let* ((query (tf-gq-start))
            (tf-gs-rows (tf-gq-result))
            (tf-gs-head (traceforge-git-query-head query))
            (tf-gs-marks (traceforge-git-marks-create))
            (tf-gs-message (copy-sequence "修正  \n\n#12\n\n"))
            (tf-gs-results nil)
            (exit-hooks (copy-sequence kill-emacs-hook))
            (timers (copy-sequence timer-list))
            (cache (expand-file-name "cache/commit/" user-emacs-directory)))
       (setq tf-gq-replies nil)
       (dolist (row tf-gs-rows) (traceforge-git-marks-add tf-gs-marks row nil))
       ,@body
       (should-not traceforge-git-query--reservation)
       (should-not traceforge-git-query--current)
       (should-not traceforge-git-query--pending)
       (should (equal exit-hooks kill-emacs-hook))
       (dolist (timer (seq-difference timer-list timers))
         (should-not (string-prefix-p "traceforge-git-" (format "%s" (timer--function timer)))))
       (when (file-directory-p cache)
         (should-not (directory-files cache nil directory-files-no-dot-files-regexp))))))

(defun tf-gs-check (&rest paths)
  "切換 PATHS 的勾選。"
  (dolist (path paths)
    (traceforge-git-marks-toggle tf-gs-marks (tf-gq-entry tf-gs-rows path))))

(defun tf-gs-start (&optional callback)
  "送出本次勾選，交給 CALLBACK 或記錄結果。"
  (traceforge-git-submit-start tf-gq-source tf-gs-head tf-gs-marks tf-gs-message (or callback #'tf-gs-reply)))

(defun tf-gs-result (job outcome)
  "等候 JOB 完成，檢查 OUTCOME 與工作已失效。"
  (tf-gq-wait (lambda () tf-gs-results))
  (should (length= tf-gs-results 1))
  (should-not (traceforge-git-submit-active-p job))
  (should-not (traceforge-git-submit-phase job))
  (should-not (traceforge-git-submit-cancel job))
  (should-not (traceforge-git-submit-terminate job))
  (let ((result (car tf-gs-results)))
    (should (eq (plist-get result :outcome) outcome))
    (unless (memq outcome '(committed added)) (should (stringp (plist-get result :reason))))
    (should (eq (not (plist-member result :head)) (not (plist-member result :rows))))
    result))

(defun tf-gs-add (&rest names)
  "要求加入 NAMES，不採用提交勾選。"
  (traceforge-git-submit-add tf-gq-source tf-gs-head
                             (mapcar (lambda (name) (tf-gq-entry tf-gs-rows name)) names) #'tf-gs-reply))

(defun tf-gs-single-result (result)
  "純追蹤提交或單獨加入的 RESULT 不含混合工作的欄位。"
  (dolist (key '(:staged :marks :unknown-source))
    (should-not (plist-member result key))))

(ert-deftest tf-gs-add-real ()
  (dolist (case '("add-first" "add-many"))
    (tf-gs-with case
      (let* ((files (if (equal case "add-first") '("want") '("--檔 [1]😀" "want")))
             (path (traceforge-git-entry-path (tf-gq-entry tf-gs-rows "want"))))
        (write-region "new" nil (expand-file-name "unrelated" tf-gq-root) nil 'silent)
        (let ((job (apply #'tf-gs-add files)))
          (should-error (tf-gs-start) :type 'user-error)
          (should-error (tf-gs-add "other") :type 'user-error)
          (should-error (tf-gq-start) :type 'user-error)
          (aset path 0 ?W)
          (let* ((result (tf-gs-result job 'added)) (rows (plist-get result :rows)))
            (should (equal (plist-get result :head) tf-gs-head))
            (should-not (plist-get result :lock))
            (dolist (file files)
              (should (equal "A." (traceforge-git-entry-xy (tf-gq-entry rows file)))))
            (dolist (file '("unrelated" "other" "--檔 1😀"))
              (should (equal "??" (traceforge-git-entry-xy (tf-gq-entry rows file)))))))))))

(ert-deftest tf-gs-add-rename ()
  (tf-gs-with "add-rename"
    (should (equal "D." (traceforge-git-entry-xy (tf-gq-entry tf-gs-rows "old"))))
    (let* ((result (tf-gs-result (tf-gs-add "want") 'added))
           (row (tf-gq-entry (plist-get result :rows) "want")))
      (should (equal "R." (traceforge-git-entry-xy row)))
      (should (equal "old" (traceforge-git-entry-original row))))))

(ert-deftest tf-gs-add-refused ()
  (dolist (case '("add-lock" "add-merge" "add-stale" "add-dir" "add-link" "add-filter"))
    (tf-gs-with case
      (let* ((file (if (equal case "add-link") "junction/item" "want"))
             (path (expand-file-name file tf-gq-root))
             (before (tf-gq-index)))
        (when (member case '("add-dir" "add-stale")) (delete-file path))
        (when (equal case "add-dir")
          (make-directory path)
          (write-region "new" nil (expand-file-name "other" path) nil 'silent))
        (let* ((result (tf-gs-result (tf-gs-add file) 'failed)) (reason (plist-get result :reason)))
          (should (equal before (tf-gq-index)))
          (pcase case
            ("add-lock" (should (file-equal-p (plist-get result :lock) (expand-file-name ".git/index.lock" tf-gq-root))))
            ("add-merge" (should (string-search "MERGE_HEAD" reason)))
            ("add-filter" (should (string-search "decline" (plist-get result :output))))
            ("add-link" (should (string-search "連結" reason)))
            (_ (should (string-search file reason)))))))))

(ert-deftest tf-gs-add-partial ()
  "工作樹重查之後才新增忽略規則，驗證實際暫存狀態。"
  (tf-gs-with "add-partial"
    (let ((start (symbol-function 'traceforge-run-console-start)))
      (cl-letf (((symbol-function 'traceforge-run-console-start)
                 (lambda (request callback)
                   (when (string-search " add " (plist-get request :line))
                     (write-region "other\n" nil (expand-file-name ".git/info/exclude" tf-gq-root) nil 'silent))
                   (funcall start request callback))))
        (let* ((result (tf-gs-result (tf-gs-add "want" "other") 'unknown)) (rows (plist-get result :rows)))
          (should (string-search "暫存區" (plist-get result :reason)))
          (should (string-search "other" (plist-get result :output)))
          (should (equal "A." (traceforge-git-entry-xy (tf-gq-entry rows "want")))))))))

(ert-deftest tf-gs-real ()
  (dolist (folder '("success" "first"))
    (tf-gs-with folder
      (tf-gs-check "new")
      (when (equal folder "success") (tf-gs-check "edit" "delete" "renamed" "--新 [1]😀.txt"))
      (let ((job (tf-gs-start)))
        (should (traceforge-git-submit-active-p job))
        (should-error (tf-gq-start) :type 'user-error)
        (should-error (tf-gs-start) :type 'user-error)
        (tf-gs-check "new" "keep")
        (aset tf-gs-message 7 ?9)
        (let ((result (tf-gs-result job 'committed)))
          (tf-gs-single-result result)
          (should (car (plist-get result :head)))
          (should-not (equal tf-gs-head (plist-get result :head)))
          (should (tf-gq-entry (plist-get result :rows) "keep"))
          (should-not (plist-get result :lock))
          (when (equal folder "success")
            (should (string-search "post-failed" (plist-get result :output)))))))))

(ert-deftest tf-gs-refused ()
  (dolist (folder '("reject" "lock" "merge" "again"))
    (tf-gs-with folder
      (tf-gs-check (if (equal folder "again") "delete" "edit"))
      (let ((result (tf-gs-result (tf-gs-start) 'failed)))
        (should (equal (plist-get result :head) tf-gs-head))
        (pcase folder
          ("reject" (should (string-search "rejected" (plist-get result :output))))
          ("lock" (should (file-equal-p (plist-get result :lock) (expand-file-name ".git/index.lock" tf-gq-root))))
          ("merge" (should (string-search "MERGE_HEAD" (plist-get result :reason))))
          ("again" (should (string-search "delete" (plist-get result :reason)))))))))

(ert-deftest tf-gs-hang ()
  "掛鉤核對命令列和工作目錄，確認啟動時間與 PID 後才請求終止。"
  (dolist (folder '("pre" "post"))
    (tf-gs-with folder
      (tf-gs-check "edit")
      (let* ((start (floor (float-time))) (job (tf-gs-start))
             (marker (expand-file-name ".git/running" tf-gq-root)))
        (tf-gq-wait (lambda () (or tf-gs-results (file-exists-p marker))))
        (should-not tf-gs-results)
        (let* ((data (with-temp-buffer (insert-file-contents marker)
                                       (mapcar #'string-to-number (split-string (buffer-string)))))
               (ids (list (car data) (cadr data)))
               (start-query (symbol-function 'traceforge-git-query-status)) checked)
          (should (<= start (nth 2 data) (float-time)))
          (should (length= (seq-intersection ids (list-system-processes)) 2))
          (should (eq (traceforge-git-submit-phase job) 'commit))
          (should-not (traceforge-git-submit-cancel job))
          (cl-letf (((symbol-function 'traceforge-git-query-status)
                     (lambda (&rest args)
                       (setq checked (not (seq-intersection ids (list-system-processes))))
                       (apply start-query args))))
            (should (traceforge-git-submit-terminate job))
            (should-not (traceforge-git-submit-terminate job))
            (let* ((pre (equal folder "pre"))
                   (result (tf-gs-result job (if pre 'failed 'unknown))))
              (should checked)
              (should (string-search "終止" (plist-get result :reason)))
              (should (eq pre (equal tf-gs-head (plist-get result :head))))
              (when pre (should (file-exists-p (plist-get result :lock)))))))))))

(defun tf-gs-simulate (request callback)
  "模擬 REQUEST 的單次主控台執行，延後回報給 CALLBACK。"
  (let* ((line (plist-get request :line))
         (owner (current-buffer))
         (consume (plist-get request :consume))
         (phase (cond ((string-search "--show-toplevel" line) 'root)
                      ((string-search " status " line) (if (memq 'status tf-gs-stages) 'recheck 'status))
                      ((string-search " rev-parse " line) 'inspect)
                      ((string-search "--dry-run" line) (if (memq 'trial tf-gs-stages) 'diagnose 'trial))
                      ((string-search "check-git-paths.ps1" line) 'check)
                      ((string-search " add " line) 'add)
                      ((string-search " commit " line) 'commit)
                      (t (error "未知命令 %s" line))))
         (reply
          (pcase phase
            ('root (concat "\n" (directory-file-name tf-gq-root) "\n"))
            ((or 'status 'recheck)
             (concat "# branch.oid " (getenv "TF_OID_fake") "\0# branch.head main\0"
                     tf-gq-record tf-gq-empty " " tf-gq-empty " edit\0"))
            ('inspect
             (mapconcat (lambda (name) (concat tf-gq-root ".git/" name "\n"))
                        '("index.lock" "MERGE_HEAD" "CHERRY_PICK_HEAD" "REVERT_HEAD"
                          "rebase-merge" "rebase-apply" "sequencer") ""))
            ('check "[\"ok\",1]")
            ('trial "M  edit\0")
            (_ ""))))
    (push phase tf-gs-stages)
    (let ((data (or (and tf-gs-action (funcall tf-gs-action phase))
                    (list 0 (encode-coding-string reply 'utf-8-unix)))))
      (unless (eq data 'hold)
        (run-at-time
         0 nil
         (lambda ()
           (when (buffer-live-p owner)
             (with-current-buffer owner
               (dolist (bytes (cdr data)) (funcall consume bytes))
               (when (buffer-live-p owner) (funcall callback (car data) nil))))))))))

(defmacro tf-gs-fake (&rest body)
  "模擬主控台，其他流程用真實模組。"
  (declare (indent 0))
  `(tf-gs-with "fake"
     (tf-gs-check "edit")
     (let (tf-gs-stages tf-gs-action)
       (cl-letf (((symbol-function 'traceforge-run-console-start) #'tf-gs-simulate))
         ,@body))))

(defun tf-gs-add-status (record &optional branch)
  "用 RECORD 與 BRANCH 產生加入前後的回報。"
  (list 0 (tf-gs-bytes (concat "# branch.oid " (getenv "TF_OID_fake") "\0# branch.head "
                               (or branch "main") "\0" record))))

(defun tf-gs-added (xy)
  "產生新增狀態 XY 的紀錄。"
  (concat "1 " xy " N... 000000 100644 100644 " (make-string 40 ?0) " " tf-gq-empty " want\0"))

(defun tf-gs-add-fake (&optional callback)
  "用未追蹤紀錄建立工作，支援自訂 CALLBACK。"
  (let ((action tf-gs-action))
    (setq tf-gs-action
          (lambda (phase)
            (or (and action (funcall action phase))
                (pcase phase
                  ('status (tf-gs-add-status "? want\0"))
                  ('recheck (tf-gs-add-status (tf-gs-added "A.")))))))
    (traceforge-git-submit-add tf-gq-source tf-gs-head
                               (list (make-traceforge-git-entry :path "want" :xy "??"))
                               (or callback #'tf-gs-reply))))

(ert-deftest tf-gs-add-before ()
  (tf-gs-fake
    (should-error (tf-gs-add) :type 'user-error)
    (should-not tf-gs-stages)
    (should-not traceforge-git-query--reservation))
  (dolist (head (list (cons (make-string 40 ?f) "main") (cons (getenv "TF_OID_fake") "other")))
    (tf-gs-fake
      (setq tf-gs-head head)
      (tf-gs-result (tf-gs-add-fake) 'failed)
      (should (equal tf-gs-stages '(status root))))))

(ert-deftest tf-gs-add-writing ()
  (dolist (revoke '(nil t))
    (tf-gs-fake
      (setq tf-gs-action
            (lambda (stage)
              (when (eq stage 'add)
                (traceforge-git-submit--timeout traceforge-git-submit--current)
                (when revoke
                  (setq tf-gq-token nil)
                  (run-hooks 'traceforge-trust-ui-session-hook))
                (should (eq 'add (traceforge-git-submit-phase traceforge-git-submit--current)))
                '(0 "done"))))
      (let ((result (tf-gs-result (tf-gs-add-fake) (if revoke 'unknown 'added))))
        (should (equal (plist-get result :output) "done"))
        (when revoke
          (should-not (memq 'recheck tf-gs-stages))
          (should-not (plist-member result :head))
          (should-not (plist-member result :rows)))))))

(ert-deftest tf-gs-add-outcome ()
  (dolist (case '(renamed modified missing changed failed recheck unchanged launch stopped limited))
    (tf-gs-fake
      (setq tf-gs-action
            (lambda (phase)
              (pcase phase
                ('add (pcase case
                        ('stopped 'hold)
                        ('launch (error "啟動失敗"))
                        ('failed '(1 "error"))
                        (_ (list 0 (make-string 65534 ?a) "xyz"))))
                ('recheck (pcase case
                            ('renamed
                             (tf-gs-add-status (concat "2 RM N... 100644 100644 100644 " tf-gq-empty " "
                                                      tf-gq-empty " R100 want\0old\0")))
                            ('modified (tf-gs-add-status (tf-gs-added "AM")))
                            ('limited (tf-gs-add-status (string-replace "100644" "120000" (tf-gs-added "A."))))
                            ('missing (tf-gs-add-status ""))
                            ('changed (tf-gs-add-status (tf-gs-added "A.") "else"))
                            ('unchanged (tf-gs-add-status "? want\0"))
                            ('recheck '(128 "")))))))
      (let ((job (tf-gs-add-fake)))
        (when (eq case 'stopped)
          (tf-gq-wait (lambda () (memq 'add tf-gs-stages)))
          (should-not (traceforge-git-submit-cancel job))
          (should (traceforge-git-submit-terminate job)))
        (let* ((expected (pcase case ((or 'renamed 'modified) 'added) ('unchanged 'failed) (_ 'unknown)))
               (result (tf-gs-result job expected)))
          (tf-gs-single-result result)
          (when (eq expected 'unknown) (should (string-search "暫存區" (plist-get result :reason))))
          (when (eq case 'modified)
            (should (plist-get result :truncated))
            (should (= (length (plist-get result :output)) 65536)))
          (should (equal tf-gs-stages '(recheck root add check inspect status root))))))))

(ert-deftest tf-gs-add-check ()
  (dolist (case '(wrong exit oversized late-lock timeout))
    (tf-gs-fake
      (let ((lock (expand-file-name ".git/index.lock" tf-gq-root)))
        (setq tf-gs-action
              (lambda (phase)
                (when (eq phase 'check)
                  (pcase case
                    ('wrong '(0 "[\"ok\",2]"))
                    ('exit '(1 "[\"ok\",1]"))
                    ('oversized (list 0 (make-string 65537 ?x)))
                    ('timeout 'hold)
                    ('late-lock (write-region "" nil lock nil 'silent) nil)))))
        (unwind-protect
            (let ((job (tf-gs-add-fake)))
              (when (eq case 'timeout)
                (tf-gq-wait (lambda () (memq 'check tf-gs-stages)))
                (traceforge-git-submit--timeout job))
              (let ((result (tf-gs-result job 'failed)))
                (when (eq case 'timeout) (should (string-search "逾時" (plist-get result :reason))))
                (when (eq case 'late-lock) (should (file-equal-p lock (plist-get result :lock))))
                (should-not (memq 'add tf-gs-stages))))
          (when (file-exists-p lock) (delete-file lock)))))))

(ert-deftest tf-gs-add-interrupt ()
  (dolist (phase '(status inspect check add recheck))
    (dolist (event '(cancel revoke))
      (tf-gs-fake
        (setq tf-gs-action (lambda (stage) (when (eq stage phase) 'hold)))
        (let ((job (tf-gs-add-fake)))
          (tf-gq-wait (lambda () (or tf-gs-results (memq phase tf-gs-stages))))
          (should (eq (traceforge-git-submit-phase job) phase))
          (cond
           ((and (eq event 'cancel) (not (memq phase '(add recheck))))
            (should (traceforge-git-submit-cancel job))
            (tf-gs-result job 'cancelled))
           (t
            (when (memq phase '(add recheck)) (should-not (traceforge-git-submit-cancel job)))
            (setq tf-gq-token nil)
            (run-hooks 'traceforge-trust-ui-session-hook)
            (when (eq phase 'add)
              (should (traceforge-git-submit-active-p job))
              (should (traceforge-git-submit-terminate job)))
            (let ((result (tf-gs-result job (if (memq phase '(add recheck)) 'unknown 'failed))))
              (should-not (plist-get result :head))
              (should (eq (car tf-gs-stages) phase))))))))))

(ert-deftest tf-gs-add-cleanup ()
  (tf-gs-fake
    (setq tf-gs-action (lambda (phase) (when (eq phase 'check) 'hold)))
    (let ((job (tf-gs-add-fake)))
      (tf-gq-wait (lambda () (memq 'check tf-gs-stages)))
      (traceforge-git-submit--shutdown)
      (traceforge-git-submit--timeout job)
      (should-not (traceforge-git-submit-active-p job))
      (should-not tf-gs-results)))
  (tf-gs-fake
    (let ((job (tf-gs-add-fake (lambda (result) (tf-gs-reply result) (error "回呼報錯")))))
      (tf-gs-result job 'added)
      (traceforge-git-submit--timeout job)
      (should (length= tf-gs-results 1)))))

(ert-deftest tf-gs-stale ()
  (dolist (head (list (cons (make-string 40 ?f) "main") (cons (getenv "TF_OID_fake") "other")))
    (tf-gs-fake
      (setq tf-gs-head head)
      (let ((result (tf-gs-result (tf-gs-start) 'failed)))
        (should (equal (plist-get result :head) (cons (getenv "TF_OID_fake") "main")))
        (should (equal tf-gs-stages '(status root)))))))

(ert-deftest tf-gs-abort ()
  (dolist (phase '(status inspect trial diagnose commit recheck))
    (dolist (event '(cancel revoke))
      (tf-gs-fake
        (setq tf-gs-action (lambda (stage)
                             (cond ((eq stage phase) 'hold)
                                   ((and (eq phase 'diagnose) (eq stage 'trial)) '(128 "")))))
        (let ((job (tf-gs-start)))
          (tf-gq-wait (lambda () (or tf-gs-results (memq phase tf-gs-stages))))
          (should (eq (traceforge-git-submit-phase job) phase))
          (cond
           ((eq event 'revoke)
            (setq tf-gq-token nil)
            (run-hooks 'traceforge-trust-ui-session-hook)
            (when (eq phase 'commit)
              (should (traceforge-git-submit-active-p job))
              (should (traceforge-git-submit-terminate job)))
            (let ((result (tf-gs-result job (pcase phase ('commit 'unknown) ('recheck 'committed) (_ 'failed)))))
              (should-not (plist-get result :head))
              (should (eq (car tf-gs-stages) phase))))
           ((memq phase '(commit recheck))
            (should-not (traceforge-git-submit-cancel job))
            (if (eq phase 'commit)
                (progn (should (traceforge-git-submit-terminate job)) (tf-gs-result job 'failed))
              (setq tf-gq-token nil)
              (run-hooks 'traceforge-trust-ui-session-hook)
              (tf-gs-result job 'committed)))
           (t (should (traceforge-git-submit-cancel job)) (tf-gs-result job 'cancelled))))))))

(ert-deftest tf-gs-shutdown ()
  (dolist (phase '(trial commit recheck))
    (let ((kill-emacs-hook nil))
      (tf-gs-fake
        (setq tf-gs-action (lambda (stage) (when (eq stage phase) 'hold)))
        (let* ((job (tf-gs-start)) (always (eq phase 'commit))
               (remove (symbol-function 'traceforge-git-files-remove))
               (calls 0) warnings)
          (tf-gq-wait (lambda () (or tf-gs-results (memq phase tf-gs-stages))))
          (let* ((owner (traceforge-git-send-owner job))
                 (files (traceforge-git-send-files job))
                 (dir (traceforge-git-files-directory files)))
            (when owner
              (should-not (kill-buffer owner))
              (should (buffer-live-p owner)))
            (when (eq phase 'recheck)
              (setq kill-emacs-hook (list #'traceforge-git-query--shutdown #'traceforge-git-submit--shutdown)))
            (unwind-protect
                (progn
                  (cl-letf (((symbol-function 'traceforge-git-files-remove)
                             (lambda (temp)
                               (cl-incf calls)
                               (when (and (not always) (> calls 1)) (funcall remove temp))))
                            ((symbol-function 'display-warning)
                             (lambda (_type message &rest _) (push message warnings))))
                    (run-hooks 'kill-emacs-hook))
                  (should (= calls (if always 4 2)))
                  (should-not traceforge-git-query--pending)
                  (if always
                      (progn (should (length= warnings 1)) (should (string-search dir (car warnings))))
                    (should-not warnings)
                    (should-not (file-exists-p dir)))
                  (should-not (buffer-live-p owner))
                  (should-not (traceforge-git-submit-active-p job))
                  (should (eq phase (car tf-gs-stages)))
                  (should-not tf-gs-results))
              (traceforge-git-query--shutdown)
              (funcall remove files))))))))

(ert-deftest tf-gs-silent-revoke ()
  (tf-gs-fake
    (setq tf-gs-action (lambda (stage) (when (eq stage 'trial) (setq tf-gq-token nil))))
    (should-not (plist-get (tf-gs-result (tf-gs-start) 'failed) :head))
    (should (eq (car tf-gs-stages) 'trial))))

(ert-deftest tf-gs-wait-cancel ()
  "根目錄查詢啟動途中取消，完成函式仍可立即取得預約。"
  (tf-gs-fake
    (let ((job (tf-gs-start (lambda (result)
                              (tf-gs-reply result)
                              (tf-gq-start)))))
      (setq tf-gs-action (lambda (phase)
                           (when (eq phase 'root)
                             (setq tf-gs-action nil)
                             (traceforge-git-submit-cancel job)
                             'hold)))
      (tf-gs-result job 'cancelled)
      (should (length= (tf-gq-result) 1)))))

(ert-deftest tf-gs-wait-revoke ()
  (tf-gs-fake
    (setq tf-gs-action (lambda (stage) (when (eq stage 'commit) 'hold)))
    (let ((job (tf-gs-start)))
      (tf-gq-wait (lambda () (or tf-gs-results (memq 'commit tf-gs-stages))))
      (should (traceforge-git-submit-terminate job))
      (should (traceforge-git-submit-active-p job))
      (setq tf-gq-token nil)
      (run-hooks 'traceforge-trust-ui-session-hook)
      (should tf-gs-results)
      (should (string-search "終止" (plist-get (tf-gs-result job 'unknown) :reason)))
      (should (eq (car tf-gs-stages) 'commit)))))

(ert-deftest tf-gs-revoked-success ()
  (tf-gs-fake
    (setq tf-gs-action (lambda (stage)
                         (when (eq stage 'commit)
                           (setq tf-gq-token nil)
                           (run-hooks 'traceforge-trust-ui-session-hook)
                           '(0 "ok"))))
    (let ((result (tf-gs-result (tf-gs-start) 'committed)))
      (should (eq (car tf-gs-stages) 'commit))
      (should-not (plist-get result :head))
      (should (plist-get result :reason)))))

(ert-deftest tf-gs-late-lock ()
  (tf-gs-fake
    (let ((lock (expand-file-name ".git/index.lock" tf-gq-root)))
      (unwind-protect
          (progn
            (setq tf-gs-action (lambda (stage)
                                 (when (eq stage 'trial) (write-region "lock" nil lock nil 'silent))
                                 nil))
            (should (file-equal-p lock (plist-get (tf-gs-result (tf-gs-start) 'failed) :lock)))
            (should-not (memq 'commit tf-gs-stages)))
        (when (file-exists-p lock) (delete-file lock))))))

(ert-deftest tf-gs-diagnosis ()
  (dolist (code '(1 128))
    (tf-gs-fake
      (setq tf-gs-action (lambda (stage)
                           (pcase stage ('trial (list code "")) ('diagnose '(0 "why")))))
      (let ((result (tf-gs-result (tf-gs-start) 'failed)))
        (if (= code 1)
            (should (string-search "沒有可提交" (plist-get result :reason)))
          (should (equal "why" (plist-get result :output))))
        (should (= (cl-count 'diagnose tf-gs-stages) (if (= code 1) 0 1)))
        (should-not (memq 'commit tf-gs-stages))))))

(ert-deftest tf-gs-recheck ()
  (dolist (code '(0 1))
    (tf-gs-fake
      (setq tf-gs-action (lambda (stage)
                           (pcase stage
                             ('commit (list code "ok"))
                             ('recheck '(128 "")))))
      (let ((result (tf-gs-result (tf-gs-start) (if (zerop code) 'committed 'unknown))))
        (should-not (plist-get result :head))
        (should (plist-get result :reason))
        (tf-gs-single-result result)
        (should (equal (plist-get result :output) "ok"))))))

(ert-deftest tf-gs-truncate ()
  (tf-gs-fake
    (setq tf-gs-action (lambda (stage)
                         (when (eq stage 'commit)
                           (list 1 (make-string 100 ?x) (tf-gs-bytes "甲") (make-string 65530 ?y)
                                 (tf-gs-bytes "中文")))))
    (let* ((result (tf-gs-result (tf-gs-start) 'failed)) (output (plist-get result :output)))
      (should (plist-get result :truncated))
      (should (equal output (concat (make-string 65530 ?y) "中文")))))
  (tf-gs-fake
    (setq tf-gs-action (lambda (stage)
                         (when (eq stage 'commit)
                           (list 0 (tf-gs-bytes "甲") (make-string 65535 ?z)))))
    (let ((result (tf-gs-result (tf-gs-start) 'committed)))
      (should (plist-get result :truncated))
      (should (equal (plist-get result :output) (concat "�" (make-string 65535 ?z)))))))

(ert-deftest tf-gs-launch ()
  (tf-gs-fake
    (let ((tf-gq-source tf-gq-lab)) (should-error (tf-gs-start) :type 'user-error))
    (should-not tf-gs-results)
    (should-not traceforge-git-query--reservation)
    (setq tf-gs-action (lambda (phase) (when (eq phase 'commit) (error "啟動失敗"))))
    (tf-gs-result (tf-gs-start) 'failed)
    (should (memq 'recheck tf-gs-stages))))

(ert-deftest tf-gs-limit ()
  (dolist (phase '(inspect trial))
    (tf-gs-fake
      (setq tf-gs-action (lambda (stage)
                           (when (eq stage phase)
                             (list 0 (make-string (if (eq phase 'inspect) 65537 4194305) ?x)))))
      (should (string-search "超過" (plist-get (tf-gs-result (tf-gs-start) 'failed) :reason)))
      (should-not (memq 'commit tf-gs-stages)))))

(ert-deftest tf-gs-reentrant ()
  (tf-gs-fake
    (let ((job (tf-gs-start (lambda (result)
                              (tf-gs-reply result)
                              (tf-gq-start)
                              (error "回呼報錯")))))
      (tf-gs-result job 'committed)
      (should (length= (tf-gq-result) 1))
      (should (length= tf-gs-results 1)))))

(ert-deftest tf-gs-mix-real ()
  "在真實儲存庫驗證新增、混合、兩種更名、掛鉤拒絕與空訊息。"
  (dolist (case '("mix-new" "mix-edit" "mix-rename" "mix-block" "mix-deny" "mix-empty"))
    (tf-gs-with case
      (pcase case
        ("mix-rename" (tf-gs-check "old" "want"))
        ((or "mix-edit" "mix-deny") (tf-gs-check "edit" "want"))
        (_ (tf-gs-check "want")))
      (when (equal case "mix-empty") (setq tf-gs-message " "))
      (let* ((job (tf-gs-start))
             (success (member case '("mix-new" "mix-edit" "mix-rename")))
             (result (progn (tf-gs-check "want")
                            (tf-gs-result job (if success 'committed 'failed))))
             (marks (plist-get result :marks)))
        (should (eq (not (equal case "mix-empty")) (plist-get result :staged)))
        (should (eq (not success) (equal tf-gs-head (plist-get result :head))))
        (pcase case
          ("mix-block"
           (should-not marks)
           (should (string-search "old" (plist-get result :reason)))
           (should (string-search "已加入暫存區" (plist-get result :reason))))
          ("mix-empty" (should-not marks))
          ("mix-deny"
           (should (string-search "rejected" (plist-get result :output)))
           (should (string-search "已加入暫存區" (plist-get result :reason)))
           (should (equal '("edit" "want") (mapcar #'traceforge-git-entry-path
                                                   (traceforge-git-marks-selected marks)))))
          (_ (should (= (traceforge-git-marks-count marks) (if (equal case "mix-edit") 2 1)))))))))

(defun tf-gs-mix (&optional callback)
  "用模擬狀態啟動純新增提交，允許覆寫階段與 CALLBACK。"
  (let ((action tf-gs-action))
    (setq tf-gs-rows (list (make-traceforge-git-entry :path "want" :xy "??")))
    (setq tf-gs-marks (traceforge-git-marks-create))
    (traceforge-git-marks-add tf-gs-marks (car tf-gs-rows) nil)
    (tf-gs-check "want")
    (setq tf-gs-action
          (lambda (phase)
            (or (and action (funcall action phase))
                (pcase phase
                  ('status (tf-gs-add-status "? want\0"))
                  ('recheck (tf-gs-add-status (if (memq 'commit tf-gs-stages) "" (tf-gs-added "A."))))
                  ('trial (list 0 (tf-gs-bytes "A  want\0")))))))
    (tf-gs-start callback)))

(ert-deftest tf-gs-mix-sequence ()
  "兩段共用預約，舊預查輸出與結束、舊重查結果不可套到下一輪。"
  (tf-gs-fake
    (let ((query (symbol-function 'traceforge-git-query-status))
          reservation first-rows first-end first-bytes)
      (cl-letf (((symbol-function 'traceforge-git-query-status)
                 (lambda (source callback id)
                   (should id)
                   (if reservation (should (eq reservation id)) (setq reservation id))
                   (when (memq 'add tf-gs-stages)
                     (if first-rows (funcall first-rows nil "過期查詢") (setq first-rows callback)))
                   (funcall query source callback id)))
                ((symbol-function 'traceforge-run-console-start)
                 (lambda (request callback)
                   (when (eq (traceforge-git-submit-phase traceforge-git-submit--current) 'inspect)
                     (if first-end
                         (progn
                           (funcall first-bytes (tf-gs-bytes "過期輸出"))
                           (funcall first-end 1 "過期預查")
                           (should-error (funcall query tf-gq-source #'tf-gq-reply) :type 'user-error))
                       (setq first-end callback first-bytes (plist-get request :consume))))
                   (tf-gs-simulate request callback))))
        (setq tf-gs-action (lambda (phase)
                             (pcase phase ('add (list 0 (make-string 65537 ?a)))
                                    ('commit (list 0 (tf-gs-bytes "完成"))))))
        (let ((result (tf-gs-result (tf-gs-mix) 'committed)))
          (should (plist-get result :staged))
          (should (equal "完成" (plist-get result :output)))
          (should-not (plist-get result :truncated))
          (should (equal (reverse tf-gs-stages)
                         '(root status inspect check add root recheck inspect trial commit root recheck))))))))

(ert-deftest tf-gs-mix-cancel-next ()
  "重查不能中斷，只能取消加入後尚未開始的提交。"
  (dolist (case '(cancel revoke failed unknown blocked final))
    (tf-gs-fake
      (let (accepted duplicate)
        (setq tf-gs-action
              (lambda (phase)
                (when (and (eq phase 'recheck)
                           (if (eq case 'final) (memq 'commit tf-gs-stages) (not (memq 'commit tf-gs-stages))))
                  (setq accepted (traceforge-git-submit-cancel traceforge-git-submit--current)
                        duplicate (traceforge-git-submit-cancel traceforge-git-submit--current))
                  (pcase case
                    ('failed (tf-gs-add-status "? want\0"))
                    ('unknown '(1))
                    ('blocked (tf-gs-add-status (concat (tf-gs-added "A.") "? WANT\0")))
                    ('revoke 'hold)))))
        (let ((job (tf-gs-mix)))
          (when (eq case 'revoke)
            (tf-gq-wait (lambda () (memq 'recheck tf-gs-stages)))
            (setq tf-gq-token nil)
            (run-hooks 'traceforge-trust-ui-session-hook))
          (let ((result (tf-gs-result job (pcase case ('cancel 'cancelled) ('final 'committed)
                                             ((or 'unknown 'revoke) 'unknown) (_ 'failed)))))
            (should (eq accepted (not (eq case 'final))))
            (should (eq accepted duplicate))
            (unless (eq case 'final)
              (should (= 1 (cl-count 'inspect tf-gs-stages)))
              (should-not (memq 'trial tf-gs-stages))
              (should-not (memq 'commit tf-gs-stages)))
            (when (memq case '(unknown revoke))
              (should (eq 'add (plist-get result :unknown-source)))
              (should-not (plist-member result :marks))
              (should-not (plist-member result :head)))
            (when (eq case 'cancel)
              (should (plist-get result :staged))
              (should (equal tf-gs-head (plist-get result :head)))
              (setq tf-gs-marks (plist-get result :marks))
              (should (equal (plist-get result :rows) (traceforge-git-marks-selected tf-gs-marks)))
              (setq tf-gs-stages nil tf-gs-results nil
                    tf-gs-action (lambda (phase)
                                   (pcase phase
                                     ('status (tf-gs-add-status (tf-gs-added "A.")))
                                     ('trial (list 0 (tf-gs-bytes "A  want\0")))
                                     ('recheck (tf-gs-add-status "")))))
              (tf-gs-result (tf-gs-start) 'committed)
              (should-not (memq 'add tf-gs-stages)))))))))

(ert-deftest tf-gs-mix-cut ()
  "加入後取消、撤權、出現鎖或試跑範圍不符，不得正式提交。"
  (dolist (case '(cancel revoke lock trial))
    (tf-gs-fake
      (let ((lock (expand-file-name ".git/index.lock" tf-gq-root)))
        (unwind-protect
            (progn
              (setq tf-gs-action
                    (lambda (phase)
                      (cond
                       ((and (eq phase 'inspect) (memq 'add tf-gs-stages))
                        (pcase case
                          ('lock (with-temp-file lock (insert "外部")) nil)
                          ((or 'cancel 'revoke) 'hold)))
                       ((eq phase 'trial) (list 0 (tf-gs-bytes "A  other\0"))))))
              (let ((job (tf-gs-mix)))
                (when (memq case '(cancel revoke))
                  (tf-gq-wait (lambda () (or tf-gs-results (= 2 (cl-count 'inspect tf-gs-stages)))))
                  (if (eq case 'cancel) (should (traceforge-git-submit-cancel job))
                    (setq tf-gq-token nil)
                    (run-hooks 'traceforge-trust-ui-session-hook)))
                (let ((result (tf-gs-result job (if (eq case 'cancel) 'cancelled 'failed))))
                  (when (eq case 'cancel) (should (string-search "已取消提交" (plist-get result :reason))))
                  (should (plist-get result :staged))
                  (should (string-search "已加入暫存區" (plist-get result :reason)))
                  (should-not (memq 'commit tf-gs-stages))
                  (if (eq case 'revoke)
                      (progn (should-not (plist-get result :marks)) (should-not (plist-get result :rows)))
                    (should (= 1 (traceforge-git-marks-count (plist-get result :marks)))))
                  (when (eq case 'lock)
                    (should-not (memq 'trial tf-gs-stages))
                    (should (file-equal-p lock (plist-get result :lock)))))))
          (when (and (eq case 'lock) (file-exists-p lock)) (delete-file lock)))))))

(ert-deftest tf-gs-mix-prepare ()
  "第二次預查還沒啟動就報錯，不可沿用加入成功的結果。"
  (tf-gs-fake
    (let ((prepare (symbol-function 'traceforge-run-console-prepare)))
      (cl-letf (((symbol-function 'traceforge-run-console-prepare)
                 (lambda (config source)
                   (if (memq 'recheck tf-gs-stages) (error "準備失敗")
                     (funcall prepare config source)))))
        (let ((result (tf-gs-result (tf-gs-mix) 'failed)))
          (should (plist-get result :staged))
          (should (string-search "準備失敗" (plist-get result :reason)))
          (should (= 1 (traceforge-git-marks-count (plist-get result :marks))))
          (should (= 1 (cl-count 'inspect tf-gs-stages)))
          (should-not (memq 'commit tf-gs-stages)))))))

(ert-deftest tf-gs-mix-unknown ()
  "加入結果不明、加入後換分支或提交結果不明都須標示來源。"
  (dolist (case '(add branch commit))
    (tf-gs-fake
      (setq tf-gs-action
            (lambda (phase)
              (pcase phase
                ('recheck
                 (cond ((memq 'commit tf-gs-stages) (list 1))
                       ((eq case 'branch) (tf-gs-add-status (tf-gs-added "A.") "new"))))
                ('add (when (eq case 'add) (list 1)))
                ('commit (list 1)))))
      (let ((result (tf-gs-result (tf-gs-mix) 'unknown)))
        (should (eq (plist-get result :unknown-source) (if (eq case 'commit) 'commit 'add)))
        (should (eq (plist-get result :staged) (eq case 'commit)))
        (should (eq (not (memq 'trial tf-gs-stages)) (not (eq case 'commit))))))))

(ert-deftest tf-gs-mix-before ()
  "第一次寫入未開始或未確認成功時絕不進入提交試跑。"
  (dolist (case '(cancel terminate revoke failed stale))
    (tf-gs-fake
      (setq tf-gs-action
            (lambda (phase)
              (pcase phase
                ('status (when (eq case 'stale) (tf-gs-add-status "? other\0")))
                ('check (when (eq case 'cancel) 'hold))
                ('add (pcase case ('terminate 'hold)
                             ('revoke (setq tf-gq-token nil) (run-hooks 'traceforge-trust-ui-session-hook) '(0))
                             ('failed '(1))))
                ('recheck (when (eq case 'failed) (tf-gs-add-status "? want\0"))))))
      (let ((job (tf-gs-mix)))
        (when (memq case '(cancel terminate))
          (tf-gq-wait (lambda () (or tf-gs-results (memq (if (eq case 'cancel) 'check 'add) tf-gs-stages))))
          (should (if (eq case 'cancel) (traceforge-git-submit-cancel job)
                    (traceforge-git-submit-terminate job))))
        (let ((result (tf-gs-result job (pcase case ('cancel 'cancelled)
                                          ((or 'terminate 'revoke) 'unknown) (_ 'failed)))))
          (when (eq case 'cancel) (should (string-search "已取消提交" (plist-get result :reason))))
          (should-not (plist-get result :staged))
          (should-not (plist-get result :marks))
          (should-not (memq 'trial tf-gs-stages))
          (should-not (memq 'commit tf-gs-stages))
          (when (eq case 'stale) (should-not (memq 'inspect tf-gs-stages)))
          (when (eq case 'revoke) (should-not (memq 'recheck tf-gs-stages))))))))

(ert-deftest tf-gs-mix-encode ()
  "接續時只核對一次路徑，取消不編碼，編碼失敗仍保留新勾選。"
  (require 'traceforge-git-content)
  (dolist (case '(success cancel fail))
    (tf-gs-fake
      (let ((paths (symbol-function 'traceforge-git-content--paths))
            (refresh (symbol-function 'traceforge-git-content--refresh))
            (encode (symbol-function 'traceforge-git-content-encode))
            (checks 0) (scans 0) (encodes 0))
        (when (eq case 'cancel)
          (setq tf-gs-action (lambda (phase)
                               (when (eq phase 'recheck)
                                 (traceforge-git-submit-cancel traceforge-git-submit--current))
                               nil)))
        (cl-letf (((symbol-function 'traceforge-git-content--paths)
                   (lambda (&rest args)
                     (when (memq 'add tf-gs-stages) (cl-incf checks))
                     (apply paths args)))
                  ((symbol-function 'traceforge-git-content--refresh)
                   (lambda (&rest args)
                     (when (memq 'add tf-gs-stages) (cl-incf scans))
                     (apply refresh args)))
                  ((symbol-function 'traceforge-git-content-encode)
                   (lambda (&rest args)
                     (cl-incf encodes)
                     (if (eq case 'fail) (error "模擬編碼失敗") (apply encode args)))))
          (let ((result (tf-gs-result (tf-gs-mix) (pcase case ('cancel 'cancelled) ('fail 'failed) (_ 'committed)))))
            (should (= checks 1))
            (should (zerop scans))
            (should (= encodes (if (eq case 'cancel) 0 1)))
            (when (eq case 'fail)
              (should (string-search "模擬編碼失敗" (plist-get result :reason)))
              (should (plist-get result :staged))
              (should (equal '("want") (mapcar #'traceforge-git-entry-path
                                               (traceforge-git-marks-selected (plist-get result :marks)))))
              (should (= 1 (cl-count 'inspect tf-gs-stages)))
              (should-not (memq 'commit tf-gs-stages)))))))))
