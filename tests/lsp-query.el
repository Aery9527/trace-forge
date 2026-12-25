;;; code-mereology-leaf: lisp/sd-leaf-lsp-query.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-lsp-query)
(defconst tf-lq-passive (not (or (featurep 'eglot) (featurep 'traceforge-go-lsp)))
  "查詢模組不應自行載入 Eglot 或任何一種語言的服務。")
(require 'eglot)

(defconst tf-lq-server 'tf-lq-server "本次查詢的服務。")
(defconst tf-lq-token :textDocument/definition "定義要求的名稱。")
(defconst tf-lq-cancel :$/cancelRequest "取消通知的名稱。")
(defconst tf-lq-position '(:textDocument (:uri "file:///C:/test.go") :position (:line 1 :character 2))
  "模擬 Eglot 交付的文件與位置。")
(defconst tf-lq-result [(:uri "file:///C:/src.go")] "由後續位置解析負責檢驗的物件。")
(defconst tf-lq-error '(:code 0 :message "undefined label") "真實服務對未宣告標籤的錯誤格式。")
(defconst tf-lq-broken "中斷查詢" "模擬服務或接收端失效。")
(defconst tf-lq-time 30 "要求的逾時秒數。")
(defvar tf-lq-now nil "目前服務或不可用原因。")
(defvar tf-lq-live nil "是否可傳送訊息。")
(defvar tf-lq-sent nil "尾端為最早送出的要求。")
(defvar tf-lq-notes nil "記錄取消通知。")
(defvar tf-lq-sync nil "已同步的文件。")
(defvar tf-lq-received nil "已交付的文件、結果、編碼與原因。")
(defvar tf-lq-docs nil "測試分頁。")
(defvar tf-lq-original nil "發起查詢前的命令結束掛鉤。")

(defun tf-lq-file (root name)
  "在 ROOT 建立名為 NAME 的文字分頁。"
  (let ((path (expand-file-name name root)))
    (with-temp-file path
      (dotimes (_ 100) (insert "中文 abc\n")))
    (find-file-noselect path)))

(defun tf-lq-rpc (server method params &rest options)
  "記錄 SERVER 的 METHOD、PARAMS 和 OPTIONS，回傳專用識別碼。"
  (push (list server method params options (copy-sequence tf-lq-sync)) tf-lq-sent)
  (list (length tf-lq-sent)))

(defun tf-lq-notify (server method params)
  "記錄 SERVER 接收的 METHOD 與 PARAMS。"
  (push (list server method params) tf-lq-notes))

(defun tf-lq-receiver (raw coding reason)
  "記錄交付 RAW、CODING 和 REASON 時的緩衝區。"
  (push (list (current-buffer) raw coding reason) tf-lq-received))

(defun tf-lq-resolve ()
  "回傳模擬的查詢狀態。"
  tf-lq-now)

(defun tf-lq-ask (&optional receiver)
  "發起要求，以 RECEIVER 或預設接收者處理。"
  (traceforge-lsp-query-definition #'tf-lq-resolve (or receiver #'tf-lq-receiver)))

(defun tf-lq-call (request key &rest values)
  "在暫存緩衝區將 VALUES 傳給 REQUEST 的 KEY 回呼。"
  (with-temp-buffer (apply (plist-get (nth 3 request) key) values)))

(defun tf-lq-complete ()
  "交付最近的正常結果。"
  (tf-lq-call (car tf-lq-sent) :success-fn tf-lq-result))

(defun tf-lq-clear ()
  "核對沒有掛起的查詢，命令結束掛鉤已復原。"
  (should (equal (default-value 'post-command-hook) tf-lq-original))
  (should-not (traceforge-lsp-query-cancel)))

(defun tf-lq-clean (base)
  "關閉測試分頁與 BASE。"
  (ignore-errors (traceforge-lsp-query-cancel))
  (traceforge-trust-ui-mode -1)
  (traceforge-workbench-stop)
  (dolist (buf tf-lq-docs)
    (when (buffer-live-p buf)
      (with-current-buffer buf (set-buffer-modified-p nil))
      (kill-buffer buf)))
  (delete-directory base t))

(defmacro tf-lq (&rest body)
  "在真的工作台中以替身處理 JSON-RPC，執行 BODY。"
  (declare (indent 0))
  `(let* ((base (make-temp-file "tf-lq-" t))
          (root (file-name-as-directory (expand-file-name "測試 文件" base)))
          (user-emacs-directory (expand-file-name "data/" base))
          (traceforge-trust-changed-hook nil)
          (traceforge-trust-ui-session-hook nil)
          (create-lockfiles nil) (make-backup-files nil)
          (tf-lq-now tf-lq-server) (tf-lq-live t)
          (tf-lq-sync nil) (tf-lq-sent nil) (tf-lq-notes nil) (tf-lq-received nil)
          (file (progn (make-directory root) (tf-lq-file root "一.txt")))
          (peer (tf-lq-file root "二.txt"))
          (tf-lq-docs (list file peer)))
     (unwind-protect
         (progn
           (make-directory user-emacs-directory)
           (traceforge-trust-update (list (cons root 'trusted)))
           (traceforge-workbench-start root file)
           (traceforge-trust-ui-mode 1)
           (redisplay t)
           (should (eq (current-buffer) file))
           (let ((tf-lq-original (copy-sequence (default-value 'post-command-hook))))
             (cl-letf (((symbol-function 'eglot-server-capable)
                        (lambda (name) (eq name :definitionProvider)))
                       ((symbol-function 'eglot--managed-buffers) (lambda (_) tf-lq-docs))
                       ((symbol-function 'eglot--signal-textDocument/didChange)
                        (lambda () (push (current-buffer) tf-lq-sync)))
                       ((symbol-function 'eglot--TextDocumentPositionParams) (lambda () tf-lq-position))
                       ((symbol-function 'jsonrpc-async-request) #'tf-lq-rpc)
                       ((symbol-function 'jsonrpc-notify) #'tf-lq-notify)
                       ((symbol-function 'jsonrpc-running-p) (lambda (_) tf-lq-live)))
               ,@body)))
       (tf-lq-clean base))))

(ert-deftest tf-lq-passive ()
  "載入時不必載入服務。"
  (should tf-lq-passive))

(ert-deftest tf-lq-functions ()
  "參數不是函式時直接拒絕。"
  (should-error (traceforge-lsp-query-definition nil #'tf-lq-receiver) :type 'wrong-type-argument)
  (should-error (traceforge-lsp-query-definition #'tf-lq-resolve t) :type 'wrong-type-argument)
  (should-not tf-lq-received))

(ert-deftest tf-lq-active ()
  "不在等待、已交付或已取消時皆不可再以 Esc 取消。"
  (tf-lq
    (should-not (traceforge-lsp-query-active-p))
    (tf-lq-ask (lambda (&rest _) (push (traceforge-lsp-query-active-p) tf-lq-received)))
    (should (eq t (traceforge-lsp-query-active-p)))
    (tf-lq-complete)
    (should (equal tf-lq-received '(nil)))
    (should-not (traceforge-lsp-query-active-p))
    (tf-lq-ask)
    (should (traceforge-lsp-query-active-p))
    (traceforge-lsp-query-cancel)
    (should-not (traceforge-lsp-query-active-p))))

(defconst tf-lq-kinds
  '((definition :definitionProvider :textDocument/definition "定義")
    (references :referencesProvider :textDocument/references "用法")
    (implementation :implementationProvider :textDocument/implementation "實作")
    (typeDefinition :typeDefinitionProvider :textDocument/typeDefinition "型別宣告")
    (hover :hoverProvider :textDocument/hover "快速文件")
    (signatureHelp :signatureHelpProvider :textDocument/signatureHelp "參數提示"))
  "核對每一種要求使用的能力、方法及提示名稱。")

(defconst tf-lq-context '(:context (:includeDeclaration :json-false)) "用法查詢排除宣告。")
(defconst tf-lq-percent "失敗 50% %s" "接收者的原文不可被當成格式字串。")

(defun tf-lq-request (kind &optional receiver)
  "以 KIND 送出查詢並交給 RECEIVER 或標準接收者。"
  (traceforge-lsp-query-request kind #'tf-lq-resolve (or receiver #'tf-lq-receiver)))

(defun tf-lq-wire (spec value)
  "核對 SPEC 宣告能力值 VALUE 時的傳輸內容與結果。"
  (let* ((kind (car spec))
         (expected (append tf-lq-position (and (eq kind 'references) tf-lq-context)))
         (position (copy-tree tf-lq-position))
         (tf-lq-received nil) (tf-lq-sent nil) (tf-lq-sync nil))
    (cl-letf (((symbol-function 'eglot-server-capable)
               (lambda (name) (and (eq name (nth 1 spec)) value)))
              ((symbol-function 'eglot--TextDocumentPositionParams) (lambda () position)))
      (let ((eglot-move-to-linepos-function #'eglot-move-to-utf-8-linepos))
        (should (eq t (tf-lq-request kind)))))
    (should (equal position tf-lq-position))
    (should (= 1 (length tf-lq-sent)))
    (pcase-let ((`(,server ,method ,params ,options ,sync) (car tf-lq-sent)))
      (should (eq server tf-lq-server))
      (should (eq method (nth 2 spec)))
      (should (equal params expected))
      (should (equal (plist-get options :timeout) tf-lq-time))
      (should (equal sync (reverse tf-lq-docs))))
    (tf-lq-complete)
    (should (equal tf-lq-received
                   (list (list (current-buffer) tf-lq-result #'eglot-move-to-utf-8-linepos nil))))
    (tf-lq-clear)))

(ert-deftest tf-lq-python-references ()
  "Python 查用法時保留宣告，避免漏掉查詢處的呼叫。"
  (tf-lq
    (let ((major-mode 'python-mode))
      (cl-letf (((symbol-function 'eglot-server-capable)
                 (lambda (name) (eq name :referencesProvider))))
        (should (tf-lq-request 'references))
        (should (equal (nth 2 (car tf-lq-sent))
                       (append tf-lq-position '(:context (:includeDeclaration t)))))
        (tf-lq-complete)
        (tf-lq-clear)))))

(ert-deftest tf-lq-request-wire ()
  "各種能力分別支援布林真與空物件，只有用法查詢附加排除宣告的參數。"
  (tf-lq
    (dolist (spec tf-lq-kinds)
      (tf-lq-wire spec t)
      (tf-lq-wire spec (make-hash-table)))))

(defun tf-lq-unsupported-kind (spec value)
  "以 VALUE 表示 SPEC 的能力狀態，確認沒有送出且指明原因。"
  (let ((tf-lq-received nil)
        (reason (format "語言服務不支援%s查詢" (nth 3 spec))))
    (cl-letf (((symbol-function 'eglot-server-capable) (lambda (_) value)))
      (should-not (tf-lq-request (car spec))))
    (should (equal tf-lq-received (list (list (current-buffer) nil nil reason))))
    (should-not tf-lq-sent)
    (should-not tf-lq-sync)
    (tf-lq-clear)))

(ert-deftest tf-lq-request-unsupported ()
  "缺少或明確關閉能力時不得同步或送出任何要求。"
  (tf-lq
    (dolist (spec tf-lq-kinds)
      (tf-lq-unsupported-kind spec nil)
      (tf-lq-unsupported-kind spec :json-false))))

(ert-deftest tf-lq-info-explicit ()
  "僅在明確查詢文件或參數的能力時暫時排除對應忽略項目。"
  (tf-lq
    (let* ((saved '(:hoverProvider :signatureHelpProvider :definitionProvider))
           (eglot-ignored-server-capabilities (copy-sequence saved)) seen)
      (cl-letf (((symbol-function 'eglot-server-capable)
                 (lambda (cap)
                   (setq seen eglot-ignored-server-capabilities)
                   (not (memq cap seen)))))
        (dolist (kind '(hover signatureHelp))
          (should (tf-lq-request kind))
          (should (equal seen (remq (cadr (assq kind tf-lq-kinds)) saved)))
          (should (equal eglot-ignored-server-capabilities saved))
          (tf-lq-complete))
        (should-not (tf-lq-ask))
        (should (equal seen saved)))
      (cl-letf (((symbol-function 'eglot-server-capable) (lambda (_) (error tf-lq-broken))))
        (should-not (tf-lq-request 'hover))
        (should (equal (nth 3 (car tf-lq-received)) tf-lq-broken))
        (should (equal eglot-ignored-server-capabilities saved)))
      (tf-lq-clear))))

(ert-deftest tf-lq-info-replace ()
  "文件與位置要求互相取代，最後只交付參數原文。"
  (tf-lq
    (cl-letf (((symbol-function 'eglot-server-capable) (lambda (_) t)))
      (should (tf-lq-request 'hover))
      (should (tf-lq-ask))
      (tf-lq-cancelled)
      (should (tf-lq-request 'signatureHelp))
      (should (equal (car tf-lq-notes) (list tf-lq-server tf-lq-cancel '(:id 2))))
      (dolist (old (cdr tf-lq-sent)) (tf-lq-call old :success-fn tf-lq-result))
      (should-not tf-lq-received)
      (let ((raw '(:signatures [(:label "f()")])))
        (tf-lq-call (car tf-lq-sent) :success-fn raw)
        (should (eq (nth 1 (car tf-lq-received)) raw)))
      (tf-lq-clear))))

(ert-deftest tf-lq-request-invalid ()
  "種類、解析函式或接收者無效不影響原本的要求。"
  (tf-lq
    (should (tf-lq-request 'definition))
    (should-error (tf-lq-request 'unknown) :type 'wrong-type-argument)
    (should-error (traceforge-lsp-query-request 'references nil #'tf-lq-receiver)
                  :type 'wrong-type-argument)
    (should-error (tf-lq-request 'implementation t) :type 'wrong-type-argument)
    (should-not tf-lq-received)
    (should-not tf-lq-notes)
    (should (= (length tf-lq-sent) 1))
    (tf-lq-complete)
    (should (equal tf-lq-result (nth 1 (car tf-lq-received))))
    (tf-lq-clear)))

(ert-deftest tf-lq-request-replace ()
  "不同種類共用一個待處理要求，舊回覆不交付，新要求不含舊參數。"
  (tf-lq
    (cl-letf (((symbol-function 'eglot-server-capable) (lambda (_) t)))
      (tf-lq-request 'references)
      (tf-lq-ask)
      (tf-lq-cancelled)
      (should (equal tf-lq-position (nth 2 (car tf-lq-sent))))
      (tf-lq-call (cadr tf-lq-sent) :success-fn tf-lq-result)
      (should-not tf-lq-received)
      (tf-lq-call (car tf-lq-sent) :error-fn tf-lq-error)
      (should (equal tf-lq-received (list (list file nil nil tf-lq-error))))
      (tf-lq-clear))))

(ert-deftest tf-lq-request-stale ()
  "等待實作位置時編輯原文即捨棄結果。"
  (tf-lq
    (cl-letf (((symbol-function 'eglot-server-capable) (lambda (_) t)))
      (should (tf-lq-request 'implementation))
      (save-excursion (insert "x"))
      (tf-lq-complete)
      (should-not tf-lq-received)
      (tf-lq-clear))))

(defun tf-lq-check-messages (spec)
  "核對 SPEC 對應的逾時與交付失敗提示。"
  (let ((name (nth 3 spec)) (tf-lq-received nil) actual)
    (tf-lq-request (car spec))
    (tf-lq-call (car tf-lq-sent) :timeout-fn)
    (should (equal (nth 3 (car tf-lq-received)) (concat name "查詢逾時")))
    (tf-lq-request (car spec) (lambda (&rest _) (error "%s" tf-lq-percent)))
    (cl-letf (((symbol-function 'message)
               (lambda (fmt &rest args) (setq actual (apply #'format fmt args)))))
      (tf-lq-complete))
    (should (equal actual (concat "處理" name "查詢結果失敗。" tf-lq-percent)))
    (tf-lq-clear)))

(ert-deftest tf-lq-request-messages ()
  "切換查詢時提示使用各自的名稱，保留百分號。"
  (tf-lq
    (cl-letf (((symbol-function 'eglot-server-capable) (lambda (_) t)))
      (dolist (spec tf-lq-kinds)
        (tf-lq-check-messages spec)))))

(ert-deftest tf-lq-normal ()
  "同步目前和其他文件，再送出一次，回到發起分頁交付原值和原始編碼。"
  (tf-lq
    (let ((eglot-move-to-linepos-function #'eglot-move-to-utf-8-linepos))
      (should (eq t (tf-lq-ask))))
    (should-not tf-lq-received)
    (should (= (length tf-lq-sent) 1))
    (pcase-let ((`(,server ,method ,params ,options ,synced) (car tf-lq-sent)))
      (should (eq server tf-lq-server))
      (should (eq method tf-lq-token))
      (should (equal params tf-lq-position))
      (should (equal (plist-get options :timeout) tf-lq-time))
      (should (= (length synced) 2))
      (should (and (memq file synced) (memq peer synced))))
    (tf-lq-complete)
    (tf-lq-complete)
    (should (equal tf-lq-received
                   (list (list file tf-lq-result #'eglot-move-to-utf-8-linepos nil))))
    (should-not tf-lq-notes)
    (tf-lq-clear)))

(ert-deftest tf-lq-absent ()
  "空值是查無結果，仍附帶換算函式。"
  (tf-lq
    (tf-lq-ask)
    (tf-lq-call (car tf-lq-sent) :success-fn nil)
    (should (equal tf-lq-received (list (list file nil eglot-move-to-linepos-function nil))))
    (tf-lq-clear)))

(ert-deftest tf-lq-remote-error ()
  "保留原始伺服器錯誤與代碼。"
  (tf-lq
    (tf-lq-ask)
    (tf-lq-call (car tf-lq-sent) :error-fn tf-lq-error)
    (should (equal tf-lq-received (list (list file nil nil tf-lq-error))))
    (tf-lq-clear)))

(defun tf-lq-cancelled ()
  "只有第一筆要求收到取消通知。"
  (should (equal tf-lq-notes (list (list tf-lq-server tf-lq-cancel '(:id 1))))))

(ert-deftest tf-lq-timeout ()
  "逾時回報一次並通知仍在執行的服務。"
  (tf-lq
    (tf-lq-ask)
    (tf-lq-call (car tf-lq-sent) :timeout-fn)
    (tf-lq-complete)
    (should (= 1 (length tf-lq-received)))
    (should (string-match-p "逾時" (nth 3 (car tf-lq-received))))
    (tf-lq-cancelled)
    (tf-lq-clear)))

(ert-deftest tf-lq-explicit ()
  "沒有要求與重複撤銷都安全，所有舊回應失效。"
  (tf-lq
    (should-not (traceforge-lsp-query-cancel))
    (tf-lq-ask)
    (should (eq t (traceforge-lsp-query-cancel)))
    (should-not (traceforge-lsp-query-cancel))
    (tf-lq-complete)
    (tf-lq-call (car tf-lq-sent) :timeout-fn)
    (tf-lq-call (car tf-lq-sent) :error-fn tf-lq-error)
    (tf-lq-cancelled)
    (should-not tf-lq-received)
    (tf-lq-clear)))

(ert-deftest tf-lq-replaced ()
  "只接受最後一筆，不受舊回應先後影響。"
  (tf-lq
    (tf-lq-ask)
    (tf-lq-ask)
    (tf-lq-cancelled)
    (tf-lq-call (cadr tf-lq-sent) :success-fn nil)
    (should-not tf-lq-received)
    (tf-lq-complete)
    (tf-lq-call (cadr tf-lq-sent) :error-fn tf-lq-error)
    (should (equal tf-lq-received (list (list file tf-lq-result eglot-move-to-linepos-function nil))))
    (tf-lq-clear)))

(ert-deftest tf-lq-reenter ()
  "結果接收者可以立即發起下一項要求。"
  (tf-lq
    (tf-lq-ask (lambda (&rest _) (tf-lq-ask)))
    (tf-lq-complete)
    (should (= (length tf-lq-sent) 2))
    (should-not tf-lq-notes)
    (tf-lq-complete)
    (should (= 1 (length tf-lq-received)))
    (tf-lq-clear)))

(ert-deftest tf-lq-callback-failure ()
  "接收端的錯誤或中止不離開回呼，也不留下工作。"
  (tf-lq
    (dolist (receiver (list (lambda (&rest _) (error "%s" tf-lq-broken))
                            (lambda (&rest _) (signal 'quit nil))))
      (tf-lq-ask receiver)
      (tf-lq-complete)
      (tf-lq-clear))))

(ert-deftest tf-lq-cancel-failure ()
  "傳送取消通知失敗時仍撤銷要求。"
  (tf-lq
    (tf-lq-ask)
    (cl-letf (((symbol-function 'jsonrpc-notify) (lambda (&rest _) (error "%s" tf-lq-broken))))
      (should (traceforge-lsp-query-cancel)))
    (tf-lq-complete)
    (should-not tf-lq-received)
    (tf-lq-clear)))

(defmacro tf-lq-stale (name doc &rest body)
  "定義 NAME 與 DOC 所述的測試，驗證 BODY 讓未完成的要求失效。"
  (declare (indent 2))
  `(ert-deftest ,name ()
     ,doc
     (tf-lq
       (should (tf-lq-ask))
       ,@body
       (tf-lq-complete)
       (should-not tf-lq-received)
       (tf-lq-clear))))

(tf-lq-stale tf-lq-move "沒有執行命令結束掛鉤，交付前仍檢查游標。"
  (forward-char))

(tf-lq-stale tf-lq-return "移動後再回到原點，先前要求已撤銷。"
  (forward-char)
  (run-hooks 'post-command-hook)
  (tf-lq-cancelled)
  (backward-char))

(tf-lq-stale tf-lq-edit "內容已修改，原位置不變也不跳轉。"
  (save-excursion (insert "X")))

(tf-lq-stale tf-lq-undo "編輯後復原到相同文字仍屬不同版本。"
  (buffer-enable-undo)
  (setq buffer-undo-list nil)
  (insert "X")
  (undo-boundary)
  (undo-only 1)
  (should (= (point) (point-min))))

(tf-lq-stale tf-lq-tab "選到其他文件時取消。"
  (traceforge-workbench-open (buffer-file-name peer)))

(tf-lq-stale tf-lq-focus "焦點移到專案樹時取消。"
  (traceforge-workbench-project)
  (should-not (eq (selected-window) (traceforge-workbench-editor-window))))

(tf-lq-stale tf-lq-minibuffer "小緩衝區佔用焦點時撤銷。"
  (cl-letf (((symbol-function 'selected-window) (lambda () (minibuffer-window))))
    (run-hooks 'post-command-hook))
  (tf-lq-cancelled))

(tf-lq-stale tf-lq-closed "關閉發起分頁不交付。"
  (traceforge-workbench-close file)
  (should-not (buffer-live-p file)))

(tf-lq-stale tf-lq-path "檔名更動後不交付。"
  (set-visited-file-name (expand-file-name "三.txt" root))
  (set-buffer-modified-p nil))

(tf-lq-stale tf-lq-mode "主模式改變後不交付。"
  (fundamental-mode))

(tf-lq-stale tf-lq-preview "撤銷信任後不交付。"
  (traceforge-trust-update (list (cons root 'preview))))

(tf-lq-stale tf-lq-trusted-again "重新信任仍不接收上一期間的結果。"
  (traceforge-trust-update (list (cons root 'preview)))
  (traceforge-trust-update (list (cons root 'trusted))))

(tf-lq-stale tf-lq-stop "停用工作台時命令結束掛鉤可安全撤銷。"
  (traceforge-workbench-stop)
  (run-hooks 'post-command-hook)
  (tf-lq-cancelled))

(tf-lq-stale tf-lq-server-change "服務更換後不交付。"
  (setq tf-lq-now 'other-service))

(tf-lq-stale tf-lq-server-lost "服務離開時不重複提示，也不向已結束的行程通知。"
  (setq tf-lq-live nil)
  (tf-lq-call (car tf-lq-sent) :error-fn '(:code -1 :message "Server died"))
  (should-not tf-lq-notes)
  (tf-lq-clear))

(tf-lq-stale tf-lq-resolve-error "重新確認服務時出錯視為失效。"
  (cl-letf (((symbol-function 'tf-lq-resolve) (lambda () (error "%s" tf-lq-broken))))
    (run-hooks 'post-command-hook))
  (tf-lq-cancelled))

(ert-deftest tf-lq-scroll ()
  "只捲動、重繪或暫時切到其他應用程式，編輯情境不變仍可交付。"
  (tf-lq
    (forward-line 20)
    (let ((pos (point)))
      (tf-lq-ask)
      (set-window-start (selected-window) (line-beginning-position -4))
      (redisplay t)
      (cl-letf (((symbol-function 'frame-focus-state) (lambda (&rest _) nil)))
        (run-hooks 'post-command-hook))
      (should (= pos (point)))
      (tf-lq-complete)
      (should (= 1 (length tf-lq-received)))
      (tf-lq-clear))))

(defun tf-lq-rejected (match)
  "確認查詢在返回前回報相符 MATCH 的說明。"
  (should-not (tf-lq-ask))
  (should (= 1 (length tf-lq-received)))
  (should (string-match-p match (nth 3 (car tf-lq-received))))
  (should-not tf-lq-sent)
  (tf-lq-clear))

(ert-deftest tf-lq-untrusted ()
  "安全預覽不得取得服務。"
  (tf-lq
    (traceforge-trust-update (list (cons root 'preview)))
    (cl-letf (((symbol-function 'tf-lq-resolve) (lambda () (ert-fail "不應查詢"))))
      (tf-lq-rejected "信任"))))

(ert-deftest tf-lq-elsewhere ()
  "工具視窗不是編輯區，拒絕發送。"
  (tf-lq
    (traceforge-workbench-project)
    (tf-lq-rejected "編輯")))

(ert-deftest tf-lq-unavailable ()
  "直接轉交服務提供者的說明。"
  (tf-lq
    (setq tf-lq-now tf-lq-broken)
    (tf-lq-rejected tf-lq-broken)))

(ert-deftest tf-lq-unsupported ()
  "沒有定義能力時不送出查詢。"
  (tf-lq
    (cl-letf (((symbol-function 'eglot-server-capable) (lambda (&rest _) nil)))
      (tf-lq-rejected "不支援"))))

(ert-deftest tf-lq-sync-error ()
  "無法同步另一份文件時拒絕發送。"
  (tf-lq
    (cl-letf (((symbol-function 'eglot--signal-textDocument/didChange)
               (lambda () (when (eq (current-buffer) peer) (error "%s" tf-lq-broken)))))
      (tf-lq-rejected tf-lq-broken))))

(ert-deftest tf-lq-sync-dead ()
  "同步期間服務結束不留下掛鉤。"
  (tf-lq
    (cl-letf (((symbol-function 'eglot--signal-textDocument/didChange)
               (lambda () (setq tf-lq-live nil))))
      (tf-lq-rejected "服務"))))

(ert-deftest tf-lq-send-error ()
  "傳送失敗後的逾時回呼沒有作用。"
  (tf-lq
    (let (late)
      (cl-letf (((symbol-function 'jsonrpc-async-request)
                 (lambda (_server _method _params &rest options)
                   (setq late (plist-get options :timeout-fn) tf-lq-live nil)
                   (error "%s" tf-lq-broken))))
        (tf-lq-rejected tf-lq-broken)
        (funcall late)
        (should (= 1 (length tf-lq-received)))))))

(defconst tf-lq-uri "file:///C:/%E6%B8%AC%E8%A9%A6%20A/%F0%9F%98%80+%25%23.go"
  "同時含中文、空格與特殊字元的識別碼。")
(defconst tf-lq-path "C:/測試 A/😀+%#.go" "解碼後的原始 Windows 檔名。")
(defconst tf-lq-code #'eglot-move-to-utf-8-linepos "來源服務使用的欄位換算函式。")
(defconst tf-lq-begin '(:line 1 :character 5) "名稱開頭。")
(defconst tf-lq-end '(:line 1 :character 9) "名稱結尾。")
(defconst tf-lq-range (list :start tf-lq-begin :end tf-lq-end) "典型定義位置。")
(defconst tf-lq-limit 2147483647 "行欄上限。")
(defconst tf-lq-bad-uris
  '("https://example.invalid/a" "file://host/C:/a" "file:/C:/a" "file://C:/a"
    "file:////host/share/a" "file:////?/C:/a" "file:///~/a" "file:///C:" "file:///C:/"
    "file:///C:/a/" "file:///C:/a//b" "file:///C:/./a" "file:///C:/../a"
    "file:///C:/a/%2e%2E/b" "file:///C:/a./b" "file:///C:/a%20/b"
    "file:///C:/a:1" "file:///C:/a%3A1" "file:///C:/a#b" "file:///C:/a?b"
    "file:///C:/a%00b" "file:///C:/a%0Db" "file:///C:/a%0ab" "file:///C:/a*b"
    "file:///C:/a\\b" "file:///C:/a%5Cb" "file:///C:/a%2fb"
    "file:///C:/a%" "file:///C:/a%1" "file:///C:/a%0z" "file:///C:/a%FF"
    "file:///C:/%f0%9f" "file:///C:/%C0%80" "file:///C:/%ed%a0%80"
    "file:///C:/%f5%80%80%80" "" nil 42)
  "不應成為檔案位置的輸入。")

(defun tf-lq-item (&optional uri)
  "建立單筆位置，預設使用測試 URI。"
  (list :uri (or uri tf-lq-uri) :range tf-lq-range))

(defun tf-lq-parse (raw)
  "使用來源編碼設定解析 RAW。"
  (traceforge-lsp-query-locations raw tf-lq-code))

(defun tf-lq-invalid (raw count)
  "確認 RAW 全部無效時只顯示說明和 COUNT。"
  (let* ((err (should-error (tf-lq-parse raw) :type 'user-error))
         (reason (error-message-string err)))
    (should (string-match-p "位置無效" reason))
    (should (string-match-p (number-to-string count) reason))
    (should-not (string-match-p "file:\\|測試\\|[a-zA-Z]:/" reason))))

(ert-deftest tf-lq-locations-none ()
  "沒有位置時清單和略過數均為空或零。"
  (should (equal (tf-lq-parse nil) '(nil . 0)))
  (should (equal (tf-lq-parse []) '(nil . 0))))

(ert-deftest tf-lq-locations-code ()
  "即使沒有位置也拒絕錯誤的換算函式。"
  (should-error (traceforge-lsp-query-locations [] nil) :type 'wrong-type-argument))

(ert-deftest tf-lq-locations-single ()
  "保留來源編碼、未換算的範圍與檔名。"
  (pcase-let ((`((,item) . 0) (tf-lq-parse (tf-lq-item))))
    (should (traceforge-location-p item))
    (should (equal (traceforge-location-file item) tf-lq-path))
    (should (equal (traceforge-location-start item) '(1 . 5)))
    (should (equal (traceforge-location-end item) '(1 . 9)))
    (should (eq (traceforge-location-coding item) tf-lq-code))))

(ert-deftest tf-lq-locations-encoding ()
  "支援不同大小寫與未編碼中文，百分比只解一次。"
  (dolist (case '(("FiLe:///C%3a/測試%20A/😀+%25%23.go" . "C:/測試 A/😀+%#.go")
                  ("file:///c%3A/測試 A/%252F.go" . "c:/測試 A/%2F.go")
                  ("file:///c:/路徑/甲.go" . "c:/路徑/甲.go")))
    (let ((item (caar (tf-lq-parse (tf-lq-item (car case))))))
      (should (equal (traceforge-location-file item) (cdr case))))))

(ert-deftest tf-lq-locations-link ()
  "只使用選取範圍。允許省略完整範圍。"
  (let* ((link (list :targetUri tf-lq-uri :targetSelectionRange tf-lq-range))
         (full (append link (list :targetRange '(:start (:line 0 :character 0)
                                                 :end (:line 2 :character 0)))))
         (one (tf-lq-parse (tf-lq-item))))
    (should (equal (tf-lq-parse link) one))
    (should (equal (tf-lq-parse (vector full)) one))
    (tf-lq-invalid (list :targetUri tf-lq-uri :targetRange tf-lq-range) 1)))

(ert-deftest tf-lq-locations-escapes ()
  "十六進位不分大小寫，只解碼一次，混合中文及補充平面字元仍保留。"
  (dolist (sample '(("a%25%32%66%23" . "a%2f#")
                    ("%e4%B8%Ad%20%F0%9f%98%80" . "中 😀")
                    ("甲%20A%23%25😀.go" . "甲 A#%😀.go")
                    ("a%2B%41+" . "a+A+")))
    (let* ((uri (concat "file:///C%3a/" (car sample)))
           (before (copy-sequence uri))
           (result (tf-lq-parse (tf-lq-item uri))))
      (should (equal (traceforge-location-file (caar result)) (concat "C:/" (cdr sample))))
      (should (equal before uri))))
  (dolist (suffix '("%00" "%a" "%" "%aG" "%+0" "%4/" "%e4%80" "%fe" "%f0%80%80%80"))
    (tf-lq-invalid (tf-lq-item (concat "file:///C:/%41" suffix)) 1)))

(ert-deftest tf-lq-locations-mixed-paths ()
  "相同 URI 仍按筆驗證範圍。檔名大小寫、順序和重複位置均保留。"
  (let* ((upper "file:///C:/A%20B.go") (lower (downcase upper))
         (broken "file:///C:/%F0%9F")
         (reversed (list :start tf-lq-end :end tf-lq-begin))
         (other (list :start tf-lq-end :end tf-lq-end))
         (raw (vector (tf-lq-item upper) (list :uri upper :range reversed)
                      (list :targetUri upper :targetSelectionRange other)
                      (tf-lq-item broken) (tf-lq-item broken)
                      (tf-lq-item lower) (tf-lq-item upper)))
         (result (tf-lq-parse raw)))
    (should (= (cdr result) 3))
    (should (equal (mapcar #'traceforge-location-file (car result))
                   '("C:/A B.go" "C:/A B.go" "c:/a b.go" "C:/A B.go")))
    (should (equal (mapcar #'traceforge-location-start (car result))
                   '((1 . 5) (1 . 9) (1 . 5) (1 . 5))))))

(defmacro tf-lq-count-files (&rest body)
  "執行 BODY 時以 files 記錄每次進入 URI 驗證與解碼的原始字串，最新在前。"
  (declare (indent 0))
  `(let ((decode (symbol-function 'traceforge-lsp-query--file)) files)
     (cl-letf (((symbol-function 'traceforge-lsp-query--file)
                (lambda (uri) (push uri files) (funcall decode uri))))
       ,@body)))

(ert-deftest tf-lq-reuse-many ()
  "同檔 500 處只解碼一次，每處保留自己的起點。"
  (tf-lq-count-files
    (let ((raw (make-vector 500 nil)))
      (dotimes (line 500)
        (let ((pos (list :line line :character 0)))
          (aset raw line (list :uri (copy-sequence tf-lq-uri) :range (list :start pos :end pos)))))
      (let ((parsed (tf-lq-parse raw)))
        (should (zerop (cdr parsed)))
        (should (equal files (list tf-lq-uri)))
        (should (equal (mapcar (lambda (item) (car (traceforge-location-start item))) (car parsed))
                       (number-sequence 0 499)))
        (should (cl-every (lambda (item) (equal tf-lq-path (traceforge-location-file item))) (car parsed)))))))

(ert-deftest tf-lq-reuse-last ()
  "只保留前一個有效 URI，換檔後回到原路徑仍須解碼。"
  (tf-lq-count-files
    (let* ((other "file:///D:/peer.go")
           (parsed (tf-lq-parse (vector (tf-lq-item) (tf-lq-item) (tf-lq-item other) (tf-lq-item)))))
      (should (equal files (list tf-lq-uri other tf-lq-uri)))
      (should (equal (mapcar #'traceforge-location-file (car parsed))
                     (list tf-lq-path tf-lq-path "D:/peer.go" tf-lq-path))))))

(ert-deftest tf-lq-reuse-case ()
  "URI 只有大小寫不同也重新解碼。"
  (tf-lq-count-files
    (let* ((lower (downcase tf-lq-uri))
           (parsed (tf-lq-parse (vector (tf-lq-item) (tf-lq-item lower)))))
      (should (equal files (list lower tf-lq-uri)))
      (should (equal (mapcar #'traceforge-location-file (car parsed))
                     (list tf-lq-path (downcase tf-lq-path)))))))

(ert-deftest tf-lq-reuse-skip ()
  "無效範圍與壞 URI 各略過一筆，後續連結仍使用自己的選取範圍。"
  (tf-lq-count-files
    (let* ((bad "file:///D:/%ff") (point (list :start tf-lq-end :end tf-lq-end))
           (link (list :targetUri tf-lq-uri :targetSelectionRange point))
           (raw (vector (tf-lq-item) (list :uri tf-lq-uri :range nil) (tf-lq-item bad) link))
           (result (tf-lq-parse raw)))
      (should (= 2 (cdr result)))
      (should (equal files (list bad tf-lq-uri)))
      (should (equal (mapcar #'traceforge-location-file (car result)) (list tf-lq-path tf-lq-path)))
      (should (equal (mapcar #'traceforge-location-start (car result)) '((1 . 5) (1 . 9)))))))

(ert-deftest tf-lq-reuse-reset ()
  "兩次解析同一份回覆仍各自核對 URI。"
  (tf-lq-count-files
    (let ((raw (vector (tf-lq-item))))
      (should (equal (tf-lq-parse raw) (tf-lq-parse raw)))
      (should (equal files (list tf-lq-uri tf-lq-uri))))))

(ert-deftest tf-lq-locations-order ()
  "混合回應依原順序保留有效項目及重複項目，不修改原始輸入。"
  (let* ((link '(:targetUri "file:///D:/other.go"
                 :targetSelectionRange (:start (:line 0 :character 0) :end (:line 1 :character 0))))
         (raw (vector nil (tf-lq-item) "skip" link 17 '(invalid) (tf-lq-item)
                      (tf-lq-item "file:///C:/a?b") (list :targetUri tf-lq-uri)))
         (original (copy-tree raw t))
         (result (tf-lq-parse raw)))
    (should (= (cdr result) 6))
    (should (equal (mapcar #'traceforge-location-file (car result))
                   (list tf-lq-path "D:/other.go" tf-lq-path)))
    (should (equal raw original))))

(ert-deftest tf-lq-locations-malformed ()
  "無有效目標和查無目標有不同結果。"
  (dolist (item '(3 "test" t (:uri) (:uri "file:///C:/x") (:uri . 1)))
    (tf-lq-invalid item 1))
  (tf-lq-invalid (vector nil 3 "file:///C:/a") 3))

(ert-deftest tf-lq-locations-uri ()
  "拒絕非檔案、遠端、非絕對位置、無效區段或編碼。"
  (dolist (uri tf-lq-bad-uris)
    (ert-info ((format "URI %S" uri))
      (tf-lq-invalid (list :uri uri :range tf-lq-range) 1))))

(ert-deftest tf-lq-locations-bounds ()
  "允許極值、空範圍、跨行終點在較小欄位。"
  (let ((last (list :line tf-lq-limit :character tf-lq-limit)))
    (dolist (range (list (list :start last :end last)
                         '(:start (:line 0 :character 7) :end (:line 1 :character 0))))
      (let ((result (tf-lq-parse (list :uri tf-lq-uri :range range))))
        (should (equal (traceforge-location-start (caar result))
                       (cons (plist-get (plist-get range :start) :line)
                             (plist-get (plist-get range :start) :character))))
        (should (zerop (cdr result)))))))

(ert-deftest tf-lq-locations-bad-range ()
  "拒絕缺值、負數、非整數、超界或終點在起點之前的範圍。"
  (dolist (range '(nil 9 "range" (:start 0 :end 0)
                   (:start (:line 1 :character 0))
                   (:start (:line 0 :character -1) :end (:line 1 :character 0))
                   (:start (:line 0 :character 0) :end (:line 1.0 :character 2))
                   (:start (:line 0 :character 0) :end (:line 2))
                   (:start (:line "1" :character 2) :end (:line 2 :character 0))
                   (:start (:line 1 :character 2) :end (:line 1 :character 1))
                   (:start (:line 1 :character 0) :end (:line 0 :character 5))
                   (:start (:line 0 :character 0) :end (:line 2147483648 :character 0))
                   (:start (:line 0 :character 0) :end (:line 1 :character 2147483648))))
    (tf-lq-invalid (list :uri tf-lq-uri :range range) 1)))

(ert-deftest tf-lq-locations-local ()
  "不查詢磁碟與服務，也不展開成檔案系統長名。"
  (let ((forbid (lambda (&rest _) (ert-fail "解析不應存取磁碟或服務")))
        (item (tf-lq-item "file:///Z:/不存在/未儲存.go")))
    (cl-letf (((symbol-function 'file-exists-p) forbid)
              ((symbol-function 'file-attributes) forbid)
              ((symbol-function 'file-regular-p) forbid)
              ((symbol-function 'w32-long-file-name) forbid)
              ((symbol-function 'eglot-current-server) forbid))
      (should (equal (traceforge-location-file (caar (tf-lq-parse item)))
                     "Z:/不存在/未儲存.go")))))

(defconst tf-lq-class-uri "jdt://contents/java.base/java.lang/String.java?x%3D1#v"
  "由 Java 回傳且須保留原文的 URI。")

(defun tf-lq-class ()
  "使用目前的測試查詢情境要求類別內容。"
  (traceforge-lsp-query-class tf-lq-class-uri #'tf-lq-resolve #'tf-lq-receiver))

(ert-deftest tf-lq-class-wire ()
  "僅傳入原始 URI，保留文件同步和原始編碼，不詢問位置或標準能力。"
  (tf-lq
    (let ((eglot-move-to-linepos-function #'eglot-move-to-utf-8-linepos))
      (cl-letf (((symbol-function 'eglot-server-capable) (lambda (&rest _) (error "多餘的能力查詢")))
                ((symbol-function 'eglot--TextDocumentPositionParams) (lambda () (error "多餘的位置"))))
        (should (eq t (tf-lq-class)))))
    (pcase-let ((`(,server ,method ,params ,options ,sync) (car tf-lq-sent)))
      (should (eq server tf-lq-server))
      (should (eq method :java/classFileContents))
      (should (equal params (list :uri tf-lq-class-uri)))
      (should (equal (plist-get options :timeout) tf-lq-time))
      (should (equal sync (reverse tf-lq-docs))))
    (tf-lq-call (car tf-lq-sent) :success-fn "class String {}")
    (tf-lq-call (car tf-lq-sent) :error-fn tf-lq-error)
    (should (equal tf-lq-received (list (list file "class String {}" #'eglot-move-to-utf-8-linepos nil))))
    (tf-lq-clear)))

(ert-deftest tf-lq-class-invalid ()
  "不以非類別位置或無效接收者取消既有查詢。"
  (tf-lq
    (tf-lq-ask)
    (dolist (uri '(nil 1 "" "file:///C:/A.java" "jdt://not-contents/X" "jdt://contents/"))
      (should-error (traceforge-lsp-query-class uri #'tf-lq-resolve #'tf-lq-receiver)
                    :type 'wrong-type-argument))
    (should-error (traceforge-lsp-query-class tf-lq-class-uri nil #'tf-lq-receiver)
                  :type 'wrong-type-argument)
    (should-error (traceforge-lsp-query-class tf-lq-class-uri #'tf-lq-resolve t)
                  :type 'wrong-type-argument)
    (should-not tf-lq-notes)
    (should-not tf-lq-received)
    (should (= 1 (length tf-lq-sent)))
    (tf-lq-complete)
    (should tf-lq-received)
    (tf-lq-clear)))

(ert-deftest tf-lq-class-timeout ()
  "逾時只通知一次，晚到的內容無效。"
  (tf-lq
    (should (tf-lq-class))
    (tf-lq-call (car tf-lq-sent) :timeout-fn)
    (tf-lq-call (car tf-lq-sent) :success-fn "too late")
    (should (equal tf-lq-received (list (list file nil nil "類別原始碼查詢逾時"))))
    (tf-lq-cancelled)
    (tf-lq-clear)))

(ert-deftest tf-lq-class-replaced ()
  "類別要求與普通要求可以相互取代。"
  (tf-lq
    (tf-lq-ask)
    (should (tf-lq-class))
    (tf-lq-cancelled)
    (tf-lq-ask)
    (should (equal (car tf-lq-notes) (list tf-lq-server tf-lq-cancel '(:id 2))))
    (tf-lq-call (nth 1 tf-lq-sent) :success-fn "stale")
    (should-not tf-lq-received)
    (tf-lq-complete)
    (should (= 1 (length tf-lq-received)))
    (tf-lq-clear)))

(ert-deftest tf-lq-class-denied ()
  "信任已撤銷時不送出類別要求。"
  (tf-lq
    (traceforge-trust-update (list (cons root 'preview)))
    (should-not (tf-lq-class))
    (should-not tf-lq-sent)
    (should (equal tf-lq-received (list (list file nil nil "工作台尚未信任此專案"))))
    (tf-lq-clear)))

(ert-deftest tf-lq-class-error ()
  "錯誤保留服務原文，忽略同一筆的遲到內容。"
  (tf-lq
    (should (tf-lq-class))
    (tf-lq-call (car tf-lq-sent) :error-fn tf-lq-error)
    (tf-lq-call (car tf-lq-sent) :success-fn "stale")
    (should (equal tf-lq-received (list (list file nil nil tf-lq-error))))
    (tf-lq-clear)))

(defconst tf-lq-hidden '(:renameProvider :executeCommandProvider :codeActionProvider)
  "未手動查詢時應忽略的能力。")
(defconst tf-lq-action "java.project.getSettings" "Java 來源查詢允許的唯一命令。")
(defconst tf-lq-roots-key "org.eclipse.jdt.ls.core.sourcePaths" "來源根設定鍵。")
(defconst tf-lq-name "新名稱" "改名要求的輸入。")
(defconst tf-lq-prepare '(:prepareProvider t :workDoneProgress t) "具備範圍查詢的改名服務。")
(defconst tf-lq-commands (vector "other" tf-lq-action) "有多條命令可用的服務。")
(defconst tf-lq-capable (symbol-function 'eglot-server-capable) "使用 Eglot 真實的能力查詢。")

(defmacro tf-lq-providers (&rest body)
  "用原生 Eglot 核對模擬能力。BODY 可改變 provider 和 commands。"
  (declare (indent 0))
  `(tf-lq
     (let ((provider tf-lq-prepare) (commands tf-lq-commands) seen
           (eglot-ignored-server-capabilities (copy-sequence tf-lq-hidden)))
       (cl-letf (((symbol-function 'eglot--current-server-or-lose) (lambda () tf-lq-server))
                 ((symbol-function 'eglot--capabilities)
                  (lambda (server)
                    (should (eq server tf-lq-server))
                    (push (copy-sequence eglot-ignored-server-capabilities) seen)
                    (append (unless (eq provider 'absent) (list :renameProvider provider :codeActionProvider provider))
                            (list :executeCommandProvider (list :commands commands)
                                  :definitionProvider t :hoverProvider t))))
                 ((symbol-function 'eglot-server-capable) tf-lq-capable))
         ,@body)
       (should (equal eglot-ignored-server-capabilities tf-lq-hidden)))))

(defun tf-lq-rename (name)
  "向目前分頁要求 NAME 的修改建議。"
  (traceforge-lsp-query-rename name #'tf-lq-resolve #'tf-lq-receiver))

(defun tf-lq-roots ()
  "在目前分頁要求 Java 來源目錄。"
  (traceforge-lsp-query-java-roots #'tf-lq-resolve #'tf-lq-receiver))

(defun tf-lq-deliver (method params raw)
  "核對 METHOD 和 PARAMS，交付 RAW 後不接受遲到的錯誤。"
  (should (= 1 (length tf-lq-sent)))
  (pcase-let ((`(,server ,actual ,args ,opts ,synced) (car tf-lq-sent)))
    (should (eq server tf-lq-server))
    (should (eq actual method))
    (should (equal-including-properties args params))
    (should (equal synced (reverse tf-lq-docs)))
    (should (equal (plist-get opts :timeout) tf-lq-time)))
  (tf-lq-call (car tf-lq-sent) :success-fn raw)
  (tf-lq-call (car tf-lq-sent) :error-fn tf-lq-error)
  (should (equal tf-lq-received (list (list (current-buffer) raw tf-lq-code nil))))
  (tf-lq-clear))

(ert-deftest tf-lq-prepare-wire ()
  "範圍要求只帶文件與游標，保留原始範圍與占位文字。"
  (tf-lq-providers
    (let ((eglot-move-to-linepos-function tf-lq-code))
      (should (tf-lq-request 'prepareRename)))
    (should (equal seen (list (remq :renameProvider tf-lq-hidden))))
    (tf-lq-deliver :textDocument/prepareRename tf-lq-position
                   (list :range tf-lq-range :placeholder "Greet"))))

(ert-deftest tf-lq-prepare-empty ()
  "查無範圍仍交付成功的空值和編碼。"
  (tf-lq-providers
    (should (tf-lq-request 'prepareRename))
    (tf-lq-call (car tf-lq-sent) :success-fn nil)
    (should (equal tf-lq-received (list (list file nil eglot-move-to-linepos-function nil))))
    (tf-lq-clear)))

(defun tf-lq-no-wire (name)
  "確認沒有同步或送出要求，並收到 NAME 的不支援提示。"
  (let ((reason (format "語言服務不支援%s查詢" name)))
    (should (equal tf-lq-received (list (list (current-buffer) nil nil reason)))))
  (should-not (or tf-lq-sync tf-lq-sent))
  (tf-lq-clear))

(ert-deftest tf-lq-prepare-unsupported ()
  "只有改名能力或明確關閉準備能力，均不能要求範圍。"
  (tf-lq-providers
    (dolist (value '(absent nil :json-false t (:workDoneProgress t) (:prepareProvider :json-false)))
      (setq provider value tf-lq-received nil)
      (should-not (tf-lq-request 'prepareRename))
      (tf-lq-no-wire "重新命名範圍"))))

(ert-deftest tf-lq-rename-wire ()
  "改名建議只取純文字新名稱，不改寫原始位置或目標文件。"
  (tf-lq-providers
    (let ((position (copy-tree tf-lq-position))
          (original (buffer-string)) (other (with-current-buffer peer (buffer-string)))
          (raw '(:documentChanges [(:textDocument (:version 0) :edits [])])))
      (cl-letf (((symbol-function 'eglot--TextDocumentPositionParams) (lambda () position)))
        (let ((eglot-move-to-linepos-function tf-lq-code))
          (should (tf-lq-rename (propertize tf-lq-name 'face 'bold)))))
      (should (equal position tf-lq-position))
      (should (equal seen (list (remq :renameProvider tf-lq-hidden))))
      (tf-lq-deliver :textDocument/rename (append tf-lq-position (list :newName tf-lq-name)) raw)
      (should-not (text-properties-at 0 (plist-get (nth 2 (car tf-lq-sent)) :newName)))
      (should (equal original (buffer-string)))
      (should (equal other (with-current-buffer peer (buffer-string))))
      (should-not (or (buffer-modified-p file) (buffer-modified-p peer))))))

(ert-deftest tf-lq-rename-only ()
  "只宣告布林真時可直接查詢改名建議。"
  (tf-lq-providers
    (setq provider t)
    (should (tf-lq-rename tf-lq-name))
    (tf-lq-complete)
    (should (eq (nth 1 (car tf-lq-received)) tf-lq-result))
    (tf-lq-clear)))

(ert-deftest tf-lq-rename-empty-provider ()
  "改名能力為空物件時可以要求建議。"
  (tf-lq-providers
    (setq provider nil)
    (should (tf-lq-rename tf-lq-name))
    (tf-lq-complete)
    (should (eq (nth 1 (car tf-lq-received)) tf-lq-result))
    (tf-lq-clear)))

(ert-deftest tf-lq-rename-unsupported ()
  "未宣告改名能力或明確拒絕時不可送出要求。"
  (tf-lq-providers
    (dolist (value '(absent :json-false))
      (setq provider value tf-lq-received nil)
      (should-not (tf-lq-rename tf-lq-name))
      (tf-lq-no-wire "重新命名"))))

(ert-deftest tf-lq-rename-invalid ()
  "名稱無效時不取代原有要求，通用介面也不接受無參數的改名。"
  (tf-lq-providers
    (should (tf-lq-ask))
    (dolist (invalid '(nil 1 "" " " "x y" "x\ny" "x\ty" "x\0" "x\177" "x　y"))
      (should-error (tf-lq-rename invalid) :type 'wrong-type-argument))
    (should-error (tf-lq-request 'rename) :type 'wrong-type-argument)
    (should-not (or tf-lq-notes tf-lq-received))
    (should (= (length tf-lq-sent) 1))
    (tf-lq-complete)
    (should (eq (nth 1 (car tf-lq-received)) tf-lq-result))
    (tf-lq-clear)))

(ert-deftest tf-lq-rename-restored ()
  "原地輸入還原後才送出新要求，先同步還原的原文再取原游標。"
  (tf-lq-providers
    (let ((text (buffer-string)) (pos (point)) (modified (buffer-modified-p)) events)
      (insert tf-lq-name)
      (delete-region pos (point))
      (goto-char pos)
      (set-buffer-modified-p modified)
      (cl-letf (((symbol-function 'eglot--signal-textDocument/didChange)
                 (lambda ()
                   (when (eq file (current-buffer))
                     (push (list (buffer-string) (buffer-modified-p)) events))))
                ((symbol-function 'eglot--TextDocumentPositionParams)
                 (lambda () (push (point) events) tf-lq-position)))
        (should (tf-lq-rename tf-lq-name)))
      (should (equal events (list pos (list text modified))))
      (tf-lq-complete)
      (should tf-lq-received)
      (tf-lq-clear))))

(ert-deftest tf-lq-roots-wire ()
  "Java 只查目前檔的來源目錄，不讀游標或其他設定。"
  (tf-lq-providers
    (let ((major-mode 'java-mode)
          (uri (eglot-path-to-uri buffer-file-name)))
      (cl-letf (((symbol-function 'eglot--TextDocumentPositionParams)
                 (lambda () (error "不應要求位置"))))
        (let ((eglot-move-to-linepos-function tf-lq-code))
          (should (tf-lq-roots))))
      (should (equal seen (list (remq :executeCommandProvider tf-lq-hidden))))
      (tf-lq-deliver :workspace/executeCommand
                     (list :command tf-lq-action :arguments (vector uri (vector tf-lq-roots-key)))
                     '(:org.eclipse.jdt.ls.core.sourcePaths ["C:/src"])))))

(ert-deftest tf-lq-roots-language ()
  "即使服務提供該命令，也不能從 Python 發起。"
  (tf-lq-providers
    (let ((major-mode 'python-mode))
      (should-not (tf-lq-roots))
      (tf-lq-no-wire "Java 來源目錄"))))

(ert-deftest tf-lq-roots-command ()
  "服務未列出完整命令或以字串冒充陣列時不送出。"
  (tf-lq-providers
    (let ((major-mode 'java-mode))
      (dolist (value (list nil :json-false [] ["java.project.getSettingsX"] tf-lq-action))
        (setq commands value tf-lq-received nil)
        (should-not (tf-lq-roots))
        (tf-lq-no-wire "Java 來源目錄")))))

(ert-deftest tf-lq-rename-replaced ()
  "快速文件取代改名要求，先前的修改建議不再交付。"
  (tf-lq-providers
    (should (tf-lq-rename tf-lq-name))
    (should (tf-lq-request 'hover))
    (tf-lq-cancelled)
    (tf-lq-call (cadr tf-lq-sent) :success-fn tf-lq-result)
    (should-not tf-lq-received)
    (tf-lq-complete)
    (should (= 1 (length tf-lq-received)))
    (tf-lq-clear)))

(ert-deftest tf-lq-rename-stale ()
  "送出後曾經編輯，即使游標還在原處也不得交付修改建議。"
  (tf-lq-providers
    (should (tf-lq-rename tf-lq-name))
    (save-excursion (insert "x"))
    (tf-lq-complete)
    (should-not tf-lq-received)
    (tf-lq-clear)))

(ert-deftest tf-lq-roots-stale ()
  "查詢 Java 來源期間撤銷信任，遲到的目錄不交付。"
  (tf-lq-providers
    (let ((major-mode 'java-mode))
      (should (tf-lq-roots))
      (traceforge-trust-update (list (cons root 'preview)))
      (tf-lq-complete)
      (should-not tf-lq-received)
      (tf-lq-clear))))

(ert-deftest tf-lq-edit-untrusted ()
  "安全預覽不取得服務或發送任何改名或來源查詢。"
  (tf-lq-providers
    (traceforge-trust-update (list (cons root 'preview)))
    (let ((major-mode 'java-mode))
      (cl-letf (((symbol-function 'tf-lq-resolve) (lambda () (error "不應取得服務"))))
        (should-not (tf-lq-rename tf-lq-name))
        (should-not (tf-lq-roots))
        (should-not (tf-lq-request 'prepareRename))))
    (should (equal tf-lq-received (make-list 3 (list file nil nil "工作台尚未信任此專案"))))
    (should-not (or seen tf-lq-sync tf-lq-sent))
    (tf-lq-clear)))

(ert-deftest tf-lq-edit-invalid ()
  "專用介面也先驗證兩個函式，通用介面不接受任意命令。"
  (tf-lq
    (should (tf-lq-ask))
    (should-error (traceforge-lsp-query-rename tf-lq-name nil #'tf-lq-receiver) :type 'wrong-type-argument)
    (should-error (traceforge-lsp-query-rename tf-lq-name #'tf-lq-resolve t) :type 'wrong-type-argument)
    (should-error (traceforge-lsp-query-java-roots nil #'tf-lq-receiver) :type 'wrong-type-argument)
    (should-error (traceforge-lsp-query-java-roots #'tf-lq-resolve t) :type 'wrong-type-argument)
    (should-error (tf-lq-request 'executeCommand) :type 'wrong-type-argument)
    (should-not (or tf-lq-notes tf-lq-received))
    (tf-lq-complete)
    (should tf-lq-received)
    (tf-lq-clear)))

(ert-deftest tf-lq-edit-error ()
  "原樣保留服務拒絕改名的錯誤，只交付一次。"
  (tf-lq-providers
    (should (tf-lq-rename tf-lq-name))
    (tf-lq-call (car tf-lq-sent) :error-fn tf-lq-error)
    (tf-lq-complete)
    (should (equal tf-lq-received (list (list file nil nil tf-lq-error))))
    (tf-lq-clear)))

(ert-deftest tf-lq-roots-timeout ()
  "來源目錄查詢逾時須附名稱並撤銷，遲到的回應無效。"
  (tf-lq-providers
    (let ((major-mode 'java-mode))
      (should (tf-lq-roots))
      (tf-lq-call (car tf-lq-sent) :timeout-fn)
      (tf-lq-complete)
      (should (equal tf-lq-received (list (list file nil nil "Java 來源目錄查詢逾時"))))
      (tf-lq-cancelled)
      (tf-lq-clear))))

(ert-deftest tf-lq-prepare-cancel ()
  "明確撤銷後不可再交付原始範圍。"
  (tf-lq-providers
    (should (tf-lq-request 'prepareRename))
    (should (traceforge-lsp-query-cancel))
    (tf-lq-cancelled)
    (tf-lq-call (car tf-lq-sent) :success-fn tf-lq-range)
    (should-not tf-lq-received)
    (tf-lq-clear)))

(defvar tf-lq-lost nil "本次收到的失效通知。")

(defun tf-lq-lose ()
  "記錄失效通知發生時是否已有其他查詢。"
  (push (traceforge-lsp-query-active-p) tf-lq-lost))

(defun tf-lq-watch ()
  "要求查詢並觀察交付資格，回傳這次的專用取消函式。"
  (should (tf-lq-ask))
  (let ((cancel (traceforge-lsp-query-watch #'tf-lq-receiver #'tf-lq-lose)))
    (should (functionp cancel))
    cancel))

(defun tf-lq-drain ()
  "允許下一次事件通知失效。"
  (sleep-for 0.05))

(ert-deftest tf-lq-watch-functions ()
  "觀察者與結果接收者都必須是函式。"
  (should-error (traceforge-lsp-query-watch nil #'tf-lq-lose) :type 'wrong-type-argument)
  (should-error (traceforge-lsp-query-watch #'tf-lq-receiver nil) :type 'wrong-type-argument))

(ert-deftest tf-lq-watch-inactive ()
  "不存在或已交付的查詢都無法登記。"
  (tf-lq
    (should-not (traceforge-lsp-query-watch #'tf-lq-receiver #'tf-lq-lose))
    (tf-lq-ask)
    (tf-lq-complete)
    (should-not (traceforge-lsp-query-watch #'tf-lq-receiver #'tf-lq-lose))))

(ert-deftest tf-lq-watch-identity ()
  "只接受原接收者本人，不能對包裝過的函式登記。"
  (tf-lq
    (let ((receive (lambda (&rest args) (apply #'tf-lq-receiver args))))
      (tf-lq-ask receive)
      (should-not (traceforge-lsp-query-watch #'tf-lq-receiver #'tf-lq-lose))
      (should (functionp (traceforge-lsp-query-watch receive #'tf-lq-lose)))
      (tf-lq-complete))))

(ert-deftest tf-lq-watch-duplicate ()
  "第二次登記無效，第一位觀察者仍可收到通知。"
  (tf-lq
    (let (tf-lq-lost)
      (tf-lq-watch)
      (should-not (traceforge-lsp-query-watch #'tf-lq-receiver #'ignore))
      (traceforge-lsp-query-cancel)
      (tf-lq-drain)
      (should (equal tf-lq-lost '(nil))))))

(defmacro tf-lq-delivered (name description &rest body)
  "以 NAME 和 DESCRIPTION 確認 BODY 已交付結果，不再通知失效。"
  (declare (indent 2))
  `(ert-deftest ,name ()
     ,description
     (tf-lq
       (let (tf-lq-lost (cancel (tf-lq-watch)))
         ,@body
         (tf-lq-drain)
         (should (length= tf-lq-received 1))
         (should-not tf-lq-lost)
         (should-not (funcall cancel))
         (tf-lq-clear)))))

(tf-lq-delivered tf-lq-watch-success "已交付成功結果。" (tf-lq-complete))
(tf-lq-delivered tf-lq-watch-error "已交付服務錯誤。"
  (tf-lq-call (car tf-lq-sent) :error-fn tf-lq-error))
(tf-lq-delivered tf-lq-watch-timeout "已交付逾時原因。"
  (tf-lq-call (car tf-lq-sent) :timeout-fn))

(defmacro tf-lq-dropped (name description &rest body)
  "以 NAME 和 DESCRIPTION 確認 BODY 撤銷交付後只通知失效一次。"
  (declare (indent 2))
  `(ert-deftest ,name ()
     ,description
     (tf-lq
       (let (tf-lq-lost)
         (tf-lq-watch)
         ,@body
         (should-not tf-lq-lost)
         (tf-lq-complete)
         (tf-lq-call (car tf-lq-sent) :timeout-fn)
         (tf-lq-drain)
         (should (equal tf-lq-lost '(nil)))
         (should-not tf-lq-received)
         (tf-lq-clear)))))

(tf-lq-dropped tf-lq-watch-global "全域取消後通知。" (traceforge-lsp-query-cancel))
(tf-lq-dropped tf-lq-watch-command "命令後發現游標已移動。"
  (forward-char) (run-hooks 'post-command-hook))
(tf-lq-dropped tf-lq-watch-invalid "直到收到回覆才發現服務已更換。"
  (setq tf-lq-now 'another) (tf-lq-complete))
(tf-lq-dropped tf-lq-watch-expired "直到逾時才發現服務已中斷。"
  (setq tf-lq-live nil) (tf-lq-call (car tf-lq-sent) :timeout-fn))

(ert-deftest tf-lq-watch-replaced ()
  "新查詢沿用同一接收者也不會被舊取消函式撤銷。"
  (tf-lq
    (let (tf-lq-lost (cancel (tf-lq-watch)))
      (tf-lq-ask)
      (should-not tf-lq-lost)
      (tf-lq-drain)
      (should (equal tf-lq-lost '(t)))
      (should-not (funcall cancel))
      (tf-lq-call (cadr tf-lq-sent) :success-fn tf-lq-result)
      (should (traceforge-lsp-query-active-p))
      (tf-lq-complete)
      (should (length= tf-lq-received 1))
      (tf-lq-clear))))

(ert-deftest tf-lq-watch-own ()
  "自行取消只通知伺服器一次，不通知結果或失效。"
  (tf-lq
    (let (tf-lq-lost (cancel (tf-lq-watch)))
      (should (eq t (funcall cancel)))
      (should-not (funcall cancel))
      (tf-lq-complete)
      (tf-lq-drain)
      (should (equal tf-lq-notes (list (list tf-lq-server tf-lq-cancel '(:id 1)))))
      (should-not tf-lq-lost)
      (should-not tf-lq-received)
      (tf-lq-clear))))

(ert-deftest tf-lq-watch-queued ()
  "專用取消可阻止排入的通知，不能取消後來的查詢。"
  (tf-lq
    (let (tf-lq-lost (cancel (tf-lq-watch)))
      (tf-lq-ask)
      (should-not (funcall cancel))
      (tf-lq-drain)
      (should-not tf-lq-lost)
      (should (traceforge-lsp-query-active-p))
      (tf-lq-complete)
      (should (length= tf-lq-received 1)))))

(ert-deftest tf-lq-watch-broken ()
  "失效通知報錯時顯示原因，不中斷新查詢。"
  (tf-lq
    (let (reported)
      (tf-lq-ask)
      (should (traceforge-lsp-query-watch #'tf-lq-receiver (lambda () (error "%s" tf-lq-broken))))
      (cl-letf (((symbol-function 'message)
                 (lambda (fmt &rest args)
                   (when (and fmt (string-search tf-lq-broken (apply #'format fmt args)))
                     (setq reported t)))))
        (tf-lq-ask)
        (tf-lq-drain))
      (should reported)
      (tf-lq-complete)
      (should (length= tf-lq-received 1)))))

(defconst tf-lq-fix '(:title "匯入 List" :kind "quickfix" :data (:pid "1" :rid "3"))
  "需要解析的原始建議。")
(defconst tf-lq-diagnostic '(:code 11 :message "缺少匯入" :data (:arguments ["List"]))
  "傳送時必須保留資料的診斷。")

(defmacro tf-lq-actions (&rest body)
  "用原生 Flymake 診斷和 Eglot 的範圍、能力、版本篩選執行 BODY。"
  (declare (indent 0))
  `(tf-lq-providers
     (let ((eglot--docver 7)
           (eglot-current-linepos-function #'eglot-utf-8-linepos)
           (eglot-move-to-linepos-function tf-lq-code)
           (transient-mark-mode t))
       (setq provider '(:resolveProvider t))
       (goto-char 4)
       ,@body)))

(defun tf-lq-diag (beg end version)
  "在 BEG 到 END 加入版本 VERSION 的診斷。"
  (let* ((data (list (cons 'eglot-lsp-diag tf-lq-diagnostic) (cons 'eglot--doc-version version)))
         (diag (flymake-make-diagnostic (current-buffer) beg end :error "缺少匯入" data)))
    (setf (flymake--diag-backend diag) #'eglot-flymake-backend)
    (overlay-put (make-overlay beg end) 'flymake-diagnostic diag)
    diag))

(defmacro tf-lq-expect-actions (start end diagnostics)
  "核對第一行 START 到 END 的修正要求與 DIAGNOSTICS，不執行回覆內的命令。"
  (let ((args (make-symbol "args")))
    `(let ((,args (list :textDocument (eglot--TextDocumentIdentifier)
                        :range (list :start (list :line 0 :character ,start)
                                     :end (list :line 0 :character ,end))
                        :context (list :diagnostics ,diagnostics :only ["quickfix"] :triggerKind 1))))
       (should (tf-lq-request 'quickfix))
       (should (equal seen (list (remq :codeActionProvider tf-lq-hidden))))
       (should (equal eglot-ignored-server-capabilities tf-lq-hidden))
       (tf-lq-deliver :textDocument/codeAction ,args [(:title "無編輯" :command "never")]))))

(defun tf-lq-line-raw (start end &optional severity)
  "以原始行欄 START 至 END 建立 SEVERITY 的診斷。"
  (let ((range (list :start (list :line (car start) :character (cdr start))
                     :end (list :line (car end) :character (cdr end)))))
    (append (list :range range :message "缺少匯入" :data '(:arguments ["List"]))
            (when severity (list :severity severity)))))

(defun tf-lq-line-put (beg end raw)
  "將 RAW 放到 BEG 至 END 的 Flymake 顯示範圍。"
  (let ((tf-lq-diagnostic raw))
    (tf-lq-diag beg end 7)))

(ert-deftest tf-lq-line-order ()
  "依欄位順序取前三個不同的錯誤，未附嚴重度也算錯誤。"
  (tf-lq-actions
    (goto-char 1)
    (let ((a (tf-lq-line-raw '(0 . 6) '(0 . 7)))
          (b (tf-lq-line-raw '(0 . 7) '(0 . 8) 1))
          (c (tf-lq-line-raw '(0 . 8) '(0 . 9)))
          (d (tf-lq-line-raw '(0 . 9) '(0 . 10))))
      (tf-lq-line-put 4 5 b)
      (tf-lq-line-put 6 7 d)
      (tf-lq-line-put 3 4 a)
      (tf-lq-line-put 5 6 c)
      (tf-lq-line-put 4 5 (copy-tree b))
      (should (equal (traceforge-lsp-query-line-errors) (list a b c)))
      (should (= (point) 1))
      (should-not tf-lq-sent))))

(ert-deftest tf-lq-line-scope ()
  "只取本行起始的錯誤，縮限後仍採絕對行號。"
  (tf-lq-actions
    (let ((prev (tf-lq-line-raw '(0 . 9) '(1 . 3)))
          (next (tf-lq-line-raw '(1 . 9) '(2 . 3))))
      (tf-lq-line-put 6 9 prev)
      (tf-lq-line-put 13 16 next)
      (goto-char 11)
      (narrow-to-region 8 15)
      (should (equal (traceforge-lsp-query-line-errors) (list next)))
      (should (equal (list (point-min) (point-max) (point)) '(8 15 11))))))

(ert-deftest tf-lq-line-end ()
  "行尾零長度錯誤保留原始範圍，不包含下一行。"
  (tf-lq-actions
    (let ((raw (tf-lq-line-raw '(0 . 10) '(0 . 10) 1)))
      (tf-lq-line-put 7 8 raw)
      (tf-lq-line-put 8 9 (tf-lq-line-raw '(1 . 0) '(1 . 3)))
      (should (equal (traceforge-lsp-query-line-errors) (list raw))))))

(ert-deftest tf-lq-line-last ()
  "追溯 Eglot 標在前一行的末行錯誤，略過前文真正的錯誤。"
  (dolist (text '("abc\n" "abc\n\n   "))
    (tf-lq-actions
      (erase-buffer)
      (insert text)
      (let* ((origin (point)) (pos (cons (1- (line-number-at-pos)) (current-column)))
             (raw (tf-lq-line-raw pos pos 1))
             (expected (copy-tree raw))
             (diag (eglot--flymake-make-diag raw 7 (cons origin origin))))
        (setf (flymake--diag-backend diag) #'eglot-flymake-backend)
        (flymake--highlight-line diag)
        (tf-lq-line-put (line-beginning-position 0) (line-beginning-position)
                        (tf-lq-line-raw (cons (1- (car pos)) 0) (cons (car pos) 0)))
        (should (equal (traceforge-lsp-query-line-errors) (list expected)))
        (should (= (point) origin))))))

(ert-deftest tf-lq-line-caret ()
  "游標或左鄰錯誤阻止補查，游標有警告時不再檢查左鄰。"
  (tf-lq-actions
    (let ((left (tf-lq-line-raw '(0 . 6) '(0 . 7)))
          (right (tf-lq-line-raw '(0 . 9) '(0 . 10))))
      (tf-lq-line-put 6 7 right)
      (tf-lq-line-put 3 4 left)
      (should-not (traceforge-lsp-query-line-errors))
      (tf-lq-line-put 4 5 (tf-lq-line-raw '(0 . 7) '(0 . 8) 2))
      (should (equal (traceforge-lsp-query-line-errors) (list left right)))
      (goto-char 6)
      (should-not (traceforge-lsp-query-line-errors)))))

(ert-deftest tf-lq-line-selection ()
  "有效選區只查選區本身。"
  (tf-lq-actions
    (tf-lq-line-put 1 2 (tf-lq-line-raw '(0 . 0) '(0 . 3)))
    (push-mark 6 t t)
    (should-not (traceforge-lsp-query-line-errors))
    (should (use-region-p))))

(ert-deftest tf-lq-line-invalid ()
  "排除非錯誤、舊版本、其他後端與無效範圍。"
  (tf-lq-actions
    (let ((tf-lq-diagnostic (tf-lq-line-raw '(0 . 0) '(0 . 3))))
      (tf-lq-diag 1 2 6)
      (setf (flymake--diag-backend (tf-lq-diag 1 2 7)) #'ignore))
    (dolist (severity '(0 2 3 4 "1"))
      (tf-lq-line-put 1 2 (tf-lq-line-raw '(0 . 0) '(0 . 3) severity)))
    (dolist (raw (list tf-lq-diagnostic (tf-lq-line-raw '(0 . 3) '(0 . 0))
                       (tf-lq-line-raw '(0 . -1) '(0 . 3))
                       (tf-lq-line-raw '(0 . 3) '(0 . 2147483648))))
      (tf-lq-line-put 1 2 raw))
    (should-not (traceforge-lsp-query-line-errors))))

(defun tf-lq-line-request (diag)
  "補查單筆 DIAG。"
  (traceforge-lsp-query-fix-error diag #'tf-lq-resolve #'tf-lq-receiver))

(ert-deftest tf-lq-line-request ()
  "中文及 emoji 後直接使用原始 UTF-8 範圍，游標不移位。"
  (tf-lq-actions
    (goto-char 3)
    (insert "😀")
    (goto-char 1)
    (let* ((raw (tf-lq-line-raw '(0 . 11) '(0 . 14) 1))
           (expected (list :textDocument (eglot--TextDocumentIdentifier)
                           :range (copy-tree (plist-get raw :range))
                           :context (list :diagnostics (vector (copy-tree raw))
                                          :only ["quickfix"] :triggerKind 1))))
      (tf-lq-line-put 5 8 raw)
      (should (equal (traceforge-lsp-query-line-errors) (list raw)))
      (should (tf-lq-line-request raw))
      (should (equal seen (list (remq :codeActionProvider tf-lq-hidden))))
      (tf-lq-deliver :textDocument/codeAction expected (vector tf-lq-fix))
      (should (= (point) 1)))))

(ert-deftest tf-lq-line-bad-input ()
  "錯誤以外的診斷或無效範圍不得取代現有查詢。"
  (tf-lq-actions
    (should (tf-lq-ask))
    (dolist (raw (list nil 1 [] tf-lq-diagnostic (tf-lq-line-raw '(0 . 0) '(0 . 3) 2)
                       (tf-lq-line-raw '(0 . 3) '(0 . 0))))
      (should-error (tf-lq-line-request raw) :type 'wrong-type-argument))
    (tf-lq-deliver tf-lq-token tf-lq-position tf-lq-result)))

(ert-deftest tf-lq-line-lost ()
  "補查期間出現選區，捨棄遲到回覆。"
  (tf-lq-actions
    (let (lost)
      (should (tf-lq-line-request (tf-lq-line-raw '(0 . 0) '(0 . 3))))
      (should (traceforge-lsp-query-watch #'tf-lq-receiver (lambda () (setq lost t))))
      (push-mark 6 t t)
      (tf-lq-complete)
      (tf-lq-drain)
      (should lost)
      (should-not tf-lq-received)
      (tf-lq-clear))))

(ert-deftest tf-lq-line-failure ()
  "補查失敗時交付原始服務錯誤一次。"
  (tf-lq-actions
    (should (tf-lq-line-request (tf-lq-line-raw '(0 . 0) '(0 . 3))))
    (tf-lq-call (car tf-lq-sent) :error-fn tf-lq-error)
    (tf-lq-complete)
    (should (equal tf-lq-received (list (list file nil nil tf-lq-error))))
    (tf-lq-clear)))

(defun tf-lq-import-params (line column)
  "預期的整理匯入要求，檔尾在 LINE 行 COLUMN 欄。"
  (list :textDocument (eglot--TextDocumentIdentifier)
        :range (list :start '(:line 0 :character 0) :end (list :line line :character column))
        :context '(:diagnostics [] :only ["source.organizeImports"] :triggerKind 1)))

(ert-deftest tf-lq-import-full ()
  "即使有錯誤且只列出快速修正，也查詢全文，不讀診斷或執行命令。"
  (tf-lq-actions
    (setq provider '(:codeActionKinds ["quickfix"]))
    (tf-lq-diag 3 6 7)
    (cl-letf (((symbol-function 'eglot--flymake-sniff-diagnostics)
               (lambda (&rest _) (ert-fail "不應讀取診斷"))))
      (should (tf-lq-request 'organizeImports)))
    (should (equal seen (list (remq :codeActionProvider tf-lq-hidden))))
    (tf-lq-deliver :textDocument/codeAction (tf-lq-import-params 100 0)
                   [(:kind "source.organizeImports" :title "整理" :command (:command "never"))])))

(ert-deftest tf-lq-import-narrow ()
  "反向選區與暫時縮限不截短要求，不改變分頁狀態。"
  (tf-lq-actions
    (push-mark 12 t t)
    (narrow-to-region 3 16)
    (should (tf-lq-request 'organizeImports))
    (tf-lq-deliver :textDocument/codeAction (tf-lq-import-params 100 0) [])
    (should (use-region-p))
    (should (equal (list (point-min) (point-max) (point) (mark)) '(3 16 4 12)))))

(ert-deftest tf-lq-import-utf8 ()
  "只宣告布林能力也可查詢，未換行的中文檔尾以 UTF-8 計欄。"
  (tf-lq-actions
    (setq provider t)
    (goto-char (point-max))
    (insert "中文")
    (goto-char 1)
    (should (tf-lq-request 'organizeImports))
    (tf-lq-deliver :textDocument/codeAction (tf-lq-import-params 100 6) nil)))

(ert-deftest tf-lq-import-utf16 ()
  "末行含補充字元時以 UTF-16 計欄，保留服務的換算函式。"
  (tf-lq-actions
    (goto-char (point-max))
    (insert "中😀")
    (let ((eglot-current-linepos-function #'eglot-utf-16-linepos)
          (eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos))
      (should (tf-lq-request 'organizeImports))
      (should (equal (nth 2 (car tf-lq-sent)) (tf-lq-import-params 100 3)))
      (tf-lq-call (car tf-lq-sent) :success-fn nil)
      (should (equal tf-lq-received (list (list file nil #'eglot-move-to-utf-16-linepos nil))))
      (tf-lq-clear))))

(ert-deftest tf-lq-import-empty ()
  "空文件仍查詢零長範圍。"
  (tf-lq-actions
    (erase-buffer)
    (should (tf-lq-request 'organizeImports))
    (tf-lq-deliver :textDocument/codeAction (tf-lq-import-params 0 0) [])))

(ert-deftest tf-lq-import-unsupported ()
  "服務未宣告或關閉能力時，提示整理匯入不受支援。"
  (tf-lq-actions
    (dolist (value '(absent :json-false))
      (setq provider value tf-lq-received nil)
      (should-not (tf-lq-request 'organizeImports))
      (tf-lq-no-wire "整理匯入"))))

(ert-deftest tf-lq-import-mark-change ()
  "游標未動但選區改變時取消，遲到的回覆無效。"
  (tf-lq-actions
    (push-mark 7 t t)
    (should (tf-lq-request 'organizeImports))
    (set-mark 6)
    (run-hooks 'post-command-hook)
    (should (equal tf-lq-notes (list (list tf-lq-server tf-lq-cancel '(:id 1)))))
    (tf-lq-complete)
    (should-not tf-lq-received)
    (tf-lq-clear)))

(ert-deftest tf-lq-import-mark-toggle ()
  "交付前選區出現或消失，通知觀察者失效。"
  (dolist (active '(t nil))
    (tf-lq-actions
      (when active (push-mark 7 t t))
      (let (lost)
        (should (tf-lq-request 'organizeImports))
        (should (traceforge-lsp-query-watch #'tf-lq-receiver (lambda () (setq lost t))))
        (if active (deactivate-mark) (push-mark 7 t t))
        (tf-lq-complete)
        (tf-lq-drain)
        (should lost)
        (should-not tf-lq-received)
        (tf-lq-clear)))))

(ert-deftest tf-lq-fix-start ()
  "游標在診斷起點，真值能力足以查詢。"
  (tf-lq-actions
    (setq provider t)
    (tf-lq-diag 4 6 7)
    (tf-lq-expect-actions 7 7 (vector tf-lq-diagnostic))))

(ert-deftest tf-lq-fix-inside ()
  "游標在診斷內，允許未附版本的診斷。"
  (tf-lq-actions
    (forward-char)
    (tf-lq-diag 4 6 nil)
    (tf-lq-expect-actions 8 8 (vector tf-lq-diagnostic))))

(ert-deftest tf-lq-fix-end ()
  "緊接診斷終點仍附上診斷，要求不移位。"
  (tf-lq-actions
    (goto-char 6)
    (tf-lq-diag 4 6 7)
    (tf-lq-expect-actions 9 9 (vector tf-lq-diagnostic))))

(ert-deftest tf-lq-fix-neighbor ()
  "游標所在診斷優先，不合併左側診斷。"
  (tf-lq-actions
    (tf-lq-diag 4 6 7)
    (let ((tf-lq-diagnostic '(:message "左邊"))) (tf-lq-diag 1 4 7))
    (tf-lq-expect-actions 7 7 (vector tf-lq-diagnostic))))

(ert-deftest tf-lq-fix-after ()
  "終點後隔一字元不再附上診斷，空能力物件仍可查詢。"
  (tf-lq-actions
    (setq provider nil)
    (goto-char 7)
    (tf-lq-diag 4 6 7)
    (tf-lq-expect-actions 10 10 [])))

(ert-deftest tf-lq-fix-line ()
  "行首不取得上一行診斷。"
  (tf-lq-actions
    (forward-line)
    (tf-lq-diag 4 (point) 7)
    (should (tf-lq-request 'quickfix))
    (should (equal [] (plist-get (plist-get (caddar tf-lq-sent) :context) :diagnostics)))
    (tf-lq-complete)))

(ert-deftest tf-lq-fix-selection ()
  "反向選區採整段範圍，只附相交的診斷。"
  (tf-lq-actions
    (push-mark 7 t t)
    (tf-lq-diag 5 6 7)
    (tf-lq-diag 2 4 7)
    (tf-lq-expect-actions 7 10 (vector tf-lq-diagnostic))))

(ert-deftest tf-lq-fix-other ()
  "其他後端即使具有相同診斷資料也排除。"
  (tf-lq-actions
    (setf (flymake--diag-backend (tf-lq-diag 4 6 7)) 'other)
    (tf-lq-expect-actions 7 7 [])))

(ert-deftest tf-lq-fix-stale ()
  "同步推進來源版本後不帶舊診斷。"
  (tf-lq-actions
    (tf-lq-diag 4 6 7)
    (cl-letf (((symbol-function 'eglot--signal-textDocument/didChange)
               (lambda ()
                 (when (eq (current-buffer) file) (cl-incf eglot--docver))
                 (push (current-buffer) tf-lq-sync))))
      (tf-lq-expect-actions 7 7 []))
    (should (= 8 eglot--docver))))

(defun tf-lq-resolve-fix ()
  "要求解析原始建議。"
  (traceforge-lsp-query-resolve-action tf-lq-fix #'tf-lq-resolve #'tf-lq-receiver))

(ert-deftest tf-lq-fix-unsupported ()
  "未宣告或明確關閉能力時不查詢。"
  (tf-lq-actions
    (dolist (value '(absent :json-false))
      (setq provider value tf-lq-received nil)
      (should-not (tf-lq-request 'quickfix))
      (tf-lq-no-wire "快速修正"))))

(ert-deftest tf-lq-fix-resolve ()
  "明示支援解析時送出原項目並交付完整結果。"
  (tf-lq-actions
    (should (traceforge-lsp-query-can-resolve-p))
    (should (equal eglot-ignored-server-capabilities tf-lq-hidden))
    (should (tf-lq-resolve-fix))
    (should (equal seen (make-list 2 (remq :codeActionProvider tf-lq-hidden))))
    (tf-lq-deliver :codeAction/resolve (copy-tree tf-lq-fix)
                   (append tf-lq-fix '(:edit (:changes nil) :command (:command "never"))))))

(ert-deftest tf-lq-fix-no-resolve ()
  "解析需要明示能力，單有查詢能力不夠。"
  (tf-lq-actions
    (dolist (value '(absent :json-false nil t (:resolveProvider :json-false) (:resolveProvider 1)))
      (setq provider value tf-lq-received nil)
      (should-not (traceforge-lsp-query-can-resolve-p))
      (should-not (tf-lq-resolve-fix))
      (tf-lq-no-wire "解析修正"))))

(ert-deftest tf-lq-fix-invalid ()
  "非法解析參數保留既有要求。"
  (tf-lq-actions
    (should (tf-lq-ask))
    (dolist (value '(nil 1 [] "bad" (:title)))
      (should-error (traceforge-lsp-query-resolve-action value #'tf-lq-resolve #'tf-lq-receiver)
                    :type 'wrong-type-argument))
    (tf-lq-deliver tf-lq-token tf-lq-position tf-lq-result)))

(ert-deftest tf-lq-fix-mark-add ()
  "游標未動，回覆前出現選區，捨棄結果並通知失效。"
  (tf-lq-actions
    (let (lost)
      (should (tf-lq-request 'quickfix))
      (should (traceforge-lsp-query-watch #'tf-lq-receiver (lambda () (setq lost t))))
      (push-mark 6 t t)
      (tf-lq-complete)
      (tf-lq-drain)
      (should lost)
      (should-not tf-lq-received)
      (tf-lq-clear))))

(ert-deftest tf-lq-fix-mark-change ()
  "游標未動，選區另一端變動後發出取消。"
  (tf-lq-actions
    (push-mark 7 t t)
    (should (tf-lq-request 'quickfix))
    (set-mark 6)
    (run-hooks 'post-command-hook)
    (should (equal tf-lq-notes (list (list tf-lq-server tf-lq-cancel '(:id 1)))))
    (tf-lq-complete)
    (should-not tf-lq-received)
    (tf-lq-clear)))

(ert-deftest tf-lq-fix-mark-clear ()
  "解析期間選區消失也不交付。"
  (tf-lq-actions
    (push-mark 6 t t)
    (should (tf-lq-resolve-fix))
    (deactivate-mark)
    (tf-lq-complete)
    (should-not tf-lq-received)
    (tf-lq-clear)))

(ert-deftest tf-lq-fix-mark-other ()
  "一般位置查詢不因選區出現而失效。"
  (tf-lq-actions
    (should (tf-lq-ask))
    (push-mark 6 t t)
    (tf-lq-deliver tf-lq-token tf-lq-position tf-lq-result)))

(defconst tf-lq-indent '(:tabSize 4 :insertSpaces t) "縮排四個空格。")
(defconst tf-lq-tabs '(:tabSize 8 :insertSpaces :json-false) "使用定位字元。")
(defconst tf-lq-format-hidden
  '(:documentFormattingProvider :documentRangeFormattingProvider :documentOnTypeFormattingProvider)
  "預設不自動格式化。")

(defmacro tf-lq-formatting (&rest body)
  "以 Eglot 的能力檢查執行 BODY，預設兩種格式化均可用。"
  (declare (indent 0))
  `(tf-lq
     (let ((caps '(:documentFormattingProvider t :documentRangeFormattingProvider t))
           (eglot-ignored-server-capabilities (copy-sequence tf-lq-format-hidden))
           (eglot-current-linepos-function #'eglot-utf-8-linepos)
           (eglot-move-to-linepos-function tf-lq-code)
           (transient-mark-mode t) ignored)
       (goto-char 4)
       (cl-letf (((symbol-function 'eglot--current-server-or-lose) (lambda () tf-lq-server))
                 ((symbol-function 'eglot--capabilities)
                  (lambda (_) (setq ignored (copy-sequence eglot-ignored-server-capabilities)) caps))
                 ((symbol-function 'eglot-server-capable) tf-lq-capable))
         ,@body)
       (should (equal eglot-ignored-server-capabilities tf-lq-format-hidden)))))

(defun tf-lq-format-ask (&optional options)
  "以 OPTIONS 或預設四空格要求格式化。"
  (traceforge-lsp-query-format (or options tf-lq-indent) #'tf-lq-resolve #'tf-lq-receiver))

(ert-deftest tf-lq-format-whole ()
  "無選區時只解除全檔格式化的忽略，不帶位置、範圍與檔尾設定。"
  (tf-lq-formatting
    (setq caps '(:documentFormattingProvider (:workDoneProgress t)))
    (should (tf-lq-format-ask tf-lq-tabs))
    (should (equal ignored (remq :documentFormattingProvider tf-lq-format-hidden)))
    (tf-lq-deliver :textDocument/formatting
                   (list :textDocument (eglot--TextDocumentIdentifier) :options tf-lq-tabs) [])))

(defun tf-lq-format-region (start end)
  "確認選段要求的 START 和 END，原游標與選區都不變。"
  (let* ((before (list (point) (mark))) (range (list :start start :end end))
         (params (list :textDocument (eglot--TextDocumentIdentifier) :options tf-lq-indent :range range))
         (reply (vector (list :range range :newText "替換"))))
    (should (tf-lq-format-ask))
    (tf-lq-deliver :textDocument/rangeFormatting params reply)
    (should (use-region-p))
    (should (equal before (list (point) (mark))))))

(ert-deftest tf-lq-format-backward ()
  "游標在前、另一端在下一行中間。只檢查選段能力。"
  (tf-lq-formatting
    (setq caps '(:documentRangeFormattingProvider t))
    (push-mark 12 t t)
    (tf-lq-format-region '(:line 0 :character 7) '(:line 1 :character 8))
    (should (equal ignored (remq :documentRangeFormattingProvider tf-lq-format-hidden)))))

(ert-deftest tf-lq-format-next-line ()
  "正向選取停在下一行行首，要求止於前一行行尾。"
  (tf-lq-formatting
    (push-mark 1 t t)
    (goto-char 8)
    (tf-lq-format-region '(:line 0 :character 0) '(:line 0 :character 10))))

(ert-deftest tf-lq-format-end ()
  "跨行選取到檔尾空行。"
  (tf-lq-formatting
    (push-mark (point-max) t t)
    (tf-lq-format-region '(:line 0 :character 7) '(:line 99 :character 10))))

(ert-deftest tf-lq-format-newline ()
  "只選取換行，不可退成全檔要求。"
  (tf-lq-formatting
    (goto-char 7)
    (push-mark 8 t t)
    (should-not (tf-lq-format-ask))
    (should-not tf-lq-sent)
    (should (string-search "換行" (nth 3 (car tf-lq-received))))
    (should (equal (list (point) (mark)) '(7 8)))
    (tf-lq-clear)))

(ert-deftest tf-lq-format-utf16 ()
  "以協商的 UTF-16 換算中文及表情符號後的位置。"
  (tf-lq-formatting
    (goto-char 3)
    (insert "😀")
    (push-mark 6 t t)
    (let ((eglot-current-linepos-function #'eglot-utf-16-linepos)
          (eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos))
      (should (tf-lq-format-ask))
      (should (equal (plist-get (nth 2 (car tf-lq-sent)) :range)
                     '(:start (:line 0 :character 4) :end (:line 0 :character 6))))
      (tf-lq-call (car tf-lq-sent) :success-fn nil)
      (should (equal tf-lq-received (list (list file nil #'eglot-move-to-utf-16-linepos nil))))
      (tf-lq-clear))))

(ert-deftest tf-lq-format-no-range ()
  "只有全檔能力時不代替選段要求。"
  (tf-lq-formatting
    (setq caps '(:documentFormattingProvider t :documentRangeFormattingProvider :json-false))
    (push-mark 6 t t)
    (should-not (tf-lq-format-ask))
    (tf-lq-no-wire "選取範圍格式化")))

(ert-deftest tf-lq-format-no-whole ()
  "只有選段能力時不代替全檔要求。"
  (tf-lq-formatting
    (setq caps '(:documentRangeFormattingProvider t))
    (should-not (tf-lq-format-ask))
    (tf-lq-no-wire "全檔格式化")))

(ert-deftest tf-lq-format-options ()
  "縮排欄位無效、額外或重複時拒絕，不能取代已送出的要求。"
  (tf-lq-formatting
    (should (tf-lq-format-ask))
    (dolist (bad '(nil 4 [] (:tabSize 4) (:insertSpaces t) (:tabSize 0 :insertSpaces t)
                   (:tabSize -1 :insertSpaces t) (:tabSize 4.0 :insertSpaces t)
                   (:tabSize 2147483648 :insertSpaces t) (:tabSize 4 :insertSpaces nil)
                   (:tabSize 4 :insertSpaces "true") (:tabSize 4 :insertSpaces t :tabSize 8)
                   (:tabSize 4 :insertSpaces t :insertSpaces t)
                   (:tabSize 4 :insertSpaces t :trimFinalNewlines t)))
      (should-error (traceforge-lsp-query-format bad #'tf-lq-resolve #'tf-lq-receiver)
                    :type 'wrong-type-argument))
    (dolist (kind '(formatting rangeFormatting))
      (should-error (tf-lq-request kind) :type 'wrong-type-argument))
    (should-not tf-lq-notes)
    (tf-lq-deliver :textDocument/formatting
                   (list :textDocument (eglot--TextDocumentIdentifier) :options tf-lq-indent) nil)))

(ert-deftest tf-lq-format-maximum ()
  "接受寬度上界，選項次序不影響內容。"
  (tf-lq-formatting
    (should (tf-lq-format-ask '(:insertSpaces t :tabSize 2147483647)))
    (let ((options (plist-get (nth 2 (car tf-lq-sent)) :options)))
      (should (eq (plist-get options :insertSpaces) t))
      (should (= (plist-get options :tabSize) 2147483647)))
    (should (traceforge-lsp-query-cancel))))

(ert-deftest tf-lq-format-error ()
  "服務的錯誤原樣交付，遲到成功無效。"
  (tf-lq-formatting
    (should (tf-lq-format-ask))
    (tf-lq-call (car tf-lq-sent) :error-fn tf-lq-error)
    (tf-lq-complete)
    (should (equal tf-lq-received (list (list file nil nil tf-lq-error))))
    (tf-lq-clear)))

(ert-deftest tf-lq-format-timeout ()
  "逾時提示區分全檔與選段。"
  (tf-lq-formatting
    (dolist (name '("全檔格式化" "選取範圍格式化"))
      (should (tf-lq-format-ask))
      (tf-lq-call (car tf-lq-sent) :timeout-fn)
      (should (equal (nth 3 (car tf-lq-received)) (concat name "查詢逾時")))
      (tf-lq-clear)
      (push-mark 6 t t))))

(ert-deftest tf-lq-format-sync ()
  "同步時選區改變，不應送出要求。"
  (tf-lq-formatting
    (push-mark 6 t t)
    (cl-letf (((symbol-function 'eglot--signal-textDocument/didChange)
               (lambda () (when (eq file (current-buffer)) (set-mark 5)))))
      (should-not (tf-lq-format-ask)))
    (should-not (or tf-lq-sent tf-lq-received))
    (tf-lq-clear)))

(ert-deftest tf-lq-format-mark-add ()
  "全檔要求送出後才選取文字，不交付回覆。"
  (tf-lq-formatting
    (should (tf-lq-format-ask))
    (push-mark 6 t t)
    (tf-lq-complete)
    (should-not tf-lq-received)
    (tf-lq-clear)))

(ert-deftest tf-lq-format-mark-clear ()
  "選區消失後不交付。"
  (tf-lq-formatting
    (push-mark 6 t t)
    (should (tf-lq-format-ask))
    (deactivate-mark)
    (tf-lq-complete)
    (should-not tf-lq-received)
    (tf-lq-clear)))

(ert-deftest tf-lq-format-mark-change ()
  "選區終點改變時即撤銷，即使換算後仍是同一個要求範圍。"
  (tf-lq-formatting
    (push-mark 8 t t)
    (should (tf-lq-format-ask))
    (set-mark 7)
    (run-hooks 'post-command-hook)
    (should (equal tf-lq-notes (list (list tf-lq-server tf-lq-cancel '(:id 1)))))
    (tf-lq-complete)
    (should-not tf-lq-received)
    (tf-lq-clear)))

(defun tf-lq-run ()
  "在 Windows 原生工作台執行查詢測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil
        enable-local-variables nil enable-dir-local-variables nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (let ((stats (ert-run-tests-batch "^tf-lq-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-lq-run 95)
