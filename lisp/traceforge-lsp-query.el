;;; traceforge-lsp-query.el --- 語言服務查詢 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'url-util)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(declare-function eglot-server-capable "eglot" (&rest feats))
(declare-function eglot-path-to-uri "eglot" (path &rest options))
(declare-function eglot--managed-buffers "eglot" (server))
(declare-function eglot--signal-textDocument/didChange "eglot" ())
(declare-function eglot--TextDocumentIdentifier "eglot" ())
(declare-function eglot-region-range "eglot" (from to))
(declare-function eglot--flymake-sniff-diagnostics "eglot" (beg &optional end))
(declare-function flymake-diagnostic-backend "flymake" (diag))
(declare-function flymake-diagnostic-data "flymake" (diag))
(declare-function eglot--TextDocumentPositionParams "eglot" ())
(declare-function jsonrpc-running-p "jsonrpc" (connection))
(declare-function jsonrpc-notify "jsonrpc" (connection method params))
(declare-function jsonrpc-async-request "jsonrpc" (connection method params &rest args))
(defvar eglot-move-to-linepos-function)
(defvar eglot-ignored-server-capabilities)

(cl-defstruct traceforge-query
  "一次查詢的來源、服務、位置換算方式和交付對象。"
  buffer window file mode tick point session resolve server coding callback id spec
  mark                                   ; 修正、整理匯入與格式化另記錄有效選區的另一端。
  receiver                               ; 呼叫端原本交付的函式，供登記時比對。
  lost                                   ; 尚未失效或取消的觀察者。
  timer)                                 ; 等候下一輪事件處理的失效通知。

(defvar traceforge-lsp-query--pending nil "目前唯一可交付的查詢。")
(defconst traceforge-lsp-query--timeout 30 "語言服務查詢的逾時秒數。")
(defconst traceforge-lsp-query--kinds
  '((definition :definitionProvider :textDocument/definition "定義")
    (references :referencesProvider :textDocument/references "用法")
    (implementation :implementationProvider :textDocument/implementation "實作")
    (typeDefinition :typeDefinitionProvider :textDocument/typeDefinition "型別宣告")
    (hover :hoverProvider :textDocument/hover "快速文件")
    (signatureHelp :signatureHelpProvider :textDocument/signatureHelp "參數提示")
    (quickfix :codeActionProvider :textDocument/codeAction "快速修正")
    (organizeImports :codeActionProvider :textDocument/codeAction "整理匯入")
    (prepareRename :renameProvider :textDocument/prepareRename "重新命名範圍"))
  "標準查詢的能力、要求名稱與提示用語。專用查詢可在第五欄提供參數。")

(defun traceforge-lsp-query--source-p ()
  "目前緩衝區是否為選取中的工作台編輯分頁。"
  (and (eq (selected-window) (traceforge-workbench-editor-window))
       (eq (window-buffer) (current-buffer))
       (memq (current-buffer) (traceforge-workbench-tabs))
       buffer-file-name))

(defun traceforge-lsp-query--mark (spec)
  "修正、整理匯入與格式化要求 SPEC 記錄選區，回傳游標以外的端點或 nil。"
  (and (memq (car spec) '(quickfix organizeImports resolveAction formatting rangeFormatting))
       (use-region-p) (mark)))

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
                  (equal (traceforge-query-mark job)
                         (traceforge-lsp-query--mark (traceforge-query-spec job)))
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

(defun traceforge-lsp-query--unwatch (job)
  "停止觀察 JOB，包含已排入但尚未送出的通知。"
  (setf (traceforge-query-lost job) nil)
  (when-let* ((timer (traceforge-query-timer job)))
    (cancel-timer timer)
    (setf (traceforge-query-timer job) nil)))

(defun traceforge-lsp-query--lost (job)
  "在撤銷 JOB 的流程之外僅通知一次。"
  (when-let* ((lost (traceforge-query-lost job)))
    (setf (traceforge-query-lost job) nil (traceforge-query-timer job) nil)
    (condition-case err
        (funcall lost)
      ((error quit) (message "查詢失效通知失敗。%s" (error-message-string err))))))

(defun traceforge-lsp-query--defer (job)
  "JOB 無法交付時，排程通知仍在等待的觀察者。"
  (when (traceforge-query-lost job)
    (setf (traceforge-query-timer job) (run-at-time 0 nil #'traceforge-lsp-query--lost job))))

(defun traceforge-lsp-query-watch (receiver lost)
  "為原接收者 RECEIVER 登記失效通知 LOST，成功時回傳專用的取消函式。
送出查詢後立即登記。若已結束、已有觀察者或接收者不同，回傳 nil。"
  (cl-check-type receiver function)
  (cl-check-type lost function)
  (when-let* ((job traceforge-lsp-query--pending)
              ((eq receiver (traceforge-query-receiver job)))
              ((not (traceforge-query-lost job))))
    (setf (traceforge-query-lost job) lost)
    (lambda ()
      (traceforge-lsp-query--unwatch job)
      (when (eq job traceforge-lsp-query--pending)
        (traceforge-lsp-query-cancel)))))

(defun traceforge-lsp-query-cancel ()
  "撤銷目前工作台的查詢。有查詢時回傳 t。"
  (when-let* ((job traceforge-lsp-query--pending))
    (traceforge-lsp-query--release)
    (traceforge-lsp-query--defer job)
    (traceforge-lsp-query--notify job)
    t))

(defun traceforge-lsp-query--check ()
  "使用者操作後取消已過期的要求。"
  (when-let* ((job traceforge-lsp-query--pending)
              ((not (traceforge-lsp-query--valid-p job)))
              ((eq traceforge-lsp-query--pending job)))
    (traceforge-lsp-query-cancel)))

(defun traceforge-lsp-query--receiver (callback name)
  "包裝 CALLBACK，攔截接收者的錯誤並指出查詢名稱 NAME。"
  (lambda (raw coding reason)
    (condition-case err
        (funcall callback raw coding reason)
      ((error quit) (message "處理%s查詢結果失敗。%s" name (error-message-string err))))))

(defun traceforge-lsp-query--take (job)
  "只有 JOB 仍是目前查詢時，才結束此項工作並回傳 t。"
  (when (eq job traceforge-lsp-query--pending)
    (traceforge-lsp-query--release)
    t))

(defun traceforge-lsp-query--finish (job raw reason)
  "若 JOB 仍有效，在來源分頁交付 RAW 或 REASON。"
  (let ((valid (and (eq job traceforge-lsp-query--pending)
                    (traceforge-lsp-query--valid-p job))))
    (when (traceforge-lsp-query--take job)
      (if (not valid) (traceforge-lsp-query--defer job)
        (traceforge-lsp-query--unwatch job)
        (with-current-buffer (traceforge-query-buffer job)
          (funcall (traceforge-query-callback job) raw
                   (unless reason (traceforge-query-coding job)) reason))))))

(defun traceforge-lsp-query--expired (job)
  "在 JOB 逾時後結束要求，並通知服務。"
  (when (eq job traceforge-lsp-query--pending)
    (traceforge-lsp-query--finish job nil (concat (nth 3 (traceforge-query-spec job)) "查詢逾時"))
    (traceforge-lsp-query--notify job)))

(defconst traceforge-lsp-query--settings "java.project.getSettings" "Java 來源目錄查詢命令。")

(defun traceforge-lsp-query--capable (spec)
  "核對 SPEC，只在讀取能力時暫時放行本次手動要求。"
  (let* ((capability (nth 1 spec))
         (eglot-ignored-server-capabilities
          (if (memq capability '(:hoverProvider :signatureHelpProvider :renameProvider
                                 :executeCommandProvider :codeActionProvider
                                 :documentFormattingProvider :documentRangeFormattingProvider))
              (remq capability eglot-ignored-server-capabilities)
            eglot-ignored-server-capabilities))
         (value (eglot-server-capable capability)))
    (pcase (car spec)
      ('resolveAction (and (plistp value) (eq t (plist-get value :resolveProvider))))
      ('prepareRename (and (plistp value) (eq t (plist-get value :prepareProvider))))
      ('java-roots
       (let ((commands (and (plistp value) (plist-get value :commands))))
         (and (eq major-mode 'java-mode) (vectorp commands)
              (seq-contains-p commands traceforge-lsp-query--settings #'equal))))
      (_ (not (memq value '(nil :json-false)))))))

(defun traceforge-lsp-query--prepare (spec resolve callback)
  "以 RESOLVE 取得連線，核對查詢規格 SPEC 並記下 CALLBACK 和查詢情境。"
  (unless (traceforge-lsp-query--source-p) (user-error "請先選取編輯分頁"))
  (let ((session (or (traceforge-trust-ui-session) (user-error "工作台尚未信任此專案")))
        (server (funcall resolve)))
    (when (stringp server) (user-error "%s" server))
    (unless (and server (jsonrpc-running-p server)) (user-error "語言服務未啟動"))
    (when (and (nth 1 spec) (not (traceforge-lsp-query--capable spec)))
      (user-error "語言服務不支援%s查詢" (nth 3 spec)))
    (make-traceforge-query
     :buffer (current-buffer) :window (selected-window) :file buffer-file-name
     :mode major-mode :tick (buffer-chars-modified-tick) :point (point)
     :mark (traceforge-lsp-query--mark spec)
     :session session :resolve resolve :server server
     :coding eglot-move-to-linepos-function :callback callback :spec spec)))

(defun traceforge-lsp-query--diagnostics (beg &optional end)
  "取得 BEG 所在或與 BEG 至 END 相交的有效服務診斷。"
  (cl-loop for diag in (eglot--flymake-sniff-diagnostics beg end)
           when (eq (flymake-diagnostic-backend diag) 'eglot-flymake-backend)
           collect (alist-get 'eglot-lsp-diag (flymake-diagnostic-data diag))))

(defun traceforge-lsp-query--at-point ()
  "找出游標處的診斷。剛打完錯誤文字時，游標可能緊接在診斷終點。"
  (or (traceforge-lsp-query--diagnostics (point))
      (unless (bolp) (traceforge-lsp-query--diagnostics (1- (point))))))

(defun traceforge-lsp-query--quickfix (diagnostic)
  "同步後建立快速修正要求。補查 DIAGNOSTIC 時沿用服務的原始範圍。"
  (let* ((region (use-region-p))
         (beg (if region (region-beginning) (point)))
         (end (if region (region-end) beg))
         (diagnostics (cond (diagnostic (list diagnostic))
                            (region (traceforge-lsp-query--diagnostics beg end))
                            (t (traceforge-lsp-query--at-point)))))
    (list :textDocument (eglot--TextDocumentIdentifier)
          :range (if diagnostic (plist-get diagnostic :range) (eglot-region-range beg end))
          :context (list :diagnostics (vconcat diagnostics) :only ["quickfix"] :triggerKind 1))))

(defun traceforge-lsp-query--format-range ()
  "換算原選區。終點在行首時排除最後一個換行，避免服務調整下一行的縮排。"
  (let* ((beg (region-beginning)) (end (region-end))
         (limit (if (eq (char-before end) ?\n) (1- end) end)))
    (unless (< beg limit) (user-error "請選取要格式化的文字，不能只選換行"))
    (eglot-region-range beg limit)))

(defun traceforge-lsp-query--params (spec)
  "同步文件後依 SPEC 產生查詢參數。Python 查用法時保留宣告，以免漏掉查詢處。"
  (pcase (car spec)
    ((or 'class 'resolveAction) (nth 4 spec))
    ('java-roots
     (list :command traceforge-lsp-query--settings
           :arguments (vector (eglot-path-to-uri buffer-file-name)
                              ["org.eclipse.jdt.ls.core.sourcePaths"])))
    ('quickfix (traceforge-lsp-query--quickfix (nth 4 spec)))
    ('organizeImports
     (save-restriction
       (widen)
       (list :textDocument (eglot--TextDocumentIdentifier)
             :range (eglot-region-range (point-min) (point-max))
             :context '(:diagnostics [] :only ["source.organizeImports"] :triggerKind 1))))
    ((or 'formatting 'rangeFormatting)
     (append (list :textDocument (eglot--TextDocumentIdentifier) :options (nth 4 spec))
             (when (eq (car spec) 'rangeFormatting)
               (list :range (traceforge-lsp-query--format-range)))))
    ('rename (append (eglot--TextDocumentPositionParams) (nth 4 spec)))
    ('references
     (let ((include (if (eq major-mode 'python-mode) t :json-false)))
       (append (eglot--TextDocumentPositionParams) (list :context (list :includeDeclaration include)))))
    (_ (eglot--TextDocumentPositionParams))))

(defun traceforge-lsp-query--send (job)
  "同步 JOB 所屬服務待送的修改後，非同步送出查詢。"
  (let ((server (traceforge-query-server job))
        (spec (traceforge-query-spec job)))
    (dolist (document (eglot--managed-buffers server))
      (when (buffer-live-p document)
        (with-current-buffer document (eglot--signal-textDocument/didChange))))
    (unless (jsonrpc-running-p server) (user-error "同步時語言服務已中斷"))
    (when (and (traceforge-lsp-query--valid-p job)
               (eq job traceforge-lsp-query--pending))
      (setf (traceforge-query-id job)
            (car (jsonrpc-async-request
                  server (nth 2 spec) (traceforge-lsp-query--params spec)
                  :success-fn (lambda (raw) (traceforge-lsp-query--finish job raw nil))
                  :error-fn (lambda (reason) (traceforge-lsp-query--finish job nil reason))
                  :timeout traceforge-lsp-query--timeout
                  :timeout-fn (lambda () (traceforge-lsp-query--expired job)))))
      t)))

(defun traceforge-lsp-query--start (spec resolve callback)
  "依 SPEC 要求 RESOLVE 提供服務，將查詢結果交給 CALLBACK。"
  (cl-check-type resolve function)
  (cl-check-type callback function)
  (let ((receive (traceforge-lsp-query--receiver callback (nth 3 spec)))
        (source (current-buffer)) job)
    (traceforge-lsp-query-cancel)
    (condition-case err
        (progn
          (setq job (traceforge-lsp-query--prepare spec resolve receive)
                traceforge-lsp-query--pending job)
          (setf (traceforge-query-receiver job) callback)
          (add-hook 'post-command-hook #'traceforge-lsp-query--check)
          (or (traceforge-lsp-query--send job)
              (progn (traceforge-lsp-query--take job) nil)))
      ((error quit)
       (when (and (traceforge-lsp-query--take job) (buffer-live-p source))
         (with-current-buffer source
           (funcall receive nil nil (error-message-string err))))
       nil))))

(defun traceforge-lsp-query-request (kind resolve callback)
  "在目前文件查詢 KIND，以 RESOLVE 取得目前服務，交給 CALLBACK 結果、欄位換算函式和原因。
KIND 限於 definition、references、implementation、typeDefinition、
hover、signatureHelp、quickfix、organizeImports 或 prepareRename。
送出後回傳 t。初始條件不符或送出失敗時先交付原因再回傳 nil。
同步期間若情境失效或查詢被取代，回傳 nil，不交付結果或原因。"
  (let ((spec (assq kind traceforge-lsp-query--kinds)))
    (unless spec
      (signal 'wrong-type-argument
              (list (cons 'member (mapcar #'car traceforge-lsp-query--kinds)) kind)))
    (traceforge-lsp-query--start spec resolve callback)))

(defun traceforge-lsp-query-format (options resolve callback)
  "以 OPTIONS 查詢選段或全檔的格式化修改。由 RESOLVE 取得服務，交給 CALLBACK。"
  (unless (and (plistp options) (length= options 4)
               (integerp (plist-get options :tabSize))
               (<= 1 (plist-get options :tabSize) 2147483647)
               (memq (plist-get options :insertSpaces) '(t :json-false)))
    (signal 'wrong-type-argument (list 'formatting-options options)))
  (let ((spec (if (use-region-p)
                  '(rangeFormatting :documentRangeFormattingProvider
                                    :textDocument/rangeFormatting "選取範圍格式化")
                '(formatting :documentFormattingProvider :textDocument/formatting "全檔格式化"))))
    (traceforge-lsp-query--start (append spec (list (copy-sequence options))) resolve callback)))

(defconst traceforge-lsp-query--class-prefix "jdt://contents/" "Java 類別內容的 URI 前綴。")

(defun traceforge-lsp-query-class (uri resolve callback)
  "以 RESOLVE 取得服務，要求原始 URI 的 Java 類別內容，交給 CALLBACK。"
  (unless (and (stringp uri) (string-prefix-p traceforge-lsp-query--class-prefix uri)
               (> (length uri) (length traceforge-lsp-query--class-prefix)))
    (signal 'wrong-type-argument (list 'jdt-contents-uri uri)))
  (traceforge-lsp-query--start
   (list 'class nil :java/classFileContents "類別原始碼" (list :uri uri)) resolve callback))

(defun traceforge-lsp-query-rename (name resolve callback)
  "以 RESOLVE 取得服務，要求改為 NAME 的建議並交給 CALLBACK。"
  (unless (and (stringp name) (not (string-empty-p name))
               (not (seq-some (lambda (char)
                                (memq (get-char-code-property char 'general-category) '(Cc Zs Zl Zp)))
                              name)))
    (signal 'wrong-type-argument (list 'rename-identifier name)))
  (traceforge-lsp-query--start
   (list 'rename :renameProvider :textDocument/rename "重新命名"
         (list :newName (substring-no-properties name)))
   resolve callback))

(defconst traceforge-lsp-query--resolve-action
  '(resolveAction :codeActionProvider :codeAction/resolve "解析修正")
  "取得選定修正詳細內容所需的能力與方法。")

(defun traceforge-lsp-query-can-resolve-p ()
  "從已核對的來源分頁查詢目前服務是否明示支援解析修正。"
  (traceforge-lsp-query--capable traceforge-lsp-query--resolve-action))

(defun traceforge-lsp-query-resolve-action (action resolve callback)
  "以 RESOLVE 取得服務，解析 ACTION，交付 CALLBACK。"
  (unless (and action (plistp action))
    (signal 'wrong-type-argument (list 'nonempty-plist action)))
  (traceforge-lsp-query--start
   (append traceforge-lsp-query--resolve-action (list action)) resolve callback))

(defun traceforge-lsp-query-java-roots (resolve callback)
  "以 RESOLVE 取得服務，要求 Java 來源目錄並交給 CALLBACK。"
  (traceforge-lsp-query--start
   '(java-roots :executeCommandProvider :workspace/executeCommand "Java 來源目錄")
   resolve callback))

(defun traceforge-lsp-query-definition (resolve callback)
  "以 RESOLVE 取得目前文件的服務，將定義查詢結果交給 CALLBACK。"
  (traceforge-lsp-query-request 'definition resolve callback))

(cl-defstruct traceforge-location
  "服務回報的檔名、起訖位置與來源文件的欄位移動函式。"
  file start end coding)

(defconst traceforge-lsp-query--max-coordinate 2147483647 "語言服務協定的行與欄上限。")

(defun traceforge-lsp-query--digit (byte)
  "將十六進位 BYTE 換成數值，其他字元則中止這筆解碼。"
  (unless (or (<= ?0 byte ?9) (<= ?A byte ?F) (<= ?a byte ?f))
    (throw 'traceforge-invalid-escape nil))
  (url-unhex byte))

(defun traceforge-lsp-query--octet (bytes start)
  "取出 BYTES 在 START 開始的百分比編碼，缺少數字時中止這筆解碼。"
  (unless (< (+ start 2) (length bytes)) (throw 'traceforge-invalid-escape nil))
  (+ (* 16 (traceforge-lsp-query--digit (aref bytes (1+ start))))
     (traceforge-lsp-query--digit (aref bytes (+ start 2)))))

(defun traceforge-lsp-query--decode (bytes)
  "在專用單位元組字串 BYTES 中原地解開百分比編碼，避免反覆複製前後綴。"
  (let ((in 0) (out 0) (size (length bytes)))
    (while (< in size)
      (let ((byte (aref bytes in)))
        (when (= byte ?%)
          (setq byte (traceforge-lsp-query--octet bytes in) in (+ in 2)))
        (aset bytes out byte)
        (setq in (1+ in) out (1+ out))))
    (decode-coding-string (substring bytes 0 out) 'utf-8-unix)))

(defun traceforge-lsp-query--file (uri)
  "將 URI 解碼為本機 Windows 檔名，無效時回傳 nil，不存取磁碟。"
  (let ((case-fold-search t))
    (when (and (stringp uri)
               (string-match-p (rx bos "file:///" (in "a-z") (or ":" "%3a") "/" nonl) uri)
               (not (string-match-p (rx (or (any "?#\\") "%2f" "%5c" (seq "/" eos))) uri)))
      (let* ((bytes (encode-coding-string (substring-no-properties uri 8) 'utf-8-unix))
             (path (catch 'traceforge-invalid-escape (traceforge-lsp-query--decode bytes))))
        ;; 無效的 UTF-8 位元組可能被保留為 Emacs 的原始位元組字元。
        (and path
             (not (string-match-p (rx (any (#x110000 . #x3fffff))) path))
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

(defun traceforge-lsp-query--range (range)
  "解析 RANGE，依序回傳起點與終點的配對，無效時回傳 nil。"
  (when-let* (((plistp range))
              (start (traceforge-lsp-query--position (plist-get range :start)))
              (end (traceforge-lsp-query--position (plist-get range :end)))
              ((or (< (car start) (car end))
                   (and (= (car start) (car end)) (<= (cdr start) (cdr end))))))
    (cons start end)))

(defun traceforge-lsp-query--error-p (diagnostic)
  "檢查 DIAGNOSTIC 是否為錯誤。Eglot 把未標示嚴重度的診斷視為錯誤。"
  (and diagnostic (plistp diagnostic)
       (or (not (plist-member diagnostic :severity))
           (eq (plist-get diagnostic :severity) 1))))

(defun traceforge-lsp-query--error-start (diagnostic)
  "回傳有效錯誤 DIAGNOSTIC 的原始起點，保留服務的欄位編碼。"
  (and (traceforge-lsp-query--error-p diagnostic)
       (car (traceforge-lsp-query--range (plist-get diagnostic :range)))))

(defun traceforge-lsp-query--first-errors (entries)
  "依 ENTRIES 的起始欄排序，取出前三筆不同的診斷。"
  (let ((sorted (cl-stable-sort entries #'< :key #'car)) result)
    (while (and sorted (length< result 3))
      (cl-pushnew (cdr (pop sorted)) result :test #'equal))
    (nreverse result)))

(defun traceforge-lsp-query-line-errors ()
  "在首次查詢回覆後取得本行其他錯誤。有選區或游標處已有錯誤時不補查。"
  (unless (or (use-region-p)
              (seq-some #'traceforge-lsp-query--error-p (traceforge-lsp-query--at-point)))
    (save-restriction
      (widen)
      (let* ((line (1- (line-number-at-pos nil t)))
             (eol (line-end-position))
             ;; Flymake 可能把空白末行的零長度診斷標在前一行。
             (beg (line-beginning-position (if (= eol (point-max)) 0 1)))
             (items (traceforge-lsp-query--diagnostics beg (min (point-max) (1+ eol)))))
        (traceforge-lsp-query--first-errors
         (cl-loop for item in items
                  for start = (traceforge-lsp-query--error-start item)
                  when (eq line (car start)) collect (cons (cdr start) item)))))))

(defun traceforge-lsp-query-fix-error (diagnostic resolve callback)
  "透過 RESOLVE 補查 DIAGNOSTIC，將結果交給 CALLBACK。呼叫端核對文件快照。"
  (unless (traceforge-lsp-query--error-start diagnostic)
    (signal 'wrong-type-argument (list 'error-diagnostic diagnostic)))
  (traceforge-lsp-query--start
   (append (assq 'quickfix traceforge-lsp-query--kinds) (list diagnostic))
   resolve callback))

(defun traceforge-lsp-query--location (item coding previous)
  "解析 ITEM 的範圍並保留 CODING，僅重用 PREVIOUS 中完全相同 URI 的檔名。"
  (when-let* (((plistp item))
              (linked (if (plist-member item :targetUri) 'link 'plain))
              (range (plist-get item (if (eq linked 'link) :targetSelectionRange :range)))
              (bounds (traceforge-lsp-query--range range))
              (uri (plist-get item (if (eq linked 'link) :targetUri :uri)))
              (file (if (equal uri (car previous)) (cdr previous)
                      (traceforge-lsp-query--file uri))))
    (setcar previous uri)
    (setcdr previous file)
    (make-traceforge-location :file file :start (car bounds) :end (cdr bounds) :coding coding)))

(defun traceforge-lsp-query-locations (raw coding)
  "解析 RAW 並保留欄位換算函式 CODING，回傳 (目標清單 . 略過筆數)。
空結果沒有目標。若有資料但全數無效，則回報錯誤。
同一次解析的檔名字串可能共用，呼叫端不可就地修改。"
  (cl-check-type coding function)
  (save-match-data
    (let ((items (cond ((null raw) nil) ((vectorp raw) raw) (t (list raw))))
          (previous (cons nil nil)) (skipped 0) targets)
      (seq-doseq (item items)
        (if-let* ((location (traceforge-lsp-query--location item coding previous)))
            (push location targets)
          (cl-incf skipped)))
      (when (and (null targets) (> skipped 0)) (user-error "位置無效，共 %d 筆" skipped))
      (cons (nreverse targets) skipped))))

(provide 'traceforge-lsp-query)
;;; traceforge-lsp-query.el ends here
