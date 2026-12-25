;;; benchmark-optimize-imports.el --- 量測 Ctrl+Alt+O 的同步操作 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-optimize-imports.md
(require 'json)
(require 'cl-lib)

(defconst tfoi-base (file-name-as-directory (getenv "TF_IMPORTS_LAB")) "本次工作目錄。")
(defconst tfoi-root (expand-file-name "sample/" tfoi-base) "受信任的合成專案。")
(defconst tfoi-go (equal (getenv "TF_IMPORTS_CASE") "go") "使用 Go 樣本。")
(defconst tfoi-check (if tfoi-go 'traceforge-imports-go-check 'traceforge-imports-java-check)
  "本輪使用的語言檢查。")
(defconst tfoi-note "// 未存草稿\n" "操作前在正文最後插入的文字。")
(defvar tfoi-source nil "本輪的來源分頁。")
(defvar tfoi-samples nil "各區間的紀錄，最新的在前。")
(defvar tfoi-paths nil "本輪核對的載入位置。")
(defvar tfoi-wait nil "上次按鍵、回覆或重查結束的時間。")
(defvar tfoi-messages nil "單次輸出中解碼的訊息類別。")
(defvar tfoi-pending nil "最近一次檢查仍待確認的項目數。")
(defvar tfoi-count nil "服務回覆的修改數。")
(defvar tfoi-resolved nil "本輪是否收到解析回覆。")
(defvar tfoi-notice nil "操作結束時的提示。")
(defvar tfoi-recording nil "是否在整理與同步的計時範圍內。")

(defun tfoi-stamp ()
  "以相同基準記錄時間及已發生的記憶體回收。"
  (list (current-time) gcs-done gc-elapsed))

(defun tfoi-sample (label start)
  "回傳 LABEL 自 START 至今的毫秒數、記憶體回收次數及其耗時。"
  (list :name label :ms (* 1000.0 (float-time (time-subtract (current-time) (car start))))
        :gcCount (- gcs-done (cadr start)) :gcMs (* 1000.0 (- gc-elapsed (nth 2 start)))))

(defun tfoi-log (label start)
  "記錄 LABEL 從 START 開始的樣本。"
  (push (tfoi-sample label start) tfoi-samples))

(defun tfoi-painted (label start)
  "自 START 計時到要求重繪後，記為 LABEL。鍵盤巨集執行中不會重繪。"
  (redisplay t)
  (tfoi-log label start))

(defun tfoi-core ()
  "核對所有核心來自本次工作台的位元組快取。"
  (let ((cache (expand-file-name "cache/byte-code/" user-emacs-directory)))
    (unless (and (= (length traceforge-launch--modules) 24)
                 (string-suffix-p ".elc" (symbol-file 'traceforge-code-optimize-imports 'defun)))
      (error "程式開發入口未使用核心快取"))
    (dolist (file traceforge-launch--modules)
      (unless (seq-some (lambda (entry)
                          (let ((path (car entry)))
                            (and (stringp path) (string-prefix-p cache path t)
                                 (string-suffix-p (concat "/" file "c") path)
                                 (push path tfoi-paths))))
                        load-history)
        (error "核心載入來源有誤 %s" file)))))

(defun tfoi-lazy ()
  "核對實際執行的整理匯入相關函式均來自指定的原始碼目錄。"
  (pcase-dolist (`(,fn . ,module)
                 `((,tfoi-check . ,(if tfoi-go "imports-go" "imports-java"))
                   (traceforge-optimize-imports-start . "optimize-imports")
                   (traceforge-edit-batch-replay . "edit-batch")
                   (traceforge-edit-response-parse . "edit-response")
                   (traceforge-edit-targets-prepare . "edit-targets")
                   (traceforge-edit-paths-check . "edit-paths")
                   (traceforge-workspace-edit-source . "workspace-edit")))
    (let ((file (expand-file-name (concat "traceforge-" module ".el") traceforge-lsp-directory)))
      (unless (file-equal-p file (symbol-file fn 'defun)) (error "載入來源不符 %s" fn))
      (cl-pushnew file tfoi-paths :test #'equal))))

(defun tfoi-category (packet)
  "依 PACKET 的方法或要求編號區分診斷、整理回覆與其他訊息。"
  (let ((method (plist-get packet :method))
        (job traceforge-lsp-query--pending))
    (cond
     ((equal method "textDocument/publishDiagnostics") "diagnostics")
     ((and (not method) job (plist-get packet :id)
           (equal (plist-get packet :id) (traceforge-query-id job))) "action")
     (t "other"))))

(defun tfoi-decoded (packet)
  "只記錄本次輸出中已完整解碼的 PACKET，原樣回傳。"
  (when tfoi-recording (push (tfoi-category packet) tfoi-messages))
  packet)

(defun tfoi-filter (original proc string)
  "計時 ORIGINAL 處理 PROC 的 STRING，沒有完整訊息時標為片段。"
  (if (not tfoi-recording) (funcall original proc string)
    (let ((start (tfoi-stamp)) tfoi-messages)
      (unwind-protect (funcall original proc string)
        (push (append (tfoi-sample "filter" start)
                      (list :packets (vconcat (or (nreverse tfoi-messages) '("partial")))))
              tfoi-samples)))))

(defun tfoi-receive (original conn packet)
  "計時 ORIGINAL 在 CONN 分派 PACKET 的時間。Emacs 31 另排程此步。"
  (if (not tfoi-recording) (funcall original conn packet)
    (let ((start (tfoi-stamp)) (kind (tfoi-category packet)))
      (unwind-protect (funcall original conn packet)
        (push (append (tfoi-sample "receive" start) (list :packet kind)) tfoi-samples)))))

(defun tfoi-sync (original)
  "計時 ORIGINAL 同步來源的實際修改。"
  (if (not (and tfoi-recording (eq tfoi-source (current-buffer)) eglot--recent-changes))
      (funcall original)
    (let ((start (tfoi-stamp)))
      (unwind-protect (funcall original)
        (tfoi-log "sync" start)))))

(defun tfoi-delivery (label invoke)
  "分開記錄等待和執行 INVOKE 至重繪的時間，使用 LABEL 區分交付與重查。"
  (unless (and tfoi-wait (not executing-kbd-macro)) (error "回覆時序不符"))
  (tfoi-log "wait" tfoi-wait)
  (let ((start (tfoi-stamp)))
    (unwind-protect (funcall invoke)
      (redisplay t)
      (push (append (tfoi-sample label start) (list :pending tfoi-pending)) tfoi-samples)
      (setq tfoi-wait (tfoi-stamp)))))

(defun tfoi-reply (original job raw reason)
  "量測 ORIGINAL 交付 JOB 的 RAW 或 REASON，從回覆計算修改筆數。"
  (if (not tfoi-recording) (funcall original job raw reason)
    (tfoi-delivery
     "reply"
     (lambda ()
       (let* ((item (if (vectorp raw) (and (length= raw 1) (aref raw 0)) raw))
              (edit (plist-get item :edit))
              (document (elt (plist-get edit :documentChanges) 0)))
         (unless (vectorp raw) (setq tfoi-resolved t))
         (when edit
           (setq tfoi-count (length (or (plist-get document :edits) (cadr (plist-get edit :changes)))))))
       (funcall original job raw reason)))))

(defun tfoi-retry (original job)
  "計時 ORIGINAL 重查 JOB 到重繪的完整區間，包含可能的套用。"
  (tfoi-delivery "retry" (lambda () (funcall original job))))

(defun tfoi-guard (original preview)
  "計時 ORIGINAL 檢查 PREVIEW，另記待確認筆數。"
  (let* ((start (tfoi-stamp)) (result (funcall original preview)))
    (tfoi-log "guard" start)
    (setq tfoi-pending (length (plist-get result :pending)))
    result))

(defun tfoi-preview (original document)
  "計時 ORIGINAL 在副本預覽 DOCUMENT。"
  (let ((start (tfoi-stamp)))
    (unwind-protect (funcall original document) (tfoi-log "preview" start))))

(defun tfoi-apply (original job added)
  "計時 ORIGINAL 套用 JOB 與回報新增項目 ADDED。"
  (let ((start (tfoi-stamp)))
    (unwind-protect (funcall original job added) (tfoi-log "apply" start))))

(defun tfoi-finish (_job notice)
  "保留整理結果 NOTICE，供核對修改筆數。"
  (setq tfoi-notice notice))

(defun tfoi-observe ()
  "逐項記錄首次按鍵至最後同步的處理時間。"
  (advice-add 'jsonrpc--json-read :filter-return #'tfoi-decoded)
  (advice-add 'jsonrpc--process-filter :around #'tfoi-filter)
  (advice-add 'jsonrpc-connection-receive :around #'tfoi-receive)
  (advice-add 'eglot--signal-textDocument/didChange :around #'tfoi-sync)
  (advice-add 'traceforge-lsp-query--finish :around #'tfoi-reply)
  (advice-add 'traceforge-optimize-imports--retry :around #'tfoi-retry)
  (advice-add 'traceforge-optimize-imports--finish :before #'tfoi-finish)
  (advice-add 'traceforge-optimize-imports--apply :around #'tfoi-apply)
  (advice-add 'traceforge-edit-batch-preview :around #'tfoi-preview)
  (advice-add tfoi-check :around #'tfoi-guard))

(defun tfoi-await (seconds ready)
  "等候 READY，最多 SECONDS 秒。"
  (let ((end (+ (float-time) seconds)))
    (while (and (< (float-time) end) (not (funcall ready)))
      (accept-process-output nil 0.02))
    (unless (funcall ready) (error "等待逾時 %s" ready))))

(defun tfoi-unused ()
  "Go 來源是否已有同一版本的 199 筆未使用診斷。"
  (= 199 (cl-loop for diag in (flymake-diagnostics)
                  for data = (flymake-diagnostic-data diag)
                  for raw = (alist-get 'eglot-lsp-diag data)
                  count (and (eq (flymake-diagnostic-backend diag) #'eglot-flymake-backend)
                             (equal eglot--docver (alist-get 'eglot--doc-version data))
                             (equal (plist-get raw :code) "UnusedImport")
                             (equal (plist-get raw :source) "compiler")))))

(defun tfoi-java-ready ()
  "確認 JDT LS 能定位 C001，且沒有來源錯誤。"
  (save-excursion
    (goto-char (point-max))
    (search-backward "C001 item")
    (let* ((result (jsonrpc-request (traceforge-lsp-server) :textDocument/definition
                                    (eglot--TextDocumentPositionParams) :timeout 20))
           (target (if (vectorp result) (elt result 0) result))
           (uri (or (plist-get target :uri) (plist-get target :targetUri))))
      (unless (and uri (file-equal-p (eglot-uri-to-path uri) (expand-file-name "data/C001.java" tfoi-root)))
        (error "無法定位 C001 %S" result))))
  (when (seq-some (lambda (diag) (memq (flymake-diagnostic-type diag) '(:error eglot-error))) (flymake-diagnostics))
    (error "Java 來源仍有錯誤")))

(defun tfoi-ready ()
  "確認文件就緒，另等六秒再核對一次。"
  (let ((start (tfoi-stamp)))
    (tfoi-await 90 (lambda () (and (not (stringp (traceforge-lsp-server))) (eglot-managed-p))))
    (if tfoi-go (tfoi-await 60 #'tfoi-unused) (tfoi-java-ready))
    (tfoi-log "ready" start))
  (let ((until (+ (float-time) 6)))
    (while (< (float-time) until) (accept-process-output nil 0.05)))
  (if tfoi-go
      (unless (tfoi-unused) (error "缺少未使用診斷"))
    (tfoi-java-ready)))

(defun tfoi-command (name keys)
  "計時 KEYS 到重繪，記為 NAME。"
  (let ((start (tfoi-stamp)))
    (unwind-protect (execute-kbd-macro keys)
      (tfoi-painted name start))))

(defun tfoi-run-action ()
  "量測首次整理與最後一次文件同步。"
  (let ((tfoi-recording t))
    (tfoi-command "request" (kbd "C-M-o"))
    (setq tfoi-wait (tfoi-stamp))
    (unless (traceforge-optimize-imports-active-p) (error "未送出整理要求"))
    (tfoi-await 35 (lambda () (not (traceforge-optimize-imports-active-p))))
    (when eglot--recent-changes (eglot--signal-textDocument/didChange))
    (when (or eglot--recent-changes (traceforge-lsp-query-active-p))
      (error "仍有待同步內容或查詢")))
  (unless (and tfoi-count (> tfoi-count 0) tfoi-notice
               (string-search (format "修改 %d 處" tfoi-count) tfoi-notice))
    (error "回覆 %s 筆與提示不符 %s" tfoi-count tfoi-notice))
  (dolist (name '("reply" "filter" "receive" "guard" "preview" "apply" "sync"))
    (unless (seq-some (lambda (item) (equal name (plist-get item :name))) tfoi-samples)
      (error "未記錄 %s" name))))

(defun tfoi-text (expected)
  "比對完整文字 EXPECTED 與焦點。"
  (unless (and (eq (current-buffer) tfoi-source)
               (eq (selected-window) (traceforge-workbench-editor-window))
               (eq (window-buffer) tfoi-source)
               (equal expected (buffer-substring-no-properties (point-min) (point-max))))
    (error "焦點或全文不符，長度 %d，預期 %d，開頭 %S" (buffer-size) (length expected)
           (buffer-substring-no-properties 1 (min (point-max) 120)))))

(defun tfoi-verify (disk cursor)
  "檢查全文、距結尾 CURSOR 的選區、復原重做與磁碟原文 DISK。"
  (let ((draft (concat disk tfoi-note))
        (file buffer-file-name)
        (after (concat (if tfoi-go
                           "package main\n\nimport (\n\t\"example.invalid/imports/p001\"\n)\n\nfunc main() { println(p001.N) }\n"
                         "import data.C001;\n\npublic class Main { C001 item; }\n")
                       tfoi-note)))
    (tfoi-text after)
    (unless (and (buffer-modified-p) (use-region-p) (= (point) (- (point-max) cursor))
                 (= (mark) (+ (point) 4)))
      (error "選區位置或分頁狀態不符"))
    (tfoi-command "undo" (kbd "C-z"))
    (tfoi-text draft)
    (tfoi-command "redo" (kbd "C-S-z"))
    (tfoi-text after)
    (tfoi-command "undoAgain" (kbd "C-z"))
    (tfoi-text draft)
    (unless (equal disk (with-temp-buffer (insert-file-contents file) (buffer-string)))
      (error "磁碟原文改變"))))

(defun tfoi-run ()
  "在獨立工作台執行一輪整理，使用含未儲存註解的草稿。"
  (setq tfoi-source (window-buffer (selected-window)))
  (set-buffer tfoi-source)
  (unless (and (display-graphic-p) (traceforge-trust-ui-session)
               (file-equal-p (traceforge-workbench-root) tfoi-root)
               (file-equal-p buffer-file-name (expand-file-name (if tfoi-go "main.go" "Main.java") tfoi-root))
               (eq major-mode (if tfoi-go 'go-mode 'java-mode))
               (= 200 (count-matches (if tfoi-go "^\t\"example.invalid/" "^import data\\.") 1 (point-max)))
               (eq (key-binding (kbd "C-M-o")) #'traceforge-code-optimize-imports)
               (not (seq-some #'featurep '(traceforge-optimize-imports traceforge-imports-java
                                          traceforge-imports-go))))
    (error "隔離專案或整理初始狀態不符"))
  (tfoi-core)
  (tfoi-ready)
  (tfoi-observe)
  (let ((disk (buffer-string)))
    (goto-char (point-max))
    (insert tfoi-note)
    (undo-boundary)
    (search-backward (if tfoi-go "p001.N" "C001 item"))
    (push-mark (+ (point) 4) t t)
    (redisplay t)
    (let ((cursor (- (point-max) (point))))
      (tfoi-run-action)
      (tfoi-verify disk cursor)))
  (tfoi-lazy))

(defun tfoi-main ()
  "保存結果或錯誤並結束本次量測程序。"
  (let* ((coding-system-for-write 'utf-8-unix)
         (failure (condition-case err (progn (tfoi-run) nil)
                    ((error quit) (error-message-string err))))
         (result (list :error failure :rows
                       (vector (list :edits tfoi-count :notice tfoi-notice
                                     :resolve (or tfoi-resolved :json-false)
                                     :samples (vconcat (nreverse tfoi-samples))))
                        :paths (vconcat tfoi-paths))))
    (write-region (json-encode result) nil (expand-file-name "samples.json" tfoi-base) nil 'silent)
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (expand-file-name "messages.txt" tfoi-base) nil 'silent))
    (traceforge-lsp-mode -1)
    (kill-emacs (if (plist-get result :error) 1 0))))

(add-hook 'window-setup-hook #'tfoi-main 95)
;;; benchmark-optimize-imports.el ends here
