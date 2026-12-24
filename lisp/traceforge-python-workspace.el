;;; traceforge-python-workspace.el --- Python 工作區檢查 -*- lexical-binding: t; -*-
(eval-and-compile
  (unless (featurep 'traceforge-workspace)
    (let ((file (or (bound-and-true-p byte-compile-current-file) load-file-name)))
      (load (expand-file-name "traceforge-workspace.el" (file-name-directory file)) nil t t))))

(defvar traceforge-python-workspace-script nil "檢查腳本的完整路徑。")

(defvar traceforge-python-workspace--timeout 10 "單次路徑查詢的秒數上限。")

(defconst traceforge-python-workspace--server
  "/TraceForge/tools/basedpyright-1.40.3/basedpyright/langserver.index.js"
  "安裝器發布的語言服務入口。")
(defconst traceforge-python-workspace--packages ".venv/Lib/site-packages"
  "工作區或上層目錄內的額外套件位置。")

(defun traceforge-python-workspace--validate ()
  "只接受 Python 來源和介面檔。"
  (unless (eq major-mode 'python-mode) (user-error "需要 Python 編輯模式"))
  (unless (and buffer-file-name (member (downcase (or (file-name-extension buffer-file-name) ""))
                                       '("py" "pyi")))
    (user-error "需要 .py 或 .pyi 來源檔")))

(defun traceforge-python-workspace--tools (root paths)
  "核對 ROOT 外的工具 PATHS，以及工作台內額外套件的位置。"
  (when (and (= (length paths) 4)
             (traceforge-workspace-tool-p root (aref paths 0) "/node.exe")
             (traceforge-workspace-tool-p root (aref paths 1) traceforge-python-workspace--server)
             (traceforge-workspace-tool-p root (aref paths 2) "/python.exe")
             (stringp (aref paths 3)))
    (let ((dir (aref paths 3)))
      (when (or (string-empty-p dir) (string-prefix-p root dir t))
        (list (aref paths 0) (aref paths 1) (aref paths 2) (unless (string-empty-p dir) dir))))))

(defun traceforge-python-workspace--parent-p (folder packages)
  "確認 PACKAGES 的固定相對路徑位於 FOLDER 或其祖先目錄。"
  (let ((suffix traceforge-python-workspace--packages))
    (and (string-suffix-p (concat "/" suffix) packages t)
         (string-prefix-p (substring packages 0 (- (length suffix))) folder t))))

(defun traceforge-python-workspace--deliver (callback tools reason)
  "確認套件目錄沒有越過選定的工作區，再用 CALLBACK 交付 TOOLS 或 REASON。"
  (let ((packages (nth 4 tools)))
    (if (and packages (not (traceforge-python-workspace--parent-p (car tools) packages)))
        (funcall callback nil "路徑查詢回報格式錯誤")
      (funcall callback tools reason))))

(defconst traceforge-python-workspace--hints
  '(("drive" . "需要直接對應本機固定磁碟的路徑")
    ("link" . "路徑含接合點或符號連結")
    ("short" . "請使用完整長檔名")
    ("missing" . "找不到指定的檔案或目錄")
    ("type" . "檔案或目錄類型不符")
    ("config" . "專案設定檔不可為目錄")
    ("path" . "路徑或檔名不符")
    ("project" . "工具不可位於開啟的專案內")
    ("query" . "查詢工具位置失敗")
    ("version" . "無法讀取 Node.js 檔案版本")
    ("old" . "需要 Node.js 20.13.1 以上版本"))
  "路徑檢查可能拒絕的原因。")

(defun traceforge-python-workspace--tool-error (tool kind)
  "提供 TOOL 對應 KIND 的處理方式。"
  (when-let* ((hint (cdr (assoc kind traceforge-python-workspace--hints))))
    (cond
     ((equal tool "basedpyright")
      (format "basedpyright 無法使用。%s。請執行 scripts/install-basedpyright.ps1" hint))
     ((member tool '("python" "node"))
      (format "%s.exe 無法使用。%s。請以 TRACEFORGE_%s 指定完整路徑" tool hint (upcase tool))))))

(defun traceforge-python-workspace--reason (code)
  "只將已知的 CODE 轉為原因及操作提示。"
  (when (stringp code)
    (pcase (split-string code "-")
      (`(,kind) (cdr (assoc kind traceforge-python-workspace--hints)))
      (`(,tool ,kind) (traceforge-python-workspace--tool-error tool kind)))))

(defconst traceforge-python-workspace--plan
  (make-traceforge-workspace-plan
   :label "Python" :validate #'traceforge-python-workspace--validate
   :script 'traceforge-python-workspace-script :timeout 'traceforge-python-workspace--timeout
   :variable "TRACEFORGE_PYTHON_PATHS" :tools #'traceforge-python-workspace--tools
   :reason #'traceforge-python-workspace--reason)
  "Python 工作區檢查規格。")

(defun traceforge-python-workspace-check (callback)
  "以 CALLBACK 接收工作區、Node、服務入口、Python 與可選套件目錄，或失敗原因。"
  (unless (functionp callback) (user-error "請提供接收查詢結果的函式"))
  (traceforge-workspace-check
   traceforge-python-workspace--plan
   (lambda (tools reason) (traceforge-python-workspace--deliver callback tools reason))))

(defun traceforge-python-workspace-cancel ()
  "取消目前文件的檢查，不回報結果。"
  (traceforge-workspace-cancel))

(provide 'traceforge-python-workspace)
;;; traceforge-python-workspace.el ends here
