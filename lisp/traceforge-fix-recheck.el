;;; traceforge-fix-recheck.el --- 重新確認未開啟文件的快速修正 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-workbench)
(require 'traceforge-trust-ui)
(require 'traceforge-lsp)
(require 'traceforge-lsp-query)
(require 'traceforge-edit-targets)
(require 'traceforge-edit-response)
(require 'traceforge-workspace-edit)

(declare-function eglot-path-to-uri "eglot" (path &rest options))

(cl-defstruct traceforge-fix-request
  "重新取得第一次解析的建議所需的資訊。"
  action                                ; 必填，清單中選定的項目。
  suggestion                            ; 必填，含第一次快照的文字修改。
  verify                                ; 必填，只核對原操作，不改變階段。
  diagnostic                            ; 原補查診斷，省略時查詢來源位置與選區。
  progress)                             ; 可省略，接收目前階段的函式。

(defun traceforge-fix-recheck-plain-p (item)
  "只接受未停用且不帶命令的 ITEM。"
  (and (plistp item) (not (plist-get item :disabled)) (not (plist-get item :command))))

(defun traceforge-fix-recheck-resolved-p (action result)
  "判斷 RESULT 是否為選定的 ACTION 所提供的文字修改。"
  (and (traceforge-fix-recheck-plain-p result)
       (equal (plist-get result :title) (plist-get action :title))
       (or (not (plist-member result :kind))
           (equal (plist-get result :kind) (plist-get action :kind)))
       (plist-get result :edit) (plistp (plist-get result :edit))))

(cl-defstruct (traceforge-recheck (:conc-name traceforge-rc-))
  "一輪背景開檔和兩次服務要求。"
  scope request callback source phase cancel tabs snapshots)

(defvar traceforge-fix-recheck--active nil "尚未交付的重查。")

(defun traceforge-fix-recheck--accept (scope request callback)
  "接手前核對 SCOPE、REQUEST 與 CALLBACK。"
  (when traceforge-fix-recheck--active (user-error "仍在重新查詢快速修正"))
  (unless (and (functionp callback) (traceforge-fix-request-p request)
               (functionp (traceforge-fix-request-verify request))
               (or (null (traceforge-fix-request-progress request))
                   (functionp (traceforge-fix-request-progress request)))
               (plistp (traceforge-fix-request-action request))
               (traceforge-fix-request-action request)
               (traceforge-source-edit-p (traceforge-fix-request-suggestion request)))
    (user-error "請提供快速修正項目、建議與核對及接收函式"))
  (traceforge-edit-targets-verify scope)
  (unless (eq (current-buffer) (window-buffer)) (user-error "請從原分頁重查快速修正")))

(defun traceforge-fix-recheck--end (job item reason)
  "結束 JOB 後只交付一次 ITEM 或 REASON。取消時兩者皆空。"
  (when (eq job traceforge-fix-recheck--active)
    (setq traceforge-fix-recheck--active nil)
    (remove-hook 'post-command-hook #'traceforge-fix-recheck--check)
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-fix-recheck--stop)
    (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-fix-recheck--trust)
    (when-let* ((cancel (traceforge-rc-cancel job))) (funcall cancel))
    (when (or item reason)
      (funcall (traceforge-rc-callback job) item reason))))

(defun traceforge-fix-recheck--run (job action)
  "從來源執行 JOB 的 ACTION，失敗時只結束目前這一輪。"
  (when (eq job traceforge-fix-recheck--active)
    (condition-case err
        (with-current-buffer (traceforge-rc-source job) (funcall action))
      ((error quit) (traceforge-fix-recheck--end job nil (error-message-string err))))))

(defun traceforge-fix-recheck--needed-p (files snapshots)
  "只為 FILES 中沒有 SNAPSHOTS 且尚未開啟的目標重查。"
  (let* ((known (mapcar #'traceforge-edit-snapshot-file snapshots))
         (missing (seq-remove (lambda (file) (member-ignore-case file known)) files))
         (open (delq nil (mapcar #'buffer-file-name (traceforge-workbench-tabs)))))
    (and missing (not (seq-some (lambda (file) (member-ignore-case file open)) missing)))))

(defun traceforge-fix-recheck--verify (job)
  "核對 JOB 操作、來源、選區與可編輯狀態。"
  (traceforge-edit-targets-verify (traceforge-rc-scope job))
  (funcall (traceforge-fix-request-verify (traceforge-rc-request job)))
  (unless (equal (car (traceforge-rc-snapshots job))
                 (traceforge-edit-response-snapshot (current-buffer)))
    (user-error "快速修正來源版本已改變")))

(defun traceforge-fix-recheck--check ()
  "每次命令後檢查重查是否仍有效。"
  (when-let* ((job traceforge-fix-recheck--active))
    (traceforge-fix-recheck--run job (lambda () (traceforge-fix-recheck--verify job)))))

(defun traceforge-fix-recheck--stop ()
  "停用工作台時清除等待。"
  (when-let* ((job traceforge-fix-recheck--active))
    (traceforge-fix-recheck--end job nil "工作台已停用")))

(defun traceforge-fix-recheck--trust ()
  "原信任期間已結束。"
  (when-let* ((job traceforge-fix-recheck--active))
    (traceforge-fix-recheck--end job nil "專案信任狀態已改變")))

(defun traceforge-fix-recheck--advance (job phase)
  "回報 JOB 即將進入 PHASE，確認通知期間沒有被取消。"
  (setf (traceforge-rc-phase job) phase)
  (when-let* ((progress (traceforge-fix-request-progress (traceforge-rc-request job))))
    (funcall progress phase))
  (eq job traceforge-fix-recheck--active))

(defun traceforge-fix-recheck--target (job tab capture)
  "核對 JOB 目標 TAB。僅在重查同步後以 CAPTURE 補入原本缺少的快照。"
  (let* ((file (buffer-file-name tab))
         (matches (seq-filter (lambda (snap)
                                (string-equal-ignore-case file (traceforge-edit-snapshot-file snap)))
                              (traceforge-rc-snapshots job)))
         (server (traceforge-lsp-server)))
    (unless (and (memq tab (traceforge-workbench-tabs))
                 (eq server (with-current-buffer tab (traceforge-lsp-server))))
      (user-error "%s 分頁或服務已改變" file))
    (cond
     (matches
      (unless (and (length= matches 1) (equal (car matches) (traceforge-edit-response-snapshot tab)))
        (user-error "%s 分頁或版本已變動" file)))
     (capture
      (push (traceforge-edit-response-snapshot tab) (cdr (traceforge-rc-snapshots job)))))))

(defun traceforge-fix-recheck--targets (job &optional capture)
  "核對 JOB 的來源和全部目標。CAPTURE 表示記錄剛同步的新目標。"
  (traceforge-fix-recheck--verify job)
  (dolist (tab (traceforge-rc-tabs job))
    (traceforge-fix-recheck--target job tab capture)))

(defun traceforge-fix-recheck--candidate (action raw)
  "在 RAW 選出唯一與 ACTION 同名同種類且可供解析的項目。"
  (unless (vectorp raw) (user-error "沒有可重新解析的快速修正"))
  (let* ((matches (seq-filter
                   (lambda (item)
                     (and (plistp item)
                          (equal (plist-get item :title) (plist-get action :title))
                          (equal (plist-get item :kind) (plist-get action :kind))))
                   raw))
         (item (and (length= matches 1) (car matches))))
    (unless (and item (traceforge-fix-recheck-plain-p item) (not (plist-get item :edit)))
      (user-error "無法確認唯一的快速修正，請重新選取"))
    item))

(defun traceforge-fix-recheck--resolve (job action)
  "向原服務要求解析 JOB 重查所得的 ACTION。"
  (when (traceforge-fix-recheck--advance job 'resolve)
    (let* ((receive (traceforge-fix-recheck--receive job 'resolve))
           (sent (traceforge-lsp-query-resolve-action action #'traceforge-lsp-server receive)))
      (when (eq job traceforge-fix-recheck--active)
        (traceforge-fix-recheck--watch job receive sent)))))

(defun traceforge-fix-recheck--deliver (job raw coding)
  "確認 JOB 兩次完整修改一致，交付第二次的 RAW、CODING 與補齊的快照。"
  (let* ((request (traceforge-rc-request job))
         (original (traceforge-fix-request-suggestion request))
         (item (copy-traceforge-source-edit original)))
    (unless (and (traceforge-fix-recheck-resolved-p (traceforge-fix-request-action request) raw)
                 (equal (plist-get raw :edit) (traceforge-source-edit-raw original)))
      (user-error "快速修正內容已改變，請重新選取"))
    (setf (traceforge-source-edit-raw item) (plist-get raw :edit)
          (traceforge-source-edit-coding item) coding
          (traceforge-source-edit-peers item) (vconcat (cdr (traceforge-rc-snapshots job))))
    (traceforge-fix-recheck--end job item nil)))

(defun traceforge-fix-recheck--answer (job reply)
  "確認 JOB 收到的 REPLY 無誤，依階段解析或交付。"
  (pcase-let* ((`(,raw ,coding ,reason) reply)
               (request (traceforge-rc-request job))
               (item (traceforge-fix-request-suggestion request)))
    (when reason
      (let ((text (if (plistp reason) (plist-get reason :message) reason)))
        (user-error "%s" (if (stringp text) text "快速修正重查失敗"))))
    (unless (eq coding (traceforge-source-edit-coding item))
      (user-error "重查的欄位編碼已改變"))
    (if (eq (traceforge-rc-phase job) 'query)
        (traceforge-fix-recheck--resolve
         job (traceforge-fix-recheck--candidate (traceforge-fix-request-action request) raw))
      (traceforge-fix-recheck--deliver job raw coding))))

(defun traceforge-fix-recheck--receive (job phase)
  "只有 JOB 的 PHASE 可接收這次查詢或解析的結果。"
  (lambda (raw coding reason)
    (when (eq phase (traceforge-rc-phase job))
      (traceforge-fix-recheck--run
       job (lambda ()
             (setf (traceforge-rc-cancel job) nil)
             (traceforge-fix-recheck--targets job)
             (traceforge-fix-recheck--answer job (list raw coding reason)))))))

(defun traceforge-fix-recheck--watch (job receive sent)
  "為 JOB 已送出的 SENT 要求監聽 RECEIVE 失效，僅撤銷該次要求。"
  (let ((lost (lambda () (traceforge-fix-recheck--end job nil "快速修正重查失效"))))
    (setf (traceforge-rc-cancel job)
          (or (and sent (traceforge-lsp-query-watch receive lost))
              (user-error "快速修正重查失效")))))

(defun traceforge-fix-recheck--query (job)
  "依 JOB 保留的原診斷或原位置重查一次。"
  (traceforge-fix-recheck--targets job)
  (when (traceforge-fix-recheck--advance job 'query)
    (let* ((diag (traceforge-fix-request-diagnostic (traceforge-rc-request job)))
           (receive (traceforge-fix-recheck--receive job 'query))
           (sent (if diag
                     (traceforge-lsp-query-fix-error diag #'traceforge-lsp-server receive)
                   (traceforge-lsp-query-request 'quickfix #'traceforge-lsp-server receive))))
      (when (eq job traceforge-fix-recheck--active)
        (traceforge-fix-recheck--watch job receive sent)
        (traceforge-fix-recheck--targets job t)))))

(defun traceforge-fix-recheck--prepared (job tabs reason)
  "接收 JOB 的目標分頁 TABS 或準備失敗的 REASON。"
  (when (eq (traceforge-rc-phase job) 'prepare)
    (traceforge-fix-recheck--run
     job (lambda ()
           (when reason (user-error "%s" reason))
           (setf (traceforge-rc-tabs job) tabs)
           (traceforge-fix-recheck--query job)))))

(defun traceforge-fix-recheck--prepare (job files)
  "先核對 JOB，將整批 FILES 交給背景目標準備。"
  (add-hook 'post-command-hook #'traceforge-fix-recheck--check)
  (add-hook 'traceforge-workbench-stop-hook #'traceforge-fix-recheck--stop -99)
  (add-hook 'traceforge-trust-ui-session-hook #'traceforge-fix-recheck--trust -99)
  (traceforge-fix-recheck--verify job)
  (when (traceforge-fix-recheck--advance job 'prepare)
    (traceforge-edit-targets-prepare
     (traceforge-rc-scope job) files
     (lambda (tabs reason) (traceforge-fix-recheck--prepared job tabs reason)))))

(defun traceforge-fix-recheck--begin (job)
  "驗證 JOB 的完整修改，判斷是否需要準備目標。"
  (let* ((request (traceforge-rc-request job))
         (item (traceforge-fix-request-suggestion request))
         (changes (traceforge-edit-response-parse
                   (traceforge-source-edit-raw item) (eglot-path-to-uri buffer-file-name)
                   (traceforge-source-edit-coding item)))
         (files (traceforge-edit-response-files changes)))
    (if (and (not (plist-get (traceforge-fix-request-action request) :edit))
             (traceforge-fix-recheck--needed-p files (traceforge-rc-snapshots job)))
        (traceforge-fix-recheck--prepare job files)
      (traceforge-fix-recheck--end job item nil))))

(defun traceforge-fix-recheck-start (scope request callback)
  "為 SCOPE 核對 REQUEST，交給 CALLBACK 建議或原因。操作仍由呼叫端持有。"
  (traceforge-fix-recheck--accept scope request callback)
  (let* ((item (traceforge-fix-request-suggestion request))
         (job (make-traceforge-recheck
               :scope scope :request request :callback callback :source (current-buffer)
               :snapshots (cons (traceforge-source-edit-snapshot item)
                                (append (traceforge-source-edit-peers item) nil)))))
    (setq traceforge-fix-recheck--active job)
    (traceforge-fix-recheck--run job (lambda () (traceforge-fix-recheck--begin job)))))

(defun traceforge-fix-recheck-cancel (scope)
  "取消 SCOPE 的重查。呼叫端須隨即釋放操作以撤銷背景準備。"
  (when-let* ((job traceforge-fix-recheck--active)
              ((eq scope (traceforge-rc-scope job))))
    (traceforge-fix-recheck--end job nil nil)
    t))

(provide 'traceforge-fix-recheck)
;;; traceforge-fix-recheck.el ends here
