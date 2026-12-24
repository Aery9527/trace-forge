;;; code-mereology-leaf: lisp/sd-leaf-completion.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-completion)
(defconst tf-cp-lazy (not (or (featurep 'company) (featurep 'eglot) (featurep 'posframe)))
  "補全模組單獨載入時不應建立套件或連線。")
(require 'eglot)

(defconst tf-cp-start "fmt.Pr" "游標左側的原文。")
(defconst tf-cp-tail "TAIL" "游標右側的原文。")
(defconst tf-cp-print "Print" "第一個補全項目。")
(defconst tf-cp-labels (list tf-cp-print "Printf" "Println") "基本補全清單的伺服器順序。")
(defconst tf-cp-project "demo" "測試用工作區名稱。")
(defvar tf-cp-messages nil "目前測試收到的請求和通知。")
(defvar tf-cp-delay nil "覆寫下一次模擬回覆的延遲秒數。")
(defvar tf-cp-send nil "傳送請求後、收到回覆前的測試動作。")
(defvar tf-cp-candidates nil "待回傳的候選名稱。")
(defvar tf-cp-server nil "模擬服務連線。")
(defvar tf-cp-trust nil "目前信任識別子。")
(defvar tf-cp-timers nil "測試結束前須取消的延遲回覆。")
(defvar tf-cp-extra nil "同一文件的額外編輯。")
(defvar tf-cp-simple nil "只提供取代範圍，不提供插入範圍。")

(defun tf-cp-range (begin end)
  "第一行從 BEGIN 到 END 的範圍。"
  (list :start (list :line 0 :character begin) :end (list :line 0 :character end)))

(defun tf-cp-item (label)
  "讓 LABEL 能同時測試插入、取代及附帶編輯。"
  (let* ((replace (tf-cp-range 4 (1- (point-max))))
         (insert (tf-cp-range 4 (1- (point)))))
    (list :label (copy-sequence label) :sortText label :kind 3
          :textEdit (if tf-cp-simple (list :newText label :range replace)
                      (list :newText label :insert insert :replace replace))
          :additionalTextEdits tf-cp-extra)))

(defun tf-cp-wire (connection &rest fields)
  "記錄 CONNECTION 的 JSON-RPC FIELDS，讓 Eglot 使用實際請求與取消流程。"
  (push fields tf-cp-messages)
  (when (eq (plist-get fields :method) :textDocument/completion)
    (let ((reply (list :id (plist-get fields :id)
                       :result (vconcat (mapcar #'tf-cp-item tf-cp-candidates)))))
      (push (run-at-time (or tf-cp-delay 0.005) nil
                         #'jsonrpc-connection-receive connection reply)
            tf-cp-timers))
    (when tf-cp-send (funcall tf-cp-send))))

(defun tf-cp-cancelled-p ()
  "最新通知是否撤銷剛才的要求。"
  (and (eq (plist-get (car tf-cp-messages) :method) '$/cancelRequest)
       (eql (plist-get (plist-get (car tf-cp-messages) :params) :id)
            (plist-get (cadr tf-cp-messages) :id))))

(defun tf-cp-initialize ()
  "以目前原生視窗測試 Company 清單，保留真實的 Eglot 補全及套用流程。"
  (insert tf-cp-start)
  (buffer-enable-undo)
  (setq-local buffer-file-name (expand-file-name "main.go" user-emacs-directory)
              major-mode 'go-mode
              eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos
              completion-at-point-functions (list (lambda () (ert-fail "呼叫其他補全來源"))))
  (local-set-key [f9] #'traceforge-completion-basic)
  (local-set-key (kbd "C-s") #'save-buffer)
  (local-set-key (kbd "C-n") #'next-line)
  (redisplay t))

(defmacro tf-cp (&rest body)
  "在專用文件和隔離的 JSON-RPC 服務下執行 BODY。"
  (declare (indent 0))
  `(let* ((tf-cp-server (make-instance 'jsonrpc-connection :name tf-cp-project
                                       :events-buffer-config '(:size 0)))
          (tf-cp-trust (make-symbol "可信"))
          (tf-cp-candidates tf-cp-labels)
          (tf-cp-messages nil) (tf-cp-timers nil)
          (create-lockfiles nil) (buffer (generate-new-buffer " *tf-cp*"))
          (editor (selected-window)))
     (save-window-excursion
       (switch-to-buffer buffer)
       (unwind-protect
           (cl-letf (((symbol-function 'traceforge-workbench-editor-window) (lambda () editor))
                     ((symbol-function 'traceforge-trust-ui-session) (lambda () tf-cp-trust))
                     ((symbol-function 'traceforge-lsp-server) (lambda () tf-cp-server))
                     ((symbol-function 'eglot-managed-p) (lambda () (not (stringp tf-cp-server))))
                     ((symbol-function 'eglot--current-server-or-lose) (lambda () tf-cp-server))
                     ((symbol-function 'eglot-server-capable)
                      (lambda (&rest path) (when (equal path '(:completionProvider)) '(:triggerCharacters ["."]))))
                     ((symbol-function 'eglot--CompletionParams) (lambda () nil))
                     ((symbol-function 'eglot--signal-textDocument/didChange) #'ignore)
                     ((symbol-function 'jsonrpc-connection-send) #'tf-cp-wire))
             (tf-cp-initialize)
             ,@body)
         (dolist (timer tf-cp-timers) (cancel-timer timer))
         (setq unread-command-events nil)
         (traceforge-completion-stop)
         (with-current-buffer buffer (set-buffer-modified-p nil))
         (kill-buffer buffer)))))

(defun tf-cp-keys (keys)
  "送出 KEYS，模擬上一個命令已正常結束。"
  ;; 命令迴圈開始時先執行 post-command-hook，this-command 為 nil 會讓 Company 取消清單。
  (let ((this-command #'ignore))
    (execute-kbd-macro keys)))

(defun tf-cp-open ()
  "透過命令迴圈啟動補全並核對候選順序和視窗。"
  (tf-cp-keys [f9])
  (should (equal (mapcar #'substring-no-properties company-candidates) tf-cp-labels))
  (should (eq (selected-window) (traceforge-workbench-editor-window)))
  (should (frame-visible-p company-childframe--frame)))

(defun tf-cp-hidden ()
  "不留可選取的候選項目或可見的子視窗。"
  (should-not (bound-and-true-p company-candidates))
  (should-not (and (bound-and-true-p company-childframe--frame)
                   (frame-visible-p company-childframe--frame))))

(defun tf-cp-silent ()
  "自動請求不應顯示失敗訊息，也不應更動原文。"
  (let (shown)
    (cl-letf (((symbol-function 'message)
               (lambda (format &rest args)
                 (when (and format (not inhibit-message)) (push (cons format args) shown)))))
      (traceforge-completion-auto))
    (should-not shown)
    (tf-cp-hidden)
    (should (equal (buffer-string) tf-cp-start))))

(ert-deftest tf-cp-a-auto-missing ()
  "自動查詢沒有可用套件時不顯示安裝要求。"
  (tf-cp
    (let ((package-user-dir (expand-file-name "missing" user-emacs-directory)))
      (tf-cp-silent)
      (should-not tf-cp-messages)
      (should-not (featurep 'company)))))

(ert-deftest tf-cp-auto ()
  "自動展開須可見，續打後再收到排程也不能重設選取或重複查詢。"
  (tf-cp
    (traceforge-completion-auto)
    (should (equal (mapcar #'substring-no-properties company-candidates) tf-cp-labels))
    (should (frame-visible-p company-childframe--frame))
    (should (eq (selected-window) editor))
    (tf-cp-keys "i")
    (tf-cp-keys [down])
    (let ((previous tf-cp-messages))
      (traceforge-completion-auto)
      (should (eq previous tf-cp-messages))
      (should (= company-selection 1)))
    (tf-cp-keys [return])
    (should (equal (buffer-string) "fmt.Printf"))
    (tf-cp-hidden)))

(ert-deftest tf-cp-auto-failure ()
  "查無候選、服務失敗、等候逾時皆安靜結束。"
  (dolist (event '(empty error timeout))
    (tf-cp
      (let ((tf-cp-candidates (unless (eq event 'empty) tf-cp-labels))
            (tf-cp-send (when (eq event 'error) (lambda () (error "測試斷線"))))
            (tf-cp-delay (when (eq event 'timeout) 5)))
        (tf-cp-silent)
        (should tf-cp-messages)
        (when (eq event 'timeout) (should (tf-cp-cancelled-p)))))))

(ert-deftest tf-cp-a-lazy ()
  "尚未使用時保留套件，缺少套件時顯示安裝命令。"
  (tf-cp
    (should tf-cp-lazy)
    (let ((package-user-dir (expand-file-name "missing" user-emacs-directory)))
      (should (string-match-p "install-completion.ps1"
                              (error-message-string (should-error (traceforge-completion-basic)
                                                                  :type 'user-error))))
      (should-not tf-cp-messages))))

(ert-deftest tf-cp-basic ()
  "上下與翻頁選取，保留原本命令，取消後不改動文字。"
  (tf-cp
    (tf-cp-open)
    (should (eq (key-binding (kbd "C-s")) #'save-buffer))
    (should (eq (key-binding (kbd "C-n")) #'next-line))
    (dolist (key '("C-p" "M-h" "M-g" "M-1"))
      (should-not (string-prefix-p "company-" (format "%s" (key-binding (kbd key))))))
    (pcase-dolist (`(,key ,index) '(([down] 1) ([up] 0) ([next] 2) ([prior] 0)))
      (tf-cp-keys key)
      (should (= index company-selection)))
    (tf-cp-keys [escape])
    (tf-cp-hidden)
    (should (equal (buffer-string) tf-cp-start))))

(ert-deftest tf-cp-insert-replace ()
  "Enter 使用副本保留右側，Tab 取代整段，缺少雙範圍時使用原編輯。"
  (dolist (case '(([return] nil t) ([tab] nil nil) ([return] t nil)))
    (tf-cp
      (save-excursion (insert tf-cp-tail))
      (let ((tf-cp-simple (nth 1 case)))
        (tf-cp-open)
        (let* ((original (get-text-property 0 'eglot--lsp-item (car company-candidates)))
               (copy (copy-tree original)))
          (tf-cp-keys (car case))
          (should (equal original copy))
          (should (equal (buffer-string) (concat "fmt." tf-cp-print (and (nth 2 case) tf-cp-tail))))
          (tf-cp-hidden))))))

(ert-deftest tf-cp-extra ()
  "同檔附帶編輯能與補全文字一起復原。"
  (tf-cp
    (let* ((prefix "import test\n")
           (tf-cp-extra (vector (list :range (tf-cp-range 0 0) :newText prefix))))
      (tf-cp-open)
      (undo-boundary)
      (tf-cp-keys [return])
      (should (equal (buffer-string) (concat prefix "fmt." tf-cp-print)))
      (undo-boundary)
      (undo-only 1)
      (should (equal (buffer-string) tf-cp-start)))))

(ert-deftest tf-cp-rollback ()
  "附帶編輯失敗也要撤回已插入的候選。"
  (tf-cp
    (let ((tf-cp-extra [(:newText "bad")]))
      (tf-cp-open)
      (cl-letf (((symbol-function 'eglot--apply-text-edits)
                 (lambda (&rest _) (insert "partial") (error "套用失敗"))))
        (should-error (tf-cp-keys [return])))
      (should (equal (buffer-string) tf-cp-start))
      (should (= (point) (1+ (length tf-cp-start))))
      (tf-cp-hidden))))

(ert-deftest tf-cp-empty ()
  "手動查無候選要明確告知。"
  (tf-cp
    (let ((tf-cp-candidates nil))
      (should (string-match-p "沒有.*候選" (error-message-string
                                         (should-error (traceforge-completion-basic) :type 'user-error))))
      (tf-cp-hidden))))

(defun tf-cp-colors ()
  "核對候選四種樣式與目前的主題及編輯器配色相符。"
  (let ((child company-childframe--frame))
    (should (equal (face-background 'company-tooltip child) (face-background 'header-line nil t)))
    (should (equal (face-foreground 'company-tooltip child) (face-foreground 'header-line nil t)))
    (should (equal (face-background 'company-tooltip-selection child) (face-background 'highlight nil t)))
    (should (equal (face-foreground 'company-tooltip-annotation child) (face-foreground 'minibuffer-prompt nil t)))
    (should (equal (face-foreground 'company-tooltip-common child) (face-foreground 'font-lock-keyword-face nil t)))))

(ert-deftest tf-cp-theme ()
  "清單關閉後切換主題及配色，重新開啟時也要修正子視窗被重設的樣式。"
  (tf-cp
    (tf-cp-open)
    (tf-cp-colors)
    (let ((original (face-background 'header-line nil t)))
      (tf-cp-keys [escape])
      (unwind-protect
          (progn
            (traceforge-appearance-preview '(:theme "Islands Light" :scheme "Light"))
            (should-not (equal original (face-background 'header-line nil t)))
            (tf-cp-open)
            (tf-cp-colors)
            (tf-cp-keys [escape])
            (set-face-attribute 'company-tooltip company-childframe--frame :background original)
            (tf-cp-open)
            (tf-cp-colors)
            (tf-cp-keys [escape]))
        (traceforge-appearance-cancel)))
    (tf-cp-open)
    (tf-cp-colors)))

(ert-deftest tf-cp-timeout ()
  "無新輸入也能在三秒左右取消請求，停等上限不能仰賴 jsonrpc 預設。"
  (tf-cp
    (let ((tf-cp-delay 5) (start (float-time)))
      (should (string-match-p "逾時" (error-message-string
                                      (should-error (traceforge-completion-basic) :type 'user-error))))
      (should (< 2.9 (- (float-time) start) 4.5))
      (should (tf-cp-cancelled-p))
      (tf-cp-hidden))))

(ert-deftest tf-cp-interrupt ()
  "續打字元須先重繪。慢速請求遇到後續按鍵會取消，下次輸入取得最新清單。"
  (tf-cp
    (tf-cp-open)
    (let* ((tf-cp-delay 0.5) displayed start
           (tf-cp-send (lambda () (setq unread-command-events (list ?n))))
           (this-command 'self-insert-command) (last-command-event ?i))
      (cl-letf* ((paint (symbol-function 'redisplay))
                 ((symbol-function 'redisplay)
                  (lambda (&rest args)
                    (prog1 (apply paint args)
                      (when (and (not displayed) (not inhibit-redisplay) (eq (char-before) ?i))
                        (setq displayed (- (float-time) start)))))))
        (company-pre-command)
        (setq start (float-time))
        (insert ?i)
        (company-post-command))
      (should (tf-cp-cancelled-p))
      (should (and displayed (< displayed 0.05)))
      (should (equal unread-command-events (list ?n)))
      (setq unread-command-events nil))
    (let ((tf-cp-candidates (cdr tf-cp-labels)))
      (tf-cp-keys "n")
      (should (equal (buffer-string) (concat tf-cp-start "in")))
      (should (equal (mapcar #'substring-no-properties company-candidates) tf-cp-candidates)))))

(defun tf-cp-interrupted (event)
  "在續打 i 的查詢中送出 EVENT，等待 Company 交回控制權。"
  (tf-cp-open)
  (let ((tf-cp-delay 0.5)
        (tf-cp-send (lambda () (setq unread-command-events (list event))))
        (this-command 'self-insert-command) (last-command-event ?i))
    (company-pre-command)
    (insert ?i)
    (company-post-command)
    (should (tf-cp-cancelled-p))
    (should (equal unread-command-events (list event)))
    (setq unread-command-events nil))
  (should-not (frame-visible-p company-childframe--frame))
  (tf-cp-keys (vector event)))

(ert-deftest tf-cp-interrupt-key ()
  "候選失效時釋放編輯按鍵，保留取消及恢復查詢的能力。"
  (dolist (event '(return tab up down prior next))
    (tf-cp
      (let ((calls 0))
        (local-set-key (vector event)
                       (lambda () (interactive)
                         (cl-incf calls)
                         (when (eq event 'return) (newline))))
        (tf-cp-interrupted event)
        (should (= calls 1))
        (should (equal (buffer-string) (concat tf-cp-start "i" (and (eq event 'return) "\n"))))
        (tf-cp-hidden))))
  (tf-cp
    (tf-cp-interrupted 'escape)
    (tf-cp-hidden)
    (tf-cp-keys "n")
    (should (equal (buffer-string) (concat tf-cp-start "in"))))
  (tf-cp
    (tf-cp-interrupted ?n)
    (should (frame-visible-p company-childframe--frame))
    (tf-cp-keys [down return])
    (should (equal (buffer-string) "fmt.Printf"))
    (tf-cp-hidden)))

(defconst tf-cp-failure "測試服務錯誤" "模擬服務送回的原因。")

(defun tf-cp-reject (disconnect)
  "以服務錯誤回覆，DISCONNECT 表示交付前已解除接管。"
  (let ((server tf-cp-server) (id (plist-get (car tf-cp-messages) :id)))
    (push (run-at-time
           0.005 nil
           (lambda ()
             (when disconnect
               (setq tf-cp-server "已斷線")
               (run-hooks 'eglot-managed-mode-hook))
             (jsonrpc-connection-receive
              server (list :id id :error (list :code -32603 :message tf-cp-failure)))))
          tf-cp-timers)))

(ert-deftest tf-cp-server-error ()
  "手動顯示服務原因，自動與續打安靜結束，下一次查詢不殘留錯誤。"
  (dolist (disconnect '(nil t))
    (tf-cp
      (let ((tf-cp-delay 5) (tf-cp-send (lambda () (tf-cp-reject disconnect))))
        (should (string-match-p tf-cp-failure
                                (error-message-string (should-error (traceforge-completion-basic)
                                                                    :type 'user-error))))
        (tf-cp-hidden))
      (if disconnect
          (progn
            (should-not company-mode)
            (should-not company-my-keymap)
            (should-not (local-variable-p 'company-emulation-alist)))
        (let ((tf-cp-candidates nil))
          (should (string-match-p "沒有.*候選" (error-message-string
                                              (should-error (traceforge-completion-basic)
                                                            :type 'user-error))))))))
  (tf-cp
    (let ((tf-cp-delay 5) (tf-cp-send (lambda () (tf-cp-reject nil))))
      (tf-cp-silent))
    (tf-cp-open)
    (let ((tf-cp-delay 5) (tf-cp-send (lambda () (tf-cp-reject nil))) shown)
      (cl-letf (((symbol-function 'message)
                 (lambda (format &rest args)
                   (when (and format (not inhibit-message)) (push (cons format args) shown)))))
        (tf-cp-keys "i"))
      (should-not shown)
      (should (equal (buffer-string) (concat tf-cp-start "i")))
      (tf-cp-hidden))))

(ert-deftest tf-cp-continue-disconnect ()
  "續打中解除接管不留下內部錯誤與鍵位，重新連線後可再次補全。"
  (tf-cp
    (tf-cp-open)
    (let ((tf-cp-delay 5) (tf-cp-send (lambda () (tf-cp-reject t))) shown)
      (cl-letf (((symbol-function 'message)
                 (lambda (format &rest args)
                   (when (and format (not inhibit-message)) (push (cons format args) shown)))))
        (tf-cp-keys "i"))
      (tf-cp-hidden)
      (should (equal (buffer-string) (concat tf-cp-start "i")))
      (should-not company-mode)
      (should-not company-my-keymap)
      (should-not (local-variable-p 'company-emulation-alist))
      (should-not shown))
    (setq tf-cp-server (make-instance 'jsonrpc-connection :name tf-cp-project))
    (tf-cp-open)
    (tf-cp-keys [down return])
    (should (equal (buffer-string) "fmt.Printf"))
    (tf-cp-hidden)))

(ert-deftest tf-cp-invalidated ()
  "套用前即使游標及長度相同也須檢查文件版本、服務與信任期間。"
  (dolist (event '(edit position trust server))
    (tf-cp
      (tf-cp-open)
      (let ((accept (key-binding [return])))
        (pcase event
          ('edit (save-excursion (goto-char 1) (delete-char 1) (insert "g")))
          ('position (backward-char))
          ('trust (setq tf-cp-trust (make-symbol "另一期間")))
          ('server (setq tf-cp-server "未連線")))
        (let ((before (buffer-string)))
          (condition-case nil (call-interactively accept) (user-error nil))
          (should (equal before (buffer-string)))
          (tf-cp-hidden))))))

(ert-deftest tf-cp-late ()
  "等待期間切換文件或撤銷信任，即使伺服器最後送達也不能顯示。"
  (dolist (event '(tab trust))
    (tf-cp
      (let ((tf-cp-send (lambda ()
                          (if (eq event 'trust) (setq tf-cp-trust nil)
                            (set-window-buffer editor (get-buffer-create "*scratch*"))))))
        (condition-case nil (traceforge-completion-basic) (user-error nil))
        (should tf-cp-messages)
        (tf-cp-hidden)))))

(ert-deftest tf-cp-close ()
  "失去分頁、信任或連線以及停用都會關閉清單，不干擾 Eglot 還原或重設後端。"
  (dolist (event '(tab trust server stop))
    (tf-cp
      (setq-local company-backends '(company-capf))
      (tf-cp-open)
      (pcase event
        ('tab (set-window-buffer editor (get-buffer-create "*scratch*")) (redisplay t))
        ('trust (setq tf-cp-trust nil) (run-hooks 'traceforge-trust-ui-session-hook))
        ('server (setq tf-cp-server "已斷線")
                 (setq-local company-backends '(original))
                 (run-hooks 'eglot-managed-mode-hook))
        ('stop (traceforge-completion-stop)))
      (tf-cp-hidden)
      (when (eq event 'server)
        (should (equal company-backends '(original)))
        (should-not company-mode)
        (setq tf-cp-server (make-instance 'jsonrpc-connection :name tf-cp-project))
        (setq-local company-backends '(company-capf))
        (tf-cp-open))
      (traceforge-completion-stop)
      (should-not company-mode)
      (should (equal company-backends '(company-capf))))))

(defun tf-cp-run ()
  "在原生 Windows Emacs 測試安裝好的專用套件組。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil
        package-user-dir (or (getenv "TF_COMPLETION_PACKAGES")
                             (expand-file-name "TraceForge/packages" (getenv "LOCALAPPDATA"))))
  (set-frame-size nil 160 40)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (let ((stats (ert-run-tests-batch "^tf-cp-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-cp-run 95)
