;;; code-mereology-leaf: lisp/sd-leaf-lsp.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-go)
(require 'traceforge-lsp)

(defconst tf-la-root (expand-file-name "../" (file-name-directory load-file-name)) "原始碼位置。")
(defconst tf-la-go "初始.go" "第一份 Go 來源檔。")
(defconst tf-la-peer "second.go" "第二份 Go 來源檔。")
(defconst tf-la-text "readme.txt" "沒有語言服務的檔案。")
(defconst tf-la-files '("traceforge-go-workspace.el" "traceforge-go-lsp.el") "延後載入的檔名。")
(defconst tf-la-failure "測試載入失敗" "模擬的模組載入失敗訊息。")
(defconst tf-la-max 10 "串接測試等待秒數。")
(defconst tf-la-delay 0.35 "等候觸發一次檢查的秒數。")
(defvar tf-la-loads nil "依載入順序反向記錄路徑與原生編譯設定。")
(defvar tf-la-starts nil "依要求順序反向記錄檔案名稱。")
(defvar tf-la-stops nil "已停止服務的次數。")
(defvar tf-la-buffers nil "本例建立的文件。")
(defvar traceforge-go-workspace-script nil)
(defvar native-comp-jit-compilation)

(defun tf-la-write (file text)
  "在 FILE 寫入 TEXT。"
  (make-directory (file-name-directory file) t)
  (with-temp-file file (insert text))
  file)

(defun tf-la-open (root name)
  "在 ROOT 初次開啟 NAME。"
  (traceforge-workbench-open (tf-la-write (expand-file-name name root) "package main\n"))
  (push (current-buffer) tf-la-buffers)
  (current-buffer))

(defun tf-la-trust (root choice)
  "設定 ROOT 的 CHOICE。"
  (traceforge-trust-update (list (cons root choice))))

(defun tf-la-wait (&optional delay)
  "允許實際重繪與計時器處理，等候 DELAY 秒。"
  (redisplay t)
  (let ((until (+ (float-time) (or delay tf-la-delay))))
    (while (< (float-time) until) (accept-process-output nil 0.02))))

(defun tf-la-start ()
  "記錄收到的分頁。"
  (push (file-name-nondirectory buffer-file-name) tf-la-starts))

(defun tf-la-fake (directory)
  "在 DIRECTORY 建立載入時會留下記錄的模組和不應載入的相鄰檔。"
  (dolist (name tf-la-files)
    (let ((file (expand-file-name name directory)))
      (tf-la-write file "(push (list load-file-name native-comp-jit-compilation) tf-la-loads)\n")
      (tf-la-write (concat file "c") "(error \"不可載入舊編譯檔\")\n"))))

(defun tf-la-clean (base)
  "釋放本次測試使用的分頁與 BASE。"
  (traceforge-lsp-mode -1)
  (traceforge-trust-ui-mode -1)
  (traceforge-workbench-stop)
  (dolist (file tf-la-buffers)
    (when (buffer-live-p file)
      (with-current-buffer file (set-buffer-modified-p nil))
      (kill-buffer file)))
  (delete-directory base t))

(defmacro tf-la-project (name &rest body)
  "建立可信任工作台，開啟 NAME 後執行 BODY。"
  (declare (indent 1))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-la-" t)))
          (root (expand-file-name "測試 A/" base))
          (user-emacs-directory (expand-file-name "資料/" base))
          (traceforge-lsp-directory (expand-file-name "模組/" base))
          (traceforge-lsp--loaded nil)
          (traceforge-lsp--libraries nil)
          (traceforge-lsp-auto-start t)
          (traceforge-trust-changed-hook nil)
          (traceforge-trust-ui-session-hook nil)
          (process-environment (copy-sequence process-environment))
          (create-lockfiles nil) (make-backup-files nil)
          (file (find-file-noselect (tf-la-write (expand-file-name ,name root) "package main\n")))
          (tf-la-buffers (list file)) (tf-la-loads nil) (tf-la-starts nil) (tf-la-stops 0))
     (unwind-protect
         (progn
           (make-directory user-emacs-directory t)
           (tf-la-trust root 'trusted)
           (traceforge-workbench-start root file)
           (traceforge-trust-ui-mode 1)
           (redisplay t)
           ,@body)
       (tf-la-clean base))))

(defmacro tf-la (name &rest body)
  "在 NAME 所在的工作台以替身記錄服務事件，執行 BODY。"
  (declare (indent 1))
  `(tf-la-project ,name
     (tf-la-fake traceforge-lsp-directory)
     (cl-letf (((symbol-function 'traceforge-go-lsp-start) #'tf-la-start)
               ((symbol-function 'traceforge-go-lsp-stop) (lambda () (cl-incf tf-la-stops))))
       (unwind-protect (progn ,@body) (traceforge-lsp-mode -1)))))

(defun tf-la-enable ()
  "啟用並等待首次分頁檢查。"
  (traceforge-lsp-mode 1)
  (tf-la-wait))

(ert-deftest tf-la-default ()
  "載入模組不啟用服務，預設允許自動啟動。"
  (should (eq traceforge-lsp-auto-start t))
  (should-not traceforge-lsp-mode)
  (should-not (featurep 'eglot)))

(ert-deftest tf-la-already ()
  "啟用時已開啟 Go，延後載入完整來源檔且不改搜尋路徑。"
  (tf-la tf-la-go
    (let ((before (copy-sequence load-path))
          (native-comp-jit-compilation t))
      (traceforge-lsp-mode 1)
      (should-not tf-la-loads)
      (tf-la-wait)
      (should (equal (reverse tf-la-loads)
                     (mapcar (lambda (name) (list (expand-file-name name traceforge-lsp-directory) nil))
                             tf-la-files)))
      (should (equal before load-path))
      (should native-comp-jit-compilation)
      (should (equal tf-la-starts (list tf-la-go))))))

(ert-deftest tf-la-new ()
  "非 Go 不載入，稍後開 Go 與切換到其他 Go 分頁各要求一次。"
  (tf-la tf-la-text
    (tf-la-enable)
    (tf-la-open root "go.mod")
    (tf-la-wait)
    (should-not (or tf-la-loads tf-la-starts (featurep 'eglot)))
    (let ((hidden (tf-la-open root tf-la-peer)))
      (tf-la-open root tf-la-go)
      (tf-la-wait)
      (should (equal tf-la-starts (list tf-la-go)))
      (traceforge-workbench-open (buffer-file-name hidden))
      (tf-la-wait)
      (should (equal tf-la-starts (list tf-la-peer tf-la-go)))
      (should (= 2 (length tf-la-loads))))))

(ert-deftest tf-la-untrusted ()
  "預覽期間不載入。信任後自動處理，撤銷時立刻停止。"
  (tf-la tf-la-go
    (tf-la-trust root 'preview)
    (tf-la-enable)
    (should-not (or tf-la-loads tf-la-starts (featurep 'eglot)))
    (tf-la-trust root 'trusted)
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-go)))
    (tf-la-trust root 'preview)
    (should (> tf-la-stops 0))
    (tf-la-wait)
    (should (= 1 (length tf-la-starts)))))

(ert-deftest tf-la-disabled ()
  "關閉自動啟動後，即使信任也不載入。"
  (tf-la tf-la-go
    (setq traceforge-lsp-auto-start nil)
    (tf-la-enable)
    (tf-la-open root tf-la-peer)
    (tf-la-wait)
    (should-not (or tf-la-loads tf-la-starts (featurep 'eglot)))))

(ert-deftest tf-la-fast ()
  "快速切換已開啟的十份文件，只檢查最後一份。"
  (tf-la tf-la-text
    (let ((tabs (cl-loop for i below 10 collect (tf-la-open root (format "file%d.go" i)))))
      (traceforge-workbench-open (buffer-file-name file))
      (traceforge-lsp-mode 1)
      (dolist (tab tabs)
        (traceforge-workbench-open (buffer-file-name tab))
        (redisplay t))
      (tf-la-wait 0.85)
      (should (equal tf-la-starts '("file9.go"))))))

(ert-deftest tf-la-background ()
  "目前分頁優先，未儲存分頁分批處理，未修改的背景分頁略過。"
  (tf-la tf-la-go
    (insert "// edit")
    (tf-la-open root "clean.go")
    (tf-la-open root tf-la-peer)
    (tf-la-enable)
    (should (equal tf-la-starts (list tf-la-peer)))
    (tf-la-wait 0.65)
    (should (equal tf-la-starts (list tf-la-go tf-la-peer)))))

(ert-deftest tf-la-to-text ()
  "切到純文字時，剛修改的 Go 分頁仍會檢查。"
  (tf-la tf-la-go
    (traceforge-lsp-mode 1)
    (insert "// edit")
    (tf-la-open root tf-la-text)
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-background-edit ()
  "程式首次改動背景中的未核准分頁，觸發一次檢查。"
  (tf-la tf-la-go
    (tf-la-open root tf-la-text)
    (tf-la-enable)
    (with-current-buffer file (insert "// edit"))
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-between-frames ()
  "在兩次重繪之間切入既有分頁並編輯再切回。"
  (tf-la tf-la-go
    (let ((other (tf-la-open root tf-la-text)))
      (tf-la-enable)
      (let ((inhibit-redisplay t))
        (traceforge-workbench-open (buffer-file-name file))
        (insert "// edit")
        (traceforge-workbench-open (buffer-file-name other)))
      (tf-la-wait)
      (should (equal tf-la-starts (list tf-la-go))))))

(ert-deftest tf-la-after-save ()
  "已檢查的分頁再次修改不排程。"
  (tf-la tf-la-go
    (tf-la-enable)
    (insert "// first")
    (save-buffer)
    (tf-la-wait)
    (insert "// second")
    (should-not traceforge-lsp--timer)
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-irrelevant ()
  "暫存、文字與非工作台 Go 文件首次變動不排程。"
  (tf-la tf-la-text
    (tf-la-enable)
    (insert "edit")
    (should-not traceforge-lsp--timer)
    (with-temp-buffer
      (insert "internal")
      (should-not traceforge-lsp--timer))
    (with-temp-buffer
      (go-mode)
      (let ((buffer-file-name (expand-file-name tf-la-go root)))
        (insert "package main")
        (should-not traceforge-lsp--timer)))
    (tf-la-wait)
    (should-not (or tf-la-loads tf-la-starts (featurep 'eglot)))))

(ert-deftest tf-la-other-window ()
  "同一視窗組的其他窗格變化不延後下一份檢查。"
  (tf-la tf-la-go
    (insert "// edit")
    (tf-la-open root tf-la-peer)
    (tf-la-enable)
    (let ((timer traceforge-lsp--timer)
          (editor (traceforge-workbench-editor-window)))
      (should timer)
      (with-temp-buffer
        (let ((side (split-window editor nil 'below)))
          (unwind-protect
              (progn (set-window-buffer side (current-buffer))
                     (redisplay t)
                     (should (eq timer traceforge-lsp--timer)))
            (delete-window side)))))))

(ert-deftest tf-la-retry ()
  "服務要求失敗後切換分頁不重試，重新載入後可再試。"
  (tf-la tf-la-go
    (cl-letf (((symbol-function 'traceforge-go-lsp-start)
               (lambda () (tf-la-start) (error "測試連線失敗"))))
      (tf-la-enable)
      (tf-la-open root tf-la-text)
      (tf-la-wait)
      (traceforge-workbench-open (buffer-file-name file))
      (tf-la-wait)
      (should (equal tf-la-starts (list tf-la-go)))
      (revert-buffer t t)
      (tf-la-wait)
      (should (equal tf-la-starts (list tf-la-go tf-la-go))))))

(ert-deftest tf-la-isolate ()
  "一份文件要求失敗，另一份仍可啟動。"
  (tf-la tf-la-go
    (insert "// edit")
    (tf-la-open root tf-la-peer)
    (cl-letf (((symbol-function 'traceforge-go-lsp-start)
               (lambda () (tf-la-start) (unless (eq file (current-buffer)) (error "模擬失敗")))))
      (tf-la-enable)
      (tf-la-wait 0.6)
      (should (equal tf-la-starts (list tf-la-go tf-la-peer))))))

(ert-deftest tf-la-broken ()
  "載入錯誤每輪只提示一次，仍可輸入。"
  (tf-la tf-la-go
    (tf-la-write (expand-file-name (cadr tf-la-files) traceforge-lsp-directory)
                 (format "(error %S)" tf-la-failure))
    (let ((original (symbol-function 'message)) errors)
      (cl-letf (((symbol-function 'message)
                 (lambda (&rest args)
                   (when (and (car args) (string-search tf-la-failure (apply #'format args)))
                     (push args errors))
                   (apply original args))))
        (tf-la-enable)
        (insert "// edit")
        (tf-la-open root tf-la-peer)
        (tf-la-wait)
        (should (buffer-modified-p file))
        (should (= (length errors) 1))
        (should-not tf-la-starts)))))

(ert-deftest tf-la-refresh ()
  "信任動作重讀發現撤銷時，立刻停止。"
  (tf-la tf-la-go
    (tf-la-enable)
    (let ((traceforge-trust-changed-hook nil))
      (tf-la-trust root 'preview))
    (traceforge-actions-execute "ShowTrustProjectDialog")
    (should-not (traceforge-trust-ui-session))
    (should (> tf-la-stops 0))
    (should-not traceforge-lsp--timer)))

(ert-deftest tf-la-sub ()
  "新增子目錄預覽時識別子未變，仍立即停止並要求重新檢查。"
  (tf-la tf-la-go
    (tf-la-enable)
    (let ((id (traceforge-trust-ui-session)))
      (tf-la-trust (expand-file-name "child/" root) 'preview)
      (should (eq id (traceforge-trust-ui-session)))
      (should (> tf-la-stops 0))
      (tf-la-wait)
      (should (equal tf-la-starts (list tf-la-go tf-la-go))))))

(ert-deftest tf-la-session ()
  "停用信任提示或失去信任需要停止，恢復時重查。"
  (tf-la tf-la-go
    (tf-la-enable)
    (traceforge-trust-ui-mode -1)
    (should (> tf-la-stops 0))
    (should-not traceforge-lsp--timer)
    (traceforge-trust-ui-mode 1)
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-go tf-la-go)))))

(ert-deftest tf-la-pending ()
  "計時器未觸發前撤銷信任，不得載入模組或啟動服務。"
  (tf-la tf-la-go
    (traceforge-lsp-mode 1)
    (tf-la-trust root 'preview)
    (tf-la-wait)
    (should-not (or tf-la-loads tf-la-starts traceforge-lsp--timer))))

(ert-deftest tf-la-closed ()
  "已關閉的分頁不啟動服務。"
  (tf-la tf-la-go
    (traceforge-lsp-mode 1)
    (traceforge-workbench-close file)
    (tf-la-wait)
    (should-not (or tf-la-loads tf-la-starts))))

(ert-deftest tf-la-renamed ()
  "延後檢查只看到新檔名，還原名稱後再次處理。"
  (tf-la tf-la-go
    (traceforge-lsp-mode 1)
    (set-visited-file-name (expand-file-name tf-la-peer root) t)
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-peer)))
    (set-visited-file-name (expand-file-name tf-la-go root) t)
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-go tf-la-peer)))))

(ert-deftest tf-la-renamed-background ()
  "改名成純文字時要重新檢查其他未儲存的 Go 分頁。"
  (tf-la tf-la-go
    (insert "// edit")
    (tf-la-enable)
    (tf-la-open root tf-la-peer)
    (tf-la-wait)
    (set-visited-file-name (expand-file-name tf-la-text root) t)
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-go tf-la-peer tf-la-go)))))

(ert-deftest tf-la-mode ()
  "送出前已切離 Go 主模式不啟動，切回則檢查一次。"
  (tf-la tf-la-go
    (traceforge-lsp-mode 1)
    (text-mode)
    (tf-la-wait)
    (should-not (or tf-la-loads tf-la-starts))
    (go-mode)
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-stop ()
  "工作台停止前撤回連線並取消尚未執行的工作。"
  (tf-la tf-la-go
    (tf-la-enable)
    (tf-la-open root tf-la-peer)
    (redisplay t)
    (traceforge-workbench-stop)
    (should-not traceforge-lsp-mode)
    (should-not traceforge-lsp--timer)
    (should (> tf-la-stops 0))
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-idempotent ()
  "重複啟用與停用不重複要求，停用後移除監聽。"
  (tf-la tf-la-go
    (let* ((hooks '(pre-redisplay-functions after-change-major-mode-hook first-change-hook
                    after-revert-hook after-set-visited-file-name-hook traceforge-trust-ui-session-hook
                    traceforge-trust-changed-hook traceforge-workbench-stop-hook))
           (before (copy-tree (mapcar #'default-value hooks))))
      (tf-la-enable)
      (tf-la-enable)
      (should (equal tf-la-starts (list tf-la-go)))
      (traceforge-lsp-mode -1)
      (traceforge-lsp-mode -1)
      (should (= 1 tf-la-stops))
      (should-not traceforge-lsp--timer)
      (should (equal before (mapcar #'default-value hooks)))
      (tf-la-enable)
      (should (equal tf-la-starts (list tf-la-go tf-la-go))))))

(defun tf-la-server (original args paths)
  "以 ORIGINAL 建立 ARGS 指定的工作區行程，對 PATHS 內的 gopls 改用模擬伺服器。"
  (let* ((command (plist-get args :command))
         (program (car command))
         (shell (getenv "TRACEFORGE_SHELL")))
    (cond
     ((equal program (car paths))
      (let ((fake (list shell "-NoProfile" "-NonInteractive" "-File"
                        (expand-file-name "tests/lsp-server.ps1" tf-la-root) (cadr paths))))
        (apply original (plist-put args :command fake))))
     ((equal program shell) (apply original args))
     (t (error "未授權的測試行程 %s" program)))))

(defun tf-la-until (check)
  "等待 CHECK 成立或逾時。"
  (let ((end (+ (float-time) tf-la-max)))
    (while (and (< (float-time) end) (not (funcall check))) (tf-la-wait 0.05))
    (should (funcall check))))

(ert-deftest tf-la-z-integration ()
  "在真實工作區檢查後由模擬伺服器接管。新增預覽時立即停止，重查仍會拒絕。"
  (tf-la-project tf-la-go
    (setq traceforge-lsp-directory (expand-file-name "lisp/" tf-la-root))
    (let* ((traceforge-go-workspace-script (expand-file-name "scripts/check-go-workspace.ps1" tf-la-root))
           (mock (tf-la-write (expand-file-name "tools/gopls.exe" base) "mock"))
           (paths (list mock (expand-file-name "events.txt" base)))
           (start (symbol-function 'make-process)))
      (tf-la-write (expand-file-name "go.mod" root) "module demo\n")
      (make-directory (expand-file-name "sdk/src" base) t)
      (tf-la-write (expand-file-name "sdk/pkg/tool/windows_amd64/compile.exe" base) "mock")
      (setenv "TRACEFORGE_GO" (tf-la-write (expand-file-name "sdk/bin/go.exe" base) "mock"))
      (setenv "TRACEFORGE_GOPLS" mock)
      (cl-letf (((symbol-function 'make-process)
                 (lambda (&rest args) (tf-la-server start args paths))))
        (traceforge-lsp-mode 1)
        (tf-la-until (lambda () (and (featurep 'traceforge-go-lsp) (eglot-managed-p))))
        (let ((server (eglot-current-server)))
          (should (jsonrpc-running-p server))
          (tf-la-trust (expand-file-name "preview/" root) 'preview)
          (should-not (jsonrpc-running-p server))
          (should-not (eglot-managed-p))
          (tf-la-until (lambda () (stringp (traceforge-go-lsp-status))))
          (should (string-search "預覽" (traceforge-go-lsp-status))))))))

(defvar tf-la-sequence nil "依反向載入順序保存的套件名稱。")
(defconst tf-la-group '(tf-la-one tf-la-two) "僅存在於測試目錄的套件。")

(defmacro tf-la-libraries (name &rest body)
  "在 NAME 所在的工作台，以兩份本機套件執行 BODY。"
  (declare (indent 1))
  `(tf-la ,name
     (let ((traceforge-lsp--libraries tf-la-group)
           (load-path (cons traceforge-lsp-directory load-path))
           (tf-la-sequence nil))
       (unwind-protect
           (progn
             (dolist (library tf-la-group)
               (tf-la-write (expand-file-name (concat (symbol-name library) ".el") traceforge-lsp-directory)
                            (format "(push '%s tf-la-sequence)\n(provide '%s)\n" library library)))
             ,@body)
         (setq features (seq-difference features tf-la-group))))))

(defun tf-la-step ()
  "立即執行一次已排定的回呼，以便精確核對兩次載入之間的情形。"
  (should (timerp traceforge-lsp--timer))
  (cancel-timer traceforge-lsp--timer)
  (traceforge-lsp--tick))

(defun tf-la-first-step ()
  "開始處理第一個分頁，第一步只能載入第一個套件。"
  (traceforge-lsp-mode 1)
  (tf-la-step)
  (should (equal tf-la-sequence (list (car tf-la-group))))
  (should-not (or tf-la-loads tf-la-starts)))

(ert-deftest tf-la-libraries-default ()
  "只分段載入已確認的內建套件，最後一步為 Eglot。"
  (should (equal traceforge-lsp--libraries '(ert diff-mode flymake eglot))))

(ert-deftest tf-la-libraries-order ()
  "一次載入一個套件，最後只送出一份檢查，每步還原記憶體回收門檻。"
  (tf-la-libraries tf-la-go
    (let ((threshold gc-cons-threshold))
      (tf-la-first-step)
      (should (= threshold gc-cons-threshold))
      (tf-la-step)
      (should (equal tf-la-sequence (reverse tf-la-group)))
      (should-not (or tf-la-loads tf-la-starts))
      (tf-la-step)
      (should (equal tf-la-starts (list tf-la-go)))
      (should-not traceforge-lsp--timer)
      (should (= threshold gc-cons-threshold)))))

(ert-deftest tf-la-libraries-skip ()
  "跳過已載入的套件。"
  (tf-la-libraries tf-la-go
    (provide (car tf-la-group))
    (traceforge-lsp-mode 1)
    (tf-la-step)
    (should (equal tf-la-sequence (cdr tf-la-group)))
    (should-not tf-la-starts)
    (tf-la-step)
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-libraries-revoke ()
  "兩步之間撤銷信任就停止載入。"
  (tf-la-libraries tf-la-go
    (tf-la-first-step)
    (tf-la-trust root 'preview)
    (tf-la-wait)
    (should (equal tf-la-sequence (list (car tf-la-group))))
    (should-not (or traceforge-lsp--timer tf-la-loads tf-la-starts))))

(ert-deftest tf-la-libraries-close ()
  "兩步之間關閉候選分頁，不再載入。"
  (tf-la-libraries tf-la-go
    (tf-la-first-step)
    (traceforge-workbench-close file)
    (tf-la-wait)
    (should (equal tf-la-sequence (list (car tf-la-group))))
    (should-not (or traceforge-lsp--timer tf-la-loads tf-la-starts))))

(ert-deftest tf-la-libraries-stop ()
  "停用模式會取消後續載入。"
  (tf-la-libraries tf-la-go
    (tf-la-first-step)
    (traceforge-lsp-mode -1)
    (tf-la-wait)
    (should (equal tf-la-sequence (list (car tf-la-group))))
    (should-not (or traceforge-lsp--timer tf-la-loads tf-la-starts))))

(defun tf-la-other-tab (root original)
  "先在 ROOT 開啟另一個分頁，回到 ORIGINAL 後回傳該分頁。"
  (prog1 (tf-la-open root tf-la-peer)
    (traceforge-workbench-open (buffer-file-name original))
    (redisplay t)))

(defun tf-la-early-tick (target)
  "換到 TARGET 後，在重繪通知之前送達舊的計時器回呼。"
  (cancel-timer traceforge-lsp--timer)
  (set-window-buffer (traceforge-workbench-editor-window) target)
  (tf-la-step))

(ert-deftest tf-la-switch-before-continue ()
  "分頁已換但重繪尚未通知時，不讓上一頁的計時器繼續載入套件。"
  (tf-la-libraries tf-la-go
    (let ((target (tf-la-other-tab root file)))
      (tf-la-first-step)
      (tf-la-early-tick target)
      (should (equal tf-la-sequence (list (car tf-la-group))))
      (should-not tf-la-starts)
      (should (timerp traceforge-lsp--timer))
      (tf-la-wait 0.07)
      (should (equal tf-la-sequence (list (car tf-la-group))))
      (should-not tf-la-starts)
      (tf-la-wait)
      (should (equal tf-la-sequence (reverse tf-la-group)))
      (should (equal tf-la-starts (list tf-la-peer))))))

(ert-deftest tf-la-switch-from-project ()
  "焦點在 Project 時，重繪也會排程檢查編輯區的新分頁。"
  (tf-la tf-la-go
    (let ((target (tf-la-other-tab root file)))
      (tf-la-enable)
      (should (equal tf-la-starts (list tf-la-go)))
      (traceforge-workbench-project)
      (redisplay t)
      (let ((project (selected-window))
            (editor (traceforge-workbench-editor-window)))
        (should-not (eq project editor))
        (should-not traceforge-lsp--timer)
        (set-window-buffer editor target)
        (tf-la-wait 0.07)
        (should (timerp traceforge-lsp--timer))
        (should (equal tf-la-starts (list tf-la-go)))
        (tf-la-wait)
        (should (equal tf-la-starts (list tf-la-peer tf-la-go)))
        (should (eq (selected-window) project))))))

(ert-deftest tf-la-switch-before-start ()
  "不必預載時，分頁已換但尚未重繪也要重新等候。"
  (tf-la tf-la-go
    (let ((target (tf-la-other-tab root file)))
      (traceforge-lsp-mode 1)
      (tf-la-early-tick target)
      (should-not (or tf-la-loads tf-la-starts))
      (should (timerp traceforge-lsp--timer))
      (tf-la-wait 0.07)
      (should-not (or tf-la-loads tf-la-starts))
      (tf-la-wait)
      (should (equal tf-la-starts (list tf-la-peer))))))

(ert-deftest tf-la-libraries-switch ()
  "第一步後出現新文件，重新等候且不重載舊套件。"
  (tf-la-libraries tf-la-go
    (tf-la-first-step)
    (tf-la-open root tf-la-peer)
    (tf-la-wait 0.07)
    (should (equal tf-la-sequence (list (car tf-la-group))))
    (tf-la-wait)
    (should (equal tf-la-sequence (reverse tf-la-group)))
    (should (equal tf-la-starts (list tf-la-peer)))))

(ert-deftest tf-la-libraries-failure ()
  "內建套件載入失敗時暫停本輪，只提示一次且保留編輯功能。"
  (tf-la-libraries tf-la-go
    (tf-la-write (expand-file-name "tf-la-two.el" traceforge-lsp-directory)
                 (format "(error %S)" tf-la-failure))
    (let ((original (symbol-function 'message)) errors)
      (cl-letf (((symbol-function 'message)
                 (lambda (&rest args)
                   (when (and (car args) (string-search tf-la-failure (apply #'format args)))
                     (push args errors))
                   (apply original args))))
        (tf-la-first-step)
        (tf-la-step)
        (insert "// edit")
        (tf-la-open root tf-la-peer)
        (tf-la-wait)
        (should (buffer-modified-p file))
        (should (= 1 (length errors)))
        (should-not (or tf-la-loads tf-la-starts))))))

(ert-deftest tf-la-libraries-preview ()
  "未信任的文件不載入清單內套件。"
  (tf-la-libraries tf-la-go
    (tf-la-trust root 'preview)
    (tf-la-enable)
    (should-not (or tf-la-sequence tf-la-loads tf-la-starts))))

(ert-deftest tf-la-libraries-text ()
  "非 Go 文件不載入清單內套件。"
  (tf-la-libraries tf-la-text
    (tf-la-enable)
    (should-not (or tf-la-sequence tf-la-loads tf-la-starts))))

(defun tf-la-outside ()
  "取得與目前專案同名前綴的相鄰目錄。"
  (concat (directory-file-name (traceforge-workbench-root)) "-old/"))

(ert-deftest tf-la-outside-first ()
  "先開專案外同名前綴目錄的唯讀 Go 分頁，回到專案內仍可正常連線。"
  (tf-la-libraries tf-la-text
    (tf-la-open (tf-la-outside) tf-la-peer)
    (read-only-mode 1)
    (traceforge-lsp-mode 1)
    (tf-la-step)
    (should-not (or tf-la-sequence tf-la-loads tf-la-starts traceforge-lsp--timer
                    traceforge-lsp--checked traceforge-lsp--failed))
    (tf-la-open root tf-la-go)
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-outside-edit ()
  "離開已修改的專案外分頁後不為它安排背景檢查。"
  (tf-la tf-la-go
    (tf-la-open (tf-la-outside) tf-la-peer)
    (traceforge-lsp-mode 1)
    (insert "// outside")
    (traceforge-workbench-open (buffer-file-name file))
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-go)))
    (should-not traceforge-lsp--timer)))

(ert-deftest tf-la-outside-rename ()
  "移到專案外不再要求服務，移回後重新要求一次。"
  (tf-la tf-la-go
    (tf-la-enable)
    (make-directory (tf-la-outside))
    (set-visited-file-name (expand-file-name tf-la-peer (tf-la-outside)) t)
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-go)))
    (set-visited-file-name (expand-file-name tf-la-go root) t)
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-go tf-la-go)))))

(ert-deftest tf-la-outside-case ()
  "專案目錄比對忽略大小寫。"
  (tf-la tf-la-text
    (tf-la-open (downcase root) tf-la-go)
    (tf-la-enable)
    (should (equal tf-la-starts (list tf-la-go)))))

(defconst tf-la-unsupported "此文件不支援語言服務" "無對應服務的分頁。")
(defconst tf-la-preparing "Go 語言服務準備中" "等待自動啟動的狀態。")
(defconst tf-la-backend-reasons
  '("Go 工作區檢查中" "Go 語言服務連線中" "Go 語言服務未接管此文件" "未找到 gopls")
  "後端的檢查、連線與錯誤狀態。")

(defvar traceforge-lsp-state-hook)

(ert-deftest tf-la-state-change ()
  "啟用、載入失敗與停用時可在通知中取得新狀態，隔離接收端錯誤。"
  (tf-la tf-la-go
    (let* (states (traceforge-lsp-directory nil)
           (traceforge-lsp-state-hook
            (list (lambda () (signal 'quit nil)) (lambda () (error "通知接收端測試"))
                  (lambda () (push (with-current-buffer file (traceforge-lsp-server)) states)))))
      (traceforge-lsp-mode 1)
      (should (equal (car states) tf-la-preparing))
      (tf-la-step)
      (should (equal (car states) "Go 語言服務載入失敗"))
      (traceforge-lsp-mode -1)
      (should (equal (car states) "語言服務未啟用")))))

(ert-deftest tf-la-state-forward ()
  "只在啟用時轉送 Go 的狀態通知。"
  (tf-la tf-la-go
    (let* ((count 0) (traceforge-lsp-state-hook (list (lambda () (cl-incf count)))))
      (traceforge-lsp-mode 1)
      (setq count 0)
      (run-hooks 'traceforge-go-lsp-state-hook)
      (should (= count 1))
      (traceforge-lsp-mode -1)
      (setq count 0)
      (run-hooks 'traceforge-go-lsp-state-hook)
      (should (zerop count)))))

(ert-deftest tf-la-server-type ()
  "其他格式與未加入工作台的 Go 文件不可查詢，缺少編輯套件時另行提示。"
  (tf-la tf-la-text
    (should (equal (traceforge-lsp-server) tf-la-unsupported))
    (with-temp-buffer
      (setq buffer-file-name (expand-file-name tf-la-peer root) major-mode 'go-mode)
      (should (equal (traceforge-lsp-server) tf-la-unsupported)))
    (tf-la-open root tf-la-go)
    (fundamental-mode)
    (should (equal (traceforge-lsp-server) "Go 編輯模式未啟用，請確認已安裝 go-mode"))
    (should-not (or tf-la-loads tf-la-starts (featurep 'eglot)))))

(ert-deftest tf-la-server-states ()
  "區分未啟用、自動啟動停用、載入失敗與未信任。"
  (tf-la tf-la-go
    (should (equal (traceforge-lsp-server) "語言服務未啟用"))
    (let ((traceforge-lsp-auto-start nil))
      (traceforge-lsp-mode 1)
      (should (equal (traceforge-lsp-server) "語言服務自動啟動已停用"))
      (traceforge-lsp-mode -1))
    (let ((traceforge-lsp-directory nil))
      (traceforge-lsp-mode 1)
      (tf-la-step)
      (should traceforge-lsp--failed)
      (should (equal (traceforge-lsp-server) "Go 語言服務載入失敗")))
    (tf-la-trust root 'preview)
    (should (equal (traceforge-lsp-server) "工作台尚未信任此專案"))
    (should-not (or tf-la-loads tf-la-starts (featurep 'eglot)))))

(ert-deftest tf-la-server-prepare ()
  "準備期間取得狀態不預載、排程或要求連線，重新信任也先回準備中。"
  (tf-la tf-la-go
    (traceforge-lsp-mode 1)
    (let ((timer traceforge-lsp--timer))
      (should (equal (traceforge-lsp-server) tf-la-preparing))
      (should (eq timer traceforge-lsp--timer))
      (should-not (or tf-la-loads tf-la-starts (featurep 'eglot))))
    (tf-la-step)
    (cl-letf (((symbol-function 'traceforge-go-lsp-server) (lambda () tf-la-failure)))
      (should (equal (traceforge-lsp-server) tf-la-failure))
      (tf-la-trust root 'preview)
      (tf-la-trust root 'trusted)
      (should (equal (traceforge-lsp-server) tf-la-preparing))
      (tf-la-step)
      (should (equal (traceforge-lsp-server) tf-la-failure))
      (traceforge-lsp-mode -1)
      (traceforge-lsp-mode 1)
      (should (equal (traceforge-lsp-server) tf-la-preparing)))))

(ert-deftest tf-la-server-tab ()
  "同名目錄前綴與大小寫依自動啟動規則判斷，每個分頁獨立取得狀態。"
  (tf-la tf-la-go
    (traceforge-lsp-mode 1)
    (tf-la-step)
    (let ((server (make-symbol "server")))
      (cl-letf (((symbol-function 'traceforge-go-lsp-server) (lambda () server)))
        (should (eq (traceforge-lsp-server) server))
        (tf-la-open (downcase root) tf-la-peer)
        (should (equal (traceforge-lsp-server) tf-la-preparing))
        (should (eq (with-current-buffer file (traceforge-lsp-server)) server))
        (tf-la-open (tf-la-outside) tf-la-peer)
        (should (equal (traceforge-lsp-server) "專案外的 Go 來源檔不支援語言服務"))))))

(defun tf-la-unexpected (&rest _)
  "測試期間禁止額外載入、查檔、查專案或啟動服務。"
  (ert-fail "意外執行外部操作"))

(ert-deftest tf-la-server-backend ()
  "只回傳現有後端的服務物件或未改寫的原因。"
  (tf-la tf-la-go
    (traceforge-lsp-mode 1)
    (tf-la-step)
    (dolist (reply (cons (make-symbol "server") tf-la-backend-reasons))
      (cl-letf (((symbol-function 'traceforge-go-lsp-server) (lambda () reply))
                ((symbol-function 'traceforge-go-lsp-start) #'tf-la-unexpected)
                ((symbol-function 'traceforge-lsp--load) #'tf-la-unexpected)
                ((symbol-function 'file-exists-p) #'tf-la-unexpected)
                ((symbol-function 'file-truename) #'tf-la-unexpected)
                ((symbol-function 'project-current) #'tf-la-unexpected))
        (should (eq (traceforge-lsp-server) reply))))
    (should-not (featurep 'eglot))))

(ert-deftest tf-la-zz-server-outside ()
  "工作區檢查失敗後改名到專案外，不顯示舊原因。"
  (tf-la-project tf-la-go
    (setq traceforge-lsp-directory (expand-file-name "lisp/" tf-la-root))
    (traceforge-lsp--load)
    (cl-letf (((symbol-function 'traceforge-go-workspace-check)
               (lambda (callback) (funcall callback nil tf-la-failure))))
      (traceforge-lsp-mode 1)
      (tf-la-step)
      (should (equal (traceforge-lsp-server) tf-la-failure))
      (make-directory (tf-la-outside))
      (set-visited-file-name (expand-file-name tf-la-peer (tf-la-outside)) t)
      (tf-la-step)
      (should (equal (traceforge-lsp-server) "專案外的 Go 來源檔不支援語言服務")))))

(ert-deftest tf-la-zz-server-cancel ()
  "等待回應時服務變成錯誤字串，立即取消且不交付遲到結果。"
  (tf-la tf-la-go
    (require 'eglot)
    (require 'traceforge-lsp-query)
    (traceforge-lsp-mode 1)
    (tf-la-step)
    (let ((reply (make-symbol "server")) success notified delivered)
      (cl-letf (((symbol-function 'traceforge-go-lsp-server) (lambda () reply))
                ((symbol-function 'jsonrpc-running-p) (lambda (_) t))
                ((symbol-function 'eglot-server-capable) (lambda (&rest _) t))
                ((symbol-function 'eglot--managed-buffers) (lambda (_) nil))
                ((symbol-function 'eglot--TextDocumentPositionParams) (lambda () nil))
                ((symbol-function 'jsonrpc-async-request)
                 (lambda (_server _method _params &rest options)
                   (setq success (plist-get options :success-fn)) '(1)))
                ((symbol-function 'jsonrpc-notify)
                 (lambda (_server method params) (setq notified (list method params)))))
        (unwind-protect
            (progn
              (should (eq reply (traceforge-lsp-server)))
              (should (traceforge-lsp-query-definition
                       #'traceforge-lsp-server (lambda (&rest _) (setq delivered t))))
              (setq reply tf-la-failure)
              (run-hooks 'post-command-hook)
              (should (equal notified '(:$/cancelRequest (:id 1))))
              (funcall success nil)
              (should-not delivered))
          (traceforge-lsp-query-cancel))))))

(defconst tf-la-python "main.py" "Python 來源檔。")
(defconst tf-la-stub "types.PYI" "大寫副檔名的介面檔。")
(defconst tf-la-python-files '("traceforge-python-workspace.el" "traceforge-python-lsp.el")
  "只有使用 Python 才應載入的模組。")
(defconst tf-la-py-failed "Python 語言服務載入失敗" "本輪 Python 模組無法載入的提示。")
(defvar tf-la-python-stops nil "Python 停止次數。")
(defvar traceforge-python-workspace-script nil)
(defvar traceforge-python-lsp-state-hook nil)

(defmacro tf-la-mixed (initial &rest body)
  "在 INITIAL 分頁啟動前準備兩種語言的公開介面替身。"
  (declare (indent 1))
  `(tf-la ,initial
     (let ((tf-la-files tf-la-python-files))
       (tf-la-fake traceforge-lsp-directory))
     (let ((tf-la-python-stops 0))
       (cl-letf (((symbol-function 'traceforge-python-lsp-start) #'tf-la-start)
                 ((symbol-function 'traceforge-python-lsp-stop) (lambda () (cl-incf tf-la-python-stops)))
                 ((symbol-function 'traceforge-python-lsp-server) (lambda () 'python-server)))
         (unwind-protect (progn ,@body) (traceforge-lsp-mode -1))))))

(ert-deftest tf-la-python-sources ()
  "只依檔名辨認可預覽的來源，不依目前分頁、主模式或檔案是否存在。"
  (cl-letf (((symbol-function 'file-exists-p) #'tf-la-unexpected))
    (dolist (file (list tf-la-go "X.GO" tf-la-python "檔案.PY" tf-la-stub "x.pyi"))
      (should (traceforge-lsp-source-p file)))
    (dolist (file '(nil "" "x.pyw" "y.py.txt" "x.pyi.gz" "x.go/" "py"))
      (should-not (traceforge-lsp-source-p file)))))

(ert-deftest tf-la-python-only ()
  "開啟 Python 不載入 Go，兩種 Python 來源只載入一次。"
  (tf-la-mixed tf-la-python
    (traceforge-lsp-mode 1)
    (should (equal (traceforge-lsp-server) "Python 語言服務準備中"))
    (should-not tf-la-loads)
    (tf-la-step)
    (should (eq (traceforge-lsp-server) 'python-server))
    (tf-la-open root tf-la-stub)
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-stub tf-la-python)))
    (should (equal (reverse tf-la-loads)
                   (mapcar (lambda (name) (list (expand-file-name name traceforge-lsp-directory) nil))
                           tf-la-python-files)))
    (traceforge-lsp-mode -1)
    (should (zerop tf-la-stops))
    (should (= tf-la-python-stops 1))))

(ert-deftest tf-la-python-trust ()
  "預覽時不載入，信任後啟動，撤銷後立即停止。"
  (tf-la-mixed tf-la-python
    (tf-la-trust root 'preview)
    (tf-la-enable)
    (should-not (or tf-la-loads tf-la-starts))
    (should (equal (traceforge-lsp-server) "工作台尚未信任此專案"))
    (tf-la-trust root 'trusted)
    (tf-la-step)
    (should (equal tf-la-starts (list tf-la-python)))
    (let ((before tf-la-python-stops))
      (tf-la-trust root 'preview)
      (should (> tf-la-python-stops before)))))

(ert-deftest tf-la-python-disabled ()
  "停用自動啟動時保留 Python 編輯，不載入或提出服務要求。"
  (tf-la-mixed tf-la-python
    (let ((traceforge-lsp-auto-start nil))
      (tf-la-enable)
      (should (equal (traceforge-lsp-server) "語言服務自動啟動已停用"))
      (should-not (or tf-la-loads tf-la-starts)))))

(ert-deftest tf-la-python-outside ()
  "專案外 Python 來源不啟動服務並提示範圍。"
  (tf-la-mixed tf-la-text
    (tf-la-open (tf-la-outside) tf-la-stub)
    (tf-la-enable)
    (should (equal (traceforge-lsp-server) "專案外的 Python 來源檔不支援語言服務"))
    (should-not (or tf-la-loads tf-la-starts))))

(ert-deftest tf-la-python-mode ()
  "純文字開啟的 Python 分頁不能使用服務。"
  (tf-la-mixed tf-la-python
    (fundamental-mode)
    (tf-la-enable)
    (should (equal (traceforge-lsp-server) "Python 編輯模式未啟用"))
    (should-not (or tf-la-loads tf-la-starts))))

(ert-deftest tf-la-python-observe ()
  "只在啟用期間轉送 Python 服務的狀態通知。"
  (tf-la-mixed tf-la-python
    (let* ((count 0) (traceforge-lsp-state-hook (list (lambda () (cl-incf count)))))
      (traceforge-lsp-mode 1)
      (setq count 0)
      (run-hooks 'traceforge-python-lsp-state-hook)
      (should (= count 1))
      (traceforge-lsp-mode -1)
      (setq count 0)
      (run-hooks 'traceforge-python-lsp-state-hook)
      (should (zerop count)))))

(defun tf-la-broken-module (files)
  "讓 FILES 的服務模組在載入時報錯。"
  (tf-la-write (expand-file-name (cadr files) traceforge-lsp-directory)
               (format "(error %S)" tf-la-failure)))

(ert-deftest tf-la-go-failure-python ()
  "顯示中的 Go 載入失敗，不阻擋背景未儲存的 Python 分頁。"
  (tf-la-mixed tf-la-python
    (insert "x")
    (tf-la-open root tf-la-go)
    (tf-la-broken-module tf-la-files)
    (traceforge-lsp-mode 1)
    (tf-la-step)
    (should (equal (traceforge-lsp-server) "Go 語言服務載入失敗"))
    (tf-la-step)
    (should (equal tf-la-starts (list tf-la-python)))
    (with-current-buffer file (should (eq (traceforge-lsp-server) 'python-server)))))

(ert-deftest tf-la-python-failure-go ()
  "Python 載入失敗後仍可處理背景 Go 分頁，同輪不重試失敗的模組。"
  (tf-la-mixed tf-la-go
    (insert "// edit")
    (tf-la-open root tf-la-python)
    (tf-la-broken-module tf-la-python-files)
    (traceforge-lsp-mode 1)
    (tf-la-step)
    (should (equal (traceforge-lsp-server) tf-la-py-failed))
    (tf-la-step)
    (should (equal tf-la-starts (list tf-la-go)))
    (let ((count (length tf-la-loads)))
      (tf-la-open root tf-la-stub)
      (tf-la-wait)
      (should (equal (traceforge-lsp-server) tf-la-py-failed))
      (should (= count (length tf-la-loads))))))

(defun tf-la-stop-both (first other)
  "啟動兩種語言，讓 FIRST 停止時出錯，核對 OTHER 仍會停止。"
  (tf-la-mixed first
    (traceforge-lsp-mode 1)
    (tf-la-step)
    (tf-la-open root other)
    (tf-la-wait)
    (let (events)
      (cl-letf (((symbol-function 'traceforge-go-lsp-stop)
                 (lambda () (push tf-la-go events) (when (equal first tf-la-go) (error "停止失敗"))))
                ((symbol-function 'traceforge-python-lsp-stop)
                 (lambda () (push tf-la-python events) (when (equal first tf-la-python) (signal 'quit nil)))))
        (condition-case nil (traceforge-lsp-mode -1) ((error quit) nil))
        (should (equal (sort events #'string-lessp) (sort (list first other) #'string-lessp)))))))

(ert-deftest tf-la-go-stop-error ()
  "Go 停止失敗不會漏掉 Python。"
  (tf-la-stop-both tf-la-go tf-la-python))

(ert-deftest tf-la-python-stop-quit ()
  "Python 停止被取消不會漏掉 Go。"
  (tf-la-stop-both tf-la-python tf-la-go))

(defmacro tf-la-with-python (&rest body)
  "收到實際 Python 測試診斷後執行 BODY。"
  (declare (indent 0))
  `(tf-la-project tf-la-python
    (setq traceforge-lsp-directory (expand-file-name "lisp/" tf-la-root))
    (let* ((traceforge-python-workspace-script
            (expand-file-name "scripts/check-python-workspace.ps1" tf-la-root))
           (js (expand-file-name "TraceForge/tools/basedpyright-1.40.3/basedpyright/langserver.index.js" base)))
      (setenv "LOCALAPPDATA" (directory-file-name base))
      (setenv "TRACEFORGE_NODE" nil)
      (setenv "TRACEFORGE_PYTHON" (tf-la-write (expand-file-name "sdk/python.exe" base) "mock"))
      (make-directory (file-name-directory js) t)
      (copy-file (expand-file-name "tests/python-server.js" tf-la-root) js)
      (traceforge-lsp-mode 1)
      (tf-la-step)
      (should-not (equal (traceforge-lsp-server) "此文件不支援語言服務"))
      (tf-la-until (lambda () (and (featurep 'traceforge-python-lsp) (eglot-managed-p)
                                   (flymake-diagnostics))))
      (should (string-search "Python 測試診斷" (flymake-diagnostic-text (car (flymake-diagnostics)))))
      ,@body)))

(ert-deftest tf-la-zz-python-integration ()
  "由自動啟動、實際 Python 路徑檢查及 Node 測試伺服器取得中文診斷。"
  (tf-la-with-python
    (let ((server (traceforge-lsp-server)))
      (should (jsonrpc-running-p server))
      (tf-la-trust root 'preview)
      (should-not (jsonrpc-running-p server)))))

(defun tf-la-python-stopped (reason)
  "確認 Eglot 放開分頁後只顯示 REASON，先前診斷已清除。"
  (tf-la-until (lambda () (not (eglot-managed-p))))
  (should (equal (traceforge-lsp-server) reason))
  (should-not (flymake-diagnostics))
  (should (equal (traceforge-code--problem-state) reason)))

(ert-deftest tf-la-zz-python-problem-revoked ()
  "撤銷信任時不再等待 Python 診斷。"
  (tf-la-with-python
    (require 'traceforge-code)
    (should (eq (traceforge-code--problem-state) 'reported))
    (tf-la-trust root 'preview)
    (tf-la-python-stopped "工作台尚未信任此專案")))

(ert-deftest tf-la-zz-python-problem-exit ()
  "語言服務意外結束時顯示實際原因。"
  (tf-la-with-python
    (require 'traceforge-code)
    (should (eq (traceforge-code--problem-state) 'reported))
    (jsonrpc-notify (traceforge-lsp-server) :traceforge/testExit nil)
    (tf-la-python-stopped "basedpyright 行程意外結束")))

(defconst tf-la-java "Main.java" "Java 來源檔。")
(defconst tf-la-java-files '("traceforge-java-workspace.el" "traceforge-java-lsp.el" "traceforge-java-source.el")
  "只在要求 Java 服務時載入的模組。")
(defvar tf-la-java-stops nil "Java 停止次數。")
(defvar traceforge-java-lsp-state-hook nil)

(defmacro tf-la-three (initial &rest body)
  "從 INITIAL 開始，準備 Go、Python 和 Java 的公開介面替身。"
  (declare (indent 1))
  `(tf-la-mixed ,initial
     (let ((tf-la-files tf-la-java-files))
       (tf-la-fake traceforge-lsp-directory))
     (let ((tf-la-java-stops 0))
       (cl-letf (((symbol-function 'traceforge-java-lsp-start) #'tf-la-start)
                 ((symbol-function 'traceforge-java-lsp-stop) (lambda () (cl-incf tf-la-java-stops)))
                 ((symbol-function 'traceforge-java-lsp-server) (lambda () 'java-server)))
         (unwind-protect (progn ,@body) (traceforge-lsp-mode -1))))))

(ert-deftest tf-la-java-sources ()
  "依檔名辨認 Java 來源。"
  (cl-letf (((symbol-function 'file-exists-p) #'tf-la-unexpected))
    (should (traceforge-lsp-source-p tf-la-java))
    (should (traceforge-lsp-source-p "測試.JAVA"))
    (dolist (file '("Main.class" "Main.java/" "Main.java.txt"))
      (should-not (traceforge-lsp-source-p file)))))

(ert-deftest tf-la-java-only ()
  "開啟 Java 只載入相應的模組，重載文件可以再次要求服務。"
  (tf-la-three tf-la-java
    (traceforge-lsp-mode 1)
    (should (equal (traceforge-lsp-server) "Java 語言服務準備中"))
    (should-not tf-la-loads)
    (tf-la-step)
    (should (eq (traceforge-lsp-server) 'java-server))
    (revert-buffer t t)
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-java tf-la-java)))
    (should (equal (reverse tf-la-loads)
                   (mapcar (lambda (name) (list (expand-file-name name traceforge-lsp-directory) nil))
                           tf-la-java-files)))
    (traceforge-lsp-mode -1)
    (should (zerop tf-la-stops))
    (should (zerop tf-la-python-stops))
    (should (= tf-la-java-stops 1))))

(ert-deftest tf-la-java-trust ()
  "預覽時不載入，信任後啟動，撤銷後立即停止。"
  (tf-la-three tf-la-java
    (tf-la-trust root 'preview)
    (tf-la-enable)
    (should-not (or tf-la-loads tf-la-starts))
    (should (equal (traceforge-lsp-server) "工作台尚未信任此專案"))
    (tf-la-trust root 'trusted)
    (tf-la-step)
    (should (equal tf-la-starts (list tf-la-java)))
    (let ((before tf-la-java-stops))
      (tf-la-trust root 'preview)
      (should (> tf-la-java-stops before)))))

(ert-deftest tf-la-java-disabled ()
  "停用自動啟動時保留 Java 編輯，不載入或提出服務要求。"
  (tf-la-three tf-la-java
    (let ((traceforge-lsp-auto-start nil))
      (tf-la-enable)
      (should (equal (traceforge-lsp-server) "語言服務自動啟動已停用"))
      (should-not (or tf-la-loads tf-la-starts)))))

(ert-deftest tf-la-java-outside ()
  "專案外 Java 來源不啟動服務並提示範圍。"
  (tf-la-three tf-la-text
    (tf-la-open (tf-la-outside) tf-la-java)
    (tf-la-enable)
    (should (equal (traceforge-lsp-server) "專案外的 Java 來源檔不支援語言服務"))
    (should-not (or tf-la-loads tf-la-starts))))

(ert-deftest tf-la-java-mode ()
  "純文字開啟的 Java 分頁不能使用服務。"
  (tf-la-three tf-la-java
    (fundamental-mode)
    (tf-la-enable)
    (should (equal (traceforge-lsp-server) "Java 編輯模式未啟用"))
    (should-not (or tf-la-loads tf-la-starts))))

(ert-deftest tf-la-java-observe ()
  "只在啟用期間轉送 Java 服務的狀態通知。"
  (tf-la-three tf-la-java
    (let* ((count 0) (traceforge-lsp-state-hook (list (lambda () (cl-incf count)))))
      (traceforge-lsp-mode 1)
      (setq count 0)
      (run-hooks 'traceforge-java-lsp-state-hook)
      (should (= count 1))
      (traceforge-lsp-mode -1)
      (setq count 0)
      (run-hooks 'traceforge-java-lsp-state-hook)
      (should (zerop count)))))

(defun tf-la-java-background (failure)
  "模擬 Java 載入或啟動 FAILURE，核對其他分頁仍可要求服務。"
  (tf-la-three tf-la-go
    (insert "// edit")
    (tf-la-open root tf-la-python)
    (insert "# edit")
    (tf-la-open root tf-la-java)
    (when (eq failure 'load) (tf-la-broken-module tf-la-java-files))
    (let (started)
      (cl-letf (((symbol-function 'traceforge-java-lsp-start)
                 (lambda () (setq started t) (error "連線失敗"))))
        (traceforge-lsp-mode 1)
        (tf-la-step)
        (if (eq failure 'load)
            (should (equal (traceforge-lsp-server) "Java 語言服務載入失敗"))
          (should started))))
    (tf-la-step)
    (tf-la-step)
    (should (equal (sort tf-la-starts #'string-lessp)
                   (sort (list tf-la-go tf-la-python) #'string-lessp)))))

(ert-deftest tf-la-java-load-failure ()
  "Java 模組損壞不阻擋背景 Go 與 Python 分頁。"
  (tf-la-java-background 'load))

(ert-deftest tf-la-java-start-failure ()
  "Java 啟動失敗不阻擋背景 Go 與 Python 分頁。"
  (tf-la-java-background 'start))

(defconst tf-la-pom "pom.xml" "沒有語言服務的 Maven 分頁。")
(defconst tf-la-helper "Helper.java" "第二份 Java 來源檔。")

(defmacro tf-la-manual (&rest body)
  "焦點留在 POM，背景保留尚未啟動的 Java 文件。"
  (declare (indent 0))
  `(tf-la-three tf-la-java
     (let ((pom (tf-la-open root tf-la-pom)))
       (traceforge-lsp-mode 1)
       ,@body)))

(defun tf-la-focus (buffer)
  "確認焦點和編輯區仍在 BUFFER。"
  (should (eq (current-buffer) buffer))
  (should (eq (selected-window) (traceforge-workbench-editor-window)))
  (should (eq (window-buffer) buffer)))

(defun tf-la-prepare (buffer)
  "準備 BUFFER 的模組，確認在原文件非同步交付一次。"
  (let (calls)
    (should-not (traceforge-lsp-prepare-java buffer (lambda () (push (current-buffer) calls))))
    (should-not calls)
    (tf-la-wait)
    (should (equal calls (list buffer)))))

(ert-deftest tf-la-explicit-background ()
  "只準備未修改的背景分頁，不變更焦點或要求服務。"
  (tf-la-manual
    (tf-la-prepare file)
    (should (equal (reverse tf-la-loads)
                   (mapcar (lambda (name) (list (expand-file-name name traceforge-lsp-directory) nil))
                           tf-la-java-files)))
    (should-not tf-la-starts)
    (tf-la-focus pom)))

(ert-deftest tf-la-explicit-loaded ()
  "已載入的分頁仍非同步回呼，不重載也不重啟。"
  (tf-la-three tf-la-java
    (tf-la-enable)
    (let ((loads tf-la-loads))
      (tf-la-prepare file)
      (should (eq loads tf-la-loads))
      (should (equal tf-la-starts (list tf-la-java))))))

(ert-deftest tf-la-explicit-busy ()
  "同時只能準備一次，在回呼中則可提出下一次。"
  (tf-la-manual
    (let ((count 0))
      (traceforge-lsp-prepare-java
       file (lambda ()
              (cl-incf count)
              (traceforge-lsp-prepare-java file (lambda () (cl-incf count)))))
      (should-error (traceforge-lsp-prepare-java file #'ignore) :type 'user-error)
      (tf-la-wait)
      (should (= count 2))
      (should-not tf-la-starts))))

(ert-deftest tf-la-explicit-stale-closed ()
  "分頁關閉後不執行原回呼。"
  (tf-la-manual
    (let (called)
      (traceforge-lsp-prepare-java file (lambda () (setq called t)))
      (traceforge-workbench-close file)
      (tf-la-wait)
      (should-not called)
      (should-not tf-la-loads))))

(ert-deftest tf-la-explicit-stale-renamed ()
  "改為其他 Java 檔名後不執行原回呼。"
  (tf-la-manual
    (let (called)
      (traceforge-lsp-prepare-java file (lambda () (setq called t)))
      (with-current-buffer file (set-visited-file-name (expand-file-name tf-la-helper root) t))
      (tf-la-wait)
      (should-not called)
      (should (buffer-modified-p file))
      (should (equal tf-la-starts (list tf-la-helper))))))

(ert-deftest tf-la-explicit-stale-mode ()
  "切換為純文字後不執行原回呼。"
  (tf-la-manual
    (let (called)
      (traceforge-lsp-prepare-java file (lambda () (setq called t)))
      (with-current-buffer file (fundamental-mode))
      (tf-la-wait)
      (should-not called)
      (should-not tf-la-loads))))

(ert-deftest tf-la-explicit-stale-revoke ()
  "撤銷信任後不執行原回呼。"
  (tf-la-manual
    (let (called)
      (traceforge-lsp-prepare-java file (lambda () (setq called t)))
      (tf-la-trust root 'preview)
      (tf-la-wait)
      (should-not called)
      (should-not tf-la-loads))))

(ert-deftest tf-la-explicit-stale-disable ()
  "停用語言服務後不執行原回呼。"
  (tf-la-manual
    (let (called)
      (traceforge-lsp-prepare-java file (lambda () (setq called t)))
      (traceforge-lsp-mode -1)
      (tf-la-wait)
      (should-not called)
      (should-not tf-la-loads))))

(ert-deftest tf-la-explicit-stale-reset ()
  "其他分頁改名而進入新一輪檢查後不執行原回呼。"
  (tf-la-manual
    (let (called)
      (traceforge-lsp-prepare-java file (lambda () (setq called t)))
      (set-visited-file-name (expand-file-name tf-la-text root) t)
      (tf-la-wait)
      (should-not called)
      (should-not tf-la-loads))))

(ert-deftest tf-la-explicit-reject-invalid ()
  "回呼並非函式時拒絕準備。"
  (tf-la-manual
    (should-error (traceforge-lsp-prepare-java file nil) :type 'user-error)
    (should-not tf-la-loads)))

(ert-deftest tf-la-explicit-reject-non-java ()
  "非 Java 分頁時拒絕準備。"
  (tf-la-manual
    (should-error (traceforge-lsp-prepare-java pom #'ignore) :type 'user-error)
    (should-not tf-la-loads)))

(ert-deftest tf-la-explicit-reject-outside ()
  "專案外 Java 分頁時拒絕準備。"
  (tf-la-manual
    (tf-la-open (tf-la-outside) tf-la-java)
    (should-error (traceforge-lsp-prepare-java (current-buffer) #'ignore) :type 'user-error)
    (should-not tf-la-loads)))

(ert-deftest tf-la-explicit-reject-trust ()
  "預覽模式時拒絕準備。"
  (tf-la-manual
    (tf-la-trust root 'preview)
    (should-error (traceforge-lsp-prepare-java file #'ignore) :type 'user-error)
    (should-not tf-la-loads)))

(ert-deftest tf-la-explicit-reject-off ()
  "自動啟動已關閉時拒絕準備。"
  (tf-la-manual
    (setq traceforge-lsp-auto-start nil)
    (should-error (traceforge-lsp-prepare-java file #'ignore) :type 'user-error)
    (should-not tf-la-loads)))

(ert-deftest tf-la-explicit-reject-inactive ()
  "停用模式時拒絕準備。"
  (tf-la-manual
    (traceforge-lsp-mode -1)
    (should-error (traceforge-lsp-prepare-java file #'ignore) :type 'user-error)
    (should-not tf-la-loads)))

(ert-deftest tf-la-explicit-reject-wrong-mode ()
  "Java 未啟用編輯模式時拒絕準備。"
  (tf-la-manual
    (with-current-buffer file (fundamental-mode))
    (should-error (traceforge-lsp-prepare-java file #'ignore) :type 'user-error)
    (should-not tf-la-loads)))

(defmacro tf-la-report (&rest body)
  "執行 BODY，確認模擬的錯誤有提示。"
  (declare (indent 0))
  `(let ((original (symbol-function 'message)) found)
     (cl-letf (((symbol-function 'message)
                (lambda (&rest args)
                  (when (and (car args) (string-search tf-la-failure (apply #'format args)))
                    (setq found t))
                  (apply original args))))
       ,@body)
     (should found)))

(ert-deftest tf-la-explicit-libraries ()
  "逐步載入內建套件，自動排程與手動準備不重複載入。"
  (tf-la-manual
    (let ((traceforge-lsp--libraries tf-la-group)
          (load-path (cons traceforge-lsp-directory load-path))
          (tf-la-sequence nil) done)
      (unwind-protect
          (progn
            (dolist (library tf-la-group)
              (tf-la-write (expand-file-name (concat (symbol-name library) ".el") traceforge-lsp-directory)
                           (format "(push '%s tf-la-sequence)\n(provide '%s)\n" library library)))
            (tf-la-open root tf-la-go)
            (redisplay t)
            (traceforge-lsp-prepare-java file (lambda () (setq done (current-buffer))))
            (should-not (or done tf-la-sequence tf-la-loads))
            (tf-la-step)
            (should (equal tf-la-sequence (list (car tf-la-group))))
            (tf-la-wait)
            (should (eq done file))
            (should (equal tf-la-sequence (reverse tf-la-group)))
            (should (equal tf-la-starts (list tf-la-go)))
            (should (= 5 (length tf-la-loads))))
        (setq features (seq-difference features tf-la-group))))))

(ert-deftest tf-la-explicit-retry ()
  "Java 載入失敗可再次準備，完成後自動啟動能再處理。"
  (tf-la-manual
    (tf-la-broken-module tf-la-java-files)
    (let (called)
      (tf-la-report
        (traceforge-lsp-prepare-java file (lambda () (setq called t)))
        (tf-la-wait))
      (should-not called))
    (with-current-buffer file
      (should (equal (traceforge-lsp-server) "Java 語言服務載入失敗")))
    (let ((tf-la-files tf-la-java-files)) (tf-la-fake traceforge-lsp-directory))
    (tf-la-prepare file)
    (should-not tf-la-starts)
    (traceforge-workbench-open (buffer-file-name file))
    (tf-la-wait)
    (should (equal tf-la-starts (list tf-la-java)))))

(ert-deftest tf-la-explicit-callback-error ()
  "回呼錯誤有提示，不會停用其他語言或讓準備要求卡住。"
  (tf-la-manual
    (tf-la-open root tf-la-go)
    (tf-la-report
      (traceforge-lsp-prepare-java file (lambda () (error "%s" tf-la-failure)))
      (tf-la-wait))
    (should (equal tf-la-starts (list tf-la-go)))
    (tf-la-open root tf-la-python)
    (tf-la-prepare file)
    (should (equal tf-la-starts (list tf-la-python tf-la-go)))))

(ert-deftest tf-la-explicit-restart-first ()
  "POM 仍有焦點時立即為指定文件啟動一次。"
  (tf-la-three tf-la-java
    (tf-la-enable)
    (let ((pom (tf-la-open root tf-la-pom)))
      (traceforge-lsp-restart-java file)
      (should (= tf-la-java-stops 1))
      (should (equal tf-la-starts (list tf-la-java tf-la-java)))
      (tf-la-focus pom)
      (traceforge-workbench-open (buffer-file-name file))
      (tf-la-wait)
      (should (= (length tf-la-starts) 2))
      (should (eq (traceforge-lsp-server) 'java-server)))))

(ert-deftest tf-la-explicit-restart-pending ()
  "已送出的工作區檢查要先取消，再提出新要求。"
  (tf-la-three tf-la-java
    (let (events pending)
      (cl-letf (((symbol-function 'traceforge-java-lsp-start)
                 (lambda ()
                   (push (if pending 'overlap 'start) events)
                   (setq pending (make-symbol "查詢"))))
                ((symbol-function 'traceforge-java-lsp-stop)
                 (lambda () (push 'cancel events) (setq pending nil))))
        (tf-la-enable)
        (let ((old pending))
          (should old)
          (traceforge-lsp-restart-java file)
          (should (equal events '(start cancel start)))
          (should pending)
          (should-not (eq pending old)))))))

(ert-deftest tf-la-explicit-restart-unloaded ()
  "尚未載入模組時拒絕，不停止也不啟動。"
  (tf-la-manual
    (should-error (traceforge-lsp-restart-java file) :type 'user-error)
    (should (zerop tf-la-java-stops))
    (should-not (or tf-la-loads tf-la-starts))))

(ert-deftest tf-la-explicit-restart-wrong ()
  "拒絕不適用的分頁，原有 Java 服務保持可用。"
  (tf-la-three tf-la-java
    (tf-la-enable)
    (let ((pom (tf-la-open root tf-la-pom)))
      (should-error (traceforge-lsp-restart-java pom) :type 'user-error)
      (should (zerop tf-la-java-stops))
      (with-current-buffer file (should (eq (traceforge-lsp-server) 'java-server))))))

(ert-deftest tf-la-explicit-restart-close ()
  "停止時分頁已關閉，不再要求服務。"
  (tf-la-three tf-la-java
    (tf-la-enable)
    (tf-la-open root tf-la-pom)
    (cl-letf (((symbol-function 'traceforge-java-lsp-stop)
               (lambda () (traceforge-workbench-close file))))
      (traceforge-lsp-restart-java file))
    (should-not (memq file (traceforge-workbench-tabs)))
    (should (equal tf-la-starts (list tf-la-java)))))

(ert-deftest tf-la-explicit-restart-notification ()
  "重啟期間的通知可使原要求失效。"
  (tf-la-three tf-la-java
    (tf-la-enable)
    (tf-la-open root tf-la-pom)
    (let ((traceforge-lsp-state-hook
           (list (lambda ()
                   (when (memq file (traceforge-workbench-tabs))
                     (traceforge-workbench-close file))))))
      (traceforge-lsp-restart-java file))
    (should-not (memq file (traceforge-workbench-tabs)))
    (should (equal tf-la-starts (list tf-la-java)))))

(ert-deftest tf-la-explicit-restart-only ()
  "只停止 Java 並重設其記錄，未儲存的另一份 Java 依一般排程再次要求。"
  (tf-la-three tf-la-java
    (tf-la-enable)
    (let* ((go (tf-la-open root tf-la-go))
           (python (progn (tf-la-wait) (tf-la-open root tf-la-python)))
           (peer (progn (tf-la-wait) (tf-la-open root tf-la-helper))))
      (insert "// 改動")
      (tf-la-wait)
      (should (equal tf-la-starts (list tf-la-helper tf-la-python tf-la-go tf-la-java)))
      (tf-la-open root tf-la-pom)
      (setq tf-la-starts nil)
      (traceforge-lsp-restart-java file)
      (should (equal tf-la-starts (list tf-la-java)))
      (with-current-buffer peer
        (should (equal (traceforge-lsp-server) "Java 語言服務準備中")))
      (cl-letf (((symbol-function 'traceforge-go-lsp-server) (lambda () 'go-server)))
        (with-current-buffer go (should (eq (traceforge-lsp-server) 'go-server))))
      (with-current-buffer python (should (eq (traceforge-lsp-server) 'python-server)))
      (tf-la-wait)
      (should (equal tf-la-starts (list tf-la-helper tf-la-java)))
      (should (= tf-la-java-stops 1))
      (should (zerop tf-la-stops))
      (should (zerop tf-la-python-stops)))))

(defun tf-la-restart-error (function)
  "Java 重啟在 FUNCTION 失敗時須通報，且不停止其他語言。"
  (tf-la-three tf-la-java
    (tf-la-enable)
    (tf-la-open root tf-la-pom)
    (let* ((events 0) (traceforge-lsp-state-hook (list (lambda () (cl-incf events)))))
      (cl-letf (((symbol-function function) (lambda () (error "%s" tf-la-failure))))
        (tf-la-report (traceforge-lsp-restart-java file)))
      (should (> events 0))
      (should (equal tf-la-starts (list tf-la-java)))
      (should (zerop tf-la-stops))
      (should (zerop tf-la-python-stops)))))

(ert-deftest tf-la-explicit-restart-stop-error ()
  "停止失敗不要求新服務。"
  (tf-la-restart-error 'traceforge-java-lsp-stop))

(ert-deftest tf-la-explicit-restart-start-error ()
  "啟動失敗仍需提示及通知。"
  (tf-la-restart-error 'traceforge-java-lsp-start))

(ert-deftest tf-la-explicit-yield ()
  "手動準備每次只載入一個套件，兩次之間撤銷信任就停下。"
  (tf-la-manual
    (let ((traceforge-lsp--libraries tf-la-group)
          (load-path (cons traceforge-lsp-directory load-path))
          (tf-la-sequence nil) called)
      (unwind-protect
          (progn
            (tf-la-write (expand-file-name "tf-la-one.el" traceforge-lsp-directory)
                         (concat "(push 'tf-la-one tf-la-sequence)\n"
                                 "(run-at-time 0 nil #'tf-la-trust (traceforge-workbench-root) 'preview)\n"
                                 "(provide 'tf-la-one)\n"))
            (tf-la-write (expand-file-name "tf-la-two.el" traceforge-lsp-directory)
                         "(push 'tf-la-two tf-la-sequence)\n(provide 'tf-la-two)\n")
            (traceforge-lsp-prepare-java file (lambda () (setq called t)))
            (tf-la-wait)
            (should (equal tf-la-sequence (list (car tf-la-group))))
            (should-not (traceforge-trust-ui-session))
            (should-not (or tf-la-loads called)))
        (setq features (seq-difference features tf-la-group))))))

(ert-deftest tf-la-explicit-release ()
  "分頁關閉或信任撤銷後，可再次為有效分頁要求準備。"
  (tf-la-three tf-la-java
    (let ((peer (tf-la-open root tf-la-helper)) called)
      (tf-la-open root tf-la-pom)
      (traceforge-lsp-mode 1)
      (traceforge-lsp-prepare-java file (lambda () (setq called t)))
      (traceforge-workbench-close file)
      (tf-la-wait)
      (should-not called)
      (tf-la-prepare peer)
      (traceforge-lsp-prepare-java peer (lambda () (setq called t)))
      (tf-la-trust root 'preview)
      (tf-la-trust root 'trusted)
      (tf-la-prepare peer)
      (should-not called)
      (should-not tf-la-starts))))

(defun tf-la-background (root name)
  "在測試 ROOT 建立已知的普通文件 NAME，保持前景不變。"
  (let* ((path (tf-la-write (expand-file-name name root) ""))
         (buffer (car (traceforge-workbench-open-background path))))
    (push buffer tf-la-buffers)
    buffer))

(defmacro tf-la-bg (initial name &rest body)
  "從 INITIAL 提出 NAME 背景要求，讓 BODY 控制檢查及服務結果。"
  (declare (indent 2))
  `(tf-la-three ,initial
     (let* ((target (tf-la-background root ,name))
            (origin-server (make-symbol "連線"))
            (target-server origin-server) (managed t)
            (status nil)
            (reported (lambda () (if (eq (current-buffer) file) origin-server target-server)))
            (progress (lambda () (if (eq (current-buffer) file) 'ready status))))
       (cl-letf (((symbol-function 'eglot-managed-p)
                  (lambda () (and managed (eq (current-buffer) target))))
                 ((symbol-function 'eglot-current-server) reported)
                 ((symbol-function 'traceforge-go-lsp-server) reported)
                 ((symbol-function 'traceforge-java-lsp-server) reported)
                 ((symbol-function 'traceforge-python-lsp-server) reported)
                 ((symbol-function 'traceforge-go-lsp-status) progress)
                 ((symbol-function 'traceforge-java-lsp-status) progress)
                 ((symbol-function 'traceforge-python-lsp-status) progress))
         (tf-la-enable)
         (should (equal tf-la-starts (list ,initial)))
         ,@body))))

(defmacro tf-la-bg-join (test initial peer)
  "建立 TEST，從 INITIAL 核對同語言背景檔案 PEER。"
  `(ert-deftest ,test ()
     "未修改的指定分頁可以加入原服務，不改變前景或最近檔案。"
     (tf-la-bg ,initial ,peer
       (let ((request (traceforge-lsp-request-background target)))
         (should request)
         (should (equal tf-la-starts (list ,peer ,initial)))
         (should (eq (traceforge-lsp-background-state request) 'checking))
         (setq status 'ready)
         (with-temp-buffer
           (let ((here (current-buffer)))
             (should (eq (traceforge-lsp-background-state request) 'ready))
             (should (eq (current-buffer) here))))
         (tf-la-focus file)
         (should (equal (traceforge-workbench-history) (list (buffer-file-name file))))))))

(tf-la-bg-join tf-la-bg-go tf-la-go tf-la-peer)
(tf-la-bg-join tf-la-bg-python tf-la-python tf-la-stub)
(tf-la-bg-join tf-la-bg-java tf-la-java tf-la-helper)

(ert-deftest tf-la-bg-checked ()
  "檢查中與就緒的重複要求不會重啟。"
  (tf-la-bg tf-la-go tf-la-peer
    (let ((one (traceforge-lsp-request-background target))
          (two (traceforge-lsp-request-background target)))
      (should one)
      (should (eq (traceforge-lsp-background-state two) 'checking))
      (setq status 'ready)
      (should (eq (traceforge-lsp-background-state (traceforge-lsp-request-background target)) 'ready))
      (should (eq (traceforge-lsp-background-state one) 'ready))
      (should (equal tf-la-starts (list tf-la-peer tf-la-go))))))

(ert-deftest tf-la-bg-failed ()
  "失敗狀態保留原始原因，同輪不重試。"
  (tf-la-bg tf-la-go tf-la-peer
    (should (traceforge-lsp-request-background target))
    (setq status "找不到工作區")
    (let ((again (traceforge-lsp-request-background target)))
      (should (equal (traceforge-lsp-background-state again) status))
      (should (equal tf-la-starts (list tf-la-peer tf-la-go))))))

(ert-deftest tf-la-bg-starting ()
  "背景目標正在建立新連線時直接拒絕。"
  (tf-la-bg tf-la-go tf-la-peer
    (let ((request (traceforge-lsp-request-background target)))
      (should request)
      (setq status 'starting target-server (make-symbol "其他連線"))
      (should (stringp (traceforge-lsp-background-state request))))))

(defmacro tf-la-bg-checking (&rest body)
  "進入已由原 Java 服務接管但仍在確認來源的狀態後執行 BODY。"
  (declare (indent 0))
  `(tf-la-bg tf-la-java tf-la-helper
     (let ((request (traceforge-lsp-request-background target)))
       (should (eq (traceforge-lsp-background-state request) 'checking))
       (setq status 'starting)
       (should (eq (traceforge-lsp-background-state request) 'checking))
       ,@body)))

(ert-deftest tf-la-bg-membership ()
  "建置專案的新分頁由同一服務接管，尚在確認來源時繼續等候。"
  (tf-la-bg-checking
    (setq status 'ready)
    (should (eq (traceforge-lsp-background-state request) 'ready))))

(ert-deftest tf-la-bg-excluded ()
  "同一個服務完成核對後排除目標，原樣回傳原因。"
  (tf-la-bg-checking
    (setq status "未納入")
    (should (equal (traceforge-lsp-background-state request) status))))

(ert-deftest tf-la-bg-reimport ()
  "來源開始重新匯入後即使目標狀態沒變也須失效。"
  (tf-la-bg-checking
    (setq origin-server "正在重新匯入")
    (should (string-search "失效" (traceforge-lsp-background-state request)))))

(ert-deftest tf-la-bg-not-managed ()
  "目標正在建立連線且尚未接管，不能呼叫 Eglot 查詢服務。"
  (tf-la-bg tf-la-java tf-la-helper
    (let ((request (traceforge-lsp-request-background target)))
      (setq managed nil status 'starting)
      (cl-letf (((symbol-function 'eglot-current-server) #'tf-la-unexpected))
        (should (stringp (traceforge-lsp-background-state request)))))))

(ert-deftest tf-la-bg-other-module ()
  "另一個 Go 模組有就緒連線仍須拒絕。"
  (tf-la-bg tf-la-go tf-la-peer
    (let ((request (traceforge-lsp-request-background target)))
      (should request)
      (setq status 'ready target-server (make-symbol "連線"))
      (should (string-search "同一" (traceforge-lsp-background-state request))))))

(ert-deftest tf-la-bg-unmanaged ()
  "語言模組已就緒但尚未接管時保留原因。"
  (tf-la-bg tf-la-go tf-la-peer
    (let ((request (traceforge-lsp-request-background target)))
      (should request)
      (setq status 'ready target-server "未接管")
      (should (equal target-server (traceforge-lsp-background-state request))))))

(ert-deftest tf-la-bg-others ()
  "明確要求不擴大一般排程，其他未修改分頁維持未要求。"
  (tf-la-bg tf-la-go tf-la-peer
    (let ((other (tf-la-background root "third.go")))
      (should (traceforge-lsp-request-background target))
      (tf-la-wait)
      (should (equal tf-la-starts (list tf-la-peer tf-la-go)))
      (with-current-buffer other (should (equal tf-la-preparing (traceforge-lsp-server)))))))

(ert-deftest tf-la-bg-preparing ()
  "背景要求不會取代待處理的 Java 模組準備。"
  (tf-la-bg tf-la-java tf-la-helper
    (let (called)
      (traceforge-lsp-prepare-java file (lambda () (setq called t)))
      (should (traceforge-lsp-request-background target))
      (tf-la-wait)
      (should called)
      (should (equal tf-la-starts (list tf-la-helper tf-la-java))))))

(defmacro tf-la-bg-invalidated (test &rest change)
  "建立 TEST，驗證 CHANGE 之後舊要求失效。"
  (declare (indent 1))
  `(ert-deftest ,test ()
     "原始背景要求在狀態改變後不得再交付就緒。"
     (tf-la-bg tf-la-java tf-la-helper
       (let ((request (traceforge-lsp-request-background target)))
         (should request)
         ,@change
         (setq status 'ready)
         (should (string-search "失效" (traceforge-lsp-background-state request)))))))

(tf-la-bg-invalidated tf-la-bg-restart
  (traceforge-lsp-restart-java file)
  (should (traceforge-lsp-request-background target)))
(tf-la-bg-invalidated tf-la-bg-dead (kill-buffer target))
(tf-la-bg-invalidated tf-la-bg-dead-origin (kill-buffer file))
(tf-la-bg-invalidated tf-la-bg-renamed
  (with-current-buffer target (set-visited-file-name (expand-file-name "New.java" root) t)))
(tf-la-bg-invalidated tf-la-bg-mode (with-current-buffer target (fundamental-mode)))
(tf-la-bg-invalidated tf-la-bg-trust (tf-la-trust root 'preview))
(tf-la-bg-invalidated tf-la-bg-new-session
  (tf-la-trust root 'preview)
  (tf-la-trust root 'trusted)
  (tf-la-wait))
(tf-la-bg-invalidated tf-la-bg-disabled (traceforge-lsp-mode -1))
(tf-la-bg-invalidated tf-la-bg-server (setq origin-server (make-symbol "新服務")))

(ert-deftest tf-la-bg-no-origin ()
  "來源尚無連線時不要求目標。"
  (tf-la-bg tf-la-go tf-la-peer
    (setq origin-server tf-la-preparing)
    (should-error (traceforge-lsp-request-background target) :type 'user-error)
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-bg-language ()
  "目標是另一種語言時不要求服務。"
  (tf-la-bg tf-la-go tf-la-python
    (should-error (traceforge-lsp-request-background target) :type 'user-error)
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-bg-off ()
  "自動啟動停用時不要求服務。"
  (tf-la-bg tf-la-go tf-la-peer
    (let ((traceforge-lsp-auto-start nil))
      (should-error (traceforge-lsp-request-background target) :type 'user-error))
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-bg-wrong-mode ()
  "拒絕未使用對應模式的目標分頁。"
  (tf-la-bg tf-la-go tf-la-peer
    (with-current-buffer target (fundamental-mode))
    (should-error (traceforge-lsp-request-background target) :type 'user-error)
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-bg-self ()
  "拒絕以來源為自己的背景目標。"
  (tf-la-bg tf-la-go tf-la-peer
    (should-error (traceforge-lsp-request-background file) :type 'user-error)
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-bg-outside ()
  "專案外文件即使已經是分頁也不得要求。"
  (tf-la-bg tf-la-go tf-la-peer
    (let ((outside (tf-la-open base tf-la-peer)))
      (traceforge-workbench-open (buffer-file-name file))
      (should-error (traceforge-lsp-request-background outside) :type 'user-error))
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-bg-not-tab ()
  "工作台外文件不適用。"
  (tf-la-bg tf-la-go tf-la-peer
    (let ((foreign (find-file-noselect (tf-la-write (expand-file-name "foreign.go" root) ""))))
      (push foreign tf-la-buffers)
      (should-error (traceforge-lsp-request-background foreign) :type 'user-error))
    (should (equal tf-la-starts (list tf-la-go)))))

(ert-deftest tf-la-bg-invalid ()
  "空值及無效物件一律回報失效。"
  (dolist (item '(nil unrelated))
    (let ((reason (traceforge-lsp-background-state item)))
      (should (and (stringp reason) (string-search "失效" reason))))))

(defun tf-la-run ()
  "在 Windows 原生視窗執行自動啟動測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil
        package-user-dir (expand-file-name "TraceForge/packages" (getenv "LOCALAPPDATA")))
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (traceforge-go-register)
  (let ((stats (ert-run-tests-batch "^tf-la-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-la-run 95)
