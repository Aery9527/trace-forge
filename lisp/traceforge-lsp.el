;;; traceforge-lsp.el --- 語言服務自動啟動 -*- lexical-binding: t; -*-
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(defvar traceforge-lsp-auto-start t "在信任的工作台按需連線。請在啟用模式前設定。")
(defvar traceforge-lsp-directory nil "安裝端指定的語言模組原始碼目錄。")
(defvar traceforge-lsp--loaded nil "兩個 Go 模組是否已從指定位置載入。")
(defvar traceforge-lsp--timer nil "下一次處理分頁的計時器。")
(defvar traceforge-lsp-mode)
(defvar traceforge-lsp-state-hook nil "通知工作台重新核對分頁的服務狀態。")

(defun traceforge-lsp--notify (receiver)
  "通知 RECEIVER 重新核對狀態，失敗時讓其他接收者繼續。"
  (condition-case err
      (funcall receiver)
    ((error quit) (message "語言服務狀態通知失敗。%s" (error-message-string err))))
  nil)

(defun traceforge-lsp--state-changed ()
  "在狀態更新後通知接收者，不要求服務已接管文件。"
  (run-hook-wrapped 'traceforge-lsp-state-hook #'traceforge-lsp--notify))

(declare-function traceforge-go-lsp-server "traceforge-go-lsp")
(declare-function traceforge-go-lsp-start "traceforge-go-lsp")
(declare-function traceforge-go-lsp-stop "traceforge-go-lsp")
(defvar native-comp-jit-compilation)

(defconst traceforge-lsp--delay 0.2 "等候編輯分頁穩定的秒數。")
(defconst traceforge-lsp--interval 0.5 "處理其他未儲存分頁前等候的秒數。")
(defvar traceforge-lsp--round nil "本輪檢查的識別子，停用時為 nil。")
(defvar traceforge-lsp--failed nil "本輪是否因模組載入錯誤而停用 Go 服務。")
(defvar traceforge-lsp--shown nil "上次觀察到的編輯區文件。")
(defvar-local traceforge-lsp--checked nil "已要求服務的輪次與檔名。")

(defun traceforge-lsp--load ()
  "只從啟動端指定的位置載入 Go 模組。"
  (unless traceforge-lsp--loaded
    (let ((native-comp-jit-compilation nil)
          (directory traceforge-lsp-directory))
      (unless (and (stringp directory) (file-name-absolute-p directory))
        (user-error "未指定語言服務模組目錄"))
      (dolist (name '("traceforge-go-workspace.el" "traceforge-go-lsp.el"))
        (load (expand-file-name name directory) nil t t))
      (setq traceforge-lsp--loaded t)))
  traceforge-lsp--loaded)

(defun traceforge-lsp--current ()
  "取得目前編輯區顯示的緩衝區。"
  (when-let* ((window (traceforge-workbench-editor-window)))
    (window-buffer window)))

(defun traceforge-lsp--active-p ()
  "目前工作台是否允許自動連線。"
  (and traceforge-lsp--round traceforge-lsp-mode traceforge-lsp-auto-start
       (not traceforge-lsp--failed) (traceforge-trust-ui-session)))

(defun traceforge-lsp--inside-p ()
  "目前文件是否位於工作台專案目錄內，以相同前綴規則處理要求與查詢。"
  (let ((root (traceforge-workbench-root)))
    (and root buffer-file-name (string-prefix-p root buffer-file-name t))))

(defun traceforge-lsp--unchecked-p ()
  "目前文件是否為專案內本輪尚未要求過的 Go 來源檔。"
  (and buffer-file-name (eq major-mode 'go-mode) (string-suffix-p ".go" buffer-file-name t)
       (not (and (eq traceforge-lsp--round (car traceforge-lsp--checked))
                 (equal buffer-file-name (cdr traceforge-lsp--checked))))
       (traceforge-lsp--inside-p)))

(defun traceforge-lsp-server ()
  "取得目前分頁可用的語言服務或原因字串，不觸發載入、排程或連線。"
  (cond
   ((not (and buffer-file-name (string-suffix-p ".go" buffer-file-name t)
              (memq (current-buffer) (traceforge-workbench-tabs))))
    "此文件不支援語言服務")
   ((not (eq major-mode 'go-mode)) "Go 編輯模式未啟用，請確認已安裝 go-mode")
   ((not (traceforge-lsp--inside-p)) "專案外的 Go 來源檔不支援語言服務")
   ((not (traceforge-trust-ui-session)) "工作台尚未信任此專案")
   ((not traceforge-lsp-mode) "語言服務未啟用")
   ((not traceforge-lsp-auto-start) "語言服務自動啟動已停用")
   (traceforge-lsp--failed "Go 語言服務載入失敗")
   ((or (not traceforge-lsp--loaded) (traceforge-lsp--unchecked-p)) "Go 語言服務準備中")
   (t (traceforge-go-lsp-server))))

(defun traceforge-lsp--candidates ()
  "列出應處理的分頁，優先考慮編輯區文件。"
  (let ((current (traceforge-lsp--current))
        (tabs (traceforge-workbench-tabs)))
    (when (memq current tabs)
      (setq tabs (cons current (remq current tabs))))
    (seq-filter (lambda (buffer)
                  (and (or (eq buffer current) (buffer-modified-p buffer))
                       (with-current-buffer buffer (traceforge-lsp--unchecked-p))))
                tabs)))

(defun traceforge-lsp--start (buffer)
  "對本輪仍有效的 BUFFER 提出一次服務要求。"
  (when (and (traceforge-lsp--load) (traceforge-lsp--active-p)
             (memq buffer (traceforge-workbench-tabs)))
    (with-current-buffer buffer
      (when (traceforge-lsp--unchecked-p)
        (setq traceforge-lsp--checked (cons traceforge-lsp--round buffer-file-name))
        (condition-case err
            (traceforge-go-lsp-start)
          (error (message "無法啟動 Go 語言服務。%s" (error-message-string err))))
        (traceforge-lsp--state-changed)))))

(defvar traceforge-lsp--libraries '(ert diff-mode flymake eglot)
  "首次需要 Go 服務時依序載入的內建套件。")

(defun traceforge-lsp--preload (library)
  "載入 LIBRARY 後讓事件迴圈處理輸入，下次再核對分頁與信任。"
  (let ((native-comp-jit-compilation nil))
    (require library))
  (when (and (not traceforge-lsp--timer) (traceforge-lsp--active-p))
    (setq traceforge-lsp--timer (run-at-time 0.03 nil #'traceforge-lsp--tick))))

(defun traceforge-lsp--step (candidates)
  "分次載入相依套件，準備好後才開始處理 CANDIDATES。"
  (if-let* ((library (seq-find (lambda (item) (not (featurep item))) traceforge-lsp--libraries)))
      (traceforge-lsp--preload library)
    (traceforge-lsp--start (car candidates))
    (when (and (cdr candidates) (not traceforge-lsp--timer) (traceforge-lsp--active-p))
      (setq traceforge-lsp--timer
            (run-at-time traceforge-lsp--interval nil #'traceforge-lsp--tick)))))

(defun traceforge-lsp--tick ()
  "重新核對分頁，一次只載入一個內建套件或送出一項檢查。"
  (setq traceforge-lsp--timer nil)
  (let ((gc-cons-threshold (max gc-cons-threshold (* 8 1024 1024))))
    (when-let* (((traceforge-lsp--active-p))
                (candidates (traceforge-lsp--candidates)))
      (condition-case err
          (traceforge-lsp--step candidates)
        (error
         (setq traceforge-lsp--failed t)
         (traceforge-lsp--state-changed)
         (message "無法載入 Go 語言服務。%s" (error-message-string err)))))))

(defun traceforge-lsp--cancel ()
  "取消尚未送出的要求。"
  (when traceforge-lsp--timer
    (cancel-timer traceforge-lsp--timer)
    (setq traceforge-lsp--timer nil)))

(defun traceforge-lsp--schedule ()
  "合併相近的顯示與編輯事件。"
  (when (traceforge-lsp--active-p)
    (traceforge-lsp--cancel)
    (setq traceforge-lsp--timer (run-at-time traceforge-lsp--delay nil #'traceforge-lsp--tick))))

(defun traceforge-lsp--display (frame)
  "只在 FRAME 的工作台編輯區換了文件時排程。"
  (when-let* ((window (traceforge-workbench-editor-window))
              ((eq frame (window-frame window)))
              (buffer (window-buffer window))
              ((not (eq buffer traceforge-lsp--shown))))
    (setq traceforge-lsp--shown buffer)
    (traceforge-lsp--schedule)))

(defun traceforge-lsp--changed ()
  "重新載入或改變主模式後，只為工作台的分頁排程。"
  (when (and buffer-file-name (memq (current-buffer) (traceforge-workbench-tabs)))
    (traceforge-lsp--schedule)))

(defun traceforge-lsp--edit ()
  "首次改動待查文件時，排程檢查尚未儲存的分頁。"
  (when (and buffer-file-name (eq major-mode 'go-mode))
    (condition-case err
        (when (traceforge-lsp--unchecked-p) (traceforge-lsp--changed))
      (error (message "無法排定語言服務檢查。%s" (error-message-string err))))))

(defun traceforge-lsp--reset ()
  "放棄原來的排程，讓仍受信任的分頁重新要求服務。"
  (traceforge-lsp--cancel)
  (setq traceforge-lsp--round (make-symbol "lsp")
        traceforge-lsp--failed nil)
  (traceforge-lsp--state-changed)
  (traceforge-lsp--schedule))

(defun traceforge-lsp--renamed ()
  "改名可能停止同一模組的服務，重新檢查需要的分頁。"
  (when (memq (current-buffer) (traceforge-workbench-tabs))
    (traceforge-lsp--reset)))

(defun traceforge-lsp--trust ()
  "信任識別子或位置變更時，立即停止原服務再核對所有分頁。"
  (traceforge-lsp--cancel)
  (when traceforge-lsp--loaded (traceforge-go-lsp-stop))
  (traceforge-lsp--reset))

(defun traceforge-lsp--stop ()
  "在工作台停用前撤回服務。"
  (traceforge-lsp-mode -1))

(defun traceforge-lsp--enable ()
  "以現有分頁與目前信任選擇開始第一輪檢查。"
  (setq traceforge-lsp--round (make-symbol "lsp")
        traceforge-lsp--failed nil
        traceforge-lsp--shown (traceforge-lsp--current))
  (add-hook 'window-buffer-change-functions #'traceforge-lsp--display)
  (add-hook 'first-change-hook #'traceforge-lsp--edit)
  (add-hook 'after-change-major-mode-hook #'traceforge-lsp--changed)
  (add-hook 'after-revert-hook #'traceforge-lsp--changed)
  (add-hook 'after-set-visited-file-name-hook #'traceforge-lsp--renamed)
  (add-hook 'traceforge-trust-ui-session-hook #'traceforge-lsp--trust)
  (add-hook 'traceforge-trust-changed-hook #'traceforge-lsp--trust 90)
  (add-hook 'traceforge-workbench-stop-hook #'traceforge-lsp--stop -90)
  (add-hook 'traceforge-go-lsp-state-hook #'traceforge-lsp--state-changed)
  (traceforge-lsp--state-changed)
  (traceforge-lsp--schedule))

(defun traceforge-lsp--disable ()
  "停止自動檢查與已載入的服務。"
  (setq traceforge-lsp--round nil traceforge-lsp--shown nil)
  (remove-hook 'window-buffer-change-functions #'traceforge-lsp--display)
  (remove-hook 'first-change-hook #'traceforge-lsp--edit)
  (remove-hook 'after-change-major-mode-hook #'traceforge-lsp--changed)
  (remove-hook 'after-revert-hook #'traceforge-lsp--changed)
  (remove-hook 'after-set-visited-file-name-hook #'traceforge-lsp--renamed)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-lsp--trust)
  (remove-hook 'traceforge-trust-changed-hook #'traceforge-lsp--trust)
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-lsp--stop)
  (remove-hook 'traceforge-go-lsp-state-hook #'traceforge-lsp--state-changed)
  (traceforge-lsp--cancel)
  (unwind-protect
      (when traceforge-lsp--loaded (traceforge-go-lsp-stop))
    (traceforge-lsp--state-changed)))

(define-minor-mode traceforge-lsp-mode
  "在工作台中隨分頁狀態及信任選擇啟動語言服務。"
  :global t :group 'tools
  (cond ((and traceforge-lsp-mode (not traceforge-lsp--round)) (traceforge-lsp--enable))
        ((and (not traceforge-lsp-mode) traceforge-lsp--round) (traceforge-lsp--disable))))

(provide 'traceforge-lsp)
;;; traceforge-lsp.el ends here
