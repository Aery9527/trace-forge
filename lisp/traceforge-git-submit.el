;;; traceforge-git-submit.el --- 非同步加入與提交 Git 變更 -*- lexical-binding: t; -*-
(require 'traceforge-git-marks)

(declare-function traceforge-git-content-add "traceforge-git-content" (before rows))
(declare-function traceforge-git-content-stage "traceforge-git-content" (before rows message))
(declare-function traceforge-git-content-added "traceforge-git-content" (before rows))
(declare-function traceforge-git-content-encode "traceforge-git-content" (paths message))
(declare-function traceforge-git-files-add "traceforge-git-files" (temp bytes authorize))
(declare-function traceforge-git-files-check "traceforge-git-files" (source root temp))
(declare-function traceforge-git-files-checked "traceforge-git-files" (bytes paths))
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
  "一次加入或提交的輸入副本、目前階段與待交付的結果。"
  root token source program before marks message selected callback reservation
  (phase 'status) (step 0) staged cancel-next timer query starting pending owner flags content files paths
  (size 0) parts (output "") truncated head rows success reason revoked)

(defvar traceforge-git-submit--current nil)
(defconst traceforge-git-submit--limit 65536)
(defconst traceforge-git-submit--trust "專案信任已失效")
(defconst traceforge-git-submit--stopped "已由使用者終止")

(defun traceforge-git-submit-active-p (job)
  "JOB 是否為目前執行的加入或提交。"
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
    (when-let* ((timer (traceforge-git-send-timer job)))
      (cancel-timer timer)
      (setf (traceforge-git-send-timer job) nil))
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

(defun traceforge-git-submit--mixed-result (job outcome trusted)
  "只為混合提交補上 JOB 的加入結果與 OUTCOME 不明的來源，TRUSTED 為空時不附勾選。"
  (let ((staged (traceforge-git-send-staged job)) (marks (traceforge-git-send-marks job)))
    (append (when staged (list :staged t))
            (when (and staged trusted marks) (list :marks marks))
            (when (and (eq outcome 'unknown)
                       (or staged (and marks (traceforge-git-send-selected job))))
              (list :unknown-source (if staged 'commit 'add))))))

(defun traceforge-git-submit--deliver (job outcome reason)
  "整理 JOB 的 OUTCOME 和 REASON，清理後通知。"
  (when (traceforge-git-submit-active-p job)
    (let* ((inhibit-quit t)
           (lock (car (traceforge-git-send-flags job)))
           (trusted (traceforge-git-submit--trusted-p job))
           (detail (if (and (traceforge-git-send-staged job) (not (eq outcome 'committed)))
                       (concat reason "。檔案已加入暫存區") reason))
           (result (append (list :outcome outcome :reason detail
                                 :output (traceforge-git-send-output job)
                                 :truncated (traceforge-git-send-truncated job))
                           (traceforge-git-submit--mixed-result job outcome trusted)
                           (when (and (traceforge-git-send-head job) trusted)
                             (list :head (traceforge-git-send-head job) :rows (traceforge-git-send-rows job)))
                           (when (and lock (not (memq outcome '(committed added)))
                                      (ignore-errors (traceforge-git-submit--exists lock)))
                             (list :lock lock)))))
      (traceforge-git-submit--dispose job)
      (condition-case err (funcall (traceforge-git-send-callback job) result)
        ((error quit) (message "Git 提交回呼失敗。%s" (error-message-string err)))))))

(defun traceforge-git-submit--row-state (row)
  "將重查的 ROW 分為已加入、未加入或無法判定。"
  (cond
   ((equal "??" (traceforge-git-entry-xy row)) 'failed)
   ((and (not (traceforge-git-entry-limited row))
         (member (traceforge-git-entry-xy row) '("A." "AM" "R." "RM"))) 'added)
   (t 'unknown)))

(defun traceforge-git-submit--added-state (selected rows)
  "確認 SELECTED 在重查 ROWS 中各有一筆相同類型的狀態。"
  (let ((wanted (make-hash-table :test #'equal :size (length selected))) result)
    (dolist (row selected) (puthash (traceforge-git-entry-path row) 'pending wanted))
    (dolist (row rows)
      (let* ((path (traceforge-git-entry-path row)) (state (gethash path wanted)))
        (when state
          (puthash path (if (eq state 'pending) (traceforge-git-submit--row-state row) 'unknown) wanted))))
    (maphash (lambda (_path state)
               (setq result (if (or (not result) (eq state result)) state 'unknown)))
             wanted)
    result))

(defun traceforge-git-submit--continue (job)
  "在 JOB 加入成功後，仍用同一份預約核對勾選並準備提交。"
  (let ((before (traceforge-git-send-marks job))
        (rows (traceforge-git-send-rows job)))
    ;; 先離開重查，避免準備下一步的錯誤沿用加入命令的成功狀態。
    (setf (traceforge-git-send-phase job) 'inspect
          (traceforge-git-send-success job) nil
          (traceforge-git-send-reason job) nil
          (traceforge-git-send-staged job) t
          (traceforge-git-send-selected job) nil
          (traceforge-git-send-marks job) nil)
    (traceforge-git-query-cleanup (traceforge-git-send-files job))
    (setf (traceforge-git-send-files job) nil
          (traceforge-git-send-paths job) nil)
    (traceforge-git-submit--authorize job)
    (let ((result (traceforge-git-content-added before rows)))
      (setf (traceforge-git-send-marks job) (car result))
      (if (traceforge-git-send-cancel-next job)
          (traceforge-git-submit--finish job 'cancelled "已取消提交")
        (setf (traceforge-git-send-content job)
              (traceforge-git-content-encode (cdr result) (traceforge-git-send-message job)))
        (traceforge-git-submit--launch job 'inspect)))))

(defun traceforge-git-submit--added (job problem)
  "即使 JOB 失敗也可能已有部分寫入，依重查與 PROBLEM 回報。"
  (let* ((reason (traceforge-git-send-reason job))
         (state (and (not problem)
                     (equal (traceforge-git-send-before job) (traceforge-git-send-head job))
                     (traceforge-git-submit--added-state (traceforge-git-send-selected job)
                                                        (traceforge-git-send-rows job)))))
    (cond
     ((and (eq state 'added) (traceforge-git-send-success job))
      (if (traceforge-git-send-marks job)
          (traceforge-git-submit--continue job)
        (traceforge-git-submit--finish job 'added nil)))
     ((eq state 'failed)
      (traceforge-git-submit--finish job 'failed (or reason "所選檔案仍未追蹤")))
     (t (traceforge-git-submit--finish job 'unknown
                                       (string-join (delq nil (list reason problem "請檢查暫存區")) "。"))))))

(defun traceforge-git-submit--report (job problem)
  "依 JOB 寫入用途解讀重查結果或 PROBLEM。"
  (if (traceforge-git-send-selected job)
      (traceforge-git-submit--added job problem)
    (traceforge-git-submit--committed job problem)))

(defun traceforge-git-submit--committed (job problem)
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
  "撤權後不再啟動 Git，已開始的寫入等候自然結束。"
  (when-let* ((job traceforge-git-submit--current)
              ((not (traceforge-git-submit--trusted-p job))))
    (setf (traceforge-git-send-revoked job) t)
    (pcase (traceforge-git-submit-phase job)
      ((or 'commit 'add) nil)
      ('recheck (traceforge-git-submit--report job traceforge-git-submit--trust))
      (_ (traceforge-git-submit--finish job 'failed traceforge-git-submit--trust)))))

(defun traceforge-git-submit-cancel (job)
  "取消 JOB 的寫入前作業，加入結果重查中則只取消後續提交。"
  (when-let* ((phase (traceforge-git-submit-phase job))
              ((not (traceforge-git-send-pending job))))
    (cond
     ((memq phase '(status inspect check trial diagnose))
      (traceforge-git-submit--finish job 'cancelled (if (traceforge-git-send-marks job) "已取消提交" "已取消加入"))
      t)
     ((and (eq phase 'recheck) (traceforge-git-send-selected job) (traceforge-git-send-marks job))
      (setf (traceforge-git-send-cancel-next job) t)))))

(defun traceforge-git-submit--guard (job action)
  "只在 JOB 仍有效時執行 ACTION，將錯誤交給目前階段處理。"
  (when (traceforge-git-submit-active-p job)
    (condition-case err (funcall action)
      ((error quit)
       (let ((reason (error-message-string err)))
         (pcase (traceforge-git-submit-phase job)
           ((or 'commit 'add) (traceforge-git-submit--after job nil reason))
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
      (let ((marks (traceforge-git-send-marks job)) (message (traceforge-git-send-message job)))
        (setf (traceforge-git-send-content job)
              (cond
               ((not marks) (traceforge-git-content-add (traceforge-git-send-selected job) rows))
               ((eq (traceforge-git-marks-state marks 'untracked) 'all)
                (let ((plan (traceforge-git-content-stage marks rows message)))
                  (setf (traceforge-git-send-selected job) (car plan))
                  (cdr plan)))
               (t (traceforge-git-content-prepare marks rows message)))))
      (traceforge-git-submit--launch job 'inspect))))

(defun traceforge-git-submit--current-step-p (job phase step)
  "確認 JOB 仍在 PHASE 的同一次 STEP，不接受第一輪遲到的事件。"
  (and (eq phase (traceforge-git-submit-phase job))
       (= step (traceforge-git-send-step job))))

(defun traceforge-git-submit--status (job)
  "以 JOB 的預約查詢工作樹。"
  (traceforge-git-submit--guard
   job
   (lambda ()
     (traceforge-git-submit--authorize job)
     (let ((phase (traceforge-git-submit-phase job)) (step (cl-incf (traceforge-git-send-step job))))
       (setf (traceforge-git-send-starting job) t)
       (unwind-protect
           (setf (traceforge-git-send-query job)
                 (traceforge-git-query-status
                  (traceforge-git-send-source job)
                  (lambda (rows reason)
                    (when (traceforge-git-submit--current-step-p job phase step)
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
  "經使用者確認後終止正在寫入的 JOB。"
  (when (memq (traceforge-git-submit-phase job) '(commit add))
    (traceforge-git-submit--after job nil traceforge-git-submit--stopped t)
    t))

(defun traceforge-git-submit--timeout (job)
  "只有仍在核對加入路徑的 JOB 可以因檢查逾時而停止。"
  (when (eq (traceforge-git-submit-phase job) 'check)
    (traceforge-git-submit--finish job 'failed "Git 加入前的路徑檢查逾時")))

(defun traceforge-git-submit--check (job)
  "遇到鎖或未完成的 Git 操作時拒絕 JOB。"
  (dolist (path (traceforge-git-send-flags job))
    (when (traceforge-git-submit--exists path) (user-error "Git 操作尚未結束，請先檢查 %s" path))))

(defun traceforge-git-submit--prepare (job bytes)
  "依預查輸出 BYTES 為 JOB 準備加入或提交檔案。"
  (setf (traceforge-git-send-flags job) (traceforge-git-command-paths bytes))
  (traceforge-git-submit--check job)
  (let ((adding (traceforge-git-send-selected job))
        (authorize (lambda () (traceforge-git-submit--authorize job))))
    (let ((inhibit-quit t))
      (setf (traceforge-git-send-files job)
            (traceforge-git-files-create (traceforge-git-send-root job) (if adding 'add 'commit))))
    (setf (traceforge-git-send-paths job)
          (funcall (if adding #'traceforge-git-files-add #'traceforge-git-files-commit)
                   (traceforge-git-send-files job) (traceforge-git-send-content job) authorize))
    (traceforge-git-submit--launch job (if adding 'check 'trial))))

(defun traceforge-git-submit--done (job code reason)
  "依 JOB 目前命令的 CODE、REASON 與輸出決定下一步。"
  (let* ((phase (traceforge-git-submit-phase job))
         (bytes (apply #'concat (nreverse (traceforge-git-send-parts job))))
         (success (and (not reason) (eql code 0))))
    (when (memq phase '(commit add diagnose))
      (setf (traceforge-git-send-output job)
            (replace-regexp-in-string (rx (not (in "\1-\U0010ffff"))) "�"
                                      (decode-coding-string bytes 'utf-8-unix) t t)))
    (if (memq phase '(commit add))
        (let ((action (if (eq phase 'add) "加入" "提交")))
          (traceforge-git-submit--after job success
                                       (unless success (or reason (format "Git %s失敗，結束碼 %s" action code)))))
      (traceforge-git-submit--stop job)
      (traceforge-git-submit--authorize job)
      (when reason (user-error "%s" reason))
      (traceforge-git-submit--advance job code bytes))))

(defun traceforge-git-submit--advance (job code bytes)
  "核對 JOB 準備階段的 CODE 與 BYTES，決定下一個命令。"
  (pcase (traceforge-git-submit-phase job)
    ('inspect
     (unless (eql code 0) (user-error "Git 預查失敗，結束碼 %s" code))
     (traceforge-git-submit--prepare job bytes))
    ('check
     (unless (eql code 0) (user-error "Git 加入前的路徑檢查失敗，結束碼 %s" code))
     (traceforge-git-files-checked bytes (mapcar #'traceforge-git-entry-path (traceforge-git-send-selected job)))
     (traceforge-git-submit--launch job 'add))
    ('trial
     (cond
      ((eql code 0)
       (traceforge-git-command-verify (traceforge-git-send-marks job) bytes)
       (traceforge-git-submit--launch job 'commit))
      ((eql code 1) (user-error "勾選的檔案沒有可提交的內容，請重新整理"))
      (t (traceforge-git-submit--launch job 'diagnose))))
    ('diagnose (user-error "Git 試跑失敗，請檢查輸出"))))

(defun traceforge-git-submit--receive (job phase bytes)
  "累積 JOB 在 PHASE 的 BYTES，診斷與寫入命令只保留尾端。"
  (when (eq phase (traceforge-git-submit-phase job))
    (if (memq phase '(commit add diagnose))
        (let* ((limit traceforge-git-submit--limit)
               (previous (car (traceforge-git-send-parts job)))
               (excess (- (+ (length previous) (length bytes)) limit)))
          (when (> excess 0) (setf (traceforge-git-send-truncated job) t))
          (setf (traceforge-git-send-parts job)
                (list (cond ((>= (length bytes) limit) (substring bytes (- limit)))
                            ((> excess 0) (concat (substring previous excess) bytes))
                            (t (concat previous bytes))))))
      (if (> (cl-incf (traceforge-git-send-size job) (length bytes))
             (if (memq phase '(inspect check)) traceforge-git-submit--limit 4194304))
          (traceforge-git-submit--finish job 'failed "Git 輸出超過限制")
        (push bytes (traceforge-git-send-parts job))))))

(defun traceforge-git-submit--settings (job phase)
  "依 JOB 的 PHASE 準備路徑檢查或 Git 命令。"
  (let ((root (traceforge-git-send-root job)))
    (if (eq phase 'check)
        (let ((request (traceforge-git-files-check (traceforge-git-send-source job) root
                                                   (traceforge-git-send-files job))))
          (plist-put request :unset-environment (traceforge-git-query-excluded (plist-get request :environment))))
      (append (traceforge-git-command-settings phase (traceforge-git-send-paths job))
              (list :program (traceforge-git-send-program job) :directory root)))))

(defun traceforge-git-submit--launch (job phase)
  "核對 JOB 的授權和暫存檔後啟動 PHASE。"
  (let* ((root (traceforge-git-send-root job))
         (step (cl-incf (traceforge-git-send-step job)))
         (settings (traceforge-git-submit--settings job phase))
         (request (traceforge-run-console-prepare
                   (append settings (list :binary t
                                          :consume (lambda (bytes)
                                                     (when (traceforge-git-submit--current-step-p job phase step)
                                                       (traceforge-git-submit--receive job phase bytes)))))
                   (traceforge-git-send-source job))))
    (unless (file-exists-p (expand-file-name ".git" root)) (user-error "找不到本次操作的 Git 儲存庫"))
    (when (memq phase '(commit add)) (traceforge-git-submit--check job))
    (unless (eq phase 'inspect) (traceforge-git-files-verify (traceforge-git-send-files job)))
    (traceforge-git-submit--authorize job)
    (setf (traceforge-git-send-owner job) (generate-new-buffer " *Git submit*"))
    (with-current-buffer (traceforge-git-send-owner job)
      (setq-local kill-buffer-query-functions (list (lambda () nil)))
      (when (eq phase 'check)
        (setf (traceforge-git-send-timer job) (run-at-time 30 nil #'traceforge-git-submit--timeout job)))
      ;; 正式命令啟動途中即使報錯，也可能已經改變 HEAD 或暫存區。
      (when (memq phase '(commit add))
        (setf (traceforge-git-send-rows job) nil (traceforge-git-send-head job) nil))
      (when (memq phase '(commit diagnose))
        (setf (traceforge-git-send-output job) "" (traceforge-git-send-truncated job) nil))
      (setf (traceforge-git-send-phase job) phase)
      (traceforge-run-console-start
       request (lambda (code reason)
                 (when (traceforge-git-submit--current-step-p job phase step)
                   (traceforge-git-submit--guard job (lambda () (traceforge-git-submit--done job code reason)))))))))

(defun traceforge-git-submit--copy (marks)
  "保留 MARKS 已勾選的路徑、原名及狀態副本。"
  (let ((copy (traceforge-git-marks-create)))
    (dolist (row (traceforge-git-marks-selected marks))
      (traceforge-git-marks-add copy (traceforge-git-submit--copy-entry row) nil))
    (dolist (group '(changes untracked))
      (when (eq 'none (traceforge-git-marks-state copy group))
        (traceforge-git-marks-toggle copy group)))
    (unless (= (traceforge-git-marks-count marks) (traceforge-git-marks-count copy)) (user-error "勾選已失效"))
    copy))

(defun traceforge-git-submit-start (source head marks message callback)
  "以 SOURCE、HEAD、MARKS、MESSAGE 啟動提交，交由 CALLBACK 接收結果。"
  (unless (and (functionp callback) (consp head) (stringp message)) (user-error "提交參數不完整"))
  (let ((job (traceforge-git-submit--job source head callback)))
    (setf (traceforge-git-send-marks job) (traceforge-git-submit--copy marks)
          (traceforge-git-send-message job) (copy-sequence message))
    (traceforge-git-submit--start job)))

(defun traceforge-git-submit--copy-entry (row)
  "複製 ROW 中加入或提交前須重新核對的欄位。"
  (make-traceforge-git-entry :path (copy-sequence (traceforge-git-entry-path row))
                             :xy (copy-sequence (traceforge-git-entry-xy row))
                             :original (copy-sequence (traceforge-git-entry-original row))
                             :limited (traceforge-git-entry-limited row)))

(defun traceforge-git-submit-add (source head selected callback)
  "以 SOURCE、HEAD、SELECTED 啟動加入，交由 CALLBACK 接收結果。"
  (unless (and (functionp callback) (consp head) (consp selected)) (user-error "請先選取未追蹤檔案"))
  (let ((job (traceforge-git-submit--job source head callback)))
    (setf (traceforge-git-send-selected job) (mapcar #'traceforge-git-submit--copy-entry selected))
    (traceforge-git-submit--start job)))

(defun traceforge-git-submit--job (source head callback)
  "取得 SOURCE、HEAD、CALLBACK 對應的專案、信任與版本快照。"
  (make-traceforge-git-send :root (traceforge-workbench-root) :token (traceforge-trust-ui-session)
                             :source (copy-sequence source) :callback callback
                             :before (cons (copy-sequence (car head)) (copy-sequence (cdr head)))))

(defun traceforge-git-submit--start (job)
  "保留查詢位置並核對來源後排定 JOB。"
  (let ((root (traceforge-git-send-root job))
        (source (traceforge-git-send-source job))
        (token (traceforge-git-send-token job)))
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
