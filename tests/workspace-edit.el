;;; code-mereology-leaf: lisp/sd-leaf-workspace-edit.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-workspace-edit)
(require 'eglot)

(defvar tf-we-root nil "本次工作台的暫存目錄。")
(defvar tf-we-source nil "原始分頁。")
(defvar tf-we-scope nil "交付編輯的操作。")
(defvar tf-we-trust nil "連續信任識別。")
(defvar tf-we-server nil "原始服務。")
(defvar-local tf-we-managed nil "此分頁已接管的服務。")
(defvar tf-we-status nil "背景要求回傳的狀態。")
(defvar tf-we-checks nil "每批路徑要求，最新的在前。")
(defvar tf-we-canceled nil "已取消的路徑要求。")
(defvar tf-we-sent nil "已送出的查詢，最新的在前。")
(defvar tf-we-notes nil "向服務發出的撤銷通知。")
(defvar tf-we-results nil "已交付的結果。")
(defconst tf-we-original "舊名 甲乙\n" "每份文件的磁碟原文。")
(defconst tf-we-fresh "新名" "預定套用的文字。")
(defconst tf-we-done "新名 甲乙\n" "預期改名結果。")
(defconst tf-we-draft "使用者草稿" "未送出的內容。")
(defconst tf-we-error "服務回覆錯誤" "服務的拒絕原因。")
(defconst tf-we-refused "路徑已失效" "模擬路徑檢查失敗的原因。")

(defun tf-we-path (n)
  "第 N 份文件的位置。"
  (expand-file-name (format "檔案 %d.txt" n) tf-we-root))

(defun tf-we-tab (n)
  "目前已開啟的第 N 份分頁。"
  (get-file-buffer (tf-we-path n)))

(defun tf-we-text (n)
  "讀取第 N 份已開啟分頁的全文。"
  (with-current-buffer (tf-we-tab n) (buffer-string)))

(defun tf-we-manage (buffer)
  "模擬服務接管 BUFFER，開始追蹤版本。"
  (with-current-buffer buffer
    (unless tf-we-managed
      (setq-local tf-we-managed tf-we-server eglot--docver 0
                  eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos
                  eglot-current-linepos-function #'eglot-utf-16-linepos)))
  buffer)

(defun tf-we-open (n)
  "事先開啟並接管第 N 份文件，切回來源。"
  (traceforge-workbench-open (tf-we-path n))
  (traceforge-workbench-open (tf-we-path 0))
  (tf-we-manage (tf-we-tab n)))

(defun tf-we-rpc (_server method _params &rest options)
  "用 METHOD 與 OPTIONS 建立可由測試回覆的要求。"
  (push (cons method options) tf-we-sent)
  (list (length tf-we-sent)))

(defun tf-we-paths (files callback)
  "記錄以來源分頁提出的 FILES 檢查和 CALLBACK。"
  (should (eq (current-buffer) tf-we-source))
  (car (push (cons files callback) tf-we-checks)))

(defun tf-we-startup ()
  "建立含四份文件的原生工作台。"
  (dotimes (i 4)
    (with-temp-file (tf-we-path i) (insert tf-we-original)))
  (setq tf-we-source (tf-we-manage (find-file-noselect (tf-we-path 0))))
  (traceforge-workbench-start tf-we-root tf-we-source)
  (setq tf-we-scope (traceforge-edit-targets-begin)))

(defun tf-we-clean ()
  "清理本次操作、分頁與測試目錄。"
  (ignore-errors (traceforge-workspace-edit-cancel tf-we-scope))
  (traceforge-lsp-query-cancel)
  (traceforge-edit-targets-release tf-we-scope)
  (traceforge-workbench-stop)
  (dotimes (i 4)
    (when-let* ((tab (tf-we-tab i)))
      (with-current-buffer tab (set-buffer-modified-p nil))
      (kill-buffer tab)))
  (delete-directory tf-we-root t))

(defmacro tf-we-test (&rest body)
  "以真實工作台、查詢、目標準備和整批編輯執行 BODY，控制路徑與服務回覆。"
  (declare (indent 0))
  `(let ((tf-we-root (file-name-as-directory (make-temp-file "tf-修改 " t)))
         (tf-we-trust (list t)) (tf-we-server (list t)) (tf-we-status 'ready)
         tf-we-source tf-we-scope tf-we-sent tf-we-results tf-we-checks tf-we-canceled tf-we-notes)
     (cl-letf (((symbol-function 'traceforge-trust-ui-session) (lambda () tf-we-trust))
               ((symbol-function 'traceforge-lsp-server) (lambda () (or tf-we-managed "尚未接管")))
               ((symbol-function 'traceforge-lsp-request-background) #'tf-we-manage)
               ((symbol-function 'traceforge-lsp-background-state) (lambda (_) tf-we-status))
               ((symbol-function 'traceforge-edit-paths-check) #'tf-we-paths)
               ((symbol-function 'traceforge-edit-paths-cancel)
                (lambda (request) (push request tf-we-canceled)))
               ((symbol-function 'eglot-server-capable) (lambda (_) t))
               ((symbol-function 'eglot--managed-buffers) (lambda (_) (traceforge-workbench-tabs)))
               ((symbol-function 'eglot--signal-textDocument/didChange) #'ignore)
               ((symbol-function 'eglot--TextDocumentPositionParams) (lambda () nil))
               ((symbol-function 'jsonrpc-notify)
                (lambda (_server method params) (push (cons method params) tf-we-notes)))
               ((symbol-function 'jsonrpc-running-p) (lambda (_) t))
               ((symbol-function 'jsonrpc-async-request) #'tf-we-rpc))
       (unwind-protect
           (progn (tf-we-startup) ,@body)
         (tf-we-clean)))))

(defun tf-we-dispatch (receive)
  "在來源分頁要求更名，原樣交付 RECEIVE。"
  (should (eq (current-buffer) tf-we-source))
  (traceforge-lsp-query-rename tf-we-fresh #'traceforge-lsp-server receive))

(defun tf-we-answer (counts reason)
  "記錄 COUNTS 與 REASON。"
  (push (list counts reason) tf-we-results))

(defun tf-we-start ()
  "交付本次操作，發起第一輪查詢。"
  (traceforge-workspace-edit-start tf-we-scope #'tf-we-dispatch #'tf-we-answer))

(defun tf-we-edit (&optional text)
  "取代開頭兩個中文字，TEXT 預設為測試新名稱。"
  (vector (list :range '(:start (:line 0 :character 0) :end (:line 0 :character 2))
                :newText (or text tf-we-fresh))))

(defun tf-we-document (n &optional edits version)
  "建立第 N 份文件的修改，EDITS 預設為改名，VERSION 預設為空。"
  (list :textDocument (list :uri (eglot-path-to-uri (tf-we-path n)) :version version)
        :edits (or edits (tf-we-edit))))

(defun tf-we-work (&rest documents)
  "為 DOCUMENTS 指定的文件序號建立編輯建議。"
  (list :documentChanges (vconcat (mapcar #'tf-we-document documents))))

(defun tf-we-reply (raw &optional request)
  "交付 RAW 給 REQUEST 或最末一次要求。"
  (with-temp-buffer
    (funcall (plist-get (cdr (or request (car tf-we-sent))) :success-fn) raw)))

(defun tf-we-pass (&optional job)
  "從無關緩衝區交付 JOB 或最新路徑檢查的成功結果。"
  (let ((request (or job (car tf-we-checks))))
    (with-temp-buffer (funcall (cdr request) (car request) nil))))

(defun tf-we-failed (&optional part)
  "只回報一次失敗。若有 PART，訊息須包含該文字。"
  (should (length= tf-we-results 1))
  (should-not (caar tf-we-results))
  (let ((reason (cadar tf-we-results)))
    (should (stringp reason))
    (should-not (string-empty-p reason))
    (when part (should (string-search part reason))))
  (should-error (traceforge-edit-targets-verify tf-we-scope) :type 'user-error))

(defun tf-we-counts (files edits)
  "核對文件數 FILES、修改數 EDITS 與釋放狀態。"
  (should (equal tf-we-results (list (list (cons files edits) nil))))
  (should-error (traceforge-edit-targets-verify tf-we-scope) :type 'user-error))

(ert-deftest tf-we-arguments ()
  "接手前拒絕無效函式，操作仍有效。"
  (tf-we-test
    (should-error (traceforge-workspace-edit-start tf-we-scope nil #'tf-we-answer) :type 'user-error)
    (should-error (traceforge-workspace-edit-start tf-we-scope #'tf-we-dispatch nil) :type 'user-error)
    (should (traceforge-edit-targets-verify tf-we-scope))
    (should-not tf-we-results)))

(ert-deftest tf-we-foreign ()
  "目前緩衝區不是來源時拒絕，不取走操作。"
  (tf-we-test
    (with-temp-buffer (should-error (tf-we-start) :type 'user-error))
    (should-not tf-we-sent)
    (should (traceforge-edit-targets-verify tf-we-scope))))

(ert-deftest tf-we-stale ()
  "來源游標已變，開始時直接拒絕。"
  (tf-we-test
    (forward-char)
    (should-error (tf-we-start) :type 'user-error)
    (backward-char)
    (should (traceforge-edit-targets-verify tf-we-scope))))

(ert-deftest tf-we-busy ()
  "忙碌時拒絕另一項工作，不影響原查詢。"
  (tf-we-test
    (tf-we-start)
    (should-error (tf-we-start) :type 'user-error)
    (should (length= tf-we-sent 1))
    (tf-we-reply nil)
    (tf-we-counts 0 0)))

(ert-deftest tf-we-nothing ()
  "空建議不啟動路徑檢查，先釋放再回呼。"
  (tf-we-test
    (let (next)
      (traceforge-workspace-edit-start
       tf-we-scope #'tf-we-dispatch
       (lambda (counts reason)
         (tf-we-answer counts reason)
         (with-current-buffer tf-we-source
           (setq next (traceforge-edit-targets-begin))
           (traceforge-edit-targets-release next))))
      (tf-we-reply [])
      (tf-we-counts 0 0)
      (should next)
      (should-not tf-we-checks))))

(ert-deftest tf-we-prepare-first ()
  "先前準備的目標可直接在成功回呼中交給編輯。"
  (tf-we-test
    (traceforge-edit-targets-prepare
     tf-we-scope (list (tf-we-path 1))
     (lambda (_tabs _reason) (with-current-buffer tf-we-source (tf-we-start))))
    (tf-we-pass)
    (tf-we-reply (tf-we-work 1))
    (tf-we-pass)
    (tf-we-counts 1 1)
    (should (equal (tf-we-text 1) tf-we-done))
    (should (length= tf-we-sent 1))))

(ert-deftest tf-we-one ()
  "單檔向量依來源 URI 套用，只查一次路徑。"
  (tf-we-test
    (tf-we-start)
    (tf-we-reply (tf-we-edit))
    (should (equal (tf-we-text 0) tf-we-original))
    (tf-we-pass)
    (tf-we-counts 1 1)
    (should (equal (tf-we-text 0) tf-we-done))
    (should (length= tf-we-checks 1))
    (should (length= tf-we-sent 1))))

(ert-deftest tf-we-known ()
  "已核准兩份文件只查一次，改動不落盤，可一起復原。"
  (tf-we-test
    (tf-we-open 1)
    (tf-we-start)
    (tf-we-reply (tf-we-work 1 0))
    (tf-we-pass)
    (tf-we-counts 2 2)
    (should (length= tf-we-checks 1))
    (should (length= tf-we-sent 1))
    (should (eq tf-we-source (window-buffer)))
    (dolist (i '(0 1))
      (should (equal (tf-we-text i) tf-we-done))
      (should (buffer-modified-p (tf-we-tab i)))
      (with-temp-buffer
        (insert-file-contents (tf-we-path i))
        (should (equal (buffer-string) tf-we-original))))
    (should (traceforge-edit-batch-replay 'undo))
    (should (equal (tf-we-text 0) tf-we-original))
    (should (equal (tf-we-text 1) tf-we-original))))

(ert-deftest tf-we-irrelevant ()
  "無關分頁無法建立快照或在等待時變更，不阻擋修改。"
  (tf-we-test
    (with-current-buffer (tf-we-open 1) (setq eglot--docver -1))
    (tf-we-open 2)
    (tf-we-start)
    (with-current-buffer (tf-we-tab 2) (insert tf-we-draft))
    (tf-we-reply (tf-we-work 0))
    (tf-we-pass)
    (tf-we-counts 1 1)
    (should (length= tf-we-sent 1))))

(ert-deftest tf-we-unmanaged-source ()
  "來源無法建立快照時立即失敗，撤銷該輪查詢。"
  (tf-we-test
    (setq eglot--docver -1)
    (tf-we-start)
    (tf-we-failed (file-name-nondirectory (tf-we-path 0)))
    (should-not (traceforge-lsp-query-active-p))))

(ert-deftest tf-we-sync ()
  "同步文件時遞增的版本在送出後才記錄。"
  (tf-we-test
    (cl-letf (((symbol-function 'eglot--signal-textDocument/didChange)
               (lambda () (cl-incf eglot--docver))))
      (tf-we-start))
    (tf-we-reply (list :documentChanges (vector (tf-we-document 0 nil 1))))
    (tf-we-pass)
    (tf-we-counts 1 1)))

(defun tf-we-round-two ()
  "第一輪要求兩份，第二份尚未開啟。"
  (tf-we-start)
  (tf-we-reply (tf-we-work 0 1))
  (should-not (tf-we-tab 1))
  (tf-we-pass)
  (should (tf-we-tab 1))
  (should (length= tf-we-sent 2))
  (should-not tf-we-results))

(ert-deftest tf-we-two ()
  "第一輪僅辨認目標，重新送出後再檢查兩份路徑，只採用第二輪。"
  (tf-we-test
    (tf-we-start)
    (tf-we-reply (list :documentChanges
                       (vector (tf-we-document 0 (tf-we-edit "丟棄") 77)
                               (tf-we-document 1))))
    (tf-we-pass)
    (should (length= tf-we-sent 2))
    (tf-we-reply (tf-we-work 1 0))
    (should (equal (tf-we-text 0) tf-we-original))
    (should (length= tf-we-checks 2))
    (should (equal (caar tf-we-checks) (mapcar #'tf-we-path '(1 0))))
    (tf-we-pass)
    (tf-we-counts 2 2)
    (should (equal (tf-we-text 0) tf-we-done))
    (should (equal (tf-we-text 1) tf-we-done))
    (should (eq tf-we-source (window-buffer)))))

(ert-deftest tf-we-draft ()
  "未接管且有草稿的目標在第二輪使用目前文字。"
  (tf-we-test
    (traceforge-workbench-open (tf-we-path 1))
    (goto-char (point-max))
    (insert tf-we-draft)
    (traceforge-workbench-open (tf-we-path 0))
    (tf-we-start)
    (tf-we-reply (tf-we-work 1))
    (tf-we-pass)
    (should (length= tf-we-sent 2))
    (tf-we-reply (tf-we-work 1))
    (tf-we-pass)
    (tf-we-counts 1 1)
    (should (equal (tf-we-text 1) (concat tf-we-done tf-we-draft)))))

(ert-deftest tf-we-fewer ()
  "第二輪可只改來源，不保留未使用的暫開分頁。"
  (tf-we-test
    (tf-we-round-two)
    (tf-we-reply (tf-we-work 0))
    (should (equal (caar tf-we-checks) (list (tf-we-path 0))))
    (tf-we-pass)
    (tf-we-counts 1 1)
    (should-not (tf-we-tab 1))))

(ert-deftest tf-we-empty-second ()
  "第二輪沒有修改時不再檢查路徑。"
  (tf-we-test
    (tf-we-round-two)
    (tf-we-reply nil)
    (tf-we-counts 0 0)
    (should (length= tf-we-checks 1))
    (should-not (tf-we-tab 1))))

(ert-deftest tf-we-extra ()
  "第二輪即使只是多出已接管的分頁也拒絕。"
  (tf-we-test
    (tf-we-open 2)
    (tf-we-round-two)
    (tf-we-reply (tf-we-work 1 2))
    (tf-we-failed (file-name-nondirectory (tf-we-path 2)))
    (should (length= tf-we-checks 1))
    (should-not (tf-we-tab 1))
    (should (equal (tf-we-text 2) tf-we-original))))

(ert-deftest tf-we-version ()
  "兩輪之間第一輪目標的版本改變，文字序號不變也要拒絕。"
  (tf-we-test
    (tf-we-open 2)
    (tf-we-start)
    (tf-we-reply (tf-we-work 1 2))
    (with-current-buffer (tf-we-tab 2) (cl-incf eglot--docver))
    (tf-we-pass)
    (tf-we-failed (file-name-nondirectory (tf-we-path 2)))
    (should (length= tf-we-sent 1))
    (should-not (tf-we-tab 1))))

(ert-deftest tf-we-reopened ()
  "第一輪目標被關閉重開，不可用新分頁代替。"
  (tf-we-test
    (tf-we-open 1)
    (tf-we-start)
    (tf-we-reply (tf-we-work 0 1))
    (traceforge-workbench-close (tf-we-tab 1))
    (tf-we-pass)
    (tf-we-failed (file-name-nondirectory (tf-we-path 1)))
    (should-not (tf-we-tab 1))
    (should (equal (tf-we-text 0) tf-we-original))))

(ert-deftest tf-we-path-race ()
  "最後一次路徑檢查期間變動的目標保留草稿，來源不改。"
  (tf-we-test
    (tf-we-round-two)
    (tf-we-reply (tf-we-work 0 1))
    (with-current-buffer (tf-we-tab 1) (goto-char (point-max)) (insert tf-we-draft))
    (tf-we-pass)
    (tf-we-failed (file-name-nondirectory (tf-we-path 1)))
    (should (equal (tf-we-text 0) tf-we-original))
    (should (equal (tf-we-text 1) (concat tf-we-original tf-we-draft)))))

(ert-deftest tf-we-path-reject ()
  "第二輪路徑失敗時不修改，忽略遲到的成功回報。"
  (tf-we-test
    (tf-we-round-two)
    (tf-we-reply (tf-we-work 0 1))
    (funcall (cdar tf-we-checks) nil tf-we-refused)
    (tf-we-pass)
    (tf-we-failed tf-we-refused)
    (should-not (tf-we-tab 1))
    (should (equal (tf-we-text 0) tf-we-original))))

(ert-deftest tf-we-stale-second ()
  "第二輪漏掉目標快照，不能沿用第一輪資料。"
  (tf-we-test
    (tf-we-open 2)
    (tf-we-start)
    (tf-we-reply (tf-we-work 1 2))
    (cl-letf (((symbol-function 'eglot--signal-textDocument/didChange)
               (lambda () (when (eq (current-buffer) (tf-we-tab 2)) (setq eglot--docver -1)))))
      (tf-we-pass))
    (tf-we-reply (tf-we-work 2))
    (when (length= tf-we-checks 2) (tf-we-pass))
    (tf-we-failed (file-name-nondirectory (tf-we-path 2)))
    (should (equal (tf-we-text 2) tf-we-original))))

(ert-deftest tf-we-unsupported ()
  "第一輪混入檔案改名，整批拒絕，不要求路徑也不開檔。"
  (tf-we-test
    (tf-we-start)
    (tf-we-reply (list :documentChanges
                       (vector (tf-we-document 1) '(:kind "rename"))))
    (tf-we-failed "文字")
    (should-not tf-we-checks)
    (should-not (tf-we-tab 1))))

(ert-deftest tf-we-apply-fails ()
  "整批編輯遇到唯讀來源時回報錯誤並清理無修改的分頁。"
  (tf-we-test
    (tf-we-round-two)
    (tf-we-reply (tf-we-work 1 0))
    (setq buffer-read-only t)
    (tf-we-pass)
    (tf-we-failed "唯讀")
    (should-not (tf-we-tab 1))
    (should (equal (tf-we-text 0) tf-we-original))))

(ert-deftest tf-we-applying ()
  "已進入同步套用時拒絕取消，仍須正常交付。"
  (tf-we-test
    (tf-we-start)
    (tf-we-reply (tf-we-work 0))
    (let ((apply-batch (symbol-function 'traceforge-edit-batch-apply)) canceled)
      (cl-letf (((symbol-function 'traceforge-edit-batch-apply)
                 (lambda (docs)
                   (setq canceled (traceforge-workspace-edit-cancel tf-we-scope))
                   (funcall apply-batch docs))))
        (tf-we-pass))
      (tf-we-counts 1 1)
      (should-not canceled))))

(ert-deftest tf-we-sync-refusal ()
  "送出前同步拒絕時只回報一次原始原因。"
  (tf-we-test
    (cl-letf (((symbol-function 'eglot-server-capable) (lambda (_) nil)))
      (tf-we-start))
    (tf-we-failed "不支援")
    (should-not tf-we-sent)))

(ert-deftest tf-we-silent ()
  "未送出且未收到回覆，立即結束。"
  (tf-we-test
    (traceforge-workspace-edit-start tf-we-scope #'ignore #'tf-we-answer)
    (tf-we-failed)))

(ert-deftest tf-we-no-watch ()
  "送出後無法登記觀察時立即結束，不取消別人的查詢。"
  (tf-we-test
    (traceforge-workspace-edit-start
     tf-we-scope (lambda (_receive) (tf-we-dispatch #'ignore)) #'tf-we-answer)
    (tf-we-failed)
    (should (traceforge-lsp-query-active-p))))

(ert-deftest tf-we-dispatch-error ()
  "送出函式報錯，仍釋放並回報。"
  (tf-we-test
    (traceforge-workspace-edit-start
     tf-we-scope (lambda (_) (error "%s" tf-we-error)) #'tf-we-answer)
    (tf-we-failed tf-we-error)))

(ert-deftest tf-we-service-error ()
  "伺服器錯誤物件轉為可讀原因。"
  (tf-we-test
    (tf-we-start)
    (funcall (plist-get (cdar tf-we-sent) :error-fn) (list :code 0 :message tf-we-error))
    (tf-we-failed tf-we-error)))

(ert-deftest tf-we-replaced ()
  "快速文件取代編輯查詢，編輯立即結束而快速文件仍可交付。"
  (tf-we-test
    (tf-we-start)
    (let (doc)
      (should (traceforge-lsp-query-request
               'hover #'traceforge-lsp-server
               (lambda (raw _coding _reason) (setq doc raw))))
      (sleep-for 0.05)
      (tf-we-failed)
      (should (traceforge-lsp-query-active-p))
      (tf-we-reply "文件")
      (should (equal doc "文件")))))

(defun tf-we-pause (stage)
  "讓編輯工作停在 STAGE 指定的等候點。"
  (pcase stage
    ('first (tf-we-start))
    ('paths (tf-we-start) (tf-we-reply (tf-we-work 1)))
    ('waiting
     (setq tf-we-status 'checking)
     (tf-we-pause 'paths)
     (tf-we-pass))
    ('second (tf-we-round-two))
    ('final (tf-we-round-two) (tf-we-reply (tf-we-work 1 0))))
  (should-not tf-we-results))

(defun tf-we-late ()
  "傳回已過期的回覆及通知。"
  (setq tf-we-status 'ready)
  (run-hooks 'traceforge-lsp-state-hook)
  (when tf-we-checks (tf-we-pass))
  (tf-we-reply (tf-we-work 0))
  (sleep-for 0.05))

(defun tf-we-cancel (stage)
  "驗證 STAGE 下明確取消的通知和清理範圍。"
  (tf-we-pause stage)
  (should-not (traceforge-workspace-edit-cancel 'other))
  (should (eq t (traceforge-workspace-edit-cancel tf-we-scope)))
  (should-not (traceforge-workspace-edit-cancel tf-we-scope))
  (should-not (traceforge-lsp-query-active-p))
  (should (equal tf-we-canceled (and (memq stage '(paths final)) (list (car tf-we-checks)))))
  (should (= (length tf-we-notes) (if (memq stage '(first second)) 1 0)))
  (tf-we-late)
  (should-not tf-we-results)
  (should-not (tf-we-tab 1))
  (should (equal (tf-we-text 0) tf-we-original))
  (should (setq tf-we-scope (traceforge-edit-targets-begin))))

(defun tf-we-invalidate (stage stop)
  "在 STAGE 等候期間，依 STOP 停用工作台或撤銷信任。"
  (tf-we-pause stage)
  (if stop (traceforge-workbench-stop)
    (setq tf-we-trust nil)
    (run-hooks 'traceforge-trust-ui-session-hook))
  (tf-we-late)
  (tf-we-failed)
  (should-not (tf-we-tab 1))
  (should-not (traceforge-lsp-query-active-p))
  (should (equal (tf-we-text 0) tf-we-original)))

(defmacro tf-we-stage (stage)
  "分別驗證 STAGE 等候期間的取消、停用與撤銷信任。"
  `(progn
     (ert-deftest ,(intern (format "tf-we-cancel-%s" stage)) ()
       (tf-we-test (tf-we-cancel ',stage)))
     (ert-deftest ,(intern (format "tf-we-stop-%s" stage)) ()
       (tf-we-test (tf-we-invalidate ',stage t)))
     (ert-deftest ,(intern (format "tf-we-trust-%s" stage)) ()
       (tf-we-test (tf-we-invalidate ',stage nil)))))

(tf-we-stage first)
(tf-we-stage paths)
(tf-we-stage waiting)
(tf-we-stage second)
(tf-we-stage final)

(ert-deftest tf-we-point ()
  "最後路徑檢查時移動游標，命令結束就失敗。"
  (tf-we-test
    (tf-we-pause 'final)
    (forward-char)
    (run-hooks 'post-command-hook)
    (tf-we-failed)
    (should (equal tf-we-canceled (list (car tf-we-checks))))
    (tf-we-late)
    (tf-we-failed)
    (should (equal (tf-we-text 0) tf-we-original))))

(ert-deftest tf-we-second-lost ()
  "第二輪查詢被取消時清理已暫開而未使用的分頁。"
  (tf-we-test
    (tf-we-round-two)
    (traceforge-lsp-query-cancel)
    (sleep-for 0.05)
    (tf-we-failed)
    (should-not (tf-we-tab 1))))

(ert-deftest tf-we-sync-path-error ()
  "最後路徑檢查同步回報忙碌，立即清理且不重複回報。"
  (tf-we-test
    (tf-we-round-two)
    (cl-letf (((symbol-function 'traceforge-edit-paths-check)
               (lambda (_files cb) (funcall cb nil tf-we-refused) nil)))
      (tf-we-reply (tf-we-work 1)))
    (tf-we-failed tf-we-refused)
    (should-not (tf-we-tab 1))))

(ert-deftest tf-we-origin-only ()
  "第二輪路徑檢查完成前若來源已異動，不可套用。"
  (tf-we-test
    (tf-we-round-two)
    (tf-we-reply (tf-we-work 1))
    (insert tf-we-draft)
    (tf-we-pass)
    (tf-we-failed)
    (should-not (tf-we-tab 1))
    (should (string-search tf-we-draft (tf-we-text 0)))))

(ert-deftest tf-we-foreign-service ()
  "重查後服務不符，最後檢查結束時拒絕。"
  (tf-we-test
    (tf-we-pause 'final)
    (setq tf-we-status "已切換工作區")
    (tf-we-pass)
    (tf-we-failed (file-name-nondirectory (tf-we-path 1)))
    (should-not (tf-we-tab 1))
    (should (equal (tf-we-text 0) tf-we-original))))

(ert-deftest tf-we-first-path-error ()
  "第一輪準備失敗，不得重查。"
  (tf-we-test
    (tf-we-pause 'paths)
    (funcall (cdar tf-we-checks) nil tf-we-refused)
    (tf-we-failed tf-we-refused)
    (should (length= tf-we-sent 1))
    (should-not (tf-we-tab 1))))

(ert-deftest tf-we-unchanged ()
  "服務結束前後不同輪的遲到回報都無效。"
  (tf-we-test
    (tf-we-round-two)
    (tf-we-reply (tf-we-work 0) (cadr tf-we-sent))
    (should-not tf-we-results)
    (tf-we-reply (tf-we-work 1))
    (tf-we-pass)
    (tf-we-late)
    (tf-we-counts 1 1)
    (should (equal (tf-we-text 0) tf-we-original))
    (should (equal (tf-we-text 1) tf-we-done))))

(defun tf-we-run ()
  "在原生視窗驗證語言服務編輯。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil create-lockfiles nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 150 42)
  (let ((stats (ert-run-tests-batch "^tf-we-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-we-run 95)
