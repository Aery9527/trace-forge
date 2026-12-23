;;; traceforge-go.el --- Go 編輯模式 -*- lexical-binding: t; -*-

;; ffap 載入時會呼叫編譯器查詢標頭路徑，已經設定的值仍保留。
(defvar ffap-c-path nil)
(defvar ffap-c++-path nil)

(require 'package)
(eval-when-compile (require 'use-package))

(defvar go-mode-map)
(defvar native-comp-jit-compilation-deny-list nil)

(use-package go-mode
  :ensure nil :no-require t :defer t
  :config (setq go-mode-map (make-sparse-keymap)))

(defvar traceforge-go--problem nil
  "尚未對使用者顯示的套件啟用錯誤。")

(defun traceforge-go--plain ()
  "保留 Go 原文，第一次開檔時提示安裝或修復方式。"
  (fundamental-mode)
  (when traceforge-go--problem
    (message "Go 編輯套件無法使用。%s。請執行 scripts/install-go-mode.ps1 後重啟工作台。"
             traceforge-go--problem)
    (setq traceforge-go--problem nil)))

(defun traceforge-go--activate (directory)
  "只啟用 DIRECTORY 內的指定套件，確認開檔規則已經就緒。"
  (let ((package-alist nil))
    (unless (package-load-descriptor directory)
      (error "找不到 go-mode 1.6.0 的套件描述檔"))
    (unless (and (package-activate 'go-mode)
                 (fboundp 'go-mode) (fboundp 'go-dot-mod-mode)
                 (eq (assoc-default "main.go" auto-mode-alist #'string-match-p) 'go-mode)
                 (eq (assoc-default "go.mod" auto-mode-alist #'string-match-p) 'go-dot-mod-mode))
      (error "無法登記 Go 自動載入規則"))))

(defun traceforge-go-register ()
  "在工作階段註冊 Go 與模組定義的開檔規則。"
  (let ((directory (expand-file-name "go-mode-1.6.0" package-user-dir)))
    (add-to-list 'native-comp-jit-compilation-deny-list
                 (regexp-quote (file-name-as-directory directory)))
    (condition-case failure
        (traceforge-go--activate directory)
      (error
       (setq traceforge-go--problem (error-message-string failure))
       (add-to-list 'auto-mode-alist '("\\.go\\'" . traceforge-go--plain))
       (add-to-list 'auto-mode-alist '("/go\\.mod\\'" . fundamental-mode))))))

(provide 'traceforge-go)
;;; traceforge-go.el ends here
