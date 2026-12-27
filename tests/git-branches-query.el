;;; code-mereology-leaf: lisp/sd-leaf-git-query.md -*- lexical-binding: t; -*-
;; 由 git-query.ps1 在既有查詢測試之後載入，共用隔離環境。

(defun tf-gqb-start ()
  "查詢本次測試工作樹的分支。"
  (traceforge-git-query-branches tf-gq-source #'tf-gq-reply))

(defun tf-gqb-get (&optional failure)
  "等候分支結果或 FAILURE，核對查詢已釋放且不影響變更清單的版本介面。"
  (let ((job (tf-gqb-start)))
    (should (traceforge-git-query-active-p job))
    (should (traceforge-git-query-busy-p))
    (prog1 (tf-gq-result failure)
      (should-not (traceforge-git-query-busy-p))
      (should-not (traceforge-git-query-head job)))))

(defun tf-gqb-names (result)
  "取得 RESULT 的完整引用名。"
  (mapcar #'traceforge-git-ref-name (traceforge-git-refs-rows result)))

(ert-deftest tf-gq-branches-real ()
  (tf-gq-with "refs"
    (let* ((before (tf-gq-index))
           (result (tf-gqb-get))
           (rows (traceforge-git-refs-rows result)))
      (should (equal before (tf-gq-index)))
      (should (equal (tf-gqb-names result)
                     '("refs/heads/alias" "refs/heads/main" "refs/heads/origin/main"
                       "refs/remotes/origin/HEAD" "refs/remotes/origin/main" "refs/remotes/team/a/main")))
      (should (eq (traceforge-git-refs-current result) (cadr rows)))
      (should (equal (traceforge-git-ref-target (car rows)) "refs/heads/main"))
      (dolist (row rows)
        (should (equal (traceforge-git-ref-oid row) (getenv "TF_OID_refs")))
        (should-not (traceforge-git-ref-reason row))
        (should-not (traceforge-git-ref-upstream row))))))

(ert-deftest tf-gq-branches-wide ()
  (tf-gq-with "topic"
    (let* ((result (tf-gqb-get)) (head (traceforge-git-refs-current result)))
      (should (memq head (traceforge-git-refs-rows result)))
      (should (equal (traceforge-git-ref-oid head) (getenv "TF_OID_topic")))
      (should (equal (traceforge-git-ref-name head) "refs/heads/功能/中文😀"))
      (should (equal (traceforge-git-ref-upstream head) "refs/heads/main")))))

(ert-deftest tf-gq-branches-linked ()
  (tf-gq-with "linked"
    (let ((result (tf-gqb-get)))
      (should-not (traceforge-git-refs-current result))
      (should (member "refs/heads/main" (tf-gqb-names result))))))

(ert-deftest tf-gq-branches-no-commit ()
  (pcase-dolist (`(,folder ,name ,rows)
                 '(("unborn" "main" nil) ("orphan" "draft" ("refs/heads/main"))
                   ("initial" "(detached)" nil)))
    (tf-gq-with folder
      (let* ((result (tf-gqb-get)) (head (traceforge-git-refs-current result)))
        (should (equal (tf-gqb-names result) rows))
        (should (equal (traceforge-git-ref-name head) (concat "refs/heads/" name)))
        (should-not (traceforge-git-ref-oid head))
        (should-not (traceforge-git-ref-reason head))))))

(ert-deftest tf-gq-branches-case ()
  "只依 Git 列出的完整名稱認定目前分支，不由缺少版本推論沒有提交。"
  (tf-gq-with "case-name"
    (let* ((result (tf-gqb-get)) (head (traceforge-git-refs-current result))
           (rows (traceforge-git-refs-rows result)))
      (should (equal (traceforge-git-ref-name head) "refs/heads/Main"))
      (should-not (traceforge-git-ref-oid head))
      (should-not (traceforge-git-ref-reason head))
      (should-not (memq head rows))
      (should (equal (tf-gqb-names result) '("refs/heads/main")))
      (should (equal (traceforge-git-ref-oid (car rows)) (getenv "TF_OID_case"))))))

(ert-deftest tf-gq-branches-broken ()
  (tf-gq-with "broken-head"
    (tf-gqb-start)
    (tf-gq-wait (lambda () tf-gq-replies))
    (let ((item (car tf-gq-replies)))
      (if (cdr item)
          (progn (should-not (car item)) (should (string-search "分支" (cdr item))))
        (let ((head (traceforge-git-refs-current (car item))))
          (should (equal (traceforge-git-ref-name head) "refs/heads/main"))
          (should-not (traceforge-git-ref-oid head)))))))

(ert-deftest tf-gq-branches-root ()
  (tf-gq-with "wrong" (tf-gqb-get "工作樹根"))
  (tf-gq-with "tag-head" (tf-gqb-get "分支"))
  (dolist (folder (list "lisp" (concat tf-gq-main "/sub")))
    (tf-gq-with folder (should-error (tf-gqb-start) :type 'user-error)))
  (tf-gq-with "refs"
    (setq tf-gq-token nil)
    (should-error (tf-gqb-start) :type 'user-error)
    (should-not tf-gq-replies)))

(ert-deftest tf-gq-branches-busy ()
  (tf-gq-with "refs"
    (let ((slot (traceforge-git-query-reserve)))
      (unwind-protect
          (progn
            (should (traceforge-git-query-busy-p))
            (should-error (tf-gqb-start) :type 'user-error))
        (should (traceforge-git-query-release slot))))
    (should-not (traceforge-git-query-busy-p))
    (let ((job (tf-gq-start)))
      (unwind-protect
          (progn
            (should-error (tf-gqb-start) :type 'user-error)
            (should (traceforge-git-query-active-p job)))
        (traceforge-git-query-cancel job)))
    (should-not (traceforge-git-query-busy-p))))

(defun tf-gqb-reentry (start)
  "核對 START 在載入期間遇到預約或新查詢時不會搶占。"
  (dolist (kind '(reserve status))
    (tf-gq-with "refs"
      (let ((loader (symbol-function 'traceforge-git-query-load)) slot job)
        (unwind-protect
            (cl-letf (((symbol-function 'traceforge-git-query-load)
                       (lambda (&rest args)
                         (prog1 (apply loader args)
                           (cl-letf (((symbol-function 'traceforge-git-query-load) loader))
                             (if (eq kind 'reserve) (setq slot (traceforge-git-query-reserve))
                               (setq job (tf-gq-start))))))))
              (should-error (funcall start) :type 'user-error)
              (if (eq kind 'reserve) (should slot) (should (traceforge-git-query-active-p job))))
          (when job (traceforge-git-query-cancel job))
          (when slot (traceforge-git-query-release slot)))))))

(ert-deftest tf-gq-branches-reentry ()
  (tf-gqb-reentry #'tf-gqb-start))

(ert-deftest tf-gq-branches-replaced ()
  (tf-gq-with "refs"
    (let ((job (tf-gqb-start)))
      (should (equal (mapcar #'traceforge-git-entry-path (tf-gq-get)) '("file")))
      (should-not (traceforge-git-query-active-p job)))))

(ert-deftest tf-gq-branches-stop ()
  (dolist (mode '(cancel revoke timeout))
    (tf-gq-with "refs"
      (let ((job (tf-gqb-start)))
        (pcase mode
          ('cancel (should (traceforge-git-query-cancel job)))
          ('revoke (setq tf-gq-token nil) (run-hooks 'traceforge-trust-ui-session-hook))
          ('timeout (traceforge-git-query--timeout job) (tf-gq-result "逾時")))
        (unless (eq mode 'timeout) (should-not tf-gq-replies))
        (should-not (traceforge-git-query-busy-p))))))

(defun tf-gqb-line (name &optional current target upstream)
  "建立名稱 NAME 的引用輸出，使用 CURRENT、TARGET 及 UPSTREAM。"
  (concat name "\0" (encode-coding-string tf-gq-empty 'us-ascii) "\0" target "\0" upstream "\0" (if current "*" " ") "\n"))

(defvar tf-gqb-symbol-reply nil "取代 HEAD 回報的資料與結束碼。")
(defvar tf-gqb-refs-code 0 "模擬列舉引用的結束碼。")

(defmacro tf-gqb-mock (head rows &rest body)
  "模擬 HEAD 與 ROWS，不啟動 Git。"
  (declare (indent 2))
  `(tf-gq-with "refs"
     (let ((branch ,head) (payload ,rows)
           (prepare (symbol-function 'traceforge-run-console-prepare)))
       (cl-letf (((symbol-function 'traceforge-run-console-prepare)
                  (lambda (config source)
                    (let ((args (plist-get config :arguments)))
                      (should (member "--no-lazy-fetch" args))
                      (should (member "--no-optional-locks" args))
                      (when-let* ((refs (member "for-each-ref" args)))
                        (should (equal (seq-remove (lambda (s) (string-prefix-p "--" s)) (cdr refs))
                                       '("refs/heads" "refs/remotes")))))
                    (funcall prepare config source)))
                 ((symbol-function 'traceforge-run-console-start)
                  (lambda (request callback)
                    (let ((line (plist-get request :line)))
                      (funcall (cond
                                ((string-search " rev-parse " line) (tf-gq-fake nil 0))
                                ((string-search " symbolic-ref " line)
                                 (if tf-gqb-symbol-reply
                                     (apply #'tf-gq-fake tf-gqb-symbol-reply)
                                   (tf-gq-fake (and branch (list (concat branch "\n"))) (if branch 0 1))))
                                ((string-search " for-each-ref " line) (tf-gq-fake (list payload) tf-gqb-refs-code))
                                (t (error "非分支查詢 %s" line)))
                               request callback)))))
         ,@body))))

(ert-deftest tf-gq-branches-failure ()
  (dolist (tf-gqb-symbol-reply '((nil 128) (("refs/heads/main\n") 1) (nil 0) (("refs/heads/main") 0)))
    (tf-gqb-mock nil "" (tf-gqb-get "分支")))
  (let ((tf-gqb-refs-code 128))
    (tf-gqb-mock nil (tf-gqb-line "refs/heads/main") (tf-gqb-get "128"))))

(ert-deftest tf-gq-branches-encoding ()
  (let ((a (concat "refs/heads/a" (unibyte-string 255)))
        (b (concat "refs/heads/a" (unibyte-string 254))))
    (tf-gqb-mock b (concat (tf-gqb-line a) (tf-gqb-line b t) (tf-gqb-line "refs/heads/z" nil a b))
      (should-not (multibyte-string-p payload))
      (let* ((result (tf-gqb-get)) (rows (traceforge-git-refs-rows result)))
        (should (equal (tf-gqb-names result) '("refs/heads/a�" "refs/heads/a�" "refs/heads/z")))
        (should (eq (cadr rows) (traceforge-git-refs-current result)))
        (dolist (row (list (car rows) (cadr rows)))
          (should (string-search "UTF-8" (traceforge-git-ref-reason row))))
        (should-not (traceforge-git-ref-reason (nth 2 rows)))
        (should (equal "refs/heads/a�" (traceforge-git-ref-target (nth 2 rows))))
        (should (equal "refs/heads/a�" (traceforge-git-ref-upstream (nth 2 rows))))))))

(ert-deftest tf-gq-branches-conflict ()
  (let ((main "refs/heads/main") (other "refs/heads/other"))
    (dolist (payload (list (tf-gqb-line main) (tf-gqb-line other t)
                           (concat (tf-gqb-line main t) (tf-gqb-line other t))))
      (tf-gqb-mock main payload (tf-gqb-get "重新整理")))
    (tf-gqb-mock nil (tf-gqb-line main t) (tf-gqb-get "重新整理"))))

(ert-deftest tf-gq-branches-invalid ()
  (let ((row (tf-gqb-line "refs/heads/a")))
    (dolist (bad (list (substring row 0 -1) (concat (substring row 0 -1) "\0b\n")
                       (concat "refs/heads/a\0" tf-gq-empty "\0 \n")
                       (tf-gqb-line "refs/tags/a") (tf-gqb-line "refs/heads/")
                       (tf-gqb-line "refs/heads/a b")
                       (concat "refs/heads/a\0xyz\0\0\0 \n")
                       (concat "refs/heads/a\0" (make-string 40 ?0) "\0\0\0 \n")
                       (concat (substring row 0 -2) "X\n")))
      (tf-gqb-mock nil (concat (tf-gqb-line "refs/heads/ok") bad) (tf-gqb-get "格式")))))

(ert-deftest tf-gq-branches-size ()
  (let ((data (mapconcat (lambda (i) (tf-gqb-line (format "refs/heads/%05d" i)))
                         (number-sequence 1 10000) "")))
    (tf-gqb-mock nil data (should (length= (traceforge-git-refs-rows (tf-gqb-get)) 10000)))
    (tf-gqb-mock nil (concat data (tf-gqb-line "refs/remotes/r/a" nil "refs/remotes/r/main"))
      (tf-gqb-get "10,000")))
  (tf-gqb-mock nil (make-string 4194305 ?a) (tf-gqb-get "4 MiB"))
  (tf-gqb-mock (make-string 65536 ?x) "" (tf-gqb-get "64 KiB")))

(ert-deftest tf-gq-branches-yield ()
  (dolist (cancel '(nil t))
    (tf-gqb-mock nil (concat (tf-gqb-line "refs/heads/a") (tf-gqb-line "refs/heads/b"))
      (let ((traceforge-git-query--budget 0)
            (schedule (symbol-function 'run-at-time)) pending)
        (cl-letf (((symbol-function 'run-at-time)
                   (lambda (delay repeat fn &rest args)
                     (if (eq fn #'traceforge-git-query--resume)
                         (car (push (apply schedule (if cancel 60 delay) repeat fn args) pending))
                       (apply schedule delay repeat fn args)))))
          (let ((job (tf-gqb-start)))
            (tf-gq-wait (lambda () (or pending tf-gq-replies)))
            (should pending)
            (if cancel
                (progn (should (traceforge-git-query-cancel job)) (should-not tf-gq-replies))
              (should (equal (tf-gqb-names (tf-gq-result)) '("refs/heads/a" "refs/heads/b"))))
            (dolist (timer pending) (should-not (memq timer timer-list)))))))))
