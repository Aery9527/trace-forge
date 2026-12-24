;;; traceforge-go-lsp.el --- Go 語言服務 -*- lexical-binding: t; -*-
(require 'eglot)
(require 'traceforge-go-workspace)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)
(require 'url-util)

(defvar traceforge-go-lsp--timeout 30 "等待 gopls 回應初始化要求的秒數上限。")

(cl-defstruct traceforge-go-link
  "一個模組在本次信任期間的連線與已通過檢查的文件。"
  project files server process timer ready rejection)

(defvar traceforge-go-lsp--links nil "仍有效的 Go 連線，包含正在握手的連線。")
(defvar traceforge-go-lsp--requests nil "以文件為鍵，保留最後一次尚未回報的要求。")
(defvar-local traceforge-go-lsp--problem nil "目前分頁的最近一次失敗原因。")
(defvar traceforge-go-lsp-state-hook nil "工作區檢查或 Go 連線狀態改變後的通知。")

(defun traceforge-go-lsp--notify (receiver)
  "通知 RECEIVER 重新查詢分頁，失敗時讓其他接收者繼續。"
  (condition-case err
      (funcall receiver)
    ((error quit) (message "Go 服務狀態通知失敗。%s" (error-message-string err))))
  nil)

(defun traceforge-go-lsp--owner ()
  "取得曾核准目前文件且仍在使用的連線。"
  (seq-find (lambda (link) (assq (current-buffer) (traceforge-go-link-files link)))
            traceforge-go-lsp--links))

(defun traceforge-go-lsp--eligible-p ()
  "目前文件是否為受信任工作台的 Go 來源分頁。"
  (and (eq major-mode 'go-mode) buffer-file-name
       (string-suffix-p ".go" buffer-file-name t)
       (memq (current-buffer) (traceforge-workbench-tabs))
       (traceforge-trust-ui-session)))

(defun traceforge-go-lsp--forget ()
  "捨棄目前文件尚未完成的要求。"
  (when (assq (current-buffer) traceforge-go-lsp--requests)
    (setq traceforge-go-lsp--requests
          (assq-delete-all (current-buffer) traceforge-go-lsp--requests))
    (traceforge-go-workspace-cancel)))

(defun traceforge-go-lsp--fail (reason)
  "保留目前文件無法使用服務的 REASON。"
  (setq traceforge-go-lsp--problem reason)
  (message "Go  %s" reason))

(defun traceforge-go-lsp--checked (request tools reason)
  "只在 REQUEST 仍有效時處理 TOOLS 或 REASON。"
  (when (memq request traceforge-go-lsp--requests)
    (setq traceforge-go-lsp--requests (delq request traceforge-go-lsp--requests))
    (with-current-buffer (car request)
      (when (and (eq (traceforge-go-lsp--eligible-p) (nth 2 request))
                 (equal buffer-file-name (nth 1 request)))
        (condition-case err
            (if reason (traceforge-go-lsp--fail reason)
              (traceforge-go-lsp--join tools (nth 2 request)))
          (error (traceforge-go-lsp--fail (error-message-string err))))
        (run-hook-wrapped 'traceforge-go-lsp-state-hook #'traceforge-go-lsp--notify)))))

(defconst traceforge-go-lsp--settings
  '("PATHEXT=.EXE" "NoDefaultCurrentDirectoryInExePath=1"
    "GOENV=off" "GOFLAGS=-buildvcs=false" "GOWORK=off" "GOPROXY=off"
    "GOSUMDB=off" "GOPACKAGESDRIVER=off" "GOVCS=*:off"
    "GOTOOLCHAIN=local" "CGO_ENABLED=0")
  "只套用於語言服務與其工具的固定設定。")

(defun traceforge-go-lsp--storage (base)
  "準備專用資料目錄 BASE，只有明確停用遙測時才回傳。"
  (let ((file (expand-file-name "go/telemetry/mode" base))
        (coding-system-for-write 'utf-8-unix))
    (make-directory (file-name-directory file) t)
    (unless (file-exists-p file)
      (condition-case nil
          (write-region "off" nil file nil 'silent nil 'excl)
        (file-already-exists nil)))
    (with-temp-buffer
      (insert-file-contents-literally file)
      (unless (equal (string-trim (buffer-string)) "off")
        (user-error "請確認專用遙測設定已停用 %s" file)))
    base))

(defun traceforge-go-lsp--check-string (name value)
  "驗證 NAME 對應的 VALUE 可傳入 Windows 子行程，只以項目名稱提示。"
  (or (traceforge-go-workspace-coding (list value))
      (user-error "Windows 系統字碼頁無法表示 %s" name)))

(defun traceforge-go-lsp--variable (name coding)
  "以系統編碼 CODING 讀取 NAME，拒絕空值和無法傳遞的路徑。"
  (let ((value (let ((locale-coding-system coding)) (getenv name))))
    (when (or (null value) (string-empty-p value))
      (user-error "缺少 Windows 環境變數 %s" name))
    (traceforge-go-lsp--check-string name value)
    (concat name "=" value)))

(defun traceforge-go-lsp--environment (tools)
  "核對 TOOLS 及專用路徑，準備已停用遙測的 Windows 行程環境。"
  (traceforge-go-lsp--check-string "模組目錄" (car tools))
  (traceforge-go-lsp--check-string "gopls" (nth 1 tools))
  (traceforge-go-lsp--check-string "Go" (nth 2 tools))
  (let* ((base (expand-file-name "cache/go" user-emacs-directory))
         (coding (traceforge-go-lsp--check-string "資料目錄" base))
         (bin (directory-file-name (file-name-directory (nth 2 tools))))
         (paths (mapcar (lambda (key) (traceforge-go-lsp--variable key coding))
                        '("SystemRoot" "WINDIR" "USERPROFILE" "TEMP" "TMP")))
         (rows (append (list (concat "APPDATA=" base) (concat "LOCALAPPDATA=" base)
                             (concat "PATH=" bin))
                       paths traceforge-go-lsp--settings)))
    (traceforge-go-lsp--storage base)
    (mapcar (lambda (row) (encode-coding-string row coding)) rows)))

(defconst traceforge-go-lsp--ignore
  '(:codeActionProvider :codeLensProvider :executeCommandProvider :documentFormattingProvider
    :documentRangeFormattingProvider :documentOnTypeFormattingProvider :inlayHintProvider
    :semanticTokensProvider :hoverProvider :signatureHelpProvider
    :documentHighlightProvider :documentSymbolProvider :renameProvider
    :callHierarchyProvider :declarationProvider :typeHierarchyProvider :workspaceSymbolProvider)
  "Go 分頁暫不採用的伺服器能力。")

(cl-defmethod project-root ((project (head traceforge-go)))
  "取得 Go PROJECT 的模組目錄。"
  (nth 1 project))

(cl-defmethod project-name ((project (head traceforge-go)))
  "為 PROJECT 產生不與其他模組連線共用緩衝區的名稱。"
  (format "%s #%s" (file-name-nondirectory (directory-file-name (project-root project)))
          (nth 3 project)))

(defun traceforge-go-lsp--current-p (link)
  "確認 LINK 仍在同一個信任期間，且尚未開始停止。"
  (and (memq link traceforge-go-lsp--links)
       (eq (traceforge-trust-ui-session) (nth 2 (traceforge-go-link-project link)))))

(defun traceforge-go-lsp--project (_directory)
  "只有 Eglot 為已核准的文件查詢時，才提供對應的模組。"
  (when-let* (((bound-and-true-p eglot-lsp-context))
              ((traceforge-go-lsp--eligible-p))
              (link (traceforge-go-lsp--owner))
              ((traceforge-go-lsp--current-p link))
              ((equal buffer-file-name (cdr (assq (current-buffer) (traceforge-go-link-files link))))))
    (traceforge-go-link-project link)))

(defun traceforge-go-lsp--leave ()
  "移除已關閉或不再使用 Go 模式的文件。"
  (when-let* ((link (traceforge-go-lsp--owner)))
    (setf (traceforge-go-link-files link)
          (assq-delete-all (current-buffer) (traceforge-go-link-files link)))))

(defun traceforge-go-lsp--rename ()
  "在 Eglot 有機會傳送新檔名之前停止原模組。"
  (traceforge-go-lsp--forget)
  (when-let* ((link (traceforge-go-lsp--owner)))
    (traceforge-go-lsp--stop link)))

(defun traceforge-go-lsp--reverting-p ()
  "判斷目前是否正在重新載入文件。"
  (if (boundp 'revert-buffer-in-progress) revert-buffer-in-progress
    (bound-and-true-p revert-buffer-in-progress-p)))

(defun traceforge-go-lsp--close-mode ()
  "只在重設主模式時補送關閉通知，重新載入時由 Eglot 處理。"
  (when-let* (((not (traceforge-go-lsp--reverting-p)))
              (link (traceforge-go-lsp--owner))
              ((traceforge-go-lsp--current-p link))
              ((eglot-managed-p))
              ((eq (eglot-current-server) (traceforge-go-link-server link))))
    (eglot--signal-textDocument/didClose)))

(defun traceforge-go-lsp--rebind ()
  "還原同名分頁的局部設定，主模式或名稱改變時撤銷歸屬。"
  (when-let* ((link (traceforge-go-lsp--owner)))
    (cond
     ((not (equal buffer-file-name (cdr (assq (current-buffer) (traceforge-go-link-files link)))))
      (traceforge-go-lsp--rename))
     ((not (eq major-mode 'go-mode))
      (unless (traceforge-go-lsp--reverting-p)
        (traceforge-go-lsp--leave)))
     (t
      (setq-local eglot-ignored-server-capabilities traceforge-go-lsp--ignore)
      (add-hook 'change-major-mode-hook #'traceforge-go-lsp--close-mode -90 t)
      (add-hook 'after-set-visited-file-name-hook #'traceforge-go-lsp--rename -90 t)
      (add-hook 'kill-buffer-hook #'traceforge-go-lsp--leave 90 t)))))

(defun traceforge-go-lsp--reverted ()
  "重新載入暫經基本模式，結束後若已不是 Go 文件才清除歸屬。"
  (unless (eq major-mode 'go-mode) (traceforge-go-lsp--leave)))

(defun traceforge-go-lsp--configure ()
  "第一次要求服務時才設定工作台的 Eglot 連線方式。"
  (setq eglot-sync-connect nil eglot-autoreconnect nil
        eglot-autoshutdown nil eglot-extend-to-xref nil)
  (add-hook 'after-revert-hook #'traceforge-go-lsp--reverted)
  (add-hook 'eglot-connect-hook #'traceforge-go-lsp--ready)
  (add-hook 'project-find-functions #'traceforge-go-lsp--project -90)
  (add-hook 'after-change-major-mode-hook #'traceforge-go-lsp--rebind -90))

(defclass traceforge-go-server (eglot-lsp-server) ()
  "限制工作台允許的 Go 伺服器要求。")

(defun traceforge-go-lsp--lookup (server)
  "取得與 SERVER 對應的連線。"
  (seq-find (lambda (link) (eq server (traceforge-go-link-server link)))
            traceforge-go-lsp--links))

(defun traceforge-go-lsp--clear-events (server)
  "移除 JSONRPC 在處理遲到訊息時為 SERVER 再次建立的事件緩衝區。"
  (let ((events (jsonrpc-events-buffer server)))
    (when (buffer-live-p events) (kill-buffer events))))

(defun traceforge-go-lsp--refused (link)
  "在初始化回應完全處理後，結束已遭拒絕但仍有效的 LINK。"
  (when (traceforge-go-lsp--current-p link)
    (traceforge-go-lsp--abort link (traceforge-go-link-rejection link))))

(cl-defmethod jsonrpc-convert-from-endpoint :around ((server traceforge-go-server) packet)
  "在 JSONRPC 分派 PACKET 前，隔離已停止的 SERVER 及初始化失敗的回應。"
  ;; jsonrpc 在計時器內分派已讀到的訊息。回傳無待辦請求的識別子，
  ;; 讓它略過舊回呼，等分派結束後再清理事件緩衝區。
  (let ((link (traceforge-go-lsp--lookup server))
        (ignored (list :id "traceforge-ignored")))
    (cond
     ((not (traceforge-go-lsp--current-p link))
      (unless link (run-at-time 0 nil #'traceforge-go-lsp--clear-events server))
      ignored)
     ((traceforge-go-link-rejection link) ignored)
     ((and (not (traceforge-go-link-ready link))
           (plist-get packet :id) (not (plist-get packet :method)) (plist-get packet :error))
      (setf (traceforge-go-link-rejection link)
            (format "gopls 初始化失敗。%s" (plist-get (plist-get packet :error) :message)))
      (run-at-time 0 nil #'traceforge-go-lsp--refused link)
      ignored)
     (t (cl-call-next-method)))))

(cl-defmethod eglot-initialization-options ((_server traceforge-go-server))
  "由 gopls 在背景監看檔案，不要求使用者變更遙測設定。"
  '(:fileWatcher "fsnotify" :telemetryPrompt :json-false))

(cl-defmethod eglot-client-capabilities ((_server traceforge-go-server))
  "不允許伺服器改檔、開啟其他文件或要求 Eglot 同步列舉專案。"
  (let ((caps (copy-tree (cl-call-next-method))))
    (setf (plist-get (plist-get caps :workspace) :applyEdit) :json-false
          (plist-get (plist-get caps :workspace) :didChangeWatchedFiles) '(:dynamicRegistration :json-false)
          (plist-get (plist-get caps :window) :showDocument) '(:support :json-false))
    caps))

(cl-defmethod eglot-register-capability
  ((_server traceforge-go-server) (_method (eql workspace/didChangeWatchedFiles)) _id &rest _)
  "忽略額外的檔案監看登記。"
  nil)

(cl-defmethod eglot-handle-request
  ((_server traceforge-go-server) (_method (eql workspace/applyEdit)) &rest _)
  "拒絕伺服器直接套用編輯。"
  '(:applied :json-false))

(cl-defmethod eglot-handle-request
  ((_server traceforge-go-server) (_method (eql window/showDocument)) &rest _)
  "拒絕伺服器開啟文件或網址。"
  '(:success :json-false))

(cl-defmethod eglot-handle-request
  ((_server traceforge-go-server) (_method (eql window/showMessageRequest)) &rest _)
  "不讓伺服器開啟互動式詢問。"
  nil)

(defun traceforge-go-lsp--uri (server uri)
  "以 SERVER 已接管的文件名稱校正 URI 的大小寫。"
  (when-let* ((link (traceforge-go-lsp--lookup server))
              ((traceforge-go-lsp--current-p link))
              (name (decode-coding-string (url-unhex-string uri) 'utf-8-unix))
              (file (seq-find (lambda (pair)
                                (string-equal-ignore-case name (concat "file:///" (cdr pair))))
                              (traceforge-go-link-files link))))
    (with-current-buffer (car file)
      (when (and (eglot-managed-p) (equal buffer-file-name (cdr file)))
        (eglot-path-to-uri buffer-file-name :truenamep t)))))

(cl-defmethod eglot-handle-notification :around
  ((server traceforge-go-server) (method (eql textDocument/publishDiagnostics))
   &key uri version diagnostics &allow-other-keys)
  "只將 SERVER 通知的診斷交給目前由它負責的文件。"
  (when-let* ((local (traceforge-go-lsp--uri server uri)))
    (cl-call-next-method server method :uri local :version version :diagnostics diagnostics)))

(defun traceforge-go-lsp--disarm (link)
  "取消 LINK 的握手時限。"
  (when-let* ((timer (traceforge-go-link-timer link)))
    (cancel-timer timer)
    (setf (traceforge-go-link-timer link) nil)))

(defun traceforge-go-lsp--detach (link)
  "先使 LINK 的 project 失效，再讓 Eglot 結束接管。"
  (setq traceforge-go-lsp--links (delq link traceforge-go-lsp--links))
  (traceforge-go-lsp--disarm link)
  (dolist (pair (traceforge-go-link-files link))
    (when (buffer-live-p (car pair))
      (with-current-buffer (car pair)
        (remove-hook 'change-major-mode-hook #'traceforge-go-lsp--close-mode t)
        (remove-hook 'after-set-visited-file-name-hook #'traceforge-go-lsp--rename t)
        (remove-hook 'kill-buffer-hook #'traceforge-go-lsp--leave t)
        (kill-local-variable 'eglot-ignored-server-capabilities)))))

(defun traceforge-go-lsp--stop (link)
  "立即結束 LINK 專屬行程，清理由原本的結束回呼完成。"
  (when (memq link traceforge-go-lsp--links)
    (traceforge-go-lsp--detach link)
    (when-let* ((child (traceforge-go-link-process link))
                ((process-live-p child)))
      (set-process-filter child #'ignore)
      (let ((process-error-pause-time 0))
        (delete-process child)))))

(defun traceforge-go-lsp--abort (link reason)
  "停止 LINK，將 REASON 留給仍在使用該連線的分頁。"
  (unwind-protect
      (traceforge-go-lsp--stop link)
    (dolist (pair (traceforge-go-link-files link))
      (when (buffer-live-p (car pair))
        (with-current-buffer (car pair)
          (when (and (equal buffer-file-name (cdr pair)) (not (traceforge-go-lsp--owner)))
            (setq traceforge-go-lsp--problem reason)))))
    (run-hook-wrapped 'traceforge-go-lsp-state-hook #'traceforge-go-lsp--notify)
    (message "Go  %s" reason)))

(defun traceforge-go-lsp--cleanup (server)
  "在 SERVER 原本的結束回呼完成後，移除連線緩衝區。"
  (let ((events (jsonrpc-events-buffer server)))
    (jsonrpc-shutdown server t)
    (when (buffer-live-p events) (kill-buffer events))))

(defun traceforge-go-lsp--ended (link sentinel event)
  "轉交 LINK 的行程 EVENT 並接住握手期間 SENTINEL 回報的離開錯誤。"
  (let* ((child (traceforge-go-link-process link))
         (active (memq link traceforge-go-lsp--links))
         (ended (not (process-live-p child)))
         (reason "gopls 行程意外結束"))
    (when (and ended active) (traceforge-go-lsp--detach link))
    ;; 同步查詢的錯誤回呼會以 throw 直接返回查詢端。
    (unwind-protect
        (condition-case err
            (funcall sentinel child event)
          (error (setq reason (format "gopls 連線中斷。%s" (error-message-string err)))))
      (when (and ended active)
        (traceforge-go-lsp--abort link (or (traceforge-go-link-rejection link) reason)))
      (when ended (traceforge-go-lsp--cleanup (traceforge-go-link-server link))))))

(defun traceforge-go-lsp--initialize (link server)
  "在送出初始化要求前接管 LINK 的 SERVER 行程錯誤與回應。"
  (let* ((child (traceforge-go-link-process link))
         (filter (process-filter child))
         (sentinel (process-sentinel child)))
    (setf (traceforge-go-link-server link) server)
    (set-process-sentinel child (lambda (_ event) (traceforge-go-lsp--ended link sentinel event)))
    (set-process-filter
     child (lambda (proc text)
             (when (traceforge-go-lsp--current-p link)
               (condition-case err
                   (funcall filter proc text)
                 (error (traceforge-go-lsp--abort link (error-message-string err)))))))
    (setf (traceforge-go-link-timer link)
          (run-at-time traceforge-go-lsp--timeout nil
                       #'traceforge-go-lsp--abort link "gopls 初始化逾時"))))

(defun traceforge-go-lsp--ready (server)
  "只將尚未停止的 SERVER 標示為已連線。"
  (when-let* ((link (traceforge-go-lsp--lookup server)))
    (traceforge-go-lsp--disarm link)
    (setf (traceforge-go-link-ready link) t)
    (run-hook-wrapped 'traceforge-go-lsp-state-hook #'traceforge-go-lsp--notify)))

(defun traceforge-go-lsp--spawn (link tools server)
  "只允許 LINK 以核准的 TOOLS 為 SERVER 建立一次行程。"
  (let* ((name (jsonrpc-name server))
         (stderr (get-buffer-create (format "*%s stderr*" name)))
         child)
    (unwind-protect
        (progn
          (unless (and (not (traceforge-go-link-process link))
                       (traceforge-go-lsp--current-p link)
                       (eq link (traceforge-go-lsp--owner))
                       (traceforge-go-lsp--eligible-p))
            (user-error "請重新檢查 Go 工作區再連線"))
          (let ((process-environment (traceforge-go-lsp--environment tools)))
            (setq child (make-process :name name :command (list (nth 1 tools))
                                      :connection-type 'pipe :coding 'utf-8-emacs-unix
                                      :noquery t :stderr stderr))
            (setf (traceforge-go-link-process link) child)))
      (unless child (kill-buffer stderr)))))

(defun traceforge-go-lsp--connect (link tools)
  "為 LINK 非同步啟動 TOOLS 指定的語言服務。"
  (let* ((eglot-events-buffer-config '(:size 0 :format full))
         (eglot-connect-timeout (+ traceforge-go-lsp--timeout 10))
         (eglot-server-initialized-hook
          (cons (lambda (server) (traceforge-go-lsp--initialize link server))
                eglot-server-initialized-hook))
         (contact (lambda (server) (traceforge-go-lsp--spawn link tools server))))
    (condition-case err
        (eglot '(go-mode) (traceforge-go-link-project link)
               'traceforge-go-server (list :process contact) '("go"))
      (error (traceforge-go-lsp--abort link (error-message-string err))))))

(defvar traceforge-go-lsp--sequence 0 "避免不同連線共用 Eglot 的內部緩衝區名稱。")

(defun traceforge-go-lsp--conflict-p ()
  "可能已有外部服務時，才讓 Eglot 查詢目前文件的歸屬。"
  (and (or eglot--cached-server eglot-extend-to-xref
           (cl-loop for key being the hash-keys of eglot--servers-by-project
                    using (hash-values servers)
                    thereis (and servers (not (eq (car-safe key) 'traceforge-go)))))
       (eglot-current-server)))

(defun traceforge-go-lsp--join (tools session)
  "依 TOOLS 為目前文件選擇 SESSION 中的連線。"
  (when (traceforge-go-lsp--conflict-p) (user-error "目前文件已有其他語言服務"))
  (let* ((root (car tools))
         (link (seq-find
                (lambda (item)
                  (and (traceforge-go-lsp--current-p item)
                       (string-equal-ignore-case root (project-root (traceforge-go-link-project item)))))
                traceforge-go-lsp--links)))
    (unless link
      (setq link (make-traceforge-go-link
                  :project (list 'traceforge-go root session (cl-incf traceforge-go-lsp--sequence))))
      (push link traceforge-go-lsp--links))
    (push (cons (current-buffer) buffer-file-name) (traceforge-go-link-files link))
    (traceforge-go-lsp--rebind)
    (cond ((traceforge-go-link-ready link) (eglot--maybe-activate-editing-mode))
          ((not (traceforge-go-link-process link)) (traceforge-go-lsp--connect link tools)))))

(defun traceforge-go-lsp-start ()
  "對目前受信任工作台中的 Go 來源分頁要求連線。"
  (when-let* ((session (traceforge-go-lsp--eligible-p)))
    (unless (traceforge-go-lsp--owner)
      (traceforge-go-lsp--configure)
      (traceforge-go-lsp--forget)
      (setq traceforge-go-lsp--problem nil)
      (let ((request (list (current-buffer) buffer-file-name session)))
        (push request traceforge-go-lsp--requests)
        (add-hook 'kill-buffer-hook #'traceforge-go-lsp--forget nil t)
        (add-hook 'change-major-mode-hook #'traceforge-go-lsp--forget nil t)
        (traceforge-go-workspace-check
         (lambda (tools reason) (traceforge-go-lsp--checked request tools reason))))))
  nil)

(defun traceforge-go-lsp--stop-links (links)
  "依序停止 LINKS，單一連線提前跳出時仍會處理剩餘連線。"
  (unwind-protect
      (while links (traceforge-go-lsp--stop (pop links)))
    (when links (traceforge-go-lsp--stop-links links))))

(defun traceforge-go-lsp-stop ()
  "取消所有進行中的 Go 檢查並停止本模組的服務。"
  (let ((requests traceforge-go-lsp--requests))
    (setq traceforge-go-lsp--requests nil)
    (dolist (request requests)
      (when (buffer-live-p (car request))
        (with-current-buffer (car request) (traceforge-go-workspace-cancel)))))
  (traceforge-go-lsp--stop-links (copy-sequence traceforge-go-lsp--links))
  nil)

(defun traceforge-go-lsp-status ()
  "回傳目前文件的 starting、ready、錯誤說明或 nil。"
  (if-let* ((link (traceforge-go-lsp--owner)))
      (if (traceforge-go-link-ready link) 'ready 'starting)
    traceforge-go-lsp--problem))

(defun traceforge-go-lsp--managed (link)
  "回傳 LINK 正在接管目前文件的服務，不推測其他專案或服務。"
  (let ((server (traceforge-go-link-server link)))
    (and (traceforge-go-lsp--current-p link)
         (equal buffer-file-name (cdr (assq (current-buffer) (traceforge-go-link-files link))))
         (traceforge-go-link-ready link)
         (eglot-managed-p)
         server
         (eq server eglot--cached-server)
         (jsonrpc-running-p server)
         server)))

(defun traceforge-go-lsp-server ()
  "取得目前工作台 Go 分頁可用的服務，否則回傳原因字串。"
  (let ((link (traceforge-go-lsp--owner)))
    (cond
     ((not (traceforge-trust-ui-session)) "工作台尚未信任此專案")
     ((not (traceforge-go-lsp--eligible-p)) "Go 語言服務不支援此文件")
     ((assq (current-buffer) traceforge-go-lsp--requests) "Go 工作區檢查中")
     ((not link) (or traceforge-go-lsp--problem "Go 語言服務未啟動"))
     ((not (traceforge-go-link-ready link)) "Go 語言服務連線中")
     (t (or (traceforge-go-lsp--managed link) "Go 語言服務未接管此文件")))))

(provide 'traceforge-go-lsp)
;;; traceforge-go-lsp.el ends here
