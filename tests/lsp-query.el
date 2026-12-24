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
