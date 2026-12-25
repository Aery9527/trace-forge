;;; traceforge-workspace-edit.el --- 協調語言服務建議與跨檔修改 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-workbench)
(require 'traceforge-trust-ui)
(require 'traceforge-lsp)
(require 'traceforge-lsp-query)
(require 'traceforge-edit-response)
(require 'traceforge-edit-targets)
(require 'traceforge-edit-paths)
(require 'traceforge-edit-batch)

(declare-function eglot-path-to-uri "eglot" (path &rest options))

(defvar traceforge-workspace-edit--active nil "工作台目前接手的服務編輯。")

(defun traceforge-workspace-edit--accept (scope callback)
  "接手前確認 SCOPE 的來源和 CALLBACK。"
  (unless (functionp callback)
    (user-error "請提供查詢與接收編輯結果的函式"))
  (when traceforge-workspace-edit--active (user-error "仍在處理上一項編輯"))
  (traceforge-edit-targets-verify scope)
  (unless (eq (current-buffer) (window-buffer)) (user-error "請從原始編輯分頁提出要求")))

(cl-defstruct traceforge-service-edit
  "已接手的背景操作、查詢方式與等待階段。"
  scope source dispatch callback phase cancel snapshots changes)

(defun traceforge-workspace-edit--at-p (job phase)
  "只有目前的 JOB 能接收 PHASE 的通知。"
  (and (eq job traceforge-workspace-edit--active)
       (eq phase (traceforge-service-edit-phase job))))

(defun traceforge-workspace-edit--stop ()
  "工作台停止時結束等待。"
  (when-let* ((job traceforge-workspace-edit--active))
    (traceforge-workspace-edit--end job nil "工作台已停用")))

(defun traceforge-workspace-edit--trust ()
  "本次信任期間已結束。"
  (when-let* ((job traceforge-workspace-edit--active))
    (traceforge-workspace-edit--end job nil "專案信任狀態已改變")))

(defun traceforge-workspace-edit--check ()
  "命令後及時結束已離開原分頁或服務的操作。"
  (when-let* ((job traceforge-workspace-edit--active))
    (traceforge-workspace-edit--run
     job (traceforge-service-edit-phase job)
     (lambda () (traceforge-edit-targets-verify (traceforge-service-edit-scope job))))))

(defun traceforge-workspace-edit--detach ()
  "解除等待時的工作台監聽。"
  (remove-hook 'post-command-hook #'traceforge-workspace-edit--check)
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-workspace-edit--stop)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-workspace-edit--trust))

(defun traceforge-workspace-edit--end (job counts reason)
  "結束 JOB 後再交付 COUNTS 或 REASON。明確取消時兩者皆空。"
  (when (eq job traceforge-workspace-edit--active)
    (traceforge-workspace-edit--detach)
    (setq traceforge-workspace-edit--active nil)
    (when-let* ((cancel (traceforge-service-edit-cancel job))) (funcall cancel))
    (traceforge-edit-targets-release (traceforge-service-edit-scope job))
    (when (or counts reason)
      (funcall (traceforge-service-edit-callback job) counts reason))))

(defun traceforge-workspace-edit--run (job phase action)
  "只在 JOB 的 PHASE 執行 ACTION，將錯誤與中止轉為失敗通知。"
  (when (traceforge-workspace-edit--at-p job phase)
    (condition-case err
        (with-current-buffer (traceforge-service-edit-source job) (funcall action))
      ((error quit)
       (traceforge-workspace-edit--end job nil (error-message-string err))))))

(defun traceforge-workspace-edit--reason (reason)
  "將 REASON 轉為可讀提示，不顯示整份伺服器物件。"
  (let ((message (if (stringp reason) reason (and (plistp reason) (plist-get reason :message)))))
    (if (and (stringp message) (not (string-empty-p message))) message "語言服務無法提供編輯建議")))

(defun traceforge-workspace-edit--apply (job)
  "停止接收取消與失效通知，核對 JOB 並同步套用。"
  (traceforge-workspace-edit--detach)
  (setf (traceforge-service-edit-phase job) 'applying)
  (traceforge-edit-targets-verify (traceforge-service-edit-scope job))
  (let* ((docs (traceforge-edit-response-documents
                (traceforge-service-edit-changes job) (traceforge-service-edit-snapshots job)))
         (counts (traceforge-edit-batch-apply docs)))
    (traceforge-workspace-edit--end job counts nil)))

(defun traceforge-workspace-edit--known-p (tab snapshots)
  "核對 TAB 是否已有同一份 SNAPSHOTS 快照，不在本輪清單時回傳 nil。"
  (let* ((file (buffer-file-name tab))
         (matches (cl-remove-if-not
                   (lambda (snap) (string-equal-ignore-case file (traceforge-edit-snapshot-file snap)))
                   snapshots)))
    (when matches
      (unless (and (length= matches 1)
                   (equal (car matches) (traceforge-edit-response-snapshot tab)))
        (user-error "%s 分頁或文件版本已變動" file))
      t)))

(defun traceforge-workspace-edit--complete-p (job tabs)
  "核對 JOB 已記錄的全部目標。即使有目標缺少快照，仍須核對後續分頁。"
  (let ((complete t))
    (dolist (tab tabs complete)
      (unless (traceforge-workspace-edit--known-p tab (traceforge-service-edit-snapshots job))
        (setq complete nil)))))

(defun traceforge-workspace-edit--prepared (job tabs reason)
  "接收 JOB 的目標分頁 TABS 或失敗 REASON。缺少快照時只重查一次。"
  (traceforge-workspace-edit--run
   job 'prepare
   (lambda ()
     (when reason (user-error "%s" reason))
     (if (traceforge-workspace-edit--complete-p job tabs)
         (traceforge-workspace-edit--apply job)
       (setf (traceforge-service-edit-phase job) 'second)
       (traceforge-workspace-edit--query job)))))

(defun traceforge-workspace-edit--prepare (job changes)
  "第一輪 CHANGES 先核准全部目標，沿用 JOB 的背景分頁。"
  (setf (traceforge-service-edit-phase job) 'prepare
        (traceforge-service-edit-changes job) changes)
  (traceforge-edit-targets-prepare
   (traceforge-service-edit-scope job) (traceforge-edit-response-files changes)
   (lambda (tabs reason) (traceforge-workspace-edit--prepared job tabs reason))))

(defun traceforge-workspace-edit--checked (job reason)
  "接收 JOB 最後的路徑核對結果，依 REASON 決定是否套用。"
  (traceforge-workspace-edit--run
   job 'final
   (lambda ()
     (setf (traceforge-service-edit-cancel job) nil)
     (when reason (user-error "%s" reason))
     (traceforge-workspace-edit--apply job))))

(defun traceforge-workspace-edit--final (job changes)
  "拒絕 JOB 第二輪 CHANGES 新增的目標。"
  (let ((first (traceforge-edit-response-files (traceforge-service-edit-changes job)))
        (files (traceforge-edit-response-files changes)))
    (dolist (file files)
      (unless (member-ignore-case file first)
        (user-error "%s 是第二次查詢新增的目標，請重試" file)))
    (setf (traceforge-service-edit-phase job) 'final
          (traceforge-service-edit-changes job) changes)
    (let ((request (traceforge-edit-paths-check
                    files (lambda (_paths reason) (traceforge-workspace-edit--checked job reason)))))
      (when (and request (traceforge-workspace-edit--at-p job 'final))
        (setf (traceforge-service-edit-cancel job)
              (lambda () (traceforge-edit-paths-cancel request)))))))

(defun traceforge-workspace-edit--reply (job raw coding)
  "解析 JOB 收到的 RAW，保留協商的欄位換算方式 CODING。"
  (setf (traceforge-service-edit-cancel job) nil)
  (let ((changes (traceforge-edit-response-parse raw (eglot-path-to-uri buffer-file-name) coding)))
    (cond ((null changes) (traceforge-workspace-edit--end job '(0 . 0) nil))
          ((traceforge-workspace-edit--at-p job 'first) (traceforge-workspace-edit--prepare job changes))
          (t (traceforge-workspace-edit--final job changes)))))

(defun traceforge-workspace-edit--receiver (job phase)
  "建立僅屬於 JOB 和 PHASE 的回覆接收者。"
  (lambda (raw coding reason)
    (traceforge-workspace-edit--run
     job phase
     (lambda ()
       (when reason (user-error "%s" (traceforge-workspace-edit--reason reason)))
       (traceforge-workspace-edit--reply job raw coding)))))

(defun traceforge-workspace-edit--watch (job phase receive)
  "只追蹤 JOB 在 PHASE 以 RECEIVE 送出的查詢，不撤銷其他要求。"
  (let ((cancel
         (traceforge-lsp-query-watch
          receive (lambda ()
                    (when (traceforge-workspace-edit--at-p job phase)
                      (traceforge-workspace-edit--end job nil "編輯查詢已取消或失效"))))))
    (unless cancel (user-error "無法追蹤編輯查詢"))
    (setf (traceforge-service-edit-cancel job) cancel)))

(defun traceforge-workspace-edit--snapshot (tab server)
  "僅為同一 SERVER 已接管的其他 TAB 建立快照。未就緒的分頁留待準備。"
  (condition-case nil
      (with-current-buffer tab
        (when (eq server (traceforge-lsp-server))
          (traceforge-edit-response-snapshot tab)))
    (user-error nil)))

(defun traceforge-workspace-edit--snapshots (job)
  "在 JOB 送出並同步後立即記錄本輪文件。來源必須已有快照。"
  (traceforge-edit-targets-verify (traceforge-service-edit-scope job))
  (let* ((source (traceforge-service-edit-source job))
         (server (traceforge-lsp-server))
         (snapshots (list (traceforge-edit-response-snapshot source))))
    (dolist (tab (traceforge-workbench-tabs))
      (when-let* (((not (eq source tab))) (item (traceforge-workspace-edit--snapshot tab server)))
        (push item snapshots)))
    (setf (traceforge-service-edit-snapshots job) snapshots)))

(defun traceforge-workspace-edit--query (job)
  "為 JOB 送出查詢。送出前同步拒絕時，接收者已結束工作。"
  (let* ((phase (traceforge-service-edit-phase job))
         (receive (traceforge-workspace-edit--receiver job phase))
         (sent (funcall (traceforge-service-edit-dispatch job) receive)))
    (when (traceforge-workspace-edit--at-p job phase)
      (unless sent (user-error "未送出編輯要求"))
      (traceforge-workspace-edit--watch job phase receive)
      (traceforge-workspace-edit--snapshots job))))

(cl-defstruct traceforge-source-edit
  "已向服務取得的來源文件修改。"
  snapshot                              ; 必填，第一次查詢同步後的來源快照。
  coding                                ; 必填，該次要求的欄位換算函式。
  raw)                                  ; 原始工作區修改或文字修改向量，nil 表示沒有修改。

(defun traceforge-workspace-edit--source-changes (suggestion)
  "核對 SUGGESTION 的快照與完整回覆，只交付目前文件的文字修改。"
  (unless (equal (traceforge-source-edit-snapshot suggestion)
                 (traceforge-edit-response-snapshot (current-buffer)))
    (user-error "來源文件與原快照不符，請重新取得修改"))
  (let* ((changes (traceforge-edit-response-parse
                   (traceforge-source-edit-raw suggestion) (eglot-path-to-uri buffer-file-name)
                   (traceforge-source-edit-coding suggestion)))
         (files (traceforge-edit-response-files changes)))
    (unless files (user-error "沒有可套用的文字修改"))
    (unless (and (length= files 1) (string-equal-ignore-case (car files) buffer-file-name))
      (user-error "尚不支援修改其他文件"))
    changes))

(defun traceforge-workspace-edit-source (scope suggestion callback)
  "在 SCOPE 的原分頁同步套用 SUGGESTION，將修改數量和原因交給 CALLBACK。
接手前拒絕時由呼叫端釋放操作。接手後由本模組釋放操作，再通知結果。"
  (unless (and (traceforge-source-edit-p suggestion)
               (traceforge-edit-snapshot-p (traceforge-source-edit-snapshot suggestion))
               (functionp (traceforge-source-edit-coding suggestion)))
    (user-error "請提供來源文件快照、欄位換算函式與修改建議"))
  (traceforge-workspace-edit--accept scope callback)
  (let ((job (make-traceforge-service-edit
              :scope scope :source (current-buffer) :phase 'applying :callback callback
              :snapshots (list (traceforge-source-edit-snapshot suggestion)))))
    (setq traceforge-workspace-edit--active job)
    (traceforge-workspace-edit--run
     job 'applying
     (lambda ()
       (setf (traceforge-service-edit-changes job)
             (traceforge-workspace-edit--source-changes suggestion))
       (traceforge-workspace-edit--apply job)))))

(defun traceforge-workspace-edit-start (scope dispatch callback)
  "接手 SCOPE，以 DISPATCH 查詢，將修改數量與原因交給 CALLBACK。
呼叫端須等前批準備完成，並在來源分頁呼叫。接手後由本模組釋放操作。"
  (unless (functionp dispatch)
    (user-error "請提供查詢與接收編輯結果的函式"))
  (traceforge-workspace-edit--accept scope callback)
  (let ((job (make-traceforge-service-edit :scope scope :source (current-buffer)
                                           :dispatch dispatch :callback callback :phase 'first)))
    (setq traceforge-workspace-edit--active job)
    (add-hook 'post-command-hook #'traceforge-workspace-edit--check)
    (add-hook 'traceforge-workbench-stop-hook #'traceforge-workspace-edit--stop -99)
    (add-hook 'traceforge-trust-ui-session-hook #'traceforge-workspace-edit--trust -99)
    (traceforge-workspace-edit--run job 'first (lambda () (traceforge-workspace-edit--query job)))))

(defun traceforge-workspace-edit-cancel (scope)
  "只取消對應 SCOPE 的待辦。取消成功時回傳 t，不回報結果。"
  (when-let* ((job traceforge-workspace-edit--active)
              ((eq scope (traceforge-service-edit-scope job)))
              ((not (eq 'applying (traceforge-service-edit-phase job)))))
    (traceforge-workspace-edit--end job nil nil)
    t))

(provide 'traceforge-workspace-edit)
;;; traceforge-workspace-edit.el ends here
