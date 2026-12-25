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

(cl-defstruct traceforge-source-edit
  "已向服務取得並選定的修改。"
  snapshot                              ; 必填，第一次查詢同步後的來源快照。
  coding                                ; 必填，該次要求的欄位換算函式。
  raw                                   ; 原始工作區修改或文字修改向量，nil 表示沒有修改。
  peers                                 ; 其他分頁的快照向量，省略時只接受來源。
  guard                                 ; 可省略，最後核對前在原分頁執行的無參數函式。
  changed)                              ; 輸出，實際有變動的檔名清單。

(cl-defstruct traceforge-service-edit
  "已接手的背景操作、查詢方式與等待階段。"
  scope source dispatch callback phase cancel snapshots changes suggestion)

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

(defun traceforge-workspace-edit--listen ()
  "等候查詢或路徑檢查時監聽來源與工作台。"
  (add-hook 'post-command-hook #'traceforge-workspace-edit--check)
  (add-hook 'traceforge-workbench-stop-hook #'traceforge-workspace-edit--stop -99)
  (add-hook 'traceforge-trust-ui-session-hook #'traceforge-workspace-edit--trust -99))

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

(defun traceforge-workspace-edit--verify-source (suggestion)
  "核對 SUGGESTION 依據的原分頁，即使修改只涉及其他文件。"
  (unless (equal (traceforge-source-edit-snapshot suggestion)
                 (traceforge-edit-response-snapshot (current-buffer)))
    (user-error "來源文件與原快照不符，請重新取得修改")))

(defun traceforge-workspace-edit--changed (docs)
  "依 DOCS 的原文和取代文字，列出實際變動的文件。"
  (cl-loop for doc in docs
           when (seq-some (lambda (edit) (not (equal (nth 2 edit) (nth 3 edit))))
                          (traceforge-batch-document-edits doc))
           collect (traceforge-batch-document-file doc)))

(defun traceforge-workspace-edit--matches (file snapshots)
  "從 SNAPSHOTS 找出對應 FILE 的所有快照。"
  (seq-filter (lambda (snap) (string-equal-ignore-case file (traceforge-edit-snapshot-file snap)))
              snapshots))

(defun traceforge-workspace-edit--verify-peer (file snapshots)
  "確認 FILE 仍由 SNAPSHOTS 中原來的工作台分頁與同一服務接管。"
  (let* ((matches (traceforge-workspace-edit--matches file snapshots))
         (snapshot (car matches))
         (tab (and snapshot (traceforge-edit-snapshot-buffer snapshot))))
    (unless snapshot
      (user-error "其他文件 %s 尚未開啟或尚未由語言服務接管，請開啟並等候就緒後，重新取得快速修正" file))
    (unless (and (length= matches 1) (memq tab (traceforge-workbench-tabs))
                 (equal snapshot (traceforge-workspace-edit--snapshot tab (traceforge-lsp-server))))
      (user-error "%s 分頁、版本或語言服務已變動，請重新取得修改" file))))

(defun traceforge-workspace-edit--verify-peers (job)
  "只核對 JOB 實際涉及的其他分頁，不開檔或重查。"
  (dolist (file (traceforge-edit-response-files (traceforge-service-edit-changes job)))
    (unless (string-equal-ignore-case file buffer-file-name)
      (traceforge-workspace-edit--verify-peer file (traceforge-service-edit-snapshots job)))))

(defun traceforge-workspace-edit--apply (job)
  "停止接收取消與失效通知，核對 JOB 並同步套用。"
  (traceforge-workspace-edit--detach)
  (setf (traceforge-service-edit-phase job) 'applying)
  (when-let* ((item (traceforge-service-edit-suggestion job))
              (guard (traceforge-source-edit-guard item)))
    (save-current-buffer (funcall guard)))
  (traceforge-edit-targets-verify (traceforge-service-edit-scope job))
  (when-let* ((item (traceforge-service-edit-suggestion job)))
    (traceforge-workspace-edit--verify-source item)
    (traceforge-workspace-edit--verify-peers job))
  (let* ((docs (traceforge-edit-response-documents
                (traceforge-service-edit-changes job) (traceforge-service-edit-snapshots job)))
         (item (traceforge-service-edit-suggestion job))
         (files (and item (traceforge-workspace-edit--changed docs)))
         (counts (traceforge-edit-batch-apply docs)))
    (when item (setf (traceforge-source-edit-changed item) files))
    (traceforge-workspace-edit--end job counts nil)))

(defun traceforge-workspace-edit--known-p (tab snapshots)
  "核對 TAB 是否已有同一份 SNAPSHOTS 快照，不在本輪清單時回傳 nil。"
  (let* ((file (buffer-file-name tab))
         (matches (traceforge-workspace-edit--matches file snapshots)))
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
    (setf (traceforge-service-edit-changes job) changes)
    (traceforge-workspace-edit--paths job files)))

(defun traceforge-workspace-edit--paths (job files)
  "為 JOB 核准整批 FILES，只有仍在等候時才保留撤銷方式。"
  (setf (traceforge-service-edit-phase job) 'final)
  (let ((request (traceforge-edit-paths-check
                  files (lambda (_paths reason) (traceforge-workspace-edit--checked job reason)))))
    (when (and request (traceforge-workspace-edit--at-p job 'final))
      (setf (traceforge-service-edit-cancel job)
            (lambda () (traceforge-edit-paths-cancel request))))))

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

(defun traceforge-workspace-edit-snapshots (scope)
  "在 SCOPE 的原分頁送出並同步後立即呼叫，取得以來源為首的本輪快照。"
  (traceforge-edit-targets-verify scope)
  (unless (eq (current-buffer) (window-buffer)) (user-error "請從原始編輯分頁取得快照"))
  (let ((source (traceforge-edit-response-snapshot (current-buffer)))
        (server (traceforge-lsp-server)) peers)
    (dolist (tab (traceforge-workbench-tabs))
      (when-let* (((not (eq tab (current-buffer)))) (item (traceforge-workspace-edit--snapshot tab server)))
        (push item peers)))
    (cons source peers)))

(defun traceforge-workspace-edit--query (job)
  "為 JOB 送出查詢。送出前同步拒絕時，接收者已結束工作。"
  (let* ((phase (traceforge-service-edit-phase job))
         (receive (traceforge-workspace-edit--receiver job phase))
         (sent (funcall (traceforge-service-edit-dispatch job) receive)))
    (when (traceforge-workspace-edit--at-p job phase)
      (unless sent (user-error "未送出編輯要求"))
      (traceforge-workspace-edit--watch job phase receive)
      (setf (traceforge-service-edit-snapshots job)
            (traceforge-workspace-edit-snapshots (traceforge-service-edit-scope job))))))

(defun traceforge-workspace-edit--valid-p (item)
  "核對 ITEM 的來源快照、其他分頁快照和函式類型。"
  (and (traceforge-source-edit-p item)
       (traceforge-edit-snapshot-p (traceforge-source-edit-snapshot item))
       (functionp (traceforge-source-edit-coding item))
       (let ((peers (traceforge-source-edit-peers item))
             (guard (traceforge-source-edit-guard item)))
         (and (or (null guard) (functionp guard))
              (or (null peers) (and (vectorp peers) (seq-every-p #'traceforge-edit-snapshot-p peers)))))))

(defun traceforge-workspace-edit--selected (job)
  "驗證 JOB 選定的建議。只改來源時略過路徑檢查。"
  (let ((item (traceforge-service-edit-suggestion job)))
    (traceforge-workspace-edit--verify-source item)
    (setf (traceforge-service-edit-changes job)
          (traceforge-edit-response-parse
           (traceforge-source-edit-raw item) (eglot-path-to-uri buffer-file-name)
           (traceforge-source-edit-coding item)))
    (let ((files (traceforge-edit-response-files (traceforge-service-edit-changes job))))
      (cond
       ((null files) (user-error "沒有可套用的文字修改"))
       ((and (length= files 1) (string-equal-ignore-case (car files) buffer-file-name))
        (traceforge-workspace-edit--apply job))
       ((not (traceforge-source-edit-peers item)) (user-error "尚不支援修改其他文件"))
       (t
        (traceforge-workspace-edit--verify-peers job)
        (traceforge-workspace-edit--listen)
        (traceforge-workspace-edit--paths job files))))))

(defun traceforge-workspace-edit-source (scope suggestion callback)
  "為 SCOPE 套用 SUGGESTION，將修改數量和原因交給 CALLBACK。
只改來源時同步套用，跨檔時先等候路徑檢查。
接手前拒絕時由呼叫端釋放操作。接手後由本模組釋放操作，再通知結果。"
  (unless (traceforge-workspace-edit--valid-p suggestion)
    (user-error "請提供來源文件快照、欄位換算函式與修改建議"))
  (traceforge-workspace-edit--accept scope callback)
  (let ((job (make-traceforge-service-edit
              :scope scope :source (current-buffer) :phase 'applying :callback callback
              :suggestion suggestion
              :snapshots (cons (traceforge-source-edit-snapshot suggestion)
                               (append (traceforge-source-edit-peers suggestion) nil)))))
    (setf (traceforge-source-edit-changed suggestion) nil)
    (setq traceforge-workspace-edit--active job)
    (traceforge-workspace-edit--run job 'applying (lambda () (traceforge-workspace-edit--selected job)))))

(defun traceforge-workspace-edit-start (scope dispatch callback)
  "接手 SCOPE，以 DISPATCH 查詢，將修改數量與原因交給 CALLBACK。
呼叫端須等前批準備完成，並在來源分頁呼叫。接手後由本模組釋放操作。"
  (unless (functionp dispatch)
    (user-error "請提供查詢與接收編輯結果的函式"))
  (traceforge-workspace-edit--accept scope callback)
  (let ((job (make-traceforge-service-edit :scope scope :source (current-buffer)
                                           :dispatch dispatch :callback callback :phase 'first)))
    (setq traceforge-workspace-edit--active job)
    (traceforge-workspace-edit--listen)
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
