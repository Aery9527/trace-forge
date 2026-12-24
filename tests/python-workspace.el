;;; code-mereology-leaf: lisp/sd-leaf-python-workspace.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-python-workspace)

(defconst tf-pw-script (expand-file-name "../scripts/check-python-workspace.ps1"
                                         (file-name-directory load-file-name))
  "實際的 Windows 查詢命令。")
(defconst tf-pw-shell "TRACEFORGE_SHELL" "測試用 PowerShell。")
(defconst tf-pw-node-key "TRACEFORGE_NODE" "指定的 Node.js。")
(defconst tf-pw-py-key "TRACEFORGE_PYTHON" "指定的直譯器。")
(defconst tf-pw-js "TraceForge/tools/basedpyright-1.40.3/basedpyright/langserver.index.js"
  "安裝器發布的入口位置。")
(defconst tf-pw-exe "Programs/Python/Python312/python.exe" "預設直譯器。")
(defconst tf-pw-node "nodejs/node.exe" "預設的 Node.js。")
(defconst tf-pw-json "pyrightconfig.json" "優先設定檔。")
(defconst tf-pw-toml "pyproject.toml" "另一個可用的設定檔。")
(defconst tf-pw-package ".venv/Lib/site-packages" "可用的套件相對目錄。")
(defconst tf-pw-limit 14 "上限秒數。")
(defvar tf-pw-children nil "查詢行程。")
(defvar tf-pw-events nil "已收到的回報。")

(defun tf-pw-touch (folder name)
  "在 FOLDER 建立測試用 NAME，回傳檔名。"
  (let ((file (expand-file-name name folder)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert "pass\n"))
    file))

(defmacro tf-pw (&rest body)
  "以實際工作台及本機路徑檢查執行 BODY，不執行測試工具。"
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-pw-" t)))
          (root (expand-file-name "工作台 [A]'s/" base))
          (src (expand-file-name "src/" root))
          (leaf (expand-file-name "lib/" src))
          (user-emacs-directory (expand-file-name "data/" base))
          (traceforge-python-workspace-script tf-pw-script)
          (process-environment (copy-sequence process-environment))
          (node (concat (subst-char-in-string ?\\ ?/ (getenv "ProgramFiles")) "/" tf-pw-node))
          (server (tf-pw-touch base tf-pw-js))
          (python (tf-pw-touch base tf-pw-exe))
          (traceforge-trust-changed-hook nil) (tf-pw-children nil) (tf-pw-events nil)
          (create-lockfiles nil) (make-backup-files nil) file)
     (unwind-protect
         (progn
           (setenv tf-pw-node-key nil)
           (setenv tf-pw-py-key nil)
           (setenv "LOCALAPPDATA" (directory-file-name base))
           (make-directory user-emacs-directory t)
           (setq file (find-file-noselect (tf-pw-touch leaf "檔 案.py")))
           (traceforge-trust-update (list (cons root 'trusted)))
           (traceforge-workbench-start root file)
           (traceforge-trust-ui-mode 1)
           (should (traceforge-trust-ui-session))
           (should (eq major-mode 'python-mode))
           ,@body)
       (traceforge-trust-ui-mode -1)
       (traceforge-workbench-stop)
       (when (and file (buffer-live-p file)) (kill-buffer file))
       (delete-directory base t))))

(defun tf-pw-start ()
  "記錄啟動的查詢行程及完成通知。"
  (let ((start (symbol-function 'make-process)))
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest args)
                 (let ((child (apply start args)))
                   (push child tf-pw-children)
                   child))))
      (traceforge-python-workspace-check
       (lambda (folder reason) (push (list folder reason) tf-pw-events))))))

(defun tf-pw-wait ()
  "等待已送出的檢查結束，不要求一定有通知。"
  (let ((end (+ (float-time) tf-pw-limit)))
    (while (and (seq-some #'process-live-p tf-pw-children) (< (float-time) end))
      (accept-process-output nil 0.05))
    (accept-process-output nil 0.05)
    (should-not (seq-some #'process-live-p tf-pw-children))))

(defun tf-pw-result ()
  "執行一次檢查，取得唯一的一筆通知。"
  (tf-pw-start)
  (tf-pw-wait)
  (should (= 1 (length tf-pw-events)))
  (car tf-pw-events))

(defun tf-pw-denied (hint)
  "確認查詢沒有提供目錄，且說明包含 HINT。"
  (pcase-let ((`(,folder ,reason) (tf-pw-result)))
    (should-not folder)
    (should (stringp reason))
    (should (string-search hint reason))))

(defun tf-pw-junction (folder name)
  "在暫存 FOLDER 建立 NAME 接合點，指向同目錄內的 target。"
  (let ((default-directory folder))
    (make-directory (expand-file-name "target" folder))
    (setenv "TF_PW_LINK" name)
    (should (equal 0 (call-process (getenv tf-pw-shell) nil nil nil
                                   "-NoProfile" "-NonInteractive" "-Command"
                                   (concat "$t=[IO.DirectoryInfo]::new('target');"
                                           "New-Item -Path $env:TF_PW_LINK -ItemType Junction "
                                           "-Target $t.FullName -ErrorAction Stop"))))
    (expand-file-name name folder)))


(defun tf-pw-packages (folder)
  "在 FOLDER 建立套件目錄。"
  (let ((dir (expand-file-name tf-pw-package folder)))
    (make-directory dir t)
    dir))

(defmacro tf-pw-success (folder &optional packages)
  "比對 FOLDER、工具與套件目錄 PACKAGES。"
  `(should (equal (tf-pw-result) (list (list ,folder node server python ,packages) nil))))

(ert-deftest tf-pw-root ()
  "無設定檔時使用工作台根，忽略 setup.py。"
  (tf-pw
    (tf-pw-touch src "setup.py")
    (tf-pw-success root)))

(ert-deftest tf-pw-nearest ()
  "較近的 TOML 優先於上層的 JSON。"
  (tf-pw
    (tf-pw-touch root tf-pw-json)
    (tf-pw-touch src tf-pw-toml)
    (tf-pw-success src)))

(ert-deftest tf-pw-json ()
  "設定檔與來源檔同層時使用該目錄。"
  (tf-pw
    (tf-pw-touch leaf tf-pw-json)
    (tf-pw-success leaf)))

(ert-deftest tf-pw-stub ()
  "承認大寫 PYI 並正確選擇較近的 JSON。"
  (tf-pw
    (tf-pw-touch src tf-pw-toml)
    (tf-pw-touch leaf tf-pw-json)
    (let ((buffer-file-name (tf-pw-touch leaf "STUB.PYI")))
      (tf-pw-success leaf))))

(ert-deftest tf-pw-directory ()
  "設定檔不可為目錄。"
  (tf-pw
    (make-directory (expand-file-name tf-pw-json src))
    (tf-pw-denied "設定檔")))

(ert-deftest tf-pw-link ()
  "設定檔不可為接合點。"
  (tf-pw
    (let ((link (tf-pw-junction src tf-pw-toml)))
      (unwind-protect (tf-pw-denied "連結") (delete-directory link)))))

(ert-deftest tf-pw-shared ()
  "可採用工作台根的共用套件，略過只有部分結構的環境。"
  (tf-pw
    (tf-pw-touch leaf tf-pw-json)
    (make-directory (expand-file-name ".venv/" src))
    (let ((packages (tf-pw-packages root))) (tf-pw-success leaf packages))))

(ert-deftest tf-pw-closest ()
  "額外套件優先使用工作區目錄下的版本。"
  (tf-pw
    (tf-pw-touch src tf-pw-json)
    (tf-pw-packages leaf)
    (tf-pw-packages root)
    (let ((packages (tf-pw-packages src))) (tf-pw-success src packages))))

(ert-deftest tf-pw-outside ()
  "不搜尋工作台的上層目錄。"
  (tf-pw
    (tf-pw-touch base tf-pw-json)
    (tf-pw-packages base)
    (tf-pw-success root)))

(ert-deftest tf-pw-package-metadata ()
  "模擬 .venv 為不改指其他位置的重解析點，仍應選用套件目錄。"
  (tf-pw
    (let* ((name "workspace-paths.ps1")
           (source (expand-file-name name (file-name-directory tf-pw-script)))
           (traceforge-python-workspace-script (expand-file-name (file-name-nondirectory tf-pw-script) base))
           (coding-system-for-write 'utf-8-with-signature-dos)
           (packages (tf-pw-packages root)))
      (copy-file tf-pw-script traceforge-python-workspace-script)
      (with-temp-file (expand-file-name name base)
        (insert-file-contents source)
        (goto-char (point-min))
        (should (search-forward "FindClose(handle);" nil t))
        (insert "\n        if (data.name == \".venv\") { data.flags |= 0x400; data.tag = 0x8000001B; }"))
      (tf-pw-success root packages))))

(ert-deftest tf-pw-package-link ()
  "略過連結的虛擬環境，再找共用的套件。"
  (tf-pw
    (tf-pw-touch src tf-pw-json)
    (let ((link (tf-pw-junction src ".venv")) (packages (tf-pw-packages root)))
      (unwind-protect
          (progn (tf-pw-packages src) (tf-pw-success src packages))
        (delete-directory link)))))

(ert-deftest tf-pw-package-inner-link ()
  "額外套件的中間層為接合點時略過。"
  (tf-pw
    (let ((dir (expand-file-name ".venv/" root)))
      (make-directory dir)
      (let ((link (tf-pw-junction dir "Lib")))
        (unwind-protect
            (progn (tf-pw-packages root) (tf-pw-success root))
          (delete-directory link))))))

(ert-deftest tf-pw-override ()
  "採用外部指定路徑，接受反斜線和大寫。"
  (tf-pw
    (let* ((dir (expand-file-name "Custom tools/" base))
           (python (tf-pw-touch dir "PYTHON.EXE"))
           (custom (expand-file-name "NODE.EXE" dir)))
      (copy-file node custom)
      (setq node custom)
      (setenv tf-pw-node-key (subst-char-in-string ?/ ?\\ node))
      (setenv tf-pw-py-key python)
      (tf-pw-success root))))

(ert-deftest tf-pw-old ()
  "版本低於 20.13.1 時不採用預設 Node。"
  (tf-pw
    (let ((old (expand-file-name "node.exe" base)))
      (copy-file (getenv tf-pw-shell) old)
      (setenv tf-pw-node-key old)
      (tf-pw-denied "20.13.1"))))

(ert-deftest tf-pw-version ()
  "沒有版本資訊的檔案顯示讀取失敗。"
  (tf-pw
    (setenv tf-pw-node-key (tf-pw-touch base "node.exe"))
    (tf-pw-denied "無法讀取")))

(ert-deftest tf-pw-no-node ()
  "指定不存在的工具時說明覆寫方法。"
  (tf-pw
    (setenv tf-pw-node-key (expand-file-name "node.exe" base))
    (tf-pw-denied tf-pw-node-key)))

(ert-deftest tf-pw-no-python ()
  "指定不存在的直譯器時不改用預設。"
  (tf-pw
    (setenv tf-pw-py-key (expand-file-name "python.exe" base))
    (tf-pw-denied tf-pw-py-key)))

(ert-deftest tf-pw-inside ()
  "專案內的直譯器不可作為工具。"
  (tf-pw
    (setenv tf-pw-py-key (tf-pw-touch root ".venv/Scripts/python.exe"))
    (tf-pw-denied "專案")))

(ert-deftest tf-pw-node-cmd ()
  "不接受批次轉接檔。"
  (tf-pw
    (setenv tf-pw-node-key (tf-pw-touch base "node.cmd"))
    (tf-pw-denied tf-pw-node-key)))

(ert-deftest tf-pw-tool-link ()
  "拒絕位於接合點下的直譯器。"
  (tf-pw
    (let ((link (tf-pw-junction base "linked")))
      (unwind-protect
          (progn (setenv tf-pw-py-key (tf-pw-touch link "python.exe"))
                 (tf-pw-denied "連結"))
        (delete-directory link)))))

(ert-deftest tf-pw-install ()
  "找不到服務時顯示安裝命令。"
  (tf-pw
    (delete-file server)
    (tf-pw-denied "install-basedpyright.ps1")))

(ert-deftest tf-pw-pyw ()
  "略過不支援的 Python 格式，不建立查詢行程。"
  (tf-pw
    (let ((buffer-file-name (tf-pw-touch src "window.pyw")))
      (tf-pw-denied ".py")
      (should-not tf-pw-children))))

(ert-deftest tf-pw-wrong-mode ()
  "純文字分頁不執行檢查。"
  (tf-pw
    (let ((major-mode 'text-mode))
      (tf-pw-denied "Python")
      (should-not tf-pw-children))))

(ert-deftest tf-pw-trust ()
  "撤銷信任後不啟動查詢。"
  (tf-pw
    (traceforge-trust-update (list (cons root 'preview)))
    (tf-pw-denied "信任")
    (should-not tf-pw-children)))

(ert-deftest tf-pw-cancel ()
  "取消後終止查詢且不回報，重複取消無影響。"
  (tf-pw
    (tf-pw-start)
    (should (process-live-p (car tf-pw-children)))
    (traceforge-python-workspace-cancel)
    (traceforge-python-workspace-cancel)
    (tf-pw-wait)
    (should-not tf-pw-events)))

(defmacro tf-pw-report (node-path entry runtime packages)
  "檢查未受信任的回報欄位 NODE-PATH、ENTRY、RUNTIME 及 PACKAGES。"
  `(let* ((script (expand-file-name "report.ps1" base))
          (traceforge-python-workspace-script script)
          (n (1- (length (split-string root "/" t))))
          (fields (vector "ok" 1 (make-vector n "") ,node-path ,entry ,runtime ,packages))
          (data (base64-encode-string (encode-coding-string (json-serialize fields) 'utf-8-unix) t)))
     (with-temp-file script
       (insert "[Console]::Write([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('"
               data "')))"))
     (tf-pw-denied "格式")))

(ert-deftest tf-pw-report-tools ()
  "回報的 Node 位置不可在專案內。"
  (tf-pw (tf-pw-report (expand-file-name tf-pw-node root) server python "")))

(ert-deftest tf-pw-report-version ()
  "回報服務時不可使用另一個版本。"
  (tf-pw (tf-pw-report node (string-replace "1.40.3" "1.39.0" server) python "")))

(ert-deftest tf-pw-report-driver ()
  "回報的直譯器必須為 python.exe。"
  (tf-pw (tf-pw-report node server node "")))

(ert-deftest tf-pw-report-outside ()
  "回報的套件目錄不得越出工作台。"
  (tf-pw (tf-pw-report node server python (expand-file-name tf-pw-package base))))

(ert-deftest tf-pw-report-below ()
  "回報的套件目錄不可在選定工作區之下的子專案。"
  (tf-pw (tf-pw-report node server python (expand-file-name tf-pw-package leaf))))

(defun tf-pw-run ()
  "在 Windows 原生視窗執行Python 工作區測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t
        package-user-dir (expand-file-name "TraceForge/packages" (getenv "LOCALAPPDATA"))
        vc-handled-backends nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (let ((stats (ert-run-tests-batch "^tf-pw-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-pw-run 95)
