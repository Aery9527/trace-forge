;;; code-mereology-leaf: lisp/sd-leaf-go-workspace.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-go)
(require 'traceforge-go-workspace)
(require 'traceforge-trust-ui)

(defconst tf-gw-script (expand-file-name "../scripts/check-go-workspace.ps1"
                                         (file-name-directory load-file-name))
  "實際的 Windows 查詢命令。")
(defconst tf-gw-shell "TRACEFORGE_SHELL" "啟動器指定的 PowerShell。")
(defconst tf-gw-name "測試 專案 [A]'s/" "含空白和特殊字元的目錄。")
(defconst tf-gw-source "來源 檔.go" "本機 Go 檔。")
(defconst tf-gw-mod "go.mod" "模組定義檔。")
(defconst tf-gw-trust-hint "信任" "尚未信任時的說明。")
(defconst tf-gw-format-hint "格式" "回報格式有誤時的說明。")
(defconst tf-gw-script-error "查詢" "查詢工具失敗的提示。")
(defconst tf-gw-link-error "連結" "拒絕轉向時的說明。")
(defconst tf-gw-preview "預覽" "專案內有預覽位置時的說明。")
(defconst tf-gw-limit 14 "測試等待上限秒數。")
(defvar tf-gw-events nil "依回呼順序反向保存的目錄與原因。")
(defvar tf-gw-children nil "此例啟動的查詢行程，最新的排在最前。")

(defun tf-gw-write (path)
  "在暫存專案的 PATH 寫入測試文字。"
  (with-temp-file path (insert "package demo\n")))

(defconst tf-gw-server-key "TRACEFORGE_GOPLS" "語言服務程式的指定位置。")
(defconst tf-gw-go-key "TRACEFORGE_GO" "Go 程式的指定位置。")
(defconst tf-gw-server "go/bin/gopls.exe" "使用者目錄內的語言服務程式。")
(defconst tf-gw-go "bin/go.exe" "發行目錄內的 Go 程式。")
(defconst tf-gw-compiler "pkg/tool/windows_amd64/compile.exe" "發行目錄內的編譯器。")
(defconst tf-gw-tool-folder "工具 甲 [A]'s/" "含特殊字元的測試工具目錄。")

(defun tf-gw-program (folder name)
  "在 FOLDER 內建立名為 NAME 的文字檔，任何測試都不執行它。"
  (let ((file (expand-file-name name folder)))
    (make-directory (file-name-directory file) t)
    (tf-gw-write file)
    file))

(defun tf-gw-distribution (folder)
  "建立測試用的 Go 發行目錄 FOLDER，回傳主程式路徑。"
  (make-directory (expand-file-name "src" folder) t)
  (tf-gw-program folder tf-gw-compiler)
  (tf-gw-program folder tf-gw-go))

(defmacro tf-gw (&rest body)
  "以真實 Go 文件與已信任工作台執行 BODY。"
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-workspace-" t)))
          (root (expand-file-name tf-gw-name base))
          (src (expand-file-name "src/" root))
          (path (expand-file-name tf-gw-source src))
          (user-emacs-directory (expand-file-name "data/" base))
          (traceforge-go-workspace-script tf-gw-script)
          (traceforge-trust-changed-hook nil)
          (process-environment (copy-sequence process-environment))
          (tools (expand-file-name tf-gw-tool-folder base))
          (server (tf-gw-program tools tf-gw-server))
          (driver (tf-gw-distribution tools))
          (create-lockfiles nil) (make-backup-files nil)
          (tf-gw-events nil) (tf-gw-children nil) file)
     (unwind-protect
         (progn
           (setenv tf-gw-server-key server)
           (setenv tf-gw-go-key driver)
           (make-directory src t)
           (make-directory user-emacs-directory)
           (tf-gw-write path)
           (setq file (find-file-noselect path))
           (traceforge-trust-update (list (cons root 'trusted)))
           (traceforge-workbench-start root file)
           (traceforge-trust-ui-mode 1)
           (should (traceforge-trust-ui-session))
           (should (eq major-mode 'go-mode))
           ,@body)
       (traceforge-trust-ui-mode -1)
       (traceforge-workbench-stop)
       (when (buffer-live-p file)
         (with-current-buffer file (set-buffer-modified-p nil))
         (kill-buffer file))
       (delete-directory base t))))

(defun tf-gw-start ()
  "記錄啟動的查詢行程及完成通知。"
  (let ((start (symbol-function 'make-process)))
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest args)
                 (let ((child (apply start args)))
                   (process-put child 'tf-gw-directory default-directory)
                   (push child tf-gw-children)
                   child))))
      (traceforge-go-workspace-check
       (lambda (folder reason) (push (list folder reason) tf-gw-events))))))

(defun tf-gw-wait ()
  "等待已送出的檢查結束，不要求一定有通知。"
  (let ((end (+ (float-time) tf-gw-limit)))
    (while (and (seq-some #'process-live-p tf-gw-children) (< (float-time) end))
      (accept-process-output nil 0.05))
    (accept-process-output nil 0.05)
    (should-not (seq-some #'process-live-p tf-gw-children))))

(defun tf-gw-result ()
  "執行一次檢查，取得唯一的一筆通知。"
  (tf-gw-start)
  (tf-gw-wait)
  (should (= 1 (length tf-gw-events)))
  (car tf-gw-events))

(defun tf-gw-denied (hint)
  "確認查詢沒有提供目錄，且說明包含 HINT。"
  (pcase-let ((`(,folder ,reason) (tf-gw-result)))
    (should-not folder)
    (should (stringp reason))
    (should (string-search hint reason))))

(defun tf-gw-local (hint)
  "確認未啟動行程並提示 HINT。"
  (tf-gw-denied hint)
  (should-not tf-gw-children))

(ert-deftest tf-gw-plain ()
  "實際 PowerShell 可處理繁中與特殊字元，回呼前仍可編輯。"
  (tf-gw
    (tf-gw-write (expand-file-name tf-gw-mod root))
    (tf-gw-start)
    (should (= 1 (length tf-gw-children)))
    (should (process-live-p (car tf-gw-children)))
    (should-not tf-gw-events)
    (insert "// test\n")
    (tf-gw-wait)
    (should (equal tf-gw-events (list (list (list root server driver) nil))))
    (should (buffer-modified-p))))

(ert-deftest tf-gw-nearest ()
  "巢狀模組使用離檔案最近的目錄。"
  (tf-gw
    (dolist (folder (list root src)) (tf-gw-write (expand-file-name tf-gw-mod folder)))
    (should (equal (tf-gw-result) (list (list src server driver) nil)))))

(ert-deftest tf-gw-parent ()
  "專案外的模組不可用。"
  (tf-gw
    (tf-gw-write (expand-file-name tf-gw-mod base))
    (tf-gw-denied tf-gw-mod)))

(ert-deftest tf-gw-work ()
  "最近模組之上仍須檢查到專案根的工作區定義。"
  (tf-gw
    (tf-gw-write (expand-file-name tf-gw-mod src))
    (tf-gw-write (expand-file-name "go.work" root))
    (tf-gw-denied "go.work")))

(ert-deftest tf-gw-missing ()
  "來源檔消失後不可提供目錄。"
  (tf-gw
    (tf-gw-write (expand-file-name tf-gw-mod root))
    (delete-file path)
    (tf-gw-denied "不存在")))

(ert-deftest tf-gw-module-directory ()
  "名為 go.mod 的目錄不能作為模組定義。"
  (tf-gw
    (make-directory (expand-file-name tf-gw-mod root))
    (tf-gw-denied "檔案")))

(ert-deftest tf-gw-trust ()
  "安全預覽不執行查詢。"
  (tf-gw
    (traceforge-trust-update (list (cons root 'preview)))
    (tf-gw-local tf-gw-trust-hint)))

(ert-deftest tf-gw-disk ()
  "本視窗仍有識別子，但另一視窗已移除信任時不執行查詢。"
  (tf-gw
    (let ((traceforge-trust-changed-hook nil))
      (traceforge-trust-update (list (cons root nil))))
    (should (traceforge-trust-ui-session))
    (tf-gw-local tf-gw-trust-hint)))

(ert-deftest tf-gw-sibling ()
  "其他分支中的預覽也會阻擋本專案，無須實際存在。"
  (tf-gw
    (tf-gw-write (expand-file-name tf-gw-mod src))
    (traceforge-trust-update (list (cons (expand-file-name "別處/" root) 'preview)))
    (tf-gw-local tf-gw-preview)))

(ert-deftest tf-gw-unrelated ()
  "不檢查無關的預覽位置，目錄名稱前綴相同不算子目錄。"
  (tf-gw
    (tf-gw-write (expand-file-name tf-gw-mod root))
    (traceforge-trust-update (list (cons (concat (directory-file-name root) "-old/") 'preview)
                                  (cons "Z:/離線資料/" 'preview)))
    (should (equal (tf-gw-result) (list (list root server driver) nil)))))

(ert-deftest tf-gw-outside ()
  "同名前綴的外部目錄不在專案內。"
  (tf-gw
    (let ((buffer-file-name (concat (directory-file-name root) "-old/main.go")))
      (tf-gw-local "專案"))))

(ert-deftest tf-gw-unc ()
  "網路共用不進行查詢。"
  (tf-gw
    (let ((buffer-file-name "//server/share/main.go"))
      (tf-gw-local "網路"))))

(ert-deftest tf-gw-invalid ()
  "拒絕可作為萬用字元的區段。"
  (tf-gw
    (let ((buffer-file-name (concat src "*.go")))
      (tf-gw-local "路徑"))))

(ert-deftest tf-gw-mode ()
  "未進入 Go 編輯模式時不查詢。"
  (tf-gw
    (let ((major-mode 'fundamental-mode))
      (tf-gw-local "Go"))))

(ert-deftest tf-gw-extension ()
  "只有 Go 來源檔提供此查詢。"
  (tf-gw
    (let ((buffer-file-name (expand-file-name tf-gw-mod root)))
      (tf-gw-local ".go"))))

(ert-deftest tf-gw-no-shell ()
  "沒有啟動器指定的執行檔時不可改找 PATH。"
  (tf-gw
    (setenv tf-gw-shell nil)
    (tf-gw-local tf-gw-shell)))

(ert-deftest tf-gw-shell-name ()
  "拒絕使用相對命令。"
  (tf-gw
    (setenv tf-gw-shell "pwsh.exe")
    (tf-gw-local tf-gw-shell)))

(ert-deftest tf-gw-no-script ()
  "沒有指定檢查腳本時不啟動行程。"
  (tf-gw
    (let ((traceforge-go-workspace-script nil))
      (tf-gw-local "腳本"))))

(defconst tf-gw-coding-hint "字碼頁" "無法在 Windows 參數中表示指定位置的提示。")
(defconst tf-gw-script-name "啟動 [A] 檢查.ps1" "包含繁體中文、方括號與空白的腳本名稱。")
(defconst tf-gw-unavailable "😀" "繁體中文系統字碼頁無法表示的字元。")
(defconst tf-gw-unknown-page 987654 "Emacs 未定義的字碼頁。")

(defconst tf-gw-utf8-page 65001 "Windows UTF-8 字碼頁。")

(defun tf-gw-page ()
  "優先使用本機字碼頁測試無法表示的路徑，全 Unicode 平台則模擬 950。"
  (let ((coding (intern (format "cp%d" w32-ansi-code-page))))
    (if (and (coding-system-p coding)
             (not (equal tf-gw-unavailable
                         (decode-coding-string (encode-coding-string tf-gw-unavailable coding) coding))))
        w32-ansi-code-page
      950)))

(defun tf-gw-argument-coding ()
  "取得查詢行程的編碼參數，不實際執行模擬路徑。"
  (let (coding)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest args)
                 (setq coding (plist-get args :coding))
                 (error "只核對命令"))))
      (tf-gw-result))
    coding))

(defun tf-gw-no-process ()
  "應拒絕執行且只通知一次，即使測試失敗也不執行無法表示的命令。"
  (let (attempted)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest _)
                 (setq attempted t)
                 (error "不應建立行程"))))
      (tf-gw-local tf-gw-coding-hint)
      (should-not attempted))))

(ert-deftest tf-gw-encoding-api ()
  "只接受非空的字串清單，參數錯誤不顯示清單內容。"
  (let ((private "sample-value"))
    (dolist (bad (list nil private (vector private) (list private 23) (cons private t)))
      (let ((err (should-error (traceforge-go-workspace-coding bad) :type 'user-error)))
        (should-not (string-search private (error-message-string err)))))))

(ert-deftest tf-gw-encoding-list ()
  "所有項目均能還原才提供編碼，缺少對應字碼頁時僅提供 ASCII。"
  (let ((w32-ansi-code-page tf-gw-unknown-page))
    (should (eq 'us-ascii (traceforge-go-workspace-coding '("C:/bin/" "TEMP=D:/test"))))
    (should-not (traceforge-go-workspace-coding '("C:/bin/" "資料"))))
  (let ((w32-ansi-code-page (tf-gw-page)))
    (should-not (traceforge-go-workspace-coding (list "C:/bin/" tf-gw-unavailable "tail"))))
  (let ((w32-ansi-code-page tf-gw-utf8-page))
    (should (eq 'cp65001 (traceforge-go-workspace-coding (list tf-gw-unavailable))))))

(ert-deftest tf-gw-encoding-script ()
  "以系統字碼頁傳遞中文腳本位置，與 Emacs 選用的 UTF-8 無關。"
  (tf-gw
    (let ((locale-coding-system 'utf-8-unix)
          (traceforge-go-workspace-script (expand-file-name tf-gw-script-name base)))
      (copy-file tf-gw-script traceforge-go-workspace-script)
      (copy-file (expand-file-name "workspace-paths.ps1" (file-name-directory tf-gw-script)) base)
      (tf-gw-write (expand-file-name tf-gw-mod root))
      (let ((coding (intern (format "cp%d" w32-ansi-code-page))))
        (if (and (coding-system-p coding)
                 (equal tf-gw-script-name
                        (decode-coding-string (encode-coding-string tf-gw-script-name coding) coding)))
            (progn
              (should (equal (tf-gw-result) (list (list root server driver) nil)))
              (should (eq (car (process-coding-system (car tf-gw-children))) 'binary)))
          (tf-gw-no-process))))))

(ert-deftest tf-gw-encoding-script-refusal ()
  "腳本位置無法往返時不執行，恢復原設定後仍可查詢。"
  (tf-gw
    (let ((w32-ansi-code-page (tf-gw-page))
          (traceforge-go-workspace-script
           (expand-file-name (concat tf-gw-unavailable ".ps1") base)))
      (copy-file tf-gw-script traceforge-go-workspace-script)
      (copy-file (expand-file-name "workspace-paths.ps1" (file-name-directory tf-gw-script)) base)
      (tf-gw-no-process))
    (setq tf-gw-events nil)
    (tf-gw-write (expand-file-name tf-gw-mod root))
    (should (equal (tf-gw-result) (list (list root server driver) nil)))))

(ert-deftest tf-gw-encoding-directory-refusal ()
  "查詢工作目錄無法往返時不執行。"
  (tf-gw
    (let ((w32-ansi-code-page (tf-gw-page))
          (user-emacs-directory (file-name-as-directory (expand-file-name tf-gw-unavailable base))))
      (make-directory user-emacs-directory)
      (traceforge-trust-update (list (cons root 'trusted)))
      (tf-gw-no-process))))

(ert-deftest tf-gw-encoding-shell-refusal ()
  "PowerShell 所在路徑無法往返時不執行。"
  (tf-gw
    (let ((w32-ansi-code-page (tf-gw-page))
          (shell (tf-gw-program (expand-file-name tf-gw-unavailable base) "pwsh.exe"))
          (read-env (symbol-function 'getenv)))
      (cl-letf (((symbol-function 'getenv)
                 (lambda (name &rest args)
                   (if (equal name tf-gw-shell) shell (apply read-env name args)))))
        (tf-gw-no-process)))))

(ert-deftest tf-gw-encoding-unknown ()
  "沒有對應編碼時，只能傳遞純 ASCII 的路徑。"
  (tf-gw
    (let ((w32-ansi-code-page tf-gw-unknown-page)
          (user-emacs-directory "C:/Data/")
          (traceforge-go-workspace-script "C:/Scripts/check.ps1")
          (records (traceforge-trust-locations)))
      (setenv tf-gw-shell "C:/PowerShell/pwsh.exe")
      (cl-letf (((symbol-function 'traceforge-trust-locations) (lambda () records))
                ((symbol-function 'file-regular-p) (lambda (_) t)))
        (should (tf-gw-argument-coding))
        (setq tf-gw-events nil traceforge-go-workspace-script "C:/Scripts/啟動.ps1")
        (tf-gw-no-process)))))

(ert-deftest tf-gw-encoding-utf8 ()
  "系統字碼頁為 65001 時，命令參數可表示補充平面字元。"
  (tf-gw
    (let ((w32-ansi-code-page tf-gw-utf8-page)
          (traceforge-go-workspace-script
           (expand-file-name (concat tf-gw-unavailable ".ps1") base)))
      (copy-file tf-gw-script traceforge-go-workspace-script)
      (copy-file (expand-file-name "workspace-paths.ps1" (file-name-directory tf-gw-script)) base)
      (pcase-let ((`(,read . ,write) (tf-gw-argument-coding)))
        (should (eq read 'binary))
        (should (eq (coding-system-base write) 'utf-8))))))

(ert-deftest tf-gw-encoding-project ()
  "專案路徑以 Base64 傳送，不要求系統字碼頁可表示。"
  (let ((tf-gw-name (concat tf-gw-unavailable "/")))
    (tf-gw
      (tf-gw-write (expand-file-name tf-gw-mod root))
      (should (equal (tf-gw-result) (list (list root server driver) nil))))))

(ert-deftest tf-gw-callback ()
  "呼叫端須提供可接收結果的函式。"
  (tf-gw
    (should-error (traceforge-go-workspace-check nil) :type 'user-error)))

(defun tf-gw-short (folder)
  "取得 FOLDER 最後一段的實際短檔名，未提供短檔名時標為略過。"
  (let* ((full (directory-file-name folder))
         (short (w32-short-file-name full))
         (last (and short (file-name-nondirectory (subst-char-in-string ?\\ ?/ short)))))
    (unless (and last (not (string-equal-ignore-case last (file-name-nondirectory full))))
      (ert-skip "測試磁碟沒有提供短檔名"))
    (file-name-as-directory (expand-file-name last (file-name-directory full)))))

(ert-deftest tf-gw-short-file ()
  "以短名指定專案子路徑時要求用實際長名重開。"
  (tf-gw
    (tf-gw-write (expand-file-name tf-gw-mod root))
    (let* ((folder (expand-file-name "Long Source Folder/" root))
           (name (expand-file-name tf-gw-source folder)))
      (make-directory folder)
      (tf-gw-write name)
      (let ((buffer-file-name (expand-file-name tf-gw-source (tf-gw-short folder))))
        (tf-gw-denied "長檔名")))))

(ert-deftest tf-gw-short-preview ()
  "預覽記錄使用專案短名時仍能辨識其中的子目錄。"
  (tf-gw
    (tf-gw-write (expand-file-name tf-gw-mod root))
    (traceforge-trust-update (list (cons (expand-file-name "other/" (tf-gw-short root)) 'preview)))
    (tf-gw-denied tf-gw-preview)))

(ert-deftest tf-gw-short-ancestor ()
  "短名預覽的祖先會覆寫更上層的繼承信任。"
  (tf-gw
    (let ((top (file-name-directory (directory-file-name base))))
      (tf-gw-write (expand-file-name tf-gw-mod root))
      (traceforge-trust-update (list (cons root nil) (cons top 'trusted)
                                     (cons (tf-gw-short base) 'preview)))
      (should (traceforge-trust-ui-session))
      (tf-gw-denied tf-gw-preview))))

(ert-deftest tf-gw-short-conflict ()
  "專案目錄兩種名稱的信任選擇衝突時拒絕。"
  (tf-gw
    (tf-gw-write (expand-file-name tf-gw-mod root))
    (traceforge-trust-update (list (cons (tf-gw-short root) 'preview)))
    (tf-gw-denied tf-gw-preview)))

(defun tf-gw-junction (folder name)
  "在暫存 FOLDER 建立 NAME 接合點，指向同目錄內的 target。"
  (let ((default-directory folder))
    (make-directory (expand-file-name "target" folder))
    (setenv "TF_GW_LINK" name)
    (should (equal 0 (call-process (getenv tf-gw-shell) nil nil nil
                                   "-NoProfile" "-NonInteractive" "-Command"
                                   (concat "$t=[IO.DirectoryInfo]::new('target');"
                                           "New-Item -Path $env:TF_GW_LINK -ItemType Junction "
                                           "-Target $t.FullName -ErrorAction Stop"))))
    (expand-file-name name folder)))

(ert-deftest tf-gw-junction-root ()
  "已信任的專案根是接合點時仍拒絕。"
  (tf-gw
    (let* ((link (tf-gw-junction base "root"))
           (dir (file-name-as-directory link))
           (buffer-file-name (expand-file-name tf-gw-source dir)))
      (unwind-protect
          (progn
            (tf-gw-write buffer-file-name)
            (tf-gw-write (expand-file-name tf-gw-mod dir))
            (traceforge-trust-update (list (cons dir 'trusted)))
            (cl-letf (((symbol-function 'traceforge-workbench-root) (lambda () dir))
                      ((symbol-function 'traceforge-trust-ui-session) (lambda () 'trusted)))
              (tf-gw-denied tf-gw-link-error)))
        (delete-directory link)))))

(ert-deftest tf-gw-junction-source ()
  "來源檔目錄含接合點時拒絕。"
  (tf-gw
    (let ((link (tf-gw-junction root "branch")))
      (unwind-protect
          (let ((buffer-file-name (expand-file-name tf-gw-source link)))
            (tf-gw-write buffer-file-name)
            (tf-gw-write (expand-file-name tf-gw-mod root))
            (tf-gw-denied tf-gw-link-error))
        (delete-directory link)))))

(ert-deftest tf-gw-junction-broken ()
  "模組檔是沒有目標的接合點時，不可當成缺檔並沿用上一層。"
  (tf-gw
    (let ((link (tf-gw-junction src tf-gw-mod)))
      (unwind-protect
          (progn
            (tf-gw-write (expand-file-name tf-gw-mod root))
            (delete-directory (expand-file-name "target" src))
            (tf-gw-denied tf-gw-link-error))
        (delete-directory link)))))

(defun tf-gw-stub (code)
  "以暫存 PowerShell 腳本模擬 CODE 指定的回應。"
  (setq traceforge-go-workspace-script (expand-file-name "reply.ps1" user-emacs-directory))
  (let ((coding-system-for-write 'utf-8-dos))
    (with-temp-file traceforge-go-workspace-script (insert code "\n"))))

(defun tf-gw-pending ()
  "送出稍後才會失敗的要求，確認目前仍在處理。"
  (tf-gw-stub "Start-Sleep -Milliseconds 100; exit 2")
  (tf-gw-start)
  (should (car tf-gw-children))
  (should (process-live-p (car tf-gw-children)))
  (should-not tf-gw-events))

(defun tf-gw-stale ()
  "即使行程失敗，已失效的檢查也不再回報。"
  (tf-gw-wait)
  (should-not tf-gw-events))

(ert-deftest tf-gw-removed ()
  "查詢時改為預覽就不再交付結果。"
  (tf-gw
    (tf-gw-pending)
    (traceforge-trust-update (list (cons root 'preview)))
    (tf-gw-stale)))

(ert-deftest tf-gw-renew ()
  "撤回後重新授予相同信任不可讓舊要求繼續生效。"
  (tf-gw
    (tf-gw-pending)
    (traceforge-trust-update (list (cons root 'preview)))
    (traceforge-trust-update (list (cons root 'trusted)))
    (tf-gw-stale)))

(ert-deftest tf-gw-edited ()
  "其他視窗新增預覽，不須等本工作台更新提示。"
  (tf-gw
    (tf-gw-pending)
    (let ((traceforge-trust-changed-hook nil))
      (traceforge-trust-update (list (cons src 'preview))))
    (tf-gw-stale)))

(ert-deftest tf-gw-broken-record ()
  "等待期間記錄損壞也不再交付結果。"
  (tf-gw
    (tf-gw-pending)
    (tf-gw-write (expand-file-name "trust.json" user-emacs-directory))
    (tf-gw-stale)))

(ert-deftest tf-gw-rename ()
  "緩衝區另存新檔使先前的查詢失效。"
  (tf-gw
    (tf-gw-pending)
    (setq buffer-file-name (expand-file-name "changed.go" src))
    (tf-gw-stale)))

(ert-deftest tf-gw-changed-mode ()
  "切換主模式使先前的查詢失效。"
  (tf-gw
    (tf-gw-pending)
    (text-mode)
    (tf-gw-stale)))

(ert-deftest tf-gw-closed ()
  "關閉文件不通知呼叫端。"
  (tf-gw
    (tf-gw-pending)
    (kill-buffer file)
    (should-not (buffer-live-p file))
    (tf-gw-stale)))

(ert-deftest tf-gw-different-root ()
  "工作台關閉不再交付。"
  (tf-gw
    (tf-gw-pending)
    (traceforge-workbench-stop)
    (tf-gw-stale)))

(ert-deftest tf-gw-repeat ()
  "再次要求立即結束舊行程，只有最後的要求通知一次。"
  (tf-gw
    (tf-gw-pending)
    (let ((old (car tf-gw-children)))
      (tf-gw-start)
      (should (= 2 (length tf-gw-children)))
      (should-not (process-live-p old))
      (tf-gw-wait)
      (should (= 1 (length tf-gw-events)))
      (should-not (caar tf-gw-events))
      (should (string-search tf-gw-script-error (cadar tf-gw-events))))))

(ert-deftest tf-gw-timeout ()
  "逾時後只回報一次，並結束檢查行程。"
  (tf-gw
    (tf-gw-stub "Start-Sleep -Seconds 4")
    (let ((traceforge-go-workspace--timeout 0.2))
      (tf-gw-denied "逾時"))))

(ert-deftest tf-gw-failure ()
  "非零結束碼必須提示查詢失敗。"
  (tf-gw
    (tf-gw-stub "exit 3")
    (tf-gw-denied tf-gw-script-error)))

(ert-deftest tf-gw-json ()
  "正常退出但 JSON 有誤時拒絕。"
  (tf-gw
    (tf-gw-stub "Write-Output '[bad'")
    (tf-gw-denied tf-gw-format-hint)))

(ert-deftest tf-gw-oversize ()
  "回報大於 128 KiB 時拒絕。"
  (tf-gw
    (tf-gw-stub "[Console]::Write('x' * 131073)")
    (tf-gw-denied "上限")))

(ert-deftest tf-gw-incomplete ()
  "回報缺少短名稱欄位時拒絕。"
  (tf-gw
    (tf-gw-stub "Write-Output '[\"ok\",0,[]]'")
    (tf-gw-denied tf-gw-format-hint)))

(ert-deftest tf-gw-drive ()
  "受控模擬非直接固定磁碟的拒絕回報。"
  (tf-gw
    (tf-gw-stub "Write-Output '[\"drive\"]'")
    (tf-gw-denied "固定磁碟")))

(ert-deftest tf-gw-tool ()
  "檢查使用獨立工作目錄與完整腳本路徑，動態資料不進入命令列。"
  (tf-gw
    (tf-gw-pending)
    (let ((child (car tf-gw-children)))
      (should (equal (process-command child)
                     (list (getenv tf-gw-shell) "-NoProfile" "-NonInteractive" "-File" traceforge-go-workspace-script)))
      (should (equal user-emacs-directory (process-get child 'tf-gw-directory)))
      (tf-gw-wait))))

(ert-deftest tf-gw-late-success ()
  "原生查詢成功前就撤回信任，結果不可交付。"
  (tf-gw
    (tf-gw-write (expand-file-name tf-gw-mod root))
    (tf-gw-start)
    (should (car tf-gw-children))
    (traceforge-trust-update (list (cons root 'preview)))
    (tf-gw-stale)))

(ert-deftest tf-gw-link-report ()
  "受控模擬檔案連結的拒絕回報。"
  (tf-gw
    (tf-gw-stub "Write-Output '[\"link\"]'")
    (tf-gw-denied tf-gw-link-error)))

(ert-deftest tf-gw-windows ()
  "大小寫與 Windows 斜線不同仍取得同一個模組。"
  (tf-gw
    (tf-gw-write (expand-file-name tf-gw-mod root))
    (let ((buffer-file-name (subst-char-in-string ?/ ?\\ (upcase path))))
      (should (equal (tf-gw-result) (list (list root server driver) nil))))))

(defconst tf-gw-scoop "scoop/apps/go/" "Scoop 的 Go 發行目錄。")
(defconst tf-gw-release "1.27.3" "Scoop 的測試版本。")
(defconst tf-gw-current "current" "Scoop 的版本接合點。")
(defconst tf-gw-profile-key "USERPROFILE" "子行程的使用者目錄。")
(defconst tf-gw-tool-absent "找不到" "指定工具不存在的提示。")
(defconst tf-gw-tool-location "路徑" "工具路徑不合規的提示。")
(defconst tf-gw-tool-layout "發行" "缺少 Go 發行目錄結構的提示。")
(defconst tf-gw-tool-local "專案" "工具在開啟專案內的提示。")
(defconst tf-gw-tool-scoop "Scoop" "版本接合點不合規的提示。")

(defmacro tf-gw-tools (&rest body)
  "以隔離的預設和指定位置執行 BODY，模擬外部 Go 工具。"
  (declare (indent 0))
  `(tf-gw
     (let* ((profile (expand-file-name "User/" base))
            (programs (expand-file-name "Program Files/" base))
            (standard (expand-file-name "Go/" programs))
            (scoop (expand-file-name tf-gw-scoop profile))
            (version (expand-file-name tf-gw-release scoop)))
       (tf-gw-write (expand-file-name tf-gw-mod root))
       (setenv tf-gw-profile-key (directory-file-name profile))
       ;; 這台 Windows 的 pwsh 子行程未保留傳入的 ProgramFiles，須在行程內設定。
       (setenv "TF_GW_PROGRAMS" (directory-file-name programs))
       (setenv "TF_GW_SCRIPT" tf-gw-script)
       (setq traceforge-go-workspace-script (expand-file-name "programs.ps1" user-emacs-directory))
       (let ((coding-system-for-write 'utf-8-dos))
         (with-temp-file traceforge-go-workspace-script
           (insert "$ErrorActionPreference = 'Stop'\n"
                   "$env:ProgramFiles = $env:TF_GW_PROGRAMS\n"
                   "& $env:TF_GW_SCRIPT\n"
                   "exit $LASTEXITCODE\n")))
       ,@body)))

(defun tf-gw-tools-error (key hint)
  "確認未回傳工具，並說明 KEY 與原因 HINT。"
  (pcase-let ((`(,result ,reason) (tf-gw-result)))
    (should-not result)
    (should (stringp reason))
    (should (string-search key reason))
    (should (string-match-p (if (equal key tf-gw-server-key) "gopls\\.exe" "go\\.exe") reason))
    (should (string-search hint reason))))

(defun tf-gw-scoop-link (folder target)
  "在 FOLDER 下建立 current 接合點，指向既有目錄 TARGET。"
  (make-directory folder t)
  (let ((default-directory folder))
    (setenv "TF_GW_VERSION" (directory-file-name target))
    (should (zerop (call-process (getenv tf-gw-shell) nil nil nil
                                 "-NoProfile" "-NonInteractive" "-Command"
                                 (concat "New-Item -Path current -ItemType Junction "
                                         "-Target $env:TF_GW_VERSION -ErrorAction Stop"))))
    (expand-file-name tf-gw-current folder)))

(defmacro tf-gw-with-scoop (target &rest body)
  "用 TARGET 準備 Scoop，退出 BODY 後移除接合點。"
  (declare (indent 1))
  `(tf-gw-tools
     (let* ((destination ,target)
            (real (tf-gw-distribution destination))
            (current (tf-gw-scoop-link scoop destination)))
       (unwind-protect
           (progn
             (setenv tf-gw-go-key nil)
             ,@body)
         (delete-directory current)))))

(ert-deftest tf-gw-tools-default ()
  "預設語言服務及 Go 位置優先於 Scoop。"
  (tf-gw-with-scoop version
    (setenv tf-gw-server-key nil)
    (let ((first (tf-gw-distribution standard))
          (service (tf-gw-program profile tf-gw-server)))
      (should (equal (tf-gw-result) (list (list root service first) nil))))))

(ert-deftest tf-gw-tools-empty ()
  "空覆寫值採用預設位置。"
  (tf-gw-tools
    (setenv tf-gw-server-key "")
    (setenv tf-gw-go-key "")
    (let ((first (tf-gw-distribution standard))
          (service (tf-gw-program profile tf-gw-server)))
      (should (equal (tf-gw-result) (list (list root service first) nil))))))

(ert-deftest tf-gw-tools-case ()
  "路徑與檔名可用大寫和反斜線，回報一律使用正斜線。"
  (tf-gw-tools
    (dolist (key (list tf-gw-server-key tf-gw-go-key))
      (setenv key (subst-char-in-string ?/ ?\\ (upcase (getenv key)))))
    (should (equal (tf-gw-result) (list (list root (upcase server) (upcase driver)) nil)))))

(ert-deftest tf-gw-tools-prefix ()
  "專案根的同前綴鄰居可提供工具。"
  (tf-gw-tools
    (let* ((sibling (concat (directory-file-name root) "-tools/"))
           (external (tf-gw-program sibling tf-gw-server)))
      (setenv tf-gw-server-key external)
      (should (equal (tf-gw-result) (list (list root external driver) nil))))))

(ert-deftest tf-gw-tools-no-path ()
  "即使 PATH 有語言服務也不採用。"
  (tf-gw-tools
    (setenv tf-gw-server-key nil)
    (setenv "PATH" (concat (file-name-directory server) ";" (getenv "PATH")))
    (tf-gw-tools-error tf-gw-server-key tf-gw-tool-absent)))

(ert-deftest tf-gw-tools-no-go ()
  "預設工具位置都不存在時給出 Go 的提示。"
  (tf-gw-tools
    (setenv tf-gw-go-key nil)
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-absent)))

(ert-deftest tf-gw-tools-server-override ()
  "明確指定的語言服務不存在時不改用預設。"
  (tf-gw-tools
    (tf-gw-program profile tf-gw-server)
    (setenv tf-gw-server-key (expand-file-name tf-gw-server base))
    (tf-gw-tools-error tf-gw-server-key tf-gw-tool-absent)))

(ert-deftest tf-gw-tools-go-override ()
  "明確指定的 Go 不存在時不改用預設。"
  (tf-gw-tools
    (tf-gw-distribution standard)
    (setenv tf-gw-go-key (expand-file-name tf-gw-go base))
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-absent)))

(ert-deftest tf-gw-tools-inside-server ()
  "拒絕大小寫不同的專案內語言服務。"
  (tf-gw-tools
    (setenv tf-gw-server-key (upcase (tf-gw-program root tf-gw-server)))
    (tf-gw-tools-error tf-gw-server-key tf-gw-tool-local)))

(ert-deftest tf-gw-tools-inside-go ()
  "直接開啟 Go 發行目錄時拒絕其中的 Go。"
  (tf-gw-tools
    (setenv tf-gw-go-key (upcase (tf-gw-distribution root)))
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-local)))

(ert-deftest tf-gw-tools-relative ()
  "拒絕相對工具路徑。"
  (tf-gw-tools
    (setenv tf-gw-server-key tf-gw-server)
    (tf-gw-tools-error tf-gw-server-key tf-gw-tool-location)))

(ert-deftest tf-gw-tools-unc ()
  "拒絕網路位置。"
  (tf-gw-tools
    (setenv tf-gw-go-key "//host/share/bin/go.exe")
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-location)))

(ert-deftest tf-gw-tools-dot ()
  "拒絕含相對區段的路徑。"
  (tf-gw-tools
    (setenv tf-gw-go-key (concat tools "src/../" tf-gw-go))
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-location)))

(ert-deftest tf-gw-tools-semicolon ()
  "拒絕含 PATH 分隔符號的工具路徑。"
  (tf-gw-tools
    (setenv tf-gw-go-key (tf-gw-distribution (expand-file-name "Go;a/" base)))
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-location)))

(ert-deftest tf-gw-tools-suffix ()
  "拒絕語言服務偽裝成命令稿。"
  (tf-gw-tools
    (setenv tf-gw-server-key (tf-gw-program base "gopls.exe.cmd"))
    (tf-gw-tools-error tf-gw-server-key tf-gw-tool-location)))

(ert-deftest tf-gw-tools-name ()
  "拒絕其他語言服務檔名。"
  (tf-gw-tools
    (setenv tf-gw-server-key (tf-gw-program base "server.exe"))
    (tf-gw-tools-error tf-gw-server-key tf-gw-tool-location)))

(ert-deftest tf-gw-tools-shim ()
  "拒絕不在 bin 下的 go.exe。"
  (tf-gw-tools
    (setenv tf-gw-go-key (tf-gw-program base "go.exe"))
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-location)))

(ert-deftest tf-gw-tools-short ()
  "拒絕工具路徑中的短名。"
  (tf-gw-tools
    (setenv tf-gw-server-key (expand-file-name tf-gw-server (tf-gw-short tools)))
    (tf-gw-tools-error tf-gw-server-key "長檔名")))

(ert-deftest tf-gw-tools-junction ()
  "工具父目錄是接合點時拒絕。"
  (tf-gw-tools
    (let ((link (tf-gw-junction base "tool-link")))
      (unwind-protect
          (progn
            (setenv tf-gw-server-key (tf-gw-program link tf-gw-server))
            (tf-gw-tools-error tf-gw-server-key tf-gw-link-error))
        (delete-directory link)))))

(ert-deftest tf-gw-tools-missing-compiler ()
  "有預設 go.exe 但發行目錄缺少編譯器時不可退回 Scoop。"
  (tf-gw-with-scoop version
    (tf-gw-program standard tf-gw-go)
    (make-directory (expand-file-name "src" standard))
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-layout)))

(ert-deftest tf-gw-tools-src-file ()
  "src 為一般檔案時拒絕。"
  (tf-gw-tools
    (tf-gw-program standard "src")
    (tf-gw-program standard tf-gw-compiler)
    (setenv tf-gw-go-key (tf-gw-program standard tf-gw-go))
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-layout)))

(ert-deftest tf-gw-tools-compiler-dir ()
  "編譯器是目錄時拒絕。"
  (tf-gw-tools
    (make-directory (expand-file-name "src" standard) t)
    (make-directory (expand-file-name tf-gw-compiler standard) t)
    (setenv tf-gw-go-key (tf-gw-program standard tf-gw-go))
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-layout)))

(ert-deftest tf-gw-tools-scoop ()
  "預設 Go 目錄缺少時採用 Scoop 真實版本目錄。"
  (tf-gw-with-scoop version
    (should (equal (tf-gw-result) (list (list root server real) nil)))))

(ert-deftest tf-gw-tools-scoop-no-binary ()
  "預設 Go 目錄下只有 bin 目錄時採用 Scoop。"
  (tf-gw-with-scoop version
    (make-directory (expand-file-name "bin" standard) t)
    (should (equal (tf-gw-result) (list (list root server real) nil)))))

(ert-deftest tf-gw-tools-scoop-plain ()
  "current 不是接合點時拒絕。"
  (tf-gw-tools
    (setenv tf-gw-go-key nil)
    (tf-gw-distribution (expand-file-name tf-gw-current scoop))
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-scoop)))

(ert-deftest tf-gw-tools-scoop-deleted ()
  "current 指向已刪除的版本時不採用其他版本。"
  (tf-gw-with-scoop version
    (delete-directory destination t)
    (tf-gw-distribution (expand-file-name "1.28.0" scoop))
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-absent)))

(ert-deftest tf-gw-tools-scoop-outside ()
  "只符合版本檔名但位於目錄外仍拒絕。"
  (tf-gw-with-scoop (expand-file-name tf-gw-release base)
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-scoop)))

(ert-deftest tf-gw-tools-scoop-suffix ()
  "版本號後面有其他字元時拒絕。"
  (tf-gw-with-scoop (concat version "-old")
    (tf-gw-tools-error tf-gw-go-key tf-gw-tool-scoop)))

(ert-deftest tf-gw-tools-scoop-link ()
  "current 指向的版本目錄本身是接合點時拒絕。"
  (tf-gw-tools
    (make-directory scoop t)
    (let ((second (tf-gw-junction scoop tf-gw-release)))
      (unwind-protect
          (let ((current (tf-gw-scoop-link scoop version)))
            (unwind-protect
                (progn
                  (tf-gw-distribution version)
                  (setenv tf-gw-go-key nil)
                  (tf-gw-tools-error tf-gw-go-key tf-gw-link-error))
              (delete-directory current)))
        (delete-directory second)))))

(defun tf-gw-response (dir tail &optional empty)
  "以 DIR 的短名清單和工具欄位 TAIL 模擬回報，EMPTY 指定空短名清單。"
  (let* ((length (1- (length (split-string dir "/" t))))
         (names (if empty [] (make-vector length "")))
         (data (json-serialize (vconcat (vector "ok" 0 names) tail)))
         (encoded (base64-encode-string (encode-coding-string data 'utf-8-unix) t)))
    (tf-gw-stub (concat "$b=[Convert]::FromBase64String('" encoded "');"
                        "[Console]::OpenStandardOutput().Write($b,0,$b.Length)"))
    (tf-gw-denied tf-gw-format-hint)))

(ert-deftest tf-gw-tools-empty-aliases ()
  "回報含工具但缺少全部短名欄位。"
  (tf-gw-tools
    (tf-gw-response root (list server driver) t)))

(ert-deftest tf-gw-tools-report-short ()
  "舊格式沒有工具欄位，不能回報成功。"
  (tf-gw-tools (tf-gw-response root nil)))

(ert-deftest tf-gw-tools-report-type ()
  "回報含非字串的 Go 執行檔路徑。"
  (tf-gw-tools (tf-gw-response root (list server 3))))

(ert-deftest tf-gw-tools-report-relative ()
  "回報語言服務為相對位置。"
  (tf-gw-tools (tf-gw-response root (list tf-gw-server driver))))

(ert-deftest tf-gw-tools-report-project ()
  "回報的 Go 路徑落在專案內。"
  (tf-gw-tools (tf-gw-response root (list server (expand-file-name tf-gw-go root)))))

(ert-deftest tf-gw-tools-cancel ()
  "無工作也可取消，取消進行中的檢查後可重新查詢。"
  (tf-gw-tools
    (traceforge-go-workspace-cancel)
    (let ((traceforge-go-workspace-script tf-gw-script))
      (tf-gw-pending)
      (traceforge-go-workspace-cancel)
      (traceforge-go-workspace-cancel)
      (should-not (process-live-p (car tf-gw-children)))
      (tf-gw-stale))
    (should (equal (tf-gw-result) (list (list root server driver) nil)))))

(defun tf-gw-run ()
  "在 Windows 原生視窗執行工作區驗證。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t
        package-user-dir (expand-file-name "TraceForge/packages" (getenv "LOCALAPPDATA"))
        vc-handled-backends nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (traceforge-go-register)
  (let ((stats (ert-run-tests-batch "^tf-gw-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-gw-run 95)
