;;; code-mereology-leaf: lisp/sd-leaf-git-query.md -*- lexical-binding: t; -*-
;; 由 git-query.ps1 在 git-query.el 之後載入，沿用同一個隔離工作樹。
(defconst tf-gc-edit "edit")
(defconst tf-gc-disk "disk")
(defconst tf-gc-cache "cache/diff/")
(defconst tf-gc-stages '(root blob disk diff))
(defconst tf-gc-script "../scripts/read-git-file.ps1")
(defconst tf-gc-failed "失敗")

(defun tf-gc-entry ()
  "測試工作樹中有 HEAD 版本的磁碟修改。"
  (make-traceforge-git-entry :path tf-gc-edit :xy ".M" :oid (tf-gq-oid tf-gc-edit)))

(defun tf-gc-start (&optional entry)
  "要求比較 ENTRY，預設為已修改檔案。"
  (traceforge-git-query-compare tf-gq-source (or entry (tf-gc-entry)) #'tf-gq-reply))

(defun tf-gc-dirs ()
  "回傳尚未清理的目錄與檔案。"
  (let ((dir (expand-file-name tf-gc-cache user-emacs-directory)))
    (when (file-directory-p dir) (directory-files dir t directory-files-no-dot-files-regexp))))

(ert-deftest tf-gq-00-lazy ()
  (tf-gq-with tf-gq-main
    (should (tf-gq-get))
    (should-not (featurep 'traceforge-git-patch))
    (should-not (featurep 'traceforge-git-files))))

(defun tf-gc-check-row (row expectation)
  "真實比對 ROW，逐項核對 EXPECTATION 及清理結果。"
  (setq tf-gq-replies nil)
  (let* ((pending t)
         (job (traceforge-git-query-compare
               tf-gq-source row (lambda (pair reason)
                                  (setq pending (tf-gc-dirs))
                                  (tf-gq-reply pair reason)))))
    ;; 傳入的資料在啟動後變動，不應影響執行中的要求。
    (setf (traceforge-git-entry-path row) "invalid" (traceforge-git-entry-oid row) nil)
    (let* ((pair (tf-gq-result))
           (left (traceforge-git-patch-left pair)) (right (traceforge-git-patch-right pair)))
      (should (equal (list (traceforge-git-patch-state pair)
                           (and (traceforge-git-side-exists left) (traceforge-git-side-text left))
                           (and (traceforge-git-side-exists right) (traceforge-git-side-text right)))
                     expectation))
      (should-not (traceforge-git-query-active-p job))
      (should-not (traceforge-git-query-head job))
      (should-not pending)
      (should-not (tf-gc-dirs)))))

(ert-deftest tf-gq-compare-real ()
  (tf-gq-with tf-gq-main
    (let ((before (tf-gq-index)) (entries (tf-gq-get)))
      (dolist (item (list (list tf-gc-edit 'changed tf-gc-edit tf-gc-disk)
                          (list "both" 'changed "both" tf-gc-disk)
                          (list "new" 'changed nil "staged")
                          (list "delete" 'changed "delete" nil)
                          (list "--空 白😀" 'changed nil tf-gc-disk)
                          (list tf-gq-name 'same "舊 '名稱.txt" "舊 '名稱.txt")))
        (tf-gc-check-row (tf-gq-entry entries (car item)) (cdr item)))
      (tf-gc-check-row (make-traceforge-git-entry :path "gone" :xy "AD") '(absent nil nil))
      (setq tf-gq-replies nil)
      (tf-gc-start (tf-gq-entry entries "conflict"))
      (let ((pair (tf-gq-result)))
        (should (equal "ours" (traceforge-git-side-text (traceforge-git-patch-left pair))))
        (should (traceforge-git-patch-hunks pair)))
      (should (equal before (tf-gq-index)))
      (should-not (tf-gc-dirs)))))

(ert-deftest tf-gq-compare-isolation ()
  "隔離的中文資料目錄，上層另有無效 Git 設定與屬性。"
  (tf-gq-with tf-gq-main
    (let* ((original user-emacs-directory)
           (user-emacs-directory (file-name-as-directory
                                  (make-temp-file (expand-file-name "資料 [A]" tf-gq-lab) t)))
           (cache (expand-file-name tf-gc-cache user-emacs-directory))
           (git (expand-file-name ".git/" cache)))
      (copy-directory (expand-file-name "native" original) (expand-file-name "native" user-emacs-directory))
      (make-directory (expand-file-name "objects" git) t)
      (make-directory (expand-file-name "refs" git))
      (write-region "ref: refs/heads/main\n" nil (expand-file-name "HEAD" git) nil 'silent)
      (write-region "[invalid\n" nil (expand-file-name "config" git) nil 'silent)
      (write-region "* -diff\n" nil (expand-file-name ".gitattributes" cache) nil 'silent)
      (let ((leftovers (tf-gc-dirs))
            (config (expand-file-name ".gitconfig" (getenv "HOME"))))
        (should (file-in-directory-p config tf-gq-lab))
        (write-region "[diff]\n noprefix=true\n interHunkContext=50\n[color]\n ui=always\n"
                      nil config nil 'silent nil 'excl)
        (unwind-protect
            (progn
              (tf-gc-start)
              (should (equal (traceforge-git-patch-hunks (tf-gq-result)) '((0 1 0 1))))
              (should (equal leftovers (tf-gc-dirs))))
          (delete-file config))))))

(defun tf-gc-preflight (job)
  "無效要求不應取代已啟動的 JOB。"
  (let ((entry (tf-gc-entry)) (file (expand-file-name tf-gc-script tf-gq-source)))
    (dolist (item (list (make-traceforge-git-entry :path "../bad")
                        (make-traceforge-git-entry :path tf-gc-edit :limited "只供顯示")
                        (make-traceforge-git-entry :path tf-gc-edit :oid "invalid")
                        (make-traceforge-git-entry :path (make-string 8000 ?甲))))
      (should-error (tf-gc-start item) :type 'user-error)
      (should (traceforge-git-query-active-p job)))
    (rename-file file (concat file ".hold"))
    (unwind-protect (should-error (tf-gc-start entry) :type 'user-error)
      (rename-file (concat file ".hold") file))
    (setenv "TRACEFORGE_SHELL" nil)
    (should-error (tf-gc-start entry) :type 'user-error)
    (should (traceforge-git-query-active-p job))
    (should (equal "" (tf-gq-result)))))

(ert-deftest tf-gq-compare-rejected ()
  "預檢失敗不取消原查詢。"
  (tf-gq-with tf-gq-main
    (let ((job (tf-gq-start tf-gq-empty)))
      (unwind-protect (tf-gc-preflight job)
        (traceforge-git-query-cancel job)))))

(ert-deftest tf-gq-compare-left-limit ()
  (tf-gq-with tf-gq-main
    (tf-gc-start (make-traceforge-git-entry :path tf-gc-edit :oid (getenv "TF_OID_large")))
    (tf-gq-result "左側")))

(defvar tf-gc-calls nil)
(defvar tf-gc-fail-on nil)

(defun tf-gc-hold (request callback)
  "攔截 REQUEST，讓測試控制各階段及晚到的 CALLBACK。"
  (let ((phase (traceforge-git-job-phase traceforge-git-query--current)))
    (when (eq phase tf-gc-fail-on) (error "%s" tf-gc-failed))
    (should (plist-get request :binary))
    (push (list phase (current-buffer) (plist-get request :consume) callback) tf-gc-calls)))

(defun tf-gc-send (call bytes code)
  "使用 CALL 傳回 BYTES 和 CODE，模擬結束通知。"
  (with-current-buffer (nth 1 call)
    (funcall (nth 2 call) bytes)
    (when (buffer-live-p (nth 1 call)) (funcall (nth 3 call) code nil))))

(defun tf-gc-advance (prev)
  "送回 PREV 的正常回報，進入下一階段。"
  (tf-gc-send (car tf-gc-calls)
              (pcase prev
                ('root (encode-coding-string (concat "\n" (directory-file-name tf-gq-root) "\n") 'utf-8-unix))
                ('blob tf-gc-edit)
                ('disk "[\"ok\",\"ZGlzaw==\"]"))
              0))

(defun tf-gc-reach (phase)
  "推動目前要求，直到 PHASE 仍在執行。"
  (dolist (prev (butlast tf-gc-stages (length (memq phase tf-gc-stages))))
    (should (eq prev (caar tf-gc-calls)))
    (tf-gc-advance prev))
  (should (eq phase (caar tf-gc-calls))))

(defmacro tf-gc-while (phase &rest body)
  "以模擬主控台停在 PHASE，執行 BODY 後檢查資源。"
  (declare (indent 1))
  `(tf-gq-with tf-gq-main
     (let (tf-gc-calls tf-gc-fail-on)
       (cl-letf (((symbol-function 'traceforge-run-console-start) #'tf-gc-hold))
         (let ((job (tf-gc-start)))
           (unwind-protect
               (progn
                 (tf-gc-reach ,phase)
                 (should (eq (not (null (tf-gc-dirs))) (eq ,phase 'diff)))
                 ,@body
                 (should-not (traceforge-git-query-active-p job)))
             (traceforge-git-query-cancel traceforge-git-query--current)))
         (should-not (tf-gc-dirs))
         (dolist (call tf-gc-calls) (should-not (buffer-live-p (nth 1 call))))))))

(defun tf-gc-end (phase how)
  "以 HOW 終止 PHASE，確認僅逾時通知失敗。"
  (tf-gc-while phase
    (pcase how
      ('cancel (should (traceforge-git-query-cancel job)))
      ('shutdown (traceforge-git-query--shutdown))
      ('revoke (setq tf-gq-token nil) (run-hooks 'traceforge-trust-ui-session-hook))
      ('timeout (traceforge-git-query--timeout job) (tf-gq-result "逾時"))
      ('replace
       (let* ((old (car tf-gc-calls)) (new (tf-gq-start)))
         ;; 過期通知即使在新階段的緩衝區送達，也不能結束新查詢。
         (with-current-buffer (cadar tf-gc-calls)
           (funcall (nth 2 old) "old")
           (funcall (nth 3 old) 1 nil))
         (should (traceforge-git-query-active-p new)))))
    (unless (eq how 'timeout) (should-not tf-gq-replies))))

(ert-deftest tf-gq-compare-lifecycle ()
  (dolist (phase tf-gc-stages)
    (dolist (how '(cancel shutdown revoke timeout replace))
      (tf-gc-end phase how))))

(defun tf-gc-failure (phase)
  "核對 PHASE 啟動失敗，第一階段直接發出錯誤，後續由回呼通知。"
  (tf-gq-with tf-gq-main
    (let ((tf-gc-fail-on phase) tf-gc-calls)
      (cl-letf (((symbol-function 'traceforge-run-console-start) #'tf-gc-hold))
        (if (eq phase 'root) (should-error (tf-gc-start))
          (tf-gc-start)
          (let ((prev (car (last (butlast tf-gc-stages (length (memq phase tf-gc-stages)))))))
            (tf-gc-reach prev)
            (tf-gc-advance prev))
          (tf-gq-result tf-gc-failed)))
      (should-not traceforge-git-query--current)
      (should-not (tf-gc-dirs)))))

(ert-deftest tf-gq-compare-failures ()
  (dolist (phase tf-gc-stages)
    (tf-gc-failure phase)
    (tf-gc-while phase
      (tf-gc-send (car tf-gc-calls) "wrong" (if (eq phase 'diff) 1 0))
      (should (length= tf-gq-replies 1))
      (should (cdar tf-gq-replies))
      (should-not (caar tf-gq-replies)))))

(ert-deftest tf-gq-compare-codes ()
  (dolist (code '(0 2))
    (tf-gc-while 'diff
      (tf-gc-send (car tf-gc-calls) "" code)
      (tf-gq-result "結束碼")))
  (tf-gc-while 'disk
    (tf-gc-send (car tf-gc-calls) "[\"missing\"]" 2)
    (tf-gq-result "結束碼"))
  (tf-gc-while 'disk
    (tf-gc-send (car tf-gc-calls) (make-string 1400001 ?a) 0)
    (tf-gq-result "超過"))
  (tf-gc-while 'diff
    (tf-gc-send (car tf-gc-calls) (make-string (1+ (* 4 tf-gq-limit)) ?a) 1)
    (tf-gq-result "超過")))

(ert-deftest tf-gq-compare-same ()
  (tf-gc-while 'disk
    (tf-gc-send (car tf-gc-calls) "[\"ok\",\"ZWRpdA==\"]" 0)
    (should (eq 'same (traceforge-git-patch-state (tf-gq-result))))
    (should (eq 'disk (caar tf-gc-calls)))))

(ert-deftest tf-gq-compare-retry ()
  (tf-gc-while 'diff
    (let ((remove (symbol-function 'traceforge-git-files-remove)) (attempts 0))
      (cl-letf (((symbol-function 'traceforge-git-files-remove)
                 (lambda (temp) (when (> (cl-incf attempts) 1) (funcall remove temp)))))
        (traceforge-git-query-cancel job)
        (should (= attempts 1))
        (let ((new (tf-gq-start)))
          (tf-gq-wait (lambda () (not (tf-gc-dirs))))
          (should (traceforge-git-query-active-p new))
          (should (= attempts 2)))))))

(ert-deftest tf-gq-compare-cancel-guard ()
  "解除查詢身分後，直到釋放暫存檔為止，不可讓 C-g 中斷。"
  (tf-gc-while 'diff
    (let ((remove (symbol-function 'remove-hook))
          (clean (symbol-function 'traceforge-git-files-remove))
          (inhibit-quit nil) guarded released)
      (cl-letf (((symbol-function 'remove-hook)
                 (lambda (hook function &optional local)
                   (when (eq function #'traceforge-git-query--recheck)
                     (setq guarded (and (not traceforge-git-query--current) inhibit-quit)))
                   (funcall remove hook function local)))
                ((symbol-function 'traceforge-git-files-remove)
                 (lambda (files)
                   (setq released inhibit-quit)
                   (funcall clean files))))
        (should (traceforge-git-query-cancel job)))
      (should guarded)
      (should released)
      (should-not inhibit-quit)
      (should-not tf-gq-replies))))

(ert-deftest tf-gq-compare-cancel-process ()
  "實際啟動差異的執行器後立即取消，等候工作目錄釋放。"
  (tf-gq-with tf-gq-main
    (let ((start (symbol-function 'traceforge-run-console-start)) started stopped warning)
      (cl-letf (((symbol-function 'traceforge-run-console-start)
                 (lambda (request callback)
                   (funcall start request callback)
                   (let ((job traceforge-git-query--current))
                     (when (eq 'diff (traceforge-git-job-phase job))
                       (setq started (traceforge-run-console-live-p)
                             stopped (traceforge-git-query-cancel job))))))
                ((symbol-function 'display-warning) (lambda (&rest _) (setq warning t))))
        (tf-gc-start)
        (tf-gq-wait (lambda () (and stopped (not (tf-gc-dirs)))))
        (should started)
        (should-not warning)
        (should-not tf-gq-replies)))))

(ert-deftest tf-gq-compare-shutdown ()
  (tf-gc-while 'diff
    (let ((remove (symbol-function 'traceforge-git-files-remove)) (attempts 0))
      (should (memq #'traceforge-git-query--shutdown kill-emacs-hook))
      (cl-letf (((symbol-function 'traceforge-git-files-remove)
                 (lambda (temp) (when (> (cl-incf attempts) 2) (funcall remove temp)))))
        (traceforge-git-query--shutdown)
        (should (= attempts 3))
        (should-not (tf-gc-dirs))))))

(ert-deftest tf-gq-compare-revoke-delivery ()
  "清理舊緩衝區時撤銷信任，即使結果已經就緒也不通知。"
  (tf-gc-while 'diff
    (with-current-buffer (traceforge-git-job-owner job)
      (add-hook 'kill-buffer-hook (lambda () (setq tf-gq-token nil)) nil t))
    (traceforge-git-query--finish job 'ready nil)
    (should-not tf-gq-token)
    (should-not tf-gq-replies)))

(ert-deftest tf-gq-compare-cancel-creation ()
  "建立暫存目錄時取消，即使工作已被釋放，仍要清除新目錄。"
  (tf-gc-while 'disk
    (let ((create (symbol-function 'traceforge-git-files-create)) files)
      (unwind-protect
          (progn
            (cl-letf (((symbol-function 'traceforge-git-files-create)
                       (lambda (root)
                         (setq files (funcall create root))
                         (traceforge-git-query-cancel job)
                         files))
                      ((symbol-function 'traceforge-git-files-remove) #'ignore))
              (tf-gc-advance 'disk)
              (should files)
              (should (assq files traceforge-git-query--pending))
              (should (memq #'traceforge-git-query--shutdown kill-emacs-hook)))
            (tf-gq-wait (lambda () (not (tf-gc-dirs))))
            (should-not (memq #'traceforge-git-query--shutdown kill-emacs-hook))
            (should-not tf-gq-replies)
            (should (eq 'disk (caar tf-gc-calls))))
        (traceforge-git-query--shutdown)
        (when files (traceforge-git-files-remove files))))))

(ert-deftest tf-gq-compare-revoke-writing ()
  (tf-gc-while 'disk
    (let ((write (symbol-function 'traceforge-git-files--write)) files)
      (cl-letf (((symbol-function 'traceforge-git-files--write)
                 (lambda (temp name text)
                   (funcall write temp name text)
                   (push name files)
                   (setq tf-gq-token nil))))
        (tf-gc-advance 'disk)
        (should (equal files '("base")))
        (should-not tf-gq-replies)
        (should (eq 'disk (caar tf-gc-calls)))))))

(ert-deftest tf-gq-compare-busy ()
  (tf-gc-while 'diff
    (let ((attempts 0) blocked notice)
      (cl-letf (((symbol-function 'traceforge-git-files-remove)
                 (lambda (temp) (setq blocked temp) (cl-incf attempts) nil))
                ((symbol-function 'display-warning)
                 (lambda (_type text &rest _) (setq notice text))))
        (traceforge-git-query-cancel job)
        (tf-gq-wait (lambda () notice))
        (should (= attempts 4))
        (should (string-search (traceforge-git-files-directory blocked) notice)))
      (should (traceforge-git-files-remove blocked)))))

(ert-deftest tf-gq-compare-quit-retry ()
  (tf-gc-while 'diff
    (cl-letf (((symbol-function 'traceforge-git-files-remove) #'ignore))
      (traceforge-git-query-cancel job))
    (should (tf-gc-dirs))
    (traceforge-git-query--shutdown)
    (should-not (tf-gc-dirs))))
