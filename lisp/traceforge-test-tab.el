;;; traceforge-test-tab.el --- 管理測試執行分頁 -*- lexical-binding: t; -*-

(require 'traceforge-run-console)
(require 'traceforge-test-go-events)
(require 'traceforge-tests)

(require 'cl-lib)

(cl-defstruct (traceforge-tt (:constructor traceforge-tt-create))
  "一個測試分頁的緩衝區、程序請求及顯示狀態。"
  owner left right events request notify cleanup
  timer delay
  phase) ; ready、running、done 或已釋放的 nil。

(defvar-local traceforge-test-tab--tab nil "目前緩衝區所屬的測試分頁。")

(defun traceforge-test-tab--get (owner)
  "取得 OWNER 的分頁，忽略已釋放的緩衝區。"
  (when-let* (((buffer-live-p owner))
              (tab (buffer-local-value 'traceforge-test-tab--tab owner))
              ((eq owner (traceforge-tt-owner tab)))
              ((traceforge-tt-phase tab)))
    tab))

(defun traceforge-test-tab-panes (owner)
  "取得 OWNER 的左右窗格，失效時回傳 nil。"
  (when-let* ((tab (traceforge-test-tab--get owner)))
    (cons (traceforge-tt-left tab) (traceforge-tt-right tab))))

(defun traceforge-test-tab--safe (fn)
  "執行 FN，提示錯誤或中斷原因，讓後續釋放得以繼續。"
  (condition-case err (funcall fn)
    ((error quit) (message "測試分頁：%s" (error-message-string err)))))

(defun traceforge-test-tab--clean (tab)
  "最多清理一次 TAB 的執行產物。"
  (when-let* ((cleanup (traceforge-tt-cleanup tab)))
    (setf (traceforge-tt-cleanup tab) nil)
    (traceforge-test-tab--safe cleanup)))

(defun traceforge-test-tab--send (tab event)
  "從 TAB 的程序緩衝區送出 EVENT。"
  (when-let* ((owner (traceforge-tt-owner tab))
              ((buffer-live-p owner))
              (notify (traceforge-tt-notify tab)))
    (with-current-buffer owner
      (if (memq event '(ended released))
          (traceforge-test-tab--safe (lambda () (funcall notify event)))
        (funcall notify event)))))

(defun traceforge-test-tab--drop (buffer keep)
  "移除 BUFFER 的分頁關聯，保留正由外部處理的 KEEP。"
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq traceforge-test-tab--tab nil)
      (remove-hook 'kill-buffer-hook #'traceforge-test-tab--release t)
      (remove-hook 'change-major-mode-hook #'traceforge-test-tab--release t))
    (unless (eq buffer keep) (kill-buffer buffer))))

(defun traceforge-test-tab--cancel (tab)
  "撤銷 TAB 尚未執行的更新。"
  (when-let* ((timer (traceforge-tt-timer tab)))
    (setf (traceforge-tt-timer tab) nil)
    (cancel-timer timer)))

(defun traceforge-test-tab--dispose (tab keep)
  "釋放 TAB，保留觸發清理的 KEEP。"
  (let ((running (eq (traceforge-tt-phase tab) 'running)))
    (setf (traceforge-tt-phase tab) nil)
    (traceforge-test-tab--cancel tab)
    (when running
      (with-current-buffer (traceforge-tt-owner tab) (traceforge-run-console-stop))))
  (traceforge-test-tab--clean tab)
  (traceforge-test-tab--drop (traceforge-tt-left tab) keep)
  (traceforge-test-tab--drop (traceforge-tt-right tab) keep)
  (traceforge-test-tab--send tab 'released)
  (setf (traceforge-tt-notify tab) nil)
  (traceforge-test-tab--drop (traceforge-tt-owner tab) keep))

(defun traceforge-test-tab--release ()
  "關閉或切換任一緩衝區的主模式時，先離開分頁。"
  (when (and traceforge-test-tab--tab (traceforge-tt-phase traceforge-test-tab--tab))
    (traceforge-test-tab--dispose traceforge-test-tab--tab (current-buffer))))

(defun traceforge-test-tab--delay (start)
  "以 START 起算的耗時四倍安排下次更新，至少等 100 毫秒。"
  (max 0.1 (* 4 (float-time (time-subtract (current-time) start)))))

(defun traceforge-test-tab--refresh (tab)
  "更新 TAB。失敗後只在結束時再嘗試一次。"
  (when (and (eq (traceforge-tt-phase tab) 'running) (traceforge-tt-timer tab))
    (setf (traceforge-tt-timer tab) nil (traceforge-tt-delay tab) nil)
    (traceforge-test-tab--safe
     (lambda ()
       (let ((start (current-time)))
         (traceforge-tests-refresh (traceforge-tt-left tab))
         (setf (traceforge-tt-delay tab) (traceforge-test-tab--delay start)))))))

(defun traceforge-test-tab--receive (tab text)
  "按順序交付 TAB 的 TEXT，事件變動時合併待更新的畫面。"
  (when (and (eq (traceforge-tt-phase tab) 'running)
             (traceforge-test-go-events-feed (traceforge-tt-events tab) text)
             (traceforge-tt-delay tab) (not (traceforge-tt-timer tab)))
    (setf (traceforge-tt-timer tab)
          (run-at-time (traceforge-tt-delay tab) nil #'traceforge-test-tab--refresh tab))))

(defun traceforge-test-tab--attach (tab name)
  "為 TAB 接上名為 NAME 的結果樹，再安裝生命週期掛鉤。"
  (setf (traceforge-tt-left tab) (generate-new-buffer " *Tests*")
        (traceforge-tt-right tab) (generate-new-buffer " *Test Output*"))
  (let ((start (current-time)))
    (traceforge-tests-attach
     (traceforge-tt-left tab) (traceforge-tt-right tab)
     (list :name name :events (traceforge-tt-events tab)
           :notify (lambda (event)
                     (when (traceforge-tt-phase tab) (traceforge-test-tab--send tab event)))))
    (setf (traceforge-tt-delay tab) (traceforge-test-tab--delay start)))
  (dolist (buffer (list (traceforge-tt-owner tab) (traceforge-tt-left tab) (traceforge-tt-right tab)))
    (with-current-buffer buffer
      (setq traceforge-test-tab--tab tab)
      (add-hook 'kill-buffer-hook #'traceforge-test-tab--release -50 t)
      (add-hook 'change-major-mode-hook #'traceforge-test-tab--release -50 t))))

(defun traceforge-test-tab-prepare (config source notify)
  "接手 CONFIG 的清理，依 SOURCE 準備測試並以 NOTIFY 傳遞操作，回傳程序緩衝區。"
  (let ((tab (traceforge-tt-create :cleanup (plist-get config :cleanup))))
    (unwind-protect
        (progn
          (unless (and (functionp notify) (not (plist-member config :before))
                       (not (plist-member config :consume)))
            (user-error "測試執行需要單一階段和通知函式，由分頁接收輸出"))
          (setf (traceforge-tt-owner tab) (generate-new-buffer " *Test Process*")
                (traceforge-tt-events tab) (traceforge-test-go-events-create)
                (traceforge-tt-request tab)
                (traceforge-run-console-prepare
                 (plist-put (copy-sequence config) :consume
                            (lambda (text) (traceforge-test-tab--receive tab text))) source))
          (traceforge-test-tab--attach tab (plist-get config :name))
          (setf (traceforge-tt-notify tab) notify (traceforge-tt-phase tab) 'ready)
          (traceforge-tt-owner tab))
      (unless (traceforge-tt-phase tab) (traceforge-test-tab--dispose tab nil)))))

(defun traceforge-test-tab--finish (tab reason)
  "依 REASON 結算 TAB，最後一次更新後才清理並通知。"
  (when (eq (traceforge-tt-phase tab) 'running)
    (setf (traceforge-tt-phase tab) 'done)
    (traceforge-test-tab--cancel tab)
    (when (eq reason 'stopped)
      (with-current-buffer (traceforge-tt-owner tab) (traceforge-run-console-stop)))
    (unwind-protect
        (progn
          (traceforge-test-go-events-finish (traceforge-tt-events tab) reason)
          (traceforge-test-tab--safe (lambda () (traceforge-tests-refresh (traceforge-tt-left tab)))))
      (traceforge-test-tab--clean tab))
    (unless (eq reason 'stopped) (traceforge-test-tab--send tab 'ended))))

(defun traceforge-test-tab-start (owner)
  "啟動 OWNER 已準備的測試，失敗時釋放整個分頁。"
  (let ((tab (traceforge-test-tab--get owner)))
    (unless (and tab (eq (traceforge-tt-phase tab) 'ready))
      (user-error "測試分頁已啟動或已關閉"))
    (with-current-buffer owner
      (setf (traceforge-tt-phase tab) 'running)
      (condition-case err
          (traceforge-run-console-start
           (traceforge-tt-request tab)
           (lambda (code reason) (traceforge-test-tab--finish tab (or reason code))))
        ((error quit)
         ;; 啟動失敗時主控台已經解除程序。
         (when (eq (traceforge-tt-phase tab) 'running)
           (setf (traceforge-tt-phase tab) 'ready)
           (traceforge-test-tab--dispose tab nil))
         (signal (car err) (cdr err)))))))

(defun traceforge-test-tab-stop (owner)
  "停止 OWNER 的測試並保留結果。"
  (when-let* ((tab (traceforge-test-tab--get owner)))
    (traceforge-test-tab--finish tab 'stopped)))

(provide 'traceforge-test-tab)
;;; traceforge-test-tab.el ends here
