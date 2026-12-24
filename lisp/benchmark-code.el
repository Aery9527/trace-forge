;;; benchmark-code.el --- 量測 Go 宣告跳轉及用法清單 -*- lexical-binding: t; -*-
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
  (unless failure (tf-benchmark-await-peak tf-bc-report))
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

(defun tf-bc-record (begin cycles gc)
  "依回應起點 BEGIN、回收次數 CYCLES 與耗時 GC 記錄各段時間。"
  (let ((stop (current-time)))
    (unless (and tf-bc-end (not tf-bc-metrics))
      (error "計時重疊"))
    (setq tf-bc-metrics
          (list :group (symbol-name tf-bc-stage)
                :keyMs (tf-bc-ms tf-bc-start tf-bc-end)
                :waitMs (tf-bc-ms tf-bc-end begin)
                :responseMs (tf-bc-ms begin stop)
                :collections (- gcs-done cycles) :gcMs (* 1000.0 (- gc-elapsed gc))))))

(defun tf-bc-time (original args)
  "量測 ORIGINAL 處理 ARGS 與強制重繪的時間，出錯時直接回報。"
  (condition-case failure
      (let ((begin (current-time)) (cycles gcs-done) (gc gc-elapsed))
        (apply original args)
        (redisplay t)
        (tf-bc-record begin cycles gc))
    ((error quit) (tf-bc-finish (error-message-string failure)))))

(defun tf-bc-result (original &rest args)
  "量測 ORIGINAL 收到定義回覆時處理 ARGS 的時間。"
  (tf-bc-time original args)
  (unless (and (vectorp (car args)) (= (length (car args)) 1) (not (nth 2 args)))
    (tf-bc-finish "宣告查詢未取得單一目標")))

(defun tf-bc-file (name)
  "取得測試專案中 NAME 的完整檔名。"
  (expand-file-name name (traceforge-workbench-root)))

(defun tf-bc-ready ()
  "目前分頁已有可供查詢的連線時回傳 t。"
  (and (featurep 'traceforge-go-lsp)
       (eq 'ready (traceforge-go-lsp-status))
       (eglot-managed-p)))

(defvar tf-bc-reads 0 "本輪用法清單已要求的摘要數。")
(defvar tf-bc-origin nil "送出用法查詢時的文件位置。")
(defconst tf-bc-many "many.go" "含 550 處呼叫的文件。")

(defun tf-bc-usage-result (original &rest args)
  "只量測 ORIGINAL 收到用法回覆時處理 ARGS 的時間。"
  (if (not (eq (car args) 'references))
      (apply original args)
    (tf-bc-time original args)
    (unless (and (eq tf-bc-stage 'usages) (vectorp (nth 1 args)) (= (length (nth 1 args)) 551))
      (tf-bc-finish "用法回覆不符"))))

(defun tf-bc-failure (kind reason)
  "查詢 KIND 失敗時記錄 REASON，立即結束量測。"
  (tf-bc-finish (format "%s 查詢失敗 %S" kind reason)))

(defun tf-bc-usage-position (index file line)
  "確認第 INDEX 筆用法來自 FILE 的第 LINE 行，索引由零起算。"
  (let ((item (aref (traceforge-locations--items traceforge-locations--current) index)))
    (unless (and (string-equal-ignore-case (traceforge-location-file item) (tf-bc-file file))
                 (= (1+ (car (traceforge-location-start item))) line))
      (error "第 %d 筆用法位置不符" (1+ index)))))

(defun tf-bc-usage-view (index top reads)
  "核對選取 INDEX、首列 TOP、累計摘要數 READS 和實際繪製的內容。"
  (let* ((view traceforge-locations--current)
         (rows (split-string (buffer-string) "\n" t))
         (path (if (= index 0) tf-bc-source tf-bc-many)))
    (unless (and (eq (selected-frame) (traceforge-locations--frame view))
                 (eq (current-buffer) (traceforge-locations--buffer view))
                 (= (length (traceforge-locations--items view)) 500)
                 (= tf-bc-reads reads)
                 (= (traceforge-locations--index view) index)
                 (= (traceforge-locations--top view) top)
                 (= (length rows) 13)
                 (equal (car rows) " Good    500 shown    Project Files")
                 (equal (nth 1 rows) " Only the first 500 of 551 results were processed")
                 (string-equal-ignore-case (nth 12 rows) (concat " " (tf-bc-file path))))
      (error "清單內容不符，索引 %d，已要求摘要 %d 次" index tf-bc-reads))
    (dotimes (offset 10)
      (let* ((i (+ top offset)) (row (nth (+ 2 offset) rows))
             (label (if (zerop i) " main.go:3 " (format " many.go:%d " (+ i 2)))))
        (unless (and (string-prefix-p label row) (string-search "Good()" row))
          (error "第 %d 筆摘要不符 %s" (1+ i) row))))))

(defun tf-bc-move (key)
  "量測派送 KEY 前到強制重繪返回的時間。"
  (let ((begin (current-time)))
    (execute-kbd-macro key)
    (redisplay t)
    (tf-bc-ms begin (current-time))))

(defun tf-bc-usage-jump ()
  "確認第十二筆用法可跳轉，再一次返回原查詢位置。"
  (execute-kbd-macro [return])
  (unless (and (not traceforge-locations--current)
               (eq (selected-window) (traceforge-workbench-editor-window))
               (string-equal-ignore-case buffer-file-name (tf-bc-file tf-bc-many))
               (= (line-number-at-pos) 13) (= (current-column) 4)
               (not buffer-read-only))
    (error "用法跳轉錯誤"))
  (execute-kbd-macro (kbd "C-M-<left>"))
  (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
               (equal buffer-file-name (tf-bc-file tf-bc-source))
               (= (line-number-at-pos) tf-bc-line) (= (point) tf-bc-origin))
    (error "未返回原呼叫位置")))

(defun tf-bc-usage-list ()
  "檢查用法清單及翻頁，核對跳轉後保留樣本。"
  (set-buffer (window-buffer))
  (unless (and traceforge-locations--current (not (traceforge-lsp-query-active-p)))
    (error "未取得用法清單"))
  (tf-bc-usage-view 0 0 10)
  (tf-bc-usage-position 0 tf-bc-source 3)
  (tf-bc-usage-position 1 tf-bc-many 3)
  (tf-bc-usage-position 11 tf-bc-many 13)
  (tf-bc-usage-position 499 tf-bc-many 501)
  (setq tf-bc-metrics (plist-put tf-bc-metrics :downMs (tf-bc-move [down])))
  (tf-bc-usage-view 1 0 10)
  (setq tf-bc-metrics (plist-put tf-bc-metrics :pageMs (tf-bc-move [next])))
  (tf-bc-usage-view 11 10 20)
  (tf-bc-usage-jump)
  (tf-bc-save)
  (tf-bc-finish))

(defun tf-bc-ask (stage)
  "確認 STAGE 的起點和分頁，再量測對應的按鍵段。"
  (let* ((first (eq stage 'cross))
         (usages (eq stage 'usages))
         (target (pcase stage
                   ('sdk tf-bc-sdk)
                   ('usages (tf-bc-file tf-bc-many))
                   (_ (tf-bc-file tf-bc-peer))))
         (opened (find-buffer-visiting target))
         (key (kbd (if usages "C-M-<f7>" "C-b")))
         (action (if usages #'traceforge-code-usages #'traceforge-code-declaration))
         (tabs (pcase stage ('cross 1) ('usages 3) (_ 2))))
    (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
                 (equal buffer-file-name (tf-bc-file tf-bc-source))
                 (or first (= (line-number-at-pos) tf-bc-line))
                 (tf-bc-ready)
                 (eq (key-binding key) action)
                 (= (length (traceforge-workbench-tabs)) tabs)
                 (if (eq stage 'again) (memq opened (traceforge-workbench-tabs)) (null opened))
                 (not (traceforge-lsp-query-active-p)))
      (error "起點或鍵位錯誤 %s" stage))
    (goto-char (point-min))
    (search-forward (if (eq stage 'sdk) "println" "Good"))
    (backward-char)
    (setq tf-bc-origin (point))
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
  (tf-bc-save))

(defun tf-bc-save ()
  "檢查非同步錯誤後保存本次樣本。"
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
    ('sdk
     (execute-kbd-macro (kbd "C-M-<left>"))
     (advice-add 'traceforge-text-preview-line :before (lambda (&rest _) (cl-incf tf-bc-reads)))
     (advice-add 'traceforge-code--deliver :around #'tf-bc-usage-result)
     (advice-add 'traceforge-code--failure :before #'tf-bc-failure)
     (tf-bc-ask 'usages))))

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
    ('usages (when tf-bc-metrics (tf-bc-usage-list)))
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
  (advice-add 'traceforge-service--connect :before
              (lambda (_link tools) (setq tf-bc-tools tools))))
(add-hook 'window-setup-hook #'tf-bc-setup 96)
(run-at-time 60 nil (lambda () (tf-bc-finish (format "量測逾時 %s" tf-bc-stage))))
