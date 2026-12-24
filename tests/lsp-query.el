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
