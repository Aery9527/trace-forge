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
    (unless (eq outcome 'committed) (should (stringp (plist-get result :reason))))
    (should (eq (not (plist-member result :head)) (not (plist-member result :rows))))
    result))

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
