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

(defconst tf-we-cross-file "尚不支援修改其他文件" "拒絕跨檔的提示。")
(defconst tf-we-no-changes "沒有可套用的文字修改" "空建議提示。")

(defmacro tf-we-local (&rest body)
  "在目前分頁執行 BODY，記錄是否嘗試開檔、查詢或檢查路徑。"
  (declare (indent 0))
  `(tf-we-test
     (let (opened)
       (cl-letf (((symbol-function 'traceforge-workbench-open-background)
                  (lambda (path) (push path opened) (error "不應開啟背景文件"))))
         ,@body)
       (should-not opened)
       (should-not tf-we-sent)
       (should-not tf-we-checks))))

(defun tf-we-suggestion (raw)
  "使用原分頁當下的快照和編碼，保留 RAW 交付來源修改入口。"
  (make-traceforge-source-edit :snapshot (traceforge-edit-response-snapshot tf-we-source)
                               :coding eglot-move-to-linepos-function :raw raw))

(defun tf-we-apply (suggestion)
  "交付 SUGGESTION，將回呼結果記入測試紀錄。"
  (traceforge-workspace-edit-source tf-we-scope suggestion #'tf-we-answer))

(defun tf-we-unchanged (suggestion &optional part)
  "拒絕 SUGGESTION，保留原文，失敗訊息須包含指定的 PART。"
  (tf-we-apply suggestion)
  (tf-we-failed part)
  (should (equal (tf-we-text 0) tf-we-original))
  (should-not (buffer-modified-p tf-we-source)))

(defun tf-we-reversible (raw)
  "使用 RAW 修改原分頁，確認原生復原及重做均不修改磁碟。"
  (tf-we-apply (tf-we-suggestion raw))
  (tf-we-counts 1 1)
  (should (eq (current-buffer) tf-we-source))
  (should (equal (tf-we-text 0) tf-we-done))
  (let ((last-command nil) (this-command nil) (pending-undo-list nil))
    (undo-boundary)
    (undo-only 1)
    (should (equal (tf-we-text 0) tf-we-original))
    (undo-boundary)
    (undo-redo 1)
    (should (equal (tf-we-text 0) tf-we-done)))
  (should (buffer-modified-p tf-we-source))
  (with-temp-buffer
    (insert-file-contents (tf-we-path 0))
    (should (equal (buffer-string) tf-we-original))))

(ert-deftest tf-we-local-changes ()
  "接受以 URI 為鍵的修改。"
  (tf-we-local
    (let ((key (intern (concat ":" (eglot-path-to-uri buffer-file-name)))))
      (tf-we-reversible (list :changes (list key (tf-we-edit)))))))

(ert-deftest tf-we-local-documents ()
  "接受附來源版本的文件修改。"
  (tf-we-local
    (tf-we-reversible (list :documentChanges (vector (tf-we-document 0 nil 0))))))

(ert-deftest tf-we-local-vector ()
  "原始文字修改向量預設為來源。"
  (tf-we-local
    (tf-we-reversible (tf-we-edit))))

(ert-deftest tf-we-local-empty-peer ()
  "其他文件的空向量不增加修改目標。"
  (tf-we-local
    (tf-we-reversible (list :documentChanges (vector (tf-we-document 1 []) (tf-we-document 0))))))

(ert-deftest tf-we-local-foreign ()
  "目前緩衝區不同時不接手。"
  (tf-we-local
    (let ((suggestion (tf-we-suggestion (tf-we-edit))))
      (with-temp-buffer (should-error (tf-we-apply suggestion) :type 'user-error)))
    (should (traceforge-edit-targets-verify tf-we-scope))
    (should-not tf-we-results)))

(ert-deftest tf-we-local-arguments ()
  "拒絕無效建議、快照、欄位換算與接收者，原操作仍有效。"
  (tf-we-local
    (let ((item (tf-we-suggestion (tf-we-edit))))
      (should-error (tf-we-apply nil) :type 'user-error)
      (should-error (traceforge-workspace-edit-source tf-we-scope item nil) :type 'user-error)
      (setf (traceforge-source-edit-coding item) nil)
      (should-error (tf-we-apply item) :type 'user-error)
      (setf (traceforge-source-edit-coding item) eglot-move-to-linepos-function
            (traceforge-source-edit-snapshot item) nil)
      (should-error (tf-we-apply item) :type 'user-error))
    (should (traceforge-edit-targets-verify tf-we-scope))
    (should-not tf-we-results)))

(ert-deftest tf-we-local-stale ()
  "送交前來源文字已變，不接手也不修改草稿。"
  (tf-we-local
    (let ((item (tf-we-suggestion (tf-we-edit))))
      (insert tf-we-draft)
      (should-error (tf-we-apply item) :type 'user-error)
      (should (equal (buffer-string) (concat tf-we-draft tf-we-original)))
      (should-not tf-we-results))))

(ert-deftest tf-we-local-tick ()
  "快照的文字序號不同，拒絕修改。"
  (tf-we-local
    (let ((item (tf-we-suggestion (tf-we-edit))))
      (setf (traceforge-edit-snapshot-tick (traceforge-source-edit-snapshot item)) -1)
      (tf-we-unchanged item "快照"))))

(ert-deftest tf-we-local-version ()
  "快照的文件版本不同，拒絕修改。"
  (tf-we-local
    (let ((item (tf-we-suggestion (tf-we-edit))))
      (setf (traceforge-edit-snapshot-version (traceforge-source-edit-snapshot item)) 1)
      (tf-we-unchanged item "快照"))))

(ert-deftest tf-we-local-buffer ()
  "檔名與版本相同但快照來自另一分頁，拒絕修改。"
  (tf-we-local
    (let ((item (tf-we-suggestion (tf-we-edit))))
      (setf (traceforge-edit-snapshot-buffer (traceforge-source-edit-snapshot item)) (tf-we-open 1))
      (tf-we-unchanged item "快照"))))

(ert-deftest tf-we-local-reply-version ()
  "回覆版本與原始快照不符。"
  (tf-we-local
    (tf-we-unchanged
     (tf-we-suggestion (list :documentChanges (vector (tf-we-document 0 nil 1)))) "版本")))

(ert-deftest tf-we-local-coding ()
  "服務換過欄位編碼，不能套用原回覆。"
  (tf-we-local
    (let ((item (tf-we-suggestion (tf-we-edit))))
      (setq eglot-move-to-linepos-function #'eglot-move-to-utf-8-linepos)
      (tf-we-unchanged item "欄位編碼"))))

(ert-deftest tf-we-local-other ()
  "只有其他文件的修改也不能接受。"
  (tf-we-local
    (tf-we-unchanged (tf-we-suggestion (tf-we-work 1)) tf-we-cross-file)
    (should-not (tf-we-tab 1))))

(ert-deftest tf-we-local-mixed ()
  "含來源與其他文件時不取其中一部份。"
  (tf-we-local
    (tf-we-unchanged (tf-we-suggestion (tf-we-work 0 1)) tf-we-cross-file)
    (should-not (tf-we-tab 1))))

(ert-deftest tf-we-local-open ()
  "其他文件即使已由同一服務接管也不能改。"
  (tf-we-local
    (tf-we-open 1)
    (tf-we-unchanged (tf-we-suggestion (tf-we-work 1 0)) tf-we-cross-file)
    (should (equal (tf-we-text 1) tf-we-original))))

(ert-deftest tf-we-local-empty ()
  "空回覆必須說明沒有文字修改。"
  (tf-we-local
    (tf-we-unchanged (tf-we-suggestion []) tf-we-no-changes)))

(ert-deftest tf-we-local-duplicate ()
  "重複指定來源時整批拒絕。"
  (tf-we-local
    (tf-we-unchanged (tf-we-suggestion (tf-we-work 0 0)) "重複")))

(ert-deftest tf-we-local-create ()
  "混入建立檔案的操作，先拒絕格式，再決定能否套用。"
  (tf-we-local
    (let ((entries (vector (tf-we-document 0) (tf-we-document 1) '(:kind "create"))))
      (tf-we-unchanged (tf-we-suggestion (list :documentChanges entries)) "只支援文字修改"))))

(ert-deftest tf-we-local-delete ()
  "混入刪除檔案的操作，先拒絕格式，再決定能否套用。"
  (tf-we-local
    (let ((entries (vector (tf-we-document 0) (tf-we-document 1) '(:kind "delete"))))
      (tf-we-unchanged (tf-we-suggestion (list :documentChanges entries)) "只支援文字修改"))))

(ert-deftest tf-we-local-rename ()
  "混入改名檔案的操作，先拒絕格式，再決定能否套用。"
  (tf-we-local
    (let ((entries (vector (tf-we-document 0) (tf-we-document 1) '(:kind "rename"))))
      (tf-we-unchanged (tf-we-suggestion (list :documentChanges entries)) "只支援文字修改"))))

(ert-deftest tf-we-local-readonly ()
  "唯讀來源不接受修改。"
  (tf-we-local
    (setq buffer-read-only t)
    (tf-we-unchanged (tf-we-suggestion (tf-we-edit)) "唯讀")))

(ert-deftest tf-we-local-rollback ()
  "寫入後中斷時撤銷本批已改的文字。"
  (tf-we-local
    (let ((write (symbol-function 'traceforge-edit-batch--write)) written)
      (cl-letf (((symbol-function 'traceforge-edit-batch--write)
                 (lambda (part)
                   (funcall write part)
                   (setq written (buffer-string))
                   (error "%s" tf-we-error))))
        (tf-we-unchanged (tf-we-suggestion (tf-we-edit)) tf-we-error))
      (should (equal written tf-we-done)))))

(ert-deftest tf-we-local-callback ()
  "先釋放操作，再交付一次結果。"
  (tf-we-local
    (let (next)
      (traceforge-workspace-edit-source
       tf-we-scope (tf-we-suggestion (tf-we-edit))
       (lambda (counts reason)
         (tf-we-answer counts reason)
         (setq next (traceforge-edit-targets-begin))
         (traceforge-edit-targets-release next)))
      (tf-we-counts 1 1)
      (should next))))

(ert-deftest tf-we-local-callback-error ()
  "接收者出錯不重複通知，保留已完成的修改。"
  (tf-we-local
    (traceforge-workspace-edit-source
     tf-we-scope (tf-we-suggestion (tf-we-edit))
     (lambda (counts reason)
       (tf-we-answer counts reason)
       (error "%s" tf-we-error)))
    (tf-we-counts 1 1)
    (should (equal (tf-we-text 0) tf-we-done))))

(ert-deftest tf-we-local-busy ()
  "同步套用中拒絕取消和重入。"
  (tf-we-local
    (let ((apply-batch (symbol-function 'traceforge-edit-batch-apply))
          (item (tf-we-suggestion (tf-we-edit))) checked)
      (cl-letf (((symbol-function 'traceforge-edit-batch-apply)
                 (lambda (docs)
                   (should-not (traceforge-workspace-edit-cancel tf-we-scope))
                   (should-error (tf-we-apply item) :type 'user-error)
                   (should-error (tf-we-start) :type 'user-error)
                   (setq checked t)
                   (funcall apply-batch docs))))
        (tf-we-apply item))
      (should checked)
      (tf-we-counts 1 1))))

(defun tf-we-choice (raw &rest tabs)
  "為已選定的 RAW 建議附上 TABS 的查詢時快照。"
  (let ((item (tf-we-suggestion raw)))
    (setf (traceforge-source-edit-peers item)
          (vconcat (mapcar #'traceforge-edit-response-snapshot tabs)))
    item))

(ert-deftest tf-we-choice-snapshots ()
  "來源排首位，排除其他服務與尚未就緒的分頁。"
  (tf-we-test
    (tf-we-open 1)
    (with-current-buffer (tf-we-open 2) (setq tf-we-managed (list t)))
    (with-current-buffer (tf-we-open 3) (setq eglot--docver -1))
    (should (equal (traceforge-workspace-edit-snapshots tf-we-scope)
                   (mapcar #'traceforge-edit-response-snapshot (list tf-we-source (tf-we-tab 1)))))))

(ert-deftest tf-we-choice-stale-scope ()
  "來源已失效，不能再用本次操作取得快照。"
  (tf-we-test
    (forward-char)
    (should-error (traceforge-workspace-edit-snapshots tf-we-scope) :type 'user-error)))

(ert-deftest tf-we-choice-arguments ()
  "快照容器、元素或核對函式無效時拒絕接手。"
  (tf-we-local
    (let ((item (tf-we-choice (tf-we-edit))))
      (dolist (peers '((nil) [nil]))
        (setf (traceforge-source-edit-peers item) peers)
        (should-error (tf-we-apply item) :type 'user-error))
      (setf (traceforge-source-edit-peers item) [] (traceforge-source-edit-guard item) 1)
      (should-error (tf-we-apply item) :type 'user-error))
    (should (traceforge-edit-targets-verify tf-we-scope))
    (should-not tf-we-results)))

(ert-deftest tf-we-choice-missing ()
  "未取得其他目標的快照時指出檔名及處理方式，不開檔或送查詢。"
  (tf-we-local
    (tf-we-unchanged (tf-we-choice (tf-we-work 0 1))
                     (concat (tf-we-path 1) " 尚未開啟或尚未由語言服務接管，請開啟並等候就緒後，重新取得快速修正"))
    (should-not (tf-we-tab 1))))

(ert-deftest tf-we-choice-ambiguous ()
  "同一份目標有兩份快照，整批拒絕。"
  (tf-we-local
    (let ((tab (tf-we-open 1)))
      (tf-we-unchanged (tf-we-choice (tf-we-work 0 1) tab tab) (tf-we-path 1)))))

(ert-deftest tf-we-choice-local ()
  "只有來源時立即套用，回呼時已知改動的檔名。"
  (tf-we-local
    (let ((item (tf-we-choice (tf-we-edit))) paths)
      (traceforge-workspace-edit-source
       tf-we-scope item
       (lambda (counts reason)
         (setq paths (traceforge-source-edit-changed item))
         (tf-we-answer counts reason)))
      (tf-we-counts 1 1)
      (should (equal paths (list (tf-we-path 0)))))))

(ert-deftest tf-we-choice-local-guard ()
  "核對函式即使只改變來源版本也要拒絕。"
  (tf-we-local
    (let ((item (tf-we-choice (tf-we-edit))))
      (setf (traceforge-source-edit-guard item) (lambda () (cl-incf eglot--docver)))
      (tf-we-unchanged item "快照"))))

(defun tf-we-choice-wait (item)
  "交付 ITEM，仍在等待唯一一次路徑檢查。"
  (tf-we-apply item)
  (should-not tf-we-sent)
  (should-not tf-we-results)
  (should (length= tf-we-checks 1))
  (should-not (traceforge-source-edit-changed item))
  (should (equal (tf-we-text 0) tf-we-original)))

(ert-deftest tf-we-choice-both ()
  "只檢查一批目標，保留未儲存的草稿、焦點及整批復原與重做。"
  (tf-we-test
    (with-current-buffer (tf-we-open 1) (goto-char (point-max)) (insert tf-we-draft))
    (let ((item (tf-we-choice (tf-we-work 1 0) (tf-we-tab 1))))
      (tf-we-choice-wait item)
      (should (equal (caar tf-we-checks) (mapcar #'tf-we-path '(1 0))))
      (tf-we-pass)
      (tf-we-counts 2 2)
      (should (equal (sort (copy-sequence (traceforge-source-edit-changed item)) #'string<)
                     (mapcar #'tf-we-path '(0 1))))
      (should (eq (window-buffer) tf-we-source))
      (should (equal (tf-we-text 0) tf-we-done))
      (should (equal (tf-we-text 1) (concat tf-we-done tf-we-draft)))
      (should (traceforge-edit-batch-replay 'undo))
      (should (equal (tf-we-text 0) tf-we-original))
      (should (equal (tf-we-text 1) (concat tf-we-original tf-we-draft)))
      (should (traceforge-edit-batch-replay 'redo))
      (should (equal (tf-we-text 0) tf-we-done))
      (should (equal (tf-we-text 1) (concat tf-we-done tf-we-draft)))
      (dolist (n '(0 1))
        (should (buffer-modified-p (tf-we-tab n)))
        (with-temp-buffer
          (insert-file-contents (tf-we-path n))
          (should (equal (buffer-string) tf-we-original)))))))

(ert-deftest tf-we-choice-peer ()
  "只改其他文件，無關分頁的草稿不妨礙套用。"
  (tf-we-test
    (let ((item (tf-we-choice (tf-we-work 1) (tf-we-open 1) (tf-we-open 2))))
      (tf-we-choice-wait item)
      (with-current-buffer (tf-we-tab 2) (insert tf-we-draft))
      (tf-we-pass)
      (tf-we-counts 1 1)
      (should (equal (traceforge-source-edit-changed item) (list (tf-we-path 1))))
      (should (equal (tf-we-text 1) tf-we-done))
      (should-not (buffer-modified-p tf-we-source)))))

(ert-deftest tf-we-choice-noop ()
  "以原文取代原文的來源不計入結果。"
  (tf-we-test
    (let* ((doc (tf-we-document 0 (tf-we-edit "舊名")))
           (item (tf-we-choice (list :documentChanges (vector doc (tf-we-document 1))) (tf-we-open 1))))
      (tf-we-choice-wait item)
      (tf-we-pass)
      (tf-we-counts 1 1)
      (should (equal (traceforge-source-edit-changed item) (list (tf-we-path 1)))))))

(ert-deftest tf-we-choice-zero ()
  "全部是原文時清單為空。"
  (tf-we-test
    (let* ((doc (tf-we-document 1 (tf-we-edit "舊名")))
           (item (tf-we-choice (list :documentChanges (vector doc)) (tf-we-open 1))))
      (tf-we-choice-wait item)
      (tf-we-pass)
      (tf-we-counts 0 0)
      (should-not (traceforge-source-edit-changed item)))))

(defmacro tf-we-choice-stale (name before after)
  "以 NAME 驗證檢查前 BEFORE 或等候中 AFTER 失效。"
  `(ert-deftest ,(intern (format "tf-we-choice-%s" name)) ()
     (tf-we-test
       (let* ((peer (tf-we-open 1))
              (item (tf-we-choice (tf-we-work 0 1) peer)))
         ,(if before `(tf-we-local-fail-before item (lambda () ,before))
            `(progn (tf-we-choice-wait item) ,after (tf-we-pass)))
         (tf-we-failed (tf-we-path 1))
         (should-not (traceforge-source-edit-changed item))
         (should (equal (tf-we-text 0) tf-we-original))
         (when (buffer-live-p peer) (should (equal (tf-we-text 1) tf-we-original)))))))

(defun tf-we-local-fail-before (item invalidate)
  "執行 INVALIDATE 使 ITEM 在路徑檢查之前失效。"
  (funcall invalidate)
  (tf-we-apply item)
  (should-not tf-we-checks))

(tf-we-choice-stale before-version (with-current-buffer peer (cl-incf eglot--docver)) nil)
(tf-we-choice-stale before-service (with-current-buffer peer (setq tf-we-managed nil)) nil)
(tf-we-choice-stale after-version nil (with-current-buffer peer (cl-incf eglot--docver)))
(tf-we-choice-stale after-service nil (with-current-buffer peer (setq tf-we-managed (list t))))
(tf-we-choice-stale readonly nil (with-current-buffer peer (setq buffer-read-only t)))
(tf-we-choice-stale disk nil (set-file-times (tf-we-path 1) (seconds-to-time 1100000000)))
(tf-we-choice-stale closed nil (traceforge-workbench-close peer))

(ert-deftest tf-we-choice-source-version ()
  "來源不在修改清單中，仍須核對版本。"
  (tf-we-test
    (tf-we-choice-wait (tf-we-choice (tf-we-work 1) (tf-we-open 1)))
    (cl-incf eglot--docver)
    (tf-we-pass)
    (tf-we-failed)
    (should (equal (tf-we-text 1) tf-we-original))))

(ert-deftest tf-we-choice-guard ()
  "在原分頁執行核對函式，拒絕取消和重入，核對報錯則拒絕整批。"
  (tf-we-test
    (let ((item (tf-we-choice (tf-we-work 1) (tf-we-open 1))) called)
      (setf (traceforge-source-edit-guard item)
            (lambda ()
              (should (eq (current-buffer) tf-we-source))
              (should-not (traceforge-workspace-edit-cancel tf-we-scope))
              (should-error (tf-we-apply item) :type 'user-error)
              (setq called t)
              (user-error "%s" tf-we-error)))
      (tf-we-choice-wait item)
      (should-not called)
      (tf-we-pass)
      (tf-we-failed tf-we-error)
      (should called)
      (should (equal (tf-we-text 1) tf-we-original)))))

(ert-deftest tf-we-choice-guard-write ()
  "核對函式加入的草稿必須保留，放棄原建議。"
  (tf-we-test
    (let ((item (tf-we-choice (tf-we-work 0 1) (tf-we-open 1))))
      (setf (traceforge-source-edit-guard item)
            (lambda () (with-current-buffer (tf-we-tab 1) (goto-char (point-max)) (insert tf-we-draft))))
      (tf-we-choice-wait item)
      (tf-we-pass)
      (tf-we-failed (tf-we-path 1))
      (should (equal (tf-we-text 0) tf-we-original))
      (should (equal (tf-we-text 1) (concat tf-we-original tf-we-draft))))))

(ert-deftest tf-we-choice-sync-failure ()
  "同步拒絕路徑時立即交付失敗。"
  (tf-we-test
    (cl-letf (((symbol-function 'traceforge-edit-paths-check)
               (lambda (_files cb) (funcall cb nil tf-we-refused) nil)))
      (tf-we-unchanged (tf-we-choice (tf-we-work 0 1) (tf-we-open 1)) tf-we-refused))
    (should (equal (tf-we-text 1) tf-we-original))))

(ert-deftest tf-we-choice-refused ()
  "路徑檢查拒絕後不理會遲到的成功通知。"
  (tf-we-test
    (tf-we-choice-wait (tf-we-choice (tf-we-work 0 1) (tf-we-open 1)))
    (funcall (cdar tf-we-checks) nil tf-we-refused)
    (tf-we-pass)
    (tf-we-failed tf-we-refused)
    (should (equal (tf-we-text 0) tf-we-original))
    (should (equal (tf-we-text 1) tf-we-original))))

(defmacro tf-we-choice-interrupt (name action)
  "以 NAME 驗證 ACTION 中斷路徑檢查與遲到回覆。"
  `(ert-deftest ,(intern (format "tf-we-choice-%s" name)) ()
     (tf-we-test
       (let ((item (tf-we-choice (tf-we-work 0 1) (tf-we-open 1))))
         (tf-we-choice-wait item)
         ,action
         (should (equal tf-we-canceled tf-we-checks))
         (should-error (traceforge-edit-targets-verify tf-we-scope) :type 'user-error)
         (tf-we-pass)
         ,(if (eq name 'cancel) '(should-not tf-we-results) '(tf-we-failed))
         (should-not (traceforge-source-edit-changed item))
         (should (equal (tf-we-text 0) tf-we-original))
         (should (equal (tf-we-text 1) tf-we-original))))))

(tf-we-choice-interrupt cancel (should (traceforge-workspace-edit-cancel tf-we-scope)))
(tf-we-choice-interrupt stop (traceforge-workbench-stop))
(tf-we-choice-interrupt trust (progn (setq tf-we-trust nil) (run-hooks 'traceforge-trust-ui-session-hook)))
(tf-we-choice-interrupt point (progn (forward-char) (run-hooks 'post-command-hook)))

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
