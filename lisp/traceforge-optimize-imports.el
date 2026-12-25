;;; traceforge-optimize-imports.el --- 整理目前文件的匯入 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-workbench)
(require 'traceforge-trust-ui)
(require 'traceforge-lsp)
(require 'traceforge-lsp-query)
(require 'traceforge-edit-response)
(require 'traceforge-edit-targets)
(require 'traceforge-edit-batch)
(require 'traceforge-workspace-edit)

(declare-function eglot-path-to-uri "eglot" (path &rest options))
(declare-function traceforge-imports-java-check "traceforge-imports-java" (preview))
(declare-function traceforge-imports-go-check "traceforge-imports-go" (preview))

(cl-defstruct (traceforge-optimize-imports (:conc-name traceforge-oi-))
  "一次整理的來源、查詢、修改建議及診斷等待狀態。"
  scope snapshot mark cancel applying suggestion preview pending deadline timer)

(defvar traceforge-optimize-imports--job nil "目前保留的整理操作。")

(defun traceforge-optimize-imports-active-p ()
  "整理匯入尚未結束時回傳 t。"
  (and traceforge-optimize-imports--job t))

(defun traceforge-optimize-imports--finish (job reason)
  "結束 JOB，釋放仍由整理操作持有的資源並提示 REASON。"
  (when (eq job traceforge-optimize-imports--job)
    (setq traceforge-optimize-imports--job nil)
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-optimize-imports-cancel)
    (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-optimize-imports-cancel)
    (remove-hook 'post-command-hook #'traceforge-optimize-imports--check)
    (when-let* ((timer (traceforge-oi-timer job))) (cancel-timer timer))
    (unwind-protect
        (when-let* ((cancel (traceforge-oi-cancel job))) (funcall cancel))
      (when-let* ((scope (traceforge-oi-scope job))) (traceforge-edit-targets-release scope)))
    (message "%s" reason)
    t))

(defun traceforge-optimize-imports-cancel ()
  "取消等待中的整理匯入，成功時回傳 t。"
  (interactive)
  (when-let* ((job traceforge-optimize-imports--job)
              ((not (traceforge-oi-applying job))))
    (traceforge-optimize-imports--finish job "已取消整理匯入")))

(defun traceforge-optimize-imports--verify (job)
  "在來源分頁核對 JOB 的操作、版本與選區。"
  (traceforge-edit-targets-verify (traceforge-oi-scope job))
  (when buffer-read-only (user-error "唯讀分頁無法整理匯入"))
  (unless (and (equal (traceforge-oi-snapshot job) (traceforge-edit-response-snapshot (current-buffer)))
               (equal (traceforge-oi-mark job) (and (use-region-p) (mark))))
    (user-error "來源文件或選區已改變，請重新整理匯入")))

(defun traceforge-optimize-imports--anchor (pos preview)
  "在 PREVIEW 找出 POS 所在的共同後段或前段，改寫區內使用標記。"
  (cond
   ((string-suffix-p (buffer-substring-no-properties pos (point-max)) preview)
    (- (1+ (length preview)) (- (point-max) pos)))
   ((string-prefix-p (buffer-substring-no-properties (point-min) pos) preview) pos)
   (t (copy-marker pos))))

(defun traceforge-optimize-imports--anchors (preview)
  "依全文 PREVIEW 保存視窗、游標及有效選區的端點。"
  (save-restriction
    (widen)
    (list (if (= (window-start) 1) 1 (traceforge-optimize-imports--anchor (window-start) preview))
          (traceforge-optimize-imports--anchor (point) preview)
          (when (use-region-p) (traceforge-optimize-imports--anchor (mark) preview)))))

(defun traceforge-optimize-imports--restore (anchors)
  "以 ANCHORS 還原視窗、游標與有效選區。"
  (save-excursion
    (goto-char (car anchors))
    (set-window-start (selected-window) (line-beginning-position) t))
  (goto-char (cadr anchors))
  (when-let* ((other (nth 2 anchors)))
    (set-mark (if (markerp other) (marker-position other) other))
    (setq mark-active t deactivate-mark nil)))

(defun traceforge-optimize-imports--apply (job added)
  "再次核對 JOB 後套用原建議，回報改動處數與新增項目 ADDED。"
  (traceforge-optimize-imports--verify job)
  (let ((anchors (traceforge-optimize-imports--anchors (traceforge-oi-preview job)))
        counts reason)
    (setf (traceforge-oi-applying job) t)
    (unwind-protect
        (traceforge-workspace-edit-source
         (traceforge-oi-scope job) (traceforge-oi-suggestion job)
         (lambda (result error-text)
           (setf (traceforge-oi-scope job) nil)
           (setq counts result reason error-text)))
      (when (and counts (> (cdr counts) 0))
        (traceforge-optimize-imports--restore anchors))
      (dolist (anchor anchors) (when (markerp anchor) (set-marker anchor nil))))
    (cond (reason reason)
          ((zerop (cdr counts)) "沒有變更")
          (added (format "已整理匯入，修改 %d 處，新增 %s" (cdr counts) (string-join added "、")))
          (t (format "已整理匯入，修改 %d 處" (cdr counts))))))

(defun traceforge-optimize-imports--wait (job)
  "第一次等待 JOB 的診斷時才開始計時。"
  (unless (traceforge-oi-timer job)
    (setf (traceforge-oi-deadline job) (+ (float-time) 2)
          (traceforge-oi-timer job) (run-at-time 0.1 0.1 #'traceforge-optimize-imports--retry job))
    (add-hook 'post-command-hook #'traceforge-optimize-imports--check)
    (message "正在確認未使用的匯入，Esc 取消"))
  nil)

(defun traceforge-optimize-imports--guard (job)
  "以同一份預覽核對 JOB，回傳結束提示，等待診斷時回傳 nil。"
  (let* ((preview (traceforge-oi-preview job))
         (result (pcase major-mode
                   ('java-mode (traceforge-imports-java-check preview))
                   ('go-mode (traceforge-imports-go-check preview))
                   (_ (user-error "尚未支援此語言的整理匯入檢查"))))
         (pending (plist-get result :pending)))
    (cond
     ((plist-get result :reason))
     ((and (traceforge-oi-deadline job) (>= (float-time) (traceforge-oi-deadline job)))
      (format "無法確認 %s 未使用，未套用。請待分析完成後重試"
              (string-join (or pending (traceforge-oi-pending job)) "、")))
     (pending
      (setf (traceforge-oi-pending job) pending)
      (traceforge-optimize-imports--wait job))
     (t (traceforge-optimize-imports--apply job (plist-get result :added))))))

(defun traceforge-optimize-imports--poll (job retry)
  "核對等待中的 JOB，RETRY 非空時重查診斷。"
  (condition-case err
      (with-current-buffer (traceforge-targets-source (traceforge-oi-scope job))
        (traceforge-optimize-imports--verify job)
        (when retry (traceforge-optimize-imports--guard job)))
    ((error quit) (error-message-string err))))

(defun traceforge-optimize-imports--check ()
  "每次命令結束時檢查等待診斷的來源。"
  (when-let* ((job traceforge-optimize-imports--job)
              ((not (traceforge-oi-applying job)))
              (reason (traceforge-optimize-imports--poll job nil)))
    (traceforge-optimize-imports--finish job reason)))

(defun traceforge-optimize-imports--retry (job)
  "只重查目前 JOB 的診斷，不重送整理要求。"
  (when-let* (((eq job traceforge-optimize-imports--job))
              ((not (traceforge-oi-applying job)))
              (reason (traceforge-optimize-imports--poll job t)))
    (traceforge-optimize-imports--finish job reason)))

(defun traceforge-optimize-imports--preview (job raw coding)
  "用 JOB 的來源快照與 CODING 驗證 RAW，僅在副本預覽。"
  (unless (plistp raw) (user-error "整理匯入需要工作區修改物件"))
  (let* ((snapshot (traceforge-oi-snapshot job))
         (changes (traceforge-edit-response-parse raw (eglot-path-to-uri buffer-file-name) coding))
         (documents (traceforge-edit-response-documents changes (list snapshot)))
         (preview (and documents (traceforge-edit-batch-preview (car documents)))))
    (if (or (not preview)
            (save-restriction
              (widen)
              (equal preview (buffer-substring-no-properties (point-min) (point-max)))))
        "沒有變更"
      (setf (traceforge-oi-preview job) preview
            (traceforge-oi-suggestion job)
            (make-traceforge-source-edit :snapshot snapshot :raw raw :coding coding))
      (traceforge-optimize-imports--guard job))))

(defun traceforge-optimize-imports--action (item original)
  "核對 ITEM。若有 ORIGINAL，解析結果必須對應同一個動作。"
  (unless (and (plistp item)
               (cl-loop for (key _value . rest) on item by #'cddr
                        always (and (keywordp key) (not (plist-member rest key)))))
    (user-error "整理匯入動作格式錯誤"))
  (when (or (plist-member item :disabled) (plist-member item :command))
    (user-error "無法套用停用或附有命令的整理匯入動作"))
  (let ((title (plist-get item :title)))
    (unless (and (stringp title) (not (string-blank-p title))
                 (not (string-match-p "[\r\n]" title))
                 (equal (plist-get item :kind) "source.organizeImports")
                 (or (not original) (equal title (plist-get original :title))))
      (user-error "整理匯入的標題或類別不符")))
  item)

(defun traceforge-optimize-imports--result (job item coding)
  "用 CODING 處理 JOB 的唯一動作 ITEM，必要時解析一次。"
  (cond
   ((plist-member item :edit)
    (traceforge-optimize-imports--preview job (plist-get item :edit) coding))
   ((not (plist-member item :data)) "沒有變更")
   ((not (traceforge-lsp-query-can-resolve-p)) "服務不支援解析整理匯入動作")
   (t (traceforge-optimize-imports--query job item) nil)))

(defun traceforge-optimize-imports--receive (job original)
  "建立 JOB 的接收函式。ORIGINAL 非空代表正在解析此動作。"
  (lambda (raw coding reason)
    (when (eq job traceforge-optimize-imports--job)
      (setf (traceforge-oi-cancel job) nil)
      (let ((text (condition-case err
                      (if reason (traceforge-optimize-imports--reason reason)
                        (traceforge-optimize-imports--reply job original (cons raw coding)))
                    ((error quit) (error-message-string err)))))
        (when text (traceforge-optimize-imports--finish job text))))))

(defun traceforge-optimize-imports--reply (job original reply)
  "處理 JOB 初次或 ORIGINAL 解析回覆 REPLY，仍在等待時回傳 nil。"
  (traceforge-optimize-imports--verify job)
  (let ((raw (car reply)) (coding (cdr reply)))
    (cond
     (original
      (traceforge-optimize-imports--action raw original)
      (traceforge-optimize-imports--preview job (plist-get raw :edit) coding))
     ((or (null raw) (equal raw [])) "服務沒有提供整理匯入的修改")
     ((and (vectorp raw) (length= raw 1))
      (traceforge-optimize-imports--result
       job (traceforge-optimize-imports--action (aref raw 0) nil) coding))
     (t "需要唯一一筆整理匯入動作"))))

(defun traceforge-optimize-imports--reason (reason)
  "只顯示查詢失敗原因 REASON 的文字。"
  (let ((text (if (stringp reason) reason (and (plistp reason) (plist-get reason :message)))))
    (if (and (stringp text) (not (string-empty-p text)))
        (substring-no-properties text) "語言服務無法整理匯入")))

(defun traceforge-optimize-imports--query (job item)
  "為 JOB 查詢全文或解析 ITEM，僅在首次同步後記錄來源快照。"
  (let* ((receive (traceforge-optimize-imports--receive job item))
         (lost (lambda () (traceforge-optimize-imports--finish job "整理匯入查詢已失效")))
         (sent (if item
                   (traceforge-lsp-query-resolve-action item #'traceforge-lsp-server receive)
                 (traceforge-lsp-query-request 'organizeImports #'traceforge-lsp-server receive)))
         (cancel (and sent (traceforge-lsp-query-watch receive lost))))
    (cond
     ((not (eq job traceforge-optimize-imports--job)) (when cancel (funcall cancel)))
     ((not cancel) (funcall lost))
     (t
      (setf (traceforge-oi-cancel job) cancel)
      (unless item
        (setf (traceforge-oi-snapshot job) (traceforge-edit-response-snapshot (current-buffer))))
      (message "正在整理匯入，Esc 取消")))))

(defun traceforge-optimize-imports-start ()
  "向語言服務要求整理目前文件的匯入。"
  (interactive)
  (when buffer-read-only (user-error "唯讀分頁無法整理匯入"))
  (let ((job (make-traceforge-optimize-imports
              :scope (traceforge-edit-targets-begin) :mark (and (use-region-p) (mark)))))
    (setq traceforge-optimize-imports--job job)
    (add-hook 'traceforge-workbench-stop-hook #'traceforge-optimize-imports-cancel -100)
    (add-hook 'traceforge-trust-ui-session-hook #'traceforge-optimize-imports-cancel -100)
    (condition-case err
        (traceforge-optimize-imports--query job nil)
      ((error quit) (traceforge-optimize-imports--finish job (error-message-string err))))))

(provide 'traceforge-optimize-imports)
;;; traceforge-optimize-imports.el ends here
