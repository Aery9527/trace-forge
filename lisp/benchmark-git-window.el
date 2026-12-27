;;; benchmark-git-window.el --- Git 工具窗原生操作量測 -*- lexical-binding: t; -*-
;; 由 tests/git-query.ps1 -LogWindowBenchmark 在隔離工作台載入。
(require 'ert)
(require 'json)

(defvar tf-git-window--calls nil)
(defvar tf-git-window--queries 0)
(defvar tf-git-window--deliveries 0)

(defun tf-git-window--elapsed (start)
  "回傳從 START 至今的毫秒數。"
  (* 1000 (- (float-time) start)))

(defun tf-git-window--watch (name fn &rest args)
  "記錄 NAME 對 FN 與 ARGS 的呼叫時間和回收時間。"
  (when (eq name 'traceforge-git-query-log) (cl-incf tf-git-window--queries))
  (when (eq name 'traceforge-git-log--deliver) (cl-incf tf-git-window--deliveries))
  (let ((gc gc-elapsed) (start (float-time)))
    (unwind-protect (apply fn args)
      (push (vector (symbol-name name) (tf-git-window--elapsed start) (* 1000 (- gc-elapsed gc)))
            tf-git-window--calls))))

(defun tf-git-window--setup ()
  "核對工作台快取，不預載歷史模組。"
  (should (bound-and-true-p traceforge-git-mode))
  (should (bound-and-true-p traceforge-git-cache-directory))
  (should (equal traceforge-git-cache-directory traceforge-run-cache-directory))
  (dolist (pair '(("traceforge-actions.elc" . traceforge-actions-keys)
                  ("traceforge-git-query.elc" . traceforge-git-query-log)))
    (should (byte-code-function-p (symbol-function (cdr pair))))
    (should (file-equal-p (symbol-file (cdr pair) 'defun)
                          (expand-file-name (car pair) traceforge-git-cache-directory))))
  (dolist (fn '(traceforge-git-query-load traceforge-git-query--launch traceforge-git-query-log
                traceforge-git-query--done traceforge-git-query--receive traceforge-git-query--resume
                traceforge-git-log--deliver))
    (advice-add fn :around (apply-partially #'tf-git-window--watch fn)))
  (should-not (featurep 'traceforge-git-log)))

(defun tf-git-window--selected ()
  "核對目前可操作的首頁並回傳所選版本。"
  (should (eq (window-buffer) traceforge-git-log--buffer))
  (should (eq (current-buffer) traceforge-git-log--buffer))
  (should-not traceforge-git-log--request)
  (should-not traceforge-git-log--paused)
  (should-not traceforge-git-log--notice)
  (should (= 100 traceforge-git-log--count))
  (should (equal (getenv "TF_OID_logbench") traceforge-git-log--start))
  (should (= (point) (overlay-start traceforge-git-log--selection)))
  (traceforge-git-revision-oid (get-text-property (point) 'traceforge-git-log-row)))

(defun tf-git-window--ready (start)
  "自 START 起等候交付，分別記錄總時間與最後一次強制重畫。"
  (while (and traceforge-git-log--request (< (float-time) (+ start 6)))
    (accept-process-output nil 0.005))
  (let ((draw (float-time)))
    (redisplay t)
    (let ((end (float-time)))
      (list :ready (* 1000 (- end start)) :draw (* 1000 (- end draw))))))

(defun tf-git-window--round (origin selected)
  "自 ORIGIN 開窗，首次以外須保留 SELECTED，再重新整理一次。"
  (let ((tf-git-window--queries 0) (tf-git-window--deliveries 0)
        (tf-git-window--calls nil) (start (float-time)) shown result)
    (execute-kbd-macro (kbd "M-9"))
    (set-buffer (window-buffer))
    (redisplay t)
    (setq shown (tf-git-window--elapsed start))
    (when selected
      (should (equal selected (tf-git-window--selected)))
      (let ((until (+ (float-time) 0.15)))
        (while (< (float-time) until) (accept-process-output nil 0.01)))
      (should (equal selected (tf-git-window--selected)))
      (should (zerop tf-git-window--queries))
      (should (zerop tf-git-window--deliveries))
      (setq start (float-time))
      (execute-kbd-macro (kbd "C-<f5>")))
    (setq result (tf-git-window--ready start))
    (should (= 1 tf-git-window--queries))
    (should (= 1 tf-git-window--deliveries))
    (should (equal (or selected (getenv "TF_OID_logbench")) (tf-git-window--selected)))
    (should (file-equal-p (symbol-file 'traceforge-git-log-open 'defun)
                          (expand-file-name "traceforge-git-log.el" traceforge-git-directory)))
    (let ((peak (car (sort (copy-sequence tf-git-window--calls)
                           (lambda (a b) (> (aref a 1) (aref b 1)))))))
      (setq result (append (list :shown shown) result
                           (list :peak peak :calls (vconcat (nreverse tf-git-window--calls))
                                 :width (window-body-width) :height (window-body-height)))))
    (unless selected
      (execute-kbd-macro [down])
      (should (equal (getenv "TF_OID_logsecond") (tf-git-window--selected))))
    (execute-kbd-macro (kbd "M-9"))
    (set-buffer (window-buffer))
    (should (eq origin (selected-window)))
    (should-not (get-buffer-window traceforge-git-log--buffer t))
    (redisplay t)
    result))

(defun tf-git-window--measure ()
  "輸出首次與二十次暖機樣本。"
  (traceforge-workbench-focus)
  (set-buffer (window-buffer))
  (set-frame-size nil 185 49)
  (redisplay t)
  (tf-git-window--setup)
  (let* ((origin (selected-window))
         (first (tf-git-window--round origin nil))
         (selected (getenv "TF_OID_logsecond"))
         (warm (cl-loop repeat 20 collect (tf-git-window--round origin selected))))
    (json-serialize (list :first first :warm (vconcat warm)))))

(defun tf-git-window--run ()
  "只在核對通過後寫出成功結果。"
  (let ((coding-system-for-write 'utf-8-unix) (status 1) report)
    (condition-case err
        (setq report (tf-git-window--measure) status 0)
      ((error quit) (setq report (error-message-string err))))
    (write-region report nil (getenv "TF_ERT_LOG") nil 'silent)
    (kill-emacs status)))

(when (getenv "TF_ERT_LOG")
  (add-hook 'window-setup-hook (lambda () (run-at-time 0.55 nil #'tf-git-window--run)) 95)
  (run-at-time 110 nil #'kill-emacs 1))

;;; benchmark-git-window.el ends here
