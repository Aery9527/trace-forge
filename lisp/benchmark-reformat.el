;;; benchmark-reformat.el --- 量測 Ctrl+Alt+L 的同步操作 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-reformat.md
(require 'json)
(require 'cl-lib)

(defconst tfrp-base (file-name-as-directory (getenv "TF_FORMAT_LAB")) "本次工作目錄。")
(defconst tfrp-root (expand-file-name "sample/" tfrp-base) "受信任的合成專案。")
(defconst tfrp-kind (getenv "TF_FORMAT_CASE") "模擬服務或實際語言。")
(defconst tfrp-real (not (equal tfrp-kind "mock")) "使用真實服務。")
(defconst tfrp-go (equal tfrp-kind "go") "使用 Go 樣本。")
(defvar tfrp-source nil "唯一來源分頁。")
(defvar tfrp-original nil "未修改的文件。")
(defvar tfrp-samples nil "本輪區間，最新的在前。")
(defvar tfrp-reply nil "本輪合成查詢的回呼函式。")
(defvar tfrp-waiting nil "按鍵與重繪完成後的時間。")
(defvar tfrp-edits nil "本輪收到的修改筆數。")
(defvar tfrp-synced nil "是否已送出套用後的修改。")
(defvar tfrp-recording nil "量測真實回覆與傳送期間。")
(defvar tfrp-paths nil "已核對的核心與延後載入模組路徑。")

(defun tfrp-stamp ()
  "以相同基準記錄時間及已發生的記憶體回收。"
  (list (current-time) gcs-done gc-elapsed))

(defun tfrp-sample (label start)
  "回傳 LABEL 自 START 至今的毫秒數、記憶體回收次數及其耗時。"
  (list :name label :ms (* 1000.0 (float-time (time-subtract (current-time) (car start))))
        :gcCount (- gcs-done (cadr start)) :gcMs (* 1000.0 (- gc-elapsed (nth 2 start)))))

(defun tfrp-log (label start)
  "記錄 LABEL 從 START 開始的樣本。"
  (push (tfrp-sample label start) tfrp-samples))

(defun tfrp-painted (label start)
  "自 START 計時到要求重繪後，記為 LABEL。鍵盤巨集執行中不會重繪。"
  (redisplay t)
  (tfrp-log label start))

(defvar tfrp-history nil "本輪操作後的復原清單統計。")
(defvar tfrp-phase nil "本輪目前的操作。")
(defvar tfrp-head nil "格式化群組首節點的識別值，不保留清單。")
(defvar tfrp-rows nil "本程序已完成或失敗的各輪。")

(defun tfrp-history ()
  "在計時以外估算復原清單表層和每筆第一個數對大小，加上刪除文字的位元組。"
  (let ((nodes 0) (groups 0) (bytes 0) (tail buffer-undo-list) first found)
    (while (consp tail)
      (let ((entry (car tail)))
        (cl-incf nodes)
        (cl-incf bytes 16)
        (when (and entry (not first))
          (cl-incf groups)
          (unless tfrp-head (setq tfrp-head (sxhash-eq tail)))
          (when (= (sxhash-eq tail) tfrp-head) (setq found t)))
        (setq first entry)
        (when (consp entry) (cl-incf bytes (+ 16 (if (stringp (car entry)) (string-bytes (car entry)) 0)))))
      (setq tail (cdr tail)))
    (push (list :phase tfrp-phase :nodes nodes :groups groups :bytes bytes
                :format (if found t :json-false) :gc gcs-done
                :limits (vector undo-limit undo-strong-limit undo-outer-limit))
          tfrp-history)))

(defun tfrp-command (label keys)
  "量測 KEYS 到重繪，記為 LABEL。"
  (setq tfrp-phase label)
  (let ((start (tfrp-stamp)))
    (unwind-protect (execute-kbd-macro keys)
      (tfrp-painted label start)
      (unless (equal label "request") (tfrp-history)))))

(defun tfrp-core ()
  "核對所有核心來自本次工作台的位元組快取。"
  (let ((cache (expand-file-name "cache/byte-code/" user-emacs-directory)))
    (unless (and (= (length traceforge-launch--modules) 24)
                 (string-suffix-p ".elc" (symbol-file 'traceforge-code-reformat 'defun)))
      (error "程式開發入口未使用核心快取"))
    (dolist (file traceforge-launch--modules)
      (unless (seq-some (lambda (entry)
                          (let ((path (car entry)))
                            (and (stringp path) (string-prefix-p cache path t)
                                 (string-suffix-p (concat "/" file "c") path)
                                 (push path tfrp-paths))))
                        load-history)
        (error "核心載入來源有誤 %s" file)))))

(defun tfrp-lazy ()
  "核對實際執行的格式化相關函式均來自指定的原始碼目錄。"
  (pcase-dolist (`(,fn . ,module)
                 '((traceforge-reformat-start . "reformat")
                   (traceforge-edit-batch-replay . "edit-batch")
                   (traceforge-edit-response-parse . "edit-response")
                   (traceforge-edit-targets-prepare . "edit-targets")
                   (traceforge-edit-paths-check . "edit-paths")
                   (traceforge-workspace-edit-source . "workspace-edit")))
    (let ((file (expand-file-name (concat "traceforge-" module ".el") traceforge-lsp-directory)))
      (unless (file-equal-p file (symbol-file fn 'defun)) (error "載入來源不符 %s" fn))
      (cl-pushnew file tfrp-paths :test #'equal))))

(defun tfrp-result (original job raw reason)
  "在 ORIGINAL 交付 JOB 的 RAW 或 REASON 前後量測一次，含重繪。"
  (unless (and tfrp-waiting (not executing-kbd-macro) (vectorp raw) (null reason))
    (error "回覆時序或內容不符 %s" reason))
  (tfrp-log "wait" tfrp-waiting)
  (setq tfrp-edits (length raw) tfrp-waiting nil)
  (let ((start (tfrp-stamp)))
    (prog1 (funcall original job raw reason)
      (tfrp-painted "apply" start))))

(defun tfrp-filter (original proc string)
  "量測 ORIGINAL 接收 PROC 一次輸出 STRING 的時間，含解碼與排程。"
  (if (not tfrp-recording) (funcall original proc string)
    (let ((start (tfrp-stamp)))
      (prog1 (funcall original proc string) (tfrp-log "filter" start)))))

(defun tfrp-sync (original)
  "量測 ORIGINAL 將套用結果送回服務，確認待送文字已清空。"
  (if (not (and tfrp-recording tfrp-edits (eq (current-buffer) tfrp-source)
                eglot--recent-changes))
      (funcall original)
    (let ((start (tfrp-stamp)))
      (prog1 (funcall original)
        (tfrp-log "sync" start)
        (setq tfrp-synced (null eglot--recent-changes))))))

(defun tfrp-mock (range)
  "依 RANGE 產生全檔或從第二行開始的插入縮排清單。"
  (vconcat
   (cl-loop for line from (if range 1 0) below 2000
            for pos = (list :line line :character 0)
            collect (list :range (list :start pos :end pos) :newText "    "))))

(defun tfrp-send (_server method params &rest options)
  "確認 METHOD 和 PARAMS 的格式化範圍，保存 OPTIONS 的接收函式。"
  (let ((range (use-region-p)))
    (unless (and (not tfrp-reply)
                 (eq method (if range :textDocument/rangeFormatting :textDocument/formatting))
                 (equal (plist-get params :range)
                        (and range (eglot-region-range (region-beginning) (1- (region-end))))))
      (error "格式化要求或選區錯誤"))
    (setq tfrp-reply (plist-get options :success-fn))
    '(1)))

(defun tfrp-await (seconds ready)
  "等候 READY，最多 SECONDS 秒。"
  (let ((end (+ (float-time) seconds)))
    (while (and (< (float-time) end) (not (funcall ready)))
      (accept-process-output nil 0.02))
    (unless (funcall ready) (error "等待逾時 %s" ready))))

(defun tfrp-deliver (raw)
  "鍵盤巨集結束後交付合成的 RAW，或處理真實回覆及同步。"
  (setq tfrp-waiting (tfrp-stamp))
  (unless (traceforge-reformat-active-p) (error "未送出格式化要求"))
  (if raw (with-temp-buffer (funcall tfrp-reply raw))
    (tfrp-await 35 (lambda () (not (traceforge-reformat-active-p))))
    (unless tfrp-synced (eglot--signal-textDocument/didChange))
    (unless (and tfrp-synced (seq-some (lambda (row) (equal "filter" (plist-get row :name)))
                                         tfrp-samples))
      (error "沒有收到訊息或送出同步通知"))))

(defun tfrp-expected (range)
  "按樣本語言及 RANGE 生成包含結尾換行的完整預期結果。"
  (let ((prefix (if tfrp-go "\t" "    "))
        (start (if range (1+ (string-search "\n" tfrp-original)) 0)))
    (concat (substring tfrp-original 0 start)
            (replace-regexp-in-string
             (if tfrp-go "^println" "^int")
             (lambda (text) (concat prefix text)) tfrp-original t t nil start))))

(defun tfrp-start (range)
  "重設來源視窗，RANGE 為真時從第二行選到檔尾。"
  (when (or (traceforge-lsp-query-active-p)
            (and (featurep 'traceforge-reformat) (traceforge-reformat-active-p)))
    (error "尚有未結束的查詢"))
  (deactivate-mark)
  (goto-char (point-min))
  (forward-line (cond (range 1) (tfrp-go 3) (tfrp-real 1) (t 0)))
  (when range (push-mark (point-max) t t))
  (set-window-start (selected-window) 1)
  (redisplay t))

(defun tfrp-text (expected)
  "比對完整文字 EXPECTED 與焦點。"
  (unless (and (eq (current-buffer) tfrp-source)
               (eq (selected-window) (traceforge-workbench-editor-window))
               (eq (window-buffer) tfrp-source)
               (equal expected (buffer-substring-no-properties (point-min) (point-max))))
    (error "焦點或全文不符，長度 %d，預期 %d" (buffer-size) (length expected))))

(defun tfrp-verify (range before)
  "核對 RANGE 選區或原游標 BEFORE 的位置、畫面、全文與復原。"
  (let ((expected (tfrp-expected range)) (file buffer-file-name))
    (tfrp-text expected)
    (unless (and (buffer-modified-p) (= (window-start) 1)
                 (not (traceforge-lsp-query-active-p)) (not (traceforge-reformat-active-p))
                 (if tfrp-real (> tfrp-edits 0) (= tfrp-edits (if range 1999 2000)))
                 (if range (and (use-region-p) (= (point) before) (= (mark) (point-max)))
                   (and (not (use-region-p)) (= (point) (+ before (if tfrp-go 1 4))))))
      (error "位置或操作不符，修改 %S，游標 %d，選到 %S，視窗 %d"
             tfrp-edits (point) (and (use-region-p) (mark)) (window-start)))
    (tfrp-command "undo" (kbd "C-z"))
    (tfrp-text tfrp-original)
    (tfrp-command "redo" (kbd "C-S-z"))
    (tfrp-text expected)
    (tfrp-command "undoAgain" (kbd "C-z"))
    (tfrp-text tfrp-original)
    (unless (equal tfrp-original (with-temp-buffer (insert-file-contents file) (buffer-string)))
      (error "磁碟原文已改變"))))

(defun tfrp-round (raw range)
  "量測一次格式化，RAW 為模擬回覆，RANGE 指定選段。失敗時仍保留當輪證據。"
  (let ((tfrp-phase "prepare") (tfrp-recording tfrp-real)
        tfrp-samples tfrp-reply tfrp-edits tfrp-synced tfrp-head tfrp-history failure)
    (condition-case err
        (progn
          (tfrp-start range)
          (let ((before (point)))
            (tfrp-command "request" (kbd "C-M-l"))
            (setq tfrp-phase "reply")
            (tfrp-deliver raw)
            (setq tfrp-recording nil tfrp-phase "apply")
            (tfrp-history)
            (tfrp-verify range before)))
      ((error quit) (setq failure (error-message-string err))))
    (push (list :range (if range t :json-false) :edits tfrp-edits
                :status (if failure "failed" "ok") :error failure :phase tfrp-phase
                :history (vconcat (nreverse tfrp-history))
                :samples (vconcat (nreverse tfrp-samples))) tfrp-rows)
    (when failure (error "%s" failure))))

(defun tfrp-synthetic ()
  "模擬整份文件和選段各五輪。"
  (require 'eglot)
  (setq-local eglot--docver 0 eglot-current-linepos-function #'eglot-utf-16-linepos
              eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos)
  (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () 'sample))
            ((symbol-function 'eglot-server-capable) (lambda (_) t))
            ((symbol-function 'eglot--managed-buffers) (lambda (_) nil))
            ((symbol-function 'jsonrpc-running-p) (lambda (_) t))
            ((symbol-function 'jsonrpc-async-request) #'tfrp-send))
    (let ((full (tfrp-mock nil)) (range (tfrp-mock t)))
      (dotimes (_ 5) (tfrp-round full nil))
      (dotimes (_ 5) (tfrp-round range t)))))

(defun tfrp-service ()
  "等候實際服務接管後另等六秒，量測一次全檔格式化。"
  (tfrp-await 90 (lambda () (not (stringp (traceforge-lsp-server)))))
  (let ((end (+ (float-time) 6)))
    (while (< (float-time) end) (accept-process-output nil 0.05)))
  (advice-add 'jsonrpc--process-filter :around #'tfrp-filter)
  (advice-add 'eglot--signal-textDocument/didChange :around #'tfrp-sync)
  (tfrp-round nil nil))

(defun tfrp-run ()
  "檢查新程序的隔離工作台、語言與啟動狀態，回傳量測值。"
  (setq tfrp-source (window-buffer (selected-window)))
  (set-buffer tfrp-source)
  (unless (and (display-graphic-p) (traceforge-trust-ui-session)
               (file-equal-p (traceforge-workbench-root) tfrp-root)
               (file-equal-p buffer-file-name (expand-file-name (if tfrp-go "main.go" "Main.java") tfrp-root))
               (eq major-mode (if tfrp-go 'go-mode 'java-mode))
               (= (count-lines (point-min) (point-max)) 2000)
               (eq (key-binding (kbd "C-M-l")) #'traceforge-code-reformat)
               (not (featurep 'traceforge-reformat)))
    (error "隔離專案或格式化初始狀態不符"))
  (tfrp-core)
  (setq tfrp-original (buffer-string))
  (advice-add 'traceforge-lsp-query--finish :around #'tfrp-result)
  (if tfrp-real (tfrp-service) (tfrp-synthetic))
  (tfrp-lazy))

(defun tfrp-main ()
  "保存結果或錯誤並結束本次量測程序。"
  (let* ((coding-system-for-write 'utf-8-unix)
         (failure (condition-case err (progn (tfrp-run) nil)
                    ((error quit) (error-message-string err))))
         (result (list :error failure :rows (vconcat (nreverse tfrp-rows)) :paths (vconcat tfrp-paths))))
    (write-region (json-encode result) nil (expand-file-name "samples.json" tfrp-base) nil 'silent)
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (expand-file-name "messages.txt" tfrp-base) nil 'silent))
    (traceforge-lsp-mode -1)
    (kill-emacs (if (plist-get result :error) 1 0))))

(add-hook 'window-setup-hook #'tfrp-main 95)
;;; benchmark-reformat.el ends here
