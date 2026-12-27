;;; code-mereology-leaf: scripts/sd-leaf-launch.md -*- lexical-binding: t; -*-
(require 'json)
(run-at-time 30 nil #'kill-emacs)
(defconst traceforge-test-initial-gc gc-cons-threshold "啟動前的回收門檻。")

(defun traceforge-test-font (appearance)
  "重繪後的字高受像素取整影響，先記錄實際值再用同一視窗校準。"
  (redisplay t)
  (let ((height (face-attribute 'default :height))
        (family (face-attribute 'default :family))
        (preset (face-attribute 'default :height t)))
    (set-face-attribute 'default (selected-frame) :family (plist-get appearance :font) :height 100)
    (redisplay t)
    (list :height height :family family :preset preset
          :reference (face-attribute 'default :height))))

(defun traceforge-test-plugin-entry ()
  "從右側工具列確認啟用後的實際入口。"
  (when (and (boundp 'traceforge-workbench--right) (window-live-p traceforge-workbench--right))
    (with-current-buffer (window-buffer traceforge-workbench--right)
      (save-excursion
        (goto-char (point-min))
        (and (text-property-search-forward 'help-echo "Sample Tool" t) t)))))

(defun traceforge-test-action-key (id key)
  "確認目前窗格的 KEY 確實執行 ID 登記的命令。"
  (let ((command (cadr (assoc id traceforge-actions--registry))))
    (and command (eq (key-binding (kbd key)) command))))

(defun traceforge-test-default-keys (entries)
  "逐項核對 ENTRIES 的預設鍵位與目前實際可用的命令。"
  (cl-every (lambda (entry)
              (and (equal (traceforge-actions-find (cadr entry)) (list (car entry)))
                   (traceforge-test-action-key (car entry) (cadr entry))))
            entries))

(defun traceforge-test-maven-reason (key)
  "只在指定的拒絕案例使用 KEY 並讀取實際回應。"
  (when (equal traceforge-test-lsp-case "maven-off")
    (condition-case failure
        (progn (call-interactively (key-binding (kbd key))) nil)
      (user-error (error-message-string failure)))))

(defun traceforge-test-run-entry ()
  "核對執行動作、來源與按需載入狀態。"
  (when (bound-and-true-p traceforge-run-mode)
    (let ((id "ActivateRunToolWindow"))
      (list :source (bound-and-true-p traceforge-run-directory)
            :cache (bound-and-true-p traceforge-run-cache-directory)
            :entry (equal id (cdr (assoc "Run" (traceforge-workbench-tools))))
            :keys (and (traceforge-test-default-keys '(("Run" "S-<f10>") ("RerunTests" "M-R")
                                                       ("Stop" "C-<f2>")))
                       (traceforge-test-action-key "Rerun" "C-<f5>")
                       (equal (traceforge-actions-find "C-<f5>")
                              (if (and (bound-and-true-p traceforge-git-mode)
                                       (not (equal (getenv "TF_GIT_CASE") "custom")))
                                  '("Refresh" "Rerun") '("Rerun"))))
            :current (traceforge-test-action-key "RunClass" "C-S-<f10>")
            :default (traceforge-test-action-key id "M-4")
            :custom (traceforge-test-action-key id "C-k C-r")
            :late (not (or (featurep 'traceforge-run-console)
                           (featurep 'traceforge-run-view)
                           (featurep 'traceforge-run-go)
                           (featurep 'traceforge-test-go)
                           (featurep 'traceforge-test-go-events)
                           (featurep 'traceforge-tests)
                           (featurep 'traceforge-test-tab)
                           (featurep 'traceforge-run-java)
                           (featurep 'traceforge-run-gradle)
                           (featurep 'traceforge-maven-paths)
                           (featurep 'traceforge-maven-requests)
                           (featurep 'traceforge-maven-prepare)
                           (featurep 'traceforge-run-python)))))))

(defun traceforge-test-git ()
  "記錄 Commit 的啟動狀態，只在指定案例實際切入工具窗。"
  (let* ((id "ActivateCommitToolWindow") (git "ActivateVersionControlToolWindow")
         (mode (bound-and-true-p traceforge-git-mode))
         (scenario (getenv "TF_GIT_CASE"))
         (custom (equal scenario "custom"))
         (before (list :mode mode :entry (equal id (cdr (assoc "Commit" (traceforge-workbench-tools))))
                       :output (equal git (cdr (assoc "Git" (traceforge-workbench-tools))))
                       :alt9 (traceforge-test-action-key git "M-9")
                       :git-action (and (assoc git traceforge-actions--registry) t)
                       :show-log (and (assoc "Vcs.Show.Log" traceforge-actions--registry) t)
                       :branches (and (assoc "Git.Branches" traceforge-actions--registry) t)
                       :branch-key (traceforge-test-action-key "Git.Branches" "C-~")
                       :action (and (assoc id traceforge-actions--registry) t)
                       :refresh (and (assoc "Refresh" traceforge-actions--registry) t)
                       :source (and mode (symbol-file 'traceforge-git-toggle 'defun))
                       :query (and mode (symbol-file 'traceforge-git-query-status 'defun))
                       :cache (and mode (bound-and-true-p traceforge-git-cache-directory))
                       :default (traceforge-test-action-key id "M-0")
                       :custom (traceforge-test-action-key id "C-k C-y")
                       :late (not (or (featurep 'traceforge-run-console)
                                      (featurep 'traceforge-git-branches)
                                      (featurep 'traceforge-git-log)
                                      (featurep 'traceforge-git-message)
                                      (featurep 'traceforge-git-marks)
                                      (featurep 'traceforge-git-content)
                                      (featurep 'traceforge-git-command)
                                      (featurep 'traceforge-git-submit)
                                      (bound-and-true-p traceforge-git-query--current)
                                      (bound-and-true-p traceforge-git--buffer))))))
    (if (or (not mode) (not (member scenario '("preview" "custom" "missing" "console" "first" "second"))))
        before
      (condition-case err
          (progn
            (when (equal scenario "second")
              (traceforge-run--load 'traceforge-run-console 'traceforge-run-console-live-p))
            (execute-kbd-macro (kbd (if custom "C-k C-y" "M-0")))
            (when (equal scenario "first")
              (traceforge-run--load 'traceforge-run-console 'traceforge-run-console-live-p))
            (append before
                    (list :panel (eq major-mode 'traceforge-git-list-mode)
                          :draft (symbol-file 'traceforge-git-message-create 'defun)
                          :submit (and (eq (key-binding [C-return]) #'traceforge-git--commit)
                                       (with-current-buffer traceforge-git--draft
                                         (eq (key-binding [C-return]) #'traceforge-git--commit))
                                       (not (featurep 'traceforge-git-submit)))
                          :add-key (traceforge-test-action-key "ChangesView.AddUnversioned" (if custom "C-k C-a" "C-M-a"))
                          :old-add (traceforge-test-action-key "ChangesView.AddUnversioned" "C-M-a")
                          :key (traceforge-test-action-key "Refresh" (if custom "C-k C-u" "C-<f5>"))
                          :old (traceforge-test-action-key "Refresh" "C-<f5>")
                          :console (featurep 'traceforge-run-console)
                          :notice (buffer-substring-no-properties (point-min) (point-max)))))
        ((error quit) (append before (list :problem (error-message-string err))))))))

(defun traceforge-test-terminal ()
  "核對終端入口、來源與延後載入狀態。"
  (when (bound-and-true-p traceforge-terminal-mode)
    (let ((id "ActivateTerminalToolWindow"))
      (list :source (bound-and-true-p traceforge-terminal-directory)
            :entry (equal id (cdr (assoc "Terminal" (traceforge-workbench-tools))))
            :default (traceforge-test-action-key id "M-<f12>")
            :custom (traceforge-test-action-key id "C-k C-t")
            :late (not (or (featurep 'traceforge-terminal-session)
                           (featurep 'traceforge-terminal-view)
                           (featurep 'eat)
                           (seq-some (lambda (p) (string-suffix-p "traceforge-conpty.exe"
                                                                 (or (car (process-command p)) "")))
                                     (process-list))))))))

(defun traceforge-test-maven ()
  "核對三個 Maven 入口和目前分頁實際生效的鍵位。"
  (when (bound-and-true-p traceforge-maven-mode)
    (let* ((id "ExternalSystem.ProjectRefreshAction") (key "C-S-o")
           (keys (traceforge-actions-keys id)) (catalog (traceforge-actions-catalog))
           (blocked (eq (key-binding (kbd key)) #'ignore)))
      (list :commands (and (assoc id catalog) (assoc "Maven.SyncIncrementally" catalog)
                           (assoc "Maven.Reimport" catalog) t)
            :defaults (traceforge-test-default-keys (list (list id key)))
            :custom (and blocked (equal keys '("C-k C-o"))
                         (traceforge-test-action-key id "C-k C-o"))
            :unbound (and blocked (null keys))
            :reason (traceforge-test-maven-reason key)))))

(defun traceforge-test-code ()
  "在編輯區或專案樹核對程式導覽鍵位，並確認沒有等待中的要求。"
  (when (and (bound-and-true-p traceforge-code-mode)
             (bound-and-true-p traceforge-navigation-mode)
             (not (traceforge-lsp-query-active-p)))
    (let ((goto "GotoDeclaration"))
      (list :declaration
            (traceforge-test-default-keys
             `((,goto "C-b") (,goto "C-<mouse-1>") (,goto "<mouse-2>")))
            :rename (traceforge-test-action-key "RenameElement" "S-<f6>")
            :quickFix (traceforge-test-action-key "ShowIntentionActions" "M-<return>")
            :quickFixLoaded (featurep 'traceforge-quick-fix)
            :reformatLoaded (featurep 'traceforge-reformat)
            :importsLoaded (or (featurep 'traceforge-optimize-imports)
                               (featurep 'traceforge-imports-go)
                               (featurep 'traceforge-imports-java))
            :renameLoaded (featurep 'traceforge-rename)
            :editScript (bound-and-true-p traceforge-edit-paths-script)
            :usages (traceforge-test-action-key "FindUsages" "M-<f7>")
            :nextError (traceforge-test-action-key "GotoNextError" "<f2>")
            :previousError (traceforge-test-action-key "GotoPreviousError" "S-<f2>")
            :describe (traceforge-test-action-key "ShowErrorDescription" "C-<f1>")
            :flymake (featurep 'flymake)
            :locations
            (traceforge-test-default-keys
             '(("ShowUsages" "C-M-<f7>") ("GotoImplementation" "C-M-b")
               ("GotoImplementation" "C-M-<mouse-1>") ("GotoTypeDeclaration" "C-S-b")
               ("GotoTypeDeclaration" "C-S-<mouse-1>")))
            :history
            (traceforge-test-default-keys
             '(("Back" "C-M-<left>") ("Back" "<mouse-4>")
               ("Forward" "C-M-<right>") ("Forward" "<mouse-5>")))
            :custom
            (and (traceforge-test-action-key goto "C-k C-b")
                 (equal (traceforge-actions-keys goto) '("C-k C-b"))
                 (null (traceforge-actions-keys "Forward"))
                 (eq (key-binding (kbd "C-b")) #'ignore)
                 (eq (key-binding (kbd "C-M-<right>")) #'ignore))))))

(defun traceforge-test-navigation ()
  "確認全域導覽登記、目前實際鍵位與外部工具狀態。"
  (when (bound-and-true-p traceforge-search-mode)
    (let ((defaults '(("GotoFile" "C-S-n") ("GotoAction" "C-S-a") ("RecentFiles" "C-e")))
          (symbols '(("GotoClass" "C-n") ("GotoSymbol" "C-M-S-n"))))
      (list :defaults
            (and (assoc "SearchEverywhere" (traceforge-actions-catalog))
                 (traceforge-test-default-keys defaults))
            :shift (and (featurep 'traceforge-shift)
                        (not (bound-and-true-p traceforge-shift--pipe))
                        (traceforge-test-action-key "SearchEverywhere" "<traceforge-double-shift>")
                        (equal (traceforge-actions-keys "SearchEverywhere") '("<traceforge-double-shift>"))
                        (with-current-buffer "*Messages*"
                          (save-excursion
                            (goto-char (point-min))
                            (and (search-forward "未安裝連按 Shift 模組" nil t) t))))
            :symbols (traceforge-test-default-keys symbols)
            :custom (and (equal (traceforge-actions-keys "GotoFile") '("C-k C-u"))
                         (not (traceforge-actions-keys "RecentFiles"))
                         (assoc "GotoClass" (traceforge-actions-catalog))
                         (assoc "GotoSymbol" (traceforge-actions-catalog))
                         (equal (traceforge-actions-keys "GotoClass") '("C-k C-l"))
                         (not (traceforge-actions-keys "GotoSymbol"))
                         (traceforge-test-action-key "GotoClass" "C-k C-l")
                         (eq (key-binding (kbd "C-n")) #'ignore)
                         (eq (key-binding (kbd "C-M-S-n")) #'ignore)
                         (traceforge-test-action-key "GotoFile" "C-k C-u")
                         (eq (key-binding (kbd "C-S-n")) #'ignore)
                         (eq (key-binding (kbd "C-e")) #'ignore))
            :hasRg (executable-find "rg")))))

(defun traceforge-test-find-in-path ()
  "核對跨檔搜尋是否啟用，以及改鍵後原鍵位是否已攔截。"
  (when (and (bound-and-true-p traceforge-find-in-path-mode)
             (assoc "FindInPath" (traceforge-actions-catalog)))
    (let ((keys (traceforge-actions-keys "FindInPath"))
          (blocked (eq (key-binding (kbd "C-S-f")) #'ignore)))
      (list :defaults (traceforge-test-default-keys '(("FindInPath" "C-S-f")))
            :custom (and blocked (equal keys '("C-k C-f"))
                         (traceforge-test-action-key "FindInPath" "C-k C-f"))
            :unbound (and blocked (null keys))))))

(defconst traceforge-test-initial-jit (bound-and-true-p native-comp-jit-compilation)
  "啟動前的即時原生編譯選擇，外掛應取得同一值。")

(defconst traceforge-test-core-functions
  '(traceforge-appearance-options traceforge-actions--name traceforge-editing--select
    traceforge-plugins--name traceforge-workbench--px traceforge-go-register traceforge-settings-enable
    traceforge-find--document traceforge-symbols--version traceforge-text-search--target
    traceforge-popup--make-frame traceforge-search--space traceforge-text-preview--range-p
    traceforge-find-window--px traceforge-trust--normalize traceforge-trust-ui--px
    traceforge-find-in-path--buffer traceforge-lsp--tick traceforge-lsp-query-active-p
    traceforge-navigation-jump traceforge-locations-show traceforge-usages-show traceforge-code-declaration
    traceforge-maven--sync traceforge-terminal-toggle traceforge-run-toggle)
  "每個核心模組各選一個一般函式，核對載入後的執行形式。")

(defun traceforge-test-excerpt ()
  "由搜尋模組建立命中列，交給預覽模組讀取，以辨認跨模組欄位錯置。"
  (when (fboundp 'traceforge-text-preview-excerpt)
    (condition-case failure
        (traceforge-text-preview-excerpt
         (make-traceforge-text-row :file (expand-file-name "sample.txt")
                                   :line 9 :text "hello" :ranges '((1 . 2))) 8)
      (error (error-message-string failure)))))

(defvar traceforge-test-lsp-case
  (let ((value (getenv "TF_LSP_CASE"))) (unless (equal value "") value))
  "需要跟進服務啟動的指定驗收情境。")
(defvar traceforge-test-lsp-checks nil "實際啟動的工作區檢查腳本。")
(defvar traceforge-test-python-checks nil "實際要求的 Python 工作區檢查。")
(defvar traceforge-test-java-checks nil "實際要求的 Java 工作區檢查。")
(defvar traceforge-test-java-process nil "是否啟動 Java。")
(defvar traceforge-test-node nil "是否啟動 Node.js。")
(defvar traceforge-test-lsp-since nil "開始等待語言服務的時間。")
(defvar traceforge-test-lsp-answered nil "是否已在首次詢問執行指定的回答。")
(defconst traceforge-test-lsp-late
  '("traceforge-go-workspace" "traceforge-go-lsp" "traceforge-workspace" "traceforge-service"
    "traceforge-python-workspace" "traceforge-python-lsp"
    "traceforge-java-workspace" "traceforge-java-lsp" "traceforge-java-source")
  "不屬於啟動核心的模組。")

(defun traceforge-test-lsp-process (child)
  "記錄檢查行程 CHILD 的實際命令。"
  (when (string-prefix-p "TraceForge Go workspace" (process-name child))
    (push (car (last (process-command child))) traceforge-test-lsp-checks))
  (when (string-prefix-p "TraceForge Python workspace" (process-name child))
    (push (car (last (process-command child))) traceforge-test-python-checks))
  (when (string-prefix-p "TraceForge Java workspace" (process-name child))
    (push (car (last (process-command child))) traceforge-test-java-checks))
  (when (string-suffix-p "java.exe" (or (car (process-command child)) "") t)
    (setq traceforge-test-java-process t))
  (when (string-suffix-p "node.exe" (or (car (process-command child)) "") t)
    (setq traceforge-test-node t))
  child)

(defun traceforge-test-lsp-fail (&rest _)
  "模擬協調器啟用時拋出錯誤。"
  (error "啟用語言服務測試失敗"))

(when traceforge-test-lsp-case
  (advice-add 'make-process :filter-return #'traceforge-test-lsp-process)
  (with-eval-after-load 'traceforge-lsp
    (when (equal traceforge-test-lsp-case "enable-error")
      (advice-add 'traceforge-lsp-mode :before #'traceforge-test-lsp-fail))))

(defun traceforge-test-lsp ()
  "回報協調器與服務狀態。"
  (let ((editor (and (fboundp 'traceforge-workbench-editor-window)
                     (traceforge-workbench-editor-window))))
    (list :mode (bound-and-true-p traceforge-lsp-mode)
          :auto (bound-and-true-p traceforge-lsp-auto-start)
          :disabled (getenv "TRACEFORGE_NO_LSP")
          :answered traceforge-test-lsp-answered
          :script (bound-and-true-p traceforge-go-workspace-script)
          :source (bound-and-true-p traceforge-lsp-directory)
          :checks (vconcat traceforge-test-lsp-checks)
          :eglot (featurep 'eglot)
          :workspace (symbol-file 'traceforge-go-workspace-check)
          :server (symbol-file 'traceforge-go-lsp-start)
          :node traceforge-test-node
          :javaProcess traceforge-test-java-process
          :javaScript (bound-and-true-p traceforge-java-workspace-script)
          :javaChecks (vconcat traceforge-test-java-checks)
          :javaWorkspace (symbol-file 'traceforge-java-workspace-check)
          :javaServer (symbol-file 'traceforge-java-lsp-start)
          :javaSource (symbol-file 'traceforge-java-source-request)
          :javaProblem (when (and editor (featurep 'traceforge-java-lsp))
                         (with-current-buffer (window-buffer editor) (traceforge-java-lsp-status)))
          :pythonScript (bound-and-true-p traceforge-python-workspace-script)
          :pythonChecks (vconcat traceforge-test-python-checks)
          :pythonWorkspace (symbol-file 'traceforge-python-workspace-check)
          :pythonServer (symbol-file 'traceforge-python-lsp-start)
          :pythonProblem (when (and editor (featurep 'traceforge-python-lsp))
                           (with-current-buffer (window-buffer editor) (traceforge-python-lsp-status)))
          :problem (when (and editor (featurep 'traceforge-go-lsp))
                     (with-current-buffer (window-buffer editor) (traceforge-go-lsp-status))))))

(defun traceforge-test-lsp-ready ()
  "在首次詢問回應前後及語言服務排程後，給工作台足夠的事件處理時間。"
  (unless traceforge-test-lsp-since (setq traceforge-test-lsp-since (float-time)))
  (let ((elapsed (- (float-time) traceforge-test-lsp-since)))
    (cond
     ((and (not traceforge-test-lsp-answered)
           (member traceforge-test-lsp-case '("accept" "preview"))
           (eq (selected-frame) (bound-and-true-p traceforge-trust-ui--frame))
           (> elapsed 1.1))
      (setq traceforge-test-lsp-answered t traceforge-test-lsp-since (float-time))
      (execute-kbd-macro (if (equal traceforge-test-lsp-case "accept") [return] [right return]))
      nil)
     ((and (not traceforge-test-lsp-answered)
           (member traceforge-test-lsp-case '("accept" "preview"))) (> elapsed 2))
     ((< elapsed 0.8) nil)
     ((equal traceforge-test-lsp-case "java")
      (or (plist-get (traceforge-test-lsp) :javaProblem) (> elapsed 12)))
     ((equal traceforge-test-lsp-case "python")
      (or (plist-get (traceforge-test-lsp) :pythonProblem) (> elapsed 12)))
     ((or (not (bound-and-true-p traceforge-lsp-mode))
          (not (member traceforge-test-lsp-case '("accept" "check")))) t)
     (t (or (plist-get (traceforge-test-lsp) :problem) (> elapsed 12))))))

(defun traceforge-test-core ()
  "回報載入紀錄、位元組碼抽查結果與啟動診斷。"
  (let (files)
    (dolist (entry load-history)
      (when (and (stringp (car entry))
                 (string-prefix-p "traceforge-" (file-name-nondirectory (car entry)))
                 (not (member (file-name-base (car entry)) traceforge-test-lsp-late))
                 (not (member (file-name-nondirectory (car entry))
                              '("traceforge-shift.el" "traceforge-shift.dll"
                                "traceforge-git-query.el" "traceforge-git-query.elc" "traceforge-git.el"))))
        (push (car entry) files)))
    (list :files (vconcat files)
          :compiled (seq-count (lambda (fn) (byte-code-function-p (symbol-function fn)))
                               traceforge-test-core-functions)
          :excerpt (traceforge-test-excerpt)
          :jitOff (bound-and-true-p tf-core-jit-off)
          :jitRestored (bound-and-true-p tf-plugin-jit-restored)
          :log (with-current-buffer "*Messages*" (buffer-string)))))

(defconst traceforge-test-find-id "ActivateFindToolWindow" "工具窗全域動作。")
(defconst traceforge-test-find-key "M-3" "預設的工具窗快捷鍵。")
(defconst traceforge-test-find-custom "C-k C-u" "個人方案的工具窗快捷鍵。")

(defun traceforge-test-find-rail ()
  "從工作台左側圖示取得 Find 的滑鼠命令。"
  (with-current-buffer (window-buffer traceforge-workbench--left)
    (save-excursion
      (goto-char (point-min))
      (when-let* ((match (text-property-search-forward 'help-echo "Find" t)))
        (key-binding [mouse-1] nil nil (prop-match-beginning match))))))

(defun traceforge-test-find-button ()
  "在未安裝 rg 的工作階段，查詢剛輸入時可送到已啟用的工具窗。"
  (unwind-protect
      (progn
        (traceforge-find-in-path-open)
        (insert "sample")
        (with-current-buffer (traceforge-find-in-path--buffer 'footer)
          (let ((pos (text-property-any (point-min) (point-max) 'traceforge-control 'find-window)))
            (and pos (get-text-property pos 'mouse-face)
                 (not (equal (get-text-property pos 'help-echo) "尚未支援"))))))
    (traceforge-find-in-path-close)))

(defun traceforge-test-find-open (key)
  "以 KEY 或未綁鍵時的全域動作開啟工具窗，核對結果頁、入口和停用清理。"
  (if key
      (call-interactively (key-binding (kbd key)))
    (traceforge-actions-execute traceforge-test-find-id))
  (redisplay t)
  (let* ((page (window-buffer (selected-window)))
         (ready (and (eq page traceforge-find-window--page)
                     (with-current-buffer page
                       (and (string-search "Search Everywhere" (buffer-string))
                            (string-search "Find in Files" (buffer-string))))
                     (equal (cdr (assoc "Find" (traceforge-workbench-tools))) traceforge-test-find-id)
                     (commandp (traceforge-test-find-rail)))))
    (traceforge-workbench-stop)
    (and ready (not (buffer-live-p page)) (not (traceforge-workbench-editor-window)))))

(defun traceforge-test-find-window ()
  "記錄工具窗實際鍵位。指定驗收案例才開啟工具窗，最後停用該工作台。"
  (when (bound-and-true-p traceforge-find-window-mode)
    (condition-case failure
        (let* ((id traceforge-test-find-id)
               (keys (traceforge-actions-keys id))
               (key (car keys))
               (blocked (eq (key-binding (kbd traceforge-test-find-key)) #'ignore))
               (inspect (equal (getenv "TF_CHECK_FIND") "yes")))
          (list :defaults (and (equal keys (list traceforge-test-find-key))
                               (traceforge-test-action-key id traceforge-test-find-key))
                :custom (and blocked (equal keys (list traceforge-test-find-custom))
                             (traceforge-test-action-key id traceforge-test-find-custom))
                :unbound (and blocked (not keys))
                :hidden (and inspect (not (traceforge-test-find-rail))
                             (not (assoc "Find" (traceforge-workbench-tools))))
                :button (and inspect (traceforge-test-find-button))
                :opened (and inspect (traceforge-test-find-open key))))
      ((error quit) (list :issue (error-message-string failure))))))

(defvar-local traceforge-test-first-tools nil "初始開檔時的工具搜尋路徑。")

(defun traceforge-test-tools ()
  "記錄實際的執行檔搜尋順序與解析結果，不執行檔案。"
  (list :dirs (vconcat exec-path) :path (getenv "PATH")
        :rg (executable-find "rg")
        :program (when (fboundp 'traceforge-text-search-program)
                   (traceforge-text-search-program))))

(defun traceforge-test-tool-state ()
  "取得初始與目前的搜尋狀態及 Emacs 安裝位置。"
  (when (equal (getenv "TF_CHECK_TOOLS") "yes")
    (list :initial traceforge-test-first-tools :ready (traceforge-test-tools)
          :emacs (expand-file-name (file-name-with-extension invocation-name "exe") invocation-directory)
          :unc (and (fboundp 'traceforge-launch--tool-directory-p)
                    (traceforge-launch--tool-directory-p "//server/share")
                    (traceforge-launch--tool-directory-p "\\\\server\\share\\tools")
                    (not (traceforge-launch--tool-directory-p "//server/"))
                    (not (traceforge-launch--tool-directory-p "//")) t))))

(defvar-local traceforge-test-vc-state nil "檔案開啟時的版本控制設定。")

(defun traceforge-test-record-vc ()
  "記下檔案剛開啟時是否停用目前與預設的版本控制後端。"
  (when (equal (getenv "TF_CHECK_TOOLS") "yes")
    (setq traceforge-test-first-tools (traceforge-test-tools)))
  (setq traceforge-test-vc-state
        (list :file buffer-file-name :off (null vc-handled-backends)
              :defaultOff (null (default-value 'vc-handled-backends)))))

(add-hook 'find-file-hook #'traceforge-test-record-vc -90)

(defun traceforge-test-vc ()
  "在指定的驗收案例中另開一檔，回報兩次開檔時的版本控制設定。"
  (when-let* ((name (getenv "TF_VC_SECOND"))
              ((not (string-empty-p name))))
    (let ((initial traceforge-test-vc-state))
      (traceforge-workbench-open (expand-file-name name traceforge-project-root))
      (with-current-buffer (window-buffer (traceforge-workbench-editor-window))
        (list :initial initial :second traceforge-test-vc-state)))))

(defconst traceforge-test-trust-id "ShowTrustProjectDialog" "工作台的信任動作。")
(defvar traceforge-test-prompt-count 0 "啟動時要求判定首次詢問的次數。")
(defvar traceforge-test-prompt-ready nil "呼叫首次詢問時是否已完成偏好、外掛與最大化。")
(defvar traceforge-test-initial-layout nil "是否已到工作台配置之後的階段。")
(defvar traceforge-test-trust nil "首次詢問時及回應後的實際狀態。")

(add-hook 'window-setup-hook (lambda () (setq traceforge-test-initial-layout t)) 85)

(defun traceforge-test-prompt ()
  "記錄首次詢問前的狀態，在指定案例模擬顯示失敗或中止。"
  (cl-incf traceforge-test-prompt-count)
  (setq traceforge-test-prompt-ready
        (and traceforge-test-initial-layout (bound-and-true-p traceforge-plugins--started)
             (eq 'maximized (frame-parameter nil 'fullscreen))
             (assoc "ShowSettings" (traceforge-actions-catalog)) t))
  (pcase (getenv "TF_TRUST")
    ("error" (error "首次窗測試失敗"))
    ("quit" (signal 'quit nil))))

(with-eval-after-load 'traceforge-trust-ui
  (advice-add 'traceforge-trust-ui-prompt :before #'traceforge-test-prompt))

(defun traceforge-test-banner ()
  "從實際編輯窗格讀取安全模式提示。"
  (when-let* ((window (traceforge-workbench-editor-window))
              (header (window-parameter window 'header-line-format)))
    (and (consp header) (stringp (car header)) (substring-no-properties (car header)))))

(defun traceforge-test-untrusted ()
  "查看專案根節點的實際標記。"
  (with-current-buffer traceforge-workbench--tree
    (save-excursion
      (goto-char (point-min))
      (seq-some (lambda (o) (equal " [untrusted]" (overlay-get o 'after-string)))
                (overlays-in (point-min) (line-end-position))))))

(defun traceforge-test-trust-state ()
  "首次詢問中保留決定前的畫面，選擇預覽後核對焦點及權限。"
  (let* ((active (bound-and-true-p traceforge-trust-ui-mode))
         (dialog (and active (frame-parent) (eq (selected-frame) traceforge-trust-ui--frame)))
         (body (when dialog (buffer-string)))
         (header (and active (traceforge-test-banner)))
         (original (and dialog (traceforge-popup-origin (selected-frame))))
         (blocked (and dialog overriding-terminal-local-map))
         (notes (with-current-buffer "*Messages*" (buffer-string))))
    (when (and dialog (equal (getenv "TF_TRUST") "answer"))
      (execute-kbd-macro [right return]))
    (list :active active :count traceforge-test-prompt-count :ready traceforge-test-prompt-ready
          :body body :banner header :tag (and active (traceforge-test-untrusted))
          :returned (and original (eq original (selected-window)))
          :intercepted (not (null blocked))
          :free (not (or (frame-parent) (bound-and-true-p traceforge-popup--response)))
          :diagnostics (and (string-search "測試錯誤" notes) (string-search "broken" notes) t)
          :failure (and (string-search "首次窗測試失敗" notes) t)
          :stopped (and (string-search "首次詢問已中止" notes) t)
          :action (and (fboundp 'traceforge-actions-catalog)
                       (assoc traceforge-test-trust-id (traceforge-actions-catalog)) t)
          :custom (and active (traceforge-test-action-key traceforge-test-trust-id "C-k C-t"))
          :choice (and active (car (traceforge-trust-choice traceforge-project-root))))))

(defun traceforge-test-go ()
  "驗證初始檔案的模式、語法標色與自動載入狀態。"
  (let ((second (and buffer-file-name
                     (equal (file-name-nondirectory buffer-file-name) "tf-first.go")
                     (expand-file-name "tf-second.go" default-directory))))
    (list :second (and second (file-regular-p second)
                       (with-current-buffer (find-file-noselect second) major-mode))
          :autoload (autoloadp (symbol-function 'go-mode))
          :loaded (featurep 'go-mode)
          :other (bound-and-true-p tf-other-loaded)
          :keyword (and (eq major-mode 'go-mode)
                        (progn (font-lock-ensure)
                               (eq (get-text-property (point-min) 'face) 'font-lock-keyword-face))))))

(defun traceforge-test-position-reasons ()
  "在停用連線案例確認七個程式導覽動作會提示而不送出要求。"
  (when (and (equal traceforge-test-lsp-case "code-off") (bound-and-true-p traceforge-code-mode))
    (cl-every (lambda (key)
                (message nil)
                (call-interactively (key-binding (kbd key)))
                (and (equal (current-message) "語言服務自動啟動已停用")
                     (not (traceforge-lsp-query-active-p))))
              '("M-<f7>" "C-M-<f7>" "C-M-b" "C-S-b" "<f2>" "S-<f2>" "C-<f1>"))))

(defun traceforge-test-code-off ()
  "只在專用的停用案例實際查詢並輸入一字，隨後還原測試檔。"
  (when (and (equal traceforge-test-lsp-case "code-off")
             (eq (key-binding (kbd "C-b")) 'traceforge-code-declaration))
    (let ((before (point)) (group (prepare-change-group)))
      (unwind-protect
          (progn
            (activate-change-group group)
            (call-interactively (key-binding (kbd "C-b")))
            (let ((reason (current-message)))
              (when (= (point) before)
                (execute-kbd-macro "x")
                (and (= (point) (1+ before)) (eq (char-before) ?x) reason))))
        (cancel-change-group group)))))

(defun traceforge-test-observe ()
  "從實際 GUI 的選取視窗取得可驗收狀態，結束這個測試工作階段。"
  (setq traceforge-test-trust (traceforge-test-trust-state))
  (when (equal (getenv "TF_APPLY") "yes")
    (traceforge-settings-open)
    (traceforge-settings-ok))
  (unwind-protect
      (with-current-buffer (window-buffer (selected-window))
        (let* ((coding-system-for-write 'utf-8-unix)
               (report (getenv "TF_PROBE"))
               (style (and (fboundp 'traceforge-appearance-current)
                           (traceforge-appearance-current)))
               (summary
                (json-encode
                 (list :pid (emacs-pid) :gui window-system
                       :initialGc traceforge-test-initial-gc :gcThreshold gc-cons-threshold
                       :trust traceforge-test-trust :lsp (traceforge-test-lsp)
                       :go (traceforge-test-go) :core (traceforge-test-core) :tools (traceforge-test-tool-state)
                       :rolledBack (and (eq (bound-and-true-p traceforge-test-rollback) 'cleaned)
                                        (not (traceforge-workbench-editor-window))
                                        (not (memq 'traceforge-test-veto
                                                   (default-value 'traceforge-workbench-stop-query-functions))))
                       :windows (length (window-list nil 'no-minibuffer))
                       :appearance style :navigation (traceforge-test-navigation)
                       :path (traceforge-test-find-in-path)
                       :message (current-message)
                       :code (traceforge-test-code) :codeOff (traceforge-test-code-off)
                       :positionOff (traceforge-test-position-reasons)
                       :maven (traceforge-test-maven) :terminal (traceforge-test-terminal)
                       :run (traceforge-test-run-entry)
                       :ran (bound-and-true-p tf-ran)
                       :attempted (bound-and-true-p tf-attempted)
                       :skip (eq (bound-and-true-p traceforge-plugins--started) 'skipped)
                       :tool (traceforge-test-plugin-entry)
                       :sample (eq (key-binding (kbd "C-k C-h")) 'tf-sample)
                       :settings (eq (key-binding (kbd "C-M-s")) 'traceforge-settings-open)
                       :diagnostic (bound-and-true-p traceforge-settings--problem)
                       :remap (eq (key-binding (kbd "C-k C-d")) 'traceforge-editing-duplicate)
                       :find (eq (key-binding (kbd "C-f")) 'traceforge-find-open)
                       :next (eq (key-binding (kbd "<f3>")) 'traceforge-find-next)
                       :customNext (eq (key-binding (kbd "C-k C-n")) 'traceforge-find-next)
                       :duplicate (eq (key-binding (kbd "C-d")) 'traceforge-editing-duplicate)
                       :save (eq (key-binding (kbd "C-s")) 'traceforge-editing-save-all)
                       :paper (face-background 'default)
                       :font (and style (traceforge-test-font style))
                       :status (face-background 'mode-line)
                       :name (format-mode-line frame-title-format)
                       :root (bound-and-true-p traceforge-project-root)
                       :dir default-directory :file buffer-file-name
                       :mode major-mode :text (buffer-substring-no-properties
                                               (point-min) (min 512 (point-max)))
                       :personal (bound-and-true-p tf-personal)
                       :local (or enable-local-variables enable-dir-local-variables
                                  (bound-and-true-p tf-local))
                       :paths (vector user-emacs-directory package-user-dir
                                      custom-file (car native-comp-eln-load-path)
                                      auto-save-list-file-prefix
                                      (cdar backup-directory-alist)
                                      (cadar auto-save-file-name-transforms))
                       :dock (traceforge-test-find-window) :vc (traceforge-test-vc)
                       :git (and (bound-and-true-p traceforge-workbench--left)
                                 (traceforge-test-git))))))
          (write-region summary nil (concat report ".part") nil 'silent)
          (rename-file (concat report ".part") report)))
    (kill-emacs)))

(defun traceforge-test-await-launcher ()
  "等啟動器先返回，避免自動關閉視窗掩蓋阻塞問題。"
  (when (and (file-exists-p (concat (getenv "TF_PROBE") ".go"))
             (or (not traceforge-test-lsp-case) (traceforge-test-lsp-ready)))
    (traceforge-test-observe)))

(add-hook 'window-setup-hook
          (lambda () (run-at-time 0.25 0.1 #'traceforge-test-await-launcher)) 95)
