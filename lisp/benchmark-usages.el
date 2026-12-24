;;; benchmark-usages.el --- 量測 Alt+F7 的查詢、分批工作及預覽 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-usages.md

;; 由 benchmark-code.ps1 接在 benchmark-code.el 後，共用啟動、工具檢查及回報。
(defvar tf-bu-reply nil "收到用法回覆的時間。")
(defvar tf-bu-cycles nil "派送按鍵前的回收次數。")
(defvar tf-bu-gc nil "派送按鍵前的累積回收秒數。")
(defvar tf-bu-longest 0 "最慢一批耗時，單位為毫秒。")
(defvar tf-bu-count 0 "處理回覆及建樹的回呼總數。")
(defvar tf-bu-begin nil "目前這批的起始時間。")
(defvar tf-bu-moved nil "分批工作完成前已移動游標。")

(defun tf-bu-batch-end (stop)
  "計算目前這一批到 STOP 為止的耗時。"
  (setq tf-bu-longest (max tf-bu-longest (tf-bc-ms tf-bu-begin stop)))
  (cl-incf tf-bu-count)
  (setq tf-bu-begin nil))

(defun tf-bu-input ()
  "分批期間在編輯區派送方向鍵，核對工作尚未結束。"
  (condition-case failure
      (progn
        (set-buffer (window-buffer))
        (execute-kbd-macro [right])
        (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
                     (= (point) (1+ tf-bc-origin))
                     (traceforge-find-window-external-p))
          (error "工作完成前無法移動游標"))
        (setq tf-bu-moved t))
    ((error quit) (tf-bc-finish (error-message-string failure)))))

(defun tf-bu-batch (original &rest args)
  "量測 ORIGINAL 用 ARGS 處理一批的耗時，最後一批只計到開始接入。"
  (let ((tf-bu-begin (current-time)))
    (prog1 (apply original args)
      (when tf-bu-begin (tf-bu-batch-end (current-time)))
      (when (= tf-bu-count 2)
        (run-at-time 0 nil #'tf-bu-input)))))

(defun tf-bu-show (original &rest args)
  "量測 ORIGINAL 接收 ARGS 到排定第一個計時器的耗時。"
  (setq tf-bu-reply (current-time))
  (let ((tf-bu-begin tf-bu-reply))
    (prog1 (apply original args)
      (tf-bu-batch-end (current-time))
      (unless (and (vectorp (car args)) (= (length (car args)) 5000))
        (tf-bc-finish "服務未回傳 5,000 筆位置")))))

(defun tf-bu-receive (original &rest args)
  "在 ORIGINAL 接入 ARGS 前結算最後一批，另計至首筆預覽重繪。"
  (let ((begin (current-time)))
    (tf-bu-batch-end begin)
    (prog1 (apply original args)
      (redisplay t)
      (let ((stop (current-time)))
        (setq tf-bc-metrics
              (list :group "find" :keyMs (tf-bc-ms tf-bc-start tf-bc-end)
                    :waitMs (tf-bc-ms tf-bc-end tf-bu-reply)
                    :batches tf-bu-count :batchMs tf-bu-longest
                    :responseMs (tf-bc-ms begin stop)
                    :totalMs (tf-bc-ms tf-bc-start stop)
                    :collections (- gcs-done tf-bu-cycles)
                    :gcMs (* 1000.0 (- gc-elapsed tf-bu-gc))))))))

(defun tf-bu-start ()
  "核對查詢起點、編譯形式與鍵位，開始本輪量測。"
  (let ((key (kbd "M-<f7>")))
    (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
                 (equal buffer-file-name (tf-bc-file tf-bc-source))
                 (= 1 (length (traceforge-workbench-tabs)))
                 (not (find-buffer-visiting (tf-bc-file tf-bc-many)))
                 (not (traceforge-lsp-query-active-p))
                 (not (traceforge-find-window-external-p))
                 (not traceforge-find-window--tree)
                 (eq (key-binding key) #'traceforge-code-find-usages)
                 (cl-every (lambda (fn) (byte-code-function-p (symbol-function fn)))
                           '(traceforge-code-find-usages traceforge-usages-show
                             traceforge-usages--batch traceforge-find-window--continue)))
      (error "專案用法的起點、鍵位或位元組碼不符"))
    (tf-bc-tools-check)
    (advice-add 'traceforge-code--failure :before #'tf-bc-failure)
    (advice-add 'traceforge-usages-show :around #'tf-bu-show)
    (advice-add 'traceforge-usages--batch :around #'tf-bu-batch)
    (advice-add 'traceforge-find-window--continue :around #'tf-bu-batch)
    (advice-add 'traceforge-find-window--receive :around #'tf-bu-receive)
    (goto-char (point-min))
    (search-forward "println(Goo")
    (setq tf-bc-stage 'find tf-bc-origin (point))
    (redisplay t)
    (setq tf-bu-cycles gcs-done tf-bu-gc gc-elapsed tf-bc-start (current-time))
    (execute-kbd-macro key)
    (setq tf-bc-end (current-time))
    (unless (traceforge-lsp-query-active-p) (error "查詢未啟動或同步回覆"))))

(defun tf-bu-preview-p ()
  "核對第一筆的原文、行號與命中標記。"
  (with-current-buffer traceforge-find-window--preview
    (let ((window (get-buffer-window)) (start (car traceforge-text-preview--marked)))
      (and window start (= (window-point window) (+ start 12))
           (= (line-number-at-pos start) tf-bc-line)
           (equal (buffer-substring-no-properties start (cdr traceforge-text-preview--marked))
                  "    println(Good())")
           (equal (get-text-property (+ start 12) 'face) traceforge-find-window--match)))))

(defun tf-bu-row (file line)
  "核對所選用法來自 FILE 的 LINE，且未因文件失效而無法開啟。"
  (let ((row (traceforge-find-window--data)))
    (unless (and (traceforge-find-row-p row) (traceforge-find-row-position row)
                 (not (traceforge-find-row-reason row))
                 (string-equal-ignore-case (traceforge-text-row-file row) (tf-bc-file file))
                 (= (traceforge-text-row-line row) line))
      (error "命中位置不符 %s 第 %d 行" file line))))

(defun tf-bu-verify ()
  "核對游標、焦點及預覽，量測向下移動後再核對結果和末筆。"
  (unless (and tf-bu-moved (eq (selected-window) (traceforge-workbench-editor-window))
               (= (point) (1+ tf-bc-origin))
               (not (traceforge-lsp-query-active-p)) (not (traceforge-find-window-external-p))
               (tf-bu-preview-p))
    (error "查詢後的焦點、輸入位置或預覽不符"))
  (execute-kbd-macro (kbd "M-3"))
  (set-buffer (window-buffer))
  (unless (eq (current-buffer) traceforge-find-window--tree) (error "按 Alt+3 未聚焦結果樹"))
  (tf-bu-row tf-bc-source tf-bc-line)
  (redisplay t)
  (setq tf-bc-metrics (plist-put tf-bc-metrics :downMs (tf-bc-move [down])))
  (unless (and (string-equal-ignore-case (traceforge-find-window--data) (tf-bc-file tf-bc-many))
               (pos-visible-in-window-p))
    (error "向下未選取第二個檔案"))
  (save-excursion
    (goto-char (point-min))
    (unless (and (search-forward "Usages of 'Good' in Project Files" nil t)
                 (search-forward "Found occurrences in Project Files  5000 results" nil t)
                 (not (search-forward "不完整" nil t)))
      (error "結果標題或筆數不符")))
  (execute-kbd-macro [end])
  (tf-bu-row tf-bc-many 5001)
  (tf-bc-save)
  (tf-bu-ack)
  (tf-bc-finish))

(defun tf-bu-ack ()
  "等主控端取得主行程的尖峰工作集，避免量測和退出競爭。"
  (let ((deadline (+ (float-time) 10))
        (ack (concat tf-bc-report ".ack")))
    (write-region "" nil (concat tf-bc-report ".ready") nil 'silent)
    (while (not (file-exists-p ack))
      (when (> (float-time) deadline) (error "等待工作集取樣逾時"))
      (sleep-for 0.02))))

(defun tf-bu-step ()
  "啟動 Alt+F7 或等待首筆預覽出現後驗收。"
  (pcase tf-bc-stage
    ('initial (when (and (tf-bc-ready) (flymake-diagnostics)) (tf-bu-start)))
    ('find (when tf-bc-metrics (tf-bu-verify)))))

(advice-add 'tf-bc-step :override #'tf-bu-step)
