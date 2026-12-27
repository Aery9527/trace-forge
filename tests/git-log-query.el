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

(defun tf-gqf-start (path &optional oid skip)
  "查詢 PATH 在 OID 略過 SKIP 筆後的歷史。"
  (traceforge-git-query-log tf-gq-source #'tf-gq-reply oid skip path))

(defun tf-gqf-get (path &optional oid skip failure)
  "取得 PATH 在 OID 略過 SKIP 筆後的歷史，必要時核對 FAILURE。"
  (setq tf-gq-replies nil)
  (tf-gqf-start path oid skip)
  (prog1 (tf-gq-result failure) (should-not (traceforge-git-query-busy-p))))

(ert-deftest tf-gq-file-pages ()
  (tf-gq-with "file-history"
    (let ((tip (getenv "TF_OID_fileTip")) expected)
      (cl-loop for skip from 0 to 900 by 100
               for page = (if (zerop skip) (tf-gqf-get "live") (tf-gqf-get "live" tip skip))
               for rows = (traceforge-git-page-rows page) do
               (should (equal tip (traceforge-git-page-start page)))
               (should (length= rows 100))
               (if expected (should (equal expected (traceforge-git-revision-oid (car rows))))
                 (should-not (equal tip (traceforge-git-revision-oid (car rows)))))
               (cl-loop for row in rows for i downfrom (- 1001 skip) do
                        (should (equal (number-to-string i) (traceforge-git-revision-subject row)))
                        (should (equal (cond ((>= i 951) "live") ((>= i 10) "before") (t "early"))
                                       (traceforge-git-revision-path row))))
               (setq expected (traceforge-git-page-next page))
               (should (eq (null expected) (= skip 900)))
               (should (eq (traceforge-git-page-truncated page) (= skip 900)))))))

(ert-deftest tf-gq-file-limits ()
  (tf-gq-with "file-history"
    (pcase-dolist (`(,id ,path ,skip ,count ,more)
                   '(("step100" "before" 0 100 nil)
                     ("step101" "before" 0 100 t)
                     ("step101" "before" 100 1 nil)
                     ("step1000" "live" 900 100 nil)))
      (let* ((page (tf-gqf-get path (getenv (concat "TF_OID_" id)) skip))
             (rows (traceforge-git-page-rows page)))
        (should (length= rows count))
        (should (eq (not (null (traceforge-git-page-next page))) more))
        (should-not (traceforge-git-page-truncated page))
        (unless more (should (equal "1" (traceforge-git-revision-subject (car (last rows))))))))))

(ert-deftest tf-gq-file-literal ()
  (tf-gq-with "file-names"
    (let* ((name "--名 [x] 😀.txt") (path (copy-sequence name))
           (prepare (symbol-function 'traceforge-run-console-prepare)) args)
      (cl-letf (((symbol-function 'traceforge-run-console-prepare)
                 (lambda (config source)
                   (setq args (plist-get config :arguments))
                   (funcall prepare config source))))
        (tf-gqf-start path)
        (aset path 0 ?a)
        (let* ((page (tf-gq-result)) (rows (traceforge-git-page-rows page)))
          (should (equal (mapcar #'traceforge-git-revision-subject rows) '("selected")))
          (should (equal name (traceforge-git-revision-path (car rows))))
          (should (equal (last args 3) (list (traceforge-git-page-start page) "--" name)))
          (dolist (flag '("--literal-pathspecs" "--follow" "--name-status" "--no-ext-diff"
                          "--no-textconv" "--find-renames=50%" "-l1000" "--max-count=101"
                          "diff.orderFile=NUL" "diff.renameLimit=1000"))
            (should (member flag args)))
          (should-not (member "--skip=0" args)))))))

(ert-deftest tf-gq-file-empty ()
  (tf-gq-with "file-names"
    (let ((page (tf-gqf-get "untracked")))
      (should (traceforge-git-page-start page))
      (should-not (traceforge-git-page-rows page))
      (should-not (traceforge-git-page-next page))
      (should-not (traceforge-git-page-truncated page))))
  (tf-gq-with "unborn"
    (tf-gqf-get "file" nil nil "目前 HEAD 沒有可讀取的提交")))

(ert-deftest tf-gq-file-changes ()
  (tf-gq-with "changes"
    (dolist (pair '(("新 名" "old") ("delete" "delete")))
      (let ((rows (traceforge-git-page-rows (tf-gqf-get (car pair)))))
        (should (equal (mapcar #'traceforge-git-revision-path rows) pair))
        (should (equal (mapcar #'traceforge-git-revision-oid rows)
                       (list (getenv "TF_OID_changes") (getenv "TF_OID_initialFiles"))))))
    (let* ((merge (getenv "TF_OID_mergeFiles"))
           (page (tf-gqf-get "add" merge)))
      (should (equal merge (traceforge-git-page-start page)))
      (should (equal (mapcar #'traceforge-git-revision-path (traceforge-git-page-rows page)) '("add"))))))

(ert-deftest tf-gq-file-shallow ()
  (tf-gq-with "edge"
    (let ((rows (traceforge-git-page-rows (tf-gqf-get "end"))))
      (should (equal (mapcar #'traceforge-git-revision-path rows) '("end")))
      (should (equal (getenv "TF_OID_edge") (traceforge-git-revision-oid (car rows))))
      (should (length= (traceforge-git-revision-oid (car rows)) 64)))))

(ert-deftest tf-gq-file-reject ()
  (tf-gq-with "file-names"
    (dolist (name '("" 2 "folder" "folder/" "/etc" "../secret" ".GIT/config" "NUL.txt"
                    ":(top)file" "a:b" "a\\b" "a//b" "a?b" "a\0b" "a."))
      (should-error (tf-gqf-start name) :type 'user-error))
    (dolist (skip '(-1 1 200.5 901 1000))
      (should-error (tf-gqf-start "file" tf-gq-empty skip) :type 'user-error))
    (should-not (traceforge-git-query-busy-p))))

(ert-deftest tf-gq-file-stop ()
  (dolist (mode '(cancel revoke))
    (tf-gq-with "file-names"
      (let ((job (tf-gqf-start "folder/file")))
        (should-error (tf-gqf-start "other") :type 'user-error)
        (should (traceforge-git-query-active-p job))
        (if (eq mode 'cancel) (should (traceforge-git-query-cancel job))
          (setq tf-gq-token nil)
          (run-hooks 'traceforge-trust-ui-session-hook))
        (should-not tf-gq-replies)
        (should-not (traceforge-git-query-busy-p))))))

(ert-deftest tf-gq-file-status ()
  (tf-gq-with "refs"
    (let* ((id tf-gq-empty) (row (tf-gql-wire id "" "" "0" ""))
           (merge (tf-gql-wire id (concat id " " id) "" "1" "")))
      (dolist (suffix '("" "\nM\0" "\nX\0a\0" "\nR100\0old\0" "\nC101\0old\0new\0"
                        "\nA\0file" "\nM\0a\0M\0b\0"))
        (cl-letf (((symbol-function 'traceforge-run-console-start)
                   (tf-gq-fake (list (concat row suffix)) 0)))
          (tf-gqf-get "file" id 0 "Git")))
      (cl-letf (((symbol-function 'traceforge-run-console-start)
                 (tf-gq-fake (list (concat merge row "\nC100\0old\0new\0" row "\nD\0NUL\0")) 0)))
        (should (equal (mapcar #'traceforge-git-revision-path
                               (traceforge-git-page-rows (tf-gqf-get "file" id 0)))
                       '(nil "new" nil))))
      (should-not (traceforge-git-revision-path (car (traceforge-git-page-rows (tf-gql-replay row))))))))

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

(defun tf-gqd-start (oid)
  "啟動 OID 的詳情查詢。"
  (traceforge-git-query-details tf-gq-source oid #'tf-gq-reply))

(defun tf-gqd-get (oid &optional failure)
  "等待 OID 的唯一結果，必要時核對 FAILURE。"
  (setq tf-gq-replies nil)
  (let ((job (tf-gqd-start oid)))
    (prog1 (tf-gq-result failure)
      (should-not (traceforge-git-query-active-p job))
      (should-not (traceforge-git-query-busy-p)))))

(ert-deftest tf-gq-details-identities ()
  (tf-gq-with "details"
    (let* ((oid (getenv "TF_OID_details")) (data (tf-gqd-get oid)))
      (should (equal oid (traceforge-git-details-oid data)))
      (should-not (traceforge-git-details-parents data))
      (should (equal (traceforge-git-details-author data) "作者"))
      (should (equal (traceforge-git-details-email data) "author@example.invalid"))
      (should (equal (traceforge-git-details-time data) 1700000000))
      (should (equal (traceforge-git-details-committer data) "TraceForge"))
      (should (equal (traceforge-git-details-committer-email data) "test@example.invalid"))
      (should (integerp (traceforge-git-details-commit-time data)))
      (should (equal (traceforge-git-details-message data) "主旨 %x00 😀\n\n\t內文"))
      (should-not (traceforge-git-details-truncated data)))))

(ert-deftest tf-gq-details-versions ()
  (tf-gq-with "history"
    (should (equal "" (traceforge-git-details-message (tf-gqd-get (getenv "TF_OID_root")))))
    (let* ((oid (getenv "TF_OID_history")) (row (tf-gqd-get oid)))
      (should (equal (traceforge-git-details-message row) "變更 101 😀 %b"))
      (should (equal (traceforge-git-details-author row) "TraceForge"))
      (should (equal (traceforge-git-details-email row) "test@example.invalid"))
      (should (equal (traceforge-git-details-parents (tf-gqd-get (getenv "TF_OID_merged")))
                     (list oid (getenv "TF_OID_side"))))))
  (tf-gq-with "topic"
    (let ((oid (getenv "TF_OID_topic")))
      (should (length= oid 64))
      (should (equal oid (traceforge-git-details-oid (tf-gqd-get oid))))))
  (tf-gq-with "latin"
    (let ((oid (traceforge-git-page-start (tf-gql-get))))
      (should (equal "café" (traceforge-git-details-message (tf-gqd-get oid)))))))

(ert-deftest tf-gq-details-reject ()
  (tf-gq-with "history"
    (dolist (oid (list nil "HEAD" "--all" "abc123" (make-string 40 ?0) (make-string 40 ?A)))
      (should-error (tf-gqd-start oid) :type 'user-error)
      (should-not (traceforge-git-query-busy-p)))
    (dolist (oid (list (getenv "TF_OID_tree") (getenv "TF_OID_tag") (make-string 40 ?f)))
      (tf-gqd-get oid "Git")))
  (tf-gq-with tf-gq-main (tf-gqd-get tf-gq-empty "Git"))
  (tf-gq-with "wrong" (tf-gqd-get tf-gq-empty "工作樹根")))

(ert-deftest tf-gq-details-arguments ()
  (tf-gq-with "refs"
    (let ((prepare (symbol-function 'traceforge-run-console-prepare))
          (oid (getenv "TF_OID_refs")) stages)
      (cl-letf (((symbol-function 'traceforge-run-console-prepare)
                 (lambda (config source)
                   (push (plist-get config :arguments) stages)
                   (funcall prepare config source))))
        (tf-gqd-get oid)
        (should (length= stages 4))
        (should (member "--show-toplevel" (nth 3 stages)))
        (should (equal (last (nth 1 stages) 3) (list "cat-file" "commit" oid)))
        (dolist (flag '("diff-tree" "-r" "--raw" "-z" "--no-commit-id" "--no-abbrev"
                        "--no-ext-diff" "--no-textconv" "--ignore-submodules=none" "--no-color"
                        "--no-relative" "-O" "NUL" "--find-renames=50%" "-l1000"))
          (should (member flag (car stages))))
        (should (equal (last (car stages) 4) (list "--root" "--end-of-options" oid "--")))
        (setq stages (cddr stages))
        (dolist (flag '("--no-optional-locks" "--no-lazy-fetch" "--no-replace-objects" "log"
                        "--no-use-mailmap" "--no-decorate" "--no-color" "--no-show-signature"
                        "--no-notes" "--no-patch" "--encoding=UTF-8" "-z" "--max-count=1" "--no-walk"
                        "--format=%H%x00%P%x00%an%x00%ae%x00%at%x00%cn%x00%ce%x00%ct%x00%B"))
          (should (member flag (car stages))))
        (should (equal (last (car stages) 3) (list "--end-of-options" oid "--")))))))

(defun tf-gqd-wire (message &optional parents)
  "組成含 MESSAGE 及 PARENTS 的原始記錄。"
  (encode-coding-string
   (concat tf-gq-empty "\0" parents "\0甲\t\0" (make-string 1001 ?x) "\0bad\0乙\0c\0-2\0" message "\0")
   'utf-8-unix))

(defun tf-gqd-replay (bytes &optional failure)
  "用 BYTES 模擬回覆，必要時核對 FAILURE。"
  (cl-letf (((symbol-function 'traceforge-run-console-start)
             (lambda (request callback)
               (let ((data (pcase (traceforge-git-job-phase traceforge-git-query--current)
                             ('parents (concat "tree " tf-gq-empty "\n\n"))
                             ('changes "")
                             (_ bytes))))
                 (funcall (tf-gq-fake (list data) 0) request callback)))))
    (let ((result (tf-gqd-get tf-gq-empty failure)))
      (unless failure (should-not (traceforge-git-details-changes-error result)))
      result)))

(ert-deftest tf-gq-details-controls ()
  (tf-gq-with "refs"
    (let* ((record (tf-gqd-wire "\r\n主旨\r\n\r\nx\ty\rz\u202e\u0085\n\n"))
           (data (tf-gqd-replay record)))
      (should (equal (traceforge-git-details-message data) "\n主旨\n\nx\ty�z��"))
      (should (equal (traceforge-git-details-author data) "甲�"))
      (should (equal (traceforge-git-details-email data) (concat (make-string 1000 ?x) "…")))
      (should-not (traceforge-git-details-time data))
      (should (= -2 (traceforge-git-details-commit-time data)))
      (should (equal (traceforge-git-details-message
                      (tf-gqd-replay (concat (substring (tf-gqd-wire "") 0 -1) (unibyte-string 255 0)))) "�")))))

(ert-deftest tf-gq-details-message-limit ()
  (tf-gq-with "refs"
    (dolist (pair '(("x\r\r\n" . "x�") ("x\n\r" . "x\n�") ("\r\n\r\n" . "")
                    ("x\r\r\r\n" . "x��") ("a\rb\r\n" . "a�b")
                    ("a\r\rb\r\n" . "a��b") ("\n\r\r\n\r\n" . "\n�")))
      (let ((data (tf-gqd-replay (tf-gqd-wire (car pair)))))
        (should (equal (traceforge-git-details-message data) (cdr pair)))
        (should-not (traceforge-git-details-truncated data))))
    (let* ((emoji (make-string 16000 ?😀))
           (offset (tf-gqd-replay (tf-gqd-wire (concat "a" emoji)))))
      (should (equal (traceforge-git-details-message offset) (concat "a" (substring emoji 1))))
      (should (traceforge-git-details-truncated offset))
      (dolist (tail '("\n" "\r\n" "😀" "\n中"))
        (let ((data (tf-gqd-replay (tf-gqd-wire (concat emoji tail)))))
          (should (equal emoji (traceforge-git-details-message data)))
          (should (eq (not (traceforge-git-details-truncated data)) (string-suffix-p "\n" tail)))))
      (let* ((n (- tf-gq-limit (length (tf-gqd-wire emoji))))
             (full (tf-gqd-wire (concat emoji (make-string n ?\n)))))
        (should (length= full tf-gq-limit))
        (should-not (traceforge-git-details-truncated (tf-gqd-replay full)))
        (tf-gqd-replay (concat full "\0") "Git 輸出超過 1 MiB")))))

(ert-deftest tf-gq-details-format ()
  (tf-gq-with "refs"
    (let ((data (tf-gqd-wire "a"))
          (parents (mapconcat #'identity (make-list 2048 tf-gq-empty) " ")))
      (should (length= (traceforge-git-details-parents (tf-gqd-replay (tf-gqd-wire "" parents))) 2048))
      (dolist (bad (list "" "a\0" (substring data 0 -1) (concat data "\0") (concat data data)
                         (concat (make-string 40 ?a) (substring data 40))
                         (tf-gqd-wire "a\0b") (tf-gqd-wire "" (make-string 64 ?b))
                         (tf-gqd-wire "" (make-string 40 ?A)) (tf-gqd-wire "" (make-string 40 ?0))
                         (tf-gqd-wire "" (concat tf-gq-empty "/" tf-gq-empty))
                         (tf-gqd-wire "" (concat parents " " tf-gq-empty))))
        (tf-gqd-replay bad "Git")))))

(ert-deftest tf-gq-details-busy ()
  (tf-gqb-reentry (lambda () (tf-gqd-start tf-gq-empty)))
  (tf-gq-with "refs"
    (let ((slot (traceforge-git-query-reserve)))
      (unwind-protect (should-error (tf-gqd-start tf-gq-empty) :type 'user-error)
        (traceforge-git-query-release slot)))
    (let ((active (tf-gq-start)))
      (unwind-protect
          (progn
            (should-error (tf-gqd-start tf-gq-empty) :type 'user-error)
            (should (traceforge-git-query-active-p active)))
        (traceforge-git-query-cancel active)))))

(ert-deftest tf-gq-details-stop ()
  (dolist (event '(cancel revoke status compare timeout))
    (tf-gq-with tf-gq-main
      (let (tf-gc-calls)
        (cl-letf (((symbol-function 'traceforge-run-console-start) #'tf-gc-hold))
          (let ((old (tf-gqd-start tf-gq-empty)) next)
            (tf-gc-advance 'root)
            (let ((late (nth 3 (car tf-gc-calls))))
              (pcase event
                ('cancel (should (traceforge-git-query-cancel old)))
                ('revoke (setq tf-gq-token nil) (run-hooks 'traceforge-trust-ui-session-hook))
                ('status (setq next (tf-gq-start)))
                ('compare (setq next (tf-gc-start)))
                ('timeout (traceforge-git-query--timeout old)))
              (should-not (traceforge-git-query-active-p old))
              (funcall late 0 nil)
              (if (eq event 'timeout) (tf-gq-result "逾時") (should-not tf-gq-replies))
              (when next
                (should (traceforge-git-query-active-p next))
                (traceforge-git-query-cancel next))
              (should-not (traceforge-git-query-busy-p)))))))))
