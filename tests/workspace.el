;;; code-mereology-leaf: lisp/sd-leaf-workspace.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-workspace)
(require 'traceforge-appearance)

(defvar tf-ws-script nil "本例傳回固定資料的本機 PowerShell 腳本。")
(defvar tf-ws-timeout 12 "本機行程逾時秒數。")

(defconst tf-ws-plan
  (make-traceforge-workspace-plan
   :label "測試" :validate #'ignore :script 'tf-ws-script :timeout 'tf-ws-timeout
   :variable "TF_WS_INPUT" :reason #'ignore :tools (lambda (_root data) (append data nil)))
  "共用檢查規格，回報一個固定的結果。")

(defun tf-ws-write (root)
  "為 ROOT 產生只寫回固定 JSON 的腳本，內容不含路徑。"
  (let* ((count (1- (length (split-string root "/" t))))
         (reply (json-serialize (vector "ok" 0 (make-vector count "") "done")))
         (coding-system-for-write 'utf-8-with-signature))
    (with-temp-file tf-ws-script
      (insert "#requires -Version 7.6\n[Console]::Write('" reply "')\n"))))

(defmacro tf-ws (&rest body)
  "在隔離的受信任工作台測試 BODY。"
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-ws-" t)))
          (root (expand-file-name "測試 [A]/" base))
          (user-emacs-directory (expand-file-name "data/" base))
          (tf-ws-script (expand-file-name "檢查.ps1" base))
          (file (expand-file-name "A.txt" root))
          (traceforge-trust-changed-hook nil)
          (create-lockfiles nil) (make-backup-files nil)
          events
          (receive (lambda (value reason) (push (list value reason) events)))
          buf)
     (unwind-protect
         (progn
           (make-directory root)
           (make-directory user-emacs-directory)
           (tf-ws-write root)
           (with-temp-file file (insert "A"))
           (setq buf (find-file-noselect file))
           (traceforge-trust-update (list (cons root 'trusted)))
           (traceforge-workbench-start root buf)
           (traceforge-trust-ui-mode 1)
           (should (traceforge-trust-ui-session))
           (with-current-buffer buf ,@body))
       (traceforge-trust-ui-mode -1)
       (traceforge-workbench-stop)
       (when (buffer-live-p buf) (kill-buffer buf))
       (delete-directory base t))))

(defun tf-ws-wait (ready)
  "等待非同步結果滿足 READY，逾時視為測試失敗。"
  (let ((end (+ (float-time) 15)))
    (while (and (not (funcall ready)) (< (float-time) end))
      (accept-process-output nil 0.05))
    (should (funcall ready))))

(ert-deftest tf-ws-free ()
  "空閒時啟動並只交付一次，完成後不可取消。"
  (tf-ws
    (let ((id (traceforge-workspace-try-check tf-ws-plan receive)))
      (should id)
      (should-not events)
      (tf-ws-wait (lambda () events))
      (should (equal events (list (list (list root "done") nil))))
      (should-not (traceforge-workspace-cancel-request id)))))

(ert-deftest tf-ws-busy ()
  "不得打斷先前的一般要求。"
  (tf-ws
    (traceforge-workspace-check tf-ws-plan receive)
    (let (busy)
      (should-not (traceforge-workspace-try-check tf-ws-plan
                                                 (lambda (value reason) (setq busy (list value reason)))))
      (should (and (not (car busy)) (stringp (cadr busy)) (string-search "忙碌" (cadr busy))))
      (tf-ws-wait (lambda () events))
      (should (equal events (list (list (list root "done") nil)))))))

(ert-deftest tf-ws-invalid-callback ()
  "傳入非函式時，在啟動前拒絕。"
  (should-error (traceforge-workspace-try-check tf-ws-plan nil) :type 'user-error))

(ert-deftest tf-ws-cancel ()
  "可在另一份文件取消原要求，重複取消無效。"
  (tf-ws
    (let ((id (traceforge-workspace-try-check tf-ws-plan receive)))
      (should id)
      (with-temp-buffer (should (eq t (traceforge-workspace-cancel-request id))))
      (should-not (traceforge-workspace-cancel-request id))
      (should-not events)
      (should (traceforge-workspace-try-check tf-ws-plan receive))
      (tf-ws-wait (lambda () events))
      (should (equal events (list (list (list root "done") nil)))))))

(ert-deftest tf-ws-replaced ()
  "一般要求仍可取代先前識別物件，之後不能用舊識別物件取消新要求。"
  (tf-ws
    (let ((old (traceforge-workspace-try-check tf-ws-plan receive)) latest)
      (should old)
      (should-not (traceforge-workspace-check tf-ws-plan (lambda (data _) (setq latest data))))
      (should-not (traceforge-workspace-cancel-request old))
      (tf-ws-wait (lambda () latest))
      (should (equal latest (list root "done")))
      (should-not events))))

(ert-deftest tf-ws-foreign ()
  "空值和非本次核發的物件不能取消目前的檢查。"
  (tf-ws
    (let ((id (traceforge-workspace-try-check tf-ws-plan receive)))
      (should id)
      (should-not (traceforge-workspace-cancel-request nil))
      (should-not (traceforge-workspace-cancel-request 'wrong))
      (should-not (traceforge-workspace-cancel-request (make-traceforge-check :buffer buf)))
      (tf-ws-wait (lambda () events))
      (should (equal events (list (list (list root "done") nil)))))))

(ert-deftest tf-ws-unconditional ()
  "無參數取消仍可停止目前的檢查。"
  (tf-ws
    (let ((id (traceforge-workspace-try-check tf-ws-plan receive)))
      (should id)
      (traceforge-workspace-cancel)
      (should-not (traceforge-workspace-cancel-request id))
      (should-not events))))

(ert-deftest tf-ws-dead ()
  "已關閉文件的識別物件不再有效。"
  (tf-ws
    (let ((id (traceforge-workspace-try-check tf-ws-plan receive)))
      (should id)
      (kill-buffer buf)
      (should-not (traceforge-workspace-cancel-request id))
      (should-not events))))

(ert-deftest tf-ws-start-failure ()
  "啟動失敗時立即回報，即使回呼再次提出要求也不回傳新要求的識別物件。"
  (tf-ws
    (let ((path tf-ws-script) (tf-ws-script nil) again reason)
      (should-not
       (traceforge-workspace-try-check
        tf-ws-plan
        (lambda (_ why)
          (setq reason why tf-ws-script path again (traceforge-workspace-try-check tf-ws-plan receive)))))
      (should (and (stringp reason) (string-search "腳本" reason)))
      (should again)
      (tf-ws-wait (lambda () events))
      (should (equal events (list (list (list root "done") nil)))))))

(defun tf-ws-run ()
  "在 Windows 原生 GUI 執行工作區檢查測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 150 42)
  (let ((stats (ert-run-tests-batch "^tf-ws-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-ws-run 95)
