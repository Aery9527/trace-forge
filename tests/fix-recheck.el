;;; code-mereology-leaf: lisp/sd-leaf-fix-recheck.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-fix-recheck)
(require 'eglot)

(defvar tf-fr-root nil "本次測試目錄。")
(defvar tf-fr-scope nil "來源操作。")
(defvar tf-fr-source nil "來源分頁。")
(defvar tf-fr-session nil "信任期間。")
(defvar tf-fr-server nil "服務連線。")
(defvar-local tf-fr-managed nil "接管分頁的連線。")
(defvar tf-fr-request nil "給重查模組的請求。")
(defvar tf-fr-paths nil "整批路徑要求。")
(defvar tf-fr-rpc nil "服務要求，最新在前。")
(defvar tf-fr-stage nil "重查進度。")
(defvar tf-fr-results nil "所有結果。")
(defvar tf-fr-canceled nil "撤銷的要求。")
(defvar tf-fr-mark nil "原選區的另一端。")
(defconst tf-fr-action '(:kind "quickfix" :title "Create method" :data (:rid 1)) "選定的原項目。")
(defconst tf-fr-again '(:title "Create method" :kind "quickfix" :data (:rid 2)) "重查時的新項目。")
(defconst tf-fr-range '(:start (:line 0 :character 0) :end (:line 0 :character 1)) "第一個字。")
(defconst tf-fr-diag (list :range tf-fr-range :severity 1 :message "診斷") "指定的補查診斷。")
(defconst tf-fr-editor "ABC\n" "磁碟原文。")
(defconst tf-fr-draft "未存檔" "測試草稿。")
(defconst tf-fr-error "本輪拒絕" "模擬的錯誤原因。")

(defun tf-fr-path (n)
  "第 N 個目標的檔名。"
  (expand-file-name (format "測試 %d.txt" n) tf-fr-root))

(defun tf-fr-tab (n)
  "第 N 個檔案的分頁。"
  (get-file-buffer (tf-fr-path n)))

(defun tf-fr-manage (tab)
  "讓 TAB 加入服務。"
  (with-current-buffer tab
    (unless tf-fr-managed
      (setq-local tf-fr-managed tf-fr-server eglot--docver 0
                  eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos
                  eglot-current-linepos-function #'eglot-utf-16-linepos)))
  tab)

(defun tf-fr-open (n)
  "預先開啟第 N 個目標，回到原分頁。"
  (traceforge-workbench-open (tf-fr-path n))
  (traceforge-workbench-open (tf-fr-path 0))
  (tf-fr-manage (tf-fr-tab n)))

(defun tf-fr-entry (n)
  "為第 N 份文件提出修改。"
  (list :textDocument (list :version 0 :uri (eglot-path-to-uri (tf-fr-path n)))
        :edits (vector (list :range (copy-tree tf-fr-range) :newText "D"))))

(defun tf-fr-edit (&rest numbers)
  "依序修改 NUMBERS。"
  (list :documentChanges (vconcat (mapcar #'tf-fr-entry numbers))))

(defun tf-fr-verify ()
  "核對選區。"
  (unless (equal tf-fr-mark (and (use-region-p) (mark))) (user-error "選區已變動")))

(defun tf-fr-guard ()
  "重查葉不可呼叫此函式。"
  (ert-fail "重查期間誤用套用前檢查"))

(defun tf-fr-item (raw)
  "在目前工作台記下第一次查詢的快照和修改 RAW。"
  (let* ((snaps (traceforge-workspace-edit-snapshots tf-fr-scope))
         (item (make-traceforge-source-edit
                :snapshot (car snaps) :peers (vconcat (cdr snaps))
                :guard #'tf-fr-guard :raw raw :coding eglot-move-to-linepos-function)))
    (setq tf-fr-mark (and (use-region-p) (mark))
          tf-fr-request (make-traceforge-fix-request
                         :action tf-fr-action :suggestion item :verify #'tf-fr-verify
                         :progress (lambda (phase) (push phase tf-fr-stage))))
    item))

(defun tf-fr-setup ()
  "啟動工作台，只開來源分頁。"
  (dotimes (i 4) (with-temp-file (tf-fr-path i) (insert tf-fr-editor)))
  (setq tf-fr-source (tf-fr-manage (find-file-noselect (tf-fr-path 0))))
  (traceforge-workbench-start tf-fr-root tf-fr-source)
  (goto-char 2)
  (setq tf-fr-scope (traceforge-edit-targets-begin))
  (tf-fr-item (tf-fr-edit 1)))

(defun tf-fr-clean ()
  "清理本次操作及測試文件。"
  (ignore-errors (traceforge-fix-recheck-cancel tf-fr-scope))
  (traceforge-lsp-query-cancel)
  (traceforge-edit-targets-release tf-fr-scope)
  (traceforge-workbench-stop)
  (dotimes (i 4)
    (when-let* ((tab (tf-fr-tab i)))
      (with-current-buffer tab (set-buffer-modified-p nil))
      (kill-buffer tab)))
  (delete-directory tf-fr-root t))

(defun tf-fr-send (_server method params &rest args)
  "記錄 METHOD、PARAMS 和服務回呼 ARGS。"
  (push (list method params args) tf-fr-rpc)
  (list (length tf-fr-rpc)))

(defmacro tf-fr-test (&rest body)
  "以原生分頁、目標準備與查詢流程執行 BODY，控制服務及路徑的回覆。"
  (declare (indent 0))
  `(let ((tf-fr-root (file-name-as-directory (make-temp-file "tf 重查 " t)))
         (tf-fr-session (list t)) (tf-fr-server (list t)) (transient-mark-mode t)
         tf-fr-scope tf-fr-source tf-fr-request tf-fr-paths tf-fr-stage tf-fr-mark
         tf-fr-results tf-fr-rpc tf-fr-canceled)
     (cl-letf (((symbol-function 'traceforge-trust-ui-session) (lambda () tf-fr-session))
               ((symbol-function 'traceforge-lsp-server) (lambda () (or tf-fr-managed "尚未就緒")))
               ((symbol-function 'traceforge-lsp-request-background) #'tf-fr-manage)
               ((symbol-function 'traceforge-lsp-background-state) (lambda (_) 'ready))
               ((symbol-function 'traceforge-edit-paths-check)
                (lambda (files receive) (setq tf-fr-paths (cons files receive))))
               ((symbol-function 'traceforge-edit-paths-cancel)
                (lambda (request) (push request tf-fr-canceled)))
               ((symbol-function 'eglot-server-capable) (lambda (_) '(:resolveProvider t)))
               ((symbol-function 'eglot--managed-buffers) (lambda (_) (traceforge-workbench-tabs)))
               ((symbol-function 'eglot--signal-textDocument/didChange) #'ignore)
               ((symbol-function 'jsonrpc-running-p) (lambda (_) t))
               ((symbol-function 'jsonrpc-async-request) #'tf-fr-send)
               ((symbol-function 'jsonrpc-notify)
                (lambda (_ method _params) (push method tf-fr-canceled))))
       (unwind-protect
           (progn (tf-fr-setup) ,@body)
         (tf-fr-clean)))))

(defun tf-fr-record (item reason)
  "保存 ITEM、REASON 及交付位置。"
  (push (list item reason (current-buffer)) tf-fr-results))

(defun tf-fr-start ()
  "開始本輪。"
  (traceforge-fix-recheck-start tf-fr-scope tf-fr-request #'tf-fr-record))

(defun tf-fr-pass ()
  "交付背景開檔許可。"
  (with-temp-buffer (funcall (cdr tf-fr-paths) (car tf-fr-paths) nil)))

(defun tf-fr-reply (raw)
  "從無關的緩衝區交付最近的服務要求 RAW。"
  (with-temp-buffer (funcall (plist-get (caddar tf-fr-rpc) :success-fn) raw)))

(defun tf-fr-resolved (edit)
  "建立含 EDIT 的解析結果。"
  (list :title "Create method" :kind "quickfix" :edit edit))

(defun tf-fr-pause (stage)
  "進入 STAGE，確認尚未交付結果。"
  (tf-fr-start)
  (should tf-fr-paths)
  (unless (eq stage 'prepare)
    (tf-fr-pass)
    (should (eq (caar tf-fr-rpc) :textDocument/codeAction)))
  (when (eq stage 'resolve)
    (tf-fr-reply (vector tf-fr-again))
    (should (eq (caar tf-fr-rpc) :codeAction/resolve))
    (should (equal (cadar tf-fr-rpc) tf-fr-again)))
  (should-not tf-fr-results)
  (should (eq (car tf-fr-stage) stage)))

(defun tf-fr-failed (&optional part)
  "僅交付一次，失敗原因可指定包含 PART。"
  (should (length= tf-fr-results 1))
  (should-not (caar tf-fr-results))
  (should (stringp (cadar tf-fr-results)))
  (should-not (string-empty-p (cadar tf-fr-results)))
  (when part (should (string-search part (cadar tf-fr-results)))))

(defun tf-fr-result ()
  "只在來源分頁交付一次，操作仍可移交。"
  (should (length= tf-fr-results 1))
  (should-not (cadar tf-fr-results))
  (should (eq (caddar tf-fr-results) tf-fr-source))
  (should (eq (window-buffer) tf-fr-source))
  (should (traceforge-edit-targets-verify tf-fr-scope))
  (should-not (traceforge-fix-recheck-cancel tf-fr-scope))
  (caar tf-fr-results))

(ert-deftest tf-fr-plain ()
  "拒絕命令與停用項目，允許空欄位。"
  (should (traceforge-fix-recheck-plain-p (append tf-fr-action '(:command nil :disabled nil))))
  (dolist (bad '(4 (:command "run") (:disabled (:reason "no"))))
    (should-not (traceforge-fix-recheck-plain-p bad))))

(ert-deftest tf-fr-valid ()
  "解析結果可省略種類，須有標題及修改。"
  (should (traceforge-fix-recheck-resolved-p tf-fr-action (list :title "Create method" :edit '(:changes nil))))
  (dolist (bad (list tf-fr-again (plist-put (copy-sequence tf-fr-again) :edit 1)))
    (should-not (traceforge-fix-recheck-resolved-p tf-fr-action bad))))

(ert-deftest tf-fr-invalid ()
  "參數無效不接手，來源仍能繼續使用。"
  (tf-fr-test
    (should-error (traceforge-fix-recheck-start tf-fr-scope nil #'tf-fr-record) :type 'user-error)
    (should-error (traceforge-fix-recheck-start tf-fr-scope tf-fr-request nil) :type 'user-error)
    (setf (traceforge-fix-request-verify tf-fr-request) nil)
    (should-error (tf-fr-start) :type 'user-error)
    (should-not tf-fr-results)
    (should (traceforge-edit-targets-verify tf-fr-scope))))

(defun tf-fr-bypass ()
  "原樣交還，不要求路徑檢查或查詢。"
  (tf-fr-start)
  (should (eq (tf-fr-result) (traceforge-fix-request-suggestion tf-fr-request)))
  (should-not tf-fr-paths)
  (should-not tf-fr-rpc)
  (should-not tf-fr-stage))

(ert-deftest tf-fr-direct ()
  (tf-fr-test
    (setf (traceforge-fix-request-action tf-fr-request)
          (append tf-fr-action (list :edit (tf-fr-edit 1))))
    (tf-fr-bypass)
    (should-not (tf-fr-tab 1))))

(ert-deftest tf-fr-empty ()
  (tf-fr-test (tf-fr-item (tf-fr-edit)) (tf-fr-bypass)))

(ert-deftest tf-fr-source-only ()
  (tf-fr-test (tf-fr-item (tf-fr-edit 0)) (tf-fr-bypass)))

(ert-deftest tf-fr-known ()
  (tf-fr-test (tf-fr-open 1) (tf-fr-item (tf-fr-edit 0 1)) (tf-fr-bypass)))

(ert-deftest tf-fr-not-ready ()
  "涉及缺少快照的既有分頁，不為另一個目標開檔。"
  (tf-fr-test
    (with-current-buffer (tf-fr-open 2) (setq tf-fr-managed nil))
    (tf-fr-item (tf-fr-edit 1 2))
    (tf-fr-bypass)
    (should-not (tf-fr-tab 1))))

(ert-deftest tf-fr-malformed ()
  "整份驗證失敗，不先開啟前一份有效的目標。"
  (dolist (bad '((:kind "create") (:textDocument nil :edits 3)))
    (tf-fr-test
      (tf-fr-item (list :documentChanges (vector (tf-fr-entry 1) bad)))
      (tf-fr-start)
      (tf-fr-failed)
      (should-not tf-fr-paths)
      (should-not tf-fr-rpc)
      (should-not (tf-fr-tab 1)))))

(ert-deftest tf-fr-limit ()
  (tf-fr-test
    (tf-fr-item (apply #'tf-fr-edit (number-sequence 1 33)))
    (tf-fr-start)
    (tf-fr-failed "32")
    (should-not tf-fr-paths)))

(ert-deftest tf-fr-path-error ()
  "準備失敗已釋放，遲到的許可無效。"
  (tf-fr-test
    (tf-fr-pause 'prepare)
    (funcall (cdr tf-fr-paths) nil tf-fr-error)
    (tf-fr-pass)
    (tf-fr-failed tf-fr-error)
    (should-error (traceforge-edit-targets-verify tf-fr-scope) :type 'user-error)
    (should-not (tf-fr-tab 1))))

(ert-deftest tf-fr-mixed ()
  "保留原快照，取得第二次修改與新目標，交付後可立即開始下一步。"
  (tf-fr-test
    (tf-fr-open 2)
    (let* ((old (tf-fr-item (tf-fr-edit 2 1)))
           (new (tf-fr-edit 2 1))
           (prior (aref (traceforge-source-edit-peers old) 0)))
      (tf-fr-pause 'resolve)
      (should (equal (car tf-fr-paths) (mapcar #'tf-fr-path '(2 1))))
      (tf-fr-reply (tf-fr-resolved new))
      (let* ((result (tf-fr-result)) (peers (traceforge-source-edit-peers result)))
        (should (equal tf-fr-stage '(resolve query prepare)))
        (should (eq (traceforge-source-edit-raw result) new))
        (should (eq (traceforge-source-edit-guard result) #'tf-fr-guard))
        (should (eq (traceforge-source-edit-coding result) #'eglot-move-to-utf-16-linepos))
        (should (eq (traceforge-source-edit-snapshot result) (traceforge-source-edit-snapshot old)))
        (should (and (vectorp peers) (length= peers 2)))
        (should (seq-contains-p peers prior #'eq))
        (should (seq-contains-p peers (traceforge-edit-response-snapshot (tf-fr-tab 1)) #'equal))
        (should (length= (traceforge-source-edit-peers old) 1))
        (should-not (eq (traceforge-source-edit-raw old) new))
        (should (equal (with-current-buffer (tf-fr-tab 1) (buffer-string)) tf-fr-editor))))))

(defun tf-fr-range-is (range diagnostics)
  "確認重查送出 RANGE 與 DIAGNOSTICS。"
  (tf-fr-pause 'query)
  (let ((params (cadar tf-fr-rpc)))
    (should (equal (plist-get params :range) range))
    (should (equal (plist-get (plist-get params :context) :diagnostics) diagnostics))))

(ert-deftest tf-fr-caret ()
  (tf-fr-test (tf-fr-range-is '(:start (:line 0 :character 1) :end (:line 0 :character 1)) [])))

(ert-deftest tf-fr-region ()
  (tf-fr-test
    (push-mark 4 t t)
    (tf-fr-item (tf-fr-edit 1))
    (tf-fr-range-is '(:start (:line 0 :character 1) :end (:line 0 :character 3)) [])))

(ert-deftest tf-fr-diagnostic ()
  (tf-fr-test
    (setf (traceforge-fix-request-diagnostic tf-fr-request) tf-fr-diag)
    (tf-fr-range-is tf-fr-range (vector tf-fr-diag))))

(defun tf-fr-reject-candidates (items)
  "重查得到 ITEMS 時拒絕，不再解析。"
  (tf-fr-test
    (tf-fr-pause 'query)
    (tf-fr-reply items)
    (tf-fr-failed)
    (should (length= tf-fr-rpc 1))))

(ert-deftest tf-fr-no-match ()
  (tf-fr-reject-candidates [(:kind "quickfix" :title "Other") (:kind "other" :title "Create method")]))

(ert-deftest tf-fr-ambiguous ()
  (tf-fr-reject-candidates (vector tf-fr-again tf-fr-action)))

(ert-deftest tf-fr-candidate-blocked ()
  (dolist (extra '((:disabled t) (:command "run") (:edit (:changes nil))))
    (tf-fr-reject-candidates (vector (append tf-fr-again extra)))))

(ert-deftest tf-fr-resolve-blocked ()
  (dolist (bad '(nil (:disabled t) (:command "run") (:title "Other") (:kind "other")))
    (tf-fr-test
      (tf-fr-pause 'resolve)
      (let ((result (if bad (tf-fr-resolved (tf-fr-edit 1)) tf-fr-again)))
        (when bad (setq result (plist-put result (car bad) (cadr bad))))
        (tf-fr-reply result))
      (tf-fr-failed))))

(defun tf-fr-different (second)
  "只在第二輪回傳 SECOND。"
  (tf-fr-test
    (tf-fr-item (tf-fr-edit 1 2))
    (tf-fr-pause 'resolve)
    (tf-fr-reply (tf-fr-resolved (funcall second)))
    (tf-fr-failed)
    (should-not (tf-fr-tab 3))
    (should-not (buffer-modified-p (tf-fr-tab 1)))))

(ert-deftest tf-fr-order ()
  (tf-fr-different (lambda () (tf-fr-edit 2 1))))

(ert-deftest tf-fr-extra ()
  (tf-fr-different (lambda () (tf-fr-edit 1 2 3))))

(ert-deftest tf-fr-version ()
  (tf-fr-different
   (lambda ()
     (let ((raw (tf-fr-edit 1 2)))
       (setf (plist-get (plist-get (aref (plist-get raw :documentChanges) 0) :textDocument) :version) 1)
       raw))))

(ert-deftest tf-fr-text ()
  (tf-fr-different
   (lambda ()
     (let* ((raw (tf-fr-edit 1 2)) (doc (aref (plist-get raw :documentChanges) 1)))
       (setf (plist-get (aref (plist-get doc :edits) 0) :newText) "E")
       raw))))

(defun tf-fr-draft-before (at-start)
  "目標就緒前插入草稿，AT-START 指定插入開頭或結尾。"
  (tf-fr-pause 'prepare)
  (let ((manage (symbol-function 'traceforge-lsp-request-background)))
    (cl-letf (((symbol-function 'traceforge-lsp-request-background)
               (lambda (tab)
                 (with-current-buffer tab
                   (goto-char (if at-start (point-min) (point-max)))
                   (insert tf-fr-draft "\n"))
                 (funcall manage tab))))
      (tf-fr-pass)))
  (tf-fr-reply (vector tf-fr-again)))

(ert-deftest tf-fr-before-end ()
  "重查前加入的草稿不影響位置，交付包含草稿的快照。"
  (tf-fr-test
    (tf-fr-draft-before nil)
    (tf-fr-reply (tf-fr-resolved (tf-fr-edit 1)))
    (should (equal (aref (traceforge-source-edit-peers (tf-fr-result)) 0)
                   (traceforge-edit-response-snapshot (tf-fr-tab 1))))
    (traceforge-edit-targets-release tf-fr-scope)
    (should (equal (with-current-buffer (tf-fr-tab 1) (buffer-string))
                   (concat tf-fr-editor tf-fr-draft "\n")))))

(ert-deftest tf-fr-before-start ()
  "重查前加入一行，範圍改變就拒絕。"
  (tf-fr-test
    (tf-fr-draft-before t)
    (let* ((raw (tf-fr-edit 1)) (doc (aref (plist-get raw :documentChanges) 0)))
      (setf (plist-get (aref (plist-get doc :edits) 0) :range)
            '(:start (:line 1 :character 0) :end (:line 1 :character 1)))
      (tf-fr-reply (tf-fr-resolved raw)))
    (tf-fr-failed)
    (traceforge-edit-targets-release tf-fr-scope)
    (should (equal (with-current-buffer (tf-fr-tab 1) (buffer-string))
                   (concat tf-fr-draft "\n" tf-fr-editor)))))

(defun tf-fr-next (stage)
  "繼續 STAGE 的待辦。"
  (pcase stage
    ('prepare (tf-fr-pass))
    ('query (tf-fr-reply (vector tf-fr-again)))
    ('resolve (tf-fr-reply (tf-fr-resolved (traceforge-source-edit-raw
                                           (traceforge-fix-request-suggestion tf-fr-request)))))))

(defun tf-fr-known-changed (stage)
  "已知目標在 STAGE 改變版本，拒絕採用新版本。"
  (tf-fr-test
    (tf-fr-open 2)
    (tf-fr-item (tf-fr-edit 2 1))
    (tf-fr-pause stage)
    (with-current-buffer (tf-fr-tab 2) (cl-incf eglot--docver))
    (tf-fr-next stage)
    (tf-fr-failed (tf-fr-path 2))))

(defun tf-fr-new-changed (stage)
  "新增目標在 STAGE 收到回覆前加入草稿，釋放時保留。"
  (tf-fr-test
    (tf-fr-pause stage)
    (with-current-buffer (tf-fr-tab 1) (goto-char (point-max)) (insert tf-fr-draft))
    (tf-fr-next stage)
    (tf-fr-failed (tf-fr-path 1))
    (traceforge-edit-targets-release tf-fr-scope)
    (should (equal (with-current-buffer (tf-fr-tab 1) (buffer-string))
                   (concat tf-fr-editor tf-fr-draft)))))

(ert-deftest tf-fr-new-query () (tf-fr-new-changed 'query))
(ert-deftest tf-fr-new-resolve () (tf-fr-new-changed 'resolve))

(ert-deftest tf-fr-unrelated ()
  "無關分頁的變更不妨礙重查。"
  (tf-fr-test
    (tf-fr-open 3)
    (tf-fr-item (tf-fr-edit 1))
    (tf-fr-pause 'resolve)
    (with-current-buffer (tf-fr-tab 3) (insert tf-fr-draft))
    (tf-fr-next 'resolve)
    (should (tf-fr-result))))

(ert-deftest tf-fr-synchronized ()
  "快照記的是同步完成後的版本。"
  (tf-fr-test
    (tf-fr-pause 'prepare)
    (cl-letf (((symbol-function 'eglot--signal-textDocument/didChange)
               (lambda () (when (eq (current-buffer) (tf-fr-tab 1)) (setq eglot--docver 3)))))
      (tf-fr-pass))
    (tf-fr-next 'query)
    (tf-fr-next 'resolve)
    (should (= 3 (traceforge-edit-snapshot-version (aref (traceforge-source-edit-peers (tf-fr-result)) 0))))))

(ert-deftest tf-fr-coding ()
  "重查的欄位換算方式不同，不交付建議。"
  (tf-fr-test
    (tf-fr-pause 'prepare)
    (setq eglot-move-to-linepos-function #'eglot-move-to-utf-8-linepos)
    (tf-fr-pass)
    (when tf-fr-rpc (tf-fr-next 'query))
    (tf-fr-failed "編碼")))

(ert-deftest tf-fr-busy ()
  "另一要求不可取代進行中的重查。"
  (tf-fr-test
    (tf-fr-pause 'prepare)
    (should-error (tf-fr-start) :type 'user-error)
    (should-not (traceforge-fix-recheck-cancel 'other))
    (should-not tf-fr-results)))

(ert-deftest tf-fr-progress ()
  "進度接收者出錯時交付失敗。"
  (tf-fr-test
    (setf (traceforge-fix-request-progress tf-fr-request) (lambda (_) (error "%s" tf-fr-error)))
    (tf-fr-start)
    (tf-fr-failed tf-fr-error)
    (should-not tf-fr-paths)))

(ert-deftest tf-fr-notify ()
  "交付時可立即開始下一項，接收者出錯也不重複交付。"
  (tf-fr-test
    (let (calls)
      (traceforge-fix-recheck-start
       tf-fr-scope tf-fr-request
       (lambda (&rest _)
         (push t calls)
         (tf-fr-item (tf-fr-edit 0))
         (tf-fr-start)
         (error "%s" tf-fr-error)))
      (tf-fr-pass)
      (tf-fr-next 'query)
      (tf-fr-next 'resolve)
      (should (equal calls '(t)))
      (should (eq (tf-fr-result) (traceforge-fix-request-suggestion tf-fr-request))))))

(ert-deftest tf-fr-replaced ()
  "查詢被其他要求取代，不能撤銷接續的要求。"
  (tf-fr-test
    (tf-fr-pause 'query)
    (traceforge-lsp-query-request 'hover #'traceforge-lsp-server #'ignore)
    (sleep-for 0.05)
    (tf-fr-failed)
    (should (traceforge-lsp-query-active-p))))

(ert-deftest tf-fr-timeout ()
  "解析逾時只交付一次原因。"
  (tf-fr-test
    (tf-fr-pause 'resolve)
    (funcall (plist-get (caddar tf-fr-rpc) :timeout-fn))
    (tf-fr-next 'resolve)
    (tf-fr-failed "逾時")))

(defun tf-fr-cancel (stage)
  "明確取消 STAGE，不通知並允許再開始。"
  (tf-fr-test
    (tf-fr-pause stage)
    (should (traceforge-fix-recheck-cancel tf-fr-scope))
    (should-not (traceforge-fix-recheck-cancel tf-fr-scope))
    (traceforge-edit-targets-release tf-fr-scope)
    (should (length= tf-fr-canceled 1))
    (should-not (tf-fr-tab 1))
    (setq tf-fr-scope (traceforge-edit-targets-begin))
    (tf-fr-next stage)
    (should-not tf-fr-results)
    (tf-fr-item (tf-fr-edit 0))
    (tf-fr-start)
    (should (tf-fr-result))))

(defun tf-fr-abort (stage why)
  "在 STAGE 讓 WHY 失效，遲到通知不重複交付。"
  (tf-fr-test
    (tf-fr-pause stage)
    (pcase why
      ('trust (setq tf-fr-session nil) (run-hooks 'traceforge-trust-ui-session-hook))
      ('stop (traceforge-workbench-stop))
      ('point (forward-char) (run-hooks 'post-command-hook))
      ('selection (push-mark 3 t t) (run-hooks 'post-command-hook)))
    (tf-fr-failed)
    (traceforge-edit-targets-release tf-fr-scope)
    (tf-fr-next stage)
    (tf-fr-failed)
    (should-not (tf-fr-tab 1))))

(defmacro tf-fr-stages (stage)
  "驗證 STAGE 的失效、取消與清理。"
  `(progn
     (ert-deftest ,(intern (format "tf-fr-cancel-%s" stage)) () (tf-fr-cancel ',stage))
     (ert-deftest ,(intern (format "tf-fr-known-%s" stage)) () (tf-fr-known-changed ',stage))
     ,@(cl-loop for why in '(trust stop point selection)
                collect `(ert-deftest ,(intern (format "tf-fr-%s-%s" why stage)) ()
                           (tf-fr-abort ',stage ',why)))))

(tf-fr-stages prepare)
(tf-fr-stages query)
(tf-fr-stages resolve)

(ert-deftest tf-fr-taken ()
  "已切到暫開分頁時，清理不應關閉使用者接手的分頁。"
  (tf-fr-test
    (tf-fr-pause 'query)
    (traceforge-workbench-open (tf-fr-path 1))
    (run-hooks 'post-command-hook)
    (sleep-for 0.05)
    (tf-fr-failed)
    (traceforge-edit-targets-release tf-fr-scope)
    (should (eq (window-buffer) (tf-fr-tab 1)))))

(defun tf-fr-run ()
  "在原生視窗驗證快速修正重查。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil create-lockfiles nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 150 42)
  (let ((stats (ert-run-tests-batch "^tf-fr-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-fr-run 95)
