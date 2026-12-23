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
          (create-lockfiles nil) (make-backup-files nil)
          (tf-gw-events nil) (tf-gw-children nil) file)
     (unwind-protect
         (progn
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
    (should (equal tf-gw-events (list (list root nil))))
    (should (buffer-modified-p))))

(ert-deftest tf-gw-nearest ()
  "巢狀模組使用離檔案最近的目錄。"
  (tf-gw
    (dolist (folder (list root src)) (tf-gw-write (expand-file-name tf-gw-mod folder)))
    (should (equal (tf-gw-result) (list src nil)))))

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
    (should (equal (tf-gw-result) (list root nil)))))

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
      (should (equal (tf-gw-result) (list root nil))))))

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
