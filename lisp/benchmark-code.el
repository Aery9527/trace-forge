;;; benchmark-code.el --- 量測 Go 宣告跳轉 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-code.md

(require 'json)

(defconst tf-bc-go "go version go1.27.3 windows/amd64" "受測 Go 的版本輸出。")
(defconst tf-bc-gopls "golang.org/x/tools/gopls v0.22.0" "受測 gopls 的版本輸出。")
(defconst tf-bc-source "main.go" "含有兩個查詢位置的文件。")
(defconst tf-bc-peer "second.go" "專案內宣告所在文件。")
(defconst tf-bc-line 3 "來源呼叫所在行。")
(defconst tf-bc-report (traceforge-launch-path "TF_CODE_REPORT") "本輪的回報檔。")

(defvar tf-bc-tools nil "服務實際取得的工具清單。")
(defvar tf-bc-sdk nil "由 Go 安裝位置推算的內建宣告檔。")
(defvar tf-bc-stage 'initial "目前等待的事件。")
(defvar tf-bc-timer nil "定期檢查事件的計時器。")
(defvar tf-bc-busy nil "正在執行計時器時避免重入。")
(defvar tf-bc-start nil "派送按鍵之前的時間。")
(defvar tf-bc-end nil "按鍵命令返回時的時間。")
(defvar tf-bc-metrics nil "收到回覆後計算的本次時間與回收次數。")
(defvar tf-bc-samples nil "本輪已核對的量測結果。")

(defun tf-bc-finish (&optional failure)
  "寫入本輪結果或 FAILURE 並退出測試視窗。"
  (when tf-bc-timer (cancel-timer tf-bc-timer))
  (let ((coding-system-for-write 'utf-8-unix)
        (report (if failure (list :failure failure)
                  (list :go tf-bc-go :gopls tf-bc-gopls :samples (vconcat (reverse tf-bc-samples))))))
    (write-region (json-serialize report) nil tf-bc-report nil 'silent))
  (kill-emacs (if failure 1 0)))

(defun tf-bc-version (program expected)
  "在服務的專用環境執行 PROGRAM，確認版本為 EXPECTED。"
  (with-temp-buffer
    (unless (and (zerop (call-process program nil t nil "version"))
                 (equal (string-trim (buffer-string)) expected))
      (error "量測需要 %s" expected))))

(defun tf-bc-tools-check ()
  "使用實際連線的工具及環境核對版本，找出內建宣告檔。"
  (unless tf-bc-tools (error "沒有取得連線工具"))
  (let ((process-environment (traceforge-go-lsp--environment tf-bc-tools))
        (go (nth 2 tf-bc-tools)))
    (tf-bc-version go tf-bc-go)
    (tf-bc-version (nth 1 tf-bc-tools) tf-bc-gopls)
    (setq tf-bc-sdk (expand-file-name "../src/builtin/builtin.go" (file-name-directory go)))))

(defun tf-bc-ms (from to)
  "將 FROM 到 TO 的間隔換算為毫秒。"
  (* 1000.0 (float-time (time-subtract to from))))

(defun tf-bc-result (original &rest args)
  "量測 ORIGINAL 處理 ARGS 與強制重繪的時間。"
  (let ((begin (current-time)) (cycles gcs-done) (gc gc-elapsed))
    (apply original args)
    (redisplay t)
    (let ((stop (current-time)))
      (unless (and tf-bc-end (not tf-bc-metrics) (= (length (car args)) 1) (not (nth 2 args)))
        (error "宣告查詢未取得單一目標或計時重疊"))
      (setq tf-bc-metrics
            (list :group (symbol-name tf-bc-stage)
                  :keyMs (tf-bc-ms tf-bc-start tf-bc-end)
                  :waitMs (tf-bc-ms tf-bc-end begin)
                  :responseMs (tf-bc-ms begin stop)
                  :collections (- gcs-done cycles) :gcMs (* 1000.0 (- gc-elapsed gc)))))))

(defun tf-bc-file (name)
  "取得測試專案中 NAME 的完整檔名。"
  (expand-file-name name (traceforge-workbench-root)))

(defun tf-bc-ready ()
  "目前分頁已有可供查詢的連線時回傳 t。"
  (and (featurep 'traceforge-go-lsp)
       (eq 'ready (traceforge-go-lsp-status))
       (eglot-managed-p)))

(defun tf-bc-ask (stage)
  "確認 STAGE 的起點和分頁，再量測 Ctrl+B 按鍵段。"
  (let* ((first (eq stage 'cross))
         (target (if (eq stage 'sdk) tf-bc-sdk (tf-bc-file tf-bc-peer)))
         (opened (find-buffer-visiting target))
         (key (kbd "C-b")))
    (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
                 (equal buffer-file-name (tf-bc-file tf-bc-source))
                 (or first (= (line-number-at-pos) tf-bc-line))
                 (tf-bc-ready)
                 (eq (key-binding key) #'traceforge-code-declaration)
                 (= (length (traceforge-workbench-tabs)) (if first 1 2))
                 (if (eq stage 'again) (memq opened (traceforge-workbench-tabs)) (null opened))
                 (not (traceforge-lsp-query-active-p)))
      (error "起點或鍵位錯誤 %s" stage))
    (goto-char (point-min))
    (search-forward (if (eq stage 'sdk) "println" "Good"))
    (backward-char)
    (redisplay t)
    (setq tf-bc-stage stage tf-bc-metrics nil tf-bc-end nil tf-bc-start (current-time))
    (execute-kbd-macro key)
    (setq tf-bc-end (current-time))
    (unless (traceforge-lsp-query-active-p) (error "查詢未啟動或同步回覆"))))

(defun tf-bc-verify ()
  "核對本次目標、分頁及診斷訊息，保留合格的樣本。"
  (let ((sdk (eq tf-bc-stage 'sdk)))
    (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
                 (eq (current-buffer) (window-buffer))
                 (string-equal-ignore-case buffer-file-name (if sdk tf-bc-sdk (tf-bc-file tf-bc-peer)))
                 (= (line-number-at-pos) (if sdk 313 2))
                 (= (- (point) (line-beginning-position)) 5)
                 (pos-visible-in-window-p)
                 (eq buffer-read-only sdk)
                 (= (length (traceforge-workbench-tabs)) (if sdk 3 2))
                 (not (traceforge-lsp-query-active-p)))
      (error "目標位置、唯讀狀態、分頁或查詢狀態錯誤 %s" tf-bc-stage)))
  (with-current-buffer "*Messages*"
    (save-excursion
      (goto-char (point-min))
      (when (re-search-forward "error in\\|^Error\\|Warning\\|Debugger\\|are the same file" nil t)
        (error "量測時出現錯誤或警告 %s" (match-string 0)))))
  (push tf-bc-metrics tf-bc-samples))

(defun tf-bc-continue ()
  "收到回覆後先核對結果，再準備下一次查詢。"
  (tf-bc-verify)
  (pcase tf-bc-stage
    ('cross (setq tf-bc-stage 'wait))
    ('again (execute-kbd-macro (kbd "C-M-<left>")) (tf-bc-ask 'sdk))
    ('sdk (tf-bc-finish))))

(defun tf-bc-step ()
  "依實際連線及回覆推進一個步驟，等待時交還控制權。"
  (pcase tf-bc-stage
    ('initial
     (when (and (tf-bc-ready) (flymake-diagnostics))
       (unless (byte-code-function-p (symbol-function 'traceforge-code-declaration))
         (error "未載入程式導覽位元組碼"))
       (tf-bc-tools-check)
       (advice-add 'traceforge-code--result :around #'tf-bc-result)
       (tf-bc-ask 'cross)))
    ('wait
     (when (tf-bc-ready)
       (execute-kbd-macro (kbd "C-M-<left>"))
       (tf-bc-ask 'again)))
    (_ (when tf-bc-metrics (tf-bc-continue)))))

(defun tf-bc-poll ()
  "以中央編輯區的文件處理量測，失敗時停止。"
  (unless tf-bc-busy
    (let ((tf-bc-busy t))
      (condition-case err
          (progn
            (set-buffer (window-buffer (traceforge-workbench-editor-window)))
            (tf-bc-step))
        (error (tf-bc-finish (error-message-string err)))))))

(defun tf-bc-setup ()
  "在工作台啟動後以計時器觀察語言服務。"
  (let ((file (concat tf-bc-report ".tmp")))
    (write-region (number-to-string (emacs-pid)) nil file nil 'silent)
    (rename-file file (concat tf-bc-report ".pid")))
  (setq tf-bc-timer (run-at-time 0.1 0.1 #'tf-bc-poll)))

(with-eval-after-load 'traceforge-go-lsp
  (advice-add 'traceforge-go-lsp--connect :before
              (lambda (_link tools) (setq tf-bc-tools tools))))
(add-hook 'window-setup-hook #'tf-bc-setup 96)
(run-at-time 60 nil (lambda () (tf-bc-finish (format "量測逾時 %s" tf-bc-stage))))
