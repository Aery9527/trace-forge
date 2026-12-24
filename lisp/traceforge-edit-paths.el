;;; traceforge-edit-paths.el --- 檢查整批編輯的路徑 -*- lexical-binding: t; -*-
(require 'cl-lib)
(eval-and-compile
  (unless (featurep 'traceforge-workspace)
    (let ((file (or (bound-and-true-p byte-compile-current-file) load-file-name)))
      (load (expand-file-name "traceforge-workspace.el" (file-name-directory file)) nil t t))))

(defvar traceforge-edit-paths-script nil "檢查編輯目標的 PowerShell 腳本完整路徑。")
(defvar traceforge-edit-paths--timeout 10 "單次查詢的逾時秒數。")

(defconst traceforge-edit-paths--max-files 32 "整批核對的文件數上限。")

(defun traceforge-edit-paths--targets (files)
  "核對 FILES 的規模與型別，保留路徑快照，不存取檔案系統。"
  (unless (and (proper-list-p files) (seq-every-p #'stringp files))
    (user-error "編輯目標必須是路徑串列"))
  (unless files (user-error "請至少提供一個編輯目標"))
  (when (> (length files) traceforge-edit-paths--max-files)
    (user-error "共有 %d 份目標文件，超過 %d 份上限" (length files) traceforge-edit-paths--max-files))
  (let (paths)
    (dolist (file files (nreverse paths))
      (let ((name (subst-char-in-string ?\\ ?/ (substring-no-properties file))))
        (when (member-ignore-case name paths) (user-error "編輯目標重複 %s" name))
        (push name paths)))))

(defun traceforge-edit-paths--payload (paths)
  "將 PATHS 編成一份有長度限制的環境變數值。"
  (let* ((json (json-serialize (vconcat paths)))
         (payload (base64-encode-string (encode-coding-string json 'utf-8-unix) t)))
    (when (> (length payload) 30000) (user-error "編輯目標超出長度上限"))
    payload))

(cl-defstruct traceforge-path-request
  "整批檢查的等候狀態。"
  callback                               ; 尚待通知的回呼，結束時清空。
  job                                    ; 共用工作區核發的原要求。
  timer)                                 ; 共用要求失效時的通知期限。

(defun traceforge-edit-paths--complete (request paths reason)
  "只交付一次 REQUEST 的 PATHS 或 REASON，在回呼前清除待辦。"
  (when-let* ((callback (traceforge-path-request-callback request)))
    (setf (traceforge-path-request-callback request) nil)
    (when-let* ((timer (traceforge-path-request-timer request))) (cancel-timer timer))
    (funcall callback paths reason)))

(defconst traceforge-edit-paths--format "編輯路徑檢查回報格式錯誤" "拒絕不合規回報的提示。")

(defconst traceforge-edit-paths--errors
  '(("path" . "請指定專案內的本機完整路徑")
    ("drive" . "請使用本機固定磁碟")
    ("link" . "路徑含接合點或連結")
    ("short" . "請使用完整長檔名")
    ("offline" . "請先將檔案下載至本機")
    ("missing" . "檔案或目錄不存在")
    ("hardlink" . "檔案具有多個硬連結")
    ("query" . "無法核對硬連結數")
    ("type" . "請指定一般檔案"))
  "可交付的路徑拒絕原因。")

(defun traceforge-edit-paths--reason (code)
  "將 CODE 轉為可辨認的拒絕原因，未知時回傳 nil。"
  (cdr (assoc code traceforge-edit-paths--errors)))

(defun traceforge-edit-paths--issues (paths root fields)
  "核對 FIELDS 內每個序號與原因，連同 ROOT 交回以核對深度。"
  (unless (and (= (length fields) 1) (vectorp (aref fields 0)))
    (user-error "%s" traceforge-edit-paths--format))
  (let (seen messages)
    (seq-doseq (item (aref fields 0))
      (unless (and (vectorp item) (= (length item) 2)
                   (natnump (aref item 0)) (< (aref item 0) (length paths))
                   (not (memq (aref item 0) seen)) (traceforge-edit-paths--reason (aref item 1)))
        (user-error "%s" traceforge-edit-paths--format))
      (push (aref item 0) seen)
      (push (format "%s　%s" (nth (car seen) paths) (traceforge-edit-paths--reason (aref item 1)))
            messages))
    (cons root (and messages (string-join (nreverse messages) "\n")))))

(defun traceforge-edit-paths--plan (paths)
  "提供核對整批路徑的共用工作區規格。"
  (make-traceforge-workspace-plan
   :label "編輯" :validate #'ignore :script 'traceforge-edit-paths-script
   :timeout 'traceforge-edit-paths--timeout :variable "TRACEFORGE_EDIT_PATHS"
   :tools (lambda (root fields) (traceforge-edit-paths--issues paths root fields))
   :reason #'traceforge-edit-paths--reason))

(defun traceforge-edit-paths--expire (request)
  "在工作區已靜默捨棄 REQUEST 時仍交付失效通知。"
  (when (traceforge-path-request-callback request)
    (traceforge-workspace-cancel-request (traceforge-path-request-job request))
    (traceforge-edit-paths--complete request nil "編輯路徑檢查已失效，請重試")))

(defun traceforge-edit-paths--deliver (request paths result)
  "依 RESULT 核對 REQUEST 的專案根與問題，只有全部合格才交付 PATHS。"
  (let ((problem (if (equal (car result) (cadr result)) (cddr result) traceforge-edit-paths--format)))
    (traceforge-edit-paths--complete request (unless problem paths) problem)))

(defun traceforge-edit-paths--start (request files)
  "啟動 REQUEST 的 FILES 檢查。啟動時的同步通知須等環境還原後再轉交。"
  (let* ((paths (traceforge-edit-paths--targets files))
         (payload (traceforge-edit-paths--payload paths))
         (process-environment (copy-sequence process-environment))
         (starting t) failure)
    (setenv "TRACEFORGE_EDIT_TARGETS" payload)
    (setf (traceforge-path-request-job request)
          (traceforge-workspace-try-check
           (traceforge-edit-paths--plan paths)
           (lambda (result reason)
             (cond (starting (setq failure reason))
                   (reason (traceforge-edit-paths--complete request nil reason))
                   (t (traceforge-edit-paths--deliver request paths result))))))
    (setq starting nil)
    (unless failure
      (setf (traceforge-path-request-timer request)
            (run-at-time (1+ traceforge-edit-paths--timeout) nil
                         #'traceforge-edit-paths--expire request)))
    failure))

(defun traceforge-edit-paths-check (files callback)
  "核對 FILES 內的絕對路徑，回傳已啟動的要求，否則回傳 nil。
CALLBACK 接收合格路徑串列和失敗原因，僅一項非空。"
  (unless (functionp callback) (user-error "請提供接收路徑檢查結果的函式"))
  (let* ((request (make-traceforge-path-request :callback callback))
         (failure (condition-case err
                      (traceforge-edit-paths--start request files)
                    (error (error-message-string err)))))
    (if failure (progn (traceforge-edit-paths--complete request nil failure) nil)
      request)))

(defun traceforge-edit-paths-cancel (request)
  "只取消仍待回報的 REQUEST 並回傳 t，無待辦時回傳 nil。"
  (when (and (traceforge-path-request-p request) (traceforge-path-request-callback request))
    (setf (traceforge-path-request-callback request) nil)
    (cancel-timer (traceforge-path-request-timer request))
    (traceforge-workspace-cancel-request (traceforge-path-request-job request))
    t))

(provide 'traceforge-edit-paths)
;;; traceforge-edit-paths.el ends here
