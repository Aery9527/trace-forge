;;; traceforge-lsp-query.el --- 語言服務查詢 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'url-util)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(declare-function eglot-server-capable "eglot" (&rest feats))
(declare-function eglot--managed-buffers "eglot" (server))
(declare-function eglot--signal-textDocument/didChange "eglot" ())
(declare-function eglot--TextDocumentPositionParams "eglot" ())
(declare-function jsonrpc-running-p "jsonrpc" (connection))
(declare-function jsonrpc-notify "jsonrpc" (connection method params))
(declare-function jsonrpc-async-request "jsonrpc" (connection method params &rest args))
(defvar eglot-move-to-linepos-function)

(cl-defstruct traceforge-query
  "一次查詢的來源、服務、位置換算方式和交付對象。"
  buffer window file mode tick point session resolve server coding callback id)

(defvar traceforge-lsp-query--pending nil "目前唯一可交付的查詢。")
(defconst traceforge-lsp-query--timeout 30 "定義查詢的逾時秒數。")

(defun traceforge-lsp-query--source-p ()
  "目前緩衝區是否為選取中的工作台編輯分頁。"
  (and (eq (selected-window) (traceforge-workbench-editor-window))
       (eq (window-buffer) (current-buffer))
       (memq (current-buffer) (traceforge-workbench-tabs))
       buffer-file-name))

(defun traceforge-lsp-query--valid-p (job)
  "確認 JOB 仍可在原分頁交付。查詢服務狀態失敗也視為無效。"
  (condition-case nil
      (and (buffer-live-p (traceforge-query-buffer job))
           (eq (selected-window) (traceforge-query-window job))
           (with-current-buffer (traceforge-query-buffer job)
             (and (traceforge-lsp-query--source-p)
                  (eq (traceforge-query-session job) (traceforge-trust-ui-session))
                  (equal (traceforge-query-file job) buffer-file-name)
                  (eq (traceforge-query-mode job) major-mode)
                  (= (traceforge-query-tick job) (buffer-chars-modified-tick))
                  (= (traceforge-query-point job) (point))
                  (eq (funcall (traceforge-query-resolve job)) (traceforge-query-server job))
                  (jsonrpc-running-p (traceforge-query-server job)))))
    ((error quit) nil)))

(defun traceforge-lsp-query--release ()
  "撤回交付資格，再讓伺服器或接收者處理後續動作。"
  (setq traceforge-lsp-query--pending nil)
  (remove-hook 'post-command-hook #'traceforge-lsp-query--check))

(defun traceforge-lsp-query--notify (job)
  "在連線仍有效時通知伺服器取消 JOB。"
  (let ((server (traceforge-query-server job))
        (id (traceforge-query-id job)))
    (condition-case err
        (when (and id (jsonrpc-running-p server))
          (jsonrpc-notify server :$/cancelRequest (list :id id)))
      ((error quit) (message "無法通知服務取消查詢。%s" (error-message-string err))))))

(defun traceforge-lsp-query-active-p ()
  "仍有等待交付的查詢時回傳 t。"
  (and traceforge-lsp-query--pending t))

(defun traceforge-lsp-query-cancel ()
  "撤銷目前工作台的查詢。有查詢時回傳 t。"
  (when-let* ((job traceforge-lsp-query--pending))
    (traceforge-lsp-query--release)
    (traceforge-lsp-query--notify job)
    t))

(defun traceforge-lsp-query--check ()
  "使用者操作後取消已過期的要求。"
  (when-let* ((job traceforge-lsp-query--pending)
              ((not (traceforge-lsp-query--valid-p job)))
              ((eq traceforge-lsp-query--pending job)))
    (traceforge-lsp-query-cancel)))

(defun traceforge-lsp-query--deliver (callback result reason)
  "以 CALLBACK 交付 RESULT 的原值和欄位換算函式，或失敗 REASON。"
  (condition-case err
      (funcall callback (car result) (cdr result) reason)
    ((error quit) (message "處理定義查詢結果失敗。%s" (error-message-string err)))))

(defun traceforge-lsp-query--take (job)
  "只有 JOB 仍是目前查詢時，才結束此項工作並回傳 t。"
  (when (eq job traceforge-lsp-query--pending)
    (traceforge-lsp-query--release)
    t))

(defun traceforge-lsp-query--finish (job raw reason)
  "若 JOB 仍有效，在來源分頁交付 RAW 或 REASON。"
  (let ((valid (and (eq job traceforge-lsp-query--pending)
                    (traceforge-lsp-query--valid-p job))))
    (when (and (traceforge-lsp-query--take job) valid)
      (with-current-buffer (traceforge-query-buffer job)
        (traceforge-lsp-query--deliver
         (traceforge-query-callback job)
         (unless reason (cons raw (traceforge-query-coding job))) reason)))))

(defun traceforge-lsp-query--expired (job)
  "在 JOB 逾時後結束要求，並通知服務。"
  (when (eq job traceforge-lsp-query--pending)
    (traceforge-lsp-query--finish job nil "定義查詢逾時")
    (traceforge-lsp-query--notify job)))

(defun traceforge-lsp-query--prepare (resolve callback)
  "為目前文件以 RESOLVE 取得連線，記下 CALLBACK 和查詢情境。"
  (unless (traceforge-lsp-query--source-p) (user-error "請先選取編輯分頁"))
  (let ((session (or (traceforge-trust-ui-session) (user-error "工作台尚未信任此專案")))
        (server (funcall resolve)))
    (when (stringp server) (user-error "%s" server))
    (unless (and server (jsonrpc-running-p server)) (user-error "語言服務未啟動"))
    (unless (eglot-server-capable :definitionProvider)
      (user-error "語言服務不支援定義查詢"))
    (make-traceforge-query
     :buffer (current-buffer) :window (selected-window) :file buffer-file-name
     :mode major-mode :tick (buffer-chars-modified-tick) :point (point)
     :session session :resolve resolve :server server
     :coding eglot-move-to-linepos-function :callback callback)))

(defun traceforge-lsp-query--send (job)
  "同步 JOB 所屬服務待送的修改後，非同步要求定義位置。"
  (let ((server (traceforge-query-server job)))
    (dolist (document (eglot--managed-buffers server))
      (when (buffer-live-p document)
        (with-current-buffer document (eglot--signal-textDocument/didChange))))
    (unless (jsonrpc-running-p server) (user-error "同步時語言服務已中斷"))
    (when (and (traceforge-lsp-query--valid-p job)
               (eq job traceforge-lsp-query--pending))
      (setf (traceforge-query-id job)
            (car (jsonrpc-async-request
                  server :textDocument/definition (eglot--TextDocumentPositionParams)
                  :success-fn (lambda (raw) (traceforge-lsp-query--finish job raw nil))
                  :error-fn (lambda (reason) (traceforge-lsp-query--finish job nil reason))
                  :timeout traceforge-lsp-query--timeout
                  :timeout-fn (lambda () (traceforge-lsp-query--expired job)))))
      t)))

(defun traceforge-lsp-query-definition (resolve callback)
  "以 RESOLVE 取得目前文件的服務，交給 CALLBACK 結果、欄位換算函式和原因。
送出後回傳 t。初始條件不符或送出失敗時先交付原因再回傳 nil。
同步期間若情境失效或查詢被取代，回傳 nil，不交付結果或原因。"
  (cl-check-type resolve function)
  (cl-check-type callback function)
  (traceforge-lsp-query-cancel)
  (let ((source (current-buffer)) job)
    (condition-case err
        (progn
          (setq job (traceforge-lsp-query--prepare resolve callback)
                traceforge-lsp-query--pending job)
          (add-hook 'post-command-hook #'traceforge-lsp-query--check)
          (or (traceforge-lsp-query--send job)
              (progn (traceforge-lsp-query--take job) nil)))
      ((error quit)
       (when (and (traceforge-lsp-query--take job) (buffer-live-p source))
         (with-current-buffer source
           (traceforge-lsp-query--deliver callback nil (error-message-string err))))
       nil))))

(cl-defstruct traceforge-location
  "服務回報的檔名、起訖位置與來源文件的欄位移動函式。"
  file start end coding)

(defconst traceforge-lsp-query--max-coordinate 2147483647 "語言服務協定的行與欄上限。")

(defun traceforge-lsp-query--file (uri)
  "將 URI 解碼為本機 Windows 檔名，無效時回傳 nil，不存取磁碟。"
  (let ((case-fold-search t))
    (when (and (stringp uri)
               (string-match-p (rx bos "file:///" (in "a-z") (or ":" "%3a") "/" nonl) uri)
               (not (string-match-p (rx (or (any "?#\\") "%2f" "%5c" (seq "/" eos))) uri))
               (not (string-search "%" (replace-regexp-in-string "%[0-9a-f][0-9a-f]" "" uri))))
      (let* ((bytes (encode-coding-string (substring-no-properties uri 8) 'utf-8-unix))
             (path (decode-coding-string (url-unhex-string bytes t) 'utf-8-unix)))
        ;; 無效的 UTF-8 位元組可能被保留為 Emacs 的原始位元組字元。
        (and (not (string-match-p (rx (any (#x110000 . #x3fffff))) path))
             (ignore-error user-error (traceforge-trust-directory path))
             path)))))

(defun traceforge-lsp-query--position (value)
  "解析 VALUE 中的零起算行號與欄位，兩者都有效才回傳數對。"
  (when (plistp value)
    (let ((line (plist-get value :line))
          (column (plist-get value :character)))
      (and (natnump line) (<= line traceforge-lsp-query--max-coordinate)
           (natnump column) (<= column traceforge-lsp-query--max-coordinate)
           (cons line column)))))

(defun traceforge-lsp-query--location (item coding)
  "取出 ITEM 中的有效檔名與範圍，保留 CODING 到實際跳轉時再換算。"
  (when-let* (((plistp item))
              (linked (if (plist-member item :targetUri) 'link 'plain))
              (range (plist-get item (if (eq linked 'link) :targetSelectionRange :range)))
              ((plistp range))
              (start (traceforge-lsp-query--position (plist-get range :start)))
              (end (traceforge-lsp-query--position (plist-get range :end)))
              ((or (< (car start) (car end))
                   (and (= (car start) (car end)) (<= (cdr start) (cdr end)))))
              (uri (plist-get item (if (eq linked 'link) :targetUri :uri)))
              (file (traceforge-lsp-query--file uri)))
    (make-traceforge-location :file file :start start :end end :coding coding)))

(defun traceforge-lsp-query-locations (raw coding)
  "解析 RAW 並保留欄位換算函式 CODING，回傳 (目標清單 . 略過筆數)。
空結果沒有目標。若有資料但全數無效，則回報錯誤。"
  (cl-check-type coding function)
  (save-match-data
    (let ((items (cond ((null raw) nil) ((vectorp raw) raw) (t (list raw))))
          (skipped 0) targets)
      (seq-doseq (item items)
        (if-let* ((location (traceforge-lsp-query--location item coding)))
            (push location targets)
          (cl-incf skipped)))
      (when (and (null targets) (> skipped 0)) (user-error "位置無效，共 %d 筆" skipped))
      (cons (nreverse targets) skipped))))

(provide 'traceforge-lsp-query)
;;; traceforge-lsp-query.el ends here
