;;; code-mereology-leaf: lisp/sd-leaf-git-submit.md -*- lexical-binding: t; -*-
;; 由 git-query.ps1 -MixedBenchmark -Compile 在正式啟動程式之後載入。
(defvar tf-cache-load-ms 0.0)
(defvar tf-cache-load-count 0)

(defun tf-cache-duration (load-module &rest args)
  "記錄每次經由 LOAD-MODULE 和 ARGS 載入或核對模組的總時間。"
  (let ((begin (float-time)))
    (prog1 (apply load-module args)
      (cl-incf tf-cache-load-count)
      (cl-incf tf-cache-load-ms (* 1000 (- (float-time) begin))))))

(defun tf-cache-report (run &rest args)
  "呼叫 RUN 和 ARGS，量測結束後核對每個入口。"
  (let* ((cold-count tf-cache-load-count) (cold-ms tf-cache-load-ms)
         (tf-cache-load-count 0) (tf-cache-load-ms 0.0)
         (report (apply run args)))
    (dolist (module '((query . traceforge-git-query-status) (marks . traceforge-git-marks-add)
                      (content . traceforge-git-content-encode) (command . traceforge-git-command-verify)
                      (submit . traceforge-git-submit-start)))
      (unless (and (byte-code-function-p (symbol-function (cdr module)))
                   (file-equal-p (symbol-file (cdr module) 'defun)
                                 (expand-file-name (format "traceforge-git-%s.elc" (car module))
                                                   traceforge-git-cache-directory)))
        (error "快取入口不符 %s" (car module))))
    (format "%s\ncache 5 cold %d %.3f ms checked %d %.3f ms"
            report cold-count cold-ms tf-cache-load-count tf-cache-load-ms)))

(condition-case err
    (progn
      (unless (and (bound-and-true-p traceforge-git-mode)
                   (bound-and-true-p traceforge-git-cache-directory)
                   (equal traceforge-run-cache-directory traceforge-git-cache-directory)
                   (not (seq-some #'featurep '(traceforge-git-marks traceforge-git-content
                                               traceforge-git-command traceforge-git-submit))))
        (error "未取得啟動器的 Git 快取，或已提前載入提交模組"))
      (advice-add 'traceforge-git-query-load :around #'tf-cache-duration)
      (traceforge-git--marks-load)
      (traceforge-git-query-load traceforge-git-directory 'traceforge-git-submit 'traceforge-git-submit-start)
      (advice-add 'tf-gs-bench--run :around #'tf-cache-report))
  (error
   (let ((coding-system-for-write 'utf-8-unix))
     (write-region (error-message-string err) nil (getenv "TF_ERT_LOG") nil 'silent))
   (kill-emacs 1)))
