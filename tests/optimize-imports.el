;;; code-mereology-leaf: lisp/sd-leaf-optimize-imports.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'eglot)
(require 'traceforge-workspace-edit)
(require 'traceforge-imports-go)
(require 'traceforge-imports-java)
(require 'traceforge-optimize-imports)

(defconst tf-oi-original "import java.util.Set;\n\nclass M { int value; }\n" "磁碟原文。")
(defvar tf-oi-source nil "來源分頁。")
(defvar tf-oi-server nil "目前的連線。")
(defvar tf-oi-session nil "目前的信任期間。")
(defvar tf-oi-requests nil "最新要求在前。")
(defvar tf-oi-canceled nil "撤銷的查詢。")
(defvar tf-oi-messages nil "本輪提示。")
(defvar tf-oi-capable t "模擬服務的整理匯入能力。")
(defvar tf-oi-sync nil "同步時執行的函式。")

(defun tf-oi-rpc (_server method params &rest options)
  "記錄 METHOD、PARAMS 與 OPTIONS。"
  (push (list method params options) tf-oi-requests)
  (list (length tf-oi-requests)))

(defun tf-oi-log (format &rest args)
  "保留以 FORMAT 與 ARGS 產生的提示。"
  (when format (push (apply #'format-message format args) tf-oi-messages)))

(defun tf-oi-message (part)
  "檢查提示中包含 PART。"
  (should (seq-some (lambda (text) (string-search part text)) tf-oi-messages)))

(defun tf-oi-setup (root)
  "只在 ROOT 內建立測試分頁。"
  (let ((file (expand-file-name "測試.txt" root)))
    (with-temp-file file (insert tf-oi-original))
    (setq tf-oi-source (find-file-noselect file)))
  (traceforge-workbench-start root tf-oi-source)
  (setq-local eglot--docver 1 eglot-current-linepos-function #'eglot-utf-16-linepos
              eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos
              major-mode 'java-mode)
  (goto-char (point-min))
  (search-forward "value")
  (backward-char 5)
  (redisplay t))

(defun tf-oi-clean (root)
  "清理 ROOT 和測試資源。"
  (advice-remove 'message #'tf-oi-log)
  (when (fboundp 'traceforge-optimize-imports-cancel) (traceforge-optimize-imports-cancel))
  (traceforge-lsp-query-cancel)
  (traceforge-workbench-stop)
  (when (buffer-live-p tf-oi-source)
    (with-current-buffer tf-oi-source (set-buffer-modified-p nil))
    (kill-buffer tf-oi-source))
  (delete-directory root t))

(defmacro tf-oi-test (&rest body)
  "在真實工作台執行 BODY，操控連線與非同步服務回覆。"
  (declare (indent 0))
  `(let ((root (file-name-as-directory (make-temp-file "tf-匯入 " t)))
         (tf-oi-server (list t)) (tf-oi-session (list t)) (tf-oi-capable '(:resolveProvider t))
         (transient-mark-mode t) tf-oi-source tf-oi-requests tf-oi-messages tf-oi-canceled tf-oi-sync)
     (cl-letf (((symbol-function 'traceforge-trust-ui-session) (lambda () tf-oi-session))
               ((symbol-function 'traceforge-lsp-server) (lambda () tf-oi-server))
               ((symbol-function 'eglot-server-capable) (lambda (_) tf-oi-capable))
               ((symbol-function 'eglot--managed-buffers) (lambda (_) (list tf-oi-source)))
               ((symbol-function 'eglot--signal-textDocument/didChange)
                (lambda () (when tf-oi-sync (funcall tf-oi-sync))))
               ((symbol-function 'jsonrpc-notify)
                (lambda (_ method _params) (push method tf-oi-canceled)))
               ((symbol-function 'jsonrpc-running-p) (lambda (_) t))
               ((symbol-function 'jsonrpc-async-request) #'tf-oi-rpc))
       (unwind-protect
           (progn
             (tf-oi-setup root)
             (advice-add 'message :before #'tf-oi-log)
             ,@body)
         (tf-oi-clean root)))))

(defun tf-oi-edit (from to text)
  "依文件位置 FROM 到 TO 建立使用 TEXT 的修改。"
  (list :range (eglot-region-range from to) :newText text))

(defun tf-oi-call (request key &rest values)
  "在無關緩衝區呼叫 REQUEST 的 KEY 並交付 VALUES。"
  (with-temp-buffer (apply (plist-get (nth 2 request) key) values)))

(defun tf-oi-reply (raw)
  "交付最新要求的 RAW。"
  (tf-oi-call (car tf-oi-requests) :success-fn raw))

(defun tf-oi-start ()
  "等待已送出的整理匯入要求。"
  (traceforge-optimize-imports-start)
  (should (traceforge-optimize-imports-active-p))
  (should tf-oi-requests)
  (tf-oi-message "Esc"))

(defun tf-oi-owned (fn)
  "判斷 FN 是否為整理匯入的具名掛鉤或計時器。"
  (and (symbolp fn) (string-prefix-p "traceforge-optimize-imports-" (symbol-name fn))))

(defun tf-oi-ended ()
  "確認已釋放編輯操作與查詢，焦點仍在來源。"
  (should-not (traceforge-optimize-imports-active-p))
  (should-not (traceforge-optimize-imports-cancel))
  (should-not (traceforge-lsp-query-active-p))
  (dolist (hook '(post-command-hook traceforge-trust-ui-session-hook traceforge-workbench-stop-hook))
    (should-not (seq-some #'tf-oi-owned (default-value hook))))
  (should-not (seq-some (lambda (timer) (tf-oi-owned (timer--function timer))) timer-list))
  (should (eq (current-buffer) tf-oi-source))
  (should (eq (selected-window) (traceforge-workbench-editor-window)))
  (traceforge-edit-targets-release (traceforge-edit-targets-begin)))

(defun tf-oi-state ()
  "記下原文、修改狀態、復原紀錄、選區和捲動。"
  (list (buffer-string) (buffer-chars-modified-tick) (buffer-modified-p)
        (copy-tree buffer-undo-list) (point) (and (use-region-p) (mark))
        (window-start) (window-hscroll)))

(defun tf-oi-reject (raw)
  "確認 RAW 不會造成部分修改或影響編輯狀態。"
  (let ((before (tf-oi-state)))
    (tf-oi-start)
    (setq tf-oi-messages nil)
    (tf-oi-reply raw)
    (tf-oi-ended)
    (should tf-oi-messages)
    (should (equal (tf-oi-state) before))))

(defun tf-oi-document (edits &optional uri version)
  "建立含有 EDITS 的文件，預設 URI 與 VERSION 對應目前分頁。"
  (list :textDocument (list :uri (or uri (eglot-path-to-uri buffer-file-name))
                            :version (or version eglot--docver))
        :edits edits))

(defun tf-oi-action (&optional edit)
  "建立單一動作，未指定 EDIT 時要求解析。"
  (append (list :title "整理" :kind "source.organizeImports" :data '(:id 7))
          (when edit (list :edit edit))))

(defun tf-oi-raw (&rest edits)
  "建立修改目前文件的 EDITS 回覆。"
  (vector (tf-oi-action (list :documentChanges (vector (tf-oi-document (vconcat edits)))))))

(defun tf-oi-valid ()
  "將原有的 Set 替換為 List。"
  (tf-oi-raw (tf-oi-edit 18 21 "List")))

(ert-deftest tf-oi-empty ()
  (tf-oi-test
    (dolist (raw '(nil []))
      (tf-oi-reject raw)
      (tf-oi-message "服務沒有提供整理匯入的修改"))))

(ert-deftest tf-oi-unchanged ()
  (tf-oi-test
    (dolist (raw (list (tf-oi-raw) (tf-oi-raw (tf-oi-edit 18 21 "Set"))
                       [(:title "整理" :kind "source.organizeImports")]))
      (tf-oi-reject raw)
      (tf-oi-message "沒有變更"))))

(ert-deftest tf-oi-invalid ()
  "拒絕多筆、格式錯誤與含命令的回覆，即使內含有效修改。"
  (tf-oi-test
    (let ((ok (aref (tf-oi-valid) 0)))
      (dolist (raw (list ok [bad] (vector ok ok) (vector (tf-oi-action []))
                         (vector (append ok '(:kind "quickfix")))
                         (vector (append ok '(:disabled (:reason "略過"))))
                         (vector (append ok '(:command (:command "test"))))))
        (tf-oi-reject raw))
      (dolist (pair '((:kind "quickfix") (:kind "source.organizeImports.java")
                      (:title "  ") (:title "") (:title "兩\n行") (:title 1)))
        (tf-oi-reject (vector (plist-put (copy-sequence ok) (car pair) (cadr pair))))))))

(ert-deftest tf-oi-no-resolve ()
  (tf-oi-test
    (setq tf-oi-capable t)
    (tf-oi-reject (vector (tf-oi-action)))
    (tf-oi-message "不支援解析")
    (should (= (length tf-oi-requests) 1))))

(defun tf-oi-resolve ()
  "送出初次回覆，檢查解析要求。"
  (tf-oi-start)
  (tf-oi-reply (vector (tf-oi-action)))
  (should (traceforge-optimize-imports-active-p))
  (should (eq (caar tf-oi-requests) :codeAction/resolve))
  (should (equal (cadar tf-oi-requests) (tf-oi-action))))

(ert-deftest tf-oi-resolved ()
  (tf-oi-test
    (tf-oi-resolve)
    (tf-oi-reply (aref (tf-oi-valid) 0))
    (tf-oi-ended)
    (tf-oi-message "java.util.List")
    (should (equal (buffer-string) (string-replace "Set" "List" tf-oi-original)))))

(ert-deftest tf-oi-resolve-invalid ()
  (tf-oi-test
    (let ((before (tf-oi-state)))
      (dolist (pair '((:title "其他") (:kind "quickfix") (:command "x") (:disabled (:reason "x"))))
        (tf-oi-resolve)
        (tf-oi-reply (plist-put (aref (tf-oi-valid) 0) (car pair) (cadr pair)))
        (tf-oi-ended)
        (should (equal before (tf-oi-state))))
      (tf-oi-resolve)
      (tf-oi-reply (tf-oi-action))
      (tf-oi-ended)
      (tf-oi-message "沒有變更")
      (should (equal before (tf-oi-state))))))

(ert-deftest tf-oi-invalid-edits ()
  "拒絕跨檔、檔案操作、過期、重疊、註解與越界修改。"
  (tf-oi-test
    (let* ((edit (tf-oi-edit 18 21 "List")) (edits (vector edit))
           (uri (eglot-path-to-uri (expand-file-name "peer.java" root)))
           (here (tf-oi-document edits)) (far '(:line 999 :character 0)))
      (dolist (docs (list (vector here (tf-oi-document edits uri))
                          (vector here (list :kind "delete" :uri uri))
                          (vector (tf-oi-document edits nil 2))))
        (tf-oi-reject (vector (tf-oi-action (list :documentChanges docs)))))
      (tf-oi-reject (tf-oi-raw edit (tf-oi-edit 19 21 "")))
      (tf-oi-reject (tf-oi-raw (append edit '(:annotationId "x"))))
      (tf-oi-reject (tf-oi-raw edit (list :range (list :start far :end far) :newText "x"))))))

(ert-deftest tf-oi-java-reject ()
  (tf-oi-test
    (insert "Set ")
    (tf-oi-reject (tf-oi-valid))
    (tf-oi-message "匯入 java.util.Set 可能仍在使用")))

(ert-deftest tf-oi-language ()
  (tf-oi-test
    (setq-local major-mode 'python-mode)
    (tf-oi-reject (tf-oi-valid))
    (tf-oi-message "尚未支援")
    (tf-oi-reject (tf-oi-raw (tf-oi-edit 18 21 "Set")))
    (tf-oi-message "沒有變更")))

(ert-deftest tf-oi-java-undo ()
  "保留草稿，兩處修改可一次復原及重做。"
  (tf-oi-test
    (insert "草稿")
    (undo-boundary)
    (let ((before (buffer-string)) (file buffer-file-name))
      (tf-oi-start)
      (tf-oi-reply (tf-oi-raw (tf-oi-edit 18 21 "List") (tf-oi-edit 1 1 "import java.io.File;\n")))
      (tf-oi-ended)
      (tf-oi-message "2 處")
      (tf-oi-message "java.util.List")
      (tf-oi-message "java.io.File")
      (should (= (length tf-oi-requests) 1))
      (let ((after (concat "import java.io.File;\n" (string-replace "Set" "List" before))))
        (should (equal (buffer-string) after))
        (undo-only 1)
        (should (equal (buffer-string) before))
        (undo-redo 1)
        (should (equal (buffer-string) after)))
      (should (equal tf-oi-original (with-temp-buffer (insert-file-contents file) (buffer-string)))))))

(defun tf-oi-position (whole place)
  "以 WHOLE 指定整份取代與否，核對 PLACE 所在位置。"
  (goto-char 1)
  (insert "// License\n")
  (let* ((before (buffer-string)) (after (string-replace "Set" "List" before))
         (start (1+ (string-search "Set" before)))
         (cursor (pcase place ('header 5) ('import (1+ start)) (_ (1+ (string-search "value" before)))))
         (expected (pcase place ('header 5) ('import (if whole 1 start)) (_ (1+ cursor)))))
    (goto-char cursor)
    (when (eq place 'body)
      (push-mark (+ cursor 4) t t)
      (set-window-start (selected-window) (line-beginning-position) t))
    (let ((top (window-start)))
      (tf-oi-start)
      (should (equal (plist-get (cadar tf-oi-requests) :range) (eglot-region-range 1 (point-max))))
      (tf-oi-reply (tf-oi-raw (if whole (tf-oi-edit 1 (point-max) after)
                                (tf-oi-edit start (+ start 3) "List"))))
      (tf-oi-ended)
      (should (equal (buffer-string) after))
      (should (= (point) expected))
      (should (= (window-start) (if (eq place 'body) (1+ top) 1)))
      (when (eq place 'body)
        (should (use-region-p))
        (should-not deactivate-mark)
        (should (= (mark) (+ expected 4)))))))

(ert-deftest tf-oi-whole ()
  (dolist (place '(header import body)) (tf-oi-test (tf-oi-position t place))))

(ert-deftest tf-oi-partial ()
  (dolist (place '(header import body)) (tf-oi-test (tf-oi-position nil place))))

(defconst tf-oi-go-after "package main\nfunc main() {}\n" "移除匯入後的全文。")

(defun tf-oi-go (&optional multiple)
  "建立 Go 原文，MULTIPLE 表示有多筆匯入。"
  (setq-local major-mode 'go-mode)
  (erase-buffer)
  (insert "package main\nimport \"os\"\n" (if multiple "import \"fmt\"\n" "") "func main() {}\n")
  (undo-boundary))

(defun tf-oi-unused ()
  "為 os 建立與文件同版的未使用診斷。"
  (let* ((raw '(:code "UnusedImport" :source "compiler"
                :range (:start (:line 1 :character 7) :end (:line 1 :character 11))))
         (data (list (cons 'eglot-lsp-diag raw) (cons 'eglot--doc-version eglot--docver)))
         (diag (flymake-make-diagnostic (current-buffer) 1 2 :error "測試" data)))
    (setf (flymake--diag-backend diag) #'eglot-flymake-backend)
    (overlay-put (make-overlay 1 2) 'flymake-diagnostic diag)))

(defun tf-oi-remove ()
  "回覆移除匯入的動作。"
  (tf-oi-start)
  (tf-oi-reply (tf-oi-raw (tf-oi-edit 1 (point-max) tf-oi-go-after))))

(defun tf-oi-wait ()
  "尚無診斷時保留操作與計時器。"
  (let ((before (tf-oi-state)))
    (tf-oi-remove)
    (should (equal before (tf-oi-state))))
  (should (traceforge-optimize-imports-active-p))
  (should-not (traceforge-lsp-query-active-p))
  (should (seq-some (lambda (timer) (tf-oi-owned (timer--function timer))) timer-list))
  (should (seq-some #'tf-oi-owned (default-value 'post-command-hook)))
  (tf-oi-message "正在確認未使用的匯入，Esc 取消"))

(defun tf-oi-pump (&optional timeout)
  "讓計時器執行至操作結束，最多等 TIMEOUT 秒。"
  (let ((until (+ (float-time) (or timeout 1))))
    (while (and (traceforge-optimize-imports-active-p) (< (float-time) until))
      (accept-process-output nil 0.02)))
  (tf-oi-ended)
  (should (= 1 (length tf-oi-requests))))

(ert-deftest tf-oi-go-ready ()
  (tf-oi-test
    (tf-oi-go)
    (tf-oi-unused)
    (tf-oi-remove)
    (tf-oi-ended)
    (should (equal (buffer-string) tf-oi-go-after))
    (should-not (seq-some (lambda (text) (string-search "正在確認" text)) tf-oi-messages))))

(ert-deftest tf-oi-go-later ()
  (tf-oi-test
    (tf-oi-go)
    (tf-oi-wait)
    (tf-oi-unused)
    (tf-oi-pump)
    (should (equal (buffer-string) tf-oi-go-after))))

(ert-deftest tf-oi-go-timeout ()
  (tf-oi-test
    (tf-oi-go t)
    (let ((before (tf-oi-state)) (start (float-time)))
      (tf-oi-wait)
      (tf-oi-pump 3)
      (should (>= (- (float-time) start) 2))
      (tf-oi-message "無法確認 os、fmt 未使用，未套用。請待分析完成後重試")
      (should (equal before (tf-oi-state))))))

(ert-deftest tf-oi-go-rejected ()
  "只模擬重查時檢查結果改變的分支。"
  (tf-oi-test
    (tf-oi-go)
    (tf-oi-wait)
    (let ((before (tf-oi-state)))
      (cl-letf (((symbol-function 'traceforge-imports-go-check) (lambda (_) '(:reason "拒絕 50%"))))
        (tf-oi-pump))
      (tf-oi-message "拒絕 50%")
      (should (equal before (tf-oi-state))))))

(ert-deftest tf-oi-go-background ()
  "背景修改後即使有相符診斷，計時器也不能套用。"
  (tf-oi-test
    (tf-oi-go)
    (tf-oi-wait)
    (save-excursion (insert "// 草稿"))
    (tf-oi-unused)
    (let ((before (tf-oi-state)))
      (tf-oi-pump)
      (should (equal before (tf-oi-state))))))

(defun tf-oi-interrupt (kind)
  "等待期間製造 KIND 事件。"
  (pcase kind
    ('cancel (should (traceforge-optimize-imports-cancel)))
    ('edit (save-excursion (insert "// 草稿")))
    ('point (backward-char))
    ('mark (push-mark 2 t t))
    ('switch (set-window-buffer (selected-window) (get-buffer-create "*scratch*")))
    ('disable (run-hooks 'traceforge-workbench-stop-hook))
    ('trust (setq tf-oi-session nil) (run-hooks 'traceforge-trust-ui-session-hook))
    ('server (setq tf-oi-server "連線已中斷")))
  (when (memq kind '(edit point mark switch server))
    (run-hooks 'post-command-hook)))

(ert-deftest tf-oi-go-interrupt ()
  (dolist (kind '(cancel edit point mark switch disable trust server))
    (tf-oi-test
      (tf-oi-go)
      (tf-oi-wait)
      (let ((before (buffer-string)) (window (selected-window)))
        (unwind-protect
            (progn
              (tf-oi-interrupt kind)
              (should-not (traceforge-optimize-imports-active-p)))
          (set-window-buffer window tf-oi-source)
          (set-buffer tf-oi-source))
        (setq tf-oi-session (list t) tf-oi-server (list t))
        (tf-oi-ended)
        (should (equal (buffer-string) (if (eq kind 'edit) (concat before "// 草稿") before))))
      (tf-oi-start)
      (should (traceforge-optimize-imports-cancel))
      (tf-oi-ended))))

(ert-deftest tf-oi-late ()
  (dolist (resolve '(nil t))
    (tf-oi-test
      (if resolve (tf-oi-resolve) (tf-oi-start))
      (should (traceforge-optimize-imports-cancel))
      (tf-oi-ended)
      (should (equal tf-oi-canceled '(:$/cancelRequest)))
      (tf-oi-start)
      (let ((reply (tf-oi-valid)))
        (tf-oi-call (cadr tf-oi-requests) :success-fn (if resolve (aref reply 0) reply)))
      (should (traceforge-optimize-imports-active-p))
      (should (equal (buffer-string) tf-oi-original))
      (tf-oi-reply [])
      (tf-oi-ended))))

(ert-deftest tf-oi-invalidated ()
  "移動游標後等查詢的零延遲通知，遲到回覆不能影響下一次操作。"
  (dolist (resolve '(nil t))
    (tf-oi-test
      (if resolve (tf-oi-resolve) (tf-oi-start))
      (forward-char)
      (run-hooks 'post-command-hook)
      (should-not (traceforge-lsp-query-active-p))
      (accept-process-output nil 0.05)
      (tf-oi-ended)
      (tf-oi-message "失效")
      (tf-oi-start)
      (let ((reply (tf-oi-valid)))
        (tf-oi-call (cadr tf-oi-requests) :success-fn (if resolve (aref reply 0) reply)))
      (should (traceforge-optimize-imports-active-p))
      (should (equal (buffer-string) tf-oi-original))
      (tf-oi-reply [])
      (tf-oi-ended))))

(ert-deftest tf-oi-exclusive ()
  "與改名、快速修正、格式化共用編輯操作，雙向互斥。"
  (tf-oi-test
    (let ((scope (traceforge-edit-targets-begin)))
      (unwind-protect
          (should-error (traceforge-optimize-imports-start) :type 'user-error)
        (traceforge-edit-targets-release scope)))
    (tf-oi-start)
    (should-error (traceforge-edit-targets-begin) :type 'user-error)
    (should-error (traceforge-optimize-imports-start) :type 'user-error)
    (tf-oi-reply [])
    (tf-oi-ended)))

(ert-deftest tf-oi-snapshot ()
  "同步後才記錄文件版本，交付時再次檢查。"
  (tf-oi-test
    (setq tf-oi-sync (lambda () (cl-incf eglot--docver)))
    (tf-oi-start)
    (tf-oi-reply (tf-oi-valid))
    (tf-oi-ended)
    (should (equal (buffer-string) (string-replace "Set" "List" tf-oi-original)))
    (setq tf-oi-sync nil)
    (tf-oi-start)
    (cl-incf eglot--docver)
    (tf-oi-reply (tf-oi-raw (tf-oi-edit 18 22 "Set")))
    (tf-oi-ended)
    (should (equal (buffer-string) (string-replace "Set" "List" tf-oi-original)))))

(ert-deftest tf-oi-unsupported ()
  "首次查詢尚未建立快照，提示實際原因，服務開放後可再次查詢。"
  (tf-oi-test
    (let ((tf-oi-capable nil) (before (tf-oi-state)))
      (traceforge-optimize-imports-start)
      (tf-oi-ended)
      (tf-oi-message "語言服務不支援整理匯入查詢")
      (should-not tf-oi-requests)
      (should (equal before (tf-oi-state))))
    (tf-oi-start)
    (tf-oi-reply [])
    (tf-oi-ended)))

(ert-deftest tf-oi-errors ()
  "保留服務錯誤和逾時原因。"
  (tf-oi-test
    (tf-oi-start)
    (tf-oi-call (car tf-oi-requests) :error-fn '(:message "原因 50%"))
    (tf-oi-ended)
    (tf-oi-message "原因 50%")
    (tf-oi-start)
    (tf-oi-call (car tf-oi-requests) :timeout-fn)
    (tf-oi-ended)
    (tf-oi-message "逾時")
    (should (equal tf-oi-original (buffer-string)))))

(ert-deftest tf-oi-read-only ()
  "唯讀不發出要求，解除後可重試。"
  (tf-oi-test
    (let ((buffer-read-only t))
      (should-error (traceforge-optimize-imports-start) :type 'user-error)
      (should-not tf-oi-requests))
    (tf-oi-ended)
    (tf-oi-start)
    (tf-oi-reply [])
    (tf-oi-ended)))

(defun tf-oi-run ()
  "在原生視窗驗證程式碼整理匯入。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil create-lockfiles nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 150 42)
  (let ((stats (ert-run-tests-batch "^tf-oi-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-oi-run 95)
