;;; benchmark-launch.el --- 工作區啟動量測探針 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: scripts/sd-leaf-launch.md

(require 'json)
(run-at-time 30 nil #'kill-emacs)

(defun traceforge-benchmark-core ()
  "取得各核心模組的實際載入路徑，少一個或載入原始碼都視為失敗。"
  (let (files)
    (dolist (entry load-history)
      (when (and (stringp (car entry))
                 (string-prefix-p "traceforge-" (file-name-nondirectory (car entry)))
                 (not (member (file-name-nondirectory (car entry))
                              '("traceforge-shift.el" "traceforge-shift.dll"
                                "traceforge-git-query.el" "traceforge-git-query.elc" "traceforge-git.el"))))
        (push (car entry) files)))
    (and (byte-code-function-p (symbol-function 'traceforge-appearance-options))
         (equal (mapcar #'file-name-nondirectory files)
                (mapcar (lambda (name) (concat name "c")) traceforge-launch--modules))
         (vconcat files))))

(defun traceforge-benchmark-preview-p ()
  "核對安全預覽記錄、提示及主視窗焦點。"
  (let ((header (window-parameter (selected-window) 'header-line-format)))
    (and traceforge-trust-ui-mode (not traceforge-trust-ui--frame) (not (frame-parent))
         (eq (car (traceforge-trust-choice traceforge-project-root)) 'preview)
         (consp header) (stringp (car header)) (string-search "Safe mode" (car header)) t)))

(defun traceforge-benchmark-terminal-p ()
  "核對終端機的預設鍵位與延後載入狀態。"
  (and (bound-and-true-p traceforge-terminal-mode)
       (eq (key-binding (kbd "M-<f12>")) 'traceforge-terminal-toggle)
       (not (featurep 'traceforge-terminal-session))
       (not (featurep 'traceforge-terminal-view))
       (not (featurep 'eat))))

(defun traceforge-benchmark-run-p ()
  "核對執行入口已就緒，相關模組仍未載入。"
  (and (bound-and-true-p traceforge-run-mode)
       (eq (key-binding (kbd "M-4")) 'traceforge-run-toggle)
       (eq (key-binding (kbd "S-<f10>")) 'traceforge-run-start)
       (not (featurep 'traceforge-run-console))
       (not (featurep 'traceforge-run-view))
       (not (featurep 'traceforge-run-python))))

(defconst traceforge-benchmark-source (expand-file-name "../lisp/" (file-name-directory load-file-name)))

(defun traceforge-benchmark-git-p ()
  "核對查詢來自快取、面板來自安裝目錄，且未查詢或載入其他提交模組。"
  (and (bound-and-true-p traceforge-git-mode)
       (eq (key-binding (kbd "M-0")) 'traceforge-git-toggle)
       (equal (cdr (assoc "Commit" (traceforge-workbench-tools))) "ActivateCommitToolWindow")
       (not (featurep 'traceforge-run-console))
       (not traceforge-git-query--current)
       (not traceforge-git--buffer)
       traceforge-git-cache-directory
       (equal traceforge-git-cache-directory traceforge-run-cache-directory)
       (not (seq-some #'featurep '(traceforge-git-marks traceforge-git-content
                                   traceforge-git-command traceforge-git-submit)))
       (file-equal-p (expand-file-name "traceforge-git-query.elc" traceforge-git-cache-directory)
                     (symbol-file 'traceforge-git-query-status 'defun))
       (file-equal-p (expand-file-name "traceforge-git.el" traceforge-benchmark-source)
                     (symbol-file 'traceforge-git-toggle 'defun))))

(defun traceforge-benchmark-go-p ()
  "確認文字檔啟動時導覽鍵位和協調器已就緒，Go 套件主檔及語言服務未載入。"
  (and (autoloadp (symbol-function 'go-mode))
       (not (featurep 'go-mode))
       traceforge-lsp-mode traceforge-code-mode traceforge-navigation-mode
       (eq (key-binding (kbd "C-b")) 'traceforge-code-declaration)
       (eq (key-binding (kbd "C-M-<left>")) 'traceforge-navigation-back)
       (eq (key-binding (kbd "C-M-<right>")) 'traceforge-navigation-forward)
       (not (featurep 'eglot))
       (not (featurep 'traceforge-go-workspace))
       (not (featurep 'traceforge-go-lsp))
       (eq (assoc-default "main.go" auto-mode-alist #'string-match-p) 'go-mode)
       (with-current-buffer "*Messages*"
         (save-excursion
           (goto-char (point-min))
           (not (search-forward "install-go-mode.ps1" nil t))))))

(defun traceforge-benchmark-observe ()
  "回報選取視窗的工作區狀態，等外部量測取得行程資料後自行離開。"
  (sit-for 0)
  (redisplay t)
  (with-current-buffer (window-buffer (selected-window))
    (let* ((coding-system-for-write 'utf-8-unix)
           (report (getenv "TF_BENCH"))
           (part (concat report ".part"))
           (end (concat report ".ack"))
           (summary (list :pid (emacs-pid) :gui window-system
                          :preview (traceforge-benchmark-preview-p) :go (traceforge-benchmark-go-p)
                          :terminal (traceforge-benchmark-terminal-p)
                          :run (traceforge-benchmark-run-p) :git (traceforge-benchmark-git-p)
                          :windows (length (window-list nil 'no-minibuffer))
                          :file buffer-file-name :core (traceforge-benchmark-core)
                          :settings (eq (key-binding (kbd "C-M-s")) 'traceforge-settings-open)
                          :issue (bound-and-true-p traceforge-settings--problem)
                          :problems (not (null (traceforge-plugins-diagnostics)))
                          :plugin (and (eq (key-binding (kbd "C-k C-h")) 'tf-benchmark-output)
                                       (assoc "Show Output" (traceforge-plugins-menu))
                                       (assoc "Output" (traceforge-plugins-tools))
                                       (equal (traceforge-plugins-value "probe" "title") "測試"))
                          :profile (traceforge-actions-current)
                          :copies (length (aref (traceforge-actions-snapshot) 1))
                          :style (traceforge-appearance-current)
                          :chord (eq (key-binding (kbd "C-k C-d")) 'traceforge-editing-duplicate))))
      (write-region (json-encode summary) nil part nil 'silent)
      (rename-file part report)
      (while (not (file-exists-p end)) (sit-for 0.01))))
  (kill-emacs))

(add-hook 'window-setup-hook #'traceforge-benchmark-observe 95)
