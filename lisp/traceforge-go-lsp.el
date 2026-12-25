;;; traceforge-go-lsp.el --- Go 語言服務 -*- lexical-binding: t; -*-
(require 'eglot)
(require 'traceforge-go-workspace)
(eval-and-compile
  (unless (featurep 'traceforge-service)
    (let ((file (or (bound-and-true-p byte-compile-current-file) load-file-name)))
      (load (expand-file-name "traceforge-service.el" (file-name-directory file)) nil t t))))

(defvar traceforge-go-lsp--timeout 30 "等待 gopls 回應初始化要求的秒數上限。")
(defvar-local traceforge-go-lsp--problem nil "目前分頁的最近一次失敗原因。")
(defvar traceforge-go-lsp-state-hook nil "工作區檢查或 Go 連線狀態改變後的通知。")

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

(defun traceforge-go-lsp--environment (tools)
  "核對 TOOLS 及專用路徑，準備已停用遙測的 Windows 行程環境。"
  (traceforge-service-check-string "模組目錄" (car tools))
  (traceforge-service-check-string "gopls" (nth 1 tools))
  (traceforge-service-check-string "Go" (nth 2 tools))
  (let* ((base (expand-file-name "cache/go" user-emacs-directory))
         (coding (traceforge-service-check-string "資料目錄" base))
         (bin (directory-file-name (file-name-directory (nth 2 tools))))
         (paths (mapcar (lambda (key) (traceforge-service-variable key coding))
                        '("SystemRoot" "WINDIR" "USERPROFILE" "TEMP" "TMP")))
         (rows (append (list (concat "APPDATA=" base) (concat "LOCALAPPDATA=" base)
                             (concat "PATH=" bin))
                       paths traceforge-go-lsp--settings)))
    (traceforge-go-lsp--storage base)
    (mapcar (lambda (row) (encode-coding-string row coding)) rows)))

(defclass traceforge-go-server (traceforge-eglot-server) ()
  "由工作台啟動的 gopls 連線。")

(cl-defmethod eglot-handle-notification :around
  ((server traceforge-go-server) (method (eql textDocument/publishDiagnostics))
   &key uri version diagnostics &allow-other-keys)
  "gopls 省略版本 0。避免 Eglot 把延遲送達的開檔診斷當成目前版本。"
  (cl-call-next-method server method :uri uri :version (or version 0) :diagnostics diagnostics))

(cl-defmethod eglot-initialization-options ((_server traceforge-go-server))
  "由 gopls 在背景監看檔案，不要求使用者變更遙測設定。"
  '(:fileWatcher "fsnotify" :telemetryPrompt :json-false))

(defconst traceforge-go-lsp--profile
  (make-traceforge-profile
   :label "Go" :mode 'go-mode :accepts (lambda (file) (string-suffix-p ".go" file t))
   :language "go" :tool "gopls" :class 'traceforge-go-server
   :check #'traceforge-go-workspace-check :cancel #'traceforge-go-workspace-cancel
   :command (lambda (tools) (list (nth 1 tools))) :environment #'traceforge-go-lsp--environment
   :timeout 'traceforge-go-lsp--timeout :problem 'traceforge-go-lsp--problem
   :hook 'traceforge-go-lsp-state-hook)
  "工作台 Go 分頁的語言服務規格。")

(defalias 'traceforge-go-lsp--project #'traceforge-service-project)

(defun traceforge-go-lsp--owner ()
  "取得曾核准目前文件且仍在使用的 Go 連線。"
  (traceforge-service-owner traceforge-go-lsp--profile))

(defun traceforge-go-lsp-start ()
  "對目前受信任工作台中的 Go 來源分頁要求連線。"
  (traceforge-service-start traceforge-go-lsp--profile))

(defun traceforge-go-lsp-stop ()
  "取消所有進行中的 Go 檢查並停止本模組的服務。"
  (traceforge-service-stop traceforge-go-lsp--profile))

(defun traceforge-go-lsp-status ()
  "回傳目前文件的 starting、ready、錯誤說明或 nil。"
  (traceforge-service-status traceforge-go-lsp--profile))

(defun traceforge-go-lsp-server ()
  "取得目前工作台 Go 分頁可用的服務，否則回傳原因字串。"
  (traceforge-service-server traceforge-go-lsp--profile))

(provide 'traceforge-go-lsp)
;;; traceforge-go-lsp.el ends here
