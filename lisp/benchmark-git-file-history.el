;;; benchmark-git-file-history.el --- 檔案歷史查詢量測 -*- lexical-binding: t; -*-
;; 由 tests/git-query.ps1 -FileHistoryBenchmark 在隔離工作台載入。
(require 'ert)
(require 'json)

(defvar tf-fh--calls nil)
(defvar tf-fh--outer nil)
(defvar tf-fh--phases nil)

(defun tf-fh--watch (name fn &rest args)
  "量測 NAME 對應的 FN，只計最外層同步呼叫。從 ARGS 取得啟動階段。"
  (when (eq name 'traceforge-git-query--launch) (push (cadr args) tf-fh--phases))
  (if tf-fh--outer (apply fn args)
    (let ((tf-fh--outer t) (gc gc-elapsed) (start (float-time)))
      (prog1 (apply fn args)
        (push (vector (* 1000 (- (float-time) start)) (* 1000 (- gc-elapsed gc))
                      (symbol-name name))
              tf-fh--calls)))))

(defun tf-fh--check (page mode)
  "核對 PAGE 的起點、續頁與 MODE 對應的每筆檔名、主旨及首尾版本。"
  (let* ((tail (eq mode 'last)) (sparse (eq mode 'sparse))
         (rows (traceforge-git-page-rows page))
         (path (cond (tail "src/app/lib/old") (sparse "src/app/lib/sparse")
                     (t "src/app/lib/frequent")))
         (first (cond (tail 991) (sparse 1) (t 9991))))
    (should (equal (traceforge-git-page-start page) (getenv "TF_OID_step10000")))
    (should-not (traceforge-git-page-truncated page))
    (should (equal (traceforge-git-page-next page) (and (eq mode 'first) (getenv "TF_OID_step8991"))))
    (should (length= rows (if sparse 1 100)))
    (should (equal (traceforge-git-revision-oid (car rows)) (getenv (format "TF_OID_step%d" first))))
    (should (equal (traceforge-git-revision-oid (car (last rows)))
                   (getenv (if (eq mode 'first) "TF_OID_step9001" "TF_OID_step1"))))
    (cl-loop for row in rows for i downfrom first by 10 do
             (should (equal (traceforge-git-revision-subject row) (number-to-string i)))
             (should (equal (traceforge-git-revision-path row) path)))))

(defun tf-fh--query (mode &optional oid)
  "以 MODE 查詢檔案歷史。末頁固定從 OID 開始。回傳起點與樣本。"
  (let* ((tf-fh--calls nil) (tf-fh--phases nil)
         (before (process-list))
         (path (if (eq mode 'sparse) "src/app/lib/sparse" "src/app/lib/frequent"))
         page end error-text
         (reply (lambda (data why) (setq end (float-time) page data error-text why)))
         (start (float-time)))
    (traceforge-git-query-log traceforge-git-directory reply oid (and oid 900) path)
    (while (and (not end) (< (float-time) (+ start 32)))
      (accept-process-output nil 0.005))
    (should end)
    (should-not error-text)
    (should (equal (reverse tf-fh--phases) (if oid '(root log) '(root tip log))))
    (should (and tf-fh--calls (not (traceforge-git-query-busy-p))))
    (should-not (or traceforge-git-query--current traceforge-git-query--pending
                    (seq-some (lambda (p) (and (process-live-p p) (not (memq p before)))) (process-list))
                    (seq-some (lambda (b) (string-prefix-p " *Git query*" (buffer-name b))) (buffer-list))
                    (seq-some (lambda (timer)
                                (memq (timer--function timer)
                                      '(traceforge-git-query--timeout traceforge-git-query--resume
                                        traceforge-git-query--retry)))
                              timer-list)))
    (tf-fh--check page mode)
    (cons (traceforge-git-page-start page)
          (list :ms (* 1000 (- end start)) :calls (vconcat (nreverse tf-fh--calls))))))

(defun tf-fh--sample ()
  "依序執行首頁、末頁及只變更一次的檔案查詢。"
  (let ((first (tf-fh--query 'first)))
    (list :first (cdr first) :last (cdr (tf-fh--query 'last (car first)))
          :sparse (cdr (tf-fh--query 'sparse)))))

(defun tf-fh--measure ()
  "核對編譯快取，以工作台的回收設定量測首次與後續二十輪。"
  (should (bound-and-true-p traceforge-git-mode))
  (should (byte-code-function-p (symbol-function 'traceforge-git-query-log)))
  (should (file-equal-p (symbol-file 'traceforge-git-query-log 'defun)
                        (expand-file-name "traceforge-git-query.elc" traceforge-git-cache-directory)))
  (dolist (fn '(traceforge-git-query-log traceforge-git-query--launch traceforge-git-query--receive
                traceforge-git-query--done traceforge-git-query--resume))
    (advice-add fn :around (apply-partially #'tf-fh--watch fn)))
  (let ((first (tf-fh--sample)) warm)
    (dotimes (_ 20) (push (tf-fh--sample) warm))
    (json-serialize (list :first first :warm (vconcat (nreverse warm))))))

(defun tf-fh--run ()
  "核對通過才輸出完整樣本。"
  (let ((coding-system-for-write 'utf-8-unix) (status 1) report)
    (condition-case err
        (setq report (tf-fh--measure) status 0)
      ((error quit) (setq report (error-message-string err))))
    (write-region report nil (getenv "TF_ERT_LOG") nil 'silent)
    (kill-emacs status)))

(when (getenv "TF_ERT_LOG")
  (add-hook 'window-setup-hook (lambda () (run-at-time 0.55 nil #'tf-fh--run)) 95)
  (run-at-time 110 nil #'kill-emacs 1))

;;; benchmark-git-file-history.el ends here
