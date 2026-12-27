;;; bootstrap.el --- 工作區初始化 -*- lexical-binding: t; -*-
(defvar traceforge-project-root nil
  "這個工作階段的專案根目錄，與目前檔案所在位置無關。")

(defvar traceforge-go-workspace-script nil
  "啟動器隨附的 Go 工作區檢查腳本完整路徑。")
(defvar traceforge-python-workspace-script nil
  "啟動器隨附的 Python 工作區檢查腳本完整路徑。")
(defvar traceforge-java-workspace-script nil
  "啟動器隨附的 Java 工作區檢查腳本完整路徑。")
(defvar traceforge-edit-paths-script nil
  "啟動器隨附的跨檔編輯路徑檢查腳本完整路徑。")
(defvar traceforge-run-directory nil
  "延後載入執行模組的原始碼目錄。")
(defvar traceforge-run-cache-directory nil
  "已驗證的位元組碼目錄，nil 表示延後載入時只讀原始碼。")
(defvar traceforge-git-cache-directory nil
  "與核心同一組的 Git 位元組碼目錄，nil 表示只讀原始碼。")
(defvar traceforge-git-directory nil
  "Commit 查詢使用的原始碼目錄。")
(defvar traceforge-terminal-directory nil
  "延後載入終端機模組的原始碼目錄。")
(defvar traceforge-lsp-directory nil
  "延後載入語言服務模組的原始碼目錄。")

(defun traceforge-launch-path (variable)
  "從環境變數 VARIABLE 取得啟動器傳入的 UTF-8 路徑。"
  (decode-coding-string (base64-decode-string (or (getenv variable) "")) 'utf-8-unix))

(defun traceforge-runtime-directory (name)
  "取得本機 TraceForge 下名為 NAME 的資料目錄，首次使用時建立。"
  (let ((directory (file-name-as-directory (expand-file-name name user-emacs-directory))))
    (make-directory directory t)
    directory))

(defun traceforge-configure-storage ()
  "在啟動器選定的獨立目錄中保存設定、套件、備份與復原資料。"
  (let ((cache (traceforge-runtime-directory "cache")))
    (setq package-user-dir (traceforge-runtime-directory "packages")
          custom-file (expand-file-name "custom.el" user-emacs-directory)
          backup-directory-alist `(("." . ,(traceforge-runtime-directory "backups")))
          auto-save-file-name-transforms `((".*" ,cache sha256))
          lock-file-name-transforms auto-save-file-name-transforms)
    (startup-redirect-eln-cache (expand-file-name "eln-cache" cache))))

(defun traceforge-open-workspace ()
  "開啟初始檔案或專案目錄，避免將已消失的檔案視為新檔。"
  (let ((title (traceforge-workbench-display-name traceforge-project-root)))
    (setq frame-title-format (list "TraceForge — " (string-replace "%" "%%" title) " — %b")))
  (let ((file (traceforge-launch-path "TRACEFORGE_FILE")))
    (unless (or (equal file "") (file-regular-p file))
      (error "找不到檔案 %s" file))
    (set-frame-parameter nil 'fullscreen 'maximized)
    (traceforge-workbench-start traceforge-project-root
                               (unless (equal file "") (find-file-noselect file)))))

(defun traceforge-launch-plugins ()
  "在還原設定後載入本機外掛，完成工作台配置後顯示診斷。"
  (traceforge-plugins-start (or traceforge-settings--problem
                                (equal (getenv "TRACEFORGE_NO_PLUGINS") "1")))
  (traceforge-workbench-refresh-tools)
  (when-let* ((issues (traceforge-plugins-diagnostics)))
    (add-hook 'window-setup-hook
              (lambda ()
                (message "外掛  %s" (mapconcat (lambda (pair) (concat (car pair) "  " (cdr pair)))
                                              issues "、"))) 95)))

(defconst traceforge-launch--modules
  '("traceforge-appearance.el" "traceforge-actions.el" "traceforge-editing.el"
    "traceforge-plugins.el" "traceforge-workbench.el" "traceforge-popup.el"
    "traceforge-trust.el" "traceforge-go.el" "traceforge-settings.el"
    "traceforge-find.el" "traceforge-symbols.el" "traceforge-text-search.el"
    "traceforge-search.el" "traceforge-text-preview.el"
    "traceforge-find-window.el" "traceforge-trust-ui.el" "traceforge-find-in-path.el"
    "traceforge-lsp.el" "traceforge-lsp-query.el" "traceforge-navigation.el"
    "traceforge-locations.el" "traceforge-usages.el" "traceforge-code.el"
    "traceforge-maven.el" "traceforge-terminal.el" "traceforge-run.el")
  "核心原始碼檔名，依相依順序編譯與載入。")

(defconst traceforge-launch--cache-modules
  (append traceforge-launch--modules
          '("traceforge-test-go-events.el" "traceforge-tests.el"
            "traceforge-git-query.el" "traceforge-git-marks.el" "traceforge-git-content.el"
            "traceforge-git-command.el" "traceforge-git-submit.el"))
  "共同編譯與驗證的清單，核心以外只有 Git 查詢會在啟動時另外載入。")

(defconst traceforge-launch--timeout 15 "啟動時等候批次編譯的秒數上限。")
(defvar native-comp-jit-compilation)

(defun traceforge-launch--bytes (file)
  "逐位元組讀取 FILE，保留編碼與換行。"
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (buffer-string)))

(defun traceforge-launch--snapshot (directory suffix)
  "從 DIRECTORY 依序讀取加上 SUFFIX 的快取模組檔名與內容。"
  (mapcar (lambda (module)
            (let ((name (concat module suffix)))
              (cons name (traceforge-launch--bytes (expand-file-name name directory)))))
          traceforge-launch--cache-modules))

(defun traceforge-launch--digest (context files)
  "用 CONTEXT、FILES 的檔名、長度與內容摘要，計算整組 SHA-256。"
  (let ((print-length nil) (print-level nil)
        (entries (mapcar (lambda (pair)
                           (list (car pair) (length (cdr pair)) (secure-hash 'sha256 (cdr pair))))
                         files)))
    (secure-hash 'sha256 (encode-coding-string (prin1-to-string (cons context entries)) 'utf-8-unix))))

(defun traceforge-launch--receipt (directory target)
  "以 TARGET 的鍵名及 DIRECTORY 的全部編譯結果計算總摘要。"
  (traceforge-launch--digest (file-name-nondirectory target)
                             (traceforge-launch--snapshot directory "c")))

(defun traceforge-launch--compile (directory)
  "只在 DIRECTORY 內執行這套 Emacs 的批次編譯，出錯或逾時即報錯。"
  (with-temp-buffer
    (let* ((default-directory (file-name-as-directory directory))
           (program (expand-file-name invocation-name invocation-directory))
           (command (append (list program "-Q" "--batch" "--init-directory" "." "-L" "."
                                  "-f" "batch-byte-compile")
                            traceforge-launch--cache-modules))
           (limit (+ (float-time) traceforge-launch--timeout))
           (child (make-process :name "TraceForge byte compiler" :buffer (current-buffer)
                                :command command :connection-type 'pipe :noquery t :sentinel #'ignore)))
      (unwind-protect
          (progn
            (while (and (process-live-p child) (< (float-time) limit))
              (accept-process-output child 0.05))
            (when (process-live-p child) (error "核心編譯逾時"))
            (unless (and (eq (process-status child) 'exit) (zerop (process-exit-status child)))
              (error "核心編譯失敗  %s" (string-trim (buffer-string)))))
        (when (process-live-p child) (delete-process child))))))

(defun traceforge-launch--publish (target sources)
  "將 SOURCES 的同一份內容在 TARGET 旁編譯，整組完成後才發布。"
  (let ((stage (make-temp-file (expand-file-name ".build-" (file-name-directory target)) t))
        (coding-system-for-write 'no-conversion))
    (unwind-protect
        (progn
          (dolist (pair sources)
            (write-region (cdr pair) nil (expand-file-name (car pair) stage) nil 'silent))
          (traceforge-launch--compile stage)
          (let ((receipt (traceforge-launch--receipt stage target)))
            (write-region receipt nil (expand-file-name "receipt" stage) nil 'silent))
          ;; 同鍵由另一行程先發布時，交給呼叫端驗證勝方。
          (condition-case failure
              (progn (rename-file stage target) (setq stage nil))
            (file-error (unless (file-directory-p target) (signal (car failure) (cdr failure))))))
      (when stage (delete-directory stage t)))))

(defun traceforge-launch--cache (source)
  "選擇與 SOURCE 完全對應的快取目錄，無法使用時回傳 nil。"
  (let (target)
    (condition-case failure
        (let* ((files (traceforge-launch--snapshot source ""))
               (key (traceforge-launch--digest (list 1 emacs-version system-configuration) files))
               (cache (traceforge-runtime-directory "cache/byte-code")))
          (setq target (expand-file-name key cache))
          (unless (file-exists-p target) (traceforge-launch--publish target files))
          (unless (equal (traceforge-launch--bytes (expand-file-name "receipt" target))
                         (traceforge-launch--receipt target target))
            (error "總摘要不符"))
          target)
      (error
       (message "核心快取無法使用，整組改用原始碼。%s%s" (error-message-string failure)
                (if (and target (file-exists-p target))
                    (format "。請關閉所有工作階段後清除 %s" target)
                  ""))
       nil))))

(defun traceforge-launch--load-core (source)
  "從 SOURCE 載入核心並啟用各項功能，回傳已驗證的快取目錄或 nil。"
  (let* ((gc-cons-threshold (max gc-cons-threshold (* 8 1024 1024)))
         (cache (traceforge-launch--cache source))
         (directory (or cache source)))
    (dolist (name traceforge-launch--modules)
      (let ((native-comp-jit-compilation nil))
        (load (expand-file-name (if cache (concat name "c") name) directory) nil t t))
      (pcase name
        ("traceforge-settings.el"
         (traceforge-appearance-apply (traceforge-appearance-defaults))
         (traceforge-actions-mode 1)
         (traceforge-editing-mode 1)
         (traceforge-go-register)
         (traceforge-open-workspace))
        ("traceforge-find.el" (traceforge-find-mode 1))
        ("traceforge-search.el" (traceforge-search-mode 1))
        ("traceforge-find-window.el" (traceforge-find-window-mode 1))
        ("traceforge-trust-ui.el" (traceforge-trust-ui-mode 1))
        ("traceforge-find-in-path.el" (traceforge-find-in-path-mode 1))
        ("traceforge-lsp.el"
         (setq traceforge-lsp-directory source
               traceforge-edit-paths-script
               (expand-file-name "check-edit-paths.ps1" (file-name-directory load-file-name))
               traceforge-java-workspace-script
               (expand-file-name "check-java-workspace.ps1" (file-name-directory load-file-name))
               traceforge-python-workspace-script
               (expand-file-name "check-python-workspace.ps1" (file-name-directory load-file-name))
               traceforge-go-workspace-script
               (expand-file-name "check-go-workspace.ps1" (file-name-directory load-file-name))))
        ("traceforge-code.el" (traceforge-code-mode 1))
        ("traceforge-maven.el" (traceforge-maven-mode 1))
        ("traceforge-terminal.el"
         (setq traceforge-terminal-directory source)
         (traceforge-terminal-mode 1))
        ("traceforge-run.el"
         (setq traceforge-run-directory source traceforge-run-cache-directory cache)
         (traceforge-run-mode 1))))
    cache))

(defun traceforge-launch--git (source cache)
  "依 SOURCE 與已驗證的 CACHE 登記 Commit，失敗時保留其餘工具。"
  (condition-case failure
      (let ((native-comp-jit-compilation nil))
        (load (expand-file-name (if cache "traceforge-git-query.elc" "traceforge-git-query.el")
                                (or cache source)) nil t t)
        (load (expand-file-name "traceforge-git.el" source) nil t t)
        (setq traceforge-git-directory source traceforge-git-cache-directory cache)
        (traceforge-git-mode 1))
    ((error quit)
     (setq traceforge-git-cache-directory nil)
     (when (bound-and-true-p traceforge-git-mode) (traceforge-git-mode -1))
     (message "無法啟用 Commit：%s" (error-message-string failure)))))

(defun traceforge-launch--tool-directory-p (directory)
  "判斷 DIRECTORY 是否為完整的磁碟機或 UNC 目錄，不存取目標。"
  (and (stringp directory)
       (let ((path (subst-char-in-string ?\\ ?/ directory)))
         (and (not (string-prefix-p "//./" path))
              (string-match-p (rx bos (or (seq (in "A-Za-z") ":/")
                                          (seq "//" (+ (not (any "/?:"))) "/" (+ (not (any "/:"))))))
                              path)))))

(defconst traceforge-launch--shift-file
  (expand-file-name "../native/traceforge-shift.el" (file-name-directory load-file-name))
  "隨啟動器提供的手勢適配程式完整路徑。")

(defun traceforge-launch--shift ()
  "在工作台主視窗啟用可選的手勢，失敗時保留其他啟動流程。"
  (remove-hook 'window-setup-hook #'traceforge-launch--shift)
  (condition-case failure
      (progn
        (load traceforge-launch--shift-file nil t t)
        (traceforge-shift-start))
    ((error quit) (message "無法啟用連按 Shift。%s" (error-message-string failure)))))

(defun traceforge-launch--prompt ()
  "工作台完成初始配置後詢問一次，失敗時仍讓其他啟動診斷執行。"
  (remove-hook 'window-setup-hook #'traceforge-launch--prompt)
  (when (bound-and-true-p traceforge-trust-ui-mode)
    (condition-case failure
        (traceforge-trust-ui-prompt)
      (error (message "首次詢問失敗。%s" (error-message-string failure)))
      (quit (message "首次詢問已中止")))))

(defun traceforge-launch--services ()
  "在首次詢問之後啟用語言服務，失敗時保留工作台與後續提示。"
  (remove-hook 'window-setup-hook #'traceforge-launch--services)
  (condition-case failure
      (progn
        (when (equal (getenv "TRACEFORGE_NO_LSP") "1")
          (setq traceforge-lsp-auto-start nil))
        (traceforge-lsp-mode 1))
    ((error quit) (message "無法啟用語言服務。%s" (error-message-string failure)))))

(setq inhibit-startup-screen t
      gc-cons-threshold (max gc-cons-threshold (* 32 1024 1024))
      inhibit-startup-echo-area-message (user-login-name)
      vc-handled-backends nil
      enable-local-variables nil
      enable-local-eval nil
      enable-dir-local-variables nil)
;; 相對項目會隨目前文件目錄改變，可能選到專案內的程式。
(setq exec-path (seq-filter #'traceforge-launch--tool-directory-p exec-path))
(prefer-coding-system 'utf-8)

(condition-case failure
    (progn
      (setq traceforge-project-root
            (file-name-as-directory (expand-file-name (traceforge-launch-path "TRACEFORGE_ROOT"))))
      (traceforge-configure-storage)
      (let ((source (expand-file-name "../lisp/" (file-name-directory load-file-name))))
        (traceforge-launch--git source (traceforge-launch--load-core source)))
      (traceforge-settings-enable)
      (traceforge-launch-plugins)
      (add-hook 'window-setup-hook #'traceforge-launch--shift 88)
      (add-hook 'window-setup-hook #'traceforge-launch--prompt 90)
      (add-hook 'window-setup-hook #'traceforge-launch--services 91))
  (error
   (when (fboundp 'traceforge-workbench-rollback-start)
     (traceforge-workbench-rollback-start))
   (delete-other-windows)
   (switch-to-buffer (get-buffer-create "*TraceForge*"))
   (insert "TraceForge 初始化失敗\n\n" (error-message-string failure))
   (goto-char (point-min))
   (special-mode)))
