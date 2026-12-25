;;; code-mereology-leaf: lisp/sd-leaf-quick-fix.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-quick-fix)
(require 'eglot)

(defconst tf-qf-old "Greet" "原始名稱。")
(defconst tf-qf-new "Hello" "合法的新名稱。")
(defconst tf-qf-range '(:start (:line 0 :character 0) :end (:line 0 :character 5)) "第一行開頭。")
(defconst tf-qf-error "模擬服務錯誤" "可辨識的拒絕訊息。")
(defvar tf-qf-root nil "本次的工作台目錄。")
(defvar tf-qf-source nil "測試文件。")
(defvar tf-qf-trust nil "目前的信任期間。")
(defvar tf-qf-home nil "原工作台視窗。")
(defvar tf-qf-server nil "目前的語言服務。")
(defvar tf-qf-resolve t "服務是否支援解析。")
(defvar tf-qf-items nil "第一次要求的回覆。")
(defvar tf-qf-notes nil "已送出的取消通知。")
(defvar tf-qf-sent nil "提出的要求，最新在前。")
(defvar tf-qf-timers nil "本次測試的計時器。")
(defvar tf-qf-on-query nil "指定首輪要求的特殊行為。")
(defvar tf-qf-messages nil "測試期間記錄的訊息。")
(defconst tf-qf-title "Import List" "預設的建議標題。")
(defconst tf-qf-deferred '(:title "Import List" :kind "quickfix" :data (:pid "3"))
  "需要解析的建議。")

(defun tf-qf-log (format &rest args)
  "保留測試訊息 FORMAT 與 ARGS。"
  (when format (push (apply #'format-message format args) tf-qf-messages)))

(defun tf-qf-message (part)
  "查找包含 PART 的訊息。"
  (seq-find (lambda (text) (string-search part text)) tf-qf-messages))

(defun tf-qf-after (time action)
  "在 TIME 秒後執行 ACTION。"
  (push (run-at-time time nil action) tf-qf-timers))

(defun tf-qf-reply (result)
  "在無關緩衝區交付最新要求的 RESULT。"
  (with-temp-buffer (funcall (plist-get (cdar tf-qf-sent) :success-fn) result)))

(defun tf-qf-rpc (_server method params &rest options)
  "記下 METHOD、PARAMS 與 OPTIONS，只自動送出查詢清單的回覆。"
  (push (cons method (cons :params (cons params options))) tf-qf-sent)
  (when (eq method :textDocument/codeAction)
    (tf-qf-after 0.04 (or tf-qf-on-query (lambda () (tf-qf-reply tf-qf-items)))))
  (list (length tf-qf-sent)))

(defun tf-qf-item (title &optional text)
  "建立 TITLE 建議，以 TEXT 或預設文字替換開頭的識別字。"
  (let* ((file (buffer-file-name tf-qf-source))
         (map (list (intern (concat ":" (eglot-path-to-uri file)))
                    (vector (list :range tf-qf-range :newText (or text tf-qf-new))))))
    (list :title title :kind "quickfix" :edit (list :changes map))))

(defun tf-qf-startup ()
  "建立已被服務接管的文件。"
  (let ((file (expand-file-name "Main.java" tf-qf-root)))
    (with-temp-file file (insert tf-qf-old "()\n"))
    (setq tf-qf-source (find-file-noselect file))
    (traceforge-workbench-start tf-qf-root tf-qf-source))
  (setq tf-qf-home (selected-frame))
  (setq-local eglot--docver 0 eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos
              eglot-current-linepos-function #'eglot-utf-16-linepos)
  (goto-char 3)
  (setq tf-qf-items (vector (tf-qf-item tf-qf-title)))
  (redisplay t)
  (while (read-event nil nil 0.01)))

(defun tf-qf-clean ()
  "移除本次測試的暫存資料與計時器。"
  (mapc #'cancel-timer tf-qf-timers)
  (advice-remove 'message #'tf-qf-log)
  (ignore-errors (traceforge-quick-fix-cancel))
  (traceforge-lsp-query-cancel)
  (traceforge-workbench-stop)
  (when (buffer-live-p tf-qf-source)
    (with-current-buffer tf-qf-source (set-buffer-modified-p nil))
    (kill-buffer tf-qf-source))
  (delete-directory tf-qf-root t))

(defmacro tf-qf-test (&rest body)
  "在原生工作台執行 BODY，使用真正的查詢與編輯介面，控制服務連線及回覆。"
  (declare (indent 0))
  `(let ((tf-qf-root (file-name-as-directory (make-temp-file "tf-修正 " t)))
         (tf-qf-trust (list t)) (tf-qf-server (list t)) (tf-qf-resolve t)
         (traceforge-quick-fix--timeout 3) (transient-mark-mode t)
         tf-qf-home tf-qf-source tf-qf-sent tf-qf-notes tf-qf-items tf-qf-messages tf-qf-timers
         unread-command-events)
     (cl-letf (((symbol-function 'traceforge-trust-ui-session) (lambda () tf-qf-trust))
               ((symbol-function 'traceforge-lsp-server) (lambda () tf-qf-server))
               ((symbol-function 'eglot-server-capable)
                (lambda (provider)
                  (pcase provider
                    (:codeActionProvider (list :resolveProvider tf-qf-resolve))
                    (:hoverProvider t))))
               ((symbol-function 'eglot--managed-buffers) (lambda (_) (list tf-qf-source)))
               ((symbol-function 'eglot--signal-textDocument/didChange) #'ignore)
               ((symbol-function 'jsonrpc-notify)
                (lambda (_ method params) (push (cons method params) tf-qf-notes)))
               ((symbol-function 'jsonrpc-running-p) (lambda (_) t))
               ((symbol-function 'jsonrpc-async-request) #'tf-qf-rpc))
       (unwind-protect
           (progn
             (tf-qf-startup)
             (advice-add 'message :before #'tf-qf-log)
             ,@body)
         (tf-qf-clean)))))

(defun tf-qf-state ()
  "記錄原始文字、修改狀態、游標、捲動與復原紀錄。"
  (with-current-buffer tf-qf-source
    (let ((window (traceforge-workbench-editor-window)))
      (list (buffer-string) (buffer-modified-p) (point) (window-start window)
            (window-hscroll window) (buffer-chars-modified-tick) (copy-tree buffer-undo-list)))))

(defun tf-qf-text ()
  "只讀取實際清單的畫面文字。"
  (should (traceforge-quick-fix-active-p))
  (should (eq (frame-parent (selected-frame)) tf-qf-home))
  (should-not (eq (current-buffer) tf-qf-source))
  (should buffer-read-only)
  (buffer-substring-no-properties (point-min) (point-max)))

(defun tf-qf-open (items)
  "以 ITEMS 開啟清單並讀取顯示文字。"
  (setq tf-qf-items items)
  (traceforge-quick-fix-start)
  (tf-qf-text))

(defun tf-qf-finished ()
  "確認已還原編輯區且操作已釋放。"
  (should-not (traceforge-quick-fix-active-p))
  (should-not (traceforge-quick-fix-cancel))
  (should (eq (selected-frame) tf-qf-home))
  (should (eq (window-buffer) tf-qf-source))
  (with-current-buffer tf-qf-source
    (traceforge-edit-targets-release (traceforge-edit-targets-begin))))

(defun tf-qf-result (name)
  "核對原分頁的 NAME、焦點與釋放狀態。"
  (tf-qf-finished)
  (with-current-buffer tf-qf-source
    (should (equal (buffer-string) (concat name "()\n")))))

(defun tf-qf-queued (keys)
  "在查詢期間交付 KEYS，開窗後透過命令迴圈執行重送的按鍵。"
  (setq unread-command-events (append keys nil))
  (traceforge-quick-fix-start)
  (let ((events unread-command-events))
    (setq unread-command-events nil)
    (should (equal (append keys nil) events))
    (execute-kbd-macro (vconcat events))))

(defun tf-qf-many ()
  "產生分頁用的 24 項互異建議。"
  (vconcat (cl-loop for n from 1 to 24 for name = (format "Fix%02d" n)
                    collect (tf-qf-item name name))))

(defun tf-qf-key (key)
  "在目前視窗派送 KEY。"
  (execute-kbd-macro (kbd key)))

(defun tf-qf-event (kind text)
  "對清單 TEXT 所在列送出 KIND 指標事件。"
  (let* ((at (1+ (string-search text (tf-qf-text))))
         (pos (list (selected-window) at (cons 15 (* at 2)) 0)))
    (execute-kbd-macro (vector (list kind pos)))))

(defmacro tf-qf-line-test (&rest body)
  "在本次測試內依序回覆，不把服務行為帶往其他案例。"
  (declare (indent 0))
  `(let (tf-qf-on-query)
     (tf-qf-test ,@body)))

(defun tf-qf-line (count)
  "在來源前 COUNT 個字元各設一個 Eglot 錯誤，游標移到右括號。"
  (goto-char 7)
  (dotimes (i count)
    (let* ((at (1+ i))
           (raw (list :severity 1 :message "錯誤"
                      :range (list :start (list :line 0 :character i)
                                   :end (list :line 0 :character at))))
           (data (list (cons 'eglot-lsp-diag raw) (cons 'eglot--doc-version 0)))
           (diag (flymake-make-diagnostic (current-buffer) at (1+ at) :error "錯誤" data)))
      (setf (flymake--diag-backend diag) #'eglot-flymake-backend)
      (overlay-put (make-overlay at (1+ at)) 'flymake-diagnostic diag))))

(defun tf-qf-line-answers (&rest answers)
  "依次回覆 ANSWERS 中的向量或執行替代函式。"
  (setq tf-qf-on-query
        (lambda ()
          (let ((answer (pop answers)))
            (if (functionp answer) (funcall answer) (tf-qf-reply answer))))))

(defun tf-qf-line-columns ()
  "依序取得送出的要求起始欄位。"
  (cl-loop for request in (reverse tf-qf-sent)
           for params = (plist-get (cdr request) :params)
           collect (plist-get (plist-get (plist-get params :range) :start) :character)))

(ert-deftest tf-qf-line-caret ()
  "游標處有錯誤時只查一次。"
  (tf-qf-line-test
    (tf-qf-line 3)
    (goto-char 1)
    (tf-qf-open tf-qf-items)
    (should (equal (tf-qf-line-columns) '(0)))
    (tf-qf-key "<escape>")
    (tf-qf-result tf-qf-old)))

(ert-deftest tf-qf-line-third ()
  "前兩次補查為空或只有原標題，第三次才提供新增項目。"
  (tf-qf-line-test
    (tf-qf-line 3)
    (let* ((preferred (append (tf-qf-item "Bravo") '(:isPreferred t)))
           (extra (append (tf-qf-item "Delta") '(:isPreferred t)))
           (orig (vector (tf-qf-item "Alpha") preferred))
           (more (vector (tf-qf-item "Charlie") (tf-qf-item "Bravo") extra)))
      (tf-qf-line-answers orig [] (vector (tf-qf-item "Alpha" "重複")) more)
      (let ((text (tf-qf-open orig)))
        (should (equal (tf-qf-line-columns) '(6 0 1 2)))
        (should (< (string-search "Bravo" text) (string-search "Alpha" text)
                   (string-search "Delta" text) (string-search "Charlie" text)))
        (should (= 2 (length (split-string text "Bravo")))))
      (tf-qf-key "<return>")
      (tf-qf-result tf-qf-new))))

(ert-deftest tf-qf-line-first ()
  "第一個補查有新增選項就停，保留原來的初選。"
  (tf-qf-line-test
    (tf-qf-line 3)
    (tf-qf-line-answers tf-qf-items (vector (append (tf-qf-item "Other" "其他") '(:isPreferred t))))
    (should (string-search "Other" (tf-qf-open tf-qf-items)))
    (should (equal (tf-qf-line-columns) '(6 0)))
    (tf-qf-key "<return>")
    (tf-qf-result tf-qf-new)))

(ert-deftest tf-qf-line-resolve ()
  "原結果為空或全不支援，仍可解析並套用補充項目，未存檔且可復原。"
  (dolist (initial '([] [(:title "不支援" :command "never")]))
    (tf-qf-line-test
      (tf-qf-line 1)
      (tf-qf-line-answers initial (vector tf-qf-deferred))
      (should (string-search tf-qf-title (tf-qf-open initial)))
      (tf-qf-key "<return>")
      (should (eq (caar tf-qf-sent) :codeAction/resolve))
      (should (equal (plist-get (cdar tf-qf-sent) :params) tf-qf-deferred))
      (tf-qf-reply (tf-qf-item tf-qf-title))
      (tf-qf-result tf-qf-new)
      (should (buffer-modified-p))
      (undo-boundary)
      (undo-only 1)
      (should (equal (buffer-string) "Greet()\n")))))

(defun tf-qf-line-failure (kind)
  "產生補查失敗 KIND 的回覆。"
  (pcase kind
    ('timeout #'ignore)
    ('error #'tf-qf-fail)
    ('malformed "格式錯誤")))

(ert-deftest tf-qf-line-preserve ()
  "補查報錯、逾時或回覆格式錯誤時，原項目仍可套用。"
  (dolist (kind '(timeout error malformed))
    (tf-qf-line-test
      (tf-qf-line 2)
      (tf-qf-line-answers tf-qf-items (tf-qf-line-failure kind))
      (let ((start (float-time)))
        (should (string-search tf-qf-title (tf-qf-open tf-qf-items)))
        (when (eq kind 'timeout) (should (< (- (float-time) start) 2))))
      (should (equal (tf-qf-line-columns) '(6 0)))
      (should (length= tf-qf-notes (if (eq kind 'timeout) 1 0)))
      (tf-qf-key "<return>")
      (tf-qf-result tf-qf-new))))

(ert-deftest tf-qf-line-failure ()
  "若原清單沒有可用項目，顯示補查失敗原因。"
  (pcase-dolist (`(,kind ,reason) `((timeout "逾時") (error ,tf-qf-error) (malformed "格式錯誤")))
    (tf-qf-line-test
      (let ((traceforge-quick-fix--timeout 0.5))
        (tf-qf-line 2)
        (tf-qf-line-answers [] (tf-qf-line-failure kind))
        (tf-qf-refused [] reason)
        (should (equal (tf-qf-line-columns) '(6 0)))
        (should (length= tf-qf-notes (if (eq kind 'timeout) 1 0)))))))

(ert-deftest tf-qf-line-empty ()
  "補查成功但沒有可用項目時保留首輪提示。"
  (tf-qf-line-test
    (tf-qf-line 2)
    (tf-qf-line-answers [(:title "不可執行" :command "never")] [] [])
    (tf-qf-refused [] "目前不支援")
    (should (equal (tf-qf-line-columns) '(6 0 1)))))

(ert-deftest tf-qf-line-reject ()
  "首輪失敗時不補查。"
  (tf-qf-line-test
    (tf-qf-line 2)
    (tf-qf-line-answers #'tf-qf-fail tf-qf-items)
    (tf-qf-refused [] tf-qf-error)
    (should (equal (tf-qf-line-columns) '(6)))))

(ert-deftest tf-qf-line-cancel ()
  "補查等待期間按 Esc 或點擊都取消整個操作，點擊只送回一次。"
  (dolist (kind '(escape mouse-3))
    (tf-qf-line-test
      (tf-qf-line 2)
      (let ((event (if (eq kind 'escape) 'escape (list kind (posn-at-point 3)))))
        (tf-qf-line-answers tf-qf-items (lambda () (setq unread-command-events (list event))))
        (traceforge-quick-fix-start)
        (should (equal (tf-qf-line-columns) '(6 0)))
        (should (length= tf-qf-notes 1))
        (should (equal unread-command-events (and (consp event) (list event))))
        (setq unread-command-events nil)
        (tf-qf-result tf-qf-old)))))

(ert-deftest tf-qf-line-lost ()
  "補查被取代時不回退原建議，不取消後來的查詢。"
  (tf-qf-line-test
    (tf-qf-line 1)
    (tf-qf-line-answers tf-qf-items #'tf-qf-replace)
    (tf-qf-refused tf-qf-items "失效")
    (should (traceforge-lsp-query-active-p))))

(ert-deftest tf-qf-line-keys ()
  "兩段等待收到的按鍵依序交回清單。"
  (tf-qf-line-test
    (tf-qf-line 1)
    (let ((unread-command-events '(?a)))
      (tf-qf-line-answers tf-qf-items
                          (lambda ()
                            (setq unread-command-events '(?b return))
                            (tf-qf-after 0.06 (lambda () (tf-qf-reply (vector (tf-qf-item "AB" "Extra")))))))
      (traceforge-quick-fix-start)
      (should (equal unread-command-events '(?a ?b return)))
      (setq unread-command-events nil)
      (execute-kbd-macro [?a ?b return])
      (tf-qf-result "Extra"))))

(defun tf-qf-line-mutate (kind)
  "依 KIND 改變來源情境。"
  (with-current-buffer tf-qf-source
    (pcase kind
      ('point (goto-char 6))
      ('mark (push-mark 4 t t))
      ('text (save-excursion (insert "新增")))
      ('version (cl-incf eglot--docver))
      ('server (setq tf-qf-server (list t))))))

(defun tf-qf-line-rejected (kind columns)
  "確認 KIND 情境僅查詢 COLUMNS，遲到回覆也不套用。"
  (traceforge-quick-fix-start)
  (tf-qf-finished)
  (tf-qf-reply tf-qf-items)
  (tf-qf-finished)
  (should (equal (tf-qf-line-columns) columns))
  (should (equal (buffer-string) (if (eq kind 'text) "Greet(新增)\n" "Greet()\n"))))

(ert-deftest tf-qf-line-between ()
  "首輪回覆後、補查前改變文字，不再補查。"
  (tf-qf-line-test
    (tf-qf-line 2)
    (tf-qf-line-answers (lambda () (tf-qf-reply tf-qf-items) (tf-qf-line-mutate 'text)))
    (tf-qf-line-rejected 'text '(6))))

(ert-deftest tf-qf-line-changed ()
  "補查中改變內容、版本、游標、選區或服務，不再查下一筆或顯示原建議。"
  (dolist (kind '(text version point mark server))
    (tf-qf-line-test
      (tf-qf-line 2)
      (tf-qf-line-answers tf-qf-items (lambda () (tf-qf-line-mutate kind) (tf-qf-reply [])))
      (tf-qf-line-rejected kind '(6 0)))))

(ert-deftest tf-qf-single ()
  "單項也要選，確認前保持原文，直接修改無須解析。"
  (tf-qf-test
    (let ((old (tf-qf-state)))
      (should (string-search tf-qf-title (tf-qf-open tf-qf-items)))
      (should (equal old (tf-qf-state))))
    (tf-qf-key "<return>")
    (tf-qf-result tf-qf-new)
    (should (equal (mapcar #'car tf-qf-sent) '(:textDocument/codeAction)))
    (should (tf-qf-message "1 處"))
    (undo-boundary)
    (undo-only 1)
    (should (equal (buffer-string) "Greet()\n"))))

(ert-deftest tf-qf-fast ()
  "查詢中收到 Enter 只套用一次，不插入換行。"
  (tf-qf-test
    (tf-qf-queued [return])
    (tf-qf-result tf-qf-new)
    (should (length= tf-qf-sent 1))))

(ert-deftest tf-qf-fast-filter ()
  "查詢中收到搜尋文字與 Enter，交給清單而不會插入原文。"
  (tf-qf-test
    (setq tf-qf-items (tf-qf-many))
    (tf-qf-queued [?x ?1 ?8 return])
    (tf-qf-result "Fix18")))

(ert-deftest tf-qf-keypad-enter ()
  "數字鍵盤的 Enter 可以在查詢期間先按。"
  (tf-qf-test
    (tf-qf-queued [kp-enter])
    (tf-qf-result tf-qf-new)))

(ert-deftest tf-qf-keypad-filter ()
  "數字鍵盤可以輸入篩選文字。"
  (tf-qf-test
    (tf-qf-open (tf-qf-many))
    (execute-kbd-macro [kp-1 kp-8 return])
    (tf-qf-result "Fix18")))

(ert-deftest tf-qf-keypad-move ()
  "數字鍵盤可導覽並確認。"
  (tf-qf-test
    (tf-qf-open (tf-qf-many))
    (execute-kbd-macro [kp-end])
    (should (string-search "Fix24" (tf-qf-text)))
    (execute-kbd-macro [kp-home])
    (should (string-search "Fix01" (tf-qf-text)))
    (execute-kbd-macro [kp-next])
    (should (string-search "Fix11" (tf-qf-text)))
    (execute-kbd-macro [kp-prior kp-down kp-down kp-up kp-enter])
    (tf-qf-result "Fix02")))

(ert-deftest tf-qf-keypad-math ()
  "數字鍵盤的小數點與運算符號均能篩選。"
  (tf-qf-test
    (tf-qf-open (vector (tf-qf-item "Other" "A") (tf-qf-item "12.3+-*/" "B")))
    (execute-kbd-macro [kp-1 kp-2 kp-decimal kp-3 kp-add kp-subtract kp-multiply kp-divide])
    (should (string-search "12.3+-*/" (car (split-string (tf-qf-text) "\n"))))
    (tf-qf-key "<return>")
    (tf-qf-result "B")))

(ert-deftest tf-qf-order ()
  "優先項目在前，同組維持服務次序。"
  (tf-qf-test
    (let* ((first (append (tf-qf-item "Zulu" "Z") '(:isPreferred t)))
           (second (append (tf-qf-item "Alpha") '(:isPreferred t)))
           (third (append (tf-qf-item "Lime") '(:isPreferred :json-false)))
           (text (tf-qf-open (vector third first (tf-qf-item "Apple") second))))
      (should (< (string-search "Zulu" text) (string-search "Alpha" text)
                 (string-search "Lime" text) (string-search "Apple" text))))
    (tf-qf-key "<return>")
    (tf-qf-result "Z")))

(ert-deftest tf-qf-duplicates ()
  "同名建議可個別選取。"
  (tf-qf-test
    (tf-qf-open (vector (tf-qf-item "Same" "A") (tf-qf-item "Same" "B")))
    (tf-qf-key "<down> <return>")
    (tf-qf-result "B")))

(ert-deftest tf-qf-page ()
  "最多十列，翻頁與首尾鍵保持選取可見。"
  (tf-qf-test
    (let ((text (tf-qf-open (tf-qf-many))))
      (should (string-search "Fix10" text))
      (should-not (string-search "Fix11" text)))
    (tf-qf-key "<end> <down>")
    (should (string-search "Fix24" (tf-qf-text)))
    (tf-qf-key "<home> <up> <next>")
    (should (string-search "Fix11" (tf-qf-text)))
    (tf-qf-key "<prior> <next> <up> <return>")
    (tf-qf-result "Fix10")))

(ert-deftest tf-qf-click ()
  "捲動後左鍵單擊選中可見列。"
  (tf-qf-test
    (tf-qf-open (tf-qf-many))
    (tf-qf-event 'wheel-down "Fix03")
    (should (string-search "Fix11" (tf-qf-text)))
    (tf-qf-event 'mouse-1 "Fix11")
    (tf-qf-result "Fix11")))

(ert-deftest tf-qf-still ()
  "靜止滑鼠造成的第一個位置通知不改變初選。"
  (tf-qf-test
    (tf-qf-open (tf-qf-many))
    (tf-qf-event 'mouse-movement "Fix02")
    (tf-qf-key "<return>")
    (tf-qf-result "Fix01")))

(ert-deftest tf-qf-anchor ()
  "列首為高字，游標在一般字時清單上緣仍須對齊整列底端。"
  (tf-qf-test
    (overlay-put (make-overlay 1 2) 'face '(:height 2.0))
    (redisplay t)
    (pcase-let ((`(,_ ,top ,bottom) (traceforge-popup-anchor (selected-window))))
      (should (> (- bottom top) (frame-char-height tf-qf-home)))
      (tf-qf-open tf-qf-items)
      (should (= (cdr (frame-position (selected-frame))) bottom)))
    (tf-qf-key "<escape>")
    (tf-qf-result tf-qf-old)))

(ert-deftest tf-qf-hover ()
  "在不同列間移動滑鼠後按 Enter，採用最後一列。"
  (tf-qf-test
    (tf-qf-open (tf-qf-many))
    (tf-qf-event 'mouse-movement "Fix02")
    (tf-qf-event 'mouse-movement "Fix03")
    (tf-qf-key "<return>")
    (tf-qf-result "Fix03")))

(ert-deftest tf-qf-filter ()
  "中文、空格及不分大小寫連續篩選，輸入顯示在頂端。"
  (tf-qf-test
    (tf-qf-open (vector (tf-qf-item "中文Abc" "A") (tf-qf-item "中文 Abc" "B")))
    (execute-kbd-macro [?文 32 ?a ?x backspace])
    (let ((text (tf-qf-text)))
      (should (string-search "文 a" (car (split-string text "\n"))))
      (should (string-search "中文 Abc" text))
      (should-not (string-search "中文Abc" text)))
    (tf-qf-key "<return>")
    (tf-qf-result "B")))

(ert-deftest tf-qf-no-match ()
  "查無結果時 Enter 不關窗，先 Esc 清空再 Esc 取消。"
  (tf-qf-test
    (tf-qf-open tf-qf-items)
    (tf-qf-key "z <return>")
    (should (string-search "沒有符合" (tf-qf-text)))
    (tf-qf-key "<escape>")
    (should (string-search tf-qf-title (tf-qf-text)))
    (tf-qf-key "<escape>")
    (tf-qf-result tf-qf-old)))

(ert-deftest tf-qf-dismiss ()
  "Alt+F4 和 Ctrl+G 即使有篩選也直接取消，隨後可再啟動。"
  (tf-qf-test
    (dolist (key '("x M-<f4>" "x C-g"))
      (tf-qf-open (tf-qf-many))
      (tf-qf-key key)
      (tf-qf-result tf-qf-old))))

(ert-deftest tf-qf-outside ()
  "點擊主視窗關閉，沒有選取建議。"
  (tf-qf-test
    (let ((pos (posn-at-point 2)))
      (tf-qf-open tf-qf-items)
      (let ((last-input-event (list 'down-mouse-1 pos)) (this-command #'mouse-set-point))
        (run-hooks 'pre-command-hook)))
    (tf-qf-result tf-qf-old)))

(ert-deftest tf-qf-layout ()
  "長標題在較小視窗內省略，主視窗縮放後仍能選取。"
  (tf-qf-test
    (let ((width (frame-width)) (height (frame-height)))
      (unwind-protect
          (progn
            (set-frame-size tf-qf-home 90 20)
            (redisplay t)
            (let ((title (make-string 1000 ?W)))
              (should (string-search "…" (tf-qf-open (vector (tf-qf-item title)))))
              (should (<= (frame-outer-width) (frame-pixel-width tf-qf-home))))
            (set-frame-size tf-qf-home 100 25)
            (redisplay t)
            (tf-qf-key "<return>")
            (tf-qf-result tf-qf-new))
        (set-frame-size tf-qf-home width height)))))

(ert-deftest tf-qf-themes ()
  "深淺介面都保留目前選取的醒目樣式。"
  (tf-qf-test
    (unwind-protect
        (dolist (theme '("Islands Dark" "Islands Light"))
          (traceforge-appearance-apply (list :theme theme))
          (let* ((text (tf-qf-open (tf-qf-many)))
                 (a (1+ (string-search "Fix01" text))) (b (1+ (string-search "Fix02" text)))
                 (selected (get-text-property a 'face)))
            (should selected)
            (should-not (equal selected (get-text-property b 'face)))
            (tf-qf-key "<down>")
            (should (equal selected (get-text-property b 'face)))
            (tf-qf-key "<escape>")
            (tf-qf-result tf-qf-old)))
      (traceforge-appearance-apply (traceforge-appearance-defaults)))))

(defun tf-qf-refused (items reason)
  "驗證 ITEMS 只顯示 REASON，暫存按鍵不留在來源。"
  (setq tf-qf-items items tf-qf-messages nil unread-command-events '(?x return))
  (traceforge-quick-fix-start)
  (should-not unread-command-events)
  (should (tf-qf-message reason))
  (tf-qf-result tf-qf-old))

(ert-deftest tf-qf-empty ()
  "無建議與無法使用的建議分開提示。"
  (tf-qf-test
    (dolist (empty '(nil [])) (tf-qf-refused empty "沒有快速修正"))
    (let ((tf-qf-resolve :json-false))
      (tf-qf-refused (vector tf-qf-deferred) "服務有建議，但目前不支援"))
    (tf-qf-refused [(:title "Only" :command "do")] "服務有建議，但目前不支援")))

(ert-deftest tf-qf-mixed ()
  "略過錯誤、命令、停用與非修正，不保留伺服器提供的顯示屬性。"
  (tf-qf-test
    (let* ((item (tf-qf-item (propertize "Good" 'display "Bad")))
           (good (append (plist-put item :kind "quickfix.import") '(:command nil :disabled nil)))
           (items (vector 42 nil '(:kind "quickfix" :title "  ") '(:title "Bad\nText" :kind "quickfix")
                          '(:title 1 :kind "quickfix") '(:title "Bad" :kind "quickfix.")
                          '(:title "Bad" :kind "quickfix" :edit "wrong")
                          (plist-put (tf-qf-item "Bad") :kind "quickfix2")
                          (plist-put (tf-qf-item "Bad") :kind "refactor")
                          (append (tf-qf-item "Bad") '(:disabled (:reason "X")))
                          (append (tf-qf-item "Bad") '(:command (:command "go"))) good))
           (text (tf-qf-open items)))
      (should-not (string-search "Bad" text))
      (should-not (get-text-property (1+ (string-search "Good" text)) 'display)))
    (tf-qf-key "<return>")
    (tf-qf-result tf-qf-new)))

(ert-deftest tf-qf-no-change ()
  "等值修正不弄髒分頁。"
  (tf-qf-test
    (let ((old (tf-qf-state)))
      (tf-qf-open (vector (tf-qf-item tf-qf-title tf-qf-old)))
      (tf-qf-key "<return>")
      (tf-qf-result tf-qf-old)
      (should (tf-qf-message "沒有變更"))
      (should (equal old (tf-qf-state))))))

(ert-deftest tf-qf-other-file ()
  "夾帶另一份文件的修改時，連原分頁的修改也不套用。"
  (tf-qf-test
    (let* ((item (tf-qf-item "Two files"))
           (changes (plist-get (plist-get item :edit) :changes))
           (uri (eglot-path-to-uri (expand-file-name "Other.java" tf-qf-root))))
      (nconc changes (list (intern (concat ":" uri)) (cadr changes)))
      (tf-qf-open (vector item))
      (tf-qf-key "<return>")
      (should (tf-qf-message "其他文件"))
      (tf-qf-result tf-qf-old))))

(defun tf-qf-resolving ()
  "選定需要解析的一項，確認只送出這一項。"
  (tf-qf-open (vector '(:title "A" :kind "quickfix") tf-qf-deferred))
  (should (eq (caar tf-qf-sent) :textDocument/codeAction))
  (tf-qf-key "<down> <return>")
  (should (eq (selected-frame) tf-qf-home))
  (should (traceforge-quick-fix-active-p))
  (should (eq (caar tf-qf-sent) :codeAction/resolve))
  (should (equal (plist-get (cdar tf-qf-sent) :params) tf-qf-deferred)))

(ert-deftest tf-qf-resolve ()
  "只解析選中的原始項目。"
  (tf-qf-test
    (tf-qf-resolving)
    (tf-qf-reply (tf-qf-item tf-qf-title))
    (tf-qf-result tf-qf-new)
    (should (length= tf-qf-sent 2))))

(ert-deftest tf-qf-no-data ()
  "不要求 data，也不要求解析結果再附種類。"
  (tf-qf-test
    (tf-qf-open [(:title "A" :kind "quickfix" :edit nil :command nil :disabled nil)])
    (tf-qf-key "<return>")
    (tf-qf-reply (list :title "A" :edit (plist-get (tf-qf-item "A") :edit)))
    (tf-qf-result tf-qf-new)))

(ert-deftest tf-qf-reject-resolved ()
  "拒絕不同建議、命令、空白、檔案操作和停用結果並回報。"
  (tf-qf-test
    (let* ((item (tf-qf-item tf-qf-title))
           (others (list nil 5 tf-qf-deferred (tf-qf-item "Wrong")
                         (plist-put (tf-qf-item tf-qf-title) :kind "quickfix.other")
                         (append item '(:command (:command "run")))
                         (append item '(:disabled (:reason "no")))
                         (append tf-qf-deferred '(:edit (:changes nil)))
                         (append tf-qf-deferred '(:edit (:documentChanges [(:kind "create")]))))))
      (dolist (bad others)
        (tf-qf-resolving)
        (setq tf-qf-messages nil)
        (tf-qf-reply bad)
        (should tf-qf-messages)
        (tf-qf-result tf-qf-old)))))

(defun tf-qf-replace ()
  "讓快速文件取代目前要求。"
  (with-current-buffer tf-qf-source
    (traceforge-lsp-query-request 'hover #'traceforge-lsp-server #'ignore)))

(defun tf-qf-fail ()
  "送出服務錯誤。"
  (funcall (plist-get (cdar tf-qf-sent) :error-fn) (list :code -1 :message tf-qf-error)))

(ert-deftest tf-qf-blocked ()
  "唯讀、沒有信任、缺少服務或操作中都不送要求。"
  (tf-qf-test
    (let ((buffer-read-only t)) (should-error (traceforge-quick-fix-start) :type 'user-error))
    (let (tf-qf-trust) (should-error (traceforge-quick-fix-start) :type 'user-error))
    (let (tf-qf-server) (should-error (traceforge-quick-fix-start) :type 'user-error))
    (let ((scope (traceforge-edit-targets-begin)))
      (unwind-protect
          (should-error (traceforge-quick-fix-start) :type 'user-error)
        (traceforge-edit-targets-release scope)))
    (should-not tf-qf-sent)
    (tf-qf-result tf-qf-old)))

(ert-deftest tf-qf-wait-cancel ()
  "在等待中按 Esc，清掉先前輸入並忽略遲到的回覆。"
  (tf-qf-test
    (setq unread-command-events '(?a escape))
    (traceforge-quick-fix-start)
    (should-not unread-command-events)
    (should (length= tf-qf-notes 1))
    (tf-qf-reply tf-qf-items)
    (tf-qf-result tf-qf-old)))

(ert-deftest tf-qf-wait-expired ()
  "逾時後取消服務要求。"
  (tf-qf-test
    (let ((traceforge-quick-fix--timeout 0.12) (tf-qf-on-query #'ignore))
      (tf-qf-refused tf-qf-items "逾時")
      (should (length= tf-qf-notes 1)))))

(ert-deftest tf-qf-wait-error ()
  "交付服務的錯誤訊息。"
  (tf-qf-test
    (let ((tf-qf-on-query #'tf-qf-fail))
      (tf-qf-refused tf-qf-items tf-qf-error))))

(ert-deftest tf-qf-wait-lost ()
  "首輪被取代，不撤銷後續查詢。"
  (tf-qf-test
    (let ((tf-qf-on-query #'tf-qf-replace))
      (tf-qf-refused tf-qf-items "失效")
      (should (traceforge-lsp-query-active-p)))))

(ert-deftest tf-qf-resolve-error ()
  "回報解析被拒或逾時，忽略隨後的回覆。"
  (tf-qf-test
    (tf-qf-resolving)
    (tf-qf-fail)
    (should (tf-qf-message tf-qf-error))
    (tf-qf-result tf-qf-old)
    (tf-qf-resolving)
    (funcall (plist-get (cdar tf-qf-sent) :timeout-fn))
    (should (tf-qf-message "逾時"))
    (tf-qf-reply (tf-qf-item tf-qf-title))
    (tf-qf-result tf-qf-old)))

(ert-deftest tf-qf-resolve-lost ()
  "解析被快速文件取代時，清理操作並保留新查詢。"
  (tf-qf-test
    (tf-qf-resolving)
    (tf-qf-replace)
    (sleep-for 0.05)
    (should (tf-qf-message "失效"))
    (should (traceforge-lsp-query-active-p))
    (tf-qf-result tf-qf-old)))

(ert-deftest tf-qf-resolve-late ()
  "已取消的解析不能改寫新清單。"
  (tf-qf-test
    (tf-qf-resolving)
    (let ((reply (plist-get (cdar tf-qf-sent) :success-fn)))
      (should (traceforge-quick-fix-cancel))
      (tf-qf-result tf-qf-old)
      (tf-qf-open (tf-qf-many))
      (funcall reply (tf-qf-item tf-qf-title))
      (tf-qf-key "<return>")
      (tf-qf-result "Fix01"))))

(defun tf-qf-abort (phase how)
  "在 PHASE 階段以 HOW 結束工作台操作。"
  (if (eq phase 'list) (tf-qf-open tf-qf-items) (tf-qf-resolving))
  (pcase how
    ('cancel (should (traceforge-quick-fix-cancel)) (tf-qf-finished))
    ('stop (traceforge-workbench-stop) (should (tf-qf-message "工作台已停用")))
    ('trust (setq tf-qf-trust nil)
            (run-hooks 'traceforge-trust-ui-session-hook)
            (should (tf-qf-message "信任狀態已改變"))))
  (should-not (traceforge-quick-fix-active-p))
  (should-not (traceforge-lsp-query-active-p))
  (should (eq (selected-frame) tf-qf-home))
  (should-not (buffer-modified-p tf-qf-source)))

(ert-deftest tf-qf-selection ()
  "選區兩端不變時可選取和解析。"
  (tf-qf-test
    (push-mark 6 t t)
    (tf-qf-resolving)
    (should (equal (plist-get (plist-get (cdr (cadr tf-qf-sent)) :params) :range)
                   '(:start (:line 0 :character 2) :end (:line 0 :character 5))))
    (tf-qf-reply (tf-qf-item tf-qf-title))
    (tf-qf-result tf-qf-new)))

(defun tf-qf-change (what)
  "只改動 WHAT，使目前建議過期。"
  (with-current-buffer tf-qf-source
    (pcase what
      ('point (set-window-point (traceforge-workbench-editor-window) 4))
      ('mark (push-mark 4 t t))
      ('text (save-excursion (goto-char (point-max)) (insert "x")))
      ('version (cl-incf eglot--docver))
      ('server (setq tf-qf-server (list t)))
      ('tab (set-window-buffer (traceforge-workbench-editor-window) (get-buffer-create "*scratch*"))))))

(defun tf-qf-stale (phase what)
  "在 PHASE 階段改變 WHAT，不能套用舊建議。"
  (when (eq what 'mark) (push-mark 6 t t))
  (if (eq phase 'list) (tf-qf-open tf-qf-items) (tf-qf-resolving))
  (tf-qf-change what)
  (setq tf-qf-messages nil)
  (let ((before (with-current-buffer tf-qf-source (buffer-string))))
    (if (eq phase 'list) (tf-qf-key "<return>") (tf-qf-reply (tf-qf-item tf-qf-title)))
    (sleep-for 0.05)
    (when (eq what 'point) (should (= (window-point (traceforge-workbench-editor-window)) 4)))
    (should (seq-some (lambda (s) (string-match-p "改變\\|失效\\|不符\\|變動" s)) tf-qf-messages))
    (should (equal before (with-current-buffer tf-qf-source (buffer-string)))))
  (when (eq what 'tab)
    (should-not (eq (window-buffer) tf-qf-source))
    (set-window-buffer (traceforge-workbench-editor-window) tf-qf-source))
  (tf-qf-finished))

(defmacro tf-qf-phase (phase)
  "為 PHASE 分別驗證失效與外部中止。"
  `(progn
     ,@(cl-loop for what in '(point mark text version server tab stop trust cancel)
                for fn = (if (memq what '(stop trust cancel)) 'tf-qf-abort 'tf-qf-stale)
                collect `(ert-deftest ,(intern (format "tf-qf-%s-%s" phase what)) ()
                           (tf-qf-test (,fn ',phase ',what))))))

(tf-qf-phase list)
(tf-qf-phase resolving)

(defconst tf-qf-peer-file "Other.java" "另一份待修改的文件。")
(defconst tf-qf-peer-draft "Greet(); // 草稿\n" "其他分頁尚未存檔的文字。")
(defconst tf-qf-peer-new "Hello(); // 草稿\n" "保留草稿的結果。")
(defvar tf-qf-peer nil "本次的其他分頁。")
(defvar tf-qf-paths nil "最新的整批路徑檢查。")
(defvar tf-qf-canceled nil "已撤銷的路徑檢查。")

(defun tf-qf-peer-open ()
  "在同一服務開啟含草稿的第二份檔案，回到來源。"
  (let ((file (expand-file-name tf-qf-peer-file tf-qf-root)))
    (with-temp-file file (insert tf-qf-old "();\n"))
    (traceforge-workbench-open file)
    (setq tf-qf-peer (current-buffer))
    (setq-local eglot--docver 1 eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos
                eglot-current-linepos-function #'eglot-utf-16-linepos)
    (goto-char (point-min))
    (end-of-line)
    (insert " // 草稿")
    (traceforge-workbench-open (buffer-file-name tf-qf-source))
    (goto-char 3)))

(defmacro tf-qf-peer-test (&rest body)
  "為 BODY 開啟兩份文件並控制路徑檢查的交付。"
  (declare (indent 0))
  `(tf-qf-line-test
     (let (tf-qf-peer tf-qf-paths tf-qf-canceled)
       (cl-letf (((symbol-function 'traceforge-edit-paths-check)
                  (lambda (files callback) (setq tf-qf-paths (cons files callback))))
                 ((symbol-function 'traceforge-edit-paths-cancel)
                  (lambda (job) (push job tf-qf-canceled)))
                 ((symbol-function 'eglot--managed-buffers) (lambda (_) (traceforge-workbench-tabs))))
         (unwind-protect
             (progn (tf-qf-peer-open) ,@body)
           (when (buffer-live-p tf-qf-peer)
             (with-current-buffer tf-qf-peer (set-buffer-modified-p nil))
             (kill-buffer tf-qf-peer)))))))

(defun tf-qf-peer-text ()
  "讀取其他分頁的文字。"
  (with-current-buffer tf-qf-peer (buffer-string)))

(defun tf-qf-peer-item (&optional both text)
  "製作修改其他分頁的建議。BOTH 時也改來源，TEXT 預設為新名稱。"
  (let* ((item (tf-qf-item tf-qf-title))
         (edit (plist-get item :edit))
         (uri (eglot-path-to-uri (expand-file-name tf-qf-peer-file tf-qf-root)))
         (extra (list (intern (concat ":" uri)) (vector (list :range tf-qf-range :newText (or text tf-qf-new))))))
    (plist-put edit :changes (append (and both (plist-get edit :changes)) extra))
    item))

(defun tf-qf-peer-wait ()
  "檢查期間保留來源焦點與其他分頁的草稿。"
  (should (traceforge-quick-fix-active-p))
  (should (eq (window-buffer) tf-qf-source))
  (should (equal (tf-qf-peer-text) tf-qf-peer-draft))
  (should (member (buffer-file-name tf-qf-peer) (car tf-qf-paths)))
  (should (string-search "Esc" (or (tf-qf-message "正在檢查") ""))))

(defun tf-qf-peer-start (&optional both)
  "確認直接修改另一檔的建議並等候路徑檢查，BOTH 時也改來源。"
  (tf-qf-open (vector (tf-qf-peer-item both)))
  (tf-qf-key "<return>")
  (tf-qf-peer-wait))

(defun tf-qf-peer-pass ()
  "從非編輯分頁交付路徑核准。"
  (with-temp-buffer (funcall (cdr tf-qf-paths) (car tf-qf-paths) nil)))

(defun tf-qf-peer-success ()
  "核對只改其他分頁時的提示和焦點。"
  (tf-qf-peer-pass)
  (tf-qf-result tf-qf-old)
  (should (equal (tf-qf-peer-text) tf-qf-peer-new))
  (let ((note (tf-qf-message "1 份文件、1 處")))
    (should note)
    (should (string-search (buffer-file-name tf-qf-peer) note))
    (should (string-search "復原" note))))

(ert-deftest tf-qf-peer-direct ()
  "直接附修改時一次確認，兩份文件共用復原與重做。"
  (tf-qf-peer-test
    (tf-qf-peer-start t)
    (tf-qf-peer-pass)
    (tf-qf-result tf-qf-new)
    (should (equal (tf-qf-peer-text) tf-qf-peer-new))
    (should (tf-qf-message "2 份文件、2 處"))
    (should (length= tf-qf-sent 1))
    (should (traceforge-edit-batch-replay 'undo))
    (tf-qf-result tf-qf-old)
    (should (equal (tf-qf-peer-text) tf-qf-peer-draft))
    (should (traceforge-edit-batch-replay 'redo))
    (tf-qf-result tf-qf-new)
    (should (equal (tf-qf-peer-text) tf-qf-peer-new))))

(ert-deftest tf-qf-peer-resolved ()
  "僅目標改動時指出復原位置。"
  (tf-qf-peer-test
    (tf-qf-resolving)
    (tf-qf-reply (tf-qf-peer-item))
    (tf-qf-peer-wait)
    (tf-qf-peer-success)
    (should (length= tf-qf-sent 2))))

(ert-deftest tf-qf-peer-line ()
  "補查取得的建議也能修改其他分頁。"
  (tf-qf-peer-test
    (tf-qf-line 1)
    (tf-qf-line-answers [] (vector (tf-qf-peer-item)))
    (tf-qf-open [])
    (tf-qf-key "<return>")
    (tf-qf-peer-wait)
    (tf-qf-peer-success)
    (should (equal (tf-qf-line-columns) '(6 0)))))

(ert-deftest tf-qf-peer-no-change ()
  "目標沒有實際變動，不顯示復原路徑。"
  (tf-qf-peer-test
    (tf-qf-open (vector (tf-qf-peer-item nil tf-qf-old)))
    (tf-qf-key "<return>")
    (tf-qf-peer-wait)
    (tf-qf-peer-pass)
    (tf-qf-result tf-qf-old)
    (should (tf-qf-message "沒有變更"))
    (should-not (tf-qf-message "復原"))))

(ert-deftest tf-qf-peer-missing ()
  "沒有其他分頁時仍須指出缺少的檔名與開啟後的步驟。"
  (tf-qf-test
    (tf-qf-open (vector (tf-qf-peer-item t)))
    (tf-qf-key "<return>")
    (tf-qf-result tf-qf-old)
    (should (string-search tf-qf-peer-file (or (tf-qf-message "請開啟並等候就緒") "")))))

(defun tf-qf-peer-version ()
  "只改變目標的文件版本。"
  (with-current-buffer tf-qf-peer (cl-incf eglot--docver)))

(defun tf-qf-peer-rejected ()
  "確認最初的目標快照已過期，路徑檢查尚未送出。"
  (tf-qf-result tf-qf-old)
  (should-not tf-qf-paths)
  (should (string-search tf-qf-peer-file (or (tf-qf-message "變動") "")))
  (should (equal (tf-qf-peer-text) tf-qf-peer-draft)))

(ert-deftest tf-qf-peer-first ()
  "首輪送出後、回覆前改變版本，不能以回覆時的新版本套用。"
  (tf-qf-peer-test
    (let ((item (tf-qf-peer-item)))
      (tf-qf-line-answers (lambda () (tf-qf-peer-version) (tf-qf-reply (vector item))))
      (tf-qf-open [])
      (tf-qf-key "<return>")
      (tf-qf-peer-rejected))))

(ert-deftest tf-qf-peer-list ()
  "清單顯示期間版本改變。"
  (tf-qf-peer-test
    (tf-qf-open (vector (tf-qf-peer-item)))
    (tf-qf-peer-version)
    (tf-qf-key "<return>")
    (tf-qf-peer-rejected)))

(ert-deftest tf-qf-peer-resolving ()
  "解析期間版本改變。"
  (tf-qf-peer-test
    (tf-qf-resolving)
    (tf-qf-peer-version)
    (tf-qf-reply (tf-qf-peer-item))
    (tf-qf-peer-rejected)))

(ert-deftest tf-qf-peer-more ()
  "補查期間版本改變。"
  (tf-qf-peer-test
    (tf-qf-line 1)
    (let ((item (tf-qf-peer-item)))
      (tf-qf-line-answers [] (lambda () (tf-qf-peer-version) (tf-qf-reply (vector item))))
      (tf-qf-open [])
      (tf-qf-key "<return>")
      (tf-qf-peer-rejected))))

(ert-deftest tf-qf-peer-unrelated ()
  "只改來源時忽略其他分頁的版本變化，保留單檔提示。"
  (tf-qf-peer-test
    (tf-qf-open tf-qf-items)
    (tf-qf-peer-version)
    (tf-qf-key "<return>")
    (tf-qf-result tf-qf-new)
    (should-not tf-qf-paths)
    (should (tf-qf-message "已套用快速修正，修改 1 處"))))

(ert-deftest tf-qf-peer-cancel ()
  "等候時取消後立即開始第二輪，不讓遲到的核准中斷。"
  (tf-qf-peer-test
    (tf-qf-peer-start)
    (should (traceforge-quick-fix-cancel))
    (should (equal tf-qf-canceled (list tf-qf-paths)))
    (tf-qf-result tf-qf-old)
    (tf-qf-open (vector (tf-qf-item tf-qf-title)))
    (tf-qf-peer-pass)
    (should (string-search tf-qf-title (tf-qf-text)))
    (tf-qf-key "<return>")
    (tf-qf-result tf-qf-new)
    (should (equal (tf-qf-peer-text) tf-qf-peer-draft))))

(ert-deftest tf-qf-peer-refused ()
  "路徑檢查失敗時提示原因，遲到的核准無效。"
  (tf-qf-peer-test
    (tf-qf-peer-start t)
    (funcall (cdr tf-qf-paths) nil tf-qf-error)
    (tf-qf-peer-pass)
    (tf-qf-result tf-qf-old)
    (should (tf-qf-message tf-qf-error))
    (should (equal (tf-qf-peer-text) tf-qf-peer-draft))))

(defun tf-qf-peer-guard (change)
  "等待期間執行 CHANGE，核對來源狀態時拒絕其他分頁的修改。"
  (push-mark 6 t t)
  (tf-qf-peer-start)
  (funcall change)
  (tf-qf-peer-pass)
  (tf-qf-result tf-qf-old)
  (should (tf-qf-message "改變"))
  (should (equal (tf-qf-peer-text) tf-qf-peer-draft)))

(ert-deftest tf-qf-peer-mark ()
  "游標不動，只改變選區的另一端。"
  (tf-qf-peer-test (tf-qf-peer-guard (lambda () (tf-qf-change 'mark)))))

(ert-deftest tf-qf-peer-readonly ()
  "只改其他文件時也核對來源是否仍可編輯。"
  (tf-qf-peer-test (tf-qf-peer-guard (lambda () (with-current-buffer tf-qf-source (setq buffer-read-only t))))))

(ert-deftest tf-qf-peer-final ()
  "最後核對時不可取消，完成後不撤銷路徑要求。"
  (tf-qf-peer-test
    (tf-qf-peer-start)
    (let ((apply-batch (symbol-function 'traceforge-edit-batch-apply)) checked)
      (cl-letf (((symbol-function 'traceforge-edit-batch-apply)
                 (lambda (docs)
                   (should-not (traceforge-quick-fix-cancel))
                   (setq checked t)
                   (funcall apply-batch docs))))
        (tf-qf-peer-success))
      (should checked)
      (should-not tf-qf-canceled))))

(defun tf-qf-peer-invalid (action prompt)
  "以 ACTION 結束等候，確認僅出現一次 PROMPT。"
  (tf-qf-peer-start)
  (funcall action)
  (tf-qf-peer-pass)
  (should-not (traceforge-quick-fix-active-p))
  (should (equal tf-qf-canceled (list tf-qf-paths)))
  (should (= 1 (seq-count (lambda (msg) (string-search prompt msg)) tf-qf-messages)))
  (should (equal (tf-qf-peer-text) tf-qf-peer-draft)))

(ert-deftest tf-qf-peer-stop ()
  "工作台停用只結束一次。"
  (tf-qf-peer-test (tf-qf-peer-invalid #'traceforge-workbench-stop "工作台已停用")))

(ert-deftest tf-qf-peer-trust ()
  "信任改變只結束一次。"
  (tf-qf-peer-test
    (tf-qf-peer-invalid
     (lambda () (setq tf-qf-trust nil) (run-hooks 'traceforge-trust-ui-session-hook)) "信任狀態已改變")))

(defconst tf-qf-again '(:title "Import List" :kind "quickfix" :data (:pid "4"))
  "重查後需重新解析的項目。")

(defun tf-qf-background (tab)
  "讓背景開啟的 TAB 加入模擬服務。"
  (setq tf-qf-peer tab)
  (with-current-buffer tab
    (setq-local eglot--docver 0 eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos
                eglot-current-linepos-function #'eglot-utf-16-linepos))
  tab)

(defmacro tf-qf-recheck-test (&rest body)
  "執行 BODY，目標只在磁碟，兩次路徑核對分別交付。"
  (declare (indent 0))
  `(tf-qf-line-test
     (let (tf-qf-peer tf-qf-paths tf-qf-canceled)
       (with-temp-file (expand-file-name tf-qf-peer-file tf-qf-root) (insert "Greet();\n"))
       (cl-letf (((symbol-function 'traceforge-edit-paths-check)
                  (lambda (files callback) (setq tf-qf-paths (cons files callback))))
                 ((symbol-function 'traceforge-edit-paths-cancel)
                  (lambda (request) (push request tf-qf-canceled)))
                 ((symbol-function 'traceforge-lsp-request-background) #'tf-qf-background)
                 ((symbol-function 'traceforge-lsp-background-state) (lambda (_) 'ready))
                 ((symbol-function 'eglot--managed-buffers) (lambda (_) (traceforge-workbench-tabs))))
         (unwind-protect
             (progn ,@body)
           (ignore-errors (traceforge-quick-fix-cancel))
           (when (buffer-live-p tf-qf-peer)
             (with-current-buffer tf-qf-peer (set-buffer-modified-p nil))
             (kill-buffer tf-qf-peer)))))))

(defun tf-qf-recheck-open (both)
  "交付首次解析，需要時也修改來源 BOTH。"
  (setq tf-qf-on-query #'ignore)
  (tf-qf-reply (tf-qf-peer-item both))
  (should tf-qf-paths)
  (should (traceforge-quick-fix-active-p))
  (should-not (get-file-buffer (expand-file-name tf-qf-peer-file tf-qf-root)))
  (should (string-search "Esc" (or (tf-qf-message "正在準備") ""))))

(defun tf-qf-recheck-query ()
  "交付開檔核准。重查尚未回覆。"
  (tf-qf-peer-pass)
  (should (eq (caar tf-qf-sent) :textDocument/codeAction))
  (should (string-search "Esc" (or (tf-qf-message "正在重新查詢") "")))
  (should (memq tf-qf-peer (traceforge-workbench-tabs)))
  (should (eq (window-buffer) tf-qf-source))
  (should (equal (tf-qf-peer-text) "Greet();\n")))

(defun tf-qf-recheck-resolve ()
  "交付新的項目，必須解析新資料。"
  (tf-qf-reply (vector tf-qf-again))
  (should (eq (caar tf-qf-sent) :codeAction/resolve))
  (should (equal (plist-get (cdar tf-qf-sent) :params) tf-qf-again))
  (should (string-search "Esc" (or (tf-qf-message "正在重新解析") ""))))

(defun tf-qf-recheck-final (both)
  "交付一致的修改，檢查最後一次核准。BOTH 表示也修改來源。"
  (let ((original tf-qf-paths))
    (tf-qf-reply (tf-qf-peer-item both))
    (should-not (eq original tf-qf-paths))
    (should (equal (car original) (car tf-qf-paths)))
    (should (equal (tf-qf-peer-text) "Greet();\n"))
    (should (string-search "Esc" (or (tf-qf-message "正在檢查") "")))))

(defun tf-qf-recheck-pause (phase &optional both)
  "從選取開始停在 PHASE，BOTH 時服務也修改來源。"
  (tf-qf-resolving)
  (tf-qf-recheck-open both)
  (unless (eq phase 'prepare) (tf-qf-recheck-query))
  (when (memq phase '(resolve final)) (tf-qf-recheck-resolve))
  (when (eq phase 'final) (tf-qf-recheck-final both)))

(ert-deftest tf-qf-recheck-two ()
  "來源與未開啟的目標一起修改，整批復原與重做，磁碟原文不變。"
  (tf-qf-recheck-test
    (tf-qf-recheck-pause 'final t)
    (tf-qf-peer-pass)
    (tf-qf-result tf-qf-new)
    (should (tf-qf-message "2 份文件、2 處"))
    (should (equal (tf-qf-peer-text) "Hello();\n"))
    (should (traceforge-edit-batch-replay 'undo))
    (tf-qf-result tf-qf-old)
    (should (equal (tf-qf-peer-text) "Greet();\n"))
    (should (traceforge-edit-batch-replay 'redo))
    (tf-qf-result tf-qf-new)
    (should (equal (tf-qf-peer-text) "Hello();\n"))
    (with-temp-buffer
      (insert-file-contents (buffer-file-name tf-qf-peer))
      (should (equal (buffer-string) "Greet();\n")))))

(defun tf-qf-recheck-line (extra)
  "原項目和補查項目同時存在。EXTRA 表示篩選後選取補查項目。"
  (tf-qf-line 1)
  (let ((other (vector (tf-qf-item "Bravo"))) (chosen (vector tf-qf-deferred)))
    (tf-qf-line-answers (if extra other chosen) (if extra chosen other))
    (tf-qf-open [])
    (should (string-search "Bravo" (tf-qf-text)))
    (tf-qf-key "i m <return>")
    (tf-qf-recheck-open nil)
    (tf-qf-recheck-query)
    (should (equal (tf-qf-line-columns) (list 6 0 nil (if extra 0 6))))
    (let ((params (plist-get (cdar tf-qf-sent) :params))
          (previous (plist-get (cdr (nth (if extra 2 3) tf-qf-sent)) :params)))
      (should (equal params previous))))
  (tf-qf-recheck-resolve)
  (tf-qf-recheck-final nil)
  (tf-qf-peer-pass)
  (tf-qf-result tf-qf-old)
  (should (equal (tf-qf-peer-text) "Hello();\n"))
  (should (string-search (buffer-file-name tf-qf-peer) (or (tf-qf-message "復原") ""))))

(ert-deftest tf-qf-recheck-supplement ()
  "保留補查的指定診斷。"
  (tf-qf-recheck-test (tf-qf-recheck-line t)))

(ert-deftest tf-qf-recheck-original ()
  "清單有補查結果，原項目仍重查游標。"
  (tf-qf-recheck-test (tf-qf-recheck-line nil)))

(defun tf-qf-recheck-closed ()
  "確認已釋放操作，未修改任何一份文件或留下背景分頁。"
  (tf-qf-result tf-qf-old)
  (should-not (get-file-buffer (expand-file-name tf-qf-peer-file tf-qf-root)))
  (should-not (tf-qf-message "已套用")))

(defun tf-qf-recheck-cancel-at (phase)
  "在 PHASE 取消，立即再開一次，遲到的結果無效。"
  (tf-qf-recheck-pause phase)
  (let ((pending (plist-get (cdar tf-qf-sent) :success-fn))
        (path (memq phase '(prepare final))))
    (should (traceforge-quick-fix-cancel))
    (should (equal tf-qf-canceled (and path (list tf-qf-paths))))
    (should (length= tf-qf-notes (if path 0 1)))
    (tf-qf-recheck-closed)
    (setq tf-qf-on-query nil)
    (tf-qf-open (vector (tf-qf-item tf-qf-title)))
    (if path (tf-qf-peer-pass)
      (funcall pending (if (eq phase 'query) (vector tf-qf-again) (tf-qf-peer-item))))
    (should (string-search tf-qf-title (tf-qf-text)))
    (tf-qf-key "<return>")
    (tf-qf-result tf-qf-new)))

(ert-deftest tf-qf-recheck-cancel-prepare ()
  "等待開檔核准時取消。"
  (tf-qf-recheck-test (tf-qf-recheck-cancel-at 'prepare)))

(ert-deftest tf-qf-recheck-cancel-query ()
  "等待重查時取消。"
  (tf-qf-recheck-test (tf-qf-recheck-cancel-at 'query)))

(ert-deftest tf-qf-recheck-cancel-resolve ()
  "等待再次解析時取消。"
  (tf-qf-recheck-test (tf-qf-recheck-cancel-at 'resolve)))

(ert-deftest tf-qf-recheck-cancel-final ()
  "等待最後路徑核准時取消。"
  (tf-qf-recheck-test (tf-qf-recheck-cancel-at 'final)))

(ert-deftest tf-qf-recheck-conflict ()
  "第二次修改不同，兩份都不套用，釋放背景分頁。"
  (tf-qf-recheck-test
    (tf-qf-recheck-pause 'resolve t)
    (tf-qf-reply (tf-qf-peer-item t "Different"))
    (tf-qf-recheck-closed)
    (should (tf-qf-message "內容已改變"))))

(ert-deftest tf-qf-recheck-ambiguous ()
  "重查有兩個同名同種類項目，不能自行選一個。"
  (tf-qf-recheck-test
    (tf-qf-recheck-pause 'query)
    (tf-qf-reply (vector tf-qf-again tf-qf-deferred))
    (tf-qf-recheck-closed)
    (should (tf-qf-message "唯一"))))

(ert-deftest tf-qf-recheck-mark ()
  "重查時選區改變，不得解析下一項。"
  (tf-qf-recheck-test
    (push-mark 6 t t)
    (tf-qf-recheck-pause 'query)
    (set-mark 5)
    (run-hooks 'post-command-hook)
    (tf-qf-reply (vector tf-qf-again))
    (tf-qf-recheck-closed)
    (should (tf-qf-message "改變"))
    (should (length= tf-qf-sent 3))))

(ert-deftest tf-qf-recheck-draft ()
  "最後路徑核對期間目標多了草稿，拒絕套用並保留該分頁。"
  (tf-qf-recheck-test
    (tf-qf-recheck-pause 'final t)
    (with-current-buffer tf-qf-peer (goto-char (point-max)) (insert "草稿"))
    (tf-qf-peer-pass)
    (tf-qf-result tf-qf-old)
    (should (memq tf-qf-peer (traceforge-workbench-tabs)))
    (should (equal (tf-qf-peer-text) "Greet();\n草稿"))
    (should (tf-qf-message "變動"))))

(ert-deftest tf-qf-recheck-failed ()
  "開檔前被拒，顯示原因且可以重試。"
  (tf-qf-recheck-test
    (tf-qf-recheck-pause 'prepare)
    (funcall (cdr tf-qf-paths) nil tf-qf-error)
    (tf-qf-recheck-closed)
    (should (tf-qf-message tf-qf-error))))

(ert-deftest tf-qf-recheck-trust ()
  "重查期間撤銷信任，提示一次，恢復信任後可開始新操作。"
  (tf-qf-recheck-test
    (tf-qf-recheck-pause 'query)
    (setq tf-qf-trust nil)
    (run-hooks 'traceforge-trust-ui-session-hook)
    (tf-qf-reply (vector tf-qf-again))
    (setq tf-qf-trust (list t))
    (tf-qf-recheck-closed)
    (should (length= tf-qf-notes 1))
    (should (= 1 (seq-count (lambda (msg) (string-search "信任狀態已改變" msg)) tf-qf-messages)))))

(ert-deftest tf-qf-recheck-stop ()
  "再次解析期間停用，提示一次，忽略遲到的修改。"
  (tf-qf-recheck-test
    (tf-qf-recheck-pause 'resolve)
    (let ((item (tf-qf-peer-item)))
      (traceforge-workbench-stop)
      (tf-qf-reply item))
    (should-not (traceforge-quick-fix-active-p))
    (should (length= tf-qf-notes 1))
    (should-not (get-file-buffer (expand-file-name tf-qf-peer-file tf-qf-root)))
    (should (= 1 (seq-count (lambda (msg) (string-search "工作台已停用" msg)) tf-qf-messages)))))

(defun tf-qf-run ()
  "在原生視窗驗證快速修正。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil create-lockfiles nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 150 42)
  (let ((stats (ert-run-tests-batch "^tf-qf-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-qf-run 95)
