;;; code-mereology-leaf: lisp/sd-leaf-go.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'package)
(require 'imenu)
(require 'traceforge-editing)
(require 'traceforge-go)

(defconst tf-go-sample
  "package main\n\ntype Box struct{}\nfunc main() {\nprintln(\"text\")\n}\n"
  "含型別、函式及字串的 Go 範例。")

(defvar tf-go-start-state nil "第一次開檔前後的狀態與外部呼叫。")

(defmacro tf-go-file (name text &rest body)
  "以內容 TEXT 建立 NAME，開啟後執行 BODY。"
  (declare (indent 2))
  `(let* ((root (make-temp-file "tf-go 編輯 " t))
          (path (expand-file-name ,name root))
          (make-backup-files nil) (create-lockfiles nil)
          (coding-system-for-write 'utf-8-unix))
     (unwind-protect
         (progn
           (with-temp-file path (insert ,text))
           (switch-to-buffer (find-file-noselect path))
           (goto-char (point-min))
           ,@body)
       (when-let* ((buffer (get-file-buffer path)))
         (with-current-buffer buffer (set-buffer-modified-p nil))
         (kill-buffer buffer))
       (delete-directory root t))))

(defun tf-go-observe ()
  "攔截第一次開檔、編輯與儲存期間的外部呼叫。"
  (let* ((vc-handled-backends nil)
         (native-comp-enable-subr-trampolines nil)
         (calls nil)
         (reject (lambda (&rest args)
                   (push (car args) calls)
                   (error "意外的外部呼叫")))
         (deferred (not (featurep 'go-mode)))
         mode saved problem)
    (unless deferred (error "開檔前已載入 go-mode"))
    (condition-case failure
        (cl-letf (((symbol-function 'make-process) reject)
                  ((symbol-function 'call-process) reject)
                  ((symbol-function 'call-process-region) reject)
                  ((symbol-function 'make-network-process) reject))
          (tf-go-file "首次.go" tf-go-sample
            (setq mode major-mode)
            (search-forward "{\n")
            (let ((last-command-event ?x)) (self-insert-command 1))
            (indent-according-to-mode)
            (save-buffer)
            (setq saved (with-temp-buffer
                          (insert-file-contents path)
                          (search-forward "xprintln" nil t)))))
      (error (setq problem (error-message-string failure))))
    (list :deferred deferred :mode mode :saved saved :calls calls :error problem)))

(ert-deftest tf-go-no-tools ()
  "首次開檔、編輯和儲存沒有外部呼叫。"
  (should (eq window-system 'w32))
  (should-not (plist-get tf-go-start-state :error))
  (should-not (plist-get tf-go-start-state :calls))
  (should (plist-get tf-go-start-state :saved))
  (should (eq (plist-get tf-go-start-state :mode) 'go-mode)))

(ert-deftest tf-go-defer ()
  "開啟 Go 程式前不載入主檔。"
  (should (plist-get tf-go-start-state :deferred)))

(ert-deftest tf-go-fonts ()
  "實際模式替關鍵字與字串標色。"
  (tf-go-file "main.go" tf-go-sample
    (should (eq major-mode 'go-mode))
    (font-lock-ensure)
    (should (eq (get-text-property (point-min) 'face) 'font-lock-keyword-face))
    (search-forward "text")
    (should (eq (get-text-property (1- (point)) 'face) 'font-lock-string-face))))

(ert-deftest tf-go-indent ()
  "函式左大括號後的新行使用 Tab。"
  (tf-go-file "main.go" "package main\nfunc main() {"
    (should (eq major-mode 'go-mode))
    (goto-char (point-max))
    (newline-and-indent)
    (should (equal (buffer-substring-no-properties (line-beginning-position) (point)) "\t"))))

(ert-deftest tf-go-comments ()
  "用實際鍵位來回切換目前行的註解。"
  (tf-go-file "main.go" tf-go-sample
    (should (eq major-mode 'go-mode))
    (should (eq (key-binding (kbd "C-/")) #'traceforge-editing-comment))
    (execute-kbd-macro (kbd "C-/"))
    (should (string-prefix-p "// package main\n" (buffer-string)))
    (goto-char (point-min))
    (execute-kbd-macro (kbd "C-/"))
    (should (equal (buffer-string) tf-go-sample))))

(ert-deftest tf-go-fill ()
  "編譯套件後仍能重排行註解。"
  (tf-go-file "main.go" "// This is a test long sentence to fill into two lines.\n"
    (should (eq major-mode 'go-mode))
    (let ((fill-column 24)) (fill-paragraph))
    (should (string-match-p "\n// sentence" (buffer-string)))))

(ert-deftest tf-go-keys ()
  "套件不搶鍵位或加入含上傳命令的 Go 選單。"
  (tf-go-file "main.go" tf-go-sample
    (should (eq major-mode 'go-mode))
    (should (eq (keymap-parent go-mode-map) prog-mode-map))
    (should (eq (key-binding (kbd "C-d")) #'traceforge-editing-duplicate))
    (should (eq (key-binding (kbd "C-s")) #'traceforge-editing-save-all))
    (dolist (key '("C-c C-j" "C-c C-a" "C-c C-d" "C-c C-f" "C-x 4 C-c C-j"))
      ;; 前綴未定義時查詢結果是已讀的事件數。
      (let ((binding (keymap-lookup go-mode-map key nil t)))
        (should (or (null binding) (integerp binding)))))
    (should (keymapp (lookup-key (current-local-map) [menu-bar index])))
    (should-not (lookup-key (current-local-map) [menu-bar Go]))))

(ert-deftest tf-go-imenu ()
  "文件選單含範例的函式與型別。"
  (tf-go-file "main.go" tf-go-sample
    (should (eq major-mode 'go-mode))
    (let ((index (funcall imenu-create-index-function)))
      (should (assoc "Box" (cdr (assoc "type" index))))
      (should (assoc "main()" (cdr (assoc "func" index)))))))

(ert-deftest tf-go-module ()
  "模組定義使用套件提供的專用模式。"
  (tf-go-file "go.mod" "module example.org/demo\n"
    (should (eq major-mode 'go-dot-mod-mode))))

(ert-deftest tf-go-work ()
  "工作區定義維持純文字。"
  (tf-go-file "go.work" "go 1.23\n"
    (should (eq major-mode 'fundamental-mode))))

(defun tf-go-run ()
  "在 Windows 原生視窗以已安裝的真實套件執行測試。"
  (prefer-coding-system 'utf-8)
  (setq package-user-dir (expand-file-name "TraceForge/packages" (getenv "LOCALAPPDATA"))
        vc-handled-backends nil)
  (traceforge-actions-mode 1)
  (traceforge-editing-mode 1)
  (let ((coding-system-for-write 'utf-8-unix) success)
    (condition-case failure
        (progn
          (traceforge-go-register)
          (setq tf-go-start-state (tf-go-observe))
          (let ((stats (ert-run-tests-batch "^tf-go-")))
            (setq success (and (zerop (ert-stats-completed-unexpected stats))
                               (zerop (ert-stats-skipped stats))
                               (> (ert-stats-total stats) 0)))))
      (error (message "Go 驗收失敗。%s" (error-message-string failure))))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if success 0 1))))

(add-hook 'window-setup-hook #'tf-go-run 95)
