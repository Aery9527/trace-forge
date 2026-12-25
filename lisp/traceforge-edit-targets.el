;;; traceforge-edit-targets.el --- 準備背景編輯目標 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-workbench)
(require 'traceforge-trust-ui)
(require 'traceforge-lsp)
(require 'traceforge-edit-paths)

(cl-defstruct traceforge-targets
  "一次編輯期間的原分頁與工作台狀態。"
  source window file mode tick point session server batch targets closing)

(defvar traceforge-edit-targets--active nil "工作台目前保留的操作。")

(defun traceforge-edit-targets--source-p ()
  "目前緩衝區是否為選取中的編輯分頁。"
  (and (eq (selected-window) (traceforge-workbench-editor-window))
       (eq (window-buffer) (current-buffer))
       (memq (current-buffer) (traceforge-workbench-tabs))
       buffer-file-name))

(defun traceforge-edit-targets-begin ()
  "在目前工作台開始一次操作。完成或取消後以 `traceforge-edit-targets-release' 釋放。"
  (when traceforge-edit-targets--active (user-error "請先結束前一次編輯操作"))
  (unless (traceforge-edit-targets--source-p) (user-error "請先選取來源分頁"))
  (let ((session (traceforge-trust-ui-session)))
    (unless session (user-error "尚未信任目前的專案"))
    (let ((server (traceforge-lsp-server)))
      (when (stringp server) (user-error "%s" server))
      (unless server (user-error "來源缺少語言服務"))
      (add-hook 'traceforge-workbench-stop-hook #'traceforge-edit-targets--stop -95)
      (add-hook 'traceforge-trust-ui-session-hook #'traceforge-edit-targets--trust)
      (setq traceforge-edit-targets--active
            (make-traceforge-targets
             :source (current-buffer) :window (selected-window)
             :file (copy-sequence buffer-file-name) :mode major-mode
             :tick (buffer-chars-modified-tick) :point (point)
             :session session :server server)))))

(defun traceforge-edit-targets--current-p (scope)
  "只有尚未開始清理的目前操作 SCOPE 可接收要求。"
  (and scope (eq scope traceforge-edit-targets--active)
       (not (traceforge-targets-closing scope))))

(defun traceforge-edit-targets--check (scope)
  "拒絕未開始或已釋放的 SCOPE。"
  (unless (traceforge-edit-targets--current-p scope)
    (user-error "編輯操作已結束")))

(defun traceforge-edit-targets--origin (scope)
  "確認 SCOPE 仍在原來源分頁與服務。"
  (traceforge-edit-targets--check scope)
  (let ((source (traceforge-targets-source scope)))
    (unless (and (buffer-live-p source)
                 (eq (selected-window) (traceforge-targets-window scope))
                 (eq (traceforge-targets-session scope) (traceforge-trust-ui-session))
                 (with-current-buffer source
                   (and (traceforge-edit-targets--source-p)
                        (equal buffer-file-name (traceforge-targets-file scope))
                        (eq major-mode (traceforge-targets-mode scope))
                        (= (buffer-chars-modified-tick) (traceforge-targets-tick scope))
                        (= (point) (traceforge-targets-point scope))
                        (eq (traceforge-lsp-server) (traceforge-targets-server scope)))))
      (user-error "%s 來源分頁或服務已改變" (traceforge-targets-file scope)))))

(defun traceforge-edit-targets-verify (scope)
  "核對 SCOPE 的來源和已取得的目標，失效時拒絕繼續編輯。"
  (traceforge-edit-targets--origin scope)
  (mapc #'traceforge-edit-targets--poll (traceforge-targets-targets scope))
  t)

(cl-defstruct traceforge-preparation
  "單批文件的接收者和仍待處理的要求。"
  scope callback job timer deadline files queue wake running dirty)

(cl-defstruct traceforge-target
  "一份已取得的目標分頁與對應的背景要求。"
  file handle request ready)

(defun traceforge-edit-targets--find (scope file)
  "在 SCOPE 已取得的分頁中尋找 FILE。"
  (cl-find file (traceforge-targets-targets scope)
           :key #'traceforge-target-file :test #'string-equal-ignore-case))

(defun traceforge-edit-targets--poll (target)
  "核對 TARGET 的分頁與原要求。已就緒後不得回到等待中。"
  (when-let* ((request (traceforge-target-request target)))
    (let ((file (traceforge-target-file target))
          (buffer (car (traceforge-target-handle target))))
      (unless (and (memq buffer (traceforge-workbench-tabs))
                   (string-equal-ignore-case file (buffer-file-name buffer)))
        (user-error "%s 目標分頁已關閉或更名" file))
      (pcase (traceforge-lsp-background-state request)
        ('ready (setf (traceforge-target-ready target) t))
        ((and 'checking (guard (not (traceforge-target-ready target)))) nil)
        ((and (pred stringp) reason) (user-error "%s。%s" file reason))
        (_ (user-error "%s 目標服務已改變" file))))))

(defun traceforge-edit-targets--request (scope target)
  "從 SCOPE 原分頁要求 TARGET 加入同一服務。"
  (let ((buffer (car (traceforge-target-handle target))))
    (condition-case err
        (setf (traceforge-target-request target)
              (with-current-buffer (traceforge-targets-source scope)
                (traceforge-lsp-request-background buffer)))
      (error (user-error "%s。%s" (traceforge-target-file target) (error-message-string err))))
    (when (traceforge-edit-targets--current-p scope)
      (traceforge-edit-targets--poll target))))

(defun traceforge-edit-targets--open (scope file)
  "為 SCOPE 取得 FILE 分頁，來源直接沿用。"
  (let* ((source (traceforge-targets-source scope))
         (same (string-equal-ignore-case file (traceforge-targets-file scope)))
         (handle (if same (list source) (traceforge-workbench-open-background file)))
         (target (make-traceforge-target :file file :handle handle :ready same)))
    ;; 開檔掛鉤可能在取得清理識別物件之前取消本次操作。
    (if (not (traceforge-edit-targets--current-p scope))
        (traceforge-edit-targets--close target)
      (push target (traceforge-targets-targets scope))
      (traceforge-edit-targets--time (traceforge-targets-batch scope))
      (traceforge-edit-targets--origin scope)
      (unless same (traceforge-edit-targets--request scope target)))))

(defconst traceforge-edit-targets--timeout 30 "每批目標從提出要求起可用的秒數。")
(defconst traceforge-edit-targets--expired "準備編輯目標逾時" "超過本批期限時的提示。")

(defun traceforge-edit-targets--pending-p (batch)
  "確認 BATCH 尚未結束，也未被新一批取代。"
  (eq batch (traceforge-targets-batch (traceforge-preparation-scope batch))))

(defun traceforge-edit-targets--detach (batch)
  "在回報或清理前先停止接收 BATCH 的所有通知。"
  (setf (traceforge-targets-batch (traceforge-preparation-scope batch)) nil)
  (remove-hook 'traceforge-lsp-state-hook #'traceforge-edit-targets--notify)
  (when-let* ((wake (traceforge-preparation-wake batch))) (cancel-timer wake))
  (when-let* ((timer (traceforge-preparation-timer batch))) (cancel-timer timer))
  (when-let* ((job (traceforge-preparation-job batch)))
    (traceforge-edit-paths-cancel job)))

(defun traceforge-edit-targets--close (target)
  "嘗試清理 TARGET，單一分頁清理失敗不阻止其餘分頁。"
  (let ((handle (traceforge-target-handle target)))
    (when (cdr handle)
      (condition-case err
          (traceforge-workbench-release-background handle)
        ((error quit) (message "無法清理 %s。%s" (traceforge-target-file target) (error-message-string err)))))))

(defun traceforge-edit-targets-release (scope)
  "釋放 SCOPE，重複釋放無效。"
  (when (traceforge-edit-targets--current-p scope)
    (setf (traceforge-targets-closing scope) t)
    (when-let* ((batch (traceforge-targets-batch scope)))
      (traceforge-edit-targets--detach batch))
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-edit-targets--stop)
    (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-edit-targets--trust)
    (let ((targets (traceforge-targets-targets scope)))
      (setf (traceforge-targets-targets scope) nil)
      (unwind-protect
          (mapc #'traceforge-edit-targets--close targets)
        (setq traceforge-edit-targets--active nil)))))

(defun traceforge-edit-targets--finish (batch tabs reason)
  "只交付 BATCH 的 TABS 或 REASON 一次，允許成功後立刻開始下一批。"
  (when (traceforge-edit-targets--pending-p batch)
    (traceforge-edit-targets--detach batch)
    (when reason (traceforge-edit-targets-release (traceforge-preparation-scope batch)))
    (funcall (traceforge-preparation-callback batch) tabs reason)))

(defun traceforge-edit-targets--abort (reason)
  "以 REASON 結束目前操作，若正在準備目標則交付一次失敗。"
  (when-let* ((scope traceforge-edit-targets--active))
    (if-let* ((batch (traceforge-targets-batch scope)))
        (traceforge-edit-targets--finish batch nil reason)
      (traceforge-edit-targets-release scope))))

(defun traceforge-edit-targets--stop ()
  "趁工作台仍保留暫開識別物件時清理分頁。"
  (traceforge-edit-targets--abort "工作台已停用"))

(defun traceforge-edit-targets--trust ()
  "連續信任期間結束時作廢本次操作。"
  (traceforge-edit-targets--abort "專案信任狀態已改變"))

(defun traceforge-edit-targets--expire (batch)
  "拒絕仍在等候的 BATCH。"
  (traceforge-edit-targets--finish batch nil traceforge-edit-targets--expired))

(defun traceforge-edit-targets--time (batch)
  "即使計時器尚未執行，BATCH 到期也不得繼續。"
  (when (>= (float-time) (traceforge-preparation-deadline batch))
    (user-error "%s" traceforge-edit-targets--expired)))

(defun traceforge-edit-targets--acquire (batch file)
  "取得 BATCH 的 FILE，忽略同步取消後才發生的開檔或服務錯誤。"
  (let ((scope (traceforge-preparation-scope batch)))
    (traceforge-edit-targets--time batch)
    (traceforge-edit-targets--origin scope)
    (condition-case err
        (traceforge-edit-targets--open scope file)
      ((error quit)
       (when (traceforge-edit-targets--pending-p batch)
         (signal (car err) (cdr err)))))))

(defun traceforge-edit-targets--next (batch)
  "從 BATCH 取出下一個目標。已準備的分頁不重複開啟。"
  (let ((file (pop (traceforge-preparation-queue batch))))
    (unless (traceforge-edit-targets--find (traceforge-preparation-scope batch) file)
      (traceforge-edit-targets--acquire batch file))))

(defun traceforge-edit-targets--tabs (batch)
  "依 BATCH 的要求順序取得分頁。"
  (let ((scope (traceforge-preparation-scope batch)))
    (mapcar (lambda (file)
              (car (traceforge-target-handle (traceforge-edit-targets--find scope file))))
            (traceforge-preparation-files batch))))

(defconst traceforge-edit-targets--parallel 4 "同時等候語言檢查的目標數上限。")

(defun traceforge-edit-targets--waiting (batch)
  "計算 BATCH 尚未就緒的分頁數。"
  (cl-count-if-not #'traceforge-target-ready
                   (traceforge-targets-targets (traceforge-preparation-scope batch))))

(defun traceforge-edit-targets--step (batch)
  "為 BATCH 補上空位，全部就緒後依要求順序回傳分頁。"
  (traceforge-edit-targets--time batch)
  (traceforge-edit-targets-verify (traceforge-preparation-scope batch))
  (while (and (traceforge-edit-targets--pending-p batch)
              (traceforge-preparation-queue batch)
              (< (traceforge-edit-targets--waiting batch) traceforge-edit-targets--parallel))
    (traceforge-edit-targets--next batch))
  (when (and (traceforge-edit-targets--pending-p batch)
             (zerop (traceforge-edit-targets--waiting batch)))
    (traceforge-edit-targets-verify (traceforge-preparation-scope batch))
    (traceforge-edit-targets--time batch)
    (traceforge-edit-targets--finish batch (traceforge-edit-targets--tabs batch) nil)))

(defun traceforge-edit-targets--run (batch action)
  "執行 BATCH 的 ACTION，只把本批的錯誤交給接收者。"
  (condition-case err
      (funcall action batch)
    ((error quit)
     (if (traceforge-edit-targets--pending-p batch)
         (traceforge-edit-targets--finish batch nil (error-message-string err))
       (signal (car err) (cdr err))))))

(defun traceforge-edit-targets--resume (batch)
  "在狀態通知之外推進 BATCH，忽略已失效的通知。"
  (when (traceforge-edit-targets--pending-p batch)
    (setf (traceforge-preparation-wake batch) nil
          (traceforge-preparation-dirty batch) nil
          (traceforge-preparation-running batch) t)
    (unwind-protect
        (traceforge-edit-targets--run batch #'traceforge-edit-targets--step)
      (setf (traceforge-preparation-running batch) nil))
    (when (and (traceforge-edit-targets--pending-p batch) (traceforge-preparation-dirty batch))
      (traceforge-edit-targets--notify))))

(defun traceforge-edit-targets--notify ()
  "合併狀態通知。提出服務要求時也可能同步收到通知，不得重入開檔。"
  (when-let* ((scope traceforge-edit-targets--active)
              (batch (traceforge-targets-batch scope)))
    (cond ((traceforge-preparation-running batch) (setf (traceforge-preparation-dirty batch) t))
          ((not (traceforge-preparation-wake batch))
           (setf (traceforge-preparation-wake batch)
                 (run-at-time 0 nil #'traceforge-edit-targets--resume batch))))))

(defun traceforge-edit-targets--paths (batch paths reason)
  "接收 BATCH 核對後的 PATHS 或 REASON。"
  (when (traceforge-edit-targets--pending-p batch)
    (setf (traceforge-preparation-job batch) nil)
    (cond (reason (traceforge-edit-targets--finish batch nil reason))
          ((>= (float-time) (traceforge-preparation-deadline batch))
           (traceforge-edit-targets--expire batch))
          (t (setf (traceforge-preparation-files batch) paths
                   (traceforge-preparation-queue batch) paths)
             (add-hook 'traceforge-lsp-state-hook #'traceforge-edit-targets--notify)
             (traceforge-edit-targets--resume batch)))))

(defconst traceforge-edit-targets--limit 32 "同一操作可準備的不同文件數上限。")

(defun traceforge-edit-targets--count (scope files)
  "計算 FILES 與 SCOPE 歷次目標的聯集，包含列入要求的來源。"
  (unless (and (proper-list-p files) (seq-every-p #'stringp files))
    (user-error "編輯目標必須是路徑串列"))
  (let ((all (make-hash-table :test 'equal))
        (prior (mapcar #'traceforge-target-file (traceforge-targets-targets scope))))
    (dolist (file (append prior files))
      ;; 比照 string-equal-ignore-case 逐字元轉換，避免大寫展開成多個字元。
      (puthash (concat (mapcar #'upcase (subst-char-in-string ?\\ ?/ file))) t all))
    (when (> (hash-table-count all) traceforge-edit-targets--limit)
      (user-error "共有 %d 份編輯目標，超過 %d 份上限"
                  (hash-table-count all) traceforge-edit-targets--limit))))

(defun traceforge-edit-targets--start (batch files)
  "啟動 BATCH 的 FILES 檢查，拒絕時可能同步交付。"
  (setf (traceforge-preparation-deadline batch) (+ (float-time) traceforge-edit-targets--timeout)
        (traceforge-preparation-timer batch)
        (run-at-time traceforge-edit-targets--timeout nil #'traceforge-edit-targets--expire batch))
  (traceforge-edit-targets-verify (traceforge-preparation-scope batch))
  (traceforge-edit-targets--count (traceforge-preparation-scope batch) files)
  (if (not files) (traceforge-edit-targets--finish batch nil nil)
    (let* ((source (traceforge-targets-source (traceforge-preparation-scope batch)))
           (receive (lambda (paths reason) (traceforge-edit-targets--paths batch paths reason)))
           (job (with-current-buffer source (traceforge-edit-paths-check files receive))))
      (when (traceforge-edit-targets--pending-p batch)
        (setf (traceforge-preparation-job batch) job)))))

(defun traceforge-edit-targets-prepare (scope files callback)
  "為 SCOPE 準備 FILES。CALLBACK 接收分頁清單和失敗原因，空清單直接成功。"
  (traceforge-edit-targets--check scope)
  (when (traceforge-targets-batch scope) (user-error "仍在準備上一批編輯目標"))
  (unless (functionp callback) (user-error "請提供接收編輯目標的函式"))
  (let ((batch (make-traceforge-preparation :scope scope :callback callback)))
    (setf (traceforge-targets-batch scope) batch)
    (traceforge-edit-targets--run batch (lambda (item) (traceforge-edit-targets--start item files)))))

(provide 'traceforge-edit-targets)
;;; traceforge-edit-targets.el ends here
