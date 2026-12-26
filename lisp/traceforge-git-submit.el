;;; traceforge-git-submit.el --- 非同步提交勾選的 Git 變更 -*- lexical-binding: t; -*-
(require 'traceforge-git-marks)

(declare-function traceforge-git-content-prepare "traceforge-git-content" (before rows message))
(declare-function traceforge-git-command-paths "traceforge-git-command" (bytes))
(declare-function traceforge-git-command-settings "traceforge-git-command" (phase &optional files))
(declare-function traceforge-git-command-verify "traceforge-git-command" (marks bytes))
(declare-function traceforge-git-files-create "traceforge-git-files" (root &optional purpose))
(declare-function traceforge-git-files-commit "traceforge-git-files" (temp content authorize))
(declare-function traceforge-git-files-verify "traceforge-git-files" (temp))
(declare-function traceforge-run-console-prepare "traceforge-run-console" (config source))
(declare-function traceforge-run-console-start "traceforge-run-console" (request callback))
(declare-function traceforge-run-console-stop "traceforge-run-console" ())

(cl-defstruct traceforge-git-send
  "一次提交的輸入副本、目前階段與待交付的結果。"
  root token source program before marks message callback reservation
  (phase 'status) timer query starting pending owner flags content files paths
  (size 0) parts (output "") truncated head rows success reason revoked)

(defvar traceforge-git-submit--current nil)
(defconst traceforge-git-submit--limit 65536)
(defconst traceforge-git-submit--trust "專案信任已失效")
(defconst traceforge-git-submit--stopped "已由使用者終止")

(defun traceforge-git-submit-active-p (job)
  "JOB 是否為目前執行的提交。"
  (and job (eq job traceforge-git-submit--current)))

(defun traceforge-git-submit-phase (job)
  "回傳 JOB 的目前階段，已結束時回傳 nil。"
  (when (traceforge-git-submit-active-p job) (traceforge-git-send-phase job)))

(defun traceforge-git-submit--authorize (job)
  "每個階段均須沿用 JOB 啟動時的授權。"
  (unless (and (traceforge-git-submit-active-p job) (not (traceforge-git-send-revoked job)))
    (user-error "%s" traceforge-git-submit--trust))
  (traceforge-git-query-authorize (traceforge-git-send-root job) (traceforge-git-send-token job)))

(defun traceforge-git-submit--trusted-p (job)
  "確認 JOB 的授權仍有效。"
  (condition-case nil (progn (traceforge-git-submit--authorize job) t)
    ((error quit) nil)))

(defun traceforge-git-submit--stop (job)
  "解除 JOB 對目前主控台的監聽後停止執行。"
  (let ((owner (traceforge-git-send-owner job)))
    (setf (traceforge-git-send-owner job) nil
          (traceforge-git-send-parts job) nil
          (traceforge-git-send-size job) 0)
    (when (buffer-live-p owner)
      (with-current-buffer owner
        (traceforge-run-console-stop)
        (let (kill-buffer-query-functions) (kill-buffer owner))))))

(defun traceforge-git-submit--dispose (job)
  "釋放 JOB，完成後可啟動新的查詢或提交。"
  (let ((inhibit-quit t))
    (setq traceforge-git-submit--current nil)
    (remove-hook 'kill-emacs-hook #'traceforge-git-submit--shutdown)
    (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-git-submit--revoke)
    (when-let* ((timer (traceforge-git-send-timer job))) (cancel-timer timer))
    (traceforge-git-query-cancel (traceforge-git-send-query job))
    (unwind-protect
        (traceforge-git-submit--stop job)
      (when-let* ((files (traceforge-git-send-files job))) (traceforge-git-query-cleanup files))
      (traceforge-git-query-release (traceforge-git-send-reservation job)))))

(defun traceforge-git-submit--shutdown ()
  "結束 Emacs 時不再通知畫面。"
  (when traceforge-git-submit--current
    (unwind-protect (traceforge-git-submit--dispose traceforge-git-submit--current)
      (traceforge-git-query-flush))))

(defun traceforge-git-submit--exists (path)
  "確認 PATH 是否存在，包含失效的連結。"
  (or (file-exists-p path) (file-symlink-p path)))

(defun traceforge-git-submit--finish (job outcome reason)
  "結束 JOB 並通知一次 OUTCOME 和 REASON。"
  (when (and (traceforge-git-submit-active-p job) (not (traceforge-git-send-pending job)))
    ;; 根目錄查詢啟動途中收到取消，須先取得查詢物件才能釋放預約。
    (if (traceforge-git-send-starting job)
        (setf (traceforge-git-send-pending job) (cons outcome reason))
      (traceforge-git-submit--deliver job outcome reason))))

(defun traceforge-git-submit--deliver (job outcome reason)
  "整理 JOB 的 OUTCOME 和 REASON，清理後通知。"
  (when (traceforge-git-submit-active-p job)
    (let* ((inhibit-quit t)
           (lock (car (traceforge-git-send-flags job)))
           (result (append (list :outcome outcome :reason reason
                                 :output (traceforge-git-send-output job)
                                 :truncated (traceforge-git-send-truncated job))
                           (when (and (traceforge-git-send-head job) (traceforge-git-submit--trusted-p job))
                             (list :head (traceforge-git-send-head job) :rows (traceforge-git-send-rows job)))
                           (when (and lock (not (eq outcome 'committed))
                                      (ignore-errors (traceforge-git-submit--exists lock)))
                             (list :lock lock)))))
      (traceforge-git-submit--dispose job)
      (condition-case err (funcall (traceforge-git-send-callback job) result)
        ((error quit) (message "Git 提交回呼失敗。%s" (error-message-string err)))))))

(defun traceforge-git-submit--report (job problem)
  "依正式提交的結束碼與重查問題 PROBLEM 回報 JOB。"
  (let ((reason (traceforge-git-send-reason job)))
    (cond
     ((traceforge-git-send-success job)
      (traceforge-git-submit--finish job 'committed (and problem (concat "已提交，清單待更新。" problem))))
     ((and (not problem) (equal (traceforge-git-send-before job) (traceforge-git-send-head job)))
      (traceforge-git-submit--finish job 'failed reason))
     (t (traceforge-git-submit--finish job 'unknown
                                       (string-join (delq nil (list reason problem "請先檢查提交紀錄")) "。"))))))

(defun traceforge-git-submit--revoke ()
  "撤權後不再啟動 Git，已開始的正式提交等候自然結束。"
  (when-let* ((job traceforge-git-submit--current)
              ((not (traceforge-git-submit--trusted-p job))))
    (setf (traceforge-git-send-revoked job) t)
    (pcase (traceforge-git-submit-phase job)
      ('commit nil)
      ('recheck (traceforge-git-submit--report job traceforge-git-submit--trust))
      (_ (traceforge-git-submit--finish job 'failed traceforge-git-submit--trust)))))

(defun traceforge-git-submit-cancel (job)
  "只取消仍在正式提交前的 JOB。"
  (when (and (memq (traceforge-git-submit-phase job) '(status inspect trial diagnose))
             (not (traceforge-git-send-pending job)))
    (traceforge-git-submit--finish job 'cancelled "已取消提交")
    t))

(defun traceforge-git-submit--guard (job action)
  "只在 JOB 仍有效時執行 ACTION，將錯誤交給目前階段處理。"
  (when (traceforge-git-submit-active-p job)
    (condition-case err (funcall action)
      ((error quit)
       (let ((reason (error-message-string err)))
         (pcase (traceforge-git-submit-phase job)
           ('commit (traceforge-git-submit--after job nil reason))
           ('recheck (traceforge-git-submit--report job reason))
           (_ (traceforge-git-submit--finish job 'failed reason))))))))

(defun traceforge-git-submit--listed (job rows reason)
  "取得 JOB 的 ROWS 或失敗原因 REASON。"
  (when reason (user-error "%s" reason))
  (traceforge-git-submit--authorize job)
  (let ((head (traceforge-git-query-head (traceforge-git-send-query job))))
    (unless head (user-error "未取得 Git 版本"))
    (setf (traceforge-git-send-head job) head
          (traceforge-git-send-rows job) rows)
    (if (eq (traceforge-git-submit-phase job) 'recheck)
        (traceforge-git-submit--report job nil)
      (unless (equal head (traceforge-git-send-before job))
        (user-error "版本或分支已變更，請重新確認"))
      (setf (traceforge-git-send-content job)
            (traceforge-git-content-prepare (traceforge-git-send-marks job) rows (traceforge-git-send-message job)))
      (traceforge-git-submit--launch job 'inspect))))

(defun traceforge-git-submit--status (job)
  "以 JOB 的預約查詢工作樹。"
  (traceforge-git-submit--guard
   job
   (lambda ()
     (traceforge-git-submit--authorize job)
     (let ((phase (traceforge-git-submit-phase job)))
       (setf (traceforge-git-send-starting job) t)
       (unwind-protect
           (setf (traceforge-git-send-query job)
                 (traceforge-git-query-status
                  (traceforge-git-send-source job)
                  (lambda (rows reason)
                    (when (eq phase (traceforge-git-submit-phase job))
                      (traceforge-git-submit--guard
                       job (lambda () (traceforge-git-submit--listed job rows reason)))))
                  (traceforge-git-send-reservation job)))
         (setf (traceforge-git-send-starting job) nil)
         (when-let* ((result (traceforge-git-send-pending job)))
           (traceforge-git-submit--deliver job (car result) (cdr result))))))))

(defun traceforge-git-submit--after (job success reason &optional stopped)
  "記住 JOB 是否 SUCCESS 與 REASON，若 STOPPED 則稍後才重查。"
  (let ((inhibit-quit t))
    (setf (traceforge-git-send-phase job) 'recheck
          (traceforge-git-send-success job) success
          (traceforge-git-send-reason job) reason)
    (traceforge-git-submit--stop job)
    (cond
     ((not (traceforge-git-submit--trusted-p job))
      (traceforge-git-submit--report job traceforge-git-submit--trust))
     (stopped (setf (traceforge-git-send-timer job) (run-at-time 0.2 nil #'traceforge-git-submit--status job)))
     (t (traceforge-git-submit--status job)))))

(defun traceforge-git-submit-terminate (job)
  "經使用者確認後終止正式提交中的 JOB。"
  (when (eq (traceforge-git-submit-phase job) 'commit)
    (traceforge-git-submit--after job nil traceforge-git-submit--stopped t)
    t))

(defun traceforge-git-submit--check (job)
  "遇到鎖或未完成的 Git 操作時拒絕 JOB。"
  (dolist (path (traceforge-git-send-flags job))
    (when (traceforge-git-submit--exists path) (user-error "Git 操作尚未結束，請先檢查 %s" path))))

(defun traceforge-git-submit--prepare (job bytes)
  "依預查輸出 BYTES 為 JOB 準備路徑和訊息檔。"
  (setf (traceforge-git-send-flags job) (traceforge-git-command-paths bytes))
  (traceforge-git-submit--check job)
  (let ((inhibit-quit t))
    (setf (traceforge-git-send-files job) (traceforge-git-files-create (traceforge-git-send-root job) 'commit)))
  (setf (traceforge-git-send-paths job)
        (traceforge-git-files-commit (traceforge-git-send-files job) (traceforge-git-send-content job)
                                     (lambda () (traceforge-git-submit--authorize job))))
  (traceforge-git-submit--launch job 'trial))

(defun traceforge-git-submit--done (job code reason)
  "依 JOB 目前命令的 CODE、REASON 與輸出決定下一步。"
  (let* ((phase (traceforge-git-submit-phase job))
         (bytes (apply #'concat (nreverse (traceforge-git-send-parts job))))
         (success (and (not reason) (eql code 0))))
    (when (memq phase '(commit diagnose))
      (setf (traceforge-git-send-output job)
            (replace-regexp-in-string (rx (not (in "\1-\U0010ffff"))) "�"
                                      (decode-coding-string bytes 'utf-8-unix) t t)))
    (if (eq phase 'commit)
        (traceforge-git-submit--after job success (unless success (or reason (format "Git 提交失敗，結束碼 %s" code))))
      (traceforge-git-submit--stop job)
      (traceforge-git-submit--authorize job)
      (when reason (user-error "%s" reason))
      (pcase phase
        ('inspect
         (unless success (user-error "Git 預查失敗，結束碼 %s" code))
         (traceforge-git-submit--prepare job bytes))
        ('trial
         (cond
          (success
           (traceforge-git-command-verify (traceforge-git-send-marks job) bytes)
           (traceforge-git-submit--launch job 'commit))
          ((eql code 1) (user-error "勾選的檔案沒有可提交的內容，請重新整理"))
          (t (traceforge-git-submit--launch job 'diagnose))))
        ('diagnose (user-error "Git 試跑失敗，請檢查輸出"))))))

(defun traceforge-git-submit--receive (job phase bytes)
  "累積 JOB 在 PHASE 的 BYTES，診斷與正式提交只保留尾端。"
  (when (eq phase (traceforge-git-submit-phase job))
    (if (memq phase '(commit diagnose))
        (let* ((limit traceforge-git-submit--limit)
               (previous (car (traceforge-git-send-parts job)))
               (excess (- (+ (length previous) (length bytes)) limit)))
          (when (> excess 0) (setf (traceforge-git-send-truncated job) t))
          (setf (traceforge-git-send-parts job)
                (list (cond ((>= (length bytes) limit) (substring bytes (- limit)))
                            ((> excess 0) (concat (substring previous excess) bytes))
                            (t (concat previous bytes))))))
      (if (> (cl-incf (traceforge-git-send-size job) (length bytes))
             (if (eq phase 'inspect) traceforge-git-submit--limit 4194304))
          (traceforge-git-submit--finish job 'failed "Git 輸出超過限制")
        (push bytes (traceforge-git-send-parts job))))))

(defun traceforge-git-submit--launch (job phase)
  "核對 JOB 的授權和暫存檔後啟動 PHASE。"
  (let* ((root (traceforge-git-send-root job))
         (settings (traceforge-git-command-settings phase (traceforge-git-send-paths job)))
         (request (traceforge-run-console-prepare
                   (append settings (list :program (traceforge-git-send-program job) :directory root :binary t
                                          :consume (lambda (bytes) (traceforge-git-submit--receive job phase bytes))))
                   (traceforge-git-send-source job))))
    (unless (file-exists-p (expand-file-name ".git" root)) (user-error "找不到本次提交的 Git 儲存庫"))
    (when (eq phase 'commit) (traceforge-git-submit--check job))
    (unless (eq phase 'inspect) (traceforge-git-files-verify (traceforge-git-send-files job)))
    (traceforge-git-submit--authorize job)
    (setf (traceforge-git-send-owner job) (generate-new-buffer " *Git submit*"))
    (with-current-buffer (traceforge-git-send-owner job)
      (setq-local kill-buffer-query-functions (list (lambda () nil)))
      ;; 正式命令啟動途中即使報錯，也可能已經改變 HEAD。
      (when (eq phase 'commit)
        (setf (traceforge-git-send-rows job) nil (traceforge-git-send-head job) nil))
      (setf (traceforge-git-send-phase job) phase)
      (traceforge-run-console-start
       request (lambda (code reason)
                 (when (eq phase (traceforge-git-submit-phase job))
                   (traceforge-git-submit--guard job (lambda () (traceforge-git-submit--done job code reason)))))))))

(defun traceforge-git-submit--copy (marks)
  "保留 MARKS 已勾選的路徑、原名及狀態副本。"
  (let ((copy (traceforge-git-marks-create)))
    (dolist (row (traceforge-git-marks-selected marks))
      (traceforge-git-marks-add
       copy (make-traceforge-git-entry :path (copy-sequence (traceforge-git-entry-path row))
                                       :original (copy-sequence (traceforge-git-entry-original row))
                                       :xy (copy-sequence (traceforge-git-entry-xy row))) nil))
    (unless (zerop (traceforge-git-marks-count marks)) (traceforge-git-marks-toggle copy 'changes))
    (unless (= (traceforge-git-marks-count marks) (traceforge-git-marks-count copy)) (user-error "勾選已失效"))
    copy))

(defun traceforge-git-submit-start (source head marks message callback)
  "以 SOURCE、HEAD、MARKS、MESSAGE 啟動提交，交由 CALLBACK 接收結果。"
  (unless (and (functionp callback) (consp head) (stringp message)) (user-error "提交參數不完整"))
  (let* ((root (traceforge-workbench-root))
         (token (traceforge-trust-ui-session))
         (job (make-traceforge-git-send :root root :token token :source (copy-sequence source)
                                        :before (cons (copy-sequence (car head)) (copy-sequence (cdr head)))
                                        :marks (traceforge-git-submit--copy marks)
                                        :message (copy-sequence message) :callback callback)))
    (setf (traceforge-git-send-reservation job) (traceforge-git-query-reserve))
    (condition-case err
        (progn
          (traceforge-git-query-authorize root token)
          (setf (traceforge-git-send-program job) (traceforge-git-query-program root))
          (traceforge-git-query-load source 'traceforge-git-marks 'traceforge-git-marks-create)
          (traceforge-git-query-load source 'traceforge-git-patch 'traceforge-git-patch-prepare)
          (traceforge-git-query-load source 'traceforge-git-files 'traceforge-git-files-commit)
          (traceforge-git-query-load source 'traceforge-git-content 'traceforge-git-content-prepare)
          (traceforge-git-query-load source 'traceforge-git-command 'traceforge-git-command-settings)
          (traceforge-git-query-authorize root token)
          (add-hook 'kill-emacs-hook #'traceforge-git-submit--shutdown -10)
          (add-hook 'traceforge-trust-ui-session-hook #'traceforge-git-submit--revoke)
          (setf (traceforge-git-send-timer job) (run-at-time 0 nil #'traceforge-git-submit--status job))
          (setq traceforge-git-submit--current job))
      ((error quit)
       (traceforge-git-submit--dispose job)
       (signal (car err) (cdr err))))))

(provide 'traceforge-git-submit)
;;; traceforge-git-submit.el ends here
