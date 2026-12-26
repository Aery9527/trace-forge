;;; benchmark-git-submit.el --- 單檔 Git 提交量測 -*- lexical-binding: t; -*-
;; 由 tests/git-query.ps1 -SubmitBenchmark 提供隔離儲存庫與測試環境。
(remove-hook 'window-setup-hook #'tf-gq-run)
(defvar tf-gs-bench--samples nil)

(defun tf-gs-bench--record (key seconds)
  "記錄 KEY 的 SECONDS，以毫秒報告。"
  (push (* seconds 1000.0) (alist-get key tf-gs-bench--samples)))

(defun tf-gs-bench--once (number)
  "準備第 NUMBER 次單檔修改，量測從開始提交到收到結果的時間。"
  (let ((file (expand-file-name "single/edit" tf-gq-lab)))
    (write-region (format "v%02d" number) nil file nil 'silent)
    (set-file-times file (- (float-time) (* 10 number))))
  (tf-gs-with "single"
    (should (length= tf-gs-rows 1))
    (tf-gs-check "edit")
    (setq tf-gs-message (format "change %d" number))
    (let ((launch (symbol-function 'traceforge-git-submit--launch))
          (after (symbol-function 'traceforge-git-submit--after))
          (peak 0.0) start inspect trial commit recheck end last job result)
      (cl-letf (((symbol-function 'traceforge-git-submit--launch)
                 (lambda (work phase)
                   (pcase phase
                     ('inspect (setq inspect (float-time)))
                     ('trial (setq trial (float-time)))
                     ('commit (setq commit (float-time))))
                   (funcall launch work phase)))
                ((symbol-function 'traceforge-git-submit--after)
                 (lambda (&rest args)
                   (setq recheck (float-time))
                   (apply after args))))
        (setq start (float-time) last start
              job (tf-gs-start (lambda (data) (setq end (float-time) result data))))
        (while (and (not result) (< (- last start) 8))
          (accept-process-output nil 0.01)
          (if (eolp) (beginning-of-line) (forward-char))
          (redisplay t)
          (let ((now (float-time)))
            (setq peak (max peak (- now last)) last now))))
      (unless (and (eq (plist-get result :outcome) 'committed)
                   (car (plist-get result :head))
                   (not (equal tf-gs-head (plist-get result :head)))
                   (plist-member result :rows) (null (plist-get result :rows))
                   (not (traceforge-git-submit-active-p job)))
        (error "提交結果錯誤 %s" result))
      (tf-gs-bench--record 'total (- end start))
      (tf-gs-bench--record 'status (- inspect start))
      (tf-gs-bench--record 'inspect (- trial inspect))
      (tf-gs-bench--record 'trial (- commit trial))
      (tf-gs-bench--record 'commit (- recheck commit))
      (tf-gs-bench--record 'recheck (- end recheck))
      (tf-gs-bench--record 'gap peak))))

(defun tf-gs-bench--run ()
  "獨立列出首次，暖機兩次後取二十次的最小值、P95、最大值。"
  (prefer-coding-system 'utf-8)
  (setq create-lockfiles nil vc-handled-backends nil gc-cons-threshold (* 32 1024 1024))
  (switch-to-buffer (get-buffer-create "*Git benchmark*"))
  (insert (make-string 60 ?x))
  (redisplay t)
  (garbage-collect)
  (dotimes (i 22) (tf-gs-bench--once (1+ i)))
  (mapconcat (lambda (data)
               (let* ((order (nreverse (cdr data)))
                      (sorted (sort (cddr order) #'<)))
                 (should (length= sorted 20))
                 (format "%s %.3f %.3f %.3f %.3f"
                         (car data) (car order) (car sorted) (nth 18 sorted) (nth 19 sorted))))
             (reverse tf-gs-bench--samples) "\n"))

(defun tf-gs-bench--main ()
  "寫出量測結果或失敗原因。"
  (let* ((code 0)
         (result (condition-case err (tf-gs-bench--run)
                   ((error quit) (setq code 1) (error-message-string err))))
         (coding-system-for-write 'utf-8-unix))
    (write-region result nil (getenv "TF_ERT_LOG") nil 'silent)
    (kill-emacs code)))

(add-hook 'window-setup-hook #'tf-gs-bench--main 95)
;;; benchmark-git-submit.el ends here
