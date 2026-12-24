;;; code-mereology-leaf: lisp/sd-leaf-python-lsp.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-python-lsp)

(defconst tf-pl-script (expand-file-name "python-server.js" (file-name-directory load-file-name))
  "只在暫存工作區執行的協定伺服器。")
(defconst tf-pl-node (expand-file-name "nodejs/node.exe" (getenv "ProgramFiles")) "測試用 Node.js。")
(defconst tf-pl-source "main.py" "第一個來源檔。")
(defconst tf-pl-provider "answer.json" "伺服器收到的設定回覆。")
(defconst tf-pl-wait 8 "等候伺服器的秒數上限。")
(defconst tf-pl-poison '("NODE_OPTIONS" "NODE_PATH" "PYTHONPATH") "不得傳給子行程的變數。")
(defvar tf-pl-check nil "本例的工作區回報。")
(defvar tf-pl-events nil "本例的狀態通知次數。")

(defun tf-pl-open (root name)
  "在 ROOT 建立 NAME，開啟工作台分頁。"
  (let ((path (expand-file-name name root)))
    (with-temp-file path (insert "pass\n"))
    (traceforge-workbench-open path)
    (current-buffer)))

(defun tf-pl-clean (base buffers)
  "收回 BASE 裡的 BUFFERS 和連線。"
  (ignore-errors (traceforge-python-lsp-stop))
  (traceforge-trust-ui-mode -1)
  (traceforge-workbench-stop)
  (dolist (buffer buffers)
    (when (and buffer (buffer-live-p buffer)) (kill-buffer buffer)))
  (delete-directory base t))

(defmacro tf-pl (&rest body)
  "只代換工作區檢查的公開回呼，以真實 Eglot 和協定伺服器執行 BODY。"
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-pl-" t)))
          (root (expand-file-name "Python 測試/" base))
          (user-emacs-directory (expand-file-name "data/" base))
          (script (expand-file-name "langserver.index.js" base))
          (python (expand-file-name "sdk/python.exe" base))
          (packages (expand-file-name ".venv/Lib/site-packages" root))
          (tf-pl-check (list root tf-pl-node script python packages))
          (tf-pl-events 0) (traceforge-trust-changed-hook nil)
          (traceforge-python-lsp-state-hook (list (lambda () (cl-incf tf-pl-events))))
          (create-lockfiles nil) (make-backup-files nil)
          (process-environment (copy-sequence process-environment)) first second)
     (unwind-protect
         (progn
           (make-directory packages t)
           (make-directory user-emacs-directory t)
           (copy-file tf-pl-script script)
           (traceforge-trust-update (list (cons root 'trusted)))
           (traceforge-workbench-start root nil)
           (traceforge-trust-ui-mode 1)
           (setq first (tf-pl-open root tf-pl-source))
           (cl-letf (((symbol-function 'traceforge-python-workspace-check)
                      (lambda (callback) (funcall callback tf-pl-check nil))))
             ,@body))
       (tf-pl-clean base (list first second)))))

(defun tf-pl-until (test)
  "等待 TEST 成立。"
  (let ((until (+ (float-time) tf-pl-wait)))
    (while (and (< (float-time) until) (not (funcall test)))
      (accept-process-output nil 0.03))
    (should (funcall test))))

(defun tf-pl-ready ()
  "要求服務並等到目前文件由該行程接管。"
  (traceforge-python-lsp-start)
  (tf-pl-until (lambda () (eglot-managed-p)))
  (should (eq (traceforge-python-lsp-status) 'ready))
  (should (eq (traceforge-python-lsp-server) (eglot-current-server)))
  (eglot-current-server))

(defun tf-pl-config (root)
  "要求連線，等到 ROOT 的伺服器收到設定後讀取。"
  (tf-pl-ready)
  (let ((file (expand-file-name tf-pl-provider root)))
    (tf-pl-until (lambda () (file-exists-p file)))
    (with-temp-buffer
      (insert-file-contents file)
      (plist-get (json-parse-buffer :object-type 'plist) :result))))

(ert-deftest tf-pl-configuration ()
  "回覆該服務專用的直譯器、分析設定、套件目錄與未知區段。"
  (tf-pl
    (let* ((response (tf-pl-config root))
           (analysis (plist-get (aref response 1) :analysis)))
      (should (equal (plist-get (aref response 0) :pythonPath) python))
      (should (equal (plist-get analysis :typeCheckingMode) "standard"))
      (should (equal (plist-get analysis :diagnosticMode) "openFilesOnly"))
      (should (eq (plist-get analysis :autoImportCompletions) t))
      (should (equal (plist-get analysis :extraPaths) (vector packages)))
      (should (eq (aref response 2) :null)))))

(ert-deftest tf-pl-without-packages ()
  "沒有套件路徑時不提供 extraPaths。"
  (tf-pl
    (setf (nth 4 tf-pl-check) nil)
    (let ((analysis (plist-get (aref (tf-pl-config root) 1) :analysis)))
      (should (plist-get analysis :typeCheckingMode))
      (should-not (plist-member analysis :extraPaths)))))

(ert-deftest tf-pl-shared ()
  "同一工作區的兩種來源共用行程，各自接收診斷。"
  (tf-pl
    (let ((server (tf-pl-ready)))
      (setq second (tf-pl-open root "types.pyi"))
      (should (eq server (tf-pl-ready)))
      (dolist (file (list first second))
        (with-current-buffer file
          (tf-pl-until (lambda () (flymake-diagnostics)))
          (should (string-search "Python 測試診斷" (flymake-diagnostic-text (car (flymake-diagnostics)))))))
      (should (>= tf-pl-events 3))
      (traceforge-python-lsp-stop)
      (traceforge-python-lsp-stop)
      (should-not (jsonrpc-running-p server))
      (should (stringp (traceforge-python-lsp-server))))))

(ert-deftest tf-pl-backend-reload ()
  "同名重載時主模式重新加入內建檢查，接管及停止後都不再使用它。"
  (tf-pl
    (let ((server (tf-pl-ready)) registered)
      (let ((python-mode-hook
             (cons (lambda () (setq registered (memq 'python-flymake flymake-diagnostic-functions)))
                   python-mode-hook)))
        (revert-buffer t t))
      (should registered)
      (tf-pl-until (lambda () (and (eglot-managed-p) (flymake-diagnostics))))
      (should (eq server (traceforge-python-lsp-server)))
      (should-not (memq 'python-flymake flymake-diagnostic-functions))
      (traceforge-python-lsp-stop)
      (should-not (memq 'python-flymake flymake-diagnostic-functions)))))

(ert-deftest tf-pl-backend-others ()
  "接管與停止不移除其他本地後端，也不改全域值。"
  (tf-pl
    (let ((global (copy-tree (default-value 'flymake-diagnostic-functions)))
          (other (lambda (report &rest _) (funcall report nil))))
      (add-hook 'flymake-diagnostic-functions other nil t)
      (should (memq 'python-flymake flymake-diagnostic-functions))
      (traceforge-python-lsp-start)
      ;; 連線已歸屬，Eglot 尚未暫時換掉整份清單。
      (should (memq other flymake-diagnostic-functions))
      (should (equal global (default-value 'flymake-diagnostic-functions)))
      (should-not (memq 'python-flymake flymake-diagnostic-functions))
      (tf-pl-until (lambda () (eglot-managed-p)))
      (should (equal global (default-value 'flymake-diagnostic-functions)))
      (traceforge-python-lsp-stop)
      (should (memq other flymake-diagnostic-functions))
      (should (equal global (default-value 'flymake-diagnostic-functions)))
      (should-not (memq 'python-flymake flymake-diagnostic-functions)))))

(ert-deftest tf-pl-rejected ()
  "工具缺失時保留具體原因，通知接收端並允許再次嘗試。"
  (tf-pl
    (let ((reason "缺少直譯器"))
      (cl-letf (((symbol-function 'traceforge-python-workspace-check)
                 (lambda (callback) (funcall callback nil reason))))
        (traceforge-python-lsp-start)
        (should (equal (traceforge-python-lsp-status) reason))
        (should (equal (traceforge-python-lsp-server) reason))
        (should (= tf-pl-events 1))))
    (tf-pl-ready)))

(ert-deftest tf-pl-delayed ()
  "檢查尚未完成時可停止，遲到的結果不得建立服務。"
  (tf-pl
    (let (deliver cancelled)
      (cl-letf (((symbol-function 'traceforge-python-workspace-check) (lambda (cb) (setq deliver cb)))
                ((symbol-function 'traceforge-python-workspace-cancel) (lambda () (setq cancelled t))))
        (traceforge-python-lsp-start)
        (should (equal (traceforge-python-lsp-server) "Python 工作區檢查中"))
        (traceforge-python-lsp-stop)
        (should cancelled)
        (funcall deliver tf-pl-check nil)
        (should-not (traceforge-python-lsp-status))
        (should (= tf-pl-events 0))))))

(ert-deftest tf-pl-passive ()
  "尚未要求服務時，查詢狀態及服務不會發起工作區檢查。"
  (tf-pl
    (cl-letf (((symbol-function 'traceforge-python-workspace-check) (lambda (_) (ert-fail "查詢觸發啟動"))))
      (should-not (traceforge-python-lsp-status))
      (should (equal (traceforge-python-lsp-server) "Python 語言服務未啟動")))))

(defun tf-pl-check-env (python data profile)
  "核對 PYTHON、DATA 和 PROFILE 指定的 Windows 行程設定。"
  (let ((coding (intern (format "cp%d" w32-ansi-code-page))))
    (let ((locale-coding-system coding))
      (should (equal (getenv "USERPROFILE") profile))
      (dolist (key '("APPDATA" "LOCALAPPDATA")) (should (equal (getenv key) data)))
      (dolist (key tf-pl-poison) (should-not (getenv key)))
      (dolist (key '("PYTHONSAFEPATH" "PYTHONDONTWRITEBYTECODE" "PYTHONNOUSERSITE"
                     "NoDefaultCurrentDirectoryInExePath"))
        (should (equal (getenv key) "1")))
      (should (equal (getenv "PATHEXT") ".EXE"))
      (should (equal (getenv "PATH")
                     (mapconcat (lambda (p) (directory-file-name (file-name-directory p)))
                                (list python tf-pl-node) ";"))))))

(ert-deftest tf-pl-command ()
  "使用完整啟動命令及隔離的行程環境，保留原本的使用者目錄。"
  (tf-pl
    (let ((original (symbol-function 'make-process))
          (profile (getenv "USERPROFILE"))
          (data (expand-file-name "cache/python" user-emacs-directory))
          command environment)
      (dolist (key tf-pl-poison) (setenv key "forbidden"))
      (cl-letf (((symbol-function 'make-process)
                 (lambda (&rest args)
                   (setq command (plist-get args :command) environment process-environment)
                   (apply original args))))
        (traceforge-python-lsp-start))
      (should (equal command (list tf-pl-node script "--stdio")))
      (let ((process-environment environment)) (tf-pl-check-env python data profile))
      (dolist (key tf-pl-poison) (should (equal (getenv key) "forbidden"))))))

(ert-deftest tf-pl-command-encoding ()
  "非 ASCII 工具路徑可啟動。協定另以 UTF-8 傳送設定及文件並接收診斷。"
  (tf-pl
    (let* ((word (seq-find (lambda (s) (traceforge-workspace-coding (list s)))
                           '("服務" "あ" "한" "Ж" "é" "ñ" "server")))
           (entry (expand-file-name (concat word " [A]/langserver.index.js") base))
           (extra (expand-file-name "套件😀" packages)))
      (make-directory (file-name-directory entry) t)
      (copy-file script entry)
      (setf (nth 2 tf-pl-check) entry (nth 4 tf-pl-check) extra)
      (goto-char (point-max))
      (insert "# 中文😀\n")
      (set-buffer-modified-p nil)
      (let ((analysis (plist-get (aref (tf-pl-config root) 1) :analysis)))
        (should (equal (plist-get analysis :extraPaths) (vector extra))))
      (tf-pl-until (lambda () (flymake-diagnostics)))
      (should (string-search "Python 測試診斷" (flymake-diagnostic-text (car (flymake-diagnostics))))))))

(defun tf-pl-run ()
  "在 Windows 原生視窗執行Python 服務測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t
        package-user-dir (expand-file-name "TraceForge/packages" (getenv "LOCALAPPDATA"))
        vc-handled-backends nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (let ((stats (ert-run-tests-batch "^tf-pl-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-pl-run 95)
