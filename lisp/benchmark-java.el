;;; benchmark-java.el --- Java 服務啟動、跳轉及補全量測 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-java-lsp.md

(require 'json)

(defconst tf-bj-report (traceforge-launch-path "TF_BJ_REPORT") "本輪結果檔。")
(defconst tf-bj-kind (getenv "TF_BJ_KIND") "本輪工作流程。")
(defconst tf-bj-manual-key (kbd "M-,") "個人方案的手動補全鍵。")
(defconst tf-bj-labels '("growOne" "growThree" "growTwo") "測試類別的候選名稱。")

(defconst tf-bj-class (getenv "TF_BJ_CLASS") "本輪預定跳轉的類別名稱。")
(defvar tf-bj-java nil "Eglot 連線的 JVM 行程編號。")
(defvar tf-bj-origin nil "服務啟動計時起點。")
(defvar tf-bj-diag nil "首次觀測到型別診斷的耗時。")
(defvar tf-bj-cross nil "啟動至完成首次跨檔定位的耗時。")
(defvar tf-bj-start-gap nil "啟動至收到診斷的最大計時器間隔。")
(defvar tf-bj-timer nil "目前觀察事件迴圈的計時器。")
(defvar tf-bj-last nil "最近一次觀測時間。")
(defvar tf-bj-gap 0 "目前階段最長的計時器間隔。")
(defvar tf-bj-response 0 "目前跳轉處理回覆與最後重繪的總毫秒數。")
(defvar tf-bj-source nil "跳轉的起點分頁。")
(defvar tf-bj-cache nil "第一次寫入的快取檔名、大小、時間及內容摘要。")
(defvar tf-bj-ready nil "從啟動服務至第一次觀察到連線就緒的毫秒數。")
(defvar tf-bj-stage nil "目前執行的操作。")
(defvar tf-bj-start nil "派送按鍵之前的時間。")
(defvar tf-bj-key-end nil "發出導覽查詢後按鍵命令返回的時間。")
(defvar tf-bj-end nil "本段等待服務的起點。")
(defvar tf-bj-wait 0 "本次補全查詢的總毫秒數。")
(defvar tf-bj-requests 0 "本次補全查詢的次數。")
(defvar tf-bj-start-cycles nil "啟動階段回收次數。")
(defvar tf-bj-start-gc nil "啟動階段回收毫秒數。")
(defvar tf-bj-cycles 0 "開始時計數器的回收次數。")
(defvar tf-bj-gc 0 "開始時累積回收秒數。")
(defvar tf-bj-samples nil "本輪已完成的操作時間。")

(defun tf-bj-ms (from to)
  "將 FROM 至 TO 的時間差換算為毫秒。"
  (* 1000.0 (float-time (time-subtract to from))))

(defun tf-bj-write (name data)
  "把 DATA 寫入暫存檔，完成後才發布為 NAME。"
  (let ((coding-system-for-write 'utf-8-unix)
        (temp (concat name ".tmp")))
    (write-region data nil temp nil 'silent)
    (rename-file temp name)))

(defun tf-bj-state ()
  "在失敗時記錄目前分頁、插入點及補全視窗各項核對值。"
  (let* ((editor (traceforge-workbench-editor-window))
         (child (bound-and-true-p company-childframe--frame))
         (live (frame-live-p child)))
    (list :editor (eq (selected-window) editor)
          :current (eq (current-buffer) (window-buffer))
          :focus (frame-focus-state)
          :editor-focus (and (window-live-p editor) (frame-focus-state (window-frame editor)))
          :child-focus (and child live (frame-focus-state child))
          :visible (and child live (frame-visible-p child))
          :selection (bound-and-true-p company-selection)
          :line (line-number-at-pos) :column (current-column) :end (eolp)
          :text (thing-at-point 'line t)
          :candidates (mapcar #'substring-no-properties (bound-and-true-p company-candidates)))))

(defun tf-bj-finish (&optional failure)
  "回報 FAILURE 或本輪結果，等候量測端讀取前景狀態或尖峰工作集。"
  (when tf-bj-timer (cancel-timer tf-bj-timer))
  (let ((report (if failure (list :failure failure :stage (format "%s" tf-bj-stage)
                                   :state (format "%S" (tf-bj-state)))
                  (list :java (or tf-bj-java :null) :readyMs (or tf-bj-ready :null)
                        :diagMs (or tf-bj-diag :null) :crossMs (or tf-bj-cross :null)
                        :cache (if tf-bj-java (car traceforge-java-lsp--guards) :null)
                        :startGapMs tf-bj-start-gap
                        :startupCollections tf-bj-start-cycles :startupGcMs tf-bj-start-gc
                        :samples (vconcat (reverse tf-bj-samples))))))
    (tf-bj-write tf-bj-report (json-serialize report)))
  (let ((limit (+ (float-time) 8)) (ack (concat tf-bj-report ".ack")))
    (while (and (< (float-time) limit) (not (file-exists-p ack)))
      (sleep-for 0.02)))
  (kill-emacs (if failure 1 0)))

(defun tf-bj-tick ()
  "記錄兩次事件迴圈取樣的實際間隔，包含記憶體回收。"
  (let ((now (current-time)))
    (setq tf-bj-gap (max tf-bj-gap (tf-bj-ms tf-bj-last now))
          tf-bj-last now)))

(defun tf-bj-observe ()
  "在啟動或按鍵前開始量測停頓及回收。"
  (setq tf-bj-cycles gcs-done tf-bj-gc gc-elapsed
        tf-bj-gap 0 tf-bj-last (current-time)
        tf-bj-timer (run-at-time 0.01 0.01 #'tf-bj-tick)))

(defun tf-bj-stop ()
  "將最後一段等待計入最長間隔。"
  (tf-bj-tick)
  (cancel-timer tf-bj-timer)
  (setq tf-bj-timer nil))

(defun tf-bj-fingerprint (file)
  "取 FILE 的大小、修改時間與檔案內容，供重訪核對。"
  (let ((attr (file-attributes file)))
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (insert-file-contents-literally file)
      (list file (file-attribute-size attr) (file-attribute-modification-time attr)
            (secure-hash 'sha256 (current-buffer))))))

(defun tf-bj-cache-check (file)
  "首次寫入後核對 FILE 的摘要目錄，後續確認內容和修改時間皆未改變。"
  (let* ((state (tf-bj-fingerprint file))
         (expected (expand-file-name
                    (concat "cache/java-source/" (nth 3 state) "/" tf-bj-class ".java")
                    user-emacs-directory)))
    (unless (and (> (nth 1 state) 0) (string-equal-ignore-case file expected)
                 (or (eq tf-bj-stage 'fresh) (equal tf-bj-cache state)))
      (error "類別快取不符 %s" file))
    (setq tf-bj-cache state)))

(defun tf-bj-preflight ()
  "確認本輪新類別尚無快取，或上次的分頁已關閉且快取仍在。"
  (pcase tf-bj-stage
    ('fresh
     (let ((base (expand-file-name "cache/java-source/" user-emacs-directory)))
       (when (and (file-directory-p base)
                  (directory-files-recursively base (concat "\\`" tf-bj-class "\\.java\\'")))
         (error "已有同名快取 %s" tf-bj-class))))
    ('reuse
     (when (get-file-buffer (car tf-bj-cache)) (error "類別分頁仍存在"))
     (tf-bj-cache-check (car tf-bj-cache)))))

(defun tf-bj-destination ()
  "驗證目標分頁與符號，避免將失敗或錯誤的跳轉納入樣本。"
  (set-buffer (window-buffer))
  (unless (and (frame-focus-state) (eq (selected-window) (traceforge-workbench-editor-window))
               (eq major-mode 'java-mode) (pos-visible-in-window-p)
               (= (length (traceforge-workbench-tabs)) 2))
    (error "跳轉後的分頁或焦點不符"))
  (if (eq tf-bj-stage 'definition)
      (unless (and (not buffer-read-only) (equal "Helper" (thing-at-point 'symbol))
                   (= (line-number-at-pos) 2) (= (current-column) 6)
                   (string-equal-ignore-case
                    buffer-file-name (expand-file-name "src/demo/Helper.java" (traceforge-workbench-root))))
        (error "跨檔定位有誤"))
    (unless (and buffer-read-only (equal tf-bj-class (thing-at-point 'symbol)))
      (error "類別定位有誤 %s" (buffer-name)))
    (tf-bj-cache-check buffer-file-name)))

(defun tf-bj-jump (stage)
  "從同一來源分頁查宣告或實作，開始量測 STAGE。"
  (setq tf-bj-stage stage tf-bj-requests 0 tf-bj-response 0 tf-bj-wait 0)
  (tf-bj-preflight)
  (goto-char (point-min))
  (search-forward (if (eq stage 'definition) "Helper" (concat "    " tf-bj-class)))
  (backward-char)
  (redisplay t)
  (let* ((mixed (eq stage 'mixed))
         (key (kbd (if mixed "C-M-b" "C-b")))
         (this-command #'ignore))
    (when mixed (setq tf-bj-mixed-from (point)))
    (unless (and (eq (current-buffer) tf-bj-source) (frame-focus-state)
                 (eq (key-binding key)
                     (if mixed #'traceforge-code-implementation #'traceforge-code-declaration))
                 (= (length (traceforge-workbench-tabs)) 1))
      (error "導覽起點不符"))
    (tf-bj-observe)
    (setq tf-bj-start (current-time))
    (execute-kbd-macro key)
    (setq tf-bj-end (current-time) tf-bj-key-end tf-bj-end)
    (unless (traceforge-lsp-query-active-p) (error "未發出非同步查詢"))))

(defun tf-bj-next ()
  "返回來源分頁並關閉目的分頁，再開始下一次跳轉。"
  (condition-case failure
      (let ((buffer (window-buffer)) (this-command #'ignore))
        (execute-kbd-macro (kbd "C-M-<left>"))
        (unless (eq (window-buffer) tf-bj-source) (error "未能返回來源分頁"))
        (traceforge-workbench-close buffer)
        (set-buffer tf-bj-source)
        (tf-bj-jump (if (eq tf-bj-stage 'definition) 'fresh 'reuse)))
    ((error quit) (tf-bj-finish (error-message-string failure)))))

(defun tf-bj-jump-record (end)
  "重繪於 END 完成，記錄一次定位的分段時間與回收。"
  (let ((cycles (- gcs-done tf-bj-cycles)) (gc (* 1000.0 (- gc-elapsed tf-bj-gc))))
    (tf-bj-stop)
    (unless (= tf-bj-requests (if (eq tf-bj-stage 'definition) 1 2))
      (error "導覽回覆次數不符"))
    (tf-bj-destination)
    (when (eq tf-bj-stage 'definition) (setq tf-bj-cross (tf-bj-ms tf-bj-origin end)))
    (push (list :group (symbol-name tf-bj-stage) :class tf-bj-class
                :bytes (or (nth 1 tf-bj-cache) :null) :line (line-number-at-pos)
                :keyMs (tf-bj-ms tf-bj-start tf-bj-key-end)
                :waitMs tf-bj-wait :responseMs tf-bj-response :gapMs tf-bj-gap
                :collections cycles :gcMs gc)
          tf-bj-samples)
    (run-at-time 0 nil (if (eq tf-bj-stage 'reuse) #'tf-bj-finish #'tf-bj-next))))

(defun tf-bj-reply (original &rest args)
  "計入 ORIGINAL 處理 ARGS 的各次回覆，最後一筆含重繪。"
  (condition-case failure
      (let ((begin (current-time)) done end)
        (apply original args)
        (setq done (not (traceforge-lsp-query-active-p)))
        (when done (redisplay t))
        (setq end (current-time))
        (cl-incf tf-bj-requests)
        (cl-incf tf-bj-wait (tf-bj-ms tf-bj-end begin))
        (cl-incf tf-bj-response (tf-bj-ms begin end))
        (cond
         ((not done) (setq tf-bj-end end))
         ((eq tf-bj-stage 'mixed) (tf-bj-mixed-record (nth 1 args)))
         (t (tf-bj-jump-record end))))
    ((error quit) (tf-bj-finish (error-message-string failure)))))

(defun tf-bj-request (original &rest args)
  "只累計 ORIGINAL 以 ARGS 發出的補全查詢。"
  (if (not (eq (nth 1 args) :textDocument/completion)) (apply original args)
    (let ((start (current-time)))
      (cl-incf tf-bj-requests)
      (prog1 (apply original args)
        (cl-incf tf-bj-wait (tf-bj-ms start (current-time)))))))

(defun tf-bj-method (candidate)
  "取出 CANDIDATE 的方法名稱，不計參數與回傳型別。"
  (car (split-string (substring-no-properties candidate) "(")))

(defun tf-bj-check (index)
  "核對輸入內容、目前焦點、候選及選取的 INDEX。取消時清單應已隱藏。"
  (let ((text (if (memq tf-bj-stage '(type cancel)) "x.gro" "x.gr")))
    (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
                 (eq (current-buffer) (window-buffer)) (frame-focus-state)
                 (eolp) (looking-back (regexp-quote text) (line-beginning-position))
                 (eq (frame-visible-p company-childframe--frame) (and index t))
                 (equal (sort (mapcar #'tf-bj-method company-candidates) #'string<)
                        (and index tf-bj-labels))
                 (or (not index) (= index company-selection)))
      (error "編輯區或候選不符 %s，預期選取 %S" tf-bj-stage index)))
  (when (and (memq tf-bj-stage '(firstManual firstAuto)) (zerop tf-bj-requests))
    (error "首次補全沒有發出查詢")))

(defun tf-bj-record (index)
  "記錄從派送按鍵到重繪完成的時間，再核對 INDEX。"
  (redisplay t)
  (let ((elapsed (tf-bj-ms tf-bj-start (current-time))))
    (push (list :group (symbol-name tf-bj-stage) :elapsedMs elapsed
                :candidates (length company-candidates)
                :waitMs tf-bj-wait :requests tf-bj-requests
                :collections (- gcs-done tf-bj-cycles)
                :gcMs (* 1000.0 (- gc-elapsed tf-bj-gc)))
          tf-bj-samples))
  (tf-bj-check index))

(defun tf-bj-start-key (stage)
  "開始量測 STAGE 的按鍵。"
  (setq tf-bj-stage stage tf-bj-wait 0 tf-bj-requests 0
        tf-bj-cycles gcs-done tf-bj-gc gc-elapsed tf-bj-start (current-time)))

(defun tf-bj-begin ()
  "在診斷就緒時核對模式、位元組碼與按鍵後開始操作。"
  (unless (and (equal emacs-version "31.1") (eq major-mode 'java-mode)
               (byte-code-function-p (symbol-function 'traceforge-code-complete))
               (not (or (featurep 'company) (featurep 'posframe) (featurep 'traceforge-completion)))
               (eq (key-binding tf-bj-manual-key) #'traceforge-code-complete))
    (error "工作台或補全狀態不符"))
  (goto-char (point-min))
  (if (member tf-bj-kind '("navigation" "mixed"))
      (progn
        (advice-add 'traceforge-lsp-query--finish :around #'tf-bj-reply)
        (setq tf-bj-source (current-buffer))
        (tf-bj-jump (if (equal tf-bj-kind "mixed") 'mixed 'definition)))
    (search-forward "x.gr")
    (redisplay t)
    (advice-add 'jsonrpc-request :around #'tf-bj-request)
    (tf-input-run (make-tf-input :begin #'tf-bj-start-key :record #'tf-bj-record
                                 :finish #'tf-bj-finish)
                  (equal tf-bj-kind "auto") (if (equal tf-bj-kind "auto") ?r ?o))))

(defun tf-bj-ready-p ()
  "記錄首次觀測到 Eglot 接管與型別診斷的時間。"
  (when (and (featurep 'traceforge-java-lsp) (eglot-managed-p))
    (unless tf-bj-ready
      (setq tf-bj-ready (tf-bj-ms tf-bj-origin (current-time))
            tf-bj-java (process-id (jsonrpc--process (traceforge-lsp-server)))))
    (seq-some (lambda (diag) (string-search "16777233" (flymake-diagnostic-text diag)))
              (flymake-diagnostics))))

(defun tf-bj-poll ()
  "診斷出現後結束啟動取樣，等候編輯區取得焦點。"
  (condition-case failure
      (progn
        (set-buffer (window-buffer (traceforge-workbench-editor-window)))
        (when (and (not tf-bj-diag) (tf-bj-ready-p))
          (setq tf-bj-diag (tf-bj-ms tf-bj-origin (current-time)))
          (tf-bj-start-stop))
        (if (and tf-bj-diag (frame-focus-state)
                 (eq (selected-window) (traceforge-workbench-editor-window)))
            (tf-bj-begin)
          (run-at-time 0.025 nil #'tf-bj-poll)))
    ((error quit) (tf-bj-finish (error-message-string failure)))))

(defun tf-bj-start-stop ()
  "記下啟動或閒置期間的最長間隔與回收量。"
  (tf-bj-stop)
  (setq tf-bj-start-gap tf-bj-gap
        tf-bj-start-cycles (- gcs-done tf-bj-cycles)
        tf-bj-start-gc (* 1000.0 (- gc-elapsed tf-bj-gc))))

(defun tf-bj-idle ()
  "在不啟用語言服務的工作台量測一秒閒置間隔。"
  (tf-bj-observe)
  (run-at-time 1 nil (lambda () (tf-bj-start-stop) (tf-bj-finish))))

(defun tf-bj-init ()
  "在服務啟動前發布行程編號，安排各階段的取樣。"
  (tf-bj-write (concat tf-bj-report ".pid") (number-to-string (emacs-pid)))
  (if (equal tf-bj-kind "idle")
      (run-at-time 0.5 nil #'tf-bj-idle)
    (tf-bj-observe)
    (setq tf-bj-origin tf-bj-last)
    (run-at-time 0.025 nil #'tf-bj-poll)))

(advice-add 'traceforge-launch--services :before #'tf-bj-init)
(run-at-time 120 nil (lambda () (tf-bj-finish (format "量測逾時 %s" tf-bj-stage))))
