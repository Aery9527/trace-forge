;;; traceforge-terminal.el --- 終端機工具窗 -*- lexical-binding: t; -*-

(require 'traceforge-trust-ui)
(require 'traceforge-workbench)
(require 'traceforge-actions)
(require 'traceforge-trust)

(defvar traceforge-terminal-directory nil "工作台提供的終端模組目錄。")

(declare-function traceforge-terminal-view-open "traceforge-terminal-view" (root source notify))
(declare-function traceforge-terminal-view-refresh "traceforge-terminal-view" ())
(declare-function traceforge-terminal-view-stop "traceforge-terminal-view" ())
(defvar traceforge-terminal-mode)

(defconst traceforge-terminal--id "ActivateTerminalToolWindow" "終端機工具窗動作。")
(defvar traceforge-terminal--registered nil "本模式是否已登記動作。")
(defvar traceforge-terminal--buffer nil "背景或顯示中的終端。")
(defvar traceforge-terminal--token nil "本次開啟所屬的信任期間。")

(defun traceforge-terminal--close ()
  "停止目前終端，收合自己的窗格並釋放緩衝區。"
  (let ((buffer traceforge-terminal--buffer))
    (setq traceforge-terminal--buffer nil traceforge-terminal--token nil)
    (when (buffer-live-p buffer)
      (with-current-buffer buffer (traceforge-terminal-view-stop))
      (unwind-protect
          (traceforge-workbench-hide-bottom traceforge-terminal--id)
        (kill-buffer buffer)))))

(defun traceforge-terminal--notify (event reason)
  "只接受目前終端的 EVENT，連線錯誤時顯示 REASON。"
  (when (eq (current-buffer) traceforge-terminal--buffer)
    (pcase event
      ('hide (traceforge-workbench-hide-bottom traceforge-terminal--id))
      ('close
       (traceforge-terminal--close)
       (when reason (message "%s" reason))))))

(defun traceforge-terminal--recheck ()
  "信任期間結束時，同步撤回正在開啟或已隱藏的終端。"
  (unless (eq traceforge-terminal--token (traceforge-trust-ui-session))
    (traceforge-terminal--close)))

(defun traceforge-terminal--authorize (root token)
  "確認 ROOT 仍在本次信任期間 TOKEN 內，失敗時關閉既有終端。"
  (let (valid)
    (unwind-protect
        (setq valid (and traceforge-terminal-mode root token
                         (eq token (traceforge-trust-ui-session))
                         (equal root (traceforge-workbench-root))
                         (eq 'trusted (car (traceforge-trust-choice root)))))
      (unless valid (traceforge-terminal--close)))
    (unless valid (user-error "請先信任目前專案再開啟終端機"))))

(defun traceforge-terminal--load (feature entry)
  "只從工作台指定的目錄載入 FEATURE 並核對 ENTRY 的來源。"
  (let* ((native-comp-jit-compilation nil)
         (file (expand-file-name (concat (symbol-name feature) ".el") traceforge-terminal-directory)))
    (unless (file-regular-p file) (user-error "找不到終端來源 %s" file))
    (require feature file)
    (unless (file-equal-p file (symbol-file entry 'defun))
      (user-error "終端模組來源不符 %s" file))))

(defun traceforge-terminal--open (root token)
  "在 ROOT 的信任期間 TOKEN 建立一個專用終端。"
  (unless (and (stringp traceforge-terminal-directory) (file-name-absolute-p traceforge-terminal-directory))
    (user-error "未指定終端模組來源目錄"))
  (traceforge-terminal--load 'traceforge-terminal-session 'traceforge-terminal-session-start)
  (traceforge-terminal--load 'traceforge-terminal-view 'traceforge-terminal-view-open)
  (let ((buffer (generate-new-buffer " *Terminal: Local*")) ready)
    (setq traceforge-terminal--buffer buffer traceforge-terminal--token token)
    (unwind-protect
        (progn
          (traceforge-workbench-show-bottom traceforge-terminal--id buffer)
          (traceforge-terminal--authorize root token)
          (with-current-buffer buffer
            (traceforge-terminal-view-open root traceforge-terminal-directory #'traceforge-terminal--notify))
          ;; 切換主模式會移除工作台的緩衝區刪除監聽。
          (traceforge-workbench-show-bottom traceforge-terminal--id buffer)
          (traceforge-terminal--authorize root token)
          (setq ready t))
      (unless ready (traceforge-terminal--close)))))

(defun traceforge-terminal-toggle ()
  "依目前焦點顯示或收合受信任專案的終端。"
  (interactive)
  (let ((root (traceforge-workbench-root)) (token (traceforge-trust-ui-session)))
    (traceforge-terminal--recheck)
    (traceforge-terminal--authorize root token)
    (if (not (buffer-live-p traceforge-terminal--buffer))
        (traceforge-terminal--open root token)
      (when (traceforge-workbench-toggle-bottom traceforge-terminal--id traceforge-terminal--buffer)
        (with-current-buffer traceforge-terminal--buffer (traceforge-terminal-view-refresh))))))

(defun traceforge-terminal--refresh ()
  "鍵位變更時同步現有終端。"
  (when (buffer-live-p traceforge-terminal--buffer)
    (with-current-buffer traceforge-terminal--buffer (traceforge-terminal-view-refresh))))

(defun traceforge-terminal--stop ()
  "跟隨工作台停用終端機模式。"
  (traceforge-terminal-mode -1))

(defun traceforge-terminal--disable ()
  "撤回本模式的監聽、終端及入口。"
  (remove-hook 'traceforge-actions-keymap-hook #'traceforge-terminal--refresh)
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-terminal--stop)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-terminal--recheck)
  (remove-hook 'kill-emacs-hook #'traceforge-terminal--close)
  (traceforge-terminal--close)
  (when traceforge-terminal--registered
    (traceforge-workbench-unregister-bottom traceforge-terminal--id)
    (traceforge-actions-unregister traceforge-terminal--id)
    (setq traceforge-terminal--registered nil)))

(defun traceforge-terminal--enable ()
  "登記動作、側欄圖示和監聽，失敗時撤回本次登記。"
  (let (ready)
    (unwind-protect
        (progn
          (traceforge-actions-register traceforge-terminal--id #'traceforge-terminal-toggle '(:keys ("M-<f12>")))
          (setq traceforge-terminal--registered t)
          (traceforge-workbench-register-bottom traceforge-terminal--id "Terminal" "\ue756")
          (add-hook 'traceforge-actions-keymap-hook #'traceforge-terminal--refresh)
          (add-hook 'traceforge-workbench-stop-hook #'traceforge-terminal--stop)
          (add-hook 'traceforge-trust-ui-session-hook #'traceforge-terminal--recheck)
          (add-hook 'kill-emacs-hook #'traceforge-terminal--close)
          (setq ready t))
      (unless ready
        (setq traceforge-terminal-mode nil)
        (traceforge-terminal--disable)))))

(define-minor-mode traceforge-terminal-mode
  "在工作台提供終端機工具窗。"
  :global t :group 'frames
  (if traceforge-terminal-mode
      (unless traceforge-terminal--registered (traceforge-terminal--enable))
    (traceforge-terminal--disable)))

(provide 'traceforge-terminal)
;;; traceforge-terminal.el ends here
