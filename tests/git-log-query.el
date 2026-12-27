;;; code-mereology-leaf: lisp/sd-leaf-git-query.md -*- lexical-binding: t; -*-
;; 由 git-query.ps1 在既有測試之後載入。

(defun tf-gql-start (&optional oid skip)
  "從 OID 略過 SKIP 筆開始查詢。"
  (traceforge-git-query-log tf-gq-source #'tf-gq-reply oid skip))

(defun tf-gql-get (&optional oid skip failure)
  "取回 OID 略過 SKIP 筆的歷史或核對 FAILURE。"
  (setq tf-gq-replies nil)
  (let ((job (tf-gql-start oid skip)))
    (should (traceforge-git-query-active-p job))
    (prog1 (tf-gq-result failure)
      (should-not (traceforge-git-query-busy-p))
      (should-not (traceforge-git-query-head job)))))

(ert-deftest tf-gq-log-pages ()
  (tf-gq-with "history"
    (let* ((page (tf-gql-get))
           (start (traceforge-git-page-start page))
           (rows (traceforge-git-page-rows page))
           (head (expand-file-name ".git/HEAD" tf-gq-root)))
      (should (equal start (getenv "TF_OID_history")))
      (should (length= rows 100))
      (should (equal start (traceforge-git-revision-oid (car rows))))
      (should (equal (traceforge-git-revision-subject (car rows)) "變更 101 😀 %b"))
      (should (equal (traceforge-git-revision-author (car rows)) "TraceForge"))
      (should (integerp (traceforge-git-revision-time (car rows))))
      (should (equal (traceforge-git-revision-parents (car rows)) (list (getenv "TF_OID_hundred"))))
      (should (equal (traceforge-git-revision-subject (car (last rows))) "變更 2 😀 %b"))
      (should (equal (traceforge-git-page-next page) (getenv "TF_OID_root")))
      ;; 在隔離的試驗專案模擬兩頁之間切換分支，結束後還原。
      (let ((coding-system-for-write 'utf-8-unix))
        (unwind-protect
            (progn
              (with-temp-file head (insert "ref: refs/heads/merged\n"))
              (should (equal (traceforge-git-page-start (tf-gql-get)) (getenv "TF_OID_merged")))
              (let* ((tail (tf-gql-get start 100)) (root (car (traceforge-git-page-rows tail))))
                (should (equal (traceforge-git-page-start tail) start))
                (should (length= (traceforge-git-page-rows tail) 1))
                (should (equal (traceforge-git-revision-oid root) (traceforge-git-page-next page)))
                (should-not (traceforge-git-revision-parents root))
                (should (equal (traceforge-git-revision-subject root) ""))
                (should-not (traceforge-git-page-next tail))))
          (with-temp-file head (insert "ref: refs/heads/main\n")))))))

(ert-deftest tf-gq-log-full-page ()
  (tf-gq-with "history"
    (let ((page (tf-gql-get (getenv "TF_OID_hundred") 0)))
      (should (length= (traceforge-git-page-rows page) 100))
      (should-not (traceforge-git-page-next page)))
    (let ((last (tf-gql-get (getenv "TF_OID_hundred") 100)))
      (should-not (traceforge-git-page-rows last))
      (should-not (traceforge-git-page-next last)))))

(ert-deftest tf-gq-log-merge ()
  (tf-gq-with "history"
    (let* ((oid (getenv "TF_OID_merged"))
           (row (car (traceforge-git-page-rows (tf-gql-get oid)))))
      (should (equal oid (traceforge-git-revision-oid row)))
      (should (length= (traceforge-git-revision-parents row) 2))
      (should (equal (car (traceforge-git-revision-parents row)) (getenv "TF_OID_history"))))))

(ert-deftest tf-gq-log-worktrees ()
  (dolist (folder '("linked" "topic" "refs"))
    (tf-gq-with folder
      (let* ((before (and (equal folder "refs") (tf-gq-index)))
             (page (tf-gql-get)))
        (should (equal (getenv (concat "TF_OID_" folder)) (traceforge-git-page-start page)))
        (when before (should (equal before (tf-gq-index))))))))

(ert-deftest tf-gq-log-empty-head ()
  (dolist (folder '("orphan" "unborn" "initial"))
    (tf-gq-with folder
      (tf-gql-get nil nil "目前 HEAD 沒有可讀取的提交"))))

(ert-deftest tf-gq-log-latin ()
  (tf-gq-with "latin"
    (should (equal "café" (traceforge-git-revision-subject (car (traceforge-git-page-rows (tf-gql-get))))))))

(ert-deftest tf-gq-log-noncommit ()
  (tf-gq-with tf-gq-main
    (tf-gql-get tf-gq-empty nil "Git")
    (tf-gql-get (make-string 40 ?b) nil "Git")))

(ert-deftest tf-gq-log-arguments ()
  (tf-gq-with "refs"
    (let ((prepare (symbol-function 'traceforge-run-console-prepare)) stages)
      (cl-letf (((symbol-function 'traceforge-run-console-prepare)
                 (lambda (config source)
                   (push (plist-get config :arguments) stages)
                   (funcall prepare config source))))
        (tf-gql-get)
        (should (length= stages 3))
        (should (equal (member "rev-parse" (cadr stages))
                       '("rev-parse" "--verify" "--quiet" "HEAD^{commit}")))
        (let ((args (car stages)))
          (dolist (flag '("--no-optional-locks" "--no-lazy-fetch" "--no-replace-objects"
                          "log" "--no-use-mailmap" "--no-decorate" "--no-color" "--no-show-signature"
                          "--no-notes" "--no-patch" "--encoding=UTF-8" "-z" "--max-count=101" "--skip=0"
                          "--format=%H%x00%P%x00%an%x00%at%x00%s"))
            (should (member flag args)))
          (should (equal (last args 2) (list (getenv "TF_OID_refs") "--"))))))))

(ert-deftest tf-gq-log-invalid-request ()
  (tf-gq-with "refs"
    (dolist (pair (list '(nil 0) '(nil 1) '("HEAD" 1) '("--all" 0) '("main" nil)
                        (list (make-string 40 ?0) nil) (list (make-string 40 ?A) nil)
                        (list tf-gq-empty -1) (list tf-gq-empty 0.5) (list tf-gq-empty "1")))
      (let ((err (should-error (apply #'tf-gql-start pair) :type 'user-error)))
        (should (string-search "Git" (error-message-string err))))
      (should-not (traceforge-git-query-busy-p)))))

(defun tf-gql-wire (oid parents author stamp subject)
  "組成 OID、PARENTS、AUTHOR、STAMP、SUBJECT 的原始記錄。"
  (encode-coding-string (concat oid "\0" parents "\0" author "\0" stamp "\0" subject "\0") 'utf-8-unix))

(defun tf-gql-replay (payload &optional failure code)
  "以 PAYLOAD 和 CODE 取代列舉結果，必要時驗證 FAILURE。"
  (cl-letf (((symbol-function 'traceforge-run-console-start) (tf-gq-fake (list payload) (or code 0))))
    (tf-gql-get tf-gq-empty 0 failure)))

(ert-deftest tf-gq-log-display ()
  (tf-gq-with "refs"
    (let* ((bad (unibyte-string 255))
           (wire (concat (tf-gql-wire tf-gq-empty "" "甲\t\u202e乙" "?" "主\n旨\u2066")
                         (tf-gql-wire (make-string 40 ?e) "" "" "" "")
                         (encode-coding-string (make-string 40 ?c) 'us-ascii)
                         "\0\0" bad "\0-2\0" bad "\0"))
           (rows (traceforge-git-page-rows (tf-gql-replay wire))))
      (should (equal (mapcar #'traceforge-git-revision-author rows) '("甲��乙" "" "�")))
      (should (equal (mapcar #'traceforge-git-revision-time rows) '(nil nil -2)))
      (should (equal (mapcar #'traceforge-git-revision-subject rows) '("主�旨�" "" "�"))))))

(ert-deftest tf-gq-log-malformed ()
  (tf-gq-with "refs"
    (let ((row (tf-gql-wire tf-gq-empty "" "" "1" "")))
      (dolist (data (list "" (substring row 0 -1) (concat row "\0") (concat row "bad\0")
                          (tf-gql-wire "xxx" "" "" "1" "")
                          (tf-gql-wire (make-string 40 ?e) "" "" "1" "")
                          (tf-gql-wire tf-gq-empty (make-string 64 ?e) "" "1" "")
                          (tf-gql-wire tf-gq-empty (make-string 40 ?0) "" "1" "")
                          (tf-gql-wire tf-gq-empty (concat tf-gq-empty "  " tf-gq-empty) "" "1" "")
                          (apply #'concat (make-list 102 row))))
        (tf-gql-replay data "Git"))
      (tf-gql-replay row "Git" 128))))

(ert-deftest tf-gq-log-size ()
  (tf-gq-with "refs"
    (let* ((limit (* 4 tf-gq-limit))
           (payload (tf-gql-wire tf-gq-empty "" "" "0" (make-string (- limit 46) ?x))))
      (should (length= payload limit))
      (let ((rows (traceforge-git-page-rows (tf-gql-replay payload))))
        (should (length= rows 1))
        (should (equal (traceforge-git-revision-subject (car rows)) (concat (make-string 1000 ?x) "…"))))
      (tf-gql-replay (concat payload "\0") "4 MiB"))))

(ert-deftest tf-gq-log-reentry ()
  (tf-gqb-reentry #'tf-gql-start))

(ert-deftest tf-gq-log-text-boundary ()
  (dolist (subject (list (make-string 1000 ?好) (make-string 1001 ?😀)))
    (tf-gq-with "refs"
      (let* ((data (tf-gql-wire tf-gq-empty "" subject "1" subject))
             (row (car (traceforge-git-page-rows (tf-gql-replay data))))
             (expected (if (> (length subject) 1000) (concat (substring subject 0 1000) "…") subject)))
        (should (equal (traceforge-git-revision-author row) expected))
        (should (equal (traceforge-git-revision-subject row) expected))))))

(ert-deftest tf-gq-log-head-failure ()
  (pcase-dolist (`(,code ,bytes ,reason)
                 '((1 "" "目前 HEAD 沒有可讀取的提交") (1 "bad" "Git") (128 "" "Git")
                   (0 "bad\n" "Git") (0 "1234567890123456789012345678901234567890" "Git")))
    (tf-gq-with "refs"
      (let (started)
        (cl-letf (((symbol-function 'traceforge-run-console-start)
                   (lambda (request callback)
                     (let ((line (plist-get request :line)))
                       (cond
                        ((string-search "--show-toplevel" line) (funcall (tf-gq-fake nil 0) request callback))
                        ((string-search "HEAD" line)
                         (funcall (tf-gq-fake (list bytes) code)
                                  (plist-put (copy-sequence request) :line "") callback))
                        (t (setq started t) (error "不應繼續查詢")))))))
          (tf-gql-get nil nil reason)
          (should-not started))))))

(ert-deftest tf-gq-log-busy ()
  (tf-gq-with "refs"
    (let ((reservation (traceforge-git-query-reserve)))
      (unwind-protect
          (should-error (tf-gql-start) :type 'user-error)
        (should (traceforge-git-query-release reservation))))
    (let ((job (tf-gq-start)))
      (unwind-protect
          (progn
            (should-error (tf-gql-start tf-gq-empty) :type 'user-error)
            (should (traceforge-git-query-active-p job)))
        (traceforge-git-query-cancel job)))
    (let ((log (tf-gql-start)))
      (should (equal (mapcar #'traceforge-git-entry-path (tf-gq-get)) '("file")))
      (should-not (traceforge-git-query-active-p log)))))

(ert-deftest tf-gq-log-stop ()
  (dolist (mode '(cancel revoke timeout))
    (tf-gq-with "refs"
      (let ((job (tf-gql-start)))
        (pcase mode
          ('cancel (should (traceforge-git-query-cancel job)))
          ('revoke (setq tf-gq-token nil) (run-hooks 'traceforge-trust-ui-session-hook))
          ('timeout (traceforge-git-query--timeout job) (tf-gq-result "逾時")))
        (unless (eq mode 'timeout) (should-not tf-gq-replies))
        (should-not (traceforge-git-query-busy-p))))))

(ert-deftest tf-gq-log-parent-limit ()
  (tf-gq-with "refs"
    (let* ((ids (mapconcat #'identity (make-list 2048 tf-gq-empty) " "))
           (many (tf-gql-wire tf-gq-empty ids "" "0" ""))
           (one (tf-gql-wire tf-gq-empty tf-gq-empty "" "0" ""))
           (zero (tf-gql-wire tf-gq-empty "" "" "0" ""))
           (reason "Git 歷史單頁父版本超過 2,048 個"))
      (should (length= (traceforge-git-revision-parents (car (traceforge-git-page-rows (tf-gql-replay many)))) 2048))
      (tf-gql-replay (tf-gql-wire tf-gq-empty (concat ids " " tf-gq-empty) "" "0" "") reason)
      (tf-gql-replay (concat many one) reason)
      (tf-gql-replay (concat many (apply #'concat (make-list 99 zero)) one) reason))))

(ert-deftest tf-gq-log-controls ()
  (tf-gq-with "refs"
    (let* ((data (concat tf-gq-empty "\0\0" (make-string 1000 ?\t) "\0" "0\0"
                         (encode-coding-string "甲\u202e\n" 'utf-8-unix)
                         (unibyte-string 255 254) "b\0"))
           (row (car (traceforge-git-page-rows (tf-gql-replay data)))))
      (should (equal (traceforge-git-revision-author row) (make-string 1000 ?�)))
      (should (equal (traceforge-git-revision-subject row) "甲����b")))))

(ert-deftest tf-gq-log-skip-limit ()
  (tf-gq-with "refs"
    (let ((tip (getenv "TF_OID_refs")))
      (should-error (tf-gql-start tip 2147483648) :type 'user-error)
      (should-not (traceforge-git-query-busy-p))
      (should-not (traceforge-git-page-rows (tf-gql-get tip 2147483647))))))

(ert-deftest tf-gq-log-c1 ()
  (tf-gq-with "refs"
    (dolist (ch '(#x80 #x85 #x9b #x9f))
      (let* ((wire (tf-gql-wire tf-gq-empty "" (string ch) "0" (concat "é" (string ch) "\u00a0")))
             (row (car (traceforge-git-page-rows (tf-gql-replay wire)))))
        (should (equal (traceforge-git-revision-author row) "�"))
        (should (equal (traceforge-git-revision-subject row) "é�\u00a0"))))))
