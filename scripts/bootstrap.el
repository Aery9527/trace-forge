;;; bootstrap.el --- 工作區初始化 -*- lexical-binding: t; -*-
(defvar traceforge-project-root nil
  "這個工作階段的專案根目錄，與目前檔案所在位置無關。")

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

(setq inhibit-startup-screen t
      inhibit-startup-echo-area-message (user-login-name)
      enable-local-variables nil
      enable-local-eval nil
      enable-dir-local-variables nil)
(prefer-coding-system 'utf-8)

(condition-case failure
    (progn
      (setq traceforge-project-root
            (file-name-as-directory (expand-file-name (traceforge-launch-path "TRACEFORGE_ROOT"))))
      (traceforge-configure-storage)
      (let ((modules (expand-file-name "../lisp/" (file-name-directory load-file-name))))
        (dolist (module '("traceforge-appearance.el" "traceforge-actions.el" "traceforge-editing.el"
                          "traceforge-plugins.el" "traceforge-workbench.el" "traceforge-settings.el"))
          (load (expand-file-name module modules) nil t t)))
      (traceforge-appearance-apply (traceforge-appearance-defaults))
      (traceforge-actions-mode 1)
      (traceforge-editing-mode 1)
      (traceforge-open-workspace)
      (load (expand-file-name "../lisp/traceforge-find.el" (file-name-directory load-file-name)) nil t t)
      (traceforge-find-mode 1)
      (load (expand-file-name "../lisp/traceforge-symbols.el" (file-name-directory load-file-name)) nil t t)
      (load (expand-file-name "../lisp/traceforge-text-search.el" (file-name-directory load-file-name)) nil t t)
      (load (expand-file-name "../lisp/traceforge-popup.el" (file-name-directory load-file-name)) nil t t)
      (load (expand-file-name "../lisp/traceforge-search.el" (file-name-directory load-file-name)) nil t t)
      (traceforge-search-mode 1)
      (load (expand-file-name "../lisp/traceforge-text-preview.el" (file-name-directory load-file-name)) nil t t)
      (load (expand-file-name "../lisp/traceforge-find-in-path.el" (file-name-directory load-file-name)) nil t t)
      (traceforge-find-in-path-mode 1)
      (traceforge-settings-enable)
      (traceforge-launch-plugins))
  (error
   (when (fboundp 'traceforge-workbench-stop) (traceforge-workbench-stop))
   (delete-other-windows)
   (switch-to-buffer (get-buffer-create "*TraceForge*"))
   (insert "TraceForge 初始化失敗\n\n" (error-message-string failure))
   (goto-char (point-min))
   (special-mode)))
