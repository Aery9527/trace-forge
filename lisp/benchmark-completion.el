;;; benchmark-completion.el --- 量測 Go 手動與自動補全 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-completion.md

(require 'json)

(defconst tf-bcp-go "go version go1.27.3 windows/amd64" "受測 Go 的版本輸出。")
(defconst tf-bcp-gopls "golang.org/x/tools/gopls v0.22.0" "受測 gopls 的版本輸出。")
(defconst tf-bcp-report (traceforge-launch-path "TF_COMPLETION_REPORT") "本輪的回報檔。")
(defconst tf-bcp-manual (kbd "M-,") "個人方案手動補全快捷鍵。")
(defconst tf-bcp-labels '("Print" "Printf" "Println") "實際服務應提供的候選。")
(defconst tf-bcp-auto (equal (getenv "TF_BENCH_KIND") "auto") "本輪是否測試自動彈出。")

(defvar tf-bcp-tools nil "服務實際取得的工具清單。")
(defvar tf-bcp-stage nil "目前量測的操作。")
(defvar tf-bcp-start nil "派送按鍵之前的時間。")
(defvar tf-bcp-wait 0 "本次操作等待補全請求的秒數。")
(defvar tf-bcp-requests 0 "本次操作送出的補全請求數。")
(defvar tf-bcp-cycles 0 "開始時計數器的垃圾回收次數。")
(defvar tf-bcp-gc 0 "開始時累積的垃圾回收秒數。")
(defvar tf-bcp-samples nil "本輪已核對的量測結果。")

(defun tf-bcp-finish (&optional failure)
  "寫入本輪結果或 FAILURE 並退出測試視窗。"
  (let ((coding-system-for-write 'utf-8-unix)
        (report (if failure (list :failure failure)
                  (list :go tf-bcp-go :gopls tf-bcp-gopls :samples (vconcat (reverse tf-bcp-samples))))))
    (write-region (json-serialize report) nil tf-bcp-report nil 'silent))
  (kill-emacs (if failure 1 0)))

(defun tf-bcp-version (program expected)
  "在服務的專用環境執行 PROGRAM，確認版本為 EXPECTED。"
  (with-temp-buffer
    (unless (and (zerop (call-process program nil t nil "version"))
                 (equal (string-trim (buffer-string)) expected))
      (error "量測需要 %s" expected))))

(defun tf-bcp-tools-check ()
  "使用實際連線的工具及環境核對版本。"
  (unless tf-bcp-tools (error "沒有取得連線工具"))
  (let ((process-environment (traceforge-go-lsp--environment tf-bcp-tools))
        (go (nth 2 tf-bcp-tools)))
    (tf-bcp-version go tf-bcp-go)
    (tf-bcp-version (nth 1 tf-bcp-tools) tf-bcp-gopls)
    (unless (equal emacs-version "31.1") (error "需使用 Emacs 31.1"))))

(defun tf-bcp-request (original &rest args)
  "只統計 ORIGINAL 使用 ARGS 送出補全要求所耗的時間。"
  (if (not (eq (nth 1 args) :textDocument/completion)) (apply original args)
    (let ((start (current-time)))
      (cl-incf tf-bcp-requests)
      (prog1 (apply original args)
        (cl-incf tf-bcp-wait (float-time (time-since start)))))))

(defun tf-bcp-record ()
  "從按鍵到重繪完成的總時間，另計包含在內的服務及回收時間。"
  (redisplay t)
  (push (list :group (symbol-name tf-bcp-stage)
              :elapsedMs (* 1000.0 (float-time (time-since tf-bcp-start)))
              :waitMs (* 1000.0 tf-bcp-wait) :requests tf-bcp-requests
              :collections (- gcs-done tf-bcp-cycles)
              :gcMs (* 1000.0 (- gc-elapsed tf-bcp-gc)))
        tf-bcp-samples))

(defun tf-bcp-check (selection)
  "核對實際文字、游標、焦點、候選及 SELECTION，取消時應已隱藏。"
  (let ((end (if (memq tf-bcp-stage '(type cancel)) "fmt.Pri" "fmt.Pr")))
    (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
                 (eq (current-buffer) (window-buffer))
                 (frame-focus-state)
                 (eolp) (looking-back (regexp-quote end) (line-beginning-position))
                 (eq (frame-visible-p company-childframe--frame) (and selection t))
                 (equal (mapcar #'substring-no-properties company-candidates)
                        (and selection tf-bcp-labels))
                 (or (not selection) (eq selection company-selection)))
      (error "編輯區或候選不符 %s %S %S" tf-bcp-stage selection
             (mapcar #'substring-no-properties company-candidates))))
  (when (and (memq tf-bcp-stage '(firstManual firstAuto)) (zerop tf-bcp-requests))
    (error "未觀察到首次補全查詢")))

(defun tf-bcp-key (stage key selection)
  "量測 STAGE 的按鍵 KEY，非同步完成時另行檢查 SELECTION。"
  (let ((this-command #'ignore))
    (setq tf-bcp-stage stage tf-bcp-wait 0 tf-bcp-requests 0
          tf-bcp-cycles gcs-done tf-bcp-gc gc-elapsed tf-bcp-start (current-time))
    (execute-kbd-macro key)
    (unless tf-bcp-auto
      (tf-bcp-record)
      (tf-bcp-check selection))))

(defun tf-bcp-manual-run ()
  "首次查詢後關閉再開啟，依序量測選取、翻頁、續打及取消。"
  (tf-bcp-key 'firstManual tf-bcp-manual 0)
  (let ((this-command #'ignore)) (execute-kbd-macro [escape]))
  (redisplay t)
  (tf-bcp-key 'manual tf-bcp-manual 0)
  (tf-bcp-key 'down [down] 1)
  (tf-bcp-key 'up [up] 0)
  (tf-bcp-key 'pageDown [next] 2)
  (tf-bcp-key 'pageUp [prior] 0)
  (tf-bcp-key 'type "i" 0)
  (tf-bcp-key 'cancel [escape] nil)
  (tf-bcp-finish))

(defun tf-bcp-type (stage)
  "重設為 fmt.P，量測 STAGE 從最後一次按鍵至清單出現。"
  (delete-char -1)
  (redisplay t)
  (tf-bcp-key stage "r" 0)
  (when (and (eq stage 'firstAuto) (featurep 'company))
    (error "輸入時過早載入套件")))

(defun tf-bcp-shown (_state)
  "在工作台的實際計時器完成後核對候選及取樣。"
  (condition-case failure
      (progn
        (tf-bcp-record)
        (tf-bcp-check 0)
        (if (eq tf-bcp-stage 'auto) (tf-bcp-finish)
          (let ((this-command #'ignore)) (execute-kbd-macro [escape]))
          (tf-bcp-type 'auto)))
    ((error quit) (tf-bcp-finish (error-message-string failure)))))

(defun tf-bcp-ready ()
  "確認編輯區、語言服務、初次診斷皆已就緒。"
  (and (featurep 'traceforge-go-lsp)
       (eq (selected-window) (traceforge-workbench-editor-window))
       (not (stringp (traceforge-lsp-server))) (frame-focus-state)
       (eglot-managed-p) (flymake-diagnostics)))

(defun tf-bcp-begin ()
  "驗證延遲載入與個人鍵位後，以編輯區為起點。"
  (unless (and (not (or (featurep 'company) (featurep 'posframe) (featurep 'traceforge-completion)))
               (byte-code-function-p (symbol-function 'traceforge-code-complete))
               (eq (key-binding tf-bcp-manual) #'traceforge-code-complete))
    (error "啟動狀態或鍵位不符"))
  (tf-bcp-tools-check)
  (goto-char (point-min))
  (search-forward "fmt.Pr")
  (redisplay t)
  (advice-add 'jsonrpc-request :around #'tf-bcp-request)
  (if tf-bcp-auto
      (progn
        (advice-add 'traceforge-code--auto :after #'tf-bcp-shown)
        (tf-bcp-type 'firstAuto))
    (tf-bcp-manual-run)))

(defun tf-bcp-poll ()
  "等待服務診斷完成，等候期間交還控制權。"
  (condition-case failure
      (progn
        (set-buffer (window-buffer (traceforge-workbench-editor-window)))
        (if (tf-bcp-ready) (tf-bcp-begin) (run-at-time 0.1 nil #'tf-bcp-poll)))
    ((error quit) (tf-bcp-finish (error-message-string failure)))))

(defun tf-bcp-setup ()
  "在工作台啟動後以計時器觀察語言服務。"
  (let ((file (concat tf-bcp-report ".tmp")))
    (write-region (number-to-string (emacs-pid)) nil file nil 'silent)
    (rename-file file (concat tf-bcp-report ".pid")))
  (run-at-time 0.1 nil #'tf-bcp-poll))

(with-eval-after-load 'traceforge-go-lsp
  (advice-add 'traceforge-service--connect :before
              (lambda (_link tools) (setq tf-bcp-tools tools))))
(add-hook 'window-setup-hook #'tf-bcp-setup 96)
(run-at-time 60 nil (lambda () (tf-bcp-finish (format "量測逾時 %s" tf-bcp-stage))))
