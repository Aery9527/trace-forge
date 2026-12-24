;;; code-mereology-leaf: lisp/sd-leaf-service.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-service)
(require 'traceforge-go)

(defconst tf-sv-shell (getenv "TRACEFORGE_SHELL") "啟動測試伺服器的 PowerShell。")
(defconst tf-sv-script (expand-file-name "lsp-server.ps1" (file-name-directory load-file-name))
  "標準輸入輸出測試伺服器。")
(defvar tf-sv-timeout 10 "測試握手逾時秒數。")
(defvar tf-sv-hook nil "測試用狀態通知。")
(defvar-local tf-sv-problem nil "目前文件的失敗原因。")
(defvar tf-sv-delayed nil "為真時只登記檢查，不交付結果。")
(defvar tf-sv-cancelled nil "收到取消檢查通知的文件。")

(defun tf-sv-profile (mode id tools)
  "以 MODE、語言 ID 與 TOOLS 建立測試用規格。"
  (make-traceforge-profile
   :label id :mode mode :accepts #'stringp :language id :tool id :class 'traceforge-eglot-server
   :check (lambda (reply) (unless tf-sv-delayed (funcall reply tools nil)))
   :cancel (lambda () (push (current-buffer) tf-sv-cancelled))
   :command (lambda (paths)
              (list tf-sv-shell "-NoProfile" "-NonInteractive" "-File" tf-sv-script (nth 1 paths)))
   :environment (lambda (_) process-environment)
   :timeout 'tf-sv-timeout :problem 'tf-sv-problem :hook 'tf-sv-hook))

(defun tf-sv-open (root name)
  "在 ROOT 建立暫存文件 NAME 並開啟分頁。"
  (let ((path (expand-file-name name root)))
    (with-temp-file path (insert "pass\n"))
    (traceforge-workbench-open path)
    (current-buffer)))

(defun tf-sv-server (buffer profile)
  "等待 BUFFER 的 PROFILE 連線就緒。"
  (with-current-buffer buffer
    (let ((until (+ (float-time) tf-sv-timeout)))
      (while (and (stringp (traceforge-service-server profile)) (< (float-time) until))
        (accept-process-output nil 0.03))
      (let ((server (traceforge-service-server profile)))
        (should-not (stringp server))
        server))))

(defmacro tf-sv (&rest body)
  "建立兩種語言共用根目錄的工作台，執行 BODY。"
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-sv-" t)))
          (root (expand-file-name "demo/" base))
          (user-emacs-directory (expand-file-name "data/" base))
          (a (list root (expand-file-name "a.log" base)))
          (b (list root (expand-file-name "b.log" base)))
          (go (tf-sv-profile 'go-mode "go" a))
          (py (tf-sv-profile 'python-mode "python" b))
          (tf-sv-cancelled nil) (traceforge-trust-changed-hook nil)
          (create-lockfiles nil) (make-backup-files nil) first second)
     (unwind-protect
         (progn
           (make-directory root t)
           (make-directory user-emacs-directory t)
           (traceforge-trust-update (list (cons root 'trusted)))
           (traceforge-workbench-start root nil)
           (traceforge-trust-ui-mode 1)
           (setq first (tf-sv-open root "main.go") second (tf-sv-open root "demo.py"))
           (with-current-buffer first (traceforge-service-start go))
           (with-current-buffer second (traceforge-service-start py))
           ,@body)
       (traceforge-service-stop go)
       (traceforge-service-stop py)
       (traceforge-trust-ui-mode -1)
       (traceforge-workbench-stop)
       (dolist (item (list first second))
         (when (and item (buffer-live-p item)) (kill-buffer item)))
       (delete-directory base t))))

(ert-deftest tf-sv-foreign ()
  "空值及外部服務均無法取得工具。"
  (should-not (traceforge-service-tools nil))
  (should-not (traceforge-service-tools (make-symbol "foreign"))))

(ert-deftest tf-sv-tools ()
  "同一目錄不同語言各自提供工具，停止 Go 後 Python 仍可查詢。"
  (tf-sv
    (let ((one (tf-sv-server first go)) (two (tf-sv-server second py)))
      (should-not (eq one two))
      (should (equal (traceforge-service-tools one) a))
      (should (equal (traceforge-service-tools two) b))
      (traceforge-service-stop go)
      (should-not (traceforge-service-tools one))
      (should (eq (tf-sv-server second py) two))
      (should (equal (traceforge-service-tools two) b)))))

(ert-deftest tf-sv-change ()
  "信任期間結束後，舊服務不得再取得工具。"
  (tf-sv
    (let ((server (tf-sv-server first go)))
      (tf-sv-server second py)
      (traceforge-trust-update (list (cons root 'preview)))
      (should-not (traceforge-trust-ui-session))
      (should-not (traceforge-service-tools server)))))

(ert-deftest tf-sv-cancel ()
  "分別停止待處理的檢查，互不影響。"
  (let ((tf-sv-delayed t))
    (tf-sv
      (traceforge-service-stop py)
      (should (equal tf-sv-cancelled (list second)))
      (traceforge-service-stop go)
      (should (equal tf-sv-cancelled (list first second))))))

(ert-deftest tf-sv-command-argument ()
  "伺服器須以完整的非 ASCII 參數建立日誌並寫入初始化要求。"
  (let ((tf-sv-delayed t))
    (tf-sv
      (let* ((tf-sv-delayed nil)
             (word (seq-find (lambda (s) (traceforge-workspace-coding (list s)))
                             '("測試" "あ" "한" "Ж" "é" "ñ" "arg")))
             (path (expand-file-name (concat word " [A].log") base)))
        (setf (nth 1 a) path)
        (with-current-buffer first (traceforge-service-start go))
        (tf-sv-server first go)
        (should (file-exists-p path))
        (with-temp-buffer
          (insert-file-contents path)
          (should (equal (plist-get (json-parse-buffer :object-type 'plist) :method)
                         "initialize")))))))

(ert-deftest tf-sv-command-refused ()
  "無法傳遞的命令不得建立行程或遺留錯誤緩衝區，分頁保留原因。"
  (let ((tf-sv-delayed t))
    (tf-sv
      (let ((tf-sv-delayed nil) (w32-ansi-code-page 950)
            (before (buffer-list)) called)
        (setf (nth 1 a) (expand-file-name "private-😀.log" base))
        (with-current-buffer first
          (cl-letf (((symbol-function 'make-process)
                     (lambda (&rest _) (setq called t) (error "不應啟動"))))
            (traceforge-service-start go))
          (should-not called)
          (let ((hint (traceforge-service-server go)))
            (should (string-search "Windows 系統字碼頁無法表示" hint))
            (should (string-search "go" hint))
            (should-not (string-search "private" hint))))
        (dolist (buf (seq-difference (buffer-list) before))
          (should-not (string-match-p "stderr" (buffer-name buf))))))))

(defun tf-sv-run ()
  "在 Windows 原生視窗執行連線歸屬測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t
        package-user-dir (expand-file-name "TraceForge/packages" (getenv "LOCALAPPDATA"))
        vc-handled-backends nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (traceforge-go-register)
  (let ((stats (ert-run-tests-batch "^tf-sv-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-sv-run 95)
