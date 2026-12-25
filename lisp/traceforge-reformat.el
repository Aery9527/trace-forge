;;; traceforge-reformat.el --- 依選區格式化程式碼 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-workbench)
(require 'traceforge-trust-ui)
(require 'traceforge-lsp)
(require 'traceforge-lsp-query)
(require 'traceforge-edit-response)
(require 'traceforge-edit-targets)
(require 'traceforge-workspace-edit)

(declare-function eglot-path-to-uri "eglot" (path &rest options))
(defvar c-basic-offset)

(cl-defstruct (traceforge-reformat (:conc-name traceforge-rf-))
  "來源分頁保留的操作、查詢和套用狀態。"
  scope snapshot cancel applying)

(defvar traceforge-reformat--job nil "尚未結束的格式化操作。")

(defun traceforge-reformat-active-p ()
  "格式化尚未結束時回傳 t。"
  (and traceforge-reformat--job t))

(defun traceforge-reformat--finish (job reason)
  "結束 JOB，釋放未移交的操作並提示 REASON。"
  (when (eq job traceforge-reformat--job)
    (setq traceforge-reformat--job nil)
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-reformat-cancel)
    (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-reformat-cancel)
    (unwind-protect
        (when-let* ((cancel (traceforge-rf-cancel job))) (funcall cancel))
      (when-let* ((scope (traceforge-rf-scope job))) (traceforge-edit-targets-release scope)))
    (message "%s" reason)
    t))

(defun traceforge-reformat-cancel ()
  "取消仍在等待的格式化，成功時回傳 t。"
  (interactive)
  (when-let* ((job traceforge-reformat--job)
              ((not (traceforge-rf-applying job))))
    (traceforge-reformat--finish job "已取消格式化")))

(defun traceforge-reformat--indent ()
  "依本行的第一個字元計算 Tab 與空格的票差，略過空白行與星號開頭的行。"
  (let ((first (char-after)))
    (skip-chars-forward " \t")
    (cond ((or (eolp) (eq (char-after) ?*)) 0)
          ((eq first ?\t) 1)
          ((eq first ?\s) -1)
          (t 0))))

(defun traceforge-reformat--tabs-p ()
  "Java 選段未涵蓋全檔時，檢查前 500 行是否較常用 Tab 縮排。"
  (when (and (use-region-p)
             (or (> (region-beginning) (point-min)) (< (region-end) (point-max))))
    (save-excursion
      (goto-char (point-min))
      (let ((score 0))
        (cl-loop repeat 500 until (eobp) do
                 (cl-incf score (traceforge-reformat--indent))
                 (forward-line 1))
        (> score 0)))))

(defun traceforge-reformat--options ()
  "產生目前語言的縮排寬度與空格偏好。"
  (if (derived-mode-p 'java-mode)
      (list :tabSize (if (and (integerp (bound-and-true-p c-basic-offset)) (> c-basic-offset 0))
                         c-basic-offset 4)
            :insertSpaces (if (traceforge-reformat--tabs-p) :json-false t))
    (list :tabSize (if (and (integerp tab-width) (> tab-width 0)) tab-width 8)
          :insertSpaces (if indent-tabs-mode :json-false t))))

(defun traceforge-reformat--anchor (pos role)
  "記錄角色 ROLE 在 POS 的標記，必要時附上距行首的縮排字元數。"
  (save-excursion
    (goto-char pos)
    (let ((start (line-beginning-position)))
      (back-to-indentation)
      (cond
       ((eolp) (cons (copy-marker pos) (and (eq role 'window) (= start pos) 0)))
       ((or (< pos (point)) (and (= pos start) (not (eq role 'cursor))))
        (cons (copy-marker (point)) (- pos start)))
       (t (cons (copy-marker pos) nil))))))

(defun traceforge-reformat--position (anchor)
  "找出 ANCHOR 在套用後的位置，原縮排偏移不超過新的縮排。"
  (if (null (cdr anchor)) (marker-position (car anchor))
    (save-excursion
      (goto-char (car anchor))
      (back-to-indentation)
      (min (point) (+ (line-beginning-position) (cdr anchor))))))

(defun traceforge-reformat--restore (anchors)
  "依 ANCHORS 還原視窗起點、游標和有效選區。"
  (set-window-start (selected-window) (traceforge-reformat--position (car anchors)) t)
  (goto-char (traceforge-reformat--position (cadr anchors)))
  (when-let* ((other (nth 2 anchors)))
    (set-mark (traceforge-reformat--position other))
    (setq mark-active t deactivate-mark nil)))

(defun traceforge-reformat--apply (job suggestion)
  "同步套用 JOB 的 SUGGESTION，只有真的改過文字時才還原位置。"
  (let* ((region (use-region-p))
         (anchors (list (traceforge-reformat--anchor (window-start) 'window)
                        (traceforge-reformat--anchor (point) (if region 'boundary 'cursor))
                        (and region (traceforge-reformat--anchor (mark) 'boundary))))
         counts reason)
    (setf (traceforge-rf-applying job) t)
    (unwind-protect
        (progn
          (traceforge-workspace-edit-source
           (traceforge-rf-scope job) suggestion
           (lambda (result error-text)
             (setf (traceforge-rf-scope job) nil)
             (setq counts result reason error-text)))
          (cond (reason reason)
                ((zerop (cdr counts)) "沒有變更")
                (t (traceforge-reformat--restore anchors)
                   (format "已格式化，修改 %d 處" (cdr counts)))))
      (dolist (anchor anchors) (when anchor (set-marker (car anchor) nil))))))

(defun traceforge-reformat--check-lines (raw coding)
  "以 CODING 解析 RAW，拒絕觸及選區以外行的修改。"
  (let* ((first (1- (line-number-at-pos (region-beginning) t)))
         (last (1- (line-number-at-pos (1- (region-end)) t)))
         (changes (traceforge-edit-response-parse raw (eglot-path-to-uri buffer-file-name) coding)))
    (dolist (location (traceforge-edit-change-locations (car changes)))
      (unless (and (<= first (car (traceforge-location-start location)))
                   (<= (car (traceforge-location-end location)) last))
        (user-error "格式化修改超出選取範圍所在行")))))

(defun traceforge-reformat--verify (job raw coding)
  "核對 JOB、修改 RAW 與欄位換算函式 CODING，交付單檔修改。"
  (traceforge-edit-targets-verify (traceforge-rf-scope job))
  (when buffer-read-only (user-error "唯讀分頁無法格式化"))
  (unless (equal (traceforge-rf-snapshot job) (traceforge-edit-response-snapshot (current-buffer)))
    (user-error "來源文件已改變，請重新格式化"))
  (cond
   ((or (null raw) (equal raw [])) "服務沒有提供格式化修改")
   ((not (vectorp raw)) "服務回傳的格式化修改格式錯誤")
   (t
    (when (use-region-p) (traceforge-reformat--check-lines raw coding))
    (traceforge-reformat--apply
     job (make-traceforge-source-edit :snapshot (traceforge-rf-snapshot job)
                                      :coding coding :raw raw)))))

(defun traceforge-reformat--reason (reason)
  "只顯示查詢失敗原因 REASON 的文字。"
  (let ((text (if (stringp reason) reason (and (plistp reason) (plist-get reason :message)))))
    (if (and (stringp text) (not (string-empty-p text)))
        (substring-no-properties text) "語言服務無法格式化")))

(defun traceforge-reformat--receiver (job)
  "建立 JOB 的接收函式，同一次呼叫中核對並套用修改。"
  (lambda (raw coding reason)
    (when (eq job traceforge-reformat--job)
      (setf (traceforge-rf-cancel job) nil)
      (traceforge-reformat--finish
       job (condition-case err
               (if reason (traceforge-reformat--reason reason)
                 (traceforge-reformat--verify job raw coding))
             ((error quit) (error-message-string err)))))))

(defun traceforge-reformat--query (job)
  "送出 JOB 的要求，登記失效通知，並在同步後記錄文件版本。"
  (let* ((receive (traceforge-reformat--receiver job))
         (lost (lambda () (traceforge-reformat--finish job "格式化查詢已失效")))
         (sent (traceforge-lsp-query-format
                (traceforge-reformat--options) #'traceforge-lsp-server receive))
         (cancel (and sent (traceforge-lsp-query-watch receive lost))))
    (cond
     ((not (eq job traceforge-reformat--job)) (when cancel (funcall cancel)))
     ((not cancel) (funcall lost))
     (t
      (setf (traceforge-rf-cancel job) cancel
            (traceforge-rf-snapshot job) (traceforge-edit-response-snapshot (current-buffer)))
      (message "正在格式化，Esc 取消")))))

(defun traceforge-reformat-start ()
  "要求語言服務格式化選區，未選取文字時格式化整份文件。"
  (interactive)
  (when buffer-read-only (user-error "唯讀分頁無法格式化"))
  (let ((job (make-traceforge-reformat :scope (traceforge-edit-targets-begin))))
    (setq traceforge-reformat--job job)
    (add-hook 'traceforge-workbench-stop-hook #'traceforge-reformat-cancel -100)
    (add-hook 'traceforge-trust-ui-session-hook #'traceforge-reformat-cancel -100)
    (condition-case err
        (traceforge-reformat--query job)
      ((error quit) (traceforge-reformat--finish job (error-message-string err))))))

(provide 'traceforge-reformat)
;;; traceforge-reformat.el ends here
