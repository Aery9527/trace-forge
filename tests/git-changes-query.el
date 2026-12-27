;;; code-mereology-leaf: lisp/sd-leaf-git-query.md -*- lexical-binding: t; -*-
(defun tf-gqc-rows (data)
  "只接受 DATA 的完整清單。"
  (should-not (traceforge-git-details-changes-error data))
  (traceforge-git-details-changes data))

(defun tf-gqc-partial (data message)
  "確認 DATA 只有詳情和含 MESSAGE 的原因。"
  (should (traceforge-git-details-p data))
  (should-not (traceforge-git-details-changes data))
  (should (string-search message (traceforge-git-details-changes-error data))))

(ert-deftest tf-gq-changes-real ()
  (tf-gq-with "changes"
    (let* ((oid (getenv "TF_OID_changes"))
           (rows (tf-gqc-rows (tf-gqd-get oid)))
           (merge (tf-gqd-get (getenv "TF_OID_mergeFiles")))
           (initial (tf-gqd-get (getenv "TF_OID_initialFiles"))))
      (should (equal (traceforge-git-details-parents merge) (list (getenv "TF_OID_withModule") oid)))
      (should (equal rows (tf-gqc-rows merge)))
      (should (equal (traceforge-git-details-message initial) "start\n\nparent 123"))
      (should (length= (tf-gqc-rows initial) 8))
      (dolist (row (tf-gqc-rows initial))
        (should (equal "A" (traceforge-git-change-status row)))
        (should-not (traceforge-git-change-old-mode row))
        (should-not (traceforge-git-change-old-oid row)))
      (should-not (tf-gqc-rows (tf-gqd-get (getenv "TF_OID_emptyFiles"))))
      (should (equal (mapcar (lambda (row)
                               (list (traceforge-git-change-status row)
                                     (traceforge-git-change-path row)
                                     (traceforge-git-change-old row))) rows)
                     '(("A" "add" nil) ("A" "copy" nil) ("D" "delete" nil)
                       ("M" "edit" nil) ("M" "mode" nil) ("M" "module" nil)
                       ("R" "renamed" "exact") ("M" "same" nil) ("T" "type" nil)
                       ("R" "新 名" "old"))))
      (should-not (traceforge-git-change-mode (nth 2 rows)))
      (should-not (traceforge-git-change-oid (nth 2 rows)))
      (should (equal (traceforge-git-change-old-oid (nth 4 rows)) (traceforge-git-change-oid (nth 4 rows))))
      (dolist (row (list (nth 4 rows) (nth 6 rows)))
        (should (equal (traceforge-git-change-old-mode row) "100644"))
        (should (equal (traceforge-git-change-mode row) "100755")))
      (should (equal (traceforge-git-change-oid (nth 5 rows)) (getenv "TF_OID_withModule")))
      (should (equal (traceforge-git-change-old-oid (nth 5 rows)) (getenv "TF_OID_initialFiles")))
      (should (equal (traceforge-git-change-mode (nth 8 rows)) "120000"))
      (should (equal (seq-filter #'traceforge-git-change-limited rows) (list (nth 5 rows) (nth 8 rows))))
      (should-not (seq-some #'traceforge-git-change-reason rows)))))

(ert-deftest tf-gq-changes-shallow ()
  (tf-gq-with "edge"
    (let* ((row (car (tf-gqc-rows (tf-gqd-get (getenv "TF_OID_edgeBase")))))
           (edge (tf-gqd-get (getenv "TF_OID_edge"))))
      (should (length= (traceforge-git-change-oid row) 64))
      (should (equal (traceforge-git-details-message edge) "rename"))
      (tf-gqc-partial edge "淺層歷史缺少父版本"))))

(defconst tf-gqc-id (make-string 40 ?a))
(defconst tf-gqc-zero (make-string 40 ?0))
(defconst tf-gqc-prefix (concat ":100644 100644 " tf-gqc-id " " tf-gq-empty " "))
(defconst tf-gqc-row (concat tf-gqc-prefix "M\0file\0"))

(defun tf-gqc-begin (phase)
  "將詳情查詢推進至 PHASE。"
  (setq tf-gq-replies nil tf-gc-calls nil)
  (let ((job (tf-gqd-start tf-gq-empty)))
    (tf-gc-advance 'root)
    (tf-gc-send (car tf-gc-calls) (tf-gqd-wire "msg" (unless (eq phase 'parents) tf-gqc-id)) 0)
    job))

(defun tf-gqc-play (bytes &optional code phase)
  "在 PHASE 回放 BYTES 與 CODE，詳情必須保留。"
  (let (tf-gc-calls)
    (cl-letf (((symbol-function 'traceforge-run-console-start) #'tf-gc-hold))
      (tf-gqc-begin (or phase 'changes))
      (when (and (not tf-gq-replies) (not tf-gc-fail-on))
        (tf-gc-send (car tf-gc-calls) bytes (or code 0)))
      (let ((result (tf-gq-result)))
        (should (equal "msg" (traceforge-git-details-message result)))
        result))))

(ert-deftest tf-gq-changes-paths ()
  (tf-gq-with "refs"
    (let* ((rows (tf-gqc-rows
                  (tf-gqc-play
                   (concat tf-gqc-prefix "R075\0con.py\0ok\0"
                           tf-gqc-prefix "R100\0x\0y\nz\0"
                           tf-gqc-prefix "M\0" (unibyte-string 255 0)
                           ":100644 100644 " tf-gq-empty " " tf-gqc-id " M\0" (unibyte-string 254 0))))))
      (should (length= rows 4))
      (should (seq-every-p #'traceforge-git-change-reason rows))
      (should-not (seq-some #'traceforge-git-change-limited rows))
      (should (equal (mapcar #'traceforge-git-change-path rows) '("ok" "y\nz" "�" "�")))
      (should (equal (traceforge-git-change-oid (nth 2 rows)) tf-gq-empty))
      (should (equal (traceforge-git-change-oid (nth 3 rows)) tf-gqc-id)))))

(ert-deftest tf-gq-changes-invalid ()
  (tf-gq-with "refs"
    (dolist (suffix '("C100\0x\0y\0" "X\0x\0" "U\0x\0" "T\0x\0" "D\0x\0" "A\0x\0"
                      "R101\0x\0y\0" "R\0x\0y\0" "R100\0x\0" "R100\0x\0x\0"
                      "R100\0\0y\0" "M\0\0" "M\0x" "M\0x\0tail"))
      (tf-gqc-partial (tf-gqc-play (concat tf-gqc-row tf-gqc-prefix suffix)) "格式"))
    (dolist (head (list (concat ":000000 100644 " tf-gqc-id)
                        (concat ":100644 100644 " tf-gqc-zero)
                        (concat ":100644 100644 " (make-string 64 ?a))
                        (concat ":100644 100644 " (make-string 40 ?G))
                        (concat ":100777 100644 " tf-gqc-id)
                        (concat ":120000 100644 " tf-gqc-id)))
      (tf-gqc-partial (tf-gqc-play (concat head " " tf-gq-empty " M\0x\0")) "格式"))))

(ert-deftest tf-gq-changes-size ()
  (tf-gq-with "refs"
    (let* ((many (mapconcat #'identity (make-list 10000 tf-gqc-row) ""))
           (prefix (concat tf-gqc-prefix "M\0"))
           (row (concat prefix (make-string 32768 ?x) "\0"))
           (block (mapconcat #'identity (make-list 127 row) ""))
           (size (- (* 4 tf-gq-limit) (length block) (length prefix) 1))
           (limit (concat block prefix (make-string size ?y) "\0")))
      (should (length= (tf-gqc-rows (tf-gqc-play many)) 10000))
      (tf-gqc-partial (tf-gqc-play (concat many tf-gqc-row)) "10000")
      (should (length= (tf-gqc-rows (tf-gqc-play limit)) 128))
      (tf-gqc-partial (tf-gqc-play (concat limit "x")) "4 MiB")
      (tf-gqc-partial (tf-gqc-play (concat prefix (make-string 32769 ?x) "\0")) "32 KiB"))))

(ert-deftest tf-gq-changes-failure ()
  (tf-gq-with "refs"
    (tf-gqc-partial (tf-gqc-play "bad" 0 'parents) "格式")
    (tf-gqc-partial (tf-gqc-play (make-string (1+ tf-gq-limit) ?x) 0 'parents) "1 MiB")
    (dolist (phase '(parents changes))
      (tf-gqc-partial (tf-gqc-play "error" 128 phase) "128")
      (let ((tf-gc-fail-on phase))
        (tf-gqc-partial (tf-gqc-play "" 0 phase) tf-gc-failed)))))

(ert-deftest tf-gq-changes-stop ()
  (dolist (phase '(parents changes resume))
    (dolist (event '(cancel revoke status timeout))
      (tf-gq-with "refs"
        (let (tf-gc-calls next (traceforge-git-query--budget 0))
          (cl-letf (((symbol-function 'traceforge-run-console-start) #'tf-gc-hold))
            (let* ((old (tf-gqc-begin phase)) (late (nth 3 (car tf-gc-calls))))
              (should (eq (caar tf-gc-calls) (if (eq phase 'parents) 'parents 'changes)))
              (when (eq phase 'resume)
                (tf-gc-send (car tf-gc-calls) (concat tf-gqc-row tf-gqc-row) 0)
                (should (timerp (traceforge-git-job-resume old))))
              (pcase event
                ('cancel (should (traceforge-git-query-cancel old)))
                ('revoke (setq tf-gq-token nil) (run-hooks 'traceforge-trust-ui-session-hook))
                ('status (setq next (tf-gq-start)))
                ('timeout (traceforge-git-query--timeout old)))
              (should-not (traceforge-git-query-active-p old))
              (funcall late 0 nil)
              (traceforge-git-query--resume old)
              (if (eq event 'timeout) (tf-gqc-partial (tf-gq-result) "逾時") (should-not tf-gq-replies))
              (when next
                (should (traceforge-git-query-active-p next))
                (traceforge-git-query-cancel next))
              (should-not (traceforge-git-query-busy-p)))))))))
