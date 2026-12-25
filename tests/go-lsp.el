;;; code-mereology-leaf: lisp/sd-leaf-go-lsp.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'eglot)
(require 'traceforge-go)
(require 'traceforge-go-workspace)

(defun tf-gl-settings ()
  "取得載入模組時不應改動的選項。"
  (list eglot-autoreconnect eglot-sync-connect eglot-extend-to-xref eglot-autoshutdown
        eglot-events-buffer-config eglot-ignored-server-capabilities eglot-server-programs))

(defconst tf-gl-start-settings (copy-tree (tf-gl-settings)) "載入前的 Eglot 選項。")
(defconst tf-gl-passive
  (let ((user-emacs-directory (make-temp-file "tf-gl-passive" t)))
    (unwind-protect
        (progn
          (cl-letf (((symbol-function 'make-process) (lambda (&rest _) (error "載入時建立行程"))))
            (require 'traceforge-go-lsp))
          (and (equal tf-gl-start-settings (tf-gl-settings))
               (null (directory-files user-emacs-directory nil directory-files-no-dot-files-regexp))))
      (delete-directory user-emacs-directory t)))
  "載入模組時未調整 Eglot 或建立資料。")

(defconst tf-gl-script (expand-file-name "lsp-server.ps1" (file-name-directory load-file-name))
  "僅供測試的協定伺服器。")
(defconst tf-gl-shell (getenv "TRACEFORGE_SHELL") "測試專用 PowerShell。")
(defconst tf-gl-body "package demo\nvar OK = 1\n" "測試程式內容。")
(defconst tf-gl-main "測試 A%1.go" "含非 ASCII、空白及百分號的檔名。")
(defconst tf-gl-other "second.go" "同模組另一分頁。")
(defconst tf-gl-child "child/" "第二個模組。")
(defconst tf-gl-delay "hold" "不立即回應初始化。")
(defconst tf-gl-reason "找不到 gopls.exe" "工作區檢查拒絕的提示。")
(defconst tf-gl-time 7 "等候事件的最長秒數。")
(defconst tf-gl-entry "textDocument/didOpen" "文件已開啟的通知名稱。")
(defconst tf-gl-mode-file "cache/go/go/telemetry/mode" "隔離的遙測設定。")
(defconst tf-gl-ignored
  '(:codeActionProvider :codeLensProvider :executeCommandProvider :documentFormattingProvider
    :documentRangeFormattingProvider :inlayHintProvider :semanticTokensProvider
    :hoverProvider :signatureHelpProvider :documentHighlightProvider
    :documentSymbolProvider :renameProvider :documentOnTypeFormattingProvider
    :callHierarchyProvider :declarationProvider :typeHierarchyProvider :workspaceSymbolProvider)
  "此階段不應啟用的能力。")
(defconst tf-gl-navigation '(:referencesProvider :implementationProvider :typeDefinitionProvider)
  "應由使用者主動查詢的三種能力。")
(defconst tf-gl-navigation-methods
  '("textDocument/references" "textDocument/implementation" "textDocument/typeDefinition")
  "不應因游標操作自動傳送的位置查詢。")
(defconst tf-gl-idle 0.8 "開檔、移動游標後等待背景要求的秒數。")
(defvar tf-gl-program nil "模擬的語言服務執行檔。")
(defvar tf-gl-driver nil "模擬的 Go 執行檔。")
(defvar tf-gl-log nil "假伺服器的通訊記錄。")
(defvar tf-gl-calls nil "按反向時間排列的啟動參數、目錄與環境。")
(defvar tf-gl-children nil "按反向時間排列的伺服器行程。")
(defvar tf-gl-buffers nil "測試開啟的文件。")
(defvar tf-gl-requests nil "已受理的工作區檢查，最近的在前。")
(defvar tf-gl-cancelled nil "取消查詢的文件。")
(defvar tf-gl-folder nil "本次工作區查詢的模擬結果。")
(defvar tf-gl-reply nil "模擬的檢查失敗原因或延遲記號。")
(defvar tf-gl-behavior nil "假伺服器的執行情形。")

(defun tf-gl-write (name body)
  "在測試目錄中將 BODY 寫到 NAME。"
  (let ((coding-system-for-write 'utf-8-unix))
    (make-directory (file-name-directory name) t)
    (with-temp-file name (insert body)))
  name)

(defun tf-gl-check (callback)
  "模擬工作區關卡，只對使用者已信任的分頁交付結果給 CALLBACK。"
  (push callback tf-gl-requests)
  (cond ((not (traceforge-trust-ui-session)) (funcall callback nil "目前未信任"))
        ((eq tf-gl-reply 'delay))
        (tf-gl-reply (funcall callback nil tf-gl-reply))
        (t (funcall callback (list tf-gl-folder tf-gl-program tf-gl-driver) nil))))

(defun tf-gl-make (start args)
  "記錄 ARGS，僅將要啟動的語言服務替換為測試行程，交給 START。"
  (push (list (copy-sequence args) default-directory process-environment) tf-gl-calls)
  (unless (equal (plist-get args :command) (list tf-gl-program))
    (error "不允許其他命令"))
  (when (eq tf-gl-behavior 'fail) (error "無法建立測試行程"))
  (let* ((fake (list tf-gl-shell "-NoProfile" "-NonInteractive" "-File"
                     tf-gl-script tf-gl-log tf-gl-behavior))
         (child (apply start (plist-put args :command fake))))
    (push child tf-gl-children)
    child))

(defun tf-gl-open (file)
  "開啟暫存分頁 FILE，傳回緩衝區。"
  (traceforge-workbench-open (tf-gl-write (expand-file-name file tf-gl-folder) tf-gl-body))
  (push (current-buffer) tf-gl-buffers)
  (current-buffer))

(defun tf-gl-clean (base)
  "釋放 BASE 下的分頁及測試行程。"
  (condition-case err (traceforge-go-lsp-stop) (error (message "清理失敗 %s" err)))
  (dolist (child tf-gl-children)
    (when (process-live-p child) (delete-process child)))
  (traceforge-trust-ui-mode -1)
  (traceforge-workbench-stop)
  (dolist (buf tf-gl-buffers)
    (when (buffer-live-p buf)
      (with-current-buffer buf (set-buffer-modified-p nil))
      (kill-buffer buf)))
  (delete-directory base t))

(defmacro tf-gl (&rest body)
  "以隔離的可信任工作台和假伺服器執行 BODY。"
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-gl-" t)))
          (root (expand-file-name "Go 專案/" base))
          (user-emacs-directory (expand-file-name "runtime/" base))
          (tf-gl-program (tf-gl-write (expand-file-name "tools/gopls.exe" base) "mock"))
          (tf-gl-driver (tf-gl-write (expand-file-name "Go SDK/bin/go.exe" base) "mock"))
          (tf-gl-log (expand-file-name "record.txt" base))
          (tf-gl-folder root)
          (tf-gl-behavior "normal")
          (tf-gl-requests nil) (tf-gl-children nil) (tf-gl-calls nil)
          (tf-gl-buffers nil) (tf-gl-cancelled nil) (tf-gl-reply nil)
          (traceforge-trust-changed-hook nil)
          (process-environment (copy-sequence process-environment))
          (create-lockfiles nil) (make-backup-files nil)
          (start (symbol-function 'make-process))
          (file (find-file-noselect (tf-gl-write (expand-file-name tf-gl-main root) tf-gl-body))))
     (push file tf-gl-buffers)
     (unwind-protect
         (progn
           (make-directory user-emacs-directory t)
           (traceforge-trust-update (list (cons root 'trusted)))
           (traceforge-workbench-start root file)
           (traceforge-trust-ui-mode 1)
           (should (traceforge-trust-ui-session))
           (should (eq major-mode 'go-mode))
           (cl-letf (((symbol-function 'traceforge-go-workspace-check) #'tf-gl-check)
                     ((symbol-function 'traceforge-go-workspace-cancel)
                      (lambda () (push (current-buffer) tf-gl-cancelled)))
                     ((symbol-function 'make-process) (lambda (&rest args) (tf-gl-make start args))))
             ,@body))
       (tf-gl-clean base))))

(defun tf-gl-wait (condition)
  "讓出事件處理，直到 CONDITION 成立為止。"
  (let ((end (+ (float-time) tf-gl-time)))
    (while (and (< (float-time) end) (not (funcall condition)))
      (accept-process-output nil 0.04))
    (should (funcall condition))))

(defun tf-gl-read ()
  "讀取測試伺服器已記錄的完整訊息。"
  (when (file-exists-p tf-gl-log)
    (with-temp-buffer
      (let ((coding-system-for-read 'utf-8-unix))
        (insert-file-contents tf-gl-log))
      (mapcar (lambda (line)
                (json-parse-string line :object-type 'plist :false-object :json-false :null-object :null))
              (split-string (buffer-string) "\n" t)))))

(defun tf-gl-opens ()
  "傳回所有開啟文件通知。"
  (seq-filter (lambda (item) (equal tf-gl-entry (plist-get item :method))) (tf-gl-read)))

(defun tf-gl-ready ()
  "要求連線，等到已接管分頁及記錄開檔通知。"
  (traceforge-go-lsp-start)
  (tf-gl-wait (lambda () (and (eq 'ready (traceforge-go-lsp-status))
                              (eglot-managed-p) (tf-gl-opens))))
  (eglot-current-server))

(ert-deftest tf-gl-passive ()
  "載入模組本身沒有啟動或設定副作用。"
  (should tf-gl-passive))

(ert-deftest tf-gl-launch ()
  "工作區通過後才異步啟動指定程序，工作目錄為模組目錄。"
  (tf-gl
    (traceforge-go-lsp-start)
    (should (= 1 (length tf-gl-requests)))
    (should (eq (traceforge-go-lsp-status) 'starting))
    (pcase-let ((`(,args ,dir ,_) (car tf-gl-calls)))
      (should (equal root dir))
      (should (equal (plist-get args :command) (list tf-gl-program)))
      (should (plist-get args :noquery))
      (should (eq (plist-get args :connection-type) 'pipe))
      (should (buffer-live-p (plist-get args :stderr))))))

(defconst tf-gl-profile "USERPROFILE" "供子行程使用的使用者目錄。")
(defconst tf-gl-unavailable "😀" "在模擬的 950 字碼頁無法表示的字元。")
(defconst tf-gl-private "tf-gl-private-" "不應出現在啟動失敗原因中的路徑片段。")
(defconst tf-gl-code-page 950 "拒絕不支援字元時使用的 Windows 字碼頁。")
(defconst tf-gl-unknown-page 987654 "測試未知字碼頁的模擬值。")
(defconst tf-gl-source "var 測試 = 1\n" "用來核對 UTF-8 文件內容的程式。")

(defun tf-gl-character (coding)
  "依本機 CODING 選擇可往返的測試文字。"
  (or (seq-find (lambda (text)
                  (equal text (decode-coding-string (encode-coding-string text coding) coding)))
                '("測試" "あ" "한" "Ж" "é" "ñ"))
      "test"))

(defun tf-gl-environment-values (keys)
  "取得測試服務的 Windows 子行程實際收到的 KEYS 各項內容。"
  (let ((program (expand-file-name "System32/cmd.exe" (getenv "SystemRoot")))
        (process-environment (nth 2 (car tf-gl-calls)))
        (coding-system-for-read 'utf-16le))
    (with-temp-buffer
      (should (zerop (call-process program nil t nil "/d" "/u" "/c" "set")))
      (mapcar (lambda (key)
                (goto-char (point-min))
                (when (re-search-forward (concat "^" key "=\\([^\r\n]+\\)") nil t)
                  (match-string 1)))
              keys))))

(ert-deftest tf-gl-encoding-values ()
  "核對子行程收到的六個路徑和中文文件，Emacs 使用 UTF-8 時也不改變原值。"
  (tf-gl
    (let* ((page (intern (format "cp%d" w32-ansi-code-page)))
           (coding (if (coding-system-p page) page 'us-ascii))
           (text (tf-gl-character coding))
           (runtime (expand-file-name (concat text " runtime/") base))
           (profile (expand-file-name (concat text " user") base))
           (temp (expand-file-name (concat text " temp") base))
           (bin (expand-file-name (concat text "/bin") base))
           (user-emacs-directory runtime)
           (data (expand-file-name "cache/go" runtime))
           (tf-gl-driver (tf-gl-write (expand-file-name "go.exe" bin) "mock"))
           (locale-coding-system 'utf-8-unix))
      (dolist (dir (list runtime profile temp)) (make-directory dir t))
      (dolist (pair (list (cons tf-gl-profile profile) (cons "TEMP" temp) (cons "TMP" temp)))
        (push (encode-coding-string (concat (car pair) "=" (cdr pair)) coding) process-environment))
      (goto-char (point-max))
      (insert tf-gl-source)
      (let ((before (copy-tree process-environment)))
        (tf-gl-ready)
        (should (identity (equal before process-environment))))
      (should (equal (list data data profile temp temp bin)
                     (tf-gl-environment-values '("APPDATA" "LOCALAPPDATA" "USERPROFILE" "TEMP" "TMP" "PATH"))))
      (with-temp-buffer
        (insert-file-contents-literally (expand-file-name tf-gl-mode-file runtime))
        (should (equal (buffer-string) "off")))
      (let ((doc (plist-get (plist-get (car (tf-gl-opens)) :params) :textDocument)))
        (should (equal (plist-get doc :text) (concat tf-gl-body tf-gl-source))))
      (tf-gl-wait (lambda () (flymake-diagnostics)))
      (should (string-search "型別不符" (flymake-diagnostic-text (car (flymake-diagnostics))))))))

(defun tf-gl-stderr ()
  "取得目前所有語言服務可能使用的 stderr 緩衝區。"
  (seq-filter (lambda (buf) (string-suffix-p " stderr*" (buffer-name buf))) (buffer-list)))

(defun tf-gl-refused (item)
  "檢查無法表示的 ITEM 在建立資料或行程前被拒絕，且不顯示環境值。"
  (let ((initial (tf-gl-stderr))
        (offset (with-current-buffer "*Messages*" (point-max)))
        (tf-gl-behavior 'fail))
    (traceforge-go-lsp-start)
    (should-not tf-gl-calls)
    (should-not tf-gl-children)
    (should-not (seq-difference (tf-gl-stderr) initial))
    (should-not (file-exists-p (expand-file-name "cache/go" user-emacs-directory)))
    (let ((cause (traceforge-go-lsp-status))
          (log (with-current-buffer "*Messages*" (buffer-substring-no-properties offset (point-max)))))
      (should (stringp cause))
      (should (string-search "字碼頁" cause))
      (should (string-search item cause))
      (should (string-search cause log))
      (should (equal cause traceforge-go-lsp--problem))
      (should-not (string-search tf-gl-private cause))
      (should-not (string-search tf-gl-private log)))
    (insert "// edit\n")
    (should (buffer-modified-p))))

(defmacro tf-gl-encoding-retry (&rest body)
  "用 BODY 測試不可表示的項目，復原設定後重試同一分頁。"
  (declare (indent 0))
  `(tf-gl
     (let ((bad (expand-file-name (concat tf-gl-private tf-gl-unavailable "/") base))
           (w32-ansi-code-page tf-gl-code-page))
       ,@body)
     (should (tf-gl-ready))))

(ert-deftest tf-gl-encoding-data ()
  "專用資料目錄無法表示時不啟動。"
  (tf-gl-encoding-retry
    (let ((user-emacs-directory bad))
      (tf-gl-refused "資料"))))

(ert-deftest tf-gl-encoding-program ()
  "gopls 路徑無法表示時不啟動。"
  (tf-gl-encoding-retry
    (let ((tf-gl-program (expand-file-name "gopls.exe" bad)))
      (tf-gl-refused "gopls"))))

(ert-deftest tf-gl-encoding-driver ()
  "Go 路徑無法表示時不啟動。"
  (tf-gl-encoding-retry
    (let ((tf-gl-driver (expand-file-name "bin/go.exe" bad)))
      (tf-gl-refused "Go"))))

(ert-deftest tf-gl-encoding-module ()
  "模組目錄無法表示時不啟動。"
  (tf-gl-encoding-retry
    (make-directory bad)
    (let ((tf-gl-folder bad))
      (tf-gl-refused "模組"))))

(ert-deftest tf-gl-encoding-profile ()
  "無對應編碼的非 ASCII 使用者目錄不進入子行程。"
  (tf-gl-encoding-retry
    (let ((w32-ansi-code-page tf-gl-unknown-page)
          (tf-gl-folder base)
          (process-environment
           (cons (encode-coding-string (concat tf-gl-profile "=" bad) 'utf-8-unix)
                 process-environment)))
      (tf-gl-refused tf-gl-profile))))

(ert-deftest tf-gl-environment ()
  "只傳遞選定設定與工具目錄，不傳遞私人變數或使用者的 Go 旗標。"
  (tf-gl
    (setenv "TF_GL_PRIVATE" "secret")
    (setenv "GOFLAGS" "-race")
    (setenv "GOPRIVATE" "local")
    (let ((before (copy-tree process-environment))
          (data (expand-file-name "cache/go" user-emacs-directory)))
      (tf-gl-ready)
      (should (equal before process-environment))
      (let ((process-environment (nth 2 (car tf-gl-calls))))
        (dolist (key '("TF_GL_PRIVATE" "GOPRIVATE" "GOROOT" "GOPATH" "GOMODCACHE" "GODEBUG" "GONOPROXY"))
          (should-not (getenv key)))
        (dolist (key '("APPDATA" "LOCALAPPDATA"))
          (should (equal data (directory-file-name (expand-file-name (getenv key))))))
        (dolist (key '("SystemRoot" "WINDIR" "TEMP" "TMP" "USERPROFILE"))
          (should (getenv key)))
        (should (file-equal-p (getenv "PATH") (file-name-directory tf-gl-driver)))
        (pcase-dolist (`(,name ,value) '(("GOENV" "off") ("GOWORK" "off") ("GOPROXY" "off")
                                        ("GOSUMDB" "off") ("GOPACKAGESDRIVER" "off")
                                        ("GOTOOLCHAIN" "local") ("GOFLAGS" "-buildvcs=false")
                                        ("GOVCS" "*:off") ("CGO_ENABLED" "0")
                                        ("NoDefaultCurrentDirectoryInExePath" "1") ("PATHEXT" ".EXE")))
          (should (equal value (getenv name)))))
      (with-temp-buffer
        (insert-file-contents (expand-file-name tf-gl-mode-file user-emacs-directory))
        (should (equal "off" (string-trim (buffer-string))))))))

(ert-deftest tf-gl-off ()
  "已停用遙測的設定允許空白。"
  (tf-gl
    (tf-gl-write (expand-file-name tf-gl-mode-file user-emacs-directory) " off \n")
    (should (tf-gl-ready))))

(ert-deftest tf-gl-on ()
  "專用目錄中既有的其他設定不可改寫。"
  (tf-gl
    (let ((mode (tf-gl-write (expand-file-name tf-gl-mode-file user-emacs-directory) "on")))
      (traceforge-go-lsp-start)
      (should-not tf-gl-calls)
      (should (string-search "遙測" (traceforge-go-lsp-status)))
      (with-temp-buffer (insert-file-contents mode) (should (equal "on" (buffer-string)))))))

(ert-deftest tf-gl-storage ()
  "無法建立快取時保留診斷。"
  (tf-gl
    (tf-gl-write (expand-file-name "cache" user-emacs-directory) "occupied")
    (traceforge-go-lsp-start)
    (should-not tf-gl-calls)
    (should (stringp (traceforge-go-lsp-status)))))

(ert-deftest tf-gl-missing ()
  "檢查失敗保留原因且可繼續編輯。"
  (tf-gl
    (setq tf-gl-reply tf-gl-reason)
    (traceforge-go-lsp-start)
    (should-not tf-gl-calls)
    (should (equal tf-gl-reason (traceforge-go-lsp-status)))
    (insert "x")
    (should (buffer-modified-p))))

(ert-deftest tf-gl-untrusted ()
  "未信任的工作台不可連線。"
  (tf-gl
    (traceforge-trust-update (list (cons root 'preview)))
    (traceforge-go-lsp-start)
    (should-not tf-gl-calls)
    (should-not (eglot-managed-p))))

(ert-deftest tf-gl-not-tab ()
  "工作台以外的 Go 緩衝區不要求連線。"
  (tf-gl
    (with-temp-buffer
      (go-mode)
      (setq buffer-file-name (expand-file-name tf-gl-other root))
      (traceforge-go-lsp-start)
      (should-not tf-gl-requests)
      (should-not tf-gl-calls))))

(ert-deftest tf-gl-not-go ()
  "其他主模式與模組檔不要求連線。"
  (tf-gl
    (dolist (name '("readme.txt" "go.mod"))
      (tf-gl-open name)
      (traceforge-go-lsp-start)
      (should-not tf-gl-calls)
      (should-not tf-gl-requests))))

(defun tf-gl-late ()
  "模擬最後一筆工作區查詢延遲完成。"
  (funcall (car tf-gl-requests) (list tf-gl-folder tf-gl-program tf-gl-driver) nil)
  (should-not tf-gl-calls))

(ert-deftest tf-gl-cancel ()
  "停止時取消等待中的查詢，遲到結果無效。"
  (tf-gl
    (setq tf-gl-reply 'delay)
    (traceforge-go-lsp-start)
    (should-not (traceforge-go-lsp-status))
    (traceforge-go-lsp-stop)
    (should (memq file tf-gl-cancelled))
    (tf-gl-late)))

(ert-deftest tf-gl-stale ()
  "檢查中撤銷再信任也不沿用舊結果。"
  (tf-gl
    (setq tf-gl-reply 'delay)
    (traceforge-go-lsp-start)
    (traceforge-trust-update (list (cons root 'preview)))
    (traceforge-trust-update (list (cons root 'trusted)))
    (tf-gl-late)))

(ert-deftest tf-gl-late-rename ()
  "檔名不同則拒絕原有回呼。"
  (tf-gl
    (setq tf-gl-reply 'delay)
    (traceforge-go-lsp-start)
    (set-visited-file-name (expand-file-name tf-gl-other root) t)
    (tf-gl-late)))

(ert-deftest tf-gl-retry-check ()
  "檢查沒有回報時允許新要求，不讓過時結果啟動。"
  (tf-gl
    (setq tf-gl-reply 'delay)
    (traceforge-go-lsp-start)
    (traceforge-go-lsp-start)
    (should (= 2 (length tf-gl-requests)))
    (funcall (cadr tf-gl-requests) (list root tf-gl-program tf-gl-driver) nil)
    (should-not tf-gl-calls)
    (funcall (car tf-gl-requests) (list root tf-gl-program tf-gl-driver) nil)
    (should (= 1 (length tf-gl-calls)))))

(ert-deftest tf-gl-capabilities ()
  "允許補全，保持現有對應、位置查詢與診斷，不登記 Eglot 檔案監看。"
  (tf-gl
    (let* ((mapping (copy-tree eglot-server-programs))
           (server (tf-gl-ready))
           (params (plist-get (car (tf-gl-read)) :params))
           (caps (plist-get params :capabilities))
           (workspace (plist-get caps :workspace))
           (window (plist-get caps :window)))
      (should (equal mapping eglot-server-programs))
      (should (equal "fsnotify" (plist-get (plist-get params :initializationOptions) :fileWatcher)))
      (should-not (eq (plist-get workspace :applyEdit) t))
      (should-not (eq (plist-get (plist-get workspace :didChangeWatchedFiles) :dynamicRegistration) t))
      (should-not (eq (plist-get (plist-get window :showDocument) :support) t))
      (should-not (or eglot-autoreconnect eglot-sync-connect eglot-autoshutdown eglot-extend-to-xref))
      (should-not (memq :completionProvider eglot-ignored-server-capabilities))
      (should-not (memq :definitionProvider eglot-ignored-server-capabilities))
      (should-not (memq :diagnosticProvider eglot-ignored-server-capabilities))
      (dolist (cap tf-gl-navigation) (should-not (memq cap eglot-ignored-server-capabilities)))
      (dolist (cap tf-gl-ignored) (should (memq cap eglot-ignored-server-capabilities)))
      (with-current-buffer (jsonrpc-events-buffer server)
        (should-not (string-search "package demo" (buffer-string))))
      (cl-letf (((symbol-function 'project-files) (lambda (&rest _) (ert-fail "同步列舉檔案"))))
        (eglot-register-capability server 'workspace/didChangeWatchedFiles "extra"
                                   :watchers [(:globPattern "**/*.go")])))))

(ert-deftest tf-gl-navigation-passive ()
  "服務支援位置查詢時，開檔、移動游標與短暫閒置都不送出相關要求。"
  (tf-gl
    (setq tf-gl-behavior "navigation")
    (tf-gl-ready)
    (dolist (cap tf-gl-navigation)
      (should (eglot-server-capable cap)))
    (execute-kbd-macro (kbd "<right>"))
    (should (> (point) (point-min)))
    (let ((end (+ (float-time) tf-gl-idle)))
      (while (< (float-time) end)
        (read-event nil nil 0.05)))
    (should (tf-gl-opens))
    (should (eq (traceforge-go-lsp-status) 'ready))
    (dolist (request (tf-gl-read))
      (should-not (member (plist-get request :method) tf-gl-navigation-methods)))))

(defun tf-gl-answer (id)
  "讀取測試伺服器收到的 ID 回應。"
  (seq-find (lambda (message) (equal id (plist-get message :id))) (tf-gl-read)))

(ert-deftest tf-gl-refuse-requests ()
  "不開啟對話框或其他檔案，不套用編輯。"
  (tf-gl
    (setq tf-gl-behavior "ask")
    (let ((prompt nil) (window (selected-window)))
      (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) (setq prompt t) "")))
        (tf-gl-ready)
        (tf-gl-wait (lambda () (tf-gl-answer 103))))
      (should-not prompt)
      (should (eq window (selected-window)))
      (should (eq :null (plist-get (tf-gl-answer 101) :result)))
      (should (eq :json-false (plist-get (plist-get (tf-gl-answer 102) :result) :success)))
      (should (eq :json-false (plist-get (plist-get (tf-gl-answer 103) :result) :applied))))))

(defun tf-gl-version-send (server version &optional clear)
  "讓 SERVER 處理 VERSION 的真實通知流程，CLEAR 非空時清除。"
  (let ((diag '(:code "UnusedImport" :source "compiler" :severity 1 :message "未使用"
                :range (:start (:line 1 :character 7) :end (:line 1 :character 11)))))
    (apply #'eglot-handle-notification server 'textDocument/publishDiagnostics
           :uri (eglot-path-to-uri buffer-file-name) :diagnostics (if clear [] (vector diag))
           (when version (list :version version)))))

(defun tf-gl-version-ready (edit)
  "在已開啟的來源分頁準備版本 0。EDIT 非空時再輸入一次。"
  (goto-char (point-min))
  (forward-line 1)
  (insert "import \"os\"\n")
  (let ((server (tf-gl-ready)))
    (tf-gl-wait (lambda () (flymake-diagnostics)))
    (should (= 0 eglot--docver))
    (tf-gl-version-send server nil t)
    (should-not (flymake-diagnostics))
    (when edit
      (goto-char (point-max))
      (insert "// 草稿\n")
      (should (= 1 eglot--docver)))
    server))

(defun tf-gl-version-current ()
  "取得目前唯一一筆診斷的版本。"
  (let ((items (flymake-diagnostics)))
    (should (length= items 1))
    (alist-get 'eglot--doc-version (flymake-diagnostic-data (car items)))))

(ert-deftest tf-gl-version-open ()
  "未附版本的通知在開檔版本可作為未使用證明。"
  (tf-gl
    (require 'traceforge-imports-go)
    (tf-gl-version-send (tf-gl-version-ready nil) nil)
    (should (equal 0 (tf-gl-version-current)))
    (let ((reply (traceforge-imports-go-check tf-gl-body)))
      (should-not (plist-get reply :reason))
      (should-not (plist-get reply :pending)))))

(ert-deftest tf-gl-version-delayed ()
  "編輯後收到未附版本的通知，不能用來核准移除匯入。"
  (tf-gl
    (require 'traceforge-imports-go)
    (tf-gl-version-send (tf-gl-version-ready t) nil)
    (let ((reply (traceforge-imports-go-check (concat tf-gl-body "// 草稿\n"))))
      (should (equal (plist-get reply :pending) '("os"))))
    (should-not (flymake-diagnostics))))

(ert-deftest tf-gl-version-explicit ()
  "明示同版的通知通過並保留原始版本。"
  (tf-gl
    (tf-gl-version-send (tf-gl-version-ready t) 1)
    (should (equal 1 (tf-gl-version-current)))))

(ert-deftest tf-gl-version-old ()
  "編輯後仍拒絕明示版本 0 的通知。"
  (tf-gl
    (tf-gl-version-send (tf-gl-version-ready t) 0)
    (should-not (flymake-diagnostics))))

(ert-deftest tf-gl-version-base ()
  "基底類別沿用 Eglot 將無版本通知視為目前版本的行為。"
  (let ((traceforge-go-lsp--profile (copy-traceforge-profile traceforge-go-lsp--profile)))
    (setf (traceforge-profile-class traceforge-go-lsp--profile) 'traceforge-eglot-server)
    (tf-gl
      (let ((server (tf-gl-version-ready t)))
        (should (eq (eieio-object-class-name server) 'traceforge-eglot-server))
        (tf-gl-version-send server nil)
        (should (equal 1 (tf-gl-version-current)))))))

(ert-deftest tf-gl-version-clear ()
  "無版本的空通知可清除版本 0，但不能清除新版診斷。"
  (tf-gl
    (let ((server (tf-gl-version-ready t)))
      (tf-gl-version-send server 1)
      (should (equal 1 (tf-gl-version-current)))
      (tf-gl-version-send server nil t)
      (should (equal 1 (tf-gl-version-current)))
      (tf-gl-version-send server 1 t)
      (should-not (flymake-diagnostics)))))

(ert-deftest tf-gl-diagnose ()
  "大小寫與編碼不同仍收到診斷，修正後清除，忽略其他文件。"
  (tf-gl
    (let ((flymake-list-only-diagnostics nil))
      (tf-gl-ready)
      (tf-gl-wait (lambda () (flymake-diagnostics)))
      (should (string-search "型別不符" (flymake-diagnostic-text (car (flymake-diagnostics)))))
      (should-not flymake-list-only-diagnostics)
      (goto-char (point-max))
      (insert "// fix\n")
      (save-buffer)
      (tf-gl-wait (lambda () (not (flymake-diagnostics))))
      (should-not flymake-list-only-diagnostics))))

(ert-deftest tf-gl-concurrent ()
  "同時要求兩個文件只啟動一個行程，兩個都要通過關卡。"
  (tf-gl
    (traceforge-go-lsp-start)
    (tf-gl-open tf-gl-other)
    (tf-gl-ready)
    (should (= 2 (length tf-gl-requests)))
    (should (= 1 (length tf-gl-children)))
    (should (eq (eglot-current-server) (with-current-buffer file (eglot-current-server))))
    (should (with-current-buffer file (eglot-managed-p)))))

(ert-deftest tf-gl-share ()
  "同目錄的其他分頁不自動接管，檢查通過才共用。"
  (tf-gl
    (let ((server (tf-gl-ready)))
      (tf-gl-open tf-gl-other)
      (should-not (eglot-managed-p))
      (should-not (eglot-current-server))
      (should (eq server (tf-gl-ready)))
      (should (= 2 (length tf-gl-requests)))
      (should (= 1 (length tf-gl-children))))))

(ert-deftest tf-gl-different ()
  "巢狀模組分開使用兩個服務。"
  (tf-gl
    (let ((server (tf-gl-ready)))
      (setq tf-gl-folder (expand-file-name tf-gl-child root))
      (tf-gl-open tf-gl-other)
      (should-not (eq server (tf-gl-ready)))
      (should (jsonrpc-running-p server))
      (should (= 2 (length tf-gl-children))))))

(ert-deftest tf-gl-last ()
  "最後一份文件關閉仍保留服務。"
  (tf-gl
    (let ((server (tf-gl-ready)))
      (traceforge-workbench-close file)
      (should-not (buffer-live-p file))
      (should (jsonrpc-running-p server))
      (tf-gl-open tf-gl-other)
      (should (eq server (tf-gl-ready))))))

(ert-deftest tf-gl-revert ()
  "重新載入後同一連線只收到一次新的開啟通知。"
  (tf-gl
    (let ((server (tf-gl-ready)))
      (revert-buffer t t)
      (tf-gl-wait (lambda () (>= (length (tf-gl-opens)) 2)))
      (accept-process-output nil 0.1)
      (should (= 2 (length (tf-gl-opens))))
      (should (eglot-managed-p))
      (should (eq server (eglot-current-server))))))

(ert-deftest tf-gl-mode ()
  "主模式切換離開後，不得在切回時沿用原本資格。"
  (tf-gl
    (tf-gl-ready)
    (text-mode)
    (should-not (eglot-managed-p))
    (go-mode)
    (should-not (eglot-current-server))
    (should-not (eglot-managed-p))
    (tf-gl-ready)
    (should (= 2 (length tf-gl-requests)))))

(ert-deftest tf-gl-rename ()
  "改名至專案外時先停止模組，不送出新檔名與其內容。"
  (tf-gl
    (let ((server (tf-gl-ready))
          (sent nil)
          (notify (symbol-function 'jsonrpc-notify)))
      (cl-letf (((symbol-function 'jsonrpc-notify)
                 (lambda (s method params)
                   (when (eq method :textDocument/didOpen) (push params sent))
                   (funcall notify s method params))))
        (set-visited-file-name (expand-file-name "outside.go" base) t))
      (should-not sent)
      (should-not (jsonrpc-running-p server))
      (should-not (eglot-managed-p))
      (should (= 1 (length (tf-gl-opens)))))))

(ert-deftest tf-gl-rename-mode ()
  "改名為文字檔時保留文字和修改狀態，停止原模組服務。"
  (tf-gl
    (let ((server (tf-gl-ready)))
      (goto-char (point-max)) (insert "// edit")
      (let ((text (buffer-string)))
        (set-visited-file-name (expand-file-name "plain.txt" root) t)
        (should (equal text (buffer-string)))
        (should (buffer-modified-p))
        (should-not (jsonrpc-running-p server))))))

(defun tf-gl-stopped ()
  "確認所有自有行程、診斷和緩衝區已清理。"
  (should-not (seq-some #'process-live-p tf-gl-children))
  (should-not (eglot-managed-p))
  (should-not (eglot-current-server))
  (should-not (flymake-diagnostics))
  (dolist (call tf-gl-calls)
    (let ((name (plist-get (car call) :name)))
      (should-not (seq-find (lambda (b) (string-search name (buffer-name b))) (buffer-list))))))

(ert-deftest tf-gl-stop ()
  "停止保留修改內容，清理診斷、緩衝區與行程，重複呼叫無影響。"
  (tf-gl
    (tf-gl-ready)
    (tf-gl-wait (lambda () (flymake-diagnostics)))
    (insert "// 未儲存\n")
    (let ((text (buffer-string)))
      (traceforge-go-lsp-stop)
      (traceforge-go-lsp-stop)
      (should (equal text (buffer-string)))
      (should (buffer-modified-p))
      (should-not (traceforge-go-lsp-status))
      (tf-gl-stopped))))

(ert-deftest tf-gl-stop-pending ()
  "初始化中停止不會再接管分頁。"
  (tf-gl
    (let ((count 0) (eglot-connect-hook nil))
      (add-hook 'eglot-connect-hook (lambda (_) (cl-incf count)))
      (traceforge-go-lsp-start)
      (should (eq (traceforge-go-lsp-status) 'starting))
      (traceforge-go-lsp-stop)
      (accept-process-output nil 0.15)
      (should (zerop count))
      (tf-gl-stopped))))

(ert-deftest tf-gl-restart ()
  "停止後可重新要求，舊回應不能改變新服務。"
  (tf-gl
    (let* ((server (tf-gl-ready))
           (child (car tf-gl-children))
           (filter (process-filter child)))
      (traceforge-go-lsp-stop)
      (let ((next (tf-gl-ready)))
        (should-not (eq server next))
        (funcall filter child "Content-Length: 2\r\n\r\n{}")
        (should (eq next (eglot-current-server)))
        (should (eq (traceforge-go-lsp-status) 'ready))
        (should (= 2 (length tf-gl-calls)))))))

(ert-deftest tf-gl-no-reconnect ()
  "直接使用 Eglot 重連不應啟動第二個行程。"
  (tf-gl
    (let ((server (tf-gl-ready)))
      (traceforge-go-lsp-stop)
      (should-error (eglot-reconnect server))
      (should (= 1 (length tf-gl-calls))))))

(ert-deftest tf-gl-no-foreign ()
  "停止 Go 服務不停止其他行程。"
  (tf-gl
    (let ((other (funcall start :command (list tf-gl-shell "-NoProfile" "-NonInteractive"
                                              "-Command" "Start-Sleep -Seconds 15")
                          :name "TF other" :noquery t :connection-type 'pipe)))
      (unwind-protect
          (progn
            (tf-gl-ready)
            (traceforge-go-lsp-stop)
            (should (process-live-p other)))
        (when (process-live-p other) (delete-process other))))))

(defun tf-gl-failure (behavior)
  "確認 BEHAVIOR 的錯誤可讀且不重試。"
  (setq tf-gl-behavior behavior)
  (traceforge-go-lsp-start)
  (tf-gl-wait (lambda () (stringp (traceforge-go-lsp-status))))
  (should (length> (traceforge-go-lsp-status) 2))
  (accept-process-output nil 0.2)
  (should (= 1 (length tf-gl-calls)))
  (tf-gl-stopped))

(defvar traceforge-go-lsp-state-hook)

(ert-deftest tf-gl-state-check ()
  "工作區拒絕後可從通知取得原因。"
  (tf-gl
    (let* (states
           (traceforge-go-lsp-state-hook
            (list (lambda () (push (with-current-buffer file (traceforge-go-lsp-server)) states)))))
      (setq tf-gl-reply 'delay)
      (traceforge-go-lsp-start)
      (funcall (car tf-gl-requests) nil tf-gl-reason)
      (should (equal (car states) tf-gl-reason))
      (should-not tf-gl-calls))))

(ert-deftest tf-gl-state-rejected ()
  "連線開始與初始化遭拒皆有通知，異常的接收端不妨礙清理。"
  (tf-gl
    (let* (states
           (traceforge-go-lsp-state-hook
            (list (lambda () (error "通知接收端測試"))
                  (lambda () (signal 'quit nil))
                  (lambda () (push (with-current-buffer file (traceforge-go-lsp-server)) states)))))
      (tf-gl-failure "refuse")
      (should (member "Go 語言服務連線中" states))
      (should (string-search "測試拒絕初始化" (car states))))))

(ert-deftest tf-gl-failed-start ()
  "建立行程失敗保留提示。"
  (tf-gl
    (tf-gl-failure 'fail)
    (should (string-search "無法建立" (traceforge-go-lsp-status)))))

(ert-deftest tf-gl-init-error ()
  "伺服器拒絕初始化時保留拒絕原因。"
  (tf-gl
    (tf-gl-failure "refuse")
    (should (string-search "測試拒絕初始化" (traceforge-go-lsp-status)))))

(ert-deftest tf-gl-timeout ()
  "握手逾時只結束本次的伺服器。"
  (tf-gl
    (let ((traceforge-go-lsp--timeout 0.15))
      (tf-gl-failure tf-gl-delay)
      (should (string-search "逾時" (traceforge-go-lsp-status))))))

(ert-deftest tf-gl-die ()
  "初始化途中退出不重連。"
  (tf-gl (tf-gl-failure "die")))

(ert-deftest tf-gl-crash ()
  "已接管後崩潰不重連。"
  (tf-gl (tf-gl-failure "crash")))

(ert-deftest tf-gl-eglot-error ()
  "Eglot 啟動函式本身報錯也要清理已啟動的行程。"
  (tf-gl
    (let ((connect (symbol-function 'eglot)))
      (cl-letf (((symbol-function 'eglot)
                 (lambda (&rest args)
                   (apply connect args)
                   (error "連線建立後發生錯誤"))))
        (tf-gl-failure tf-gl-delay)
        (should (string-search "建立後" (traceforge-go-lsp-status)))))))

(defun tf-gl-pending ()
  "啟動暫不回應的伺服器，取得 Eglot 建立的連線。"
  (let (pending (eglot-server-initialized-hook nil))
    (setq tf-gl-behavior tf-gl-delay)
    (add-hook 'eglot-server-initialized-hook (lambda (s) (setq pending s)))
    (traceforge-go-lsp-start)
    (should (eq 'starting (traceforge-go-lsp-status)))
    (should pending)
    pending))

(ert-deftest tf-gl-queued ()
  "已排入事件佇列的初始化回應、請求與通知不可復活舊連線。"
  (tf-gl
    (let* ((old (tf-gl-pending))
           (name (jsonrpc-name old))
           (count 0))
      (traceforge-go-lsp-stop)
      (setq tf-gl-behavior "normal")
      (let ((new (tf-gl-ready))
            (eglot-connect-hook (list (lambda (_) (cl-incf count)))))
        (jsonrpc-connection-receive old (list :id 1 :result '(:capabilities (:textDocumentSync 1))))
        (jsonrpc-connection-receive old (list :id 9 :method "window/showMessageRequest"
                                             :params '(:message "late" :type 1)))
        (jsonrpc-connection-receive old (list :method "window/showMessage"
                                             :params '(:message "late" :type 1)))
        (accept-process-output nil 0.1)
        (should-not (seq-find (lambda (b) (string-search name (buffer-name b))) (buffer-list)))
        (should (zerop count))
        (should (eq new (eglot-current-server)))
        (should (eq 'ready (traceforge-go-lsp-status)))))))

(ert-deftest tf-gl-queued-error ()
  "初始化錯誤與使用者停止相鄰時，不由舊錯誤覆蓋停止狀態。"
  (tf-gl
    (let ((old (tf-gl-pending)))
      (jsonrpc-connection-receive old (list :id 1 :error '(:code -32002 :message "too late")))
      (traceforge-go-lsp-stop)
      (accept-process-output nil 0.1)
      (should-not (traceforge-go-lsp-status))
      (tf-gl-stopped))))

(defun tf-gl-sync-error (server)
  "確認 SERVER 在同步定義查詢途中離開，排除一般查詢逾時。"
  (let ((err (should-error
              (jsonrpc-request server :textDocument/definition
                               '(:position (:line 1 :character 4)) :timeout tf-gl-time)
              :type 'jsonrpc-error)))
    (should (equal -1 (cdr (assq 'jsonrpc-error-code (cddr err)))))))

(ert-deftest tf-gl-sync-crash ()
  "同步查詢期間異常退出，查詢與狀態都回報失敗，清除所有連線資源。"
  (tf-gl
    (setq tf-gl-behavior "definition")
    (let ((server (tf-gl-ready)))
      (tf-gl-wait (lambda () (flymake-diagnostics)))
      (tf-gl-sync-error server))
    (should (= 1 (length tf-gl-children)))
    (should (stringp (traceforge-go-lsp-status)))
    (tf-gl-stopped)))

(ert-deftest tf-gl-sync-stop ()
  "在最近建立的連線等候定義時停止，另一模組也完整結束。"
  (tf-gl
    (tf-gl-ready)
    (setq tf-gl-folder (expand-file-name tf-gl-child root)
          tf-gl-log (expand-file-name "child.txt" base))
    (tf-gl-open tf-gl-other)
    (let ((server (tf-gl-ready)))
      (should (= 2 (length (seq-filter #'process-live-p tf-gl-children))))
      (let ((timer (run-at-time 0.1 nil #'traceforge-go-lsp-stop)))
        (unwind-protect (tf-gl-sync-error server) (cancel-timer timer))))
    (dolist (buffer tf-gl-buffers)
      (with-current-buffer buffer
        (should-not (traceforge-go-lsp-status))
        (tf-gl-stopped)))))

(defconst tf-gl-exit "textDocument/didClose" "關閉文件的通知名稱。")

(defun tf-gl-documents ()
  "依伺服器收件順序列出開啟及關閉操作與文件 URI。"
  (cl-loop for packet in (tf-gl-read)
           for method = (plist-get packet :method)
           for params = (plist-get packet :params)
           when (member method (list tf-gl-entry tf-gl-exit))
           collect (cons method (plist-get (plist-get params :textDocument) :uri))))

(defun tf-gl-reopened ()
  "同一文件須先關閉再重開，不能重複送出任何通知。"
  (tf-gl-wait (lambda () (>= (length (tf-gl-opens)) 2)))
  (let* ((ops (tf-gl-documents))
         (uri (cdar ops)))
    (should (stringp uri))
    (should (equal ops (list (cons tf-gl-entry uri)
                             (cons tf-gl-exit uri)
                             (cons tf-gl-entry uri))))))

(ert-deftest tf-gl-close-mode ()
  "離開 Go 主模式再重新核准，伺服器收到完整的關閉與開啟序列。"
  (tf-gl
    (let ((server (tf-gl-ready)))
      (text-mode)
      (go-mode)
      (should-not (eglot-managed-p))
      (should (eq server (tf-gl-ready)))
      (tf-gl-reopened))))

(ert-deftest tf-gl-close-reinit ()
  "原地重跑 Go 主模式也須關閉上一次開啟的文件。"
  (tf-gl
    (let ((server (tf-gl-ready)))
      (go-mode)
      (should (eq server (eglot-current-server)))
      (tf-gl-reopened))))

(ert-deftest tf-gl-close-revert ()
  "重讀文件由 Eglot 自行通知關閉，不可加送一次。"
  (tf-gl
    (tf-gl-ready)
    (revert-buffer t t)
    (tf-gl-reopened)))

(ert-deftest tf-gl-close-kill ()
  "關閉分頁只送一次關閉通知。"
  (tf-gl
    (tf-gl-ready)
    (let ((uri (cdar (tf-gl-documents))))
      (traceforge-workbench-close file)
      (tf-gl-wait (lambda () (>= (length (tf-gl-documents)) 2)))
      (should (equal (tf-gl-documents) (list (cons tf-gl-entry uri) (cons tf-gl-exit uri)))))))

(ert-deftest tf-gl-close-off ()
  "服務已停用時，切換模式不再送關閉通知。"
  (tf-gl
    (tf-gl-ready)
    (traceforge-go-lsp-stop)
    (let (calls)
      (cl-letf (((symbol-function 'jsonrpc-notify)
                 (lambda (_server method _params) (push method calls))))
        (text-mode))
      (should-not calls))))

(ert-deftest tf-gl-close-connecting ()
  "尚未接管時切換模式，握手完成也不開啟或關閉已切換的文件。"
  (tf-gl
    (let ((connected nil)
          (eglot-connect-hook eglot-connect-hook))
      (add-hook 'eglot-connect-hook (lambda (_) (setq connected t)) 90)
      (traceforge-go-lsp-start)
      (should (eq 'starting (traceforge-go-lsp-status)))
      (text-mode)
      (tf-gl-wait (lambda () connected))
      (accept-process-output nil 0.1)
      (should-not (eglot-managed-p))
      (should-not (tf-gl-documents)))))

(ert-deftest tf-gl-close-dirty ()
  "有未存內容時切換到純文字，通知關閉且保留文字和修改狀態。"
  (tf-gl
    (tf-gl-ready)
    (insert "// 修改\n")
    (let ((before (buffer-string))
          (uri (cdar (tf-gl-documents))))
      (text-mode)
      (should (equal before (buffer-string)))
      (should (buffer-modified-p))
      (tf-gl-wait (lambda () (assoc tf-gl-exit (tf-gl-documents))))
      (should (equal (tf-gl-documents) (list (cons tf-gl-entry uri) (cons tf-gl-exit uri)))))))

(ert-deftest tf-gl-close-peer ()
  "同模組只關閉切換模式的文件，另一份仍受原服務接管。"
  (tf-gl
    (let ((server (tf-gl-ready))
          (peer (tf-gl-open tf-gl-other)))
      (should (eq server (tf-gl-ready)))
      (tf-gl-wait (lambda () (= 2 (length (tf-gl-opens)))))
      (let* ((ops (tf-gl-documents))
             (uri (cdar ops)))
        (should-not (equal uri (cdr (cadr ops))))
        (with-current-buffer file (text-mode))
        (tf-gl-wait (lambda () (assoc tf-gl-exit (tf-gl-documents))))
        (should (equal (tf-gl-documents) (append ops (list (cons tf-gl-exit uri)))))
        (with-current-buffer peer
          (should (eglot-managed-p))
          (should (eq server (eglot-current-server))))))))

(defconst tf-gl-conflict "目前文件已有其他語言服務" "文件已有服務時的拒絕原因。")

(defun tf-gl-conflicting (kind)
  "模擬另一分頁的服務經 KIND 途徑比對到新分頁。"
  (let ((server (tf-gl-ready)))
    (tf-gl-open tf-gl-other)
    (let* ((tf-gl-reply 'delay)
           (vc (and (eq kind 'vc) (list 'vc 'Git default-directory)))
           (eglot--servers-by-project (make-hash-table :test #'equal))
           (eglot--servers-by-xrefed-file (make-hash-table :test #'equal))
           (eglot--cached-server (and (eq kind 'cached) server))
           (eglot-extend-to-xref nil)
           (project-find-functions (list (lambda (_) vc))))
      (traceforge-go-lsp-start)
      (pcase kind
        ('xref
         (setq eglot-extend-to-xref t)
         (puthash (expand-file-name buffer-file-name) server eglot--servers-by-xrefed-file))
        ('vc (puthash vc (list server) eglot--servers-by-project))
        ('transient (puthash (cons 'transient (expand-file-name default-directory))
                             (list server) eglot--servers-by-project)))
      (funcall (car tf-gl-requests) (list tf-gl-folder tf-gl-program tf-gl-driver) nil)
      (should (equal (traceforge-go-lsp-status) tf-gl-conflict))
      (should (eq eglot--cached-server server))
      (should-not (eglot-managed-p))
      (should (jsonrpc-running-p server))
      (should (= (length tf-gl-calls) 1)))))

(ert-deftest tf-gl-guard-vc ()
  "保留以版本控制專案註冊的服務。"
  (tf-gl (tf-gl-conflicting 'vc)))

(ert-deftest tf-gl-guard-transient ()
  "保留以暫時專案註冊的服務。"
  (tf-gl (tf-gl-conflicting 'transient)))

(ert-deftest tf-gl-guard-cached ()
  "保留新分頁已快取的服務。"
  (tf-gl (tf-gl-conflicting 'cached)))

(ert-deftest tf-gl-guard-xref ()
  "檢查期間重新啟用跳轉檔案接管時，保留已指定的服務。"
  (tf-gl (tf-gl-conflicting 'xref)))

(defun tf-gl-guard-count ()
  "只計算新文件尚未歸屬時，收到工作區結果後的版本控制查詢次數。"
  (let ((count 0)
        (tf-gl-reply 'delay)
        (probe (symbol-function 'project-try-vc)))
    (traceforge-go-lsp-start)
    (let ((project-find-functions '(traceforge-go-lsp--project project-try-vc)))
      (cl-letf (((symbol-function 'project-try-vc)
                 (lambda (dir)
                   (unless (traceforge-go-lsp--owner) (cl-incf count))
                   (funcall probe dir))))
        (funcall (car tf-gl-requests) (list tf-gl-folder tf-gl-program tf-gl-driver) nil)))
    (tf-gl-wait (lambda () (and (eq (traceforge-go-lsp-status) 'ready) (eglot-managed-p))))
    count))

(ert-deftest tf-gl-guard-unrelated ()
  "其他專案有外部服務時仍查詢歸屬，但不阻止目前文件連線。"
  (tf-gl
    (let* ((server (tf-gl-ready))
           (key (cons 'transient root)))
      (setq tf-gl-folder (expand-file-name tf-gl-child root))
      (tf-gl-open tf-gl-other)
      (unwind-protect
          (progn
            (puthash key (list server) eglot--servers-by-project)
            (should (= 1 (tf-gl-guard-count)))
            (should (jsonrpc-running-p server))
            (should (= 2 (length tf-gl-children))))
        (remhash key eglot--servers-by-project)))))

(ert-deftest tf-gl-guard-none ()
  "服務表為空時直接連線。"
  (tf-gl
    (let ((eglot--servers-by-project (make-hash-table :test #'equal)))
      (should (= 0 (tf-gl-guard-count)))
      (should (= 1 (length tf-gl-children))))))

(ert-deftest tf-gl-guard-own ()
  "只有自有服務時直接連到第二個模組。"
  (tf-gl
    (let ((server (tf-gl-ready)))
      (setq tf-gl-folder (expand-file-name tf-gl-child root))
      (tf-gl-open tf-gl-other)
      (should (= 0 (tf-gl-guard-count)))
      (should (jsonrpc-running-p server))
      (should (= 2 (length tf-gl-children))))))

(ert-deftest tf-gl-guard-empty ()
  "外部服務結束後留下的空鍵不觸發查詢。"
  (tf-gl
    (let ((eglot--servers-by-project (make-hash-table :test #'equal)))
      (puthash (cons 'transient root) nil eglot--servers-by-project)
      (should (= 0 (tf-gl-guard-count)))
      (should (= 1 (length tf-gl-children))))))

(ert-deftest tf-gl-access-live ()
  "只有已接管的核准分頁能取得對應服務。"
  (tf-gl
    (should (stringp (traceforge-go-lsp-server)))
    (let ((server (tf-gl-ready)))
      (should (eq server (traceforge-go-lsp-server)))
      (tf-gl-open tf-gl-other)
      (should (stringp (traceforge-go-lsp-server)))
      (should (eq server (tf-gl-ready)))
      (should (eq server (traceforge-go-lsp-server)))
      (traceforge-go-lsp-stop)
      (should (stringp (traceforge-go-lsp-server))))))

(ert-deftest tf-gl-access-handshake ()
  "尚在握手時不能取得服務。"
  (tf-gl
    (setq tf-gl-behavior tf-gl-delay)
    (traceforge-go-lsp-start)
    (should (eq 'starting (traceforge-go-lsp-status)))
    (should (string-match-p "連線中" (traceforge-go-lsp-server)))))

(ert-deftest tf-gl-access-retrusted ()
  "撤銷後重新信任也不能取得上個信任期間的服務。"
  (tf-gl
    (let ((server (tf-gl-ready)))
      (traceforge-trust-update (list (cons root 'preview)))
      (should (string-match-p "信任" (traceforge-go-lsp-server)))
      (traceforge-trust-update (list (cons root 'trusted)))
      (should (jsonrpc-running-p server))
      (should (stringp (traceforge-go-lsp-server))))))

(ert-deftest tf-gl-access-foreign ()
  "不回傳已被其他連線取代的服務。"
  (tf-gl
    (let ((server (tf-gl-ready)))
      (setq tf-gl-folder (expand-file-name tf-gl-child root))
      (tf-gl-open tf-gl-other)
      (should-not (eq server (tf-gl-ready)))
      (let ((eglot--cached-server server))
        (should (stringp (traceforge-go-lsp-server)))))))

(ert-deftest tf-gl-access-passive ()
  "對未接管分頁只回報狀態，不觸碰專案查詢和服務快取。"
  (tf-gl
    (let ((before eglot--cached-server))
      (cl-letf (((symbol-function 'project-try-vc) (lambda (_) (ert-fail "查詢版本控制")))
                ((symbol-function 'project-current) (lambda (&rest _) (ert-fail "查詢專案"))))
        (should (string-match-p "未啟動" (traceforge-go-lsp-server)))
        (should (eq before eglot--cached-server))
        (let ((tf-gl-reply 'delay))
          (traceforge-go-lsp-start)
          (should (string-match-p "檢查中" (traceforge-go-lsp-server)))
          (funcall (car tf-gl-requests) nil tf-gl-reason))
        (should (equal tf-gl-reason (traceforge-go-lsp-server)))
        (should (eq before eglot--cached-server))
        (should-not tf-gl-calls)))))

(ert-deftest tf-gl-access-mismatch ()
  "不回傳其他檔名、非 Go 或尚未接管的服務。"
  (tf-gl
    (let ((server (tf-gl-ready)))
      (let ((buffer-file-name (expand-file-name tf-gl-other root)))
        (should (stringp (traceforge-go-lsp-server))))
      (let ((major-mode 'text-mode))
        (should (string-match-p "不支援" (traceforge-go-lsp-server))))
      (let ((eglot--cached-server nil))
        (cl-letf (((symbol-function 'project-current) (lambda (&rest _) (ert-fail "查詢專案"))))
          (should (stringp (traceforge-go-lsp-server)))))
      (cl-letf (((symbol-function 'eglot-managed-p) (lambda () nil)))
        (should (stringp (traceforge-go-lsp-server))))
      (cl-letf (((symbol-function 'jsonrpc-running-p) (lambda (_) nil)))
        (should (stringp (traceforge-go-lsp-server))))
      (should (eq server (traceforge-go-lsp-server))))))

(defun tf-gl-run ()
  "以 Windows 原生視窗驗證 Go 語言服務生命週期。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t
        package-user-dir (expand-file-name "TraceForge/packages" (getenv "LOCALAPPDATA"))
        vc-handled-backends nil enable-local-variables nil enable-dir-local-variables nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (traceforge-go-register)
  (let ((stats (ert-run-tests-batch "^tf-gl-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-gl-run 95)
