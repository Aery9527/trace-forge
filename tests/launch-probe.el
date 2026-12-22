;;; code-mereology-leaf: scripts/sd-leaf-launch.md -*- lexical-binding: t; -*-
(require 'json)
(run-at-time 30 nil #'kill-emacs)

(defun traceforge-test-observe ()
  "從實際 GUI 的選取視窗取得可驗收狀態，結束這個測試工作階段。"
  (unwind-protect
      (with-current-buffer (window-buffer (selected-window))
        (let* ((coding-system-for-write 'utf-8-unix)
               (report (getenv "TF_PROBE"))
               (summary
                (json-encode
                 (list :pid (emacs-pid) :gui window-system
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
                                      (cadar auto-save-file-name-transforms))))))
          (write-region summary nil (concat report ".part") nil 'silent)
          (rename-file (concat report ".part") report)))
    (kill-emacs)))

(defun traceforge-test-await-launcher ()
  "等啟動器先返回，避免自動關閉視窗掩蓋阻塞問題。"
  (when (file-exists-p (concat (getenv "TF_PROBE") ".go"))
    (traceforge-test-observe)))

(add-hook 'window-setup-hook
          (lambda () (run-at-time 0.25 0.1 #'traceforge-test-await-launcher)) 95)
