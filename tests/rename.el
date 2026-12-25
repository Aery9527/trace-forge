;;; code-mereology-leaf: lisp/sd-leaf-rename.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-rename)
(require 'traceforge-java-coverage)
(require 'eglot)

(defconst tf-rn-old "Greet" "原始名稱。")
(defconst tf-rn-new "Hello" "合法的新名稱。")
(defconst tf-rn-range '(:start (:line 0 :character 0) :end (:line 0 :character 5)) "第一行開頭。")
(defconst tf-rn-error "模擬服務錯誤" "可辨識的拒絕訊息。")
(defvar tf-rn-root nil "本次的工作台目錄。")
(defvar tf-rn-source nil "測試文件。")
(defvar tf-rn-trust nil "目前的信任期間。")
(defvar tf-rn-home nil "原工作台視窗。")
(defvar tf-rn-server nil "目前的語言服務。")
(defvar tf-rn-import nil "建置工具匯入狀態。")
(defvar tf-rn-sent nil "提出的要求，最新在前。")
(defvar tf-rn-timers nil "本次測試的計時器。")
(defvar tf-rn-delay 0.04 "模擬名稱查詢耗時。")
(defvar tf-rn-on-query nil "模擬查詢回覆或其他事件的函式。")
(defvar tf-rn-messages nil "測試期間記錄的訊息。")
(defvar tf-rn-paths nil "等待核對的路徑。")

(defun tf-rn-log (format &rest args)
  "保留測試訊息 FORMAT 與 ARGS。"
  (when format (push (apply #'format-message format args) tf-rn-messages)))

(defun tf-rn-message (part)
  "查找包含 PART 的訊息。"
  (seq-find (lambda (text) (string-search part text)) tf-rn-messages))

(defun tf-rn-after (time action)
  "在 TIME 秒後執行 ACTION。"
  (push (run-at-time time nil action) tf-rn-timers))

(defun tf-rn-reply (result)
  "在無關緩衝區交付最新要求的 RESULT。"
  (with-temp-buffer (funcall (plist-get (cdar tf-rn-sent) :success-fn) result)))

(defun tf-rn-rpc (_server method params &rest options)
  "記下 METHOD 與 PARAMS，只自動派送要求名稱時的 OPTIONS 回覆。"
  (push (cons method (cons :params (cons params options))) tf-rn-sent)
  (when (eq method :textDocument/prepareRename)
    (tf-rn-after tf-rn-delay (or tf-rn-on-query (lambda () (tf-rn-reply tf-rn-range)))))
  (list (length tf-rn-sent)))

(defun tf-rn-startup ()
  "建立已被服務接管的文件。"
  (let ((file (expand-file-name "Main.java" tf-rn-root)))
    (with-temp-file file (insert tf-rn-old "()\n"))
    (setq tf-rn-source (find-file-noselect file))
    (traceforge-workbench-start tf-rn-root tf-rn-source))
  (setq tf-rn-home (selected-frame))
  (setq-local eglot--docver 0 eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos
              eglot-current-linepos-function #'eglot-utf-16-linepos)
  (goto-char 3)
  (redisplay t)
  (while (read-event nil nil 0.01)))

(defun tf-rn-clean ()
  "移除本次測試的暫存資料與計時器。"
  (mapc #'cancel-timer tf-rn-timers)
  (advice-remove 'message #'tf-rn-log)
  (ignore-errors (traceforge-rename-cancel))
  (traceforge-lsp-query-cancel)
  (traceforge-workbench-stop)
  (when (buffer-live-p tf-rn-source)
    (with-current-buffer tf-rn-source (set-buffer-modified-p nil))
    (kill-buffer tf-rn-source))
  (delete-directory tf-rn-root t))

(defmacro tf-rn-test (&rest body)
  "以原生編輯分頁、輸入欄和整批編輯執行 BODY，控制 RPC、路徑回覆與剪貼簿。"
  (declare (indent 0))
  `(let ((tf-rn-root (file-name-as-directory (make-temp-file "tf-改名 " t)))
         (tf-rn-trust (list t)) (tf-rn-server (list t)) (tf-rn-import "Maven")
         (traceforge-rename--timeout 3) (kill-ring nil) (kill-ring-yank-pointer nil)
         interprogram-cut-function interprogram-paste-function unread-command-events
         tf-rn-home tf-rn-source tf-rn-sent tf-rn-messages tf-rn-timers tf-rn-paths)
     (cl-letf (((symbol-function 'traceforge-trust-ui-session) (lambda () tf-rn-trust))
               ((symbol-function 'traceforge-java-lsp-import-status) (lambda () tf-rn-import))
               ((symbol-function 'traceforge-lsp-server) (lambda () tf-rn-server))
               ((symbol-function 'traceforge-lsp-request-background) #'identity)
               ((symbol-function 'traceforge-lsp-background-state) (lambda (_) 'ready))
               ((symbol-function 'traceforge-edit-paths-check)
                (lambda (files receive) (setq tf-rn-paths (cons files receive))))
               ((symbol-function 'traceforge-edit-paths-cancel) #'ignore)
               ((symbol-function 'eglot-server-capable)
                (lambda (_) '(:prepareProvider t :commands ["java.project.getSettings"])))
               ((symbol-function 'eglot--managed-buffers) (lambda (_) (list tf-rn-source)))
               ((symbol-function 'eglot--signal-textDocument/didChange) #'ignore)
               ((symbol-function 'eglot--TextDocumentPositionParams) (lambda () nil))
               ((symbol-function 'jsonrpc-notify) #'ignore)
               ((symbol-function 'jsonrpc-running-p) (lambda (_) t))
               ((symbol-function 'jsonrpc-async-request) #'tf-rn-rpc))
       (unwind-protect
           (progn
             (tf-rn-startup)
             (advice-add 'message :before #'tf-rn-log)
             ,@body)
         (tf-rn-clean)))))

(defun tf-rn-state ()
  "記錄原始文字、修改狀態、游標、捲動與復原紀錄。"
  (with-current-buffer tf-rn-source
    (let ((window (traceforge-workbench-editor-window)))
      (list (buffer-string) (buffer-modified-p) (point) (window-start window)
            (window-hscroll window) (buffer-chars-modified-tick) (copy-tree buffer-undo-list)))))

(defun tf-rn-field ()
  "確認輸入欄與原文使用獨立緩衝區。"
  (should (traceforge-rename-active-p))
  (should (eq (frame-parent (selected-frame)) tf-rn-home))
  (should-not (eq (current-buffer) tf-rn-source))
  (should-not buffer-file-name)
  (buffer-string))

(defun tf-rn-finished ()
  "確認已還原編輯區且操作已釋放。"
  (should-not (traceforge-rename-active-p))
  (should-not (traceforge-rename-cancel))
  (should (eq (selected-frame) tf-rn-home))
  (should (eq (window-buffer) tf-rn-source))
  (with-current-buffer tf-rn-source
    (traceforge-edit-targets-release (traceforge-edit-targets-begin))))

(defun tf-rn-input (text)
  "在已選取舊名的欄位輸入 TEXT 並按 Enter。"
  (tf-rn-field)
  (execute-kbd-macro (vconcat text [return])))

(defun tf-rn-request (name)
  "核對工作台以 NAME 送出改名要求。"
  (should (eq (caar tf-rn-sent) :textDocument/rename))
  (should (equal (plist-get (plist-get (cdar tf-rn-sent) :params) :newName) name)))

(defun tf-rn-queued (keys)
  "在查詢期間交付 KEYS，開窗後透過命令迴圈執行重送的按鍵。"
  (setq unread-command-events (append keys nil))
  (traceforge-rename-start)
  (let ((events unread-command-events))
    (setq unread-command-events nil)
    (should (equal (append keys nil) events))
    (execute-kbd-macro (vconcat events))))

(ert-deftest tf-rn-open ()
  "舊名全選，Esc 關窗後原分頁狀態不變。"
  (tf-rn-test
    (let ((old (tf-rn-state)))
      (traceforge-rename-start)
      (should (equal (tf-rn-field) tf-rn-old))
      (should (use-region-p))
      (should (= (region-beginning) (point-min)))
      (should (= (region-end) (point-max)))
      (execute-kbd-macro [escape])
      (tf-rn-finished)
      (should (equal (tf-rn-state) old))
      (should (length= tf-rn-sent 1)))))

(ert-deftest tf-rn-readonly ()
  "唯讀來源在提出要求前拒絕。"
  (tf-rn-test
    (let ((buffer-read-only t))
      (should-error (traceforge-rename-start) :type 'user-error))
    (should-not tf-rn-sent)
    (tf-rn-finished)))

(ert-deftest tf-rn-unchanged ()
  "名稱不變時關窗，不要求服務修改。"
  (tf-rn-test
    (traceforge-rename-start)
    (execute-kbd-macro [return])
    (tf-rn-finished)
    (should (length= tf-rn-sent 1))))

(ert-deftest tf-rn-edit ()
  "在欄位內以原生按鍵取代、剪貼、復原、重做及取消。"
  (tf-rn-test
    (let ((old (tf-rn-state)))
      (traceforge-rename-start)
      (execute-kbd-macro "Hello")
      (should (equal (tf-rn-field) tf-rn-new))
      (execute-kbd-macro (kbd "C-a C-c <right> C-v"))
      (should (equal (tf-rn-field) "HelloHello"))
      (execute-kbd-macro (kbd "C-a C-x"))
      (should (equal (tf-rn-field) ""))
      (execute-kbd-macro (kbd "C-z"))
      (should (equal (tf-rn-field) "HelloHello"))
      (execute-kbd-macro (kbd "C-S-z"))
      (should (equal (tf-rn-field) ""))
      (execute-kbd-macro [escape])
      (should (equal old (tf-rn-state))))))

(ert-deftest tf-rn-resize ()
  "輸入過長才加寬，縮短後仍維持寬度。"
  (tf-rn-test
    (traceforge-rename-start)
    (let ((width (frame-pixel-width)))
      (execute-kbd-macro (make-string 32 ?x))
      (should (< width (frame-pixel-width)))
      (setq width (frame-pixel-width))
      (execute-kbd-macro (kbd "C-a x"))
      (should (= width (frame-pixel-width))))))

(ert-deftest tf-rn-early ()
  "首次等待期間計時器仍運作，按鍵依序進入輸入欄。"
  (tf-rn-test
    (let ((old (tf-rn-state)) (tf-rn-delay 1.5) tick)
      (kill-new "oWorld")
      (tf-rn-after 0.5 (lambda () (setq tick (traceforge-rename-active-p))))
      (tf-rn-queued (vconcat "Hello" (kbd "<backspace> C-v")))
      (should tick)
      (should (equal (tf-rn-field) "HelloWorld"))
      (should (equal old (tf-rn-state))))))

(ert-deftest tf-rn-early-enter ()
  "開窗前已按 Enter，必須以完整新名稱送出一次。"
  (tf-rn-test
    (tf-rn-queued (vconcat tf-rn-new [return]))
    (tf-rn-request tf-rn-new)
    (should (length= tf-rn-sent 2))
    (should-not (buffer-modified-p tf-rn-source))))

(ert-deftest tf-rn-change ()
  "完成訊息含文件與修改數，來源變更可復原。"
  (tf-rn-test
    (traceforge-rename-start)
    (tf-rn-input tf-rn-new)
    (tf-rn-request tf-rn-new)
    (tf-rn-reply (vector (list :range tf-rn-range :newText tf-rn-new)))
    (funcall (cdr tf-rn-paths) (car tf-rn-paths) nil)
    (tf-rn-finished)
    (should (tf-rn-message "1 份文件"))
    (should (tf-rn-message "1 處"))
    (should (equal (buffer-string) "Hello()\n"))
    (execute-kbd-macro (kbd "C-z"))
    (should (equal (buffer-string) "Greet()\n"))
    (execute-kbd-macro (kbd "C-S-z"))
    (should (equal (buffer-string) "Hello()\n"))))

(ert-deftest tf-rn-empty ()
  "服務沒有修改時須明確說明。"
  (tf-rn-test
    (traceforge-rename-start)
    (tf-rn-input tf-rn-new)
    (tf-rn-reply '(:documentChanges []))
    (tf-rn-finished)
    (should (tf-rn-message "沒有修改"))))

(ert-deftest tf-rn-resource ()
  "服務同時要求改檔名就拒絕整份修改。"
  (tf-rn-test
    (let ((old (tf-rn-state)))
      (traceforge-rename-start)
      (tf-rn-input tf-rn-new)
      (tf-rn-reply '(:documentChanges [(:kind "rename")]))
      (tf-rn-finished)
      (should (tf-rn-message "文字修改"))
      (should (equal old (tf-rn-state))))))

(ert-deftest tf-rn-invalid ()
  "錯誤名稱保留欄位，修正後可送出。"
  (tf-rn-test
    (traceforge-rename-start)
    (dolist (name '("1x" "a b" "x-y"))
      (execute-kbd-macro (kbd "C-a"))
      (tf-rn-input name)
      (should (equal (tf-rn-field) name))
      (should (length= tf-rn-sent 1)))
    (execute-kbd-macro (kbd "C-a"))
    (tf-rn-input "$new")
    (tf-rn-request "$new")))

(ert-deftest tf-rn-python ()
  "Python 拒絕硬關鍵字、錢號，接受軟關鍵字。"
  (tf-rn-test
    (setq major-mode 'python-mode)
    (traceforge-rename-start)
    (dolist (name '("class" "True" "async" "$name"))
      (execute-kbd-macro (kbd "C-a"))
      (tf-rn-input name)
      (should (equal (tf-rn-field) name)))
    (execute-kbd-macro (kbd "C-a"))
    (tf-rn-input "match")
    (tf-rn-request "match")))

(ert-deftest tf-rn-go ()
  "Go 拒絕組合記號和錢號，接受中文及非首位數字。"
  (tf-rn-test
    (setq major-mode 'go-mode)
    (traceforge-rename-start)
    (dolist (name '("á" "$name"))
      (execute-kbd-macro (kbd "C-a"))
      (tf-rn-input name)
      (should (equal (tf-rn-field) name)))
    (execute-kbd-macro (kbd "C-a"))
    (tf-rn-input "新名2")
    (tf-rn-request "新名2")))

(ert-deftest tf-rn-gradle ()
  "已匯入的 Gradle 專案直接交給服務編輯。"
  (tf-rn-test
    (setq tf-rn-import "Gradle")
    (traceforge-rename-start)
    (tf-rn-input tf-rn-new)
    (tf-rn-request tf-rn-new)))

(ert-deftest tf-rn-java ()
  "純 Java 先確認來源目錄。"
  (tf-rn-test
    (setq tf-rn-import nil)
    (traceforge-rename-start)
    (tf-rn-input tf-rn-new)
    (should (eq (caar tf-rn-sent) :workspace/executeCommand))
    (tf-rn-reply (list :org.eclipse.jdt.ls.core.sourcePaths (vector tf-rn-root)))
    (tf-rn-request tf-rn-new)))

(ert-deftest tf-rn-handoff ()
  "來源目錄核對成功但無法移交，立即收回操作。"
  (tf-rn-test
    (setq tf-rn-import nil)
    (traceforge-rename-start)
    (tf-rn-input tf-rn-new)
    (cl-letf (((symbol-function 'traceforge-workspace-edit-start)
               (lambda (&rest _) (user-error "%s" tf-rn-error))))
      (tf-rn-reply (list :org.eclipse.jdt.ls.core.sourcePaths (vector tf-rn-root))))
    (should (tf-rn-message tf-rn-error))
    (tf-rn-finished)))

(defun tf-rn-revoke ()
  "撤銷本次信任。"
  (setq tf-rn-trust nil)
  (run-hooks 'traceforge-trust-ui-session-hook))

(defun tf-rn-interrupt (event)
  "以 EVENT 中斷尚未收到名稱的要求。"
  (let ((old (tf-rn-state)))
    (setq unread-command-events (list ?x event))
    (traceforge-rename-start)
    (should-not unread-command-events)
    (should (equal old (tf-rn-state)))
    (tf-rn-finished)))

(ert-deftest tf-rn-escape ()
  "Esc 丟棄等待時的按鍵。"
  (tf-rn-test (tf-rn-interrupt 'escape)))

(ert-deftest tf-rn-quit ()
  "Ctrl+G 取消名稱查詢。"
  (tf-rn-test (tf-rn-interrupt ?\C-g)))

(ert-deftest tf-rn-timeout ()
  "限時內沒有回覆，丟棄暫存文字。"
  (tf-rn-test
    (let ((traceforge-rename--timeout 0.12) (tf-rn-on-query #'ignore))
      (tf-rn-interrupt ?y)
      (should (tf-rn-message "逾時")))))

(ert-deftest tf-rn-rejected ()
  "服務拒絕改名，交付錯誤原因。"
  (tf-rn-test
    (let ((tf-rn-on-query
           (lambda () (funcall (plist-get (cdar tf-rn-sent) :error-fn)
                               (list :code -1 :message tf-rn-error)))))
      (tf-rn-interrupt ?y)
      (should (tf-rn-message tf-rn-error)))))

(ert-deftest tf-rn-unavailable ()
  "服務回傳空值，提示目前不能改名及稍後重試。"
  (tf-rn-test
    (let ((tf-rn-on-query (lambda () (tf-rn-reply nil))))
      (tf-rn-interrupt ?y)
      (should (tf-rn-message "重試")))))

(ert-deftest tf-rn-lost ()
  "等待時遭快速文件取代，不能取消快速文件。"
  (tf-rn-test
    (let ((tf-rn-on-query (lambda ()
                            (with-current-buffer tf-rn-source
                              (traceforge-lsp-query-request 'hover #'traceforge-lsp-server #'ignore)))))
      (tf-rn-interrupt ?y)
      (should (traceforge-lsp-query-active-p)))))

(defun tf-rn-click ()
  "在原始視窗的第二個字元產生點擊事件。"
  (list 'mouse-1 (posn-at-point 2 (traceforge-workbench-editor-window))))

(ert-deftest tf-rn-wait-click ()
  "等待時點擊原文，僅重送一次滑鼠事件。"
  (tf-rn-test
    (let ((click (tf-rn-click)) (old (tf-rn-state)))
      (setq unread-command-events (list ?x click))
      (traceforge-rename-start)
      (should (equal unread-command-events (list click)))
      (should (equal old (tf-rn-state)))
      (tf-rn-finished))))

(ert-deftest tf-rn-outside ()
  "按下原始視窗即關閉輸入欄。"
  (tf-rn-test
    (let ((click (tf-rn-click)))
      (traceforge-rename-start)
      (execute-kbd-macro (vector click))
      (tf-rn-finished)
      (should (length= tf-rn-sent 1)))))

(ert-deftest tf-rn-stale ()
  "輸入時原文被更改，確認時拒絕繼續。"
  (tf-rn-test
    (traceforge-rename-start)
    (with-current-buffer tf-rn-source (insert "x"))
    (tf-rn-input tf-rn-new)
    (tf-rn-finished)
    (should (length= tf-rn-sent 1))))

(defun tf-rn-abort (how)
  "依 HOW 中止目前要求。"
  (pcase how
    ('stop (traceforge-workbench-stop))
    ('trust (tf-rn-revoke))
    ('cancel (traceforge-rename-cancel))))

(defun tf-rn-end (stage how)
  "在 STAGE 階段以 HOW 結束，不能遺留待辦或工作視窗。"
  (when (eq stage 'prepare)
    (setq unread-command-events (list ?x))
    (tf-rn-after 0.01 (lambda () (tf-rn-abort how))))
  (when (eq stage 'coverage) (setq tf-rn-import nil))
  (traceforge-rename-start)
  (when (memq stage '(coverage edit)) (tf-rn-input tf-rn-new))
  (unless (eq stage 'prepare)
    (should (traceforge-rename-active-p))
    (tf-rn-abort how))
  (should-not (traceforge-rename-active-p))
  (should-not (traceforge-lsp-query-active-p))
  (should (eq (selected-frame) tf-rn-home))
  (should-not (buffer-modified-p tf-rn-source))
  (pcase how
    ('cancel (tf-rn-finished))
    ('stop (should (tf-rn-message "工作台已停用")))
    ('trust (should (tf-rn-message "專案信任狀態已改變")))))

(defmacro tf-rn-stage (stage)
  "分別確認 STAGE 遇到停用、撤銷信任與明確取消的行為。"
  `(progn
     ,@(cl-loop for how in '(stop trust cancel)
                collect `(ert-deftest ,(intern (format "tf-rn-%s-%s" how stage)) ()
                           (tf-rn-test (tf-rn-end ',stage ',how))))))

(tf-rn-stage prepare)
(tf-rn-stage input)
(tf-rn-stage coverage)
(tf-rn-stage edit)

(ert-deftest tf-rn-busy ()
  "等待服務編輯時不接受第二次啟動。"
  (tf-rn-test
    (traceforge-rename-start)
    (tf-rn-input tf-rn-new)
    (should-error (traceforge-rename-start) :type 'user-error)
    (tf-rn-request tf-rn-new)
    (should (length= tf-rn-sent 2))
    (tf-rn-reply '(:documentChanges []))
    (tf-rn-finished)))

(ert-deftest tf-rn-signal ()
  "等待期間真正的中止訊號不得外漏或留下操作。"
  (tf-rn-test
    (let ((tf-rn-on-query (lambda () (setq quit-flag t))))
      (tf-rn-interrupt ?y))))

(defun tf-rn-aligned ()
  "核對輸入欄與舊名第一個字元的絕對位置。"
  (redisplay t)
  (let* ((source (traceforge-workbench-editor-window))
         (body (window-absolute-body-pixel-edges source))
         (pos (posn-x-y (posn-at-point 1 source)))
         (field (window-absolute-body-pixel-edges (selected-window))))
    (should (<= (abs (- (car field) (car body) (car pos))) 1))
    (should (<= (abs (- (cadr field) (cadr body) (cdr pos))) 1))))

(defun tf-rn-resize (width)
  "調整主視窗至 WIDTH 欄並處理尺寸通知。"
  (set-frame-size tf-rn-home width 42)
  (redisplay t)
  (sleep-for 0.1)
  (run-hook-with-args 'window-size-change-functions tf-rn-home))

(ert-deftest tf-rn-position ()
  "主視窗尺寸改變後仍然對齊，原符號不可見就取消。"
  (tf-rn-test
    (unwind-protect
        (progn
          (traceforge-rename-start)
          (tf-rn-aligned)
          (tf-rn-resize 142)
          (tf-rn-aligned)
          (set-window-hscroll (traceforge-workbench-editor-window) 10)
          (tf-rn-resize 148)
          (tf-rn-finished))
      (set-frame-size tf-rn-home 150 42))))

(ert-deftest tf-rn-side-click ()
  "側鍵、滾輪及拖放也須取消，重送一次觸發事件。"
  (dolist (kind '(down-mouse-4 mouse-4 down-mouse-5 mouse-5 wheel-up drag-n-drop))
    (tf-rn-test
      (let ((event (cons kind (cdr (tf-rn-click)))))
        (setq unread-command-events (list ?x event))
        (traceforge-rename-start)
        (should (equal unread-command-events (list event)))
        (tf-rn-finished)))))

(ert-deftest tf-rn-motion ()
  "單純移動滑鼠不會取消或進入輸入欄。"
  (tf-rn-test
    (setq unread-command-events (list ?x (cons 'mouse-movement (cdr (tf-rn-click)))
                                     '(unknown-test-event nil) ?y))
    (traceforge-rename-start)
    (should (equal (tf-rn-field) tf-rn-old))
    (should (equal unread-command-events '(?x ?y)))))

(ert-deftest tf-rn-scale ()
  "扣除兩個實體邊框後，欄位仍能容納一行。"
  (dolist (scale '(1.5 1.0 1.25 1.75 2.0))
    (cl-letf (((symbol-function 'traceforge-popup-px) (lambda (n) (round (* scale n)))))
      (cl-loop for height from 12 to 40
               for units = (traceforge-rename--units height)
               for need = (+ height (* 2 (traceforge-popup-px 1)))
               do (should (>= (traceforge-popup-px units) need))
               and do (should (< (traceforge-popup-px (1- units)) need))))))

(defun tf-rn-run ()
  "在原生視窗驗證符號重新命名。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil create-lockfiles nil)
  (traceforge-actions-mode 1)
  (traceforge-editing-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 150 42)
  (let ((stats (ert-run-tests-batch "^tf-rn-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-rn-run 95)
