;;; benchmark-python.el --- Python 工作台導覽與補全量測 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-python-lsp.md

(require 'json)

(defconst tf-bpy-report (traceforge-launch-path "TF_PY_REPORT") "本輪結果檔。")
(defconst tf-bpy-kind (getenv "TF_PY_KIND") "本輪工作流程。")
(defconst tf-bpy-manual-key (kbd "M-,") "個人方案的手動補全鍵。")
(defconst tf-bpy-labels '("grow_one" "grow_three" "grow_two") "測試類別的候選名稱。")

(defvar tf-bpy-node nil "目前連線使用的 Node.js 行程編號。")
(defvar tf-bpy-ready nil "從 Emacs 開始初始化至第一次觀察到連線就緒的毫秒數。")
(defvar tf-bpy-stage nil "目前執行的操作。")
(defvar tf-bpy-start nil "派送按鍵之前的時間。")
(defvar tf-bpy-end nil "發出導覽查詢後按鍵命令返回的時間。")
(defvar tf-bpy-wait 0 "本次補全查詢的總毫秒數。")
(defvar tf-bpy-requests 0 "本次補全查詢的次數。")
(defvar tf-bpy-samples nil "本輪已完成的操作時間。")

(defun tf-bpy-ms (from to)
  "將 FROM 至 TO 的時間差換算為毫秒。"
  (* 1000.0 (float-time (time-subtract to from))))

(defun tf-bpy-write (name data)
  "把 DATA 寫入暫存檔，完成後才發布為 NAME。"
  (let ((coding-system-for-write 'utf-8-unix)
        (temp (concat name ".tmp")))
    (write-region data nil temp nil 'silent)
    (rename-file temp name)))

(defun tf-bpy-finish (&optional failure)
  "回報 FAILURE 或本輪結果，成功時等候量測端讀取行程尖峰工作集。"
  (let ((report (if failure (list :failure failure)
                  (list :node tf-bpy-node :readyMs tf-bpy-ready
                        :samples (vconcat (reverse tf-bpy-samples))))))
    (tf-bpy-write tf-bpy-report (json-serialize report)))
  (unless failure
    (let ((limit (+ (float-time) 8)) (ack (concat tf-bpy-report ".ack")))
      (while (and (< (float-time) limit) (not (file-exists-p ack)))
        (sleep-for 0.02))))
  (kill-emacs (if failure 1 0)))

(defun tf-bpy-result (original &rest args)
  "量測 ORIGINAL 收到宣告回覆 ARGS 到重繪的時間，核對目標位置。"
  (condition-case failure
      (let ((begin (current-time)))
        (apply original args)
        (redisplay t)
        (push (list :group "definition"
                    :responseMs (tf-bpy-ms begin (current-time))
                    :keyMs (tf-bpy-ms tf-bpy-start tf-bpy-end)
                    :waitMs (tf-bpy-ms tf-bpy-end begin))
              tf-bpy-samples)
        (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
                     (eq (current-buffer) (window-buffer))
                     (string-equal-ignore-case
                      buffer-file-name (expand-file-name "helper.py" (traceforge-workbench-root)))
                     (= (line-number-at-pos) 1) (= (current-column) 6)
                     (pos-visible-in-window-p) (not buffer-read-only)
                     (= (length (traceforge-workbench-tabs)) 2))
          (error "跳轉結果不符"))
        (run-at-time 0 nil #'tf-bpy-finish))
    ((error quit) (tf-bpy-finish (error-message-string failure)))))

(defun tf-bpy-definition ()
  "從建構式名稱查詢第一次跨檔宣告。"
  (let ((key (kbd "C-b")))
    (unless (and (eq (key-binding key) #'traceforge-code-declaration)
                 (= (length (traceforge-workbench-tabs)) 1))
      (error "導覽起點不符"))
    (search-forward "Sample")
    (backward-char)
    (redisplay t)
    (advice-add 'traceforge-code--result :around #'tf-bpy-result)
    (setq tf-bpy-stage 'definition tf-bpy-start (current-time))
    (execute-kbd-macro key)
    (setq tf-bpy-end (current-time))
    (unless (traceforge-lsp-query-active-p) (error "未發出非同步查詢"))))

(defun tf-bpy-request (original &rest args)
  "只累計 ORIGINAL 以 ARGS 發出的補全查詢。"
  (if (not (eq (nth 1 args) :textDocument/completion)) (apply original args)
    (let ((start (current-time)))
      (cl-incf tf-bpy-requests)
      (prog1 (apply original args)
        (cl-incf tf-bpy-wait (tf-bpy-ms start (current-time)))))))

(defun tf-bpy-check (index)
  "核對輸入內容、目前焦點、候選及選取的 INDEX。取消時清單應已隱藏。"
  (let ((text (if (memq tf-bpy-stage '(type cancel)) "x.gro" "x.gr")))
    (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
                 (eq (current-buffer) (window-buffer)) (frame-focus-state)
                 (eolp) (looking-back (regexp-quote text) (line-beginning-position))
                 (eq (frame-visible-p company-childframe--frame) (and index t))
                 (equal (sort (mapcar #'substring-no-properties company-candidates) #'string<)
                        (and index tf-bpy-labels))
                 (or (not index) (= index company-selection)))
      (error "編輯區或候選不符 %s %S %S" tf-bpy-stage index
             (mapcar #'substring-no-properties company-candidates))))
  (when (and (memq tf-bpy-stage '(firstManual firstAuto)) (zerop tf-bpy-requests))
    (error "首次補全沒有發出查詢")))

(defun tf-bpy-record (index)
  "記錄從派送按鍵到重繪完成的時間，再核對 INDEX。"
  (redisplay t)
  (let ((elapsed (tf-bpy-ms tf-bpy-start (current-time))))
    (push (list :group (symbol-name tf-bpy-stage) :elapsedMs elapsed
                :waitMs tf-bpy-wait :requests tf-bpy-requests)
          tf-bpy-samples))
  (tf-bpy-check index))

(defun tf-bpy-key (stage key index)
  "執行 STAGE 的按鍵 KEY，非同步情境在清單出現後再核對 INDEX。"
  (let ((this-command #'ignore))
    (setq tf-bpy-stage stage tf-bpy-wait 0 tf-bpy-requests 0 tf-bpy-start (current-time))
    (execute-kbd-macro key)
    (unless (memq stage '(firstAuto auto)) (tf-bpy-record index))))

(defun tf-bpy-manual ()
  "量測手動補全和清單操作。"
  (tf-bpy-key 'firstManual tf-bpy-manual-key 0)
  (let ((this-command #'ignore)) (execute-kbd-macro [escape]))
  (redisplay t)
  (tf-bpy-key 'manual tf-bpy-manual-key 0)
  (tf-bpy-key 'down [down] 1)
  (tf-bpy-key 'up [up] 0)
  (tf-bpy-key 'pageDown [next] 2)
  (tf-bpy-key 'pageUp [prior] 0)
  (tf-bpy-key 'type "o" 0)
  (tf-bpy-key 'cancel [escape] nil)
  (tf-bpy-finish))

(defun tf-bpy-type (stage)
  "從 x.g 開始輸入最後一個字母，開始量測 STAGE。"
  (delete-char -1)
  (redisplay t)
  (tf-bpy-key stage "r" 0)
  (when (and (eq stage 'firstAuto) (featurep 'company))
    (error "輸入時過早載入補全")))

(defun tf-bpy-auto (_state)
  "等工作台自動查詢後，核對候選並取樣。"
  (condition-case failure
      (progn
        (tf-bpy-record 0)
        (if (eq tf-bpy-stage 'auto) (tf-bpy-finish)
          (let ((this-command #'ignore)) (execute-kbd-macro [escape]))
          (tf-bpy-type 'auto)))
    ((error quit) (tf-bpy-finish (error-message-string failure)))))

(defun tf-bpy-begin ()
  "核對延遲載入、位元組碼與按鍵後執行本輪操作。"
  (unless (and (equal emacs-version "31.1") (eq major-mode 'python-mode)
               (byte-code-function-p (symbol-function 'traceforge-code-complete))
               (not (or (featurep 'company) (featurep 'posframe) (featurep 'traceforge-completion)))
               (eq (key-binding tf-bpy-manual-key) #'traceforge-code-complete))
    (error "工作台或補全狀態不符"))
  (goto-char (point-min))
  (if (equal tf-bpy-kind "definition") (tf-bpy-definition)
    (search-forward "x.gr")
    (redisplay t)
    (advice-add 'jsonrpc-request :around #'tf-bpy-request)
    (if (equal tf-bpy-kind "manual") (tf-bpy-manual)
      (advice-add 'traceforge-code--auto :after #'tf-bpy-auto)
      (tf-bpy-type 'firstAuto))))

(defun tf-bpy-ready-p ()
  "記錄首次觀察到服務接管的時間，診斷出現且有焦點才可開始。"
  (when (and (featurep 'traceforge-python-lsp)
             (not (stringp (traceforge-lsp-server))) (eglot-managed-p))
    (unless tf-bpy-ready
      (setq tf-bpy-ready (tf-bpy-ms before-init-time (current-time))
            tf-bpy-node (process-id (traceforge-link-process (traceforge-service-owner)))))
    (and (eq (selected-window) (traceforge-workbench-editor-window))
         (frame-focus-state) (flymake-diagnostics))))

(defun tf-bpy-poll ()
  "等待工作台與服務，連線期間讓事件迴圈繼續執行。"
  (condition-case failure
      (progn
        (set-buffer (window-buffer (traceforge-workbench-editor-window)))
        (if (tf-bpy-ready-p) (tf-bpy-begin) (run-at-time 0.05 nil #'tf-bpy-poll)))
    ((error quit) (tf-bpy-finish (error-message-string failure)))))

(add-hook 'window-setup-hook
          (lambda ()
            (tf-bpy-write (concat tf-bpy-report ".pid") (number-to-string (emacs-pid)))
            (run-at-time 0.05 nil #'tf-bpy-poll))
          96)
(run-at-time 60 nil (lambda () (tf-bpy-finish (format "量測逾時 %s" tf-bpy-stage))))
