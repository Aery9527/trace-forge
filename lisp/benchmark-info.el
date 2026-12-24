;;; benchmark-info.el --- 量測快速文件與參數提示 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-code.md

;; 接在 benchmark-code.el 後，共用啟動、工具版本、各段計時與回報。
(defconst tf-bi-doc "func Add(left int, right int) int\nAdd returns the sum of two numbers."
  "預期的快速文件文字。")
(defconst tf-bi-label "Add(left int, right int) int" "預期的參數提示文字。")
(defvar tf-bi-text nil "最近一次系統提示實際接收的文字及字型。")
(defvar tf-bi-content nil "查詢前的完整文件內容。")

(defun tf-bi-tip (text &rest _)
  "保留系統提示的 TEXT，回應段結束後再核對。"
  (setq tf-bi-text text))

(defun tf-bi-result (original &rest args)
  "量測 ORIGINAL 處理 ARGS 到重繪返回的耗時。"
  (tf-bc-time original args))

(defun tf-bi-check-editor ()
  "檢查編輯區仍在原處，沒有變更內容或留下未完成的查詢。"
  (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
               (eq (current-buffer) (window-buffer))
               (string-equal-ignore-case buffer-file-name (tf-bc-file tf-bc-source))
               (pos-visible-in-window-p) (= (point) tf-bc-origin)
               (not (buffer-modified-p))
               (equal (buffer-substring-no-properties (point-min) (point-max)) tf-bi-content)
               (not (traceforge-lsp-query-active-p)))
    (error "編輯區狀態不符 %s" tf-bc-stage)))

(defun tf-bi-ask (stage)
  "移至 STAGE 對應位置，核對命令後量測按鍵段。"
  (let* ((doc (eq stage 'documentation))
         (key (kbd (if doc "C-q" "C-p")))
         (command (if doc #'traceforge-code-documentation #'traceforge-code-parameters)))
    (goto-char (point-min))
    (search-forward "Add(1, ")
    (when doc (backward-char 5))
    (setq tf-bc-origin (point) tf-bc-stage stage tf-bc-metrics nil tf-bc-end nil tf-bi-text nil)
    (redisplay t)
    (tf-bi-check-editor)
    (unless (and (tf-bc-ready) (eq (key-binding key) command)
                 (byte-code-function-p (symbol-function command)))
      (error "服務、鍵位或編譯狀態錯誤 %s" stage))
    (setq tf-bc-start (current-time))
    (execute-kbd-macro key)
    (setq tf-bc-end (current-time))
    (unless (traceforge-lsp-query-active-p) (error "查詢未啟動或同步回覆"))))

(defun tf-bi-parameters ()
  "確認只有第二個參數有強調字型。"
  (unless (equal tf-bi-text tf-bi-label) (error "參數提示文字不符"))
  (dotimes (i (length tf-bi-label))
    (let ((expected (and (<= 14 i 22) 'eldoc-highlight-function-argument)))
      (unless (and (eq expected (get-text-property i 'face tf-bi-text))
                   (not (get-text-property i 'font-lock-face tf-bi-text)))
        (error "參數提示第 %d 個字元的字型不符" (1+ i))))))

(defun tf-bi-dismiss ()
  "核對 Esc 命令，量測到重繪返回，再確認提示狀態已解除。"
  (unless (and traceforge-code--tip-timer (eq (key-binding [escape]) #'traceforge-code--dismiss))
    (error "提示未開啟或 Esc 無效"))
  (let ((begin (current-time)) (cycles gcs-done) (gc gc-elapsed))
    (execute-kbd-macro [escape])
    (redisplay t)
    (setq tf-bc-metrics
          (append tf-bc-metrics
                  (list :escapeMs (tf-bc-ms begin (current-time))
                        :escapeCollections (- gcs-done cycles)
                        :escapeGcMs (* 1000.0 (- gc-elapsed gc))))))
  (when (or traceforge-code--tip-timer
            (memq #'traceforge-code--hide (default-value 'pre-command-hook))
            (eq (key-binding [escape]) #'traceforge-code--dismiss))
    (error "Esc 後仍有提示狀態"))
  (tf-bi-check-editor))

(defun tf-bi-verify ()
  "在回應計時後核對文字、標示與編輯區，再收起提示並保存樣本。"
  (tf-bi-check-editor)
  (if (eq tf-bc-stage 'documentation)
      (unless (equal tf-bi-text tf-bi-doc) (error "快速文件文字不符 %S" tf-bi-text))
    (tf-bi-parameters))
  (tf-bi-dismiss)
  (tf-bc-save)
  (if (eq tf-bc-stage 'documentation) (tf-bi-ask 'parameters) (tf-bc-finish)))

(defun tf-bi-step ()
  "依序查詢文件及參數。每次等到提示出現才能繼續。"
  (if (eq tf-bc-stage 'initial)
      (when (and (tf-bc-ready) (flymake-diagnostics))
        (tf-bc-tools-check)
        (setq tf-bi-content (buffer-substring-no-properties (point-min) (point-max)))
        (advice-add 'traceforge-code--info :around #'tf-bi-result)
        (advice-add 'x-show-tip :before #'tf-bi-tip)
        (tf-bi-ask 'documentation))
    (when tf-bc-metrics (tf-bi-verify))))

(advice-add 'tf-bc-step :override #'tf-bi-step)
