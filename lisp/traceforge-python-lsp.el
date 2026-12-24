;;; traceforge-python-lsp.el --- Python 語言服務 -*- lexical-binding: t; -*-
(require 'eglot)
(require 'traceforge-python-workspace)
(eval-and-compile
  (unless (featurep 'traceforge-service)
    (let ((file (or (bound-and-true-p byte-compile-current-file) load-file-name)))
      (load (expand-file-name "traceforge-service.el" (file-name-directory file)) nil t t))))

(defvar traceforge-python-lsp--timeout 30 "等待 basedpyright 回應初始化要求的秒數上限。")
(defvar-local traceforge-python-lsp--problem nil "目前分頁的最近一次失敗原因。")
(defvar traceforge-python-lsp-state-hook nil "Python 服務狀態改變時的通知。")

(defconst traceforge-python-lsp--settings
  '("PATHEXT=.EXE" "NoDefaultCurrentDirectoryInExePath=1"
    "PYTHONSAFEPATH=1" "PYTHONDONTWRITEBYTECODE=1" "PYTHONNOUSERSITE=1")
  "只傳入 Python 服務的固定設定。")

(defun traceforge-python-lsp--environment (tools)
  "以核准的 TOOLS 建立 Windows 環境，不傳入其他工具選項與搜尋路徑。"
  (traceforge-service-check-string "Python 工作區" (car tools))
  (traceforge-service-check-string "Node.js" (nth 1 tools))
  (traceforge-service-check-string "basedpyright" (nth 2 tools))
  (traceforge-service-check-string "Python" (nth 3 tools))
  (let* ((data (expand-file-name "cache/python" user-emacs-directory))
         (coding (traceforge-service-check-string "資料目錄" data))
         (bins (mapconcat (lambda (file) (directory-file-name (file-name-directory file)))
                          (list (nth 3 tools) (nth 1 tools)) ";"))
         (paths (mapcar (lambda (name) (traceforge-service-variable name coding))
                        '("SystemRoot" "WINDIR" "USERPROFILE" "TEMP" "TMP")))
         (rows (append (list (concat "APPDATA=" data) (concat "LOCALAPPDATA=" data)
                             (concat "PATH=" bins))
                       paths traceforge-python-lsp--settings)))
    (make-directory data t)
    (mapcar (lambda (row) (encode-coding-string row coding)) rows)))

(defclass traceforge-python-server (traceforge-eglot-server) ()
  "使用工作區核准的直譯器與套件位置的 basedpyright 服務。")

(defun traceforge-python-lsp--configuration (tools section)
  "使用此連線的 TOOLS 回覆 SECTION，不讀取其他分頁的設定。"
  (pcase section
    ("python" (list :pythonPath (nth 3 tools)))
    ("basedpyright"
     (list :analysis
           (append '(:typeCheckingMode "standard" :diagnosticMode "openFilesOnly"
                     :autoImportCompletions t)
                   (when-let* ((packages (nth 4 tools)))
                     (list :extraPaths (vector packages))))))))

(cl-defmethod eglot-handle-request
  ((server traceforge-python-server) (_method (eql workspace/configuration)) &key items)
  "按 ITEMS 的請求順序回答 SERVER，未知設定或已停止的連線回覆空值。"
  (let ((tools (traceforge-service-tools server)))
    (vconcat (mapcar (lambda (item)
                       (and tools (traceforge-python-lsp--configuration tools (plist-get item :section))))
                     items))))

(defconst traceforge-python-lsp--profile
  (make-traceforge-profile
   :label "Python" :mode 'python-mode
   :accepts (lambda (file) (member (downcase (or (file-name-extension file) "")) '("py" "pyi")))
   :language "python" :tool "basedpyright" :class 'traceforge-python-server
   :check #'traceforge-python-workspace-check :cancel #'traceforge-python-workspace-cancel
   :command (lambda (tools) (list (nth 1 tools) (nth 2 tools) "--stdio"))
   :environment #'traceforge-python-lsp--environment
   :timeout 'traceforge-python-lsp--timeout :problem 'traceforge-python-lsp--problem
   :hook 'traceforge-python-lsp-state-hook :excluded-backend 'python-flymake)
  "工作台 Python 分頁的語言服務規格。")

(defun traceforge-python-lsp-start ()
  "對目前受信任工作台中的 Python 來源分頁要求連線。"
  (traceforge-service-start traceforge-python-lsp--profile))

(defun traceforge-python-lsp-stop ()
  "停止本工作台的 Python 檢查和服務。"
  (traceforge-service-stop traceforge-python-lsp--profile))

(defun traceforge-python-lsp-status ()
  "回傳目前文件的 starting、ready、錯誤說明或 nil。"
  (traceforge-service-status traceforge-python-lsp--profile))

(defun traceforge-python-lsp-server ()
  "取得接管目前 Python 分頁的服務，否則回傳原因字串。"
  (traceforge-service-server traceforge-python-lsp--profile))

(provide 'traceforge-python-lsp)
;;; traceforge-python-lsp.el ends here
