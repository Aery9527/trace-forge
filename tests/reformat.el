;;; code-mereology-leaf: lisp/sd-leaf-reformat.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'eglot)
(require 'traceforge-workspace-edit)
(require 'traceforge-reformat nil t)

(defconst tf-rf-original "start\n    abc\n    def\nend\n" "磁碟原文。")
(defvar tf-rf-source nil "來源分頁。")
(defvar tf-rf-server nil "目前的連線。")
(defvar tf-rf-session nil "目前的信任期間。")
(defvar tf-rf-requests nil "最新要求在前。")
(defvar tf-rf-canceled nil "撤銷的查詢。")
(defvar tf-rf-messages nil "本輪提示。")
(defvar tf-rf-capable t "模擬服務的格式化能力。")
(defvar tf-rf-sync nil "同步時執行的函式。")
(defvar c-basic-offset)

(defun tf-rf-rpc (_server method params &rest options)
  "記錄 METHOD、PARAMS 與 OPTIONS。"
  (push (list method params options) tf-rf-requests)
  (list (length tf-rf-requests)))

(defun tf-rf-log (format &rest args)
  "保留以 FORMAT 與 ARGS 產生的提示。"
  (when format (push (apply #'format-message format args) tf-rf-messages)))

(defun tf-rf-message (part)
  "檢查提示中包含 PART。"
  (should (seq-some (lambda (text) (string-search part text)) tf-rf-messages)))

(defun tf-rf-setup (root)
  "只在 ROOT 內建立測試分頁。"
  (let ((file (expand-file-name "測試.txt" root)))
    (with-temp-file file (insert tf-rf-original))
    (setq tf-rf-source (find-file-noselect file)))
  (traceforge-workbench-start root tf-rf-source)
  (setq-local eglot--docver 1 eglot-current-linepos-function #'eglot-utf-16-linepos
              eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos
              major-mode 'java-mode c-basic-offset 4 indent-tabs-mode t tab-width 8)
  (goto-char 11)
  (redisplay t))

(defun tf-rf-clean (root)
  "清理 ROOT 和測試資源。"
  (advice-remove 'message #'tf-rf-log)
  (when (fboundp 'traceforge-reformat-cancel) (traceforge-reformat-cancel))
  (traceforge-lsp-query-cancel)
  (traceforge-workbench-stop)
  (when (buffer-live-p tf-rf-source)
    (with-current-buffer tf-rf-source (set-buffer-modified-p nil))
    (kill-buffer tf-rf-source))
  (delete-directory root t))

(defmacro tf-rf-test (&rest body)
  "在真實工作台執行 BODY，操控連線與非同步服務回覆。"
  (declare (indent 0))
  `(let ((root (file-name-as-directory (make-temp-file "tf-格式 " t)))
         (tf-rf-server (list t)) (tf-rf-session (list t)) (tf-rf-capable t)
         (transient-mark-mode t) tf-rf-source tf-rf-requests tf-rf-messages tf-rf-canceled tf-rf-sync)
     (cl-letf (((symbol-function 'traceforge-trust-ui-session) (lambda () tf-rf-session))
               ((symbol-function 'traceforge-lsp-server) (lambda () tf-rf-server))
               ((symbol-function 'eglot-server-capable) (lambda (_) tf-rf-capable))
               ((symbol-function 'eglot--managed-buffers) (lambda (_) (list tf-rf-source)))
               ((symbol-function 'eglot--signal-textDocument/didChange)
                (lambda () (when tf-rf-sync (funcall tf-rf-sync))))
               ((symbol-function 'jsonrpc-notify)
                (lambda (_ method _params) (push method tf-rf-canceled)))
               ((symbol-function 'jsonrpc-running-p) (lambda (_) t))
               ((symbol-function 'jsonrpc-async-request) #'tf-rf-rpc))
       (unwind-protect
           (progn
             (tf-rf-setup root)
             (advice-add 'message :before #'tf-rf-log)
             ,@body)
         (tf-rf-clean root)))))

(defun tf-rf-edit (from to text)
  "依文件位置 FROM 到 TO 建立使用 TEXT 的修改。"
  (list :range (eglot-region-range from to) :newText text))

(defun tf-rf-call (request key &rest values)
  "在無關緩衝區呼叫 REQUEST 的 KEY 並交付 VALUES。"
  (with-temp-buffer (apply (plist-get (nth 2 request) key) values)))

(defun tf-rf-reply (raw)
  "交付最新要求的 RAW。"
  (tf-rf-call (car tf-rf-requests) :success-fn raw))

(defun tf-rf-start ()
  "等待已送出的格式化要求。"
  (traceforge-reformat-start)
  (should (traceforge-reformat-active-p))
  (should tf-rf-requests)
  (tf-rf-message "Esc"))

(defun tf-rf-ended ()
  "確認已釋放編輯操作與查詢，焦點仍在來源。"
  (should-not (traceforge-reformat-active-p))
  (should-not (traceforge-reformat-cancel))
  (should-not (traceforge-lsp-query-active-p))
  (should (eq (current-buffer) tf-rf-source))
  (should (eq (selected-window) (traceforge-workbench-editor-window)))
  (traceforge-edit-targets-release (traceforge-edit-targets-begin)))

(defun tf-rf-state ()
  "記下原文、修改狀態、復原紀錄、選區和捲動。"
  (list (buffer-string) (buffer-chars-modified-tick) (buffer-modified-p)
        (copy-tree buffer-undo-list) (point) (and (use-region-p) (mark))
        (window-start) (window-hscroll)))

(defun tf-rf-reject (raw)
  "確認 RAW 不會造成部分修改或影響編輯狀態。"
  (let ((before (tf-rf-state)))
    (tf-rf-start)
    (setq tf-rf-messages nil)
    (tf-rf-reply raw)
    (tf-rf-ended)
    (should tf-rf-messages)
    (should (equal (tf-rf-state) before))))

(ert-deftest tf-rf-whole ()
  "保留草稿，兩處修改可一次復原與重做，磁碟原文不變。"
  (tf-rf-test
    (goto-char (point-max))
    (insert "草稿")
    (goto-char 11)
    (undo-boundary)
    (let ((before (buffer-string)) (after "start\n  abc\n  def\nend\n草稿") (file buffer-file-name))
      (tf-rf-start)
      (should (eq (caar tf-rf-requests) :textDocument/formatting))
      (tf-rf-reply (vector (tf-rf-edit 6 11 "\r\n  ") (tf-rf-edit 14 19 "\n  ")))
      (tf-rf-ended)
      (tf-rf-message "2 處")
      (should (equal (buffer-string) after))
      (should (= (char-after) ?a))
      (should (buffer-modified-p))
      (undo-only 1)
      (should (equal (buffer-string) before))
      (undo-redo 1)
      (should (equal (buffer-string) after))
      (should (equal tf-rf-original (with-temp-buffer (insert-file-contents file) (buffer-string)))))))

(ert-deftest tf-rf-no-change ()
  "原文相同不產生修改或復原紀錄。"
  (tf-rf-test
    (tf-rf-reject (vector (tf-rf-edit 11 14 "abc")))
    (tf-rf-message "沒有變更")))

(ert-deftest tf-rf-empty ()
  "空值與空向量不推論格式正確。"
  (dolist (raw '(nil []))
    (tf-rf-test
      (tf-rf-reject raw)
      (tf-rf-message "服務沒有提供格式化修改"))))

(ert-deftest tf-rf-unsupported ()
  "服務未支援選段時不送出任何要求。"
  (tf-rf-test
    (push-mark 12 t t)
    (setq tf-rf-capable nil)
    (traceforge-reformat-start)
    (tf-rf-ended)
    (tf-rf-message "不支援選取範圍格式化")
    (should-not tf-rf-requests)))

(defun tf-rf-options (width spaces)
  "核對送出的 WIDTH 與 SPACES。"
  (tf-rf-start)
  (let ((options (plist-get (cadar tf-rf-requests) :options)))
    (should (equal (plist-get options :tabSize) width))
    (should (eq (plist-get options :insertSpaces) spaces)))
  (should (traceforge-reformat-cancel))
  (tf-rf-ended))

(defun tf-rf-tabs (text)
  "建立包含 TEXT 的選段。"
  (erase-buffer)
  (insert text "end\n")
  (goto-char 1)
  (push-mark 3 t t))

(ert-deftest tf-rf-java-width ()
  "全檔採語言縮排寬度，不跟隨 Tab 顯示寬度。"
  (tf-rf-test
    (setq-local c-basic-offset 2)
    (tf-rf-options 2 t)
    (setq-local c-basic-offset 0)
    (tf-rf-options 4 t)))

(ert-deftest tf-rf-java-coverage ()
  "不選取或選取全部都採空格，即使終點是檔尾空行。"
  (tf-rf-test
    (tf-rf-tabs "\tfirst\n\tsecond\n")
    (set-mark (point-max))
    (tf-rf-options 4 t)
    (should (eq (caar tf-rf-requests) :textDocument/rangeFormatting))
    (deactivate-mark)
    (tf-rf-options 4 t)
    (should (eq (caar tf-rf-requests) :textDocument/formatting))))

(ert-deftest tf-rf-java-tabs ()
  "縮排行以 Tab 起始者較多，略過空白行和 Javadoc 星號行。"
  (tf-rf-test
    (tf-rf-tabs "\tfirst\n\tsecond\n third\n \n * text\n */\n")
    (tf-rf-options 4 :json-false)))

(ert-deftest tf-rf-java-tie ()
  "縮排同數、無縮排或 Tab 在第 501 行時使用空格。"
  (dolist (text (list "no indent\n" "\tx\n \ty\n" (concat (make-string 500 ?\n) "\tx\n")))
    (tf-rf-test (tf-rf-tabs text) (tf-rf-options 4 t))))

(ert-deftest tf-rf-java-limit ()
  "第 500 行仍參與統計。"
  (tf-rf-test
    (tf-rf-tabs (concat (make-string 499 ?\n) "\tx\n"))
    (tf-rf-options 4 :json-false)))

(ert-deftest tf-rf-go-options ()
  "Go 沿用目前的定位寬度與縮排模式。"
  (tf-rf-test
    (setq-local major-mode 'go-mode tab-width 3)
    (tf-rf-options 3 :json-false)
    (setq-local indent-tabs-mode nil)
    (tf-rf-options 3 t)))

(defun tf-rf-select (cursor anchor)
  "在 CURSOR 與 ANCHOR 選取，送出選段要求。"
  (goto-char cursor)
  (push-mark anchor t t)
  (tf-rf-start)
  (should (eq (caar tf-rf-requests) :textDocument/rangeFormatting)))

(defun tf-rf-selected (cursor anchor)
  "核對重繪後的 CURSOR 和有效選區另一端 ANCHOR。"
  (tf-rf-ended)
  (redisplay t)
  (should-not deactivate-mark)
  (should (use-region-p))
  (should (= (point) cursor))
  (should (= (mark) anchor)))

(ert-deftest tf-rf-forward ()
  "選到下一行行首，修改首行縮排及末行行尾，保留原方向與整行選區。"
  (tf-rf-test
    (tf-rf-select 15 7)
    (tf-rf-reply (vector (tf-rf-edit 7 11 "  ") (tf-rf-edit 14 14 ";")))
    (should (equal (buffer-string) "start\n  abc;\n    def\nend\n"))
    (tf-rf-selected 14 7)))

(ert-deftest tf-rf-split ()
  "反向選取從行中開始，允許修正同一行的縮排並拆行。"
  (tf-rf-test
    (tf-rf-select 12 22)
    (tf-rf-reply (vector (tf-rf-edit 7 11 "  ") (tf-rf-edit 13 13 "\n  ")))
    (should (equal (buffer-string) "start\n  ab\n  c\n    def\nend\n"))
    (tf-rf-selected 10 23)))

(ert-deftest tf-rf-join ()
  "合併選區中的兩行後仍涵蓋原來的程式文字。"
  (tf-rf-test
    (tf-rf-select 22 11)
    (tf-rf-reply (vector (tf-rf-edit 14 19 " ")))
    (tf-rf-selected 18 11)
    (should (equal (buffer-substring (region-beginning) (region-end)) "abc def"))))

(ert-deftest tf-rf-indent-point ()
  "以一筆修改取代換行和縮排，游標在縮排中時保留偏移，最多到程式文字。"
  (dolist (pair '((7 7) (8 8) (10 9) (11 9)))
    (tf-rf-test
      (goto-char (car pair))
      (tf-rf-start)
      (tf-rf-reply (vector (tf-rf-edit 6 11 "\n  ")))
      (tf-rf-ended)
      (should (equal (buffer-string) "start\n  abc\n    def\nend\n"))
      (should (= (point) (cadr pair))))))

(ert-deftest tf-rf-indent-bounds ()
  "一筆取代換行及縮排，原在縮排中的選區端點仍在該行，兩種方向相同。"
  (dolist (side '(t nil))
    (tf-rf-test
      (tf-rf-select (if side 17 4) (if side 4 17))
      (tf-rf-reply (vector (tf-rf-edit 14 19 "\n ")))
      (tf-rf-selected (if side 16 4) (if side 4 16)))))

(ert-deftest tf-rf-indent-start ()
  "首個字元前插入縮排，視窗從行首開始，沒有選區的游標仍在該字元。"
  (tf-rf-test
    (goto-char 1)
    (tf-rf-start)
    (tf-rf-reply (vector (tf-rf-edit 1 1 "    ")))
    (tf-rf-ended)
    (should (= (window-start) 1))
    (should (= (point) 5))))

(ert-deftest tf-rf-scroll ()
  "視窗起點的換行和縮排一起替換，不可跳到前一行。"
  (tf-rf-test
    (set-window-start (selected-window) 7 t)
    (tf-rf-start)
    (tf-rf-reply (vector (tf-rf-edit 6 11 "\n ")))
    (tf-rf-ended)
    (should (= (window-start) 7))
    (should (= (point) 8))))

(ert-deftest tf-rf-scroll-blank ()
  "視窗頂端的空白行被刪除後，從標記所在行的行首顯示。"
  (tf-rf-test
    (goto-char 7)
    (insert "\n")
    (goto-char 12)
    (set-window-start (selected-window) 7 t)
    (tf-rf-start)
    (tf-rf-reply (vector (tf-rf-edit 6 12 "\n  ")))
    (tf-rf-ended)
    (should (equal (buffer-string) "start\n  abc\n    def\nend\n"))
    (should (= (window-start) 1))
    (should (= (point) 9))))

(ert-deftest tf-rf-range-limit ()
  "選取到下一行行首時，前一行、下一行及跨入下一行的修改皆整批拒絕。"
  (dolist (bounds '((6 6) (15 15) (14 15)))
    (tf-rf-test
      (push-mark 15 t t)
      (tf-rf-reject (vector (tf-rf-edit 12 12 " ") (tf-rf-edit (car bounds) (cadr bounds) "!")))
      (tf-rf-message "範圍"))))

(ert-deftest tf-rf-invalid ()
  "工作區修改、越界、無效文字或重疊時不可寫入。"
  (tf-rf-test
    (let ((valid (tf-rf-edit 11 13 "x")) (far '(:line 999 :character 0)))
      (tf-rf-reject (list :changes (list (intern (concat ":" (eglot-path-to-uri buffer-file-name)))
                                        (vector valid))))
      (tf-rf-reject (vector valid (list :range (list :start far :end far) :newText "x")))
      (tf-rf-reject (vector valid (tf-rf-edit 15 16 7)))
      (tf-rf-reject (vector valid (tf-rf-edit 12 14 "y"))))))

(ert-deftest tf-rf-utf16 ()
  "中文及代理對後的欄位正確，服務回傳的 CRLF 不留下 CR。"
  (tf-rf-test
    (insert "中😀")
    (tf-rf-start)
    (tf-rf-reply (vector (tf-rf-edit 13 16 "結果\r\n  完成")))
    (tf-rf-ended)
    (should (equal (buffer-string) "start\n    中😀結果\n  完成\n    def\nend\n"))))

(ert-deftest tf-rf-errors ()
  "保留服務錯誤和逾時原因。"
  (tf-rf-test
    (tf-rf-start)
    (tf-rf-call (car tf-rf-requests) :error-fn '(:message "原因 50%"))
    (tf-rf-ended)
    (tf-rf-message "原因 50%")
    (tf-rf-start)
    (tf-rf-call (car tf-rf-requests) :timeout-fn)
    (tf-rf-ended)
    (tf-rf-message "逾時")
    (should (equal tf-rf-original (buffer-string)))))

(ert-deftest tf-rf-read-only ()
  "唯讀不發出要求，解除後可重試。"
  (tf-rf-test
    (let ((buffer-read-only t))
      (should-error (traceforge-reformat-start) :type 'user-error)
      (should-not tf-rf-requests))
    (tf-rf-ended)
    (tf-rf-options 4 t)))

(ert-deftest tf-rf-stale ()
  "交付時狀態已不同，不可寫入。"
  (dolist (change (list (lambda () (setq buffer-read-only t))
                        (lambda () (cl-incf eglot--docver))
                        (lambda () (save-excursion (goto-char (point-max)) (insert "草稿")))
                        (lambda () (forward-char))
                        (lambda () (deactivate-mark))
                        (lambda () (set-mark 13))
                        (lambda () (setq tf-rf-server (list t)))))
    (tf-rf-test
      (tf-rf-select 11 14)
      (let ((raw (vector (tf-rf-edit 12 12 " "))))
        (funcall change)
        (let ((before (tf-rf-state)))
          (tf-rf-reply raw)
          (sleep-for 0.05)
          (should (equal (tf-rf-state) before))))
      (setq buffer-read-only nil)
      (tf-rf-ended))))

(ert-deftest tf-rf-switch ()
  "切換分頁後丟棄晚到回覆。"
  (tf-rf-test
    (tf-rf-start)
    (let ((window (selected-window)) (raw (vector (tf-rf-edit 11 11 " "))))
      (unwind-protect
          (progn
            (set-window-buffer window (get-buffer-create "*scratch*"))
            (tf-rf-reply raw)
            (sleep-for 0.05))
        (set-window-buffer window tf-rf-source)))
    (tf-rf-ended)
    (should (equal (buffer-string) tf-rf-original))))

(ert-deftest tf-rf-session ()
  "工作台停用或信任改變立即撤銷，可重新發出要求。"
  (dolist (hook '(traceforge-workbench-stop-hook traceforge-trust-ui-session-hook))
    (tf-rf-test
      (tf-rf-start)
      (when (eq hook 'traceforge-trust-ui-session-hook) (setq tf-rf-session nil))
      (run-hooks hook)
      (setq tf-rf-session (list t))
      (tf-rf-ended)
      (should (equal tf-rf-canceled '(:$/cancelRequest)))
      (tf-rf-reply (vector (tf-rf-edit 11 11 " ")))
      (should (equal (buffer-string) tf-rf-original))
      (tf-rf-options 4 t))))

(ert-deftest tf-rf-cancel ()
  "操作互斥，取消後立即重試，舊要求的回覆不會結束新操作。"
  (tf-rf-test
    (tf-rf-start)
    (should-error (traceforge-reformat-start) :type 'user-error)
    (should-error (traceforge-edit-targets-begin) :type 'user-error)
    (should (traceforge-reformat-cancel))
    (tf-rf-ended)
    (should (equal tf-rf-canceled '(:$/cancelRequest)))
    (tf-rf-start)
    (tf-rf-call (cadr tf-rf-requests) :success-fn (vector (tf-rf-edit 11 11 " ")))
    (should (traceforge-reformat-active-p))
    (should (equal (buffer-string) tf-rf-original))
    (tf-rf-reply [])
    (tf-rf-ended)))

(ert-deftest tf-rf-replaced ()
  "其他查詢取代格式化時不得被一起撤銷。"
  (tf-rf-test
    (tf-rf-start)
    (should (traceforge-lsp-query-request 'definition #'traceforge-lsp-server #'ignore))
    (sleep-for 0.05)
    (should-not (traceforge-reformat-active-p))
    (should (traceforge-lsp-query-active-p))
    (should (equal tf-rf-canceled '(:$/cancelRequest)))
    (traceforge-lsp-query-cancel)
    (tf-rf-ended)))

(ert-deftest tf-rf-sync ()
  "同步後才記錄版本。同步時移動則立即失效。"
  (tf-rf-test
    (setq tf-rf-sync (lambda () (forward-char)))
    (traceforge-reformat-start)
    (tf-rf-ended)
    (should-not tf-rf-requests)
    (setq tf-rf-sync (lambda () (cl-incf eglot--docver)))
    (tf-rf-start)
    (tf-rf-reply (vector (tf-rf-edit 7 11 "  ")))
    (tf-rf-ended)
    (should (equal (buffer-string) "start\n  abc\n    def\nend\n"))))

(ert-deftest tf-rf-applying ()
  "已進入同步寫入時不可取消。"
  (tf-rf-test
    (let ((result 'pending))
      (add-hook 'before-change-functions
                (lambda (&rest _) (setq result (traceforge-reformat-cancel))) nil t)
      (tf-rf-start)
      (tf-rf-reply (vector (tf-rf-edit 7 11 "  ")))
      (tf-rf-ended)
      (should-not result)
      (should (equal (buffer-string) "start\n  abc\n    def\nend\n")))))

(defmacro tf-rf-java (&rest body)
  "以實際 Java 模式及 Tab 縮排執行 BODY。"
  (declare (indent 0))
  `(let ((tf-rf-original "class Demo {\n\tint n;\n\tint x;\n\tint y;\n}\n"))
     (tf-rf-test
       (require 'traceforge-editing)
       (java-mode)
       (setq-local eglot--docver 1 eglot-current-linepos-function #'eglot-utf-16-linepos
                   eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos)
       (goto-char 1)
       (unwind-protect
           (progn (traceforge-editing-mode 1) ,@body)
         (traceforge-editing-mode -1)))))

(defun tf-rf-java-spaces ()
  "將三行的 Tab 改為空格。"
  (tf-rf-start)
  (tf-rf-reply (vector (tf-rf-edit 14 15 "    ") (tf-rf-edit 22 23 "    ") (tf-rf-edit 30 31 "    ")))
  (tf-rf-ended)
  (tf-rf-message "3 處"))

(defun tf-rf-java-enter (prefix)
  "確認狀態列和類別內按 Enter 所得縮排 PREFIX 一致。"
  (should (string-search (if (equal prefix "\t") "Tab" "Spaces") (traceforge-workbench--status)))
  (goto-char 1)
  (end-of-line)
  (execute-kbd-macro (kbd "RET"))
  (should (equal prefix (buffer-substring (line-beginning-position) (point)))))

(ert-deftest tf-rf-java-full ()
  "格式化後依實際文字輸入空格，復原及重做也更新偏好。"
  (dolist (step '(format undo redo))
    (tf-rf-java
      (let ((calls 0) (original (symbol-function 'traceforge-workbench-update-indent)))
        (cl-letf (((symbol-function 'traceforge-workbench-update-indent)
                   (lambda () (cl-incf calls) (funcall original))))
          (tf-rf-java-spaces)
          (should (= calls 1))
          (unless (eq step 'format)
            (execute-kbd-macro (kbd "C-z"))
            (should (equal (buffer-string) tf-rf-original))
            (should (= calls 2)))
          (when (eq step 'redo)
            (execute-kbd-macro (kbd "C-S-z"))
            (should (= calls 3)))))
      (tf-rf-java-enter (if (eq step 'undo) "\t" "    ")))))

(ert-deftest tf-rf-java-range ()
  "選段只改一行，仍以 Tab 為主。"
  (tf-rf-java
    (goto-char 14)
    (push-mark 22 t t)
    (tf-rf-start)
    (tf-rf-reply (vector (tf-rf-edit 14 15 "    ")))
    (tf-rf-ended)
    (tf-rf-message "1 處")
    (deactivate-mark)
    (tf-rf-java-enter "\t")))

(ert-deftest tf-rf-java-custom ()
  "使用者覆寫後，格式化、復原與重做都保留指定的縮排。"
  (tf-rf-java
    (setq-local indent-tabs-mode nil)
    (tf-rf-java-spaces)
    (execute-kbd-macro (kbd "C-z"))
    (should (equal tf-rf-original (buffer-string)))
    (should-not indent-tabs-mode)
    (execute-kbd-macro (kbd "C-S-z"))
    (tf-rf-java-enter "    ")))

(ert-deftest tf-rf-java-unchanged ()
  "內容沒變、失敗與取消都不重新判斷。"
  (tf-rf-java
    (let ((calls 0))
      (cl-letf (((symbol-function 'traceforge-workbench-update-indent) (lambda () (cl-incf calls))))
        (tf-rf-start)
        (tf-rf-reply (vector (tf-rf-edit 14 15 "\t")))
        (tf-rf-ended)
        (tf-rf-reject [bad])
        (tf-rf-start)
        (should (traceforge-reformat-cancel))
        (tf-rf-ended)
        (should (zerop calls))))))

(defun tf-rf-run ()
  "在原生視窗驗證程式碼格式化。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil create-lockfiles nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 150 42)
  (let ((stats (ert-run-tests-batch "^tf-rf-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-rf-run 95)
