;;; traceforge-service.el --- 工作台的 Eglot 連線與診斷 -*- lexical-binding: t; -*-
(require 'eglot)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)
(require 'url-util)
(eval-and-compile
  (unless (featurep 'traceforge-workspace)
    (let ((file (or (bound-and-true-p byte-compile-current-file) load-file-name)))
      (load (expand-file-name "traceforge-workspace.el" (file-name-directory file)) nil t t))))

(cl-defstruct traceforge-profile
  "語言連線規格。EXCLUDED-BACKEND 可省略，預設不排除診斷後端。
其餘欄位必填，逾時、失敗原因與掛鉤只保留變數名稱。"
  label mode accepts language tool class check cancel command environment timeout problem hook excluded-backend)

(cl-defstruct traceforge-link
  "同一語言與工作區在本次信任期間的連線及已通過檢查的文件。"
  profile project tools files server process timer ready rejection)

(defvar traceforge-service--links nil "仍有效的連線，包含正在握手的連線。")
(defvar traceforge-service--requests nil "以文件為鍵，保留最後一次尚未回報的要求。")

(defun traceforge-service--notify (profile)
  "通知 PROFILE 的接收端重新查詢分頁，逐一隔離通知失敗。"
  (run-hook-wrapped
   (traceforge-profile-hook profile)
   (lambda (receiver)
     (condition-case err
         (funcall receiver)
       ((error quit) (message "%s 服務狀態通知失敗。%s" (traceforge-profile-label profile)
                              (error-message-string err))))
     nil)))

(defun traceforge-service-owner (&optional profile)
  "取得目前文件的連線。指定 PROFILE 時只接受該語言。"
  (seq-find (lambda (link)
              (and (or (not profile) (eq profile (traceforge-link-profile link)))
                   (assq (current-buffer) (traceforge-link-files link))))
            traceforge-service--links))

(defun traceforge-service--eligible-p (profile)
  "核對目前文件是否為受信任工作台的 PROFILE 來源檔。"
  (and (eq major-mode (traceforge-profile-mode profile)) buffer-file-name
       (funcall (traceforge-profile-accepts profile) buffer-file-name)
       (memq (current-buffer) (traceforge-workbench-tabs))
       (traceforge-trust-ui-session)))

(defun traceforge-service--forget ()
  "捨棄目前文件尚未完成的要求。"
  (when-let* ((request (assq (current-buffer) traceforge-service--requests)))
    (setq traceforge-service--requests (delq request traceforge-service--requests))
    (funcall (traceforge-profile-cancel (nth 3 request)))))

(defun traceforge-service--fail (profile reason)
  "保留目前文件的 PROFILE 無法使用服務的 REASON。"
  (set (traceforge-profile-problem profile) reason)
  (message "%s  %s" (traceforge-profile-label profile) reason))

(defun traceforge-service--checked (request tools reason)
  "只在 REQUEST 仍有效時處理 TOOLS 或 REASON。"
  (when (memq request traceforge-service--requests)
    (setq traceforge-service--requests (delq request traceforge-service--requests))
    (with-current-buffer (car request)
      (let ((profile (nth 3 request)))
        (when (and (eq (traceforge-service--eligible-p profile) (nth 2 request))
                   (equal buffer-file-name (nth 1 request)))
          (traceforge-service--accept profile tools reason))))))

(defun traceforge-service--accept (profile tools reason)
  "為 PROFILE 處理核准的 TOOLS 或失敗 REASON，最後才通知。"
  (condition-case err
      (if reason (traceforge-service--fail profile reason)
        (traceforge-service--join profile tools (traceforge-trust-ui-session)))
    (error (traceforge-service--fail profile (error-message-string err))))
  (traceforge-service--notify profile))

(defun traceforge-service-check-string (name value)
  "驗證 NAME 對應的 VALUE 可傳入 Windows 子行程，只以項目名稱提示。"
  (or (traceforge-workspace-coding (list value))
      (user-error "Windows 系統字碼頁無法表示 %s" name)))

(defun traceforge-service-variable (name coding)
  "以系統編碼 CODING 讀取 NAME，拒絕空值和無法傳遞的路徑。"
  (let ((value (let ((locale-coding-system coding)) (getenv name))))
    (when (or (null value) (string-empty-p value))
      (user-error "缺少 Windows 環境變數 %s" name))
    (traceforge-service-check-string name value)
    (concat name "=" value)))

(defconst traceforge-service--ignore
  '(:codeActionProvider :codeLensProvider :executeCommandProvider :documentFormattingProvider
    :documentRangeFormattingProvider :documentOnTypeFormattingProvider :inlayHintProvider
    :semanticTokensProvider :hoverProvider :signatureHelpProvider
    :documentHighlightProvider :documentSymbolProvider :renameProvider
    :callHierarchyProvider :declarationProvider :typeHierarchyProvider :workspaceSymbolProvider)
  "編輯分頁暫不採用的伺服器能力。")

(cl-defmethod project-root ((project (head traceforge-service)))
  "取得 PROJECT 的工作區目錄。"
  (nth 1 project))

(cl-defmethod project-name ((project (head traceforge-service)))
  "為 PROJECT 產生不與其他模組連線共用緩衝區的名稱。"
  (format "%s #%s" (file-name-nondirectory (directory-file-name (project-root project)))
          (nth 3 project)))

(defun traceforge-service--current-p (link)
  "確認 LINK 仍在同一個信任期間，且尚未開始停止。"
  (and (memq link traceforge-service--links)
       (eq (traceforge-trust-ui-session) (nth 2 (traceforge-link-project link)))))

(defun traceforge-service-project (_directory)
  "只有 Eglot 為已核准的文件查詢時，才提供對應的模組。"
  (when-let* (((bound-and-true-p eglot-lsp-context))
              (link (traceforge-service-owner))
              ((traceforge-service--eligible-p (traceforge-link-profile link)))
              ((traceforge-service--current-p link))
              ((equal buffer-file-name (cdr (assq (current-buffer) (traceforge-link-files link))))))
    (traceforge-link-project link)))

(defun traceforge-service--leave ()
  "移除已關閉或不再使用原模式的文件。"
  (when-let* ((link (traceforge-service-owner)))
    (setf (traceforge-link-files link)
          (assq-delete-all (current-buffer) (traceforge-link-files link)))))

(defun traceforge-service--rename ()
  "在 Eglot 有機會傳送新檔名之前停止原模組。"
  (traceforge-service--forget)
  (when-let* ((link (traceforge-service-owner)))
    (traceforge-service--stop link)))

(defun traceforge-service--reverting-p ()
  "判斷目前是否正在重新載入文件。"
  (if (boundp 'revert-buffer-in-progress) revert-buffer-in-progress
    (bound-and-true-p revert-buffer-in-progress-p)))

(defun traceforge-service--close-mode ()
  "只在重設主模式時補送關閉通知，重新載入時由 Eglot 處理。"
  (when-let* (((not (traceforge-service--reverting-p)))
              (link (traceforge-service-owner))
              ((traceforge-service--current-p link))
              ((eglot-managed-p))
              ((eq (eglot-current-server) (traceforge-link-server link))))
    (eglot--signal-textDocument/didClose)))

(defun traceforge-service--exclude-backend (link)
  "在 Eglot 保存診斷設定前，移除 LINK 指定的本地後端。"
  (when-let* ((backend (traceforge-profile-excluded-backend (traceforge-link-profile link))))
    (remove-hook 'flymake-diagnostic-functions backend t)))

(defun traceforge-service--rebind ()
  "還原同名分頁的局部設定，主模式或名稱改變時撤銷歸屬。"
  (let ((link (traceforge-service-owner)))
    (cond
     ((not link) nil)
     ((not (equal buffer-file-name (cdr (assq (current-buffer) (traceforge-link-files link)))))
      (traceforge-service--rename))
     ((not (eq major-mode (traceforge-profile-mode (traceforge-link-profile link))))
      (unless (traceforge-service--reverting-p)
        (traceforge-service--leave)))
     (t
      (traceforge-service--exclude-backend link)
      (setq-local eglot-ignored-server-capabilities traceforge-service--ignore)
      (add-hook 'change-major-mode-hook #'traceforge-service--close-mode -90 t)
      (add-hook 'after-set-visited-file-name-hook #'traceforge-service--rename -90 t)
      (add-hook 'kill-buffer-hook #'traceforge-service--leave 90 t)))))

(defun traceforge-service--reverted ()
  "重新載入暫經基本模式，結束後若模式改變才清除歸屬。"
  (when-let* ((link (traceforge-service-owner)))
    (unless (eq major-mode (traceforge-profile-mode (traceforge-link-profile link)))
      (traceforge-service--leave))))

(defun traceforge-service--configure ()
  "第一次要求服務時才設定工作台的 Eglot 連線方式。"
  (setq eglot-sync-connect nil eglot-autoreconnect nil
        eglot-autoshutdown nil eglot-extend-to-xref nil)
  (add-hook 'after-revert-hook #'traceforge-service--reverted)
  (add-hook 'eglot-connect-hook #'traceforge-service--ready)
  (add-hook 'project-find-functions #'traceforge-service-project -90)
  (add-hook 'after-change-major-mode-hook #'traceforge-service--rebind -90))

(defclass traceforge-eglot-server (eglot-lsp-server) ()
  "限制工作台允許的語言伺服器要求。")

(defun traceforge-service--lookup (server)
  "取得與 SERVER 對應的連線。"
  (seq-find (lambda (link) (eq server (traceforge-link-server link)))
            traceforge-service--links))

(defun traceforge-service-tools (server)
  "取得 SERVER 在本次信任期間獲准使用的工具資料，不可修改。"
  (when-let* ((link (and server (traceforge-service--lookup server)))
              ((traceforge-service--current-p link)))
    (traceforge-link-tools link)))

(defun traceforge-service--clear-events (server)
  "移除 JSONRPC 在處理遲到訊息時為 SERVER 再次建立的事件緩衝區。"
  (let ((events (jsonrpc-events-buffer server)))
    (when (buffer-live-p events) (kill-buffer events))))

(defun traceforge-service--refused (link)
  "在初始化回應完全處理後，結束已遭拒絕但仍有效的 LINK。"
  (when (traceforge-service--current-p link)
    (traceforge-service--abort link (traceforge-link-rejection link))))

(cl-defmethod jsonrpc-convert-from-endpoint :around ((server traceforge-eglot-server) packet)
  "在 JSONRPC 分派 PACKET 前，隔離已停止的 SERVER 及初始化失敗的回應。"
  ;; jsonrpc 在計時器內分派已讀到的訊息。回傳無待辦請求的識別子，
  ;; 讓它略過舊回呼，等分派結束後再清理事件緩衝區。
  (let ((link (traceforge-service--lookup server))
        (ignored (list :id "traceforge-ignored")))
    (cond
     ((not (traceforge-service--current-p link))
      (unless link (run-at-time 0 nil #'traceforge-service--clear-events server))
      ignored)
     ((traceforge-link-rejection link) ignored)
     ((and (not (traceforge-link-ready link))
           (plist-get packet :id) (not (plist-get packet :method)) (plist-get packet :error))
      (setf (traceforge-link-rejection link)
            (format "%s 初始化失敗。%s" (traceforge-profile-tool (traceforge-link-profile link))
                     (plist-get (plist-get packet :error) :message)))
      (run-at-time 0 nil #'traceforge-service--refused link)
      ignored)
     (t (cl-call-next-method)))))

(cl-defmethod eglot-client-capabilities ((_server traceforge-eglot-server))
  "不允許伺服器改檔、開啟其他文件或要求 Eglot 同步列舉專案。"
  (let ((caps (copy-tree (cl-call-next-method))))
    (setf (plist-get (plist-get caps :workspace) :applyEdit) :json-false
          (plist-get (plist-get caps :workspace) :didChangeWatchedFiles) '(:dynamicRegistration :json-false)
          (plist-get (plist-get caps :window) :showDocument) '(:support :json-false))
    caps))

(cl-defmethod eglot-register-capability
  ((_server traceforge-eglot-server) (_method (eql workspace/didChangeWatchedFiles)) _id &rest _)
  "忽略額外的檔案監看登記。"
  nil)

(cl-defmethod eglot-handle-request
  ((_server traceforge-eglot-server) (_method (eql workspace/applyEdit)) &rest _)
  "拒絕伺服器直接套用編輯。"
  '(:applied :json-false))

(cl-defmethod eglot-handle-request
  ((_server traceforge-eglot-server) (_method (eql window/showDocument)) &rest _)
  "拒絕伺服器開啟文件或網址。"
  '(:success :json-false))

(cl-defmethod eglot-handle-request
  ((_server traceforge-eglot-server) (_method (eql window/showMessageRequest)) &rest _)
  "不讓伺服器開啟互動式詢問。"
  nil)

(defun traceforge-service--uri (server uri)
  "以 SERVER 已接管的文件名稱校正 URI 的大小寫。"
  (when-let* ((link (traceforge-service--lookup server))
              ((traceforge-service--current-p link))
              (name (decode-coding-string (url-unhex-string uri) 'utf-8-unix))
              (file (seq-find (lambda (pair)
                                (string-equal-ignore-case name (concat "file:///" (cdr pair))))
                              (traceforge-link-files link))))
    (with-current-buffer (car file)
      (when (and (eglot-managed-p) (equal buffer-file-name (cdr file)))
        (eglot-path-to-uri buffer-file-name :truenamep t)))))

(cl-defmethod eglot-handle-notification :around
  ((server traceforge-eglot-server) (method (eql textDocument/publishDiagnostics))
   &key uri version diagnostics &allow-other-keys)
  "只將 SERVER 通知的診斷交給目前由它負責的文件。"
  (when-let* ((local (traceforge-service--uri server uri)))
    (cl-call-next-method server method :uri local :version version :diagnostics diagnostics)))

(defun traceforge-service--disarm (link)
  "取消 LINK 的握手時限。"
  (when-let* ((timer (traceforge-link-timer link)))
    (cancel-timer timer)
    (setf (traceforge-link-timer link) nil)))

(defun traceforge-service--detach (link)
  "先使 LINK 的 project 失效，再讓 Eglot 結束接管。"
  (setq traceforge-service--links (delq link traceforge-service--links))
  (traceforge-service--disarm link)
  (dolist (pair (traceforge-link-files link))
    (when (buffer-live-p (car pair))
      (with-current-buffer (car pair)
        (remove-hook 'change-major-mode-hook #'traceforge-service--close-mode t)
        (remove-hook 'after-set-visited-file-name-hook #'traceforge-service--rename t)
        (remove-hook 'kill-buffer-hook #'traceforge-service--leave t)
        (kill-local-variable 'eglot-ignored-server-capabilities)))))

(defun traceforge-service--stop (link)
  "立即結束 LINK 專屬行程，清理由原本的結束回呼完成。"
  (when (memq link traceforge-service--links)
    (traceforge-service--detach link)
    (when-let* ((child (traceforge-link-process link))
                ((process-live-p child)))
      (set-process-filter child #'ignore)
      (let ((process-error-pause-time 0))
        (delete-process child)))))

(defun traceforge-service--report-failure (profile pair reason)
  "將 PROFILE 的 REASON 留給 PAIR 中未轉交其他服務的文件。"
  (when (buffer-live-p (car pair))
    (with-current-buffer (car pair)
      (when (and (equal buffer-file-name (cdr pair)) (not (traceforge-service-owner)))
        (set (traceforge-profile-problem profile) reason)))))

(defun traceforge-service--abort (link reason)
  "停止 LINK，將 REASON 留給仍在使用該連線的分頁。"
  (let ((profile (traceforge-link-profile link)))
    (unwind-protect
        (traceforge-service--stop link)
      (dolist (pair (traceforge-link-files link))
        (traceforge-service--report-failure profile pair reason))
      (traceforge-service--notify profile)
      (message "%s  %s" (traceforge-profile-label profile) reason))))

(defun traceforge-service--cleanup (server)
  "在 SERVER 原本的結束回呼完成後，移除連線緩衝區。"
  (let ((events (jsonrpc-events-buffer server)))
    (jsonrpc-shutdown server t)
    (when (buffer-live-p events) (kill-buffer events))))

(defun traceforge-service--ended (link sentinel event)
  "轉交 LINK 的行程 EVENT 並接住握手期間 SENTINEL 回報的離開錯誤。"
  (let* ((child (traceforge-link-process link))
         (active (memq link traceforge-service--links))
         (ended (not (process-live-p child)))
         (tool (traceforge-profile-tool (traceforge-link-profile link)))
         (reason (format "%s 行程意外結束" tool)))
    (when (and ended active) (traceforge-service--detach link))
    ;; 同步查詢的錯誤回呼會以 throw 直接返回查詢端。
    (unwind-protect
        (condition-case err
            (funcall sentinel child event)
          (error (setq reason (format "%s 連線中斷。%s" tool (error-message-string err)))))
      (when (and ended active)
        (traceforge-service--abort link (or (traceforge-link-rejection link) reason)))
      (when ended (traceforge-service--cleanup (traceforge-link-server link))))))

(defun traceforge-service--initialize (link server)
  "在送出初始化要求前接管 LINK 的 SERVER 行程錯誤與回應。"
  (let* ((child (traceforge-link-process link))
         (profile (traceforge-link-profile link))
         (filter (process-filter child))
         (sentinel (process-sentinel child)))
    (setf (traceforge-link-server link) server)
    (set-process-sentinel child (lambda (_ event) (traceforge-service--ended link sentinel event)))
    (set-process-filter
     child (lambda (proc text)
             (when (traceforge-service--current-p link)
               (condition-case err
                   (funcall filter proc text)
                 (error (traceforge-service--abort link (error-message-string err)))))))
    (setf (traceforge-link-timer link)
          (run-at-time (symbol-value (traceforge-profile-timeout profile)) nil
                       #'traceforge-service--abort link
                       (format "%s 初始化逾時" (traceforge-profile-tool profile))))))

(defun traceforge-service--ready (server)
  "只將尚未停止的 SERVER 標示為已連線。"
  (when-let* ((link (traceforge-service--lookup server)))
    (traceforge-service--disarm link)
    (setf (traceforge-link-ready link) t)
    (traceforge-service--notify (traceforge-link-profile link))))

(defun traceforge-service--spawn (link tools server)
  "只允許 LINK 以核准的 TOOLS 為 SERVER 建立一次行程。"
  (let* ((profile (traceforge-link-profile link))
         (name (jsonrpc-name server))
         (stderr (get-buffer-create (format "*%s stderr*" name)))
         child)
    (unwind-protect
        (progn
          (unless (and (not (traceforge-link-process link))
                       (traceforge-service--current-p link)
                       (eq link (traceforge-service-owner))
                       (traceforge-service--eligible-p profile))
            (user-error "請重新檢查 %s 工作區再連線" (traceforge-profile-label profile)))
          (let* ((process-environment (funcall (traceforge-profile-environment profile) tools))
                 (command (funcall (traceforge-profile-command profile) tools))
                 (coding (traceforge-workspace-coding command)))
            (unless coding
              (user-error "Windows 系統字碼頁無法表示 %s 服務啟動命令" (traceforge-profile-label profile)))
            ;; Windows 以寫入端編碼傳遞命令列。送出第一筆協定訊息前須切回 UTF-8。
            (setq child (make-process :name name :command command :connection-type 'pipe
                                      :coding (cons 'utf-8-emacs-unix coding) :noquery t :stderr stderr))
            (setf (traceforge-link-process link) child)
            (set-process-coding-system child 'utf-8-emacs-unix 'utf-8-emacs-unix)
            child))
      (unless child (kill-buffer stderr)))))

(defun traceforge-service--connect (link tools)
  "為 LINK 非同步啟動 TOOLS 指定的語言服務。"
  (let* ((profile (traceforge-link-profile link))
         (eglot-events-buffer-config '(:size 0 :format full))
         (eglot-connect-timeout (+ (symbol-value (traceforge-profile-timeout profile)) 10))
         (eglot-server-initialized-hook
          (cons (lambda (server) (traceforge-service--initialize link server))
                eglot-server-initialized-hook))
         (contact (lambda (server) (traceforge-service--spawn link tools server))))
    (condition-case err
        (eglot (list (traceforge-profile-mode profile)) (traceforge-link-project link)
               (traceforge-profile-class profile) (list :process contact)
               (list (traceforge-profile-language profile)))
      (error (traceforge-service--abort link (error-message-string err))))))

(defvar traceforge-service--sequence 0 "避免不同連線共用 Eglot 的內部緩衝區名稱。")

(defun traceforge-service--conflict-p ()
  "可能已有外部服務時，才讓 Eglot 查詢目前文件的歸屬。"
  (and (or eglot--cached-server eglot-extend-to-xref
           (cl-loop for key being the hash-keys of eglot--servers-by-project
                    using (hash-values servers)
                    thereis (and servers (not (eq (car-safe key) 'traceforge-service)))))
       (eglot-current-server)))

(defun traceforge-service--join (profile tools session)
  "依 PROFILE 與 TOOLS 為目前文件選擇 SESSION 中的連線。"
  (when (traceforge-service--conflict-p) (user-error "目前文件已有其他語言服務"))
  (let* ((root (car tools))
         (link (seq-find
                (lambda (item)
                  (and (eq profile (traceforge-link-profile item))
                       (traceforge-service--current-p item)
                       (string-equal-ignore-case root (project-root (traceforge-link-project item)))))
                traceforge-service--links)))
    (unless link
      (setq link (make-traceforge-link
                  :profile profile :tools tools
                  :project (list 'traceforge-service root session (cl-incf traceforge-service--sequence))))
      (push link traceforge-service--links))
    (push (cons (current-buffer) buffer-file-name) (traceforge-link-files link))
    (traceforge-service--rebind)
    (cond ((traceforge-link-ready link) (eglot--maybe-activate-editing-mode))
          ((not (traceforge-link-process link)) (traceforge-service--connect link tools)))))

(defun traceforge-service-start (profile)
  "對目前受信任工作台中的 PROFILE 來源分頁要求連線。"
  (when-let* ((session (traceforge-service--eligible-p profile)))
    (unless (traceforge-service-owner)
      (traceforge-service--configure)
      (traceforge-service--forget)
      (set (traceforge-profile-problem profile) nil)
      (let ((request (list (current-buffer) buffer-file-name session profile)))
        (push request traceforge-service--requests)
        (add-hook 'kill-buffer-hook #'traceforge-service--forget nil t)
        (add-hook 'change-major-mode-hook #'traceforge-service--forget nil t)
        (funcall (traceforge-profile-check profile)
                 (lambda (tools reason) (traceforge-service--checked request tools reason))))))
  nil)

(defun traceforge-service--stop-links (links)
  "依序停止 LINKS，單一連線提前跳出時仍會處理剩餘連線。"
  (unwind-protect
      (while links (traceforge-service--stop (pop links)))
    (when links (traceforge-service--stop-links links))))

(defun traceforge-service-stop (profile)
  "只取消 PROFILE 的工作區檢查並停止其連線。"
  (let* ((matches (lambda (request) (eq profile (nth 3 request))))
         (requests (seq-filter matches traceforge-service--requests)))
    (setq traceforge-service--requests (seq-remove matches traceforge-service--requests))
    (dolist (request requests)
      (when (buffer-live-p (car request))
        (with-current-buffer (car request) (funcall (traceforge-profile-cancel profile))))))
  (traceforge-service--stop-links
   (seq-filter (lambda (link) (eq profile (traceforge-link-profile link)))
               traceforge-service--links))
  nil)

(defun traceforge-service-status (profile)
  "回傳目前文件在 PROFILE 的 starting、ready、錯誤說明或 nil。"
  (if-let* ((link (traceforge-service-owner profile)))
      (if (traceforge-link-ready link) 'ready 'starting)
    (symbol-value (traceforge-profile-problem profile))))

(defun traceforge-service--managed (link)
  "回傳 LINK 正在接管目前文件的服務，不推測其他專案或服務。"
  (let ((server (traceforge-link-server link)))
    (and (traceforge-service--current-p link)
         (equal buffer-file-name (cdr (assq (current-buffer) (traceforge-link-files link))))
         (traceforge-link-ready link)
         (eglot-managed-p)
         server
         (eq server eglot--cached-server)
         (jsonrpc-running-p server)
         server)))

(defun traceforge-service-server (profile)
  "取得目前工作台 PROFILE 分頁可用的服務，否則回傳原因字串。"
  (let ((link (traceforge-service-owner profile))
        (label (traceforge-profile-label profile)))
    (cond
     ((not (traceforge-trust-ui-session)) "工作台尚未信任此專案")
     ((not (traceforge-service--eligible-p profile)) (format "%s 語言服務不支援此文件" label))
     ((eq profile (nth 3 (assq (current-buffer) traceforge-service--requests)))
      (format "%s 工作區檢查中" label))
     ((not link) (or (symbol-value (traceforge-profile-problem profile)) (format "%s 語言服務未啟動" label)))
     ((not (traceforge-link-ready link)) (format "%s 語言服務連線中" label))
     (t (or (traceforge-service--managed link) (format "%s 語言服務未接管此文件" label))))))

(provide 'traceforge-service)
;;; traceforge-service.el ends here
