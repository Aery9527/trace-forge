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
