;;; traceforge-go-workspace.el --- 查詢 Go 模組目錄 -*- lexical-binding: t; -*-
(require 'cl-lib)
(eval-and-compile
  (unless (featurep 'traceforge-workspace)
    (let ((file (or (bound-and-true-p byte-compile-current-file) load-file-name)))
      (load (expand-file-name "traceforge-workspace.el" (file-name-directory file)) nil t t))))

(defvar traceforge-go-workspace-script nil "可信任的 Windows 路徑查詢腳本完整路徑。")
(defvar traceforge-go-workspace--timeout 10 "單次路徑查詢的秒數上限。")

(defconst traceforge-go-workspace--failures
  '(("drive" . "需要直接對應本機固定磁碟的路徑")
    ("link" . "請使用不含接合點或符號連結的路徑")
    ("short" . "請使用完整長檔名重新開啟專案與檔案")
    ("missing" . "查詢的目錄或來源檔已不存在")
    ("type" . "請確認路徑指向正確的目錄與一般檔案")
    ("work" . "尚未支援 go.work")
    ("module" . "專案內沒有適用的 go.mod")
    ("path" . "無效的專案或來源檔路徑"))
  "Windows 路徑檢查回報的拒絕原因。")

(defconst traceforge-go-workspace--tool-errors
  '(("path" . "路徑或檔名不符")
    ("project" . "工具不可位於開啟的專案內")
    ("missing" . "找不到工具")
    ("type" . "檔案類型或發行目錄結構不符")
    ("drive" . "需要直接對應本機固定磁碟的路徑")
    ("link" . "工具路徑含接合點或符號連結")
    ("short" . "請使用完整長檔名")
    ("layout" . "缺少 Windows x64 發行目錄的原始碼或編譯器")
    ("scoop" . "Scoop 的 current 未指向同目錄下的版本接合目標")
    ("query" . "查詢工具位置失敗"))
  "工具選取錯誤的原因。")

(defun traceforge-go-workspace--reason (code)
  "將已知的拒絕 CODE 譯成操作提示。"
  (or (cdr (assoc code traceforge-go-workspace--failures))
      (when (stringp code)
        (pcase-let* ((`(,tool ,kind . ,more) (split-string code "-"))
                     (hint (cdr (assoc kind traceforge-go-workspace--tool-errors))))
          (when (and (null more) hint (member tool '("go" "gopls")))
            (format "%s.exe 無法使用。%s。請以 TRACEFORGE_%s 指定完整路徑"
                    tool hint (upcase tool)))))))

(defun traceforge-go-workspace--validate ()
  "只允許 Go 來源檔提出檢查。"
  (unless (eq major-mode 'go-mode) (user-error "需要 Go 編輯模式"))
  (unless (and buffer-file-name (string-suffix-p ".go" buffer-file-name t))
    (user-error "需要 .go 來源檔")))

(defun traceforge-go-workspace--tools (root paths)
  "核對位於 ROOT 外的 PATHS，回傳 gopls 與 Go 工具位置。"
  (and (= (length paths) 2)
       (traceforge-workspace-tool-p root (aref paths 0) "/gopls.exe")
       (traceforge-workspace-tool-p root (aref paths 1) "/bin/go.exe")
       (append paths nil)))

(defconst traceforge-go-workspace--plan
  (make-traceforge-workspace-plan
   :label "Go" :validate #'traceforge-go-workspace--validate
   :script 'traceforge-go-workspace-script :timeout 'traceforge-go-workspace--timeout
   :variable "TRACEFORGE_GO_PATHS" :tools #'traceforge-go-workspace--tools
   :reason #'traceforge-go-workspace--reason)
  "Go 工作區檢查規格。")

(defun traceforge-go-workspace-coding (strings)
  "回傳能原樣表示 STRINGS 的系統字碼頁編碼，無法表示時回傳 nil。"
  (traceforge-workspace-coding strings))

(defun traceforge-go-workspace-cancel ()
  "取消目前文件的檢查，不送出回呼。"
  (traceforge-workspace-cancel))

(defun traceforge-go-workspace-check (callback)
  "檢查目前 Go 來源檔，用結果和失敗原因呼叫 CALLBACK。
結果依序包含模組目錄、gopls 與 Go 完整路徑。
兩者僅有一項非 nil。有效要求至多回呼一次，失效的要求不通知。"
  (traceforge-workspace-check traceforge-go-workspace--plan callback))

(provide 'traceforge-go-workspace)
;;; traceforge-go-workspace.el ends here
