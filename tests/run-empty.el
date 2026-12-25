;;; code-mereology-leaf: lisp/sd-leaf-run-view.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-actions)
(require 'traceforge-appearance)
(require 'traceforge-run-view)

(defconst tf-re-profile "IntelliJ (Windows)")
(defconst tf-re-run "Run")
(defconst tf-re-current "RunClass")
(defconst tf-re-close "CloseContent")
(defconst tf-re-key "Ctrl+Shift+F10")
(defconst tf-re-label "Run current file")
(defvar tf-re-events nil "操作事件。")

(defun tf-re-notify (event)
  "記下 EVENT。"
  (push event tf-re-events))

(defmacro tf-re-with (&rest body)
  "在隔離的工具緩衝區開啟提示並執行 BODY。"
  (declare (indent 0))
  `(let ((traceforge-actions--registry nil) (traceforge-actions--copies nil)
         (traceforge-actions--profile tf-re-profile) tf-re-events
         (buffer (generate-new-buffer " *執行提示*")))
     (cl-letf (((symbol-function 'traceforge-workbench-close)
                (lambda () (interactive) (ert-fail "誤關中央檔案"))))
       (unwind-protect
           (progn
             (traceforge-actions-mode 1)
             (traceforge-actions-register tf-re-close #'traceforge-workbench-close '(:keys ("C-<f4>")))
             (traceforge-actions-register tf-re-run #'ignore '(:keys ("S-<f10>")))
             (traceforge-actions-register tf-re-current #'ignore '(:context editor :keys ("C-S-<f10>")))
             (switch-to-buffer buffer)
             (traceforge-run-view-empty #'tf-re-notify)
             ,@body)
         (when (buffer-live-p buffer) (kill-buffer buffer))
         (traceforge-actions-mode -1)))))

(defun tf-re-hide ()
  "確認標題列只提供收合並回傳點擊命令。"
  (redisplay t)
  (let* ((title (format-mode-line header-line-format 'header-line (selected-window)))
         (index (string-search "−" title)))
    (should (string-search tf-re-run title))
    (should-not (string-match-p "[×■↻]" title))
    (should index)
    (lookup-key (get-text-property index 'local-map title) [header-line mouse-1])))

(ert-deftest tf-re-cold ()
  (let ((before (process-list)))
    (tf-re-with
      (should buffer-read-only)
      (should-not (featurep 'traceforge-run-console))
      (should-not (featurep 'traceforge-run-python))
      (should-not (cl-set-difference (process-list) before)))))

(ert-deftest tf-re-no-console ()
  (with-temp-buffer
    (should-error (traceforge-run-view-attach "abc" #'ignore) :type 'user-error)
    (should-not (featurep 'traceforge-run-console))))

(ert-deftest tf-re-invalid ()
  (with-temp-buffer
    (should-error (traceforge-run-view-empty nil) :type 'user-error)
    (setq buffer-file-name "X")
    (should-error (traceforge-run-view-empty #'ignore) :type 'user-error)
    (setq buffer-file-name nil)
    (insert "原始內容")
    (should-error (traceforge-run-view-empty #'ignore) :type 'user-error)
    (should (equal (buffer-string) "原始內容")))
  (tf-re-with
    (let ((before (buffer-string)))
      (should-error (traceforge-run-view-empty #'ignore) :type 'user-error)
      (should (equal before (buffer-string))))))

(ert-deftest tf-re-keys ()
  (tf-re-with
    (should (string-search tf-re-label (buffer-string)))
    (should (string-search tf-re-key (buffer-string)))
    (should (string-search "last" (buffer-string)))
    (traceforge-actions-copy "複製")
    (traceforge-actions-bind tf-re-current '("M-<f8>"))
    (should-not (string-search tf-re-key (buffer-string)))
    (should (string-search "Alt+F8" (buffer-string)))
    (traceforge-actions-bind tf-re-run nil)
    (should-not (string-search "Shift+F10" (buffer-string)))
    (should (string-search "last" (buffer-string)))
    (traceforge-actions-select tf-re-profile)
    (should (string-search tf-re-key (buffer-string)))
    (should (= 2 (how-many "Shift\\+F10" (point-min) (point-max))))))

(ert-deftest tf-re-unregistered ()
  (with-temp-buffer
    (let ((traceforge-actions--registry nil))
      (traceforge-run-view-empty #'ignore)
      (should buffer-read-only)
      (should-not (string-search tf-re-label (buffer-string)))
      (should-not (string-search "last" (buffer-string))))))

(ert-deftest tf-re-events ()
  (tf-re-with
    (execute-kbd-macro [escape C-f4])
    (call-interactively (tf-re-hide))
    (traceforge-actions-copy "複製")
    (traceforge-actions-bind tf-re-close '("C-<f9>"))
    (execute-kbd-macro [C-f4 C-f9])
    (should (equal tf-re-events '(hide hide hide focus)))))

(defun tf-re-position ()
  "檢查提示文字可見，回傳第一行文字的座標。"
  (redisplay t)
  (save-excursion
    (goto-char (point-min))
    (search-forward tf-re-label)
    (let ((pos (pos-visible-in-window-p (- (point) (length tf-re-label)) nil t)))
      (should pos)
      (search-forward tf-re-key)
      (should (pos-visible-in-window-p (1- (point)) nil t))
      (should (commandp (tf-re-hide)))
      pos)))

(ert-deftest tf-re-size ()
  (tf-re-with
    (unwind-protect
        (let ((wide (tf-re-position)))
          (set-frame-size nil 48 16)
          (dotimes (_ 3) (accept-process-output nil 0.04) (redisplay t))
          (dolist (theme '("Islands Light" "Islands Dark"))
            (traceforge-appearance-apply (list :theme theme))
            (let ((small (tf-re-position)))
              (should (< (car small) (car wide)))
              (should (< (cadr small) (cadr wide))))))
      (set-frame-size nil 100 25))))

(ert-deftest tf-re-other ()
  (tf-re-with
    (let ((run (selected-window)) (editor (generate-new-buffer " *編輯中*"))
          (wide (tf-re-position)) observed)
      (unwind-protect
          (progn
            (add-hook 'window-size-change-functions
                      (lambda (win)
                        (push (list (current-buffer) (window-buffer win) (window-buffer (selected-window))) observed))
                      nil t)
            (select-window (split-window-right))
            (switch-to-buffer editor)
            (insert "尚未儲存的內容")
            (setq buffer-read-only t)
            (redisplay t)
            (setq observed nil)
            (window-resize run -5 t)
            (dotimes (_ 3) (accept-process-output nil 0.04) (redisplay t))
            (should (eq editor (current-buffer)))
            (should observed)
            (dolist (entry observed)
              (should (eq (car entry) (window-buffer run)))
              (should (eq (cadr entry) (window-buffer run)))
              (should (eq (caddr entry) editor)))
            (should (equal (buffer-string) "尚未儲存的內容"))
            (should (buffer-modified-p))
            (select-window run)
            (should (< (car (tf-re-position)) (car wide))))
        (delete-other-windows run)
        (kill-buffer editor)))))

(ert-deftest tf-re-release ()
  (let ((before (copy-sequence traceforge-actions-keymap-hook)))
    (dolist (change '(nil t))
      (tf-re-with
        (let ((stale (tf-re-hide)))
          (if change (fundamental-mode) (kill-buffer (current-buffer)))
          (should (equal before traceforge-actions-keymap-hook))
          (call-interactively stale)
          (should-not tf-re-events))))))

(defun tf-re-run ()
  "在隔離主視窗驗證 Run 操作提示。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil
        gc-cons-threshold (* 32 1024 1024))
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 100 25)
  (redisplay t)
  (let ((stats (ert-run-tests-batch "^tf-re-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-re-run 95)
